import 'package:flutter/material.dart';

import '../api/api_client.dart' show ApiException;
import '../api/app_scope.dart';
import '../screens/login_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'dashboard_sheets.dart' show appToast;
import 'proto_ui.dart' show ProtoButton, ProtoPal;

/// Web forgot-password rule (my.askeva.io "Set a New Password" modal): 8+
/// characters including a special character.
final _newPasswordRule = RegExp(r"""^(?=.*[!@#$%^&*(),.?":{}|<>_\-\[\]\\/~`+=;']).{8,}$""");

Future<void> _signOutToLogin(BuildContext context) async {
  final nav = Navigator.of(context, rootNavigator: true);
  await AppScope.of(context).session.clear();
  nav.pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
}

/// Blocking "Set a New Password" dialog shown after a forgot-password OTP
/// sign-in ([Session.isForgetPassword]), as on my.askeva.io: it cannot be
/// dismissed, saves via /users/force-update-password, then signs out so the
/// user logs in with the new password.
Future<void> showSetNewPasswordDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0x9909180E),
    builder: (_) => const PopScope(canPop: false, child: _SetNewPasswordDialog()),
  );
}

class _SetNewPasswordDialog extends StatefulWidget {
  const _SetNewPasswordDialog();

  @override
  State<_SetNewPasswordDialog> createState() => _SetNewPasswordDialogState();
}

class _SetNewPasswordDialogState extends State<_SetNewPasswordDialog> {
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _update() async {
    setState(() => _error = null);
    if (_new.text.isEmpty || _confirm.text.isEmpty) {
      setState(() => _error = 'Please fill in both fields.');
      return;
    }
    if (!_newPasswordRule.hasMatch(_new.text)) {
      setState(() => _error = 'Password must be at least 8 characters and include a special character.');
      return;
    }
    if (_new.text != _confirm.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    setState(() => _saving = true);
    try {
      await AppScope.of(context).auth.forceUpdatePassword(_new.text, _confirm.text);
      if (!mounted) return;
      appToast(context, 'Password updated successfully! Please login again with your new password', isSuccess: true);
      await Future.delayed(const Duration(seconds: 1));
      if (mounted) await _signOutToLogin(context);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == null) {
        setState(() => _error = 'Network error. Please check your connection and try again.');
      } else if (e.statusCode == 401 || e.statusCode == 403) {
        setState(() => _error = 'Your session has expired. Please login again.');
        await Future.delayed(const Duration(milliseconds: 1500));
        if (mounted) await _signOutToLogin(context);
      } else {
        setState(() => _error = e.message.isEmpty ? 'Failed to update password. Please try again.' : e.message);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // The prototype's blocking `.dlg`: title, a tinted lock tile, the
    // note, two labelled fields and the button.
    return _ProtoDialog(
      children: [
        Text('Set a New Password', style: _title),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: AppColors.evaGreen50, borderRadius: BorderRadius.circular(16)),
            child: const Icon(Icons.lock_outline_rounded, color: AppColors.evaGreenDeep, size: 22),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          "For your account's security, please set a new password to continue.",
          style: _sans(12.5, color: AppColors.ink2, height: 1.5),
        ),
        const SizedBox(height: 12),
        _passwordField(_new, 'New Password', enabled: !_saving),
        const SizedBox(height: 12),
        _passwordField(_confirm, 'Confirm New Password', enabled: !_saving, onSubmit: (_) => _update()),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: _sans(11.5, w: 600, color: AppColors.danger)),
        ],
        const SizedBox(height: 12),
        ProtoButton('Update Password', block: true, busy: _saving, onTap: _saving ? null : _update),
      ],
    );
  }
}

/// A labelled password `.field`: small bold label, 48px `.input`.
Widget _passwordField(TextEditingController c, String hint, {bool enabled = true, ValueChanged<String>? onSubmit}) {
  OutlineInputBorder border(Color color) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: color, width: 1.5));
  return Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(hint, style: _sans(12, w: 700, color: AppColors.ink2)),
      const SizedBox(height: 6),
      TextField(
        controller: c,
        obscureText: true,
        enabled: enabled,
        onSubmitted: onSubmit,
        cursorColor: AppColors.evaGreen,
        style: _sans(14),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
          border: border(AppColors.line),
          enabledBorder: border(AppColors.line),
          disabledBorder: border(AppColors.line),
          focusedBorder: border(AppColors.evaGreen),
        ),
      ),
    ],
  );
}

