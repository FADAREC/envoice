import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database_provider.dart';
import '../../core/db/app_database.dart';
import '../../core/reports/invoice_report.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/money.dart';
import '../invoices/invoice_detail_page.dart';

enum _Range { d30, d90, y1, custom }
enum _Group { customer, item }

final _reportProvider =
    FutureProvider.autoDispose.family<InvoiceReport, _ReportKey>((ref, key) async {
  final db = ref.watch(databaseProvider);
  final invoices = await db.getAllInvoices();
  final clients = await db.getAllClients();
  final items = await db.getAllInvoiceItems();
  return buildInvoiceReport(
    allInvoices: invoices,
    clientsById: {for (final c in clients) c.id: c},
    allItems: items,
    from: key.from,
    to: key.to,
    paidFilter: key.paidFilter,
  );
});

class _ReportKey {
  final DateTime from;
  final DateTime to;
  final bool? paidFilter;
  const _ReportKey(this.from, this.to, this.paidFilter);
  @override
  bool operator ==(Object o) =>
      o is _ReportKey && o.from == from && o.to == to && o.paidFilter == paidFilter;
  @override
  int get hashCode => Object.hash(from, to, paidFilter);
}

class ReportsPage extends ConsumerStatefulWidget {
  const ReportsPage({super.key});
  @override
  ConsumerState<ReportsPage> createState() => _ReportsPageState();
}

class _ReportsPageState extends ConsumerState<ReportsPage> {
  _Range _range = _Range.y1;
  bool? _paidFilter; // null = all
  _Group _group = _Group.customer;
  late DateTime _from;
  late DateTime _to;

  @override
  void initState() {
    super.initState();
    _applyRange(_Range.y1);
  }

  void _applyRange(_Range r) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    _to = today;
    switch (r) {
      case _Range.d30:
        _from = today.subtract(const Duration(days: 29));
      case _Range.d90:
        _from = today.subtract(const Duration(days: 89));
      case _Range.y1:
        _from = today.subtract(const Duration(days: 364));
      case _Range.custom:
        break;
    }
    _range = r;
  }

  Future<void> _pickCustom() async {
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 1)),
      initialDateRange: DateTimeRange(start: _from, end: _to),
    );
    if (picked == null) return;
    setState(() {
      _from = picked.start;
      _to = picked.end;
      _range = _Range.custom;
    });
  }

  @override
  Widget build(BuildContext context) {
    final key = _ReportKey(_from, _to, _paidFilter);
    final async = ref.watch(_reportProvider(key));

    return Scaffold(
      backgroundColor: AppColors.white,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.arrow_back),
                  ),
                  Expanded(
                    child: Text(
                      'Reports',
                      style: Theme.of(context).textTheme.displayLarge,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                children: [
                  _chip('30d', _range == _Range.d30, () {
                    HapticFeedback.selectionClick();
                    setState(() => _applyRange(_Range.d30));
                  }),
                  _chip('90d', _range == _Range.d90, () {
                    HapticFeedback.selectionClick();
                    setState(() => _applyRange(_Range.d90));
                  }),
                  _chip('1y', _range == _Range.y1, () {
                    HapticFeedback.selectionClick();
                    setState(() => _applyRange(_Range.y1));
                  }),
                  _chip('Custom', _range == _Range.custom, _pickCustom),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  _seg('All', _paidFilter == null, () {
                    setState(() => _paidFilter = null);
                  }),
                  const SizedBox(width: 8),
                  _seg('Paid', _paidFilter == true, () {
                    setState(() => _paidFilter = true);
                  }),
                  const SizedBox(width: 8),
                  _seg('Unpaid', _paidFilter == false, () {
                    setState(() => _paidFilter = false);
                  }),
                ],
              ),
            ),
            Expanded(
              child: async.when(
                loading: () => const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
                error: (e, _) => Center(child: Text('Could not load: $e')),
                data: (r) => _body(r),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(InvoiceReport r) {
    final buckets =
        _group == _Group.customer ? r.byCustomer : r.byItem;
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
      children: [
        Text(
          formatMoney(r.totalInvoiced),
          style: Theme.of(context).textTheme.displayLarge?.copyWith(fontSize: 36),
        ),
        Text(
          'Invoiced · ${r.invoiceCount} document${r.invoiceCount == 1 ? '' : 's'}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _stat('Received', formatMoney(r.totalReceived)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _stat('Outstanding', formatMoney(r.totalOutstanding)),
            ),
          ],
        ),
        const SizedBox(height: 24),
        Row(
          children: [
            _seg('By customer', _group == _Group.customer, () {
              setState(() => _group = _Group.customer);
            }),
            const SizedBox(width: 8),
            _seg('By item', _group == _Group.item, () {
              setState(() => _group = _Group.item);
            }),
          ],
        ),
        const SizedBox(height: 12),
        if (buckets.isEmpty)
          Text('No data in this range', style: Theme.of(context).textTheme.bodyMedium)
        else
          for (final b in buckets.take(20))
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(b.label, style: Theme.of(context).textTheme.titleSmall),
                        Text(
                          '${b.count} line${b.count == 1 ? '' : 's'}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Text(formatMoney(b.amount),
                      style: Theme.of(context).textTheme.titleSmall),
                ],
              ),
            ),
        if (r.invoices.isNotEmpty) ...[
          const SizedBox(height: 20),
          const Divider(height: 0.5),
          const SizedBox(height: 16),
          Text('Invoices', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          for (final inv in r.invoices.take(30))
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(inv.number),
              subtitle: Text(formatMoney(inv.total)),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => InvoiceDetailPage(invoiceId: inv.id),
                  ),
                );
                ref.invalidate(_reportProvider);
              },
            ),
        ],
      ],
    );
  }

  Widget _chip(String label, bool on, VoidCallback tap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: tap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: on ? AppColors.black : AppColors.fill,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: on ? AppColors.white : AppColors.ink,
            ),
          ),
        ),
      ),
    );
  }

  Widget _seg(String label, bool on, VoidCallback tap) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        tap();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: on ? AppColors.black : AppColors.fill,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: on ? AppColors.white : AppColors.ink,
          ),
        ),
      ),
    );
  }

  Widget _stat(String label, String value) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.fill,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 6),
          Text(value, style: Theme.of(context).textTheme.titleMedium),
        ],
      ),
    );
  }
}
