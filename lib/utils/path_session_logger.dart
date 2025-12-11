import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path_provider/path_provider.dart';

/// Records user vs. route samples and exports them as JSON for offline analysis.
class PathSessionLogger {
  final List<PathSample> samples = [];
  int stepCount = 0;
  double totalDistanceUser = 0.0;
  double totalDistanceRef = 0.0;

  void addSample({
    required double userX,
    required double userY,
    required double routeX,
    required double routeY,
    required double errorM,
    double? headingDeg,
    double? accuracy,
    double? userLat,
    double? userLng,
    double? routeLat,
    double? routeLng,
  }) {
    samples.add(
      PathSample(
        userX: userX,
        userY: userY,
        routeX: routeX,
        routeY: routeY,
        errorM: errorM,
        headingDeg: headingDeg,
        accuracy: accuracy,
        userLat: userLat,
        userLng: userLng,
        routeLat: routeLat,
        routeLng: routeLng,
      ),
    );
  }

  Map<String, dynamic> toJson() {
    final mse = samples.isEmpty
        ? 0.0
        : samples
                .map((s) => s.errorM * s.errorM)
                .fold<double>(0.0, (a, b) => a + b) /
            samples.length;
    final rmse = samples.isEmpty ? 0.0 : math.sqrt(mse);

    return {
      'session_id': DateTime.now().toUtc().toIso8601String(),
      'projection': 'local_meters',
      'samples': samples.map((s) => s.toJson()).toList(),
      'metrics': {
        'step_count': stepCount,
        'total_distance_user_m': totalDistanceUser,
        'total_distance_ref_m': totalDistanceRef,
        'rmse_m': rmse,
      },
    };
  }

  Future<File> saveToFile() async {
    final dir = await getApplicationDocumentsDirectory();
    final file = File(
      '${dir.path}/session_${DateTime.now().millisecondsSinceEpoch}.json',
    );
    await file.writeAsString(jsonEncode(toJson()));
    return file;
  }
}

class PathSample {
  PathSample({
    required this.userX,
    required this.userY,
    required this.routeX,
    required this.routeY,
    required this.errorM,
    this.headingDeg,
    this.accuracy,
    this.userLat,
    this.userLng,
    this.routeLat,
    this.routeLng,
  });

  final double userX; // User position (meters, local frame)
  final double userY;
  final double routeX; // Nearest route position (meters, local frame)
  final double routeY;
  final double errorM; // Euclidean error in meters
  final double? headingDeg;
  final double? accuracy;
  final double? userLat;
  final double? userLng;
  final double? routeLat;
  final double? routeLng;

  Map<String, dynamic> toJson() {
    return {
      'user_x': userX,
      'user_y': userY,
      'route_x': routeX,
      'route_y': routeY,
      'error_m': errorM,
      if (headingDeg != null) 'heading_deg': headingDeg,
      if (accuracy != null) 'accuracy': accuracy,
      if (userLat != null) 'user_lat': userLat,
      if (userLng != null) 'user_lng': userLng,
      if (routeLat != null) 'route_lat': routeLat,
      if (routeLng != null) 'route_lng': routeLng,
    };
  }
}
