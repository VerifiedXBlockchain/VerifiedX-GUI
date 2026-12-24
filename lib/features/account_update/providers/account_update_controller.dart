import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account_notices/providers/account_notice_provider.dart';
import '../account_update_copy.dart';
import '../account_update_engine.dart';
import '../models/account_update_inventory.dart';
import '../models/account_update_run.dart';
import '../services/account_update_backend.dart';

enum AccountUpdateStage { explain, inventory, newAccount, backup, plan, execute, verify, done }

/// The new account as the update needs it: where things go. How it was made
/// and how its keys are kept is the platform's business.
class AccountUpdateDestination {
  final String address;
  final String? btcAddress;

  /// Shown on the backup step.
  final String? mnemonic;
  final String? privateKey;
  final String? email;

  /// An account the user already has, rather than one made here: nothing to
  /// back up, so the backup step is skipped.
  final bool existing;

  const AccountUpdateDestination({
    required this.address,
    this.btcAddress,
    this.mnemonic,
    this.privateKey,
    this.email,
    this.existing = false,
  });
}

/// Another account in this wallet the user can move everything to instead
/// of making a new one.
class AccountUpdateExistingAccount {
  final String address;
  final String? btcAddress;
  final String? label;

  const AccountUpdateExistingAccount({required this.address, this.btcAddress, this.label});
}

/// What differs between the web wallet and desktop: where the old account's
/// assets are read and sent from, and how a new account is made and kept.
abstract class AccountUpdatePlatform {
  String get oldAddress;
  String? get oldVaultAddress;
  String? get oldBtcAddress;
  AccountUpdateBackend get backend;

  /// Web moves the derived Vault account and Bitcoin too; desktop keeps its
  /// own, independent ones.
  bool get movesVaultAccount;
  bool get movesBtc;

  /// Saves the new account with the wallet's others, without switching to
  /// it, so its keys survive a reload before anything is sent to it.
  Future<void> keepNewAccount();

  /// Switches the wallet to the account at [address]. False when that needs
  /// the user (a resumed run whose keys are no longer in memory, or a saved
  /// web account that has to be unlocked from the account menu).
  Future<bool> openNewAccount(String address);

  /// The wallet's other accounts, for "use an account I already have". The
  /// old address is left out.
  List<AccountUpdateExistingAccount> existingAccounts();

  void downloadBackup();

  /// The backup button's label: a file download on web, the clipboard on
  /// desktop.
  String get backupActionLabel;
}

class AccountUpdateState {
  final AccountUpdateStage stage;
  final bool busy;
  final String? error;
  final AccountUpdateInventory? inventory;
  final AccountUpdateDestination? destination;
  final bool backupSaved;
  final bool includeDomain;
  final double? feeEstimate;
  final AccountUpdateRun? run;
  final String? slowStepId;
  final AccountUpdateInventory? leftOver;

  const AccountUpdateState({
    this.stage = AccountUpdateStage.explain,
    this.busy = false,
    this.error,
    this.inventory,
    this.destination,
    this.backupSaved = false,
    this.includeDomain = false,
    this.feeEstimate,
    this.run,
    this.slowStepId,
    this.leftOver,
  });

  AccountUpdateState copyWith({
    AccountUpdateStage? stage,
    bool? busy,
    String? error,
    bool clearError = false,
    AccountUpdateInventory? inventory,
    AccountUpdateDestination? destination,
    bool? backupSaved,
    bool? includeDomain,
    double? feeEstimate,
    AccountUpdateRun? run,
    String? slowStepId,
    bool clearSlowStep = false,
    AccountUpdateInventory? leftOver,
  }) {
    return AccountUpdateState(
      stage: stage ?? this.stage,
      busy: busy ?? this.busy,
      error: clearError ? null : (error ?? this.error),
      inventory: inventory ?? this.inventory,
      destination: destination ?? this.destination,
      backupSaved: backupSaved ?? this.backupSaved,
      includeDomain: includeDomain ?? this.includeDomain,
      feeEstimate: feeEstimate ?? this.feeEstimate,
      run: run ?? this.run,
      slowStepId: clearSlowStep ? null : (slowStepId ?? this.slowStepId),
      leftOver: leftOver ?? this.leftOver,
    );
  }

