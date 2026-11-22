import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

class MorphingLoadingIndicator extends StatefulWidget {
  @visibleForTesting
  static ValueChanged<({Path path, int shapeIndex, double progress, double size})>?
  debugOnPaintedFrame;

  final double size;

  const MorphingLoadingIndicator({super.key, this.size = 28});

  @override
  State<MorphingLoadingIndicator> createState() => _MorphingLoadingIndicatorState();
}

class _MorphingLoadingIndicatorState extends State<MorphingLoadingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  int _shapeIndex = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this)..addStatusListener(_advanceShape);
    _animateShape();
  }

  void _advanceShape(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;
    setState(() => _shapeIndex = (_shapeIndex + 1) % 4);
    _controller.value = 0;
    _animateShape();
  }

  void _animateShape() {
    _controller.animateWith(
      SpringSimulation(
        const SpringDescription(mass: 1, stiffness: 180, damping: 18),
        0,
        1,
        0,
        tolerance: const Tolerance(distance: 0.01, velocity: 0.01),
      ),
    );
  }

  @override
  void dispose() {
    _controller
      ..removeStatusListener(_advanceShape)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return SizedBox.square(
      dimension: widget.size,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) => CustomPaint(
            painter: _MorphingContourPainter(
              fromIndex: _shapeIndex,
              progress: _controller.value,
              color: color,
              size: widget.size,
              onPaintedFrame: MorphingLoadingIndicator.debugOnPaintedFrame,
            ),
          ),
        ),
      ),
    );
  }
}

class _MorphingContourPainter extends CustomPainter {
  final int fromIndex;
  final double progress;
  final Color color;
  final ValueChanged<({Path path, int shapeIndex, double progress, double size})>?
  onPaintedFrame;
  final double size;

  const _MorphingContourPainter({
    required this.fromIndex,
    required this.progress,
    required this.color,
    required this.size,
    required this.onPaintedFrame,
  });

  static const _sampleCount = 64;

  static Path _outline(int index) {
    final rect = const Rect.fromLTWH(0, 0, 1, 1);
    final path = Path();
    switch (index) {
      case 0:
        path.addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(.2)));
      case 1:
        path
          ..moveTo(.2, 0)
          ..lineTo(.8, 0)
          ..lineTo(1, .2)
          ..lineTo(1, .8)
          ..lineTo(.8, 1)
          ..lineTo(.2, 1)
          ..lineTo(0, .8)
          ..lineTo(0, .2)
          ..close();
      case 2:
        path.addRRect(RRect.fromRectAndRadius(rect, const Radius.circular(.5)));
      default:
        path.addOval(rect);
    }
    return path;
  }

  static List<Offset> _samples(int index) {
    final metric = _outline(index).computeMetrics().single;
    return List.generate(_sampleCount, (i) {
      final tangent = metric.getTangentForOffset(metric.length * i / _sampleCount)!;
      return tangent.position;
    });
  }

  Path _interpolatedPath(Size size) {
    final from = _samples(fromIndex);
    final to = _samples((fromIndex + 1) % 4);
    final points = List.generate(_sampleCount, (i) {
      final point = Offset.lerp(from[i], to[i], progress.clamp(0, 1))!;
      return Offset(point.dx * size.width, point.dy * size.height);
    });
    return Path()
      ..moveTo(points.first.dx, points.first.dy)
      ..addPolygon(points, true);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _interpolatedPath(size);
    onPaintedFrame?.call((
      path: path,
      shapeIndex: fromIndex,
      progress: progress,
      size: size.width,
    ));
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_MorphingContourPainter oldDelegate) =>
      oldDelegate.fromIndex != fromIndex ||
      oldDelegate.progress != progress ||
      oldDelegate.color != color ||
      oldDelegate.size != size ||
      oldDelegate.onPaintedFrame != onPaintedFrame;
}
