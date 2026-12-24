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
