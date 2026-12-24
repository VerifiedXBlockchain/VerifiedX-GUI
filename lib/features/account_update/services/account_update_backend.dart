import '../models/account_update_inventory.dart';
import '../models/account_update_run.dart';

/// A step ready to go out: its transaction hash when known before the
/// broadcast, and the call that broadcasts it.
class PreparedAccountUpdateStep {
  final String? txHash;

  /// Broadcasts the transaction. Returns the hash when it only becomes known
  /// on broadcast (Bitcoin). Throws [AccountUpdateException] when refused.
  final Future<String?> Function() broadcast;

  const PreparedAccountUpdateStep({required this.txHash, required this.broadcast});
}

enum AccountUpdateProbe {
  /// In a block (BTC: seen by the explorer).
  confirmed,

  /// Not in a block yet, or the explorer could not answer.
  pending,

  /// The explorer has no record of it.
  notFound,
}

/// A refusal or failure the user can read and act on.
class AccountUpdateException implements Exception {
  final String message;

  const AccountUpdateException(this.message);

  @override
  String toString() => message;
}

/// The step has nothing to move any more (it left with an earlier step, or
/// outside the wizard). The engine marks it done rather than stopping.
class AccountUpdateNothingToMove extends AccountUpdateException {
  const AccountUpdateNothingToMove(super.message);
}

/// What one platform does for the account update: read the old account,
/// build and broadcast each step, and see whether a step's transaction
/// landed. Every read fails closed (throws) so a network error is never
/// taken for an empty account.
abstract class AccountUpdateBackend {
  Future<AccountUpdateInventory> inventory();

  /// Builds and signs [step]; nothing is broadcast yet. Amounts are taken
  /// from live balances, not from the plan.
  Future<PreparedAccountUpdateStep> prepare(AccountUpdateStep step, AccountUpdateRun run);

  Future<AccountUpdateProbe> probe(AccountUpdateStep step, AccountUpdateRun run);

  /// The network fee for a plain VFX transfer from the old address, for the
  /// plan's estimate. Null when it can't be quoted.
  Future<double?> estimateVfxFee();
}
