import 'dart:convert';

import '../../auth/auth_utils.dart';
import '../../btc_web/models/btc_web_account.dart';
import '../../btc_web/services/btc_web_service.dart';
import '../../keygen/models/keypair.dart';
import '../../keygen/models/ra_keypair.dart';
import '../../keygen/services/keygen_service.dart'
    if (dart.library.io) '../../keygen/services/keygen_service_mock.dart';

/// The account the update moves everything into, held in memory only until
/// it is saved (encrypted) with the wallet's other accounts.
class NewWebAccount {
  final Keypair keypair;
  final RaKeypair? vaultKeypair;
  final BtcWebAccount? btcAccount;

  /// Set for an account made from a new recovery phrase.
  final String? mnemonic;

  /// Set for an email and new password account.
  final String? email;

  /// Encrypts the keys in this browser. For an email account it is the
  /// account's own password.
  final String encryptionPassword;

  const NewWebAccount({
    required this.keypair,
    required this.encryptionPassword,
    this.vaultKeypair,
    this.btcAccount,
    this.mnemonic,
    this.email,
  });

  String get address => keypair.address;

  /// The backup file's text, in the same layout as the wallet's own key
  /// backup.
  String backupText() {
    final out = StringBuffer();
    if (mnemonic != null) out.write('Recovery Phrase:\n$mnemonic\n\n===================================\n\n');
    if (email != null) out.write('Email:\n$email\n\n===================================\n\n');
    out.write('VFX Account:\n\nAddress:\n${keypair.address}\n\n');
    out.write('Public Key:\n${keypair.public}\n\nPrivate Key:\n${keypair.privateCorrected}\n\n');
    out.write('===================================\n\n');
    final vault = vaultKeypair;
    if (vault != null) {
      out.write('VFX Vault Account:\n\nAddress:\n${vault.address}\n\n');
      out.write('Public Key:\n${vault.public}\n\nPrivate Key:\n${vault.privateCorrected}\n\n\n');
      out.write('Recovery Private Key:\n${vault.recoveryPrivateCorrected}\n\n');
      out.write('Recovery Address:\n${vault.recoveryAddress}\n\nRestore Code:\n${vault.restoreCode}\n\n');
      out.write('===================================\n\n');
    }
    final btc = btcAccount;
    if (btc != null) {
      out.write('BTC Account:\n\nAddresss: \n${btc.address}\n\n');
      out.write('Private Key: \n${btc.privateKey}\n\nWIF Private Key: \n${btc.wif}\n\n');
      out.write('===================================\n\n');
    }
    return out.toString();
  }

  List<int> backupBytes() => utf8.encode(backupText());
}

/// Makes the Vault and Bitcoin accounts the web wallet derives from a VFX
/// key, the same way it does when an account is created
/// (`handleCreateWithMnemonic` in auth_utils), so the new account opens
/// with the same three addresses later.
Future<NewWebAccount> _withDerivedAccounts(
  Keypair keypair, {
  required String encryptionPassword,
  String? mnemonic,
  String? email,
}) async {
  RaKeypair? vault;
  var append = 0;
  // The derived key is not always a Vault key; the wallet tries the next
  // suffix until it is. A handful of tries is normal.
  while (append < 1000) {
    var input = keypair.private;
    if (input.startsWith("00")) input = input.substring(2);
    final kp = await KeygenService.seedToKeypair("${input.substring(0, 32)}$append");
    if (kp != null) {
      final candidate = await KeygenService.importReserveAccountPrivateKey(kp.private);
      if (candidate.address.startsWith("xRBX")) {
        vault = candidate;
        break;
      }
    }
    append += 1;
  }

  final btc = await BtcWebService().keypairFromEmailPassword(
    btcGeneratedEmailFromPrivateKey(keypair.privateCorrected),
    btcGeneratedPasswordFromPrivateKey(keypair.privateCorrected),
  );

  return NewWebAccount(
    keypair: email != null ? keypair.copyWith(email: email) : keypair,
    vaultKeypair: vault,
    btcAccount: btc,
    mnemonic: mnemonic,
    email: email,
    encryptionPassword: encryptionPassword,
  );
}

Future<NewWebAccount?> createMnemonicWebAccount(String encryptionPassword) async {
  final keypair = await KeygenService.generate();
  if (keypair == null) return null;
  return _withDerivedAccounts(keypair, encryptionPassword: encryptionPassword, mnemonic: keypair.mneumonic);
}

Future<NewWebAccount?> createEmailWebAccount(String email, String newPassword) async {
  final normalized = email.toLowerCase();
  final keypair = await KeygenService.seedToKeypair(emailPasswordSeed(normalized, newPassword));
  if (keypair == null) return null;
  return _withDerivedAccounts(keypair, encryptionPassword: newPassword, email: normalized);
}
