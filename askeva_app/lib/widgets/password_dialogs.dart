import 'package:flutter/material.dart';

import '../api/api_client.dart' show ApiException;
import '../api/app_scope.dart';
import '../screens/login_screen.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'dashboard_sheets.dart' show appToast;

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
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 28, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.lock_reset_rounded, color: Colors.white, size: 26),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Set a New Password',
              textAlign: TextAlign.center,
              style: AppText.poppins(size: 19, weight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 6),
            Text(
              "For your account's security, please set a new password to continue.",
              textAlign: TextAlign.center,
              style: AppText.poppins(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3, height: 1.4),
            ),
            const SizedBox(height: 20),
            _passwordField(_new, 'New Password', enabled: !_saving),
            const SizedBox(height: 10),
            _passwordField(_confirm, 'Confirm New Password', enabled: !_saving, onSubmit: (_) => _update()),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.danger)),
            ],
            const SizedBox(height: 20),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: _saving ? null : _update,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.evaGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: _saving
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                    : Text('Update Password', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: Colors.white)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _passwordField(TextEditingController c, String hint, {bool enabled = true, ValueChanged<String>? onSubmit}) {
  return TextField(
    controller: c,
    obscureText: true,
    enabled: enabled,
    onSubmitted: onSubmit,
    style: AppText.poppins(size: 13.5, weight: FontWeight.w600, color: AppColors.ink),
    decoration: InputDecoration(
      hintText: hint,
      prefixIcon: const Icon(Icons.lock_outline_rounded, size: 18, color: AppColors.ink3),
      filled: true,
      fillColor: AppColors.surface2,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.line)),
      disabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5)),
    ),
  );
}

/// Blocking dialog for a 403 `PASSWORD_EXPIRED`, as on my.askeva.io: the
/// main account (role `client`) must set a new password via
/// /users/change-user-password and sign in again; team members are told to
/// ask the SuperAdmin. Either way the only other way out is Logout.
Future<void> showPasswordExpiredDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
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
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isMainAccount ? 'Change Password' : 'Password Update Alert!',
              style: AppText.poppins(size: 19, weight: FontWeight.w800, color: AppColors.ink),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFFFFDE7),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFFF59D)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Color(0xFFFBC02D), size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isMainAccount ? 'Your password has expired.' : 'For security concern password update is required.',
                          style: AppText.poppins(size: 12.5, weight: FontWeight.w800, color: AppColors.ink),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          isMainAccount
                              ? 'For security reasons, you must update your password every 30 days to continue using the application.'
                              : 'Contact SuperAdmin to update Main Account login password.',
                          style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink3, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (isMainAccount) ...[
              const SizedBox(height: 16),
              _passwordField(_old, 'Current password', enabled: !_saving),
              const SizedBox(height: 10),
              _passwordField(_new, 'New password', enabled: !_saving),
              const SizedBox(height: 10),
              _passwordField(_confirm, 'Confirm new password', enabled: !_saving),
            ],
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(_error!, style: AppText.poppins(size: 12.5, weight: FontWeight.w600, color: AppColors.danger)),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _saving ? null : _logout,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFF0F3EF),
                        foregroundColor: AppColors.ink,
                        elevation: 0,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: Text('Logout', style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
                    ),
                  ),
                ),
                if (isMainAccount) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        onPressed: _saving ? null : _update,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.evaGreen,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: _saving
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                            : Text('Update Password', style: AppText.poppins(size: 14, weight: FontWeight.w800, color: Colors.white)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

}
