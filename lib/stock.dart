
import 'package:flutter/material.dart';

import 'admin.dart';
import 'bills.dart';
import 'billspace.dart';
import 'config.dart';
import 'data.dart';
import 'stock_paste.dart';
import 'ui.dart';

/// Opens (or starts) the stock count of an outlet for a date.
Future<void> openCount(BuildContext context, String outletId, String date) async {
  try {
    final c = await supabase.rpc('open_count', params: {'p_outlet': outletId, 'p_date': date});
    if (!context.mounted) return;
    await Navigator.push(context, MaterialPageRoute(builder: (_) => CountPage(countId: '${(c as Map)['id']}')));
  } catch (e) {
    fail(e);
  }
}

// =====================================================================
// ADMIN: STOCK TAB
// =====================================================================
class StockTab extends StatefulWidget {
  const StockTab({super.key});
  @override
  State<StockTab> createState() => _StockTabState();
}

class _StockTabState extends LiveState<StockTab> {
  String _date = todayIST();
  List<Rec>? _counts;
  List<Rec> _prices = [], _recent = [], _transfers = [];
  String? _last;
  bool _importing = false;
  @override
  bool get ready => _counts != null;

  @override
  Future<void> fetch() async {
    final res = await Future.wait(<Future<dynamic>>[
      supabase.from('stock_counts').select().eq('count_date', _date),
      supabase.from('prices').select('price_group,source'),
      supabase.from('admin_settings').select('value').eq('key', 'restokk_last_import').maybeSingle(),
      supabase.from('stock_counts').select().order('count_date', ascending: false).limit(20),
    ]);
    _counts = rows(res[0]);
    _prices = rows(res[1]);
    _last = res[2] == null ? null : '${(res[2] as Map)['value'] ?? ''}';
    _recent = rows(res[3]);
    try {
      _transfers = rows(await supabase.from('stock_transfers').select().order('date', ascending: false).limit(30));
    } catch (_) {
      _transfers = [];
    }
  }

