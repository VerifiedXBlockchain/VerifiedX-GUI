import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:rbx_wallet/features/token/components/token_list_tile.dart';
import 'package:rbx_wallet/features/token/models/token_account.dart';
import 'package:rbx_wallet/features/token/models/token_sc_feature.dart';
import 'package:rbx_wallet/l10n/generated/app_localizations.dart';

const account = TokenAccount(
  smartContractId: 'sc-1',
  name: 'Test Token',
  ticker: 'TKR',
  balance: 12.5,
  lockedBalance: 0,
  decimalPlaces: 2,
);

Future<void> pumpHost(WidgetTester tester, {required bool interactive, TokenScFeature? token}) async {
  await tester.pumpWidget(ProviderScope(
    child: MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: TokenListTile(
          address: 'RBxHolder0001',
          tokenAccount: account,
          token: token,
          interactive: interactive,
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an interactive token row is a button named by its visible title', (tester) async {
    await pumpHost(tester, interactive: true);

    expect(find.bySemanticsLabel(RegExp(r'^\[TKR\] Test Token')), findsOneWidget);

    final data = tester.getSemantics(find.byType(ListTile)).getSemanticsData();
    expect(data.label, startsWith('[TKR] Test Token'));
    expect(data.label, contains('Balance: 12.5'));
    expect(data.hasFlag(SemanticsFlag.isButton), isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);
  });

  testWidgets('a non-interactive token row is not a button', (tester) async {
    await pumpHost(tester, interactive: false);

    final data = tester.getSemantics(find.byType(ListTile)).getSemanticsData();
    expect(data.hasFlag(SemanticsFlag.isButton), isFalse);
    expect(data.hasAction(SemanticsAction.tap), isFalse);
  });

  testWidgets('a token row draws a PNG icon', (tester) async {
    final png = base64Encode(img.encodePng(img.Image(width: 64, height: 64)));
    await pumpHost(tester, interactive: true, token: TokenScFeature(name: 'Test Token', ticker: 'TKR', imageBase64: png));

    expect(find.byType(Image), findsOneWidget);
    expect(find.byIcon(Icons.toll), findsNothing);
  });

  testWidgets('a token row shows the placeholder for an icon that is not PNG or JPEG', (tester) async {
    final webp = base64Encode([...ascii.encode('RIFF'), 0x24, 0, 0, 0, ...ascii.encode('WEBPVP8L'), 0x18, 0, 0, 0, 0x2F, 0, 0, 0]);
    await pumpHost(tester, interactive: true, token: TokenScFeature(name: 'Test Token', ticker: 'TKR', imageBase64: webp));

    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.toll), findsOneWidget);
  });
}
