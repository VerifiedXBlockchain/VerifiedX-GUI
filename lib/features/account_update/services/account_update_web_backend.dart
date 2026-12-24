import 'package:dio/dio.dart';

import '../../../core/app_constants.dart';
import '../../../core/env.dart';
import '../../../core/services/base_service.dart';
import '../../../core/services/explorer_service.dart';
import '../../../l10n/l10n_helper.dart';
import '../../btc/services/btc_fee_rate_service.dart';
import '../../btc_web/models/btc_web_account.dart';
import '../../btc_web/services/btc_web_service.dart';
import '../../btc_web/services/vbtc_media_detection.dart';
import '../../btc_web/utils/vbtc_signing_checks.dart';
import '../../keygen/models/keypair.dart';
import '../../keygen/models/ra_keypair.dart';
import '../../raw/raw_service.dart';
import '../../send/send_amount.dart';
import '../../web/utils/contract_data_check.dart';
import '../../web/utils/pending_debits.dart';
import '../../web/utils/raw_transaction.dart';
import '../account_update_copy.dart';
import '../models/account_update_inventory.dart';
import '../models/account_update_run.dart';
import 'account_update_backend.dart';

/// Strict reads from Spyglass for the account update: unlike the wallet's
/// usual helpers these throw on any failure instead of returning empty.
class AccountUpdateExplorerReader extends ExplorerService {
  AccountUpdateExplorerReader({super.hostOverride});

  Future<Map<String, dynamic>> walletSummary(String address) async {
    final response = await getJson('/wallet/summary/', params: {'addresses': address});
    final results = response['results'];
    if (results is! List || results.isEmpty) {
      throw const AccountUpdateException(AccountUpdateCopy.errorReadAccount);
    }
    return Map<String, dynamic>.from(results.first as Map);
  }

  /// Every NFT [address] owns, across all pages.
  Future<List<Map<String, dynamic>>> nftsOwnedBy(String address) async {
    final items = <Map<String, dynamic>>[];
    for (var page = 1; page < 100; page++) {
      final response = await getJson('/nft/', params: {'owner_address': address, 'page': page});
      for (final item in (response['results'] as List)) {
        items.add(Map<String, dynamic>.from(item as Map));
      }
      final pages = response['num_pages'];
      if (pages is! int || page >= pages) break;
    }
    return items;
  }

  /// Token contracts whose owner is [address], whatever its balance.
  Future<List<Map<String, dynamic>>> tokensOwnedBy(String address) async {
    final items = <Map<String, dynamic>>[];
    for (var page = 1; page < 100; page++) {
      final response = await getJson('/fungible-tokens/', params: {'search': address, 'page': page});
      for (final item in (response['results'] as List)) {
        final token = Map<String, dynamic>.from(item as Map);
        if (token['owner_address'] == address) items.add(token);
      }
      final pages = response['num_pages'];
      if (pages is! int || page >= pages) break;
    }
    return items;
  }

  /// vBTC vaults [address] owns or holds a balance in.
  Future<List<Map<String, dynamic>>> vaultsFor(String address) async {
    final response = await getJson('/btc/vbtc-v2/$address/');
    return [
      for (final item in (response['results'] as List)) Map<String, dynamic>.from(item as Map),
    ];
  }

  Future<AccountUpdateProbe> transactionState(String hash) async {
    try {
      final data = await getJson('/transaction/$hash');
      final height = data['height'];
      return height is int && height > 0 ? AccountUpdateProbe.confirmed : AccountUpdateProbe.pending;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return AccountUpdateProbe.notFound;
      return AccountUpdateProbe.pending;
    }
  }
}

/// Reads from the Bitcoin explorer (Esplora) the web wallet already uses.
class AccountUpdateBtcReader extends BaseService {
  AccountUpdateBtcReader() : super(hostOverride: Env.btcExplorerApiBaseUrl);

  Future<List<Map<String, dynamic>>> utxos(String address) async {
    final response = await getJson('/address/$address/utxo', cleanPath: false, responseIsJson: true);
    return [for (final u in (response['data'] as List)) Map<String, dynamic>.from(u as Map)];
  }

  /// Confirmed plus unconfirmed balance, in satoshis.
  Future<int> balanceSats(String address) async {
    final data = await getJson('/address/$address', cleanPath: false);
    int sum(Map stats) => (stats['funded_txo_sum'] as int) - (stats['spent_txo_sum'] as int);
    return sum(data['chain_stats'] as Map) + sum(data['mempool_stats'] as Map);
  }

