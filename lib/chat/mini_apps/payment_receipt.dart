import 'dart:async';

import 'package:flutter/material.dart';

import '../../components/app_icons.dart';
import '../../components/error_toast.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/currency_text.dart';
import '../../tdlib/json_helpers.dart';
import '../../tdlib/message_gift.dart';
import '../../tdlib/td_client.dart';
import '../../theme/date_text.dart';
import '../links_search/telegram_link_details_view.dart';

/// Opens the receipt of a paid bill. [messageId] is that of the message which
/// confirmed the payment, not of the bill.
Future<void> showPaymentReceipt(
  BuildContext context, {
  required int chatId,
  required int messageId,
  required int accountSlot,
}) async {
  try {
    final receipt = await TdClient.shared.queryForSlot({
      '@type': 'getPaymentReceipt',
      'chat_id': chatId,
      'message_id': messageId,
    }, accountSlot);
    if (!context.mounted) return;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TelegramLinkDetailsView(
            title: AppStrings.t(AppStringKeys.paymentReceipt),
            icon: HeroAppIcons.clipboard,
            subtitle: receipt.obj('product_info')?.str('title') ?? '',
            details: paymentReceiptDetails(receipt),
          ),
        ),
      ),
    );
  } catch (error) {
    if (context.mounted) showErrorToast(context, error);
  }
}

@visibleForTesting
List<TelegramLinkDetail> paymentReceiptDetails(Map<String, dynamic> receipt) {
  final type = receipt.obj('type');
  final invoice = type?.obj('invoice');
  final currency = invoice?.str('currency') ?? '';
  final shipping = type?.obj('shipping_option');
  final order = type?.obj('order_info');
  final tip = type?.int64('tip_amount') ?? 0;
  String money(int amount) => formatMinorCurrency(currency, amount);
  int sum(Map<String, dynamic>? parts) =>
      (parts?.objects('price_parts') ?? const []).fold(
        0,
        (total, part) => total + (part.int64('amount') ?? 0),
      );
  final parts = invoice?.objects('price_parts') ?? const [];
  TelegramLinkDetail detail(String key, String value) =>
      TelegramLinkDetail(AppStrings.t(key), value);
  final date = receipt.integer('date') ?? 0;
  return [
    if (date > 0)
      detail(AppStringKeys.transferSheetDate, DateText.fullLabel(date)),
    if (type?.type == 'paymentReceiptTypeStars') ...[
      detail(
        AppStringKeys.storageDashboardTotal,
        MessageGift.starsText(type?.integer('star_count') ?? 0),
      ),
      if ((type?.str('transaction_id') ?? '').isNotEmpty)
        detail(
          AppStringKeys.transferSheetTransactionId,
          type!.str('transaction_id')!,
        ),
    ] else if (invoice != null) ...[
      if (parts.length > 1)
        for (final part in parts)
          TelegramLinkDetail(
            part.str('label') ?? '',
            money(part.int64('amount') ?? 0),
          ),
      if (shipping != null)
        TelegramLinkDetail(shipping.str('title') ?? '', money(sum(shipping))),
      if (tip > 0)
        detail(AppStringKeys.telegramInvoiceCheckoutTipSection, money(tip)),
      detail(
        AppStringKeys.storageDashboardTotal,
        money(sum(invoice) + sum(shipping) + tip),
      ),
      if ((type?.str('credentials_title') ?? '').isNotEmpty)
        detail(
          AppStringKeys.telegramInvoiceCheckoutPaymentMethodSection,
          type!.str('credentials_title')!,
        ),
      for (final (key, field) in const [
        (AppStringKeys.editProfileName, 'name'),
        (AppStringKeys.editProfilePhone, 'phone_number'),
        (AppStringKeys.telegramInvoiceCheckoutEmail, 'email_address'),
      ])
        if ((order?.str(field) ?? '').isNotEmpty)
          detail(key, order!.str(field)!),
    ],
  ];
}
