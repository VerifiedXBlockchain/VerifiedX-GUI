import 'dart:convert';

import 'package:rbx_wallet/core/app_constants.dart';
import 'package:rbx_wallet/features/btc_web/utils/vbtc_multi_allocator.dart';
import 'package:rbx_wallet/features/web/utils/contract_data_check.dart';
import 'package:rbx_wallet/features/web/utils/transaction_hash.dart';

// Core builds each vBTC transaction and hands the page its hash to sign.
// These checks rebuild that hash from the prepared fields and compare the
// fields with what was asked for. A hash is signed only after one of them
// passed.

class _VbtcAmount {
  final double value;

  const _VbtcAmount(this.value);
}

class _VbtcBitcoinAddress {
  final String value;

  const _VbtcBitcoinAddress(this.value);
}

bool vbtcTransferMatches(
  Map<String, dynamic> prepared, {
  required String scIdentifier,
  required String fromAddress,
  required String toAddress,
  required double amount,
}) =>
    _preparedMatches(prepared, type: TxType.vbtcV2Transfer, from: fromAddress, to: toAddress, data: {
      'Function': 'TransferVBTCV2()',
      'ContractUID': scIdentifier,
      'FromAddress': fromAddress,
      'ToAddress': toAddress,
      'Amount': _VbtcAmount(amount),
    });

/// One request drawn from [shares]. Core writes a single share in the
/// one-vault form.
bool vbtcWithdrawalRequestMatches(
  Map<String, dynamic> prepared, {
  required String requestorAddress,
  required String btcAddress,
  required double totalAmount,
  required int feeRate,
  required List<VbtcAllocationInput> shares,
}) {
  final common = {
    'RequestorAddress': requestorAddress,
    'BTCAddress': _VbtcBitcoinAddress(btcAddress),
    'FeeRate': feeRate,
    'UniqueId': null,
  };
  return _preparedMatches(
    prepared,
    type: TxType.vbtcV2WithdrawalRequest,
    from: requestorAddress,
    to: requestorAddress,
    data: shares.length == 1
        ? {
            'Function': 'VBTCWithdrawalRequest()',
            'ContractUID': shares.single.scIdentifier,
            'Amount': _VbtcAmount(shares.single.amount),
            ...common,
          }
        : {
            'Function': 'VBTCWithdrawalRequestMultiV2()',
            'TotalAmount': _VbtcAmount(totalAmount),
            'Inputs': [
              for (final share in shares) {'SCUID': share.scIdentifier, 'Amount': _VbtcAmount(share.amount)},
            ],
            ...common,
          },
  );
}

bool vbtcWithdrawalCompleteMatches(
  Map<String, dynamic> prepared, {
  required String scIdentifier,
  required String fromAddress,
  required String requestHash,
  required String btcTxHash,
  required double amount,
  required String btcDestination,
}) =>
    _preparedMatches(prepared, type: TxType.vbtcV2WithdrawalComplete, from: fromAddress, to: fromAddress, data: {
      'Function': 'VBTCWithdrawalComplete()',
      'ContractUID': scIdentifier,
      'WithdrawalRequestHash': requestHash,
      'BTCTransactionHash': btcTxHash,
      'Amount': _VbtcAmount(amount),
      'Destination': _VbtcBitcoinAddress(btcDestination),
    });

bool vbtcWithdrawalCancelMatches(
  Map<String, dynamic> prepared, {
  required String scIdentifier,
  required String requestorAddress,
  required String requestHash,
}) =>
    _preparedMatches(prepared, type: TxType.vbtcV2WithdrawalCancel, from: requestorAddress, to: requestorAddress, data: {
      'Function': 'VBTCWithdrawalCancel()',
      'ContractUID': scIdentifier,
      'WithdrawalRequestHash': requestHash,
    });

/// A new vBTC contract: the owner's own mint of the contract the answer names.
/// The contract's compiled text is Core's and isn't read here.
bool vbtcCreateMatches(Map<String, dynamic> prepared, {required String ownerAddress}) {
  final scId = prepared['SmartContractUID'];
  final data = prepared['Data'];
  return scId is String &&
      data is String &&
      contractDataMatches(data, function: 'Mint()', scId: scId) &&
      _hashMatches(prepared, type: TxType.vbtcV2ContractCreate, from: ownerAddress, to: ownerAddress, data: data);
}

