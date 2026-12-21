import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'api/app_scope.dart';
import 'api/profile_photo_cache.dart';
import 'api/background_notification_service.dart';
import 'api/global_notification_poller.dart';
import 'api/local_notification_service.dart';
import 'api/push_service.dart';
import 'api/session.dart';
import 'api/ticketing_repository.dart';
import 'theme/app_fonts.dart';
import 'theme/app_theme.dart';
import 'screens/splash_screen.dart';
import 'widgets/settings_extra.dart' show kDarkMode;
import 'widgets/dashboard_sheets.dart' show appToast;

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Enable edge-to-edge mode for the entire app
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.edgeToEdge,
  );

  // Make status bar and navigation bar transparent
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,

      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );

  await LocalNotificationService.init();
  await BackgroundNotificationService.init();

  TicketingRepository.onApiCall = (msg, {isError = false}) {
    final ctx = navigatorKey.currentContext;
    if (ctx != null) {
      appToast(ctx, msg, isError: isError, isSuccess: !isError);
    }
  };

  final session = Session();
  await session.load();
  // The profile photo, read from the phone before the first frame.
  final photo = profilePhotoUrlOf(session.profile) ?? session.rememberedPhotoUrl;
  if (photo != null) await ProfilePhotoCache.warm(photo);
  await AppFonts.load();

  final services = AppServices(session);
  GlobalNotificationPoller.start(services);
  PushService.init(services); // not awaited: waits on APNs, which can lag launch

  runApp(AskEvaApp(services: services));
}

class AskEvaApp extends StatefulWidget {
  final AppServices services;

  const AskEvaApp({
    super.key,
    required this.services,
  });

  @override
  State<AskEvaApp> createState() => _AskEvaAppState();
}

class _AskEvaAppState extends State<AskEvaApp> {
  @override
  void initState() {
    super.initState();
    AppFonts.notifier.addListener(_onFontChanged);
  }

  @override
  void dispose() {
    AppFonts.notifier.removeListener(_onFontChanged);
    super.dispose();
  }

  void _onFontChanged() {
    // Rebuild all mounted elements across open routes, drawers, and sheets so
    // styles built via AppText.* switch font immediately on click.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      void visit(Element element) {
        element.markNeedsBuild();
        element.visitChildren(visit);
      }
      (context as Element).visitChildren(visit);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      services: widget.services,
      child: AnimatedBuilder(
        animation: Listenable.merge([kDarkMode, AppFonts.notifier]),
        builder: (_, _) {
          final dark = kDarkMode.value;
          SystemChrome.setSystemUIOverlayStyle(
            SystemUiOverlayStyle(
              statusBarColor: Colors.transparent,
              statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
              statusBarBrightness: dark ? Brightness.dark : Brightness.light,
              systemNavigationBarColor: Colors.transparent,
              systemNavigationBarDividerColor: Colors.transparent,
              systemNavigationBarIconBrightness: dark ? Brightness.light : Brightness.dark,
            ),
          );
          return MaterialApp(
            navigatorKey: navigatorKey,
            title: 'AskEva',
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light,
            darkTheme: AppTheme.dark,
            themeMode: dark ? ThemeMode.dark : ThemeMode.light,
            home: const SplashScreen(),
          );
        },
      ),
    );
  }
}