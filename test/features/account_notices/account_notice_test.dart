import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/core/services/base_service.dart';
import 'package:rbx_wallet/features/account_notices/account_notice_dev_override.dart';
import 'package:rbx_wallet/features/account_notices/models/account_notice.dart';
import 'package:rbx_wallet/features/account_notices/providers/account_notice_provider.dart';
import 'package:rbx_wallet/features/account_notices/services/account_notice_service.dart';

/// Answers each check with a notice for every address in [flagged], or fails
/// when [fail] is set.
class _NoticeApi implements HttpClientAdapter {
  final Map<String, Map<String, String>> flagged;
  final List<RequestOptions> requests = [];
  bool fail = false;
  bool malformed = false;

  _NoticeApi([this.flagged = const {}]);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    if (fail) {
      throw DioException.connectionTimeout(timeout: const Duration(seconds: 5), requestOptions: options);
    }
    final asked = (options.queryParameters['addresses'] as String).split(',');
    final body = malformed
        ? {'unexpected': true}
        : {
            'results': {for (final a in asked) a: flagged[a]},
          };
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    });
  }

  @override
  void close({bool force = false}) {}
}

class _MemoryRemindLater implements AccountNoticeRemindLaterStore {
  Map<String, int> value = {};

  @override
  Map<String, int> read() => Map.of(value);

  @override
  void write(Map<String, int> value) => this.value = Map.of(value);
}

const _high = {'level': 'high', 'status': 'active'};
const _medium = {'level': 'medium', 'status': 'active'};
const _low = {'level': 'low', 'status': 'active'};
const _retired = {'level': 'high', 'status': 'migrated'};

List<String> _addresses(int count) => [for (var i = 0; i < count; i++) 'xAddr$i'];

