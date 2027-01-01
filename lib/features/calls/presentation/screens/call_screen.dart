import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_callkit_incoming/flutter_callkit_incoming.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../shared/services/media_cache.dart';
import '../../data/services/call_coordinator.dart';
import '../../data/repositories/call_repository.dart';
import '../../domain/call_models.dart';

class CallScreen extends StatefulWidget {
  final String callId;
  final String callType;
  final String peerName;
  final String? peerAvatarUrl;
  final bool isOutgoing;
  final CallCredentials? initialCredentials;
  final bool isGroupCall;
  final bool isGroupCallOwner;
  final String? groupId;

  const CallScreen({
    super.key,
    required this.callId,
    required this.callType,
    required this.peerName,
    required this.isOutgoing,
    this.peerAvatarUrl,
    this.initialCredentials,
    this.isGroupCall = false,
    this.isGroupCallOwner = false,
    this.groupId,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> with RouteAware {
  final CallRepository _repository = CallRepository();
  Room? _room;
  RealtimeChannel? _callChannel;
  PageRoute<dynamic>? _subscribedRoute;
  EventsListener<RoomEvent>? _roomEvents;
  Timer? _ringTimer;
  Timer? _callStatePollTimer;
  Timer? _durationTimer;
  int _durationSeconds = 0;
  bool _connecting = false;
  bool _joining = false;
  bool _connected = false;
  bool _ending = false;
  bool _isPollingCallState = false;
  bool _microphoneEnabled = true;
  bool _cameraEnabled = true;
  bool _speakerEnabled = false;
  bool _speakerRouteChanging = false;
  String _statusText = 'Connecting securely…';
  String? _errorText;

  bool get _isVideo => widget.callType == 'video';
  bool get _supportsSystemCalls =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  void initState() {
    super.initState();
    // Prefer the earpiece for voice calls to reduce echo; use speaker for video.
    _speakerEnabled = _isVideo;
    CallCoordinator.instance.registerActiveCall(
      callId: widget.callId,
      title: widget.peerName,
      callType: widget.callType,
    );
    _callChannel = widget.isGroupCall
        ? _repository.watchGroupCall(widget.callId, _onCallUpdate)
        : _repository.watchCall(widget.callId, _onCallUpdate);
    if (widget.initialCredentials != null) {
      unawaited(_connect(widget.initialCredentials!));
    } else {
      _statusText = 'Calling ${widget.peerName}…';
      _ringTimer = Timer(const Duration(seconds: 48), () {
        if (!_connected && mounted) unawaited(_finishCall(cancel: true));
      });
      // Realtime is the fast path. Polling is a small reliability fallback in
      // case a state-change packet is missed during a temporary network drop.
      _callStatePollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        unawaited(_pollCallState());
      });
      unawaited(_restoreCallState());
    }
  }

  Future<void> _restoreCallState() async {
    try {
      final call = widget.isGroupCall
          ? await _repository.getGroupCall(widget.callId)
          : await _repository.getCall(widget.callId);
      _onCallUpdate(call);
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorText = error.toString());
    }
  }

  Future<void> _pollCallState() async {
    if (_isPollingCallState || _ending || _connected || !mounted) return;
    _isPollingCallState = true;
    try {
      final call = widget.isGroupCall
          ? await _repository.getGroupCall(widget.callId)
          : await _repository.getCall(widget.callId);
      _onCallUpdate(call);
    } catch (error) {
      // A transient read failure should not end the call attempt. The next
      // poll or the Realtime stream can still deliver the accepted state.
      debugPrint('HolagramX call state check failed: $error');
    } finally {
      _isPollingCallState = false;
    }
  }

  void _onCallUpdate(Map<String, dynamic> call) {
    if (!mounted || _ending) return;
    final status = call['status']?.toString() ?? '';
    if (status != 'ringing') {
      _callStatePollTimer?.cancel();
      _callStatePollTimer = null;
    }
    if (!widget.isGroupCall &&
        status == 'accepted' &&
        widget.isOutgoing &&
        _room == null &&
        !_connecting) {
      unawaited(_joinAsCaller());
      return;
    }
    if (status == 'rejected' ||
        status == 'cancelled' ||
        status == 'missed' ||
        status == 'ended') {
      _finishFromRemote(status);
    }
  }

