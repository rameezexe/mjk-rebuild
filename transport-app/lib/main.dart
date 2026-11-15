import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'core/api_client.dart';
import 'core/auth.dart';
import 'core/local_cache.dart';
import 'core/location.dart';
import 'core/update_check.dart';
import 'screens/auth_screens.dart';
import 'screens/home_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await LocalCache.instance.init();
  runApp(const MjkTransportApp());
}

class MjkTransportApp extends StatelessWidget {
  const MjkTransportApp({super.key});

  @override
  Widget build(BuildContext context) {
    final api = ApiClient();

    return MultiProvider(
      providers: [
        Provider<ApiClient>.value(value: api),
        ChangeNotifierProvider(create: (_) => AuthController(api)..restore()),
        ChangeNotifierProvider(create: (_) => LocationService(api)),
      ],
      child: MaterialApp(
        title: 'MJK Transport',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        navigatorObservers: [homeRouteObserver],
        home: const _Root(),
      ),
    );
  }
}

class _Root extends StatefulWidget {
  const _Root();

  @override
  State<_Root> createState() => _RootState();
}

class _RootState extends State<_Root> {
  AuthStatus? _lastStatus;

  @override
  void initState() {
    super.initState();
    // Check once on launch; a sideloaded APK has no other way to learn a newer
    // build exists. Never blocks — failures are swallowed inside the check.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !const bool.fromEnvironment('UI_PREVIEW')) {
        promptUpdateIfAvailable(context);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthController>();

    // A session that expires mid-collection leaves the rider several screens
    // deep. Swapping this root for the sign-in screen would happen *under*
    // those screens, out of sight, so clear them away. The draft is on disk
    // and is offered back after signing in.
    if (auth.status == AuthStatus.signedOut &&
        _lastStatus == AuthStatus.signedIn) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
      });
    }
    _lastStatus = auth.status;

    return switch (auth.status) {
      AuthStatus.unknown => const Scaffold(
        body: Center(child: CircularProgressIndicator(color: AppColors.accent)),
      ),
      AuthStatus.signedOut => const SignInScreen(),
      AuthStatus.pendingApproval => const PendingApprovalScreen(),
      AuthStatus.signedIn => const HomeScreen(),
    };
  }
}
