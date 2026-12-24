import 'dart:convert';

import '../../../core/services/base_service.dart';
import '../../bridge/services/bridge_service.dart';
import '../../send/send_amount.dart';
import '../../transactions/services/local_transaction_service.dart';
import '../account_update_copy.dart';
import '../models/account_update_inventory.dart';
import '../models/account_update_run.dart';
import 'account_update_backend.dart';
import 'account_update_web_backend.dart';

/// Calls to the local node for the account update, without the toasts the
/// wallet's own services show, so the wizard can say what happened.
class _NodeCalls extends BaseService {
  _NodeCalls([String? basePath]) : super(apiBasePathOverride: basePath);

  Future<Map<String, dynamic>> text(String path) async {
    final response = await getText(path, cleanPath: false, timeout: 0);
    try {
      final data = jsonDecode(response);
      if (data is Map<String, dynamic>) return data;
    } catch (_) {
      // Not JSON: the node answered in plain text, which is a refusal.
    }
    throw AccountUpdateException(response.trim().isEmpty ? AccountUpdateCopy.errorBroadcast : response.trim());
  }

  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> params) async {
    final response = await postJson(path, params: params, cleanPath: false);
    return Map<String, dynamic>.from(response['data'] as Map);
  }
}

/// The desktop wallet's account update: the local node signs and
/// broadcasts; Spyglass is read to see what is left and what landed.
/// Desktop Vault and Bitcoin accounts have their own keys, so only the VFX
/// address's assets move.
class AccountUpdateDesktopBackend implements AccountUpdateBackend {
  final String oldAddress;
  final AccountUpdateExplorerReader explorer;

  AccountUpdateDesktopBackend({required this.oldAddress, AccountUpdateExplorerReader? explorer})
      : explorer = explorer ?? AccountUpdateExplorerReader();

  @override
  Future<AccountUpdateInventory> inventory() async {
    // No Vault or Bitcoin account: desktop moves the VFX address's assets.
    return readAccountUpdateInventory(explorer: explorer, address: oldAddress);
  }

  @override
  Future<double?> estimateVfxFee() =>
      LocalTransactionService().vfxTransferFee(fromAddress: oldAddress, toAddress: oldAddress, amount: 1);

  @override
  Future<PreparedAccountUpdateStep> prepare(AccountUpdateStep step, AccountUpdateRun run) async {
    final to = run.newAddress;
    switch (step.kind) {
      case AccountUpdateStepKind.vaultOwnership:
        return _broadcastOnly(() async {
          final data = await _NodeCalls('/vbtcapi/vbtc').text('/TransferOwnership/${step.ref}/$to');
          _requireSuccess(data);
          return _hash(data);
        });
      case AccountUpdateStepKind.nft:
        return _broadcastOnly(() async {
          final data = await _NodeCalls('/scapi/scv1').text('/TransferNFT/${step.ref}/$to');
          _requireSuccess(data);
          return _hash(data);
        });
      case AccountUpdateStepKind.tokenOwnership:
        return _broadcastOnly(() async {
          final data = await _NodeCalls('/tkapi/TKV2').text('/ChangeTokenContractOwnership/${step.ref}/$oldAddress/$to');
          _requireSuccess(data);
          return _hash(data);
        });
      case AccountUpdateStepKind.token:
        final balance = await _tokenBalance(step.ref);
        if (balance <= 0) throw const AccountUpdateNothingToMove(AccountUpdateCopy.errorNothingLeft);
        return _broadcastOnly(() async {
          final data = await _NodeCalls('/tkapi/TKV2').text('/TransferToken/${step.ref}/$oldAddress/$to/${formatSendAmount(balance)}');
          _requireSuccess(data);
          return _hash(data);
        });
      case AccountUpdateStepKind.domain:
        return _broadcastOnly(() async {
          final data = await _NodeCalls('/txapi/TXV1').text('/TransferAdnr/$oldAddress/$to');
          _requireSuccess(data);
          return _hash(data);
        });
      case AccountUpdateStepKind.vbtc:
        final available = await _vbtcAvailable(step.ref);
        if (available <= 0) throw const AccountUpdateException(AccountUpdateCopy.errorVbtcNotAvailable);
        return _broadcastOnly(() async {
          final data = await _NodeCalls('/vbtcapi/vbtc').post('/TransferVBTC', {
            'SmartContractUID': step.ref,
            'FromAddress': oldAddress,
            'ToAddress': to,
            'Amount': available,
          });
          _requireSuccess(data);
          return _hash(data);
        });
      case AccountUpdateStepKind.vfx:
        return _vfx(to);
      case AccountUpdateStepKind.vaultFunds:
      case AccountUpdateStepKind.btc:
        throw const AccountUpdateNothingToMove(AccountUpdateCopy.errorNothingLeft);
    }
  }

