import 'package:flutter/material.dart';

import '../data/models.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';

/// Company profile detail: the new UI's green header bar (back, title, more)
/// with the company's avatar and name, then info cards on the page.
class CompanyProfileScreen extends StatelessWidget {
  final Company company;
  const CompanyProfileScreen({super.key, required this.company});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: AppColors.surface2,
      body: Column(
        children: [
          GreenHeaderBar(
            title: 'Company',
            leading: GlassIconButton(icon: Icons.arrow_back_rounded, tooltip: 'Back', onTap: () => Navigator.of(context).pop()),
            actions: const [GlassIconButton(icon: Icons.more_horiz_rounded, tooltip: 'More')],
            bottom: Row(
              children: [
                Container(
                  width: 64,
                  height: 64,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withValues(alpha: 0.5), width: 3),
                  ),
                  child: Text(company.shortName, style: AppText.display(size: 22, weight: FontWeight.w700, color: AppColors.ink)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(company.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.display(size: 20, weight: FontWeight.w700, color: Colors.white, letterSpacing: -0.4)
                              .copyWith(shadows: GlassIconButton.onGreenShadow)),
                      const SizedBox(height: 2),
                      Text(company.email,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.sans(size: 12, weight: FontWeight.w500, color: Colors.white.withValues(alpha: 0.88))),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _chip(Icons.people_alt_outlined, '${company.leadCount} leads'),
                          _chip(Icons.verified_outlined, 'Verified'),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -22),
              child: Container(
                decoration: const BoxDecoration(
                  color: AppColors.surface2,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
                ),
                clipBehavior: Clip.antiAlias,
                child: MediaQuery(
                  data: mq.copyWith(padding: mq.padding.copyWith(top: 0)),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 18, 16, 30),
                    children: [
                      AppCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const ProtoTile(Icons.info_outline_rounded, size: 38, pal: (AppColors.evaGreen50, AppColors.evaGreen)),
                                const SizedBox(width: 10),
                                Text('About', style: AppText.display(size: 15, weight: FontWeight.w700, letterSpacing: -0.4, color: AppColors.ink)),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              '${company.name} is an active organisation on AskEva with ${company.leadCount} associated leads. Conversations are handled by the Sales team and synced in real-time.',
                              style: AppText.sans(size: 13, weight: FontWeight.w500, color: AppColors.ink2, height: 1.55),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      AppCard(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        child: Column(
                          children: [
                            _infoRow(Icons.phone_outlined, 'Phone', '+91 90011 22890'),
                            _infoRow(Icons.mail_outline_rounded, 'Email', company.email),
                            _infoRow(Icons.language_rounded, 'Website', 'www.${company.shortName.toLowerCase()}.com', link: true),
                            _infoRow(Icons.location_on_outlined, 'Address', 'Koregaon Park, Pune, MH 411001', last: true),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 5),
          Text(label, style: AppText.sans(size: 11, weight: FontWeight.w700, color: Colors.white)),
        ],
      ),
    );
  }

  /// `rowLink()`-style row: paper icon tile, muted label over the value.
  Widget _infoRow(IconData icon, String k, String v, {bool last = false, bool link = false}) {
    return Container(
      decoration: BoxDecoration(
        border: last ? null : const Border(bottom: BorderSide(color: AppColors.line2)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        children: [
          ProtoTile(icon, size: 38, pal: (AppColors.surface3, AppColors.ink)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(k, style: ProtoText.t3()),
                const SizedBox(height: 2),
                Text(v,
                    style: AppText.sans(size: 14, weight: FontWeight.w600, color: link ? AppColors.evaGreenDark : AppColors.ink, height: 1.4)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
