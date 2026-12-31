import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Where a tapped notification should take the user.
class PushRoute {
  final String type;
  final String? conversationId;
  final String? groupId;

  const PushRoute({required this.type, this.conversationId, this.groupId});
}

/// What the notification check found.
class PushCheckResult {
  final bool ok;
  final String message;

  const PushCheckResult({required this.ok, required this.message});
}

/// Registers this phone for push notifications and reacts when one is tapped.
class PushNotifications {
  PushNotifications._();

  /// Firebase Installation ID of this app install (set by the FCM listener).
  static String? installationId;

  /// A notification the user tapped; the navigation shell opens it.
  static final ValueNotifier<PushRoute?> pendingRoute =
      ValueNotifier<PushRoute?>(null);

  static SupabaseClient get _client => Supabase.instance.client;

  /// Links this device to the signed-in account. A phone used by two accounts
  /// moves to the one that is logged in now. Returns true when saved.
  static Future<bool> saveForCurrentUser() async {
    final id = installationId;
    final user = _client.auth.currentUser;

    if (id == null || user == null) return false;

    try {
      await _client.rpc(
        'register_device',
        params: {
          'p_installation_id': id,
          'p_platform': defaultTargetPlatform.name,
        },
      );
      return true;
    } catch (e) {
      // Do not fall back to a table upsert: the migration intentionally
      // removes direct INSERT/UPDATE privileges and registration must go
      // through the ownership-aware RPC.
      debugPrint('HolagramX: register_device failed: $e');
      return false;
    }
  }

  /// Call just before signing out, so this phone stops getting the account's
  /// notifications.
  static Future<void> unregisterCurrentDevice() async {
    final id = installationId;
    if (id == null || _client.auth.currentUser == null) return;

    try {
      await _client.rpc('unregister_device', params: {'p_installation_id': id});
    } catch (e) {
      try {
        await _client
            .from('device_installations')
            .delete()
            .eq('installation_id', id)
            .eq('user_id', _client.auth.currentUser!.id);
      } catch (error) {
        debugPrint('HolagramX: could not unregister this device: $error');
      }
    }
  }

  static void handleMessageTap(RemoteMessage message) {
    final type = message.data['type'];
    if (type != 'direct_message' && type != 'group_message') return;

    pendingRoute.value = PushRoute(
      type: type,
      conversationId: message.data['conversation_id'],
      groupId: message.data['group_id'],
    );
  }

  /// "Allowed", "Blocked", ... for the notification permission.
  static Future<PushCheckResult> checkPermission() async {
    try {
      final settings = await FirebaseMessaging.instance
          .getNotificationSettings();

      switch (settings.authorizationStatus) {
        case AuthorizationStatus.deniedPermanently:
          return const PushCheckResult(ok: false, message: 'Permanently denied. Change this in the phone settings.');
        case AuthorizationStatus.authorized:
        case AuthorizationStatus.provisional:
          return const PushCheckResult(ok: true, message: 'Allowed');
        case AuthorizationStatus.denied:
          return const PushCheckResult(
            ok: false,
            message: 'Blocked. Allow notifications for HolagramX in the phone settings.',
          );
        case AuthorizationStatus.notDetermined:
          return const PushCheckResult(
            ok: false,
            message:
                'Not asked yet. Open the app again and accept the question.',
          );
      }
    } catch (e) {
      return PushCheckResult(ok: false, message: 'Could not read it: $e');
    }
  }

  static PushCheckResult checkInstallation() {
    final id = installationId;

    if (id == null) {
      return const PushCheckResult(
        ok: false,
        message: 'Not registered with Firebase yet. Check the internet and try again.',
      );
    }

    return PushCheckResult(
      ok: true,
      message: 'Registered (${id.length > 6 ? id.substring(0, 6) : id}…)',
    );
  }

  /// Is this device stored on the server for the signed-in account?
  static Future<PushCheckResult> checkSavedOnServer() async {
    final id = installationId;

    if (id == null) {
      return const PushCheckResult(ok: false, message: 'No device id yet.');
    }

    try {
      final saved = await saveForCurrentUser();
      if (!saved) {
        return const PushCheckResult(
          ok: false,
          message: 'Could not register this device. Check the SQL migration and Supabase logs.',
        );
      }

      final userId = _client.auth.currentUser?.id;
      if (userId == null) {
        return const PushCheckResult(ok: false, message: 'No signed-in account.');
      }

      final row = await _client
          .from('device_installations')
          .select('installation_id, user_id')
          .eq('installation_id', id)
          .maybeSingle();

      if (row == null) {
        return const PushCheckResult(
          ok: false,
          message: 'Not saved. Run the 20261227 SQL migration in Supabase.',
        );
      }
      if (row['user_id'] != userId) {
        return const PushCheckResult(
          ok: false,
          message: 'The saved device belongs to a different account.',
        );
      }
      return const PushCheckResult(ok: true, message: 'Saved for this account');
    } catch (e) {
      return PushCheckResult(ok: false, message: 'Could not check: $e');
    }
  }

  /// Asks the server to send a test notification to this account's devices.
  ///
  /// With [delaySeconds] > 0 the answer comes back at once and the push is
  /// sent later, so the app can be closed before it arrives.
  static Future<PushCheckResult> sendTest({int delaySeconds = 0}) async {
    try {
      final response = await _client.functions.invoke(
        'send-message-notification',
        body: {'kind': 'test', 'delay_seconds': delaySeconds},
      );

      return _describeServerAnswer(response.data, delaySeconds: delaySeconds);
    } on FunctionException catch (e) {
      final details = e.details;
      final text = details is Map
          ? _describeServerAnswer(details, delaySeconds: delaySeconds).message
          : '${e.status}: $details';

      return PushCheckResult(
        ok: false,
        message: 'Server answered ${e.status}. $text',
      );
    } catch (e) {
      return PushCheckResult(
        ok: false,
        message: 'Could not reach the server: $e',
      );
    }
  }

  static PushCheckResult _describeServerAnswer(
    dynamic data, {
    required int delaySeconds,
  }) {
    if (data is! Map) {
      return PushCheckResult(ok: false, message: 'Unexpected answer: $data');
    }

    if (data['scheduled'] == true) {
      return PushCheckResult(
        ok: true,
        message:
            'Scheduled for ${data['devices']} device(s). Close the app now; '
            'the notification arrives in about $delaySeconds seconds.',
      );
    }

    final reason = data['reason'];
    if (reason != null) {
      return PushCheckResult(
        ok: false,
        message: '$reason (the account has no saved device).',
      );
    }

    final sent = (data['sent'] as num?)?.toInt() ?? 0;
    final devices = (data['devices'] as num?)?.toInt() ?? 0;
    final errors = data['errors'];

    if (sent > 0) {
      return PushCheckResult(
        ok: true,
        message: 'Firebase accepted $sent of $devices device(s).',
      );
    }

    final buffer = StringBuffer();

    if (data['error'] != null) buffer.write('${data['error']} ');

    if (errors is List && errors.isNotEmpty) {
      final first = errors.first;
      if (first is Map) {
        buffer.write(
          'Firebase said ${first['status']} ${first['code']}: ${first['detail']}',
        );
      }
    }

    return PushCheckResult(
      ok: false,
      message: buffer.isEmpty ? 'No notification was sent.' : buffer.toString(),
    );
  }
}
