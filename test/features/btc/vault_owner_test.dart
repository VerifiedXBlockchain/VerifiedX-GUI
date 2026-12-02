import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/features/btc/vault_owner.dart';

void main() {
  // The detail screens offer a vault's deposit address only when this holds.
  test('the on-chain owner among the wallet\'s own addresses owns the vault', () {
    expect(vaultOwnerIsOneOf('xOwner', ['xOther', 'xOwner']), isTrue);
  });

  test('a wallet that only holds a balance on the vault does not own it', () {
    expect(vaultOwnerIsOneOf('xSomeoneElse', ['xHolder', 'xHolder2']), isFalse);
  });

  test('a web session holding neither key for the owner does not own it', () {
    // The page's address can name the owner while the session holds other keys.
    expect(vaultOwnerIsOneOf('xOwner', ['xSession', null]), isFalse);
    expect(vaultOwnerIsOneOf('xOwner', [null, null]), isFalse);
    expect(vaultOwnerIsOneOf('xOwner', ['xSession', 'xOwner']), isTrue);
  });

  test('an unknown owner never matches', () {
    expect(vaultOwnerIsOneOf(null, [null, 'xA']), isFalse);
    expect(vaultOwnerIsOneOf('', ['', 'xA']), isFalse);
  });
}
