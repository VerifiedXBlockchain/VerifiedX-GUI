import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/base_screen.dart';
import '../../../core/components/buttons.dart';
import '../account_notice_copy.dart';

/// Where "Start" leads until the guided account update is built.
class AccountUpdatePlaceholderScreen extends BaseScreen {
  final List<String> addresses;

  const AccountUpdatePlaceholderScreen({super.key, required this.addresses});

  static Future<void> open(BuildContext context, List<String> addresses) {
    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (_) => AccountUpdatePlaceholderScreen(addresses: addresses),
      ),
    );
  }

  @override
  AppBar? appBar(BuildContext context, WidgetRef ref) {
    return AppBar(
      title: const Text(AccountNoticeCopy.placeholderTitle),
      backgroundColor: Colors.black,
    );
  }

  @override
  Widget body(BuildContext context, WidgetRef ref) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              AccountNoticeCopy.placeholderBody,
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 24),
            Text(
              AccountNoticeCopy.placeholderAddressesLabel,
              style: TextStyle(
                fontSize: 13,
                color: Colors.white.withOpacity(0.7),
              ),
            ),
            const SizedBox(height: 6),
            for (final address in addresses)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: SelectableText(
                  address,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                ),
              ),
            const SizedBox(height: 24),
            AppButton(
              label: AccountNoticeCopy.close,
              type: AppButtonType.Outlined,
              onPressed: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }
}
