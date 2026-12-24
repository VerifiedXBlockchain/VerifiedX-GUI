import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_constants.dart';
import '../../core/env.dart';
import '../../core/services/base_service.dart';
import '../../utils/toast.dart';
import '../../l10n/l10n_helper.dart';
import '../keygen/models/keypair.dart';
import '../nft/models/nft.dart';
import '../nft/models/web_nft.dart';
import '../transactions/models/web_transaction.dart';
import '../transactions/providers/web_transaction_list_provider.dart';
import '../web/utils/contract_data_check.dart';
import '../web/utils/raw_transaction.dart';
import '../web/utils/signature_check.dart';
import '../web/utils/transaction_hash.dart';

class WebWithdrawlBtcResult {
  final String txHash;
  final String uniqueId;
  final String scId;

  const WebWithdrawlBtcResult({
    required this.txHash,
    required this.uniqueId,
    required this.scId,
  });
}

class RawService extends BaseService {
  RawService()
      : super(
          hostOverride: "${Env.explorerApiBaseUrl}/raw",
        );

  /// The pending copy of a broadcast keeps its Data as the explorer returns
  /// it (a JSON string), so pre-send checks can count the token and vBTC
  /// amounts it commits before it confirms.
  static String? _pendingTxData(dynamic data) {
    if (data == null || data is String) {
      return data;
    }
    return jsonEncode(data);
  }

