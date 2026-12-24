import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/features/account_update/account_update_engine.dart';
import 'package:rbx_wallet/features/account_update/models/account_update_inventory.dart';
import 'package:rbx_wallet/features/account_update/models/account_update_run.dart';
import 'package:rbx_wallet/features/account_update/services/account_update_backend.dart';

class _MemoryStore implements AccountUpdateStore {
  final Map<String, Map<String, dynamic>> saved = {};
  int writes = 0;

  @override
  AccountUpdateRun? read(String oldAddress) =>
      saved[oldAddress] == null ? null : AccountUpdateRun.fromJson(saved[oldAddress]!);

  @override
  Future<void> write(AccountUpdateRun run) async {
    writes++;
    saved[run.oldAddress] = run.toJson();
  }

  @override
  void clear(String oldAddress) => saved.remove(oldAddress);
}

/// Every step gets hash "h:<id>"; [refuse] steps fail at build time;
/// [probes] scripts what the network says for a hash (default confirmed).
class _FakeBackend implements AccountUpdateBackend {
  final List<String> prepared = [];
  final List<String> broadcast = [];
  final Set<String> refuse = {};
  final Set<String> nothing = {};
  final Set<String> broadcastFails = {};
  final Map<String, List<AccountUpdateProbe>> probes = {};
  final List<String> probed = [];
  AccountUpdateStore? store;
  final List<AccountUpdateStepStatus> statusAtBroadcast = [];

  @override
  Future<AccountUpdateInventory> inventory() async => const AccountUpdateInventory(vfxBalance: 0);

  @override
  Future<double?> estimateVfxFee() async => 0.0001;

  @override
  Future<PreparedAccountUpdateStep> prepare(AccountUpdateStep step, AccountUpdateRun run) async {
    prepared.add(step.id);
    if (refuse.contains(step.id)) throw const AccountUpdateException('refused');
    if (nothing.contains(step.id)) throw const AccountUpdateNothingToMove('gone');
    final hash = 'h:${step.id}';
    return PreparedAccountUpdateStep(
      txHash: hash,
      broadcast: () async {
        // What was saved before the broadcast went out.
        final saved = store!.read(run.oldAddress)!.steps.firstWhere((s) => s.id == step.id);
        statusAtBroadcast.add(saved.status);
        expect(saved.txHash, hash);
        broadcast.add(step.id);
        if (broadcastFails.contains(step.id)) throw const AccountUpdateException('node down');
        return null;
      },
    );
  }

  @override
  Future<AccountUpdateProbe> probe(AccountUpdateStep step, AccountUpdateRun run) async {
    probed.add(step.id);
    final script = probes[step.txHash];
    if (script == null || script.isEmpty) return AccountUpdateProbe.confirmed;
    return script.length == 1 ? script.first : script.removeAt(0);
  }
}

AccountUpdateRun _run(List<AccountUpdateStep> steps) => AccountUpdateRun(
      oldAddress: 'xOld',
      newAddress: 'xNew',
      steps: steps,
      startedAt: DateTime(2026, 11, 27),
    );

const _nft = AccountUpdateStep(kind: AccountUpdateStepKind.nft, ref: 'nft1', label: 'NFT');
const _domain = AccountUpdateStep(kind: AccountUpdateStepKind.domain, ref: 'me.vfx', label: 'me.vfx');
const _vfx = AccountUpdateStep(kind: AccountUpdateStepKind.vfx, ref: '', label: 'VFX', amount: 10);