  Future<void> _joinAsCaller() async {
    if (_joining || _connecting || _room != null || _ending) return;
    _joining = true;
    try {
      final credentials = widget.isGroupCall
          ? await _repository.joinGroupCall(widget.callId)
          : await _repository.joinCall(widget.callId);
      await _connect(credentials);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText = error.toString();
        _statusText = 'Could not establish the call';
      });
    } finally {
      _joining = false;
    }
  }

  Future<void> _connect(CallCredentials credentials) async {
    if (_connecting || _room != null || _ending) return;
    setState(() {
      _connecting = true;
      _errorText = null;
      _statusText = 'Securing your connection…';
    });

    Room? room;
    try {
      room = Room(
        roomOptions: RoomOptions(
          // Set the requested route before LiveKit starts its native audio
          // session. We also apply it again after microphone activation below.
          defaultAudioOutputOptions: AudioOutputOptions(
            speakerOn: _speakerEnabled,
          ),
          adaptiveStream: true,
          dynacast: true,
          enableFlexFec: true,
          defaultVideoPublishOptions: const VideoPublishOptions(
            simulcast: true,
            videoEncoding: VideoEncoding(
              maxBitrate: 1000000,
              maxFramerate: 24,
            ),
            degradationPreference: DegradationPreference.maintainFramerate,
          ),
        ),
      );
      await room.prepareConnection(credentials.serverUrl, credentials.token);
      await room.connect(credentials.serverUrl, credentials.token);

      final localParticipant = room.localParticipant;
      if (localParticipant == null) {
        throw StateError('The microphone session could not be created.');
      }
      await localParticipant.setMicrophoneEnabled(true);
      var cameraReady = true;
      if (_isVideo) {
        try {
          await localParticipant.setCameraEnabled(true);
        } catch (cameraError) {
          cameraReady = false;
          debugPrint('HolagramX video camera unavailable; continuing with audio: $cameraError');
        }
      }
      // Enabling the microphone activates the Android communication audio
      // session. Re-apply the user's choice now so it wins over the initial
      // platform default (which may otherwise select the wrong output).
      await _applyAudioRoute(_speakerEnabled, phase: 'after-microphone');

      if (!mounted) {
        await room.disconnect();
        return;
      }

      _room = room;
      room.addListener(_onRoomChanged);
      _roomEvents = room.createListener()
        ..on<RoomReconnectingEvent>((_) {
          if (!mounted) return;
          setState(() => _statusText = 'Reconnecting… stabilizing your connection');
        })
        ..on<RoomResumingEvent>((_) {
          if (!mounted) return;
          setState(() => _statusText = 'Restoring connection…');
        })
        ..on<RoomReconnectedEvent>((_) {
          if (!mounted) return;
          setState(() => _statusText = 'Connected');
        });
      _ringTimer?.cancel();
      _callStatePollTimer?.cancel();
      _callStatePollTimer = null;
      _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _durationSeconds++);
      });
      if (_supportsSystemCalls) {
        try {
          await FlutterCallkitIncoming.setCallConnected(widget.callId);
        } catch (error) {
          debugPrint('HolagramX could not update native call state: $error');
        }
      }
      // CallKit may update Android's communication state. Re-apply the route
      // once more after it has marked the call as connected.
      await _applyAudioRoute(_speakerEnabled, phase: 'after-callkit');
      setState(() {
        _connected = true;
        _connecting = false;
        _cameraEnabled = !_isVideo || cameraReady;
        _statusText = cameraReady ? 'Connected' : 'Connected · camera unavailable';
      });
    } catch (error) {
      try {
        await room?.disconnect();
      } catch (disconnectError) {
        debugPrint('HolagramX connection cleanup failed: $disconnectError');
      }
      if (!mounted) return;
      setState(() {
        _connecting = false;
        _errorText = error.toString();
        _statusText = 'Connection interrupted';
      });
    }
  }

  void _onRoomChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _toggleMicrophone() async {
    final room = _room;
    final participant = room?.localParticipant;
    if (participant == null) return;
    final next = !_microphoneEnabled;
    try {
      await participant.setMicrophoneEnabled(next);
      if (mounted) setState(() => _microphoneEnabled = next);
    } catch (error) {
      _showMessage('Microphone could not be changed: $error');
    }
  }

  Future<void> _toggleCamera() async {
    final room = _room;
    final participant = room?.localParticipant;
    if (participant == null || !_isVideo) return;
    final next = !_cameraEnabled;
    try {
      await participant.setCameraEnabled(next);
      if (mounted) setState(() => _cameraEnabled = next);
    } catch (error) {
      _showMessage('Camera could not be changed: $error');
    }
  }

  Future<void> _applyAudioRoute(bool speaker, {required String phase}) async {
    if (kIsWeb || !AudioManager.instance.canSwitchSpeakerphone) return;

    try {
      // On Android an external headset normally takes priority. Force the
      // speaker only when the user explicitly selects Speaker; false returns
      // to the system's normal communication route (earpiece when no headset
      // is connected).
      await AudioManager.instance.setSpeakerOutputPreferred(
        speaker,
        force: speaker,
      );
      debugPrint(
        'HolagramX audio route [$phase]: requested=${speaker ? 'speaker' : 'earpiece'}, '
        'preferred=${AudioManager.instance.isSpeakerOutputPreferred}, '
        'forced=${AudioManager.instance.isSpeakerOutputForced}',
      );
    } catch (error) {
      // Audio routing is best-effort and must never tear down a working call.
      debugPrint('HolagramX audio route [$phase] failed: $error');
    }
  }

  Future<void> _toggleSpeaker() async {
    if (_speakerRouteChanging || _ending) return;

    _speakerRouteChanging = true;
    final next = !_speakerEnabled;
    try {
      await _applyAudioRoute(next, phase: 'user-toggle');
      if (mounted) {
        setState(() {
          _speakerEnabled = AudioManager.instance.canSwitchSpeakerphone
              ? AudioManager.instance.isSpeakerOutputPreferred
              : next;
        });
      }
    } catch (error) {
      _showMessage('Audio output could not be changed: $error');
    } finally {
      _speakerRouteChanging = false;
    }
  }

  Future<void> _finishCall({bool cancel = false}) async {
    if (_ending) return;
    _ending = true;

    // Stop local timers and remove the call UI immediately. Server status,
    // LiveKit disconnect and native CallKit cleanup run in parallel so slow
    // network/native teardown cannot keep the user waiting on this screen.
    _ringTimer?.cancel();
    _callStatePollTimer?.cancel();
    _callStatePollTimer = null;
    _durationTimer?.cancel();

    final Future<void> serverEnd = () async {
      try {
        if (widget.isGroupCall) {
          if (widget.isGroupCallOwner) {
            await _repository.endGroupCall(widget.callId);
          } else {
            await _repository.leaveGroupCall(widget.callId);
          }
        } else if (cancel && widget.isOutgoing) {
          await _repository.cancelCall(widget.callId);
        } else {
          await _repository.endCall(widget.callId);
        }
      } catch (error) {
        debugPrint('HolagramX could not update call status: $error');
      }
    }();

    final localCleanup = _closeRoom();
    final nativeCleanup = _supportsSystemCalls
        ? FlutterCallkitIncoming.endCall(widget.callId).catchError((Object error) {
            debugPrint('HolagramX native call cleanup failed: $error');
          })
        : Future<void>.value();

    CallCoordinator.instance.clearActiveCall(widget.callId);
    _popCallRoute();

    // Keep the in-flight operations alive after the route is gone.
    unawaited(() async {
      await Future.wait<void>([serverEnd, localCleanup, nativeCleanup]);
    }());
  }

  void _finishFromRemote(String status) {
    if (_ending) return;
    _ending = true;
    _ringTimer?.cancel();
    _durationTimer?.cancel();
    final message = switch (status) {
      'rejected' => 'Call declined',
      'missed' => 'Missed call',
      'cancelled' => 'Call cancelled',
      _ => 'Call ended',
    };
    CallCoordinator.instance.clearActiveCall(widget.callId);
    unawaited(_closeRoom());
    if (_supportsSystemCalls) {
      unawaited(FlutterCallkitIncoming.endCall(widget.callId).catchError((Object error) {
        debugPrint('HolagramX native call cleanup failed: $error');
      }));
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
    _popCallRoute();
  }

  void _popCallRoute() {
    final navigator = CallCoordinator.navigatorKey.currentState;
    if (navigator == null || !navigator.mounted) return;
    final callRouteName = '/call/${widget.callId}';
    navigator.popUntil((route) => route.settings.name == callRouteName);
    if (navigator.canPop()) navigator.pop();
  }

  Future<void> _minimizeCall() async {
    final builder = CallCoordinator.instance.browsePageBuilder;
    if (builder == null) {
      _showMessage('Navigation is not ready yet.');
      return;
    }
    CallCoordinator.instance.setCallMinimized(widget.callId, true);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: '/call-browser/${widget.callId}'),
        builder: (_) => builder(),
      ),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _subscribedRoute) {
      if (_subscribedRoute != null) {
        CallCoordinator.routeObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      CallCoordinator.routeObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    CallCoordinator.instance.setCallMinimized(widget.callId, true);
  }

  @override
  void didPopNext() {
    CallCoordinator.instance.setCallMinimized(widget.callId, false);
    if (_connected && !_ending) {
      unawaited(_applyAudioRoute(_speakerEnabled, phase: 'return-to-call'));
    }
  }

  Future<void> _closeRoom() async {
    _ringTimer?.cancel();
    _callStatePollTimer?.cancel();
    _callStatePollTimer = null;
    _durationTimer?.cancel();
    final room = _room;
    _room = null;
    if (room != null) {
      room.removeListener(_onRoomChanged);
      try {
        await _roomEvents?.dispose();
      } catch (error) {
        debugPrint('HolagramX call event listener cleanup failed: $error');
      }
      _roomEvents = null;
      try {
        await room.disconnect();
      } catch (error) {
        debugPrint('HolagramX room disconnect failed: $error');
      }
    }
    try {
      await _callChannel?.unsubscribe();
    } catch (error) {
      debugPrint('HolagramX call channel cleanup failed: $error');
    }
    _callChannel = null;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  String get _formattedDuration {
    final minutes = (_durationSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (_durationSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Widget _avatar({double radius = 54}) {
    return CircleAvatar(
      radius: radius,
      backgroundColor: AppColors.surfaceLight,
      backgroundImage: widget.peerAvatarUrl == null || widget.peerAvatarUrl!.isEmpty
          ? null
          : MediaCache.imageProvider(widget.peerAvatarUrl!, scope: 'avatar'),
      child: widget.peerAvatarUrl == null || widget.peerAvatarUrl!.isEmpty
          ? Text(
              widget.peerName.isEmpty ? '?' : widget.peerName[0].toUpperCase(),
              style: TextStyle(
                color: AppColors.mint,
                fontSize: radius * .7,
                fontWeight: FontWeight.w700,
              ),
            )
          : null,
    );
  }

  Participant? get _remoteParticipant {
    final participants = _room?.remoteParticipants.values;
    if (participants == null || participants.isEmpty) return null;
    return participants.first;
  }

  Widget _buildGroupStage() {
    final local = _room?.localParticipant;
    final remotes = _room?.remoteParticipants.values.toList() ?? <Participant>[];
    final participants = <Participant>[
      ?local,
      ...remotes,
    ];

    if (_isVideo && _connected) {
      if (participants.isEmpty) {
        return const Center(
          child: Text('Waiting for group members…', style: TextStyle(color: AppColors.muted)),
        );
      }
      return GridView.builder(
        padding: const EdgeInsets.fromLTRB(12, 100, 12, 145),
        itemCount: participants.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: .82,
        ),
        itemBuilder: (context, index) {
          final participant = participants[index];
          return ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ColoredBox(
                  color: AppColors.surface,
                  child: ParticipantVideo(participant: participant),
                ),
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: 8,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .55),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      child: Text(
                        participant.identity,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 11),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 100, 24, 150),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.groups_rounded, color: AppColors.mint, size: 72),
            const SizedBox(height: 18),
            Text(
              widget.peerName,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.ivory, fontSize: 25, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              _connected ? '$_formattedDuration · ${participants.length} connected' : _statusText,
              style: const TextStyle(color: AppColors.muted, fontSize: 14),
            ),
            const SizedBox(height: 22),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 14,
              runSpacing: 14,
              children: [
                for (final participant in participants)
                  CircleAvatar(
                    radius: 25,
                    backgroundColor: AppColors.surfaceLight,
                    child: Text(
                      participant.identity.isEmpty ? '?' : participant.identity[0].toUpperCase(),
                      style: const TextStyle(color: AppColors.mint, fontWeight: FontWeight.w700),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final remote = _remoteParticipant;
    final local = _room?.localParticipant;
    final showVideo = _isVideo && _connected;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_minimizeCall());
      },
      child: Scaffold(
        backgroundColor: AppColors.backgroundDeep,
        body: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF1C3026), Color(0xFF101512), Color(0xFF080B09)],
                ),
              ),
              child: widget.isGroupCall
                  ? _buildGroupStage()
                  : showVideo && remote != null
                      ? ParticipantVideo(participant: remote)
                      : Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: AppColors.mint.withValues(alpha: .45), width: 1.4),
                              boxShadow: [
                                BoxShadow(
                                  color: AppColors.mint.withValues(alpha: .12),
                                  blurRadius: 45,
                                  spreadRadius: 14,
                                ),
                              ],
                            ),
                            child: _avatar(radius: 68),
                          ),
                          const SizedBox(height: 24),
                          Text(
                            widget.peerName,
                            style: const TextStyle(color: AppColors.ivory, fontSize: 25, fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 9),
                          Text(
                            _connected
                                ? (_statusText == 'Connected' ? _formattedDuration : _statusText)
                                : _statusText,
                            style: const TextStyle(color: AppColors.muted, fontSize: 14),
                          ),
                          if (_errorText != null) ...[
                            const SizedBox(height: 16),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 28),
                              child: Text(
                                _errorText!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppColors.warning, fontSize: 12),
                              ),
                            ),
                            if (!_connected && !_connecting)
                              TextButton.icon(
                                onPressed: _joinAsCaller,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry connection'),
                              ),
                          ],
                        ],
                      ),
                    ),
            ),
            if (!widget.isGroupCall && showVideo && local != null && _cameraEnabled)
              Positioned(
                top: MediaQuery.of(context).padding.top + 18,
                right: 18,
                width: 112,
                height: 158,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: DecoratedBox(
                    decoration: const BoxDecoration(color: AppColors.surface),
                    child: ParticipantVideo(participant: local),
                  ),
                ),
              ),
            SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _glassIcon(Icons.keyboard_arrow_down_rounded, _minimizeCall),
                      Column(
                        children: [
                          Text(
                            _isVideo ? 'HOLOGRAMX VIDEO' : 'HOLOGRAMX VOICE',
                            style: const TextStyle(color: AppColors.mint, fontSize: 10, letterSpacing: 2.2, fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            _connected
                                ? (_statusText == 'Connected' ? _formattedDuration : _statusText.toUpperCase())
                                : (_connecting ? 'ESTABLISHING LINK' : 'SECURE CALL'),
                            style: const TextStyle(color: AppColors.ivory, fontSize: 12, letterSpacing: 1.1),
                          ),
                        ],
                      ),
                      _glassIcon(Icons.more_horiz, () => _showMessage('More call options will be added here.')),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.of(context).padding.bottom + 24,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!_connected && _errorText == null)
                    const Padding(
                      padding: EdgeInsets.only(bottom: 20),
                      child: SizedBox(
                        width: 26,
                        height: 26,
                        child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.mint),
                      ),
                    ),
                  Container(
                    margin: const EdgeInsets.symmetric(horizontal: 24),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: .34),
                      borderRadius: BorderRadius.circular(30),
                      border: Border.all(color: Colors.white.withValues(alpha: .09)),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .24), blurRadius: 28)],
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        _control(
                          icon: _microphoneEnabled ? Icons.mic_rounded : Icons.mic_off_rounded,
                          label: _microphoneEnabled ? 'Mute' : 'Unmute',
                          selected: !_microphoneEnabled,
                          onPressed: _toggleMicrophone,
                        ),
                        if (_isVideo)
                          _control(
                            icon: _cameraEnabled ? Icons.videocam_rounded : Icons.videocam_off_rounded,
                            label: 'Camera',
                            selected: !_cameraEnabled,
                            onPressed: _toggleCamera,
                          ),
                        _control(
                          icon: _speakerEnabled ? Icons.volume_up_rounded : Icons.hearing_rounded,
                          label: _speakerEnabled ? 'Speaker' : 'Earpiece',
                          selected: _speakerEnabled,
                          onPressed: _toggleSpeaker,
                        ),
                        _control(
                          icon: Icons.call_end_rounded,
                          label: 'End',
                          selected: true,
                          destructive: true,
                          onPressed: () => _finishCall(cancel: !_connected),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _glassIcon(IconData icon, VoidCallback onPressed) {
    return IconButton.filledTonal(
      onPressed: onPressed,
      style: IconButton.styleFrom(
        backgroundColor: Colors.white.withValues(alpha: .08),
        foregroundColor: AppColors.ivory,
      ),
      icon: Icon(icon),
    );
  }

  Widget _control({
    required IconData icon,
    required String label,
    required VoidCallback onPressed,
    bool selected = false,
    bool destructive = false,
  }) {
    final color = destructive
        ? AppColors.error
        : selected
            ? AppColors.mint
            : AppColors.ivory;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton.filledTonal(
          onPressed: onPressed,
          iconSize: 25,
          style: IconButton.styleFrom(
            minimumSize: const Size(54, 54),
            backgroundColor: destructive
                ? AppColors.error
                : selected
                    ? AppColors.mint.withValues(alpha: .17)
                    : Colors.white.withValues(alpha: .08),
            foregroundColor: destructive ? Colors.white : color,
          ),
          icon: Icon(icon),
        ),
        const SizedBox(height: 7),
        Text(label, style: const TextStyle(color: AppColors.muted, fontSize: 10)),
      ],
    );
  }

  @override
  void dispose() {
    CallCoordinator.routeObserver.unsubscribe(this);
    _ringTimer?.cancel();
    _callStatePollTimer?.cancel();
    _durationTimer?.cancel();
    final room = _room;
    if (room != null) {
      room.removeListener(_onRoomChanged);
      final listener = _roomEvents;
      _roomEvents = null;
      if (listener != null) {
        unawaited(listener.dispose().then<void>(
          (_) {},
          onError: (Object error) => debugPrint('HolagramX call listener cleanup failed: $error'),
        ));
      }
      unawaited(room.disconnect().catchError((Object error) {
        debugPrint('HolagramX room cleanup failed: $error');
      }));
    }
    unawaited(_callChannel?.unsubscribe());
    super.dispose();
  }
}

