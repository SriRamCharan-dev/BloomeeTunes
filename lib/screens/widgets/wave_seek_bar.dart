import 'dart:math' as math;
import 'package:flutter/material.dart';

// A decorative envelope like the prototype. Position comes from the player,
// so this also works for remote streams without decoding a second audio feed.
class WaveSeekBar extends StatefulWidget {
  final Duration elapsed, total;
  final ValueChanged<Duration> onSeek;
  const WaveSeekBar(
      {super.key,
      required this.elapsed,
      required this.total,
      required this.onSeek});
  @override
  State<WaveSeekBar> createState() => _WaveSeekBarState();
}

class _WaveSeekBarState extends State<WaveSeekBar> {
  double? preview;
  String stamp(Duration d) =>
      "${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}";
  @override
  Widget build(BuildContext context) {
    final ms = widget.total.inMilliseconds;
    final canSeek = ms > 0;
    final fraction = canSeek
        ? preview ?? (widget.elapsed.inMilliseconds / ms).clamp(0.0, 1.0)
        : 0.0;
    Duration at(double f) => Duration(milliseconds: (f * ms).round());
    final position = canSeek ? at(fraction) : widget.elapsed;
    Duration step(int delta) =>
        Duration(milliseconds: (position.inMilliseconds + delta).clamp(0, ms));
    return Semantics(
      slider: canSeek,
      label: 'Playback position',
      value: stamp(position),
      increasedValue: canSeek ? stamp(step(10000)) : null,
      decreasedValue: canSeek ? stamp(step(-10000)) : null,
      onIncrease: canSeek ? () => widget.onSeek(step(10000)) : null,
      onDecrease: canSeek ? () => widget.onSeek(step(-10000)) : null,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        LayoutBuilder(builder: (context, box) {
          double ratio(Offset offset) =>
              (offset.dx / math.max(1, box.maxWidth)).clamp(0.0, 1.0);
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTapUp: canSeek
                ? (d) => widget.onSeek(at(ratio(d.localPosition)))
                : null,
            onHorizontalDragStart: canSeek
                ? (d) => setState(() => preview = ratio(d.localPosition))
                : null,
            onHorizontalDragUpdate: canSeek
                ? (d) => setState(() => preview = ratio(d.localPosition))
                : null,
            onHorizontalDragEnd: canSeek
                ? (_) {
                    if (preview != null) widget.onSeek(at(preview!));
                    setState(() => preview = null);
                  }
                : null,
            onHorizontalDragCancel: () => setState(() => preview = null),
            child: CustomPaint(
                size: Size(box.maxWidth, 56), painter: _WavePainter(fraction)),
          );
        }),
        ExcludeSemantics(
            child: Text(stamp(position),
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontFeatures: [FontFeature.tabularFigures()]))),
      ]),
    );
  }
}

class _WavePainter extends CustomPainter {
  final double progress;
  const _WavePainter(this.progress);
  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(1, (size.width / 5.6).floor());
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3.4;
    for (int i = 0; i < count; i++) {
      final t = (i + .5) / count;
      final x = t * size.width;
      final envelope = math.sin(5 * math.pi * t).abs();
      final radius = 2 +
          envelope *
              envelope *
              (15 + 5 * math.sin(17 * t) + 4 * math.sin(2.31 * i));
      paint.color = t <= progress ? Colors.white : Colors.white38;
      canvas.drawLine(Offset(x, size.height / 2 - radius),
          Offset(x, size.height / 2 + radius), paint);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.progress != progress;
}
