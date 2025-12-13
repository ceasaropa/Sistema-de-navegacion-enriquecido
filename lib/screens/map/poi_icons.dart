import 'package:flutter/material.dart';

// Shared animation controller for all POI icons to optimize performance
class OptimizedAnimatedPOIIcon extends StatelessWidget {
  const OptimizedAnimatedPOIIcon({super.key});
  // Use static shared controller to avoid creating multiple animation controllers
  static AnimationController? _sharedController;
  static Animation<double>? _scaleAnimation;
  static bool _isInitialized = false;

  static void initSharedController(TickerProvider vsync) {
    if (_isInitialized && _sharedController != null) return;

    try {
      _sharedController?.dispose(); // Dispose previous controller if any
      _sharedController = AnimationController(
        vsync: vsync,
        duration: const Duration(seconds: 2),
      );

      _scaleAnimation = Tween(begin: 1.0, end: 1.2).animate(
        CurvedAnimation(parent: _sharedController!, curve: Curves.easeInOut),
      );

      _sharedController!.repeat(reverse: true);
      _isInitialized = true;
    } catch (e) {
      debugPrint('Error initializing shared controller: $e');
      _sharedController = null;
      _scaleAnimation = null;
      _isInitialized = false;
    }
  }

  static void disposeSharedController() {
    try {
      _sharedController?.dispose();
    } catch (e) {
      debugPrint('Error disposing shared controller: $e');
    } finally {
      _sharedController = null;
      _scaleAnimation = null;
      _isInitialized = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Always check initialization state and controller validity
    if (!_isInitialized ||
        _sharedController == null ||
        _scaleAnimation == null) {
      // Fallback to static icon if controller not properly initialized
      return const Icon(Icons.info, color: Colors.deepPurpleAccent, size: 28);
    }

    try {
      return AnimatedBuilder(
        animation: _scaleAnimation!,
        builder: (context, child) {
          return Transform.scale(
            scale: _scaleAnimation!.value,
            child: const Icon(
              Icons.info,
              color: Colors.deepPurpleAccent,
              size: 28,
            ),
          );
        },
      );
    } catch (e) {
      debugPrint('Error in OptimizedAnimatedPOIIcon build: $e');
      // Return static icon as fallback
      return const Icon(Icons.info, color: Colors.deepPurpleAccent, size: 28);
    }
  }
}

class AnimatedPOIIcon extends StatefulWidget {
  const AnimatedPOIIcon({super.key});

  @override
  State<AnimatedPOIIcon> createState() => _AnimatedPOIIconState();
}

// For POI icon animation
class _AnimatedPOIIconState extends State<AnimatedPOIIcon>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    try {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(seconds: 1),
      );
      _controller?.repeat(reverse: true);
    } catch (e) {
      debugPrint('Error initializing AnimationController: $e');
      _controller = null;
    }
  }

  @override
  void dispose() {
    try {
      _controller?.dispose();
    } catch (e) {
      debugPrint('Error disposing AnimationController: $e');
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // If controller is null, return static icon
    if (_controller == null) {
      return const Icon(Icons.info, color: Colors.deepPurpleAccent, size: 28);
    }

    try {
      return ScaleTransition(
        scale: Tween(begin: 1.0, end: 1.3).animate(
          CurvedAnimation(parent: _controller!, curve: Curves.easeInOut),
        ),
        child: const Icon(Icons.info, color: Colors.deepPurpleAccent, size: 28),
      );
    } catch (e) {
      debugPrint('Error in AnimatedPOIIcon build: $e');
      // Return static icon as fallback
      return const Icon(Icons.info, color: Colors.deepPurpleAccent, size: 28);
    }
  }
}