  /// The steps the plan would run with the current choices.
  List<AccountUpdateStep> plannedSteps({required bool movesVaultAccount, required bool movesBtc}) {
    final inv = inventory;
    if (inv == null) return const [];
    return planAccountUpdateSteps(
      inv,
      includeDomain: includeDomain,
      includeVaultAccount: movesVaultAccount,
      includeBtc: movesBtc,
    );
  }
}

/// Drives the wizard: explain, inventory, new account, backup, plan, run,
/// verify. A run already saved for the old address picks up where it was.
class AccountUpdateController extends StateNotifier<AccountUpdateState> {
  final AccountUpdatePlatform platform;
  final AccountUpdateStore store;
  final AccountNoticeFetcher noticeFetcher;
  final void Function(String oldAddress) onRetired;
  AccountUpdateEngine? _engine;

  AccountUpdateController({
    required this.platform,
    required this.store,
    required this.noticeFetcher,
    required this.onRetired,
  }) : super(const AccountUpdateState()) {
    final saved = store.read(platform.oldAddress);
    if (saved != null) {
      state = state.copyWith(
        run: saved,
        destination: AccountUpdateDestination(
          address: saved.newAddress,
          btcAddress: saved.newBtcAddress,
          existing: saved.existingDestination,
        ),
        stage: saved.verified
            ? AccountUpdateStage.done
            : (saved.allStepsDone ? AccountUpdateStage.verify : AccountUpdateStage.execute),
      );
    }
  }

  @override
  void dispose() {
    _engine?.dispose();
    super.dispose();
  }

  void _set(AccountUpdateState next) {
    if (mounted) state = next;
  }

  Future<void> loadInventory() async {
    _set(state.copyWith(busy: true, clearError: true, stage: AccountUpdateStage.inventory));
    try {
      final inventory = await platform.backend.inventory();
      final fee = await platform.backend.estimateVfxFee();
      _set(state.copyWith(busy: false, inventory: inventory, feeEstimate: fee));
    } catch (e) {
      _set(state.copyWith(busy: false, error: _message(e)));
    }
  }

  void goTo(AccountUpdateStage stage) => _set(state.copyWith(stage: stage, clearError: true));

  /// True when the plan has Bitcoin to sweep, so the destination needs a
  /// Bitcoin address.
  bool get needsBtcDestination => state
      .plannedSteps(movesVaultAccount: platform.movesVaultAccount, movesBtc: platform.movesBtc)
      .any((s) => s.kind == AccountUpdateStepKind.btc);

  /// Checks the destination before anything is sent to it: it must not be
  /// one of the old addresses and the notices service must answer that it
  /// is clean. Unlike the background check this fails closed. The same rules
  /// hold for a new account and for one the user already has.
  Future<bool> acceptDestination(AccountUpdateDestination destination) async {
    final existing = destination.existing;
    if (destination.address == platform.oldAddress || destination.address == platform.oldVaultAddress) {
      _set(state.copyWith(
          busy: false, error: existing ? AccountUpdateCopy.existingSame : AccountUpdateCopy.newAddressSame));
      return false;
    }
    if (destination.btcAddress != null && destination.btcAddress == platform.oldBtcAddress) {
      _set(state.copyWith(busy: false, error: AccountUpdateCopy.existingBtcSame));
      return false;
    }
    if (destination.btcAddress == null && needsBtcDestination) {
      _set(state.copyWith(busy: false, error: AccountUpdateCopy.existingNeedsBtc));
      return false;
    }
    _set(state.copyWith(busy: true, clearError: true));
    Map<String, dynamic> results;
    try {
      results = await noticeFetcher([destination.address]);
    } catch (e) {
      results = {};
    }
    if (!results.containsKey(destination.address)) {
      _set(state.copyWith(busy: false, error: AccountUpdateCopy.newAddressCheckFailed));
      return false;
    }
    if (results[destination.address] != null) {
      _set(state.copyWith(
          busy: false, error: existing ? AccountUpdateCopy.existingFlagged : AccountUpdateCopy.newAddressFlagged));
      return false;
    }
    _set(state.copyWith(
      busy: false,
      destination: destination,
      backupSaved: false,
      stage: existing ? AccountUpdateStage.plan : AccountUpdateStage.backup,
    ));
    return true;
  }

