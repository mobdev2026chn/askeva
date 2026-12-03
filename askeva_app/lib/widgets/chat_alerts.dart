import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/app_scope.dart';
import '../api/dto.dart';
import '../shell/app_sidebar.dart' show kUnreadChatsCount;
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import 'common.dart';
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
        ValueListenableBuilder<int>(
          valueListenable: kUnreadChatsCount,
          builder: (context, count, _) {
            if (count <= 0) return const SizedBox.shrink();
            return Positioned(
              right: -2,
              top: -2,
              child: IgnorePointer(
                child: Container(
                  height: 18,
                  constraints: const BoxConstraints(minWidth: 18),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.danger,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: Text(count > 99 ? '99+' : '$count',
                      style: AppText.poppins(size: 10, weight: FontWeight.w800, color: Colors.white)),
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
    barrierColor: const Color(0x66000000),
    transitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, _, _) => const SizedBox.shrink(),
    transitionBuilder: (ctx, anim, _, _) {
      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
      return Align(
        alignment: Alignment.topCenter,
        child: FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, -0.1), end: Offset.zero).animate(curved),
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, MediaQuery.of(ctx).padding.top + 56, 12, 0),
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
    return Material(
      color: Colors.transparent,
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.6),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          boxShadow: AppColors.shadowMd,
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 14, 12),
              child: Row(
                children: [
                  Text('Chat alerts', style: AppText.poppins(size: 16, weight: FontWeight.w800, color: AppColors.ink)),
                  const SizedBox(width: 8),
                  if (rooms != null && rooms.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: AppColors.evaGreenDeep, borderRadius: BorderRadius.circular(10)),
                      child: Text('${rooms.length}', style: AppText.poppins(size: 10.5, weight: FontWeight.w800, color: Colors.white)),
                    ),
                  const Spacer(),
                  InkWell(
                    onTap: () => Navigator.of(context).maybePop(),
                    child: const Icon(Icons.close_rounded, size: 19, color: AppColors.ink3),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.line),
            if (rooms == null && !_failed)
              const SkeletonList(itemCount: 4, avatarSize: 42, padding: EdgeInsets.symmetric(vertical: 4))
            else if (rooms == null || rooms.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                child: Column(
                  children: [
                    Icon(_failed ? Icons.cloud_off_rounded : Icons.mark_chat_read_outlined, size: 30, color: AppColors.ink3),
                    const SizedBox(height: 8),
                    Text(_failed ? "Couldn't load chat alerts" : 'No new chat messages',
                        style: AppText.poppins(size: 13, weight: FontWeight.w600, color: AppColors.ink3)),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  itemCount: rooms.length,
                  separatorBuilder: (_, _) => const Padding(
                    padding: EdgeInsets.only(left: 70),
                    child: Divider(height: 1, color: AppColors.line),
                  ),
                  itemBuilder: (context, i) => _AlertRow(
                    room: rooms[i],
                    onTap: () => Navigator.of(context).pop(rooms[i]),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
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
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
        child: Row(
          children: [
            InitialsAvatar(initials: t.initials, color: t.color, size: 42, radius: 21),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.poppins(size: 14, weight: FontWeight.w700, color: const Color(0xFF1F2937))),
                  const SizedBox(height: 2),
                  Text(t.preview,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.poppins(size: 12.5, weight: FontWeight.w500, color: const Color(0xFF6B7280))),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (t.time.isNotEmpty)
                  Text(t.time, style: AppText.poppins(size: 11, weight: FontWeight.w600, color: AppColors.evaGreen)),
                const SizedBox(height: 4),
                Container(
                  height: 20,
                  constraints: const BoxConstraints(minWidth: 20),
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: AppColors.evaGreen, borderRadius: BorderRadius.circular(10)),
                  child: Text(count > 99 ? '99+' : '$count',
                      style: AppText.poppins(size: 10.5, weight: FontWeight.w800, color: Colors.white)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
