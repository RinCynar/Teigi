import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// An opaque Material 3 page transition driven by spring physics.
///
/// The incoming page slides in from the right under a damped spring, and an
/// opaque surface ([ColorScheme.surface]) is painted as a full-screen sibling
/// behind it for the whole transition. Because the surface is a static layer
/// and not part of the animated page, it covers the outgoing page for the
/// entire transition, so only one page's content is ever visible and the
/// outgoing page never shows through in either the forward or the
/// reverse/revisited direction. Once the transition settles the surface is
/// removed and the page's own opaque Scaffold background remains. No scrim,
/// shadow, or literal color value is used.
///
/// Because it is configured globally through [ThemeData.pageTransitionsTheme],
/// it applies to every route change: top-level shell swaps, nested pushes, and
/// [Navigator.push] pages.
class OpaqueFadeForwardsPageTransitionsBuilder extends PageTransitionsBuilder {
  const OpaqueFadeForwardsPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T>? route,
    BuildContext? context,
    Animation<double> animation,
    Animation<double>? secondaryAnimation,
    Widget child,
  ) {
    return _OpaqueSpringTransition(
      animation: animation,
      secondaryAnimation:
          secondaryAnimation ?? const AlwaysStoppedAnimation<double>(0.0),
      child: child,
    );
  }
}

class _OpaqueSpringTransition extends StatelessWidget {
  const _OpaqueSpringTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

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

    return Stack(
      children: [
        if (isOpaque && isAnimating)
          Positioned.fill(
            child: ColoredBox(color: scheme.surface),
          ),
        SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1.0, 0.0),
            end: Offset.zero,
          ).animate(
            CurvedAnimation(
              parent: animation,
              curve: const _SpringCurve(),
            ),
          ),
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
/// The spring is sampled across the transition and normalized so that it
/// reaches its final position exactly when progress reaches 1.0.
class _SpringCurve extends Curve {
  const _SpringCurve();

  static const double _stiffness = 300.0;
  static const double _damping = 26.0;
  static const double _mass = 1.0;
  static const Duration _duration = Duration(milliseconds: 300);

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
