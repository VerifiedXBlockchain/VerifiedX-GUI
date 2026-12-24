import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../btc/services/btc_service.dart';
import '../../../core/services/explorer_service.dart';
import '../../raw/raw_service.dart';
import '../../reserve/services/reserve_account_service.dart';

import '../../../core/app_constants.dart';
import '../../../core/providers/web_session_provider.dart';
import '../../../l10n/l10n_helper.dart';
import '../../../utils/toast.dart';
import '../../global_loader/global_loading_provider.dart';
import '../../smart_contracts/services/smart_contract_service.dart';
import '../../wallet/models/wallet.dart';
import '../../wallet/providers/wallet_list_provider.dart';
import '../../web/utils/contract_data_check.dart';
import '../../web/utils/raw_transaction.dart';
import '../models/nft.dart';
import '../services/nft_service.dart';
import '../services/vfx_shh_decryption_service.dart';
import '../../../core/utils/tx_refresh.dart';
import 'burned_provider.dart';
import 'transferred_provider.dart';
import '../../web/providers/multi_account_provider.dart';
import '../../bridge/services/bridge_service.dart';

class NftDetailProvider extends StateNotifier<Nft?> {
  final Ref ref;
  final String id;
  String? _decryptedMessage;

  NftDetailProvider(this.ref, this.id) : super(null) {
    init();
  }

  String? get decryptedMessage => _decryptedMessage;

  Future<Nft?> _retrieve() async {
    final nft = kIsWeb ? await ExplorerService().retrieveNft(id) : await NftService().retrieve(id);

    return nft;
  }

  Future<void> init() async {
    final nft = await _retrieve();
    if (!mounted) return;

    state = nft;

    pollForUpdate();
    pollForGeneralUpdate();
  }

  Future<void> pollForUpdate() async {
    if (state == null || !mounted) return;

    if (!state!.isPublished) {
      await Future.delayed(const Duration(seconds: 10));
      if (!mounted) return;

      final updated = await _retrieve();
      if (updated != null && updated.isPublished && mounted) {
        state = updated;
        return;
      }

      pollForUpdate();
    }
  }

  Future<void> pollForEvolutionUpdate(int stage) async {
    if (state == null || !mounted) return;
    await Future.delayed(const Duration(seconds: 10));
    if (!mounted) return;

    final updated = await _retrieve();
    if (updated != null && updated.currentEvolvePhaseIndex + 1 == stage && mounted) {
      state = updated;
      return;
    }

    if (mounted) pollForEvolutionUpdate(stage);
  }

  Future<void> pollForGeneralUpdate() async {
    if (state == null || !mounted) return;
    await Future.delayed(const Duration(seconds: 30));
    if (!mounted) return;

    final updated = await _retrieve();
    if (updated != null && mounted) {
      state = updated;
    }

    if (mounted) pollForGeneralUpdate();
  }

  Future<void> togglePrivate() async {
    if (state == null) return;
    final success = await NftService().togglePrivate(id);
    if (success) {
      state = state!.copyWith(isPublic: !state!.isPublic);
    } else {
      Toast.error();
    }
  }

  bool canTransact([bool mustBeOwner = true]) {
    if (state == null) {
      Toast.error();
      return false;
    }

    if (mustBeOwner) {
      Wallet? wallet = ref.read(walletListProvider).firstWhereOrNull((w) => w.address == state!.currentOwner);

      if (wallet == null && mustBeOwner) {
        Toast.error(globalL10n.svcNftNotOwner);

        return false;
      }

      wallet ??= ref.read(walletListProvider).firstWhereOrNull((w) => w.address == state!.minterAddress);

      if (wallet == null) {
        Toast.error(globalL10n.svcNftNotOwnerOrMinter);
        return false;
      }

      if (wallet.balance < MIN_RBX_FOR_SC_ACTION) {
        Toast.error(globalL10n.svcNftNotEnoughVfxAction);
        return false;
      }
    }

    return true;
  }

