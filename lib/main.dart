import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/database/app_database.dart';
import 'features/calls/data/services/call_coordinator.dart';
import 'features/calls/presentation/widgets/incoming_call_overlay.dart';
import 'features/calls/presentation/widgets/active_call_banner.dart';
import 'core/services/push_notifications.dart';
import 'core/routing/main_navigation.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/screens/login_page.dart';
import 'features/auth/presentation/screens/password_recovery_page.dart';
import 'shared/widgets/app_update_gate.dart';

/// استقبال الإشعارات عندما يكون التطبيق بالخلفية أو مغلقاً.
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await Firebase.initializeApp();
  await CallCoordinator.showIncomingFromBackground(message.data);
  debugPrint('HolagramX: Background notification received');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  if (supabaseUrl.isEmpty || supabasePublishableKey.isEmpty) {
    runApp(const _ConfigErrorApp());
    return;
  }

  if (!kIsWeb) {
    await Firebase.initializeApp();

    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  }

  await Supabase.initialize(
    url: supabaseUrl,
    publishableKey: supabasePublishableKey,
  );

  if (!kIsWeb) {
    try {
      await LiveKitClient.initialize();
    } catch (error) {
      debugPrint('HolagramX LiveKit initialization warning: $error');
    }
  }
  final database = AppDatabase();

  // Build MaterialApp first so CallCoordinator can safely restore an accepted
  // system call through the root Navigator after a cold launch.
  runApp(HolagramX(database: database));
  unawaited(CallCoordinator.instance.initialize());

  if (!kIsWeb) {
    unawaited(_configureNotifications());
  }
}

/// إعداد استقبال الإشعارات وتسجيل الجهاز.
Future<void> _configureNotifications() async {
  try {
    final messaging = FirebaseMessaging.instance;

    await messaging.requestPermission(alert: true, badge: true, sound: true);
    // Needed so incoming calls can use Android's full-screen call UI on
    // devices running Android 14 or later.
    await CallCoordinator.instance.requestFullScreenCallPermission();

    // الاستماع إلى FID قبل تسجيل الجهاز.
    messaging.onRegistered.listen((String installationId) {
      PushNotifications.installationId = installationId;

      debugPrint('HolagramX: Firebase installation registered');

      unawaited(PushNotifications.saveForCurrentUser());
    });

    await messaging.register();

    FirebaseMessaging.onMessage.listen((message) {
      debugPrint('HolagramX: Foreground message received');
      debugPrint('Title: ${message.notification?.title}');
      debugPrint('Body: ${message.notification?.body}');
      unawaited(CallCoordinator.instance.handleForegroundRemoteMessage(message.data));
    });

    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      debugPrint('HolagramX: Notification opened');
      PushNotifications.handleMessageTap(message);
      unawaited(CallCoordinator.instance.handleForegroundRemoteMessage(message.data));
    });

    final initialMessage = await messaging.getInitialMessage();

    if (initialMessage != null) {
      debugPrint('HolagramX: App opened from notification');
      PushNotifications.handleMessageTap(initialMessage);
      unawaited(CallCoordinator.instance.handleForegroundRemoteMessage(initialMessage.data));
    }
  } catch (e, stackTrace) {
    debugPrint('HolagramX notification error: $e');
    debugPrintStack(stackTrace: stackTrace);
  }
}

class HolagramX extends StatefulWidget {
  final AppDatabase database;

  const HolagramX({super.key, required this.database});

  @override
  State<HolagramX> createState() => _HolagramXState();
}

class _HolagramXState extends State<HolagramX> {
  late final StreamSubscription<AuthState> _authSubscription;
  bool _isPasswordRecovery = false;

  @override
  void initState() {
    super.initState();

    _authSubscription =
        Supabase.instance.client.auth.onAuthStateChange.listen((state) {
      if (!mounted) return;

      if (state.event == AuthChangeEvent.passwordRecovery) {
        setState(() => _isPasswordRecovery = true);
        return;
      }

      if (state.event == AuthChangeEvent.signedOut) {
        setState(() => _isPasswordRecovery = false);
        return;
      }

      if (state.event == AuthChangeEvent.signedIn ||
          state.event == AuthChangeEvent.tokenRefreshed) {
        setState(() => _isPasswordRecovery = false);
        unawaited(PushNotifications.saveForCurrentUser());
        return;
      }

      if (state.event == AuthChangeEvent.userUpdated) {
        setState(() => _isPasswordRecovery = false);
      }
    });

    if (Supabase.instance.client.auth.currentSession != null) {
      unawaited(PushNotifications.saveForCurrentUser());
    }
  }

  @override
  void dispose() {
    unawaited(_authSubscription.cancel());
    widget.database.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: CallCoordinator.navigatorKey,
      navigatorObservers: [CallCoordinator.routeObserver],
      debugShowCheckedModeBanner: false,
      title: 'HolagramX',
      theme: AppTheme.darkTheme,
      builder: (context, child) => Stack(
        fit: StackFit.expand,
        children: [
          child ?? const SizedBox.shrink(),
          const Positioned.fill(child: IncomingCallOverlay()),
          const Positioned(top: 0, left: 0, right: 0, child: ActiveCallBanner()),
        ],
      ),
      home: AppUpdateGate(
        child: StreamBuilder<AuthState>(
          stream: Supabase.instance.client.auth.onAuthStateChange,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const LoginPage();
            }

            if (_isPasswordRecovery) {
              return const PasswordRecoveryPage();
            }

            final session = Supabase.instance.client.auth.currentSession;

            if (session == null) {
              return const LoginPage();
            }

            return MainNavigation(
              key: ValueKey(session.user.id),
              database: widget.database,
            );
          },
        ),
      ),
    );
  }
}

/// Shown when Supabase configuration is missing.
class _ConfigErrorApp extends StatelessWidget {
  const _ConfigErrorApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'HolagramX',
      theme: AppTheme.darkTheme,
      home: const Scaffold(
        body: Center(
          child: Padding(
            padding: EdgeInsets.all(28),
            child: Text(
              'Supabase is not configured.\n\n'
              'Run the app with:\n'
              '--dart-define-from-file=env.json\n\n'
              'or pass SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY '
              'with --dart-define.',
              textAlign: TextAlign.center,
              style: TextStyle(height: 1.5),
            ),
          ),
        ),
      ),
    );
  }
}