/// Text in the app's text font at the prototype's CSS weight. (AppText.sans
/// draws every weight one step lighter, so 700 is asked for as w800.)
TextStyle _sans(double size, {int w = 400, Color color = AppColors.ink, double? height}) => AppText.sans(
      size: size,
      weight: w >= 700 ? FontWeight.w800 : (w == 600 ? FontWeight.w700 : (w == 500 ? FontWeight.w500 : FontWeight.w400)),
      color: color,
      height: height,
    );

/// `.dlg > b`: the dialog title in the heading font.
final TextStyle _title = AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4);

/// The prototype's `.dlg`: white, radius 24, 22px padding, at most 340 wide.
class _ProtoDialog extends StatelessWidget {
  final List<Widget> children;
  const _ProtoDialog({required this.children});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 340),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ),
    );
  }
}

/// Blocking dialog for a 403 `PASSWORD_EXPIRED`, as on my.askeva.io: the
/// main account (role `client`) must set a new password via
/// /users/change-user-password and sign in again; team members are told to
/// ask the SuperAdmin. Either way the only other way out is Logout.
Future<void> showPasswordExpiredDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierColor: const Color(0x9909180E),
    builder: (_) => const PopScope(canPop: false, child: _PasswordExpiredDialog()),
  );
}

class _PasswordExpiredDialog extends StatefulWidget {
  const _PasswordExpiredDialog();

  @override
  State<_PasswordExpiredDialog> createState() => _PasswordExpiredDialogState();
}

class _PasswordExpiredDialogState extends State<_PasswordExpiredDialog> {
  final _old = TextEditingController();
  final _new = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _old.dispose();
    _new.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _logout() => _signOutToLogin(context);

  Future<void> _update() async {
    if (_old.text.isEmpty || _new.text.isEmpty || _confirm.text.isEmpty) {
      setState(() => _error = 'Please fill in all fields.');
      return;
    }
    if (_new.text != _confirm.text) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AppScope.of(context).auth.changePassword(_old.text, _new.text, _confirm.text);
      if (!mounted) return;
      appToast(context, 'Password changed successfully. Please log in again.', isSuccess: true);
      await _logout();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().isEmpty ? 'Password cannot be changed!' : e.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMainAccount = AppScope.of(context).session.role == 'client';
    return _ProtoDialog(
      children: [
        Text(isMainAccount ? 'Change Password' : 'Password Update Alert!', style: _title),
        const SizedBox(height: 12),
        // An amber note box.
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: ProtoPal.amber.$1, borderRadius: BorderRadius.circular(14)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, color: ProtoPal.amber.$2, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isMainAccount ? 'Your password has expired.' : 'For security concern password update is required.',
                      style: _sans(12.5, w: 700, color: AppColors.ink),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      isMainAccount
                          ? 'For security reasons, you must update your password every 30 days to continue using the application.'
                          : 'Contact SuperAdmin to update Main Account login password.',
                      style: _sans(11.5, color: ProtoPal.amber.$2, height: 1.45),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (isMainAccount) ...[
          const SizedBox(height: 12),
          _passwordField(_old, 'Current password', enabled: !_saving),
          const SizedBox(height: 12),
          _passwordField(_new, 'New password', enabled: !_saving),
          const SizedBox(height: 12),
          _passwordField(_confirm, 'Confirm new password', enabled: !_saving),
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: _sans(11.5, w: 600, color: AppColors.danger)),
        ],
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: ProtoButton.soft('Logout', block: true, onTap: _saving ? null : _logout)),
            if (isMainAccount) ...[
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: ProtoButton('Update Password', block: true, busy: _saving, onTap: _saving ? null : _update),
              ),
            ],
          ],
        ),
      ],
    );
  }

}