  Future<bool> transfer(String address, String? url, [bool isToken = false]) async {
    // if (!canTransact()) return false;
    ref.read(globalLoadingProvider.notifier).start();

    final success = isToken ? await BtcService().transferTokenOwnership(id, address, url) : await SmartContractService().transfer(id, address, url);
    ref.read(globalLoadingProvider.notifier).complete();
    if (success) {
      ref.read(transferredProvider.notifier).addId(id);
      notifyTransactionSubmitted();
      return true;
    }
    return false;
  }

  Future<bool> transferFromReserveAccount({
    required String toAddress,
    required String fromAddress,
    required String password,
    required int delayHours,
    String? backupUrl,
    bool isToken = false,
  }) async {
    if (isToken) {
      Toast.error(globalL10n.svcUnimplemented);
      return false;
    }
    // if (!canTransact()) return false;
    ref.read(globalLoadingProvider.notifier).start();
    final success = await ReserveAccountService().transferFromReserveAccount(
      id: id,
      fromAddress: fromAddress,
      toAddress: toAddress,
      password: password,
      delayHours: delayHours,
      backupUrl: backupUrl,
    );
    ref.read(globalLoadingProvider.notifier).complete();

    if (success) {
      ref.read(transferredProvider.notifier).addId(id);
      return true;
    }
    return false;
  }

  Future<bool?> transferWebOut(String toAddress, int? unlockHours) async {
    final keyPair = ref.read(webSessionProvider).keypair;
    final raKeypair = ref.read(webSessionProvider).raKeypair;
    // final usingRa = ref.read(webSessionProvider).usingRa;
    final usingRa = state?.currentOwner.startsWith("xRBX") == true;

    final address = !usingRa ? keyPair?.address : raKeypair?.address;
    final private = !usingRa ? keyPair?.private : raKeypair?.private;
    final public = !usingRa ? keyPair?.public : raKeypair?.public;

    if (address == null || private == null || public == null) {
      Toast.error(globalL10n.adnrNoAccountToast);
      return null;
    }

    // Media-less tokens (e.g. vBTC V2's synthetic FileSize=0 / Location
    // "default" placeholder) have no file on any node, so the beacon upload
    // must be skipped: a failed push leaves a stale beacon record that poisons
    // retries. "NA" is the protocol's no-media locator — recipients skip the
    // beacon download and create the contract from chain data.
    final isMediaLess = state != null &&
        state!.primaryAsset.fileSize == 0 &&
        state!.primaryAsset.location == "default" &&
        state!.additionalAssets.isEmpty;

    String? locator;
    if (isMediaLess) {
      locator = "NA";
    } else {
      final beaconSignature = await RawTransaction.getSignature(
        message: id,
        privateKey: private,
        publicKey: public,
      );

      if (beaconSignature == null) {
        Toast.error(globalL10n.svcBeaconSignatureError);
        return false;
      }

      locator = await RawService().beaconUpload(id, toAddress, beaconSignature);

      if (locator == null) {
        Toast.error(globalL10n.svcBeaconUploadRequestError);
        return false;
      }
    }

    final txService = RawService();

    final timestamp = await txService.getTimestamp();

    if (timestamp == null) {
      Toast.error(globalL10n.svcFailedRetrieveTimestamp);
      return false;
    }

    final nonce = await txService.getNonce(address);
    if (nonce == null) {
      Toast.error(globalL10n.svcFailedRetrieveNonce);
      return false;
    }

    final nftTransferData = await txService.nftTransferData(id, toAddress, locator);
    print("NFT Transfer data: $nftTransferData");
    if (!contractDataMatches(nftTransferData, function: 'Transfer()', scId: id, expected: {'ToAddress': toAddress})) {
      Toast.error(contractDataError(nftTransferData));
      return false;
    }

    final unlockTimestamp = unlockHours != null ? (DateTime.now().add(Duration(hours: unlockHours)).millisecondsSinceEpoch / 1000).round() : null;

    var txData = RawTransaction.buildTransaction(
        amount: 0.0,
        type: TxType.nftTx,
        toAddress: toAddress,
        fromAddress: address,
        timestamp: timestamp,
        nonce: nonce,
        data: nftTransferData,
        unlockTimestamp: unlockTimestamp);

    final fee = await txService.getFee(txData);

    if (fee == null) {
      Toast.error(globalL10n.svcFailedRetrieveFee);
      return false;
    }

    txData = RawTransaction.buildTransaction(
      amount: 0.0,
      type: TxType.nftTx,
      toAddress: toAddress,
      fromAddress: address,
      timestamp: timestamp,
      nonce: nonce,
      data: nftTransferData,
      fee: fee,
      unlockTimestamp: unlockTimestamp,
    );

    final hash = await txService.getHash(txData);

    if (hash == null) {
      Toast.error(txService.hashError ?? globalL10n.svcFailedParseHash);
      return null;
    }

    final signature = await RawTransaction.getSignature(message: hash, privateKey: private, publicKey: public);
    if (signature == null) {
      Toast.error(globalL10n.svcSignatureGenerationFailed);
      return false;
    }

    final isValid = await txService.validateSignature(
      hash,
      address,
      signature,
    );

    if (!isValid) {
      Toast.error(globalL10n.svcSignatureNotValid);
      return false;
    }

    txData = RawTransaction.buildTransaction(
      amount: 0.0,
      type: TxType.nftTx,
      toAddress: toAddress,
      fromAddress: address,
      timestamp: timestamp,
      nonce: nonce,
      data: nftTransferData,
      fee: fee,
      hash: hash,
      signature: signature,
      unlockTimestamp: unlockTimestamp,
    );

    final tx = await RawService().sendTransaction(
      transactionData: txData,
      ref: ref,
    );

    if (tx != null) {
      if (tx['Result'] == "Success") {
        return true;
      }
    }

    Toast.error(tx?['Message']);
    return false;
  }

