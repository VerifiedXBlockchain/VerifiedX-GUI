import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher_string.dart';

import '../../../../../app.dart';
import '../../../core/app_constants.dart';
import '../../../core/base_component.dart';
import '../../../core/components/buttons.dart';
import '../../../core/dialogs.dart';
import '../../btc/screens/vbtc_multi_withdrawal_screen.dart';
import '../providers/btc_web_vbtc_token_list_provider.dart';
import '../../../core/env.dart';
import '../../../core/providers/currency_segmented_button_provider.dart';
import '../../../core/providers/web_session_provider.dart';
import '../../../core/services/explorer_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils.dart';
import '../../../core/utils/user_error_message.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../utils/toast.dart';
import '../../../utils/validation.dart';
import '../../btc/utils.dart';
import '../../smart_contracts/components/sc_creator/common/modal_container.dart';
import '../../token/providers/web_token_actions_manager.dart';
import '../models/btc_web_vbtc_token.dart';
import '../providers/btc_web_transaction_list_provider.dart';
import '../services/btc_web_service.dart';
import '../utils/vbtc_amount.dart';
import '../utils/withdrawal_liveness.dart';
import '../../global_loader/global_loading_provider.dart';
import '../../web/utils/pending_debits.dart';
import 'web_v2_withdrawal_dialog.dart';
import '../../../utils/formatting.dart';

