/// Every user-facing string for account notices, in one place.
///
/// Approved English copy. Once translated, move these into the l10n ARB
/// files like the rest of the app.
class AccountNoticeCopy {
  AccountNoticeCopy._();

  static const dialogTitle = 'Account update recommended';

  static String dialogBody(int count) => count == 1
      ? "For your security, we recommend moving this address to a new one. We'll walk you through it in a few minutes."
      : "For your security, we recommend moving these addresses to new ones. We'll walk you through it in a few minutes.";

  static const learnMore = 'Learn more';

  /// The explainer page for account updates. Not published yet: it goes
  /// live together with the announcement, so the link is expected to 404
  /// until then.
  static const accountNoticeLearnMoreUrl = 'https://verifiedx.io/account-update';

  static const start = 'Start';

  static const remindLater = 'Remind me later';

  static const bannerTitle = 'Account update recommended';

  static String bannerBody(int count) => count == 1
      ? 'One of your addresses should be moved to a new one.'
      : '$count of your addresses should be moved to new ones.';

  static const retiredTitle = 'Retired address';

  static String retiredBody(int count) => count == 1
      ? 'This address is retired. Do not receive funds here.'
      : 'These addresses are retired. Do not receive funds here.';

  static const placeholderTitle = 'Account update';

  static const placeholderBody =
      'The guided account update is coming soon.';

  static const placeholderAddressesLabel = 'Addresses to update';

  static const close = 'Close';
}
