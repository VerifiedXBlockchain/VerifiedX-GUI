/// Every user-facing string of the account update, in one place.
///
/// PLACEHOLDER COPY: final wording is still to be written and translated.
/// Once it is, move these into the l10n ARB files like the rest of the app.
class AccountUpdateCopy {
  AccountUpdateCopy._();

  static const title = 'Account update';

  // Explain
  static const explainTitle = 'Move to a new account';
  static const explainBody =
      "We'll move everything from this account to a new one, or to another account of yours: domains, NFTs, tokens, vBTC and your balances. You keep full control the whole time; nothing leaves your wallet except the transfers you approve here.";
  static const explainOldAddress = 'Account to update';
  static const explainOtherAccount =
      'This address belongs to another saved account. Switch to that account first, then start the update from there.';

  // Inventory
  static const inventoryTitle = 'What this account holds';
  static const inventoryLoading = 'Checking this account…';
  static const inventoryEmpty = 'This account holds nothing to move.';
  static const inventoryLocked =
      'Some VFX is time-locked and will only arrive at this address later. Come back to move it once it unlocks.';
  static const vfx = 'VFX';
  static const domain = 'Domain';
  static const nfts = 'NFTs';
  static const tokens = 'Tokens';
  static const vaults = 'vBTC';
  static const vaultAccount = 'Vault account';
  static const btc = 'BTC';

  // New account
  static const newAccountTitle = 'Your new account';
  static const destinationTitle = 'Where should everything go?';
  static const newAccountMnemonic = 'Create a new recovery phrase (recommended)';
  static const newAccountPassword = 'Use the same email with a new password';
  static const emailWarning =
      'Your email and password always lead back to this same address, so the new account needs something new. A new recovery phrase is the safest choice. If you prefer your email, pick a password you have never used here before.';
  static const newPasswordLabel = 'New password';
  static const newPasswordConfirmLabel = 'Confirm new password';
  static const newPasswordMismatch = 'The passwords do not match.';
  static const newPasswordTooShort = 'Use at least 8 characters.';
  static const create = 'Create';
  static const checkingNewAddress = 'Checking the new address…';
  static const newAddressSame =
      'That leads back to the same address. Choose a different password or a recovery phrase.';
  static const newAddressFlagged = 'That address also needs an update. Choose a different password or a recovery phrase.';
  static const newAddressCheckFailed =
      "We couldn't confirm the new address is ready. Check your connection and try again.";
  static const useExisting = 'Use an account I already have';
  static const existingTitle = 'Move to an account you already have';
  static const existingBody =
      'Pick another account in this wallet, or enter an address you control. It is checked before anything is sent.';
  static const existingOther = 'Another address';
  static const existingAddressLabel = 'Address';
  static const existingAddressInvalid = 'Enter a full VFX address. Vault account addresses cannot be used.';
  static const existingBtcLabel = 'Bitcoin address for your BTC';
  static const existingBtcHint = 'This account holds BTC, so it needs a Bitcoin address you control.';
  static const existingBtcInvalid = 'Enter a full Bitcoin address.';
  static const existingConfirm = 'I control this address and its keys are backed up';
  static const existingNone = 'No other accounts in this wallet.';
  static const useThisAccount = 'Use this account';
  static const cancel = 'Cancel';
  static const existingSame = 'That is the account you are updating. Choose a different one.';
  static const existingFlagged =
      'That address also needs an update, so it cannot receive these assets. Choose another account or create a new one.';
  static const existingBtcSame = 'That Bitcoin address is the one you are moving from. Choose a different one.';
  static const existingNeedsBtc = 'This account holds BTC. Add a Bitcoin address you control to move it to.';
  static const encryptionPasswordTitle = 'Protect the new account';
  static const encryptionPasswordMessage = 'This password unlocks the new account in this browser.';

  // Backup
  static const backupTitle = 'Save your new account';
  static const backupBody =
      'Write down the recovery phrase and keep it somewhere safe and offline. It is the only way to restore this account.';
  static const backupEmailBody =
      'Your new account opens with your email and the new password. Save the private key below as a backup.';
  static const recoveryPhrase = 'Recovery phrase';
  static const privateKey = 'Private key';
  static const newAddress = 'New address';
  static const download = 'Download backup';
  static const copyPrivateKey = 'Copy private key';
  static const desktopNewAddress = 'Create a new address';
  static const backupDesktopBody =
      'Save the private key of the new address somewhere safe and offline. It is the only way to restore this address outside this wallet.';
  static const vaultOnlyOnDesktop =
      'Vault accounts on desktop are updated from the Vault account screen. Move its funds to a regular address first.';
  static const savedIt = 'I saved my new account details';