  Future<int?> getTimestamp() async {
    try {
      final response = await postJson('/timestamp');
      print(response);
      return response['data'];
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<int?> getNonce(String address) async {
    try {
      final response = await postJson('/nonce/$address');
      return response['data'];
    } catch (e) {
      print(e);
      return null;
    }
  }

  /// The fee the node quotes for [transactionData]. Null for a fee Core would
  /// refuse: it takes none of 1 VFX or more.
  Future<double?> getFee(
    Map<String, dynamic> transactionData,
  ) async {
    hashError = null;
    try {
      final response = await postJson('/fee', params: {'transaction': transactionData});
      final double fee = response['data']['Fee'];
      if (!(fee >= 0 && fee < 1)) {
        hashError = globalL10n.webSigningAnswerMismatch;
        return null;
      }
      return fee;
    } catch (e) {
      print(e);
      return null;
    }
  }

  /// Why the last [getFee] or [getHash] gave nothing, when the answer was the
  /// problem and not the request. Null otherwise.
  String? hashError;

  /// The node's hash for [transactionData], once the page has worked out that
  /// it is the hash of exactly that transaction. Null for any other answer,
  /// which must not be signed.
  Future<String?> getHash(
    Map<String, dynamic> transactionData,
  ) async {
    hashError = null;
    try {
      final response = await postJson(
        '/hash',
        params: {'transaction': transactionData},
      );
      final hash = response['data']['Hash'];
      if (hash is! String) {
        return null;
      }
      if (!TransactionHash.matches(transactionData, hash)) {
        hashError = globalL10n.webSigningAnswerMismatch;
        return null;
      }
      return hash;
    } catch (e) {
      print(e);
      return null;
    }
  }

  /// Checked in the page: a signature leaves it only with the send.
  Future<bool> validateSignature(String message, String address, String signature) async =>
      signatureIsValid(message: message, address: address, signature: signature);

  /// Broadcasts a signed transaction. Call it only once the person confirmed:
  /// it is the first time the signature leaves the page.
  Future<Map<String, dynamic>?> sendTransaction({
    required Map<String, dynamic> transactionData,
    Ref? ref,
    WidgetRef? widgetRef,
  }) async {
    final data = transactionData;

    print("tx payload:");
    print(jsonEncode(data));

    try {
      final response = await postJson(
        '/send',
        params: {'transaction': data},
      );

      if (response['data']['Result'] == "Success") {
        if (ref != null || widgetRef != null) {
          final pendingTx = WebTransaction(
            hash: transactionData['Hash'],
            toAddress: transactionData['ToAddress'],
            fromAddress: transactionData['FromAddress'],
            type: transactionData['TransactionType'],
            amount: transactionData['Amount'],
            fee: transactionData['Fee'],
            date: DateTime.now(),
            height: 0,
            data: _pendingTxData(transactionData['Data']),
          );

          if (ref != null) {
            ref.read(webTransactionListProvider(transactionData['FromAddress']).notifier).insertPendingTx(pendingTx);
          } else if (widgetRef != null) {
            widgetRef.read(webTransactionListProvider(transactionData['FromAddress']).notifier).insertPendingTx(pendingTx);
          }
        }
      } else {
        final reason = await _refusalReason(data);
        if (reason != null) {
          return {...response['data'], 'Message': reason};
        }
      }

      return response['data'];
    } catch (e) {
      print(e);
      return null;
    }
  }

  /// Why the node refused [transactionData]. Its answer to a send says only
  /// that the transaction was not verified; the reason comes from asking it to
  /// verify the same transaction. Null when it gives none.
  Future<String?> _refusalReason(Map<String, dynamic> transactionData) async {
    try {
      final response = await postJson('/verify', params: {'transaction': transactionData});
      final message = response['data']['Message'];
      return response['data']['Result'] == "Fail" && message is String && message.trim().isNotEmpty ? message : null;
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<bool> compileAndMintSmartContract(Map<String, dynamic> payload, Keypair keypair, Ref ref, [int type = TxType.nftMint]) async {
    try {
      final updatedPayload = {...payload, 'SCVersion': 1};

      print(jsonEncode(updatedPayload));
      Map<String, dynamic> response = {};
      try {
        response = await postJson('/smart-contract-data/', params: updatedPayload, responseIsJson: true);
      } catch (e) {
        print(e);
        Toast.error(globalL10n.r3bErrorGeneratingScData);
        return false;
      }
      final data = response['data'];
      if (!contractCreationMatches(data)) {
        Toast.error(contractDataError(data) ?? globalL10n.r3bErrorGeneratingScData);
        return false;
      }

      final generated = await RawTransaction.generate(
        keypair: keypair,
        amount: 0.0,
        toAddress: keypair.address,
        data: data,
        txType: type,
      );

      final txData = generated.txData;

      if (txData == null) {
        Toast.error(generated.refusalMessage ?? globalL10n.btcInvalidTxData);
        return false;
      }

      final tx = await RawService().sendTransaction(
        transactionData: txData,
        ref: ref,
      );

      if (tx != null && tx['Result'] == "Success") {
        return true;
      }

      Toast.error(tx?['Message']);
      return false;
    } catch (e) {
      print(e);
      return false;
    }
  }

  Future<String?> compileAndMintSmartContractAndGetHash(Map<String, dynamic> payload, Keypair keypair, Ref ref, [int type = TxType.nftMint]) async {
    try {
      final updatedPayload = {...payload, 'SCVersion': 1};

      print(jsonEncode(updatedPayload));
      Map<String, dynamic> response = {};
      try {
        response = await postJson('/smart-contract-data/', params: updatedPayload, responseIsJson: true);
      } catch (e) {
        print(e);
        Toast.error(globalL10n.r3bErrorGeneratingScData);
        return null;
      }
      final data = response['data'];
      if (!contractCreationMatches(data)) {
        Toast.error(contractDataError(data) ?? globalL10n.r3bErrorGeneratingScData);
        return null;
      }

      final generated = await RawTransaction.generate(
        keypair: keypair,
        amount: 0.0,
        toAddress: keypair.address,
        data: data,
        txType: type,
      );

      final txData = generated.txData;

      if (txData == null) {
        Toast.error(generated.refusalMessage ?? globalL10n.btcInvalidTxData);
        return null;
      }

      final tx = await RawService().sendTransaction(
        transactionData: txData,
        ref: ref,
      );

      if (tx != null && tx['Result'] == "Success") {
        return tx['Hash'].toString();
      }

      Toast.error(tx?['Message']);
      return null;
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<List<Nft>> listMintedNfts(String address) async {
    try {
      final params = {
        'address': address,
      };

      final response = await getJson('/nft/minted', params: params, responseIsJson: true);
      final List<Nft> results = response['data'].map<Nft>((json) => WebNft.fromJson(json).smartContract).toList();
      return results;
    } catch (e) {
      print(e);

      return [];
    }
  }

  Future<dynamic> nftTransferData(String scId, String toAddress, String locator) async {
    try {
      final response = await postJson("/nft-transfer-data/$scId/$toAddress/$locator/", responseIsJson: true);
      return response['data'];
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<dynamic> nftEvolveData(String scId, String toAddress, int stage) async {
    try {
      final response = await postJson("/nft-evolve-data/$scId/$toAddress/$stage/", responseIsJson: true);
      return response['data'];
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<dynamic> nftBurnData(String scId, String toAddress) async {
    try {
      final response = await postJson("/nft-burn-data/$scId/$toAddress/", responseIsJson: true);
      return response['data']['Message'];
    } catch (e) {
      print(e);
      return null;
    }
  }

  // Assets

  Future<String?> getLocators(
    String scId,
  ) async {
    try {
      final response = await getJson("/locators/$scId");
      return response["Locators"];
    } catch (e) {
      print(e);
      return null;
    }
  }

  Future<String?> beaconUpload(String scId, String toAddress, String signature, [int attempt = 0]) async {
    try {
      final data = await getJson(absoluteUrl("/beacon/upload/$scId/$toAddress/$signature"), cleanPath: false);
      if (data['success'] == true) {
        return data['locator'];
      }
      return null;
    } catch (e) {
      print(e);
      return null;
    }
  }

  // Future<dynamic> beaconDownload(String scId, String toAddress, String signature) async {
  //   try {
  //     final response = await getText("/beacon/upload/$scId/$toAddress/$signature/");
  //     final data = jsonDecode(response);
  //     return data;
  //   } catch (e) {
  //     print(e);
  //     return null;
  //   }
  // }

  Future<bool> beaconAssets(String scId, String locators, String address, String signature) async {
    try {
      final path = absoluteUrl("/beacon-assets/$scId/$locators/$address/$signature");

      final assets = await getText(path, cleanPath: false);
      print("Assets: $assets");
      return true;
    } catch (e) {
      print(e);
      return false;
    }
  }

  Future<WebWithdrawlBtcResult?> withdrawVbtc(Map<String, dynamic> payload) async {
    print(jsonEncode(payload));
    print("----");
    try {
      final response = await postJson("/withdraw-vbtc/", params: payload, cleanPath: false);

      final data = response['data'];
      print(jsonEncode(data));

      if (data.containsKey('result')) {
        final Map<String, dynamic> result = data['result'];

        if (result.containsKey('Success') && result['Success'] == true) {
          final txHash = result['Hash'];
          final uniqueId = result['UniqueId'];
          final scId = result['SmartContractUID'];
          return WebWithdrawlBtcResult(txHash: txHash, uniqueId: uniqueId, scId: scId);
        }
        Toast.error(result['Message']);
        return null;
      }

      Toast.error();

      return null;
    } catch (e) {
      print(e);
      return null;
    }
  }

  // Shop

  // Not sure if these are needed yet
  Future<dynamic> publishShopData() async {}

  Future<dynamic> buyNowData() async {}

  Future<dynamic> bidData() async {}
}
