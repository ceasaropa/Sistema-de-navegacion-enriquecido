part of 'map_screen.dart';

extension _WifiFingerprinting on _MapScreenState {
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
      if (!_isAutoWifiScanning && dist <= _MapScreenState._autoScanStartMeters) {
        _isAutoWifiScanning = true;
        await _startQuickMonitoring();
        debugPrint('Auto WiFi scan START (dist=${dist.toStringAsFixed(2)} m)');
      } else if (_isAutoWifiScanning && dist > _MapScreenState._autoScanStopMeters) {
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
}
// ignore_for_file: invalid_use_of_protected_member
