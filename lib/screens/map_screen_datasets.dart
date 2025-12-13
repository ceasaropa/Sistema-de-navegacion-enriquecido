part of 'map_screen.dart';

extension _MapDatasets on _MapScreenState {
  // ========== Dataset Management Methods ==========

  /// Load available fingerprint datasets from device storage
  Future<void> _loadDatasets() async {
    try {
      final entries = await FingerprintDatasetLoader.loadDatasets(
        assetKey: kAssetDatasetKey,
        assetPath: kAssetDatasetPath,
        assetName: kAssetDatasetName,
      );
      if (!mounted) return;
      setState(() {
        _datasets = entries;
      });
      final preferredKey =
          entries.any((e) => e.key == kAssetDatasetKey) ? kAssetDatasetKey : kMemoryDatasetKey;
      if (_selectedDatasetKey != preferredKey || _activeSamples.isEmpty) {
        _onDatasetSelected(preferredKey);
      }
    } catch (error) {
      debugPrint('No se pudieron cargar datasets guardados: $error');
    }
  }

  /// Switch to a different fingerprint dataset
  void _onDatasetSelected(String key) {
    if (key == _selectedDatasetKey && key != kMemoryDatasetKey) {
      return;
    }

    List<FingerprintSample> samples;
    String status;

    if (key == kMemoryDatasetKey) {
      samples = List<FingerprintSample>.from(_fingerprintRepository.samples);
      status = 'Usando huellas en memoria (${samples.length}).';
    } else {
      DatasetInfo dataset;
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
}
// ignore_for_file: invalid_use_of_protected_member
