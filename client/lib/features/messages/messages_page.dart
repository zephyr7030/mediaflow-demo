import 'package:material_ui/material_ui.dart';

import '../../app/theme.dart';
import '../../l10n/app_strings.dart';
import '../../widgets/unsupported.dart';

/// Layout only: every entry answers "not supported in this demo".
class MessagesPage extends StatelessWidget {
  const MessagesPage({super.key});

  static const _avatarColors = [
    Color(0xFF5B8DEF),
    Color(0xFFE9896A),
    Color(0xFF4DB6AC),
    Color(0xFFB085F5),
    Color(0xFFE6B450),
    Color(0xFF7CB46B),
  ];

  @override
  Widget build(BuildContext context) {
    final s = AppStrings.of(context);
    final friends = s.sampleFriends;
    final chats = s.sampleChats;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.background,
        scrolledUnderElevation: 0,
        centerTitle: true,
        title: Text(
          s.tabMessages,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.search),
            tooltip: s.search,
            onPressed: () => showUnsupported(context),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            children: [
              SizedBox(
                height: 104,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  itemCount: friends.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 18),
                  itemBuilder: (context, i) => GestureDetector(
                    onTap: () => showUnsupported(context),
                    child: SizedBox(
                      width: 60,
                      child: Column(
                        children: [
                          _Avatar(
                            name: friends[i],
                            color: _avatarColors[i],
                            size: 58,
                            online: i < 3,
                          ),
                          const SizedBox(height: 6),
                          Text(
                            friends[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: AppColors.secondaryText),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              _Entry(
                leading: const _IconBadge(icon: Icons.people_alt, color: Color(0xFF3D8BFF)),
                title: s.newFollowers,
                subtitle: s.newFollowersHint,
              ),
              _Entry(
                leading: const _IconBadge(icon: Icons.favorite, color: AppColors.accent),
                title: s.interactions,
                subtitle: s.interactionsHint,
                unread: 3,
              ),
              _Entry(
                leading: const _IconBadge(icon: Icons.notifications, color: Color(0xFF8A7BFF)),
                title: s.systemNotice,
                subtitle: s.systemNoticeHint,
              ),
              for (var i = 0; i < chats.length; i++)
                _Entry(
                  leading: _Avatar(name: friends[i], color: _avatarColors[i], size: 52),
                  title: friends[i],
                  subtitle: chats[i].$1,
                  time: chats[i].$2,
                  unread: i == 0 ? 1 : 0,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Entry extends StatelessWidget {
  const _Entry({
    required this.leading,
    required this.title,
    required this.subtitle,
    this.time,
    this.unread = 0,
  });

  final Widget leading;
  final String title;
  final String subtitle;
  final String? time;
  final int unread;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => showUnsupported(context),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 16, color: Colors.white)),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: AppColors.secondaryText),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (time != null)
                  Text(time!, style: const TextStyle(fontSize: 12, color: AppColors.secondaryText)),
                if (unread > 0)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: AppColors.accent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '$unread',
                      style: const TextStyle(fontSize: 11, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon, required this.color});

  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CircleAvatar(
      radius: 26,
      backgroundColor: color,
      child: Icon(icon, color: Colors.white, size: 26),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.color, required this.size, this.online = false});

  final String name;
  final Color color;
  final double size;
  final bool online;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        CircleAvatar(
          radius: size / 2,
          backgroundColor: color,
          child: Text(
            name.characters.first,
            style: TextStyle(
              fontSize: size * 0.4,
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (online)
          Positioned(
            right: 1,
            bottom: 1,
            child: Container(
              width: 14,
              height: 14,
              decoration: BoxDecoration(
                color: const Color(0xFF35C759),
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.background, width: 2),
              ),
            ),
          ),
      ],
    );
  }
}
