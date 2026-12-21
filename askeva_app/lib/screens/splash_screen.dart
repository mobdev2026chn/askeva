import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/app_scope.dart';
import '../shell/app_shell.dart';
import '../theme/app_assets.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/eva_brand.dart';
import 'login_screen.dart';

/// Launch splash. The first frame matches the native launch screen (white
/// logo, 128 px, centred on brand green) so the hand-off is seamless; then
/// the logo pulses, rises, and a short chat plays out — the user says hi,
/// Eva reads it, types, and greets them — before the app opens.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> with TickerProviderStateMixin {
  /// Brand green — also the native launch background (launch_background.xml,
  /// LaunchScreen.storyboard).
  static const _green = Color(0xFF3DC838);

  /// Logo size on the native launch screen.
  static const _nativeLogo = 128.0;

  /// One-shot intro; the app opens when it completes.
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2800),
  )..addStatusListener((s) {
      if (s == AnimationStatus.completed) _openApp();
    });

  /// Background motion (ripples, rising bubbles, typing dots), looped.
  late final AnimationController _ambient = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 12),
  );

  bool _reduceMotion = false;

  @override
  void initState() {
    super.initState();
    _intro.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (_reduceMotion) {
      _ambient.stop();
    } else if (!_ambient.isAnimating) {
      _ambient.repeat();
    }
  }

  void _openApp() {
    if (!mounted) return;
    final authed = AppScope.sessionOf(context).isAuthenticated;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 500),
        pageBuilder: (_, a, _) => FadeTransition(
          opacity: a,
          child: authed ? const AppShell() : const LoginScreen(),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _intro.dispose();
    _ambient.dispose();
    super.dispose();
  }

  /// Eva's reply, depending on whether the app opens signed in.
  String _greeting(BuildContext context) => AppScope.sessionOf(context).isAuthenticated
      ? 'Welcome back to AskEva! Getting your workspace ready…'
      : "Welcome to AskEva! Let's get you signed in.";

  /// [t] mapped through [begin]–[end] of the intro, with [curve].
  static double _seg(double t, double begin, double end, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((t - begin) / (end - begin)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    final greeting = _greeting(context);
    final padding = MediaQuery.paddingOf(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _green,
        body: AnimatedBuilder(
          animation: Listenable.merge([_intro, _ambient]),
          builder: (context, _) {
            final t = _reduceMotion ? 1.0 : _intro.value;
            final loop = _ambient.value;
            return LayoutBuilder(builder: (context, box) {
              final w = box.maxWidth, h = box.maxHeight;

              // Logo: pulse in place, then rise a little so the logo,
              // tagline and chat sit together in the middle (`.splash`).
              final pop = t < 0.08 ? _seg(t, 0, 0.08) : 1 - _seg(t, 0.08, 0.16, Curves.easeInOut);
              final rise = _seg(t, 0.12, 0.34, Curves.easeInOutCubic);
              const logoSize = _nativeLogo;
              final logoY = h / 2 - 84 * rise;
              final taglineTop = logoY + logoSize / 2 + 14;
              final chatTop = taglineTop + 16 + 34;
              final chatWidth = math.min(w - 48, 300.0);
              final mascotIn = _seg(t, 0.57, 0.85);
              final bob = 0.5 - 0.5 * math.cos(loop * 2 * math.pi * 5);

              return Stack(
                children: [
                  // Logo-style gradient + motion fade in over the flat native green.
                  Positioned.fill(
                    child: Opacity(
                      opacity: _seg(t, 0, 0.18),
                      child: const _SplashBackdrop(),
                    ),
                  ),
                  Positioned.fill(
                    child: CustomPaint(
                      painter: EvaAmbientPainter(
                        loop: _ambient,
                        strength: _reduceMotion ? 0 : _seg(t, 0, 0.18),
                      ),
                    ),
                  ),
                  // Eva herself, bottom-right, bobbing (`.spmascot`).
                  Positioned(
                    right: -6,
                    bottom: 84 + padding.bottom,
                    child: Opacity(
                      opacity: mascotIn,
                      child: Transform.translate(
                        offset: Offset(0, 14 * (1 - mascotIn) - 6 * bob),
                        child: Image.asset(AppAssets.mascot, width: 120, height: 120, cacheWidth: 360, fit: BoxFit.contain),
                      ),
                    ),
                  ),
                  Positioned(
                    left: (w - logoSize) / 2,
                    top: logoY - logoSize / 2,
                    child: Transform.scale(
                      scale: 1 + 0.07 * pop,
                      child: const EvaLogo(height: logoSize, onGreen: true),
                    ),
                  ),
                  Positioned(
                    left: 24,
                    right: 24,
                    top: taglineTop,
                    child: Opacity(
                      opacity: _seg(t, 0.22, 0.42),
                      child: Text(
                        'WhatsApp Business, simplified',
                        textAlign: TextAlign.center,
                        style: _sans(12, w: 600, color: Colors.white.withValues(alpha: 0.85), shadows: _onGreen)
                            .copyWith(letterSpacing: 0.2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: (w - chatWidth) / 2,
                    top: chatTop,
                    width: chatWidth,
                    child: _chat(t, loop, greeting),
                  ),
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: padding.bottom + 30,
                    child: Opacity(
                      opacity: _seg(t, 0.35, 0.55),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.check_circle_outline_rounded, size: 16, color: Colors.white, shadows: _onGreen),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              'Official WhatsApp Business Solution Provider',
                              textAlign: TextAlign.center,
                              style: _sans(11.5, w: 600, color: Colors.white.withValues(alpha: 0.88), shadows: _onGreen),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            });
          },
        ),
      ),
    );
  }

  /// The two-message conversation under the logo.
  Widget _chat(double t, double loop, String greeting) {
    final sent = _seg(t, 0.32, 0.43, Curves.easeOutBack);
    final read = t >= 0.50;
    final reply = _seg(t, 0.45, 0.56, Curves.easeOutBack);
    final replied = t >= 0.68;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _enter(
          progress: sent,
          from: const Offset(24, 10),
          alignment: Alignment.topRight,
          child: Align(
            alignment: Alignment.centerRight,
            child: _bubble(
              outgoing: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Text('Hi Eva 👋', style: _sans(14, w: 600)),
                  const SizedBox(width: 6),
                  Icon(
                    Icons.done_all_rounded,
                    size: 14,
                    color: read ? AppColors.waTickBlue : AppColors.ink3,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        _enter(
          progress: reply,
          from: const Offset(-24, 10),
          alignment: Alignment.topLeft,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const EvaAvatar(size: 34),
              const SizedBox(width: 8),
              Flexible(
                child: _bubble(
                  outgoing: false,
                  child: AnimatedSize(
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topLeft,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      child: replied
                          ? Text(
                              greeting,
                              key: const ValueKey('reply'),
                              style: _sans(13, color: AppColors.ink, height: 1.4),
                            )
                          : _TypingDots(key: const ValueKey('typing'), loop: loop),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// Slide/scale/fade a message in as [progress] goes 0 → 1.
  Widget _enter({required double progress, required Offset from, required Alignment alignment, required Widget child}) {
    if (progress <= 0) return Opacity(opacity: 0, child: child);
    return Opacity(
      opacity: progress.clamp(0.0, 1.0),
      child: Transform.translate(
        offset: from * (1 - progress),
        child: Transform.scale(scale: 0.85 + 0.15 * progress, alignment: alignment, child: child),
      ),
    );
  }

  /// `.sp-out` / `.sp-bub`: WhatsApp-green out, white in, the tail
  /// corner at the bottom.
  Widget _bubble({required bool outgoing, required Widget child}) {
    const r = Radius.circular(16);
    const tail = Radius.circular(4);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: 12, vertical: outgoing ? 9 : 10),
      decoration: BoxDecoration(
        color: outgoing ? AppColors.waBubbleOut : AppColors.waBubbleIn,
        borderRadius: BorderRadius.only(
          topLeft: r,
          topRight: r,
          bottomLeft: outgoing ? r : tail,
          bottomRight: outgoing ? tail : r,
        ),
      ),
      child: child,
    );
  }
}

/// WhatsApp-style "typing…" indicator: three dots bouncing in turn.
class _TypingDots extends StatelessWidget {
  final double loop;
  const _TypingDots({super.key, required this.loop});

  @override
  Widget build(BuildContext context) {
    // 12 s loop → 1.2 s bounce cycle.
    final cycle = (loop * 10) % 1;
    return SizedBox(
      height: 19,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          final p = ((cycle - i * 0.15) % 1);
          final lift = p < 0.4 ? math.sin(p / 0.4 * math.pi) : 0.0;
          return Padding(
            padding: EdgeInsets.only(left: i == 0 ? 2 : 5, right: i == 2 ? 2 : 0),
            child: Transform.translate(
              offset: Offset(0, -4 * lift),
              child: Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: Color.lerp(AppColors.ink4, AppColors.ink2, lift),
                  shape: BoxShape.circle,
                ),
              ),
            ),
          );
        }),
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
const List<Shadow> _onGreen = [Shadow(color: Color(0x47235A0C), blurRadius: 2, offset: Offset(0, 1))];

/// The new UI's green (--gradBar): green to lime, a lime glow top-right and a
/// soft white one bottom-left.
class _SplashBackdrop extends StatelessWidget {
  const _SplashBackdrop();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(gradient: AppColors.evaGradient),
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(1, -1),
                radius: 1.2,
                colors: [Color(0x80D6FF78), Color(0x00D6FF78)],
                stops: [0, 0.55],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(-1, 1),
                radius: 1.2,
                colors: [Color(0x1AFFFFFF), Color(0x00FFFFFF)],
                stops: [0, 0.6],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