class WebTokenizedBtcActionButtons extends BaseComponent {
  final BtcWebVbtcToken token;
  final bool isOwner;
  const WebTokenizedBtcActionButtons({
    super.key,
    required this.token,
    required this.isOwner,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final myAddress =
        ref.watch(webSessionProvider.select((value) => value.keypair?.address));
    final myBalance =
        myAddress != null ? token.balanceForAddress(myAddress) : 0.0;

    final btcKeypair =
        ref.watch(webSessionProvider.select((value) => value.btcKeypair));

    final l10n = AppLocalizations.of(context);

    return Wrap(
      alignment: WrapAlignment.center,
      runAlignment: WrapAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        // A deposit credits the vault owner, so only the owner is offered the
        // address.
        if (isOwner)
          AppButton(
            label: l10n.btcCopyDepositAddress,
            icon: Icons.copy,
            variant: AppColorVariant.Primary,
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: token.depositAddress));
              Toast.message(l10n.btcAddressCopiedShort);
            },
          ),
        if (isOwner)
          AppButton(
            label: l10n.btcFundLabel,
            icon: Icons.outbox,
            onPressed: () {
              showModalBottomSheet(
                  context: rootNavigatorKey.currentContext!,
                  backgroundColor: Colors.black87,
                  // The sheet gets its own context name so the fee prompt below can use
                  // the widget's context, which outlives the sheet. Passing the
                  // sheet's context after popping it handed the prompt a dead
                  // context and the deposit flow ended without a fee dialog.
                  builder: (sheetContext) {
                    return ModalContainer(
                      color: Colors.black,
                      withDecor: false,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.max,
                          children: [Text(l10n.bw2FundVbtcToken)],
                        ),
                        if (btcKeypair != null)
                          Consumer(builder: (_, ref, __) {
                            final balance = ref.watch(webSessionProvider.select(
                                (value) => value.btcBalanceInfo?.btcBalance));

                            return Semantics(
                              button: true,
                              child: ListTile(
                                title: Text(btcKeypair.address),
                                subtitle: Text(
                                    "${balance?.toStringAsFixed(8) ?? 0} BTC"),
                                trailing: Icon(Icons.chevron_right),
                                onTap: () async {
                                  if (balance == null || balance <= 0) {
                                    Toast.error(
                                        l10n.bw2BtcAccountNoBalance);
                                    return;
                                  }

                                  Navigator.of(sheetContext).pop();
                                  final amount = await PromptModal.show(
                                    title: l10n.btcAmountWithBalanceTitle(balance.toString()),
                                    validator: (val) =>
                                        formValidatorNumber(val, l10n.labelAmount),
                                    labelText: l10n.bw2DepositAmount,
                                    inputFormatters: [
                                      FilteringTextInputFormatter.allow(
                                          RegExp("[0-9.]"))
                                    ],
                                    showUsdValue: true,
                                    currencyType: CurrencyType.btc,
                                  );
                                  if (amount == null) {
                                    return;
                                  }
                                  final parsedAmount = double.tryParse(amount);
                                  if (parsedAmount == null) {
                                    return;
                                  }

                                  if (parsedAmount <= 0) {
                                    Toast.error(
                                        l10n.tkbAmountGreaterThanZero);
                                    return;
                                  }

                                  if (balance <= parsedAmount) {
                                    Toast.error(
                                        l10n.bw2NotEnoughBtcCoverFee);
                                    return;
                                  }

                                  final feeRate = await promptForFeeRate(context);

                                  if (feeRate == null) {
                                    return;
                                  }

                                  final confirmed = await ConfirmDialog.show(
                                    title: l10n.btcPleaseConfirmTitle,
                                    body:
                                        l10n.bw2ConfirmSendBtcBody(amount, token.depositAddress, btcKeypair.address, feeRate.toString()),
                                    confirmText: l10n.actionSend,
                                    cancelText: l10n.actionCancel,
                                  );

                                  if (confirmed != true) {
                                    return;
                                  }

                                  final txHash = await BtcWebService()
                                      .sendTransaction(
                                          btcKeypair.wif,
                                          token.depositAddress,
                                          parsedAmount,
                                          feeRate);

                                  if (txHash == null) {
                                    Toast.error();
                                    return;
                                  }

                                  Toast.message(
                                      l10n.tkbBtcSentTo(amount, token.depositAddress));

                                  ref.invalidate(btcWebTransactionListProvider(
                                      btcKeypair.address));

                                  Future.delayed(Duration(seconds: 2), () {
                                    ref
                                        .read(webSessionProvider.notifier)
                                        .refreshBtcBalanceInfo();
                                  });

                                  InfoDialog.show(
                                      title: l10n.btcTransactionBroadcastedTitle,
                                      buttonColorOverride: Color(0xfff7931a),
                                      content: ConstrainedBox(
                                        constraints:
                                            BoxConstraints(maxWidth: 600),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            TextFormField(
                                              initialValue: txHash,
                                              readOnly: true,
                                              decoration: InputDecoration(
                                                label: Text(
                                                  l10n.tkbTransactionHash,
                                                  style: TextStyle(
                                                    color: Color(0xfff7931a),
                                                  ),
                                                ),
                                                suffix: IconButton(
                                                  icon: Icon(Icons.copy),
                                                  tooltip: l10n.actionCopyTransactionHash,
                                                  onPressed: () async {
                                                    await Clipboard.setData(
                                                        ClipboardData(
                                                            text: txHash));
                                                    Toast.message(
                                                        l10n.tkbTransactionHashCopied);
                                                  },
                                                ),
                                              ),
                                            ),
                                            SizedBox(
                                              height: 12,
                                            ),
                                            AppButton(
                                              label: l10n.btcOpenInExplorer,
                                              variant: AppColorVariant.Btc,
                                              type: AppButtonType.Text,
                                              onPressed: () {
                                                launchUrlString(Env.btcExplorerTxUrl(txHash));
                                              },
                                            )
                                          ],
                                        ),
                                      ));
                                },
                              ),
                            );
                          }),
                        Semantics(
                          button: true,
                          child: ListTile(
                            title: Text(l10n.btcManualSendTitle),
                            subtitle: Text(
                                l10n.tkbManualSendSubtitle),
                            trailing: Icon(Icons.chevron_right),
                            onTap: () async {
                              await Clipboard.setData(
                                  ClipboardData(text: token.depositAddress));
                              Toast.message(
                                  l10n.bw2DepositAddressCopied);
                              Navigator.of(sheetContext).pop();
                            },
                          ),
                        ),
                      ],
                    );
                  });
            },
            variant: AppColorVariant.Primary,
          ),
        AppButton(
          key: const Key('vbtc:withdraw'),
          label: l10n.btcWithdrawLabel,
          icon: Icons.download,
          variant: AppColorVariant.Primary,
          onPressed: () async {
            final manager = ref.read(webTokenActionsManager);
            if (!manager.verifyBalance()) {
              return;
            }

            // Only this wallet's own outstanding withdrawals. Resuming
            // another holder's makes the FROST leader address and the
            // signature disagree, which validators reject — and the ceremony
            // then hangs rather than failing.
            ref.read(globalLoadingProvider.notifier).start();
            final pending = await fetchLiveResumableWithdrawals(token, myAddress);
            ref.read(globalLoadingProvider.notifier).complete();
            if (pending.isNotEmpty) {
              final requestHash = pending.first['request_transaction_hash'] as String?;
              if (requestHash != null) {
                WebV2WithdrawalDialog.show(
                  scIdentifier: token.scIdentifier,
                  requestorAddress: myAddress!,
                  btcAddress: pending.first['btc_address'] ?? '',
                  amount: (pending.first['amount'] is num) ? (pending.first['amount'] as num).toDouble() : (double.tryParse(pending.first['amount'].toString()) ?? 0),
                  feeRate: 0,
                  ownerAddress: token.ownerAddress,
                  existingRequestHash: requestHash,
                );
                return;
              }
            }

            // New withdrawal request
            final amountStr = await PromptModal.show(
              title: l10n.labelAmount,
              validator: (val) {
                final numberError = formValidatorNumber(val, l10n.labelAmount);
                if (numberError != null) {
                  return numberError;
                }
                return vbtcAmountWithinSatoshiPrecision(val!) ? null : l10n.btcBulkMaxDecimals;
              },
              body: l10n.bw2HowMuchBtcWithdraw,
              labelText: l10n.bw2WithdrawalAmount,
            );
            if (amountStr == null) return;
            final withdrawAmount = double.tryParse(amountStr);
            if (withdrawAmount == null || withdrawAmount <= 0) {
              Toast.error(l10n.btcInvalidAmount);
              return;
            }
            if (!vbtcAmountWithinSatoshiPrecision(amountStr)) {
              Toast.error(l10n.btcBulkMaxDecimals);
              return;
            }

            final available = myAddress == null
                ? 0.0
                : manager.spendableContractBalance(myAddress, token.scIdentifier, token.balanceForAddress(myAddress));
            if (withdrawAmount > available) {
              // Several watched vaults together may cover it: offer the
              // multi-vault withdrawal instead of refusing.
              final heldOnWatched = myAddress == null || !token.isWatched
                  ? 0.0
                  : {
                      for (final t in ref.read(btcWebVbtcTokenListProvider).where((t) => t.isWatched))
                        t.scIdentifier: manager.spendableContractBalance(myAddress, t.scIdentifier, t.availableBalanceForAddress(myAddress)),
                    }.values.fold<double>(0, (sum, b) => sum + b);
              if (withdrawAmount <= heldOnWatched) {
                final openMulti = await ConfirmDialog.show(
                  title: l10n.btcMultiWdOfferTitle,
                  body: l10n.btcMultiWdOfferBody(available.toString(), withdrawAmount.toString()),
                  confirmText: l10n.btcMultiWdOfferConfirm,
                  cancelText: l10n.actionCancel,
                );
                if (openMulti == true) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => VbtcMultiWithdrawalScreen(initialAmount: withdrawAmount),
                    ),
                  );
                }
                return;
              }
              Toast.error(l10n.bw2InsufficientBalanceAvailable(available.toString()));
              return;
            }

            final address = await PromptModal.show(
              title: l10n.bw2BtcAddressTitle,
              validator: formValidatorBtcAddress,
              labelText: l10n.bw2ReceivingBtcAddress,
            );
            if (address == null) return;

            final feeRate = await promptForFeeRate(context);
            if (feeRate == null) return;
            if (vbtcWithdrawalLeavesDust(withdrawAmount, feeRate)) {
              Toast.error(l10n.btcWithdrawalBelowDust(
                feeRate,
                kVbtcWithdrawalMinVsize * feeRate,
                formatBtcAmount(vbtcWithdrawalMinimumSats(feeRate) * BTC_SATOSHI_MULTIPLIER),
              ));
              return;
            }

            WebV2WithdrawalDialog.show(
              scIdentifier: token.scIdentifier,
              requestorAddress: myAddress!,
              btcAddress: address,
              amount: withdrawAmount,
              feeRate: feeRate,
              ownerAddress: token.ownerAddress,
            );
          },
        ),
        if (WEB_VBTC_OWNERSHIP_TRANSFER_ENABLED && isOwner)
          AppButton(
            label: l10n.btcTransferOwnership,
            icon: Icons.person,
            variant: AppColorVariant.Primary,
            onPressed: () async {
              final manager = ref.read(webTokenActionsManager);
              if (token.globalBalance <= 0) {
                Toast.error(l10n.btcVbtcNoBalanceTransfer);
                return;
              }
              if (!manager.verifyBalance()) {
                return;
              }

              var toAddress = await PromptModal.show(
                title: l10n.btcTransferOwnership,
                validator: (val) => formValidatorNotEmpty(val, l10n.labelAddress),
                labelText: l10n.bw2RecipientVfxAddress,
              );
              if (toAddress == null || toAddress.isEmpty) return;

              // Resolved here, as the Send form does: the transaction the page
              // checks and signs names the address, not the .vfx name.
              if (looksLikeVfxName(toAddress)) {
                final name = toAddress;
                try {
                  toAddress = await ExplorerService().resolveAdnr(name);
                } catch (e) {
                  Toast.error(userErrorMessage(e));
                  return;
                }
                if (toAddress == null) {
                  Toast.error(l10n.svcNameNotResolved(name));
                  return;
                }
              }

              final confirmed = await ConfirmDialog.show(
                title: l10n.btcTransferOwnership,
                body: l10n.bw2TransferOwnershipConfirmBody(toAddress),
                confirmText: l10n.btcTransferLabel,
                cancelText: l10n.actionCancel,
              );
              if (confirmed != true) return;

              await manager.transferVbtcOwnership(
                scIdentifier: token.scIdentifier,
                toAddress: toAddress,
              );
            },
          ),
        AppButton(
          key: const Key('vbtc:transfer'),
          label: l10n.btcTransferLabel,
          variant: AppColorVariant.Primary,
          icon: Icons.send,
          onPressed: () async {
            final manager = ref.read(webTokenActionsManager);
            if (!manager.verifyBalance()) {
              return;
            }
            if (myAddress != null) {
              final result = await showModalBottomSheet(
                context: rootNavigatorKey.currentContext!,
                builder: (context) {
                  return _TransferSharesModal(
                    forWithdrawl: false,
                    token: token,
                    thisAddress: myAddress,
                  );
                },
              );

              if (result is _TransferShareModalResponse) {
                await manager.transferVbtcV2(
                  token: token,
                  toAddress: result.toAddress,
                  fromAddress: myAddress,
                  amount: result.amount,
                );
              }
            }
          },
        ),
        if (isOwner)
          AppButton(
            label: l10n.btcProveOwnership,
            icon: Icons.security,
            onPressed: () {
              proveSmartContractOwnership(
                  context, ref, token.ownerAddress, token.scIdentifier);
            },
          ),
        AppButton(
          label: l10n.btcBorrowLend,
          icon: Icons.people,
          onPressed: () {
            Toast.message(l10n.btcActionNotAvailable);
          },
        ),
      ],
    );
  }
}

