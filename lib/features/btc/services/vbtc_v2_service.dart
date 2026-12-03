import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../utils/toast.dart';
import '../../../l10n/l10n_helper.dart';
import '../../../core/services/base_service.dart';
import '../../nft/models/nft.dart';
import '../../nft/services/nft_service.dart';
import '../models/escrowed_withdrawal.dart';
import '../models/tokenized_bitcoin.dart';
import '../models/vbtc_multi_transfer_result.dart';
import '../models/vbtc_multi_withdrawal_result.dart';
import '../models/withdrawal_result.dart';
import '../../btc_web/models/watched_withdrawal.dart';
import '../../../core/utils/user_error_message.dart';

const _tag = '[vBTC-V2]';

/// Prefix Core puts on the message of a withdrawal that can never be paid
/// (VBTCService.UnpayableWithdrawalMarker).
const unpayableWithdrawalMarker = '[UNPAYABLE-WITHDRAWAL]';

void _log(String method, String message, [Map<String, dynamic>? json]) {
  final prefix = '$_tag $method';
  if (json != null) {
    const encoder = JsonEncoder.withIndent('  ');
    debugPrint('$prefix $message:\n${encoder.convert(json)}');
  } else {
    debugPrint('$prefix $message');
  }
}

/// A vault the chain watches, one made before Bitcoin attestation, or such a
/// vault once frozen (it pays nothing).
enum VbtcVaultKind { watched, legacy, frozen }

/// What CreateVBTCContract answered: the creation transaction's hash and the
/// UID of the contract it created.
class VbtcCreatedContract {
  final String hash;
  final String? scUid;

  const VbtcCreatedContract({required this.hash, this.scUid});
}

class VbtcV2Service extends BaseService {
  VbtcV2Service() : super(apiBasePathOverride: "/vbtcapi/vbtc");

  /// FROST signing is budgeted 180s on the web wallet. Anything shorter here
  /// times out the client while the CLI is still legitimately signing, which
  /// surfaces a successful withdrawal as a failure.
  static const _completeWithdrawalTimeoutMs = 180000;

