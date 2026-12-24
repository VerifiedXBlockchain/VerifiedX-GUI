import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/web_session_model.dart';
import '../../../core/providers/web_session_provider.dart';
import '../../account_update/account_update_engine.dart';
import '../../wallet/providers/wallet_list_provider.dart';
import '../../web/models/multi_account_instance.dart';
import '../../web/providers/multi_account_provider.dart';
import '../account_notice_dev_override.dart';
import '../models/account_notice.dart';
import '../services/account_notice_service.dart';

typedef AccountNoticeFetcher = Future<Map<String, AccountNotice?>> Function(
    List<String> addresses);

class AccountNoticeState {
  /// Notices shown on this platform, by address, for every address checked
  /// this session.
  final Map<String, AccountNotice> notices;

  /// The addresses the session holds right now. Only their notices show, so
  /// a signed-out or switched-away account's notice goes with it.
  final Set<String> currentAddresses;

  /// Active notices waiting for the first-detection dialog.
  final List<String> pendingPrompt;

  /// The saved account name for an address, where the wallet has one, so
  /// the dialog can say which account an address belongs to.
  final Map<String, String> labels;

  const AccountNoticeState({
    this.notices = const {},
    this.currentAddresses = const {},
    this.pendingPrompt = const [],
    this.labels = const {},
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
    Map<String, String>? labels,
  }) {
    return AccountNoticeState(
      notices: notices ?? this.notices,
      currentAddresses: currentAddresses ?? this.currentAddresses,
      pendingPrompt: pendingPrompt ?? this.pendingPrompt,
      labels: labels ?? this.labels,
    );
  }
}

/// Checks each address once per session and holds the notices to show.
class AccountNoticeNotifier extends StateNotifier<AccountNoticeState> {
  final AccountNoticeFetcher fetcher;
  final bool isWeb;

  /// True for an address this wallet already moved everything off (the
  /// account update finished here). Shown as retired even before the server
  /// catches up.
  final bool Function(String address) retiredLocally;

  final Set<String> _checked = {};
  final Set<String> _prompted = {};

  AccountNoticeNotifier({
    required this.fetcher,
    required this.isWeb,
    bool Function(String address)? retiredLocally,
  })  : retiredLocally = retiredLocally ?? _never,
        super(const AccountNoticeState());

  static bool _never(String _) => false;

  /// Sets the addresses the session holds now and checks the ones not
  /// checked yet this session. Never throws: a failed check means no notice.
  Future<void> updateAddresses(
    Iterable<String> addresses, {
    Map<String, String> labels = const {},
  }) async {
    final current = addresses.where((a) => a.isNotEmpty).toSet();
    state = state.copyWith(currentAddresses: current, labels: labels);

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
      var notice = results[address];
      if (notice != null && notice.isActive && retiredLocally(address)) {
        notice = AccountNotice(address: address, level: notice.level, status: AccountNoticeStatus.migrated);
      }
      if (notice != null && notice.isShownOn(isWeb: isWeb)) {
        found[address] = notice;
      }
    }
    if (found.isEmpty) return;

    final toPrompt = found.values
        .where((n) => n.isActive && !_prompted.contains(n.address))
        .map((n) => n.address)
        .toList();

    state = state.copyWith(
      notices: {...state.notices, ...found},
      pendingPrompt: [...state.pendingPrompt, ...toPrompt],
    );
  }

  /// The dialog is up for [addresses]: take them off the queue so it shows
  /// once per session.
  void promptShown(List<String> addresses) {
    _prompted.addAll(addresses);
    state = state.copyWith(
      pendingPrompt:
          state.pendingPrompt.where((a) => !addresses.contains(a)).toList(),
    );
  }

  /// The account update moved everything off [address]: show it as retired
  /// from now on. The server's own status catches up separately.
  void markMigrated(String address) {
    final notice = state.notices[address];
    if (notice == null || notice.isMigrated) return;
    state = state.copyWith(notices: {
      ...state.notices,
      address: AccountNotice(
        address: address,
        level: notice.level,
        status: AccountNoticeStatus.migrated,
      ),
    });
  }

}

final accountNoticeFetcherProvider = Provider<AccountNoticeFetcher>((ref) {
  if (AccountNoticeDevOverride.isEnabled) {
    return (addresses) async => AccountNoticeDevOverride.resultsFor(addresses);
  }
  final service = AccountNoticeService();
  return service.check;
});

/// Web: the session's VFX and Vault addresses plus those of every saved
/// account (addresses are stored in the clear; only keys are encrypted), with
/// the saved account names as labels. Nothing while signed out.
class AccountNoticeAddresses {
  final List<String> addresses;
  final Map<String, String> labels;

  const AccountNoticeAddresses(this.addresses, [this.labels = const {}]);
}

AccountNoticeAddresses accountNoticeAddressesWeb(
  WebSessionModel session,
  List<MultiAccountInstance> savedAccounts,
) {
  if (!session.isAuthenticated) {
    return const AccountNoticeAddresses([]);
  }
  final addresses = <String>[
    if (session.keypair != null) session.keypair!.address,
    if (session.raKeypair != null) session.raKeypair!.address,
  ];
  final labels = <String, String>{};
  for (final account in savedAccounts) {
    for (final address in [account.keypair?.address, account.raKeypair?.address]) {
      if (address == null || address.isEmpty) continue;
      if (!addresses.contains(address)) addresses.add(address);
      final name = account.name;
      if (name != null && name.isNotEmpty) labels[address] = name;
    }
  }
  return AccountNoticeAddresses(addresses, labels);
}

final accountNoticeProvider =
    StateNotifierProvider<AccountNoticeNotifier, AccountNoticeState>((ref) {
  final notifier = AccountNoticeNotifier(
    fetcher: ref.watch(accountNoticeFetcherProvider),
    isWeb: kIsWeb,
    retiredLocally: (address) => StorageAccountUpdateStore().read(address)?.verified == true,
  );

  if (kIsWeb) {
    void refresh() {
      final found = accountNoticeAddressesWeb(
        ref.read(webSessionProvider),
        ref.read(multiAccountProvider),
      );
      notifier.updateAddresses(found.addresses, labels: found.labels);
    }

    ref.listen(webSessionProvider.select((s) => '${s.isAuthenticated}|${s.keypair?.address}|${s.raKeypair?.address}'),
        (_, __) => refresh());
    ref.listen(multiAccountProvider, (_, __) => refresh());
    refresh();
  } else {
    ref.listen<List<String>>(
      walletListProvider.select((wallets) => wallets.map((w) => w.address).toList()),
      (_, addresses) => notifier.updateAddresses(addresses),
      fireImmediately: true,
    );
  }

  return notifier;
});