  // Plan
  static const planTitle = 'Review the transfers';
  static const planBody =
      'Each transfer runs in order and waits for the network to confirm it before the next one starts. VFX moves last, after the fees for everything else.';
  static String domainOptIn(String domain, String cost) =>
      'Move $domain too (costs $cost VFX, which is burned)';
  static const domainNotMoved = 'Not moving the domain: it stays with the old address.';
  static String feeEstimate(String fee) => 'Network fee about $fee VFX each';
  static String vfxArrives(String amount) => 'About $amount VFX arrives at the new address';
  static String vfxArrivesExisting(String amount) => 'About $amount VFX arrives at the account you chose';
  static const vaultAccountNote =
      'Vault account funds arrive after its 24-hour hold. The Vault account keeps the 0.5 VFX it must always hold.';
  static const btcBelowMinimum = 'The BTC balance is too small to move; the network fee would take most of it.';
  static const btcNote = 'BTC goes to the Bitcoin address of your new account.';
  static const btcExistingNote = 'BTC goes to the Bitcoin address of the account you chose.';
  static String nftRow(String name) => '"$name"';
  static String tokenOwnerRow(String ticker) => 'Ownership of $ticker';
  static String tokenRow(String amount, String ticker) => '$amount $ticker';
  static String vbtcRow(String amount, String name) => '$amount vBTC ($name)';
  static String vaultFundsRow(String amount, String minimum) => '$amount VFX ($minimum VFX must stay)';
  static String btcRow(String amount, int? feeSats) =>
      feeSats == null ? '$amount BTC' : '$amount BTC (network fee about $feeSats sats)';
  static String vfxRow(String amount) => 'about $amount VFX';
  static const startTransfers = 'Start transfers';

  // Execute
  static const executeTitle = 'Moving your account';
  static const executeBody = 'Keep this page open. If it closes, come back and it carries on where it stopped.';
  static const statusPending = 'Waiting';
  static const statusBroadcasting = 'Sending';
  static const statusSent = 'Waiting for confirmation';
  static const statusConfirmed = 'Done';
  static const statusSkipped = 'Skipped';
  static const statusFailed = 'Stopped';
  static const retry = 'Retry';
  static const skip = 'Skip';
  static const stillWaiting = 'Still waiting for the network. This can take a few minutes.';

  // Verify / done
  static const verifyTitle = 'Checking the old account';
  static const verifyLeft = 'Something is still on the old account:';
  static const verifyAgain = 'Check again';
  static const doneTitle = 'Your account is updated';
  static const doneBody =
      'Everything has moved to your new account. The old address is now retired: do not receive funds there. Update anywhere you shared it.';
  static const switchToNew = 'Open my new account';
  static const doneExistingBody =
      'Everything has moved to the account below. The old address is now retired: do not receive funds there. Update anywhere you shared it.';
  static const switchToExisting = 'Open that account';
  static const switchFromMenu = 'Switch to it from the account menu.';
  static const destinationAddress = 'Moved to';

  static const next = 'Continue';
  static const back = 'Back';
  static const close = 'Close';
  static const resume = 'Resume';

  // Errors
  static const errorReadAccount = "We couldn't read the account. Check your connection and try again.";
  static const errorBuildTx = "The network didn't accept this transfer.";
  static const errorBroadcast = "The transfer couldn't be sent.";
  static const errorSign = "The transfer couldn't be signed.";
  static const errorBeacon = "The NFT's media couldn't be prepared for transfer. Try again in a moment.";
  static const errorNotOwnedAnyMore = 'This item is no longer on the old address.';
  static const errorNothingLeft = 'Nothing left to move here.';
  static const errorVbtcNotAvailable =
      'This vBTC is held by an open withdrawal. Finish or cancel the withdrawal, then retry.';
  static const errorFeeQuote = "The network fee couldn't be quoted. Try again.";
  static const errorNoVfxForFees =
      'The old address needs a little VFX to pay network fees. Send a small amount of VFX to it, then retry.';
  static const errorVaultInactive =
      'The Vault account is not active, so its funds cannot be sent from here.';
  static const errorBtcTooSmall = 'The BTC balance is too small to move after the network fee.';
  static const errorNotFound =
      'The network has no record of this transfer. Retry to send it again.';
}
