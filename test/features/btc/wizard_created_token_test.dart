import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/features/btc/models/tokenized_bitcoin.dart';
import 'package:rbx_wallet/features/btc/providers/tokenized_btc_onboard_provider.dart';

TokenizedBitcoin _vault(String uid, String deposit, {double balance = 0, int version = 2, String owner = 'xA'}) => TokenizedBitcoin(
      id: 0,
      smartContractUid: uid,
      rbxAddress: owner,
      btcAddress: deposit,
      balance: balance,
      tokenName: uid,
      tokenDescription: '',
      smartContractMainId: 0,
      isPublished: true,
      version: version,
    );

void main() {
  // Account A already owns m1 (funded) and m2 when the wizard creates a third
  // vault for it. The ceremony names the new contract's UID, not its deposit
  // address.
  final m1 = _vault('m1', 'tb1pe73cu2z9', balance: 0.0001);
  final m2 = _vault('m2', 'tb1pm2deposit');
  final created = _vault('fr-wiz', 'tb1p2qeckjxs');

  test("an account that already owns vaults gets the wizard's new vault, not its first one", () {
    expect(wizardCreatedToken([m1, m2, created], scIdentifier: 'fr-wiz', ownerAddress: 'xA'), created);
  });

  test('a legacy first vault is passed over the same way', () {
    final legacy = _vault('legacy', 'bc1qlegacy', balance: 0.5, version: 1);
    expect(wizardCreatedToken([legacy, created], scIdentifier: 'fr-wiz', ownerAddress: 'xA'), created);
  });

  test('nothing matches until the new contract is listed', () {
    expect(wizardCreatedToken([m1, m2], scIdentifier: 'fr-wiz', ownerAddress: 'xA'), isNull);
  });

  test('without the created contract UID no vault is guessed', () {
    expect(wizardCreatedToken([m1, m2, created], scIdentifier: null, ownerAddress: 'xA'), isNull);
    expect(wizardCreatedToken([m1, m2, created], scIdentifier: '', ownerAddress: 'xA'), isNull);
  });

  test('a vault under the created UID owned by another address is not adopted', () {
    final foreign = _vault('fr-wiz', 'tb1p2qeckjxs', owner: 'xSomeoneElse');
    expect(wizardCreatedToken([m1, m2, foreign], scIdentifier: 'fr-wiz', ownerAddress: 'xA'), isNull);
    expect(wizardCreatedToken([foreign, created], scIdentifier: 'fr-wiz', ownerAddress: 'xA'), created);
  });

  test('a vault of the same owner under another UID is not adopted', () {
    final other = _vault('fr-other', 'tb1p2qeckjxs');
    expect(wizardCreatedToken([m1, m2, other], scIdentifier: 'fr-wiz', ownerAddress: 'xA'), isNull);
  });

  test('without a chosen owner no vault is adopted', () {
    expect(wizardCreatedToken([created], scIdentifier: 'fr-wiz', ownerAddress: null), isNull);
  });
}
