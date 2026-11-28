import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/web_session_provider.dart';
import '../../../utils/html_helpers.dart';
import '../../btc_web/models/btc_web_account.dart';
import '../../keygen/models/keypair.dart';
import '../../keygen/models/ra_keypair.dart';
import '../../web/providers/multi_account_provider.dart';
import '../account_update_copy.dart';
import '../services/account_update_backend.dart';
import '../services/account_update_web_backend.dart';
import '../services/new_web_account.dart';
import 'account_update_controller.dart';

/// The web wallet's side of the account update: the session's keys sign,
/// and the new account joins the wallet's saved accounts.
class WebAccountUpdatePlatform implements AccountUpdatePlatform {
  /// The app's container, not a widget's ref: the screen outlives the
  /// banner that opened it.
  final ProviderContainer container;
  final Keypair keypair;
  final RaKeypair? vaultKeypair;
  final BtcWebAccount? btcAccount;

  @override
  final AccountUpdateBackend backend;

  /// Set once the user made the new account; in memory only.
  NewWebAccount? newAccount;

  WebAccountUpdatePlatform({
    required this.container,
    required this.keypair,
    this.vaultKeypair,
    this.btcAccount,
  }) : backend = AccountUpdateWebBackend(
          keypair: keypair,
          vaultKeypair: vaultKeypair,
          btcAccount: btcAccount,
        );

  @override
  String get oldAddress => keypair.address;

  @override
  String? get oldVaultAddress => vaultKeypair?.address;

  @override
  String? get oldBtcAddress => btcAccount?.address;

  @override
  bool get movesVaultAccount => vaultKeypair != null;

  @override
  bool get movesBtc => btcAccount != null;

  @override
  Future<void> keepNewAccount() async {
    final account = newAccount;
    if (account == null) throw StateError('No new account to keep');
    container.read(multiAccountProvider.notifier).add(
          keypair: account.keypair,
          raKeypair: account.vaultKeypair,
          btcKeypair: account.btcAccount,
          setAsCurrent: false,
          encryptionPassword: account.encryptionPassword,
        );
  }

  @override
  List<AccountUpdateExistingAccount> existingAccounts() {
    return [
      for (final account in container.read(multiAccountProvider))
        if (account.keypair != null && account.keypair!.address != oldAddress)
          AccountUpdateExistingAccount(
            address: account.keypair!.address,
            btcAddress: account.btcKeypair?.address,
            label: account.name,
          ),
    ];
  }

  /// Only an account made by this update is still unlocked in memory; a
  /// saved one is opened from the account menu with its password.
  @override
  Future<bool> openNewAccount(String address) async {
    final account = newAccount;
    if (account == null || account.keypair.address != address) return false;
    final session = container.read(webSessionProvider.notifier);
    session.encryptAndSaveKeys(account.keypair, account.vaultKeypair, account.btcAccount, account.encryptionPassword);
    session.login(
      account.keypair,
      account.vaultKeypair,
      account.btcAccount,
      andSave: false,
      encryptionPassword: account.encryptionPassword,
    );
    return true;
  }

  @override
  String get backupActionLabel => AccountUpdateCopy.download;

  @override
  void downloadBackup() {
    final account = newAccount;
    if (account == null) return;
    HtmlHelpers().downloadKeysWeb(account.backupBytes());
  }
}
