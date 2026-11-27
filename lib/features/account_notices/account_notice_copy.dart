/// Every user-facing string for account notices, in one place.
///
/// PLACEHOLDER COPY: final wording is still to be written and translated.
/// Once it is, move these into the l10n ARB files like the rest of the app.
class AccountNoticeCopy {
  AccountNoticeCopy._();

  static const dialogTitle = 'Account update recommended';

  static String dialogBody(int count) => count == 1
      ? "We've detected that this address may need to be moved to a new one to keep your funds safe."
      : "We've detected that these addresses may need to be moved to new ones to keep your funds safe.";

  static const dialogFollowUp =
      'The update takes a few minutes and walks you through each step.';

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