  /// Without a hash (the node returns one only for some calls) a step counts
  /// as landed once its asset has left the old address.
  @override
  Future<AccountUpdateProbe> probe(AccountUpdateStep step, AccountUpdateRun run) async {
    final hash = step.txHash;
    if (hash != null) return explorer.transactionState(hash);
    final gone = await _assetGone(step);
    return gone ? AccountUpdateProbe.confirmed : AccountUpdateProbe.notFound;
  }

  Future<bool> _assetGone(AccountUpdateStep step) async {
    switch (step.kind) {
      case AccountUpdateStepKind.nft:
        final owned = await explorer.nftsOwnedBy(oldAddress);
        return !owned.any((n) => (n['identifier'] ?? n['sc_identifier']) == step.ref);
      case AccountUpdateStepKind.tokenOwnership:
        final owned = await explorer.tokensOwnedBy(oldAddress);
        return !owned.any((t) => t['sc_identifier'] == step.ref);
      case AccountUpdateStepKind.token:
        return await _tokenBalance(step.ref) <= 0;
      case AccountUpdateStepKind.domain:
        return (await explorer.walletSummary(oldAddress))['adnr'] == null;
      case AccountUpdateStepKind.vaultOwnership:
        final vaults = await explorer.vaultsFor(oldAddress);
        return !vaults.any((v) => v['sc_identifier'] == step.ref && v['owner_address'] == oldAddress);
      case AccountUpdateStepKind.vbtc:
        return await _vbtcHeld(step.ref) <= 0;
      case AccountUpdateStepKind.vfx:
        return _toDouble((await explorer.walletSummary(oldAddress))['balance']) <= 0.0001;
      case AccountUpdateStepKind.vaultFunds:
      case AccountUpdateStepKind.btc:
        return true;
    }
  }

  PreparedAccountUpdateStep _broadcastOnly(Future<String?> Function() send) =>
      PreparedAccountUpdateStep(txHash: null, broadcast: send);

  void _requireSuccess(Map<String, dynamic> data) {
    if (data['Result'] == 'Success' || data['Success'] == true) return;
    throw AccountUpdateException(data['Message']?.toString() ?? AccountUpdateCopy.errorBroadcast);
  }

  String? _hash(Map<String, dynamic> data) {
    for (final key in ['Hash', 'TransactionHash', 'TxHash']) {
      final value = data[key];
      if (value is String && value.isNotEmpty) return value;
    }
    return null;
  }

  Future<double> _tokenBalance(String scId) async {
    final summary = await explorer.walletSummary(oldAddress);
    for (final t in (summary['tokens'] as List? ?? [])) {
      final row = Map<String, dynamic>.from(t as Map);
      if (row['sc_identifier'] == scId) return _toDouble(row['balance']);
    }
    return 0;
  }

  Future<Map<String, dynamic>?> _vault(String scId) async {
    final vaults = await explorer.vaultsFor(oldAddress);
    for (final v in vaults) {
      if (v['sc_identifier'] == scId) return v;
    }
    return null;
  }

  Future<double> _vbtcHeld(String scId) async {
    final vault = await _vault(scId);
    return _toDouble((vault?['addresses'] as Map?)?[oldAddress]);
  }

  Future<double> _vbtcAvailable(String scId) async {
    final vault = await _vault(scId);
    if (vault == null) return 0;
    final available = (vault['available_balances'] as Map?)?[oldAddress];
    return available == null ? _toDouble((vault['addresses'] as Map?)?[oldAddress]) : _toDouble(available);
  }

  Future<PreparedAccountUpdateStep> _vfx(String to) async {
    final summary = await explorer.walletSummary(oldAddress);
    final balance = vfxBalanceDown(summary['balance_string'] ?? summary['balance']);
    if (balance <= 0) throw const AccountUpdateNothingToMove(AccountUpdateCopy.errorNothingLeft);
    final fitted = await fitAmountWithFee(
      amount: balance,
      spendable: balance,
      feeFor: (value) => LocalTransactionService().vfxTransferFee(fromAddress: oldAddress, toAddress: to, amount: value),
    );
    if (fitted == null) throw const AccountUpdateException(AccountUpdateCopy.errorFeeQuote);
    if (fitted.feeNotCovered) throw const AccountUpdateException(AccountUpdateCopy.errorNoVfxForFees);
    return _broadcastOnly(() async {
      final response = await BridgeService().getText(
        "/SendTransaction/$oldAddress/$to/${formatSendAmount(fitted.amount)}",
        timeout: 0,
      );
      final hash = BridgeService.txHashFromResponse(response);
      if (hash == null) {
        throw AccountUpdateException(response.trim().isEmpty ? AccountUpdateCopy.errorBroadcast : response.trim());
      }
      return hash;
    });
  }
}

double _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}