void main() {
  late _MemoryStore store;
  late _FakeBackend backend;

  AccountUpdateEngine engine(AccountUpdateRun run) => AccountUpdateEngine(
        backend: backend,
        store: store,
        run: run,
        onChange: (_) {},
        pollInterval: Duration.zero,
        notFoundGrace: const Duration(milliseconds: 30),
      );

  setUp(() {
    store = _MemoryStore();
    backend = _FakeBackend()..store = store;
  });

  test('runs every step in order, saving the hash before each broadcast', () async {
    final e = engine(_run([_nft, _domain, _vfx]));
    await e.runAll();

    expect(backend.broadcast, ['nft:nft1', 'domain:me.vfx', 'vfx:']);
    expect(backend.statusAtBroadcast, everyElement(AccountUpdateStepStatus.broadcasting));
    expect(e.run.allStepsDone, isTrue);
    expect(store.read('xOld')!.steps.map((s) => s.status), everyElement(AccountUpdateStepStatus.confirmed));
  });

  test('waits for each step to confirm before starting the next', () async {
    backend.probes['h:nft:nft1'] = [AccountUpdateProbe.pending, AccountUpdateProbe.pending, AccountUpdateProbe.confirmed];
    final e = engine(_run([_nft, _vfx]));
    await e.runAll();

    expect(backend.probed.where((id) => id == 'nft:nft1').length, 3);
    expect(backend.prepared, ['nft:nft1', 'vfx:']);
  });

  test('a refused step stops the run; retry rebuilds it', () async {
    backend.refuse.add('domain:me.vfx');
    final e = engine(_run([_nft, _domain, _vfx]));
    await e.runAll();

    final domain = e.run.steps[1];
    expect(domain.status, AccountUpdateStepStatus.failed);
    expect(domain.error, 'refused');
    expect(backend.broadcast, ['nft:nft1']);

    backend.refuse.clear();
    await e.retry(domain.id);
    expect(e.run.allStepsDone, isTrue);
    expect(backend.broadcast, ['nft:nft1', 'domain:me.vfx', 'vfx:']);
  });

  test('a resumed run looks up an in-flight step instead of sending it again', () async {
    final saved = _run([
      _nft.copyWith(status: AccountUpdateStepStatus.broadcasting, txHash: 'h:nft:nft1'),
      _vfx,
    ]);
    final e = engine(saved);
    await e.runAll();

    expect(backend.prepared, ['vfx:']);
    expect(e.run.steps.first.status, AccountUpdateStepStatus.confirmed);
  });

  test('an in-flight step the network never shows stops for the user', () async {
    backend.probes['h:nft:nft1'] = [AccountUpdateProbe.notFound];
    final e = engine(_run([
      _nft.copyWith(status: AccountUpdateStepStatus.sent, txHash: 'h:nft:nft1'),
      _vfx,
    ]));
    await e.runAll();

    expect(e.run.steps.first.status, AccountUpdateStepStatus.failed);
    expect(backend.prepared, isEmpty);
  });

  test('a failed broadcast keeps the hash; retry adopts it when the network has it', () async {
    backend.broadcastFails.add('nft:nft1');
    final e = engine(_run([_nft, _vfx]));
    await e.runAll();
    expect(e.run.steps.first.status, AccountUpdateStepStatus.failed);
    expect(e.run.steps.first.txHash, 'h:nft:nft1');

    backend.broadcastFails.clear();
    await e.retry('nft:nft1');

    expect(backend.prepared.where((id) => id == 'nft:nft1').length, 1);
    expect(e.run.allStepsDone, isTrue);
  });

  test('skip leaves a stopped step out but never VFX', () async {
    backend.refuse.addAll(['nft:nft1', 'vfx:']);
    final e = engine(_run([_nft, _vfx]));
    await e.runAll();
    await e.skip('nft:nft1');
    expect(e.run.steps.first.status, AccountUpdateStepStatus.skipped);

    await e.skip('vfx:');
    expect(e.run.steps.last.status, AccountUpdateStepStatus.failed);
  });

  test('a step with nothing left to move is marked done and the run goes on', () async {
    backend.nothing.add('nft:nft1');
    final e = engine(_run([_nft, _vfx]));
    await e.runAll();
    expect(e.run.steps.first.status, AccountUpdateStepStatus.skipped);
    expect(e.run.allStepsDone, isTrue);
  });

  test('a run survives a JSON round trip', () {
    final run = _run([_nft.copyWith(status: AccountUpdateStepStatus.sent, txHash: 'abc'), _vfx]);
    final back = AccountUpdateRun.fromJson(run.toJson());
    expect(back.steps.first.txHash, 'abc');
    expect(back.steps.first.status, AccountUpdateStepStatus.sent);
    expect(back.current!.id, 'nft:nft1');
  });

  group('planAccountUpdateSteps', () {
    const inventory = AccountUpdateInventory(
      vfxBalance: 12,
      domain: 'me.vfx',
      nfts: [InventoryNft(id: 'n1', name: 'Art')],
      tokens: [
        InventoryToken(scIdentifier: 't1', name: 'Tok', ticker: 'TOK', balance: 5, ownedByOld: true),
        InventoryToken(scIdentifier: 't2', name: 'Two', ticker: 'TWO', balance: 0, ownedByOld: true),
      ],
      vaults: [
        InventoryVault(scIdentifier: 'v1', name: 'Vault', balance: 0.1, available: 0.1, ownedByOld: true),
        InventoryVault(scIdentifier: 'v2', name: 'Other', balance: 0.2, available: 0.2, ownedByOld: false),
      ],
      vaultAccountBalance: 3,
      btcSats: 20000,
    );

    test('orders ownership, NFTs, tokens, domain, vBTC, Vault account, BTC, VFX; an owned vault\'s balance goes with it', () {
      final steps = planAccountUpdateSteps(inventory, includeDomain: true, includeVaultAccount: true, includeBtc: true);
      expect(steps.map((s) => s.id), [
        'vaultOwnership:v1',
        'nft:n1',
        'tokenOwnership:t1',
        'tokenOwnership:t2',
        'token:t1',
        'domain:me.vfx',
        'vbtc:v2',
        'vaultFunds:',
        'btc:',
        'vfx:',
      ]);
    });

    test('leaves the domain out unless ticked, and BTC at or below 10,000 sats', () {
      const small = AccountUpdateInventory(vfxBalance: 1, domain: 'me.vfx', btcSats: 10000);
      final steps = planAccountUpdateSteps(small, includeDomain: false, includeVaultAccount: true, includeBtc: true);
      expect(steps.map((s) => s.id), ['vfx:']);
    });
  });

  group('btcSweepAmountSats', () {
    test('sends the total less the library fee, so no change is left', () {
      // 2 inputs: 2*68 + 2*31 + 10 = 208 vB at 5 sat/vB = 1040 sats.
      expect(btcSweepAmountSats(totalSats: 50000, utxoCount: 2, feeRate: 5), 48960);
    });

    test('quotes the fee the plan shows', () {
      expect(btcSweepFeeSats(utxoCount: 2, feeRate: 5), 1040);
    });

    test('returns null when only dust would be left', () {
      expect(btcSweepAmountSats(totalSats: 900, utxoCount: 1, feeRate: 5), isNull);
      expect(btcSweepAmountSats(totalSats: 0, utxoCount: 0, feeRate: 5), isNull);
    });
  });

  test('isEmpty treats fee dust as empty', () {
    expect(const AccountUpdateInventory(vfxBalance: 0.00005, btcSats: 500).isEmpty(), isTrue);
    expect(const AccountUpdateInventory(vfxBalance: 0, domain: 'me.vfx').isEmpty(), isFalse);
  });
}
