import '../../fingerprint/fingerprint_sample.dart';

class DatasetInfo {
  const DatasetInfo({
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
            ? ' ú ${generatedAt!.toLocal().toString().split('.').first}'
            : '';
    return '$name ($count huellas)$dateLabel';
  }
}
