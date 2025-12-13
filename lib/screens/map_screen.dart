//Version 11/11 TG-CS
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/node.dart';
import 'dart:collection';
import 'dart:async';
import 'dart:math';

// For working with .json
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import '../models/poi.dart';
import '../obst/obstacles_repository.dart';

// For integration with Cesar
import '../sensor/global_sensor_manager.dart';
import '../utils/background_processor.dart';
import '../utils/map_grid_converter.dart';
import '../utils/arrow_animation_helper.dart';
import '../models/sensor_states.dart';

// Orientation cone widgets
import 'package:path_provider/path_provider.dart';
import 'dart:io';

import 'map/dataset_info.dart';
import 'map/dataset_loader.dart';
import 'map/map_constants.dart';
import 'map/map_initialization_context.dart';
import 'home_screen.dart';
import '../fingerprint/fingerprint_repository.dart';
import '../fingerprint/fingerprint_sample.dart';
import '../fingerprint/fingerprint_matcher.dart';
import '../fingerprint/fingerprint_training_screen.dart';

// WiFi scanning
import 'package:wifi_scan/wifi_scan.dart';

part 'map_screen_wifi.dart';
part 'map_screen_layers.dart';
part 'map_screen_datasets.dart';
part 'map_screen_arrows.dart';
part 'map_screen_view.dart';
part 'map_screen_editor.dart';
part 'map_screen_grid.dart';
part 'map_screen_routes.dart';
part 'map_screen_scaffold.dart';

