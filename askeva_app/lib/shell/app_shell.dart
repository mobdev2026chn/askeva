import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

import '../api/app_scope.dart';
import '../api/chat_notifier.dart';
import '../api/local_notification_service.dart';
import '../api/session.dart';
import '../theme/app_theme.dart';
import '../screens/dashboard_screen.dart';
import '../screens/leads_screen.dart';
import '../screens/chats_screen.dart';
import '../screens/catalog_orders_screen.dart';
import '../screens/payments_screen.dart';
import '../screens/compose_screen.dart';
import '../screens/reports_screen.dart';
import '../screens/appointments_screen.dart';
import '../screens/ticketing_screen.dart';
import '../screens/contacts_screen.dart';
import '../screens/profile_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/whatsapp_flows_screen.dart';
import '../screens/login_screen.dart';
import 'app_nav.dart';
import 'app_sidebar.dart';
import 'nav_access.dart';
import '../widgets/account_alerts.dart';
import '../widgets/conversation_launch.dart';
import '../widgets/dashboard_sheets.dart' show appToast, showLogoutDialog;
import '../widgets/password_dialogs.dart' show showSetNewPasswordDialog;
import '../widgets/settings_extra.dart' show SecurityScreen, consumeLegacyLocal2fa;

/// Root authenticated shell: a drawer + a body that swaps per route.
class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();
  AppRoute _route = AppRoute.dashboard;

  void _goTo(AppRoute r) {
    setState(() => _route = r);
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
  }

  void _toast(String msg) {
    appToast(context, msg);
  }

  @override
  void initState() {
    super.initState();
    // App-open push alert: low wallet balance (fires once after login if balance < 100).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _showAccountAlerts();
      // Pick up role / permission changes made on the web since last open.
      AppScope.of(context).auth.fetchUserRole().catchError((_) => <String, dynamic>{});
      // Phone notifications for incoming chat messages, on every screen.
      ChatNotifier.start(AppScope.of(context).session);
      // Tapped chat notifications open that chat, including the tap that
      // launched the app.
      LocalNotificationService.tapped.addListener(_openTappedChat);
      _openTappedChat();
      _checkPasswordAndSecurity();
    });
  }

  @override
  void dispose() {
    LocalNotificationService.tapped.removeListener(_openTappedChat);
    super.dispose();
  }

  void _openTappedChat() {
    final chat = ChatNotifier.chatFromPayload(LocalNotificationService.tapped.value);
    if (chat == null || !mounted) return;
    LocalNotificationService.tapped.value = null;
    if (!_canOpen(AppScope.of(context).session, AppRoute.chats)) return;
    final open = ChatNotifier.openConversation;
    if (open != null && ChatNotifier.sameNumber(open, chat.number)) return; // already on screen
    openConversationByNumber(context, name: chat.name, number: chat.number);
  }

  /// After a forgot-password OTP sign-in, the web app's blocking "Set a New
  /// Password" dialog. Otherwise, once: tell a user whose 2FA lived only on
  /// this phone (older app versions) to set it up again on the account.
  Future<void> _checkPasswordAndSecurity() async {
    final session = AppScope.of(context).session;
    // The web app exempts this one account from the prompt.
    if (session.isForgetPassword && '${session.profile?['business_whatsapp']}' != '919810765443') {
      await showSetNewPasswordDialog(context);
      return;
    }
    final auth = AppScope.of(context).auth;
    if (!await consumeLegacyLocal2fa(session.email)) return;
    final authenticators = await auth.fetchAuthenticators().catchError((_) => <Map<String, dynamic>>[]);
    if (authenticators.any((a) => a['enabled'] == true) || !mounted) return; // already set up on the account
    final setUp = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Set up two-factor authentication again',
            style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
        content: Text(
          'Two-factor authentication now works with your AskEva account, the same as on the web. '
          'The 2FA you set up earlier was stored only on this phone and is no longer used — '
          'set it up again to keep your account protected.',
          style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink2, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('Later', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.ink3)),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('Set up now', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: AppColors.evaGreenDeep)),
          ),
        ],
      ),
    );
    if (setUp == true && mounted) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SecurityScreen()));
    }
  }

  /// Modules this user may open — what the drawer shows, minus CRM-locked ones.
  bool _canOpen(Session session, AppRoute r) =>
      AppSidebar.hasAccess(session, r) && !NavAccess.of(session).isCrmLocked(r);

  /// Low-balance / locked-account and plan-expiry popups, as the web app shows
  /// on load. Only a balance the API confirmed updates the wallet value.
  Future<void> _showAccountAlerts() async {
    final wallet = await showAccountAlerts(context);
    final balance = wallet?.balance;
    if (balance != null) kWalletBalance.value = balance;
  }

  Future<void> _logout() async {
    final ok = await showLogoutDialog(context);
    if (ok != true || !mounted) return;
    final scope = AppScope.of(context);
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) Navigator.of(context).pop(); // close drawer
    await scope.session.clear();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  Widget _body() {
    switch (_route) {
      case AppRoute.dashboard:
        return const DashboardScreen();
      case AppRoute.whatsappFlows:
        return const WhatsAppFlowsScreen();
      case AppRoute.leads:
        return const LeadsScreen();
      case AppRoute.chats:
        return const ChatsScreen();
      case AppRoute.catalog:
        return const CatalogOrdersScreen();
      case AppRoute.payments:
        return const PaymentsScreen();
      case AppRoute.compose:
        return const ComposeScreen();
      case AppRoute.reports:
        return const ReportsScreen();
      case AppRoute.appointments:
        return const AppointmentsScreen();
      case AppRoute.ticketing:
        return const TicketingScreen();
      case AppRoute.contacts:
        return const ContactsScreen();
      case AppRoute.profile:
        return const ProfileScreen();
      case AppRoute.settings:
        return const SettingsScreen();
    }
  }

  @override
  Widget build(BuildContext context) {
    // An agent without Dashboard (or any module their role drops) lands on
    // their first allowed module instead, as on the web.
    final session = AppScope.sessionOf(context);
    final home = AppSidebar.order.firstWhere((r) => _canOpen(session, r), orElse: () => AppRoute.profile);
    if (!_canOpen(session, _route)) _route = home;
    // Dashboard sheet shows a light status bar over the green header.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.statusLight,
      child: AppNav(
        current: _route,
        goTo: _goTo,
        openDrawer: () => _scaffoldKey.currentState?.openDrawer(),
        toast: _toast,
        // Android Back from any module returns to the Dashboard (or the
        // first module the role allows) instead of closing the app; only
        // Back from there leaves it.
        child: PopScope(
          canPop: _route == home,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _goTo(home);
          },
          child: Scaffold(
          key: _scaffoldKey,
          backgroundColor: AppColors.surface,
          drawer: AppSidebar(current: _route, onSelect: _goTo, onLogout: _logout),
          drawerEnableOpenDragGesture: false,
          // SafeArea(top: false) — single fix for the whole app.
          // Every screen body is constrained above the system navigation bar.
          // top: false because each screen's green header already handles topPad.
          body: SafeArea(
            top: false,
            child: _body(),
          ),
        ),
        ),
      ),
    );
  }
}
