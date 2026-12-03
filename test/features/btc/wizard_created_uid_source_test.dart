import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/app.dart';
import 'package:rbx_wallet/core/api_token_manager.dart';
import 'package:rbx_wallet/core/services/base_service.dart';
import 'package:rbx_wallet/core/singletons.dart';
import 'package:rbx_wallet/features/btc/models/tokenized_bitcoin.dart';
import 'package:rbx_wallet/features/btc/providers/mpc_ceremony_provider.dart';
import 'package:rbx_wallet/features/btc/providers/tokenized_bitcoin_list_provider.dart';
import 'package:rbx_wallet/features/btc/providers/tokenized_btc_onboard_provider.dart';
import 'package:rbx_wallet/features/btc/services/vbtc_v2_service.dart';
import 'package:rbx_wallet/features/wallet/models/wallet.dart';

const _owner = 'xOwner';
const _ceremonyId = 'ceremony-1';

/// Stands in for a node through one vault creation: it starts a ceremony,
/// reports it completed, and answers the contract create. [ceremonyUid] and
/// [createAnswer] are what a test varies.
class _NodeFixture implements HttpClientAdapter {
  String? ceremonyUid;
  Map<String, dynamic> createAnswer = {'Success': true, 'TransactionHash': 'hash-1', 'SmartContractUID': 'created:1'};
  final List<String> paths = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    paths.add(options.path);
    final Map<String, dynamic> body;
    if (options.path == '/InitiateMPCCeremony/$_owner') {
      body = {'Success': true, 'CeremonyId': _ceremonyId};
    } else if (options.path == '/GetCeremonyStatus/$_ceremonyId') {
      body = {
        'Success': true,
        'CeremonyId': _ceremonyId,
        'Status': 'Completed',
        'ProgressPercentage': 100,
        if (ceremonyUid != null) 'ContractUID': ceremonyUid,
      };
    } else if (options.path == '/CreateVBTCContract') {
      body = createAnswer;
    } else {
      throw StateError('Unexpected fixture request: ${options.path}');
    }
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  @override
  void close({bool force = false}) {}
}

/// A ceremony whose contract create has already been answered.
class _CreatedCeremony extends MpcCeremonyNotifier {
  _CreatedCeremony(Ref ref) : super(ref) {
    state = const MpcCeremonyState(phase: MpcCeremonyPhase.contractCreated);
  }
}

/// The vault list without the node; [show] stands in for a refresh.
class _FakeVaultList extends TokenizedBitcoinListProvider {
  _FakeVaultList(Ref ref) : super(ref);

  @override
  Future<void> load() async {}

  void show(List<TokenizedBitcoin> tokens) => state = tokens;
}

/// The wizard at its tokenize step, with [_owner] as the account it creates
/// the vault for.
class _WizardAtTokenize extends VBtcOnboard {
  @override
  VBtcOnboardState build() => VBtcOnboardState(
        step: VBtcOnboardStep.tokenize,
        vfxWallet: Wallet(id: 1, publicKey: 'pub', address: _owner, balance: 5, isValidating: false),
      );
}

TokenizedBitcoin _vault(String uid, {String owner = _owner}) => TokenizedBitcoin(
      id: 0,
      smartContractUid: uid,
      rbxAddress: owner,
      btcAddress: 'tb1p-$uid',
      balance: 0,
      tokenName: uid,
      tokenDescription: '',
      smartContractMainId: 0,
      isPublished: true,
      version: 2,
    );

