import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/web_session_provider.dart';
import '../../core/services/password_prompt_service.dart';
import '../../core/dialogs.dart';
import '../account_notices/screens/account_update_placeholder_screen.dart';
import 'account_update_copy.dart';
import 'providers/account_update_controller.dart';
import 'providers/web_account_update_platform.dart';
import 'screens/account_update_screen.dart';
import 'services/new_web_account.dart';

/// "Start" on the notice dialog or banner. Web: opens the account update
/// for the signed-in account when it is one of [addresses]; another saved
/// account has to be switched to first. Desktop keeps the placeholder until
/// its flow is in.
Future<void> openAccountUpdate(BuildContext context, WidgetRef ref, List<String> addresses) async {
  if (!kIsWeb) {
    await AccountUpdatePlaceholderScreen.open(context, addresses);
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
