import 'package:flutter/material.dart';

import '../api/app_scope.dart';
import '../shell/app_nav.dart';
import '../shell/nav_access.dart';
import '../screens/about_screen.dart';
import '../screens/login_screen.dart';
import '../screens/notification_settings_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_fonts.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/settings_extra.dart';
import '../widgets/dashboard_sheets.dart'; // For NotificationsScreen

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int _agentCount = 14;
  int _attrCount = 25;
  bool _twofaEnabled = false;

  @override
  void initState() {
    super.initState();
    _loadCounts();
  }

  void _push(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
    _loadCounts();
  }

  Future<void> _loadCounts() async {
    final scope = AppScope.of(context);
    try {
      final agents = await scope.agents.fetchAgents();
      final attrs = await scope.agents.fetchUserAttributes();
      final authenticators = await scope.auth.fetchAuthenticators().catchError((_) => <Map<String, dynamic>>[]);
      final twofa = authenticators.any((a) => a['enabled'] == true);
      if (mounted) {
        setState(() {
          _agentCount = agents.length;
          _attrCount = attrs.length;
          _twofaEnabled = twofa;
        });
      }
    } catch (_) {}
  }

  Future<void> _pickFont() async {
    final chosen = await showAppSheet<AppFontPair>(
      context,
      _FontPickerSheet(selected: AppFonts.current),
    );
    if (chosen != null && mounted) {
      await AppFonts.set(chosen);
      if (mounted) {
        appToast(context, 'Font changed to ${chosen.label}', isSuccess: true);
      }
    }
  }

  Future<void> _logout() async {
    final ok = await showLogoutDialog(context);
    if (ok == true && mounted) {
      await AppScope.of(context).session.clear();
      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final nav = AppNav.of(context);
    // Web Settings sub-menus the role allows; Login Activity, Notifications
    // and About are the user's own and always show.
    final access = NavAccess.of(AppScope.sessionOf(context));
    bool can(String webSub) => access.showsSub(AppRoute.settings, webSub);
    final showAgents = can('Agents');
    final showQr = can('QR Code');
    final showAttrs = can('User Attributes');
    final showSecurity = can('Securities');
    final bottomPad = MediaQuery.of(context).padding.bottom;

    // The prototype's settings list: a plain header bar (no sheet), then
    // "WORKSPACE" / "SECURITY & PREFERENCES" cards of rows and a Logout card.
    final workspace = <Widget>[
      if (showAgents)
        _settingsRow(
          icon: Icons.people_outline_rounded,
          title: 'Agents',
          subtitle: 'Manage agents & role access',
          trailingBadge: ProtoPill('$_agentCount agents', pal: (AppColors.evaGreen50, AppColors.evaGreenDark)),
          onTap: () => _push(const AgentsRolesScreen()),
        ),
      if (showQr)
        _settingsRow(
          icon: Icons.qr_code_2_rounded,
          title: 'QR Code',
          subtitle: 'Generate chat QR codes',
          pal: ProtoPal.blue,
          onTap: () => _push(QrCodeScreen(nav: nav)),
        ),
      if (showAttrs)
        _settingsRow(
          icon: Icons.tag_rounded,
          title: 'User Attributes',
          subtitle: 'Manage template variables',
          pal: ProtoPal.purple,
          trailingBadge: ProtoPill('$_attrCount', pal: (AppColors.surface3, AppColors.ink)),
          onTap: () => _push(const UserAttributesScreen()),
        ),
    ];
    final security = <Widget>[
      if (showSecurity)
        _settingsRow(
          icon: Icons.shield_outlined,
          title: 'Securities',
          subtitle: 'Two-factor authentication',
          pal: ProtoPal.amber,
          trailingBadge: _statusBadge(_twofaEnabled),
          onTap: () => _push(const SecurityScreen()),
        ),
      _settingsRow(
        icon: Icons.history_rounded,
        title: 'Login Activity',
        subtitle: 'Last login 12 Jan, 2:31 pm',
        pal: ProtoPal.sky,
        onTap: () => _push(const LoginActivityScreen()),
      ),
      _settingsRow(
        icon: Icons.notifications_none_rounded,
        title: 'Notifications',
        subtitle: 'Push, email & sounds',
        pal: ProtoPal.orange,
        onTap: () => _push(const NotificationSettingsScreen()),
      ),
      _settingsRow(
        icon: Icons.info_outline_rounded,
        title: 'About',
        subtitle: 'Version, Meta partner & terms',
        pal: ProtoPal.grey,
        onTap: () => _push(const AboutScreen()),
      ),
    ];

    return Column(
      children: [
        GreenHeaderBar(
          title: 'Settings',
          leading: GlassIconButton(icon: Icons.menu_rounded, onTap: nav.openDrawer, tooltip: 'Menu'),
          overlap: false,
        ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: ListView(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomPad),
              children: [
                if (workspace.isNotEmpty) ...[
                  _sectionLabel('WORKSPACE'),
                  const SizedBox(height: 14),
                  _rowsCard(workspace),
                  const SizedBox(height: 14),
                ],
                _sectionLabel('SECURITY & PREFERENCES'),
                const SizedBox(height: 14),
                _rowsCard(security),
                const SizedBox(height: 14),
                ValueListenableBuilder<AppFontPair>(
                  valueListenable: AppFonts.notifier,
                  builder: (_, currentFont, _) => _rowsCard([
                    _settingsRow(
                      icon: Icons.text_fields_rounded,
                      title: 'App Font',
                      subtitle: currentFont.subtitle,
                      pal: ProtoPal.green,
                      trailingBadge: ProtoPill(currentFont.label, pal: (AppColors.evaGreen50, AppColors.evaGreenDark)),
                      onTap: _pickFont,
                    ),
                  ]),
                ),
                const SizedBox(height: 14),
                // Logout card (`.card` with a soft red hairline).
                Material(
                  color: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: const BorderSide(color: Color(0xFFF6D0D0)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _logout,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      child: Row(
                        children: [
                          const ProtoTile(Icons.logout_rounded, size: 42, pal: (AppColors.dangerBg, AppColors.danger)),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text('Logout', style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.danger)),
                          ),
                          const Icon(Icons.chevron_right_rounded, color: AppColors.danger, size: 20),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 6, 0, 20),
                  child: Center(
                    child: Text('AskEva - v2.4.0', style: ProtoText.t3()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionLabel(String text) => Text(
        text,
        style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3, letterSpacing: 0.5),
      );

  /// `card(rows, 'padding:4px 16px;gap:0')`: rows divided by hairlines.
  Widget _rowsCard(List<Widget> rows) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE9EFE6)),
        boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, thickness: 1, color: AppColors.line2),
            rows[i],
          ],
        ],
      ),
    );
  }

  Widget _statusBadge(bool enabled) {
    return ProtoPill(
      '● ${enabled ? 'Enabled' : 'Not Enabled'}',
      pal: enabled ? (AppColors.evaGreen50, AppColors.evaGreenDark) : (const Color(0xFFFBF1D8), const Color(0xFF8A5A00)),
    );
  }

  /// `.setrow`: a 42px tinted tile, title + one-line subtitle, optional pill, chevron.
  Widget _settingsRow({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? trailingBadge,
    required VoidCallback onTap,
    (Color, Color) pal = ProtoPal.green,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            ProtoTile(icon, size: 42, pal: pal),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: ProtoText.t3(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            if (trailingBadge != null) ...[
              const SizedBox(width: 12),
              trailingBadge,
            ],
            const SizedBox(width: 12),
            const Icon(Icons.chevron_right_rounded, color: AppColors.ink3, size: 20),
          ],
        ),
      ),
    );
  }
}

