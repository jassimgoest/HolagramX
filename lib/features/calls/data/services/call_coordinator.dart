import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_callkit_incoming/entities/entities.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/call_models.dart';
import '../repositories/call_repository.dart';
import '../../presentation/screens/call_screen.dart';

class ActiveCallInfo {
  final String id;
  final String title;
  final String callType;
  final bool minimized;

  const ActiveCallInfo({
    required this.id,
    required this.title,
    required this.callType,
    this.minimized = false,
  });

  ActiveCallInfo copyWith({bool? minimized}) => ActiveCallInfo(
    id: id,
    title: title,
    callType: callType,
    minimized: minimized ?? this.minimized,
  );
}

/// App-wide call routing. Incoming calls are observed outside the chat page,
/// and active sessions remain mounted when the call screen is minimized.
class CallCoordinator with WidgetsBindingObserver {
  CallCoordinator._();

  static final CallCoordinator instance = CallCoordinator._();
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();
  static final ValueNotifier<CallInvitation?> pendingIncoming =
      ValueNotifier<CallInvitation?>(null);
  static final ValueNotifier<ActiveCallInfo?> activeCall =
      ValueNotifier<ActiveCallInfo?>(null);
  static final RouteObserver<PageRoute<dynamic>> routeObserver =
      RouteObserver<PageRoute<dynamic>>();

  /// Set by the app's navigation shell so a minimized call can return to
  /// the normal tabs without disposing the still-mounted call route.
  Widget Function()? browsePageBuilder;

  final CallRepository _repository = CallRepository();
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<CallEvent?>? _callKitSubscription;
  RealtimeChannel? _incomingChannel;
  RealtimeChannel? _incomingGroupChannel;
  String? _listeningUserId;
  bool _initialized = false;
  bool _accepting = false;
  final Set<String> _locallyAcceptedCallIds = <String>{};
  final Set<String> _programmaticSystemEndIds = <String>{};
  final Set<String> _openingCallScreenIds = <String>{};
  static final Map<String, Future<bool>> _systemCallPresentations = {};
  String? _systemIncomingCallId;
  Timer? _incomingExpiryTimer;

  SupabaseClient get _client => Supabase.instance.client;

  void registerActiveCall({
    required String callId,
    required String title,
    required String callType,
  }) {
    activeCall.value = ActiveCallInfo(
      id: callId,
      title: title,
      callType: callType,
    );
  }

  void setCallMinimized(String callId, bool minimized) {
    final current = activeCall.value;
    if (current == null || current.id != callId) return;
    activeCall.value = current.copyWith(minimized: minimized);
  }

  void clearActiveCall(String callId) {
    if (activeCall.value?.id == callId) activeCall.value = null;
  }

