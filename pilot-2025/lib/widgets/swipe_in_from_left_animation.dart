import 'package:flutter/material.dart';

class SwipeInFromLeftAnimation extends StatefulWidget {
  final Widget child;
  final Duration duration;
  final VoidCallback? onAnimationComplete;

  const SwipeInFromLeftAnimation({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 400), // Faster animation
    this.onAnimationComplete,
  });

  @override
  State<SwipeInFromLeftAnimation> createState() => _SwipeInFromLeftAnimationState();
}

class _SwipeInFromLeftAnimationState extends State<SwipeInFromLeftAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    
    _controller = AnimationController(
      duration: widget.duration,
      vsync: this,
    );

    // Slide in from the LEFT (as if coming from SITES tab)
    _slideAnimation = Tween<Offset>(
      begin: const Offset(-1.0, 0.0), // Start from left (off-screen)
      end: Offset.zero, // End at normal position
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    ));

    _fadeAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeIn,
    ));

    // Start the animation
    _controller.forward().then((_) {
      if (widget.onAnimationComplete != null) {
        widget.onAnimationComplete!();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SlideTransition(
      position: _slideAnimation,
      child: FadeTransition(
        opacity: _fadeAnimation,
        child: widget.child,
      ),
    );
  }
}