class ParticipantVideo extends StatefulWidget {
  final Participant participant;

  const ParticipantVideo({super.key, required this.participant});

  @override
  State<ParticipantVideo> createState() => _ParticipantVideoState();
}

class _ParticipantVideoState extends State<ParticipantVideo> {
  VideoTrack? _track;

  @override
  void initState() {
    super.initState();
    widget.participant.addListener(_refreshTrack);
    _refreshTrack();
  }

  @override
  void didUpdateWidget(covariant ParticipantVideo oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.participant != widget.participant) {
      oldWidget.participant.removeListener(_refreshTrack);
      widget.participant.addListener(_refreshTrack);
      _refreshTrack();
    }
  }

  void _refreshTrack() {
    final videos = widget.participant.videoTrackPublications.where((publication) {
      final isAvailable = widget.participant is LocalParticipant || publication.subscribed;
      return isAvailable && !publication.muted;
    });
    final publication = videos.isEmpty ? null : videos.first;
    final Track? candidate = publication?.track;
    final VideoTrack? next = candidate is VideoTrack ? candidate : null;
    if (mounted && _track != next) setState(() => _track = next);
  }

  @override
  Widget build(BuildContext context) {
    final track = _track;
    if (track == null) {
      return const ColoredBox(color: AppColors.backgroundDeep);
    }
    return VideoTrackRenderer(track, fit: VideoViewFit.cover);
  }

  @override
  void dispose() {
    widget.participant.removeListener(_refreshTrack);
    super.dispose();
  }
}
