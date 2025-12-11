//Version 11/11 TG-CS
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import '../models/node.dart';
import 'dart:collection';
import 'dart:async';
import 'dart:math';

// For transparency of image
import 'dart:ui' as ui;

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

// Navigation import
import 'home_screen.dart';
import '../fingerprint/fingerprint_training_screen.dart';
import '../fingerprint/fingerprint_repository.dart';
import '../fingerprint/fingerprint_sample.dart';
import '../fingerprint/fingerprint_matcher.dart';

// WiFi scanning
import 'package:wifi_scan/wifi_scan.dart';

const String kMapAssetPath = 'assets/planta1.png';
const double kPixelsPerMeter = 39.51; // Imagen calibrada a 39.51 px por metro
const double kMapNorthDegrees = 0; // Norte del plano (grados)

Future<ui.Image> loadUiImage(String assetPath) async {
  final data = await rootBundle.load(assetPath);
  final bytes = data.buffer.asUint8List();
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  return frame.image;
}

// Map initialization context for tracking state and errors
class MapInitializationContext {
  bool gridInitialized = false;
  bool sensorsAvailable = false;
  bool animationsEnabled = false;
  bool poisLoaded = false;
  bool mapCreated = false;
  bool obstaclesLoaded = false;
  List<String> errors = [];
  DateTime? lastAttempt;
  int retryCount = 0;

  void addError(String error) {
    errors.add('${DateTime.now()}: $error');
    debugPrint('Map Init Error: $error');
  }

  void reset() {
    gridInitialized = false;
    sensorsAvailable = false;
    animationsEnabled = false;
    poisLoaded = false;
    mapCreated = false;
    obstaclesLoaded = false;
    errors.clear();
    lastAttempt = DateTime.now();
  }

  bool get hasMinimalRequirements => gridInitialized;
  bool get hasFullFunctionality =>
      gridInitialized && sensorsAvailable && animationsEnabled && poisLoaded;