  /// Fetch V2 contracts from the CLI endpoint.
  /// Returns them as [TokenizedBitcoin] with version=2 so the UI
  /// can merge them into the unified token list.
  ///
  /// Only contracts [address] owns or holds a spendable balance on. With no
  /// address (a wallet with no accounts) nothing belongs to it, so the list
  /// is empty.
  Future<List<TokenizedBitcoin>> getContractList({String? address}) async {
    const method = 'GetContractList';
    if (address == null || address.isEmpty) {
      return [];
    }

    // Always the unfiltered list: GetContractList/{address} is owner-scoped
    // on the CLI, which hides contracts this wallet received balance on but
    // does not own. Holder filtering happens below via the spendable lookups.
    const path = '/GetContractList';

    try {
      final result = await getJson(
        path,
        cleanPath: false,
      );

      if (result['Success'] != true) {
        _log(method, 'FAILED: ${result['Message']}');
        return [];
      }

      final rawList = result['Contracts'] ?? result['ContractList'] ?? result['Result'];
      if (rawList == null || rawList is! List) {
        return [];
      }

      final List<Map<String, dynamic>> parsed = [];
      for (final c in rawList) {
        try {
          parsed.add(Map<String, dynamic>.from(c));
        } catch (e) {
          _log(method, 'Failed to parse V2 contract: $e');
        }
      }

      // Contracts this node didn't mint come back with an empty Name — the
      // CLI only enriches the list from SmartContractMain, which exists just
      // for its own mints. GetSmartContractData instead decompiles the
      // contract straight from the state trei, so the on-chain name resolves
      // locally. Kicked off here to run alongside the spendable lookups
      // below; getNftData returns null on any failure, and the display
      // fallback below covers that.
      final Future<List<Nft?>> chainMetaFuture = Future.wait(
        parsed.map((c) async {
          final String name = c['Name'] ?? c['TokenName'] ?? '';
          if (name.isNotEmpty) return null;
          return NftService().getNftData(c['SmartContractUID'] ?? c['SmartContractUid'] ?? '');
        }),
      );

      // GetContractList carries no per-address figure, so spendable balances
      // are fetched alongside it. One request per contract against the local
      // node.
      //
      // Only ever for the address the caller named. Falling back to the
      // contract's OwnerAddress would put the OWNER's spendable figure in
      // `myBalance`, which is the current wallet's field — the same wrong-holder
      // balance this lookup exists to fix, just sourced differently.
      final List<double?> spendable = await Future.wait(
        parsed.map(
          (c) => getSpendableBalance(
            address: address,
            scUid: c['SmartContractUID'] ?? c['SmartContractUid'] ?? '',
          ),
        ),
      );

      final List<Nft?> chainMeta = await chainMetaFuture;

      final List<TokenizedBitcoin> tokens = [];
      for (int i = 0; i < parsed.length; i++) {
        final c = parsed[i];
        final meta = chainMeta[i];
        try {
          final String name = c['Name'] ?? c['TokenName'] ?? '';
          final String description = c['Description'] ?? c['TokenDescription'] ?? '';
          final token = TokenizedBitcoin(
            id: (c['Id'] ?? 0).toDouble(),
            smartContractUid: c['SmartContractUID'] ?? c['SmartContractUid'] ?? '',
            rbxAddress: c['OwnerAddress'] ?? c['RBXAddress'] ?? '',
            btcAddress: c['DepositAddress'],
            balance: (c['Balance'] ?? 0).toDouble(),
            // 0 rather than the contract balance when the lookup failed:
            // blocking a transfer is recoverable, offering a balance that is
            // not there is not.
            myBalance: spendable[i] ?? 0,
            tokenName: name.isNotEmpty
                ? name
                : (meta != null && meta.name.isNotEmpty ? meta.name : 'vBTC'),
            tokenDescription: description.isNotEmpty ? description : (meta?.description ?? ''),
            smartContractMainId: (c['SmartContractMainId'] ?? 0).toDouble(),
            isPublished: c['IsPublished'] ?? true,
            version: 2,
            activeWithdrawalRequestHash: c['ActiveWithdrawalRequestHash'],
            activeWithdrawalBtcDestination: c['ActiveWithdrawalBTCDestination'],
            activeWithdrawalAmount: (c['ActiveWithdrawalAmount'] as num?)?.toDouble(),
            withdrawalStatus: c['WithdrawalStatus'] ?? 0,
          );
          tokens.add(token);
        } catch (e) {
          _log(method, 'Failed to parse V2 contract: $e');
        }
      }

      // The unfiltered endpoint returns every contract the node knows about;
      // only this wallet's belong in the list: owned, or holding a spendable
      // balance (received via transfer). A failed spendable lookup still
      // keeps owned contracts (rescued by the owner check) but drops
      // received-only ones — hiding a token beats showing one whose balance
      // cannot be established.
      return tokens.where((t) => t.rbxAddress == address || t.myBalance > 0).toList();
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      return [];
    }
  }

  /// What [address] can actually spend of [scUid], or null if it could not be
  /// determined.
  ///
  /// `GetContractList` reports only `Balance` — the confirmed BTC sitting in
  /// the contract's Taproot deposit address. That is a property of the
  /// contract, not of any one holder: it ignores the owner's own vBTC ledger
  /// entries, counts nothing for a non-owner who was transferred vBTC, and
  /// includes amounts already committed to a withdrawal in flight.
  /// `GetVBTCBalance` is the endpoint that resolves all three per address.
  Future<double?> getSpendableBalance({
    required String address,
    required String scUid,
  }) async {
    const method = 'GetVBTCBalance';

    if (address.isEmpty || scUid.isEmpty) {
      _log(method, 'Skipped: address or scUid missing');
      return null;
    }

    try {
      final result = await getJson(
        "/GetVBTCBalance/$address/$scUid",
        cleanPath: false,
      );

      if (result['Success'] != true) {
        _log(method, 'FAILED for $address / $scUid: ${result['Message']}');
        return null;
      }

      // AvailableBalance is the total less anything locked in an incomplete
      // withdrawal request for this address.
      final available = (result['AvailableBalance'] as num?)?.toDouble();
      if (available == null) {
        _log(method, 'No AvailableBalance in response for $address / $scUid');
        return null;
      }

      return available;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      return null;
    }
  }

