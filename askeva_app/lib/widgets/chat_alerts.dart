import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/dto.dart';
import '../shell/app_sidebar.dart' show kUnreadChatsCount;
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../theme/chat_style.dart';
import 'common.dart';
import 'proto_ui.dart';
import 'skeleton.dart';

/// Bell for the Chats header. Only chat alerts: the chats with unread
/// messages, like the "New message from …" alerts on my.askeva.io. Lead,
/// appointment and other alerts stay in the Dashboard bell.
class ChatAlertsButton extends StatelessWidget {
  /// Called with the chat the user picked from the panel.
  final ValueChanged<ChatRoomDto> onOpenChat;

  const ChatAlertsButton({super.key, required this.onOpenChat});

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        GlassIconButton(
          icon: Icons.notifications_none_rounded,
          tooltip: 'Chat alerts',
          onTap: () async {
            final room = await showChatAlertsPanel(context);
            if (room != null) onOpenChat(room);
          },
        ),
        // The prototype's red count badge (`.hbadge.red`) on the bell.
        ValueListenableBuilder<int>(
          valueListenable: kUnreadChatsCount,
          builder: (context, count, _) {
            if (count <= 0) return const SizedBox.shrink();
            return Positioned(
              right: 2,
              top: 3,
              child: IgnorePointer(
                child: Container(
                  height: 20,
                  constraints: const BoxConstraints(minWidth: 20),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: Text(count > 99 ? '99+' : '$count',
                      style: AppText.sans(size: 10, weight: FontWeight.w800, color: Colors.white, height: 1)),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Drops the chat alerts panel from the top. Resolves to the chat the user
/// tapped, or null when dismissed.
Future<ChatRoomDto?> showChatAlertsPanel(BuildContext context) {
  return showGeneralDialog<ChatRoomDto>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Chat alerts',
    barrierColor: const Color(0x7309180E),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (_, _, _) => const SizedBox.shrink(),
    transitionBuilder: (ctx, anim, _, _) {
      final curved = CurvedAnimation(parent: anim, curve: const Cubic(0.2, 0.9, 0.2, 1));
      return Align(
        alignment: Alignment.topCenter,
        child: FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, -0.12), end: Offset.zero).animate(curved),
            child: Padding(
              padding: EdgeInsets.fromLTRB(10, MediaQuery.of(ctx).padding.top + 8, 10, 0),
              child: const _ChatAlertsCard(),
            ),
          ),
        ),
      );
    },
  );
}

class _ChatAlertsCard extends StatefulWidget {
  const _ChatAlertsCard();

  @override
  State<_ChatAlertsCard> createState() => _ChatAlertsCardState();
}

class _ChatAlertsCardState extends State<_ChatAlertsCard> {
  List<ChatRoomDto>? _rooms;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Same unread rule as the Chats list: the server's unread state, plus
  /// chats the user marked unread themselves.
  Future<void> _load() async {
    final chat = AppScope.of(context).chat;
    try {
      final prefs = await SharedPreferences.getInstance();
      final markedUnread = (prefs.getStringList('marked_unread_numbers') ?? const []).toSet();
      final rooms = await chat.fetchRooms(filter: 'live');
      final unread = rooms
          .where((r) => markedUnread.contains(r.userNumber) || r.unread > 0 || !r.lastMessageRead)
          .toList()
        ..sort((a, b) => (b.updatedAt ?? DateTime(0)).compareTo(a.updatedAt ?? DateTime(0)));
      if (!mounted) return;
      setState(() => _rooms = unread);
      kUnreadChatsCount.value = unread.length;
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rooms = _rooms;
    // The prototype's top panel (`.tpanel`): a white 26px-cornered card with
    // the title, the count pill and the close square, then the chats.
    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.78),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(26),
          boxShadow: const [BoxShadow(color: Color(0x4D09180E), blurRadius: 50, offset: Offset(0, 20))],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
              child: Row(
                children: [
                  Text('Chat alerts', style: AppText.display(size: 19, weight: FontWeight.w700, letterSpacing: -0.3)),
                  if (rooms != null && rooms.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    _CountPill(rooms.length),
                  ],
                  const Spacer(),
                  ProtoIconButton(Icons.close_rounded, tooltip: 'Close', onTap: () => Navigator.of(context).maybePop()),
                ],
              ),
            ),
            if (rooms == null && !_failed)
              const SkeletonList(itemCount: 4, avatarSize: 46, dividers: false, padding: EdgeInsets.only(bottom: 8))
            else if (rooms == null || rooms.isEmpty)
              ProtoEmptyState(
                icon: _failed ? Icons.cloud_off_rounded : Icons.done_all_rounded,
                title: _failed ? "Couldn't load chat alerts" : 'No new chat messages',
              )
            else
              Flexible(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 420),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                    itemCount: rooms.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 2),
                    itemBuilder: (context, i) => _AlertRow(
                      room: rooms[i],
                      onTap: () => Navigator.of(context).pop(rooms[i]),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The green count pill of the panel (`.pill` on `--deep`).
class _CountPill extends StatelessWidget {
  final int count;
  const _CountPill(this.count);
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        constraints: const BoxConstraints(minWidth: 24),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(999)),
        child: Text(count > 99 ? '99+' : '$count', style: AppText.sans(size: 10.5, weight: FontWeight.w800, color: Colors.white)),
      );
}

class _AlertRow extends StatelessWidget {
  final ChatRoomDto room;
  final VoidCallback onTap;

  const _AlertRow({required this.room, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final t = room.toThread();
    final count = room.unread > 0 ? room.unread : 1;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            ChatAvatar(initials: t.initials, size: 46),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(chatPhoneLabel(t.name), maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t1()),
                  const SizedBox(height: 2),
                  Text(t.preview, maxLines: 1, overflow: TextOverflow.ellipsis, style: ProtoText.t2()),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (t.time.isNotEmpty)
                  Text(t.time, style: AppText.sans(size: 11, weight: FontWeight.w700, color: AppColors.evaGreenDark)),
                const SizedBox(height: 4),
                _CountPill(count),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
