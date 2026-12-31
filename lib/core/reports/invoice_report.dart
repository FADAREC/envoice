import '../db/app_database.dart';

/// One bucket in a by-customer or by-item breakdown.
class ReportBucket {
  final String label;
  final double amount;
  final int count;

  const ReportBucket({
    required this.label,
    required this.amount,
    required this.count,
  });
}

/// Aggregated invoice report for a date range and paid/unpaid filter.
class InvoiceReport {
  final DateTime from;
  final DateTime to;
  /// null = all issued, true = fully paid, false = still owing.
  final bool? paidFilter;
  final double totalInvoiced;
  final double totalReceived;
  final double totalOutstanding;
  final int invoiceCount;
  final List<ReportBucket> byCustomer;
  final List<ReportBucket> byItem;
  final List<Invoice> invoices;

  const InvoiceReport({
    required this.from,
    required this.to,
    required this.paidFilter,
    required this.totalInvoiced,
    required this.totalReceived,
    required this.totalOutstanding,
    required this.invoiceCount,
    required this.byCustomer,
    required this.byItem,
    required this.invoices,
  });
}

bool _inRange(DateTime d, DateTime from, DateTime to) {
  final day = DateTime(d.year, d.month, d.day);
  final f = DateTime(from.year, from.month, from.day);
  final t = DateTime(to.year, to.month, to.day);
  return !day.isBefore(f) && !day.isAfter(t);
}

/// Pure aggregation — no DB. Skips draft and voided.
InvoiceReport buildInvoiceReport({
  required List<Invoice> allInvoices,
  required Map<String, Client> clientsById,
  required List<InvoiceItem> allItems,
  required DateTime from,
  required DateTime to,
  bool? paidFilter,
}) {
  final itemsByInv = <String, List<InvoiceItem>>{};
  for (final it in allItems) {
    itemsByInv.putIfAbsent(it.invoiceId, () => []).add(it);
  }

  final filtered = <Invoice>[];
  for (final inv in allInvoices) {
    if (inv.status == 'draft' || inv.status == 'voided') continue;
    if (!_inRange(inv.issueDate, from, to)) continue;
    final remaining = inv.total - inv.amountPaid;
    final isPaid = remaining <= 0.001;
    if (paidFilter == true && !isPaid) continue;
    if (paidFilter == false && isPaid) continue;
    filtered.add(inv);
  }

  double invoiced = 0;
  double received = 0;
  double outstanding = 0;
  final byClientAmt = <String, double>{};
  final byClientCnt = <String, int>{};
  final byItemAmt = <String, double>{};
  final byItemCnt = <String, int>{};

  for (final inv in filtered) {
    invoiced += inv.total;
    received += inv.amountPaid;
    final rem = inv.total - inv.amountPaid;
    if (rem > 0.001) outstanding += rem;

    final cName = clientsById[inv.clientId]?.name ?? 'Unknown';
    byClientAmt[cName] = (byClientAmt[cName] ?? 0) + inv.total;
    byClientCnt[cName] = (byClientCnt[cName] ?? 0) + 1;

    for (final it in itemsByInv[inv.id] ?? const <InvoiceItem>[]) {
      final key = it.description.trim().isEmpty
          ? '(no description)'
          : it.description.trim();
      byItemAmt[key] = (byItemAmt[key] ?? 0) + it.amount;
      byItemCnt[key] = (byItemCnt[key] ?? 0) + 1;
    }
  }

  List<ReportBucket> buckets(Map<String, double> amt, Map<String, int> cnt) {
    final keys = amt.keys.toList()
      ..sort((a, b) => amt[b]!.compareTo(amt[a]!));
    return [
      for (final k in keys)
        ReportBucket(label: k, amount: amt[k]!, count: cnt[k] ?? 0),
    ];
  }

  return InvoiceReport(
    from: from,
    to: to,
    paidFilter: paidFilter,
    totalInvoiced: invoiced,
    totalReceived: received,
    totalOutstanding: outstanding,
    invoiceCount: filtered.length,
    byCustomer: buckets(byClientAmt, byClientCnt),
    byItem: buckets(byItemAmt, byItemCnt),
    invoices: filtered,
  );
}
