import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/auth_repository.dart' show LoginResult;
import '../api/global_notification_poller.dart';
import '../shell/app_shell.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/dashboard_sheets.dart' show appToast;
import '../widgets/eva_brand.dart';

enum AuthView { signIn, resetPassword, signUp }

/// Web sign-up password rule: 8+ characters with upper, lower, digit and one of !@#$%^&*.
final _signupPasswordRule = RegExp(r'^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[!@#$%^&*])[A-Za-z\d!@#$%^&*]{8,}$');
final _signupEmailRule = RegExp(r'^[a-zA-Z0-9._-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$');

class LoginScreen extends StatefulWidget {
  final AuthView initialView;
  const LoginScreen({super.key, this.initialView = AuthView.signIn});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> with SingleTickerProviderStateMixin {
  late AuthView _currentView;

  /// Drifting chat bubbles on the green backdrop, as on the splash.
  late final AnimationController _ambient = AnimationController(vsync: this, duration: const Duration(seconds: 12));

  // Sign in controllers
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _rememberMe = true;
  bool _obscure = true;
  bool _otpMode = false;
  bool _otpSent = false;
  final _otpControllers = List.generate(6, (_) => TextEditingController());
  final _otpNodes = List.generate(6, (_) => FocusNode());

  // Reset password — the web flow: email → confirm the registered number →
  // OTP → signed in, then AppShell asks for the new password.
  final _resetEmail = TextEditingController();
  int _resetStep = 0; // 0: enter email, 1: confirm number & send OTP, 2: enter OTP
  String _resetMobile = ''; // registered number from /forget-password
  final _resetOtpControllers = List.generate(6, (_) => TextEditingController());
  final _resetOtpNodes = List.generate(6, (_) => FocusNode());

  // Sign up controllers
  final _companyName = TextEditingController();
  final _primaryContactName = TextEditingController();
  final _phone = TextEditingController();
  final _signupEmail = TextEditingController();
  final _signupPassword = TextEditingController();
  final _signupConfirmPassword = TextEditingController();
  bool _signupObscure = true;
  bool _signupConfirmObscure = true;
  String _dialCode = '91';
  String _countryName = 'India';
  List<Map<String, dynamic>> _countries = const [];
  bool _signupOtpSent = false;
  String? _signupOtpExpiry; // `date` from /users/otp, echoed back as `expiryDate`
  final _signupOtpControllers = List.generate(6, (_) => TextEditingController());
  final _signupOtpNodes = List.generate(6, (_) => FocusNode());

  bool _loading = false;
  String? _error;

  // 2FA gate — the server asked for a code; the same login is repeated with it.
  bool _show2faGate = false;
  bool _use2faBackup = false;
  String _pendingEmail = '';
  String _pendingPassword = '';
  final _twofaCodeControllers = List.generate(6, (_) => TextEditingController());
  final _twofaCodeNodes = List.generate(6, (_) => FocusNode());
  final _twofaBackupController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _currentView = widget.initialView;
    _loadRememberedCredentials();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _ambient.stop();
    } else if (!_ambient.isAnimating) {
      _ambient.repeat();
    }
  }

  // Credentials are never auto-filled by the app itself (and the password is
  // never persisted in plaintext). The email/password fields instead carry
  // proper `autofillHints` inside an `AutofillGroup` so the device's own
  // password manager (Android Autofill / iOS Password AutoFill) can offer
  // its usual save/suggest UI when the user has logged in here before.
  // "Remember me" only remembers the email, as a minor convenience.
  Future<void> _loadRememberedCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    final remember = prefs.getBool('remember_me') ?? true;
    final savedEmail = prefs.getString('remember_email') ?? '';
    if (mounted) {
      setState(() {
        _rememberMe = remember;
        if (remember && savedEmail.isNotEmpty) _email.text = savedEmail;
      });
    }
  }

  Future<void> _saveRememberedCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('remember_me', _rememberMe);
    if (_rememberMe && _email.text.trim().isNotEmpty) {
      await prefs.setString('remember_email', _email.text.trim());
    } else if (!_rememberMe) {
      await prefs.remove('remember_email');
    }
  }

  @override
  void dispose() {
    _ambient.dispose();
    _email.dispose();
    _password.dispose();
    _resetEmail.dispose();
    _companyName.dispose();
    _primaryContactName.dispose();
    _phone.dispose();
    _signupEmail.dispose();
    _signupPassword.dispose();
    _signupConfirmPassword.dispose();
    for (final c in [..._otpControllers, ..._resetOtpControllers, ..._signupOtpControllers, ..._twofaCodeControllers]) {
      c.dispose();
    }
    for (final n in [..._otpNodes, ..._resetOtpNodes, ..._signupOtpNodes, ..._twofaCodeNodes]) {
      n.dispose();
    }
    _twofaBackupController.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await action();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _enterApp() {
    GlobalNotificationPoller.start(AppScope.of(context));
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const AppShell()));
  }

  void _open2faGate(String email, String password) {
    setState(() {
      _pendingEmail = email;
      _pendingPassword = password;
      _show2faGate = true;
      _use2faBackup = false;
      _error = null;
      for (final c in _twofaCodeControllers) {
        c.clear();
      }
      _twofaBackupController.clear();
    });
    appToast(context, 'Please enter your authentication code to continue');
    Future.delayed(const Duration(milliseconds: 100), () {
      if (mounted && _twofaCodeNodes[0].canRequestFocus) {
        _twofaCodeNodes[0].requestFocus();
      }
    });
  }

  Future<void> _passwordSignIn() async {
    final email = _email.text.trim();
    if (!RegExp(r'\S+@\S+\.\S+').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address');
      return;
    }
    if (_password.text.trim().length < 4) {
      setState(() => _error = 'Password must be at least 4 characters');
      return;
    }
    await _run(() async {
      final scope = AppScope.of(context);
      await scope.session.clear();
      final result = await scope.auth.login(email, _password.text, rememberMe: _rememberMe);
      await _saveRememberedCredentials();
      // Prompts the device's password manager to offer saving these
      // credentials, now that the password was accepted.
      TextInput.finishAutofillContext();
      if (!mounted) return;
      if (result == LoginResult.twoFactorRequired) {
        _open2faGate(email, _password.text);
      } else {
        _enterApp();
      }
    });
  }

  Future<void> _sendOtp() async {
    final email = _email.text.trim();
    if (!RegExp(r'\S+@\S+\.\S+').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address');
      return;
    }
    await _run(() async {
      final auth = AppScope.of(context).auth;
      final mobile = await auth.lookupMobile(email);
      await auth.sendOtp(mobile);
      if (mounted) setState(() => _otpSent = true);
    });
  }

  Future<void> _verifyOtp() async {
    final code = _otpControllers.map((c) => c.text).join();
    if (code.length < 6) {
      setState(() => _error = 'Enter all 6 digits');
      return;
    }
    await _run(() async {
      final scope = AppScope.of(context);
      await scope.session.clear();
      await scope.auth.verifyOtp(_email.text.trim(), code);
      await _saveRememberedCredentials();
      if (mounted) _enterApp();
    });
  }

  Future<void> _handleResetPassword() async {
    switch (_resetStep) {
      case 0:
        final email = _resetEmail.text.trim();
        if (!RegExp(r'\S+@\S+\.\S+').hasMatch(email)) {
          setState(() => _error = 'Enter a valid email address');
          return;
        }
        await _run(() async {
          final mobile = await AppScope.of(context).auth.lookupMobile(email);
          if (mounted) {
            setState(() {
              _resetMobile = mobile;
              _resetStep = 1;
            });
          }
        });
      case 1:
        await _run(() async {
          await AppScope.of(context).auth.sendOtp(_resetMobile);
          if (mounted) {
            setState(() {
              _resetStep = 2;
              for (final c in _resetOtpControllers) {
                c.clear();
              }
            });
            appToast(context, 'OTP sent successfully!', isSuccess: true);
          }
        });
      default:
        final code = _resetOtpControllers.map((c) => c.text).join();
        if (code.length != 6) {
          setState(() => _error = 'Please enter a valid 6-digit OTP');
          return;
        }
        await _run(() async {
          final scope = AppScope.of(context);
          try {
            await scope.session.clear();
            await scope.auth.verifyResetOtp(_resetMobile, code, _resetEmail.text.trim());
          } catch (_) {
            for (final c in _resetOtpControllers) {
              c.clear();
            }
            rethrow;
          }
          if (!mounted) return;
          appToast(context, 'OTP Verified Successfully!', isSuccess: true);
          _enterApp(); // AppShell now shows "Set a New Password"
        });
    }
  }

  Future<void> _handleSignUp() async {
    final email = _signupEmail.text.trim();
    final password = _signupPassword.text;
    final phone = _phone.text.trim();
    final contactNumber = '$_dialCode$phone';

    if (!_signupOtpSent) {
      if (_companyName.text.trim().isEmpty ||
          _primaryContactName.text.trim().isEmpty ||
          phone.isEmpty ||
          email.isEmpty ||
          password.trim().isEmpty ||
          _signupConfirmPassword.text.trim().isEmpty) {
        setState(() => _error = 'Please fill all the fields');
        return;
      }
      if (password != _signupConfirmPassword.text) {
        setState(() => _error = 'Passwords do not match');
        return;
      }
      final digits = _phoneDigits[int.tryParse(_dialCode.replaceAll('+', ''))];
      if (digits != null && phone.length != digits) {
        setState(() => _error = 'Please enter a valid $digits digit phone number for the selected country');
        return;
      }
      if (password.length < 8) {
        setState(() => _error = 'Password must be at least 8 characters long');
        return;
      }
      if (!_signupPasswordRule.hasMatch(password)) {
        setState(() => _error =
            'Password must contain at least one uppercase letter, one lowercase letter, one number, and one special character');
        return;
      }
      if (!_signupEmailRule.hasMatch(email)) {
        setState(() => _error = 'Please enter a valid email address');
        return;
      }
      await _run(() async {
        final expiry = await AppScope.of(context).auth.sendOtp(contactNumber, email: email);
        if (mounted) {
          setState(() {
            _signupOtpExpiry = expiry;
            _signupOtpSent = true;
            for (final c in _signupOtpControllers) {
              c.clear();
            }
          });
          appToast(context, 'OTP sent successfully!', isSuccess: true);
        }
      });
      return;
    }

    final code = _signupOtpControllers.map((c) => c.text).join();
    if (code.length != 6) {
      setState(() => _error = 'Please enter OTP!');
      return;
    }
    await _run(() async {
      final scope = AppScope.of(context);
      await scope.auth.verifySignupOtp(contactNumber, code, _signupOtpExpiry);
      await scope.auth.register(
        email: email,
        password: password,
        contactNumber: contactNumber,
        companyName: _companyName.text.trim(),
        username: _primaryContactName.text.trim(),
        countryCode: _dialCode,
      );
      if (!mounted) return;
      appToast(context, 'User registered successfully!', isSuccess: true);
      // Like the web app, sign the new account straight in.
      void toSignIn() => setState(() {
            _email.text = email;
            _signupOtpSent = false;
            _currentView = AuthView.signIn;
          });
      LoginResult result;
      try {
        await scope.session.clear();
        result = await scope.auth.login(email, password);
      } catch (_) {
        if (mounted) toSignIn();
        rethrow;
      }
      if (!mounted) return;
      if (result == LoginResult.success) {
        _enterApp();
      } else {
        toSignIn();
      }
    });
  }

  Future<void> _pickCountry() async {
    if (_countries.isEmpty) {
      try {
        final list = await AppScope.of(context).auth.fetchSignupCountries();
        if (mounted) setState(() => _countries = list);
      } catch (e) {
        if (mounted) appToast(context, 'Could not load country codes: $e', isError: true);
        return;
      }
    }
    if (!mounted || _countries.isEmpty) return;
    final picked = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _CountryPickerSheet(countries: _countries),
    );
    if (picked != null && mounted) {
      setState(() {
        _dialCode = '${picked['dial_code']}';
        _countryName = '${picked['name']}';
        _phone.clear(); // the allowed length depends on the country
      });
    }
  }

  Future<void> _verify2fa() async {
    final code = _use2faBackup ? _twofaBackupController.text.trim() : _twofaCodeControllers.map((c) => c.text).join();
    if (code.isEmpty) {
      setState(() => _error = _use2faBackup ? 'Please enter a backup code' : 'Please enter your authentication code');
      return;
    }
    if (_use2faBackup) {
      if (code.replaceAll('-', '').trim().length < 12) {
        setState(() => _error = 'Please enter a valid backup code');
        return;
      }
    } else if (code.length != 6) {
      setState(() => _error = 'Please enter a valid 6-digit code');
      return;
    }
    await _run(() async {
      try {
        final result = await AppScope.of(context).auth.login(
              _pendingEmail,
              _pendingPassword,
              rememberMe: _rememberMe,
              twoFactorToken: _use2faBackup ? null : code,
              backupCode: _use2faBackup ? code : null,
            );
        if (result != LoginResult.success) throw Exception('Verification failed. Please try again.');
      } catch (_) {
        _clear2faInput();
        rethrow;
      }
      if (mounted) _enterApp();
    });
  }

  void _clear2faInput() {
    _twofaBackupController.clear();
    for (final c in _twofaCodeControllers) {
      c.clear();
    }
    if (!_use2faBackup && _twofaCodeNodes[0].canRequestFocus) _twofaCodeNodes[0].requestFocus();
  }

  void _switchView(AuthView newView) {
    setState(() {
      _currentView = newView;
      _error = null;
      _resetStep = 0;
      _resetMobile = '';
      _resetEmail.clear();
      for (var c in _resetOtpControllers) {
        c.clear();
      }
      _signupOtpSent = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.white,
        body: DecoratedBox(
          decoration: const BoxDecoration(gradient: kEvaBackdrop),
          child: Stack(
            children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(painter: EvaAmbientPainter(loop: _ambient)),
                ),
              ),
              SafeArea(
                bottom: false,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    return SingleChildScrollView(
                      // On iOS a page's main scroll view bounces even when
                      // everything fits, so the login page dragged around
                      // for nothing. Clamping scrolls only when the content
                      // is taller than the screen (e.g. keyboard open).
                      physics: const ClampingScrollPhysics(),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: constraints.maxHeight,
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            // Empty first child: spaceBetween then centres the
                            // welcome header in the green space above the card.
                            const SizedBox.shrink(),
                            _buildTopHeader(),
                            // Bottom White Card Container
                            _buildCardContainer(),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Eva's welcome line for the step on screen.
  (String, String) get _welcomeCopy {
    if (_show2faGate) return ('Almost there!', "Confirm it's you to finish signing in.");
    return switch (_currentView) {
      AuthView.signIn => ('Welcome to AskEva 👋', 'Sign in to pick up your conversations.'),
      AuthView.signUp => ('New to AskEva? 👋', "Let's create your account."),
      AuthView.resetPassword => ('Forgot your password?', "No worries, let's reset it."),
    };
  }

  /// Logo, then Eva greeting the user in a chat bubble — where the splash
  /// leaves off.
  Widget _buildTopHeader() {
    final (title, subtitle) = _welcomeCopy;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 30),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const EvaLogo(height: 92, onGreen: true),
          const SizedBox(height: 22),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 650),
            curve: const Interval(0.3, 1, curve: Curves.easeOutBack),
            builder: (context, p, child) => Opacity(
              opacity: p.clamp(0.0, 1.0),
              child: Transform.translate(offset: Offset(0, 14 * (1 - p)), child: child),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 340),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const EvaAvatar(size: 40),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 13),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(4),
                          topRight: Radius.circular(18),
                          bottomLeft: Radius.circular(18),
                          bottomRight: Radius.circular(18),
                        ),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.12), blurRadius: 16, offset: const Offset(0, 6)),
                        ],
                      ),
                      // Grows/shrinks and cross-fades as the step changes.
                      child: AnimatedSize(
                        duration: const Duration(milliseconds: 250),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topLeft,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.topLeft,
                            children: [...previous, ?current],
                          ),
                          child: Column(
                            key: ValueKey(title),
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(title, style: AppText.poppins(size: 16.5, weight: FontWeight.w800, color: AppColors.ink)),
                              const SizedBox(height: 3),
                              Text(
                                subtitle,
                                style: AppText.poppins(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.35),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCardContainer() {
    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      padding: const EdgeInsets.fromLTRB(26, 28, 26, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_show2faGate)
            ..._build2faContent()
          else switch (_currentView) {
            AuthView.signIn => _buildSignInContent(),
            AuthView.resetPassword => _buildResetPasswordContent(),
            AuthView.signUp => _buildSignUpContent(),
          },

          if (_error != null) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                const Icon(Icons.error_outline_rounded, size: 17, color: AppColors.danger),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.danger),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: 24),
          _buildFooterLinkAndBranding(),
          // Only the home-indicator inset: the Scaffold already resizes the
          // body above the keyboard, so adding viewInsets here left a
          // keyboard-height blank area to scroll into.
          SizedBox(height: MediaQuery.of(context).padding.bottom),
        ],
      ),
    );
  }

  // Section Header (Title + Accent Line)
  Widget _buildTitleHeader(String title, double barWidth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: AppText.poppins(size: 27, weight: FontWeight.w800, color: AppColors.ink),
        ),
        const SizedBox(height: 6),
        Container(
          width: barWidth,
          height: 3.5,
          decoration: BoxDecoration(
            color: const Color(0xFF38C82D),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ],
    );
  }

  // --- SIGN IN VIEW ---
  Widget _buildSignInContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTitleHeader('Sign in', 40),
        const SizedBox(height: 22),
        if (!_otpMode) ...[
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildLabel('Email'),
                const SizedBox(height: 6),
                _buildIconUnderlineField(
                  controller: _email,
                  hint: 'Enter your email address',
                  icon: Icons.mail_outline_rounded,
                  keyboard: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.username, AutofillHints.email],
                ),
                const SizedBox(height: 20),
                _buildLabel('Password'),
                const SizedBox(height: 6),
                _buildIconUnderlineField(
                  controller: _password,
                  hint: 'Enter your password',
                  icon: Icons.lock_outline_rounded,
                  obscure: _obscure,
                  autofillHints: const [AutofillHints.password],
                  suffix: _obscureToggle(_obscure, () => setState(() => _obscure = !_obscure)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              GestureDetector(
                onTap: () {
                  setState(() => _rememberMe = !_rememberMe);
                  _saveRememberedCredentials();
                },
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: Checkbox(
                        value: _rememberMe,
                        onChanged: (v) {
                          setState(() => _rememberMe = v ?? true);
                          _saveRememberedCredentials();
                        },
                        activeColor: const Color(0xFF38C82D),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                        side: const BorderSide(color: AppColors.line, width: 1.5),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('Remember Me', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink)),
                  ],
                ),
              ),
              GestureDetector(
                onTap: () => _switchView(AuthView.resetPassword),
                child: Text(
                  'Forgot Password?',
                  style: AppText.poppins(size: 13, weight: FontWeight.w800, color: const Color(0xFF1E9C3B)),
                ),
              ),
            ],
          ),
          const SizedBox(height: 26),
          _buildGreenButton('Login', _passwordSignIn, isLoading: _loading),
          const SizedBox(height: 12),
          _buildGreenButton('Login with OTP', () {
            setState(() {
              _otpMode = true;
              _otpSent = false;
              _error = null;
            });
          }),
        ] else ...[
          if (!_otpSent) ...[
            _buildLabel('Registered Email'),
            const SizedBox(height: 6),
            _buildIconUnderlineField(
              controller: _email,
              hint: 'Enter registered email address',
              icon: Icons.mail_outline_rounded,
              keyboard: TextInputType.emailAddress,
              onSubmit: (_) => _sendOtp(),
            ),
            const SizedBox(height: 24),
            _buildGreenButton('Send OTP', _sendOtp, isLoading: _loading),
            const SizedBox(height: 12),
            Center(
              child: TextButton(
                onPressed: () => setState(() => _otpMode = false),
                child: Text('Use password instead', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: const Color(0xFF1E9C3B))),
              ),
            ),
          ] else ...[
            Text('Enter 6-digit code', style: AppText.poppins(size: 14, weight: FontWeight.w700, color: AppColors.ink)),
            const SizedBox(height: 4),
            Text('Sent to the mobile number linked to ${_email.text.trim()}',
                style: AppText.poppins(size: 12.5, weight: FontWeight.w500, color: AppColors.ink3)),
            const SizedBox(height: 16),
            _buildOtpRow(_otpControllers, _otpNodes),
            const SizedBox(height: 24),
            _buildGreenButton('Verify & continue', _verifyOtp, isLoading: _loading),
            const SizedBox(height: 12),
            Center(
              child: TextButton(
                onPressed: () => setState(() => _otpSent = false),
                child: Text('Resend OTP / Change Email', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink3)),
              ),
            ),
          ],
        ],
      ],
    );
  }

  // --- RESET PASSWORD VIEW ---
  Widget _buildResetPasswordContent() {
    final masked = _resetMobile.replaceAllMapped(RegExp(r'\d(?=\d{4})'), (_) => '*');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTitleHeader('Reset password', 46),
        const SizedBox(height: 14),
        Text(
          switch (_resetStep) {
            0 => 'Enter your registered email — we\'ll send an OTP to the mobile number linked to it.',
            1 => 'Your registered phone number is: $masked',
            _ => 'Enter the 6-digit OTP sent to $masked. You\'ll set a new password right after.',
          },
          style: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: AppColors.ink3, height: 1.45),
        ),
        const SizedBox(height: 22),
        if (_resetStep == 0) ...[
          _buildLabel('Email'),
          const SizedBox(height: 6),
          _buildIconUnderlineField(
            controller: _resetEmail,
            hint: 'Enter your email address',
            icon: Icons.mail_outline_rounded,
            keyboard: TextInputType.emailAddress,
            onSubmit: (_) => _handleResetPassword(),
          ),
          const SizedBox(height: 28),
          _buildGreenButton('Verify', _handleResetPassword, isLoading: _loading),
        ] else if (_resetStep == 1) ...[
          _buildGreenButton('Send OTP', _handleResetPassword, isLoading: _loading),
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: _loading
                  ? null
                  : () => setState(() {
                        _resetStep = 0;
                        _error = null;
                      }),
              child: Text('Change Email', style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink3)),
            ),
          ),
        ] else ...[
          _buildLabel('6-digit OTP Code'),
          const SizedBox(height: 10),
          _buildOtpRow(_resetOtpControllers, _resetOtpNodes),
          const SizedBox(height: 24),
          _buildGreenButton('Verify OTP', _handleResetPassword, isLoading: _loading),
          const SizedBox(height: 10),
          Center(
            child: Text(
              'Not received OTP? Please contact Support!',
              style: AppText.poppins(size: 12, weight: FontWeight.w600, color: AppColors.ink3),
            ),
          ),
          const SizedBox(height: 4),
          Center(
            child: TextButton(
              onPressed: () => setState(() {
                _resetStep = 0;
                _error = null;
              }),
              child: Text(
                'Resend OTP / Change Email',
                style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink3),
              ),
            ),
          ),
        ],
      ],
    );
  }

  // --- SIGN UP VIEW ---
  Widget _buildSignUpContent() {
    if (_signupOtpSent) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildTitleHeader('Verify your phone', 46),
          const SizedBox(height: 14),
          Text(
            'Enter the 6-digit OTP sent to +$_dialCode ${_phone.text.trim()}.',
            style: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: AppColors.ink3, height: 1.45),
          ),
          const SizedBox(height: 22),
          _buildOtpRow(_signupOtpControllers, _signupOtpNodes),
          const SizedBox(height: 26),
          _buildGreenButton('Verify OTP', _handleSignUp, isLoading: _loading),
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: _loading
                  ? null
                  : () => setState(() {
                        _signupOtpSent = false;
                        _error = null;
                      }),
              child: Text(
                'Resend OTP / Change Details',
                style: AppText.poppins(size: 13, weight: FontWeight.w700, color: AppColors.ink3),
              ),
            ),
          ),
        ],
      );
    }

    final maxDigits = _phoneDigits[int.tryParse(_dialCode.replaceAll('+', ''))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildTitleHeader('Welcome', 42),
        const SizedBox(height: 20),

        _buildLabel('Company Name'),
        const SizedBox(height: 6),
        _buildStandardUnderlineField(
          controller: _companyName,
          hint: 'Enter company name',
        ),
        const SizedBox(height: 18),

        _buildLabel('Primary Contact Name'),
        const SizedBox(height: 6),
        _buildStandardUnderlineField(
          controller: _primaryContactName,
          hint: 'Enter primary contact name',
        ),
        const SizedBox(height: 18),

        _buildLabel('Phone Number'),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            GestureDetector(
              onTap: _loading ? null : _pickCountry,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.line, width: 1.4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: Text(
                        '+$_dialCode $_countryName',
                        overflow: TextOverflow.ellipsis,
                        style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  if (maxDigits != null) LengthLimitingTextInputFormatter(maxDigits),
                ],
                cursorColor: const Color(0xFF38C82D),
                style: AppText.poppins(size: 14.5, weight: FontWeight.w600, color: AppColors.ink),
                decoration: InputDecoration(
                  hintText: 'Enter WhatsApp number',
                  hintStyle: AppText.poppins(size: 14.5, weight: FontWeight.w500, color: AppColors.ink4),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 8),
                  enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: AppColors.line, width: 1.4)),
                  focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF38C82D), width: 1.8)),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        _buildLabel('Email'),
        const SizedBox(height: 6),
        _buildIconUnderlineField(
          controller: _signupEmail,
          hint: 'Enter email address',
          icon: Icons.mail_outline_rounded,
          keyboard: TextInputType.emailAddress,
        ),
        const SizedBox(height: 18),

        _buildLabel('Password'),
        const SizedBox(height: 6),
        _buildIconUnderlineField(
          controller: _signupPassword,
          hint: 'Create a password',
          icon: Icons.lock_outline_rounded,
          obscure: _signupObscure,
          suffix: _obscureToggle(_signupObscure, () => setState(() => _signupObscure = !_signupObscure)),
        ),
        const SizedBox(height: 18),

        _buildLabel('Confirm Password'),
        const SizedBox(height: 6),
        _buildIconUnderlineField(
          controller: _signupConfirmPassword,
          hint: 'Confirm your password',
          icon: Icons.lock_outline_rounded,
          obscure: _signupConfirmObscure,
          suffix: _obscureToggle(_signupConfirmObscure, () => setState(() => _signupConfirmObscure = !_signupConfirmObscure)),
        ),
        const SizedBox(height: 26),

        _buildGreenButton('Sign up', _handleSignUp, isLoading: _loading),
      ],
    );
  }

  // --- 2FA GATE CONTENT ---
  List<Widget> _build2faContent() {
    return [
      _buildTitleHeader("Verify it's you", 50),
      const SizedBox(height: 14),
      Text(
        _use2faBackup
            ? "Two-factor authentication is enabled. Enter one of your 12-character backup codes."
            : "Two-factor authentication is enabled. Enter the 6-digit code shown in your authenticator app for $_pendingEmail.",
        style: AppText.poppins(size: 13.5, weight: FontWeight.w500, color: AppColors.ink3, height: 1.45),
      ),
      const SizedBox(height: 22),
      if (!_use2faBackup)
        _buildOtpRow(_twofaCodeControllers, _twofaCodeNodes, onCompleted: _verify2fa)
      else
        _buildStandardUnderlineField(
          controller: _twofaBackupController,
          hint: 'e.g. CA9A-FB74-96BD',
          onSubmit: (_) => _verify2fa(),
        ),
      const SizedBox(height: 26),
      _buildGreenButton('Verify & continue', _verify2fa, isLoading: _loading),
      const SizedBox(height: 12),
      Center(
        child: TextButton(
          onPressed: _loading
              ? null
              : () => setState(() {
                    _use2faBackup = !_use2faBackup;
                    _error = null;
                    _twofaBackupController.clear();
                    for (var c in _twofaCodeControllers) {
                      c.clear();
                    }
                  }),
          child: Text(
            _use2faBackup ? 'Use authenticator app code' : 'Use backup code instead',
            style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: const Color(0xFF1E9C3B)),
          ),
        ),
      ),
      Center(
        child: TextButton(
          onPressed: _loading
              ? null
              : () {
                  setState(() {
                    _show2faGate = false;
                    _pendingEmail = '';
                    _pendingPassword = '';
                    _password.clear();
                    _error = null;
                  });
                  appToast(context, 'Please enter your login credentials');
                },
          child: Text(
            'Back to sign in',
            style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3),
          ),
        ),
      ),
    ];
  }

  // --- FOOTER LINK & BRANDING ---
  Widget _buildFooterLinkAndBranding() {
    Widget navigationLink = const SizedBox.shrink();
    if (_show2faGate) {
      navigationLink = const SizedBox.shrink();
    } else {
      switch (_currentView) {
        case AuthView.resetPassword:
          navigationLink = GestureDetector(
            onTap: () => _switchView(AuthView.signIn),
            child: RichText(
              text: TextSpan(
                text: "Remembered it? ",
                style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3),
                children: [
                  TextSpan(
                    text: 'Back to login',
                    style: AppText.poppins(size: 13, weight: FontWeight.w800, color: const Color(0xFF1E9C3B)),
                  ),
                ],
              ),
            ),
          );
          break;
        default:
          break;
      }
    }

    return Column(
      children: [
        Center(child: navigationLink),
        const SizedBox(height: 16),
        Center(
          child: Text(
            'powered by askeva',
            style: AppText.poppins(size: 11, weight: FontWeight.w700, color: AppColors.ink4, letterSpacing: 0.3),
          ),
        ),
      ],
    );
  }

  // --- REUSABLE FIELD BUILDERS ---
  Widget _buildLabel(String text) {
    return Text(
      text,
      style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink),
    );
  }

  Widget _obscureToggle(bool obscured, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Icon(
          obscured ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          size: 20,
          color: AppColors.ink3,
        ),
      ),
    );
  }

  /// Six single-digit boxes that advance/retreat focus as digits are typed.
  /// [onCompleted] fires when the last box is filled.
  Widget _buildOtpRow(List<TextEditingController> controllers, List<FocusNode> nodes, {VoidCallback? onCompleted}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: List.generate(6, (i) {
        return SizedBox(
          width: 44,
          height: 52,
          child: TextField(
            controller: controllers[i],
            focusNode: nodes[i],
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            maxLength: 1,
            style: AppText.poppins(size: 20, weight: FontWeight.w800, color: AppColors.ink),
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              counterText: '',
              filled: true,
              fillColor: AppColors.surface2,
              contentPadding: EdgeInsets.zero,
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.line)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Color(0xFF38C82D), width: 1.6)),
            ),
            onChanged: (v) {
              if (v.isNotEmpty) {
                if (i < 5) {
                  nodes[i + 1].requestFocus();
                } else {
                  onCompleted?.call();
                }
              }
              if (v.isEmpty && i > 0) nodes[i - 1].requestFocus();
            },
          ),
        );
      }),
    );
  }

  Widget _buildIconUnderlineField({
    required TextEditingController controller,
    required String hint,
    required IconData icon,
    bool obscure = false,
    Widget? suffix,
    TextInputType? keyboard,
    ValueChanged<String>? onSubmit,
    List<String>? autofillHints,
  }) {
    return Container(
      padding: const EdgeInsets.only(bottom: 2),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: AppColors.line, width: 1.4)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: AppColors.ink3),
          const SizedBox(width: 10),
          Container(width: 1, height: 16, color: AppColors.line),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              obscureText: obscure,
              keyboardType: keyboard,
              onSubmitted: onSubmit,
              autofillHints: autofillHints,
              cursorColor: const Color(0xFF38C82D),
              style: AppText.poppins(size: 14.5, weight: FontWeight.w600, color: AppColors.ink),
              decoration: InputDecoration(
                hintText: hint,
                hintStyle: AppText.poppins(size: 14.5, weight: FontWeight.w500, color: AppColors.ink4),
                isDense: true,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(vertical: 6),
              ),
            ),
          ),
          ?suffix,
        ],
      ),
    );
  }

  Widget _buildStandardUnderlineField({
    required TextEditingController controller,
    required String hint,
    TextInputType? keyboard,
    ValueChanged<String>? onSubmit,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboard,
      onSubmitted: onSubmit,
      cursorColor: const Color(0xFF38C82D),
      style: AppText.poppins(size: 14.5, weight: FontWeight.w600, color: AppColors.ink),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: AppText.poppins(size: 14.5, weight: FontWeight.w500, color: AppColors.ink4),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 8),
        enabledBorder: const UnderlineInputBorder(borderSide: BorderSide(color: AppColors.line, width: 1.4)),
        focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: Color(0xFF38C82D), width: 1.8)),
      ),
    );
  }

  Widget _buildGreenButton(String label, VoidCallback? onTap, {bool isLoading = false}) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: ElevatedButton(
        onPressed: isLoading ? null : onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF38C82D),
          disabledBackgroundColor: const Color(0xFF38C82D).withValues(alpha: 0.5),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        child: isLoading
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
            : Text(label, style: AppText.poppins(size: 15.5, weight: FontWeight.w800, color: Colors.white)),
      ),
    );
  }
}