void main() {
  late _NoticeApi api;
  late _MemoryRemindLater remindLater;
  final service = AccountNoticeService(hostOverride: 'https://notices.test');

  AccountNoticeNotifier notifier({required bool isWeb, DateTime? sessionStartedAt}) => AccountNoticeNotifier(
        fetcher: service.check,
        isWeb: isWeb,
        remindLaterStore: remindLater,
        sessionStartedAt: sessionStartedAt,
      );

  setUp(() {
    remindLater = _MemoryRemindLater();
    BaseService.suppressErrors = true;
  });

  tearDown(() {
    BaseService.httpClientAdapterOverride = null;
  });

  void useApi(_NoticeApi adapter) {
    api = adapter;
    BaseService.httpClientAdapterOverride = adapter;
  }

  group('AccountNoticeService', () {
    test('calls /v1/check with comma-separated addresses and a 5 s timeout', () async {
      useApi(_NoticeApi({'xA': _high}));
      final results = await service.check(['xA', 'xB']);

      final request = api.requests.single;
      expect(request.uri.path, '/v1/check');
      expect(request.queryParameters['addresses'], 'xA,xB');
      expect(request.connectTimeout, const Duration(seconds: 5));
      expect(request.receiveTimeout, const Duration(seconds: 5));
      expect(results['xA'], const AccountNotice(address: 'xA', level: AccountNoticeLevel.high, status: AccountNoticeStatus.active));
      expect(results.containsKey('xB'), isTrue);
      expect(results['xB'], isNull);
    });

    test('asks about at most 20 addresses per call', () async {
      useApi(_NoticeApi({'xAddr44': _high}));
      final results = await service.check(_addresses(45));

      expect(api.requests.map((r) => (r.queryParameters['addresses'] as String).split(',').length), [20, 20, 5]);
      expect(results.length, 45);
      expect(results['xAddr44']?.level, AccountNoticeLevel.high);
    });

    test('fails open on a network error or timeout', () async {
      useApi(_NoticeApi({'xA': _high})..fail = true);
      expect(await service.check(['xA']), isEmpty);
    });

    test('fails open on a response without results', () async {
      useApi(_NoticeApi({'xA': _high})..malformed = true);
      expect(await service.check(['xA']), isEmpty);
    });

    test('ignores an unknown level or status', () {
      expect(AccountNotice.fromJson('xA', {'level': 'critical', 'status': 'active'}), isNull);
      expect(AccountNotice.fromJson('xA', {'level': 'high', 'status': 'pending'}), isNull);
      expect(AccountNotice.fromJson('xA', null), isNull);
    });
  });

  group('AccountNoticeNotifier', () {
    test('web shows high, medium and low', () async {
      useApi(_NoticeApi({'xH': _high, 'xM': _medium, 'xL': _low}));
      final n = notifier(isWeb: true);
      await n.updateAddresses(['xH', 'xM', 'xL', 'xNone']);

      expect(n.debugState.active.map((e) => e.address), unorderedEquals(['xH', 'xM', 'xL']));
      expect(n.debugState.pendingPrompt, unorderedEquals(['xH', 'xM', 'xL']));
    });

    test('desktop shows high and medium only', () async {
      useApi(_NoticeApi({'xH': _high, 'xM': _medium, 'xL': _low}));
      final n = notifier(isWeb: false);
      await n.updateAddresses(['xH', 'xM', 'xL']);

      expect(n.debugState.active.map((e) => e.address), unorderedEquals(['xH', 'xM']));
      expect(n.debugState.pendingPrompt, isNot(contains('xL')));
    });

    test('a failed check shows nothing and does not throw', () async {
      useApi(_NoticeApi({'xA': _high})..fail = true);
      final n = notifier(isWeb: true);
      await n.updateAddresses(['xA']);

      expect(n.debugState.active, isEmpty);
      expect(n.debugState.pendingPrompt, isEmpty);
    });

    test('a fetcher that throws shows nothing and does not throw', () async {
      final n = AccountNoticeNotifier(
        fetcher: (_) async => throw StateError('down'),
        isWeb: true,
        remindLaterStore: remindLater,
      );
      await n.updateAddresses(['xA']);
      expect(n.debugState.active, isEmpty);
    });

    test('checks each address once per session', () async {
      useApi(_NoticeApi({'xA': _high}));
      final n = notifier(isWeb: true);
      await n.updateAddresses(['xA']);
      await n.updateAddresses(['xA', 'xB']);
      await n.updateAddresses(['xA', 'xB']);

      expect(api.requests.map((r) => r.queryParameters['addresses']), ['xA', 'xB']);
    });

    test('checks more than 20 new addresses in chunks', () async {
      useApi(_NoticeApi({'xAddr29': _medium}));
      final n = notifier(isWeb: false);
      await n.updateAddresses(_addresses(30));

      expect(api.requests, hasLength(2));
      expect(n.debugState.active.single.address, 'xAddr29');
    });

    test('a migrated address shows as retired and is not prompted', () async {
      useApi(_NoticeApi({'xOld': _retired, 'xA': _high}));
      final n = notifier(isWeb: false);
      await n.updateAddresses(['xOld', 'xA']);

      expect(n.debugState.migrated.single.address, 'xOld');
      expect(n.debugState.active.single.address, 'xA');
      expect(n.debugState.pendingPrompt, ['xA']);
    });

    test('the dialog shows once per session', () async {
      useApi(_NoticeApi({'xA': _high}));
      final n = notifier(isWeb: true);
      await n.updateAddresses(['xA']);
      n.promptShown(['xA']);

      await n.updateAddresses(['xA']);
      expect(n.debugState.pendingPrompt, isEmpty);
      expect(n.debugState.active.single.address, 'xA');
    });

    test('only notices for addresses still in the session show', () async {
      useApi(_NoticeApi({'xA': _high}));
      final n = notifier(isWeb: true);
      await n.updateAddresses(['xA']);
      await n.updateAddresses(['xB']);
      expect(n.debugState.active, isEmpty);

      await n.updateAddresses(['xA']);
      expect(n.debugState.active.single.address, 'xA');
      expect(api.requests, hasLength(2));
    });

    test('remind me later holds the dialog for this session, not the next', () async {
      useApi(_NoticeApi({'xA': _high}));
      final start = DateTime(2026, 11, 27, 10);
      final first = notifier(isWeb: true, sessionStartedAt: start);
      first.remindLater(['xA'], now: start.add(const Duration(minutes: 1)));

      // Same session (the notifier rebuilt, say): no dialog, banner still up.
      final sameSession = notifier(isWeb: true, sessionStartedAt: start);
      await sameSession.updateAddresses(['xA']);
      expect(sameSession.debugState.pendingPrompt, isEmpty);
      expect(sameSession.debugState.active.single.address, 'xA');

      // Next session: the dialog comes back.
      final nextSession = notifier(isWeb: true, sessionStartedAt: start.add(const Duration(hours: 1)));
      await nextSession.updateAddresses(['xA']);
      expect(nextSession.debugState.pendingPrompt, ['xA']);
    });
  });

  group('AccountNoticeDevOverride', () {
    test('parses address[:level[:status]] with defaults and a wildcard', () {
      final results = AccountNoticeDevOverride.parse('xA, xB:low, xC:medium:migrated', ['xA', 'xB', 'xC', 'xD']);
      expect(results['xA'], const AccountNotice(address: 'xA', level: AccountNoticeLevel.high, status: AccountNoticeStatus.active));
      expect(results['xB']?.level, AccountNoticeLevel.low);
      expect(results['xC']?.status, AccountNoticeStatus.migrated);
      expect(results['xD'], isNull);

      expect(AccountNoticeDevOverride.parse('*:medium', ['xZ'])['xZ']?.level, AccountNoticeLevel.medium);
    });

    test('is off unless the dart-define is set', () {
      expect(AccountNoticeDevOverride.isEnabled, isFalse);
    });
  });
}
