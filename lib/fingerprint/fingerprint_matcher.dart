import 'dart:math' as math;
import 'fingerprint_sample.dart';

class FingerprintMatcherResult {
  const FingerprintMatcherResult({
    required this.best,
    required this.distance,
  });
  final FingerprintSample best;
  final double distance;
}

class FingerprintMatcher {
  /// Returns the closest sample by Euclidean distance in RSSI space.
  /// current: map of BSSID -> RSSI (dBm)
  FingerprintMatcherResult? match(
    Map<String, int> current,
    List<FingerprintSample> samples,
  ) {
    if (samples.isEmpty) return null;
    FingerprintSample? bestSample;
    double bestDistance = double.infinity;

    for (final sample in samples) {
      final d = _euclideanRssiDistance(current, sample.rssiByBssid);
      if (d < bestDistance) {
        bestDistance = d;
        bestSample = sample;
      }
    }

    if (bestSample == null) return null;
    return FingerprintMatcherResult(best: bestSample, distance: bestDistance);
  }

  double _euclideanRssiDistance(
    Map<String, int> a,
    Map<String, int> b,
  ) {
    // Only compare common BSSID; lack of overlap means discard (infinite distance).
    final keys = a.keys.toSet().intersection(b.keys.toSet());
    if (keys.isEmpty) return double.infinity;

    double sumSq = 0;
    for (final k in keys) {
      final va = a[k];
      final vb = b[k];
      if (va == null || vb == null) continue;
      final diff = (va - vb).toDouble();
      sumSq += diff * diff;
    }
    return sumSq == 0 ? 0 : math.sqrt(sumSq);
  }
}
