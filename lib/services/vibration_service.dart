import 'package:vibration/vibration.dart';

class VibrationService {
  Future<void> success() async {
    if (await Vibration.hasVibrator()) {
      Vibration.vibrate(duration: 100);
    }
  }

  Future<void> warning() async {
    if (await Vibration.hasVibrator()) {
      Vibration.vibrate(
        pattern: [0, 150, 100, 150],
      );
    }
  }
}
