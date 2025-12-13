part of 'map_screen.dart';

extension _MapEditor on _MapScreenState {
  /// Apply the current obstacle set over the grid to make cells non-walkable.
  void _applyObstaclesToGrid(Set<Point<int>> source) {
    if (grid.isEmpty) return;

    // Reset all cells to walkable before applying new obstacles to avoid stale blocks.
    for (final row in grid) {
      for (final node in row) {
        node.walkable = true;
      }
    }

    if (source.isEmpty) return;

    for (final obstacle in source) {
      if (obstacle.x >= 0 &&
          obstacle.x < grid.length &&
          obstacle.y >= 0 &&
          obstacle.y < grid[0].length) {
        grid[obstacle.x][obstacle.y].walkable = false;
      }
    }
  }

  /// Ensure obstacles are loaded and painted on the grid before routing.
  Future<void> _ensureObstaclesReady() async {
    if (obstacles.isEmpty && !_initContext.obstaclesLoaded) {
      await loadObstacles();
    } else {
      _applyObstaclesToGrid(
        _inflatedObstacles.isNotEmpty ? _inflatedObstacles : obstacles,
      );
    }
  }

  void _addObstacleAtLatLng(LatLng latLng) {
    if (!_initContext.gridInitialized || grid.isEmpty) {
      _showUserMessage('La grilla no está lista', Colors.orange);
      return;
    }

    try {
      final cell = latLngToGrid(latLng);
      if (!_isCellWithinGrid(cell)) {
        _showUserMessage('Punto fuera del mapa', Colors.red);
        return;
      }

      setState(() {
        // Bloquea la celda y sus alrededores inmediatos (3x3) para un obstáculo más grande.
        for (int dx = -1; dx <= 1; dx++) {
          for (int dy = -1; dy <= 1; dy++) {
            final neighbor = Point<int>(cell.x + dx, cell.y + dy);
            if (_isCellWithinGrid(neighbor)) {
              _userObstacles.add(neighbor);
            }
          }
        }

        obstacles = {..._baseObstacles, ..._userObstacles};
        _inflatedUserObstacles = _inflateObstacles(_userObstacles, radius: 2);
        _inflatedObstacles = _inflateObstacles(obstacles, radius: 2);
        _applyObstaclesToGrid(
          _inflatedObstacles.isNotEmpty ? _inflatedObstacles : obstacles,
        );
      });

      if (startPoint != null && goalPoint != null && !_isCalculatingRoute) {
        // Tratar este cálculo como una recalculación a causa de obstáculos
        _isRecalculationPending = true;
        if (_primaryRoute.isEmpty && path.isNotEmpty) {
          _primaryRoute = List<LatLng>.from(path);
        }
        _recalculatedRoute = [];
        path = [];
        unawaited(calculatePath());
      }

      _showUserMessage('Obstáculo agregado', Colors.blueGrey);
    } catch (e) {
      debugPrint('Error agregando obstáculo: $e');
      _showUserMessage('No se pudo agregar el obstáculo', Colors.red);
    }
  }

  Future<void> _initializePOIs() async {
    try {
      // Check if POI asset exists before loading
      if (!await _validatePOIAsset()) {
        _initContext.addError('POI asset validation failed');
        pointsOfInterest = [];
        return;
      }

      await loadPOIsFromJson();

      // Validate loaded POIs
      if (pointsOfInterest.isNotEmpty) {
        pointsOfInterest =
            pointsOfInterest.where((poi) => _validatePOIData(poi)).toList();
        debugPrint('Validated ${pointsOfInterest.length} POIs');
      }

      _initContext.poisLoaded = true;
    } catch (e) {
      _initContext.addError('POIs loading failed: $e');
      pointsOfInterest = [];
      // Continue without POIs - not critical
    }
  }

  Future<bool> _validatePOIAsset() async {
    try {
      await rootBundle.loadString('assets/pois.json');
      return true;
    } catch (e) {
      debugPrint('POI asset validation failed: $e');
      return false;
    }
  }

  bool _validatePOIData(POI poi) {
    try {
      // Ensure grid is initialized before validating POI coordinates
      if (!_initContext.gridInitialized) {
        debugPrint('Cannot validate POI: grid not initialized');
        return false;
      }

      if (poi.cell.x < 0 || poi.cell.x >= numRows) {
        debugPrint(
          'POI ${poi.name} x-coordinate outside bounds: ${poi.cell.x} (max: $numRows)',
        );
        return false;
      }

      if (poi.cell.y < 0 || poi.cell.y >= numCols) {
        debugPrint(
          'POI ${poi.name} y-coordinate outside bounds: ${poi.cell.y} (max: $numCols)',
        );
        return false;
      }

      if (poi.name.isEmpty) {
        debugPrint('POI has empty name');
        return false;
      }

      if (poi.iconKey.isEmpty) {
        debugPrint('POI has empty icon key');
        return false;
      }

      return true;
    } catch (e) {
      debugPrint('POI data validation failed: $e');
      return false;
    }
  }

