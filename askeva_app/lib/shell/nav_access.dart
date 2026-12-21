import 'package:flutter/widgets.dart';

import '../api/app_scope.dart';
import '../api/session.dart';
import 'app_nav.dart';

/// Which modules and sub-menus the signed-in user may see — a port of
/// app.askeva.net's sidebar filter, driven by the same
/// GET /v1/users/userrole → { data: { role, permissions, agentType, crmAccess } }.
///
/// * `agent`      → Chat (unless agentType says otherwise) plus Leads › Leads,
///                  Appointments › Bookings, Ticketing › Tickets per agentType.
/// * `superagent` → Chat only.
/// * anyone else  → the full menu, cut down to modules / sub-menus whose role
///                  permission has at least one flag set to true.
class NavAccess {
  NavAccess._(this._menu, this._crmAccess);

  /// Visible web menu: module title → visible sub-menu titles. Null until the
  /// user role has been fetched.
  final Map<String, List<String>>? _menu;
  final Map? _crmAccess;

  bool get loaded => _menu != null;

  /// Web menu (title → sub-menu titles), in web order. Payments has no
  /// sub-menu on the web, but its filter knows these three; they are the
  /// app's Payments tabs.
  static const _webMenu = <String, List<String>>{
    'Dashboard': [],
    'Compose Message': [],
    'Chat': ['Live Chat', 'History'],
    'Contacts': ['Contacts', 'UI Contacts', 'Opt-Out'],
    'Manage Template': [],
    'Reports': ['Broadcast Logs', 'API Logs', 'Schedule Logs'],
    'Flow': [],
    'Chatbot Builder': [],
    'AI Agent': [],
    'Whatsapp Flows': [],
    'Catalog': ['Catalog', 'Orders', 'Coupons'],
    'Payments': ['Transactions', 'Payment Notification', 'Configurations'],
    'Integration': [],
    'Leads': ['Dashboard', 'Leads', 'Lead Settings'],
    'Customers': [],
    'Appointments': ['Dashboard', 'Bookings', 'Payments', 'Booking Settings'],
    'Ticketing': ['Dashboard', 'Tickets', 'Ticket Settings'],
    'Billing': [],
    'Settings': ['Agents', 'API Settings', 'QR Code', 'Dialog Flow', 'User Attributes', 'Securities'],
  };

  static const webTitleOf = <AppRoute, String>{
    AppRoute.dashboard: 'Dashboard',
    AppRoute.compose: 'Compose Message',
    AppRoute.chats: 'Chat',
    AppRoute.contacts: 'Contacts',
    AppRoute.reports: 'Reports',
    AppRoute.whatsappFlows: 'Whatsapp Flows',
    AppRoute.catalog: 'Catalog',
    AppRoute.payments: 'Payments',
    AppRoute.leads: 'Leads',
    AppRoute.appointments: 'Appointments',
    AppRoute.ticketing: 'Ticketing',
    AppRoute.settings: 'Settings',
  };

  /// Web's menu-title → permission-key table (`ike` in the web bundle).
  static const _permKeyOf = <String, String>{
    'dashboard': 'dashboard', 'compose message': 'compose', 'compose': 'compose',
    'chat': 'chat', 'live chat': 'chat', 'history': 'chat', 'chat history': 'chat',
    'contacts': 'contacts', 'ui contacts': 'uiContacts', 'opt out': 'optOut', 'unsubscribe': 'optOut',
    'manage template': 'template', 'broadcast logs': 'broadcastLogs', 'api logs': 'apiLogs',
    'schedule logs': 'scheduleLogs', 'reports': 'broadcastLogs', 'flow': 'flow',
    'chatbot builder': 'chatbot', 'chatbot': 'chatbot', 'ai agent': 'aiAgent',
    'catalog': 'catalogs', 'catalogs': 'catalogs', 'orders': 'orders', 'coupons': 'coupons',
    'payments': 'transactions', 'transactions': 'transactions',
    'payment configuration': 'paymentConfiguration', 'payment notification': 'paymentNotification',
    'billing': 'billing', 'integration': 'integration', 'integrations': 'integration',
    'api settings': 'apiSettings', 'agents': 'agentSetting', 'agent settings': 'agentSetting',
    'qr code': 'qrCode', 'dialog flow': 'dialogFlow', 'user attributes': 'userAttributes',
    'leads': 'leadsMain', 'leads dashboard': 'leadsDashboard', 'lead settings': 'leadsConfigurations',
    'customers': 'customer', 'customer': 'customer',
    'appointments': 'appointmentsDashboard', 'appointments dashboard': 'appointmentsDashboard',
    'bookings': 'bookings', 'booking settings': 'appointmentsConfiguration',
    'appointments payments': 'appointmentsPayments',
    'ticketing': 'ticketsDashboard', 'tickets': 'ticketsMain', 'tickets dashboard': 'ticketsDashboard',
    'ticket settings': 'ticketSettings', 'settings': 'apiSettings',
  };