  Future<void> _newTransfer() async {
    final outlets = App.outlets.where((o) => o['kind'] == 'outlet').toList();
    final kon = outlets.where((o) => '${o['name']}'.toLowerCase().contains('kondhwa')).firstOrNull;
    final camp = outlets.where((o) => '${o['name']}'.toLowerCase().contains('camp')).firstOrNull;
    final opts = [for (final o in outlets) ('${o['id']}', '${o['name']}')];
    Map<String, dynamic>? got;
    final ok = await showForm(context,
        title: 'Stock sent between outlets',
        fields: [
          FF('date', 'Date the goods went (back date is fine)', type: 'date', value: todayIST()),
          FF('from', 'From', type: 'select', options: opts, value: kon?['id'] ?? (outlets.isNotEmpty ? outlets[0]['id'] : null)),
          FF('to', 'To', type: 'select', options: opts, value: camp?['id'] ?? (outlets.length > 1 ? outlets[1]['id'] : null)),
          FF('note', 'Note (optional)'),
        ],
        note: 'Next: paste the WhatsApp list of what was sent.',
        saveLabel: 'Next',
        onSave: (v) async {
          if ('${v['date'] ?? ''}'.isEmpty) throw Exception('Choose the date');
          if (v['from'] == v['to']) throw Exception('From and To must be different outlets');
          got = v;
        });
    if (!ok || got == null || !mounted) return;
    final saved = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => StockPastePage(
        outletId: '${got!['from']}', toOutlet: '${got!['to']}', date: '${got!['date']}', note: '${got!['note'] ?? ''}')));
    if (saved == true) load(quiet: true);
  }

  Future<void> _showTransfer(Rec x) async {
    final lines = (x['lines'] as List? ?? []).cast<Map>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${App.outletName(x['from_outlet'] as String?)} → ${App.outletName(x['to_outlet'] as String?)} · ${fmtDate('${x['date']}')}',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Flexible(
              child: ListView(shrinkWrap: true, children: [
                for (final l in lines)
                  KV('${l['name']} · ${qtyText(l['qty'])} ${l['unit'] ?? ''}', l['value'] == null ? 'no price' : inr(l['value'])),
              ]),
            ),
            const Divider(),
            KV('Total', inr(x['total_value'] ?? 0), bold: true),
            if ('${x['note'] ?? ''}'.isNotEmpty) Text('${x['note']}', style: const TextStyle(color: kMuted)),
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: kShort),
              onPressed: () async {
                try {
                  await supabase.from('stock_transfers').delete().eq('id', x['id']);
                  if (c.mounted) Navigator.pop(c);
                  toast('Deleted');
                  load(quiet: true);
                } catch (e) {
                  fail(e);
                }
              },
              child: const Text('Delete'),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(context: context, initialDate: DateTime.parse(_date), firstDate: DateTime(2024), lastDate: DateTime(2035));
    if (d == null) return;
    _date = '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
    load();
  }

  Future<void> _import() async {
    setState(() => _importing = true);
    final r = await importRestokk(context);
    if (mounted) setState(() => _importing = false);
    if (r) load(quiet: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        title: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Stock', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text('Month-end count and price list', style: TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
        ]),
      ),
      body: wrap(() {
        final outs = App.realOutlets;
        final by = {for (final c in _counts!) '${c['outlet_id']}': c};
        final groups = {for (final o in outs) '${o['price_group'] ?? o['code']}'}.toList();
        int pc(String g, [String? src]) => _prices.where((p) => p['price_group'] == g && (src == null || p['source'] == src)).length;
        final linked = outs.where((o) => o['restokk_party'] != null).length;
        return ListView(padding: const EdgeInsets.all(12), children: [
          narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SectionCard(children: [
              Row(children: [
                Expanded(child: Text('Stock count · ${fmtDate(_date)}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                OutlinedButton.icon(onPressed: _pickDate, icon: const Icon(Icons.calendar_month, size: 18), label: const Text('Date')),
              ]),
              const SizedBox(height: 10),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final o in outs)
                  SizedBox(
                    width: 250,
                    child: Card(
                      color: kSoft,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () async {
                          await openCount(context, '${o['id']}', _date);
                          load(quiet: true);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text('${o['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                              Pill(by[o['id']] == null
                                  ? 'Not started'
                                  : ({'draft': 'Counting', 'submitted': 'Submitted', 'locked': 'Locked'}[by[o['id']]!['status']] ?? '')),
                            ]),
                            if (by[o['id']]?['total_value'] != null) ...[
                              Text(inr(by[o['id']]!['total_value']), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                              Text('${n(by[o['id']]!['item_count']).toInt()} items'
                                  '${n(by[o['id']]!['unpriced']) > 0 ? ' · ${n(by[o['id']]!['unpriced']).toInt()} without price' : ''}',
                                  style: TextStyle(fontSize: 12, color: n(by[o['id']]!['unpriced']) > 0 ? kShort : kMuted)),
                            ] else
                              Text('Tap to ${o['staff_entry'] == true ? 'see / start' : 'count'}', style: const TextStyle(color: kMuted)),
                          ]),
                        ),
                      ),
                    ),
                  ),
              ]),
            ]),
            SectionCard(title: 'Price list', children: [
              for (final g in groups)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(groupLabel(g), style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('Store ${pc(g, 'store')} · Invoices ${pc(g, 'bill')} · Manual ${pc(g, 'manual')}'),
                  trailing: Text('${pc(g)} items ›', style: const TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PricesPage(group: g))),
                ),
              Text('Restokk: ${linked > 0 ? '$linked outlet(s) linked' : 'not linked yet'}${(_last ?? '').isNotEmpty ? ' · last update ${dateTimeOf(_last)}' : ''}',
                  style: const TextStyle(color: kMuted, fontSize: 12)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton(onPressed: _importing ? null : _import, child: const Text('Update Store prices from Restokk')),
                OutlinedButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ScanPage())), child: const Text('Scan supplier invoices')),
                OutlinedButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BillsByPartyPage())), child: const Text('Bills by party')),
                OutlinedButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BillSpacePage())), child: const Text('Bill photos & space')),
                OutlinedButton(
                    onPressed: () async {
                      if (await restokkSetup(context)) load(quiet: true);
                    },
                    child: const Text('Restokk link setup')),
              ]),
            ]),
            SectionCard(title: 'Stock sent between outlets', children: [
              const Text('Goods moved without a bill (e.g. Kondhwa → Camp). Paste the WhatsApp list; any date, back dates too.',
                  style: TextStyle(color: kMuted, fontSize: 12)),
              if (_transfers.isEmpty) const Padding(padding: EdgeInsets.only(top: 6), child: Text('Nothing yet', style: TextStyle(color: kMuted))),
              for (final x in _transfers)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('${App.outletName(x['from_outlet'] as String?)} → ${App.outletName(x['to_outlet'] as String?)} · ${fmtDate('${x['date']}')}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${(x['lines'] as List? ?? []).length} items${n(x['unpriced']) > 0 ? ' · ${n(x['unpriced']).toInt()} without price' : ''}'),
                  trailing: Text(inr(x['total_value'] ?? 0), style: const TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () => _showTransfer(x),
                ),
              const SizedBox(height: 6),
              FilledButton(onPressed: _newTransfer, child: const Text('📋 Stock sent — paste list')),
            ]),
            SectionCard(title: 'Recent counts', children: [
              if (_recent.isEmpty) const Text('No counts yet', style: TextStyle(color: kMuted)),
              for (final c in _recent)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text('${App.outletName(c['outlet_id'] as String?)} · ${fmtDate('${c['count_date']}')}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${c['status']} · ${n(c['item_count']).toInt()} items'),
                  trailing: Text(c['total_value'] != null ? inr(c['total_value']) : '—', style: const TextStyle(fontWeight: FontWeight.w700)),
                  onTap: () async {
                    await Navigator.push(context, MaterialPageRoute(builder: (_) => CountPage(countId: '${c['id']}')));
                    load(quiet: true);
                  },
                ),
            ]),
          ])),
        ]);
      }),
    );
  }
}

