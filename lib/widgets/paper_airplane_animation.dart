import 'package:flutter/material.dart';

class PaperAirplaneAnimation extends StatefulWidget {
  final Widget child;
  final VoidCallback? onAnimationComplete;
  final Duration duration;

  const PaperAirplaneAnimation({
    super.key,
    required this.child,
    this.onAnimationComplete,
    this.duration = const Duration(milliseconds: 1500),
  });

  @override
  State<PaperAirplaneAnimation> createState() => _PaperAirplaneAnimationState();
}

class _PaperAirplaneAnimationState extends State<PaperAirplaneAnimation>
    with TickerProviderStateMixin {
  late AnimationController _crumpleController;
  late AnimationController _flyController;
  late Animation<double> _crumpleAnimation;
  late Animation<double> _flyAnimation;
  late Animation<Offset> _positionAnimation;
  late Animation<double> _rotationAnimation;
  late Animation<double> _scaleAnimation;

  @override
  void initState() {
    super.initState();
    
    // Crumple animation (first phase)
    _crumpleController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    
    // Fly animation (second phase)
    _flyController = AnimationController(
      duration: const Duration(milliseconds: 900),
      vsync: this,
    );

    // Crumple effect - scale down and rotate
    _crumpleAnimation = Tween<double>(
      begin: 1.0,
      end: 0.3,
    ).animate(CurvedAnimation(
      parent: _crumpleController,
      curve: Curves.easeInBack,
    ));

    // Fly animation - move to bottom right (check-ins icon)
    _flyAnimation = Tween<double>(
      begin: 0.0,
      end: 1.0,
    ).animate(CurvedAnimation(
      parent: _flyController,
      curve: Curves.easeInOut,
    ));

    // Position animation - move from current position to bottom right
    _positionAnimation = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(0.8, 0.9), // Move towards bottom right corner
    ).animate(CurvedAnimation(
      parent: _flyController,
      curve: Curves.easeInOut,
    ));

    // Rotation animation - spin while flying
    _rotationAnimation = Tween<double>(
      begin: 0.0,
      end: 2.0, // Two full rotations
    ).animate(CurvedAnimation(
      parent: _flyController,
      curve: Curves.easeInOut,
    ));

    // Scale animation - shrink while flying
    _scaleAnimation = Tween<double>(
      begin: 0.3, // Start from crumpled size
      end: 0.1,   // End very small
    ).animate(CurvedAnimation(
      parent: _flyController,
      curve: Curves.easeInOut,
    ));

    // Start the animation sequence
    _startAnimation();
  }

  void _startAnimation() async {
    // First phase: crumple
    await _crumpleController.forward();
    
    // Second phase: fly
    await _flyController.forward();
    
    // Animation complete
    widget.onAnimationComplete?.call();
  }

  @override
  void dispose() {
    _crumpleController.dispose();
    _flyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_crumpleController, _flyController]),
      builder: (context, child) {
        // During crumple phase
        if (_crumpleController.isAnimating || _crumpleController.isCompleted) {
          return Transform.scale(
            scale: _crumpleAnimation.value,
            child: Transform.rotate(
              angle: _crumpleAnimation.value * 0.5, // Slight rotation during crumple
              child: widget.child,
            ),
          );
        }
        
        // During fly phase
        if (_flyController.isAnimating || _flyController.isCompleted) {
          final screenSize = MediaQuery.of(context).size;
          final currentPosition = Offset(
            _positionAnimation.value.dx * screenSize.width,
            _positionAnimation.value.dy * screenSize.height,
          );
          
          return Positioned(
            left: currentPosition.dx,
            top: currentPosition.dy,
            child: Transform.scale(
              scale: _scaleAnimation.value,
              child: Transform.rotate(
                angle: _rotationAnimation.value * 3.14159, // Convert to radians
                child: Opacity(
                  opacity: 1.0 - _flyAnimation.value * 0.3, // Fade slightly
                  child: widget.child,
                ),
              ),
            ),
          );
        }
        
        return widget.child;
      },
    );
  }
}