  static String _permKey(String title) {
    final t = title.trim().toLowerCase();
    final mapped = _permKeyOf[t];
    if (mapped != null) return mapped;
    final camel = t.replaceAllMapped(RegExp(r'[^a-z0-9]+(.)'), (m) => m[1]!.toUpperCase());
    return camel.isEmpty ? camel : camel[0].toLowerCase() + camel.substring(1);
  }

  static bool _truthy(dynamic v) => v == true || v == 1 || v == 'true';

  factory NavAccess.of(Session session) => NavAccess.fromUserRole(session.userRole);

  factory NavAccess.fromUserRole(Map<String, dynamic>? data) {
    final role = (data?['role'] ?? '').toString().trim().toLowerCase();
    if (data == null || role.isEmpty) return NavAccess._(null, null);

    final agentType = data['agentType'];
    final chatAgent = agentType == null || (agentType is Map && _truthy(agentType['chatAgent']));
    bool agentFor(String k) => agentType is Map && _truthy(agentType[k]);

    if (role == 'agent') {
      return NavAccess._({
        if (chatAgent) 'Chat': const ['Live Chat', 'History'],
        if (agentFor('leads')) 'Leads': const ['Leads'],
        if (agentFor('appointment')) 'Appointments': const ['Bookings'],
        if (agentFor('ticketing')) 'Ticketing': const ['Tickets'],
      }, null);
    }
    if (role == 'superagent') {
      return NavAccess._({if (chatAgent) 'Chat': const ['Live Chat', 'History']}, null);
    }

    final rawPerms = data['permissions'];
    final p = rawPerms is Map ? rawPerms : const {};
    final crm = data['crmAccess'];
    if (p.isEmpty) return NavAccess._(Map.of(_webMenu), crm is Map ? crm : null);

    bool granted(String key) {
      final v = p[key];
      return v is Map && v.values.any((x) => x == true);
    }

    final menu = <String, List<String>>{};
    _webMenu.forEach((title, subs) {
      final key = _permKey(title);
      final lower = title.toLowerCase();

      if (key == 'chat') {
        final c = p['chat'];
        bool flag(String f) => c is Map && c[f] == true;
        final live = flag('liveChatGlobalAccess') || flag('liveChatAssignedAccess') || flag('liveChatSelfAssigned');
        final history = flag('historyGlobalAccess') || flag('historyAssignedAccess') || flag('historySelfAssigned');
        if (live || history) menu[title] = [if (live) 'Live Chat', if (history) 'History'];
        return;
      }

      if (lower == 'payments') {
        if (!['transactions', 'paymentConfiguration', 'paymentNotification'].any(granted)) return;
        menu[title] = subs.where((s) {
          final t = s.toLowerCase();
          if (t == 'transactions') return granted('transactions');
          if (t == 'configurations' || t == 'configuration' || t == 'payment configuration') {
            return granted('paymentConfiguration');
          }
          if (t == 'payment notification' || t == 'notifications') return granted('paymentNotification');
          return false;
        }).toList();
        return;
      }

      if (lower == 'leads' || lower == 'appointments' || lower == 'ticketing') {
        final parentKeys = switch (lower) {
          'leads' => const ['leadsMain', 'leadsDashboard', 'leadsConfigurations'],
          'appointments' => const ['appointmentsDashboard', 'appointmentsConfiguration', 'appointmentsPayments'],
          _ => const ['ticketsDashboard', 'ticketsMain', 'ticketSettings'],
        };
        if (!parentKeys.any(granted)) return;
        menu[title] = subs.where((s) {
          final t = s.toLowerCase();
          switch (lower) {
            case 'leads':
              if (t == 'dashboard') return granted('leadsDashboard');
              if (t == 'leads') return granted('leadsMain');
              if (t.contains('lead settings')) return granted('leadsConfigurations');
            case 'appointments':
              if (t == 'dashboard') return granted('appointmentsDashboard');
              if (t == 'bookings') return granted('bookings');
              if (t == 'payments') return granted('appointmentsPayments');
              if (t.contains('booking settings')) return granted('appointmentsConfiguration');
            default:
              if (t == 'dashboard') return granted('ticketsDashboard');
              if (t == 'tickets') return granted('ticketsMain');
              if (t.contains('ticket settings')) return granted('ticketSettings');
          }
          return false;
        }).toList();
        return;
      }

      final anySub = subs.any((s) => granted(_permKey(s)));
      if (!granted(key) && !anySub) return;
      menu[title] = subs.where((s) {
        final sk = _permKey(s);
        final prefixed = '$key${sk[0].toUpperCase()}${sk.substring(1)}';
        final candidates = ['leads', 'appointments', 'tickets'].contains(key) ? [prefixed] : [prefixed, sk];
        return candidates.any(granted);
      }).toList();
    });
    return NavAccess._(menu, crm is Map ? crm : null);
  }

