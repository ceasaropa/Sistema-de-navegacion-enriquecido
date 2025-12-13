part of 'map_screen.dart';

extension _MapView on _MapScreenState {
  List<POI> _getVisiblePOIs() {
    try {
      // Preview POIs near current route if it exists
      if (!_navigationMode && _routePOIs.isNotEmpty) {
        return _routePOIs;
      }

      // If navigation mode: show POIs near current position
      if (_navigationMode) {
        if (_currentPosition == null) return [];
        return [
          ...pointsOfInterest,
          ..._userPOIs,
        ].where(_isPOINearUser).toList();
      }
      return _routePOIs;
    } catch (e) {
      debugPrint('Error getting visible POIs: $e');
      return [];
    }
  }

  bool _isPOINearUser(POI poi) {
    try {
      if (_currentPosition == null) return false;
      final poiLatLng = gridToLatLng(Node(row: poi.cell.x, col: poi.cell.y));

      // Primary check: grid distance (more stable with our 10cm cells)
      try {
        final userCell = latLngToGrid(_currentPosition!);
        final cellDistance = _calculateGridDistance(
          userCell,
          Point<int>(poi.cell.x, poi.cell.y),
        );
        if (cellDistance <= _MapScreenState._poiVisibilityRadiusCells) {
          return true;
        }
      } catch (e) {
        debugPrint('Grid distance calc failed, falling back to meters: $e');
      }

      // Fallback: geodesic distance in meters
      final distanceCalc = Distance();
      final distanceMeters = distanceCalc.as(
        LengthUnit.Meter,
        _currentPosition!,
        poiLatLng,
      );
      return distanceMeters <= _MapScreenState._poiVisibilityRadiusMeters;
    } catch (e) {
      debugPrint('Error calculating POI distance: $e');
      return false;
    }
  }

