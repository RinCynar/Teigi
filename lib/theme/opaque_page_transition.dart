import 'package:flutter/material.dart';

/// An opaque Material 3 fade-forward page transition.
///
/// The incoming page fades in while sliding subtly forward from the right, and
/// the outgoing page fades out while sliding back to the right. This matches the
/// standard Material 3 fade-forward (Android U) page transition.
///
/// The standard fade-forward cross-fades the incoming page from opacity 0.0, so
/// during the first part of a route change the outgoing page shows through the
/// incoming one. This builder renders the transition over an opaque surface
/// ([ColorScheme.surface]) while the outgoing page is animating away. The
/// surface covers the page beneath, so the outgoing page never shows through the
/// fading incoming page in either the forward or the reverse/revisited
/// direction. Once the transition settles the surface is removed, leaving the
/// page's own opaque Scaffold background. No scrim, shadow, blur, or hard-coded
/// color is used.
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
    return _OpaqueFadeForwardsTransition(
      animation: animation,
      secondaryAnimation:
          secondaryAnimation ?? const AlwaysStoppedAnimation<double>(0.0),
      child: child,
    );
  }
}

class _OpaqueFadeForwardsTransition extends StatelessWidget {
  const _OpaqueFadeForwardsTransition({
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

    return DualTransitionBuilder(
      animation: animation,
      forwardBuilder: (
        BuildContext context,
        Animation<double> animation,
        Widget? child,
      ) {
        // Incoming page: fade in and slide subtly forward from the right.
        return FadeTransition(
          opacity: Tween<double>(begin: 0.0, end: 1.0).animate(
            CurvedAnimation(
              parent: animation,
              curve: const Interval(0.0, 0.75),
            ),
          ),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.25, 0.0),
              end: Offset.zero,
            ).animate(CurvedAnimation(
              parent: animation,
              curve: Curves.easeInOutCubicEmphasized,
            )),
            child: child,
          ),
        );
      },
      reverseBuilder: (
        BuildContext context,
        Animation<double> animation,
        Widget? child,
      ) {
        // Outgoing page: fade out and slide back to the right.
        return IgnorePointer(
          ignoring: animation.status == AnimationStatus.forward,
          child: FadeTransition(
            opacity: Tween<double>(begin: 1.0, end: 0.0).animate(
              CurvedAnimation(
                parent: animation,
                curve: const Interval(0.0, 0.25),
              ),
            ),
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset.zero,
                end: const Offset(0.25, 0.0),
              ).animate(CurvedAnimation(
                parent: animation,
                curve: Curves.easeInOutCubicEmphasized,
              )),
              child: child,
            ),
          ),
        );
      },
      child: _opaqueChild(context, scheme, secondaryAnimation, child),
    );
  }

  /// Wraps the page content in an opaque surface while the outgoing page is
  /// animating away, so the fading incoming page never shows through to the
  /// page beneath.
  ///
  /// The surface is only present while [secondaryAnimation.isAnimating]; once
  /// the transition settles it is removed and the page's own opaque Scaffold
  /// background remains. Routes that are not opaque (for example a dialog
  /// route with a transparent barrier) are left untouched.
  Widget _opaqueChild(
    BuildContext context,
    ColorScheme scheme,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final bool isOpaque = ModalRoute.opaqueOf(context) ?? true;
    if (!isOpaque || !secondaryAnimation.isAnimating) {
      return child;
    }
    return ColoredBox(
      color: scheme.surface,
      child: child,
    );
  }
}