  void restoreActiveCall() {
    final current = activeCall.value;
    if (current == null) return;
    final navigator = navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) return;
    navigator.popUntil((route) => route.settings.name == '/call/${current.id}');
    setCallMinimized(current.id, false);
  }

  static bool get supportsSystemCalls =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    WidgetsBinding.instance.addObserver(this);
    if (supportsSystemCalls) {
      _callKitSubscription = FlutterCallkitIncoming.onEvent.listen(
        _handleCallKitEvent,
        onError: (Object error) =>
            debugPrint('HolagramX CallKit event error: $error'),
      );
    }
    _authSubscription = _client.auth.onAuthStateChange.listen((_) {
      unawaited(_bindToSignedInUser());
    });
    await _bindToSignedInUser();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_restoreAcceptedThenPendingCall());
    } else if (state == AppLifecycleState.paused && supportsSystemCalls) {
      // If the invitation arrived while the app was in the foreground and
      // the user now backgrounds it, hand the same call to native CallKit UI.
      final invitation = pendingIncoming.value;
      if (invitation != null) unawaited(_showSystemCall(invitation));
    }
  }

  Future<void> _bindToSignedInUser() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == _listeningUserId) return;
    _listeningUserId = userId;
    final oldChannel = _incomingChannel;
    final oldGroupChannel = _incomingGroupChannel;
    final oldIncomingCallId =
        pendingIncoming.value?.id ?? _systemIncomingCallId;
    _incomingChannel = null;
    _incomingGroupChannel = null;
    _incomingExpiryTimer?.cancel();
    _incomingExpiryTimer = null;
    pendingIncoming.value = null;
    if (oldIncomingCallId != null) {
      unawaited(_endSystemCall(oldIncomingCallId));
    }
    if (oldChannel != null) await oldChannel.unsubscribe();
    if (oldGroupChannel != null) await oldGroupChannel.unsubscribe();
    _locallyAcceptedCallIds.clear();
    if (userId == null) return;

    _incomingChannel = _client
        .channel('holagramx-incoming-calls-$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'calls',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'callee_id',
            value: userId,
          ),
          callback: (payload) {
            unawaited(
              _handleIncomingCallRow(
                Map<String, dynamic>.from(payload.newRecord),
              ),
            );
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'calls',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'callee_id',
            value: userId,
          ),
          callback: (payload) {
            final row = Map<String, dynamic>.from(payload.newRecord);
            final callId = row['id']?.toString() ?? '';
            final status = row['status']?.toString() ?? '';
            if (callId.isEmpty || status == 'ringing') return;

            if (pendingIncoming.value?.id == callId) {
              _incomingExpiryTimer?.cancel();
              pendingIncoming.value = null;
            }
            // The native incoming UI must disappear if the caller cancels,
            // the call expires, or the call is ended from another device.
            if (status != 'ringing') {
              final wasAcceptedOnThisDevice =
                  status == 'accepted' &&
                  _locallyAcceptedCallIds.contains(callId);
              if (!wasAcceptedOnThisDevice) {
                unawaited(_endSystemCall(callId));
              }
              if (status == 'ended' ||
                  status == 'rejected' ||
                  status == 'cancelled' ||
                  status == 'missed') {
                _locallyAcceptedCallIds.remove(callId);
              }
            }
          },
        )
        .subscribe();

    // Realtime is a foreground fallback for group invitations. FCM remains
    // responsible for waking the app and showing native CallKit while paused.
    _incomingGroupChannel = _client
        .channel('holagramx-incoming-group-calls-$userId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'group_call_participants',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            final row = Map<String, dynamic>.from(payload.newRecord);
            if (row['status']?.toString() == 'invited') {
              unawaited(_handleIncomingGroupCallParticipantRow(row));
            }
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'group_call_participants',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: userId,
          ),
          callback: (payload) {
            final row = Map<String, dynamic>.from(payload.newRecord);
            final callId = row['call_id']?.toString() ?? '';
            if (callId.isEmpty || row['status']?.toString() == 'invited') {
              return;
            }
            if (pendingIncoming.value?.id == callId) {
              _incomingExpiryTimer?.cancel();
              pendingIncoming.value = null;
            }
            if (!_locallyAcceptedCallIds.contains(callId)) {
              unawaited(_endSystemCall(callId));
            }
          },
        )
        .subscribe();

    await _restoreAcceptedThenPendingCall();
  }

  Future<void> _restoreAcceptedThenPendingCall() async {
    await _restoreAcceptedSystemCall();
    await _restorePendingIncomingCall();
  }

  /// Some Android devices launch a fresh Flutter engine after the user accepts
  /// from the native call screen. In that case the event stream may already
  /// have emitted before Dart subscribed; activeCalls() is the recovery path.
  Future<void> _restoreAcceptedSystemCall() async {
    if (!supportsSystemCalls || _accepting) return;
    final userId = _client.auth.currentUser?.id;
    if (userId == null) return;

    try {
      final activeCalls = await FlutterCallkitIncoming.activeCalls();
      for (final activeCall in activeCalls) {
        if (!activeCall.isAccepted || activeCall.id.isEmpty) continue;
        if (_openingCallScreenIds.contains(activeCall.id)) return;

        final extraInvitation = _invitationFromExtra(
          activeCall.extra,
          fallbackId: activeCall.id,
        );
        Map<String, dynamic> row;
        CallInvitation invitation;
        if (extraInvitation.isGroup) {
          row = await _repository.getGroupCall(activeCall.id);
          final participant = await _client
              .from('group_call_participants')
              .select('user_id')
              .eq('call_id', activeCall.id)
              .eq('user_id', userId)
              .maybeSingle();
          if (participant == null || row['status'] != 'active') {
            await _endSystemCall(activeCall.id);
            continue;
          }
          invitation = await _invitationFromCallRow(
            row,
            extra: activeCall.extra,
          );
          await _joinAcceptedCall(invitation);
          return;
        } else {
          row = await _repository.getCall(activeCall.id);
          if (row['callee_id']?.toString() != userId) continue;
          invitation = await _invitationFromCallRow(
            row,
            extra: activeCall.extra,
          );
          final status = row['status']?.toString();
          if (status == 'ringing') {
            await _acceptInvitation(invitation);
            return;
          }
          if (status == 'accepted') {
            await _joinAcceptedCall(invitation);
            return;
          }
          await _endSystemCall(activeCall.id);
        }
      }
    } catch (error) {
      debugPrint('HolagramX accepted call recovery failed: $error');
    }
  }

  Future<CallInvitation> _invitationFromCallRow(
    Map<String, dynamic> row, {
    Map<String, dynamic>? extra,
  }) async {
    final fromExtra = _invitationFromExtra(
      extra,
      fallbackId: row['id']?.toString(),
    );
    final callerId =
        row['caller_id']?.toString() ??
        row['created_by']?.toString() ??
        fromExtra.callerId;
    var callerName = fromExtra.callerName;
    var callerAvatar = fromExtra.callerAvatarUrl;

    if (callerId.isNotEmpty &&
        (callerName == 'HolagramX user' || callerAvatar == null)) {
      final profile = await _client
          .from('profiles')
          .select('full_name, username, avatar_url')
          .eq('id', callerId)
          .maybeSingle();
      final fullName = profile?['full_name']?.toString().trim() ?? '';
      final username = profile?['username']?.toString().trim() ?? '';
      if (fullName.isNotEmpty || username.isNotEmpty) {
        callerName = fullName.isNotEmpty ? fullName : username;
      }
      callerAvatar ??= profile?['avatar_url']?.toString();
    }

    return CallInvitation(
      id: row['id']?.toString() ?? fromExtra.id,
      callerId: callerId,
      callerName: callerName,
      callerAvatarUrl: callerAvatar,
      conversationId:
          row['conversation_id']?.toString() ?? fromExtra.conversationId,
      groupId: row['group_id']?.toString() ?? fromExtra.groupId,
      groupName: _groupNameFromRow(row) ?? fromExtra.groupName,
      callType: row['call_type']?.toString() ?? fromExtra.callType,
      expiresAt:
          DateTime.tryParse(row['expires_at']?.toString() ?? '') ??
          fromExtra.expiresAt,
    );
  }

  String? _groupNameFromRow(Map<String, dynamic> row) {
    final relation = row['chat_groups'];
    if (relation is Map) return relation['name']?.toString();
    if (relation is List && relation.isNotEmpty && relation.first is Map) {
      return (relation.first as Map)['name']?.toString();
    }
    return row['group_name']?.toString();
  }

  Future<void> _joinAcceptedCall(CallInvitation invitation) async {
    if (_accepting || !_openingCallScreenIds.add(invitation.id)) return;
    _accepting = true;
    _locallyAcceptedCallIds.add(invitation.id);
    try {
      final credentials = invitation.isGroup
          ? await _repository.joinGroupCall(invitation.id)
          : await _repository.joinCall(invitation.id);
      final navigator = await _waitForNavigator();
      if (navigator == null) {
        if (invitation.isGroup) {
          await _repository.leaveGroupCall(invitation.id);
        } else {
          await _repository.endCall(invitation.id);
        }
        await _endSystemCall(invitation.id);
        return;
      }
      await navigator.push(
        MaterialPageRoute(
          settings: RouteSettings(name: '/call/${invitation.id}'),
          builder: (_) => CallScreen(
            callId: invitation.id,
            callType: invitation.callType,
            peerName: invitation.isGroup
                ? (invitation.groupName ?? 'Group call')
                : invitation.callerName,
            peerAvatarUrl: invitation.callerAvatarUrl,
            isOutgoing: false,
            isGroupCall: invitation.isGroup,
            groupId: invitation.groupId,
            initialCredentials: credentials,
          ),
        ),
      );
    } catch (error) {
      debugPrint('HolagramX could not resume accepted call: $error');
      try {
        if (invitation.isGroup) {
          await _repository.leaveGroupCall(invitation.id);
        } else {
          await _repository.endCall(invitation.id);
        }
      } catch (endError) {
        debugPrint('HolagramX could not end unresumable call: $endError');
      }
      await _endSystemCall(invitation.id);
    } finally {
      _accepting = false;
      _openingCallScreenIds.remove(invitation.id);
    }
  }

  Future<void> _endSystemCall(String callId) async {
    if (_systemIncomingCallId == callId) _systemIncomingCallId = null;
    if (!supportsSystemCalls || callId.isEmpty) return;
    try {
      _programmaticSystemEndIds.add(callId);
      if (defaultTargetPlatform == TargetPlatform.android) {
        await FlutterCallkitIncoming.hideCallkitIncoming(
          CallKitParams(id: callId),
        );
      } else {
        await FlutterCallkitIncoming.endCall(callId);
      }
    } catch (error) {
      _programmaticSystemEndIds.remove(callId);
      debugPrint('HolagramX could not close native call UI: $error');
    }
  }

  Future<void> _restorePendingIncomingCall() async {
    final userId = _client.auth.currentUser?.id;
    if (userId == null || pendingIncoming.value != null) return;
    try {
      final row = await _client
          .from('calls')
          .select()
          .eq('callee_id', userId)
          .eq('status', 'ringing')
          .gt('expires_at', DateTime.now().toUtc().toIso8601String())
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();
      if (row != null) {
        final callId = row['id']?.toString() ?? '';
        if (supportsSystemCalls && callId.isNotEmpty) {
          // Avoid showing a second in-app overlay over an already-visible
          // native full-screen incoming-call screen.
          final nativeCalls = await FlutterCallkitIncoming.activeCalls();
          if (nativeCalls.any((call) => call.id == callId)) return;
        }
        await _handleIncomingCallRow(Map<String, dynamic>.from(row));
        return;
      }

      final groupInvite = await _client
          .from('group_call_participants')
          .select('call_id, invited_at')
          .eq('user_id', userId)
          .eq('status', 'invited')
          .order('invited_at', ascending: false)
          .limit(1)
          .maybeSingle();
      if (groupInvite != null) {
        final groupCall = await _repository.getGroupCall(
          groupInvite['call_id'].toString(),
        );
        final groupRelation = groupCall['chat_groups'];
        final groupName = groupRelation is Map
            ? groupRelation['name']?.toString()
            : groupRelation is List &&
                  groupRelation.isNotEmpty &&
                  groupRelation.first is Map
            ? (groupRelation.first as Map)['name']?.toString()
            : 'Group call';
        final createdAt = DateTime.tryParse(
          groupCall['created_at']?.toString() ?? '',
        );
        final expiresAt = createdAt?.add(const Duration(seconds: 45));
        if (groupCall['status'] == 'active' &&
            (expiresAt == null || expiresAt.isAfter(DateTime.now().toUtc()))) {
          final groupCallId = groupCall['id']?.toString() ?? '';
          if (supportsSystemCalls && groupCallId.isNotEmpty) {
            final nativeCalls = await FlutterCallkitIncoming.activeCalls();
            if (nativeCalls.any((call) => call.id == groupCallId)) return;
          }
          final callerId = groupCall['created_by']?.toString() ?? '';
          final profile = await _client
              .from('profiles')
              .select('full_name, username, avatar_url')
              .eq('id', callerId)
              .maybeSingle();
          final fullName = profile?['full_name']?.toString().trim() ?? '';
          final username = profile?['username']?.toString().trim() ?? '';
          await _presentIncoming(
            CallInvitation(
              id: groupCall['id'].toString(),
              callerId: callerId,
              callerName: fullName.isNotEmpty
                  ? fullName
                  : (username.isNotEmpty ? username : 'HolagramX user'),
              callerAvatarUrl: profile?['avatar_url']?.toString(),
              conversationId: '',
              groupId: groupCall['group_id']?.toString(),
              groupName: groupName,
              callType: groupCall['call_type']?.toString() ?? 'audio',
              expiresAt: expiresAt,
            ),
          );
        }
      }
    } catch (error) {
      debugPrint('HolagramX could not restore an incoming call: $error');
    }
  }

  Future<void> _handleIncomingGroupCallParticipantRow(
    Map<String, dynamic> participant,
  ) async {
    final callId = participant['call_id']?.toString() ?? '';
    if (callId.isEmpty || pendingIncoming.value?.id == callId) return;

    try {
      final groupCall = await _repository.getGroupCall(callId);
      if (groupCall['status']?.toString() != 'active') return;
      final createdAt = DateTime.tryParse(
        groupCall['created_at']?.toString() ?? '',
      );
      final expiresAt = createdAt?.add(const Duration(seconds: 45));
      if (expiresAt != null && !expiresAt.isAfter(DateTime.now().toUtc())) {
        return;
      }

      if (supportsSystemCalls) {
        final nativeCalls = await FlutterCallkitIncoming.activeCalls();
        if (nativeCalls.any((call) => call.id == callId)) return;
      }

      final callerId = groupCall['created_by']?.toString() ?? '';
      final profile = callerId.isEmpty
          ? null
          : await _client
                .from('profiles')
                .select('full_name, username, avatar_url')
                .eq('id', callerId)
                .maybeSingle();
      final fullName = profile?['full_name']?.toString().trim() ?? '';
      final username = profile?['username']?.toString().trim() ?? '';
      await _presentIncoming(
        CallInvitation(
          id: callId,
          callerId: callerId,
          callerName: fullName.isNotEmpty
              ? fullName
              : (username.isNotEmpty ? username : 'HolagramX user'),
          callerAvatarUrl: profile?['avatar_url']?.toString(),
          conversationId: '',
          groupId: groupCall['group_id']?.toString(),
          groupName: _groupNameFromRow(groupCall) ?? 'Group call',
          callType: groupCall['call_type']?.toString() ?? 'audio',
          expiresAt: expiresAt,
        ),
      );
    } catch (error) {
      debugPrint('HolagramX could not show group call invitation: $error');
    }
  }

  Future<void> _handleIncomingCallRow(Map<String, dynamic> row) async {
    if (row['status'] != 'ringing') return;
    final expiresAt = DateTime.tryParse(row['expires_at']?.toString() ?? '');
    if (expiresAt != null && !expiresAt.isAfter(DateTime.now().toUtc())) {
      try {
        await _repository.timeoutCall(row['id'].toString());
      } catch (error) {
        debugPrint('HolagramX expired call update failed: $error');
      }
      return;
    }
    final callerId = row['caller_id']?.toString() ?? '';
    if (callerId.isEmpty) return;

    try {
      final profile = await _client
          .from('profiles')
          .select('full_name, username, avatar_url')
          .eq('id', callerId)
          .maybeSingle();
      final fullName = profile?['full_name']?.toString().trim() ?? '';
      final username = profile?['username']?.toString().trim() ?? '';
      final name = fullName.isNotEmpty
          ? fullName
          : (username.isNotEmpty ? username : 'HolagramX user');
      final invitation = CallInvitation(
        id: row['id'].toString(),
        callerId: callerId,
        callerName: name,
        callerAvatarUrl: profile?['avatar_url']?.toString(),
        conversationId: row['conversation_id']?.toString() ?? '',
        callType: row['call_type']?.toString() ?? 'audio',
        expiresAt: expiresAt,
      );
      await _presentIncoming(invitation);
    } catch (error) {
      debugPrint('HolagramX could not load incoming call details: $error');
    }
  }

  Future<void> handleForegroundRemoteMessage(Map<String, dynamic> data) async {
    if (data['type'] != 'incoming_call') return;
    final invitation = CallInvitation.fromMap(data);
    if (invitation.id.isEmpty) return;
    await _presentIncoming(invitation);
  }

  static Future<void> showIncomingFromBackground(
    Map<String, dynamic> data,
  ) async {
    if (data['type'] != 'incoming_call') return;
    final invitation = CallInvitation.fromMap(data);
    if (invitation.id.isEmpty) return;
    if (invitation.expiresAt != null &&
        !invitation.expiresAt!.isAfter(DateTime.now().toUtc())) {
      return;
    }
    await _showSystemCall(invitation);
  }

  Future<void> _presentIncoming(CallInvitation invitation) async {
    if (_client.auth.currentUser == null ||
        _locallyAcceptedCallIds.contains(invitation.id) ||
        activeCall.value != null) {
      return;
    }
    if (invitation.expiresAt != null &&
        !invitation.expiresAt!.isAfter(DateTime.now().toUtc())) {
      if (invitation.isGroup) {
        await _repository.declineGroupCall(invitation.id);
      } else {
        await _repository.timeoutCall(invitation.id);
      }
      return;
    }

    if (supportsSystemCalls && await _showSystemCall(invitation)) {
      _systemIncomingCallId = invitation.id;
      _incomingExpiryTimer?.cancel();
      pendingIncoming.value = null;
      return;
    }

    if (WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed ||
        kIsWeb ||
        supportsSystemCalls) {
      if (pendingIncoming.value?.id == invitation.id) return;
      _incomingExpiryTimer?.cancel();
      pendingIncoming.value = invitation;
      final remaining =
          invitation.expiresAt?.difference(DateTime.now().toUtc()) ??
          const Duration(seconds: 45);
      _incomingExpiryTimer = Timer(
        remaining.isNegative ? Duration.zero : remaining,
        () async {
          if (pendingIncoming.value?.id != invitation.id) return;
          pendingIncoming.value = null;
          try {
            if (invitation.isGroup) {
              await _repository.declineGroupCall(invitation.id);
            } else {
              await _repository.timeoutCall(invitation.id);
            }
          } catch (error) {
            debugPrint('HolagramX call timeout update failed: $error');
          }
        },
      );
    } else {
      await _showSystemCall(invitation);
    }
  }

  static Future<bool> _showSystemCall(CallInvitation invitation) {
    if (!supportsSystemCalls) {
      pendingIncoming.value = invitation;
      return Future.value(false);
    }
    final pending = _systemCallPresentations[invitation.id];
    if (pending != null) return pending;
    final presentation = _showSystemCallOnce(invitation).whenComplete(() {
      _systemCallPresentations.remove(invitation.id);
    });
    _systemCallPresentations[invitation.id] = presentation;
    return presentation;
  }

  static Future<bool> _showSystemCallOnce(CallInvitation invitation) async {
    final params = CallKitParams(
      id: invitation.id,
      nameCaller: invitation.isGroup
          ? '${invitation.callerName} · ${invitation.groupName ?? 'Group'}'
          : invitation.callerName,
      appName: 'HolagramX',
      avatar: invitation.callerAvatarUrl,
      handle: 'HolagramX',
      type: invitation.isVideo ? 1 : 0,
      duration:
          (invitation.expiresAt
                      ?.difference(DateTime.now().toUtc())
                      .inMilliseconds ??
                  45000)
              .clamp(1, 45000),
      missedCallNotification: const NotificationParams(
        showNotification: true,
        isShowCallback: false,
        subtitle: 'Missed call',
      ),
      android: const AndroidParams(
        isCustomNotification: true,
        isShowLogo: false,
        ringtonePath: 'holagramx_call_ringtone',
        backgroundColor: '#101512',
        actionColor: '#A8E6C3',
        textColor: '#F0EBDD',
        incomingCallNotificationChannelName: 'HolagramX Incoming Calls (Sound)',
        missedCallNotificationChannelName: 'HolagramX Missed Calls',
        isShowCallID: false,
        isShowFullLockedScreen: true,
        isFullScreen: true,
        textAccept: 'Join',
        textDecline: 'Decline',
      ),
      ios: IOSParams(
        handleType: 'generic',
        supportsVideo: true,
        maximumCallGroups: 1,
        maximumCallsPerCallGroup: 1,
        supportsHolding: false,
        supportsGrouping: false,
        supportsUngrouping: false,
      ),
      extra: invitation.toMap(),
    );
    try {
      final nativeCalls = await FlutterCallkitIncoming.activeCalls();
      if (nativeCalls.any((call) => call.id == invitation.id)) return true;
      if (invitation.expiresAt != null &&
          !invitation.expiresAt!.isAfter(DateTime.now().toUtc())) {
        return false;
      }
      await FlutterCallkitIncoming.showCallkitIncoming(params);
      return true;
    } catch (error) {
      debugPrint('HolagramX could not show system incoming call: $error');
      return false;
    }
  }

  Future<void> startOutgoingSystemCall({
    required String callId,
    required String peerName,
    required String? peerAvatarUrl,
    required String callType,
    bool isGroupCall = false,
    String? groupId,
  }) async {
    if (!supportsSystemCalls) return;
    try {
      await FlutterCallkitIncoming.startCall(
        CallKitParams(
          id: callId,
          nameCaller: peerName,
          appName: 'HolagramX',
          avatar: peerAvatarUrl,
          handle: 'HolagramX',
          type: callType == 'video' ? 1 : 0,
          duration: 45000,
          callingNotification: const NotificationParams(
            showNotification: true,
            isShowCallback: false,
            subtitle: 'Calling…',
          ),
          android: const AndroidParams(
            isCustomNotification: true,
            ringtonePath: 'system_ringtone_default',
            backgroundColor: '#101512',
            actionColor: '#A8E6C3',
            textColor: '#F0EBDD',
            incomingCallNotificationChannelName: 'HolagramX Outgoing Calls',
          ),
          extra: <String, dynamic>{
            'call_id': callId,
            'call_type': callType,
            'is_group_call': isGroupCall ? 'true' : 'false',
            if (isGroupCall && groupId != null) 'group_id': groupId,
            if (isGroupCall) 'group_name': peerName,
          },
        ),
      );
    } catch (error) {
      debugPrint('HolagramX could not show outgoing call controls: $error');
    }
  }

  Future<void> acceptPendingCall() async {
    final invitation = pendingIncoming.value;
    if (invitation == null) return;
    _incomingExpiryTimer?.cancel();
    pendingIncoming.value = null;
    await _acceptInvitation(invitation);
  }

  Future<void> declinePendingCall() async {
    final invitation = pendingIncoming.value;
    _incomingExpiryTimer?.cancel();
    pendingIncoming.value = null;
    if (invitation == null) return;
    try {
      if (invitation.isGroup) {
        await _repository.declineGroupCall(invitation.id);
      } else {
        await _repository.declineCall(invitation.id);
      }
    } catch (error) {
      debugPrint('HolagramX could not decline call: $error');
    }
  }

  Future<void> _handleCallKitEvent(CallEvent? event) async {
    if (event == null) return;
    if (event is CallEventActionCallAccept) {
      await _acceptInvitation(
        _invitationFromExtra(
          event.callKitParams.extra,
          fallbackId: event.callKitParams.id,
        ),
      );
    } else if (event is CallEventActionCallDecline) {
      final invitation = _invitationFromExtra(
        event.callKitParams.extra,
        fallbackId: event.callKitParams.id,
      );
      if (_systemIncomingCallId == invitation.id) _systemIncomingCallId = null;
      try {
        if (invitation.isGroup) {
          await _repository.declineGroupCall(invitation.id);
        } else {
          await _repository.declineCall(invitation.id);
        }
      } catch (error) {
        debugPrint('HolagramX call decline event failed: $error');
      }
      if (pendingIncoming.value?.id == invitation.id) {
        _incomingExpiryTimer?.cancel();
        pendingIncoming.value = null;
      }
    } else if (event is CallEventActionCallTimeout) {
      // flutter_callkit_incoming 3.1.6 exposes only the call id for timeout
      // events (unlike accept/decline/end events, it has no CallKitParams).
      // Resolve the call type from Supabase before updating its status.
      final callId = event.id;
      if (_systemIncomingCallId == callId) _systemIncomingCallId = null;
      try {
        if (await _repository.isGroupCall(callId)) {
          await _repository.declineGroupCall(callId);
        } else {
          await _repository.timeoutCall(callId);
        }
      } catch (error) {
        debugPrint('HolagramX call timeout event failed: $error');
      }
      if (pendingIncoming.value?.id == callId) {
        _incomingExpiryTimer?.cancel();
        pendingIncoming.value = null;
      }
    } else if (event is CallEventActionCallEnded) {
      final endedId = event.callKitParams.id;
      if (_programmaticSystemEndIds.remove(endedId)) return;
      final invitation = _invitationFromExtra(
        event.callKitParams.extra,
        fallbackId: event.callKitParams.id,
      );
      try {
        if (invitation.isGroup) {
          await _repository.leaveGroupCall(invitation.id);
        } else {
          await _repository.endCall(invitation.id);
        }
      } catch (error) {
        debugPrint('HolagramX call end event failed: $error');
      }
    }
  }

  CallInvitation _invitationFromExtra(
    Map<String, dynamic>? extra, {
    String? fallbackId,
  }) {
    final values = <String, dynamic>{...?extra};
    values.putIfAbsent('call_id', () => fallbackId ?? '');
    return CallInvitation.fromMap(values);
  }

  Future<void> _acceptInvitation(CallInvitation invitation) async {
    if (_accepting || invitation.id.isEmpty) return;
    _accepting = true;
    _locallyAcceptedCallIds.add(invitation.id);
    if (_systemIncomingCallId == invitation.id) _systemIncomingCallId = null;
    pendingIncoming.value = null;
    try {
      final result = invitation.isGroup
          ? await _repository.acceptGroupCall(invitation.id)
          : await _repository.acceptCall(invitation.id);
      if (defaultTargetPlatform == TargetPlatform.android) {
        try {
          _programmaticSystemEndIds.add(invitation.id);
          await FlutterCallkitIncoming.hideCallkitIncoming(
            CallKitParams(id: invitation.id),
          );
        } catch (error) {
          debugPrint('HolagramX could not dismiss native incoming UI: $error');
        }
      }
      final navigator = await _waitForNavigator();
      if (navigator == null) {
        if (invitation.isGroup) {
          await _repository.leaveGroupCall(invitation.id);
        } else {
          await _repository.endCall(invitation.id);
        }
        return;
      }
      await navigator.push(
        MaterialPageRoute(
          settings: RouteSettings(name: '/call/${invitation.id}'),
          builder: (_) => CallScreen(
            callId: invitation.id,
            callType: invitation.callType,
            peerName: invitation.isGroup
                ? (invitation.groupName ?? 'Group call')
                : invitation.callerName,
            peerAvatarUrl: invitation.callerAvatarUrl,
            isOutgoing: false,
            isGroupCall: invitation.isGroup,
            groupId: invitation.groupId,
            initialCredentials: result.credentials,
          ),
        ),
      );
    } catch (error) {
      _locallyAcceptedCallIds.remove(invitation.id);
      try {
        final latest = invitation.isGroup
            ? await _repository.getGroupCall(invitation.id)
            : await _repository.getCall(invitation.id);
        final stillAvailable = invitation.isGroup
            ? latest['status'] == 'active'
            : latest['status'] == 'ringing';
        if (stillAvailable) {
          await _presentIncoming(invitation);
        } else {
          await _endSystemCall(invitation.id);
        }
      } catch (restoreError) {
        debugPrint(
          'HolagramX could not restore incoming call UI: $restoreError',
        );
      }
      debugPrint('HolagramX could not answer call: $error');
    } finally {
      _accepting = false;
    }
  }

  Future<NavigatorState?> _waitForNavigator() async {
    for (var attempt = 0; attempt < 50; attempt++) {
      final navigator = navigatorKey.currentState;
      if (navigator != null && navigator.mounted) return navigator;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    return null;
  }

  Future<void> requestFullScreenCallPermission() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final canUse = await FlutterCallkitIncoming.canUseFullScreenIntent();
      if (canUse == false) {
        await FlutterCallkitIncoming.requestFullIntentPermission();
      }
    } catch (error) {
      debugPrint('HolagramX full-screen call permission: $error');
    }
  }

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    _incomingExpiryTimer?.cancel();
    _locallyAcceptedCallIds.clear();
    _programmaticSystemEndIds.clear();
    _openingCallScreenIds.clear();
    await _authSubscription?.cancel();
    await _callKitSubscription?.cancel();
    await _incomingChannel?.unsubscribe();
    await _incomingGroupChannel?.unsubscribe();
    _incomingChannel = null;
    _incomingGroupChannel = null;
    _initialized = false;
  }
}
