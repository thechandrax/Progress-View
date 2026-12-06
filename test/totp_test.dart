import 'package:flutter_test/flutter_test.dart';
import 'package:stock_tracker/core/security/totp_generator.dart';

void main() {
  test('TOTP generates 6-digit code for secret', () {
    final code = TotpGenerator.generate('P7HUOXRDLEXJMXXRYDMXFBOB6I');
    expect(code.length, 6);
    expect(int.tryParse(code), isNotNull);
  });
}
