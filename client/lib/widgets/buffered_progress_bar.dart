import 'package:material_ui/material_ui.dart';

/// Custom-painted progress bar rendering track, buffered range, played range, and thumb.
class BufferedProgressBar extends StatelessWidget {
  const BufferedProgressBar({
    super.key,
    required this.position,
    required this.buffered,
    required this.duration,
    this.onSeek,
    this.height = 24,
    this.playedColor = Colors.white,
    this.bufferedColor = const Color(0x88FFFFFF),
    this.trackColor = const Color(0x33FFFFFF),
  });

  final Duration position;
  final Duration buffered;
  final Duration duration;
  final ValueChanged<Duration>? onSeek;
  final double height;
  final Color playedColor;
  final Color bufferedColor;
  final Color trackColor;

  void _seekFromLocalDx(double dx, double width) {
    if (onSeek == null || width <= 0 || duration <= Duration.zero) return;
    final ratio = (dx / width).clamp(0.0, 1.0);
    final ms = (duration.inMilliseconds * ratio).round();
    onSeek!(Duration(milliseconds: ms));
  }

  @override
  Widget build(BuildContext context) {
    final totalMs = duration.inMilliseconds;
    final played = totalMs > 0 ? (position.inMilliseconds / totalMs).clamp(0.0, 1.0) : 0.0;
    final buf = totalMs > 0 ? (buffered.inMilliseconds / totalMs).clamp(0.0, 1.0) : 0.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => _seekFromLocalDx(d.localPosition.dx, width),
          onHorizontalDragUpdate: (d) => _seekFromLocalDx(d.localPosition.dx, width),
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: CustomPaint(
              painter: _BufferedProgressPainter(
                playedFraction: played,
                bufferedFraction: buf,
                playedColor: playedColor,
                bufferedColor: bufferedColor,
                trackColor: trackColor,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BufferedProgressPainter extends CustomPainter {
  const _BufferedProgressPainter({
    required this.playedFraction,
    required this.bufferedFraction,
    required this.playedColor,
    required this.bufferedColor,
    required this.trackColor,
  });

  final double playedFraction;
  final double bufferedFraction;
  final Color playedColor;
  final Color bufferedColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    const barHeight = 3.5;
    final radius = const Radius.circular(barHeight / 2);

    final trackPaint = Paint()..color = trackColor;
    final bufferedPaint = Paint()..color = bufferedColor;
    final playedPaint = Paint()..color = playedColor;

    // Full background track
    canvas.drawRRect(
      RRect.fromLTRBR(0, centerY - barHeight / 2, size.width, centerY + barHeight / 2, radius),
      trackPaint,
    );

    // Buffered segment
    final bufferedWidth = size.width * bufferedFraction.clamp(0.0, 1.0);
    if (bufferedWidth > 0) {
      canvas.drawRRect(
        RRect.fromLTRBR(0, centerY - barHeight / 2, bufferedWidth, centerY + barHeight / 2, radius),
        bufferedPaint,
      );
    }

    // Played segment
    final playedWidth = size.width * playedFraction.clamp(0.0, 1.0);
    if (playedWidth > 0) {
      canvas.drawRRect(
        RRect.fromLTRBR(0, centerY - barHeight / 2, playedWidth, centerY + barHeight / 2, radius),
        playedPaint,
      );
    }

    // Seek thumb
    final thumbX = playedWidth.clamp(5.0, size.width - 5.0);
    canvas.drawCircle(Offset(thumbX, centerY), 5.5, playedPaint);
  }

  @override
  bool shouldRepaint(covariant _BufferedProgressPainter oldDelegate) {
    return oldDelegate.playedFraction != playedFraction ||
        oldDelegate.bufferedFraction != bufferedFraction ||
        oldDelegate.playedColor != playedColor ||
        oldDelegate.bufferedColor != bufferedColor ||
        oldDelegate.trackColor != trackColor;
  }
}