  /// Spends from [address] waiting in the mempool.
  Future<bool> hasUnconfirmedSpend(String address) async {
    final data = await getJson('/address/$address', cleanPath: false);
    return ((data['mempool_stats'] as Map)['spent_txo_sum'] as int) > 0;
  }

  Future<AccountUpdateProbe> transactionState(String txid) async {
    try {
      await getJson('/tx/$txid', cleanPath: false);
      // Seen by the explorer is enough here: nothing after this step
      // depends on the Bitcoin transaction being in a block.
      return AccountUpdateProbe.confirmed;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return AccountUpdateProbe.notFound;
      return AccountUpdateProbe.pending;
    }
  }
}

/// The web wallet's account update: signs with the session's keys in the
/// browser and broadcasts through Spyglass, as the rest of the web wallet.
class AccountUpdateWebBackend implements AccountUpdateBackend {
  final Keypair keypair;
  final RaKeypair? vaultKeypair;
  final BtcWebAccount? btcAccount;
  final AccountUpdateExplorerReader explorer;
  final AccountUpdateBtcReader btc;

  AccountUpdateWebBackend({
    required this.keypair,
    this.vaultKeypair,
    this.btcAccount,
    AccountUpdateExplorerReader? explorer,
    AccountUpdateBtcReader? btc,
  })  : explorer = explorer ?? AccountUpdateExplorerReader(),
        btc = btc ?? AccountUpdateBtcReader();

  String get _old => keypair.address;

  @override
  Future<AccountUpdateInventory> inventory() => readAccountUpdateInventory(
        explorer: explorer,
        btc: btc,
        address: _old,
        vaultAddress: vaultKeypair?.address,
        btcAddress: btcAccount?.address,
      );

  @override
  Future<double?> estimateVfxFee() => RawTransaction.estimateFee(
        fromAddress: _old,
        toAddress: _old,
        amount: 1,
        txType: TxType.rbxTransfer,
      );

  @override
  Future<PreparedAccountUpdateStep> prepare(AccountUpdateStep step, AccountUpdateRun run) async {
    switch (step.kind) {
      case AccountUpdateStepKind.vaultOwnership:
        return _vaultOwnership(step.ref, run.newAddress);
      case AccountUpdateStepKind.nft:
        return _nft(step.ref, run.newAddress);
      case AccountUpdateStepKind.tokenOwnership:
        return _raw(
          toAddress: run.newAddress,
          txType: TxType.tokenTx,
          data: {
            "Function": "TokenContractOwnerChange()",
            "ContractUID": step.ref,
            "FromAddress": _old,
            "ToAddress": run.newAddress,
          },
        );
      case AccountUpdateStepKind.token:
        return _token(step.ref, run.newAddress);
      case AccountUpdateStepKind.domain:
        return _raw(
          toAddress: run.newAddress,
          txType: TxType.adnr,
          amount: ADNR_TRANSFER_COST,
          data: {"Function": "AdnrTransfer()", "Name": step.ref},
        );
      case AccountUpdateStepKind.vbtc:
        return _vbtc(step.ref, run.newAddress);
      case AccountUpdateStepKind.vaultFunds:
        return _vaultFunds(run.newAddress);
      case AccountUpdateStepKind.btc:
        return _btc(run.newBtcAddress);
      case AccountUpdateStepKind.vfx:
        return _vfx(run.newAddress);
    }
  }

  @override
  Future<AccountUpdateProbe> probe(AccountUpdateStep step, AccountUpdateRun run) async {
    final hash = step.txHash;
    if (step.kind == AccountUpdateStepKind.btc) {
      if (hash != null) return btc.transactionState(hash);
      // The txid only comes back from the broadcast. Without it, an emptied
      // address means the sweep went out; a spend in the mempool means it
      // is on its way.
      final address = btcAccount?.address;
      if (address == null) return AccountUpdateProbe.notFound;
      if (await btc.balanceSats(address) < kAccountUpdateBtcMinSats) return AccountUpdateProbe.confirmed;
      return await btc.hasUnconfirmedSpend(address) ? AccountUpdateProbe.pending : AccountUpdateProbe.notFound;
    }
    if (hash == null) return AccountUpdateProbe.notFound;
    return explorer.transactionState(hash);
  }

