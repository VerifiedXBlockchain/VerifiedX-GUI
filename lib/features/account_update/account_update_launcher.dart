import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/web_session_provider.dart';
import '../../core/services/password_prompt_service.dart';
import '../../core/dialogs.dart';
import '../../core/providers/session_provider.dart';
import '../wallet/providers/wallet_list_provider.dart';
import 'providers/desktop_account_update_platform.dart';
import 'account_update_copy.dart';
import 'providers/account_update_controller.dart';
import 'providers/web_account_update_platform.dart';
import 'screens/account_update_screen.dart';
import 'services/new_web_account.dart';

/// "Start" on the notice dialog or banner. Web: opens the account update
/// for the signed-in account when it is one of [addresses]; another saved
/// account has to be switched to first. Desktop: for the selected address
/// when it is flagged, else the first flagged regular address in the
/// wallet.
Future<void> openAccountUpdate(BuildContext context, WidgetRef ref, List<String> addresses) async {
  if (!kIsWeb) {
    await _openDesktop(context, ref, addresses);
    return;
  }

  final session = ref.read(webSessionProvider);
  final keypair = session.keypair;
  final own = <String?>{keypair?.address, session.raKeypair?.address};
  if (keypair == null || !addresses.any(own.contains)) {
    await InfoDialog.show(title: AccountUpdateCopy.title, body: AccountUpdateCopy.explainOtherAccount);
    return;
  }

  final platform = WebAccountUpdatePlatform(
    container: ProviderScope.containerOf(context, listen: false),
    keypair: keypair,
    vaultKeypair: session.raKeypair,
    btcAccount: session.btcKeypair,
  );

  Future<AccountUpdateDestination?> create(
    BuildContext context,
    AccountUpdateController controller, {
    required bool useEmail,
  }) async {
    final email = keypair.email;
    final NewWebAccount? account;
    if (useEmail && email != null) {
      final password = await PasswordPromptService.promptNewPassword(
        context,
        title: AccountUpdateCopy.newAccountPassword,
        labelText: AccountUpdateCopy.newPasswordLabel,
        customMessage: AccountUpdateCopy.emailWarning,
      );
      if (password == null) return null;
      controller.setBusy(true);
      account = await createEmailWebAccount(email, password);
    } else {
      final password = await PasswordPromptService.promptNewPassword(
        context,
        title: AccountUpdateCopy.encryptionPasswordTitle,
        customMessage: AccountUpdateCopy.encryptionPasswordMessage,
      );
      if (password == null) return null;
      controller.setBusy(true);
      account = await createMnemonicWebAccount(password);
    }
    if (account == null) {
      controller.setError(AccountUpdateCopy.errorBuildTx);
      return null;
    }
    platform.newAccount = account;
    return AccountUpdateDestination(
      address: account.address,
      btcAddress: account.btcAccount?.address,
      mnemonic: account.mnemonic,
      privateKey: account.mnemonic == null ? account.keypair.privateCorrected : null,
      email: account.email,
    );
  }

  if (!context.mounted) return;
  await AccountUpdateScreen.open(
    context,
    platform: platform,
    createAccount: create,
    oldEmail: keypair.email,
  );
}

Future<void> _openDesktop(BuildContext context, WidgetRef ref, List<String> addresses) async {
  final local = ref.read(walletListProvider).map((w) => w.address).toSet();
  final current = ref.read(sessionProvider).currentWallet?.address;
  final candidates = addresses.where((a) => local.contains(a) && !a.startsWith('xRBX')).toList();
  final oldAddress = candidates.contains(current) ? current! : (candidates.isEmpty ? null : candidates.first);
  if (oldAddress == null) {
    await InfoDialog.show(title: AccountUpdateCopy.title, body: AccountUpdateCopy.vaultOnlyOnDesktop);
    return;
  }

  final platform = DesktopAccountUpdatePlatform(
    container: ProviderScope.containerOf(context, listen: false),
    oldAddress: oldAddress,
  );

  Future<AccountUpdateDestination?> create(
    BuildContext context,
    AccountUpdateController controller, {
    required bool useEmail,
  }) async {
    controller.setBusy(true);
    final created = await platform.create();
    if (created == null) {
      controller.setError(AccountUpdateCopy.errorBuildTx);
      return null;
    }
    return AccountUpdateDestination(address: created.address, privateKey: created.privateKey);
  }

  if (!context.mounted) return;
  await AccountUpdateScreen.open(context, platform: platform, createAccount: create);
}
