import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;

const String kMapAssetPath = 'assets/planta1.png';
// Imagen calibrada a 39.51 px por metro
const double kPixelsPerMeter = 39.51;
// Norte del plano (grados)
const double kMapNorthDegrees = 0;

Future<ui.Image> loadUiImage(String assetPath) async {
  final data = await rootBundle.load(assetPath);
  final bytes = data.buffer.asUint8List();
  final codec = await ui.instantiateImageCodec(bytes);
  final frame = await codec.getNextFrame();
  return frame.image;
}