class _TransferShareModalResponse {
  final String toAddress;
  final double amount;
  final int feeRate;

  _TransferShareModalResponse({
    required this.toAddress,
    required this.amount,
    this.feeRate = 0,
  });
}

class _TransferSharesModal extends BaseComponent {
  final BtcWebVbtcToken token;
  final bool forWithdrawl;
  final String thisAddress;
  _TransferSharesModal({
    required this.token,
    required this.forWithdrawl,
    required this.thisAddress,
  });

  final TextEditingController toAddressController = TextEditingController();
  // final TextEditingController fromAddressController = TextEditingController(text: forWithdrawl ? token.rbxAddress : '');
  final TextEditingController amountControlller = TextEditingController();

  @override
  Widget body(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final color = Theme.of(context).colorScheme.btcOrange;
    // int fee = 0;
    // BtcFeeRatePreset btcFeeRatePreset = BtcFeeRatePreset.economy;
    int fee = 0;

    return ModalContainer(
      withClose: true,
      withDecor: false,
      children: [
        Text(
          forWithdrawl ? l10n.tkbWithdrawBtc : l10n.tkbTransferVbtc,
          style: Theme.of(context)
              .textTheme
              .headlineSmall!
              .copyWith(color: Colors.white),
        ),
        SizedBox(
          height: 8,
        ),
        Form(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextFormField(
                key: const ValueKey('vbtc:address'),
                controller: toAddressController,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                validator: forWithdrawl
                    ? formValidatorBtcAddress
                    : formValidatorVbtcRecipient,
                decoration: InputDecoration(
                  label: Text(
                    forWithdrawl ? l10n.tkbToBtcAddress : l10n.tkbToVfxAddress,
                    style: TextStyle(color: color),
                  ),
                ),
              ),
              TextFormField(
                key: const ValueKey('vbtc:amount'),
                controller: amountControlller,
                decoration: InputDecoration(
                  label: Text(
                    l10n.tkbAmountOfVbtcTo(forWithdrawl ? l10n.btcWithdrawLabel : l10n.actionSend),
                    style: TextStyle(color: color),
                  ),
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp("[0-9.]"))
                ],
              ),
              // Padding(
              //   padding: const EdgeInsets.symmetric(vertical: 8.0),
              //   child: Text("Fee Rate: $BTC_WITHDRAWL_FEE_RATE SATS per byte (${satashiToBtcLabel(BTC_WITHDRAWL_FEE_RATE)} BTC per byte)"),
              // ),
              // A vBTC transfer is a VFX transaction with no BTC fee rate;
              // the multi-signature fee note only applies to a withdrawal.
              if (forWithdrawl)
                Text(
                  l10n.bw2MultiSigHigherFee,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              Divider(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  AppButton(
                    label: l10n.actionCancel,
                    type: AppButtonType.Text,
                    variant: AppColorVariant.Light,
                    onPressed: () {
                      Navigator.of(context).pop();
                    },
                  ),
                  AppButton(
                    key: const Key('vbtc:submit'),
                    label: forWithdrawl ? l10n.btcWithdrawLabel : l10n.btcTransferLabel,
                    variant: forWithdrawl
                        ? AppColorVariant.Secondary
                        : AppColorVariant.Btc,
                    onPressed: () {
                      final toAddress = toAddressController.text.trim();
                      // Checked here rather than through the enclosing Form,
                      // which has no key and is never validated.
                      final addressError = forWithdrawl
                          ? formValidatorBtcAddress(toAddress)
                          : formValidatorVbtcRecipient(toAddress);
                      if (addressError != null) {
                        Toast.error(addressError);
                        return;
                      }
                      final amount = double.tryParse(amountControlller.text);

                      if (amount == null || amount <= 0) {
                        Toast.error(l10n.btcInvalidAmount);
                        return;
                      }
                      if (!vbtcAmountWithinSatoshiPrecision(amountControlller.text)) {
                        Toast.error(l10n.btcBulkMaxDecimals);
                        return;
                      }
                      print("-----");

                      final balance = token.balanceForAddress(thisAddress);
                      if (amount > balance) {
                        Toast.error(l10n.btcNotEnoughBalanceShort);
                        return;
                      }
                      final available = ref
                          .read(webTokenActionsManager)
                          .spendableContractBalance(thisAddress, token.scIdentifier, balance);
                      if (amount > available) {
                        Toast.error(l10n.webPendingBalanceInsufficient(formatDebitAmount(available), "vBTC"));
                        return;
                      }
                      final result = _TransferShareModalResponse(
                          toAddress: toAddress, amount: amount, feeRate: fee);
                      Navigator.of(context).pop(result);
                    },
                  )
                ],
              )
            ],
          ),
        )
      ],
    );
  }
}
