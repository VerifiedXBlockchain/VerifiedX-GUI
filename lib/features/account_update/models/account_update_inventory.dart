import '../../web/utils/pending_debits.dart';
import 'account_update_run.dart';

class InventoryVault {
  final String scIdentifier;
  final String name;

  /// What the old address holds in this vault, and what it can send now
  /// (less while a withdrawal is open).
  final double balance;
  final double available;
  final bool ownedByOld;

  const InventoryVault({
    required this.scIdentifier,
    required this.name,
    required this.balance,
    required this.available,
    required this.ownedByOld,
  });
}

class InventoryToken {
  final String scIdentifier;
  final String name;
  final String ticker;
  final double balance;
  final bool ownedByOld;

  const InventoryToken({
    required this.scIdentifier,
    required this.name,
    required this.ticker,
    required this.balance,
    required this.ownedByOld,
  });
}

class InventoryNft {
  final String id;
  final String name;

  const InventoryNft({required this.id, required this.name});
}

/// Everything the old account holds that the update moves.
class AccountUpdateInventory {
  final double vfxBalance;

  /// VFX that can't move yet (a time-locked receipt).
  final double vfxLocked;

  final String? domain;
  final List<InventoryNft> nfts;
  final List<InventoryToken> tokens;
  final List<InventoryVault> vaults;

  /// The web wallet's derived Vault account: its VFX balance and whether it
  /// is active (a send from it needs that). It always keeps
  /// [kVaultMinimumBalance], so only the rest moves.
  final double vaultAccountBalance;

  double get vaultAccountMovable => spendableVfx(balance: vaultAccountBalance, pendingDebit: 0, isVault: true);
  final bool vaultAccountActive;

  /// The web wallet's derived Bitcoin account, in satoshis.
  final int btcSats;

  /// What sweeping [btcSats] would cost in network fees, in satoshis, at the
  /// rate quoted when the account was read. Null when there is nothing to
  /// sweep or no quote.
  final int? btcFeeSats;

  const AccountUpdateInventory({
    required this.vfxBalance,
    this.vfxLocked = 0,
    this.domain,
    this.nfts = const [],
    this.tokens = const [],
    this.vaults = const [],
    this.vaultAccountBalance = 0,
    this.vaultAccountActive = false,
    this.btcSats = 0,
    this.btcFeeSats,
  });

  /// True when nothing the update moves is left. VFX up to [vfxDust] and
  /// Bitcoin below [btcDustSats] count as empty: they are what a fee leaves
  /// behind, not funds.
  bool isEmpty({double vfxDust = 0.0001, int btcDustSats = 1000}) {
    return vfxBalance <= vfxDust &&
        vfxLocked <= vfxDust &&
        domain == null &&
        nfts.isEmpty &&
        tokens.every((t) => t.balance <= 0 && !t.ownedByOld) &&
        vaults.every((v) => v.balance <= 0 && !v.ownedByOld) &&
        vaultAccountMovable <= vfxDust &&
        btcSats < btcDustSats;
  }
}

/// Bitcoin below this is not worth a sweep: the network fee would take a
/// large share of it.
const int kAccountUpdateBtcMinSats = 10000;

/// The steps for [inventory], in the order they run. The domain step is in
/// only when the user opted in; Bitcoin only above
/// [kAccountUpdateBtcMinSats]; the Vault account only with a balance.
List<AccountUpdateStep> planAccountUpdateSteps(
  AccountUpdateInventory inventory, {
  required bool includeDomain,
  required bool includeVaultAccount,
  required bool includeBtc,
}) {
  final steps = <AccountUpdateStep>[];

  for (final vault in inventory.vaults.where((v) => v.ownedByOld)) {
    steps.add(AccountUpdateStep(
      kind: AccountUpdateStepKind.vaultOwnership,
      ref: vault.scIdentifier,
      label: vault.name,
    ));
  }
  for (final nft in inventory.nfts) {
    steps.add(AccountUpdateStep(kind: AccountUpdateStepKind.nft, ref: nft.id, label: nft.name));
  }
  for (final token in inventory.tokens.where((t) => t.ownedByOld)) {
    steps.add(AccountUpdateStep(
      kind: AccountUpdateStepKind.tokenOwnership,
      ref: token.scIdentifier,
      label: token.ticker,
    ));
  }
  for (final token in inventory.tokens.where((t) => t.balance > 0)) {
    steps.add(AccountUpdateStep(
      kind: AccountUpdateStepKind.token,
      ref: token.scIdentifier,
      label: token.ticker,
      amount: token.balance,
    ));
  }
  if (includeDomain && inventory.domain != null) {
    steps.add(AccountUpdateStep(
      kind: AccountUpdateStepKind.domain,
      ref: inventory.domain!,
      label: inventory.domain!,
    ));
  }
  // A vault's owner balance goes with its ownership (seen on testnet), so
  // only vaults the old address holds without owning need a vBTC transfer.
  for (final vault in inventory.vaults.where((v) => v.balance > 0 && !v.ownedByOld)) {
    steps.add(AccountUpdateStep(
      kind: AccountUpdateStepKind.vbtc,
      ref: vault.scIdentifier,
      label: vault.name,
      amount: vault.available,
    ));
  }
  if (includeVaultAccount && inventory.vaultAccountMovable > 0.0001) {
    steps.add(AccountUpdateStep(
      kind: AccountUpdateStepKind.vaultFunds,
      ref: '',
      label: 'Vault account',
      amount: inventory.vaultAccountMovable,
    ));
  }
  if (includeBtc && inventory.btcSats > kAccountUpdateBtcMinSats) {
    steps.add(AccountUpdateStep(
      kind: AccountUpdateStepKind.btc,
      ref: '',
      label: 'BTC',
      amount: inventory.btcSats / 100000000,
    ));
  }
  if (inventory.vfxBalance > 0) {
    steps.add(AccountUpdateStep(
      kind: AccountUpdateStepKind.vfx,
      ref: '',
      label: 'VFX',
      amount: inventory.vfxBalance,
    ));
  }
  return steps;
}

/// Virtual sizes the web wallet's Bitcoin library uses for a P2WPKH spend.
const int kP2wpkhInputVbytes = 68;
const int kP2wpkhOutputVbytes = 31;
const int kTxOverheadVbytes = 10;

/// Outputs below this are refused by Bitcoin relay rules (P2WPKH dust).
const int kBtcDustSats = 294;

/// The fee the web wallet's Bitcoin library charges to spend [utxoCount]
/// UTXOs at [feeRate] sat/vB (it always sizes for a change output).
int btcSweepFeeSats({required int utxoCount, required int feeRate}) =>
    (utxoCount * kP2wpkhInputVbytes + 2 * kP2wpkhOutputVbytes + kTxOverheadVbytes) * feeRate;

/// What a sweep of every UTXO sends, in satoshis, with the fee the web
/// wallet's Bitcoin library charges for it.
///
/// The library sizes every transaction with a change output and adds one
/// only when the change is above zero, so sending `total - fee` leaves no
/// change and empties the address. Returns null when nothing would be left
/// above the dust limit.
int? btcSweepAmountSats({
  required int totalSats,
  required int utxoCount,
  required int feeRate,
}) {
  if (utxoCount <= 0 || totalSats <= 0) return null;
  final amount = totalSats - btcSweepFeeSats(utxoCount: utxoCount, feeRate: feeRate);
  return amount > kBtcDustSats ? amount : null;
}
