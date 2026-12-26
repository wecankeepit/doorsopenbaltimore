import 'package:flutter/material.dart';

class SwipeToRightAnimation extends StatefulWidget {
  final Widget child;
  final VoidCallback? onAnimationComplete;
  final Duration duration;

  const SwipeToRightAnimation({
    super.key,
    required this.child,
    this.onAnimationComplete,
    this.duration = const Duration(milliseconds: 800),
  });

  @override
  State<SwipeToRightAnimation> createState() => _SwipeToRightAnimationState();
}

class _SwipeToRightAnimationState extends State<SwipeToRightAnimation>
    with TickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    
    _controller = AnimationController(
      duration: widget.duration,
      vsync: this,
    );

    // Slide animation - move card to the right and off screen
    _slideAnimation = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(1.2, 0.0), // Move completely off screen to the right
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    ));

    // Fade animation - fade out as it slides
    _fadeAnimation = Tween<double>(
      begin: 1.0,
      end: 0.0,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.3, 1.0, curve: Curves.easeOut), // Start fading after 30% of animation
    ));

    // Scale animation - slightly shrink as it slides
    _scaleAnimation = Tween<double>(
      begin: 1.0,
      end: 0.8,
    ).animate(CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOut,
    ));

    // Start the animation
    _startAnimation();
  }

  void _startAnimation() async {
    print('SwipeToRightAnimation: Starting animation...');
    await _controller.forward();
    print('SwipeToRightAnimation: Animation completed, calling onAnimationComplete callback');
    widget.onAnimationComplete?.call();
    print('SwipeToRightAnimation: onAnimationComplete callback called');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return SlideTransition(
          position: _slideAnimation,
          child: FadeTransition(
            opacity: _fadeAnimation,
            child: ScaleTransition(
              scale: _scaleAnimation,
              child: widget.child,
            ),
          ),
        );
      },
    );
  }
}
