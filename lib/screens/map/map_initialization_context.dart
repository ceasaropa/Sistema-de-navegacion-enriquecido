import 'package:flutter/foundation.dart';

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
