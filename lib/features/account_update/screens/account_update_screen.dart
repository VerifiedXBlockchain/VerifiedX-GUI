import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/app_constants.dart';
import '../../../core/components/idle_detector_wrapper.dart';
import '../../../core/components/buttons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/colors.dart';
import '../../account_notices/providers/account_notice_provider.dart';
import '../../send/send_amount.dart';
import '../../web/utils/pending_debits.dart';
import '../account_update_copy.dart';
import '../account_update_engine.dart';
import '../models/account_update_inventory.dart';
import '../models/account_update_run.dart';
import '../providers/account_update_controller.dart';

/// Makes the new account for the "new account" step. Returns the
/// destination, or null when the user cancelled or creation failed (after
/// setting an error on the controller).
typedef AccountUpdateCreator = Future<AccountUpdateDestination?> Function(
  BuildContext context,
  AccountUpdateController controller, {
  required bool useEmail,
});

/// The account update wizard, full screen. Platform specifics come in
/// through [platform] and [createAccount].
class AccountUpdateScreen extends ConsumerStatefulWidget {
  final AccountUpdatePlatform platform;
  final AccountUpdateCreator createAccount;

  /// The old account's email when it is an email and password account: the
  /// new account step then explains why the same pair can't be reused.
  final String? oldEmail;

  const AccountUpdateScreen({
    super.key,
    required this.platform,
    required this.createAccount,
    this.oldEmail,
  });

  static Future<void> open(
    BuildContext context, {
    required AccountUpdatePlatform platform,
    required AccountUpdateCreator createAccount,
    String? oldEmail,
  }) {
    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => AccountUpdateScreen(platform: platform, createAccount: createAccount, oldEmail: oldEmail),
      ),
    );
  }

  @override
  ConsumerState<AccountUpdateScreen> createState() => _AccountUpdateScreenState();
}

class _AccountUpdateScreenState extends ConsumerState<AccountUpdateScreen> {
  late final provider = StateNotifierProvider.autoDispose<AccountUpdateController, AccountUpdateState>((ref) {
    return AccountUpdateController(
      platform: widget.platform,
      store: StorageAccountUpdateStore(),
      noticeFetcher: ref.read(accountNoticeFetcherProvider),
      onRetired: (address) => ref.read(accountNoticeProvider.notifier).markMigrated(address),
    );
  });

  late final StateController<bool> _idleHold;