  Future<bool> transferWebIn() async {
    final keypair = ref.read(webSessionProvider).keypair;
    if (keypair == null) {
      return false;
    }

    final locators = await RawService().getLocators(id);
    print("locators: $locators");
    if (locators == null) {
      Toast.error(globalL10n.svcLocatorsRequestFailed);
      return false;
    }

    if (locators == "NA") {
      // "NA" means the token has no media (e.g. vBTC V2) — there is nothing
      // to download from a beacon, so just refresh from chain data.
      state = await _retrieve();
      return true;
    }

    final message = id;

    final signature = await RawTransaction.getSignature(message: message, privateKey: keypair.private, publicKey: keypair.public);
    if (signature == null) {
      Toast.error(globalL10n.svcSignatureGenerationFailed);
      return false;
    }

    final isValid = await RawService().validateSignature(message, keypair.address, signature);

    if (!isValid) {
      Toast.error(globalL10n.svcSignatureNotValid);
      return false;
    }

    final beaconAssets = await RawService().beaconAssets(id, locators, keypair.address, signature);

    if (beaconAssets != true) {
      Toast.error(globalL10n.svcAssetsRequestFailed);
      return false;
    }

    state = await _retrieve();

    return true;
  }

  Future<bool> setEvolve(int stage, String toAddress) async {
    // if (!canTransact()) return false;

    if (kIsWeb) {
      final keypair = ref.read(webSessionProvider).keypair;
      if (keypair == null) {
        return false;
      }
      final txService = RawService();

      final timestamp = await txService.getTimestamp();

      if (timestamp == null) {
        Toast.error(globalL10n.svcFailedRetrieveTimestamp);
        return false;
      }

      final nonce = await txService.getNonce(keypair.address);
      if (nonce == null) {
        Toast.error(globalL10n.svcFailedRetrieveNonce);
        return false;
      }

      final evolveData = await txService.nftEvolveData(id, toAddress, stage);
      if (!contractDataMatches(
        evolveData,
        function: 'ChangeEvolveStateSpecific()',
        scId: id,
        expected: {'ToAddress': toAddress, 'NewEvoState': stage},
      )) {
        Toast.error(contractDataError(evolveData));
        return false;
      }

      var txData = RawTransaction.buildTransaction(
        amount: 0.0,
        type: TxType.nftTx,
        toAddress: toAddress,
        fromAddress: keypair.address,
        timestamp: timestamp,
        nonce: nonce,
        data: evolveData,
      );
      final fee = await txService.getFee(txData);

      if (fee == null) {
        Toast.error(globalL10n.svcFailedParseFee);
        return false;
      }

      txData = RawTransaction.buildTransaction(
        amount: 0.0,
        type: TxType.nftTx,
        toAddress: toAddress,
        fromAddress: keypair.address,
        timestamp: timestamp,
        nonce: nonce,
        data: evolveData,
        fee: fee,
      );

      final hash = (await txService.getHash(txData));

      if (hash == null) {
        Toast.error(txService.hashError ?? globalL10n.svcFailedParseHash);
        return false;
      }

      final signature = await RawTransaction.getSignature(message: hash, privateKey: keypair.private, publicKey: keypair.public);
      if (signature == null) {
        Toast.error(globalL10n.svcSignatureGenerationFailed);
        return false;
      }

      final isValid = await txService.validateSignature(
        hash,
        keypair.address,
        signature,
      );

      if (!isValid) {
        Toast.error(globalL10n.svcSignatureNotValid);
        return false;
      }

      txData = RawTransaction.buildTransaction(
        amount: 0.0,
        type: TxType.nftTx,
        toAddress: toAddress,
        fromAddress: keypair.address,
        timestamp: timestamp,
        nonce: nonce,
        data: evolveData,
        fee: fee,
        hash: hash,
        signature: signature,
      );

      final tx = await RawService().sendTransaction(
        transactionData: txData,
        ref: ref,
      );

      if (tx != null) {
        if (tx['Result'] == "Success") {
          return true;
        }
      }

      Toast.error(tx?['Message']);
      return false;
    } else {
      final success = await SmartContractService().evolve(id, toAddress, stage);

      return success;
    }
  }

