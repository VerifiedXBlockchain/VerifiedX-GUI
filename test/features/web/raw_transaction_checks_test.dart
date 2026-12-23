import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/app.dart';
import 'package:rbx_wallet/core/app_constants.dart';
import 'package:rbx_wallet/core/services/base_service.dart';
import 'package:rbx_wallet/features/btc_web/utils/vbtc_multi_allocator.dart';
import 'package:rbx_wallet/features/keygen/models/keypair.dart';
import 'package:rbx_wallet/features/raw/raw_service.dart';
import 'package:rbx_wallet/features/web/utils/raw_transaction.dart';
import 'package:rbx_wallet/features/web/utils/signature_check.dart';
import 'package:rbx_wallet/features/web/utils/transaction_hash.dart';
import 'package:rbx_wallet/l10n/l10n_helper.dart';

import 'fake_raw_node.dart';

const _to = 'xMzSHmGehdb9KUnPoLoJf3t53hvrVcwMpb';
const _sc = '2753a6aa121c4a008672da90492bc98d:1795931444';

class _Case {
  final String name;
  final int type;
  final double amount;
  final String to;
  final dynamic data;
  final int? unlockHours;
  final bool fromVault;

  const _Case(this.name, this.type, {this.amount = 0, this.to = _to, this.data, this.unlockHours, this.fromVault = false});

  Keypair get keypair => fromVault ? testVaultKeypair : testKeypair;
}

Map<String, dynamic> _token(String function, [Map<String, dynamic> extra = const {}]) =>
    {'Function': function, 'ContractUID': _sc, 'FromAddress': 'xFrom', ...extra};

/// One of each transaction the web wallet builds, with Data in its real shape.
final _cases = [
  const _Case('send VFX', TxType.rbxTransfer, amount: 1.25),
  const _Case('send a whole amount', TxType.rbxTransfer, amount: 5),
  const _Case('send the smallest amount', TxType.rbxTransfer, amount: 1e-8),
  const _Case('send from a vault', TxType.rbxTransfer, amount: 2, unlockHours: 24, fromVault: true),
  const _Case('create a VFX domain', TxType.adnr, amount: 5, to: 'Adnr_Base', data: {'Function': 'AdnrCreate()', 'Name': 'alice'}),
  const _Case('create a BTC domain', TxType.adnr, amount: 5, to: 'Adnr_Base', data: {
    'Function': 'BTCAdnrCreate()',
    'Name': 'alice',
    'BTCAddress': 'tb1qexample',
    'Message': '1766400000',
    'Signature': 'H4sI/abc+def==.02ab',
  }),
  const _Case('transfer a domain', TxType.adnr, amount: 5, data: {'Function': 'AdnrTransfer()', 'Name': 'alice'}),
  const _Case('mint an NFT', TxType.nftMint, data: [
    {'Function': 'Mint()', 'ContractUID': _sc, 'Data': 'H4sIAAAAAAAAA+1Y/w==', 'MD5List': 'photo é.png::00ff'}
  ]),
  const _Case('transfer an NFT', TxType.nftTx, data: [
    {'Function': 'Transfer()', 'ContractUID': _sc, 'ToAddress': _to, 'Data': 'H4sI/+==', 'Locators': 'NA', 'MD5List': 'a.png::1<>b.png::2'}
  ]),
  const _Case('transfer an NFT from a vault', TxType.nftTx, unlockHours: 24, fromVault: true, data: [
    {'Function': 'Transfer()', 'ContractUID': _sc, 'ToAddress': _to, 'Data': 'H4sI/+==', 'Locators': 'NA', 'MD5List': 'NA'}
  ]),
  const _Case('evolve an NFT', TxType.nftTx, data: [
    {'Function': 'ChangeEvolveStateSpecific()', 'ContractUID': _sc, 'FromAddress': 'xFrom', 'ToAddress': _to, 'NewEvoState': 1, 'Data': 'H4sI'}
  ]),
  const _Case('burn an NFT', TxType.nftBurn, data: [
    {'Function': 'Burn()', 'ContractUID': _sc, 'FromAddress': 'xFrom'}
  ]),
  const _Case('start a sale', TxType.nftSale, data: {
    'Function': 'Sale_Start()',
    'ContractUID': _sc,
    'NextOwner': _to,
    'SoldFor': 0.000015,
    'KeySign': 'KCINMZWJSW1690849962',
    'BidSignature': 'MEUC//+=.abc',
    'Locators': 'NA',
  }),
  const _Case('complete a sale, first part', TxType.nftSale, amount: 9.5, data: '{"Function":"Sale_Complete()","ContractUID":"$_sc"}'),
  const _Case('publish a shop', TxType.dstShop, amount: 10, to: 'DecShop_Base', data: {
    'Function': 'DecShopCreate()',
    'DecShop': {'Name': 'Shop "é"', 'Description': 'line\nbreak', 'IsOffline': false, 'HostingType': 0, 'Id': null}
  }),
  const _Case('activate a vault', TxType.reserve,
      amount: 4, to: 'Reserve_Base', fromVault: true, data: {'Function': 'Register()', 'RecoveryAddress': 'xRecovery'}),
  _Case('create a token', TxType.tokenDeploy, data: [
    {'Function': 'TokenDeploy()', 'ContractUID': _sc, 'Data': 'H4sI', 'MD5List': 'NA'}
  ]),
  _Case('mint tokens', TxType.tokenTx, to: 'Token_Base', data: _token('TokenMint()', {'Amount': 100.0, 'TokenTicker': 'T', 'TokenName': 'Test'})),
  _Case('transfer tokens', TxType.tokenTx,
      data: _token('TokenTransfer()', {'ToAddress': _to, 'Amount': 0.00001, 'TokenTicker': 'T', 'TokenName': 'Test'})),
  _Case('burn tokens', TxType.tokenTx, to: 'Token_Base', data: _token('TokenBurn()', {'Amount': 1.5})),
  _Case('pause a token', TxType.tokenTx, to: 'Token_Base', data: _token('TokenPause()', {'Pause': true})),
  _Case('ban an address', TxType.tokenTx, to: 'Token_Base', data: _token('TokenBanAddress()', {'BanAddress': _to})),
  _Case('change a token owner', TxType.tokenTx, data: _token('TokenContractOwnerChange()', {'ToAddress': _to})),
  _Case('vote on a topic', TxType.tokenTx, data: _token('TokenVoteTopicCast()', {'TopicUID': 'abc1766400000', 'VoteType': 1})),
  const _Case('transfer vBTC ownership', TxType.tokenizeTx, data: [
    {'Function': 'Transfer()', 'ContractUID': _sc, 'ToAddress': _to, 'Data': 'H4sI', 'Locators': 'NA', 'MD5List': 'NA'}
  ]),
  _Case('transfer vBTC from several contracts', TxType.vbtcV2Transfer,
      data: buildVbtcMultiTransferData(fromAddress: 'xFrom', toAddress: _to, totalAmount: 0.00001, inputs: const [
        VbtcAllocationInput(scIdentifier: 'a:1', amount: 0.000007),
        VbtcAllocationInput(scIdentifier: 'b:2', amount: 0.000003),
      ])),
  _Case('raise a withdrawal fee', TxType.vbtcV2CoinPin, data: {
    'Function': 'VBTCWithdrawalFeeBump()',
    'ContractUID': _sc,
    'WithdrawalRequestHash': 'ab' * 32,
    'FeeRate': 12,
  }),
];