  IconData _iconForPOI(POI poi) {
    return kPoiIconOptions[poi.iconKey] ?? Icons.place;
  }

  Color _iconColorForPOI(POI poi) {
    switch (poi.iconKey) {
      case 'stairs':
        return Colors.blueGrey;
      case 'extinguisher':
        return Colors.redAccent;
      case 'power':
        return Colors.amber.shade800;
      case 'room':
        return Colors.teal;
      case 'medical':
        return Colors.pinkAccent;
      case 'school':
        return Colors.indigo;
      case 'flag':
        return Colors.deepOrange;
      default:
        return Colors.deepPurpleAccent;
    }
  }

  Future<void> _openAddPOIDialog() async {
    if (!_initContext.gridInitialized) {
      _showUserMessage('La grilla no esta lista', Colors.orange);
      return;
    }

    final nameController = TextEditingController(text: _pendingPOIName ?? '');
    final descController = TextEditingController(
      text: _pendingPOIDescription ?? '',
    );
    String iconKey = _pendingPOIIconKey;

    final result = await showDialog<Map<String, String>>(
      context: context,
      builder:
          (_) => AlertDialog(
            title: const Text('Nuevo punto de interes'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(labelText: 'Nombre'),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: descController,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Descripcion'),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: iconKey,
                    decoration: const InputDecoration(labelText: 'Icono'),
                    items:
                        kPoiIconOptions.entries
                            .map(
                              (entry) => DropdownMenuItem<String>(
                                value: entry.key,
                                child: Row(
                                  children: [
                                    Icon(entry.value, size: 20),
                                    const SizedBox(width: 8),
                                    Text(entry.key),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        iconKey = value;
                      }
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancelar'),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(context, {
                    'name': nameController.text.trim(),
                    'description': descController.text.trim(),
                    'iconKey': iconKey,
                  });
                },
                child: const Text('Elegir punto en el mapa'),
              ),
            ],
          ),
    );

    if (result == null) return;

    final name = result['name']?.trim() ?? '';
    final description = result['description']?.trim() ?? '';
    final selectedIcon = result['iconKey'] ?? 'info';

    if (name.isEmpty) {
      _showUserMessage('Ponle nombre al punto', Colors.orange);
      return;
    }

    setState(() {
      _pendingPOIName = name;
      _pendingPOIDescription = description;
      _pendingPOIIconKey = selectedIcon;
      _isAddingPOIMode = true;
    });