// =====================================================================
// COUNT SCREEN (staff + admin)
// =====================================================================
class _Line {
  final String k;
  String name, hi, unit, src;
  double? qty, rate, value;
  bool fixed;
  num sort;
  _Line(this.k, {this.name = '', this.hi = '', this.unit = '', this.src = 'new', this.qty, this.rate, this.value, this.fixed = false, this.sort = 100});
}

class CountPage extends StatefulWidget {
  final String countId;
  const CountPage({super.key, required this.countId});
  @override
  State<CountPage> createState() => _CountPageState();
}

class _CountPageState extends State<CountPage> {
  Rec? _c;
  Map<String, _Line> _rows = {};
  final _ctl = <String, TextEditingController>{};
  final _search = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final admin = App.isAdmin;
      var c = Map<String, dynamic>.from(await supabase.from('stock_counts').select().eq('id', widget.countId).single());
      if (admin && c['status'] != 'locked') {
        try {
          final v = await supabase.rpc('value_count', params: {'p_count': c['id']});
          if (v is Map) c = Map<String, dynamic>.from(v);
        } catch (_) {}
      }
      final g = priceGroupOf(c['outlet_id'] as String?);
      final since = addDays(todayIST(), -120);
      final res = await Future.wait(<Future<dynamic>>[
        supabase.from('stock_count_lines').select().eq('count_id', c['id']),
        supabase.from('prices').select().eq('price_group', g ?? '').eq('in_count', true),
      ]);
      final lines = {for (final l in rows(res[0])) '${l['item_key']}': l};
      final prices = {for (final p in rows(res[1])) '${p['item_key']}': p};
      final keys = <String>{
        ...prices.values.where((p) => p['source'] != 'store' || p['last_date'] == null || '${p['last_date']}'.compareTo(since) >= 0).map((p) => '${p['item_key']}'),
        ...lines.keys,
      };
      final out = <String, _Line>{};
      for (final k in keys) {
        final l = lines[k], p = prices[k];
        out[k] = _Line(k,
            name: '${l?['name'] ?? p?['name'] ?? k}',
            hi: '${l?['name_hi'] ?? p?['name_hi'] ?? ''}',
            unit: '${l?['unit'] ?? p?['unit'] ?? ''}',
            qty: nOrNull(l?['qty']),
            rate: nOrNull(l?['rate'] ?? p?['rate']),
            value: nOrNull(l?['value']),
            fixed: l?['rate_fixed'] == true,
            src: '${p?['source'] ?? 'new'}',
            sort: (p?['sort'] as num?) ?? 100);
        _ctl.putIfAbsent(k, () => TextEditingController()).text = out[k]!.qty == null ? '' : qtyText(out[k]!.qty);
      }
      _c = c;
      _rows = out;
      _error = null;
    } catch (e) {
      _error = niceError(e);
    }
    if (mounted) setState(() {});
  }

  bool get _editable => _c != null && (_c!['status'] == 'draft' || (App.isAdmin && _c!['status'] != 'locked'));

  Future<void> _saveQty(_Line x, String val) async {
    final q = nOrNull(val);
    if (q == x.qty) return;
    try {
      await supabase.from('stock_count_lines').upsert({
        'count_id': _c!['id'],
        'outlet_id': _c!['outlet_id'],
        'item_key': x.k,
        'name': x.name,
        'name_hi': x.hi.isEmpty ? null : x.hi,
        'unit': x.unit.isEmpty ? null : x.unit,
        'qty': q,
        'sort': x.sort,
      }, onConflict: 'count_id,item_key');
      setState(() => x.qty = q);
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _addItem() async {
    final admin = App.isAdmin;
    final ok = await showForm(context,
        title: 'Add item · सामान जोड़ें',
        fields: [
          FF('name', 'Item name · नाम'),
          FF('unit', 'Unit (kg, pkt, pcs, ltr…)', value: 'pcs'),
          FF('qty', 'Quantity · मात्रा', type: 'number'),
          if (admin) FF('rate', 'Rate per unit (₹) — also saved to the price list', type: 'number'),
        ],
        saveLabel: 'Add · जोड़ें',
        onSave: (v) async {
          final name = '${v['name']}';
          if (name.isEmpty) throw Exception('Type the item name');
          final k = name.toLowerCase().trim();
          final unit = '${v['unit']}'.isEmpty ? null : '${v['unit']}';
          if (admin && v['rate'] != null) {
            await supabase.from('prices').upsert({
              'price_group': priceGroupOf(_c!['outlet_id'] as String?),
              'item_key': k,
              'name': name,
              'unit': unit,
              'rate': v['rate'],
              'source': 'manual',
              'last_date': todayIST(),
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            }, onConflict: 'price_group,item_key');
          }
          await supabase.from('stock_count_lines').upsert(
              {'count_id': _c!['id'], 'outlet_id': _c!['outlet_id'], 'item_key': k, 'name': name, 'unit': unit, 'qty': v['qty'], 'sort': 90},
              onConflict: 'count_id,item_key');
        });
    if (ok) _load();
  }

  Future<void> _rate(_Line x) async {
    final ok = await showForm(context,
        title: x.name,
        fields: [
          FF('rate', 'Rate per ${x.unit.isEmpty ? 'unit' : x.unit} (₹)', type: 'number', value: x.rate),
          FF('save', 'Also update the price list', type: 'check', value: true),
        ],
        note: x.src == 'store'
            ? 'This price comes from Store invoices (Restokk).'
            : x.src == 'bill'
                ? 'This price comes from a supplier invoice photo.'
                : null,
        onSave: (v) async {
          if (v['rate'] == null) throw Exception('Enter a rate');
          await supabase.from('stock_count_lines').upsert({
            'count_id': _c!['id'],
            'outlet_id': _c!['outlet_id'],
            'item_key': x.k,
            'name': x.name,
            'name_hi': x.hi.isEmpty ? null : x.hi,
            'unit': x.unit.isEmpty ? null : x.unit,
            'qty': x.qty,
            'rate': v['rate'],
            'rate_fixed': v['save'] != true,
            'rate_source': 'manual',
            'sort': x.sort,
          }, onConflict: 'count_id,item_key');
          if (v['save'] == true) {
            await supabase.from('prices').upsert({
              'price_group': priceGroupOf(_c!['outlet_id'] as String?),
              'item_key': x.k,
              'name': x.name,
              'name_hi': x.hi.isEmpty ? null : x.hi,
              'unit': x.unit.isEmpty ? null : x.unit,
              'rate': v['rate'],
              'source': 'manual',
              'last_date': todayIST(),
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            }, onConflict: 'price_group,item_key');
          }
        });
    if (ok) _load();
  }

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    await Future.delayed(const Duration(milliseconds: 300)); // let the last quantity save
    final counted = _rows.values.where((x) => x.qty != null && x.qty != 0).length;
    if (counted == 0) return toast('Enter at least one quantity · मात्रा डालें');
    if (!mounted || !await confirmBox(context, 'Send stock count ($counted items) to manager? · मैनेजर को भेजें?', yes: 'Send')) return;
    setState(() => _busy = true);
    try {
      await supabase.rpc('submit_count', params: {'p_count': _c!['id']});
      toast('Count sent ✓ · गिनती भेज दी');
      await _load();
    } catch (e) {
      fail(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _status(String s) async {
    try {
      await supabase.rpc('set_count_status', params: {'p_count': _c!['id'], 'p_status': s});
      await _load();
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _csv() async {
    final list = _rows.values.where((x) => x.qty != null && x.qty != 0).toList()..sort((a, b) => a.name.compareTo(b.name));
    await saveCsv('DayClose_stock_${App.outletName(_c!['outlet_id'] as String?)}_${_c!['count_date']}.csv', [
      ['Item', 'Hindi', 'Unit', 'Qty', 'Rate', 'Value', 'Price from'],
      for (final x in list) [x.name, x.hi, x.unit, x.qty, x.rate, ((x.qty ?? 0) * (x.rate ?? 0) * 100).roundToDouble() / 100, x.src],
      ['', '', '', '', 'Total', _c!['total_value']],
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final admin = App.isAdmin;
    final c = _c;
    if (c == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Stock count')),
        body: Center(child: _error != null ? Banner2(_error!, kind: 'short') : const CircularProgressIndicator()),
      );
    }
    final st = c['status'] == 'draft' ? 'Counting · गिनती चालू' : (c['status'] == 'submitted' ? 'Submitted · भेजा गया' : 'Locked');
    final q = _search.text.toLowerCase().trim();
    final shown = _rows.values.where((x) => q.isEmpty || x.name.toLowerCase().contains(q) || x.hi.contains(q)).toList()
      ..sort((a, b) {
        final s = a.sort.compareTo(b.sort);
        return s != 0 ? s : a.name.compareTo(b.name);
      });
    final counted = _rows.values.where((x) => x.qty != null && x.qty != 0).length;
    final editable = _editable;

    Widget box(String k, String v, {Color? fg}) => Expanded(
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.all(10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(k, style: const TextStyle(fontSize: 11, color: kMuted)),
              Text(v, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: fg)),
            ]),
          ),
        );

    final bottom = <Widget>[
      if (c['status'] == 'draft') Expanded(child: FilledButton(onPressed: _busy ? null : _submit, child: const Text('Submit count · गिनती भेजें'))),
      if (admin && c['status'] == 'submitted') ...[
        Expanded(child: OutlinedButton(onPressed: () => _status('draft'), child: const Text('Reopen for staff'))),
        const SizedBox(width: 8),
        Expanded(child: FilledButton(style: FilledButton.styleFrom(backgroundColor: kInk), onPressed: () => _status('locked'), child: const Text('Lock count'))),
      ],
      if (admin && c['status'] == 'locked') Expanded(child: OutlinedButton(onPressed: () => _status('submitted'), child: const Text('Unlock'))),
      if (admin && c['status'] != 'draft') ...[const SizedBox(width: 8), Expanded(child: OutlinedButton(onPressed: _csv, child: const Text('Excel (CSV)')))],
      if (!admin && c['status'] != 'draft') const Expanded(child: Banner2('Count sent to manager ✓', kind: 'ok')),
    ];

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Stock count · ${App.outletName(c['outlet_id'] as String?)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          Text('${fmtDate('${c['count_date']}')} · $st', style: const TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
        ]),
      ),
      body: Column(children: [
        Row(children: [
          box('Items counted · गिने', '$counted / ${_rows.length}'),
          if (admin) box('Stock value', inr(c['total_value'] ?? 0), fg: kTealD),
          if (admin) box('Without price', '${n(c['unpriced']).toInt()}', fg: n(c['unpriced']) > 0 ? kShort : null),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(hintText: 'Search item · सामान खोजें', prefixIcon: Icon(Icons.search), isDense: true),
              ),
            ),
            if (editable) ...[const SizedBox(width: 8), OutlinedButton(onPressed: _addItem, child: const Text('+ Item'))],
            if (editable && admin) ...[
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: () async {
                  final ok = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => StockPastePage(
                      outletId: '${c['outlet_id']}', date: '${c['count_date']}', countId: '${c['id']}')));
                  if (ok == true) _load();
                },
                child: const Text('📋 Paste list'),
              ),
            ],
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            if (_rows.isEmpty)
              Banner2('No items yet. ${admin ? 'Update prices from Restokk / scan invoices first, or add items with "+ Item".' : 'Tap "+ Item" to add what you have.'}'),
            for (final x in shown)
              Card(
                margin: const EdgeInsets.symmetric(vertical: 3),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: Row(children: [
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(x.hi.isNotEmpty ? x.hi : x.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                        Text(
                            '${x.hi.isNotEmpty ? '${x.name} · ' : ''}${x.unit}'
                            '${admin ? ' · ${x.rate != null ? '${inr(x.rate)}/${x.unit.isEmpty ? 'unit' : x.unit}' : 'no price'}' : ''}',
                            style: TextStyle(fontSize: 12, color: admin && x.rate == null ? kShort : kMuted)),
                      ]),
                    ),
                    if (admin)
                      TextButton(
                          onPressed: editable ? () => _rate(x) : null,
                          child: Text(x.qty != null && x.qty != 0 ? inr((x.qty ?? 0) * (x.rate ?? 0)) : 'Rate')),
                    SizedBox(
                      width: 90,
                      child: Focus(
                        onFocusChange: (f) {
                          if (!f) _saveQty(x, _ctl[x.k]!.text);
                        },
                        child: TextField(
                          controller: _ctl[x.k],
                          enabled: editable,
                          textAlign: TextAlign.center,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                          decoration: const InputDecoration(hintText: '0', isDense: true),
                          onSubmitted: (v) => _saveQty(x, v),
                        ),
                      ),
                    ),
                  ]),
                ),
              ),
            const SizedBox(height: 80),
          ]),
        ),
        if (bottom.isNotEmpty)
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(10),
            child: SafeArea(top: false, child: Row(children: bottom)),
          ),
      ]),
    );
  }
}

