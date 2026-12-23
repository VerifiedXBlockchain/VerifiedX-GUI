import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/app.dart';
import 'package:rbx_wallet/core/app_constants.dart';
import 'package:rbx_wallet/core/models/web_session_model.dart';
import 'package:rbx_wallet/core/providers/web_session_provider.dart';
import 'package:rbx_wallet/core/services/base_service.dart';
import 'package:rbx_wallet/features/btc_web/models/btc_web_vbtc_token.dart';
import 'package:rbx_wallet/features/nft/models/web_nft.dart';
import 'package:rbx_wallet/features/token/models/web_fungible_token.dart';
import 'package:rbx_wallet/features/token/providers/web_token_actions_manager.dart';
import 'package:rbx_wallet/features/web/utils/transaction_hash.dart';
import 'package:rbx_wallet/l10n/generated/app_localizations.dart';

import '../web/fake_raw_node.dart';

const _to = 'xMzSHmGehdb9KUnPoLoJf3t53hvrVcwMpb';

final _fungible = WebFungibleToken(
  smartContractId: 'sc:1',
  name: 'Test Token',
  ticker: 'TKR',
  ownerAddress: 'xOwner',
  canMint: true,
  canBurn: true,
  canVote: false,
  isPaused: false,
  circulatingSupply: 0,
  initialSupply: 0,
  bannedAddresses: const [],
  createdAt: DateTime(2026),
);

void main() {
  const mismatch = "This was not signed, because the server's answer doesn't match what you asked for. "
      'Please try again. If it keeps happening, contact support.';

  Future<WebTokenActionsManager> open(WidgetTester tester, FakeRawNode node) async {
    BaseService.httpClientAdapterOverride = node;
    BaseService.suppressErrors = true;
    addTearDown(() => BaseService.httpClientAdapterOverride = null);
    final container = ProviderContainer(overrides: [
      webSessionProvider.overrideWith((ref) => WebSessionProvider(ref, WebSessionModel(keypair: testKeypair))),
    ]);
    addTearDown(container.dispose);
    rootNavigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: rootNavigatorKey,
        scaffoldMessengerKey: rootScaffoldMessengerKey,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: SizedBox()),
      ),
    ));
    return container.read(webTokenActionsManager);
  }

  /// Starts [action], answers its confirmation with [answer] when given, and
  /// returns its result.
  Future<bool?> run(WidgetTester tester, Future<bool?> Function() action, {String? answer}) async {
    late Future<bool?> result;
    await tester.runAsync(() async {
      result = action();
      await Future.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    if (answer != null) {
      await tester.tap(find.text(answer));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    final value = await tester.runAsync(() async {
      final value = await result;
      // The transaction list loads once a pending row was added to it.
      await Future.delayed(const Duration(milliseconds: 300));
      return value;
    });
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    return value;
  }

  group('a token transfer', () {
    Future<bool?> transfer(WebTokenActionsManager manager) => manager.transferAmount(_fungible, _to, testKeypair.address, 5);

    testWidgets('sends nothing signed when cancelled', (tester) async {
      final node = FakeRawNode();
      final manager = await open(tester, node);
      expect(await run(tester, () => transfer(manager), answer: 'Cancel'), isNull);
      expect(node.paths.last, startsWith('hash'));
      expect(node.signatures, isEmpty);
    });

    testWidgets('is sent once confirmed', (tester) async {
      final node = FakeRawNode();
      final manager = await open(tester, node);
      expect(await run(tester, () => transfer(manager), answer: 'Yes'), isTrue);
      expect(node.paths.where((p) => p.startsWith('send')), hasLength(1));
      expect(node.signatures, hasLength(1));
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets("shows the node's reason when it is refused", (tester) async {
      final node = FakeRawNode(
        sendResult: {'Result': 'Fail', 'Message': 'Transaction was not verified.'},
        verifyResult: {'Result': 'Fail', 'Message': 'Transaction was not verified. Error: Balance is too low.'},
      );
      final manager = await open(tester, node);
      expect(await run(tester, () => transfer(manager), answer: 'Yes'), isFalse);
      expect(find.text('Transaction was not verified. Error: Balance is too low.'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('is not offered for signing when the hash is for something else', (tester) async {
      final node = FakeRawNode(hashOverride: 'ab' * 32);
      final manager = await open(tester, node);
      expect(await run(tester, () => transfer(manager)), isFalse);
      expect(find.text(mismatch), findsOneWidget);
      expect(find.text('Yes'), findsNothing);
      expect(node.signatures, isEmpty);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });
  });

  group('a vBTC transfer', () {
    final token = BtcWebVbtcToken(
      name: 'vBTC',
      description: '',
      addresses: const {},
      address: 'xOwner',
      scIdentifier: 'sc:1',
      ownerAddress: 'xOwner',
      imageUrl: '',
      depositAddress: 'tb1qdeposit',
      globalBalance: 1,
      createdAt: DateTime.utc(2026),
      nft: WebNft.empty(),
      version: 2,
    );

    Map<String, dynamic> prepared(double amount) {
      final from = testKeypair.address;
      final data = jsonEncode({
        'Function': 'TransferVBTCV2()',
        'ContractUID': 'sc:1',
        'FromAddress': from,
        'ToAddress': _to,
        'Amount': amount,
      });
      final hash = TransactionHash.hashOf('1766400000$from${_to}0.00.00001047${TransactionHash.typeName(TxType.vbtcV2Transfer)}$data');
      return {'success': true, 'Hash': hash, 'Fee': 0.0000104, 'Timestamp': 1766400000, 'Nonce': 7, 'Data': data};
    }

    Future<bool?> transfer(WebTokenActionsManager manager) =>
        manager.transferVbtcV2(token: token, toAddress: _to, fromAddress: testKeypair.address, amount: 0.0004);

    testWidgets('sends nothing signed when cancelled', (tester) async {
      final node = FakeRawNode(answers: {'transfer/prepare': prepared(0.0004)});
      final manager = await open(tester, node);
      expect(await run(tester, () => transfer(manager), answer: 'Cancel'), isNull);
      expect(node.paths, hasLength(1));
    });

    testWidgets('is sent once confirmed', (tester) async {
      final node = FakeRawNode(answers: {
        'transfer/prepare': prepared(0.0004),
        'transfer/send': {'success': true, 'Hash': 'sent'},
      });
      final manager = await open(tester, node);
      expect(await run(tester, () => transfer(manager), answer: 'Transfer'), isTrue);
      expect(node.paths.where((p) => p.contains('/send/')), hasLength(1));
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });

    testWidgets('is not offered when another amount was prepared', (tester) async {
      final node = FakeRawNode(answers: {'transfer/prepare': prepared(0.4)});
      final manager = await open(tester, node);
      expect(await run(tester, () => transfer(manager)), isFalse);
      expect(find.text(mismatch), findsOneWidget);
      expect(node.paths, hasLength(1));
      await tester.pumpAndSettle(const Duration(seconds: 1));
    });
  });
}
