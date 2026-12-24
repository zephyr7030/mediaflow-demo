import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Opt-in compile-time-gated benchmark tracer (`--dart-define=PERF_TRACE=true`).
/// Strictly isolates FrameTiming collection to the active 50-swipe window (excluding startup
/// and post-swipe 30s idle memory settle) and records preload-hit vs preload-miss first-frame times.
class PerfTracer {
  PerfTracer._();

  static const bool enabled = bool.fromEnvironment('PERF_TRACE');
  static const int targetSwipes = int.fromEnvironment('PERF_TARGET_SWIPES', defaultValue: 50);

  static double _percentile(List<double> sorted, double p) {
    if (sorted.isEmpty) return 0;
    final idx = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
    return sorted[idx];
  }

  static int _percentileInt(List<int> sorted, double p) {
    if (sorted.isEmpty) return 0;
    final idx = ((sorted.length - 1) * p).round().clamp(0, sorted.length - 1);
    return sorted[idx];
  }

  static bool _windowActive = false;
  static bool _windowDone = false;
  static int _swipeCount = 0;
  static DateTime? _windowStart;
  static Timer? _finishFallbackTimer;

  static final List<double> _buildMs = [];
  static final List<double> _rasterMs = [];
  static final List<int> _hitLatencyMs = [];
  static final List<int> _missLatencyMs = [];
  static int Function()? _maxPlayersGetter;
  static double _budgetMs = 1000.0 / 120.0;
  static void Function(List<FrameTiming>)? _callback;

  static void attach({
    required int Function() maxPlayersGetter,
    double refreshHz = 120.0,
  }) {
    if (!enabled || _callback != null) return;
    _maxPlayersGetter = maxPlayersGetter;
    _budgetMs = 1000.0 / refreshHz;
    _callback = (List<FrameTiming> timings) {
      if (!_windowActive || _windowDone) return;
      for (final t in timings) {
        _buildMs.add(t.buildDuration.inMicroseconds / 1000.0);
        _rasterMs.add(t.rasterDuration.inMicroseconds / 1000.0);
      }
    };
    SchedulerBinding.instance.addTimingsCallback(_callback!);
  }

  static void onPageSwipe(int newIndex) {
    if (!enabled || _windowDone) return;
    _swipeCount += 1;
    if (_swipeCount == 1) {
      _windowActive = true;
      _windowStart = DateTime.now();
      _buildMs.clear();
      _rasterMs.clear();
      _hitLatencyMs.clear();
      _missLatencyMs.clear();
      debugPrint('PERF_WINDOW_START target_swipes=$targetSwipes');
    }
    if (_swipeCount >= targetSwipes) {
      // Wait only until the 50th swipe's video finishes starting (up to 4s cap), then freeze window
      // BEFORE the 30s idle memory settle begins.
      _finishFallbackTimer?.cancel();
      _finishFallbackTimer = Timer(const Duration(seconds: 4), _finalizeWindow);
    }
  }

  static void onFirstFrameReady({
    required String mediaId,
    required bool preloadHit,
    required int latencyMs,
  }) {
    if (!enabled || !_windowActive || _windowDone) return;
    if (preloadHit) {
      _hitLatencyMs.add(latencyMs);
    } else {
      _missLatencyMs.add(latencyMs);
    }
    if (_swipeCount >= targetSwipes) {
      // Allow one final frame flush (120ms) after 50th video starts playing, then freeze immediately.
      _finishFallbackTimer?.cancel();
      _finishFallbackTimer = Timer(const Duration(milliseconds: 120), _finalizeWindow);
    }
  }

  static void _finalizeWindow() {
    if (!_windowActive || _windowDone) return;
    _windowDone = true;
    _windowActive = false;
    _finishFallbackTimer?.cancel();

    final elapsedMs = _windowStart != null
        ? DateTime.now().difference(_windowStart!).inMilliseconds
        : 0;
    final b = List<double>.from(_buildMs)..sort();
    final r = List<double>.from(_rasterMs)..sort();
    final hits = List<int>.from(_hitLatencyMs)..sort();
    final misses = List<int>.from(_missLatencyMs)..sort();

    final bOver = b.isEmpty ? 0.0 : b.where((v) => v > _budgetMs).length / b.length * 100.0;
    final rOver = r.isEmpty ? 0.0 : r.where((v) => v > _budgetMs).length / r.length * 100.0;
    final maxP = _maxPlayersGetter?.call() ?? 0;

    debugPrint(
      'PERF_WINDOW_DONE swipes=$_swipeCount window_ms=$elapsedMs '
      'frames=${b.length} budget_ms=${_budgetMs.toStringAsFixed(2)} '
      'build_p50=${_percentile(b, 0.50).toStringAsFixed(2)} '
      'build_p90=${_percentile(b, 0.90).toStringAsFixed(2)} '
      'build_p99=${_percentile(b, 0.99).toStringAsFixed(2)} '
      'build_over_pct=${bOver.toStringAsFixed(2)} '
      'raster_p50=${_percentile(r, 0.50).toStringAsFixed(2)} '
      'raster_p90=${_percentile(r, 0.90).toStringAsFixed(2)} '
      'raster_p99=${_percentile(r, 0.99).toStringAsFixed(2)} '
      'raster_over_pct=${rOver.toStringAsFixed(2)} '
      'hit_n=${hits.length} hit_p50_ms=${_percentileInt(hits, 0.50)} hit_p90_ms=${_percentileInt(hits, 0.90)} '
      'miss_n=${misses.length} miss_p50_ms=${_percentileInt(misses, 0.50)} miss_p90_ms=${_percentileInt(misses, 0.90)} '
      'max_players=$maxP',
    );
  }
}
