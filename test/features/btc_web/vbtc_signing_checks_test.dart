import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/core/app_constants.dart';
import 'package:rbx_wallet/features/btc_web/utils/vbtc_multi_allocator.dart';
import 'package:rbx_wallet/features/btc_web/utils/vbtc_signing_checks.dart';
import 'package:rbx_wallet/features/web/utils/transaction_hash.dart';

// Four confirmed mainnet transactions, as the prepare answer gives them. The
// node hashed the first two fees with a trailing zero (0.00001040).
const _transfer = '{"Hash":"9625da6a6b21e82a32262e636f26da4dabc25ca0ff12ee4d7461ca81b25e45cb","Timestamp":1785667628,"Nonce":88,"Fee":1.04e-05,'
    r'"Data":"{\"Function\":\"TransferVBTCV2()\",\"ContractUID\":\"d40de250d2f84fb99ade05f5b2cb7ce2:1785642573\",\"FromAddress\":\"RNiQrW3aBUWZhfadqKxPuN46iGaR13ox7P\",\"ToAddress\":\"RPKxShZhfytjfffG8sQZG5ZTj9qqcAPgvJ\",\"Amount\":0.0004}"}';
const _request = '{"Hash":"9a644175629c5c7cd4f95a6626d6f7392b65dcfa03d45eeaa64d03510739113f","Timestamp":1793037584,"Nonce":1,"Fee":1.19e-05,'
    r'"Data":"{\"Function\":\"VBTCWithdrawalRequest()\",\"ContractUID\":\"9344ffaded944166b2992957f133c8df:1793028387\",\"RequestorAddress\":\"RVDy2D9aCxUXujgE1oxZgJMEqzwnkAt8SF\",\"BTCAddress\":\"bc1pqjh96q5dqvjysmxqcjrqxmz5n7ukr6nsu3yljz788x5luygmvmgsdlluyd\",\"Amount\":0.00027636,\"FeeRate\":20,\"UniqueId\":null}"}';
const _requestShortFee =
    '{"Hash":"801f32a0321c4f9bcfbf9b733695b397011dd71f2ff5e66684410fdc0af39038","Timestamp":1797304778,"Nonce":5,"Fee":1.147e-05,'
    r'"Data":"{\"Function\":\"VBTCWithdrawalRequest()\",\"ContractUID\":\"1be6bdbb2f0149b38de2186f4234de9a:1796590203\",\"RequestorAddress\":\"RDTkYuKHQaccY2j4euHnQ8WhvbVvVkfNHG\",\"BTCAddress\":\"bc1qr4t4dcetwpryrt099f854xzzptwdcdzjw03anq\",\"Amount\":0.0009225,\"FeeRate\":1,\"UniqueId\":null}"}';
const _complete = '{"Hash":"74042290dfa9f2a9be54db1fc69bcb789f9209c4370ad1d68718f29184030beb","Timestamp":1785694412,"Nonce":201,"Fee":0.0,'
    r'"Data":"{\"Function\":\"VBTCWithdrawalComplete()\",\"ContractUID\":\"3542818d727846b49011bddbea264451:1785680124\",\"WithdrawalRequestHash\":\"4efe9034f758d46b21798ba46af62e30c22d357eaab1dbc1157c810f90e247a0\",\"BTCTransactionHash\":\"181d9401ef328231dd492bcbacf48cf3099fc55c1636df47b2be28559807fa39\",\"Amount\":0.002,\"Destination\":\"bc1pxv9guyar4wtjxv28lhwkh0j6z3msavk96hvwga58huludcaaskwqqqgczs\"}"}';

const _from = 'RNiQrW3aBUWZhfadqKxPuN46iGaR13ox7P';
const _to = 'RPKxShZhfytjfffG8sQZG5ZTj9qqcAPgvJ';
const _sc = 'd40de250d2f84fb99ade05f5b2cb7ce2:1785642573';

/// The answer Core would prepare for [data], hashed over exactly its fields.
Map<String, dynamic> _prepare(int type, dynamic data, {String from = _from, String to = _from, num fee = 0.0000123, String? feeText}) {
  final text = data is String ? data : jsonEncode(data);
  final spelled = feeText ?? TransactionHash.decimalText(fee);
  return {
    'success': true,
    'Hash': TransactionHash.hashOf('1766400000$from${to}0.0${spelled}7${TransactionHash.typeName(type)}$text'),
    'Fee': fee,
    'Timestamp': 1766400000,
    'Nonce': 7,
    'Data': text,
  };
}