  /// What kind of vault [scUid] is (`Attested` / `Frozen` from
  /// `GetVBTCBalance`), or null when the node could not be asked. Only
  /// watched vaults go into a multi-vault withdrawal: a share on an older
  /// vault would need a FROST completion. Core leaves frozen vaults out of
  /// its own allocation.
  Future<VbtcVaultKind?> getVaultKind({
    required String address,
    required String scUid,
  }) async {
    const method = 'GetVBTCBalance(kind)';

    if (address.isEmpty || scUid.isEmpty) return null;

    try {
      final result = await getJson(
        "/GetVBTCBalance/$address/$scUid",
        cleanPath: false,
      );

      if (result['Success'] != true) {
        _log(method, 'FAILED for $address / $scUid: ${result['Message']}');
        return null;
      }

      if (result['Attested'] == true) return VbtcVaultKind.watched;
      return result['Frozen'] == true ? VbtcVaultKind.frozen : VbtcVaultKind.legacy;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      return null;
    }
  }

  /// [address]'s open withdrawal requests on [scUid] (`EscrowedWithdrawals`
  /// from `GetVBTCBalance`), each flagged Expired / Unpayable /
  /// CancellationPending. Null when the node could not be asked or predates
  /// the escrow API.
  Future<List<EscrowedWithdrawal>?> getEscrowedWithdrawals({
    required String address,
    required String scUid,
  }) async {
    const method = 'GetVBTCBalance(escrow)';

    if (address.isEmpty || scUid.isEmpty) return null;

    try {
      final result = await getJson(
        "/GetVBTCBalance/$address/$scUid",
        cleanPath: false,
      );

      if (result['Success'] != true) {
        _log(method, 'FAILED for $address / $scUid: ${result['Message']}');
        return null;
      }

      return EscrowedWithdrawal.listFromJson(result['EscrowedWithdrawals']);
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      return null;
    }
  }

