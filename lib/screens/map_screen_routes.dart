part of 'map_screen.dart';

extension _MapRoutes on _MapScreenState {
  /// Simple BFS fallback path that respects non-walkable cells.
  List<Node> _computeSafeFallbackPath(Point<int> start, Point<int> goal) {
    if (!_isCellWithinGrid(start) ||
        !_isCellWithinGrid(goal) ||
        !grid[start.x][start.y].walkable ||
        !grid[goal.x][goal.y].walkable) {
      return [];
    }

    final visited = <Point<int>>{start};
    final Map<Point<int>, Point<int>?> parent = {start: null};
    final queue = Queue<Point<int>>()..add(start);
    const dirs = [
      [1, 0],
      [-1, 0],
      [0, 1],
      [0, -1],
    ];

    while (queue.isNotEmpty) {
      final current = queue.removeFirst();
      if (current == goal) break;

      for (final d in dirs) {
        final next = Point<int>(current.x + d[0], current.y + d[1]);
        if (!visited.contains(next) &&
            _isCellWithinGrid(next) &&
            grid[next.x][next.y].walkable) {
          visited.add(next);
          parent[next] = current;
          queue.add(next);
        }
      }
    }

    if (!parent.containsKey(goal)) return [];

    final pathCells = <Point<int>>[];
    Point<int>? step = goal;
    while (step != null) {
      pathCells.add(step);
      step = parent[step];
    }

    final ordered = pathCells.reversed.toList();
    return ordered.map((p) => grid[p.x][p.y]).toList();
  }