  /// Signs a transaction from [from] (the old address unless given); the
  /// broadcast goes through Spyglass's /send.
  Future<PreparedAccountUpdateStep> _raw({
    required String toAddress,
    required int txType,
    double amount = 0,
    dynamic data,
    Keypair? from,
    int? unlockHours,
  }) async {
    final generated = await RawTransaction.generate(
      keypair: from ?? keypair,
      toAddress: toAddress,
      amount: amount,
      txType: txType,
      data: data,
      unlockHours: unlockHours,
    );
    final txData = generated.txData;
    if (txData == null) {
      throw AccountUpdateException(generated.refusalMessage ?? AccountUpdateCopy.errorBuildTx);
    }
    return PreparedAccountUpdateStep(
      txHash: txData['Hash']?.toString(),
      broadcast: () async {
        final result = await RawService().sendTransaction(transactionData: txData);
        if (result == null || result['Result'] != 'Success') {
          throw AccountUpdateException(result?['Message']?.toString() ?? AccountUpdateCopy.errorBroadcast);
        }
        return null;
      },
    );
  }

  Future<String> _beaconLocator(String scId, String toAddress, {required Future<bool> Function() hasNoMedia}) async {
    final signature = await RawTransaction.getSignature(
      message: scId,
      privateKey: keypair.private,
      publicKey: keypair.public,
    );
    if (signature == null) throw const AccountUpdateException(AccountUpdateCopy.errorSign);
    var locator = await RawService().beaconUpload(scId, toAddress, signature);
    if (locator != null && locator.trim().isEmpty) locator = null;
    if (locator != null) return locator;
    // A contract without media has nothing for the beacon to carry; the
    // protocol's "NA" locator tells the recipient to build it from chain data.
    if (await hasNoMedia()) return "NA";
    throw const AccountUpdateException(AccountUpdateCopy.errorBeacon);
  }

  void _checkTransfer(dynamic data, String scId, String toAddress) {
    if (!contractDataMatches(data, function: 'Transfer()', scId: scId, expected: {'ToAddress': toAddress})) {
      throw AccountUpdateException(contractDataError(data) ?? AccountUpdateCopy.errorBuildTx);
    }
  }

  Future<PreparedAccountUpdateStep> _vaultOwnership(String scId, String toAddress) async {
    final locator = await _beaconLocator(scId, toAddress, hasNoMedia: () async {
      final token = await explorer.getWebVbtcV2TokenDetail(scId);
      return vbtcContractHasNoMedia(token.nft);
    });
    final response = await explorer.getVbtcOwnershipTransferData(
      scIdentifier: scId,
      toAddress: toAddress,
      locator: locator,
    );
    if (response['success'] != true || response['tx_data'] == null) {
      throw AccountUpdateException(response['message']?.toString() ?? AccountUpdateCopy.errorBuildTx);
    }
    _checkTransfer(response['tx_data'], scId, toAddress);
    return _raw(toAddress: toAddress, txType: TxType.tokenizeTx, data: response['tx_data']);
  }

  Future<PreparedAccountUpdateStep> _nft(String id, String toAddress) async {
    final nft = await explorer.retrieveNft(id);
    if (nft == null) throw const AccountUpdateException(AccountUpdateCopy.errorReadAccount);
    if (nft.currentOwner.isNotEmpty && nft.currentOwner != _old) {
      throw const AccountUpdateException(AccountUpdateCopy.errorNotOwnedAnyMore);
    }
    final mediaLess =
        nft.primaryAsset.fileSize == 0 && nft.primaryAsset.location == "default" && nft.additionalAssets.isEmpty;
    final locator = mediaLess ? "NA" : await _beaconLocator(id, toAddress, hasNoMedia: () async => false);
    final data = await RawService().nftTransferData(id, toAddress, locator);
    if (data == null) throw const AccountUpdateException(AccountUpdateCopy.errorBuildTx);
    _checkTransfer(data, id, toAddress);
    return _raw(toAddress: toAddress, txType: TxType.nftTx, data: data);
  }

  Future<PreparedAccountUpdateStep> _token(String scId, String toAddress) async {
    final summary = await explorer.walletSummary(_old);
    final row = (summary['tokens'] as List? ?? [])
        .map((t) => Map<String, dynamic>.from(t as Map))
        .where((t) => t['sc_identifier'] == scId)
        .toList();
    final balance = row.isEmpty ? 0.0 : _toDouble(row.first['balance']);
    if (balance <= 0) throw const AccountUpdateNothingToMove(AccountUpdateCopy.errorNothingLeft);
    return _raw(
      toAddress: toAddress,
      txType: TxType.tokenTx,
      data: {
        "Function": "TokenTransfer()",
        "ContractUID": scId,
        "FromAddress": _old,
        "ToAddress": toAddress,
        "Amount": balance,
        "TokenTicker": row.first['ticker'],
        "TokenName": row.first['name'],
      },
    );
  }