class _FontPickerSheet extends StatelessWidget {
  final AppFontPair selected;
  const _FontPickerSheet({required this.selected});

  @override
  Widget build(BuildContext context) {
    final maxH = MediaQuery.of(context).size.height * 0.62;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProtoSheetHeader('App Font', onClose: () => Navigator.of(context).pop()),
        Text(
          'Choose a font style for headings and body text across the app.',
          style: ProtoText.t3(),
        ),
        const SizedBox(height: 12),
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: AppFontPair.values.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final pair = AppFontPair.values[i];
              final isSelected = pair == selected;
              return Material(
                color: isSelected ? AppColors.evaGreen50 : AppColors.surface2,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: BorderSide(
                    color: isSelected ? AppColors.evaGreen : AppColors.line2,
                    width: isSelected ? 1.5 : 1,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    AppFonts.set(pair);
                    Navigator.of(context).pop(pair);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isSelected ? AppColors.evaGreen : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: isSelected ? AppColors.evaGreen : AppColors.line),
                          ),
                          child: Text(
                            'Aa',
                            style: TextStyle(
                              fontFamily: pair.display,
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: isSelected ? Colors.white : AppColors.ink,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pair.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: pair.display,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                  color: isSelected ? AppColors.evaGreenDark : AppColors.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                pair.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontFamily: pair.sans,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: AppColors.ink3,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (isSelected)
                          const Icon(Icons.check_circle_rounded, color: AppColors.evaGreen, size: 20),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
