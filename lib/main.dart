import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'core/database/app_database.dart';
import 'core/routing/main_navigation.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/screens/login_page.dart';
import 'features/auth/presentation/screens/password_recovery_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  const supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  if (supabaseUrl.isEmpty || supabasePublishableKey.isEmpty) {
    throw StateError(
      'Supabase configuration is missing. '
      'Provide SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY.',
    );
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
      home: StreamBuilder<AuthState>(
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
    );
  }
}
