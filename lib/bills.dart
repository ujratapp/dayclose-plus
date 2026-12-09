import 'package:flutter/material.dart';

import 'config.dart';
import 'data.dart';
import 'ui.dart';

/// Opens the bill saved with an entry.
Future<void> showBillForEntry(BuildContext context, String entryId) => _showBill(context, entryId: entryId);

/// Opens a bill by its id (Recent bills list).
Future<void> showBillById(BuildContext context, String billId) => _showBill(context, billId: billId);

Future<void> _showBill(BuildContext context, {String? entryId, String? billId}) async {
  try {
    final q = supabase.from('bills').select();
    final list = rows(await (billId != null ? q.eq('id', billId) : q.eq('entry_id', entryId!)).order('created_at', ascending: false).limit(1));
    if (list.isEmpty) return toast('No bill photo');
    final bill = list.first;
    final items = rows(await supabase.from('bill_items').select().eq('bill_id', bill['id']).order('sort'));
    final paths = <String>[
      ...((bill['image_paths'] as List?)?.map((e) => '$e') ?? const <String>[]),
    ];
    if (paths.isEmpty && bill['image_path'] != null) paths.add('${bill['image_path']}');
    final urls = <String>[];
    for (final p in paths) {
      try {
        urls.add(await supabase.storage.from('bills').createSignedUrl(p, 600));
      } catch (_) {}
    }
    if (!context.mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (c) => _BillView(bill: bill, items: items, urls: urls),
    );
  } catch (e) {
    fail(e);
  }
}

Future<void> showProof(BuildContext context, String path) async {
  try {
    final url = await supabase.storage.from('bills').createSignedUrl(path, 600);
    if (!context.mounted) return;
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Payment screenshot', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          InteractiveViewer(child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(url))),
        ]),
      ),
    );
  } catch (e) {
    fail(e);
  }
}

class _BillView extends StatefulWidget {
  final Rec bill;
  final List<Rec> items;
  final List<String> urls;
  const _BillView({required this.bill, required this.items, required this.urls});
  @override
  State<_BillView> createState() => _BillViewState();
}

class _BillViewState extends State<_BillView> {
  late Rec _bill = {...widget.bill, 'items': widget.items};

  Future<void> _useTotal(double v) async {
    try {
      await supabase.from('bills').update({'total': v, 'adds_up': true}).eq('id', _bill['id']);
      setState(() {
        _bill['total'] = v;
        _bill['adds_up'] = true;
      });
      toast('Total saved: ${inr(v)}');
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _fix() async {
    final r = await openBillFix(context, '${_bill['id']}');
    if (r != null && mounted) setState(() => _bill = r);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('Bill · बिल', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
        BillCard(_bill, onPickTotal: _bill['adds_up'] == false ? _useTotal : null),
        OutlinedButton(onPressed: _fix, child: const Text('✎ Fix items · सुधारें')),
        const SizedBox(height: 8),
        if (widget.urls.isEmpty)
          _bill['photos_deleted_at'] != null
              ? Banner2('📦 Photo was downloaded and removed from DayClose. It is in your bundle ${_bill['bundle_name'] ?? ''} on your computer.')
              : const Text('Photo not available', style: TextStyle(color: kMuted)),
        for (var k = 0; k < widget.urls.length; k++) ...[
          if (widget.urls.length > 1) Padding(padding: const EdgeInsets.only(top: 8), child: Text('Page ${k + 1}', style: const TextStyle(color: kMuted))),
          const SizedBox(height: 4),
          InteractiveViewer(child: ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(widget.urls[k]))),
        ],
      ]),
    );
  }
}

/// Correct what the reader got wrong. Returns the corrected bill (with items) or null.
Future<Rec?> openBillFix(BuildContext context, String billId) async {
  try {
    final res = await Future.wait(<Future<dynamic>>[
      supabase.from('bills').select().eq('id', billId).single(),
      supabase.from('bill_items').select().eq('bill_id', billId).order('sort'),
    ]);
    if (!context.mounted) return null;
    return showModalBottomSheet<Rec>(
      context: context,
      isScrollControlled: true,
      builder: (c) => _BillFix(bill: Map<String, dynamic>.from(res[0] as Map), items: rows(res[1])),
    );
  } catch (e) {
    fail(e);
    return null;
  }
}