  /// Calculate path between startPoint and goalPoint using current grid.
  Future<void> calculatePath() async {
    debugPrint('=== CALCULATE PATH STARTED ===');

    if (startPoint == null || goalPoint == null) {
      debugPrint('ERROR: Start or goal point is null');
      return;
    }

    if (_isCalculatingRoute) {
      debugPrint('Route calculation already in progress');
      return;
    }

    if (!_initContext.gridInitialized) {
      _showUserMessage('La grilla no está lista todavía', Colors.orange);
      return;
    }

    setState(() {
      _isCalculatingRoute = true;
    });

    try {
      final startSnap = _nearestWalkableLatLng(startPoint!);
      final goalSnap = _nearestWalkableLatLng(goalPoint!);

      if (startSnap == null || goalSnap == null) {
        _showUserMessage(
          'No hay celdas libres cercanas para inicio/destino',
          Colors.red,
        );
        return;
      }

      startPoint = startSnap;
      goalPoint = goalSnap;

      final startCell = latLngToGrid(startSnap);
      final goalCell = latLngToGrid(goalSnap);

      if (startCell == goalCell) {
        _showUserMessage(
          'Selecciona un destino diferente al inicio',
          Colors.orange,
        );
        return;
      }

      if (startCell.x < 0 ||
          startCell.x >= grid.length ||
          startCell.y < 0 ||
          startCell.y >= grid[0].length ||
          goalCell.x < 0 ||
          goalCell.x >= grid.length ||
          goalCell.y < 0 ||
          goalCell.y >= grid[0].length) {
        _showUserMessage('Puntos fuera de los límites del mapa', Colors.red);
        return;
      }

      await _ensureObstaclesReady();

      final startNode = grid[startCell.x][startCell.y];
      final goalNode = grid[goalCell.x][goalCell.y];

      if (!startNode.walkable || !goalNode.walkable) {
        _showUserMessage(
          'Punto de inicio o destino no es accesible',
          Colors.orange,
        );
        return;
      }

      _showUserMessage('Calculando ruta...', Colors.blue);

      var calculatedPath = await _executePathCalculation(
        startNode,
        goalNode,
        startCell,
        goalCell,
      );

      if (calculatedPath.isEmpty) {
        calculatedPath = _computeSafeFallbackPath(startCell, goalCell);
      }

      if (calculatedPath.isEmpty) {
        _showUserMessage(
          'Ruta no posible: no hay celdas libres conectando inicio y destino',
          Colors.orange,
        );
        _ensureArrowInitialized();
        return;
      }

      if (_pathIntersectsObstacles(calculatedPath)) {
        debugPrint(
          'Route intersects obstacles, refreshing grid and retrying calculation',
        );
        _applyObstaclesToGrid(
          _inflatedObstacles.isNotEmpty ? _inflatedObstacles : obstacles,
        );
        calculatedPath = await _executePathCalculation(
          startNode,
          goalNode,
          startCell,
          goalCell,
        );

        if (calculatedPath.isEmpty) {
          calculatedPath = _computeSafeFallbackPath(startCell, goalCell);
        }

        if (calculatedPath.isEmpty) {
          _showUserMessage(
            'Ruta no posible: no hay celdas libres conectando inicio y destino',
            Colors.orange,
          );
          _ensureArrowInitialized();
          return;
        }

        if (_pathIntersectsObstacles(calculatedPath)) {
          _showUserMessage(
            'La ruta atraviesa obstáculos. Ajusta los puntos e inténtalo de nuevo.',
            Colors.orange,
          );
          return;
        }
      }

      if (calculatedPath.isEmpty) {
        _showUserMessage('No se encontró ruta entre los puntos', Colors.orange);
        return;
      }

      final latLngPath =
          calculatedPath.map((node) => gridToLatLng(node)).toList();

      if (mounted) {
        final routeCells =
            calculatedPath.map((n) => Point(n.row, n.col)).toList();
        final newVisiblePOIs =
            pointsOfInterest.where((poi) {
              return isPOINearRoute(poi.cell, routeCells);
            }).toList();

        setState(() {
          final calculatedLatLngPath = List<LatLng>.from(latLngPath);
          path = calculatedLatLngPath;
          if (_isRecalculationPending) {
            if (_primaryRoute.isEmpty) {
              _primaryRoute = List<LatLng>.from(calculatedLatLngPath);
            }
            _recalculatedRoute = calculatedLatLngPath;
          } else {
            _primaryRoute = calculatedLatLngPath;
            _recalculatedRoute = [];
          }
          _routePOIs = [...newVisiblePOIs, ..._userPOIs];
          visiblePOIs = _routePOIs;
          _lastDistanceToGoalMeters = null;
          _navigationMode = _globalSensorManager?.isRunning == true;
          _ensureArrowInitialized(
            initialHeadingDeg:
                _globalSensorManager?.adjustedHeading ??
                _globalSensorManager?.heading ??
                0.0,
          );
        });

        _showUserMessage(
          'Ruta calculada: ${latLngPath.length} puntos',
          Colors.green,
        );
      }
    } catch (e, stackTrace) {
      debugPrint('=== PATH CALCULATION ERROR ===');
      debugPrint('Error: $e');
      debugPrint('Stack trace: $stackTrace');
      _showUserMessage('Error calculando la ruta: $e', Colors.red);
    } finally {
      _isRecalculationPending = false;
      if (mounted) {
        setState(() {
          _isCalculatingRoute = false;
        });
      } else {
        _isCalculatingRoute = false;
      }
    }
  }

  /// Execute path calculation with multiple fallback strategies
  Future<List<Node>> _executePathCalculation(
    Node startNode,
    Node goalNode,
    Point<int> startCell,
    Point<int> goalCell,
  ) async {
    debugPrint('=== EXECUTING PATH CALCULATION ===');

    // Strategy 1: Background processor with timeout
    try {
      debugPrint('Trying background processor calculation...');
      final nodePath = await BackgroundProcessor.instance
          .calculatePath(
            grid: grid,
            startX: startCell.x,
            startY: startCell.y,
            goalX: goalCell.x,
            goalY: goalCell.y,
          )
          .timeout(const Duration(seconds: 8));

      if (nodePath.isNotEmpty) {
        debugPrint('Background processor SUCCESS: ${nodePath.length} nodes');
        return nodePath;
      } else {
        debugPrint('Background processor returned empty path');
      }
    } catch (bgError) {
      debugPrint('Background processor FAILED: $bgError');
    }

    debugPrint('=== ALL PATH CALCULATION STRATEGIES FAILED ===');
    return [];
  }

  // To filter POIs near the calculated route
  bool isPOINearRoute(
    Point<int> poiCell,
    List<Point<int>> routeCells, {
    int distance = 2,
  }) {
    for (var cell in routeCells) {
      if ((poiCell.x - cell.x).abs() <= distance &&
          (poiCell.y - cell.y).abs() <= distance) {
        return true;
      }
    }
    return false;
  }
}
// ignore_for_file: invalid_use_of_protected_member
