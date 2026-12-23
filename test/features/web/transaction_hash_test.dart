import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/core/app_constants.dart';
import 'package:rbx_wallet/features/web/utils/raw_transaction.dart';
import 'package:rbx_wallet/features/web/utils/transaction_hash.dart';

import 'transaction_hash_vectors.dart';

/// Run on the VM and with `--platform chrome`: numbers behave differently once
/// compiled to JavaScript, and the hash must not.
void main() {
  Map<String, dynamic> transaction({dynamic data, double amount = 1.5, double fee = 0.00002, int? unlockTime}) => RawTransaction.buildTransaction(
        toAddress: 'b',
        fromAddress: 'a',
        type: TxType.rbxTransfer,
        amount: amount,
        nonce: 3,
        fee: fee,
        timestamp: 1762600000,
        data: data,
        unlockTimestamp: unlockTime,
      );

  test("every vector gives the node's hash", () {
    final vectors = jsonDecode(transactionHashVectors) as List;
    expect(vectors, hasLength(81));
    for (final vector in vectors) {
      final tx = vector['transaction'];
      // One vector holds a whole number too large for an int on the VM, which
      // reads it as a double. Compiled to JavaScript it is written as it was.
      final data = TransactionHash.reserialisedData(tx['Data']).replaceFirst('1.2345678901234567E+19', '12345678901234567000');
      final matches =
          kIsWeb ? TransactionHash.matches(tx, vector['hash']) : TransactionHash.matchesPreimage(TransactionHash.preimage(tx, data), vector['hash']);
      expect(matches, isTrue, reason: jsonEncode(tx));
      expect(TransactionHash.isKnown(vector['hash']), isTrue);
    }
  });

  test('a change in any hashed field gives another hash', () {
    final vector = (jsonDecode(transactionHashVectors) as List).firstWhere((v) => v['transaction']['Data'] != null);
    final original = vector['transaction'] as Map<String, dynamic>;
    final changes = {
      'ToAddress': 'xOther',
      'FromAddress': 'xOther',
      'TransactionType': 6,
      'Amount': 12.75,
      'Nonce': 123456,
      'Fee': 0.5,
      'Timestamp': 1,
      'Data': {'Function': 'Other()'},
      'UnlockTime': 0,
    };
    for (final change in changes.entries) {
      expect(TransactionHash.matches({...original, change.key: change.value}, vector['hash']), isFalse, reason: change.key);
    }
  });

  test('amounts and fees are written in full, with a point in whole numbers', () {
    final expected = {
      0.0: '0.0',
      1.0: '1.0',
      100.0: '100.0',
      1.5: '1.5',
      0.1: '0.1',
      1e-8: '0.00000001',
      1.23e-6: '0.00000123',
      0.00001: '0.00001',
      0.00012345: '0.00012345',
      12345678.12345678: '12345678.12345678',
      200000000.0: '200000000.0',
      99999999.99999999: '99999999.99999999',
      1e15: '1000000000000000.0',
      9007199254740991.0: '9007199254740991.0',
      0.30000000000000004: '0.30000000000000004',
    };
    expected.forEach((value, text) => expect(TransactionHash.decimalText(value), text));
  });

  test('an int and a whole double are the same amount', () {
    expect(TransactionHash.decimalText(5), TransactionHash.decimalText(5.0));
    expect(TransactionHash.decimalText(0), '0.0');
  });

  test('the preimage holds the fields in order, and UnlockTime only when set', () {
    expect(TransactionHash.preimage(transaction(amount: 1), ''), '1762600000ab1.00.000023TX');
    expect(TransactionHash.preimage(transaction(amount: 1, unlockTime: 1762690000), ''), '1762600000ab1.00.000023TX1762690000');
    expect(TransactionHash.preimage(transaction(amount: 1e-8, fee: 1e-8), '{}'), '1762600000ab0.000000010.000000013TX{}');
  });

  group('Data', () {
    test('numbers take the form a node gives them when it reads them into objects', () {
      expect(
        TransactionHash.reserialisedData({'a': 1.5, 'b': 0.0001, 'c': 0.00001, 'd': 1e-8, 'e': 1.23e-7, 'f': 1e21, 'g': 1234567890123456.8}),
        '{"a":1.5,"b":0.0001,"c":1E-05,"d":1E-08,"e":1.23E-07,"f":1E+21,"g":1234567890123456.8}',
      );
      expect(
        TransactionHash.reserialisedData({
          'n': 40000,
          'list': [1, -2.5e-6, true, false, null]
        }),
        '{"n":40000,"list":[1,-2.5E-06,true,false,null]}',
      );
    });

    test('a whole double is read from the text the request carries', () {
      // "1.0" on the VM and "1" compiled to JavaScript; the node keeps either.
      final written = jsonEncode(1.0);
      expect(TransactionHash.reserialisedData({'Amount': 1.0}), '{"Amount":$written}');
      expect(TransactionHash.verbatimData({'Amount': 1.0}), '{"Amount":$written}');
    });

    test('text keeps its letters and takes the escapes of each form', () {
      const text = 'é ü 日本 😀 "q" b\\s /\n\r\t\b\f \u0001 \u001f \u007f \u0085 \u2028 \u2029 1.0 1e-7 </>';
      expect(
        TransactionHash.reserialisedData({'t': text}),
        r'{"t":"é ü 日本 😀 \"q\" b\\s /\n\r\t\b\f \u0001 \u001f ' '\u007f' r' \u0085 \u2028 \u2029 1.0 1e-7 </>"}',
      );
      expect(TransactionHash.verbatimData({'t': text}), jsonEncode({'t': text}));
    });

    test('keys are text too', () {
      expect(TransactionHash.reserialisedData({'a\u2028"1.0"': 1}), r'{"a\u2028\"1.0\"":1}');
    });

    test('a string is itself in one form and JSON text in the other', () {
      expect(TransactionHash.verbatimData('plain "text"'), 'plain "text"');
      expect(TransactionHash.reserialisedData('plain "text"'), r'"plain \"text\""');
    });

    test('nothing is empty in both forms', () {
      expect(TransactionHash.reserialisedData(null), '');
      expect(TransactionHash.verbatimData(null), '');
    });

    test('a contract of several megabytes is read whole', () {
      final data = [
        {'Function': 'Mint()', 'Data': 'Ab0+/=\n' * 700000, 'Amount': 0.00001}
      ];
      expect(TransactionHash.reserialisedData(data), endsWith(r'/=\n","Amount":1E-05}]'));
    });

    test('a hash over either form matches, and no other', () {
      final tx = transaction(data: {'Amount': 0.00001, 'Memo': 'a\u2028b'});
      const reserialised = r'{"Amount":1E-05,"Memo":"a\u2028b"}';
      const verbatim = '{"Amount":0.00001,"Memo":"a\u2028b"}';
      for (final data in [reserialised, verbatim]) {
        expect(TransactionHash.matches(tx, TransactionHash.hashOf('1762600000ab1.50.000023TX$data')), isTrue);
      }
      expect(TransactionHash.matches(tx, TransactionHash.hashOf('1762600000ab1.50.000023TX{"Amount":0.00002}')), isFalse);
    });
  });

  test("a type whose hash can't be worked out matches nothing", () {
    for (final type in [TxType.vfxShield, TxType.vbtcV2PrivateTransfer, -1, 999]) {
      final tx = {...transaction(), 'TransactionType': type};
      expect(TransactionHash.preimage(tx, ''), isNull);
      expect(TransactionHash.matches(tx, TransactionHash.hashOf('')), isFalse);
    }
  });

  test('only a hash that matched is known', () {
    final tx = transaction(amount: 7.25);
    final hash = TransactionHash.hashOf(TransactionHash.preimage(tx, '')!);
    expect(TransactionHash.isKnown(hash), isFalse);
    expect(TransactionHash.matches({...tx, 'Amount': 7.0}, hash), isFalse);
    expect(TransactionHash.isKnown(hash), isFalse);
    expect(TransactionHash.matches(tx, hash), isTrue);
    expect(TransactionHash.isKnown(hash), isTrue);
  });
}