final _sessionId = RegExp(r'^[A-Za-z0-9-]+(:[A-Za-z0-9-]+)*$');

/// Whether [message] is the text that starts a signing session, and nothing
/// else: `{sessionId}.{ownerAddress}.{timestamp}`.
bool vbtcSessionMessageMatches(
  String message, {
  required String sessionId,
  required String ownerAddress,
  required int timestamp,
}) =>
    _sessionId.hasMatch(sessionId) && message == '$sessionId.$ownerAddress.$timestamp';

bool _preparedMatches(
  Map<String, dynamic> prepared, {
  required int type,
  required String from,
  required String to,
  required Map<String, dynamic> data,
}) {
  final text = prepared['Data'];
  return text is String && _dataMatches(text, data) && _hashMatches(prepared, type: type, from: from, to: to, data: text);
}

bool _hashMatches(
  Map<String, dynamic> prepared, {
  required int type,
  required String from,
  required String to,
  required String data,
}) {
  final hash = prepared['Hash'];
  final fee = prepared['Fee'];
  final timestamp = prepared['Timestamp'];
  final nonce = prepared['Nonce'];
  // Only a vault's transfer has an unlock time, and a vault doesn't sign these.
  // Core refuses a fee of 1 VFX or more.
  if (hash is! String || fee is! num || fee < 0 || fee >= 1 || timestamp is! int || nonce is! int || prepared['UnlockTime'] != null) {
    return false;
  }

  // Core hashes the fee it rounded to 8 places, with its trailing zeros. The
  // answer's JSON number has lost them, so both spellings are tried.
  final shortFee = TransactionHash.decimalText(fee);
  final point = shortFee.indexOf('.');
  final longFee = shortFee.padRight(point + 9, '0');
  return {shortFee, longFee}.any(
    (feeText) => TransactionHash.matchesPreimage('$timestamp$from${to}0.0$feeText$nonce${TransactionHash.typeName(type)}$data', hash),
  );
}

/// Whether the JSON object [text] holds exactly [expected]. Plain values only:
/// an escape or a repeated name, which Core never writes here, doesn't match.
bool _dataMatches(String text, Map<String, dynamic> expected) {
  if (text.contains(r'\')) {
    return false;
  }
  try {
    final data = jsonDecode(text);
    return _valueMatches(data, expected) && '":'.allMatches(text).length == _nameCount(data);
  } on FormatException {
    return false;
  }
}

bool _valueMatches(dynamic value, dynamic expected) {
  if (expected is Map) {
    // A null, such as an unused UniqueId, may also be left out.
    return value is Map &&
        value.keys.every(expected.containsKey) &&
        expected.entries.every((entry) => _valueMatches(value[entry.key], entry.value));
  }
  if (expected is List) {
    return value is List &&
        value.length == expected.length &&
        [for (var i = 0; i < expected.length; i++) i].every((i) => _valueMatches(value[i], expected[i]));
  }
  if (expected is _VbtcAmount) {
    return value is num && _toSats(value.toDouble()) == _toSats(expected.value);
  }
  if (expected is _VbtcBitcoinAddress) {
    return value is String && _plainBitcoinAddress(value) == _plainBitcoinAddress(expected.value);
  }
  return value == expected;
}

int _nameCount(dynamic value) {
  if (value is Map) {
    return value.length + value.values.fold<int>(0, (sum, v) => sum + _nameCount(v));
  }
  return value is List ? value.fold<int>(0, (sum, v) => sum + _nameCount(v)) : 0;
}

int _toSats(double amount) => (amount * 100000000).round();

/// A bech32 address is the same in either case; the older forms are not.
String _plainBitcoinAddress(String address) {
  final trimmed = address.trim();
  final lower = trimmed.toLowerCase();
  return RegExp(r'^(bc|tb|bcrt)1').hasMatch(lower) ? lower : trimmed;
}
