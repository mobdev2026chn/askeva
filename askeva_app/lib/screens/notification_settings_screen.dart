import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/local_notification_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/dashboard_sheets.dart';
import '../widgets/proto_ui.dart';
import '../widgets/settings_extra.dart'; // For SettingsSubScaffold
import '../widgets/skeleton.dart';

/// Shared helper to dispatch notification alerts respecting user settings.
Future<void> dispatchNotificationAlert(
  BuildContext context, {
  required String title,
  required String message,
  IconData? icon,
  bool isError = false,
  bool isSuccess = false,
}) async {
  final email = AppScope.of(context).session.email ?? 'global';
  final prefs = await SharedPreferences.getInstance();
  final pushEnabled = prefs.getBool('push_notifications_enabled_$email') ?? true;

  // If push notifications are disabled, DO NOT show push alert!
  if (!pushEnabled) return;

  final soundMode = prefs.getString('notification_sound_mode_$email') ?? 'sound';
  final inAppSounds = prefs.getBool('in_app_sounds_enabled_$email') ?? true;

  // 1. Show notification in System Mobile Notification Bar!
  await LocalNotificationService.showNotification(
    title: title,
    body: message,
    email: email,
  );

  // 2. Play in-app audio/vibrate feedback if inAppSounds is enabled
  if (soundMode == 'sound' && inAppSounds) {
    try {
      SystemSound.play(SystemSoundType.click);
      HapticFeedback.lightImpact();
    } catch (_) {}
  } else if (soundMode == 'vibrate') {
    try {
      HapticFeedback.heavyImpact();
    } catch (_) {}
  } else if (soundMode == 'silent') {
    // Silent mode — no sound or vibration
  }

  if (context.mounted) {
    appToast(
      context,
      '$title: $message',
      icon: icon,
      isError: isError,
      isSuccess: isSuccess,
    );
  }
}

class NotificationSettingsScreen extends StatefulWidget {
  const NotificationSettingsScreen({super.key});

  @override
  State<NotificationSettingsScreen> createState() => _NotificationSettingsScreenState();
}

