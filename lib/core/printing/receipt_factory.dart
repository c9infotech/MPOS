import '../../models/customer.dart';
import '../../models/delivery_note.dart';
import '../../models/invoice_receipt.dart';
import '../../models/product.dart';
import 'receipt_data.dart';

abstract final class ReceiptFactory {
  static ReceiptData fromCart({
    required Customer customer,
    required List<CartLine> lines,
    required String currency,
    required double subtotal,
    required double tax,
    required double total,
    String docNo = '',
  }) {
    final wbNo = customer.wbnNo.isNotEmpty ? customer.wbnNo : customer.contact;
    return ReceiptData(
      title: 'Sales Invoice',
      currency: currency,
      docNo: docNo,
      customerName: customer.clientName.isNotEmpty
          ? customer.clientName
          : (customer.customerName.isNotEmpty
              ? customer.customerName
              : customer.cardName),
      clientName: customer.clientName,
      agent: customer.agent,
      wbNo: wbNo,
      waiter: customer.waiter,
      room: customer.room,
      tin: customer.tin,
      bookingReference: wbNo,
      camp: ReceiptData.campFromCardName(customer.cardName),
      subtotal: subtotal,
      tax: tax,
      total: total,
      lines: lines
          .map(
            (l) {
              final cartUom = l.cartUom.trim();
              final fallback = l.product.salUnitMsr.trim().isNotEmpty
                  ? l.product.salUnitMsr.trim()
                  : (l.product.uomName.trim().isNotEmpty
                      ? l.product.uomName.trim()
                      : l.product.itemUom.trim());
              return ReceiptLine(
                code: l.product.itemCode,
                name: l.product.itemName,
                qty: l.qty.toDouble(),
                price: l.cartPrice,
                uom: cartUom.isNotEmpty ? cartUom : fallback,
              );
            },
          )
          .toList(),
    );
  }

  static ReceiptData fromDeliveryNotes({
    required List<DeliveryNote> notes,
    required String paymentMode,
    required double paidAmount,
  }) {
    final first = notes.first;
    final lines = <ReceiptLine>[];
    for (final note in notes) {
      for (final item in note.items) {
        lines.add(
          ReceiptLine(
            code: item.itemCode,
            name: item.description,
            qty: item.quantity,
            price: item.price,
            uom: item.uom,
          ),
        );
      }
    }
    final subtotal = notes.fold<double>(0, (s, n) => s + n.lineTotal);
    final tax = notes.fold<double>(0, (s, n) => s + n.taxTotal);
    final total = notes.fold<double>(0, (s, n) => s + n.grandTotal);
    final orderNumbers = notes
        .map((n) => n.docNum.trim())
        .where((d) => d.isNotEmpty)
        .toList(growable: false);

    // Prefer first non-empty values across bulk-selected notes.
    String firstNonEmpty(String Function(DeliveryNote n) pick) {
      for (final n in notes) {
        final v = pick(n).trim();
        if (v.isNotEmpty) return v;
      }
      return '';
    }

    return ReceiptData(
      title: _salesTitle(notes),
      currency: first.docCurrency,
      docNo: '',
      orderNumbers: orderNumbers,
      customerName: first.bookingName.isNotEmpty
          ? first.bookingName
          : first.cardName,
      clientName: firstNonEmpty((n) => n.bookingName),
      agent: firstNonEmpty((n) => n.agent),
      wbNo: firstNonEmpty((n) => n.wbNo),
      waiter: firstNonEmpty((n) => n.waiter),
      room: first.rooming,
      tin: first.tinNo,
      bookingReference: first.trackingNumber,
      camp: ReceiptData.campFromCardName(first.cardName),
      subtotal: subtotal,
      tax: tax,
      total: total,
      paymentMode: paymentMode,
      paidAmount: paidAmount,
      lines: lines,
    );
  }

