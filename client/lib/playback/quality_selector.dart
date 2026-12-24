import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../core/models.dart';

/// Chooses between 720p (`high`) and 360p (`low`) using recent disk-cache download speeds.
/// Rule from plan 7.2:
/// - No speed data yet -> start at `high`.
/// - Speed < 1.5x of 720p bitrate -> downgrade to `low`.
/// - 3 consecutive samples >= 1.5x of 720p bitrate -> recover to `high`.
class QualitySelector extends ChangeNotifier {
  QualitySelector({
    QualityPreference initialPreference = QualityPreference.auto,
    this.safetyMultiplier = 1.5,
    this.recoverySamplesRequired = 3,
    this.maxSamples = 5,
  }) : _preference = initialPreference;

  final double safetyMultiplier;
  final int recoverySamplesRequired;
  final int maxSamples;

  QualityPreference _preference;
  final ListQueue<double> _recentBps = ListQueue<double>();
  VideoQuality _autoQuality = VideoQuality.high;
  int _consecutiveFast = 0;
  double? _lastEstimatedBps;

  QualityPreference get preference => _preference;
  VideoQuality get currentAutoQuality => _autoQuality;
  double? get lastEstimatedBps => _lastEstimatedBps;

  double? get estimatedBps {
    if (_recentBps.isEmpty) return null;
    final sum = _recentBps.fold<double>(0, (a, b) => a + b);
    return sum / _recentBps.length;
  }

  void setPreference(QualityPreference next) {
    if (_preference == next) return;
    _preference = next;
    notifyListeners();
  }

  VideoQuality selectFor(MediaItem item) {
    switch (_preference) {
      case QualityPreference.high:
        return VideoQuality.high;
      case QualityPreference.low:
        return (item.mediaPathLow != null && item.mediaPathLow!.isNotEmpty)
            ? VideoQuality.low
            : VideoQuality.high;
      case QualityPreference.auto:
        if (_autoQuality == VideoQuality.low &&
            item.mediaPathLow != null &&
            item.mediaPathLow!.isNotEmpty) {
          return VideoQuality.low;
        }
        return VideoQuality.high;
    }
  }

  void recordDownloadSample({
    required int bytes,
    required Duration elapsed,
    required double referenceBitrateBps,
  }) {
    if (bytes <= 0 || elapsed.inMilliseconds <= 0) return;
    final bps = (bytes * 8) / (elapsed.inMilliseconds / 1000.0);
    _lastEstimatedBps = bps;
    _recentBps.addLast(bps);
    while (_recentBps.length > maxSamples) {
      _recentBps.removeFirst();
    }

    final threshold = referenceBitrateBps * safetyMultiplier;
    final avgBps = estimatedBps ?? bps;

    if (avgBps < threshold) {
      _consecutiveFast = 0;
      if (_autoQuality != VideoQuality.low) {
        _autoQuality = VideoQuality.low;
      }
    } else {
      _consecutiveFast += 1;
      if (_autoQuality == VideoQuality.low &&
          _consecutiveFast >= recoverySamplesRequired) {
        _autoQuality = VideoQuality.high;
      }
    }
    notifyListeners();
  }

  /// Called when playback stalls continuously > 3s on high quality.
  void forceDowngradeAuto() {
    _consecutiveFast = 0;
    if (_autoQuality != VideoQuality.low) {
      _autoQuality = VideoQuality.low;
      notifyListeners();
    }
  }
}
