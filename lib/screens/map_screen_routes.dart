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

  Future<void> _openRouteExportPicker() async {
    if (!_initContext.gridInitialized) {
      _showUserMessage('La grilla no está lista', Colors.orange);
      return;
    }

    try {
      final dir = await getApplicationDocumentsDirectory();
      final files = await dir
          .list()
          .where(
            (entity) =>
                entity is File &&
                entity.path.toLowerCase().endsWith('.json'),
          )
          .cast<File>()
          .toList();

      if (files.isEmpty) {
        _showUserMessage(
          'No hay exports de ruta en ${dir.path}',
          Colors.orange,
        );
        return;
      }

      files.sort(
        (a, b) =>
            b.statSync().modified.compareTo(a.statSync().modified),
      );

      if (!mounted) return;
      final selected = await showDialog<File?>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Selecciona route export'),
          children: [
            ...files.map(
              (file) => SimpleDialogOption(
                onPressed: () => Navigator.of(context).pop(file),
                child: Text(_fileNameFromPath(file.path)),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancelar'),
            ),
          ],
        ),
      );

      if (selected == null) return;

      final raw = await selected.readAsString();
      final data = jsonDecode(raw);
      final parsed = _parseRouteExport(data);

      if (parsed == null || parsed.primary.length < 2) {
        _showUserMessage(
          'Formato de route export no reconocido',
          Colors.red,
        );
        return;
      }

      final routeCells = <Point<int>>[];
      for (final latLng in [...parsed.primary, ...parsed.recalculated]) {
        try {
          routeCells.add(latLngToGrid(latLng));
        } catch (_) {
          // Ignore points we cannot project to the grid
        }
      }

      final newVisiblePOIs = routeCells.isEmpty
          ? <POI>[]
          : pointsOfInterest
              .where((poi) => isPOINearRoute(poi.cell, routeCells))
              .toList();

      if (!mounted) return;

      setState(() {
        final importedCopy = List<LatLng>.from(parsed.primary);
        startPoint = importedCopy.first;
        goalPoint = importedCopy.last;
        path = importedCopy;
        _primaryRoute = importedCopy;
        _recalculatedRoute = List<LatLng>.from(parsed.recalculated);
        if (parsed.walk.isNotEmpty) {
          _walkTrail
            ..clear()
            ..addAll(parsed.walk);
        }
        _routePOIs = [...newVisiblePOIs, ..._userPOIs];
        visiblePOIs = _routePOIs;
        _lastDistanceToGoalMeters = null;
        _navigationMode = _globalSensorManager?.isRunning == true;
      });

      _showUserMessage(
        'Route export cargado (${parsed.primary.length} puntos)',
        Colors.green,
      );
    } catch (e) {
      debugPrint('Error cargando route export: $e');
      _showUserMessage(
        'No se pudo cargar el route export',
        Colors.red,
      );
    }
  }

  ({List<LatLng> primary, List<LatLng> recalculated, List<LatLng> walk})?
      _parseRouteExport(dynamic data) {
    Iterable<dynamic>? primaryPoints;
    Iterable<dynamic>? recalculatedPoints;
    Iterable<dynamic>? walkPoints;

    if (data is Map) {
      for (final key in ['route', 'path', 'points']) {
        final candidate = data[key];
        if (candidate is List) {
          primaryPoints = candidate;
          break;
        }
      }

      // Soportar export de sesiones con samples
      if (primaryPoints == null && data['samples'] is List) {
        primaryPoints = data['samples'] as List;
      }

      // Export agrupado (primaryRoute, recalculatedRoute, userWalkTrail)
      if (data['primaryRoute'] is Map &&
          data['primaryRoute']['points'] is List) {
        primaryPoints = data['primaryRoute']['points'] as List;
      }
      if (data['recalculatedRoute'] is Map &&
          data['recalculatedRoute']['points'] is List) {
        recalculatedPoints = data['recalculatedRoute']['points'] as List;
      }
      if (data['userWalkTrail'] is Map &&
          data['userWalkTrail']['points'] is List) {
        walkPoints = data['userWalkTrail']['points'] as List;
      }

      if (primaryPoints == null) {
        for (final key in ['primaryRoute', 'recalculatedRoute', 'userWalkTrail']) {
          final routeSection = data[key];
          if (routeSection is Map && routeSection['points'] is List) {
            primaryPoints = routeSection['points'] as List;
            break;
          }
        }
      }
    } else if (data is List) {
      primaryPoints = data;
    }

    if (primaryPoints == null) return null;

    final primary = <LatLng>[];
    final recalculated = <LatLng>[];
    final walk = <LatLng>[];

    for (final item in primaryPoints) {
      if (item is Map) {
        final latLng = _extractLatLngFromMap(item);
        if (latLng != null) primary.add(latLng);
      } else if (item is List && item.length >= 2) {
        final lat = item[0];
        final lng = item[1];
        if (lat is num && lng is num) {
          primary.add(LatLng(lat.toDouble(), lng.toDouble()));
        }
      }
    }

    if (recalculatedPoints != null) {
      for (final item in recalculatedPoints) {
        if (item is Map) {
          final latLng = _extractLatLngFromMap(item);
          if (latLng != null) recalculated.add(latLng);
        }
      }
    }

    if (walkPoints != null) {
      for (final item in walkPoints) {
        if (item is Map) {
          final latLng = _extractLatLngFromMap(item);
          if (latLng != null) walk.add(latLng);
        }
      }
    }

    return primary.isEmpty
        ? null
        : (primary: primary, recalculated: recalculated, walk: walk);
  }

  LatLng? _extractLatLngFromMap(Map item) {
    final lat = _toDouble(
      item['routeLat'] ??
          item['route_lat'] ??
          item['lat'] ??
          item['latitude'] ??
          item['userLat'] ??
          item['user_lat'],
    );
    final lng = _toDouble(
      item['routeLng'] ??
          item['route_lon'] ??
          item['route_longitude'] ??
          item['lng'] ??
          item['lon'] ??
          item['longitude'] ??
          item['userLng'] ??
          item['user_lon'] ??
          item['user_longitude'],
    );

    if (lat != null && lng != null) {
      return LatLng(lat, lng);
    }

    // Si solo vienen coordenadas locales en metros
    final xMeters = _toDouble(item['routeX'] ?? item['route_x'] ?? item['x']);
    final yMeters = _toDouble(item['routeY'] ?? item['route_y'] ?? item['y']);
    if (xMeters != null && yMeters != null) {
      return _metersOffsetToLatLng(xMeters, yMeters);
    }

    return null;
  }

  LatLng _metersOffsetToLatLng(double xMeters, double yMeters) {
    final latOffset = yMeters / 111320.0;
    final lngOffset =
        xMeters / (111320.0 * cos(startBounds.latitude * pi / 180));
    return LatLng(
      startBounds.latitude + latOffset,
      startBounds.longitude + lngOffset,
    );
  }

  double? _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.replaceAll(',', '.'));
    return null;
  }

  String _fileNameFromPath(String fullPath) {
    final segments = fullPath.split(Platform.pathSeparator);
    if (segments.isEmpty) return fullPath;
    return segments.last.isEmpty && segments.length > 1
        ? segments[segments.length - 2]
        : segments.last;
  }
}
// ignore_for_file: invalid_use_of_protected_member
