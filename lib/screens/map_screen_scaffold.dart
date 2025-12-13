part of 'map_screen.dart';

extension _MapScaffold on _MapScreenState {
  Widget _buildMapScaffold(BuildContext context) {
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
          Positioned(
            top: topInset + 12,
            left: 12,
            right: 12,
            child: _buildTopStatBar(),
          ),
          if (_showPoiSearch)
            Positioned(
              top: topInset + 70,
              right: 8,
              child: _buildPoiSearchPanel(context),
            ),
          Positioned(
            top: topInset + 56,
            left: 12,
            child: _buildRouteStatusCard(),
          ),
          Positioned(
            left: 8,
            bottom: 70,
            child: _buildControlColumn(context),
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
            _primaryRoute = [];
            _recalculatedRoute = [];
            _lastDistanceToGoalMeters = null;
            _isAddingPOIMode = false;
            _isAddingObstacleMode = false;
            selectingStart = true;
            visitedCells.clear();
            _walkTrail.clear();
            _rawTrail.clear();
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
                      Text('Analisis', style: TextStyle(fontSize: 10)),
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

  Widget _buildControlColumn(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _decoratedIconButton(
          icon: _globalSensorManager?.isRunning == true
              ? Icons.stop_circle
              : Icons.play_circle_filled,
          color: _globalSensorManager?.isRunning == true
              ? Colors.red
              : Colors.green,
          tooltip: _globalSensorManager?.isRunning == true
              ? 'Detener sensores'
              : 'Iniciar sensores',
          onPressed: _toggleSensors,
        ),
        const SizedBox(height: 8),
        _buildNearestFingerprintBadge(),
        const SizedBox(height: 8),
        _decoratedIconButton(
          icon: Icons.dataset,
          color: _selectedDatasetKey == kMemoryDatasetKey
              ? Colors.orange
              : Colors.blue,
          tooltip: 'Seleccionar dataset de huellas',
          onPressed: () {
            showDialog(
              context: context,
              builder: (context) {
                return AlertDialog(
                  title: const Text(
                    'Seleccionar Dataset',
                    style: TextStyle(fontSize: 16),
                  ),
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                  content: SizedBox(
                    width: 280,
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.memory,
                            color: _selectedDatasetKey == kMemoryDatasetKey
                                ? Colors.orange
                                : Colors.grey,
                            size: 20,
                          ),
                          title: Text(
                            'Memoria (${_fingerprintRepository.samples.length})',
                            style: const TextStyle(fontSize: 13),
                          ),
                          selected: _selectedDatasetKey == kMemoryDatasetKey,
                          selectedTileColor: Colors.orange.withValues(alpha: 0.1),
                          onTap: () {
                            _onDatasetSelected(kMemoryDatasetKey);
                            Navigator.pop(context);
                          },
                        ),
                        const Divider(height: 1),
                        ..._datasets.map((dataset) {
                          final isSelected =
                              _selectedDatasetKey == dataset.key;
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
                            selectedTileColor:
                                Colors.blue.withValues(alpha: 0.1),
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
        ),
        const SizedBox(height: 8),
        _decoratedIconButton(
          icon: Icons.my_location,
          color: Colors.blueGrey,
          tooltip: 'Usar inicio/fin de ruta como inicio/fin PDR',
          onPressed: _applyPdrStartEndFromRoute,
        ),
        const SizedBox(height: 8),
        _decoratedIconButton(
          icon: Icons.file_open,
          color: Colors.indigo,
          tooltip: 'Cargar route export',
          onPressed: _openRouteExportPicker,
        ),
        const SizedBox(height: 8),
        _decoratedIconButton(
          icon: _isAddingObstacleMode ? Icons.shield : Icons.shield_outlined,
          color: _isAddingObstacleMode ? Colors.orange : Colors.brown,
          tooltip: _isAddingObstacleMode
              ? 'Modo obstaculos activo'
              : 'Agregar obstaculo',
          onPressed: () {
            setState(() {
              _isAddingObstacleMode = !_isAddingObstacleMode;
              _isAddingPOIMode = false;
            });
            _showUserMessage(
              _isAddingObstacleMode
                  ? 'Modo obstaculos activo'
                  : 'Modo obstaculos desactivado',
              _isAddingObstacleMode ? Colors.orange : Colors.grey,
            );
          },
        ),
        const SizedBox(height: 8),
        Tooltip(
          message: 'Usar huella como origen',
          child: OutlinedButton(
            onPressed:
                _navigationMode || _isSelectingKnnOrigin ? null : _startRouteFromKnn,
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.teal.shade800,
              side: BorderSide(color: Colors.teal.shade200),
              padding: const EdgeInsets.all(10),
              minimumSize: const Size(44, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: _isSelectingKnnOrigin
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.teal,
                    ),
                  )
                : const Icon(Icons.fingerprint, size: 18, color: Colors.teal),
          ),
        ),
        const SizedBox(height: 10),
        Tooltip(
          message: _showFingerprintMarkers
              ? 'Ocultar huellas en mapa'
              : 'Mostrar huellas en mapa',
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
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: Icon(
              _showFingerprintMarkers ? Icons.visibility_off : Icons.visibility,
              size: 18,
              color: Colors.blueGrey.shade700,
            ),
          ),
        ),
      ],
    );
  }
  Widget _decoratedIconButton({
    required IconData icon,
    required Color color,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return Container(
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
        onPressed: onPressed,
        icon: Icon(icon, size: 22, color: color),
        tooltip: tooltip,
      ),
    );
  }

  Widget _buildNearestFingerprintBadge() {
    String knnText;
    if (_matcherResult != null && _knnLatLng != null) {
      final distanceLabel =
          _knnDistance != null ? _knnDistance!.toStringAsFixed(1) : 'N/A';
      knnText = 'Huella mas cercana: $distanceLabel';
    } else if (_activeSamples.isNotEmpty) {
      knnText = 'Huella mas cercana: sin fijar';
    } else {
      knnText = 'Huella mas cercana: N/A';
    }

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
          Flexible(
            child: Text(
              knnText,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPoiSearchPanel(BuildContext context) {
    return Container(
      width: 220,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.5,
      ),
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
          Padding(
            padding: const EdgeInsets.all(8),
            child: TextField(
              decoration: InputDecoration(
                hintText: 'Buscar...',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: Colors.grey.shade300),
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
          Flexible(child: _buildPOIList()),
        ],
      ),
    );
  }

  void _toggleSensors() {
    if (_globalSensorManager == null) {
      _showUserMessage('Sensores no disponibles', Colors.red);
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
      final initialHeading =
          _globalSensorManager?.adjustedHeading ?? _globalSensorManager?.heading ?? 0.0;
      if (startPoint != null) {
        _arrowStartPosition = startPoint;
      } else {
        _arrowStartPosition = LatLng(
          (startBounds.latitude + endBounds.latitude) / 2,
          (startBounds.longitude + endBounds.longitude) / 2,
        );
      }
      _globalSensorManager!.resetData();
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
          const SizedBox(width: 8),
          _buildInfoChip(
            Icons.wifi,
            _knnDistance != null ? '${_knnDistance!.toStringAsFixed(1)}m' : 'N/A',
            _knnDistance != null ? Colors.teal : Colors.grey,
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
          Icon(
            hasStart ? Icons.flag : Icons.flag_outlined,
            size: 14,
            color: hasStart ? Colors.green : Colors.grey,
          ),
          const SizedBox(width: 3),
          const Text('->', style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(width: 3),
          Icon(
            hasGoal ? Icons.location_on : Icons.location_on_outlined,
            size: 14,
            color: hasGoal ? Colors.red : Colors.grey,
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(
              color: hasRoute
                  ? Colors.green.withValues(alpha: 0.1)
                  : Colors.grey.withValues(alpha: 0.1),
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
          Icon(Icons.directions_walk, size: 12, color: Colors.blue),
          const SizedBox(width: 3),
          Text(
            '$_stepCount',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),
          Icon(Icons.straighten, size: 12, color: Colors.purple),
          const SizedBox(width: 3),
          Text(
            '${_distanceMeters.toStringAsFixed(1)}m',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),
          Icon(Icons.wifi,
              size: 12,
              color: _knnDistance != null ? Colors.green : Colors.grey),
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
    final allPOIs = [...pointsOfInterest, ..._userPOIs];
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
          _poiSearchQuery.isEmpty
              ? 'No hay POIs disponibles'
              : 'No se encontraron POIs',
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
        final iconData = kPoiIconOptions[poi.iconKey] ?? Icons.place;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () {
                if (_gridConverterReady) {
                  final poiLatLng =
                      gridToLatLng(Node(row: poi.cell.x, col: poi.cell.y));
                  setState(() {
                    goalPoint = poiLatLng;
                    _showPoiSearch = false;
                    _poiSearchQuery = '';
                  });

                  _showUserMessage('Destino: ${poi.name}', Colors.green.shade600);
                }
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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

  Widget _buildRouteControls() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _toggleChip(
          icon: Icons.timeline,
          label: _showWalkTrail ? 'Ocultar traza' : 'Mostrar traza',
          active: _showWalkTrail,
          onTap: () {
            setState(() {
              _showWalkTrail = !_showWalkTrail;
            });
          },
        ),
        _toggleChip(
          icon: Icons.wifi_tethering,
          label: _showFingerprintMarkers ? 'Ocultar huellas' : 'Mostrar huellas',
          active: _showFingerprintMarkers,
          onTap: () {
            setState(() {
              _showFingerprintMarkers = !_showFingerprintMarkers;
            });
          },
        ),
        _toggleChip(
          icon: Icons.near_me,
          label: _navigationMode ? 'Detener nav.' : 'Iniciar nav.',
          active: _navigationMode,
          onTap: () {
            if (_navigationMode) {
              _globalSensorManager?.stopSensors();
              setState(() => _navigationMode = false);
            } else {
              _globalSensorManager?.startSensors();
              setState(() => _navigationMode = true);
            }
          },
        ),
      ],
    );
  }

  Widget _toggleChip({
    required IconData icon,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: active ? Colors.blue.shade50 : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? Colors.blue.shade300 : Colors.grey.shade300,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: active ? Colors.blue : Colors.grey),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: active ? Colors.blue.shade700 : Colors.grey.shade700,
              ),
            ),
          ],
        ),
      ),
    );
  }
  void _applyPdrStartEndFromRoute() {
    if (startPoint == null || goalPoint == null) {
      _showUserMessage('Define inicio y fin de la ruta primero', Colors.orange);
      return;
    }

    _arrowStartPosition = startPoint;
    _currentPosition = startPoint;
    _walkTrail.clear();
    _rawTrail.clear();
    visitedCells.clear();

    setState(() {});
    _showUserMessage('PDR reiniciado con inicio/fin seleccionados', Colors.blue);
  }

}
// ignore_for_file: invalid_use_of_protected_member, unused_element