void main() {
  group('transfer', () {
    bool matches(
      Map<String, dynamic> prepared, {
      String scIdentifier = _sc,
      String fromAddress = _from,
      String toAddress = _to,
      double amount = 0.0004,
    }) =>
        vbtcTransferMatches(prepared, scIdentifier: scIdentifier, fromAddress: fromAddress, toAddress: toAddress, amount: amount);

    test('the requested one matches', () {
      expect(matches(jsonDecode(_transfer)), isTrue);
      expect(TransactionHash.isKnown(jsonDecode(_transfer)['Hash']), isTrue);
    });

    test('any other request does not', () {
      expect(matches(jsonDecode(_transfer), scIdentifier: 'other:1'), isFalse);
      expect(matches(jsonDecode(_transfer), fromAddress: _to), isFalse);
      expect(matches(jsonDecode(_transfer), toAddress: _from), isFalse);
      expect(matches(jsonDecode(_transfer), amount: 0.00040001), isFalse);
    });

    test('a changed field no longer matches the hash', () {
      final changes = {
        'Hash': '0' * 64,
        'Fee': 0.5,
        'Timestamp': 1785667629,
        'Nonce': 89,
        'UnlockTime': 1785667628,
        'Data': '{}',
      };
      changes.forEach((key, value) {
        expect(matches({...jsonDecode(_transfer), key: value}), isFalse, reason: key);
        expect(matches({...jsonDecode(_transfer)}..remove(key)), key == 'UnlockTime' ? isTrue : isFalse, reason: 'no $key');
      });
    });

    test('a fee of 1 VFX or more is refused', () {
      final data = jsonDecode(_transfer)['Data'];
      expect(matches(_prepare(TxType.vbtcV2Transfer, data, to: _to, fee: 0.99)), isTrue);
      expect(matches(_prepare(TxType.vbtcV2Transfer, data, to: _to, fee: 1)), isFalse);
    });

    test('data with a repeated, extra or escaped name is refused', () {
      const plain = '"ContractUID":"$_sc","FromAddress":"$_from","ToAddress":"$_to","Amount":0.0004';
      const good = '{"Function":"TransferVBTCV2()",$plain}';
      expect(matches(_prepare(TxType.vbtcV2Transfer, good, to: _to)), isTrue);
      for (final data in [
        '{"Function":"TransferVBTCV2()","Amount":4,$plain}',
        '{"Function":"TransferVBTCV2()","Note":"x",$plain}',
        r'{"Function":"TransferVBTCV2()","\u0041mount":4,' '$plain}',
        '{"Function":"TransferVBTCMulti()",$plain}',
        '[$good]',
      ]) {
        expect(matches(_prepare(TxType.vbtcV2Transfer, data, to: _to)), isFalse, reason: data);
      }
    });

    test('the hash of another type of transaction is refused', () {
      expect(matches(_prepare(TxType.vbtcV2WithdrawalRequest, jsonDecode(_transfer)['Data'], to: _to)), isFalse);
    });
  });

  group('withdrawal request', () {
    bool single(String prepared, {required String sc, required String requestor, required String btc, required double amount, required int feeRate}) =>
        vbtcWithdrawalRequestMatches(
          jsonDecode(prepared),
          requestorAddress: requestor,
          btcAddress: btc,
          totalAmount: amount,
          feeRate: feeRate,
          shares: [VbtcAllocationInput(scIdentifier: sc, amount: amount)],
        );

    bool first({String btc = 'bc1pqjh96q5dqvjysmxqcjrqxmz5n7ukr6nsu3yljz788x5luygmvmgsdlluyd', double amount = 0.00027636, int feeRate = 20}) => single(
          _request,
          sc: '9344ffaded944166b2992957f133c8df:1793028387',
          requestor: 'RVDy2D9aCxUXujgE1oxZgJMEqzwnkAt8SF',
          btc: btc,
          amount: amount,
          feeRate: feeRate,
        );

    test('the requested ones match', () {
      expect(first(), isTrue);
      expect(first(btc: ' BC1PQJH96Q5DQVJYSMXQCJRQXMZ5N7UKR6NSU3YLJZ788X5LUYGMVMGSDLLUYD'), isTrue);
      expect(
        single(
          _requestShortFee,
          sc: '1be6bdbb2f0149b38de2186f4234de9a:1796590203',
          requestor: 'RDTkYuKHQaccY2j4euHnQ8WhvbVvVkfNHG',
          btc: 'bc1qr4t4dcetwpryrt099f854xzzptwdcdzjw03anq',
          amount: 0.0009225,
          feeRate: 1,
        ),
        isTrue,
      );
    });

    test('any other request does not', () {
      expect(first(btc: 'bc1qr4t4dcetwpryrt099f854xzzptwdcdzjw03anq'), isFalse);
      expect(first(amount: 0.00027635), isFalse);
      expect(first(feeRate: 21), isFalse);
    });

    test('one drawn from several vaults has to name the same shares', () {
      const btc = 'bc1qr4t4dcetwpryrt099f854xzzptwdcdzjw03anq';
      Map<String, dynamic> prepared({double secondAmount = 0.000003, String? extra}) => _prepare(TxType.vbtcV2WithdrawalRequest, {
            'Function': 'VBTCWithdrawalRequestMultiV2()',
            'RequestorAddress': _from,
            'BTCAddress': btc,
            'TotalAmount': 0.00001,
            'FeeRate': 5,
            'Inputs': [
              {'SCUID': 'a:1', 'Amount': 0.000007},
              {'SCUID': 'b:2', 'Amount': secondAmount},
              if (extra != null) {'SCUID': extra, 'Amount': 0.1},
            ],
            'UniqueId': null,
          });
      bool matches(Map<String, dynamic> answer) => vbtcWithdrawalRequestMatches(answer,
          requestorAddress: _from,
          btcAddress: btc,
          totalAmount: 0.00001,
          feeRate: 5,
          shares: const [VbtcAllocationInput(scIdentifier: 'a:1', amount: 0.000007), VbtcAllocationInput(scIdentifier: 'b:2', amount: 0.000003)]);

      expect(matches(prepared()), isTrue);
      expect(matches(prepared(secondAmount: 0.000004)), isFalse);
      expect(matches(prepared(extra: 'c:3')), isFalse);
    });
  });

  test('withdrawal completion', () {
    bool matches({double amount = 0.002, String btcTxHash = '181d9401ef328231dd492bcbacf48cf3099fc55c1636df47b2be28559807fa39'}) =>
        vbtcWithdrawalCompleteMatches(
          jsonDecode(_complete),
          scIdentifier: '3542818d727846b49011bddbea264451:1785680124',
          fromAddress: 'RQKDU4UUCwbKXoydjknnH1y7Y3QYYHkvUz',
          requestHash: '4efe9034f758d46b21798ba46af62e30c22d357eaab1dbc1157c810f90e247a0',
          btcTxHash: btcTxHash,
          amount: amount,
          btcDestination: 'bc1pxv9guyar4wtjxv28lhwkh0j6z3msavk96hvwga58huludcaaskwqqqgczs',
        );
    expect(matches(), isTrue);
    expect(matches(amount: 0.02), isFalse);
    expect(matches(btcTxHash: 'other'), isFalse);
  });

  test('withdrawal cancellation', () {
    final request = 'ab' * 32;
    final prepared = _prepare(
        TxType.vbtcV2WithdrawalCancel, {'Function': 'VBTCWithdrawalCancel()', 'ContractUID': _sc, 'WithdrawalRequestHash': request},
        feeText: '0.00001230');
    bool matches(String hash) =>
        vbtcWithdrawalCancelMatches(prepared, scIdentifier: _sc, requestorAddress: _from, requestHash: hash);
    expect(matches(request), isTrue);
    expect(matches('cd' * 32), isFalse);
  });

  test('contract creation', () {
    final data = [
      {'Function': 'Mint()', 'ContractUID': _sc, 'Data': 'H4sI+/==', 'MD5List': 'NA'}
    ];
    final prepared = {..._prepare(TxType.vbtcV2ContractCreate, data), 'SmartContractUID': _sc};
    expect(vbtcCreateMatches(prepared, ownerAddress: _from), isTrue);
    expect(vbtcCreateMatches(prepared, ownerAddress: _to), isFalse);
    expect(vbtcCreateMatches({...prepared, 'SmartContractUID': 'other:1'}, ownerAddress: _from), isFalse);
    expect(vbtcCreateMatches({...prepared, 'Hash': 'ab' * 32}, ownerAddress: _from), isFalse);
    final transfer = {..._prepare(TxType.nftTx, data), 'SmartContractUID': _sc};
    expect(vbtcCreateMatches(transfer, ownerAddress: _from), isFalse);
  });

  test('session messages', () {
    bool matches(String message, {String sessionId = 'session-1'}) =>
        vbtcSessionMessageMatches(message, sessionId: sessionId, ownerAddress: _from, timestamp: 1766400000);
    expect(matches('session-1.$_from.1766400000'), isTrue);
    expect(matches('session-1:i2.$_from.1766400000', sessionId: 'session-1:i2'), isTrue);
    for (final message in ['session-2.$_from.1766400000', 'session-1.$_to.1766400000', 'session-1.$_from.1766400001', 'ab' * 32, '']) {
      expect(matches(message), isFalse, reason: message);
    }
    expect(matches('a.b.$_from.1766400000', sessionId: 'a.b'), isFalse);
  });
}
