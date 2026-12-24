import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/features/account_update/account_update_copy.dart';
import 'package:rbx_wallet/features/account_update/providers/account_update_controller.dart';
import 'package:rbx_wallet/features/account_update/screens/account_update_screen.dart';

void main() {
  const valid = 'x8PkN3pAHSPXCpvE7K89hzXWTVrk98YcL8';

  Future<AccountUpdateDestination? Function()> open(WidgetTester tester, Widget dialog) async {
    AccountUpdateDestination? result;
    var done = false;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await showDialog<AccountUpdateDestination>(context: context, builder: (_) => dialog);
            done = true;
          },
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    return () {
      expect(done, isTrue);
      return result;
    };
  }

  Finder useButton() => find.text(AccountUpdateCopy.useThisAccount);

  testWidgets('a saved account needs only the confirmation', (tester) async {
    final result = await open(
        tester,
        const ExistingAccountDialog(accounts: [
          AccountUpdateExistingAccount(address: valid, btcAddress: 'tb1qmine000000', label: 'Main'),
        ], needsBtc: true));

    expect(find.text(AccountUpdateCopy.existingBtcLabel), findsNothing);
    await tester.tap(useButton());
    await tester.pumpAndSettle();
    expect(find.byType(ExistingAccountDialog), findsOneWidget, reason: 'not confirmed yet');

    await tester.tap(find.text(AccountUpdateCopy.existingConfirm));
    await tester.pump();
    await tester.tap(useButton());
    await tester.pumpAndSettle();
    final d = result();
    expect(d!.address, valid);
    expect(d.btcAddress, 'tb1qmine000000');
    expect(d.existing, isTrue);
  });

  testWidgets('a typed address is checked, and BTC asks for a Bitcoin address', (tester) async {
    final result = await open(tester, const ExistingAccountDialog(accounts: [], needsBtc: true));

    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'xRBXnotAllowed');
    await tester.pump();
    expect(find.text(AccountUpdateCopy.existingAddressInvalid), findsOneWidget);

    await tester.enterText(fields.at(0), valid);
    await tester.enterText(fields.at(1), 'tb1qq0pz2ljvx9tqk3ym0sd3wdrgklqnlvkrq6vjwy');
    await tester.tap(find.text(AccountUpdateCopy.existingConfirm));
    await tester.pump();
    expect(find.text(AccountUpdateCopy.existingAddressInvalid), findsNothing);
    await tester.tap(useButton());
    await tester.pumpAndSettle();
    final d = result();
    expect(d!.address, valid);
    expect(d.btcAddress, 'tb1qq0pz2ljvx9tqk3ym0sd3wdrgklqnlvkrq6vjwy');
  });
}
