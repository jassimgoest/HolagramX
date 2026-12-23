import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/database/app_database.dart';
import 'core/routing/main_navigation.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/screens/login_page.dart';
import 'features/auth/presentation/screens/password_recovery_page.dart';
import 'shared/widgets/app_update_gate.dart';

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

  await Supabase.initialize(
    url: supabaseUrl,
    publishableKey: supabasePublishableKey,
  );

  final database = AppDatabase();

  runApp(HolagramX(database: database));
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
    _authSubscription = Supabase.instance.client.auth.onAuthStateChange.listen((
      state,
    ) {
      if (!mounted) return;
      if (state.event == AuthChangeEvent.passwordRecovery) {
        setState(() => _isPasswordRecovery = true);
      } else if (state.event == AuthChangeEvent.userUpdated) {
        setState(() => _isPasswordRecovery = false);
      }
    });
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

/// Shown instead of a blank screen when the Supabase keys were not provided.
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
