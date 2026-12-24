import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/features/auth/auth_utils.dart';

void main() {
  // Computed independently (Python) from the web wallet's algorithm: an
  // email and password must always lead to the same key.
  test('emailPasswordSeed is stable', () {
    expect(
      emailPasswordSeed('user@example.com', 'Pass1234'),
      '6e47d85b1b4ff0bfc88d8eda87a2e824bee7de727704fd5f517992eb18d95f04',
    );
  });
}