  Future<PreparedAccountUpdateStep> _vbtc(String scId, String toAddress) async {
    final vault = (await explorer.vaultsFor(_old)).where((v) => v['sc_identifier'] == scId).toList();
    if (vault.isEmpty) throw const AccountUpdateNothingToMove(AccountUpdateCopy.errorNothingLeft);
    final available = vault.first['available_balances'] is Map
        ? _toDouble((vault.first['available_balances'] as Map)[_old])
        : _toDouble((vault.first['addresses'] as Map?)?[_old]);
    if (available <= 0) throw const AccountUpdateException(AccountUpdateCopy.errorVbtcNotAvailable);

    final prepared = await explorer.prepareV2Transfer(
      scIdentifier: scId,
      fromAddress: _old,
      toAddress: toAddress,
      amount: available,
    );
    final hash = prepared['Hash']?.toString();
    if (prepared['success'] != true || hash == null) {
      throw AccountUpdateException(prepared['message']?.toString() ?? AccountUpdateCopy.errorBuildTx);
    }
    if (!vbtcTransferMatches(prepared, scIdentifier: scId, fromAddress: _old, toAddress: toAddress, amount: available)) {
      throw AccountUpdateException(globalL10n.webSigningAnswerMismatch);
    }
    final signature = await RawTransaction.getSignature(
      message: hash,
      privateKey: keypair.private,
      publicKey: keypair.public,
    );
    if (signature == null) throw const AccountUpdateException(AccountUpdateCopy.errorSign);
    return PreparedAccountUpdateStep(
      txHash: hash,
      broadcast: () async {
        final result = await explorer.sendV2Transfer(hash: hash, signature: signature, publicKey: keypair.public);
        if (result['success'] != true) {
          throw AccountUpdateException(result['message']?.toString() ?? AccountUpdateCopy.errorBroadcast);
        }
        return null;
      },
    );
  }

  /// Sends the whole balance of [from] less the fee for that send.
  Future<PreparedAccountUpdateStep> _sweepVfx({
    required Keypair from,
    required String toAddress,
    int? unlockHours,
    bool isVault = false,
  }) async {
    final summary = await explorer.walletSummary(from.address);
    // A Vault has to keep a minimum balance; the rest can go.
    final balance = spendableVfx(balance: vfxBalanceDown(summary['balance_string'] ?? summary['balance']), pendingDebit: 0, isVault: isVault);
    if (balance <= 0) throw const AccountUpdateNothingToMove(AccountUpdateCopy.errorNothingLeft);
    final fitted = await fitAmountWithFee(
      amount: balance,
      spendable: balance,
      feeFor: (value) => RawTransaction.estimateFee(
        fromAddress: from.address,
        toAddress: toAddress,
        amount: value,
        txType: TxType.rbxTransfer,
        unlockHours: unlockHours,
      ),
    );
    if (fitted == null) throw const AccountUpdateException(AccountUpdateCopy.errorFeeQuote);
    if (fitted.feeNotCovered) throw const AccountUpdateException(AccountUpdateCopy.errorNoVfxForFees);
    return _raw(
      from: from,
      toAddress: toAddress,
      txType: TxType.rbxTransfer,
      amount: double.parse(formatSendAmount(fitted.amount)),
      unlockHours: unlockHours,
    );
  }

  Future<PreparedAccountUpdateStep> _vaultFunds(String toAddress) async {
    final vault = vaultKeypair;
    if (vault == null) throw const AccountUpdateNothingToMove(AccountUpdateCopy.errorNothingLeft);
    final summary = await explorer.walletSummary(vault.address);
    if (summary['activated'] != true || summary['deactivated'] == true) {
      throw const AccountUpdateException(AccountUpdateCopy.errorVaultInactive);
    }
    // A Vault send is always time-locked for at least 24 hours.
    return _sweepVfx(from: vault.asKeypair, toAddress: toAddress, unlockHours: 24, isVault: true);
  }

  Future<PreparedAccountUpdateStep> _vfx(String toAddress) => _sweepVfx(from: keypair, toAddress: toAddress);