const String kMemoryDatasetKey = 'memory';
const String kAssetDatasetKey = 'asset:fingerprints';
const String kAssetDatasetPath = 'assets/fingerprints.json';
const String kAssetDatasetName = 'fingerprints.json';
const Map<String, IconData> kPoiIconOptions = {
  'info': Icons.info,
  'flag': Icons.flag,
  'home': Icons.home,
  'star': Icons.star,
  'medical': Icons.local_hospital,
  'school': Icons.school,
  'place': Icons.place,
  'stairs': Icons.stairs,
  'extinguisher': Icons.local_fire_department,
  'power': Icons.electrical_services,
  'room': Icons.meeting_room,
};

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> with TickerProviderStateMixin {
  // New variables
  LatLng? startPoint; // Start point
  LatLng? goalPoint; // Goal point
  bool selectingStart = true; // Flag to select start or goal point
  // New variables
  // final int numRows = 800; // rows
  // final int numCols = 800; // columns
  // Change for square grid without deforming map
  // Grid size (fixed rows, columns are calculated)
  static const int kNumRows = 400;
  static const double kCellSizeMeters = MapGridConverter.gridScale;
  static const double _poiVisibilityRadiusMeters = 6.0;
  static const int _poiVisibilityRadiusCells = 60; // 6m at 0.1m per cell
  late int numRows; // = kNumRows (assigned in _recomputeGridMetrics)
  late int numCols; // calculated to make square cells
  late double latStep; // cell size in latitude
  late double lngStep; // cell size in longitude (equal to latStep)
  double _mapAspectRatio = 1.0;
  double _mapWidthMeters = kNumRows * kCellSizeMeters;
  double _mapHeightMeters = kNumRows * kCellSizeMeters;

  // Set to track visited cells
  Set<Point<int>> visitedCells = {};
  // Trail of user positions converted to LatLng for drawing the walked path
  final List<LatLng> _walkTrail = [];
  // Trail of raw IMU positions para contraste
  final List<LatLng> _rawTrail = [];
  static const double _trailDistanceThresholdMeters = 0.25;

  void _recomputeGridMetrics() {
    try {
      // Derive grid dimensions from calibrated pixel density (39.51 px/m)
      numRows = max(1, (_mapHeightMeters / kCellSizeMeters).round());
      numCols = max(1, (_mapWidthMeters / kCellSizeMeters).round());

      // Maintain 10cm cells using the shared grid scale
      const double metersPerDegreeLat = 111320.0;
      latStep = kCellSizeMeters / metersPerDegreeLat;
      lngStep =
          latStep; // Keep square cells in degrees to match the map converter

      // Update bounds to match the recomputed grid so the overlay stays in sync
      endBounds = LatLng(
        startBounds.latitude + latStep * numRows,
        startBounds.longitude + lngStep * numCols,
      );

      debugPrint(
        'Grid metrics computed for 10cm cells (39.51 px/m): ${numRows}x$numCols, latStep=$latStep, lngStep=$lngStep, mapSize=${_mapWidthMeters.toStringAsFixed(2)}mx${_mapHeightMeters.toStringAsFixed(2)}m, aspectRatio=$_mapAspectRatio',
      );
    } catch (e) {
      debugPrint('Error computing grid metrics: $e');
      // Set fallback values
      numRows = 400;
      numCols = 400;
      latStep = kCellSizeMeters / 111320.0;
      lngStep = latStep;
      endBounds = LatLng(
        startBounds.latitude + latStep * numRows,
        startBounds.longitude + lngStep * numCols,
      );
    }
  }

  // For following position
  LatLng?
  _currentPosition; // Current user position (fixed when selecting start)

  double _deviceAngle = 0.0; // Rotation angle in radians

  late List<List<Node>> grid;

  Set<Point<int>> obstacles = {}; // union of base + user
  Set<Point<int>> _baseObstacles = {}; // loaded from assets
  final Set<Point<int>> _userObstacles = {}; // added manually
  Set<Point<int>> _inflatedObstacles = {};
  Set<Point<int>> _inflatedUserObstacles = {};
  final ObstaclesRepository _obstaclesRepo = ObstaclesRepository();

  final MapController _mapController = MapController();
  // Here the calculated route will be stored
  List<LatLng> path = [];
  List<LatLng> _primaryRoute = [];
  List<LatLng> _recalculatedRoute = [];
  bool _isRecalculationPending = false;
  static const double _routeSnapDistanceMeters = 1.2;
  static const double _routeDirectionToleranceMeters = 0.4;
  static const double _arrivalThresholdMeters = 1.0;
  double? _lastDistanceToGoalMeters;

  // Recalculación automática de ruta
  static const double _offRouteThresholdMeters = 2.0;
  static const Duration _offRouteRecalcCooldown = Duration(seconds: 5);
  DateTime? _lastOffRouteRecalcAt;

  LatLng startBounds = LatLng(6.241, -75.589); // bottom left corner
  LatLng endBounds = LatLng(6.242, -75.587); // top right corner

  List<POI> pointsOfInterest = []; // All POIs from JSON
  List<POI> visiblePOIs = []; // POIs near the calculated route (preview mode)
  List<POI> _routePOIs = []; // Cached POIs close to the current route

  // Global sensor manager integration
  GlobalSensorManager? _globalSensorManager;
  bool showgraph = false;
  LatLng? _knnLatLng;
  double? _knnDistance;
  static const double _kKnnOriginThreshold = 8.0;
  bool _isCalculatingRoute = false;
  bool _isAddingPOIMode = false;
  bool _isAddingObstacleMode = false;
  bool _isSelectingKnnOrigin = false;

  // Fingerprint and WiFi scanning
  final FingerprintRepository _fingerprintRepository = FingerprintRepository();
  final FingerprintMatcher _matcher = FingerprintMatcher();
  FingerprintSample? _selectedFingerprintSample;
  FingerprintMatcherResult? _matcherResult;
  LatLng? _estimatedPosition;
  Map<String, int> _currentReading = const <String, int>{};
  bool _isScanning = false;
  bool _isQuickMonitoring = false;
  Timer? _quickTimer;
  static const Duration _fingerprintSnapCooldown = Duration(seconds: 10);
  static const double _fingerprintFusionWeight = 0.65; // 65% huella, 35% inercial
  static const double _maxFingerprintSnapDistanceMeters = 4.0; // evitar saltos >4m
  DateTime? _lastFingerprintSnapAt;
  bool _isAutoWifiScanning = false;
  static const double _autoScanStartMeters = 1.0;
  static const double _autoScanStopMeters = 1.3;
  bool _showWalkTrail = true;
  bool _showFingerprintMarkers = true;

  // Dataset management
  List<DatasetInfo> _datasets = const <DatasetInfo>[];
  String _selectedDatasetKey = kMemoryDatasetKey;
  List<FingerprintSample> _activeSamples = const <FingerprintSample>[];

  // Arrow positioning and animation
  ArrowState? _currentArrowState;
  late MapGridConverter _gridConverter;
  bool _gridConverterReady = false;
  LatLng? _arrowStartPosition;
  final List<ArrowState> _arrowPath = [];
  Timer? _arrowUpdateTimer;

  // For text boxes
  int _stepCount = 0;
  double _distanceMeters = 0.0;
  bool _navigationMode = false; // true when sensors are running

  // Map initialization context
  final MapInitializationContext _initContext = MapInitializationContext();
  bool _mapInitializationFailed = false;

  // Orientation cone configuration
  // ignore: unused_field
  String _pendingPOIIconKey = 'info';
  String? _pendingPOIName;
  String? _pendingPOIDescription;
  final List<POI> _userPOIs = [];

  // POI search
  String _poiSearchQuery = '';
  bool _showPoiSearch = false;
  AnimationController? _poiPulseController;
  Animation<double>? _poiPulseAnimation;

  @override
  void initState() {
    super.initState();

    _fingerprintRepository.addListener(_onFingerprintRepoChanged);
    _activeSamples = List<FingerprintSample>.from(_fingerprintRepository.samples);
    _initializeMapComponents();
    unawaited(_loadDatasets());
  }

  // Progressive initialization with error handling
  Future<void> _initializeMapComponents() async {
    _initContext.reset();
    _mapInitializationFailed = false;

    try {
      // Step 1: Grid metrics calculation (Critical)
      await _initializeGridMetrics();

      // Step 2: Initialize grid converter (must precede map usage)
      await _initializeGridConverter();

      _ensureArrowInitialized();

      // Step 3: Load obstacles (Optional)
      await _initializeObstacles();

      // Step 4: Load POIs (Optional)
      await _initializePOIs();

      // Step 5: Initialize global sensor manager (Optional but important)
      await _initializeGlobalSensorManager();

      // Step 6: Initialize animations (Optional)
      await _initializeAnimations();

      // Step 7: Initialize background processing
      await _initializeBackgroundProcessing();

      _initContext.mapCreated = true;
      debugPrint(
        'Map initialization completed successfully: ${_initContext.statusSummary}',
      );
    } catch (e) {
      _initContext.addError('Critical initialization failed: $e');
      _mapInitializationFailed = true;
      debugPrint('Map initialization failed: $e');
    }

    if (mounted) {
      setState(() {}); // Trigger rebuild with initialization results
    }
  }

  Future<void> _initializeGridMetrics() async {
    try {
      await _loadMapImageAspectRatio();
      _recomputeGridMetrics();

      // Validate coordinate bounds after calculating grid
      if (!_validateCoordinateBounds()) {
        throw Exception('Invalid coordinate bounds');
      }

      // Validate calculated grid dimensions
      if (numRows <= 0 || numCols <= 0 || latStep <= 0 || lngStep <= 0) {
        throw Exception(
          'Invalid grid dimensions calculated: rows=$numRows, cols=$numCols, latStep=$latStep, lngStep=$lngStep',
        );
      }

      // Initialize grid safely
      grid = List.generate(
        numRows,
        (row) => List.generate(numCols, (col) => Node(row: row, col: col)),
      );

      // Mark walkable obstacles after grid initialization
      _applyObstaclesToGrid(
        _inflatedObstacles.isNotEmpty ? _inflatedObstacles : obstacles,
      );

      _initContext.gridInitialized = true;
      debugPrint('Grid metrics initialized successfully: ${numRows}x$numCols');
    } catch (e) {
      _initContext.addError('Grid initialization failed: $e');
      // Try with default values as fallback
      try {
        numRows = 400;
        numCols = 400;
        latStep = 0.001;
        lngStep = 0.001;
        grid = List.generate(
          numRows,
          (row) => List.generate(numCols, (col) => Node(row: row, col: col)),
        );
        _initContext.gridInitialized = true;
        debugPrint('Grid initialized with default values');
      } catch (fallbackError) {
        _initContext.addError('Grid fallback failed: $fallbackError');
        rethrow; // This is critical, must work
      }
    }
  }

  Future<void> _initializeObstacles() async {
    try {
      await loadObstacles();
      _initContext.obstaclesLoaded = true;
    } catch (e) {
      _initContext.addError('Obstacles loading failed: $e');
      // Continue without obstacles - not critical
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

  Future<void> _initializeGlobalSensorManager() async {
    try {
      _globalSensorManager = GlobalSensorManager.getInstance();
      _globalSensorManager!.initialize();

      // Add listener for global sensor updates
      _globalSensorManager!.addListener(_onGlobalSensorUpdate);

      // Start arrow update timer
      _arrowUpdateTimer = Timer.periodic(const Duration(milliseconds: 200), (
        timer,
      ) {
        _updateArrowPosition();
      });

      _initContext.sensorsAvailable = true;
      _ensureArrowInitialized(
        initialHeadingDeg:
            _globalSensorManager?.adjustedHeading ??
            _globalSensorManager?.heading ??
            0.0,
      );
      debugPrint('GlobalSensorManager initialized successfully');
    } catch (e) {
      _initContext.addError('Global sensor manager initialization failed: $e');
      // Continue without sensors - not critical
    }
  }

  Future<void> _initializeGridConverter() async {
    try {
      _gridConverter = MapGridConverter(
        startBounds: startBounds,
        endBounds: endBounds,
        fixedRows: numRows,
      );
      debugPrint('Grid converter initialized successfully');
      _gridConverterReady = true;
    } catch (e) {
      _initContext.addError('Grid converter initialization failed: $e');
      debugPrint('WARNING: Grid converter initialization failed: $e');
      _gridConverterReady = false;
    }
  }

  Future<void> _loadMapImageAspectRatio() async {
    try {
      final image = await loadUiImage(kMapAssetPath);
      if (image.height != 0) {
        _mapAspectRatio = image.width / image.height;
        _mapWidthMeters = image.width / kPixelsPerMeter;
        _mapHeightMeters = image.height / kPixelsPerMeter;
        debugPrint(
          'Map image aspect ratio loaded: $_mapAspectRatio (${image.width}x${image.height}), sizeMeters=${_mapWidthMeters.toStringAsFixed(2)}x${_mapHeightMeters.toStringAsFixed(2)}',
        );
      }
    } catch (e) {
      _mapAspectRatio = 1.0;
      _mapWidthMeters = kNumRows * kCellSizeMeters;
      _mapHeightMeters = kNumRows * kCellSizeMeters;
      debugPrint('Could not load map image for aspect ratio, using 1:1: $e');
    }
  }

  Future<void> _initializeAnimations() async {
    try {
      _poiPulseController?.dispose();
      _poiPulseController = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      )..repeat(reverse: true);
      _poiPulseAnimation = Tween<double>(begin: 0.9, end: 1.15).animate(
        CurvedAnimation(parent: _poiPulseController!, curve: Curves.easeInOut),
      );

      // Initialize shared animation controller for POI icons
      // if (mounted) {
      //   OptimizedAnimatedPOIIcon.initSharedController(this);
      // }
      _initContext.animationsEnabled = true;
      debugPrint('Animations initialization skipped (not implemented)');
    } catch (e) {
      _initContext.addError('Animation initialization failed: $e');
      _initContext.animationsEnabled = false;
      debugPrint('Animations disabled due to initialization error: $e');
      // Continue without animations - not critical
    }
  }

  Future<void> _initializeBackgroundProcessing() async {
    try {
      await BackgroundProcessor.instance.initialize();

      debugPrint('Background processing initialized successfully');
    } catch (e) {
      _initContext.addError('Background processing failed: $e');
      debugPrint('WARNING: Background processing initialization failed: $e');
      // Continue without background processing - will affect path calculation
    }
  }

  // Validation methods for safe initialization
  bool _validateCoordinateBounds() {
    try {
      if (startBounds.latitude >= endBounds.latitude) {
        debugPrint('Invalid latitude bounds: start >= end');
        return false;
      }
      if (startBounds.longitude >= endBounds.longitude) {
        debugPrint('Invalid longitude bounds: start >= end');
        return false;
      }

      // Check if bounds are reasonable (not too small)
      final latSpan = (endBounds.latitude - startBounds.latitude).abs();
      final lngSpan = (endBounds.longitude - startBounds.longitude).abs();

      if (latSpan < 0.0001 || lngSpan < 0.0001) {
        debugPrint('Bounds too small: lat=$latSpan, lng=$lngSpan');
        return false;
      }

      if (latSpan > 1.0 || lngSpan > 1.0) {
        debugPrint('Bounds too large: lat=$latSpan, lng=$lngSpan');
        return false;
      }

      return true;
    } catch (e) {
      debugPrint('Coordinate bounds validation failed: $e');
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

  void _ensureArrowInitialized({double? initialHeadingDeg}) {
    try {
      if (!_gridConverterReady) return;
      final fallbackCenter = LatLng(
        (startBounds.latitude + endBounds.latitude) / 2,
        (startBounds.longitude + endBounds.longitude) / 2,
      );
      _arrowStartPosition ??= startPoint ?? fallbackCenter;

      // Only create a base arrow state if we don't have one yet to avoid jumps
      _currentArrowState ??= ArrowState.fromPosition(
        PositionState.zero().copyWith(accuracy: 1.0),
        _arrowStartPosition!,
        customRotation: initialHeadingDeg ?? 0,
        scale: 1.0,
        speed: 0.0,
      );

      // Preserve user position if already tracking; only set if null
      _currentPosition ??= _arrowStartPosition;

      // Keep heading updated without moving the position
      if (initialHeadingDeg != null) {
        _deviceAngle = initialHeadingDeg * pi / 180;
      }
    } catch (e) {
      debugPrint('Error initializing arrow: $e');
    }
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

  // ignore: unused_element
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
        initialValue: iconKey,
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

  void _onFingerprintMatchUpdated(FingerprintMatcherResult? result) {
    try {
      if (!mounted) return;

      LatLng? matchedLatLng;
      double? matchedDistance;

      if (result != null) {
        // Usar siempre el mejor (menor distancia kNN)
        final best = result.best;
        final posMeters = best.position;
        final clampedMeters = _clampMetersToMap(posMeters);
        matchedLatLng = _fingerprintToLatLng(clampedMeters);
        matchedDistance = result.distance;

        // Validar que también es la huella más cercana al IMU en metros y <=4m
        if (_currentPosition != null) {
          final distanceCalc = Distance();
          double? nearestMeters;
          FingerprintSample? nearestSample;
          for (final sample in _fingerprintRepository.samples) {
            final sampleLatLng = _fingerprintToLatLng(sample.position);
            final d = distanceCalc.as(
              LengthUnit.Meter,
              _currentPosition!,
              sampleLatLng,
            );
            if (nearestMeters == null || d < nearestMeters) {
              nearestMeters = d;
              nearestSample = sample;
            }
          }
          if (nearestSample == null ||
              !identical(nearestSample, best) ||
              (nearestMeters != null && nearestMeters > _maxFingerprintSnapDistanceMeters)) {
            return; // no reposicionar si no es la más cercana o está >4m
          }
        }
      }

      setState(() {
        _knnLatLng = matchedLatLng;
        _knnDistance = matchedDistance;
      });

      // Reposiciona siempre que haya coincidencia, sin umbral kNN para el snap
      if (matchedLatLng != null) {
        _snapSensorsToFingerprint(matchedLatLng, matchedDistance ?? 0.0);
      }
    } catch (e) {
      debugPrint('Error handling fingerprint match: $e');
    }
  }

  void _snapSensorsToFingerprint(LatLng latlng, double distance) {
    if (!mounted) return;

    final now = DateTime.now();
    final fusedLatLng = _fuseWithCurrentPosition(latlng);

    if (_lastFingerprintSnapAt != null &&
        now.difference(_lastFingerprintSnapAt!) < _fingerprintSnapCooldown) {
      return;
    }

    // Distancia a IMU ya validada antes del snap

    _globalSensorManager?.resetData();
    final headingDeg =
        _globalSensorManager?.adjustedHeading ?? _globalSensorManager?.heading ?? 0.0;

    setState(() {
      _arrowStartPosition = fusedLatLng;
      _currentPosition = fusedLatLng;
      _currentArrowState = ArrowState.fromPosition(
        PositionState.zero().copyWith(accuracy: 1.0),
        fusedLatLng,
        customRotation: headingDeg,
        scale: _currentArrowState?.scale ?? 1.0,
        speed: 0.0,
      );
      _walkTrail.clear();
      _rawTrail.clear();
      visitedCells.clear();
    });

    _lastFingerprintSnapAt = now;
    _showUserMessage(
      'Posición fusionada con huella (kNN ${distance.toStringAsFixed(1)})',
      Colors.teal,
    );
  }

  LatLng _fuseWithCurrentPosition(LatLng fingerprintLatLng) {
    if (_currentPosition == null) return fingerprintLatLng;

    final w = _fingerprintFusionWeight.clamp(0.0, 1.0);
    final inertial = _currentPosition!;
    final fused = LatLng(
      inertial.latitude * (1 - w) + fingerprintLatLng.latitude * w,
      inertial.longitude * (1 - w) + fingerprintLatLng.longitude * w,
    );

    // Clamp to map bounds to avoid jumps outside the floorplan
    final clampedLat = fused.latitude.clamp(startBounds.latitude, endBounds.latitude);
    final clampedLng = fused.longitude.clamp(startBounds.longitude, endBounds.longitude);
    return LatLng(clampedLat, clampedLng);
  }

  Future<void> _startRouteFromKnn() async {
    if (_navigationMode) return;

    setState(() {
      _isSelectingKnnOrigin = true;
    });

    try {
      // Ensure we start scanning/monitoring using internal methods
      await _startQuickMonitoring();

      // Keep scanning until we get a kNN distance below threshold.
      while (mounted && !_navigationMode) {
        if (_knnDistance != null &&
            _knnDistance! < _kKnnOriginThreshold &&
            _knnLatLng != null) {
          await _stopQuickMonitoring();

          setState(() {
            startPoint = _knnLatLng;
            selectingStart = false;
            _currentPosition = _knnLatLng;
            path = [];
            _primaryRoute = [];
            _recalculatedRoute = [];
            _isRecalculationPending = false;
            _lastDistanceToGoalMeters = null;
          });

          if (goalPoint != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              calculatePath();
            });
            _showUserMessage(
              'Origen fijado desde huella cercana (kNN < ${_kKnnOriginThreshold.toStringAsFixed(0)})',
              Colors.green,
            );
          } else {
            _showUserMessage(
              'Origen fijado. Selecciona el destino en el mapa.',
              Colors.orange,
            );
          }
          return;
        }

        await Future.delayed(const Duration(milliseconds: 700));
        await _performWifiScan();
      }
    } catch (e) {
      debugPrint('No se pudo iniciar escaneo rapido: $e');
      _showUserMessage('No se pudo escanear huella cercana.', Colors.red);
    } finally {
      await _stopQuickMonitoring();
      if (mounted) {
        setState(() {
          _isSelectingKnnOrigin = false;
        });
      }
    }
  }

  // Project Cesar - Global Sensor Manager
  @override
  void dispose() {
    try {
      // Remove listener from global sensor manager
      _globalSensorManager?.removeListener(_onGlobalSensorUpdate);
      _fingerprintRepository.removeListener(_onFingerprintRepoChanged);
      _arrowUpdateTimer?.cancel();
      _quickTimer?.cancel();
      _poiPulseController?.dispose();

      BackgroundProcessor.instance.dispose();

      // Cleanup orientation cone cache
      // ConePathCache.clearCache();

      // Dispose shared animation controller
      // OptimizedAnimatedPOIIcon.disposeSharedController();
    } catch (e) {
      debugPrint('Error in dispose: $e');
    }
    super.dispose();
  }

  // Global sensor data update handler
  void _onGlobalSensorUpdate() {
    _updateStepCountAndDistance();
    if (mounted) {
      setState(() {});
    }
  }

  // Update step count and distance from global sensor manager
  void _updateStepCountAndDistance() {
    if (_globalSensorManager == null) return;

    final sensorState = _globalSensorManager!.sensorState;
    _stepCount = sensorState.stepCount;
    _distanceMeters = sensorState.totalDistance;
  }




  bool _trimRouteIfAdvancing(LatLng userPosition) {
    if (goalPoint == null || path.length < 2) {
      _lastDistanceToGoalMeters = null;
      return false;
    }

    try {
      final distanceCalc = Distance();
      final distanceToGoal = distanceCalc.as(
        LengthUnit.Meter,
        userPosition,
        goalPoint!,
      );

      final bool movingTowardGoal =
          _lastDistanceToGoalMeters == null ||
          distanceToGoal <=
              _lastDistanceToGoalMeters! + _routeDirectionToleranceMeters;

      _lastDistanceToGoalMeters = distanceToGoal;

      if (!movingTowardGoal) {
        return false;
      }

      int closestIndex = 0;
      double closestDistance = double.infinity;

      for (int i = 0; i < path.length; i++) {
        final double d = distanceCalc.as(
          LengthUnit.Meter,
          userPosition,
          path[i],
        );

        if (d < closestDistance) {
          closestDistance = d;
          closestIndex = i;
        }
      }

      if (closestIndex == 0 || closestDistance > _routeSnapDistanceMeters) {
        return false;
      }

      final int newStartIndex = max(closestIndex - 1, 1);

      if (newStartIndex >= path.length) {
        return false;
      }

      path = path.sublist(newStartIndex);
      return true;
    } catch (e) {
      debugPrint('Error trimming route: $e');
      return false;
    }
  }

  // Update arrow position based on global sensor data
  void _updateArrowPosition() {
    if (!mounted || _globalSensorManager == null || !_gridConverterReady) {
      return;
    }

    try {
      final manager = _globalSensorManager!;
      if (!manager.isRunning) return;

      final positionState = manager.positionState;
      if (!positionState.isValid) return;
      final rawPosition = manager.rawPositionState ?? positionState;

      // Base position where the trail should start on the map
      final startPosition =
          _arrowStartPosition ??
          startPoint ??
          LatLng(
            (startBounds.latitude + endBounds.latitude) / 2,
            (startBounds.longitude + endBounds.longitude) / 2,
          );

      final fromPosition = _currentPosition ?? startPosition;
      final axisClamp = _applyAxisClamp(fromPosition, rawPosition);
      final adjustedState = axisClamp.adjustedState;

      if (axisClamp.hasClamp && _globalSensorManager != null) {
        _globalSensorManager!.applyAxisClampCorrection(
          rawPosition: rawPosition,
          adjustedPosition: adjustedState,
          blockedRow: axisClamp.blockedRow,
          blockedCol: axisClamp.blockedCol,
        );
      }

      final adjustedHeadingDeg =
          _globalSensorManager?.adjustedHeading ?? adjustedState.angle;
      var arrowState = ArrowState.fromPosition(
        adjustedState,
        axisClamp.position,
        customRotation: adjustedHeadingDeg,
        scale: ArrowAnimationHelper.calculateScaleFromSpeed(0.0),
        speed: 0.0,
      );

      // Only append to the trail if we actually moved a noticeable distance
      bool shouldAddTrailPoint = true;
      if (_walkTrail.isNotEmpty) {
        final distanceCalc = Distance();
        final deltaMeters = distanceCalc.as(
          LengthUnit.Meter,
          _walkTrail.last,
          arrowState.position,
        );
        shouldAddTrailPoint = deltaMeters >= _trailDistanceThresholdMeters;
      }

      Point<int>? visitedCell;
      try {
        visitedCell = latLngToGrid(arrowState.position);
      } catch (e) {
        debugPrint('Could not convert arrow position to grid: $e');
      }

      // Track raw IMU position (sin fusion) for visualization
      try {
        final rawState = _globalSensorManager?.rawPositionState;
        if (rawState != null && _gridConverterReady) {
          // Convert IMU cruda usando siempre el origen del mapa para resaltar diferencias
          final rawLatLng = _gridConverter.positionToLatLng(
            rawState,
            startBounds,
          );
          bool addRaw = true;
          if (_rawTrail.isNotEmpty) {
            final deltaRaw = Distance().as(
              LengthUnit.Meter,
              _rawTrail.last,
              rawLatLng,
            );
            addRaw = deltaRaw >= _trailDistanceThresholdMeters;
          }
          if (addRaw) {
            _rawTrail.add(rawLatLng);
            if (_rawTrail.length > 1200) {
              _rawTrail.removeAt(0);
            }
          }
        }
      } catch (e) {
        debugPrint('Could not append raw trail: $e');
      }

      // Trim the already-walked part of the route when moving toward the goal
      final routeTrimmed = _trimRouteIfAdvancing(arrowState.position);
      if (routeTrimmed) {
        debugPrint(
          'Route trimmed while advancing; remaining points: ${path.length}',
        );
      }

      // Trigger auto WiFi fingerprint scan when approaching known samples (only in navigation mode)
      if (_navigationMode) {
        unawaited(_maybeAutoScanNearFingerprints(arrowState.position));
      }

      setState(() {
        _currentArrowState = arrowState;
        _currentPosition = arrowState.position;
        _deviceAngle = adjustedHeadingDeg * pi / 180;
        if (shouldAddTrailPoint) {
          _walkTrail.add(arrowState.position);
          if (_walkTrail.length > 1200) {
            _walkTrail.removeAt(0);
          }
        }
        if (visitedCell != null) {
          visitedCells.add(visitedCell);
        }
      });

      // Verificar si el usuario se ha desviado de la ruta y recalcular si es necesario
      if (_navigationMode && goalPoint != null) {
        if (_checkArrival(arrowState.position)) {
          return;
        }
        _maybeRecalculateOffRoute(arrowState.position);
      }
    } catch (e) {
      debugPrint('Error updating arrow position: $e');
    }
  }

  // Verificar si el usuario se ha desviado de la ruta y recalcular automáticamente
  bool _checkArrival(LatLng position) {
    if (goalPoint == null) return false;

    final distance = Distance().as(LengthUnit.Meter, position, goalPoint!);
    if (distance <= _arrivalThresholdMeters) {
      setState(() {
        path = [];
        _primaryRoute = [];
        _recalculatedRoute = [];
        goalPoint = null;
        selectingStart = true;
        _lastDistanceToGoalMeters = null;
      });
      _showUserMessage('Has llegado a tu destino', Colors.green);
      return true;
    }
    return false;
  }

  void _maybeRecalculateOffRoute(LatLng userPosition) {
    if (goalPoint == null) return;

    // Si la ruta es muy corta, reconstruirla primero
    if (path.length < 2) {
      if (!_isCalculatingRoute) {
        startPoint = userPosition;
        selectingStart = false;
        unawaited(calculatePath());
      }
      return;
    }

    if (_isCalculatingRoute) return;

    final now = DateTime.now();
    if (_lastOffRouteRecalcAt != null &&
        now.difference(_lastOffRouteRecalcAt!) < _offRouteRecalcCooldown) {
      return;
    }

    // Calcular la distancia más cercana del usuario a la ruta
    final distanceCalc = Distance();
    double? minDist;

    for (int i = 0; i < path.length; i++) {
      final double d = distanceCalc.as(
        LengthUnit.Meter,
        userPosition,
        path[i],
      );

      if (minDist == null || d < minDist) {
        minDist = d;
      }
    }

    // Si el usuario se alejó más de 2 metros de la ruta azul, recalcular
    if (minDist != null && minDist > _offRouteThresholdMeters) {
      _lastOffRouteRecalcAt = now;
      debugPrint(
        '🔄 Usuario desviado ${minDist.toStringAsFixed(2)}m de la ruta - Recalculando desde posición actual',
      );
      _recalculateRouteFromUser(userPosition, distance: minDist);
    }
  }

  // Recalcular la ruta desde la posición actual del usuario
  void _recalculateRouteFromUser(LatLng userPosition, {required double distance}) {
    debugPrint('🔄 INICIANDO RECALCULACIÓN DE RUTA');
    debugPrint('   Posición usuario: ${userPosition.latitude}, ${userPosition.longitude}');
    debugPrint('   Distancia de desvío: ${distance.toStringAsFixed(2)}m');

    final snapped = _nearestWalkableLatLng(userPosition);
    final newStart = snapped ?? userPosition;

    debugPrint('   Nueva posición inicio: ${newStart.latitude}, ${newStart.longitude}');

    if (snapped == null) {
      _showUserMessage(
        'No hay celda libre cercana; se usará posición actual.',
        Colors.orange,
      );
    }

    setState(() {
      _isRecalculationPending = true;
      final previousRoute =
          path.isNotEmpty ? List<LatLng>.from(path) : <LatLng>[];
      if (_primaryRoute.isEmpty && previousRoute.isNotEmpty) {
        _primaryRoute = previousRoute;
      }
      _recalculatedRoute = [];
      // Actualizar SOLO el punto de inicio sin modificar la posición actual del usuario
      startPoint = newStart;
      selectingStart = false;

      // NO modificar _currentPosition, _arrowStartPosition, ni _currentArrowState
      // El usuario debe continuar desde donde está, solo se actualiza el punto de inicio de la ruta

      // Limpiar la ruta para forzar recalculación
      path = [];
    });

    // Recalcular inmediatamente la nueva ruta
    unawaited(calculatePath());
    _showUserMessage(
      'Recalculando ruta: desviado ${distance.toStringAsFixed(1)}m',
      Colors.orange,
    );

    debugPrint('✅ RECALCULACIÓN COMPLETADA');
    debugPrint('   Nuevo startPoint: ${newStart.latitude}, ${newStart.longitude}');
    debugPrint('   Posición actual del usuario (NO modificada): ${_currentPosition?.latitude}, ${_currentPosition?.longitude}');
    debugPrint('   goalPoint (rojo): ${goalPoint?.latitude}, ${goalPoint?.longitude}');
  }

  @override
  Widget build(BuildContext context) {
    return _buildMapScaffold(context);
  }

  /// Permite avanzar por el eje no bloqueado y corrige las coordenadas del sensor
  /// restando el avance en el eje que chocó o salió de rango.
  _AxisClampResult _applyAxisClamp(LatLng from, PositionState desiredState) {
    if (!_gridConverterReady || grid.isEmpty) {
      final fallbackStart = _arrowStartPosition ?? from;
      final desiredPos = _gridConverter.positionToLatLng(
        desiredState,
        fallbackStart,
      );
      return _AxisClampResult(
        position: desiredPos,
        adjustedState: desiredState,
      );
    }

    final clampStart = _arrowStartPosition ?? from;
    final desiredPos = _gridConverter.positionToLatLng(
      desiredState,
      clampStart,
    );
    final fromCell = latLngToGrid(from);
    final desiredCell = latLngToGrid(desiredPos);

    bool isWalk(Point<int> c) =>
        _isCellWithinGrid(c) && grid[c.x][c.y].walkable;

    // Avance independiente por ejes; si un eje se bloquea, se mantiene la última celda walkable en ese eje
    int reachableRow = fromCell.x;
    int reachableCol = fromCell.y;
    bool blockedRow = false;
    bool blockedCol = false;

    int sign(int v) => v == 0 ? 0 : (v > 0 ? 1 : -1);

    final dRow = desiredCell.x - fromCell.x;
    final stepRow = sign(dRow);
    for (int i = 0; i < dRow.abs(); i++) {
      final candidate = Point<int>(reachableRow + stepRow, fromCell.y);
      if (isWalk(candidate)) {
        reachableRow += stepRow;
      } else {
        blockedRow = true;
        break;
      }
    }

    final dCol = desiredCell.y - fromCell.y;
    final stepCol = sign(dCol);
    for (int i = 0; i < dCol.abs(); i++) {
      final candidate = Point<int>(fromCell.x, reachableCol + stepCol);
      if (isWalk(candidate)) {
        reachableCol += stepCol;
      } else {
        blockedCol = true;
        break;
      }
    }

    var finalCell = Point<int>(reachableRow, reachableCol);
    if (!isWalk(finalCell)) {
      final nearest = _findNearestWalkableCell(finalCell, maxRadius: 4);
      finalCell = nearest ?? fromCell;
      blockedRow = blockedRow || finalCell.x != desiredCell.x;
      blockedCol = blockedCol || finalCell.y != desiredCell.y;
    }

    double allowedX = desiredState.x;
    double allowedY = desiredState.y;

    if (blockedCol) {
      allowedX = finalCell.y * kCellSizeMeters;
    }
    if (blockedRow) {
      allowedY = finalCell.x * kCellSizeMeters;
    }

    final adjustedState = desiredState.copyWith(x: allowedX, y: allowedY);
    final deltaX = adjustedState.x - desiredState.x;
    final deltaY = adjustedState.y - desiredState.y;
    final clampedLatLng = gridToLatLng(
      Node(row: finalCell.x, col: finalCell.y),
    );
    return _AxisClampResult(
      position: clampedLatLng,
      adjustedState: adjustedState,
      deltaX: deltaX,
      deltaY: deltaY,
      blockedRow: blockedRow,
      blockedCol: blockedCol,
    );
  }

  /// Helper method for consistent user messaging
  void _showUserMessage(String message, Color color) {
    if (mounted) {
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (messenger != null) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(message),
            backgroundColor: color,
            duration: const Duration(seconds: 2),
          ),
        );
      } else {
        debugPrint('SnackBar skipped (no Scaffold): $message');
      }
    }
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

  void _onFingerprintSelected(
    FingerprintSample? sample, {
    bool center = false,
  }) {
    setState(() {
      _selectedFingerprintSample = sample;
    });
    if (center && sample != null) {
      final target = _fingerprintToLatLng(sample.position);
      _mapController.move(target, _mapController.camera.zoom);
    }
  }

  void _onFingerprintRepoChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  /// Get visible obstacles using simple bounds checking
  // ignore: unused_element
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

  LatLng _fingerprintToLatLng(LatLng positionMeters) {
    try {
      // Usar siempre la misma conversiA3n que el IMU (gridConverter) para evitar
      // desplazamientos exagerados al sobreescribir con fingerprint.
      if (_gridConverterReady) {
        final posState = PositionState(
          x: positionMeters.longitude,
          y: positionMeters.latitude,
          angle: 0,
          accuracy: 1,
          timestamp: DateTime.now(),
        );
        return _gridConverter.positionToLatLng(posState, startBounds);
      }
    } catch (e) {
      debugPrint('Fingerprint to LatLng conversion failed, falling back: $e');
    }

    // Fallback proporcional (solo si el gridConverter no estA? disponible)
    final lat =
        startBounds.latitude +
        (positionMeters.latitude / _mapHeightMeters) *
            (endBounds.latitude - startBounds.latitude);
    final lng =
        startBounds.longitude +
        (positionMeters.longitude / _mapWidthMeters) *
            (endBounds.longitude - startBounds.longitude);
    return LatLng(lat, lng);
  }

  /// Limita las coordenadas en metros a los lA-mites del mapa para evitar saltos.
  LatLng _clampMetersToMap(LatLng meters) {
    final clampedX = meters.longitude.clamp(0.0, _mapWidthMeters);
    final clampedY = meters.latitude.clamp(0.0, _mapHeightMeters);
    return LatLng(clampedY, clampedX);
  }

  List<Marker> _buildFingerprintMarkers() {
    if (!_showFingerprintMarkers) return [];
    final samples = _fingerprintRepository.samples;
    if (samples.isEmpty) return [];
    final markers = <Marker>[];
    for (final sample in samples) {
      final point = _fingerprintToLatLng(sample.position);
      final isSelected = identical(sample, _selectedFingerprintSample);
      markers.add(
        Marker(
          point: point,
          width: 12,
          height: 12,
          child: GestureDetector(
            onTap: () => _onFingerprintSelected(sample, center: true),
            child: Container(
              decoration: BoxDecoration(
                color:
                    isSelected ? Colors.green : Colors.purple.withValues(alpha: 0.8),
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white,
                  width: isSelected ? 2 : 1,
                ),
              ),
            ),
          ),
        ),
      );
      if (isSelected) {
        markers.add(
          Marker(
            point: point,
            width: 22,
            height: 22,
            child: IgnorePointer(
              child: Icon(
                Icons.my_location,
                color: Colors.green.withValues(alpha: 0.8),
                size: 22,
              ),
            ),
          ),
        );
      }
    }
    return markers;
  }

  List<Marker> _buildUserObstacleZoneMarkers() {
    try {
      if (!_gridConverterReady || _userObstacles.isEmpty) return [];

      // Determine visible user obstacle cells (core only) and cluster them
      final visibleBounds = _getVisibleBounds();
      final visibleCores = _userObstacles.where((cell) {
        if (visibleBounds == null) return true;
        final latlng = gridToLatLng(Node(row: cell.x, col: cell.y));
        return _isPointVisible(latlng, visibleBounds);
      }).toList();

      if (visibleCores.isEmpty) return [];

      final visited = <Point<int>>{};
      final markers = <Marker>[];

      for (final cell in visibleCores) {
        if (visited.contains(cell)) continue;

        final queue = <Point<int>>[cell];
        final component = <Point<int>>[];
        visited.add(cell);

        while (queue.isNotEmpty) {
          final current = queue.removeLast();
          component.add(current);
          const dirs = [
            Point<int>(1, 0),
            Point<int>(-1, 0),
            Point<int>(0, 1),
            Point<int>(0, -1),
          ];
          for (final d in dirs) {
            final neigh = Point<int>(current.x + d.x, current.y + d.y);
            if (!visited.contains(neigh) &&
                _userObstacles.contains(neigh) &&
                (visibleBounds == null
                    ? true
                    : _isPointVisible(
                        gridToLatLng(Node(row: neigh.x, col: neigh.y)),
                        visibleBounds,
                      ))) {
              visited.add(neigh);
              queue.add(neigh);
            }
          }
        }

        if (component.isEmpty) continue;

        // Compute centroid in LatLng
        double sumLat = 0;
        double sumLng = 0;
        for (final c in component) {
          final latlng = gridToLatLng(Node(row: c.x, col: c.y));
          sumLat += latlng.latitude;
          sumLng += latlng.longitude;
        }
        final center = LatLng(
          sumLat / component.length,
          sumLng / component.length,
        );

        markers.add(
          Marker(
            point: center,
            width: 90,
            height: 54,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.brown.shade600.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 4,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: const Text(
                    'Obstáculo',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Icon(Icons.block, color: Colors.brown.shade700, size: 20),
              ],
            ),
          ),
        );
      }

      return markers;
    } catch (e) {
      debugPrint('Error building obstacle zone markers: $e');
      return [];
    }
  }

  // Helper methods for safe UI building
  bool _shouldShowMapImage() {
    try {
      // Check if the map overlay should be shown
      // Ensure grid is initialized before showing overlay
      return _initContext.gridInitialized;
    } catch (e) {
      debugPrint('Error checking map image availability: $e');
      return false;
    }
  }

  List<Marker> _buildSafeMarkers() {
    try {
      List<Marker> markers = [];

      if (startPoint != null) {
        markers.add(
          Marker(
            point: startPoint!,
            width: 40,
            height: 40,
            child: const Icon(Icons.location_on, color: Colors.indigo, size: 50),
          ),
        );
      }

      if (goalPoint != null) {
        markers.add(
          Marker(
            point: goalPoint!,
            width: 40,
            height: 40,
            child: const Icon(Icons.flag, color: Colors.red, size: 50),
          ),
        );
      }

      // User-added obstacle zones (single marker per cluster)
      markers.addAll(_buildUserObstacleZoneMarkers());

      // User position pointers are handled by the arrow layer; avoid duplicates here

      // Add arrow path trail markers (if enabled) - DISABLED
      /*
      if (_arrowPath.isNotEmpty && _globalSensorManager?.isRunning == true) {
        for (int i = 0; i < _arrowPath.length - 1; i++) {
          final arrowState = _arrowPath[i];
          if (arrowState.isVisible) {
            markers.add(Marker(
              point: arrowState.position,
              width: 20,
              height: 20,
              child: RepaintBoundary(
                child: Opacity(
                  opacity: 0.4, // Trail markers are more transparent
                  child: Transform.rotate(
                    angle: arrowState.normalizedRotation * pi / 180,
                    child: Icon(
                      Icons.navigation,
                      color: Colors.blueGrey,
                      size: 16,
                    ),
                  ),
                ),
              ),
            ));
          }
        }
      }
      */

      // Add current arrow marker (main position indicator) - DISABLED
      /*
      if (_currentArrowState != null && _currentArrowState!.isVisible) {
        markers.add(Marker(
          point: _currentArrowState!.position,
          width: _currentArrowState!.size,
          height: _currentArrowState!.size,
          child: RepaintBoundary(
            child: AnimatedOpacity(
              opacity: _currentArrowState!.opacity,
              duration: const Duration(milliseconds: 300),
              child: AnimatedScale(
                scale: _currentArrowState!.scale,
                duration: const Duration(milliseconds: 200),
                child: Transform.rotate(
                  angle: _currentArrowState!.normalizedRotation * pi / 180,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.blue.withValues(alpha: 0.2),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.navigation,
                      color: Colors.blue,
                      size: _currentArrowState!.size * 0.8,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ));
      }
      */

      // Heading pointer intentionally disabled

      return markers;
    } catch (e) {
      debugPrint('Error building markers: $e');
      return [];
    }
  }

  void _showPOIDialog(POI poi) {
    try {
      showDialog(
        context: context,
        builder:
            (_) => AlertDialog(
              title: Text(poi.name),
              content: Text(poi.description),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cerrar'),
                ),
              ],
            ),
      );
    } catch (e) {
      debugPrint('Error showing POI dialog: $e');
    }
  }

  void _retryInitialization() {
    try {
      _initContext.retryCount++;
      _initializeMapComponents();
    } catch (e) {
      debugPrint('Error retrying initialization: $e');
    }
  }

  /// Calculate distance between two grid points
  double _calculateGridDistance(Point<int> point1, Point<int> point2) {
    try {
      // Calculate Euclidean distance between grid points
      final dx = (point2.x - point1.x).abs();
      final dy = (point2.y - point1.y).abs();
      return sqrt(dx * dx + dy * dy);
    } catch (e) {
      debugPrint('Error calculating grid distance: $e');
      return 0.0;
    }
  }
}

class _AxisClampResult {
  final LatLng position;
  final PositionState adjustedState;
  final double deltaX;
  final double deltaY;
  final bool blockedRow;
  final bool blockedCol;

  const _AxisClampResult({
    required this.position,
    required this.adjustedState,
    this.deltaX = 0.0,
    this.deltaY = 0.0,
    this.blockedRow = false,
    this.blockedCol = false,
  });

  bool get hasClamp =>
      blockedRow || blockedCol || deltaX != 0.0 || deltaY != 0.0;
}
