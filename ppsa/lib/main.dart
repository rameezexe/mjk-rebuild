import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/api_client.dart';
import 'core/auth.dart';
import 'screens/auth_screens.dart';
import 'screens/home_shell.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MjkApp());
}

class MjkApp extends StatelessWidget {
  const MjkApp({super.key});

  @override
  Widget build(BuildContext context) {
    final api = ApiClient();

    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider(create: (_) => AuthController(api)..restore()),
      ],
      child: MaterialApp(
        title: 'MJK Field',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: const _Root(),
      ),
    );
  }
}

class _Root extends StatelessWidget {
  const _Root();

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();

    return switch (auth.status) {
      AuthStatus.unknown => const Scaffold(
          body: Center(child: CircularProgressIndicator(color: AppColors.accent)),
        ),
      AuthStatus.signedOut => const SignInScreen(),
      AuthStatus.pendingApproval => const PendingApprovalScreen(),
      AuthStatus.signedIn => const HomeShell(),
    };
  }
}