  Widget _buildSafeFlutterMap() {
    // Check if initialization failed
    if (_mapInitializationFailed ||
        !_initContext.hasMinimalRequirements ||
        !_gridConverterReady) {
      return _buildInitializationErrorUI();
    }

    try {
      final map = FlutterMap(
        mapController: _mapController,
        options: MapOptions(
          initialCenter: LatLng(
            (startBounds.latitude + endBounds.latitude) / 2,
            (startBounds.longitude + endBounds.longitude) / 2,
          ),
          initialZoom: 21,
          minZoom: 15,
          maxZoom: 25, // Increased from 22 to 25 for more zoom
          interactionOptions: const InteractionOptions(
            flags: InteractiveFlag.all,
          ),
          onTap: (tapPosition, latlng) {
            try {
              debugPrint('=== MAP TAP EVENT ===');
              debugPrint('Tap position: $latlng');
              debugPrint('Selecting start: $selectingStart');
              debugPrint('Current start point: $startPoint');
              debugPrint('Current goal point: $goalPoint');

              if (_isAddingObstacleMode) {
                _addObstacleAtLatLng(latlng);
                return;
              }

              if (_isAddingPOIMode) {
                _handleAddPOITap(latlng);
                return;
              }

              if (selectingStart) {
                final snapped = _nearestWalkableLatLng(latlng);
                if (snapped == null) {
                  _showUserMessage(
                    'No se encontr¢ celda libre cerca',
                    Colors.red,
                  );
                  return;
                }
                setState(() {
                  startPoint = snapped;
                  selectingStart = false;
                  _currentPosition = latlng;
                  path = [];
                  _primaryRoute = [];
                  _recalculatedRoute = [];
                  _isRecalculationPending = false;
                  _lastDistanceToGoalMeters = null;
                });
              } else {
                final snapped = _nearestWalkableLatLng(latlng);
                if (snapped == null) {
                  _showUserMessage(
                    'No se encontr¢ celda libre cerca',
                    Colors.red,
                  );
                  return;
                }
                setState(() {
                  goalPoint = snapped;
                  selectingStart = true;
                  path = [];
                  _primaryRoute = [];
                  _recalculatedRoute = [];
                  _isRecalculationPending = false;
                  _lastDistanceToGoalMeters = null;
                });

                if (startPoint != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    calculatePath();
                  });
                }
              }
            } catch (e) {
              debugPrint('Error handling map tap: $e');
            }
          },
          onLongPress: (tapPosition, latlng) {},
        ),
        children: [
          if (_shouldShowMapImage())
            OverlayImageLayer(
              overlayImages: [
                OverlayImage(
                  bounds: LatLngBounds(startBounds, endBounds),
                  opacity: 1.0,
                  imageProvider: const AssetImage(kMapAssetPath),
                  gaplessPlayback: true,
                ),
              ],
            ),
          if (_initContext.gridInitialized)
            RepaintBoundary(
              child: PolygonLayer(polygons: _buildSafePolygons()),
            ),
          RepaintBoundary(
            child: PolylineLayer(
              polylineCulling: true,
              polylines: _buildSafePolylines(),
            ),
          ),
          if (_initContext.poisLoaded)
            RepaintBoundary(
              child: MarkerLayer(
                markers:
                    _getVisiblePOIs()
                        .map((poi) {
                          try {
                            final node = grid[poi.cell.x][poi.cell.y];
                            final latlng = gridToLatLng(node);
                            return Marker(
                              point: latlng,
                              width: 40,
                              height: 40,
                              child: GestureDetector(
                                onTap: () => _showPOIDialog(poi),
                                child: RepaintBoundary(
                                  child:
                                      _poiPulseAnimation != null &&
                                              _poiPulseController != null
                                          ? ScaleTransition(
                                            scale: _poiPulseAnimation!,
                                            child: Icon(
                                              _iconForPOI(poi),
                                              color: _iconColorForPOI(poi),
                                              size: 28,
                                            ),
                                          )
                                          : Icon(
                                            _iconForPOI(poi),
                                            color: _iconColorForPOI(poi),
                                            size: 28,
                                          ),
                                ),
                              ),
                            );
                          } catch (e) {
                            debugPrint(
                              'Error creating POI marker for ${poi.name}: $e',
                            );
                            return Marker(
                              point: const LatLng(0, 0),
                              width: 0,
                              height: 0,
                              child: const SizedBox.shrink(),
                            );
                          }
                        })
                        .where((m) => m.width > 0)
                        .toList(),
              ),
            ),
          RepaintBoundary(child: MarkerLayer(markers: _buildSafeMarkers())),
          RepaintBoundary(
            child: MarkerLayer(markers: _buildFingerprintMarkers()),
          ),
          if (_globalSensorManager?.isRunning == true)
            RepaintBoundary(child: _buildArrowLayer()),
        ],
      );

      return map;
    } catch (e) {
      debugPrint('Error building FlutterMap: $e');
      _initContext.addError('FlutterMap build failed: $e');
      return _buildMapErrorUI(e.toString());
    }
  }

  Widget _buildInitializationErrorUI() {
    return Container(
      color: Colors.grey[100],
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.warning, size: 72, color: Colors.orange),
              SizedBox(height: 24),
              Text(
                'Map Initialization Failed',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: Colors.black87,
                ),
                textAlign: TextAlign.center,
              ),
              SizedBox(height: 16),
              Container(
                padding: EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey[300]!),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Status:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 8),
                    Text(_initContext.statusSummary),
                    if (_initContext.errors.isNotEmpty) ...[
                      SizedBox(height: 12),
                      Text(
                        'Recent Errors:',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.red,
                        ),
                      ),
                      SizedBox(height: 4),
                      ...(_initContext.errors
                          .take(3)
                          .map(
                            (error) => Padding(
                              padding: EdgeInsets.only(bottom: 4),
                              child: Text(
                                error,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: Colors.red[700],
                                ),
                              ),
                            ),
                          )),
                    ],
                  ],
                ),
              ),
              SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ElevatedButton.icon(
                    onPressed: _retryInitialization,
                    icon: Icon(Icons.refresh),
                    label: Text('Retry'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMapErrorUI(String error) {
    return Container(
      color: Colors.grey[300],
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error, size: 64, color: Colors.red),
            SizedBox(height: 16),
            Text(
              'Map Rendering Failed',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            SizedBox(height: 8),
            Text(
              'Technical Issue: $error',
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: 16),
            ElevatedButton(
              onPressed: _retryInitialization,
              child: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}
// ignore_for_file: invalid_use_of_protected_member