  /// Whether [route] appears in the drawer. Before the role loads, everything
  /// shows (the caller's own fallback decides).
  bool showsRoute(AppRoute route) {
    if (route == AppRoute.profile) return true;
    final title = webTitleOf[route];
    return _menu == null || (title != null && _menu.containsKey(title));
  }

  /// Web greys out Leads / Appointments / Ticketing when the workspace has no
  /// CRM access to them (non-agent roles only).
  bool isCrmLocked(AppRoute route) {
    final crm = _crmAccess;
    if (crm == null) return false;
    return switch (route) {
      AppRoute.leads => !_truthy(crm['leads']),
      AppRoute.appointments => !_truthy(crm['appointments']),
      AppRoute.ticketing => !_truthy(crm['ticketing']),
      _ => false,
    };
  }

  bool showsSub(AppRoute route, String webSub) {
    if (_menu == null) return true;
    return _menu[webTitleOf[route]]?.contains(webSub) ?? false;
  }

  /// The web's `canCreate(permKey)` (e.g. 'broadcastLogs', 'scheduleLogs'):
  /// true when the role carries no permissions; otherwise the module needs
  /// full, create-and-view or schedule-only access.
  static bool canCreate(Session session, String permKey) {
    final p = session.userRole?['permissions'];
    if (p is! Map || p.isEmpty) return true;
    final m = p[permKey];
    if (m is! Map) return false;
    return const ['fullAccess', 'creationAndViewAccess', 'createAndView', 'onlySchedule'].any((k) => m[k] == true);
  }
}

/// The tab indexes (into a screen's own tab list) the signed-in user may open
/// on [route]. [webSubs] names the web sub-menu behind each tab, in tab order.
/// Subscribes to the session, so the screen rebuilds once the role loads.
List<int> allowedTabs(BuildContext context, AppRoute route, List<String> webSubs) {
  final access = NavAccess.of(AppScope.sessionOf(context));
  final tabs = [
    for (var i = 0; i < webSubs.length; i++)
      if (access.showsSub(route, webSubs[i])) i,
  ];
  return tabs.isEmpty ? [for (var i = 0; i < webSubs.length; i++) i] : tabs;
}