void main() {
  late _NodeFixture node;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    rootNavigatorKey = GlobalKey<NavigatorState>();
    if (!singleton.isRegistered<ApiTokenManager>()) {
      singleton.registerSingleton<ApiTokenManager>(ApiTokenManagerImplementation());
    }
  });

  setUp(() {
    node = _NodeFixture();
    BaseService.httpClientAdapterOverride = node;
  });

  tearDown(() {
    BaseService.httpClientAdapterOverride = null;
  });

  group('VbtcV2Service.createContract', () {
    Future<VbtcCreatedContract?> create() => VbtcV2Service().createContract(
          ownerAddress: _owner,
          name: 'vBTC',
          description: 'vault',
          ticker: 'VBTC',
          ceremonyId: _ceremonyId,
        );

    test("returns the transaction hash and the contract UID of the node's answer", () async {
      final created = await create();

      expect(created!.hash, 'hash-1');
      expect(created.scUid, 'created:1');
      expect(node.paths, ['/CreateVBTCContract']);
    });

    test('an answer without a contract UID gives the hash and no UID', () async {
      node.createAnswer = {'Success': true, 'TransactionHash': 'hash-1'};
      final created = await create();
      expect(created!.hash, 'hash-1');
      expect(created.scUid, isNull);
    });

    test('an empty or non-text contract UID counts as none', () async {
      node.createAnswer = {'Success': true, 'TransactionHash': 'hash-1', 'SmartContractUID': ''};
      expect((await create())!.scUid, isNull);

      node.createAnswer = {'Success': true, 'TransactionHash': 'hash-1', 'SmartContractUID': 7};
      expect((await create())!.scUid, isNull);
    });

    test('a refused create returns nothing, even when it names a contract UID', () async {
      node.createAnswer = {'Success': false, 'Message': 'refused', 'SmartContractUID': 'created:1'};
      expect(await create(), isNull);
    });
  });

  group("the ceremony's contract UID", () {
    /// Runs the ceremony against the fixture until its first status poll
    /// reports it completed.
    Future<ProviderContainer> completedCeremony() async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(mpcCeremonyProvider.notifier).startCeremony(_owner);
      for (var i = 0; i < 100 && container.read(mpcCeremonyProvider).phase != MpcCeremonyPhase.ceremonyCompleted; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(container.read(mpcCeremonyProvider).phase, MpcCeremonyPhase.ceremonyCompleted);
      return container;
    }

    Future<MpcCeremonyState> afterCreate(ProviderContainer container) async {
      await container.read(mpcCeremonyProvider.notifier).createContract(name: 'vBTC', description: 'vault', ticker: 'VBTC');
      final state = container.read(mpcCeremonyProvider);
      expect(state.isContractCreated, isTrue);
      expect(state.contractHash, 'hash-1');
      return state;
    }

    test('is the one the create answered, over the one the completed ceremony named', () async {
      node.ceremonyUid = 'ceremony:1';
      final container = await completedCeremony();
      expect(container.read(mpcCeremonyProvider).contractUid, 'ceremony:1');

      expect((await afterCreate(container)).contractUid, 'created:1');
    });

    test('falls back to the one the completed ceremony named when the create answers none', () async {
      node.ceremonyUid = 'ceremony:1';
      node.createAnswer = {'Success': true, 'TransactionHash': 'hash-1'};
      final container = await completedCeremony();

      expect((await afterCreate(container)).contractUid, 'ceremony:1');
    });

    test('is the one the create answered when the ceremony named none', () async {
      final container = await completedCeremony();
      expect(container.read(mpcCeremonyProvider).contractUid, isNull);

      expect((await afterCreate(container)).contractUid, 'created:1');
    });

    test('is unknown when neither the create nor the ceremony names one', () async {
      node.ceremonyUid = '';
      node.createAnswer = {'Success': true, 'TransactionHash': 'hash-1'};
      final container = await completedCeremony();

      expect((await afterCreate(container)).contractUid, isNull);
    });
  });

  group('VBtcOnboard.waitForCreatedToken', () {
    ProviderContainer wizard() {
      final container = ProviderContainer(overrides: [
        mpcCeremonyProvider.overrideWith((ref) => _CreatedCeremony(ref)),
        tokenizedBitcoinListProvider.overrideWith((ref) => _FakeVaultList(ref)),
        vBtcOnboardProvider.overrideWith(() => _WizardAtTokenize()),
      ]);
      addTearDown(container.dispose);
      // Keep the list alive as the app's screens do.
      container.listen(tokenizedBitcoinListProvider, (_, __) {});
      return container;
    }

    void list(ProviderContainer container, List<TokenizedBitcoin> tokens) =>
        (container.read(tokenizedBitcoinListProvider.notifier) as _FakeVaultList).show(tokens);

    test('keeps the created UID and waits for the vault', () {
      final container = wizard();
      container.read(vBtcOnboardProvider.notifier).waitForCreatedToken('created:1');

      final state = container.read(vBtcOnboardProvider);
      expect(state.createdScIdentifier, 'created:1');
      expect(state.processingState, VBtcProcessingState.waitingForTokenization);
      expect(state.step, VBtcOnboardStep.tokenize);
    });

    test("adopts the vault listed under that UID and owned by the wizard's account, not an older one", () {
      final container = wizard();
      container.read(vBtcOnboardProvider.notifier).waitForCreatedToken('created:1');

      list(container, [_vault('older:1')]);
      expect(container.read(vBtcOnboardProvider).tokenizedBtc, isNull);
      expect(container.read(vBtcOnboardProvider).step, VBtcOnboardStep.tokenize);

      final created = _vault('created:1');
      list(container, [_vault('older:1'), created]);

      final state = container.read(vBtcOnboardProvider);
      expect(state.tokenizedBtc, created);
      expect(state.step, VBtcOnboardStep.transferBtcToVbtc);
      expect(state.processingState, VBtcProcessingState.ready);
    });

    test('does not adopt a vault listed under that UID with another owner, and stops waiting', () {
      final container = wizard();
      container.read(vBtcOnboardProvider.notifier).waitForCreatedToken('created:1');

      list(container, [_vault('older:1'), _vault('created:1', owner: 'xSomeoneElse')]);

      final state = container.read(vBtcOnboardProvider);
      expect(state.tokenizedBtc, isNull);
      expect(state.step, VBtcOnboardStep.tokenize);
      expect(state.processingState, VBtcProcessingState.ready);
    });

    test('with no created UID it adopts nothing and keeps waiting', () {
      final container = wizard();
      container.read(vBtcOnboardProvider.notifier).waitForCreatedToken(null);

      list(container, [_vault('older:1'), _vault('created:1')]);

      final state = container.read(vBtcOnboardProvider);
      expect(state.createdScIdentifier, isNull);
      expect(state.tokenizedBtc, isNull);
      expect(state.step, VBtcOnboardStep.tokenize);
      expect(state.processingState, VBtcProcessingState.waitingForTokenization);
    });
  });
}