// =====================================================================
// PRICE LIST
// =====================================================================
class PricesPage extends StatefulWidget {
  final String group;
  const PricesPage({super.key, required this.group});
  @override
  State<PricesPage> createState() => _PricesPageState();
}

class _PricesPageState extends State<PricesPage> {
  List<Rec>? _list;
  final _q = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _list = rows(await supabase.from('prices').select().eq('price_group', widget.group).order('name'));
    } catch (e) {
      fail(e);
      _list ??= [];
    }
    if (mounted) setState(() {});
  }

  Future<void> _edit([Rec? p0]) async {
    final p = p0 ?? {'in_count': true, 'sort': 100};
    final ok = await showForm(context,
        title: p0 == null ? 'New item' : '${p['name']}',
        fields: [
          FF('name', 'Item name', value: p['name']),
          FF('name_hi', 'Hindi name (shown to staff)', value: p['name_hi'] ?? ''),
          FF('unit', 'Unit (kg, pkt, pcs…) — staff count in this unit', value: p['unit'] ?? ''),
          FF('rate', 'Rate per unit (₹)', type: 'number', value: p['rate']),
          FF('sort', 'Order on count list (small = first)', type: 'number', value: p['sort']),
          FF('in_count', 'Show on stock count list', type: 'check', value: p['in_count'] == true),
        ],
        note: p0 != null && p['source'] != 'manual'
            ? 'Now from ${p['source'] == 'store' ? 'Store invoice (Restokk)' : 'supplier invoice photo'}${p['source_ref'] != null ? ' · ${p['source_ref']}' : ''}. '
                'Changing the rate makes it a manual price until a newer invoice arrives.'
            : null,
        onSave: (v) async {
          final name = '${v['name']}';
          if (name.isEmpty) throw Exception('Name needed');
          final rateChanged = nOrNull(v['rate']) != nOrNull(p['rate']);
          final row = {
            'price_group': widget.group,
            'item_key': name.toLowerCase().trim(),
            'name': name,
            'name_hi': '${v['name_hi']}'.isEmpty ? null : v['name_hi'],
            'unit': '${v['unit']}'.isEmpty ? null : v['unit'],
            'rate': v['rate'],
            'sort': v['sort'] ?? 100,
            'in_count': v['in_count'],
            'updated_at': DateTime.now().toUtc().toIso8601String(),
            if (rateChanged || p0 == null) ...{'source': 'manual', 'source_ref': null, 'last_date': todayIST()},
          };
          if (p0 == null) {
            await supabase.from('prices').insert(row);
          } else {
            await supabase.from('prices').update(row).eq('id', p0['id']);
          }
        },
        onDelete: p0 == null
            ? null
            : () async {
                if (!await confirmBox(context, 'Delete this item from the price list?', yes: 'Delete')) throw Exception('Cancelled');
                await supabase.from('prices').delete().eq('id', p0['id']);
              });
    if (ok) _load();
  }

  @override
  Widget build(BuildContext context) {
    const src = {'store': 'Store', 'bill': 'Invoice', 'manual': 'Manual'};
    final q = _q.text.toLowerCase();
    final list = (_list ?? []).where((p) => q.isEmpty || '${p['name']}'.toLowerCase().contains(q) || '${p['name_hi'] ?? ''}'.contains(q)).toList();
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Price list · ${groupLabel(widget.group)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          Text('${_list?.length ?? 0} items', style: const TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
        ]),
      ),
      body: _list == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(12), children: [
              narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(
                      child: TextField(
                          controller: _q,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(hintText: 'Search', prefixIcon: Icon(Icons.search), isDense: true))),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: () => _edit(), child: const Text('+ Add item')),
                ]),
                const SizedBox(height: 8),
                if (list.isEmpty) const Text('No prices yet', style: TextStyle(color: kMuted)),
                for (final p in list)
                  Card(
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    child: ListTile(
                      onTap: () => _edit(p),
                      title: Text('${p['name']}${(p['name_hi'] ?? '') != '' ? ' · ${p['name_hi']}' : ''}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${p['unit'] ?? ''} · ${src[p['source']] ?? p['source']}${p['source_ref'] != null ? ' · ${p['source_ref']}' : ''}'
                          '${p['last_date'] != null ? ' · ${fmtDate('${p['last_date']}')}' : ''}${p['in_count'] == true ? '' : ' · not on count'}'),
                      trailing: Text(p['rate'] != null ? inr(p['rate']) : '—', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                    ),
                  ),
              ])),
            ]),
    );
  }
}

