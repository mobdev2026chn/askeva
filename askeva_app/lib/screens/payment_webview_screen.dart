import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart' show GlassIconButton;
import '../widgets/proto_ui.dart';

/// Renders the payment-gateway HTML returned by /payments/addWallet (or any
/// other PayU-style checkout page) inside the app, instead of handing off to
/// an external browser — matching how apps like BookMyShow keep the whole
/// payment flow in-app. The page (a self-submitting form) hands off to the
/// real gateway (UPI / card / netbanking) which we render natively in the
/// WebView; only non-http(s) deep links (upi://, intent://, specific UPI app
/// schemes) are handed off to the OS via url_launcher, since no WebView can
/// render a native app itself.
class PaymentWebViewScreen extends StatefulWidget {
  final String html;
  final String title;
  const PaymentWebViewScreen({super.key, required this.html, this.title = 'Secure Payment'});

  @override
  State<PaymentWebViewScreen> createState() => _PaymentWebViewScreenState();
}

class _PaymentWebViewScreenState extends State<PaymentWebViewScreen> {
  late final WebViewController _controller;
  bool _loading = true;
  bool _closed = false;

  // Schemes a WebView can never render itself — must be handed to the OS.
  static const _externalSchemes = {
    'upi',
    'tez',
    'phonepe',
    'paytmmp',
    'credpay',
    'bhim',
    'gpay',
    'amazonpay',
    'whatsapp',
    'intent',
    'market',
  };

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      // Android's default embedded-WebView user agent includes a "; wv)"
      // marker that tells the page it's running inside an app WebView, not
      // a real browser tab. PayU/most UPI gateways key their "is this app
      // actually launchable" pre-check off exactly that marker and disable
      // every UPI option (the red cross badges) as a safety fallback when
      // they see it, since a generic WebView historically couldn't reliably
      // resolve app intents. Presenting as plain Chrome Mobile removes that
      // false signal so the gateway runs its normal availability check.
      // On iPhone, present as Safari instead, so the gateway offers iOS app
      // links rather than Android intent:// ones.
      ..setUserAgent(
        defaultTargetPlatform == TargetPlatform.iOS
            ? 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 '
                '(KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1'
            : 'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) '
                'Chrome/128.0.0.0 Mobile Safari/537.36',
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (mounted) setState(() => _loading = true);
          },
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            final scheme = uri?.scheme.toLowerCase() ?? '';
            if (scheme.isNotEmpty && scheme != 'http' && scheme != 'https' && scheme != 'about') {
              _openExternally(request.url);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
          onWebResourceError: (_) {
            if (mounted) setState(() => _loading = false);
          },
        ),
      )
      ..loadHtmlString(widget.html, baseUrl: 'https://askeva.io/');
  }

  /// Android's `intent://host/path?query#Intent;scheme=upi;package=...;end`
  /// syntax (used by PayU/Chrome to route UPI "pay with app" buttons) isn't
  /// a real URI a plain WebView or `url_launcher` can resolve — the
  /// `scheme=`/`package=` live in the `;`-delimited fragment, not the URI
  /// itself, so launching it as-is matches no installed app and every UPI
  /// option shows as unavailable. Rebuild the real `scheme://host/path?query`
  /// deep link (e.g. `upi://pay?pa=...`) from those fragment fields so the
  /// OS can resolve the actual installed app directly.
  String _resolveIntentUrl(String url) {
    if (!url.startsWith('intent://')) return url;
    final hashIdx = url.indexOf('#Intent;');
    if (hashIdx == -1) return url;
    final head = url.substring('intent://'.length, hashIdx); // host/path?query
    final fragment = url.substring(hashIdx + '#Intent;'.length);
    String? scheme;
    for (final part in fragment.split(';')) {
      if (part.startsWith('scheme=')) {
        scheme = part.substring('scheme='.length);
        break;
      }
    }
    if (scheme == null || scheme.isEmpty) return url;
    return '$scheme://$head';
  }

  static const _paymentIntent = MethodChannel('askeva/payment_intent');

  Future<void> _openExternally(String url) async {
    debugPrint('[PaymentWebView] open app link: $url');
    bool opened = false;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        // Native handler (MainActivity): honours intent://…;package=… the way
        // Chrome does, falls back to any installed UPI app, then to the
        // gateway's own browser_fallback_url.
        final result = await _paymentIntent.invokeMethod<String>('open', {'url': url}) ?? 'none';
        debugPrint('[PaymentWebView] native open -> $result');
        if (result.startsWith('fallback:')) {
          await _controller.loadRequest(Uri.parse(result.substring('fallback:'.length)));
          return;
        }
        opened = result == 'opened';
      } else {
        final uri = Uri.tryParse(_resolveIntentUrl(url));
        if (uri != null) opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      debugPrint('[PaymentWebView] open app link failed: $e');
    }
    if (!opened && mounted) _showNoAppDialog(url);
  }

  /// No app on the phone can take the link (e.g. no UPI app installed):
  /// say so plainly and let the user pick another way to pay, instead of
  /// leaving them on the gateway's "Processing UPI Payment" screen.
  void _showNoAppDialog(String url) {
    final scheme = Uri.tryParse(_resolveIntentUrl(url))?.scheme.toLowerCase() ?? '';
    final isUpi = scheme == 'upi' || (_externalSchemes.contains(scheme) && scheme != 'whatsapp' && scheme != 'market');
    showDialog<void>(
      context: context,
      // `.dlg`: r24 card, heading-font title, soft + primary buttons.
      builder: (ctx) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isUpi ? 'No UPI app found' : 'Can\'t open this option',
                  style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
              const SizedBox(height: 12),
              Text(
                isUpi
                    ? 'No UPI app on this phone can take the payment. Install Google Pay, PhonePe, Paytm or BHIM, '
                        'or go back and pay with UPI ID, card or net banking.'
                    : 'No app on this phone can open this payment option. Please go back and choose another one.',
                style: AppText.sans(size: 12.5, weight: FontWeight.w500, color: AppColors.ink2, height: 1.5),
              ),
              const SizedBox(height: 18),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  ProtoButton.soft(
                    'Cancel payment',
                    small: true,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _finish();
                    },
                  ),
                  ProtoButton(
                    'Choose another option',
                    small: true,
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      if (await _controller.canGoBack()) await _controller.goBack();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _finish() {
    if (_closed) return;
    _closed = true;
    if (Navigator.of(context).canPop()) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _controller.canGoBack()) {
          await _controller.goBack();
        } else {
          _finish();
        }
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: Column(
          children: [
            // `.webpanel` bar: close, title, reload on the brand gradient.
            Container(
              width: double.infinity,
              decoration: const BoxDecoration(gradient: AppColors.evaGradient),
              padding: EdgeInsets.fromLTRB(6, MediaQuery.of(context).padding.top + 2, 6, 8),
              child: Row(
                children: [
                  GlassIconButton(icon: Icons.close_rounded, onTap: _finish, tooltip: 'Close'),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.sans(size: 16, weight: FontWeight.w800, color: Colors.white).copyWith(shadows: GlassIconButton.onGreenShadow),
                    ),
                  ),
                  GlassIconButton(icon: Icons.refresh_rounded, onTap: () => _controller.reload(), tooltip: 'Reload'),
                ],
              ),
            ),
            Expanded(
              child: SafeArea(
                top: false,
                child: Stack(
                  children: [
                    WebViewWidget(controller: _controller),
                    if (_loading)
                      const Center(child: CircularProgressIndicator(color: AppColors.evaGreen)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pushes [PaymentWebViewScreen] with the gateway HTML and returns once the
/// user closes it (true) or the push itself fails (false). Replaces the old
/// `openGatewayHtml` external-browser launch.
Future<bool> openGatewayInApp(BuildContext context, String html, {String title = 'Secure Payment'}) async {
  try {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => PaymentWebViewScreen(html: html, title: title)),
    );
    return true;
  } catch (_) {
    return false;
  }
}