/// Searchable list of `/general/countries` entries for the sign-up phone code.
class _CountryPickerSheet extends StatefulWidget {
  final List<Map<String, dynamic>> countries;
  const _CountryPickerSheet({required this.countries});

  @override
  State<_CountryPickerSheet> createState() => _CountryPickerSheetState();
}

class _CountryPickerSheetState extends State<_CountryPickerSheet> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase();
    final shown = widget.countries.where((c) => '+${c['dial_code']} ${c['name']}'.toLowerCase().contains(q)).toList();
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        children: [
          TextField(
            autofocus: true,
            onChanged: (v) => setState(() => _query = v),
            style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink),
            decoration: InputDecoration(
              hintText: 'Search country',
              prefixIcon: const Icon(Icons.search_rounded, color: AppColors.ink3),
              filled: true,
              fillColor: AppColors.surface2,
              contentPadding: const EdgeInsets.symmetric(vertical: 10),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) {
                final c = shown[i];
                return ListTile(
                  dense: true,
                  title: Text('${c['name']}', style: AppText.poppins(size: 14, weight: FontWeight.w600, color: AppColors.ink)),
                  trailing: Text('+${c['dial_code']}', style: AppText.poppins(size: 13.5, weight: FontWeight.w700, color: AppColors.ink3)),
                  onTap: () => Navigator.of(context).pop(c),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Phone-number length per dial code, copied from the web sign-up form.
const Map<int, int> _phoneDigits = {
  91: 10, 93: 9, 355: 9, 213: 9, 1684: 7, 376: 6, 244: 9, 1264: 7, 672: 6, 1268: 7, 54: 10, 374: 8,
  297: 7, 61: 9, 43: 10, 994: 9, 1242: 7, 973: 8, 880: 10, 1246: 7, 375: 9, 32: 9, 501: 7, 229: 8,
  1441: 7, 975: 8, 591: 8, 387: 8, 267: 7, 55: 11, 246: 7, 1284: 7, 673: 7, 359: 9, 226: 8, 257: 8,
  855: 9, 237: 9, 1: 10, 238: 7, 1345: 7, 236: 8, 235: 9, 56: 9, 86: 11, 57: 10, 269: 7, 682: 5,
  506: 8, 385: 9, 53: 8, 599: 7, 357: 8, 420: 9, 243: 9, 45: 8, 253: 6, 1767: 7, 1809: 10, 670: 8,
  593: 9, 20: 10, 503: 8, 240: 9, 291: 7, 372: 7, 251: 9, 500: 5, 298: 6, 679: 7, 358: 10, 33: 9,
  241: 9, 220: 7, 995: 9, 49: 10, 233: 9, 350: 8, 30: 10, 299: 6, 1473: 7, 1671: 7, 502: 8, 224: 9,
  245: 9, 592: 7, 509: 8, 504: 8, 852: 8, 36: 9, 354: 7, 62: 10, 98: 10, 964: 10, 353: 9, 972: 9,
  39: 10, 225: 8, 1876: 7, 81: 10, 962: 9, 7: 10, 254: 9, 686: 8, 383: 9, 850: 17, 965: 8, 996: 9,
  856: 8, 371: 8, 961: 8, 266: 8, 231: 9, 218: 9, 423: 7, 370: 8, 352: 9, 853: 8, 389: 8, 261: 9,
  265: 9, 60: 10, 960: 7, 223: 8, 356: 8, 692: 7, 222: 8, 230: 8, 262: 9, 52: 10, 691: 7, 373: 8,
  377: 9, 976: 8, 382: 9, 1664: 7, 212: 9, 258: 9, 95: 9, 264: 8, 977: 10, 31: 9, 687: 6, 64: 10,
  505: 8, 227: 8, 234: 10, 47: 8, 968: 8, 92: 10, 680: 7, 507: 8, 675: 8, 595: 9, 51: 9, 63: 10,
  48: 9, 351: 9, 974: 8, 40: 10, 250: 9, 590: 9, 966: 9, 221: 9, 381: 9, 248: 7, 232: 9,
  65: 8, 421: 9, 386: 9, 677: 7, 27: 9, 82: 10, 94: 9, 46: 9, 41: 9, 963: 9, 886: 10, 255: 9,
  66: 9, 228: 8, 676: 7, 1868: 7, 216: 8, 90: 10, 993: 8, 256: 9, 380: 9, 971: 9, 44: 10, 598: 9,
  998: 9, 678: 7, 58: 10, 84: 10, 260: 9, 263: 9,
};

/// Helper for launching auth modal sheet or view externally.
Future<void> showAuthSheet(BuildContext context, {required bool signup}) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => Container(
      height: MediaQuery.of(context).size.height * 0.9,
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: LoginScreen(initialView: signup ? AuthView.signUp : AuthView.resetPassword),
    ),
  );
}