class _BillFix extends StatefulWidget {
  final Rec bill;
  final List<Rec> items;
  const _BillFix({required this.bill, required this.items});
  @override
  State<_BillFix> createState() => _BillFixState();
}

class _BillFixState extends State<_BillFix> {
  late final List<List<TextEditingController>> _c = [
    for (final it in widget.items)
      [
        TextEditingController(text: '${it['name'] ?? ''}'),
        TextEditingController(text: qtyText(it['qty'])),
        TextEditingController(text: '${it['unit'] ?? ''}'),
        TextEditingController(text: it['rate'] == null ? '' : qtyText(it['rate'])),
      ]
  ];
  late final _total = TextEditingController(text: widget.bill['total'] == null ? '' : qtyText(widget.bill['total']));
  bool _busy = false;

  @override
  void dispose() {
    for (final r in _c) {
      for (final c in r) {
        c.dispose();
      }
    }
    _total.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      double itemsTotal = 0;
      final out = <Rec>[];
      for (var k = 0; k < widget.items.length; k++) {
        final it = widget.items[k];
        final name = _c[k][0].text.trim().isEmpty ? '${it['name']}' : _c[k][0].text.trim();
        final qty = nOrNull(_c[k][1].text);
        final unit = _c[k][2].text.trim().isEmpty ? null : _c[k][2].text.trim();
        final rate = nOrNull(_c[k][3].text);
        final amount = qty != null && rate != null ? (qty * rate * 100).roundToDouble() / 100 : nOrNull(it['amount']);
        itemsTotal += amount ?? 0;
        if (name != it['name'] || qty != nOrNull(it['qty']) || unit != it['unit'] || rate != nOrNull(it['rate'])) {
          await supabase.from('bill_items').update({'name': name, 'qty': qty, 'unit': unit, 'rate': rate, 'amount': amount}).eq('id', it['id']);
        }
        out.add({...it, 'name': name, 'qty': qty, 'unit': unit, 'rate': rate, 'amount': amount});
      }
      final total = nOrNull(_total.text);
      final tax = n(widget.bill['tax']), disc = n(widget.bill['discount']);
      final tol = total == null ? 0 : (total * 0.01 > 2 ? total * 0.01 : 2);
      final addsUp = total == null ? null : (itemsTotal + tax - disc - total).abs() <= tol;
      final it2 = (itemsTotal * 100).roundToDouble() / 100;
      await supabase.from('bills').update({'total': total, 'items_total': it2, 'adds_up': addsUp}).eq('id', widget.bill['id']);
      toast('Bill corrected ✓');
      if (mounted) Navigator.pop(context, {...widget.bill, 'items': out, 'total': total, 'items_total': it2, 'adds_up': addsUp});
    } catch (e) {
      fail(e);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration d(String l) => InputDecoration(labelText: l, isDense: true);
    const kb = TextInputType.numberWithOptions(decimal: true);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Fix bill · ${widget.bill['party_name'] ?? ''}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const Text('Change what was read wrong. Rates also update the price list.', style: TextStyle(color: kMuted)),
          for (var k = 0; k < _c.length; k++)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(children: [
                  TextField(controller: _c[k][0], decoration: d('Item')),
                  const SizedBox(height: 6),
                  Row(children: [
                    Expanded(child: TextField(controller: _c[k][1], keyboardType: kb, decoration: d('Qty'))),
                    const SizedBox(width: 6),
                    SizedBox(width: 80, child: TextField(controller: _c[k][2], decoration: d('Unit'))),
                    const SizedBox(width: 6),
                    Expanded(child: TextField(controller: _c[k][3], keyboardType: kb, decoration: d('Rate'))),
                  ]),
                ]),
              ),
            ),
          const SizedBox(height: 8),
          TextField(controller: _total, keyboardType: kb, decoration: const InputDecoration(labelText: 'Bill total (₹)', prefixText: '₹ ')),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _save, child: const Text('Save · सेव करें')),
        ]),
      ),
    );
  }
}
