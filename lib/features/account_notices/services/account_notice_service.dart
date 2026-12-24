import '../../../core/env.dart';
import '../../../core/services/base_service.dart';
import '../models/account_notice.dart';

/// Asks the account notices API which of the given addresses carry a notice.
class AccountNoticeService extends BaseService {
  /// The API takes at most this many addresses per call.
  static const maxAddressesPerCall = 20;

  static const timeoutMs = 5000;

  /// [hostOverride] is for tests; the app always uses
  /// [Env.accountNoticesBaseUrl].
  AccountNoticeService({String? hostOverride})
      : super(hostOverride: hostOverride ?? Env.accountNoticesBaseUrl);

  /// Results for every address the API answered for: a notice, or null for
  /// no notice. A batch that fails (network error, timeout, bad payload) is
  /// left out, so its addresses read as "no notice": the check fails open.
  Future<Map<String, AccountNotice?>> check(List<String> addresses) async {
    final results = <String, AccountNotice?>{};
    for (final batch in chunkAddresses(addresses)) {
      try {
        final response = await getJson(
          '/v1/check',
          params: {'addresses': batch.join(',')},
          cleanPath: false,
          timeout: timeoutMs,
        );
        results.addAll(parseResults(response, batch));
      } catch (e) {
        print('Account notice check skipped for ${batch.length} address(es): $e');
      }
    }
    return results;
  }

  static List<List<String>> chunkAddresses(List<String> addresses) {
    final batches = <List<String>>[];
    for (var i = 0; i < addresses.length; i += maxAddressesPerCall) {
      final end = (i + maxAddressesPerCall).clamp(0, addresses.length);
      batches.add(addresses.sublist(i, end));
    }
    return batches;
  }

  /// Reads the `results` map, keeping only the addresses that were asked
  /// about. Throws [FormatException] when `results` is missing.
  static Map<String, AccountNotice?> parseResults(
    Map<String, dynamic> response,
    List<String> asked,
  ) {
    final results = response['results'];
    if (results is! Map) {
      throw const FormatException('account notice response has no results map');
    }
    return {
      for (final address in asked)
        if (results.containsKey(address))
          address: AccountNotice.fromJson(address, results[address]),
    };
  }
}