  @override
  void initState() {
    super.initState();
    _idleHold = ref.read(idleLockHoldProvider.notifier);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = ref.read(provider);
      if (state.stage == AccountUpdateStage.execute) {
        _idleHold.state = true;
        ref.read(provider.notifier).resume();
      } else if (state.stage == AccountUpdateStage.verify) {
        _idleHold.state = true;
        ref.read(provider.notifier).verify();
      }
    });
  }

  @override
  void dispose() {
    final hold = _idleHold;
    Future.microtask(() => hold.state = false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    // Transfers in flight hold the idle lock off; it would close this screen
    // and stop them. Activity here counts as activity for the lock.
    ref.listen<bool>(
        provider.select((s) => s.stage == AccountUpdateStage.execute || s.stage == AccountUpdateStage.verify),
        (_, running) => ref.read(idleLockHoldProvider.notifier).state = running);

    return Listener(
      onPointerDown: (_) => ref.read(idleActivityProvider.notifier).state++,
      child: Scaffold(
        backgroundColor: const Color(0xff050505),
        appBar: AppBar(
          title: const Text(AccountUpdateCopy.title),
          backgroundColor: Colors.black,
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _StageBody(
                      state: state,
                      controller: controller,
                      platform: widget.platform,
                      createAccount: widget.createAccount,
                      oldEmail: widget.oldEmail,
                    ),
                    if (state.error != null) ...[
                      const SizedBox(height: 16),
                      _Callout(text: state.error!, color: AppColors.getSanguine()),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StageBody extends StatelessWidget {
  final AccountUpdateState state;
  final AccountUpdateController controller;
  final AccountUpdatePlatform platform;
  final AccountUpdateCreator createAccount;
  final String? oldEmail;

  const _StageBody({
    required this.state,
    required this.controller,
    required this.platform,
    required this.createAccount,
    required this.oldEmail,
  });

  @override
  Widget build(BuildContext context) {
    switch (state.stage) {
      case AccountUpdateStage.explain:
        return _Section(
          title: AccountUpdateCopy.explainTitle,
          body: [
            const Text(AccountUpdateCopy.explainBody),
            const SizedBox(height: 16),
            _Labelled(label: AccountUpdateCopy.explainOldAddress, value: platform.oldAddress),
          ],
          actions: [AppButton(label: AccountUpdateCopy.next, onPressed: controller.loadInventory)],
        );
      case AccountUpdateStage.inventory:
        return _InventoryStage(state: state, controller: controller, platform: platform);
      case AccountUpdateStage.newAccount:
        return _NewAccountStage(
          state: state,
          controller: controller,
          createAccount: createAccount,
          oldEmail: oldEmail,
        );
      case AccountUpdateStage.backup:
        return _BackupStage(state: state, controller: controller, platform: platform);
      case AccountUpdateStage.plan:
        return _PlanStage(state: state, controller: controller, platform: platform);
      case AccountUpdateStage.execute:
        return _ExecuteStage(state: state, controller: controller);
      case AccountUpdateStage.verify:
        return _VerifyStage(state: state, controller: controller);
      case AccountUpdateStage.done:
        return _DoneStage(state: state, platform: platform);
    }
  }
}

class _InventoryStage extends StatelessWidget {
  final AccountUpdateState state;
  final AccountUpdateController controller;
  final AccountUpdatePlatform platform;

  const _InventoryStage({required this.state, required this.controller, required this.platform});

  @override
  Widget build(BuildContext context) {
    final inv = state.inventory;
    if (state.busy || inv == null) {
      return _Section(
        title: AccountUpdateCopy.inventoryTitle,
        body: [
          if (state.busy) const _Busy(text: AccountUpdateCopy.inventoryLoading),
        ],
        actions: [
          if (!state.busy) AppButton(label: AccountUpdateCopy.retry, onPressed: controller.loadInventory),
        ],
      );
    }
    return _Section(
      title: AccountUpdateCopy.inventoryTitle,
      body: [
        _InventoryList(inventory: inv, showVaultAccount: platform.movesVaultAccount, showBtc: platform.movesBtc),
        if (inv.vfxLocked > 0) ...[
          const SizedBox(height: 12),
          _Callout(text: AccountUpdateCopy.inventoryLocked, color: AppColors.getGold()),
        ],
      ],
      actions: [
        AppButton(
          label: AccountUpdateCopy.next,
          onPressed: () => controller.goTo(AccountUpdateStage.newAccount),
        ),
      ],
    );
  }
}

class _InventoryList extends StatelessWidget {
  final AccountUpdateInventory inventory;
  final bool showVaultAccount;
  final bool showBtc;

  const _InventoryList({required this.inventory, required this.showVaultAccount, required this.showBtc});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[
      _Row(AccountUpdateCopy.vfx, formatSendAmount(inventory.vfxBalance)),
      if (inventory.domain != null) _Row(AccountUpdateCopy.domain, inventory.domain!),
      if (inventory.nfts.isNotEmpty) _Row(AccountUpdateCopy.nfts, '${inventory.nfts.length}'),
      for (final t in inventory.tokens)
        _Row(AccountUpdateCopy.tokens, '${t.ticker} ${formatSendAmount(t.balance)}${t.ownedByOld ? ' · owner' : ''}'),
      for (final v in inventory.vaults)
        _Row(AccountUpdateCopy.vaults, '${v.name} ${formatSendAmount(v.balance)}${v.ownedByOld ? ' · owner' : ''}'),
      if (showVaultAccount && inventory.vaultAccountBalance > 0)
        _Row(AccountUpdateCopy.vaultAccount, '${formatSendAmount(inventory.vaultAccountBalance)} VFX'),
      if (showBtc && inventory.btcSats > 0)
        _Row(AccountUpdateCopy.btc, formatSendAmount(inventory.btcSats / 100000000)),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: rows);
  }
}

class _NewAccountStage extends StatelessWidget {
  final AccountUpdateState state;
  final AccountUpdateController controller;
  final AccountUpdateCreator createAccount;
  final String? oldEmail;

  const _NewAccountStage({
    required this.state,
    required this.controller,
    required this.createAccount,
    required this.oldEmail,
  });

  @override
  Widget build(BuildContext context) {
    Future<void> create(bool useEmail) async {
      final destination = await createAccount(context, controller, useEmail: useEmail);
      if (destination != null) await controller.acceptDestination(destination);
    }

    return _Section(
      title: AccountUpdateCopy.newAccountTitle,
      body: [
        if (oldEmail != null) ...[
          _Callout(text: AccountUpdateCopy.emailWarning, color: AppColors.getGold()),
          const SizedBox(height: 16),
        ],
        if (state.busy) const _Busy(text: AccountUpdateCopy.checkingNewAddress),
      ],
      actions: [
        AppButton(
          label: kIsWeb ? AccountUpdateCopy.newAccountMnemonic : AccountUpdateCopy.desktopNewAddress,
          disabled: state.busy,
          onPressed: () => create(false),
        ),
        if (oldEmail != null)
          AppButton(
            label: AccountUpdateCopy.newAccountPassword,
            type: AppButtonType.Outlined,
            disabled: state.busy,
            onPressed: () => create(true),
          ),
      ],
    );
  }
}

class _BackupStage extends StatelessWidget {
  final AccountUpdateState state;
  final AccountUpdateController controller;
  final AccountUpdatePlatform platform;

  const _BackupStage({required this.state, required this.controller, required this.platform});

  @override
  Widget build(BuildContext context) {
    final d = state.destination!;
    return _Section(
      title: AccountUpdateCopy.backupTitle,
      body: [
        Text(d.mnemonic != null
            ? AccountUpdateCopy.backupBody
            : d.email != null
                ? AccountUpdateCopy.backupEmailBody
                : AccountUpdateCopy.backupDesktopBody),
        const SizedBox(height: 16),
        _Labelled(label: AccountUpdateCopy.newAddress, value: d.address),
        if (d.mnemonic != null) _Labelled(label: AccountUpdateCopy.recoveryPhrase, value: d.mnemonic!, copy: true),
        if (d.privateKey != null) _Labelled(label: AccountUpdateCopy.privateKey, value: d.privateKey!, copy: true),
        const SizedBox(height: 8),
        AppButton(
          label: platform.backupActionLabel,
          variant: AppColorVariant.Secondary,
          icon: Icons.download,
          onPressed: platform.downloadBackup,
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: state.backupSaved,
          title: const Text(AccountUpdateCopy.savedIt),
          onChanged: (v) => controller.setBackupSaved(v ?? false),
        ),
      ],
      actions: [
        AppButton(
          label: AccountUpdateCopy.next,
          disabled: !state.backupSaved || state.busy,
          processing: state.busy,
          onPressed: controller.confirmBackup,
        ),
      ],
    );
  }
}

class _PlanStage extends StatelessWidget {
  final AccountUpdateState state;
  final AccountUpdateController controller;
  final AccountUpdatePlatform platform;

  const _PlanStage({required this.state, required this.controller, required this.platform});

  @override
  Widget build(BuildContext context) {
    final inv = state.inventory!;
    final steps = state.plannedSteps(movesVaultAccount: platform.movesVaultAccount, movesBtc: platform.movesBtc);
    final fee = state.feeEstimate;
    final chainSteps = steps.where((s) => s.kind != AccountUpdateStepKind.btc).length;
    final spent = (fee ?? 0) * chainSteps + (state.includeDomain && inv.domain != null ? ADNR_TRANSFER_COST : 0);
    final arrives = (inv.vfxBalance - spent).clamp(0, double.infinity).toDouble();

    return _Section(
      title: AccountUpdateCopy.planTitle,
      body: [
        const Text(AccountUpdateCopy.planBody),
        const SizedBox(height: 12),
        for (final step in steps) _Row(_kindLabel(step.kind), _planValue(step, inv, arrives)),
        if (inv.domain != null)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: state.includeDomain,
            title: Text(AccountUpdateCopy.domainOptIn(inv.domain!, formatSendAmount(ADNR_TRANSFER_COST))),
            subtitle: state.includeDomain ? null : const Text(AccountUpdateCopy.domainNotMoved),
            onChanged: (v) => controller.setIncludeDomain(v ?? false),
          ),
        if (platform.movesVaultAccount && inv.vaultAccountBalance > 0) const _Note(AccountUpdateCopy.vaultAccountNote),
        if (platform.movesBtc && inv.btcSats > kAccountUpdateBtcMinSats) const _Note(AccountUpdateCopy.btcNote),
        if (platform.movesBtc && inv.btcSats > 0 && inv.btcSats <= kAccountUpdateBtcMinSats)
          const _Note(AccountUpdateCopy.btcBelowMinimum),
        const SizedBox(height: 8),
        if (fee != null) _Note(AccountUpdateCopy.feeEstimate(formatSendAmount(fee))),
        _Note(AccountUpdateCopy.vfxArrives(formatSendAmount(arrives))),
      ],
      actions: [
        AppButton(
          label: AccountUpdateCopy.startTransfers,
          variant: AppColorVariant.Warning,
          disabled: steps.isEmpty,
          onPressed: controller.start,
        ),
      ],
    );
  }
}

class _ExecuteStage extends StatelessWidget {
  final AccountUpdateState state;
  final AccountUpdateController controller;

  const _ExecuteStage({required this.state, required this.controller});

  @override
  Widget build(BuildContext context) {
    final run = state.run!;
    return _Section(
      title: AccountUpdateCopy.executeTitle,
      body: [
        const Text(AccountUpdateCopy.executeBody),
        const SizedBox(height: 12),
        for (final step in run.steps)
          _StepTile(
            step: step,
            slow: state.slowStepId == step.id,
            onRetry: () => controller.retry(step.id),
            onSkip: step.kind == AccountUpdateStepKind.vfx ? null : () => controller.skip(step.id),
          ),
      ],
      actions: const [],
    );
  }
}

class _StepTile extends StatelessWidget {
  final AccountUpdateStep step;
  final bool slow;
  final VoidCallback onRetry;
  final VoidCallback? onSkip;

  const _StepTile({required this.step, required this.slow, required this.onRetry, required this.onSkip});

  @override
  Widget build(BuildContext context) {
    IconData icon;
    Color color;
    String status;
    switch (step.status) {
      case AccountUpdateStepStatus.pending:
        icon = Icons.radio_button_unchecked;
        color = Colors.white54;
        status = AccountUpdateCopy.statusPending;
        break;
      case AccountUpdateStepStatus.broadcasting:
        icon = Icons.upload;
        color = AppColors.getBlue();
        status = AccountUpdateCopy.statusBroadcasting;
        break;
      case AccountUpdateStepStatus.sent:
        icon = Icons.hourglass_top;
        color = AppColors.getBlue();
        status = AccountUpdateCopy.statusSent;
        break;
      case AccountUpdateStepStatus.confirmed:
        icon = Icons.check_circle;
        color = AppColors.getSpringGreen();
        status = AccountUpdateCopy.statusConfirmed;
        break;
      case AccountUpdateStepStatus.skipped:
        icon = Icons.remove_circle_outline;
        color = Colors.white54;
        status = AccountUpdateCopy.statusSkipped;
        break;
      case AccountUpdateStepStatus.failed:
        icon = Icons.error_outline;
        color = AppColors.getSanguine();
        status = AccountUpdateCopy.statusFailed;
        break;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2, right: 10),
            child: Icon(icon, size: 20, color: color),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${_kindLabel(step.kind)} · ${step.label}'),
                Text(status, style: TextStyle(fontSize: 12, color: color)),
                if (step.txHash != null)
                  SelectableText(
                    step.txHash!,
                    style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: Colors.white.withOpacity(0.5)),
                  ),
                if (slow && step.mayBeInFlight)
                  Text(AccountUpdateCopy.stillWaiting,
                      style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.7))),
                if (step.status == AccountUpdateStepStatus.failed) ...[
                  if (step.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(step.error!, style: const TextStyle(fontSize: 13)),
                    ),
                  const SizedBox(height: 6),
                  Wrap(spacing: 8, children: [
                    AppButton(label: AccountUpdateCopy.retry, size: AppSizeVariant.Sm, onPressed: onRetry),
                    if (onSkip != null)
                      AppButton(
                        label: AccountUpdateCopy.skip,
                        size: AppSizeVariant.Sm,
                        type: AppButtonType.Text,
                        variant: AppColorVariant.Light,
                        onPressed: onSkip,
                      ),
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _VerifyStage extends StatelessWidget {
  final AccountUpdateState state;
  final AccountUpdateController controller;

  const _VerifyStage({required this.state, required this.controller});

  @override
  Widget build(BuildContext context) {
    final left = state.leftOver;
    return _Section(
      title: AccountUpdateCopy.verifyTitle,
      body: [
        if (state.busy) const _Busy(text: AccountUpdateCopy.inventoryLoading),
        if (!state.busy && left != null) ...[
          const Text(AccountUpdateCopy.verifyLeft),
          const SizedBox(height: 8),
          _InventoryList(inventory: left, showVaultAccount: true, showBtc: true),
        ],
      ],
      actions: [
        if (!state.busy) AppButton(label: AccountUpdateCopy.verifyAgain, onPressed: controller.verify),
      ],
    );
  }
}

class _DoneStage extends StatefulWidget {
  final AccountUpdateState state;
  final AccountUpdatePlatform platform;

  const _DoneStage({required this.state, required this.platform});

  @override
  State<_DoneStage> createState() => _DoneStageState();
}

class _DoneStageState extends State<_DoneStage> {
  bool _opening = false;

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: AccountUpdateCopy.doneTitle,
      body: [
        const Text(AccountUpdateCopy.doneBody),
        const SizedBox(height: 12),
        _Labelled(label: AccountUpdateCopy.newAddress, value: widget.state.run!.newAddress),
      ],
      actions: [
        AppButton(
          label: AccountUpdateCopy.switchToNew,
          processing: _opening,
          onPressed: () async {
            setState(() => _opening = true);
            final opened = await widget.platform.openNewAccount();
            if (!mounted) return;
            setState(() => _opening = false);
            if (opened) Navigator.of(context).pop();
          },
        ),
      ],
    );
  }
}

final _amountFormat = NumberFormat('#,##0.########', 'en_US');

/// What a plan row moves, with its amount.
String _planValue(AccountUpdateStep step, AccountUpdateInventory inv, double vfxArrives) {
  switch (step.kind) {
    case AccountUpdateStepKind.nft:
      return AccountUpdateCopy.nftRow(step.label);
    case AccountUpdateStepKind.tokenOwnership:
      return AccountUpdateCopy.tokenOwnerRow(step.label);
    case AccountUpdateStepKind.token:
      return AccountUpdateCopy.tokenRow(_amountFormat.format(step.amount), step.label);
    case AccountUpdateStepKind.vbtc:
      return AccountUpdateCopy.vbtcRow(formatSendAmount(step.amount), step.label);
    case AccountUpdateStepKind.vaultFunds:
      return AccountUpdateCopy.vaultFundsRow(formatSendAmount(step.amount), formatSendAmount(kVaultMinimumBalance));
    case AccountUpdateStepKind.btc:
      return AccountUpdateCopy.btcRow(step.amount.toStringAsFixed(8), inv.btcFeeSats);
    case AccountUpdateStepKind.vfx:
      return AccountUpdateCopy.vfxRow(formatSendAmount(double.parse(vfxArrives.toStringAsFixed(5))));
    case AccountUpdateStepKind.domain:
    case AccountUpdateStepKind.vaultOwnership:
      return step.label;
  }
}

String _kindLabel(AccountUpdateStepKind kind) {
  switch (kind) {
    case AccountUpdateStepKind.vaultOwnership:
      return '${AccountUpdateCopy.vaults} vault';
    case AccountUpdateStepKind.nft:
      return 'NFT';
    case AccountUpdateStepKind.tokenOwnership:
      return 'Token owner';
    case AccountUpdateStepKind.token:
      return AccountUpdateCopy.tokens;
    case AccountUpdateStepKind.domain:
      return AccountUpdateCopy.domain;
    case AccountUpdateStepKind.vbtc:
      return AccountUpdateCopy.vaults;
    case AccountUpdateStepKind.vaultFunds:
      return AccountUpdateCopy.vaultAccount;
    case AccountUpdateStepKind.btc:
      return AccountUpdateCopy.btc;
    case AccountUpdateStepKind.vfx:
      return AccountUpdateCopy.vfx;
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<Widget> body;
  final List<Widget> actions;

  const _Section({required this.title, required this.body, required this.actions});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: Colors.white)),
        const SizedBox(height: 16),
        ...body,
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 20),
          Wrap(spacing: 12, runSpacing: 12, children: actions),
        ],
      ],
    );
  }
}

class _Row extends StatelessWidget {
  final String label;
  final String value;

  const _Row(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(label, style: TextStyle(color: Colors.white.withOpacity(0.7))),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}

class _Labelled extends StatelessWidget {
  final String label;
  final String value;
  final bool copy;

  const _Labelled({required this.label, required this.value, this.copy = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.7))),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: SelectableText(value, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
              ),
              if (copy)
                IconButton(
                  icon: const Icon(Icons.copy, size: 18),
                  tooltip: label,
                  onPressed: () => Clipboard.setData(ClipboardData(text: value)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  final String text;

  const _Note(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(text, style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.75))),
    );
  }
}

class _Callout extends StatelessWidget {
  final String text;
  final Color color;

  const _Callout({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        border: Border.all(color: color.withOpacity(0.6)),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(text),
    );
  }
}

class _Busy extends StatelessWidget {
  final String text;

  const _Busy({required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 10),
        Text(text),
      ],
    );
  }
}