  Future<bool> evolve() async {
    final stage = state!.currentEvolvePhaseIndex + 2;
    return await setEvolve(stage, state!.currentOwner);
  }

  Future<bool> devolve() async {
    final stage = state!.currentEvolvePhaseIndex;
    return await setEvolve(stage, state!.currentOwner);
  }

  Future<bool> burnWeb() async {
    final keypair = ref.read(webSessionProvider).keypair;
    if (keypair == null) {
      return false;
    }
    final txService = RawService();

    final timestamp = await txService.getTimestamp();

    if (timestamp == null) {
      Toast.error(globalL10n.svcFailedRetrieveTimestamp);
      return false;
    }

    final nonce = await txService.getNonce(keypair.address);
    if (nonce == null) {
      Toast.error(globalL10n.svcFailedRetrieveNonce);
      return false;
    }

    final nftBurnDataRaw = await RawService().nftBurnData(id, keypair.address);

    if (!contractDataMatches(nftBurnDataRaw, function: 'Burn()', scId: id, expected: {'FromAddress': keypair.address})) {
      Toast.error(contractDataError(nftBurnDataRaw));
      return false;
    }

    final nftBurnData = jsonDecode(nftBurnDataRaw);

    var txData = RawTransaction.buildTransaction(
      amount: 0.0,
      type: TxType.nftBurn,
      toAddress: keypair.address,
      fromAddress: keypair.address,
      timestamp: timestamp,
      nonce: nonce,
      data: nftBurnData,
    );

    final fee = await txService.getFee(txData);

    if (fee == null) {
      Toast.error(globalL10n.svcFailedParseFee);
      return false;
    }

    txData = RawTransaction.buildTransaction(
      amount: 0.0,
      type: TxType.nftBurn,
      toAddress: keypair.address,
      fromAddress: keypair.address,
      timestamp: timestamp,
      nonce: nonce,
      data: nftBurnData,
      fee: fee,
    );

    final hash = (await txService.getHash(txData));

    if (hash == null) {
      Toast.error(txService.hashError ?? globalL10n.svcFailedParseHash);
      return false;
    }

    final signature = await RawTransaction.getSignature(message: hash, privateKey: keypair.private, publicKey: keypair.public);
    if (signature == null) {
      Toast.error(globalL10n.svcSignatureGenerationFailed);
      return false;
    }

    final isValid = await txService.validateSignature(
      hash,
      keypair.address,
      signature,
    );

    if (!isValid) {
      Toast.error(globalL10n.svcSignatureNotValid);
      return false;
    }

    txData = RawTransaction.buildTransaction(
      amount: 0.0,
      type: TxType.nftBurn,
      toAddress: keypair.address,
      fromAddress: keypair.address,
      timestamp: timestamp,
      nonce: nonce,
      data: nftBurnData,
      fee: fee,
      hash: hash,
      signature: signature,
    );

    final tx = await RawService().sendTransaction(
      transactionData: txData,
      ref: ref,
    );

    if (tx != null) {
      if (tx['Result'] == "Success") {
        ref.read(burnedProvider.notifier).addId(id);

        return true;
      }
    }

    Toast.error(tx?['Message']);

    return false;
  }

