import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/features/web/utils/raw_transaction.dart';
import 'package:rbx_wallet/features/web/utils/signature_check.dart';

class _Key {
  final String private;
  final String public;
  final String testnet;
  final String mainnet;
  final String vault;

  const _Key(this.private, this.public, this.testnet, this.mainnet, this.vault);
}

/// Test keys from the SDK's signature vectors. The last one's public key starts with a zero byte.
const _keys = [
  _Key(
    '8fd970714df24d9ab6abc9fba4cd9a549825449972c97a521daa2101119d8be4',
    '0412b1e9063a9a8cf942cd5e77665d1e1ff4926a8d5f3e8c44aed1c5beb1603249c206a83e81e6f07edd1217a582bdd5190f3075767780450c7b0707c875073bed',
    'xNFvu6zV5UBraLJNYXiysPHCc7nc9dTayN',
    'RPEV5k3JQaWPbxZhfE5SXjKd9GwyMjRkQd',
    'xRBX9ndizZ6Q3cfy1e1iqdfcH1MEwNSTrS',
  ),
  _Key(
    'edb30ef8eef984895988879d93b4e68a0c8b3bee2b342fab8314f92594bc2d36',
    '048ea1901b578051bc95ebe2eaf58b38afea30ba07e9612237fdf4b73bf4552fa5ed1d1114198573dcb695c2cc0cf3cc6e57454e421d7667b202018b944dcbdb5a',
    'xMzSHmGehdb9KUnPoLoJf3t53hvrVcwMpb',
    'RNxzUQKU2jugM73iv39mKPvVas6DoTigEe',
    'xRBX8zWQi5CN5w6RJN27neit2RkcCWKFsZ',
  ),
  _Key(
    '58200dc15340a054dfe728d31ff6f78a4431e669405027a24b10809e6b07df2b',
    '0400666f9e2592fde375470b7e9532a14e7780cb60d5db85d9cd4941a180976d16d1874a28e10bd10410a23a74120b3cc87f37e270a937babe7d7435523f384f27',
    'xN7JnNbHjPaeS1GEpYrsynoaMaL9ysQKGQ',
    'RP5ry1e74VuBTdXZwFDLe8qztjVXE5QzVE',
    'xRBX9LxnwXgNHcQYt9ya4XmFjx9VswU9eB',
  ),
];

void main() {
  Future<String> sign(_Key key, String message) async =>
      (await RawTransaction.getSignature(message: message, privateKey: key.private, publicKey: key.public))!;

  test("a key's signature is valid for its standard and vault addresses", () async {
    for (final key in _keys) {
      final signature = await sign(key, 'a message, é');
      for (final address in [key.testnet, key.mainnet, key.vault]) {
        expect(signatureIsValid(message: 'a message, é', address: address, signature: signature), isTrue, reason: address);
      }
    }
  });

  test('another message, address or signer is not valid', () async {
    final signature = await sign(_keys[0], 'message');
    final other = await sign(_keys[1], 'message');
    final address = _keys[0].testnet;
    expect(signatureIsValid(message: 'message ', address: address, signature: signature), isFalse);
    expect(signatureIsValid(message: 'message', address: _keys[1].testnet, signature: signature), isFalse);
    expect(signatureIsValid(message: 'message', address: address, signature: other), isFalse);
    final swapped = '${other.split('.')[0]}.${signature.split('.')[1]}';
    expect(signatureIsValid(message: 'message', address: address, signature: swapped), isFalse);
  });

  test("a signature that can't be read is not valid", () async {
    final parts = (await sign(_keys[0], 'message')).split('.');
    for (final signature in ['', '.', parts[0], '${parts[0]}.', '.${parts[1]}', '${parts[0]}.0OIl', 'AAAA.${parts[1]}', '${parts.join('.')}.x']) {
      expect(signatureIsValid(message: 'message', address: _keys[0].testnet, signature: signature), isFalse, reason: signature);
    }
  });
}
