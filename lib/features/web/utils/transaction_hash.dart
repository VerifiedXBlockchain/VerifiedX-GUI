import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:rbx_wallet/core/app_constants.dart';

/// The node's transaction hash, worked out in the page from the transaction
/// the page built (a port of the SDK's `transactionHash`).
///
/// The node does not hash the JSON text of the request. It hashes the fields
/// it reads from it, one after the other: Timestamp, FromAddress, ToAddress,
/// Amount, Fee, Nonce, the transaction type's name, Data, and UnlockTime when
/// it is set. The hash is the SHA-256 of the SHA-256's lower-case hex text.
class TransactionHash {
  /// The node's transaction type names by number.
  static const _typeNames = [
    'TX',
    'NODE',
    'NFT_MINT',
    'NFT_TX',
    'NFT_BURN',
    'NFT_SALE',
    'ADNR',
    'DSTR',
    'VOTE_TOPIC',
    'VOTE',
    'RESERVE',
    'SC_MINT',
    'SC_TX',
    'SC_BURN',
    'FTKN_MINT',
    'FTKN_TX',
    'FTKN_BURN',
    'TKNZ_MINT',
    'TKNZ_TX',
    'TKNZ_BURN',
    'TKNZ_WD_ARB',
    'TKNZ_WD_OWNER',
    'VBTC_V2_VALIDATOR_REGISTER',
    'VBTC_V2_VALIDATOR_HEARTBEAT',
    'VBTC_V2_VALIDATOR_EXIT',
    'VBTC_V2_CONTRACT_CREATE',
    'VBTC_V2_TRANSFER',
    'VBTC_V2_WITHDRAWAL_REQUEST',
    'VBTC_V2_WITHDRAWAL_COMPLETE',
    'VBTC_V2_WITHDRAWAL_CANCEL',
    'VBTC_V2_WITHDRAWAL_VOTE',
    'VFX_SHIELD',
    'VFX_UNSHIELD',
    'VFX_PRIVATE_TRANSFER',
    'VBTC_V2_SHIELD',
    'VBTC_V2_UNSHIELD',
    'VBTC_V2_PRIVATE_TRANSFER',
    'VBTC_V2_BRIDGE_LOCK',
    'VBTC_V2_BRIDGE_UNLOCK',
    'VBTC_V2_BRIDGE_POOL_UNLOCK',
    'VBTC_V2_BRIDGE_EXIT_TO_BTC',
    'VBTC_V2_BRIDGE_EXIT_TO_BTC_COMPLETE',
    'VBTC_V2_BRIDGE_EXIT_TO_BTC_FAIL',
    'VBTC_V2_BTC_REPORT',
    'VBTC_V2_COIN_PIN',
    'VBTC_V2_BTC_REORG',
    'VBTC_V2_VAULT_REKEY',
  ];

  static final _known = <String>{};
  static final _hashText = RegExp(r'^[0-9a-fA-F]{64}$');

  /// The name the node hashes for [type]. Null for an unknown type and for the
  /// private types, whose hash covers other fields and isn't ported.
  static String? typeName(int type) {
    final isPrivate = type >= TxType.vfxShield && type <= TxType.vbtcV2PrivateTransfer;
    return type >= 0 && type < _typeNames.length && !isPrivate ? _typeNames[type] : null;
  }

  /// Whether [text] has the form of a transaction hash.
  static bool looksLikeHash(String text) => _hashText.hasMatch(text.trim());

  /// Whether the page worked out [hash] itself, from a transaction it built or checked.
  static bool isKnown(String hash) => _known.contains(hash);

  /// Whether [hash] is the hash of [transaction] as the page built it. A match
  /// is remembered, which is what lets the page sign it.
  ///
  /// Networks differ in how they read Data (see [reserialisedData] and
  /// [verbatimData]), and the page can't tell which one a node uses, so either
  /// form matches.
  static bool matches(Map<String, dynamic> transaction, String hash) {
    final data = transaction['Data'];
    return {reserialisedData(data), verbatimData(data)}.any((text) => matchesPreimage(preimage(transaction, text), hash));
  }

  /// Like [matches], for a preimage the caller put together.
  static bool matchesPreimage(String? preimage, String hash) {
    if (preimage == null || hashOf(preimage) != hash) {
      return false;
    }
    _known.add(hash);
    return true;
  }

  static String hashOf(String preimage) => _sha256Hex(_sha256Hex(preimage));

