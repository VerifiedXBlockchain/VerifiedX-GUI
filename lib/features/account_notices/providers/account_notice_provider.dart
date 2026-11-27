import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/web_session_model.dart';
import '../../../core/providers/web_session_provider.dart';
import '../../../core/singletons.dart';
import '../../../core/storage.dart';
import '../../wallet/providers/wallet_list_provider.dart';
import '../account_notice_dev_override.dart';
import '../models/account_notice.dart';
import '../services/account_notice_service.dart';

typedef AccountNoticeFetcher = Future<Map<String, AccountNotice?>> Function(
    List<String> addresses);

/// Where "Remind me later" is kept, per address, as the time it was chosen.
abstract class AccountNoticeRemindLaterStore {
  Map<String, int> read();
  void write(Map<String, int> value);
}

class StorageRemindLaterStore implements AccountNoticeRemindLaterStore {
  @override
  Map<String, int> read() {
    final raw = singleton<Storage>().getMap(Storage.ACCOUNT_NOTICE_REMIND_LATER);
    if (raw == null) return {};
    return {
      for (final entry in raw.entries)
        if (entry.value is int) entry.key: entry.value as int,
    };
  }

  @override
  void write(Map<String, int> value) {
    singleton<Storage>()
        .setMap(Storage.ACCOUNT_NOTICE_REMIND_LATER, value)
        .catchError((Object e) {
      print('Could not save account notice reminder: $e');
    });
  }
}

class AccountNoticeState {
  /// Notices shown on this platform, by address, for every address checked
  /// this session.
  final Map<String, AccountNotice> notices;

  /// The addresses the session holds right now. Only their notices show, so
  /// a signed-out or switched-away account's notice goes with it.
  final Set<String> currentAddresses;

  /// Active notices waiting for the first-detection dialog.
  final List<String> pendingPrompt;

  const AccountNoticeState({
    this.notices = const {},
    this.currentAddresses = const {},
    this.pendingPrompt = const [],
  });

  List<AccountNotice> get _current => notices.values
      .where((n) => currentAddresses.contains(n.address))
      .toList();

  List<AccountNotice> get active => _current.where((n) => n.isActive).toList();

  List<AccountNotice> get migrated =>
      _current.where((n) => n.isMigrated).toList();

  AccountNoticeState copyWith({
    Map<String, AccountNotice>? notices,
    Set<String>? currentAddresses,
    List<String>? pendingPrompt,
  }) {
    return AccountNoticeState(
      notices: notices ?? this.notices,
      currentAddresses: currentAddresses ?? this.currentAddresses,
      pendingPrompt: pendingPrompt ?? this.pendingPrompt,
    );
  }
}

/// Checks each address once per session and holds the notices to show.
class AccountNoticeNotifier extends StateNotifier<AccountNoticeState> {
  final AccountNoticeFetcher fetcher;
  final bool isWeb;
  final AccountNoticeRemindLaterStore remindLaterStore;
  final DateTime sessionStartedAt;

  final Set<String> _checked = {};
  final Set<String> _prompted = {};

  AccountNoticeNotifier({
    required this.fetcher,
    required this.isWeb,
    required this.remindLaterStore,
    DateTime? sessionStartedAt,
  })  : sessionStartedAt = sessionStartedAt ?? DateTime.now(),
        super(const AccountNoticeState());

  /// Sets the addresses the session holds now and checks the ones not
  /// checked yet this session. Never throws: a failed check means no notice.
  Future<void> updateAddresses(Iterable<String> addresses) async {
    final current = addresses.where((a) => a.isNotEmpty).toSet();
    state = state.copyWith(currentAddresses: current);

    final unchecked = current.where((a) => !_checked.contains(a)).toList();
    if (unchecked.isEmpty) return;
    _checked.addAll(unchecked);

    Map<String, AccountNotice?> results;
    try {
      results = await fetcher(unchecked);
    } catch (e) {
      print('Account notice check skipped: $e');
      return;
    }
    if (!mounted) return;

    final found = <String, AccountNotice>{};
    for (final address in unchecked) {
      final notice = results[address];
      if (notice != null && notice.isShownOn(isWeb: isWeb)) {
        found[address] = notice;
      }
    }
    if (found.isEmpty) return;

    final remindLater = remindLaterStore.read();
    final toPrompt = found.values
        .where((n) => n.isActive)
        .map((n) => n.address)
        .where((a) => !_prompted.contains(a) && !_remindedThisSession(remindLater[a]))
        .toList();

    state = state.copyWith(
      notices: {...state.notices, ...found},
      pendingPrompt: [...state.pendingPrompt, ...toPrompt],
    );
  }

  bool _remindedThisSession(int? remindedAtMs) =>
      remindedAtMs != null &&
      remindedAtMs >= sessionStartedAt.millisecondsSinceEpoch;

  /// The dialog is up for [addresses]: take them off the queue so it shows
  /// once per session.
  void promptShown(List<String> addresses) {
    _prompted.addAll(addresses);
    state = state.copyWith(
      pendingPrompt:
          state.pendingPrompt.where((a) => !addresses.contains(a)).toList(),
    );
  }

  /// "Remind me later": kept per address until the next session.
  void remindLater(List<String> addresses, {DateTime? now}) {
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final stored = remindLaterStore.read();
    for (final address in addresses) {
      stored[address] = at;
    }
    remindLaterStore.write(stored);
  }
}

final accountNoticeFetcherProvider = Provider<AccountNoticeFetcher>((ref) {
  if (AccountNoticeDevOverride.isEnabled) {
    return (addresses) async => AccountNoticeDevOverride.resultsFor(addresses);
  }
  final service = AccountNoticeService();
  return service.check;
});

final accountNoticeRemindLaterStoreProvider =
    Provider<AccountNoticeRemindLaterStore>((ref) => StorageRemindLaterStore());

/// Web: the session's VFX address and its Vault address. Desktop: every VFX
/// and Vault address in the wallet list, so a key imported or an address
/// created later is checked too.
List<String> accountNoticeAddressesWeb(WebSessionModel session) => [
      if (session.keypair != null) session.keypair!.address,
      if (session.raKeypair != null) session.raKeypair!.address,
    ];

final accountNoticeProvider =
    StateNotifierProvider<AccountNoticeNotifier, AccountNoticeState>((ref) {
  final notifier = AccountNoticeNotifier(
    fetcher: ref.watch(accountNoticeFetcherProvider),
    isWeb: kIsWeb,
    remindLaterStore: ref.watch(accountNoticeRemindLaterStoreProvider),
  );

  if (kIsWeb) {
    ref.listen<List<String>>(
      webSessionProvider.select(accountNoticeAddressesWeb),
      (_, addresses) => notifier.updateAddresses(addresses),
      fireImmediately: true,
    );
  } else {
    ref.listen<List<String>>(
      walletListProvider.select((wallets) => wallets.map((w) => w.address).toList()),
      (_, addresses) => notifier.updateAddresses(addresses),
      fireImmediately: true,
    );
  }

  return notifier;
});