  Future<bool> burn() async {
    if (!canTransact()) return false;

    final success = await SmartContractService().burn(id);

    if (success) {
      notifyTransactionSubmitted();
    }
    ref.read(burnedProvider.notifier).addId(id);
    return success;
  }

  /// Decrypts VFX-SHH encrypted message in NFT description
  /// Returns true if decryption was successful
  Future<bool> decryptMessage() async {
    if (state == null) {
      Toast.error(globalL10n.svcNftNotLoaded);
      return false;
    }

    if (!state!.hasEncryptedMessage) {
      Toast.error(globalL10n.svcNoEncryptedMessage);
      return false;
    }

    final encryptedMsg = state!.encryptedMessage;
    if (encryptedMsg == null) {
      Toast.error(globalL10n.svcCouldNotParseEncryptedMessage);
      return false;
    }

    final recipientAddress = encryptedMsg.recipientAddress;

    // Get private key for the recipient address
    String? privateKey;

    if (kIsWeb) {
      // Web: Get private key from multi-account provider or main keypair
      final keypair = ref.read(webSessionProvider).keypair;
      final allAccounts = ref.read(multiAccountProvider);

      if (keypair?.address == recipientAddress) {
        privateKey = keypair?.private;
      } else {
        // Check in multi-accounts
        final account = allAccounts.firstWhereOrNull(
          (a) => a.keypair?.address == recipientAddress,
        );
        privateKey = account?.keypair?.private;
      }
    } else {
      // Desktop: the node exports the key on request; the caller unlocks an
      // encrypted wallet first.
      final wallet = ref.read(walletListProvider).firstWhereOrNull((w) => w.address == recipientAddress);

      if (wallet != null) {
        final export = await BridgeService().getPrivateKey(wallet.address);
        if (!export.isExported) {
          Toast.error(export.message ?? globalL10n.walletKeyExportUnavailable);
          return false;
        }
        privateKey = export.privateKey;
      }
    }

    if (privateKey == null || privateKey.isEmpty) {
      Toast.error(globalL10n.svcPrivateKeyNotFoundRecipient);
      return false;
    }

    // Decrypt the message
    final plaintext = await VfxShhDecryptionService.decrypt(
      encryptedMsg.encryptedData,
      privateKey,
    );

    if (plaintext == null) {
      Toast.error(globalL10n.svcDecryptFailed);
      return false;
    }

    // Store decrypted message flag
    _decryptedMessage = plaintext;

    // Replace only the VFX-SHH encrypted block with the decrypted text
    final originalDescription = state!.currentEvolveDescription;

    // Build the VFX-SHH pattern to find and replace
    // The description might have literal \n or actual newlines
    final pattern = RegExp(
      r'VFX-SHH:' + RegExp.escape(recipientAddress) + r'(?:\\n|\s*\n\s*)[A-Za-z0-9+/=\n\s\\]+?(?:\\n|\s*\n\s*)/VFX-SHH',
      caseSensitive: false,
      multiLine: true,
    );

    final updatedDescription = originalDescription.replaceFirst(
      pattern,
      plaintext,
    );

    // Update state with decrypted description (triggers UI rebuild)
    state = state!.copyWith(description: updatedDescription);

    Toast.message(globalL10n.svcMessageDecryptedSuccess);
    return true;
  }

  /// Clears the decrypted message (for re-encryption scenarios)
  void clearDecryptedMessage() {
    _decryptedMessage = null;
  }
}

final nftDetailProvider = StateNotifierProvider.autoDispose.family<NftDetailProvider, Nft?, String>(
  (ref, id) => NftDetailProvider(ref, id),
);