  /// The text the node hashes for [transaction], with [data] as its Data text.
  /// Null when [typeName] is.
  static String? preimage(Map<String, dynamic> transaction, String data) {
    final type = typeName(transaction['TransactionType']);
    if (type == null) {
      return null;
    }
    return [
      transaction['Timestamp'],
      transaction['FromAddress'],
      transaction['ToAddress'],
      decimalText(transaction['Amount']),
      decimalText(transaction['Fee']),
      transaction['Nonce'],
      type,
      data,
      transaction['UnlockTime'] ?? '',
    ].join();
  }

  /// An Amount or Fee as the node writes it: every digit without an exponent,
  /// and a point in whole numbers. 1 is "1.0" and 0.00002 is "0.00002".
  static String decimalText(num value) {
    if (value == 0) {
      return '0.0';
    }
    final parts = _digits(value);
    final text = _plain(parts.digits, parts.exponent);
    return "${value < 0 ? '-' : ''}$text${text.contains('.') ? '' : '.0'}";
  }

  /// Data as a node that reads it into objects writes it back: numbers and
  /// string escapes take .NET's form. Empty for null.
  static String reserialisedData(dynamic data) {
    if (data == null) {
      return '';
    }
    // Works on the JSON text the request carries, not on the values: compiled
    // to JavaScript a whole double is written without a point, and the node
    // tells the two apart by the text.
    return jsonEncode(data).replaceAllMapped(_jsonToken, (match) {
      final token = match[0]!;
      if (token.startsWith('"')) {
        return _nodeString(jsonDecode(token));
      }
      return token.contains(RegExp('[.eE]')) ? _nodeDouble(double.parse(token)) : token;
    });
  }

  /// Data as a node that keeps the request's text reads it: an object or a
  /// list is its exact JSON text, and a string is the string itself.
  static String verbatimData(dynamic data) {
    if (data is String) {
      return data;
    }
    return data is Map || data is List ? jsonEncode(data) : reserialisedData(data);
  }

  static final _jsonToken = RegExp(r'"[^"\\]*(?:\\.[^"\\]*)*"|-?[0-9][0-9.eE+-]*');

  static String _sha256Hex(String text) => sha256.convert(utf8.encode(text)).toString();

  /// The shortest digits that read back as [value], and the power of ten of the first one.
  static _Digits _digits(num value) {
    final parts = value.toDouble().abs().toStringAsExponential().split('e');
    return _Digits(parts[0].replaceFirst('.', ''), int.parse(parts[1]));
  }

  static String _plain(String digits, int exponent) {
    if (exponent < 0) {
      return "0.${'0' * (-exponent - 1)}$digits";
    }
    if (digits.length <= exponent + 1) {
      return digits.padRight(exponent + 1, '0');
    }
    return '${digits.substring(0, exponent + 1)}.${digits.substring(exponent + 1)}';
  }

  /// A double as .NET writes it: 1E-05, 0.0001, 1234567890123456.8, 1E+21.
  static String _nodeDouble(double value) {
    if (value == 0) {
      return '0.0';
    }
    final parts = _digits(value);
    final digits = parts.digits;
    final exponent = parts.exponent;
    final largest = digits.length > 15 ? digits.length : 15;
    if (exponent >= -4 && exponent < largest) {
      return decimalText(value);
    }
    final mantissa = digits.length > 1 ? '${digits[0]}.${digits.substring(1)}' : digits;
    final power = exponent.abs().toString().padLeft(2, '0');
    return "${value < 0 ? '-' : ''}${mantissa}E${exponent < 0 ? '-' : '+'}$power";
  }

  static const _shortEscapes = {
    0x22: r'\"',
    0x5c: r'\\',
    0x0a: r'\n',
    0x0d: r'\r',
    0x09: r'\t',
    0x08: r'\b',
    0x0c: r'\f',
  };

  static String _nodeString(String value) {
    final out = StringBuffer('"');
    for (final code in value.codeUnits) {
      final short = _shortEscapes[code];
      if (short != null) {
        out.write(short);
      } else if (code < 0x20 || code == 0x85 || code == 0x2028 || code == 0x2029) {
        out.write('\\u${code.toRadixString(16).padLeft(4, '0')}');
      } else {
        out.writeCharCode(code);
      }
    }
    out.write('"');
    return out.toString();
  }
}

class _Digits {
  final String digits;
  final int exponent;

  const _Digits(this.digits, this.exponent);
}
