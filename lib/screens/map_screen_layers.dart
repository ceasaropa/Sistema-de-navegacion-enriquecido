part of 'map_screen.dart';

extension _MapLayers on _MapScreenState {
  List<Polygon> _buildSafePolygons() {
    try {
      if (!_gridConverterReady) return [];

      final visible = _getVisibleUserObstacles();
      if (visible.isEmpty) return [];

      final polygons = <Polygon>[];
      for (final cell in visible) {
        final polyPoints = getCellPolygon(cell.x, cell.y);
        if (polyPoints.length < 3) continue;

        final isCore = _userObstacles.contains(cell);
        final fillColor =
            isCore ? Colors.brown.withValues(alpha: 0.35) : Colors.brown.withValues(alpha: 0.2);
        final strokeColor = Colors.brown.shade700;

        polygons.add(
          Polygon(
            points: polyPoints,
            color: fillColor,
            borderColor: strokeColor,
            borderStrokeWidth: 1.5,
            isFilled: true,
            disableHolesBorder: true,
          ),
        );
      }

      return polygons;
    } catch (e) {
      debugPrint('Error building obstacle polygons: $e');
      return [];
    }
  }

  List<Polyline> _buildSafePolylines() {
    try {
      List<Polyline> polylines = [];

      debugPrint('=== BUILDING POLYLINES ===');
      debugPrint('Primary route length: ${_primaryRoute.length}');
      debugPrint('Recalculated route length: ${_recalculatedRoute.length}');
      debugPrint('Grid initialized: ${_initContext.gridInitialized}');

      // PRIORITY 0: USER WALK TRAIL (drawn first so routes stay on top)
      if (_showWalkTrail && _walkTrail.length >= 2) {
        polylines.add(
          Polyline(
            points: List<LatLng>.from(_walkTrail),
            color: Colors.blue.shade600,
            strokeWidth: 4.0,
            isDotted: false,
            useStrokeWidthInMeter: false,
          ),
        );
      }

      // PRIORITY 1: PRIMARY ROUTE (BLUE)
      final List<LatLng> primaryPolylineSource =
          _primaryRoute.length >= 2 ? _primaryRoute : path;
      if (primaryPolylineSource.length >= 2) {
        debugPrint('=== ADDING PRIMARY ROUTE POLYLINES ===');
        debugPrint('Primary route points: ${primaryPolylineSource.length}');
        debugPrint('Primary route starts at: ${primaryPolylineSource.first}');
        debugPrint('Primary route ends at: ${primaryPolylineSource.last}');

        polylines.add(
          Polyline(
            points: primaryPolylineSource,
            color: Colors.white.withValues(alpha: 0.45),
            strokeWidth: 9.0,
            isDotted: false,
            useStrokeWidthInMeter: false,
          ),
        );

        polylines.add(
          Polyline(
            points: primaryPolylineSource,
            color: Colors.blue.shade700.withValues(alpha: 0.5),
            strokeWidth: 7.0,
            isDotted: false,
            useStrokeWidthInMeter: false,
          ),
        );

        debugPrint('? Primary route polylines added: border + blue');
      }

      // PRIORITY 2: RECALCULATED ROUTE (ORANGE, ON TOP)
      if (_recalculatedRoute.length >= 2) {
        debugPrint('=== ADDING RECALCULATED ROUTE POLYLINES ===');
        debugPrint('Recalculated points: ${_recalculatedRoute.length}');
        debugPrint('Recalculated starts at: ${_recalculatedRoute.first}');
        debugPrint('Recalculated ends at: ${_recalculatedRoute.last}');

        polylines.add(
          Polyline(
            points: _recalculatedRoute,
            color: Colors.white.withValues(alpha: 0.5),
            strokeWidth: 9.0,
            isDotted: false,
            useStrokeWidthInMeter: false,
          ),
        );

        polylines.add(
          Polyline(
            points: _recalculatedRoute,
            color: Colors.deepOrange.shade700.withValues(alpha: 0.8),
            strokeWidth: 7.0,
            isDotted: false,
            useStrokeWidthInMeter: false,
          ),
        );

        debugPrint('? Recalculated route polylines added: border + orange');
      }

      if (primaryPolylineSource.length < 2 &&
          _recalculatedRoute.length < 2) {
        debugPrint('?? WARNING: No route data available to display');
      }

      debugPrint('=== POLYLINES BUILD COMPLETE ===');
      debugPrint('Total polylines: ${polylines.length}');
      debugPrint('Primary route polylines: ${primaryPolylineSource.length >= 2 ? 2 : 0}');
      debugPrint('Recalculated polylines: ${_recalculatedRoute.length >= 2 ? 2 : 0}');
      return polylines;
    } catch (e, stackTrace) {
      debugPrint('=== ERROR BUILDING POLYLINES ===');
      debugPrint('Error: $e');
      debugPrint('Stack trace: $stackTrace');

      debugPrint('Returning empty polylines list as final fallback');
      return [];
    }
  }
}