class _NotificationSettingsScreenState extends State<NotificationSettingsScreen> with WidgetsBindingObserver {
  bool _pushEnabled = true;
  bool _soundsEnabled = true;
  bool _catalogNotifyEnabled = true;
  String _soundMode = 'sound'; // 'sound', 'vibrate', 'silent'
  bool _loading = true;
  bool _permissionBlocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSettings();
    _checkPermissionStatus();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkPermissionStatus();
    }
  }

  Future<void> _checkPermissionStatus() async {
    try {
      final status = await Permission.notification.status;
      if (mounted) {
        setState(() {
          _permissionBlocked = status.isDenied || status.isPermanentlyDenied || status.isRestricted;
        });
      }
    } catch (_) {}
  }

  Future<void> _requestNotificationPermission() async {
    try {
      final status = await Permission.notification.request();
      if (mounted) {
        setState(() {
          _permissionBlocked = status.isDenied || status.isPermanentlyDenied || status.isRestricted;
        });
      }
      if (status.isPermanentlyDenied || status.isDenied) {
        await openAppSettings();
      }
    } catch (_) {
      await openAppSettings();
    }
  }

  Future<void> _loadSettings() async {
    final email = AppScope.of(context).session.email ?? 'global';
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _pushEnabled = prefs.getBool('push_notifications_enabled_$email') ?? true;
      _soundsEnabled = prefs.getBool('in_app_sounds_enabled_$email') ?? true;
      _catalogNotifyEnabled = prefs.getBool('catalog_notifications_enabled_$email') ?? true;
      _soundMode = prefs.getString('notification_sound_mode_$email') ?? 'sound';
      _loading = false;
    });
  }

  Future<void> _savePushSetting(bool val) async {
    setState(() => _pushEnabled = val);
    final email = AppScope.of(context).session.email ?? 'global';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('push_notifications_enabled_$email', val);

    try {
      final scope = AppScope.of(context);
      await scope.client.post('/users/notification-settings', body: {
        'pushEnabled': val,
        'catalogNotifyEnabled': _catalogNotifyEnabled,
        'soundsEnabled': _soundsEnabled,
        'soundMode': _soundMode,
      });
    } catch (_) {}

    if (val && _permissionBlocked) {
      await _requestNotificationPermission();
    }
  }

  Future<void> _saveCatalogNotifySetting(bool val) async {
    setState(() => _catalogNotifyEnabled = val);
    final email = AppScope.of(context).session.email ?? 'global';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('catalog_notifications_enabled_$email', val);

    try {
      final scope = AppScope.of(context);
      await scope.client.post('/users/notification-settings', body: {
        'pushEnabled': _pushEnabled,
        'catalogNotifyEnabled': val,
        'soundsEnabled': _soundsEnabled,
        'soundMode': _soundMode,
      });
    } catch (_) {}
  }

  Future<void> _saveSoundsSetting(bool val) async {
    setState(() => _soundsEnabled = val);
    final email = AppScope.of(context).session.email ?? 'global';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('in_app_sounds_enabled_$email', val);

    try {
      final scope = AppScope.of(context);
      await scope.client.post('/users/notification-settings', body: {
        'pushEnabled': _pushEnabled,
        'catalogNotifyEnabled': _catalogNotifyEnabled,
        'soundsEnabled': val,
        'soundMode': _soundMode,
      });
    } catch (_) {}
  }

  Future<void> _saveSoundMode(String mode) async {
    setState(() => _soundMode = mode);
    final email = AppScope.of(context).session.email ?? 'global';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('notification_sound_mode_$email', mode);

    try {
      final scope = AppScope.of(context);
      await scope.client.post('/users/notification-settings', body: {
        'pushEnabled': _pushEnabled,
        'catalogNotifyEnabled': _catalogNotifyEnabled,
        'soundsEnabled': _soundsEnabled,
        'soundMode': mode,
      });
    } catch (_) {}

    // Provide immediate feedback on selection
    if (mode == 'sound') {
      try {
        SystemSound.play(SystemSoundType.click);
        HapticFeedback.lightImpact();
      } catch (_) {}
    } else if (mode == 'vibrate') {
      try {
        HapticFeedback.heavyImpact();
      } catch (_) {}
    }
  }

  Widget _permissionWarningCard() {
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFBF1D8),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFF3DFA8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const ProtoTile(Icons.notifications_off_outlined, size: 40, pal: (Colors.white, Color(0xFF7A5304))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Notification Permission Blocked',
                      style: AppText.sans(size: 14, weight: FontWeight.w800, color: const Color(0xFF7A5304)),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Notifications are disabled in your phone settings.',
                      style: AppText.sans(size: 11.5, weight: FontWeight.w500, color: const Color(0xFF7A5304)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ProtoButton(
            'Unblock in Phone Settings',
            icon: Icons.settings_outlined,
            small: true,
            block: true,
            onTap: () async {
              await openAppSettings();
              _checkPermissionStatus();
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSubScaffold(
      title: 'Notifications',
      body: _loading
          ? const SkeletonList(itemCount: 6, avatarSize: 36, padding: EdgeInsets.only(top: 18))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
              children: [
                if (_permissionBlocked) _permissionWarningCard(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  decoration: _card,
                  child: Column(
                    children: [
                      _row(
                        icon: Icons.notifications_none_rounded,
                        title: 'Push notifications',
                        subtitle: 'New messages & leads',
                        value: _pushEnabled,
                        onChanged: _savePushSetting,
                        first: true,
                      ),
                      _row(
                        icon: Icons.shopping_bag_outlined,
                        title: 'Catalog order alerts',
                        subtitle: 'Push alerts for catalog orders & payments',
                        value: _catalogNotifyEnabled,
                        onChanged: _saveCatalogNotifySetting,
                      ),
                      _row(
                        icon: Icons.volume_up_outlined,
                        title: 'In-app sounds',
                        subtitle: 'Play a chime on new chat',
                        value: _soundsEnabled,
                        onChanged: _saveSoundsSetting,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'NOTIFICATION ALERT MODE',
                  style: AppText.sans(size: 11, weight: FontWeight.w800, color: AppColors.ink3, letterSpacing: 0.5),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: _card,
                  child: Column(
                    children: [
                      _soundModeTile(
                        mode: 'sound',
                        title: 'Sound',
                        subtitle: 'Play alert sound and chime',
                        icon: Icons.volume_up_outlined,
                      ),
                      const SizedBox(height: 10),
                      _soundModeTile(
                        mode: 'vibrate',
                        title: 'Vibrate',
                        subtitle: 'Vibrate device without alert sound',
                        icon: Icons.smartphone_rounded,
                      ),
                      const SizedBox(height: 10),
                      _soundModeTile(
                        mode: 'silent',
                        title: 'Silent',
                        subtitle: 'Silent banner alert without sound or vibration',
                        icon: Icons.volume_off_outlined,
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  static const _card = BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.all(Radius.circular(20)),
    border: Border.fromBorderSide(BorderSide(color: Color(0xFFE9EFE6))),
    boxShadow: [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
  );

  /// `.opt`: a bordered option with a radio, an icon, a title and a hint.
  Widget _soundModeTile({
    required String mode,
    required String title,
    required String subtitle,
    required IconData icon,
  }) {
    final isSelected = _soundMode == mode;
    return GestureDetector(
      onTap: () => _saveSoundMode(mode),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFF5FBEE) : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: isSelected ? AppColors.evaGreen : AppColors.line, width: 1.5),
          boxShadow: isSelected ? const [BoxShadow(color: Color(0x2456C221), spreadRadius: 3)] : null,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 20,
              height: 20,
              margin: const EdgeInsets.only(top: 2),
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: isSelected ? AppColors.evaGreen : const Color(0xFFC9C4B5), width: 2),
              ),
              child: isSelected ? const DecoratedBox(decoration: BoxDecoration(color: AppColors.evaGreen, shape: BoxShape.circle)) : null,
            ),
            const SizedBox(width: 12),
            Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 18, color: AppColors.ink)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: ProtoText.t3()),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool first = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        border: first ? null : const Border(top: BorderSide(color: AppColors.line2)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          ProtoTile(icon, size: 40),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
                const SizedBox(height: 2),
                Text(subtitle, style: ProtoText.t3()),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ProtoSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
