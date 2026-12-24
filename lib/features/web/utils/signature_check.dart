import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dart_bip66/dart_bip66.dart';
import 'package:hex/hex.dart';
import 'package:pointycastle/api.dart' show PublicKeyParameter;
import 'package:pointycastle/digests/ripemd160.dart';
import 'package:pointycastle/ecc/api.dart';
import 'package:pointycastle/ecc/curves/secp256k1.dart';
import 'package:pointycastle/signers/ecdsa_signer.dart';
import 'package:rbx_wallet/features/web/utils/raw_transaction.dart';

const _mainnetPrefix = [0x3c];
const _testnetPrefix = [0x89];

/// A vault address has a longer prefix and drops the last two bytes of the
/// key's hash, so it keeps the length of a standard address.
const _vaultPrefix = [0x89, 0xb9, 0x21];
const _vaultHashBytes = 18;

/// Whether [signature], as [RawTransaction.getSignature] writes it, is a
/// signature of [message] by the key that owns [address]. Worked out in the
/// page, so a signature doesn't have to be sent anywhere to be checked.
bool signatureIsValid({required String message, required String address, required String signature}) {
  try {
    final parts = signature.split('.');
    if (parts.length != 2) {
      return false;
    }
    final publicKey = _base58Decode(parts[1]);
    // The signature leaves out the 04 that marks an uncompressed key.
    final uncompressedKey = [0x04, ...publicKey];
    if (publicKey.length != 64 || !_addressesOf(uncompressedKey).contains(address)) {
      return false;
    }

    final curve = ECCurve_secp256k1();
    final point = curve.curve.decodePoint(uncompressedKey);
    final decoded = der.decode(base64Decode(parts[0]));
    final verifier = ECDSASigner()..init(false, PublicKeyParameter<ECPublicKey>(ECPublicKey(point, curve)));
    return verifier.verifySignature(
      Uint8List.fromList(sha256.convert(utf8.encode(message)).bytes),
      ECSignature(_toBigInt(decoded.r), _toBigInt(decoded.s)),
    );
  } catch (_) {
    // A signature that can't be read isn't valid.
    return false;
  }
}

/// The addresses a public key has: on each network, and as a vault.
Set<String> _addressesOf(List<int> publicKey) {
  final hash = RIPEMD160Digest().process(Uint8List.fromList(sha256.convert(publicKey).bytes));
  return {
    _base58Check([..._mainnetPrefix, ...hash]),
    _base58Check([..._testnetPrefix, ...hash]),
    _base58Check([..._vaultPrefix, ...hash.take(_vaultHashBytes)]),
  };
}

String _base58Check(List<int> bytes) {
  final checksum = sha256.convert(sha256.convert(bytes).bytes).bytes.take(4);
  return RawTransaction.base58Encode([...bytes, ...checksum]);
}

/// The inverse of [RawTransaction.base58Encode]: each leading '1' is a zero byte.
List<int> _base58Decode(String text) {
  const alphabet = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz';
  var value = BigInt.zero;
  for (final char in text.split('')) {
    final digit = alphabet.indexOf(char);
    if (digit < 0) {
      throw FormatException('Not base58', text);
    }
    value = value * BigInt.from(58) + BigInt.from(digit);
  }
  var digits = value == BigInt.zero ? '' : value.toRadixString(16);
  if (digits.length.isOdd) {
    digits = '0$digits';
  }
  final leadingZeros = text.length - text.replaceFirst(RegExp('^1+'), '').length;
  return [...List.filled(leadingZeros, 0), ...HEX.decode(digits)];
}

BigInt _toBigInt(List<int> bytes) => BigInt.parse(HEX.encode(bytes), radix: 16);
