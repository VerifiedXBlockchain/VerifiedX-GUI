import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rbx_wallet/core/theme/app_theme.dart';
import 'package:rbx_wallet/features/account_notices/account_notice_copy.dart';
import 'package:rbx_wallet/features/account_notices/components/account_notice_banner.dart';
import 'package:rbx_wallet/features/account_notices/models/account_notice.dart';
import 'package:rbx_wallet/features/account_notices/providers/account_notice_provider.dart';

void main() {
  late AccountNoticeNotifier notifier;

  AccountNoticeNotifier build(Map<String, AccountNotice?> results) => AccountNoticeNotifier(
        fetcher: (_) async => results,
        isWeb: true,
      );

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [accountNoticeProvider.overrideWith((ref) => notifier)],
      child: MaterialApp(
        theme: AppTheme.dark().themeData,
        home: Scaffold(
          body: Column(children: const [AccountNoticeBanner(), Expanded(child: SizedBox())]),
        ),
      ),
    ));
  }

  testWidgets('first detection opens the dialog once; remind me later closes it and keeps the banner', (tester) async {
    notifier = build({
      'xA': const AccountNotice(address: 'xA', level: AccountNoticeLevel.high, status: AccountNoticeStatus.active),
    });
    await pump(tester);
    await notifier.updateAddresses(['xA']);
    await tester.pumpAndSettle();

    expect(find.byType(AccountNoticeDialog), findsOneWidget);
    expect(find.text(AccountNoticeCopy.dialogBody(1)), findsOneWidget);

    await tester.tap(find.text(AccountNoticeCopy.remindLater));
    await tester.pumpAndSettle();

    expect(find.byType(AccountNoticeDialog), findsNothing);
    expect(find.text(AccountNoticeCopy.bannerTitle), findsOneWidget);

    await notifier.updateAddresses(['xA']);
    await tester.pumpAndSettle();
    expect(find.byType(AccountNoticeDialog), findsNothing);
  });

  testWidgets('the dialog lists the address and offers Learn more', (tester) async {
    notifier = build({
      'xA': const AccountNotice(address: 'xA', level: AccountNoticeLevel.medium, status: AccountNoticeStatus.active),
    });
    await pump(tester);
    await notifier.updateAddresses(['xA']);
    await tester.pumpAndSettle();

    expect(find.text(AccountNoticeCopy.dialogBody(1)), findsOneWidget);
    expect(find.text('xA'), findsOneWidget);
    expect(find.descendant(of: find.byType(AccountNoticeDialog), matching: find.text(AccountNoticeCopy.learnMore)), findsOneWidget);
    expect(find.text(AccountNoticeCopy.start), findsWidgets);
  });

  testWidgets('a retired address shows the quiet note and no dialog', (tester) async {
    notifier = build({
      'xOld': const AccountNotice(address: 'xOld', level: AccountNoticeLevel.high, status: AccountNoticeStatus.migrated),
    });
    await pump(tester);
    await notifier.updateAddresses(['xOld']);
    await tester.pumpAndSettle();

    expect(find.byType(AccountNoticeDialog), findsNothing);
    expect(find.text(AccountNoticeCopy.bannerTitle), findsNothing);
    expect(find.textContaining(AccountNoticeCopy.retiredBody(1)), findsOneWidget);
  });

  testWidgets('no notices, no banner', (tester) async {
    notifier = build({'xA': null});
    await pump(tester);
    await notifier.updateAddresses(['xA']);
    await tester.pumpAndSettle();

    expect(find.byType(AccountNoticeDialog), findsNothing);
    expect(find.text(AccountNoticeCopy.bannerTitle), findsNothing);
  });
}
