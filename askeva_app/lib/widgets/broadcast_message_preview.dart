import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'media_viewer.dart';

/// Draws a sent broadcast message inside the log preview's chat bubble the
/// way the web's Broadcast-Logs phone preview does. `data` is the recipient
/// record's `data`: when it holds a `template` the template is drawn (header,
/// body, footer, carousel cards, buttons); otherwise the WhatsApp message
/// itself (text, media, location, interactive list/buttons/flow/order).
class BroadcastMessagePreview extends StatelessWidget {
  const BroadcastMessagePreview({super.key, required this.data, this.fallbackText});

  final Map<String, dynamic> data;

  /// Shown only when the record has nothing the preview can draw.
  final String? fallbackText;

  // The new UI's chat bubble (`.msg`, `.tpbtn`, `.tphead`).
  static const _bodyColor = Color(0xFF1A2314);
  static const _btnText = Color(0xFF0077E6);
  static const _btnIcon = Color(0xFF0077E6);
  static const _replyIcon = Color(0xFF0077E6);
  static const _btnLine = Color(0x1A15231A);
  static const _listBlue = Color(0xFF60BAFF);
  static const _payGreen = Color(0xFF1EA443);

  @override
  Widget build(BuildContext context) {
    final template = _map(data['template']);
    final children = template != null ? _template(context, template) : _message(context);
    if (children.isEmpty) {
      final f = (fallbackText ?? '').trim();
      children.add(Text(
        f.isNotEmpty ? f : 'No preview available',
        style: f.isNotEmpty
            ? _body
            : AppText.poppins(size: 11, color: AppColors.ink4).copyWith(fontStyle: FontStyle.italic),
      ));
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  // ── Template ─────────────────────────────────────────────────────────────

  List<Widget> _template(BuildContext context, Map<String, dynamic> t) {
    final out = <Widget>[];
    final headerType = _str(t['headerType']).toLowerCase();
    final header = _str(t['header']);
    if (header.isNotEmpty) {
      if (headerType == 'text' || _str(t['category']).toUpperCase() == 'AUTHENTICATION') {
        out.add(_heading(header));
      } else if (headerType == 'image') {
        out.add(_image(context, header));
      } else if (headerType == 'video') {
        out.add(_video(context, header));
      } else if (headerType == 'file' || headerType == 'document') {
        out.add(_document(context, header, 'Document'));
      }
    }

    final message = _str(t['message']);
    if (message.isNotEmpty) out.add(Text(message, style: _body));

    final footer = _str(t['footer']);
    if (footer.isNotEmpty) {
      out.add(Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(footer, style: AppText.sans(size: 11, weight: FontWeight.w500, color: AppColors.ink3)),
      ));
    }

    final cards = _maps(t['cards']);
    if (cards.isNotEmpty) {
      out.add(Padding(padding: const EdgeInsets.only(top: 8), child: _CardCarousel(cards: cards)));
    }

    for (final a in _maps(t['actions'])) {
      final type = _str(a['type']);
      final text = _str(a['text']).isNotEmpty ? _str(a['text']) : _str(_map(a['reply'])?['title']);
      if (type == 'phone') {
        out.add(_filledButton(Icons.phone_rounded, _btnIcon, text));
      } else if (type == 'url') {
        out.add(_filledButton(Icons.open_in_new_rounded, _btnIcon, text));
      } else if (type == 'quickReply' || type == 'reply') {
        out.add(_filledButton(Icons.reply_rounded, _replyIcon, text));
      }
    }
    return out;
  }

  // ── Plain WhatsApp message ───────────────────────────────────────────────

  List<Widget> _message(BuildContext context) {
    final q = data;
    if (q.isEmpty) return [];
    final out = <Widget>[];
    final type = _str(q['type']);
    final h = _map(q['interactive']);
    final hHeader = _map(h?['header']);
    final hType = _str(hHeader?['type']);
    final iType = _str(h?['type']);
    final action = _map(h?['action']);

    String link(String key) {
      final own = _str(_map(q[key])?['link']);
      return own.isNotEmpty ? own : _str(_map(hHeader?[key])?['link']);
    }

    if (type == 'image' || hType == 'image') {
      final url = link('image');
      if (url.isNotEmpty) out.add(_image(context, url));
    }
    if (type == 'video' || hType == 'video') {
      final url = link('video');
      if (url.isNotEmpty) out.add(_video(context, url));
    }
    if (type == 'document' || hType == 'document') {
      final name = _str(_map(q['document'])?['filename']).isNotEmpty
          ? _str(_map(q['document'])?['filename'])
          : _str(_map(hHeader?['document'])?['filename']);
      out.add(_document(context, link('document'), name.isNotEmpty ? name : 'Document'));
    }
    if (type == 'audio' || hType == 'audio') out.add(_audio(context, link('audio')));
    if (type == 'sticker') {
      final url = _str(_map(q['sticker'])?['link']);
      if (url.isNotEmpty) {
        out.add(Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Image.network(url, width: 100, errorBuilder: (_, _, _) => const SizedBox.shrink()),
        ));
      }
    }
    if (type == 'location') out.add(_location(_map(q['location']) ?? const {}));

    final headerText = _str(hHeader?['text']);
    if (headerText.isNotEmpty && hType == 'text' && iType != 'product_list') out.add(_heading(headerText));

    if (iType == 'product_list' || (_str(action?['catalog_id']).isNotEmpty && iType != 'list')) {
      final sections = _maps(action?['sections']);
      final count = sections.isEmpty ? 0 : _maps(sections.first['product_items']).length;
      out.add(_infoBox(Icons.shopping_bag_outlined, AppColors.ink4, 'View catalog on WhatsApp', '$count items'));
    }
    if (iType == 'order_details') {
      final order = _map(_map(action?['parameters'])?['order']);
      final items = _maps(order?['items']);
      final name = items.isEmpty ? '' : _str(items.first['name']);
      out.add(_infoBox(Icons.shopping_cart_outlined, _payGreen, 'Order details', name.isNotEmpty ? name : 'Order'));
    }

    final bodyText = _str(_map(h?['body'])?['text']);
    if (iType == 'flow') {
      if (bodyText.isNotEmpty) out.add(Text(bodyText, style: _body.copyWith(color: AppColors.ink)));
      out.add(const Divider(height: 14, color: Color(0xFFCCCCCC)));
      out.add(_linkRow(Icons.edit_outlined, _str(_map(action?['parameters'])?['flow_cta']), _listBlue));
    } else if (bodyText.isNotEmpty && iType != 'product_list') {
      out.add(Text(bodyText, style: _body));
    }

    if (h == null) {
      final text = _plainText(q);
      if (text.isNotEmpty) out.add(Text(text, style: _body));
    }

    final footer = _str(_map(h?['footer'])?['text']);
    if (footer.isNotEmpty) {
      out.add(Text(footer, style: AppText.poppins(size: 10.5, color: _bodyColor.withValues(alpha: 0.8))));
    }

    if (iType == 'order_details') {
      for (final label in const ['Review and pay', 'Pay now']) {
        out.add(const Divider(height: 1, color: Color(0xFFCCCCCC)));
        out.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 7),
          child: Center(child: Text(label, style: AppText.poppins(size: 11.5, color: _payGreen))),
        ));
      }
    }
    if (iType == 'location_request_message') out.add(_linkRow(Icons.location_on_outlined, 'Send location', _btnText));
    if (iType == 'address_message') out.add(_linkRow(Icons.location_on_outlined, 'Enter address', _btnText));
    final listButton = _str(action?['button']);
    if (iType == 'list' && listButton.isNotEmpty) {
      out.add(const Divider(height: 12, color: Color(0xFFCCCCCC)));
      out.add(_linkRow(Icons.format_list_bulleted_rounded, listButton, _listBlue));
    }
    final ctaText = _str(_map(action?['parameters'])?['display_text']);
    if (iType == 'cta_url' && ctaText.isNotEmpty) out.add(_outlinedButton(Icons.open_in_new_rounded, _btnIcon, ctaText));

    for (final b in _maps(action?['buttons'])) {
      final text = _str(b['text']).isNotEmpty ? _str(b['text']) : _str(_map(b['reply'])?['title']);
      final icon = switch (_str(b['type'])) {
        'phone' => (Icons.phone_rounded, _btnIcon),
        'url' => (Icons.open_in_new_rounded, _btnIcon),
        'quickReply' || 'reply' => (Icons.reply_rounded, _replyIcon),
        _ => null,
      };
      out.add(_outlinedButton(icon?.$1, icon?.$2, text.isNotEmpty ? text : 'Button'));
    }
    return out;
  }

  /// The web's caption/text pick for a message without `interactive`.
  static String _plainText(Map<String, dynamic> q) {
    final type = _str(q['type']);
    final key = switch (type) {
      'text' => 'body',
      'image' || 'document' || 'video' => 'caption',
      _ => null,
    };
    return key == null ? '' : _str(_map(q[type])?[key]);
  }

  // ── Pieces ───────────────────────────────────────────────────────────────

  static TextStyle get _body => AppText.sans(size: 13, weight: FontWeight.w500, color: _bodyColor, height: 1.45);

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Text(text, style: AppText.sans(size: 13, weight: FontWeight.w700, color: _bodyColor)),
      );

  Widget _image(BuildContext context, String url) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: GestureDetector(
          onTap: () => openMedia(context, url, kind: MediaKind.image),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(
              url,
              width: double.infinity,
              fit: BoxFit.cover,
              loadingBuilder: (_, child, progress) => progress == null
                  ? child
                  : _mediaBox(const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))),
              // `.tphead.img`: a warm gradient with an image glyph.
              errorBuilder: (_, _, _) => Container(
                height: 120,
                width: double.infinity,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFFDF1DD), Color(0xFFF9D9A8)]),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.image_outlined, size: 28, color: Color(0xFF8A5A00)),
              ),
            ),
          ),
        ),
      );

  Widget _video(BuildContext context, String url) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: GestureDetector(
          onTap: () => openMedia(context, url, kind: MediaKind.video),
          child: Container(
            height: 120,
            width: double.infinity,
            decoration: BoxDecoration(color: AppColors.ink, borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.play_arrow_rounded, size: 34, color: Colors.white),
          ),
        ),
      );

  Widget _document(BuildContext context, String url, String name) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: GestureDetector(
          onTap: url.isEmpty ? null : () => openMedia(context, url, kind: MediaKind.document, fileName: name == 'Document' ? '' : name),
          // `.tphead.doc`: a peach strip with the file icon and name.
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(color: AppColors.dangerBg, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              const Icon(Icons.description_outlined, size: 22, color: Color(0xFFC2410C)),
              const SizedBox(width: 8),
              Expanded(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 12, weight: FontWeight.w700, color: const Color(0xFFC2410C)))),
            ]),
          ),
        ),
      );

  Widget _audio(BuildContext context, String url) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: GestureDetector(
          onTap: url.isEmpty ? null : () => openMedia(context, url, kind: MediaKind.document),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(color: const Color(0xFFF3F3F3), borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              const Icon(Icons.play_circle_fill_rounded, size: 24, color: AppColors.evaGreen),
              const SizedBox(width: 8),
              Text('Audio', style: AppText.poppins(size: 11.5, color: AppColors.ink)),
            ]),
          ),
        ),
      );

  Widget _location(Map<String, dynamic> loc) {
    final lat = _str(loc['latitude']);
    final lng = _str(loc['longitude']);
    final name = _str(loc['name']);
    final address = _str(loc['address']);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GestureDetector(
        onTap: lat.isEmpty || lng.isEmpty
            ? null
            : () => launchUrl(Uri.parse('https://www.google.com/maps?q=$lat,$lng'), mode: LaunchMode.externalApplication),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _mediaBox(const Icon(Icons.location_on_rounded, size: 26, color: Color(0xFF1EA433)), height: 100),
          const SizedBox(height: 6),
          Text(name.isNotEmpty ? name : 'Location', style: AppText.poppins(size: 11.5, weight: FontWeight.w600, color: AppColors.ink)),
          if (address.isNotEmpty) Text(address, style: AppText.poppins(size: 10.5, color: AppColors.ink3)),
        ]),
      ),
    );
  }

  static Widget _mediaBox(Widget child, {double height = 120}) => Container(
        height: height,
        width: double.infinity,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: const Color(0xFFF0F0F0), borderRadius: BorderRadius.circular(8)),
        child: child,
      );

  Widget _infoBox(IconData icon, Color iconColor, String title, String subtitle) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(color: const Color(0xFFF7F8FA), borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: AppText.poppins(size: 11, weight: FontWeight.w600, color: AppColors.ink)),
              Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 10.5, color: const Color(0xFF667781))),
            ]),
          ),
        ]),
      );

  Widget _linkRow(IconData icon, String text, Color color) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Flexible(child: Text(text, overflow: TextOverflow.ellipsis, style: AppText.poppins(size: 11.5, color: color))),
        ]),
      );

  /// Template buttons (`.tpbtn`): a bold blue label under a hairline.
  Widget _filledButton(IconData icon, Color iconColor, String text) => _tpButton(icon, iconColor, text);

  /// Interactive-message buttons, drawn the same way.
  Widget _outlinedButton(IconData? icon, Color? iconColor, String text) => _tpButton(icon, iconColor, text);

  Widget _tpButton(IconData? icon, Color? iconColor, String text) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.fromLTRB(4, 9, 4, 3),
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: _btnLine))),
        child: _buttonLabel(icon, iconColor, text),
      );

  Widget _buttonLabel(IconData? icon, Color? iconColor, String text) => Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[Icon(icon, size: 14, color: iconColor), const SizedBox(width: 5)],
          Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppText.sans(size: 13, weight: FontWeight.w700, color: _btnText))),
        ],
      );
}

