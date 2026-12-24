import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:rbx_wallet/features/keygen/models/keypair.dart';
import 'package:rbx_wallet/features/web/utils/transaction_hash.dart';

/// Test keys only: the first of the SDK's signature vectors.
final testKeypair = Keypair(
  private: '8fd970714df24d9ab6abc9fba4cd9a549825449972c97a521daa2101119d8be4',
  public: '0412b1e9063a9a8cf942cd5e77665d1e1ff4926a8d5f3e8c44aed1c5beb1603249c206a83e81e6f07edd1217a582bdd5190f3075767780450c7b0707c875073bed',
  address: 'xNFvu6zV5UBraLJNYXiysPHCc7nc9dTayN',
);

final testVaultKeypair = testKeypair.copyWith(address: 'xRBX9ndizZ6Q3cfy1e1iqdfcH1MEwNSTrS');

/// Stands in for the explorer's raw endpoints. It hashes what the request
/// carries, in either form of Data, and records every request.
class FakeRawNode implements HttpClientAdapter {
  FakeRawNode({this.verbatim = false, this.hashOverride, this.sendResult, this.verifyResult, this.answers = const {}});

  final bool verbatim;
  final String? hashOverride;
  final Map<String, dynamic>? sendResult;
  final Map<String, dynamic>? verifyResult;

  /// Answers for other endpoints, by a part of their path.
  final Map<String, dynamic> answers;

  final paths = <String>[];
  final bodies = <String>[];

  /// What a request sent of a transaction, as text: its Signature when it has one.
  Iterable<String> get signatures => bodies.map((b) => RegExp('"Signature":"([^"]+)"').firstMatch(b)?[1]).whereType<String>();

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = options.uri.path;
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
    }
    final body = utf8.decode(bytes);
    paths.add(path.split('/raw/').last);
    bodies.add(body);
    return ResponseBody.fromString(jsonEncode(_answer(path, body)), 200, headers: {
      Headers.contentTypeHeader: ['application/json'],
    });
  }

  dynamic _answer(String path, String body) {
    for (final entry in answers.entries) {
      if (path.contains(entry.key)) return entry.value;
    }
    if (path.contains('/timestamp')) return 1766400000;
    if (path.contains('/nonce/')) return 7;
    if (path.contains('/fee')) return {'Result': 'Success', 'Fee': 0.00001234};
    if (path.contains('/hash')) return {'Result': 'Success', 'Hash': hashOverride ?? _hash(body)};
    if (path.contains('/verify')) return verifyResult ?? {'Result': 'Success', 'Message': 'Transaction has been verified.'};
    if (path.contains('/send')) return sendResult ?? {'Result': 'Success', 'Hash': 'sent'};
    return {'results': [], 'num_pages': 1, 'page': 1, 'count': 0};
  }

  String _hash(String body) {
    final transaction = jsonDecode(body)['transaction'] as Map<String, dynamic>;
    return TransactionHash.hashOf(TransactionHash.preimage(transaction, _data(transaction['Data'], body))!);
  }

  /// The text of Data in the request, cut out of it as a node does.
  String _data(dynamic data, String body) {
    if (!verbatim || data is String || data == null) {
      return verbatim && data is String ? data : TransactionHash.reserialisedData(data);
    }
    return body.substring(body.indexOf(',"Height":0,"Data":') + 19, body.lastIndexOf(',"UnlockTime":'));
  }

  @override
  void close({bool force = false}) {}
}
