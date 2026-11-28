/// What the account update moves, in the order it moves it: ownership first,
/// then balances, VFX last because every step before it spends VFX fees.
enum AccountUpdateStepKind {
  vaultOwnership,
  nft,
  tokenOwnership,
  token,
  domain,
  vbtc,
  vaultFunds,
  btc,
  vfx,
}

enum AccountUpdateStepStatus {
  /// Not started.
  pending,

  /// Signed and handed to the network. [AccountUpdateStep.txHash] is set
  /// before the broadcast where the hash is known up front, so a reload in
  /// the middle finds the transaction instead of sending it again.
  broadcasting,

  /// Accepted by the network, waiting for a block.
  sent,

  /// In a block (BTC: seen by the Bitcoin explorer).
  confirmed,

  /// Nothing to move after all, or the user left it out.
  skipped,

  /// Stopped with [AccountUpdateStep.error]; the user can retry or skip it.
  failed,
}

class AccountUpdateStep {
  final AccountUpdateStepKind kind;

  /// What the step moves: a smart contract id, a domain name, an address.
  /// Empty for the balance steps that have only one thing to move.
  final String ref;

  /// Shown to the user.
  final String label;

  /// For balances, what the inventory saw. The amount actually sent is
  /// recomputed from the live balance when the step runs.
  final double amount;

  final AccountUpdateStepStatus status;
  final String? txHash;
  final String? error;

  const AccountUpdateStep({
    required this.kind,
    required this.ref,
    required this.label,
    this.amount = 0,
    this.status = AccountUpdateStepStatus.pending,
    this.txHash,
    this.error,
  });

  String get id => '${kind.name}:$ref';

  bool get isDone =>
      status == AccountUpdateStepStatus.confirmed ||
      status == AccountUpdateStepStatus.skipped;

  /// A transaction may be out there: never build a new one for this step
  /// until it is found or ruled out.
  bool get mayBeInFlight =>
      status == AccountUpdateStepStatus.broadcasting ||
      status == AccountUpdateStepStatus.sent;

  AccountUpdateStep copyWith({
    double? amount,
    AccountUpdateStepStatus? status,
    String? txHash,
    bool clearTxHash = false,
    String? error,
    bool clearError = false,
  }) {
    return AccountUpdateStep(
      kind: kind,
      ref: ref,
      label: label,
      amount: amount ?? this.amount,
      status: status ?? this.status,
      txHash: clearTxHash ? null : (txHash ?? this.txHash),
      error: clearError ? null : (error ?? this.error),
    );
  }

  Map<String, dynamic> toJson() => {
        'kind': kind.name,
        'ref': ref,
        'label': label,
        'amount': amount,
        'status': status.name,
        'txHash': txHash,
        'error': error,
      };

  factory AccountUpdateStep.fromJson(Map<String, dynamic> json) {
    return AccountUpdateStep(
      kind: AccountUpdateStepKind.values.byName(json['kind'] as String),
      ref: json['ref'] as String,
      label: json['label'] as String,
      amount: (json['amount'] as num?)?.toDouble() ?? 0,
      status: AccountUpdateStepStatus.values.byName(json['status'] as String),
      txHash: json['txHash'] as String?,
      error: json['error'] as String?,
    );
  }
}

/// One account update from an old address to a new one. Holds addresses
/// only, never keys, so it can be kept in plain storage and resumed.
class AccountUpdateRun {
  final String oldAddress;
  final String? oldVaultAddress;
  final String? oldBtcAddress;
  final String newAddress;
  final String? newBtcAddress;
  final List<AccountUpdateStep> steps;
  final DateTime startedAt;

  /// Set once the closing inventory found the old addresses empty.
  final bool verified;

  /// The destination is an account the user already had, not one made by
  /// this update.
  final bool existingDestination;

  const AccountUpdateRun({
    required this.oldAddress,
    required this.newAddress,
    required this.steps,
    required this.startedAt,
    this.oldVaultAddress,
    this.oldBtcAddress,
    this.newBtcAddress,
    this.verified = false,
    this.existingDestination = false,
  });

  bool get allStepsDone => steps.every((s) => s.isDone);

  /// The step to work on: the first one not done, in order.
  AccountUpdateStep? get current {
    for (final step in steps) {
      if (!step.isDone) return step;
    }
    return null;
  }

  AccountUpdateRun replaceStep(AccountUpdateStep step) {
    return copyWith(steps: [
      for (final s in steps) s.id == step.id ? step : s,
    ]);
  }

  AccountUpdateRun copyWith({List<AccountUpdateStep>? steps, bool? verified}) {
    return AccountUpdateRun(
      oldAddress: oldAddress,
      oldVaultAddress: oldVaultAddress,
      oldBtcAddress: oldBtcAddress,
      newAddress: newAddress,
      newBtcAddress: newBtcAddress,
      steps: steps ?? this.steps,
      startedAt: startedAt,
      verified: verified ?? this.verified,
      existingDestination: existingDestination,
    );
  }

  Map<String, dynamic> toJson() => {
        'oldAddress': oldAddress,
        'oldVaultAddress': oldVaultAddress,
        'oldBtcAddress': oldBtcAddress,
        'newAddress': newAddress,
        'newBtcAddress': newBtcAddress,
        'steps': steps.map((s) => s.toJson()).toList(),
        'startedAt': startedAt.toIso8601String(),
        'verified': verified,
        'existingDestination': existingDestination,
      };

  factory AccountUpdateRun.fromJson(Map<String, dynamic> json) {
    return AccountUpdateRun(
      oldAddress: json['oldAddress'] as String,
      oldVaultAddress: json['oldVaultAddress'] as String?,
      oldBtcAddress: json['oldBtcAddress'] as String?,
      newAddress: json['newAddress'] as String,
      newBtcAddress: json['newBtcAddress'] as String?,
      steps: (json['steps'] as List)
          .map((s) => AccountUpdateStep.fromJson(Map<String, dynamic>.from(s as Map)))
          .toList(),
      startedAt: DateTime.parse(json['startedAt'] as String),
      verified: json['verified'] == true,
      existingDestination: json['existingDestination'] == true,
    );
  }
}