  /// One bill for every invoice and delivery on a WBno.
  /// Company header, guest details, totals, and customer-sign footer print once.
  static ReceiptData fromInvoiceReceipts(List<InvoiceReceipt> invoices) {
    if (invoices.isEmpty) {
      throw ArgumentError('No receipts to print');
    }

    String firstNonEmpty(String Function(InvoiceReceipt n) pick) {
      for (final n in invoices) {
        final v = pick(n).trim();
        if (v.isNotEmpty) return v;
      }
      return '';
    }

    final currencyRaw = firstNonEmpty((n) => n.docCurrency);
    final currency = currencyRaw.isEmpty ? 'USD' : currencyRaw;

    final lines = <ReceiptLine>[];
    for (final invoice in invoices) {
      final docNo = invoice.displayDocNo.trim();
      final docLabel = docNo.isEmpty
          ? invoice.displayDocType
          : '${invoice.displayDocType} $docNo';
      final guest = invoice.bookingName.trim().isNotEmpty
          ? invoice.bookingName.trim()
          : invoice.cardName.trim();
      final heading = guest.isEmpty ? docLabel : '$docLabel · $guest';
      if (invoices.length > 1) {
        lines.add(
          ReceiptLine(
            code: '',
            name: heading,
            qty: 0,
            price: 0,
            isHeading: true,
          ),
        );
      }
      for (final item in invoice.items) {
        lines.add(
          ReceiptLine(
            code: item.itemCode,
            name: item.description,
            qty: item.quantity,
            price: item.price,
            uom: item.uom,
          ),
        );
      }
    }

    bool matchesCurrency(InvoiceReceipt invoice) {
      final value = invoice.docCurrency.trim();
      return value.isEmpty || value == currency;
    }

    final matching = invoices.where(matchesCurrency).toList(growable: false);
    final subtotal = matching.fold<double>(0, (s, n) => s + n.subtotal);
    final tax = matching.fold<double>(0, (s, n) => s + n.vatSum);
    final total = matching.fold<double>(0, (s, n) => s + n.docTotal);

    final otherCurrencies = <String, double>{};
    for (final invoice in invoices) {
      if (matchesCurrency(invoice)) continue;
      final code = invoice.docCurrency.trim();
      otherCurrencies[code] = (otherCurrencies[code] ?? 0) + invoice.docTotal;
    }
    for (final entry in otherCurrencies.entries) {
      lines.add(
        ReceiptLine(
          code: '',
          name: '${entry.key} total ${entry.value.toStringAsFixed(2)}',
          qty: 0,
          price: 0,
          isHeading: true,
        ),
      );
    }

    final orderNumbers = invoices
        .map((n) => n.displayDocNo.trim())
        .where((d) => d.isNotEmpty)
        .toList(growable: false);

    final qrImages = <String>[];
    for (final invoice in invoices) {
      final qr = invoice.qrValue.trim();
      if (qr.isNotEmpty && !qrImages.contains(qr)) qrImages.add(qr);
    }

    final deliveries = invoices.where((n) => n.isDelivery).length;
    final title = deliveries == invoices.length ? 'Bar Order' : 'Sales Invoice';
    final single = invoices.length == 1;

    return ReceiptData(
      title: title,
      currency: currency,
      docNo: single ? invoices.first.displayDocNo : '',
      orderNumbers: single ? const [] : orderNumbers,
      customerName: firstNonEmpty(
        (n) => n.bookingName.isNotEmpty ? n.bookingName : n.cardName,
      ),
      clientName: firstNonEmpty((n) => n.bookingName),
      agent: firstNonEmpty((n) => n.agent),
      wbNo: firstNonEmpty((n) => n.displayWbNo),
      waiter: firstNonEmpty((n) => n.waiter),
      room: firstNonEmpty((n) => n.rooming),
      tin: firstNonEmpty((n) => n.tinNo),
      bookingReference: firstNonEmpty((n) => n.displayWbNo),
      camp: ReceiptData.campFromCardName(firstNonEmpty((n) => n.cardName)),
      subtotal: subtotal,
      tax: tax,
      total: total,
      qrImageBase64: qrImages.isEmpty ? '' : qrImages.first,
      qrImages: qrImages.length <= 1 ? const [] : qrImages.sublist(1),
      lines: lines,
    );
  }

  static ReceiptData fromInvoiceReceipt(InvoiceReceipt invoice) {
    final currency =
        invoice.docCurrency.trim().isEmpty ? 'USD' : invoice.docCurrency.trim();
    final lines = invoice.items
        .map(
          (item) => ReceiptLine(
            code: item.itemCode,
            name: item.description,
            qty: item.quantity,
            price: item.price,
            uom: item.uom,
          ),
        )
        .toList(growable: false);
    return ReceiptData(
      title: invoice.isDelivery ? 'Bar Order' : 'Sales Invoice',
      currency: currency,
      docNo: invoice.displayDocNo,
      customerName: invoice.bookingName.isNotEmpty
          ? invoice.bookingName
          : invoice.cardName,
      clientName: invoice.bookingName,
      agent: invoice.agent,
      wbNo: invoice.displayWbNo,
      waiter: invoice.waiter,
      room: invoice.rooming,
      tin: invoice.tinNo,
      bookingReference: invoice.displayWbNo,
      camp: ReceiptData.campFromCardName(invoice.cardName),
      subtotal: invoice.subtotal,
      tax: invoice.vatSum,
      total: invoice.docTotal,
      qrImageBase64: invoice.qrValue,
      lines: lines,
    );
  }

  /// Printed heading. Open sales rows are deliveries and print as Bar Order.
  static String _salesTitle(List<DeliveryNote> notes) {
    if (notes.isEmpty) return 'Sales Invoice';
    final deliveries = notes.where((n) => n.isDelivery).length;
    if (deliveries == notes.length) return 'Bar Order';
    if (deliveries == 0) return 'Sales Invoice';
    return notes.first.isDelivery ? 'Bar Order' : 'Sales Invoice';
  }
}