  void setError(String? message) => _set(state.copyWith(error: message, clearError: message == null, busy: false));

  void setBusy(bool busy) => _set(state.copyWith(busy: busy));

  void setBackupSaved(bool value) => _set(state.copyWith(backupSaved: value));

  void setIncludeDomain(bool value) => _set(state.copyWith(includeDomain: value));

  Future<void> confirmBackup() async {
    _set(state.copyWith(busy: true, clearError: true));
    try {
      await platform.keepNewAccount();
      _set(state.copyWith(busy: false, stage: AccountUpdateStage.plan));
    } catch (e) {
      _set(state.copyWith(busy: false, error: _message(e)));
    }
  }

  Future<void> start() async {
    final destination = state.destination;
    if (destination == null) return;
    final run = AccountUpdateRun(
      oldAddress: platform.oldAddress,
      oldVaultAddress: platform.oldVaultAddress,
      oldBtcAddress: platform.oldBtcAddress,
      newAddress: destination.address,
      newBtcAddress: destination.btcAddress,
      existingDestination: destination.existing,
      steps: state.plannedSteps(movesVaultAccount: platform.movesVaultAccount, movesBtc: platform.movesBtc),
      startedAt: DateTime.now(),
    );
    await store.write(run);
    _set(state.copyWith(run: run, stage: AccountUpdateStage.execute));
    await resume();
  }

  AccountUpdateEngine _engineFor(AccountUpdateRun run) {
    return _engine ??= AccountUpdateEngine(
      backend: platform.backend,
      store: store,
      run: run,
      onChange: (updated) {
        _set(state.copyWith(
          run: updated,
          slowStepId: _engine?.slowStepId,
          clearSlowStep: _engine?.slowStepId == null,
        ));
      },
    );
  }

  /// Runs (or resumes) the transfers, then verifies when all are done.
  Future<void> resume() async {
    final run = state.run;
    if (run == null) return;
    final engine = _engineFor(run);
    await engine.runAll();
    if (mounted && engine.run.allStepsDone) {
      await verify();
    }
  }

  Future<void> retry(String stepId) async {
    final run = state.run;
    if (run == null) return;
    await _engineFor(run).retry(stepId);
    if (mounted && (state.run?.allStepsDone ?? false)) await verify();
  }

  Future<void> skip(String stepId) async {
    final run = state.run;
    if (run == null) return;
    await _engineFor(run).skip(stepId);
    if (mounted && (state.run?.allStepsDone ?? false)) await verify();
  }

  /// Reads the old account again. Done when nothing is left, apart from
  /// what the user chose to leave (the domain) or what is too small to move.
  Future<void> verify() async {
    final run = state.run;
    if (run == null) return;
    _set(state.copyWith(stage: AccountUpdateStage.verify, busy: true, clearError: true));
    try {
      final left = await platform.backend.inventory();
      final domainSkipped = !run.steps.any((s) => s.kind == AccountUpdateStepKind.domain && s.status == AccountUpdateStepStatus.confirmed);
      final checked = AccountUpdateInventory(
        vfxBalance: left.vfxBalance,
        vfxLocked: left.vfxLocked,
        domain: domainSkipped ? null : left.domain,
        nfts: left.nfts,
        tokens: left.tokens,
        vaults: left.vaults,
        vaultAccountBalance: platform.movesVaultAccount ? left.vaultAccountBalance : 0,
        btcSats: platform.movesBtc ? left.btcSats : 0,
      );
      if (checked.isEmpty(btcDustSats: kAccountUpdateBtcMinSats + 1)) {
        final verified = run.copyWith(verified: true);
        await store.write(verified);
        onRetired(run.oldAddress);
        _set(state.copyWith(busy: false, run: verified, leftOver: left, stage: AccountUpdateStage.done));
      } else {
        _set(state.copyWith(busy: false, leftOver: left));
      }
    } catch (e) {
      _set(state.copyWith(busy: false, error: _message(e)));
    }
  }

  String _message(Object e) => e is AccountUpdateException ? e.message : AccountUpdateCopy.errorReadAccount;
}
