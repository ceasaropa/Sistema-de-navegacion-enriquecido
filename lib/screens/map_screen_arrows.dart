part of 'map_screen.dart';

extension _MapArrows on _MapScreenState {
  /// Build arrow layer for movement tracking
  Widget _buildArrowLayer() {
    final markers = <Marker>[];

    if (_currentArrowState != null && _currentArrowState!.isVisible) {
      markers.add(_buildArrowMarker(_currentArrowState!, isTrailPoint: false));
    }

    return MarkerLayer(markers: markers);
  }

  /// Build individual arrow marker with orientation cone
  Marker _buildArrowMarker(
    ArrowState arrowState, {
    required bool isTrailPoint,
  }) {
    try {
      // Validate arrow state
      if (!_validateArrowState(arrowState)) {
        debugPrint('Invalid arrow state detected, using fallback');
        return _buildFallbackMarker(arrowState, isTrailPoint);
      }

      final size = isTrailPoint ? 20.0 : 32.0;
      final color =
          isTrailPoint ? Colors.orange.withValues(alpha: 0.6) : Colors.orange;
      final opacity =
          isTrailPoint ? arrowState.trailOpacity : arrowState.opacity;

      return Marker(
        point: arrowState.position,
        width: size,
        height: size,
        child: RepaintBoundary(
          child: AnimatedOpacity(
            opacity: opacity,
            duration: const Duration(milliseconds: 200),
            child: Transform.rotate(
              // Use heading angle (smoothed) to avoid erratic jumps
              angle: _deviceAngle,
              child: Icon(Icons.navigation, color: color, size: size),
            ),
          ),
        ),
      );
    } catch (e) {
      debugPrint('Error building arrow marker: $e');
      return _buildFallbackMarker(arrowState, isTrailPoint);
    }
  }

  /// Validate arrow state for safe rendering
  bool _validateArrowState(ArrowState arrowState) {
    try {
      return arrowState.position.latitude.isFinite &&
          arrowState.position.longitude.isFinite &&
          arrowState.rotation.isFinite &&
          arrowState.scale > 0 &&
          arrowState.scale.isFinite &&
          arrowState.confidence >= 0 &&
          arrowState.confidence <= 1 &&
          arrowState.size > 0;
    } catch (e) {
      debugPrint('Error validating arrow state: $e');
      return false;
    }
  }

  /// Build fallback marker for error cases
  Marker _buildFallbackMarker(ArrowState arrowState, bool isTrailPoint) {
    return Marker(
      point: arrowState.position,
      width: 30,
      height: 30,
      child: Icon(
        isTrailPoint ? Icons.circle : Icons.navigation,
        color:
            isTrailPoint
                ? Colors.grey.withValues(alpha: 0.6)
                : Colors.blue.withValues(alpha: 0.7),
        size: isTrailPoint ? 8 : 20,
      ),
    );
  }

  /// Build legacy arrow widget (fallback without cone)
  // ignore: unused_element
  Widget _buildLegacyArrowWidget(ArrowState arrowState, bool isTrailPoint) {
    return AnimatedOpacity(
      opacity: isTrailPoint ? arrowState.trailOpacity : arrowState.opacity,
      duration: const Duration(milliseconds: 200),
      child: Transform.rotate(
        angle: arrowState.rotation * pi / 180,
        child: AnimatedContainer(
          duration: Duration(milliseconds: isTrailPoint ? 100 : 300),
          child: AnimatedScale(
            scale: arrowState.scale,
            duration: Duration(milliseconds: isTrailPoint ? 100 : 200),
            child: Icon(
              isTrailPoint ? Icons.circle : Icons.navigation,
              color: isTrailPoint ? Colors.blue.withValues(alpha: 0.6) : Colors.blue,
              size: isTrailPoint ? 12 : 30,
              shadows: [
                Shadow(
                  offset: const Offset(1, 1),
                  blurRadius: 2,
                  color: Colors.black.withValues(alpha: 0.3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
