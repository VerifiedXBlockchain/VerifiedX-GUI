import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/session_provider.dart';
import '../../bridge/services/bridge_service.dart';
import '../../wallet/providers/wallet_list_provider.dart';
import '../account_update_copy.dart';
import '../services/account_update_backend.dart';
import '../services/account_update_desktop_backend.dart';
import 'account_update_controller.dart';

/// A new address the local node made and holds.
class NewDesktopAddress {
  final String address;
  final String privateKey;

  const NewDesktopAddress(this.address, this.privateKey);

  /// Parses the node's /GetNewAddress reply (a one-item JSON list). Null for
  /// anything else.
  static NewDesktopAddress? fromResponse(String response) {
    try {
      final data = jsonDecode(response);
      final item = data is List && data.isNotEmpty ? data.first : data;
      if (item is! Map) return null;
      final address = item['Address'];
      final key = item['PrivateKey'];
      if (address is! String || key is! String) return null;
      return NewDesktopAddress(address, key);
    } catch (_) {
      return null;
    }
  }
}

/// The desktop wallet's side of the account update: the local node holds
/// the keys and signs; the new address is one more address in the wallet.
class DesktopAccountUpdatePlatform implements AccountUpdatePlatform {
  final ProviderContainer container;

  @override
  final String oldAddress;

  @override
  final AccountUpdateBackend backend;

  NewDesktopAddress? newAddress;

  DesktopAccountUpdatePlatform({required this.container, required this.oldAddress})
      : backend = AccountUpdateDesktopBackend(oldAddress: oldAddress);

  @override
  String? get oldVaultAddress => null;

  @override
  String? get oldBtcAddress => null;

  @override
  bool get movesVaultAccount => false;

  @override
  bool get movesBtc => false;

  /// The node already keeps the address; the wallet list just has to show it.
  @override
  Future<void> keepNewAccount() => container.read(sessionProvider.notifier).loadWallets();

  @override
  List<AccountUpdateExistingAccount> existingAccounts() {
    return [
      for (final wallet in container.read(walletListProvider))
        if (wallet.address != oldAddress && !wallet.address.startsWith('xRBX'))
          AccountUpdateExistingAccount(address: wallet.address, label: wallet.friendlyName),
    ];
  }

  /// The node holds every address in the wallet, so any of them opens.
  @override
  Future<bool> openNewAccount(String target) async {
    await container.read(sessionProvider.notifier).loadWallets();
    final wallets = container.read(walletListProvider);
    for (final wallet in wallets) {
      if (wallet.address == target) {
        container.read(sessionProvider.notifier).setCurrentWallet(wallet);
        return true;
      }
    }
    return false;
  }

  /// Desktop has no file download here: the key goes to the clipboard for
  /// the user to store, as the wallet's own key export does.
  @override
  String get backupActionLabel => AccountUpdateCopy.copyPrivateKey;

  @override
  void downloadBackup() {
    final key = newAddress?.privateKey;
    if (key != null) Clipboard.setData(ClipboardData(text: key));
  }

  Future<NewDesktopAddress?> create() async {
    final response = await BridgeService().newAddress();
    if (response == null) return null;
    return newAddress = NewDesktopAddress.fromResponse(response);
  }
}
