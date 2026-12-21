import 'package:flutter/material.dart';
import '../api/dto.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../widgets/common.dart';
import '../widgets/proto_ui.dart';

class MediaDocsLinksScreen extends StatefulWidget {
  final String name;
  final List<MessageDto> messages;

  const MediaDocsLinksScreen({
    super.key,
    required this.name,
    required this.messages,
  });

  @override
  State<MediaDocsLinksScreen> createState() => _MediaDocsLinksScreenState();
}

class _MediaDocsLinksScreenState extends State<MediaDocsLinksScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      setState(() {});
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Filter actual docs and links from conversation messages
    final docs = widget.messages.where((m) => m.type.contains('document') || m.type.contains('file')).toList();
    final links = widget.messages.where((m) => m.text.contains('http://') || m.text.contains('https://')).toList();

    // The new UI: the green header with a back button, then a white sheet
    // curving over it with the text tabs (`.ltabs`) and the lists.
    return Scaffold(
      backgroundColor: Colors.white,
      body: Column(
        children: [
          GreenHeaderBar(
            title: 'Media, links and docs',
            subtitle: widget.name,
            leading: GlassIconButton(
              icon: Icons.arrow_back_rounded,
              tooltip: 'Back',
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          Expanded(
            child: Transform.translate(
              offset: const Offset(0, -22),
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
                ),
                child: Column(
                  children: [
                    const SizedBox(height: 14),
                    AppTabBar(
                      tabs: const ['Media', 'Docs', 'Links'],
                      selected: _tabController.index,
                      onChanged: (i) => _tabController.animateTo(i),
                    ),
                    Expanded(
                      child: TabBarView(
                        controller: _tabController,
                        children: [
                          _mediaGrid(),
                          _docsList(docs),
                          _linksList(links),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _mediaGrid() {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: 12,
      itemBuilder: (context, index) {
        // The prototype's image tile (`.media.img`): a paper square with
        // the picture icon.
        return Container(
          decoration: BoxDecoration(
            color: AppColors.surface3,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Stack(
            children: [
              const Center(child: Icon(Icons.image_outlined, size: 28, color: AppColors.ink3)),
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999)),
                  child: Text('IMG ${index + 1}', style: AppText.sans(size: 9.5, weight: FontWeight.w800, color: AppColors.ink3)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _row({required IconData icon, required (Color, Color) pal, required String title, required String sub, Color? titleColor, int maxLines = 1}) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Row(
        children: [
          ProtoTile(icon, size: 40, pal: pal),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.sans(size: 14, weight: FontWeight.w700, color: titleColor ?? AppColors.ink)),
                const SizedBox(height: 2),
                Text(sub, style: ProtoText.t3()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _docsList(List<MessageDto> docs) {
    if (docs.isEmpty) {
      return const Center(child: ProtoEmptyState(icon: Icons.description_outlined, title: 'No documents shared yet'));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 40),
      itemCount: docs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final doc = docs[index];
        return _row(
          icon: Icons.description_outlined,
          pal: ProtoPal.purple,
          title: doc.text.isEmpty ? 'Document.pdf' : doc.text,
          sub: 'PDF · 1.2 MB',
        );
      },
    );
  }

  Widget _linksList(List<MessageDto> links) {
    if (links.isEmpty) {
      return const Center(child: ProtoEmptyState(icon: Icons.link_rounded, title: 'No links shared yet'));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 40),
      itemCount: links.length,
      separatorBuilder: (_, _) => const SizedBox(height: 2),
      itemBuilder: (context, index) {
        final link = links[index];
        return _row(
          icon: Icons.link_rounded,
          pal: ProtoPal.blue,
          title: link.text,
          sub: 'Link',
          titleColor: const Color(0xFF1D4FB8),
          maxLines: 2,
        );
      },
    );
  }
}

class StripePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFC0D5C5)
      ..strokeWidth = 10;
    for (double i = -size.height; i < size.width; i += 24) {
      canvas.drawLine(
        Offset(i, 0),
        Offset(i + size.height, size.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
