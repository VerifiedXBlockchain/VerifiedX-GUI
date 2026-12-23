import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/app.dart';
import 'package:rbx_wallet/features/web/utils/contract_data_check.dart';
import 'package:rbx_wallet/l10n/l10n_helper.dart';

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    rootNavigatorKey = GlobalKey<NavigatorState>();
  });

  final call = {'Function': 'Transfer()', 'ContractUID': 'sc:1', 'ToAddress': 'xTo', 'Data': 'H4sI', 'Locators': 'NA'};

  bool matches(dynamic data) => contractDataMatches(data, function: 'Transfer()', scId: 'sc:1', expected: {'ToAddress': 'xTo'});

  test('the requested call matches, as text or as a list', () {
    expect(matches([call]), isTrue);
    expect(matches(jsonEncode([call])), isTrue);
  });

  test('anything else does not', () {
    for (final data in [
      null,
      'not json',
      [],
      call,
      [call, call],
      [
        {...call, 'ToAddress': 'xOther'}
      ],
      [
        {...call, 'ContractUID': 'sc:2'}
      ],
      [
        {...call, 'Function': 'Burn()'}
      ],
    ]) {
      expect(matches(data), isFalse, reason: '$data');
    }
  });

  test('a new contract is one creating call that names it', () {
    for (final function in ['Mint()', 'TokenDeploy()']) {
      final create = {'Function': function, 'ContractUID': 'sc:1', 'Data': 'H4sI', 'MD5List': 'NA'};
      expect(contractCreationMatches([create]), isTrue);
      for (final data in [
        null,
        'text',
        [],
        create,
        [create, create],
        [
          {...create, 'Function': 'Transfer()'}
        ],
        [
          {...create, 'ContractUID': ''}
        ],
        [
          {...create, 'ContractUID': null}
        ],
      ]) {
        expect(contractCreationMatches(data), isFalse, reason: '$data');
      }
    }
  });

  test("the explorer's own error is shown when it sent one", () {
    expect(contractDataError({'Result': 'Fail', 'Message': 'Not found'}), 'Not found');
    expect(contractDataError([call]), globalL10n.webSigningAnswerMismatch);
    expect(contractDataError(null), isNull);
  });
}
