import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';
import '../widgets/settings_extra.dart'; // For SettingsSubScaffold

/// "About" — app version, Meta partnership, and Terms & Conditions summary.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  String _appVersion = 'v1.0.0+1';

  @override
  void initState() {
    super.initState();
    _loadAppVersion();
  }

  Future<void> _loadAppVersion() async {
    try {
      final packageInfo = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() {
          _appVersion = 'v${packageInfo.version}+${packageInfo.buildNumber}';
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return SettingsSubScaffold(
      title: 'About',
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 30),
        children: [
          // `.gcard`: the green brand card.
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: AppColors.evaGradient,
              borderRadius: BorderRadius.circular(22),
              boxShadow: const [BoxShadow(color: Color(0x4056C221), blurRadius: 24, offset: Offset(0, 10))],
            ),
            child: Column(
              children: [
                Text.rich(
                  TextSpan(children: const [
                    TextSpan(text: 'Ask'),
                    TextSpan(text: 'EVA', style: TextStyle(color: AppColors.evaLimeGlow)),
                  ]),
                  style: AppText.display(size: 29, weight: FontWeight.w600, color: Colors.white).copyWith(shadows: GlassIconButton.onGreenShadow),
                ),
                const SizedBox(height: 6),
                Text(
                  'WhatsApp Business, simplified',
                  style: AppText.sans(size: 12, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.85))
                      .copyWith(shadows: GlassIconButton.onGreenShadow),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _card([
            ProtoKV('App Version', value: _appVersion),
            const ProtoKV('Meta Partner', value: 'Official WhatsApp Business Solution Provider'),
            ProtoKV(
              'Terms & Conditions',
              last: true,
              valueWidget: Text.rich(
                TextSpan(children: [
                  const WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: Padding(
                      padding: EdgeInsets.only(right: 4),
                      child: Icon(Icons.check_rounded, size: 15, color: AppColors.evaGreenDark),
                    ),
                  ),
                  TextSpan(
                    text: 'Terms and conditions accepted',
                    style: AppText.sans(size: 13, weight: FontWeight.w800, color: AppColors.evaGreenDark),
                  ),
                ]),
                textAlign: TextAlign.right,
              ),
            ),
          ]),
          const SizedBox(height: 12),
          _card([
            Text('Good to know', style: AppText.sans(size: 14, weight: FontWeight.w800, color: AppColors.ink)),
            const SizedBox(height: 10),
            _bullet('Important Billing Changes — Effective July 1, 2025'),
            _bullet('Pricing Update — Effective January 1, 2026'),
            _bullet('Messaging limits follow your Meta WhatsApp tier and policy.'),
            _bullet('Data is processed per our Privacy Policy & WhatsApp Business terms.', last: true),
          ]),
        ],
      ),
    );
  }

  Widget _card(List<Widget> children) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE9EFE6)),
          boxShadow: const [BoxShadow(color: Color(0x0A15231A), blurRadius: 2, offset: Offset(0, 1))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      );

  Widget _bullet(String text, {bool last = false}) {
    return Padding(
      padding: EdgeInsets.only(bottom: last ? 0 : 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(Icons.check_circle_outline_rounded, size: 16, color: AppColors.evaGreen),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: ProtoText.t2())),
        ],
      ),
    );
  }
}
