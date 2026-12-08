class DetectionResult {
  final String label;
  final double confidence;
  final double left;
  final double top;
  final double right;
  final double bottom;

  const DetectionResult({
    required this.label,
    required this.confidence,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  int get value {
    final match = RegExp(r'_(\d+)$').firstMatch(label);
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  bool get isBill => label.startsWith('billete');

  String get readableName {
    return '${isBill ? "Billete" : "Moneda"} de $value pesos';
  }
}