// =====================================================================
// RESTOKK LINK
// =====================================================================
Future<bool> restokkSetup(BuildContext context) async {
  final key = await restokkSavedKey();
  if (!context.mounted) return false;
  List<dynamic> parties = [];
  final ok = await showForm(context,
      title: 'Restokk link · step 1',
      fields: [FF('key', 'DayClose key (shown after running update 25 in Restokk)', value: key.isEmpty ? null : key)],
      note: 'Only owner/manager can see this key.',
      saveLabel: 'Next',
      onSave: (v) async {
        final k = '${v['key']}';
        if (k.isEmpty) throw Exception('Paste the key');
        parties = (await restokkCall('dayclose_parties', {'p_key': k})) as List? ?? [];
        await supabase.from('admin_settings').upsert({'key': 'restokk_key', 'value': k});
      });
  if (!ok || !context.mounted) return false;
  final outs = App.realOutlets;
  final opts = <(String, String)>[
    ('', '— none (no Store prices) —'),
    for (final p in parties) ('${p['party']}', '${p['party']} · last bill ${fmtDate('${p['last_bill'] ?? ''}')}'),
  ];
  final ok2 = await showForm(context,
      title: 'Restokk link · step 2',
      fields: [for (final o in outs) FF('o_${o['id']}', '${o['name']} gets Store goods billed to:', type: 'select', options: opts, value: o['restokk_party'] ?? '')],
      note: 'Camp and Kondhwa share one Pune invoice: choose the same party for both. They also share one price list.',
      saveLabel: 'Save & update prices',
      onSave: (v) async {
        for (final o in outs) {
          final val = '${v['o_${o['id']}'] ?? ''}';
          final nv = val.isEmpty ? null : val;
          if (o['restokk_party'] != nv) await supabase.from('outlets').update({'restokk_party': nv}).eq('id', o['id']);
        }
        await App.loadRef();
      });
  if (!ok2 || !context.mounted) return false;
  return importRestokk(context);
}

