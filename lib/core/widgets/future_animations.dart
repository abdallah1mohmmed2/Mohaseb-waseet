import 'package:flutter/material.dart';

class FuturePageRoute<T> extends PageRouteBuilder<T> {
  FuturePageRoute({required Widget page})
      : super(
          pageBuilder: (context, animation, secondaryAnimation) => page,
          transitionDuration: const Duration(milliseconds: 420),
          reverseTransitionDuration: const Duration(milliseconds: 300),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved =
                CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
            return FadeTransition(
                opacity: curved,
                child: SlideTransition(
                    position: Tween<Offset>(
                            begin: const Offset(0.06, 0), end: Offset.zero)
                        .animate(curved),
                    child: child));
          },
        );
}

class FutureAppear extends StatefulWidget {
  const FutureAppear(
      {super.key,
      required this.child,
      this.delay = Duration.zero,
      this.duration = const Duration(milliseconds: 520)});
  final Widget child;
  final Duration delay;
  final Duration duration;
  @override
  State<FutureAppear> createState() => _FutureAppearState();
}

class _FutureAppearState extends State<FutureAppear>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller =
      AnimationController(vsync: this, duration: widget.duration);
  late final Animation<double> _fade =
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic);
  late final Animation<Offset> _slide = Tween<Offset>(
          begin: const Offset(0, .08), end: Offset.zero)
      .animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutBack));
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(widget.delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
      opacity: _fade,
      child: SlideTransition(position: _slide, child: widget.child));
}

class FuturePress extends StatefulWidget {
  const FuturePress(
      {super.key,
      required this.child,
      required this.onTap,
      this.borderRadius = 18});
  final Widget child;
  final VoidCallback onTap;
  final double borderRadius;
  @override
  State<FuturePress> createState() => _FuturePressState();
}

class _FuturePressState extends State<FuturePress> {
  bool _pressed = false;
  @override
  Widget build(BuildContext context) => AnimatedScale(
      scale: _pressed ? .96 : 1,
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOut,
      child: GestureDetector(
          onTapDown: (_) => setState(() => _pressed = true),
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: (_) {
            setState(() => _pressed = false);
            widget.onTap();
          },
          child: widget.child));
}
