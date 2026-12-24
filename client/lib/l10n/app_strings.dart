import 'package:flutter/widgets.dart';

class AppStrings {
  const AppStrings(this.locale);

  final Locale locale;

  bool get isEn => locale.languageCode == 'en';

  String get appTitle => 'MediaFlow';
  String get tabVideo => isEn ? 'Video' : '视频';
  String get tabAudio => isEn ? 'Audio' : '音频';
  String get retry => isEn ? 'Retry' : '重试';
  String get loading => isEn ? 'Loading...' : '加载中...';
  String get loadFailed => isEn ? 'Load failed' : '加载失败';
  String get playbackError => isEn ? 'Playback error' : '播放失败';
  String get likeFailed => isEn ? 'Like sync failed, reverted.' : '点赞同步失败，已恢复原状态';
  String get offlineBanner => isEn ? 'Weak network / offline' : '弱网 / 离线';
  String get details => isEn ? 'Details' : '详情';
  String get comments => isEn ? 'Comments' : '评论';
  String get noComments => isEn ? 'No comments yet' : '暂无评论';
  String get writeComment => isEn ? 'Write a comment...' : '写下你的评论...';
  String get nickname => isEn ? 'Nickname' : '昵称';
  String get defaultAuthor => isEn ? 'Demo Guest' : '演示用户';
  String get send => isEn ? 'Send' : '发送';
  String get commentSent => isEn ? 'Comment posted' : '评论已发送';
  String get commentFailed => isEn ? 'Failed to post comment' : '发送评论失败';
  String get qualityAuto => isEn ? 'Auto' : '自动';
  String get quality720 => '720p';
  String get quality360 => '360p';
  String get qualityLabel => isEn ? 'Quality' : '清晰度';
  String get languageLabel => isEn ? 'EN / 中' : '中 / EN';
  String get cachedBadge => isEn ? 'Cached' : '已缓存';
  String get audioQueue => isEn ? 'Audio Queue' : '播放队列';
  String get speedLabel => isEn ? 'Speed' : '倍速';
  String get emptyFeed => isEn ? 'No videos available' : '暂无视频内容';
  String get emptyAudio => isEn ? 'No audio tracks available' : '暂无音频内容';
  String get authorLabel => isEn ? 'Author' : '作者';
  String get durationLabel => isEn ? 'Duration' : '时长';
  String get resolutionLabel => isEn ? 'Resolution' : '分辨率';
  String get likesLabel => isEn ? 'Likes' : '点赞';
  String get loadMore => isEn ? 'Load more' : '加载更多';
  String get keyboardHint => isEn
      ? 'Wheel / ↑↓ switch · Space play/pause · ←→ seek 5s'
      : '滚轮 / ↑↓ 切换 · 空格 播放/暂停 · ←→ 快进退 5 秒';
  String get activePlayersPrefix => isEn ? 'Players' : '播放器';
  String get maxPrefix => isEn ? 'max' : '峰值';
  String get downloadedSpeedPrefix => isEn ? 'Est. BW' : '测速';

  String get tabHome => isEn ? 'Home' : '首页';
  String get tabMessages => isEn ? 'Messages' : '消息';
  String get tabMe => isEn ? 'Me' : '我的';
  String get unsupported => isEn ? 'Not supported in this demo' : 'Demo 暂不支持';
  String get audioUnsupported =>
      isEn ? 'Audio is not supported in the Windows demo' : 'Windows 版 Demo 暂不支持音频';
  String get search => isEn ? 'Search' : '搜索';
  String get more => isEn ? 'More' : '更多';
  String get collect => isEn ? 'Save' : '收藏';
  String get share => isEn ? 'Share' : '分享';
  String get originalSound => isEn ? 'Original sound' : '原声';
  String commentTotal(int n) => isEn ? '$n comments' : '$n 条评论';

  String get newFollowers => isEn ? 'New followers' : '新朋友';
  String get newFollowersHint => isEn ? 'Nobody new yet' : '暂时没有新朋友';
  String get interactions => isEn ? 'Activity' : '互动消息';
  String get interactionsHint =>
      isEn ? 'Someone liked your video' : '有人赞了你的作品';
  String get systemNotice => isEn ? 'System' : '系统通知';
  String get systemNoticeHint => isEn ? 'Welcome to MediaFlow' : '欢迎使用 MediaFlow';
  List<String> get sampleFriends => isEn
      ? const ['Momo', 'Nori', 'River', 'Clay', 'Olive', 'Fern']
      : const ['小满', '阿南', '一禾', '木木', '柚子', '北北'];
  List<(String, String)> get sampleChats => isEn
      ? const [
          ('That last clip was great!', '10:24'),
          ('See you this weekend', '09:10'),
          ('[Shared a video]', 'Yesterday'),
          ('Haha, sure', 'Yesterday'),
          ('How did you shoot this?', 'Mon'),
        ]
      : const [
          ('刚才那条视频拍得真好！', '10:24'),
          ('周末见', '09:10'),
          ('[分享视频]', '昨天'),
          ('哈哈，可以', '昨天'),
          ('这个是怎么拍的？', '周一'),
        ];

  String get settings => isEn ? 'Settings' : '设置';
  String get language => isEn ? 'Language' : '语言';
  String get demoId => isEn ? 'Demo ID' : 'Demo 号';
  String get statLikes => isEn ? 'Likes' : '获赞';
  String get statFriends => isEn ? 'Friends' : '互关';
  String get statFollowing => isEn ? 'Following' : '关注';
  String get statFollowers => isEn ? 'Followers' : '粉丝';
  String get profileBio => isEn ? 'Sample profile for layout only' : '示例主页，仅展示界面';
  String get editProfile => isEn ? 'Edit profile' : '编辑主页';
  String get addFriends => isEn ? 'Find friends' : '添加朋友';
  String get tabWorks => isEn ? 'Videos' : '作品';
  String get tabPrivate => isEn ? 'Private' : '私密';
  String get tabCollected => isEn ? 'Saved' : '收藏';
  String get tabLiked => isEn ? 'Liked' : '喜欢';

  static AppStrings of(BuildContext context) {
    return Localizations.of<AppStrings>(context, AppStrings) ??
        const AppStrings(Locale('zh'));
  }

  static const LocalizationsDelegate<AppStrings> delegate = _AppStringsDelegate();
}

class _AppStringsDelegate extends LocalizationsDelegate<AppStrings> {
  const _AppStringsDelegate();

  @override
  bool isSupported(Locale locale) =>
      locale.languageCode == 'zh' || locale.languageCode == 'en';

  @override
  Future<AppStrings> load(Locale locale) async => AppStrings(locale);

  @override
  bool shouldReload(covariant LocalizationsDelegate<AppStrings> old) => false;
}
