import 'package:flutter/material.dart';

/// An opaque page transition that slides pages across the screen.
///
/// Flutter's default page transitions (for example
/// [ZoomPageTransitionsBuilder]) fade the incoming page in from opacity 0.0,
/// so during the first part of a route change the outgoing page shows through
/// the incoming one. This builder keeps the incoming page fully opaque from the
/// first frame: it slides in from the right while the outgoing page slides out
/// to the left. No scrim, shadow, blur, or hard-coded color is used.
///
/// Because it is configured globally through [ThemeData.pageTransitionsTheme],
/// it applies to every route change: top-level shell swaps, nested pushes, and
/// [Navigator.push] pages.
class OpaqueSlidePageTransitionsBuilder extends PageTransitionsBuilder {
  const OpaqueSlidePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T>? route,
    BuildContext? context,
    Animation<double> animation,
    Animation<double>? secondaryAnimation,
    Widget child,
  ) {
    return _OpaqueSlideTransition(
      animation: animation,
      child: child,
    );
  }
}

class _OpaqueSlideTransition extends StatelessWidget {
  const _OpaqueSlideTransition({
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DualTransitionBuilder(
      animation: animation,
      forwardBuilder: (
        BuildContext context,
        Animation<double> animation,
        Widget? child,
      ) {
        // Incoming page slides in from the right, fully opaque (no fade).
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1.0, 0.0),
            end: Offset.zero,
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        );
      },
      reverseBuilder: (
        BuildContext context,
        Animation<double> animation,
        Widget? child,
      ) {
        // Outgoing page slides out to the left, fully opaque (no fade).
        return SlideTransition(
          position: Tween<Offset>(
            begin: Offset.zero,
            end: const Offset(-1.0, 0.0),
          ).animate(CurvedAnimation(parent: animation, curve: Curves.easeInCubic)),
          child: child,
        );
      },
      child: child,
    );
  }
}
