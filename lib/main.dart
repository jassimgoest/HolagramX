import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/database/app_database.dart';
import 'core/services/push_notifications.dart';
import 'core/routing/main_navigation.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/screens/login_page.dart';
import 'features/auth/presentation/screens/password_recovery_page.dart';
import 'shared/widgets/app_update_gate.dart';

/// استقبال الإشعارات عندما يكون التطبيق بالخلفية أو مغلقاً.
@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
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

  final database = AppDatabase();

  runApp(HolagramX(database: database));

  if (!kIsWeb) {
    unawaited(_configureNotifications());
  }
}

/// إعداد استقبال الإشعارات وتسجيل الجهاز.
Future<void> _configureNotifications() async {
  try {
    final messaging = FirebaseMessaging.instance;

    await messaging.requestPermission(alert: true, badge: true, sound: true);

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
    });

    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      debugPrint('HolagramX: Notification opened');
      PushNotifications.handleMessageTap(message);
    });

    final initialMessage = await messaging.getInitialMessage();

    if (initialMessage != null) {
      debugPrint('HolagramX: App opened from notification');
      PushNotifications.handleMessageTap(initialMessage);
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
      debugShowCheckedModeBanner: false,
      title: 'HolagramX',
      theme: AppTheme.darkTheme,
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
