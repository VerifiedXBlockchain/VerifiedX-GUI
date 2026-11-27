import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/features/account_notices/models/account_notice.dart';
import 'package:rbx_wallet/features/account_update/account_update_copy.dart';
import 'package:rbx_wallet/features/account_update/account_update_engine.dart';
import 'package:rbx_wallet/features/account_update/models/account_update_inventory.dart';
import 'package:rbx_wallet/features/account_update/models/account_update_run.dart';
import 'package:rbx_wallet/features/account_update/providers/account_update_controller.dart';
import 'package:rbx_wallet/features/account_update/providers/desktop_account_update_platform.dart';
import 'package:rbx_wallet/features/account_update/services/account_update_backend.dart';

class _Store implements AccountUpdateStore {
  AccountUpdateRun? run;

  @override
  AccountUpdateRun? read(String oldAddress) => run;

  @override
  Future<void> write(AccountUpdateRun run) async => this.run = run;

  @override
  void clear(String oldAddress) => run = null;
}

class _Backend implements AccountUpdateBackend {
  AccountUpdateInventory next = const AccountUpdateInventory(vfxBalance: 0);

  @override
  Future<AccountUpdateInventory> inventory() async => next;

  @override
  Future<double?> estimateVfxFee() async => 0.0001;

  @override
  Future<PreparedAccountUpdateStep> prepare(AccountUpdateStep step, AccountUpdateRun run) async =>
      PreparedAccountUpdateStep(txHash: 'h', broadcast: () async => null);

  @override
  Future<AccountUpdateProbe> probe(AccountUpdateStep step, AccountUpdateRun run) async => AccountUpdateProbe.confirmed;
}

class _Platform implements AccountUpdatePlatform {
  @override
  final _Backend backend = _Backend();
  bool kept = false;

  @override
  String get oldAddress => 'xOld';
  @override
  String? get oldVaultAddress => null;
  @override
  String? get oldBtcAddress => null;
  @override
  bool get movesVaultAccount => false;
  @override
  bool get movesBtc => false;
  @override
  String get backupActionLabel => 'Copy';

  @override
  Future<void> keepNewAccount() async => kept = true;
  @override
  Future<bool> openNewAccount() async => true;
  @override
  void downloadBackup() {}
}

void main() {
  late _Store store;
  late _Platform platform;
  late Map<String, AccountNotice?> Function(List<String>) answer;
  final retired = <String>[];

  AccountUpdateController controller() => AccountUpdateController(
        platform: platform,
        store: store,
        noticeFetcher: (addresses) async => answer(addresses),
        onRetired: retired.add,
      );

  setUp(() {
    store = _Store();
    platform = _Platform();
    retired.clear();
    answer = (addresses) => {for (final a in addresses) a: null};
  });

  group('the new account check', () {
    test('refuses the old address', () async {
      final c = controller();
      expect(await c.acceptDestination(const AccountUpdateDestination(address: 'xOld')), isFalse);
      expect(c.debugState.error, AccountUpdateCopy.newAddressSame);
    });

    test('refuses an address the notices service flags', () async {
      answer = (a) => {a.first: const AccountNotice(address: 'xNew', level: AccountNoticeLevel.low, status: AccountNoticeStatus.active)};
      final c = controller();
      expect(await c.acceptDestination(const AccountUpdateDestination(address: 'xNew')), isFalse);
      expect(c.debugState.error, AccountUpdateCopy.newAddressFlagged);
    });

    test('fails closed when the service does not answer', () async {
      answer = (_) => {};
      final c = controller();
      expect(await c.acceptDestination(const AccountUpdateDestination(address: 'xNew')), isFalse);
      expect(c.debugState.error, AccountUpdateCopy.newAddressCheckFailed);
    });

    test('accepts a clean, different address and moves to the backup', () async {
      final c = controller();
      expect(await c.acceptDestination(const AccountUpdateDestination(address: 'xNew')), isTrue);
      expect(c.debugState.stage, AccountUpdateStage.backup);
      expect(c.debugState.destination!.address, 'xNew');
    });
  });

  test('runs the plan, verifies the old account is empty and retires it', () async {
    platform.backend.next = const AccountUpdateInventory(vfxBalance: 3, domain: 'me.vfx', nfts: [InventoryNft(id: 'n1', name: 'Art')]);
    final c = controller();
    await c.loadInventory();
    await c.acceptDestination(const AccountUpdateDestination(address: 'xNew'));
    await c.confirmBackup();
    expect(platform.kept, isTrue);

    // Everything moved except the domain, which was not ticked.
    platform.backend.next = const AccountUpdateInventory(vfxBalance: 0.00001, domain: 'me.vfx');
    await c.start();

    expect(store.run!.steps.map((s) => s.id), ['nft:n1', 'vfx:']);
    expect(c.debugState.stage, AccountUpdateStage.done);
    expect(store.run!.verified, isTrue);
    expect(retired, ['xOld']);
  });

  test('stays on the check while something is left', () async {
    platform.backend.next = const AccountUpdateInventory(vfxBalance: 3);
    final c = controller();
    await c.loadInventory();
    await c.acceptDestination(const AccountUpdateDestination(address: 'xNew'));
    await c.confirmBackup();
    platform.backend.next = const AccountUpdateInventory(vfxBalance: 0, nfts: [InventoryNft(id: 'n9', name: 'Late')]);
    await c.start();

    expect(c.debugState.stage, AccountUpdateStage.verify);
    expect(c.debugState.leftOver!.nfts.single.id, 'n9');
    expect(retired, isEmpty);
  });

  test('a saved run reopens where it was', () {
    store.run = AccountUpdateRun(
      oldAddress: 'xOld',
      newAddress: 'xNew',
      steps: const [AccountUpdateStep(kind: AccountUpdateStepKind.vfx, ref: '', label: 'VFX')],
      startedAt: DateTime(2026, 11, 27),
    );
    expect(controller().debugState.stage, AccountUpdateStage.execute);
  });

  test('the Vault account keeps its 0.5 VFX minimum', () {
    const inv = AccountUpdateInventory(vfxBalance: 0, vaultAccountBalance: 0.5);
    expect(inv.isEmpty(), isTrue);
    final steps = planAccountUpdateSteps(
      const AccountUpdateInventory(vfxBalance: 1, vaultAccountBalance: 8),
      includeDomain: false,
      includeVaultAccount: true,
      includeBtc: false,
    );
    expect(steps.first.amount, 7.5);
  });

  test('parses the node reply for a new address', () {
    final parsed = NewDesktopAddress.fromResponse('[{"Address":"xNew","PrivateKey":"abc"}]');
    expect(parsed!.address, 'xNew');
    expect(parsed.privateKey, 'abc');
    expect(NewDesktopAddress.fromResponse('Fail'), isNull);
  });
}
