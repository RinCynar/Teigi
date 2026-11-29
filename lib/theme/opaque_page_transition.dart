import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// An opaque Material 3 page transition driven by spring physics.
///
/// The incoming page moves forward toward the viewer: it starts slightly
/// smaller and further away (a subtle scale-down) and springs up to its full
/// size while fading in. The spring is deliberately underdamped, so it
/// overshoots its target before settling, producing a clearly visible bounce.
/// There is no horizontal slide; all motion is a forward scale plus a fade.
///
/// An opaque surface ([ColorScheme.surface]) is painted as a full-screen
/// sibling behind it for the whole transition. Because the surface is a static
/// layer and not part of the animated page, it covers the outgoing page for the
/// entire transition, so only one page's content is ever visible and the
/// outgoing page never shows through in either the forward or the
/// reverse/revisited direction. Once the transition settles the surface is
/// removed and the page's own opaque Scaffold background remains. No scrim,
/// shadow, blur, or literal color value is used.
///
/// Because it is configured globally through [ThemeData.pageTransitionsTheme],
/// it applies to every route change: top-level shell swaps, nested pushes, and
/// [Navigator.push] pages.
class OpaqueForwardFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const OpaqueForwardFadePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T>? route,
    BuildContext? context,
    Animation<double> animation,
    Animation<double>? secondaryAnimation,
    Widget child,
  ) {
    return _OpaqueForwardTransition(
      animation: animation,
      secondaryAnimation:
          secondaryAnimation ?? const AlwaysStoppedAnimation<double>(0.0),
      child: child,
    );
  }
}

class _OpaqueForwardTransition extends StatelessWidget {
  const _OpaqueForwardTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  /// The incoming page starts this fraction smaller and further away, then
  /// springs forward to its full size. The same builder runs on the outgoing
  /// route with a reversed animation, so it scales down from 1.0 to this value
  /// and fades out: a forward move in one direction, a recede in the other.
  static const double _startScale = 0.9;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    // The surface is present while this route is transitioning. The primary
    // animation drives the route that is entering (forward) and the route that
    // is leaving (reverse), so it is animating for the whole transition on
    // whichever route is currently moving. The secondary animation is included
    // so the layer also stays up on the route the transition is leaving.
    final bool isAnimating =
        animation.isAnimating || secondaryAnimation.isAnimating;

    // Non-opaque routes (for example a dialog with a transparent barrier) are
    // left untouched: a solid surface would block their scrim.
    final bool isOpaque = ModalRoute.opaqueOf(context) ?? true;

    final CurvedAnimation forward = CurvedAnimation(
      parent: animation,
      curve: const _ForwardSpringCurve(),
    );

    return Stack(
      children: [
        if (isOpaque && isAnimating)
          Positioned.fill(
            child: ColoredBox(color: scheme.surface),
          ),
        AnimatedBuilder(
          animation: forward,
          builder: (BuildContext context, Widget? child) {
            // The spring curve overshoots past 1.0 before settling, so the
            // scale briefly rises above the full size (the visible bounce)
            // before coming back to 1.0. Opacity is clamped to [0, 1].
            final double t = forward.value;
            final double scale = _startScale + (1.0 - _startScale) * t;
            return Opacity(
              opacity: t.clamp(0.0, 1.0),
              child: Transform.scale(scale: scale, child: child!),
            );
          },
          child: child,
        ),
      ],
    );
  }
}

/// A curve that maps normalized progress to the displacement of a damped
/// spring, giving the page motion Material 3 spring physics instead of a fixed
/// easing curve.
///
/// The spring is deliberately underdamped (damping ratio well below 1) so it
/// overshoots its target before settling, producing the perceptible bounce
/// required by the Material 3 expressive motion style. The spring is sampled
/// across the transition and normalized so that it reaches its final position
/// exactly when progress reaches 1.0.
class _ForwardSpringCurve extends Curve {
  const _ForwardSpringCurve();

  // Damping ratio ζ = damping / (2 * sqrt(mass * stiffness))
  //                 = 10 / (2 * sqrt(200)) ≈ 0.354, which is underdamped.
  // Overshoot ≈ exp(-πζ / sqrt(1 - ζ²)) ≈ 30%, so the scale visibly overshoots
  // its target before settling. Peak time ≈ π / (sqrt(stiffness / mass) *
  // sqrt(1 - ζ²)) ≈ 238 ms, comfortably inside the 600 ms window.
  static const double _stiffness = 200.0;
  static const double _damping = 10.0;
  static const double _mass = 1.0;
  static const Duration _duration = Duration(milliseconds: 600);

  @override
  double transform(double progress) {
    final SpringSimulation simulation = SpringSimulation(
      SpringDescription(
        mass: _mass,
        stiffness: _stiffness,
        damping: _damping,
      ),
      0.0,
      1.0,
      0.0,
    );
    final double end = simulation.x(_duration.inMicroseconds / 1000000.0);
    return simulation.x(progress * _duration.inMicroseconds / 1000000.0) / end;
  }
}
