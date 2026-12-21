import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/auth_repository.dart' show LoginResult;
import '../api/global_notification_poller.dart';
import '../shell/app_shell.dart';
import '../theme/app_assets.dart';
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
    // The prototype's "login design B": a green top (30% of the screen) with
    // the logo, Eva's greeting bubble and the mascot, the sign-in card under
    // it, and the provider line at the bottom.
    final topHeight = math.max(190.0, MediaQuery.sizeOf(context).height * 0.30);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AppColors.surface2,
        body: LayoutBuilder(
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
                    Column(
                      children: [
                        _buildTopHeader(topHeight),
                        const SizedBox(height: 40),
                        _buildCardContainer(),
                      ],
                    ),
                    _buildFooter(),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Eva's welcome line for the step on screen.
  (String, String) get _welcomeCopy {
    if (_show2faGate) return ('Almost there!', "Confirm it's you to finish signing in.");
    return switch (_currentView) {
      AuthView.signIn => ("Hi, I'm EVA 👋", 'Sign in to pick up your conversations.'),
      AuthView.signUp => ('New to AskEva? 👋', "Let's create your account."),
      AuthView.resetPassword => ('Forgot your password?', "No worries, let's reset it."),
    };
  }

  /// The green top (`.lgB-top`): logo, Eva's chat bubble, and the mascot
  /// standing on the bottom edge.
  Widget _buildTopHeader(double height) {
    final (title, subtitle) = _welcomeCopy;
    final topPad = MediaQuery.paddingOf(context).top;
    return SizedBox(
      width: double.infinity,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              clipBehavior: Clip.antiAlias,
              decoration: const BoxDecoration(
                gradient: AppColors.evaGradient,
                borderRadius: BorderRadius.vertical(bottom: Radius.circular(42)),
                boxShadow: [BoxShadow(color: Color(0x3856C221), blurRadius: 30, offset: Offset(0, 12))],
              ),
              child: const Stack(
                children: [
                  // Lime glow top-right, soft white bottom-left (--gradBar).
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment(1, -1),
                          radius: 1.15,
                          colors: [Color(0x80D6FF78), Color(0x00D6FF78)],
                          stops: [0, 0.55],
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment(-1, 1),
                          radius: 1.2,
                          colors: [Color(0x1AFFFFFF), Color(0x00FFFFFF)],
                          stops: [0, 0.6],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(20, topPad + 2, 20, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const EvaLogo(height: 42, onGreen: true),
                const SizedBox(height: 12),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 550),
                  curve: Curves.easeOutCubic,
                  builder: (context, p, child) => Opacity(
                    opacity: p.clamp(0.0, 1.0),
                    child: Transform.translate(offset: Offset(0, 14 * (1 - p)), child: child),
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 205),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.only(
                          topLeft: Radius.circular(18),
                          topRight: Radius.circular(18),
                          bottomRight: Radius.circular(18),
                          bottomLeft: Radius.circular(6),
                        ),
                        boxShadow: [BoxShadow(color: Color(0x33235A0C), blurRadius: 18, offset: Offset(0, 8))],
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
                              Text(title, style: _sans(14, w: 800)),
                              const SizedBox(height: 2),
                              Text(subtitle, style: _sans(12, color: AppColors.ink3, height: 1.4)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // The mascot, bobbing gently, half over the edge.
          Positioned(
            right: 14,
            bottom: -32,
            child: AnimatedBuilder(
              animation: _ambient,
              builder: (context, child) {
                final bob = 0.5 - 0.5 * math.cos(_ambient.value * 2 * math.pi * 4);
                return Transform.translate(offset: Offset(0, -6 * bob), child: child);
              },
              child: const _Mascot(size: 118),
            ),
          ),
        ],
      ),
    );
  }

  /// The sign-in card (`.lgB-card`): white, radius 24, 18px padding.
  Widget _buildCardContainer() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        boxShadow: const [BoxShadow(color: Color(0x1415231A), blurRadius: 26, offset: Offset(0, 10))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_show2faGate)
            ..._build2faContent()
          else switch (_currentView) {
            AuthView.signIn => _buildSignInContent(),
            AuthView.resetPassword => _buildResetPasswordContent(),
            AuthView.signUp => _buildSignUpContent(),
          },
        ],
      ),
    );
  }

  /// `.autherr`: the step's error, in a red-tinted box above the button.
  List<Widget> _errorLine() {
    if (_error == null) return const [];
    return [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: AppColors.dangerBg, borderRadius: BorderRadius.circular(12)),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 1),
              child: Icon(Icons.error_outline_rounded, size: 16, color: AppColors.danger),
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(_error!, style: _sans(12.5, w: 600, color: AppColors.danger))),
          ],
        ),
      ),
      _gap,
    ];
  }

  static const Widget _gap = SizedBox(height: 12);

  // Section Header (`.authcard h2`): heading font, gradient bar under it.
  Widget _buildTitleHeader(String title, double barWidth) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: AppText.display(size: 25, weight: FontWeight.w700, letterSpacing: -0.6, height: 1.15)),
        const SizedBox(height: 8),
        Container(
          width: 44,
          height: 4,
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF56C221), Color(0xFF67CB1D), Color(0xFF95E10F)], stops: [0, 0.55, 1]),
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ],
    );
  }

  /// `.t2` paragraph under a step's heading.
  Widget _para(String text) => Text(text, style: _sans(12.5, color: AppColors.ink2, height: 1.5));

  /// `.linkbtn`: green bold text button (null [onTap] dims it).
  Widget _link(String label, VoidCallback? onTap, {double size = 12.5, Alignment align = Alignment.center}) {
    return Align(
      alignment: align,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Text(label,
              textAlign: TextAlign.center,
              style: _sans(size, w: 700, color: onTap == null ? AppColors.ink4 : AppColors.evaGreenDark)),
        ),
      ),
    );
  }

  // --- SIGN IN VIEW ---
  Widget _buildSignInContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_otpMode) ...[
          AutofillGroup(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                _gap,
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
          _gap,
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
                      width: 18,
                      height: 18,
                      child: Checkbox(
                        value: _rememberMe,
                        onChanged: (v) {
                          setState(() => _rememberMe = v ?? true);
                          _saveRememberedCredentials();
                        },
                        activeColor: AppColors.evaGreen,
                        checkColor: AppColors.ink,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
                        side: const BorderSide(color: AppColors.ink3, width: 1.5),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('Remember Me', style: _sans(12.5, w: 600, color: AppColors.ink2)),
                  ],
                ),
              ),
              GestureDetector(
                onTap: () => _switchView(AuthView.resetPassword),
                child: Text('Forgot Password?', style: _sans(12.5, w: 700, color: AppColors.evaGreenDark)),
              ),
            ],
          ),
          _gap,
          ..._errorLine(),
          _buildGreenButton('Login', _passwordSignIn, isLoading: _loading),
          _gap,
          _buildOutlineButton('Login with OTP', Icons.phone_outlined, () {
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
            _buildStandardUnderlineField(
              controller: _email,
              hint: 'Enter registered email address',
              keyboard: TextInputType.emailAddress,
              onSubmit: (_) => _sendOtp(),
            ),
            _gap,
            ..._errorLine(),
            _buildGreenButton('Send OTP', _sendOtp, isLoading: _loading),
            _gap,
            _link('Use password instead', () => setState(() => _otpMode = false)),
          ] else ...[
            _buildTitleHeader('Enter 6-digit code', 44),
            _gap,
            _para('Sent to the mobile number linked to ${_email.text.trim()}'),
            _gap,
            _buildOtpRow(_otpControllers, _otpNodes),
            _gap,
            ..._errorLine(),
            _buildGreenButton('Verify & continue', _verifyOtp, isLoading: _loading),
            _gap,
            _link('Resend OTP / Change Email', () => setState(() => _otpSent = false)),
          ],
        ],
      ],
    );
  }

  // --- RESET PASSWORD VIEW ---
  Widget _buildResetPasswordContent() {
    final masked = _resetMobile.replaceAllMapped(RegExp(r'\d(?=\d{4})'), (_) => '*');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTitleHeader('Reset password', 44),
        _gap,
        if (_resetStep == 0) ...[
          _para('Enter your registered email — we\'ll send an OTP to the mobile number linked to it.'),
          _gap,
          _buildLabel('Email'),
          const SizedBox(height: 6),
          _buildStandardUnderlineField(
            controller: _resetEmail,
            hint: 'Enter your email address',
            keyboard: TextInputType.emailAddress,
            onSubmit: (_) => _handleResetPassword(),
          ),
          _gap,
          ..._errorLine(),
          _buildGreenButton('Verify', _handleResetPassword, isLoading: _loading),
        ] else if (_resetStep == 1) ...[
          // The registered number on a page-coloured card.
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.surface2,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFE9EFE6)),
            ),
            child: Text.rich(
              TextSpan(children: [
                const TextSpan(text: 'Your registered phone number is: '),
                TextSpan(text: masked, style: _sans(12.5, w: 700, color: AppColors.ink)),
              ]),
              style: _sans(12.5, color: AppColors.ink2, height: 1.4),
            ),
          ),
          _gap,
          ..._errorLine(),
          _buildGreenButton('Send OTP', _handleResetPassword, isLoading: _loading),
          _gap,
          _link(
            'Change Email',
            _loading
                ? null
                : () => setState(() {
                      _resetStep = 0;
                      _error = null;
                    }),
          ),
        ] else ...[
          _para('Enter the 6-digit OTP sent to $masked. You\'ll set a new password right after.'),
          _gap,
          Text('6-digit OTP Code', style: _sans(11, w: 700, color: AppColors.ink3)),
          _gap,
          _buildOtpRow(_resetOtpControllers, _resetOtpNodes),
          _gap,
          ..._errorLine(),
          _buildGreenButton('Verify OTP', _handleResetPassword, isLoading: _loading),
          _gap,
          Text(
            'Not received OTP? Please contact Support!',
            textAlign: TextAlign.center,
            style: _sans(11, color: AppColors.ink3),
          ),
          _gap,
          _link(
            'Resend OTP / Change Email',
            () => setState(() {
              _resetStep = 0;
              _error = null;
            }),
          ),
        ],
        if (!_show2faGate) ...[
          _gap,
          Center(
            child: GestureDetector(
              onTap: () => _switchView(AuthView.signIn),
              child: Text.rich(
                TextSpan(
                  text: 'Remembered it? ',
                  style: _sans(12.5, color: AppColors.ink3),
                  children: [
                    TextSpan(text: 'Back to login', style: _sans(12.5, w: 700, color: AppColors.evaGreenDark)),
                  ],
                ),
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
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildTitleHeader('Verify your phone', 44),
          _gap,
          _para('Enter the 6-digit OTP sent to +$_dialCode ${_phone.text.trim()}.'),
          _gap,
          _buildOtpRow(_signupOtpControllers, _signupOtpNodes),
          _gap,
          ..._errorLine(),
          _buildGreenButton('Verify OTP', _handleSignUp, isLoading: _loading),
          _gap,
          _link(
            'Resend OTP / Change Details',
            _loading
                ? null
                : () => setState(() {
                      _signupOtpSent = false;
                      _error = null;
                    }),
          ),
        ],
      );
    }

    final maxDigits = _phoneDigits[int.tryParse(_dialCode.replaceAll('+', ''))];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildTitleHeader('Welcome', 44),
        _gap,

        _buildLabel('Company Name'),
        const SizedBox(height: 6),
        _buildStandardUnderlineField(
          controller: _companyName,
          hint: 'Enter company name',
        ),
        _gap,

        _buildLabel('Primary Contact Name'),
        const SizedBox(height: 6),
        _buildStandardUnderlineField(
          controller: _primaryContactName,
          hint: 'Enter primary contact name',
        ),
        _gap,

        _buildLabel('Phone Number'),
        const SizedBox(height: 6),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            GestureDetector(
              onTap: _loading ? null : _pickCountry,
              child: Container(
                height: 48,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppColors.line, width: 1.5),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 110),
                      child: Text(
                        '+$_dialCode $_countryName',
                        overflow: TextOverflow.ellipsis,
                        style: _sans(13.5, w: 600),
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 18, color: AppColors.ink3),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  if (maxDigits != null) LengthLimitingTextInputFormatter(maxDigits),
                ],
                cursorColor: AppColors.evaGreen,
                style: _sans(14),
                decoration: _inputDecoration(hint: 'Enter WhatsApp number'),
              ),
            ),
          ],
        ),
        _gap,

        _buildLabel('Email'),
        const SizedBox(height: 6),
        _buildIconUnderlineField(
          controller: _signupEmail,
          hint: 'Enter email address',
          icon: Icons.mail_outline_rounded,
          keyboard: TextInputType.emailAddress,
        ),
        _gap,

        _buildLabel('Password'),
        const SizedBox(height: 6),
        _buildIconUnderlineField(
          controller: _signupPassword,
          hint: 'Create a password',
          icon: Icons.lock_outline_rounded,
          obscure: _signupObscure,
          suffix: _obscureToggle(_signupObscure, () => setState(() => _signupObscure = !_signupObscure)),
        ),
        _gap,

        _buildLabel('Confirm Password'),
        const SizedBox(height: 6),
        _buildIconUnderlineField(
          controller: _signupConfirmPassword,
          hint: 'Confirm your password',
          icon: Icons.lock_outline_rounded,
          obscure: _signupConfirmObscure,
          suffix: _obscureToggle(_signupConfirmObscure, () => setState(() => _signupConfirmObscure = !_signupConfirmObscure)),
        ),
        _gap,

        ..._errorLine(),
        _buildGreenButton('Sign up', _handleSignUp, isLoading: _loading),
      ],
    );
  }

  // --- 2FA GATE CONTENT ---
  List<Widget> _build2faContent() {
    return [
      _buildTitleHeader("Verify it's you", 44),
      _gap,
      _para(
        _use2faBackup
            ? "Two-factor authentication is enabled. Enter one of your 12-character backup codes."
            : "Two-factor authentication is enabled. Enter the 6-digit code shown in your authenticator app for $_pendingEmail.",
      ),
      _gap,
      if (!_use2faBackup)
        _buildOtpRow(_twofaCodeControllers, _twofaCodeNodes, onCompleted: _verify2fa)
      else
        _buildStandardUnderlineField(
          controller: _twofaBackupController,
          hint: 'e.g. CA9A-FB74-96BD',
          onSubmit: (_) => _verify2fa(),
        ),
      _gap,
      ..._errorLine(),
      _buildGreenButton('Verify & continue', _verify2fa, isLoading: _loading),
      _gap,
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: _link(
              _use2faBackup ? 'Use authenticator app code' : 'Use backup code instead',
              align: Alignment.centerLeft,
              _loading
                  ? null
                  : () => setState(() {
                        _use2faBackup = !_use2faBackup;
                        _error = null;
                        _twofaBackupController.clear();
                        for (var c in _twofaCodeControllers) {
                          c.clear();
                        }
                      }),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            child: _link(
              'Back to sign in',
              align: Alignment.centerRight,
              _loading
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
            ),
          ),
        ],
      ),
    ];
  }

  // --- FOOTER (`.lgB-foot`) ---
  Widget _buildFooter() {
    return Padding(
      // Only the home-indicator inset: the Scaffold already resizes the
      // body above the keyboard.
      padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + MediaQuery.of(context).padding.bottom),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.shield_outlined, size: 14, color: AppColors.ink3),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              'Official WhatsApp Business Solution Provider',
              textAlign: TextAlign.center,
              style: _sans(11, w: 600, color: AppColors.ink3),
            ),
          ),
        ],
      ),
    );
  }

  // --- REUSABLE FIELD BUILDERS ---
  /// `.field > span`.
  Widget _buildLabel(String text) {
    return Text(text, style: _sans(12, w: 700, color: AppColors.ink2));
  }

  /// The eye shows the password's state, as on my.askeva.io: slashed while
  /// it's hidden, open while it's visible.
  Widget _obscureToggle(bool obscured, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 40,
        child: Icon(
          obscured ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          semanticLabel: obscured ? 'Show password' : 'Hide password',
          size: 19,
          color: AppColors.ink3,
        ),
      ),
    );
  }

  /// Six single-digit boxes that advance/retreat focus as digits are typed.
  /// [onCompleted] fires when the last box is filled. (`.otps`)
  Widget _buildOtpRow(List<TextEditingController> controllers, List<FocusNode> nodes, {VoidCallback? onCompleted}) {
    return Row(
      children: List.generate(11, (k) {
        if (k.isOdd) return const SizedBox(width: 8);
        final i = k ~/ 2;
        return Expanded(
          child: SizedBox(
            height: 52,
            child: TextField(
              controller: controllers[i],
              focusNode: nodes[i],
              textAlign: TextAlign.center,
              textAlignVertical: TextAlignVertical.center,
              keyboardType: TextInputType.number,
              maxLength: 1,
              cursorColor: AppColors.evaGreen,
              style: AppText.display(size: 21, weight: FontWeight.w700),
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                counterText: '',
                filled: true,
                fillColor: Colors.white,
                contentPadding: EdgeInsets.zero,
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.line, width: 1.5)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppColors.evaGreen, width: 1.5)),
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
          ),
        );
      }),
    );
  }

  /// `.input` (48px, 14 radius, 1.5px hairline; green when focused).
  InputDecoration _inputDecoration({String? hint, Widget? prefix, Widget? suffix}) {
    OutlineInputBorder border(Color c) =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: c, width: 1.5));
    return InputDecoration(
      hintText: hint,
      hintStyle: _sans(14, color: AppColors.ink3),
      isDense: true,
      filled: true,
      fillColor: Colors.white,
      prefixIcon: prefix,
      prefixIconConstraints: const BoxConstraints(minWidth: 42, minHeight: 44),
      suffixIcon: suffix,
      suffixIconConstraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
      border: border(AppColors.line),
      enabledBorder: border(AppColors.line),
      focusedBorder: border(AppColors.evaGreen),
    );
  }

  /// `.iconput`: an input with its icon inside on the left.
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
    return TextField(
      controller: controller,
      obscureText: obscure,
      keyboardType: keyboard,
      onSubmitted: onSubmit,
      autofillHints: autofillHints,
      cursorColor: AppColors.evaGreen,
      style: _sans(14),
      decoration: _inputDecoration(
        hint: hint,
        prefix: Padding(
          padding: const EdgeInsets.only(left: 14, right: 10),
          child: Icon(icon, size: 19, color: AppColors.ink3),
        ),
        suffix: suffix,
      ),
    );
  }

  /// A plain `.input`.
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
      cursorColor: AppColors.evaGreen,
      style: _sans(14),
      decoration: _inputDecoration(hint: hint),
    );
  }

  /// `.btn.primary.block`: gradient pill with a glow; a spinner while busy.
  Widget _buildGreenButton(String label, VoidCallback? onTap, {bool isLoading = false}) {
    final enabled = !isLoading && onTap != null;
    return Opacity(
      opacity: isLoading ? 0.6 : 1,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          gradient: AppColors.buttonGradient,
          borderRadius: BorderRadius.circular(999),
          boxShadow: const [BoxShadow(color: Color(0x4D56C221), blurRadius: 18, offset: Offset(0, 8))],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: enabled ? onTap : null,
            child: Center(
              child: isLoading
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white))
                  : Text(label, style: _sans(14, w: 700, color: Colors.white, shadows: _onGreen)),
            ),
          ),
        ),
      ),
    );
  }

  /// `.btn.outline.block`: white pill with a green outline and icon.
  Widget _buildOutlineButton(String label, IconData icon, VoidCallback onTap) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: const BorderSide(color: AppColors.evaGreen, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: SizedBox(
          height: 45,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 18, color: AppColors.evaGreenDark),
              const SizedBox(width: 8),
              Text(label, style: _sans(14, w: 700, color: AppColors.evaGreenDark)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Text in the app's text font at the prototype's CSS weight. (AppText.sans
/// draws every weight one step lighter, so 700 is asked for as w800.)
TextStyle _sans(double size, {int w = 400, Color color = AppColors.ink, double? height, List<Shadow>? shadows}) => AppText.sans(
      size: size,
      weight: w >= 700 ? FontWeight.w800 : (w == 600 ? FontWeight.w700 : (w == 500 ? FontWeight.w500 : FontWeight.w400)),
      color: color,
      height: height,
    ).copyWith(shadows: shadows);

/// The soft shadow under white text on green.
const List<Shadow> _onGreen = [Shadow(color: Color(0x40235A0C), blurRadius: 1, offset: Offset(0, 1))];

/// The Eva mascot with a soft green drop shadow under it.
class _Mascot extends StatelessWidget {
  final double size;
  const _Mascot({required this.size});

  @override
  Widget build(BuildContext context) {
    // The source is 4500 px; decode it at display size.
    final cache = (size * MediaQuery.devicePixelRatioOf(context)).round();
    final img = Image.asset(AppAssets.mascot, width: size, height: size, fit: BoxFit.contain, cacheWidth: cache);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: 0,
            right: 0,
            top: 12,
            height: size,
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 7, sigmaY: 7),
              child: ColorFiltered(
                colorFilter: const ColorFilter.mode(Color(0x4D235A0C), BlendMode.srcIn),
                child: img,
              ),
            ),
          ),
          img,
        ],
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