  String get statusSummary {
    final components = <String>[];
    if (gridInitialized) components.add('Grid');
    if (sensorsAvailable) components.add('Sensors');
    if (animationsEnabled) components.add('Animations');
    if (poisLoaded) components.add('POIs');
    if (obstaclesLoaded) components.add('Obstacles');

    return components.isEmpty
        ? 'No components initialized'
        : 'Initialized: ${components.join(", ")}';
  }
}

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
  // IMU-only sampling (guardar cada punto reportado)
  final List<LatLng> _imuMeterSamples = [];
  final List<int> _imuSampleTimestamps = [];
  // Ruta real ingresada por el usuario (muestreada cada _realRouteSamplingMeters)
  List<LatLng> _realMeterRoute = [];
  static const double _realRouteSamplingMeters = 1.0;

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

  Set<Point<int>> obstacles = {};
  Set<Point<int>> _inflatedObstacles = {};
  final ObstaclesRepository _obstaclesRepo = ObstaclesRepository();

  final MapController _mapController = MapController();
  // Here the calculated route will be stored
  List<LatLng> path = [];
  static const double _routeSnapDistanceMeters = 1.2;
  static const double _routeDirectionToleranceMeters = 0.4;
  static const double _arrivalThresholdMeters = 1.0;
  double? _lastDistanceToGoalMeters;

  // Recalculaciï¿½n automï¿½tica de ruta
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
  static const double _kKnnOriginThreshold = double.infinity; // sin umbral efectivo
  bool _isCalculatingRoute = false;
  bool _isAddingPOIMode = false;
  bool _isSelectingKnnOrigin = false;

  // Fingerprint and WiFi scanning
  final FingerprintRepository _fingerprintRepository = FingerprintRepository();
  final FingerprintMatcher _matcher = FingerprintMatcher();
  FingerprintSample? _selectedFingerprintSample;
  FingerprintMatcherResult? _matcherResult;
  LatLng? _estimatedPosition;
  Map<String, int> _currentReading = const <String, int>{};
  List<WiFiAccessPoint> _lastScan = const <WiFiAccessPoint>[];
  bool _isScanning = false;
  bool _isQuickMonitoring = false;
  Timer? _quickTimer;
  static const Duration _fingerprintSnapCooldown = Duration(seconds: 10);
  static const double _fingerprintFusionWeight = 0.65; // 65% huella, 35% inercial
  DateTime? _lastFingerprintSnapAt;
  bool _isAutoWifiScanning = false;
  static const double _autoScanStartMeters = 1.0;
  static const double _autoScanStopMeters = 1.3;
  bool _showWalkTrail = true;
  bool _showFingerprintMarkers = true;
  bool _hasArrived = false;

  // Dataset management
  List<_DatasetInfo> _datasets = const <_DatasetInfo>[];
  String _selectedDatasetKey = 'memory';
  static const String _memoryKey = 'memory';
  List<FingerprintSample> _activeSamples = const <FingerprintSample>[];

  // Arrow positioning and animation
  ArrowState? _currentArrowState;
  late MapGridConverter _gridConverter;
  bool _gridConverterReady = false;
  LatLng? _arrowStartPosition;
  List<ArrowState> _arrowPath = [];
  Timer? _arrowUpdateTimer;

  // For text boxes
  int _stepCount = 0;
  int _stepCountOffset = 0;
  double _distanceMeters = 0.0;
  double _distanceOffsetMeters = 0.0;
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
  static const Map<String, IconData> _poiIconOptions = {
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

  void _onFingerprintRepoChanged() {
    if (!mounted) return;
    setState(() {
      _activeSamples = List<FingerprintSample>.from(_fingerprintRepository.samples);
    });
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

  /// Apply the current obstacle set over the grid to make cells non-walkable.
  void _applyObstaclesToGrid(Set<Point<int>> source) {
    if (source.isEmpty || grid.isEmpty) return;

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

  // Fallback obstacle loader to keep app stable if repo is missing.
  Future<void> loadObstacles() async {
    try {
      final loaded = await _obstaclesRepo.loadFromAssetOnly();
      final inflated = _inflateObstacles(loaded, radius: 2);
      obstacles = loaded;
      _inflatedObstacles = inflated;
      _applyObstaclesToGrid(inflated.isNotEmpty ? inflated : obstacles);
      _initContext.obstaclesLoaded = true;
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Error loading obstacles: $e');
    }
  }

  Set<Point<int>> _inflateObstacles(Set<Point<int>> base, {int radius = 1}) {
    if (radius <= 0) return base;
    final expanded = <Point<int>>{...base};
    for (final obs in base) {
      for (int dx = -radius; dx <= radius; dx++) {
        for (int dy = -radius; dy <= radius; dy++) {
          expanded.add(Point<int>(obs.x + dx, obs.y + dy));
        }
      }
    }
    return expanded;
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

  // Placeholder POI loader to keep flow intact even if asset loading is missing.
  Future<void> loadPOIsFromJson() async {
    try {
      _initContext.poisLoaded = true;
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('POIs loading failed: $e');
    }
  }

  Future<void> _saveUserPOIs() async {
    // Persistence is optional; keep placeholder to avoid runtime errors.
    debugPrint('Save user POIs (placeholder): ${_userPOIs.length} items');
  }

  IconData _iconForPOI(POI poi) {
    return _poiIconOptions[poi.iconKey] ?? Icons.place;
  }

  void _ensureArrowInitialized({double? initialHeadingDeg}) {
    try {
      if (!_gridConverterReady) return;
      final fallbackCenter = LatLng(
        (startBounds.latitude + endBounds.latitude) / 2,
        (startBounds.longitude + endBounds.longitude) / 2,
      );
      _arrowStartPosition ??= startPoint ?? fallbackCenter;
      final baseState = ArrowState.fromPosition(
        PositionState.zero().copyWith(accuracy: 1.0),
        _arrowStartPosition!,
        customRotation: initialHeadingDeg ?? 0,
        scale: 1.0,
        speed: 0.0,
      );
      _currentArrowState = baseState;
      _currentPosition = _arrowStartPosition;
      _deviceAngle = (initialHeadingDeg ?? 0) * pi / 180;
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
                    value: iconKey,
                    decoration: const InputDecoration(labelText: 'Icono'),
                    items:
                        _poiIconOptions.entries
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
        final posMeters = result.best.position;
        final clampedMeters = _clampMetersToMap(posMeters);
        matchedLatLng = _fingerprintToLatLng(clampedMeters);
        matchedDistance = result.distance;
      }

      setState(() {
        _knnLatLng = matchedLatLng;
        _knnDistance = matchedDistance;
      });

      if (matchedLatLng != null && matchedDistance != null) {
        _snapSensorsToFingerprint(matchedLatLng, matchedDistance);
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

    // Evitar saltos mayores a 3 m entre la posici?n IMU y la huella
    if (_currentPosition != null) {
      final delta = Distance().as(LengthUnit.Meter, _currentPosition!, fusedLatLng);
      if (delta > 3.0) {
        debugPrint('Snap cancelado: delta ${delta.toStringAsFixed(2)} m > 3 m');
        return;
      }
    }

    final alreadySnapped = _currentPosition != null &&
        Distance().as(LengthUnit.Meter, _currentPosition!, fusedLatLng) < 0.05;
    if (alreadySnapped) {
      _lastFingerprintSnapAt = now;
      return;
    }

    // Conservar los contadores de pasos/distancia antes de resetear sensores
    final sensorState = _globalSensorManager?.sensorState;
    if (sensorState != null) {
      _stepCountOffset += sensorState.stepCount;
      _distanceOffsetMeters += sensorState.totalDistance;
    }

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
      'Posici?n fusionada con huella (kNN ${distance.toStringAsFixed(1)})',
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

  bool _isKnnStartReady() { return _knnLatLng != null; }

  Future<void> _startRouteFromKnn() async {
    if (_navigationMode) return;

    setState(() {
      _isSelectingKnnOrigin = true;
    });

    try {
      // Ensure we start scanning/monitoring using internal methods
      await _startQuickMonitoring();

      // Keep scanning until we get a kNN fix (sin importar distancia)
      while (mounted && !_navigationMode) {
        if (_knnLatLng != null) {
          await _stopQuickMonitoring();

          setState(() {
            startPoint = _knnLatLng;
            selectingStart = false;
            _currentPosition = _knnLatLng;
            path = [];
            _lastDistanceToGoalMeters = null;
          });

          if (goalPoint != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              calculatePath();
            });
            _showUserMessage(
              'Origen fijado desde huella cercana (sin umbral)',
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
    _stepCount = _stepCountOffset + sensorState.stepCount;
    _distanceMeters = _distanceOffsetMeters + sensorState.totalDistance;
  }

  // ========== WiFi Fingerprinting Methods ==========

  /// Perform a WiFi scan and update fingerprint matching
  Future<void> _performWifiScan() async {
    if (_isScanning) return;
    if (!mounted) return;

    setState(() => _isScanning = true);

    try {
      final canStart = await WiFiScan.instance.canStartScan(askPermissions: false);
      if (canStart != CanStartScan.yes) {
        debugPrint('Cannot start WiFi scan: ${canStart.name}');
        if (mounted) setState(() => _isScanning = false);
        return;
      }

      final canGet = await WiFiScan.instance.canGetScannedResults(askPermissions: false);
      if (canGet != CanGetScannedResults.yes) {
        debugPrint('Cannot get scan results: ${canGet.name}');
        if (mounted) setState(() => _isScanning = false);
        return;
      }

      await WiFiScan.instance.startScan();
      await Future.delayed(const Duration(milliseconds: 300));
      final aps = await WiFiScan.instance.getScannedResults();

      if (!mounted) return;

      _lastScan = aps;
      final reading = <String, int>{};
      for (final ap in aps) {
        if (ap.bssid.isNotEmpty) {
          reading[ap.bssid] = ap.level;
        }
      }

      _currentReading = reading;

      // Match against fingerprints
      if (_fingerprintRepository.samples.isNotEmpty && reading.isNotEmpty) {
        final result = _matcher.match(reading, _fingerprintRepository.samples);
        _matcherResult = result;

        if (result != null) {
          final bestPos = result.best.position;
          _estimatedPosition = _fingerprintToLatLng(bestPos);
          _knnLatLng = _estimatedPosition;
          _knnDistance = result.distance;

          // Notify callback if method exists
          _onFingerprintMatchUpdated(result);
        }
      }

      setState(() => _isScanning = false);
    } catch (e) {
      debugPrint('WiFi scan error: $e');
      if (mounted) setState(() => _isScanning = false);
    }
  }

  /// Start or trigger quick monitoring (called by parent contexts like route start)
  Future<void> _startQuickMonitoring() async {
    if (!mounted) return;

    if (!_isQuickMonitoring) {
      await _performWifiScan();
      _toggleQuickMonitoring();
    } else {
      if (!_isScanning) {
        await _performWifiScan();
      }
    }
  }

  /// Stop quick monitoring
  Future<void> _stopQuickMonitoring() async {
    if (!mounted) return;
    if (_isQuickMonitoring) {
      _toggleQuickMonitoring();
    }
  }

  /// Toggle quick monitoring on/off
  void _toggleQuickMonitoring() {
    if (!mounted) return;

    if (_isQuickMonitoring) {
      _quickTimer?.cancel();
      setState(() {
        _isQuickMonitoring = false;
      });
      debugPrint('Quick WiFi monitoring stopped');
      return;
    }

    setState(() {
      _isQuickMonitoring = true;
    });

    _quickTimer?.cancel();
    unawaited(_performWifiScan());
    _quickTimer = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      if (!_isQuickMonitoring || _isScanning) return;
      await _performWifiScan();
    });

    debugPrint('Quick WiFi monitoring started');
  }

  /// Auto scan WiFi when near fingerprint samples
  Future<void> _maybeAutoScanNearFingerprints(LatLng position) async {
    final dist = _nearestFingerprintDistanceMeters(position);
    if (dist == null) return;

    try {
      if (!_isAutoWifiScanning && dist <= _autoScanStartMeters) {
        _isAutoWifiScanning = true;
        await _startQuickMonitoring();
        debugPrint('Auto WiFi scan START (dist=${dist.toStringAsFixed(2)} m)');
      } else if (_isAutoWifiScanning && dist > _autoScanStopMeters) {
        await _stopQuickMonitoring();
        _isAutoWifiScanning = false;
        debugPrint('Auto WiFi scan STOP (dist=${dist.toStringAsFixed(2)} m)');
      }
    } catch (e) {
      debugPrint('Auto WiFi scan toggle failed: $e');
    }
  }

  /// Calculate distance to nearest fingerprint sample
  double? _nearestFingerprintDistanceMeters(LatLng position) {
    try {
      if (_fingerprintRepository.samples.isEmpty) return null;
      final distanceCalc = Distance();
      double? minDist;
      for (final sample in _fingerprintRepository.samples) {
        final sampleLatLng = _fingerprintToLatLng(sample.position);
        final d = distanceCalc.as(LengthUnit.Meter, position, sampleLatLng);
        if (minDist == null || d < minDist) {
          minDist = d;
        }
      }
      return minDist;
    } catch (e) {
      debugPrint('Error computing nearest fingerprint distance: $e');
      return null;
    }
  }

  // ========== End WiFi Fingerprinting Methods ==========

  // ========== Dataset Management Methods ==========

  /// Load available fingerprint datasets from device storage
  Future<void> _loadDatasets() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final entries = <_DatasetInfo>[];
      if (await directory.exists()) {
        await for (final entity in directory.list()) {
          if (entity is! File) continue;
          if (!entity.path.toLowerCase().endsWith('.json')) continue;
          final info = await _parseDataset(entity);
          if (info != null) {
            entries.add(info);
          }
        }
      }
      entries.sort((a, b) {
        final aTime = a.generatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime = b.generatedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime);
      });
      if (!mounted) return;
      setState(() {
        _datasets = entries;
      });
      final selectedExists =
          _selectedDatasetKey == _memoryKey ||
          entries.any((element) => element.key == _selectedDatasetKey);
      if (!selectedExists) {
        _onDatasetSelected(_memoryKey);
      }
    } catch (error) {
      debugPrint('No se pudieron cargar datasets guardados: $error');
    }
  }

  /// Parse a dataset file and extract fingerprint samples
  Future<_DatasetInfo?> _parseDataset(File file) async {
    try {
      final raw = await file.readAsString();
      final data = jsonDecode(raw);
      if (data is! Map) return null;
      final samplesRaw = data['samples'];
      if (samplesRaw is! List) return null;

      final samples = <FingerprintSample>[];
      for (final item in samplesRaw) {
        if (item is Map<String, dynamic>) {
          samples.add(FingerprintSample.fromJson(item));
        } else if (item is Map) {
          samples.add(
            FingerprintSample.fromJson(
              item.map((key, value) => MapEntry(key.toString(), value)),
            ),
          );
        }
      }

      final area = data['areaMeters'];
      double? width;
      double? height;
      if (area is Map) {
        width = (area['width'] as num?)?.toDouble();
        height = (area['height'] as num?)?.toDouble();
      }
      final generatedAtRaw = data['generatedAt'];
      DateTime? generatedAt;
      if (generatedAtRaw is String) {
        generatedAt = DateTime.tryParse(generatedAtRaw);
      }

      final name = file.path.split(Platform.pathSeparator).last;
      return _DatasetInfo(
        key: file.path,
        name: name,
        samples: samples,
        generatedAt: generatedAt,
        width: width,
        height: height,
      );
    } catch (e) {
      debugPrint('Error parsing dataset: $e');
      return null;
    }
  }

  /// Switch to a different fingerprint dataset
  void _onDatasetSelected(String key) {
    if (key == _selectedDatasetKey && key != _memoryKey) {
      return;
    }

    List<FingerprintSample> samples;
    String status;

    if (key == _memoryKey) {
      samples = List<FingerprintSample>.from(_fingerprintRepository.samples);
      status = 'Usando huellas en memoria (${samples.length}).';
    } else {
      _DatasetInfo dataset;
      try {
        dataset = _datasets.firstWhere((element) => element.key == key);
      } catch (_) {
        return;
      }
      samples = dataset.samples;
      status = 'Dataset ${dataset.name} cargado (${samples.length} huellas).';
    }

    // Match with current WiFi reading if available
    final match =
        samples.isEmpty ? null : _matcher.match(_currentReading, samples);

    // Update repository so samples are visible on map
    _fingerprintRepository.replaceAll(samples);

    setState(() {
      _selectedDatasetKey = key;
      _activeSamples = samples;
      _matcherResult = match;
      _estimatedPosition = match?.best.position;
      _selectedFingerprintSample = match?.best;
      if (match != null) {
        _knnLatLng = _fingerprintToLatLng(match.best.position);
        _knnDistance = match.distance;
      }
    });

    debugPrint(status);
    _showUserMessage(status, Colors.blue);
  }

  // ========== End Dataset Management Methods ==========

  bool _trimRouteIfAdvancing(LatLng userPosition) {
    // Mantener la ruta completa visible (no recortar)
    final distanceCalc = Distance();
    if (goalPoint != null) {
      _lastDistanceToGoalMeters =
          distanceCalc.as(LengthUnit.Meter, userPosition, goalPoint!);
    } else {
      _lastDistanceToGoalMeters = null;
    }
    return false;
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
      final headingForLog = adjustedHeadingDeg;
      final accuracyForLog = adjustedState.accuracy;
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
      _trimRouteIfAdvancing(arrowState.position);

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
      _collectImuMeterSample(arrowState.position);

      // Verificar si el usuario se ha desviado de la ruta y recalcular si es necesario
      if (_navigationMode && goalPoint != null) {
        if (_checkArrival(arrowState.position)) {
          return;
        }
      }
    } catch (e) {
      debugPrint('Error updating arrow position: $e');
    }
  }

  // Verificar si el usuario se ha desviado de la ruta y recalcular automï¿½ticamente
  bool _checkArrival(LatLng position) {
    if (goalPoint == null) return false;
    if (_hasArrived) return false;

    final distance = Distance().as(LengthUnit.Meter, position, goalPoint!);
    if (distance <= _arrivalThresholdMeters) {
      setState(() {
        // Mantener el punto de fin y la ruta dibujada; solo marcar llegada
        selectingStart = true;
        _lastDistanceToGoalMeters = null;
        _hasArrived = true;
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

    // Calcular la distancia mï¿½s cercana del usuario a la ruta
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

    // Si el usuario se alejï¿½ mï¿½s de 2 metros de la ruta azul, recalcular
    if (minDist != null && minDist > _offRouteThresholdMeters) {
      _lastOffRouteRecalcAt = now;
      debugPrint(
        '?? Usuario desviado ${minDist.toStringAsFixed(2)}m de la ruta - Recalculando desde posiciï¿½n actual',
      );
      _recalculateRouteFromUser(userPosition, distance: minDist);
    }
  }

  // Recalcular la ruta desde la posiciï¿½n actual del usuario
  void _recalculateRouteFromUser(LatLng userPosition, {required double distance}) {
    debugPrint('?? INICIANDO RECALCULACIï¿½N DE RUTA');
    debugPrint('   Posiciï¿½n usuario: ${userPosition.latitude}, ${userPosition.longitude}');
    debugPrint('   Distancia de desvï¿½o: ${distance.toStringAsFixed(2)}m');

    final snapped = _nearestWalkableLatLng(userPosition);
    final newStart = snapped ?? userPosition;

    debugPrint('   Nueva posiciï¿½n inicio: ${newStart.latitude}, ${newStart.longitude}');

    if (snapped == null) {
      _showUserMessage(
        'No hay celda libre cercana; se usarï¿½ posiciï¿½n actual.',
        Colors.orange,
      );
    }

    setState(() {
      // Actualizar SOLO el punto de inicio (punto verde) sin modificar la posiciï¿½n actual del usuario
      startPoint = newStart;
      selectingStart = false;

      // NO modificar _currentPosition, _arrowStartPosition, ni _currentArrowState
      // El usuario debe continuar desde donde estï¿½, solo se actualiza el punto verde de inicio de la ruta


      path = [];
    });

    // Recalcular inmediatamente la nueva ruta
    unawaited(calculatePath());
    _showUserMessage(
      'Recalculando ruta: desviado ${distance.toStringAsFixed(1)}m',
      Colors.orange,
    );

    debugPrint('? RECALCULACIï¿½N COMPLETADA');
    debugPrint('   Nuevo startPoint (verde): ${newStart.latitude}, ${newStart.longitude}');
    debugPrint('   Posiciï¿½n actual del usuario (NO modificada): ${_currentPosition?.latitude}, ${_currentPosition?.longitude}');
    debugPrint('   goalPoint (rojo): ${goalPoint?.latitude}, ${goalPoint?.longitude}');
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final double topInset = mediaQuery.padding.top;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        elevation: 0,
        backgroundColor: Colors.blue.shade700,
        foregroundColor: Colors.white,
        toolbarHeight: 56,
        titleSpacing: 12,
        title: const Text(
          'Mapa',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            tooltip: _showPoiSearch ? 'Ocultar POIs' : 'Buscar destino',
            icon: Icon(_showPoiSearch ? Icons.close : Icons.search, size: 22),
            onPressed: () {
              setState(() {
                _showPoiSearch = !_showPoiSearch;
              });
            },
          ),
        ],
      ),
      body: Stack(
          children: [
            Positioned.fill(
              child: RepaintBoundary(child: _buildSafeFlutterMap()),
            ),

            // Top info bar - Status information
            Positioned(
              top: topInset + 12,
              left: 12,
              right: 12,
              child: _buildTopStatBar(),
            ),

            // POI Search panel - Top right corner
            if (_showPoiSearch)
              Positioned(
                top: topInset + 70,
                right: 8,
                child: Container(
                  width: 220,
                  constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.5),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.95),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.1),
                        blurRadius: 8,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Search header
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade600,
                          borderRadius: const BorderRadius.only(
                            topLeft: Radius.circular(12),
                            topRight: Radius.circular(12),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.search, color: Colors.white, size: 16),
                            const SizedBox(width: 6),
                            const Text(
                              'Destinos',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const Spacer(),
                            InkWell(
                              onTap: () {
                                setState(() {
                                  _showPoiSearch = false;
                                  _poiSearchQuery = '';
                                });
                              },
                              child: const Icon(Icons.close, color: Colors.white, size: 16),
                            ),
                          ],
                        ),
                      ),
                      // Search field
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: TextField(
                          decoration: InputDecoration(
                            hintText: 'Buscar...',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: Colors.grey.shade300),
                            ),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            hintStyle: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                            isDense: true,
                          ),
                          style: const TextStyle(fontSize: 12),
                          onChanged: (value) {
                            setState(() {
                              _poiSearchQuery = value.toLowerCase();
                            });
                          },
                        ),
                      ),
                      // POI list
                      Flexible(
                        child: _buildPOIList(),
                      ),
                    ],
                  ),
                ),
              ),

          // Route status and quick summary
          Positioned(
            top: topInset + 56,
            left: 12,
            child: _buildRouteStatusCard(),
          ),

            // Control panel - Bottom left corner
            Positioned(
              left: 8,
              bottom: 70,
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Sensor start/stop button
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: IconButton(
                    onPressed: () {
                      if (_globalSensorManager == null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Sensores no disponibles')),
                        );
                        return;
                      }

                      if (_globalSensorManager!.isRunning) {
                        _globalSensorManager!.stopSensors();
                        if (_isAutoWifiScanning) {
                          unawaited(_stopQuickMonitoring());
                          _isAutoWifiScanning = false;
                        }
                        setState(() {
                          _currentArrowState = null;
                          _arrowPath.clear();
                          _arrowStartPosition = null;
                          _lastDistanceToGoalMeters = null;
                          _currentPosition = null;
                          visitedCells.clear();
                          _rawTrail.clear();
                          _navigationMode = false;
                        });
                      } else {
                      _globalSensorManager!.startSensors();
                      // Reiniciar offsets al iniciar una nueva sesiÃ³n de navegaciÃ³n
                      _stepCountOffset = 0;
                      _distanceOffsetMeters = 0.0;
                      final initialHeading = _globalSensorManager?.adjustedHeading ?? _globalSensorManager?.heading ?? 0.0;
                      if (startPoint != null) {
                        _arrowStartPosition = startPoint;
                      } else {
                          _arrowStartPosition = LatLng(
                            (startBounds.latitude + endBounds.latitude) / 2,
                            (startBounds.longitude + endBounds.longitude) / 2,
                          );
                      }
                      _globalSensorManager!.resetData();
                      _imuMeterSamples.clear();
                      _imuSampleTimestamps.clear();
                      setState(() {
                        _currentArrowState = null;
                        _arrowPath.clear();
                        _lastDistanceToGoalMeters = null;
                        _currentPosition = _arrowStartPosition;
                          _walkTrail.clear();
                          visitedCells.clear();
                          _rawTrail.clear();
                          _navigationMode = true;
                          _ensureArrowInitialized(initialHeadingDeg: initialHeading);
                        });
                      }
                    },
                    icon: Icon(
                      _globalSensorManager?.isRunning == true ? Icons.stop_circle : Icons.play_circle_filled,
                      size: 28,
                      color: _globalSensorManager?.isRunning == true ? Colors.red : Colors.green,
                    ),
                    tooltip: _globalSensorManager?.isRunning == true ? 'Detener sensores' : 'Iniciar sensores',
                  ),
                ),
                const SizedBox(height: 8),
                // Nearest fingerprint info badge (above start/stop)
                _buildNearestFingerprintBadge(),
                const SizedBox(height: 8),
                // Dataset selector button
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: IconButton(
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (BuildContext context) {
                          return AlertDialog(
                            title: const Text('Seleccionar Dataset', style: TextStyle(fontSize: 16)),
                            contentPadding: const EdgeInsets.symmetric(vertical: 12),
                            content: SizedBox(
                              width: 280,
                              child: ListView(
                                shrinkWrap: true,
                                children: [
                                  // Memoria option
                                  ListTile(
                                    dense: true,
                                    leading: Icon(
                                      Icons.memory,
                                      color: _selectedDatasetKey == _memoryKey ? Colors.orange : Colors.grey,
                                      size: 20,
                                    ),
                                    title: Text(
                                      'Memoria (${_fingerprintRepository.samples.length})',
                                      style: const TextStyle(fontSize: 13),
                                    ),
                                    selected: _selectedDatasetKey == _memoryKey,
                                    selectedTileColor: Colors.orange.withValues(alpha: 0.1),
                                    onTap: () {
                                      _onDatasetSelected(_memoryKey);
                                      Navigator.pop(context);
                                    },
                                  ),
                                  const Divider(height: 1),
                                  // Dataset options
                                  ..._datasets.map((dataset) {
                                    final isSelected = _selectedDatasetKey == dataset.key;
                                    return ListTile(
                                      dense: true,
                                      leading: Icon(
                                        Icons.dataset,
                                        color: isSelected ? Colors.blue : Colors.grey,
                                        size: 20,
                                      ),
                                      title: Text(
                                        dataset.displayName,
                                        style: const TextStyle(fontSize: 13),
                                      ),
                                      selected: isSelected,
                                      selectedTileColor: Colors.blue.withValues(alpha: 0.1),
                                      onTap: () {
                                        _onDatasetSelected(dataset.key);
                                        Navigator.pop(context);
                                      },
                                    );
                                  }),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(context),
                                child: const Text('Cerrar'),
                              ),
                            ],
                          );
                        },
                      );
                    },
                    icon: Icon(
                      Icons.dataset,
                      size: 28,
                      color: _selectedDatasetKey == _memoryKey ? Colors.orange : Colors.blue,
                    ),
                    tooltip: 'Seleccionar dataset de huellas',
                  ),
                ),
                const SizedBox(height: 8),
                // Usar inicio/fin de ruta como inicio/fin PDR
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: IconButton(
                    onPressed: () {
                      _applyPdrStartEndFromRoute();
                    },
                    icon: const Icon(Icons.my_location, size: 22),
                    tooltip: 'Usar inicio/fin de la ruta como inicio/fin PDR',
                  ),
                ),
                const SizedBox(height: 8),
                // Save IMU route (puntos)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: IconButton(
                    onPressed: () {
                      unawaited(_saveImuRouteFile());
                    },
                    icon: const Icon(Icons.save, size: 22),
                    tooltip: 'Guardar ruta IMU (por puntos)',
                  ),
                ),
                const SizedBox(height: 8),
                // Save real route (start/end -> sampling)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: IconButton(
                    onPressed: () {
                      unawaited(_promptAndSaveRealRoute());
                    },
                    icon: const Icon(Icons.flag, size: 22),
                    tooltip: 'Ingresar ruta real (inicio/fin) y guardar cada 1 m',
                  ),
                ),
                const SizedBox(height: 8),
                // Save real route with 4 vertices (manual)
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.9),
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: IconButton(
                    onPressed: () {
                      unawaited(_promptAndSaveRealRouteWithVertices());
                    },
                    icon: const Icon(Icons.timeline, size: 22),
                    tooltip: 'Ruta real manual (4 vï¿½rtices) y guardar',
                  ),
                ),
                const SizedBox(height: 8),
                const SizedBox(height: 10),
                Tooltip(
                  message: 'Usar huella como origen',
                  child: OutlinedButton(
                    onPressed: _navigationMode || _isSelectingKnnOrigin ? null : _startRouteFromKnn,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.teal.shade800,
                      side: BorderSide(color: Colors.teal.shade200),
                      padding: const EdgeInsets.all(10),
                      minimumSize: const Size(44, 44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: _isSelectingKnnOrigin
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.teal),
                          )
                        : const Icon(Icons.fingerprint, size: 18, color: Colors.teal),
                  ),
                ),
                const SizedBox(height: 10),
                Tooltip(
                  message: _showFingerprintMarkers ? 'Ocultar huellas en mapa' : 'Mostrar huellas en mapa',
                  child: OutlinedButton(
                    onPressed: () {
                      setState(() {
                        _showFingerprintMarkers = !_showFingerprintMarkers;
                      });
                    },
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: Colors.blueGrey.shade200),
                      padding: const EdgeInsets.all(10),
                      minimumSize: const Size(44, 44),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    child: Icon(
                      _showFingerprintMarkers ? Icons.visibility_off : Icons.visibility,
                      size: 18,
                      color: Colors.blueGrey.shade700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),

      floatingActionButton: FloatingActionButton(
        backgroundColor: Colors.blueAccent,
        tooltip: 'Reiniciar vista',
        child: const Icon(Icons.refresh),
        onPressed: () {
          setState(() {
            startPoint = null;
            goalPoint = null;
            path = [];
            _lastDistanceToGoalMeters = null;
            _isAddingPOIMode = false;
            _pendingPOIName = null;
            _pendingPOIDescription = null;
            selectingStart = true;
            // Clear visited cells when refreshing the map
            visitedCells.clear();
            _walkTrail.clear();
            _ensureArrowInitialized(
              initialHeadingDeg:
                  _globalSensorManager?.adjustedHeading ??
                  _globalSensorManager?.heading ??
                  0.0,
            );
          });
        },
      ),

      bottomNavigationBar: BottomAppBar(
        height: 60,
        padding: EdgeInsets.zero,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Expanded(
              child: InkWell(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (context) => const HomeScreen()),
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.analytics, size: 22),
                      SizedBox(height: 2),
                      Text('Anï¿½lisis', style: TextStyle(fontSize: 10)),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: InkWell(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => FingerprintTrainingScreen(
                        repository: _fingerprintRepository,
                        widthMeters: _mapWidthMeters,
                        heightMeters: _mapHeightMeters,
                        imageAssetPath: kMapAssetPath,
                      ),
                    ),
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.wifi, size: 22),
                      SizedBox(height: 2),
                      Text('WiFi', style: TextStyle(fontSize: 10)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopStatBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildInfoChip(
            Icons.directions_walk,
            '$_stepCount',
            Colors.blue,
          ),
          const SizedBox(width: 8),
          _buildInfoChip(
            Icons.straighten,
            '${_distanceMeters.toStringAsFixed(1)}m',
            Colors.purple,
          ),
          const SizedBox(width: 8),
          _buildInfoChip(
            Icons.route,
            path.isNotEmpty ? '${path.length}' : '-',
            path.isNotEmpty ? Colors.green : Colors.grey,
          ),
        ],
      ),
    );
  }

  Widget _buildInfoChip(
    IconData icon,
    String value,
    Color color,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 4),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }

  Widget _buildRouteStatusCard() {
    final bool hasStart = startPoint != null;
    final bool hasGoal = goalPoint != null;
    final bool hasRoute = path.isNotEmpty;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Inicio -> Destino
          Icon(
            hasStart ? Icons.flag : Icons.flag_outlined,
            size: 14,
            color: hasStart ? Colors.green : Colors.grey,
          ),
          const SizedBox(width: 3),
          const Text('?', style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(width: 3),
          Icon(
            hasGoal ? Icons.location_on : Icons.location_on_outlined,
            size: 14,
            color: hasGoal ? Colors.red : Colors.grey,
          ),
          const SizedBox(width: 8),

          // Puntos de ruta
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: hasRoute ? Colors.green.withValues(alpha: 0.1) : Colors.grey.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              hasRoute ? '${path.length}pts' : '-',
              style: TextStyle(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: hasRoute ? Colors.green.shade700 : Colors.grey.shade600,
              ),
            ),
          ),
          const SizedBox(width: 8),

          // Pasos
          Icon(Icons.directions_walk, size: 12, color: Colors.blue),
          const SizedBox(width: 3),
          Text(
            '$_stepCount',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),

          // Metros avanzados
          Icon(Icons.straighten, size: 12, color: Colors.purple),
          const SizedBox(width: 3),
          Text(
            '${_distanceMeters.toStringAsFixed(1)}m',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),

          // KNN
          Icon(Icons.wifi, size: 12, color: _knnDistance != null ? Colors.green : Colors.grey),
          const SizedBox(width: 3),
          Text(
            _knnDistance != null ? _knnDistance!.toStringAsFixed(1) : 'N/A',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }

  Widget _buildPOIList() {
    // Combine all POIs (from JSON and user-created)
    final allPOIs = [...pointsOfInterest, ..._userPOIs];

    // Filter POIs based on search query
    final filteredPOIs = _poiSearchQuery.isEmpty
        ? allPOIs
        : allPOIs.where((poi) {
            return poi.name.toLowerCase().contains(_poiSearchQuery) ||
                   poi.description.toLowerCase().contains(_poiSearchQuery);
          }).toList();

    if (filteredPOIs.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(
          _poiSearchQuery.isEmpty ? 'No hay POIs disponibles' : 'No se encontraron POIs',
          style: const TextStyle(fontSize: 12, color: Colors.grey),
          textAlign: TextAlign.center,
        ),
      );
    }

    return ListView.builder(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(vertical: 8),
      itemCount: filteredPOIs.length,
      itemBuilder: (context, index) {
        final poi = filteredPOIs[index];
        final iconData = _poiIconOptions[poi.iconKey] ?? Icons.place;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                // Convert POI cell to LatLng and set as goal
                if (_gridConverterReady) {
                  final poiLatLng = gridToLatLng(Node(row: poi.cell.x, col: poi.cell.y));
                  setState(() {
                    goalPoint = poiLatLng;
                    _showPoiSearch = false;
                    _poiSearchQuery = '';
                  });

                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Row(
                        children: [
                          const Icon(Icons.check_circle, color: Colors.white),
                          const SizedBox(width: 8),
                          Expanded(child: Text('Destino: ${poi.name}')),
                        ],
                      ),
                      duration: const Duration(seconds: 2),
                      backgroundColor: Colors.green.shade600,
                      behavior: SnackBarBehavior.floating,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  );
                }
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey.shade200),
                ),
                child: Row(
                  children: [
                    Icon(iconData, size: 18, color: Colors.blue.shade600),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        poi.name,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: Colors.black87,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 16,
                      color: Colors.grey.shade400,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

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

  /// Busca la celda caminable mï¿½s cercana a la celda dada (incluida ella misma).
  Point<int>? _findNearestWalkableCell(Point<int> cell, {int maxRadius = 8}) {
    bool isWalkable(Point<int> c) {
      if (!_isCellWithinGrid(c)) return false;
      return grid[c.x][c.y].walkable;
    }

    if (isWalkable(cell)) return cell;

    for (int r = 1; r <= maxRadius; r++) {
      for (int dx = -r; dx <= r; dx++) {
        for (int dy = -r; dy <= r; dy++) {
          if (dx.abs() != r && dy.abs() != r) continue; // perï¿½metro
          final candidate = Point<int>(cell.x + dx, cell.y + dy);
          if (isWalkable(candidate)) {
            return candidate;
          }
        }
      }
    }
    return null;
  }

  /// Convierte un LatLng a la celda caminable mï¿½s cercana; retorna null si no hay.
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

  /// Permite avanzar por el eje no bloqueado y corrige las coordenadas del sensor
  /// restando el avance en el eje que chocï¿½ o saliï¿½ de rango.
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

    bool _isWalk(Point<int> c) =>
        _isCellWithinGrid(c) && grid[c.x][c.y].walkable;

    // Avance independiente por ejes; si un eje se bloquea, se mantiene la ï¿½ltima celda walkable en ese eje
    int reachableRow = fromCell.x;
    int reachableCol = fromCell.y;
    bool blockedRow = false;
    bool blockedCol = false;

    int _sign(int v) => v == 0 ? 0 : (v > 0 ? 1 : -1);

    final dRow = desiredCell.x - fromCell.x;
    final stepRow = _sign(dRow);
    for (int i = 0; i < dRow.abs(); i++) {
      final candidate = Point<int>(reachableRow + stepRow, fromCell.y);
      if (_isWalk(candidate)) {
        reachableRow += stepRow;
      } else {
        blockedRow = true;
        break;
      }
    }

    final dCol = desiredCell.y - fromCell.y;
    final stepCol = _sign(dCol);
    for (int i = 0; i < dCol.abs(); i++) {
      final candidate = Point<int>(fromCell.x, reachableCol + stepCol);
      if (_isWalk(candidate)) {
        reachableCol += stepCol;
      } else {
        blockedCol = true;
        break;
      }
    }

    var finalCell = Point<int>(reachableRow, reachableCol);
    if (!_isWalk(finalCell)) {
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

    final clampedLatLng = gridToLatLng(
      Node(row: finalCell.x, col: finalCell.y),
    );

    final correctedAngle = _correctHeadingTowardsRoute(
      desiredState.angle,
      clampedLatLng,
      blockedRow: blockedRow,
      blockedCol: blockedCol,
    );

    final adjustedState = desiredState.copyWith(
      x: allowedX,
      y: allowedY,
      angle: correctedAngle,
    );
    final deltaX = adjustedState.x - desiredState.x;
    final deltaY = adjustedState.y - desiredState.y;
    return _AxisClampResult(
      position: clampedLatLng,
      adjustedState: adjustedState,
      deltaX: deltaX,
      deltaY: deltaY,
      blockedRow: blockedRow,
      blockedCol: blockedCol,
    );
  }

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
      _showUserMessage('La grilla no est? lista todav?a', Colors.orange);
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
        _showUserMessage('Puntos fuera de los l?mites del mapa', Colors.red);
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
            'La ruta atraviesa obstï¿½culos. Ajusta los puntos e intï¿½ntalo de nuevo.',
            Colors.orange,
          );
          return;
        }
      }

      if (calculatedPath.isEmpty) {
        _showUserMessage('No se encontrï¿½ ruta entre los puntos', Colors.orange);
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
          path = latLngPath;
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

  double _correctHeadingTowardsRoute(
    double currentAngleDeg,
    LatLng position, {
    required bool blockedRow,
    required bool blockedCol,
  }) {
    // Only adjust when hubo bloqueo/colisiï¿½n
    if (!blockedRow && !blockedCol) return currentAngleDeg;
    if (path.length < 2) return currentAngleDeg;

    final distanceCalc = Distance();
    double bestDist = double.infinity;
    LatLng? target;

    for (int i = 0; i < path.length - 1; i++) {
      final proj = _projectPointOnSegment(position, path[i], path[i + 1]);
      final d = distanceCalc.as(LengthUnit.Meter, position, proj);
      if (d < bestDist) {
        bestDist = d;
        target = proj;
      }
    }

    if (target == null) return currentAngleDeg;

    final bearingRad = atan2(
      target.longitude - position.longitude,
      target.latitude - position.latitude,
    );
    final desiredDeg = (bearingRad * 180 / pi) % 360;

    const double maxAdjustDeg = 12.0;
    final delta = _normalizeDelta(desiredDeg - currentAngleDeg);
    final clampedDelta =
        delta.clamp(-maxAdjustDeg, maxAdjustDeg).toDouble();
    return (currentAngleDeg + clampedDelta) % 360;
  }

  LatLng _projectPointOnSegment(LatLng p, LatLng a, LatLng b) {
    final ax = a.longitude;
    final ay = a.latitude;
    final bx = b.longitude;
    final by = b.latitude;
    final px = p.longitude;
    final py = p.latitude;

    final abx = bx - ax;
    final aby = by - ay;
    final apx = px - ax;
    final apy = py - ay;

    final denom = (abx * abx + aby * aby);
    double t = 0.0;
    if (denom > 0) {
      t = (apx * abx + apy * aby) / denom;
      t = t.clamp(0.0, 1.0);
    }

    return LatLng(
      ay + aby * t,
      ax + abx * t,
    );
  }

  double _normalizeDelta(double delta) {
    var d = delta % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return d;
  }

  double _wrapLongitude(double lng) {
    var wrapped = lng;
    while (wrapped < -180) wrapped += 360;
    while (wrapped > 180) wrapped -= 360;
    return wrapped;
  }

  void _applyPdrStartEndFromRoute() {
    // Usar el inicio/fin seleccionados como referencia para PDR
    if (startPoint == null || goalPoint == null) {
      _showUserMessage('Define inicio y fin de la ruta primero', Colors.orange);
      return;
    }

    final pdrStart = startPoint;
    final pdrEnd = goalPoint;

    startPoint = pdrStart;
    goalPoint = pdrEnd;

    _arrowStartPosition = pdrStart;
    _currentPosition = pdrStart;
    _imuMeterSamples.clear();
    _imuSampleTimestamps.clear();
    _walkTrail.clear();
    _rawTrail.clear();

    setState(() {});
    _showUserMessage('PDR reiniciado con inicio/fin seleccionados', Colors.blue);
  }

  void _collectImuMeterSample(LatLng position) {
    // Almacenar cada punto reportado (evita duplicados exactos)
    if (_imuMeterSamples.isEmpty || _imuMeterSamples.last != position) {
      _imuMeterSamples.add(position);
      _imuSampleTimestamps.add(DateTime.now().millisecondsSinceEpoch);
    }
  }

  Future<void> _saveImuRouteFile() async {
    try {
      if (_imuMeterSamples.length < 2) {
        _showUserMessage('Ruta IMU vacia o insuficiente (<2 puntos)', Colors.orange);
        return;
      }
      final dir = await getApplicationDocumentsDirectory();
      final file = File(
        '${dir.path}/imu_route_${DateTime.now().millisecondsSinceEpoch}.json',
      );
      final startMeters = _latLngToLocalMeters(_imuMeterSamples.first);
      final imuMeters = _imuMeterSamples
          .asMap()
          .entries
          .map((entry) {
            final meters = _latLngToLocalMeters(entry.value);
            final ts = _imuSampleTimestamps.length > entry.key
                ? _imuSampleTimestamps[entry.key]
                : DateTime.now().millisecondsSinceEpoch;
            return {'x': meters.x, 'y': meters.y, 'ts': ts};
          })
          .toList();
      final payload = {
        'projection': 'meters_local',
        'start_m': {'x': startMeters.x, 'y': startMeters.y},
        'imu_route_m': imuMeters,
      };
      await file.writeAsString(jsonEncode(payload));
      _showUserMessage('Ruta IMU guardada (${imuMeters.length} pts)', Colors.green);
    } catch (e) {
      debugPrint('Failed to save IMU route: $e');
      _showUserMessage('Error al guardar ruta IMU', Colors.red);
    }
  }

  Widget _buildNearestFingerprintBadge() {
    String knnText;
    if (_matcherResult != null && _knnLatLng != null) {
      final local = _latLngToLocalMeters(_knnLatLng!);
      knnText = 'Huella m?s cercana: x=${local.x.toStringAsFixed(2)}m, y=${local.y.toStringAsFixed(2)}m';
    } else if (_activeSamples.isNotEmpty) {
      knnText = 'Huella m?s cercana: sin fijar';
    } else {
      knnText = 'Huella m?s cercana: N/A';
    }
    final offsetText = 'offset pasos=${_stepCountOffset}, dist=${_distanceOffsetMeters.toStringAsFixed(1)}m';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(10),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.fingerprint, size: 14, color: Colors.purple),
          const SizedBox(width: 6),
          Text(
            knnText,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),
          Text(
            offsetText,
            style: const TextStyle(fontSize: 10, color: Colors.black54),
          ),
        ],
      ),
    );
  }

  _LocalPoint _latLngToLocalMeters(LatLng point) {
    final dx = (point.longitude - startBounds.longitude) * 111320.0 * cos(startBounds.latitude * pi / 180);
    final dy = (point.latitude - startBounds.latitude) * 111320.0;
    return _LocalPoint(dx, dy);
  }

  LatLng _localMetersToLatLng(double x, double y) {
    final latOffset = y / 111320.0;
    final lngOffset = x / (111320.0 * cos(startBounds.latitude * pi / 180));
    final rawLat = startBounds.latitude + latOffset;
    final rawLng = startBounds.longitude + lngOffset;
    final lat = rawLat.clamp(-90.0, 90.0);
    final lng = _wrapLongitude(rawLng);
    return LatLng(lat, lng);
  }

  _LocalPoint _clampMetersToMap(dynamic point) {
    double x;
    double y;
    if (point is _LocalPoint) {
      x = point.x;
      y = point.y;
    } else if (point is LatLng) {
      // Si viene en metros (almacenado como lat=y, lng=x), conviÃ©rtelo directo
      if (_isLocalMetersLatLng(point)) {
        x = point.longitude;
        y = point.latitude;
      } else {
        final local = _latLngToLocalMeters(point);
        x = local.x;
        y = local.y;
      }
    } else {
      x = 0;
      y = 0;
    }
    final clampedX = x.clamp(0.0, _mapWidthMeters);
    final clampedY = y.clamp(0.0, _mapHeightMeters);
    return _LocalPoint(clampedX, clampedY);
  }

  LatLng _fingerprintToLatLng(dynamic point) {
    try {
      double x;
      double y;
      if (point is _LocalPoint) {
        x = point.x;
        y = point.y;
      } else if (point is PositionState) {
        x = point.x;
        y = point.y;
      } else if (point is LatLng) {
        if (_isLocalMetersLatLng(point)) {
          x = point.longitude;
          y = point.latitude;
        } else {
          final local = _latLngToLocalMeters(point);
          x = local.x;
          y = local.y;
        }
      } else if (point is Point) {
        x = point.x.toDouble();
        y = point.y.toDouble();
      } else {
        x = 0;
        y = 0;
      }
      return _localMetersToLatLng(x, y);
    } catch (e) {
      debugPrint('Error converting fingerprint to LatLng: $e');
      return startBounds;
    }
  }

  bool _isLocalMetersLatLng(LatLng p) => p.latitude.abs() < 1000 && p.longitude.abs() < 1000;

  bool isPOINearRoute(Point<int> poiCell, List<Point<int>> routeCells) {
    for (final cell in routeCells) {
      final dx = (poiCell.x - cell.x).abs();
      final dy = (poiCell.y - cell.y).abs();
      if (dx <= _poiVisibilityRadiusCells && dy <= _poiVisibilityRadiusCells) {
        return true;
      }
    }
    return false;
  }

  Widget _buildSafeFlutterMap() {
    try {
      final polylines = <Polyline>[];
      if (path.length >= 2) {
        polylines.add(
          Polyline(
            points: path,
            color: Colors.blue.shade700,
            strokeWidth: 4,
          ),
        );
      }
      if (_walkTrail.length >= 2) {
        polylines.add(
          Polyline(
            points: List<LatLng>.from(_walkTrail),
            color: Colors.green.shade600.withValues(alpha: 0.7),
            strokeWidth: 3,
          ),
        );
      }
      if (_rawTrail.length >= 2) {
        polylines.add(
          Polyline(
            points: List<LatLng>.from(_rawTrail),
            color: Colors.orange.withValues(alpha: 0.6),
            strokeWidth: 2,
            isDotted: true,
          ),
        );
      }

      final markers = <Marker>[];
      if (startPoint != null) {
        markers.add(
          Marker(
            point: startPoint!,
            width: 26,
            height: 26,
            child: const Icon(Icons.play_arrow, color: Colors.green, size: 24),
          ),
        );
      }
      if (goalPoint != null) {
        markers.add(
          Marker(
            point: goalPoint!,
            width: 26,
            height: 26,
            child: const Icon(Icons.flag, color: Colors.red, size: 22),
          ),
        );
      }
      if (_currentPosition != null) {
        final rotationDeg = _currentArrowState?.rotation ?? 0.0;
        markers.add(
          Marker(
            point: _currentPosition!,
            width: 32,
            height: 32,
            child: Transform.rotate(
              angle: rotationDeg * pi / 180,
              child: const Icon(
                Icons.navigation,
                color: Colors.blue,
                size: 28,
              ),
            ),
          ),
        );
      }
      if (_gridConverterReady && visiblePOIs.isNotEmpty) {
        for (final poi in visiblePOIs) {
          try {
            final latLngPoi = gridToLatLng(Node(row: poi.cell.x, col: poi.cell.y));
            markers.add(
              Marker(
                point: latLngPoi,
                width: 22,
                height: 22,
                child: Icon(
                  _iconForPOI(poi),
                  color: _iconColorForPOI(poi),
                  size: 20,
                ),
              ),
            );
          } catch (e) {
            debugPrint('No se pudo convertir POI a LatLng: $e');
          }
        }
      }
      if (_gridConverterReady && _showFingerprintMarkers) {
        for (final sample in _activeSamples) {
          try {
            final latLngSample = _fingerprintToLatLng(sample.position);
            markers.add(
              Marker(
                point: latLngSample,
                width: 18,
                height: 18,
                child: const Icon(
                  Icons.fingerprint,
                  size: 16,
                  color: Colors.purple,
                ),
              ),
            );
          } catch (e) {
            debugPrint('No se pudo pintar huella: $e');
          }
        }
      }

      return FlutterMap(
        mapController: _mapController,
        options: MapOptions(
          initialCenter: LatLng(
            (startBounds.latitude + endBounds.latitude) / 2,
            (startBounds.longitude + endBounds.longitude) / 2,
          ),
          initialZoom: 21,
          maxZoom: 22,
          onTap: (tapPos, latlng) {
            try {
              if (!_gridConverterReady) {
                _showUserMessage('La grilla no esta lista', Colors.orange);
                return;
              }
              setState(() {
                if (selectingStart) {
                  startPoint = latlng;
                  selectingStart = false;
                } else {
                  goalPoint = latlng;
                  selectingStart = true;
                  _hasArrived = false;
                }
                path = [];
                visitedCells.clear();
              });
              if (startPoint != null && goalPoint != null) {
                unawaited(calculatePath());
              }
            } catch (e) {
              debugPrint('Error manejando tap en mapa: $e');
            }
          },
        ),
        children: [
          OverlayImageLayer(
            overlayImages: [
              OverlayImage(
                bounds: LatLngBounds(startBounds, endBounds),
                opacity: 1,
                imageProvider: const AssetImage(kMapAssetPath),
              ),
            ],
          ),
          if (polylines.isNotEmpty) PolylineLayer(polylines: polylines),
          if (markers.isNotEmpty) MarkerLayer(markers: markers),
        ],
      );
    } catch (e) {
      debugPrint('Error building map: $e');
      return const SizedBox.shrink();
    }
  }

  Future<void> _promptAndSaveRealRoute() async {
    final startXCtrl = TextEditingController();
    final startYCtrl = TextEditingController();
    final endXCtrl = TextEditingController();
    final endYCtrl = TextEditingController();

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Ruta real (inicio y fin) en metros'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: startXCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'X inicio (m)')),
              TextField(controller: startYCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Y inicio (m)')),
              TextField(controller: endXCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'X fin (m)')),
              TextField(controller: endYCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Y fin (m)')),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Guardar')),
          ],
        );
      },
    );

    if (confirmed != true) return;

    try {
      final startMeters = _LocalPoint(double.parse(startXCtrl.text), double.parse(startYCtrl.text));
      final endMeters   = _LocalPoint(double.parse(endXCtrl.text), double.parse(endYCtrl.text));
      final realMeters  = _generateMeterRouteMeters(startMeters, endMeters, _realRouteSamplingMeters);
      _realMeterRoute   = realMeters.map((p) => _localMetersToLatLng(p.x, p.y)).toList();

      if (_realMeterRoute.isNotEmpty) {
        setState(() {
          startPoint     = _realMeterRoute.first;
          goalPoint      = _realMeterRoute.last;
          selectingStart = false;
          _hasArrived    = false;
          path           = _realMeterRoute.toList();
          visitedCells.clear();
        });
        unawaited(calculatePath());
      }

      await _saveComparisonFile(realMeters);
      _showUserMessage(
        'Guardado comparación: IMU  pts, real  pts',
        Colors.green,
      );
    } catch (e) {
      debugPrint('Failed to save real route: ');
      _showUserMessage('Error al guardar ruta real', Colors.red);
    }
  }

  Future<void> _promptAndSaveRealRouteWithVertices() async {
    final ctrls = List.generate(8, (_) => TextEditingController());

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Ruta real manual (4 vértices) en metros'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildVertexFields('Vértice 1', ctrls[0], ctrls[1]),
                _buildVertexFields('Vértice 2', ctrls[2], ctrls[3]),
                _buildVertexFields('Vértice 3', ctrls[4], ctrls[5]),
                _buildVertexFields('Vértice 4', ctrls[6], ctrls[7]),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
            TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Guardar')),
          ],
        );
      },
    );

    if (confirmed != true) return;

    try {
      final verts = <_LocalPoint>[];
      for (int i = 0; i < 4; i++) {
        verts.add(_LocalPoint(double.parse(ctrls[i * 2].text), double.parse(ctrls[i * 2 + 1].text)));
      }

      final realMeters = _buildSegmentedRoute(verts, _realRouteSamplingMeters);
      _realMeterRoute  = realMeters.map((p) => _localMetersToLatLng(p.x, p.y)).toList();

      if (_realMeterRoute.isNotEmpty) {
        setState(() {
          startPoint     = _realMeterRoute.first;
          goalPoint      = _realMeterRoute.last;
          selectingStart = false;
          _hasArrived    = false;
          path           = _realMeterRoute.toList();
          visitedCells.clear();
        });
      }

      await _saveComparisonFile(realMeters);
      _showUserMessage(
        'Guardado comparación: IMU  pts, real  pts',
        Colors.green,
      );
    } catch (e) {
      debugPrint('Failed to save manual real route: ');
      _showUserMessage('Error al guardar ruta real manual', Colors.red);
    }
  }

  Widget _buildVertexFields(String title, TextEditingController xCtrl, TextEditingController yCtrl) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: xCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'X (m)'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: yCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Y (m)'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  List<_LocalPoint> _generateMeterRouteMeters(
    _LocalPoint start,
    _LocalPoint end,
    double spacingMeters,
  ) {
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final total = sqrt(dx * dx + dy * dy);
    if (total <= 0) return [start, end];
    final steps = (total / spacingMeters).floor();
    final points = <_LocalPoint>[];
    for (int i = 0; i <= steps; i++) {
      final t = (i * spacingMeters) / total;
      points.add(_LocalPoint(start.x + dx * t, start.y + dy * t));
    }
    if (points.last.x != end.x || points.last.y != end.y) {
      points.add(end);
    }
    return points;
  }
  List<_LocalPoint> _buildSegmentedRoute(List<_LocalPoint> vertices, double spacingMeters) {
    if (vertices.length < 2) return vertices;
    final full = <_LocalPoint>[];
    for (int i = 0; i < vertices.length - 1; i++) {
      final segment = _generateMeterRouteMeters(vertices[i], vertices[i + 1], spacingMeters);
      if (full.isNotEmpty) {
        segment.removeAt(0); // evitar duplicar vértices consecutivos
      }
      full.addAll(segment);
    }
    return full;
  }

  Future<void> _saveComparisonFile(List<_LocalPoint> realMeters) async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(
      '/route_comparison_.json',
    );
    final startRealMeters = realMeters.first;
    final endRealMeters = realMeters.last;
    final imuMeters = _imuMeterSamples
        .asMap()
        .entries
        .map((entry) {
          final meters = _latLngToLocalMeters(entry.value);
          final ts = _imuSampleTimestamps.length > entry.key
              ? _imuSampleTimestamps[entry.key]
              : DateTime.now().millisecondsSinceEpoch;
          return {'x': meters.x, 'y': meters.y, 'ts': ts};
        })
        .toList();
    final realMetersJson = realMeters.map((p) => {'x': p.x, 'y': p.y}).toList();
    final payload = {
      'projection': 'meters_local',
      'start_m': {'x': startRealMeters.x, 'y': startRealMeters.y},
      'end_m': {'x': endRealMeters.x, 'y': endRealMeters.y},
      'imu_route_m': imuMeters,
      'real_route_m': realMetersJson,
    };
    await file.writeAsString(jsonEncode(payload));
  }
  /// Helper method for consistent user messaging
  void _showUserMessage(String message, Color color) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: color,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  _RouteProjection _nearestPointOnRoute(LatLng userLatLng) {
    final userLocal = _latLngToLocalMeters(userLatLng);

    if (path.length < 2) {
      return _RouteProjection(
        x: userLocal.x,
        y: userLocal.y,
        latLng: userLatLng,
        errorM: 0.0,
      );
    }

    double bestDist2 = double.infinity;
    double bestX = userLocal.x;
    double bestY = userLocal.y;
    LatLng bestLatLng = userLatLng;

    for (int i = 0; i < path.length - 1; i++) {
      final a = _latLngToLocalMeters(path[i]);
      final b = _latLngToLocalMeters(path[i + 1]);

      final abx = b.x - a.x;
      final aby = b.y - a.y;
      final apx = userLocal.x - a.x;
      final apy = userLocal.y - a.y;
      final denom = abx * abx + aby * aby;

      double t = 0.0;
      if (denom > 0.0) {
        t = ((apx * abx) + (apy * aby)) / denom;
        t = t.clamp(0.0, 1.0);
      }

      final projX = a.x + abx * t;
      final projY = a.y + aby * t;
      final dx = userLocal.x - projX;
      final dy = userLocal.y - projY;
      final dist2 = dx * dx + dy * dy;

      if (dist2 < bestDist2) {
        bestDist2 = dist2;
        bestX = projX;
        bestY = projY;
        bestLatLng = _localMetersToLatLng(projX, projY);
      }
    }

    return _RouteProjection(
      x: bestX,
      y: bestY,
      latLng: bestLatLng,
      errorM: sqrt(bestDist2),
    );
  }

  double _computeRouteLengthMeters(List<LatLng> polyline) {
    if (polyline.length < 2) return 0.0;
    final distanceCalc = Distance();
    double total = 0.0;
    for (int i = 0; i < polyline.length - 1; i++) {
      total += distanceCalc.as(
        LengthUnit.Meter,
        polyline[i],
        polyline[i + 1],
      );
    }
    return total;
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

class _RouteProjection {
  const _RouteProjection({
    required this.x,
    required this.y,
    required this.latLng,
    required this.errorM,
  });

  final double x;
  final double y;
  final LatLng latLng;
  final double errorM;
}

class _LocalPoint {
  const _LocalPoint(this.x, this.y);
  final double x;
  final double y;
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

// Shared animation controller for all POI icons to optimize performance
class OptimizedAnimatedPOIIcon extends StatelessWidget {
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
  @override
  _AnimatedPOIIconState createState() => _AnimatedPOIIconState();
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

// Dataset information class for fingerprint dataset management
class _DatasetInfo {
  const _DatasetInfo({
    required this.key,
    required this.name,
    required this.samples,
    this.generatedAt,
    this.width,
    this.height,
  });

  final String key;
  final String name;
  final List<FingerprintSample> samples;
  final DateTime? generatedAt;
  final double? width;
  final double? height;

  String get displayName {
    final count = samples.length;
    final dateLabel =
        generatedAt != null
            ? ' ï¿½ ${generatedAt!.toLocal().toString().split('.').first}'
            : '';
    return '$name ($count huellas)$dateLabel';
  }
}