    _showUserMessage('Toca el mapa para ubicar el POI', Colors.blue);
  }

  Future<void> _handleAddPOITap(LatLng latlng) async {
    if (!_isAddingPOIMode) return;

    try {
      final cell = latLngToGrid(latlng);
      if (!_isCellWithinGrid(cell)) {
        _showUserMessage('El punto esta fuera del mapa', Colors.red);
        return;
      }

      final poi = POI(
        cell: cell,
        name: _pendingPOIName ?? 'POI sin nombre',
        description: _pendingPOIDescription ?? '',
        iconKey: _pendingPOIIconKey,
      );

      if (!_validatePOIData(poi)) {
        _showUserMessage('No se pudo validar el POI', Colors.orange);
        return;
      }

      setState(() {
        pointsOfInterest.add(poi);
        _userPOIs.add(poi);
        visiblePOIs = [...visiblePOIs, poi];
        _isAddingPOIMode = false;
        _pendingPOIName = null;
        _pendingPOIDescription = null;
      });

      await _saveUserPOIs();

      _showUserMessage('POI agregado', Colors.green);
    } catch (e) {
      debugPrint('Error adding POI: $e');
      _showUserMessage('Error agregando el POI: $e', Colors.red);
    }
  }

  Set<Point<int>> _inflateObstacles(Set<Point<int>> base, {int radius = 1}) {
    final inflated = <Point<int>>{};
    for (final obstacle in base) {
      for (int dx = -radius; dx <= radius; dx++) {
        for (int dy = -radius; dy <= radius; dy++) {
          inflated.add(Point<int>(obstacle.x + dx, obstacle.y + dy));
        }
      }
    }
    return inflated;
  }

  Future<void> loadObstacles() async {
    try {
      // Use bundled obstacles to avoid stale/empty local files
      final loaded = await _obstaclesRepo.loadFromAssetOnly();
      final inflated = _inflateObstacles(loaded, radius: 2);
      void applyLoaded() {
        _baseObstacles = loaded;
        obstacles = {..._baseObstacles, ..._userObstacles};
        _inflatedObstacles = _inflateObstacles(obstacles, radius: 2);
        _inflatedUserObstacles = _inflateObstacles(_userObstacles, radius: 2);
        _applyObstaclesToGrid(
          _inflatedObstacles.isNotEmpty ? _inflatedObstacles : obstacles,
        );
        _initContext.obstaclesLoaded = true;
      }

      if (mounted) {
        setState(() {
          applyLoaded();
        });
      } else {
        applyLoaded();
      }

      debugPrint('Obstáculos cargados desde asset: assets/obst/obstacles.json');
    } catch (e) {
      debugPrint('Error cargando obstáculos: $e');
    }
  }

  // For loading POIs from JSON file
  Future<void> loadPOIsFromJson() async {
    try {
      final String jsonString = await rootBundle.loadString('assets/pois.json');
      final assetPOIs = _decodePOIList(jsonString);
      final userPois = await _loadUserPOIs();
      final merged = [...assetPOIs, ...userPois];

      if (mounted) {
        setState(() {
          pointsOfInterest = merged;
          _userPOIs
            ..clear()
            ..addAll(userPois);
        });
      } else {
        pointsOfInterest = merged;
        _userPOIs
          ..clear()
          ..addAll(userPois);
      }
      debugPrint(
        'Loaded POIs: asset=${assetPOIs.length}, user=${userPois.length}, total=${pointsOfInterest.length}',
      );
    } catch (e) {
      debugPrint('Error loading POIs from JSON: $e');
      // Set empty list as fallback
      if (mounted) {
        setState(() {
          pointsOfInterest = [];
        });
      }
      // Don't rethrow - POIs are optional
    }
  }

  List<POI> _decodePOIList(String jsonString) {
    final List<dynamic> jsonList = json.decode(jsonString);
    final List<POI> loadedPOIs = [];
    for (final jsonItem in jsonList) {
      try {
        final poi = POI.fromJson(jsonItem);
        // Validate POI before adding
        if (_validatePOIData(poi)) {
          loadedPOIs.add(poi);
        } else {
          debugPrint('Skipping invalid POI: ${jsonItem}');
        }
      } catch (e) {
        debugPrint('Error parsing POI from JSON: $e, data: $jsonItem');
      }
    }
    return loadedPOIs;
  }

  Future<String> _userPOIPath() async {
    final dir = await getApplicationDocumentsDirectory();
    return '${dir.path}/user_pois.json';
  }

  Future<void> _saveUserPOIs() async {
    try {
      final path = await _userPOIPath();
      final file = File(path);
      final jsonList =
          [...pointsOfInterest, ..._userPOIs].map((p) => p.toJson()).toList();
      await file.writeAsString(jsonEncode(jsonList));
      debugPrint('POIs guardados en: $path');
    } catch (e) {
      debugPrint('Error guardando POIs: $e');
    }
  }

  Future<List<POI>> _loadUserPOIs() async {
    try {
      final path = await _userPOIPath();
      final file = File(path);
      if (!await file.exists()) {
        return [];
      }
      final contents = await file.readAsString();
      return _decodePOIList(contents);
    } catch (e) {
      debugPrint('Error cargando POIs de usuario: $e');
      return [];
    }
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

  /// Get visible obstacles using simple bounds checking
  List<Point<int>> _getVisibleObstacles() {
    try {
      final visibleBounds = _getVisibleBounds();
      final source =
          _inflatedObstacles.isNotEmpty ? _inflatedObstacles : obstacles;
      if (visibleBounds == null) return source.toList();
      return source.where((obstacle) {
        final latlng = gridToLatLng(Node(row: obstacle.x, col: obstacle.y));
        return _isPointVisible(latlng, visibleBounds);
      }).toList();
    } catch (e) {
      // Fallback to all obstacles if viewport culling fails
      final source =
          _inflatedObstacles.isNotEmpty ? _inflatedObstacles : obstacles;
      return source.toList();
    }
  }

  List<Point<int>> _getVisibleUserObstacles() {
    try {
      final visibleBounds = _getVisibleBounds();
      final source = _inflatedUserObstacles.isNotEmpty
          ? _inflatedUserObstacles
          : _userObstacles;
      if (visibleBounds == null) return source.toList();
      return source.where((obstacle) {
        final latlng = gridToLatLng(Node(row: obstacle.x, col: obstacle.y));
        return _isPointVisible(latlng, visibleBounds);
      }).toList();
    } catch (e) {
      final source = _inflatedUserObstacles.isNotEmpty
          ? _inflatedUserObstacles
          : _userObstacles;
      return source.toList();
    }
  }
}
// ignore_for_file: invalid_use_of_protected_member, unused_element, unused_local_variable, deprecated_member_use, unnecessary_brace_in_string_interps