  Future<PreparedAccountUpdateStep> _btc(String? toAddress) async {
    final account = btcAccount;
    if (account == null || toAddress == null) throw const AccountUpdateNothingToMove(AccountUpdateCopy.errorNothingLeft);
    final utxos = await btc.utxos(account.address);
    final total = utxos.fold<int>(0, (sum, u) => sum + (u['value'] as int));
    final feeRate = (await BtcFeeRateService().recommended()).halfHourFee;
    final sats = btcSweepAmountSats(totalSats: total, utxoCount: utxos.length, feeRate: feeRate);
    if (sats == null) throw const AccountUpdateException(AccountUpdateCopy.errorBtcTooSmall);
    return PreparedAccountUpdateStep(
      txHash: null,
      broadcast: () async {
        final txid = await BtcWebService().sendTransaction(account.wif, toAddress, sats / 100000000, feeRate);
        if (txid == null) throw const AccountUpdateException(AccountUpdateCopy.errorBroadcast);
        return txid;
      },
    );
  }
}

double _toDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? 0;
  return 0;
}

/// What [address] holds, read strictly from Spyglass (and the Bitcoin
/// explorer for [btcAddress]). [vaultAddress] and [btcAddress] are the web
/// wallet's derived accounts; desktop passes neither.
Future<AccountUpdateInventory> readAccountUpdateInventory({
  required AccountUpdateExplorerReader explorer,
  required String address,
  AccountUpdateBtcReader? btc,
  String? vaultAddress,
  String? btcAddress,
}) async {
  final _old = address;
  final summary = await explorer.walletSummary(_old);
  final vaultRows = await explorer.vaultsFor(_old);
  final vaultIds = vaultRows.map((v) => v['sc_identifier'] as String).toSet();

  final vaults = <InventoryVault>[];
  for (final row in vaultRows) {
    final held = (row['addresses'] is Map) ? (row['addresses'] as Map)[_old] : null;
    final available = (row['available_balances'] is Map) ? (row['available_balances'] as Map)[_old] : null;
    final balance = _toDouble(held);
    final owned = row['owner_address'] == _old;
    if (balance <= 0 && !owned) continue;
    vaults.add(InventoryVault(
      scIdentifier: row['sc_identifier'] as String,
      name: (row['name'] as String?) ?? 'vBTC',
      balance: balance,
      available: available == null ? balance : _toDouble(available),
      ownedByOld: owned,
    ));
  }

  final nfts = [
    for (final nft in await explorer.nftsOwnedBy(_old))
      if (nft['is_burned'] != true && !vaultIds.contains(nft['identifier'] ?? nft['sc_identifier']))
        InventoryNft(
          id: (nft['identifier'] ?? nft['sc_identifier']) as String,
          name: (nft['name'] as String?) ?? 'NFT',
        ),
  ];

  final tokens = <String, InventoryToken>{};
  for (final t in (summary['tokens'] as List? ?? [])) {
    final row = Map<String, dynamic>.from(t as Map);
    final id = row['sc_identifier'] as String;
    tokens[id] = InventoryToken(
      scIdentifier: id,
      name: row['name'] as String? ?? '',
      ticker: row['ticker'] as String? ?? '',
      balance: _toDouble(row['balance']),
      ownedByOld: false,
    );
  }
  for (final row in await explorer.tokensOwnedBy(_old)) {
    final id = row['sc_identifier'] as String;
    final existing = tokens[id];
    tokens[id] = InventoryToken(
      scIdentifier: id,
      name: row['name'] as String? ?? existing?.name ?? '',
      ticker: row['ticker'] as String? ?? existing?.ticker ?? '',
      balance: existing?.balance ?? 0,
      ownedByOld: true,
    );
  }

  var vaultBalance = 0.0;
  var vaultActive = false;
  if (vaultAddress != null) {
    final vault = await explorer.walletSummary(vaultAddress);
    vaultBalance = _toDouble(vault['balance']);
    vaultActive = vault['activated'] == true && vault['deactivated'] != true;
  }

  var btcSats = 0;
  int? btcFeeSats;
  if (btcAddress != null) {
    final reader = btc ?? AccountUpdateBtcReader();
    btcSats = await reader.balanceSats(btcAddress);
    if (btcSats > 0) {
      final utxos = await reader.utxos(btcAddress);
      final feeRate = (await BtcFeeRateService().recommended()).halfHourFee;
      btcFeeSats = btcSweepFeeSats(utxoCount: utxos.length, feeRate: feeRate);
    }
  }

  return AccountUpdateInventory(
    vfxBalance: _toDouble(summary['balance']),
    vfxLocked: _toDouble(summary['balance_locked']),
    domain: summary['adnr'] as String?,
    nfts: nfts,
    tokens: tokens.values.toList(),
    vaults: vaults,
    vaultAccountBalance: vaultBalance,
    vaultAccountActive: vaultActive,
    btcSats: btcSats,
    btcFeeSats: btcFeeSats,
  );
}
