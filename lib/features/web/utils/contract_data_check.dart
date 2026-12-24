import 'dart:convert';

import 'package:rbx_wallet/l10n/l10n_helper.dart';

/// Whether contract [data] the explorer prepared does what was asked for:
/// one call of [function] on the contract [scId], with every value in
/// [expected] (a recipient, a stage). The page puts this data in the
/// transaction it signs, so it is looked at before that.
bool contractDataMatches(
  dynamic data, {
  required String function,
  required String scId,
  Map<String, dynamic> expected = const {},
}) {
  dynamic calls = data;
  if (data is String) {
    try {
      calls = jsonDecode(data);
    } on FormatException {
      return false;
    }
  }
  if (calls is! List || calls.length != 1 || calls.single is! Map) {
    return false;
  }
  final call = calls.single as Map;
  return {'Function': function, 'ContractUID': scId, ...expected}.entries.every((entry) => call[entry.key] == entry.value);
}

/// Whether contract [data] the explorer compiled creates one new contract, and
/// nothing else. Core compiles every new contract to one of these two calls,
/// and names the contract itself.
bool contractCreationMatches(dynamic data) =>
    data is List &&
    data.length == 1 &&
    data.single is Map &&
    const ['Mint()', 'TokenDeploy()'].contains(data.single['Function']) &&
    data.single['ContractUID'] is String &&
    (data.single['ContractUID'] as String).isNotEmpty;

/// What to show when [contractDataMatches] or [contractCreationMatches] refused [data]: the explorer's own
/// error when it sent one instead of the data, and null when nothing came.
String? contractDataError(dynamic data) {
  if (data == null) {
    return null;
  }
  final message = data is Map ? data['Message'] : null;
  return message is String ? message : globalL10n.webSigningAnswerMismatch;
}