  Future<String?> initiateCeremony(String ownerAddress) async {
    const method = 'InitiateMPCCeremony';
    _log(method, 'REQUEST POST /InitiateMPCCeremony/$ownerAddress');

    try {
      final result = await postJson(
        "/InitiateMPCCeremony/$ownerAddress",
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = result['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        _log(method, 'Ceremony initiated — ceremonyId: ${data['CeremonyId']}');
        return data['CeremonyId'];
      }

      _log(method, 'FAILED: ${data['Message']}');
      Toast.error(nodeRefusalMessage(data, fallback: globalL10n.r3fFailedInitiateCeremony));
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return null;
    }
  }

  Future<Map<String, dynamic>?> getCeremonyStatus(String ceremonyId) async {
    const method = 'GetCeremonyStatus';
    _log(method, 'REQUEST GET /GetCeremonyStatus/$ceremonyId');

    try {
      final result = await getJson(
        "/GetCeremonyStatus/$ceremonyId",
        cleanPath: false,
      );

      _log(method, 'RESPONSE', result);

      if (result['Success'] == true) {
        _log(method, 'Status: ${result['Status']} | Progress: ${result['ProgressPercentage']}%');
        return result;
      }

      _log(method, 'FAILED: ${result['Message']}');
      Toast.error(nodeRefusalMessage(result, fallback: globalL10n.r3fFailedCeremonyStatus));
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      return null;
    }
  }

  Future<VbtcCreatedContract?> createContract({
    required String ownerAddress,
    required String name,
    required String description,
    required String ticker,
    required String ceremonyId,
  }) async {
    const method = 'CreateVBTCContract';
    final params = {
      'OwnerAddress': ownerAddress,
      'Name': name,
      'Description': description,
      'Ticker': ticker,
      'CeremonyId': ceremonyId,
    };

    _log(method, 'REQUEST POST /CreateVBTCContract', params);

    try {
      final result = await postJson(
        "/CreateVBTCContract",
        params: params,
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = result['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        final hash = data['TransactionHash'] ?? data['Hash'];
        if (hash != null) {
          _log(method, 'Contract created — hash: $hash | scUid: ${data['SmartContractUID']}');
          final scUid = data['SmartContractUID'];
          return VbtcCreatedContract(
            hash: hash,
            scUid: scUid is String && scUid.isNotEmpty ? scUid : null,
          );
        }
        _log(method, 'Success but no transaction hash in response');
      }

      _log(method, 'FAILED: ${data['Message']}');
      Toast.error(nodeRefusalMessage(data, fallback: globalL10n.r3fFailedCreateContract));
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return null;
    }
  }

  /// Transfer vBTC balance between VFX addresses.
  /// Returns the transaction hash on success, null on failure.
  Future<String?> transferVbtc({
    required String scUid,
    required String fromAddress,
    required String toAddress,
    required double amount,
  }) async {
    const method = 'TransferVBTC';
    final params = {
      'SmartContractUID': scUid,
      'FromAddress': fromAddress,
      'ToAddress': toAddress,
      'Amount': amount,
    };

    _log(method, 'REQUEST POST /TransferVBTC', params);

    try {
      final response = await postJson(
        "/TransferVBTC",
        params: params,
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = response['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        _log(method, 'Transfer succeeded — txHash: ${data['TransactionHash']}');
        return data['TransactionHash'];
      }

      _log(method, 'FAILED: ${data['Message']}');
      Toast.error(nodeRefusalMessage(data, fallback: globalL10n.r3fFailedTransferVbtc));
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return null;
    }
  }

  /// Send [totalAmount] vBTC to [toAddress], drawing on every V2 contract
  /// [fromAddress] holds a spendable balance on. The CLI picks the inputs
  /// (largest balance first) and signs one transaction; the returned
  /// allocations say which contracts were debited.
  ///
  /// Returns null after surfacing the CLI's message on failure. The CLI
  /// rejects Vault (xRBX) senders and totals that would need more than 25
  /// inputs, and only accepts the multi shape once the network has activated
  /// it (testnet today).
  Future<VbtcMultiTransferResult?> transferVbtcMulti({
    required String fromAddress,
    required String toAddress,
    required double totalAmount,
  }) async {
    const method = 'TransferVBTCMulti';
    final params = {
      'FromAddress': fromAddress,
      'ToAddress': toAddress,
      'TotalAmount': totalAmount,
    };

    _log(method, 'REQUEST POST /TransferVBTCMulti', params);

    try {
      final response = await postJson(
        "/TransferVBTCMulti",
        params: params,
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = response['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        final result = VbtcMultiTransferResult.fromJson(data);
        _log(method,
            'Multi transfer succeeded — txHash: ${result.transactionHash}, inputs: ${result.allocations.length}');
        return result;
      }

      _log(method, 'FAILED: ${data['Message']}');
      Toast.error(nodeRefusalMessage(data, fallback: globalL10n.r3fFailedTransferVbtc));
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return null;
    }
  }

  /// Transfer ownership of a vBTC V2 smart contract to a new address.
  Future<bool> transferOwnership({
    required String scUid,
    required String toAddress,
  }) async {
    const method = 'TransferOwnership';
    _log(method, 'REQUEST GET /TransferOwnership/$scUid/$toAddress');

    try {
      final result = await getJson(
        "/TransferOwnership/$scUid/$toAddress",
        cleanPath: false,
        inspect: true,
      );

      _log(method, 'RESPONSE', result);

      if (result['Success'] == true) {
        _log(method, 'Ownership transfer started');
        return true;
      }

      _log(method, 'FAILED: ${result['Message']}');
      Toast.error(nodeRefusalMessage(result, fallback: globalL10n.r3fFailedTransferOwnership));
      return false;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return false;
    }
  }

  /// Request a vBTC V2 withdrawal. Returns a [WithdrawalResult] with
  /// [requestHash] on success.
  Future<WithdrawalResult> requestWithdrawal({
    required String scUid,
    required String requestorAddress,
    required String btcAddress,
    required double amount,
    required int feeRate,
  }) async {
    const method = 'RequestWithdrawal';
    final params = {
      'SmartContractUID': scUid,
      'RequestorAddress': requestorAddress,
      'BTCAddress': btcAddress,
      'Amount': amount,
      'FeeRate': feeRate,
    };

    _log(method, 'REQUEST POST /RequestWithdrawal', params);

    try {
      final response = await postJson(
        "/RequestWithdrawal",
        params: params,
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = response['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        _log(method, 'Withdrawal requested — requestHash: ${data['RequestHash']} | status: ${data['Status']}');
        return WithdrawalResult(
          success: true,
          message: data['Message'],
          requestHash: data['RequestHash'],
          status: data['Status'],
        );
      }

      _log(method, 'FAILED: ${data['Message']}');
      return WithdrawalResult(
        success: false,
        message: nodeRefusalMessage(data, fallback: globalL10n.r3fFailedRequestWithdrawal),
      );
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      return WithdrawalResult(
        success: false,
        message: userErrorMessage(e),
      );
    }
  }

  /// Which vaults Core would draw [amount] from, asked before anything is
  /// signed: `GetRawRequestWithdrawalMultiTxData` without inputs runs the
  /// same allocation as [requestWithdrawalMulti] over the node's own vaults
  /// and builds the transaction without sending it.
  ///
  /// Returns null after surfacing Core's message on failure. With
  /// [onRefusal], a refusal from Core is handed to it to show instead.
  Future<VbtcMultiWithdrawalPreview?> previewWithdrawalMulti({
    required String requestorAddress,
    required String btcAddress,
    required double amount,
    required int feeRate,
    void Function(String message)? onRefusal,
  }) async {
    const method = 'GetRawRequestWithdrawalMultiTxData(preview)';
    final params = {
      'RequestorAddress': requestorAddress,
      'BTCAddress': btcAddress,
      'TotalAmount': amount,
      'FeeRate': feeRate,
    };

    _log(method, 'REQUEST POST /GetRawRequestWithdrawalMultiTxData', params);

    try {
      final response = await postJson(
        "/GetRawRequestWithdrawalMultiTxData",
        params: params,
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = response['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        return VbtcMultiWithdrawalPreview.fromJson(data);
      }

      _log(method, 'FAILED: ${data['Message']}');
      final message = nodeRefusalMessage(data, fallback: globalL10n.r3fFailedRequestWithdrawal);
      onRefusal != null ? onRefusal(message) : Toast.error(message);
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return null;
    }
  }

  /// One withdrawal request of [amount] drawn from several vaults. Core
  /// allocates largest first across every vault [requestorAddress] holds,
  /// checks each share against the fee floor and sends one transaction; each
  /// share is then paid by its own vault's Bitcoin transaction.
  ///
  /// Returns null after surfacing Core's message on failure.
  Future<VbtcMultiWithdrawalResult?> requestWithdrawalMulti({
    required String requestorAddress,
    required String btcAddress,
    required double amount,
    required int feeRate,
  }) async {
    const method = 'RequestWithdrawalMulti';
    final params = {
      // Unused by this route, but 9.0.0 nodes refuse a body without it (VerifiedX-Issues 359).
      'SmartContractUID': '',
      'RequestorAddress': requestorAddress,
      'BTCAddress': btcAddress,
      'Amount': amount,
      'FeeRate': feeRate,
    };

    _log(method, 'REQUEST POST /RequestWithdrawalMulti', params);

    try {
      final response = await postJson(
        "/RequestWithdrawalMulti",
        params: params,
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = response['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        final result = VbtcMultiWithdrawalResult.fromJson(data);
        _log(method, 'Withdrawal requested — requestHash: ${result.requestHash}, shares: ${result.allocations.length}');
        return result;
      }

      _log(method, 'FAILED: ${data['Message']}');
      Toast.error(nodeRefusalMessage(data, fallback: globalL10n.r3fFailedRequestWithdrawal));
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return null;
    }
  }

  /// Complete a pending withdrawal via FROST signing.
  /// Returns a [WithdrawalResult] with both transaction hashes on success.
  Future<WithdrawalResult> completeWithdrawal({
    required String scUid,
    required String withdrawalRequestHash,
  }) async {
    const method = 'CompleteWithdrawal';
    final params = {
      'SmartContractUID': scUid,
      'WithdrawalRequestHash': withdrawalRequestHash,
    };

    _log(method, 'REQUEST POST /CompleteWithdrawal (timeout: ${_completeWithdrawalTimeoutMs ~/ 1000}s)', params);

    try {
      final stopwatch = Stopwatch()..start();
      final response = await postJson(
        "/CompleteWithdrawal",
        params: params,
        cleanPath: false,
        inspect: true,
        timeout: _completeWithdrawalTimeoutMs,
      );
      stopwatch.stop();

      final Map<String, dynamic> data = response['data'];
      _log(method, 'RESPONSE (${stopwatch.elapsedMilliseconds}ms)', data);

      // A vault the chain watches: nothing was signed or sent, the answer only
      // says where the withdrawal stands.
      final watched = WatchedWithdrawal.fromCompletionAnswer(data);
      if (watched != null) {
        _log(method, 'Watched vault — state: ${watched.state} | paid: ${watched.paid} | btcTx: ${watched.bitcoinTxHash}');
        return WithdrawalResult(
          success: data['Success'] == true,
          message: watched.message,
          requestHash: withdrawalRequestHash,
          btcTransactionHash: watched.bitcoinTxHash,
          status: watched.status,
          watched: watched,
        );
      }

      if (data['Success'] == true) {
        _log(method, 'Withdrawal complete — vfxTx: ${data['VFXTransactionHash']} | btcTx: ${data['BTCTransactionHash']}');
        return WithdrawalResult(
          success: true,
          message: data['Message'],
          requestHash: withdrawalRequestHash,
          vfxTransactionHash: data['VFXTransactionHash'],
          btcTransactionHash: data['BTCTransactionHash'],
          status: data['Status'],
        );
      }

      _log(method, 'FAILED: ${data['Message']}');
      final String? message = data['Message'];
      final unpayable = data['Unpayable'] == true ||
          (message?.startsWith(unpayableWithdrawalMarker) ?? false);
      return WithdrawalResult(
        success: false,
        message: nodeRefusalMessage(
          message?.replaceFirst(unpayableWithdrawalMarker, '').trim(),
          fallback: globalL10n.r3fFailedCompleteWithdrawal,
        ),
        requestHash: withdrawalRequestHash,
        unpayable: unpayable,
      );
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      final timedOut = _isTimeout(e);
      return WithdrawalResult(
        success: false,
        message: timedOut
            ? "Timed out waiting for the signing ceremony to finish. The withdrawal may still be in progress."
            : userErrorMessage(e),
        requestHash: withdrawalRequestHash,
        timedOut: timedOut,
      );
    }
  }

  /// Where a withdrawal from a vault the chain watches stands, from
  /// `GetWithdrawalPin`, which reads chain state and signs nothing. Null when
  /// the vault is not watched or the node could not be asked.
  Future<WatchedWithdrawal?> watchedWithdrawal({
    required String scUid,
    required String withdrawalRequestHash,
  }) async {
    const method = 'GetWithdrawalPin';

    try {
      final result = await getJson(
        "/GetWithdrawalPin/$scUid/$withdrawalRequestHash",
        cleanPath: false,
      );
      final watched = WatchedWithdrawal.fromPinAnswer(Map<String, dynamic>.from(result));
      _log(method, watched == null ? 'Not a watched vault — ${result['Message']}' : 'state: ${watched.state} | paid: ${watched.paid} | btcTx: ${watched.bitcoinTxHash}');
      return watched;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      return null;
    }
  }

  /// Raises the Bitcoin fee of a pinned withdrawal on a watched vault, or with
  /// [release] gives it up (`BumpWithdrawalFee` / `ReleaseWithdrawal`, signed
  /// by the requester's account on this node). Returns the sent transaction's
  /// hash, or null after showing why it was refused.
  Future<String?> changeWatchedWithdrawal({
    required String scUid,
    required String requestorAddress,
    required String withdrawalRequestHash,
    required int feeRate,
    required bool release,
  }) async {
    final method = release ? 'ReleaseWithdrawal' : 'BumpWithdrawalFee';
    final params = {
      'SmartContractUID': scUid,
      'RequestorAddress': requestorAddress,
      'WithdrawalRequestHash': withdrawalRequestHash,
      'FeeRate': feeRate,
    };

    _log(method, 'REQUEST POST /$method', params);

    try {
      final response = await postJson(
        "/$method",
        params: params,
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = response['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        return data['FeeBumpTxHash'] as String? ?? '';
      }

      Toast.error(nodeRefusalMessage(data, fallback: globalL10n.bw2WatchedChangeFailed));
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return null;
    }
  }

  static bool _isTimeout(Object e) {
    if (e is! DioException) return false;
    return e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout;
  }

  /// Whether [withdrawalRequestHash] is still awaiting settlement.
  ///
  /// Returns null when this particular request's fate could not be
  /// established — callers must not treat that as settled.
  ///
  /// `ActiveWithdrawalRequestHash` alone cannot answer this. It is a single
  /// contract-wide slot that any holder's new request overwrites, and a
  /// cancellation clears it outright, so finding some other hash there says
  /// nothing about this one. Completion is the only event that records the
  /// request hash per request, in `WithdrawalHistory`, so that is what a
  /// "settled" verdict is built on.
  Future<bool?> isWithdrawalStillActive({
    required String scUid,
    required String withdrawalRequestHash,
  }) async {
    const method = 'IsWithdrawalStillActive';

    try {
      final result = await getJson(
        "/GetContractDetails/$scUid",
        cleanPath: false,
      );

      if (result['Success'] != true || result['Contract'] == null) {
        _log(method, 'Could not read contract state for scUid: $scUid — ${result['Message']}');
        return null;
      }

      final contract = Map<String, dynamic>.from(result['Contract']);

      final history = contract['WithdrawalHistory'];
      if (history is List) {
        final completed = history.any(
          (h) => h is Map && h['RequestHash'] == withdrawalRequestHash,
        );
        if (completed) {
          _log(method, 'Request $withdrawalRequestHash is in the withdrawal history — settled');
          return false;
        }
      }

      final active = contract['ActiveWithdrawalRequestHash'];
      if (active is String && active == withdrawalRequestHash) {
        _log(method, 'Request $withdrawalRequestHash is still the active withdrawal');
        return true;
      }

      // Not completed and not the active request: it was cancelled, or another
      // holder's request took the slot. Either way this cannot be called
      // settled, and reporting it as such would tell the user a withdrawal
      // finished when it did not.
      _log(method, 'Fate of $withdrawalRequestHash is unknown — active slot holds: $active');
      return null;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      return null;
    }
  }

  /// Cancel a stuck withdrawal (the requester, when a BTC transaction hash
  /// exists), or a watched vault's withdrawal still waiting for its Bitcoin
  /// transaction.
  Future<bool> cancelWithdrawal({
    required String scUid,
    required String ownerAddress,
    required String withdrawalRequestHash,
    String? btcTxHash,
    String? failureProof,
  }) async {
    const method = 'CancelWithdrawal';
    // A watched vault's cancel needs neither: no Bitcoin transaction is fixed
    // yet and no vote is held. Core 9.0.1's request model still requires both
    // fields, and refuses a body without them before the cancel runs; it
    // accepts them empty (VerifiedX-Issues 369).
    final params = {
      'SmartContractUID': scUid,
      'OwnerAddress': ownerAddress,
      'WithdrawalRequestHash': withdrawalRequestHash,
      'BTCTxHash': btcTxHash ?? '',
      'FailureProof': failureProof ?? '',
    };

    _log(method, 'REQUEST POST /CancelWithdrawal', params);

    try {
      final response = await postJson(
        "/CancelWithdrawal",
        params: params,
        cleanPath: false,
        inspect: true,
      );

      final Map<String, dynamic> data = response['data'];
      _log(method, 'RESPONSE', data);

      if (data['Success'] == true) {
        _log(method, 'Cancellation submitted');
        return true;
      }

      _log(method, 'FAILED: ${data['Message']}');
      Toast.error(nodeRefusalMessage(data, fallback: globalL10n.r3fFailedCancelWithdrawal));
      return false;
    } catch (e, st) {
      _log(method, 'EXCEPTION: $e\n$st');
      Toast.error(userErrorMessage(e));
      return false;
    }
  }
}
