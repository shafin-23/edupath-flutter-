import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/providers.dart';
import 'core/router/app_router.dart';
import 'core/sync/sync_models.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/presentation/auth_controller.dart';

/// Root widget wiring theme, router, app-resume sync triggers, and global
/// sync rejection notices.
class EduPathApp extends ConsumerStatefulWidget {
  const EduPathApp({super.key});

  @override
  ConsumerState<EduPathApp> createState() => _EduPathAppState();
}

class _EduPathAppState extends ConsumerState<EduPathApp>
    with WidgetsBindingObserver {
  final _scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final auth = ref.read(authControllerProvider);
      if (auth.isAuthenticated) {
        // Reconnect realtime updates and pull any server changes on resume.
        ref.read(wsClientProvider).connect();
        ref.read(syncControllerProvider.notifier).syncNow();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final router = ref.watch(appRouterProvider);

    ref.listen<SyncState>(syncControllerProvider, (prev, next) {
      final msg = next.lastRejectedMessage;
      if (msg != null && msg != prev?.lastRejectedMessage) {
        _scaffoldMessengerKey.currentState?.showSnackBar(
          SnackBar(content: Text(msg)),
        );
      }
    });

    return MaterialApp.router(
      title: 'EduPath',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _scaffoldMessengerKey,
      theme: AppTheme.light(),
      routerConfig: router,
    );
  }
}
