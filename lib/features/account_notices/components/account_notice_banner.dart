import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../../core/breakpoints.dart';
import '../../../core/components/buttons.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/colors.dart';
import '../account_notice_copy.dart';
import '../models/account_notice.dart';
import '../providers/account_notice_provider.dart';
import '../../account_update/account_update_launcher.dart';

/// Sits at the top of the dashboard. Shows the first-detection dialog for new
/// notices, then stays as a banner while any notice remains: a call to
/// action for addresses to move, a quieter note for retired ones.
class AccountNoticeBanner extends ConsumerWidget {
  const AccountNoticeBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(accountNoticeProvider);
    if (state.pendingPrompt.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _promptIfPending(context, ref));
    }
    final active = state.active;
    final migrated = state.migrated;
    if (active.isEmpty && migrated.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (active.isNotEmpty) _ActiveBanner(notices: active),
        if (migrated.isNotEmpty) _RetiredNote(notices: migrated),
      ],
    );
  }
}

/// Shows the dialog once for whatever is queued; a second scheduled call
/// finds the queue empty and does nothing.
void _promptIfPending(BuildContext context, WidgetRef ref) {
  if (!context.mounted) return;
  final pending = List<String>.of(ref.read(accountNoticeProvider).pendingPrompt);
  if (pending.isEmpty) return;
  ref.read(accountNoticeProvider.notifier).promptShown(pending);
  showAccountNoticeDialog(context, ref, pending);
}

Future<void> showAccountNoticeDialog(
  BuildContext context,
  WidgetRef ref,
  List<String> addresses,
) async {
  final labels = ref.read(accountNoticeProvider).labels;
  final start = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AccountNoticeDialog(addresses: addresses, labels: labels),
  );

  // "Remind me later" only closes the dialog: it comes back next session
  // until the address is retired.
  if (start == true && context.mounted) {
    openAccountUpdate(context, ref, addresses);
  }
}

class AccountNoticeDialog extends StatelessWidget {
  final List<String> addresses;
  final Map<String, String> labels;

  const AccountNoticeDialog({super.key, required this.addresses, this.labels = const {}});

  @override
  Widget build(BuildContext context) {
    final gold = AppColors.getGold();
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.shield_outlined, color: gold),
          const SizedBox(width: 8),
          const Expanded(child: Text(AccountNoticeCopy.dialogTitle)),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(AccountNoticeCopy.dialogBody(addresses.length)),
            const SizedBox(height: 12),
            for (final address in addresses) _AddressLine(address: address, label: labels[address]),
            const SizedBox(height: 4),
            const _LearnMoreLink(),
          ],
        ),
      ),
      actions: [
        AppButton(
          label: AccountNoticeCopy.remindLater,
          type: AppButtonType.Text,
          variant: AppColorVariant.Light,
          onPressed: () => Navigator.of(context).pop(false),
        ),
        AppButton(
          label: AccountNoticeCopy.start,
          variant: AppColorVariant.Warning,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

class _AddressLine extends StatelessWidget {
  final String address;
  final String? label;

  const _AddressLine({required this.address, this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (label != null)
            Text(
              label!,
              style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.7)),
            ),
          SelectableText(
            address,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _ActiveBanner extends ConsumerWidget {
  final List<AccountNotice> notices;

  const _ActiveBanner({required this.notices});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final gold = AppColors.getGold();
    final addresses = notices.map((n) => n.address).toList();
    final isMobile = BreakPoints.useMobileLayout(context);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 16, vertical: isMobile ? 6 : 10),
      decoration: BoxDecoration(
        color: gold.withOpacity(0.12),
        border: Border(bottom: BorderSide(color: gold.withOpacity(0.6))),
      ),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Icon(Icons.shield_outlined, size: 18, color: gold),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  AccountNoticeCopy.bannerTitle,
                  style: TextStyle(fontWeight: FontWeight.w600, color: gold),
                ),
                // Phones keep the banner to one line: the dashboard below has
                // little height to spare.
                if (!isMobile)
                  Text(
                    AccountNoticeCopy.bannerBody(notices.length),
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.white.withOpacity(0.85),
                    ),
                  ),
              ],
            ),
          ),
          if (!isMobile) const _LearnMoreLink(),
          const SizedBox(width: 12),
          AppButton(
            label: AccountNoticeCopy.start,
            variant: AppColorVariant.Warning,
            size: AppSizeVariant.Sm,
            onPressed: () => openAccountUpdate(context, ref, addresses),
          ),
        ],
      ),
    );
  }
}

class _RetiredNote extends StatelessWidget {
  final List<AccountNotice> notices;

  const _RetiredNote({required this.notices});

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withOpacity(0.7);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.05),
        border: Border(bottom: BorderSide(color: Colors.white.withOpacity(0.15))),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1, right: 10),
            child: Icon(Icons.info_outline, size: 16, color: muted),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${AccountNoticeCopy.retiredTitle}: ${AccountNoticeCopy.retiredBody(notices.length)}',
                  style: TextStyle(fontSize: 13, color: muted),
                ),
                for (final notice in notices)
                  SelectableText(
                    notice.address,
                    style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: muted),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LearnMoreLink extends StatelessWidget {
  const _LearnMoreLink();

  @override
  Widget build(BuildContext context) {
    return TextButton(
      style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
      onPressed: () => launchUrlString(AccountNoticeCopy.accountNoticeLearnMoreUrl),
      child: Text(
        AccountNoticeCopy.learnMore,
        style: TextStyle(color: AppColors.getBlue(), decoration: TextDecoration.underline),
      ),
    );
  }
}
