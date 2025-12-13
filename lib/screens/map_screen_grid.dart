part of 'map_screen.dart';

extension _MapGridHelpers on _MapScreenState {
  Point<int> latLngToGrid(LatLng point) {
    if (!_gridConverterReady) {
      throw StateError('Grid converter not ready');
    }
    final gridCoords = _gridConverter.latLngToGrid(point);
    return Point(gridCoords['gridX']!.toInt(), gridCoords['gridY']!.toInt());
  }

  bool _isCellWithinGrid(Point<int> cell) {
    return cell.x >= 0 && cell.x < numRows && cell.y >= 0 && cell.y < numCols;
  }

  LatLng gridToLatLng(Node node) {
    if (!_gridConverterReady) {
      throw StateError('Grid converter not ready');
    }
    return _gridConverter.gridCoordsToLatLng(node.row, node.col);
  }

  List<LatLng> getCellPolygon(int row, int col) {
    if (!_gridConverterReady) {
      return [];
    }
    return _gridConverter.getGridCellPolygon(row, col);
  }

  /// Busca la celda caminable más cercana a la celda dada (incluida ella misma).
  Point<int>? _findNearestWalkableCell(Point<int> cell, {int maxRadius = 8}) {
    bool isWalkable(Point<int> c) {
      if (!_isCellWithinGrid(c)) return false;
      return grid[c.x][c.y].walkable;
    }

    if (isWalkable(cell)) return cell;

    for (int r = 1; r <= maxRadius; r++) {
      for (int dx = -r; dx <= r; dx++) {
        for (int dy = -r; dy <= r; dy++) {
          if (dx.abs() != r && dy.abs() != r) continue; // perímetro
          final candidate = Point<int>(cell.x + dx, cell.y + dy);
          if (isWalkable(candidate)) {
            return candidate;
          }
        }
      }
    }
    return null;
  }

  /// Convierte un LatLng a la celda caminable más cercana; retorna null si no hay.
  LatLng? _nearestWalkableLatLng(LatLng pos) {
    if (!_gridConverterReady) return pos;
    try {
      final cell = latLngToGrid(pos);
      final nearest = _findNearestWalkableCell(cell);
      if (nearest == null) return null;
      return gridToLatLng(Node(row: nearest.x, col: nearest.y));
    } catch (_) {
      return pos;
    }
  }

  /// Validate that none of the path nodes fall on obstacle cells.
  bool _pathIntersectsObstacles(List<Node> nodePath) {
    if (nodePath.isEmpty || grid.isEmpty) return false;

    final obstacleSet =
        _inflatedObstacles.isNotEmpty ? _inflatedObstacles : obstacles;
    if (obstacleSet.isEmpty) return false;

    for (final node in nodePath) {
      if (node.row < 0 ||
          node.row >= grid.length ||
          node.col < 0 ||
          node.col >= grid[0].length) {
        return true;
      }

      if (!grid[node.row][node.col].walkable) return true;
      if (obstacleSet.contains(Point<int>(node.row, node.col))) return true;
    }

    return false;
  }

  /// Simple viewport culling helper methods
  LatLngBounds? _getVisibleBounds() {
    try {
      final bounds = _mapController.camera.visibleBounds;
      const double padding = 0.1;

      final latSpan = bounds.north - bounds.south;
      final lngSpan = bounds.east - bounds.west;

      return LatLngBounds(
        LatLng(
          bounds.south - (latSpan * padding),
          bounds.west - (lngSpan * padding),
        ),
        LatLng(
          bounds.north + (latSpan * padding),
          bounds.east + (lngSpan * padding),
        ),
      );
    } catch (_) {
      // If camera isn't ready yet, return null so callers can skip rendering
      return null;
    }
  }

  bool _isPointVisible(LatLng point, LatLngBounds visibleBounds) {
    return point.latitude >= visibleBounds.south &&
        point.latitude <= visibleBounds.north &&
        point.longitude >= visibleBounds.west &&
        point.longitude <= visibleBounds.east;
  }

  int _calculateLOD(double zoomLevel) {
    if (zoomLevel < 16) return 20;
    if (zoomLevel < 17) return 10;
    if (zoomLevel < 18) return 5;
    if (zoomLevel < 19) return 2;
    return 1;
  }

  List<Polyline> buildOptimizedGridLines() {
    final List<Polyline> lines = [];

    final endGridLat = startBounds.latitude + numRows * latStep;
    final endGridLng = startBounds.longitude + numCols * lngStep;

    // Get current zoom level for LOD
    double zoomLevel = 18.0; // Default zoom level
    try {
      zoomLevel = _mapController.camera.zoom;
    } catch (e) {
      // Use default zoom level if there's an error
      debugPrint('Error getting zoom level: $e');
    }

    final int lod = _calculateLOD(zoomLevel);

    try {
      final visibleBounds = _getVisibleBounds();

      final startRow =
          visibleBounds == null
              ? 0
              : ((visibleBounds.south - startBounds.latitude) / latStep)
                  .floor()
                  .clamp(0, numRows);
      final endRow =
          visibleBounds == null
              ? numRows
              : ((visibleBounds.north - startBounds.latitude) / latStep)
                  .ceil()
                  .clamp(0, numRows);
      final startCol =
          visibleBounds == null
              ? 0
              : ((visibleBounds.west - startBounds.longitude) / lngStep)
                  .floor()
                  .clamp(0, numCols);
      final endCol =
          visibleBounds == null
              ? numCols
              : ((visibleBounds.east - startBounds.longitude) / lngStep)
                  .ceil()
                  .clamp(0, numCols);

      // Draw grid lines within visible bounds only
      final gridStep = lod;
      for (int i = startRow; i <= endRow; i += gridStep) {
        final lat = startBounds.latitude + i * latStep;
        lines.add(
          Polyline(
            points: [
              LatLng(lat, startBounds.longitude),
              LatLng(lat, endGridLng),
            ],
            color: Colors.black.withValues(alpha: 0.3),
            strokeWidth: 0.3,
          ),
        );
      }

      for (int j = startCol; j <= endCol; j += gridStep) {
        final lng = startBounds.longitude + j * lngStep;
        lines.add(
          Polyline(
            points: [
              LatLng(startBounds.latitude, lng),
              LatLng(endGridLat, lng),
            ],
            color: Colors.black.withValues(alpha: 0.3),
            strokeWidth: 0.3,
          ),
        );
      }
    } catch (e) {
      debugPrint('Error building optimized grid lines: $e');
    }

    return lines;
  }
}
// ignore_for_file: unused_element
