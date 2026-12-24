import 'package:flutter/foundation.dart';

import 'models/account_notice.dart';

/// Debug and profile builds only: flags addresses locally so the notice UI
/// can be exercised without the API.
///
///   --dart-define=ACCOUNT_NOTICE_TEST_ADDRESSES=addr1,addr2:low,addr3:high:migrated
///
/// Each entry is `address[:level[:status]]` (defaults high, active); `*`
/// matches every checked address. While set, the API is not called. In a
/// release build the value is the empty string, so the override is inert.
class AccountNoticeDevOverride {
  AccountNoticeDevOverride._();

  static const String _raw = kReleaseMode
      ? ''
      : String.fromEnvironment('ACCOUNT_NOTICE_TEST_ADDRESSES');

  static bool get isEnabled => _raw.isNotEmpty;

  /// The results the override gives for [addresses], in the same shape as
  /// the API's answer.
  static Map<String, AccountNotice?> resultsFor(List<String> addresses) =>
      parse(_raw, addresses);

  @visibleForTesting
  static Map<String, AccountNotice?> parse(String raw, List<String> addresses) {
    final entries = <String, List<String>>{};
    for (final entry in raw.split(',')) {
      final parts = entry.trim().split(':');
      if (parts.first.isEmpty) continue;
      entries[parts.first] = parts.sublist(1);
    }

    final results = <String, AccountNotice?>{};
    for (final address in addresses) {
      final spec = entries[address] ?? entries['*'];
      if (spec == null) {
        results[address] = null;
        continue;
      }
      results[address] = AccountNotice.fromJson(address, {
        'level': spec.isNotEmpty ? spec[0] : 'high',
        'status': spec.length > 1 ? spec[1] : 'active',
      });
    }
    return results;
  }
}