/// Carousel template cards, one at a time with arrows, like the web preview.
class _CardCarousel extends StatefulWidget {
  const _CardCarousel({required this.cards});
  final List<Map<String, dynamic>> cards;

  @override
  State<_CardCarousel> createState() => _CardCarouselState();
}

class _CardCarouselState extends State<_CardCarousel> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final n = widget.cards.length;
    final i = _index.clamp(0, n - 1);
    return Row(children: [
      if (n > 1) _arrow(Icons.chevron_left_rounded, i > 0 ? () => setState(() => _index = i - 1) : null),
      Expanded(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 250),
          child: KeyedSubtree(key: ValueKey(i), child: _card(context, widget.cards[i])),
        ),
      ),
      if (n > 1) _arrow(Icons.chevron_right_rounded, i < n - 1 ? () => setState(() => _index = i + 1) : null),
    ]);
  }

  Widget _arrow(IconData icon, VoidCallback? onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: const Color(0xFFE0E0E0))),
          child: Icon(icon, size: 14, color: onTap == null ? AppColors.ink4.withValues(alpha: 0.5) : AppColors.ink2),
        ),
      );

  Widget _card(BuildContext context, Map<String, dynamic> c) {
    final type = _str(c['headerType']).toUpperCase();
    final header = _str(c['header']);
    final message = _str(c['message']);
    final actions = _maps(c['actions']).map((a) => carouselButtonLabel(_str(a['text']))).where((s) => s.isNotEmpty).toList();
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF1EA433)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (header.isNotEmpty && type == 'IMAGE')
          GestureDetector(
            onTap: () => openMedia(context, header, kind: MediaKind.image),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: Image.network(header, height: 90, width: double.infinity, fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(height: 90, color: const Color(0xFFF0F0F0))),
            ),
          ),
        if (header.isNotEmpty && type == 'VIDEO')
          GestureDetector(
            onTap: () => openMedia(context, header, kind: MediaKind.video),
            child: Container(
              height: 90,
              width: double.infinity,
              decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(5)),
              child: const Icon(Icons.play_circle_fill_rounded, size: 30, color: Colors.white),
            ),
          ),
        if (message.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(message, textAlign: TextAlign.center, style: AppText.poppins(size: 10.5, weight: FontWeight.w400, color: AppColors.ink)),
          ),
        if (actions.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(alignment: WrapAlignment.center, spacing: 4, runSpacing: 4, children: [
              for (final a in actions)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF6FFED),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: const Color(0xFF28A745)),
                  ),
                  child: Text(a, style: AppText.poppins(size: 10, color: const Color(0xFF389E0D))),
                ),
            ]),
          ),
      ]),
    );
  }
}

/// The web's label for a carousel card button: a space before each capital
/// and the first letter upper-cased ("visitWebsite" → "Visit Website").
@visibleForTesting
String carouselButtonLabel(String text) {
  final spaced = text.replaceAllMapped(RegExp('[A-Z]'), (m) => ' ${m[0]}').replaceAll(RegExp(r'\s+'), ' ').trim();
  return spaced.isEmpty ? spaced : spaced[0].toUpperCase() + spaced.substring(1);
}

String _str(dynamic v) {
  if (v == null) return '';
  final s = v.toString().trim();
  return s == 'null' || s == 'undefined' ? '' : s;
}

Map<String, dynamic>? _map(dynamic v) => v is Map ? v.cast<String, dynamic>() : null;

List<Map<String, dynamic>> _maps(dynamic v) =>
    v is List ? v.whereType<Map>().map((m) => m.cast<String, dynamic>()).toList() : const [];