void main() {
  void use(FakeRawNode node) => BaseService.httpClientAdapterOverride = node;

  Future<RawTransactionResult> generate(_Case c) => RawTransaction.generate(
        keypair: c.keypair,
        toAddress: c.to,
        amount: c.amount,
        txType: c.type,
        data: c.data,
        unlockHours: c.unlockHours,
      );

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    rootNavigatorKey = GlobalKey<NavigatorState>();
  });

  setUp(() => BaseService.suppressErrors = true);
  tearDown(() => BaseService.httpClientAdapterOverride = null);

  for (final verbatim in [false, true]) {
    group(verbatim ? 'a node that keeps the text of Data' : 'a node that reads Data into objects', () {
      for (final c in _cases) {
        test('${c.name} is signed', () async {
          final node = FakeRawNode(verbatim: verbatim);
          use(node);
          final result = await generate(c);
          expect(result.txData, isNotNull, reason: '${result.refusalMessage}');
          expect(
            signatureIsValid(message: result.txData!['Hash'], address: c.keypair.address, signature: result.txData!['Signature']),
            isTrue,
          );
          expect(node.paths.map((p) => p.split('/').first), ['timestamp', 'nonce', 'fee', 'hash']);
          expect(node.bodies.join(), isNot(contains(result.txData!['Signature'])));
        });
      }
    });
  }

  test('a hash of another transaction is refused, with a reason', () async {
    final other = sha256.convert('another transaction'.codeUnits).toString();
    final node = FakeRawNode(hashOverride: other);
    use(node);
    final result = await generate(_cases.first);
    expect(result.txData, isNull);
    expect(result.refusalMessage, globalL10n.webSigningAnswerMismatch);
    expect(node.signatures, isEmpty);
    expect(node.paths, isNot(contains(startsWith('send'))));
  });

  test('getHash gives a reason only when the answer was the problem', () async {
    final service = RawService();
    final transaction =
        RawTransaction.buildTransaction(toAddress: _to, fromAddress: 'xFrom', type: 0, amount: 3, nonce: 1, timestamp: 1, fee: 0.00001);
    use(FakeRawNode(hashOverride: '0' * 64));
    expect(await service.getHash(transaction), isNull);
    expect(service.hashError, globalL10n.webSigningAnswerMismatch);
    use(FakeRawNode());
    expect(await service.getHash(transaction), isNotNull);
    expect(service.hashError, isNull);
  });

  test('a fee that Core would refuse is not signed', () async {
    for (final fee in [1.0, 5000.5, -0.1]) {
      final node = FakeRawNode(answers: {
        '/fee': {'Result': 'Success', 'Fee': fee}
      });
      use(node);
      final result = await generate(_cases.first);
      expect(result.txData, isNull);
      expect(result.refusalMessage, globalL10n.webSigningAnswerMismatch);
      expect(node.paths.map((p) => p.split('/').first), ['timestamp', 'nonce', 'fee']);
    }
    use(FakeRawNode(answers: {
      '/fee': {'Result': 'Success', 'Fee': 0.99999999}
    }));
    expect((await generate(_cases.first)).txData, isNotNull);
  });

  group('creating a contract', () {
    Future<List<dynamic>> create(FakeRawNode node) async {
      use(node);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final ref = container.read(Provider<Ref>((ref) => ref));
      return [
        await RawService().compileAndMintSmartContract({'Name': 'My art'}, testKeypair, ref),
        await RawService().compileAndMintSmartContractAndGetHash({'Name': 'My art'}, testKeypair, ref, TxType.tokenDeploy),
      ];
    }

    test('signs and sends what creates one', () async {
      for (final function in ['Mint()', 'TokenDeploy()']) {
        final node = FakeRawNode(answers: {
          '/smart-contract-data/': [
            {'Function': function, 'ContractUID': _sc, 'Data': 'H4sI', 'MD5List': 'NA'}
          ]
        });
        expect(await create(node), [true, 'sent']);
        expect(node.paths.where((p) => p.startsWith('send')), hasLength(2));
      }
    });

    test('signs nothing else', () async {
      final node = FakeRawNode(answers: {
        '/smart-contract-data/': [
          {'Function': 'Transfer()', 'ContractUID': _sc, 'ToAddress': _to}
        ]
      });
      expect(await create(node), [false, null]);
      expect(node.signatures, isEmpty);
      expect(node.paths.toSet(), {'smart-contract-data/'});
    });
  });

  group('getSignature', () {
    Future<String?> sign(String message) =>
        RawTransaction.getSignature(message: message, privateKey: testKeypair.private, publicKey: testKeypair.public);

    test('refuses a hash the page did not work out, in any spelling', () async {
      final hash = sha256.convert('unknown'.codeUnits).toString();
      for (final message in [hash, hash.toUpperCase(), ' $hash', '$hash\n']) {
        expect(await sign(message), isNull);
      }
    });

    test('signs a hash the page worked out', () async {
      final hash = TransactionHash.hashOf('a preimage');
      expect(await sign(hash), isNull);
      expect(TransactionHash.matchesPreimage('a preimage', hash), isTrue);
      expect(await sign(hash), isNotNull);
      expect(await sign(hash.toUpperCase()), isNull);
    });

    test('signs other texts as before', () async {
      for (final message in [_sc, 'KCINMZWJSW1690849962_150000000_xFrom', 'aBcDeFgH.1766400000', '1766400000xRecovery', 'a' * 32]) {
        expect(await sign(message), isNotNull);
      }
    });
  });

  group('sendTransaction', () {
    final transaction = {'Hash': 'h', 'Signature': 's'};

    test('sends once when the node accepts', () async {
      final node = FakeRawNode();
      use(node);
      expect((await RawService().sendTransaction(transactionData: transaction))!['Result'], 'Success');
      expect(node.paths, ['send/']);
    });

    test("gives the node's reason for a refusal", () async {
      use(FakeRawNode(
        sendResult: {'Result': 'Fail', 'Message': 'Transaction was not verified.'},
        verifyResult: {'Result': 'Fail', 'Message': 'Transaction was not verified. Error: Balance is too low.'},
      ));
      final result = await RawService().sendTransaction(transactionData: transaction);
      expect(result, {'Result': 'Fail', 'Message': 'Transaction was not verified. Error: Balance is too low.'});
    });

    test("keeps the send's own message when verifying gives no reason", () async {
      use(FakeRawNode(sendResult: {'Result': 'Fail', 'Message': 'Transaction conflicts with one already in the mempool.'}));
      final result = await RawService().sendTransaction(transactionData: transaction);
      expect(result!['Message'], 'Transaction conflicts with one already in the mempool.');
    });
  });
}
