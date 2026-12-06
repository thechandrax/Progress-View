import 'dart:typed_data';
import 'package:crypto/crypto.dart';

class TotpGenerator {
  static const String _base32Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';

  static Uint8List _base32Decode(String input) {
    final clean = input.replaceAll('=', '').replaceAll(' ', '').toUpperCase();
    var buffer = 0;
    var bitsLeft = 0;
    final output = <int>[];

    for (var i = 0; i < clean.length; i++) {
      final val = _base32Chars.indexOf(clean[i]);
      if (val == -1) continue;

      buffer = (buffer << 5) | val;
      bitsLeft += 5;

      if (bitsLeft >= 8) {
        bitsLeft -= 8;
        output.add((buffer >> bitsLeft) & 0xFF);
      }
    }

    return Uint8List.fromList(output);
  }

  /// Generates a standard 6-digit TOTP code (RFC 6238, 30s interval)
  static String generate(String secret, {DateTime? time}) {
    final keyBytes = _base32Decode(secret);
    final now = time ?? DateTime.now();
    final timeStep = (now.millisecondsSinceEpoch ~/ 1000) ~/ 30;

    // 8-byte big-endian time buffer
    final timeBytes = Uint8List(8);
    var tempTime = timeStep;
    for (var i = 7; i >= 0; i--) {
      timeBytes[i] = tempTime & 0xFF;
      tempTime = tempTime >> 8;
    }

    // Compute HMAC-SHA1
    final hmac = Hmac(sha1, keyBytes);
    final hash = hmac.convert(timeBytes).bytes;

    // Dynamic truncation
    final offset = hash[hash.length - 1] & 0x0F;
    final binaryCode = ((hash[offset] & 0x7F) << 24) |
        ((hash[offset + 1] & 0xFF) << 16) |
        ((hash[offset + 2] & 0xFF) << 8) |
        (hash[offset + 3] & 0xFF);

    final otp = binaryCode % 1000000;
    return otp.toString().padLeft(6, '0');
  }
}
