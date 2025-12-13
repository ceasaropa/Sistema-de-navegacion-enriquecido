import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../../fingerprint/fingerprint_sample.dart';
import 'dataset_info.dart';

/// Helper to read fingerprint datasets persisted in device storage.
class FingerprintDatasetLoader {
  static Future<List<DatasetInfo>> loadDatasets({
    String? assetKey,
    String? assetPath,
    String? assetName,
  }) async {
    final directory = await getApplicationDocumentsDirectory();
    final entries = <DatasetInfo>[];

    // Load embedded asset dataset first (optional)
    if (assetKey != null && assetPath != null && assetName != null) {
      final embedded = await _loadEmbeddedDataset(
        key: assetKey,
        path: assetPath,
        name: assetName,
      );
      if (embedded != null) {
        entries.add(embedded);
      }
    }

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

    return entries;
  }

  static Future<DatasetInfo?> _parseDataset(File file) async {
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
    return DatasetInfo(
      key: file.path,
      name: name,
      samples: samples,
      generatedAt: generatedAt,
      width: width,
      height: height,
    );
  }

  static Future<DatasetInfo?> _loadEmbeddedDataset({
    required String key,
    required String path,
    required String name,
  }) async {
    try {
      String raw;
      try {
        raw = await rootBundle.loadString(path);
      } catch (_) {
        // Fallback when running outside bundled app (dev/desktop)
        final file = File(path);
        if (!await file.exists()) return null;
        raw = await file.readAsString();
      }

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
              item.map((k, v) => MapEntry(k.toString(), v)),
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

      return DatasetInfo(
        key: key,
        name: name,
        samples: samples,
        generatedAt: generatedAt,
        width: width,
        height: height,
      );
    } catch (_) {
      return null;
    }
  }
}
