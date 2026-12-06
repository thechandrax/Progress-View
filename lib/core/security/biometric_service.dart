import 'package:local_auth/local_auth.dart';

class BiometricService {
  final LocalAuthentication _auth = LocalAuthentication();

  Future<bool> isBiometricsAvailable() async {
    try {
      final canCheck = await _auth.canCheckBiometrics;
      final isDeviceSupported = await _auth.isDeviceSupported();
      return canCheck || isDeviceSupported;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticate() async {
    try {
      final available = await isBiometricsAvailable();
      if (!available) return true; // If device has no biometrics, allow pass

      return await _auth.authenticate(
        localizedReason: 'Authenticate to access your AlphaTrack Portfolio',
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      return true; // Graceful fallback
    }
  }
}