Future<bool> importRestokk(BuildContext context) async {
  try {
    final key = await restokkSavedKey();
    final parties = {for (final o in App.outlets) if (o['restokk_party'] != null) '${o['restokk_party']}'}.toList();
    if (key.isEmpty || parties.isEmpty) {
      if (!context.mounted) return false;
      return restokkSetup(context);
    }
    toast('Getting prices from Restokk…', ms: 1500);
    final list = await restokkCall('dayclose_prices', {'p_key': key, 'p_parties': parties, 'p_days': 120});
    await supabase.rpc('import_store_prices', params: {'p_rows': list});
    toast('Store prices updated ✓ (${(list as List?)?.length ?? 0} items)', ms: 3500);
    return true;
  } catch (e) {
    fail(e);
    return false;
  }
}

// =====================================================================
// SCAN SUPPLIER BILLS (staff + admin)
// =====================================================================
class _Job {
  String state = 'reading'; // reading / saved / error
  final int pages;
  Rec? bill;
  String? billId, msg;
  _Job(this.pages);
}

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  late String? _outlet = App.isAdmin ? (App.realOutlets.isEmpty ? null : '${App.realOutlets.first['id']}') : App.myOutlet;
  List<BillPage> _pages = [];
  final List<_Job> _jobs = [];
  List<Rec> _recent = [];

  @override
  void initState() {
    super.initState();
    _loadRecent();
  }

  Future<void> _loadRecent() async {
    try {
      var q = supabase.from('bills').select('id,party_name,bill_no,bill_date,date,total,adds_up,outlet_id');
      if (!App.isAdmin) q = q.eq('outlet_id', App.myOutlet ?? '');
      _recent = rows(await q.order('created_at', ascending: false).limit(30));
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _add(bool camera) async {
    try {
      final add = await pickPages(camera: camera);
      if (add.isNotEmpty) setState(() => _pages = [..._pages, ...add]);
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _read() async {
    final pages = _pages;
    if (pages.isEmpty || _outlet == null) return;
    final job = _Job(pages.length);
    setState(() {
      _jobs.insert(0, job);
      _pages = [];
    });
    try {
      final data = await readBill(pages);
      if (data['usable'] != true) throw Exception('${problemText(data)}.');
      if (rows(data['items']).isEmpty) throw Exception('No item lines with prices found on this bill.');
      job.billId = await attachBill(
          entryId: null, outletId: _outlet!, date: validDate(data['bill_date']) ?? todayIST(), bill: data, pages: pages);
      job.bill = data;
      job.state = 'saved';
      _loadRecent();
    } catch (e) {
      job.state = 'error';
      job.msg = isNetError(e) ? 'No internet · इंटरनेट नहीं है' : niceError(e);
    }
    if (mounted) setState(() {});
  }

  Future<void> _useTotal(_Job j, double v) async {
    try {
      await supabase.from('bills').update({'total': v, 'adds_up': true}).eq('id', j.billId!);
      setState(() {
        j.bill!['total'] = v;
        j.bill!['adds_up'] = true;
      });
      toast('Total saved: ${inr(v)}');
    } catch (e) {
      fail(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final admin = App.isAdmin;
    final outs = App.realOutlets.where((o) => admin || o['id'] == App.myOutlet).toList();
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Scan supplier bills · बिल स्कैन', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          Text(admin ? "Prices from local suppliers' bills" : 'फोटो लें — पूरा बिल, साफ़ रोशनी', style: const TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
        ]),
      ),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionCard(children: [
            DropdownButtonFormField<String>(
              initialValue: _outlet,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Bills are for'),
              items: [
                for (final o in outs)
                  DropdownMenuItem(
                      value: '${o['id']}',
                      child: Text('${o['name']}${admin ? ' — price list ${groupLabel('${o['price_group'] ?? o['code']}')}' : ''}', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: admin ? (v) => setState(() => _outlet = v) : null,
            ),
            const SizedBox(height: 10),
            if (_pages.isNotEmpty)
              PagesBox(
                pages: _pages,
                onCamera: () => _add(true),
                onGallery: () => _add(false),
                onDone: _read,
                onClear: () => setState(() => _pages = []),
              )
            else ...[
              Row(children: [
                if (isPhone) Expanded(child: FilledButton(onPressed: () => _add(true), child: const Text('📷 Take photo'))),
                if (isPhone) const SizedBox(width: 8),
                Expanded(child: OutlinedButton(onPressed: () => _add(false), child: Text(isPhone ? 'Choose photos · गैलरी' : 'Choose bill photos'))),
              ]),
              const SizedBox(height: 8),
              const Text(
                  'One bill at a time. A bill with several pages: add every page, then tap "Done". Flat, bright, whole page in the frame.\n'
                  'एक बार में एक बिल। कई पेज हों तो सारे पेज जोड़ें, फिर "हो गया" दबाएँ।',
                  style: TextStyle(color: kMuted, fontSize: 12)),
            ],
          ]),
          for (var i = 0; i < _jobs.length; i++)
            SectionCard(children: [
              Row(children: [
                Expanded(child: Text('Bill ${_jobs.length - i}', style: const TextStyle(fontWeight: FontWeight.w700))),
                Text(_jobs[i].pages > 1 ? '${_jobs[i].pages} pages' : '1 page', style: const TextStyle(color: kMuted, fontSize: 12)),
              ]),
              if (_jobs[i].state == 'reading') const Reading(text: 'Reading… · पढ़ रहे हैं'),
              if (_jobs[i].state == 'error') ...[
                Banner2(_jobs[i].msg ?? '', kind: 'short'),
                const Text('Take the photos of this bill again above · ऊपर से फिर फोटो लें', style: TextStyle(color: kMuted, fontSize: 12)),
              ],
              if (_jobs[i].state == 'saved') ...[
                BillCard(_jobs[i].bill!, onPickTotal: _jobs[i].bill!['adds_up'] == false ? (v) => _useTotal(_jobs[i], v) : null),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () async {
                      final j = _jobs[i];
                      final r = await openBillFix(context, j.billId!);
                      if (r != null && mounted) setState(() => j.bill = r);
                    },
                    child: const Text('✎ Fix items · सुधारें'),
                  ),
                ),
                Banner2('Saved ✓ · ${rows(_jobs[i].bill!['items']).length} items${admin ? ' added to the price list' : ' · बिल सेव हो गया'}', kind: 'ok'),
              ],
            ]),
          SectionCard(title: 'Recent bills · पिछले बिल (tap to view / fix)', children: [
            if (_recent.isEmpty) const Text('No bills yet', style: TextStyle(color: kMuted)),
            for (final b in _recent)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                onTap: () async {
                  await showBillById(context, '${b['id']}');
                  _loadRecent();
                },
                title: Row(children: [
                  Flexible(child: Text('${b['party_name'] ?? 'Bill'}', style: const TextStyle(fontWeight: FontWeight.w600))),
                  if (b['adds_up'] == false) const Padding(padding: EdgeInsets.only(left: 6), child: Pill('check total', bg: kShortL, fg: kShort)),
                ]),
                subtitle: Text('${admin ? '${App.outletName(b['outlet_id'] as String?)} · ' : ''}${b['bill_no'] != null ? 'Bill ${b['bill_no']} · ' : ''}'
                    '${fmtDate('${b['bill_date'] ?? b['date']}')}'),
                trailing: Text(b['total'] != null ? inr(b['total']) : '', style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
          ]),
        ])),
      ]),
    );
  }
}
