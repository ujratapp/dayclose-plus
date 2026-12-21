// =====================================================================
// Monthly P&L (profit & loss) — same steps, same sums and same saved
// data as the DayClose website (pl_inputs, pl_reports, admin_settings
// pl_extra:<month> / pl_report_extra:<month>), so either app can
// continue the other's work. Also: the system health card.
// =====================================================================
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'billspace.dart';
import 'cashbook_import.dart';
import 'private_pay.dart';
import 'config.dart';
import 'data.dart';
import 'stock.dart';
import 'stock_paste.dart';
import 'ui.dart';

/// One task per screen: s = data step, p = which card of that step, t = title, h = hint
const plPages = <({int s, int p, String t, String h})>[
  (s: 0, p: 0, t: 'Which month?', h: ''),
  (s: 1, p: 0, t: 'Upload the CashBook statement', h: 'Brings every wallet payment of the month into the outlets.'),
  (s: 2, p: 0, t: 'Stock sent between outlets', h: 'Paste the WhatsApp lists of goods sent, e.g. Kondhwa → Camp.'),
  (s: 2, p: 1, t: 'Days before the lists started', h: ''),
  (s: 3, p: 0, t: 'Opening and closing stock', h: ''),
  (s: 4, p: 0, t: 'Store bills (Khatri / Classic)', h: 'Check the Tally bills of the month are all there.'),
  (s: 5, p: 0, t: 'Paid from your own wallet', h: 'Only what is not entered in DayClose.'),
  (s: 5, p: 1, t: 'Vegetables — staff food part', h: ''),
  (s: 5, p: 2, t: "Camp's share of Kondhwa purchases", h: ''),
  (s: 6, p: 0, t: 'Taxes — QSR', h: ''),
  (s: 6, p: 1, t: 'Other costs paid outside DayClose', h: ''),
  (s: 7, p: 0, t: 'Store: sales and stock', h: ''),
  (s: 7, p: 1, t: 'Store: running costs', h: ''),
  (s: 7, p: 2, t: 'Store: taxes', h: ''),
  (s: 8, p: 0, t: 'Family money', h: ''),
  (s: 8, p: 1, t: 'Cash & bank at month end', h: ''),
  (s: 8, p: 2, t: 'Month-end checks', h: ''),
  (s: 9, p: 0, t: 'All done — make the report', h: 'One statement per outlet, the Store, and the family total.'),
];
const plSteps = ['Month', 'CashBook', 'Stock sent', 'Stock counts', 'Store bills', 'Your payments', 'Other costs', 'Store (Rajasthan)', 'Family & checks', 'Generate'];
const _plPurchase = ['vegetables', 'grocery', 'dairy & bakery', 'meat & frozen', 'disposables & packaging', 'supplier payment'];

String monthOf(String d) => '${d.substring(0, 8)}01';
String monthEnd(String m) {
  final x = DateTime.utc(int.parse(m.substring(0, 4)), int.parse(m.substring(5, 7)) + 1, 0);
  return '${x.year}-${'${x.month}'.padLeft(2, '0')}-${'${x.day}'.padLeft(2, '0')}';
}

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
String monthName(String m) => '${_months[int.parse(m.substring(5, 7)) - 1]} ${m.substring(0, 4)}';

List<Rec> plOutlets() => App.realOutlets;
bool isQsr(Rec? o) => RegExp('qsr', caseSensitive: false).hasMatch('${o?['code'] ?? ''}') || RegExp('qsr', caseSensitive: false).hasMatch('${o?['name'] ?? ''}');
bool isOneNo(Rec? o) => !isQsr(o) && RegExp(r'wrapstick|1\s*no', caseSensitive: false).hasMatch('${o?['name'] ?? ''}');
bool isCamp(Rec? o) => RegExp('camp', caseSensitive: false).hasMatch('${o?['name'] ?? ''}');
bool isKon(Rec? o) => RegExp('kondhwa', caseSensitive: false).hasMatch('${o?['name'] ?? ''}');
Rec? _first(bool Function(Rec) f) => plOutlets().where(f).firstOrNull;

Rec? outletForUjrat(String? name) {
  final s = '${name ?? ''}'.toLowerCase();
  if (RegExp('store|workshop').hasMatch(s)) return null;
  if (s.contains('camp')) return _first(isCamp);
  if (s.contains('kondhwa')) return _first(isKon);
  if (s.contains('qsr')) return _first(isQsr);
  if (RegExp(r'1\s*no|wrapstick').hasMatch(s)) return _first(isOneNo);
  return plOutlets().where((o) => '${o['name']}'.toLowerCase() == s).firstOrNull;
}

String agoText(dynamic ts) {
  if (ts == null || '$ts'.isEmpty) return 'never';
  final t = DateTime.tryParse('$ts');
  if (t == null) return 'never';
  final m = (DateTime.now().difference(t).inSeconds / 60).round();
  if (m < 2) return 'just now';
  if (m < 60) return '$m min ago';
  final h = (m / 60).round();
  if (h < 48) return '$h h ago';
  return '${(h / 24).round()} days ago';
}

Map<String, dynamic> plStoreSalary(List<Rec> rs0) {
  final by = <String, List<Rec>>{};
  for (final r in rs0) {
    (by['${r['staff_name']}'] ??= []).add(r);
  }
  double total = 0;
  var count = 0;
  final detail = <Map<String, dynamic>>[];
  by.forEach((name, rs) {
    final pay = rs[0]['paid'] != null ? n(rs[0]['paid']) : n(rs[0]['monthly_salary']);
    final md = rs.fold<double>(0, (a, r) => a + n(r['days']));
    for (final r in rs) {
      if (!RegExp('store|workshop', caseSensitive: false).hasMatch('${r['outlet']}')) continue;
      final share = md > 0 ? pay * n(r['days']) / md : pay / rs.length;
      total += share;
      count++;
      detail.add({'name': name, 'days': n(r['days']), 'amount': share, 'paid': rs[0]['paid'] != null});
    }
  });
  return {'total': total, 'count': count, 'detail': detail};
}

// =====================================================================
// SYSTEM HEALTH (admin home)
// =====================================================================
class HealthItem {
  final String name, st, text, fix;
  HealthItem(this.name, this.st, this.text, [this.fix = '']);
}

List<HealthItem>? _healthCache;
DateTime? _healthAt;

Future<List<HealthItem>> loadHealth({bool force = false}) async {
  if (!force && _healthCache != null && DateTime.now().difference(_healthAt!).inMinutes < 5) return _healthCache!;
  final list = <HealthItem>[];
  double age(dynamic ts) {
    final t = ts == null ? null : DateTime.tryParse('$ts');
    return t == null ? 1e9 : DateTime.now().difference(t).inSeconds / 3600;
  }

  Map h = {};
  try {
    h = (await supabase.rpc('system_health') as Map?) ?? {};
  } catch (_) {}
  final p = (h['pings'] as Map?) ?? {};
  try {
    final key = await restokkSavedKey();
    if (key.isNotEmpty) {
      final t = (await restokkCall('dayclose_sync_health', {'p_key': key}) as Map?) ?? {};
      final problem = RegExp('problem|not read|did not answer', caseSensitive: false).hasMatch('${t['status'] ?? ''}');
      final a = age(t['last_sync']);
      final s = '${t['status'] ?? ''}';
      list.add(HealthItem('Tally → Restockk', a > 6 || problem ? 'bad' : (a > 2 ? 'warn' : 'ok'),
          'Last sync ${agoText(t['last_sync'])}${problem ? ' · ${s.substring(0, math.min(120, s.length))}' : ''}',
          'Office computer: open Tally (real companies) and Restockk, then tap Sync.'));
    } else {
      list.add(HealthItem('Tally → Restockk', 'warn', 'Restokk link not set up', 'Stock tab → Restokk link setup.'));
    }
  } catch (e) {
    list.add(HealthItem('Tally → Restockk', 'bad', 'Could not check: ${niceError(e)}'));
  }
  final tm = ((p['thumb_machine'] as Map?)?['detail'] ?? (p['ujrat_feed'] as Map?)?['detail'] ?? {}) as Map;
  final ta = age(tm['etime_last_ok']);
  final te = '${tm['etime_last_error'] ?? ''}';
  list.add(HealthItem('Thumb machine → UJRAT', ta > 3 ? 'bad' : (ta > 1 ? 'warn' : 'ok'),
      'Last punches read ${agoText(tm['etime_last_ok'])}${te.isNotEmpty ? ' · ${te.substring(0, math.min(100, te.length))}' : ''}',
      'Check the machine has power and internet; eTimeOffice login in UJRAT settings.'));
  final fa = age((p['face_to_ujrat'] as Map?)?['last_ok']);
  list.add(HealthItem('Face punches → UJRAT', fa > 1 ? 'bad' : (fa > 0.4 ? 'warn' : 'ok'), 'Last read ${agoText((p['face_to_ujrat'] as Map?)?['last_ok'])}',
      'Usually fixes itself within 10 minutes.'));
  final ua = age((p['ujrat_feed'] as Map?)?['last_ok']);
  list.add(HealthItem('UJRAT salaries → DayClose', ua > 3 ? 'bad' : (ua > 1.5 ? 'warn' : 'ok'), 'Last update ${agoText((p['ujrat_feed'] as Map?)?['last_ok'])}',
      'Sent every hour by UJRAT.'));
  final pp = p['petpooja'] as Map?;
  final pa = age(pp?['last_ok']);
  final waiting = n(h['petpooja_waiting']).toInt();
  final ppErr = pp != null && pp['error'] != null && '${pp['last_error'] ?? ''}'.compareTo('${pp['last_ok'] ?? ''}') > 0 ? ' · ${pp['error']}' : '';
  list.add(HealthItem('Petpooja auto-match (laptop)', pp == null ? 'warn' : (pa > 30 || waiting > 0 ? 'bad' : (pa > 14 ? 'warn' : 'ok')),
      pp == null ? 'No contact yet since this check started' : 'Last contact ${agoText(pp['last_ok'])}${waiting > 0 ? ' · $waiting closed day(s) waiting for Petpooja' : ''}$ppErr',
      'Turn on the laptop with the Petpooja helper, or enter Petpooja sales in Match.'));
  final ca = age(h['cashbook_last']) / 24;
  list.add(HealthItem('CashBook wallet statement', ca > 40 ? 'warn' : 'ok', 'Last upload ${agoText(h['cashbook_last'])}',
      'Upload at month end (Wallet tab, or the P&L steps).'));
  _healthCache = list;
  _healthAt = DateTime.now();
  return list;
}

class HealthCard extends StatefulWidget {
  const HealthCard({super.key});
  @override
  State<HealthCard> createState() => _HealthCardState();
}

class _HealthCardState extends State<HealthCard> {
  List<HealthItem>? _list;
  bool _open = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    try {
      final l = await loadHealth(force: force);
      if (mounted) setState(() => _list = l);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    if (l == null) return const SizedBox.shrink();
    final bad = l.where((x) => x.st == 'bad').length, warn = l.where((x) => x.st == 'warn').length;
    final head = bad > 0 ? '$bad need attention' : (warn > 0 ? 'OK · $warn to watch' : 'All working ✓');
    Color dot(String st) => st == 'ok' ? kTeal : (st == 'warn' ? const Color(0xFFE0A100) : kShort);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Banner2('🩺 System health · $head ${_open ? '▴' : '▾'}', kind: bad > 0 ? 'short' : (warn > 0 ? 'note' : 'ok'), onTap: () => setState(() => _open = !_open)),
      if (_open)
        SectionCard(children: [
          for (final x in l)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(width: 10, height: 10, margin: const EdgeInsets.only(top: 5, right: 8), decoration: BoxDecoration(color: dot(x.st), shape: BoxShape.circle)),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(x.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(x.text, style: const TextStyle(color: kMuted, fontSize: 12)),
                    if (x.st != 'ok' && x.fix.isNotEmpty) Text(x.fix, style: const TextStyle(color: kShort, fontSize: 12)),
                  ]),
                ),
              ]),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
                onPressed: () async {
                  setState(() => _list = null);
                  await _load(force: true);
                },
                child: const Text('Check again')),
          ),
        ]),
    ]);
  }
}

// =====================================================================
// P&L STEPS
// =====================================================================
String _defaultPlMonth() {
  final today = todayIST();
  return int.parse(today.substring(8, 10)) <= 15 ? monthOf(addDays(monthOf(today), -1)) : monthOf(today);
}

void openPL(BuildContext context) => Navigator.push(context, MaterialPageRoute(builder: (_) => PLPage(month: _defaultPlMonth())));

class PLPage extends StatefulWidget {
  final String month;
  const PLPage({super.key, required this.month});
  @override
  State<PLPage> createState() => _PLPageState();
}

class _PLPageState extends State<PLPage> {
  late String _m = widget.month;
  int _page = 0;
  int get _step => plPages[_page].s;
  List<Rec>? _inputs;
  Map<String, dynamic>? _extra;
  final Map<String, TextEditingController> _pl = {}; // "outletId|key|label" -> field
  final Map<String, TextEditingController> _plx = {}; // pl_extra key -> field
  final Map<String, String> _plxSel = {}; // yes / no / partly
  Map<String, dynamic>? _stepData;
  String? _err;
  bool _busy = false, _loading = true;
  Map<String, int>? _cbLast;

  String get _to => monthEnd(_m);

  @override
  void initState() {
    super.initState();
    _loadStep();
  }

  @override
  void dispose() {
    for (final c in [..._pl.values, ..._plx.values]) {
      c.dispose();
    }
    super.dispose();
  }

  double? _val(String o, String key) {
    final r = (_inputs ?? []).where((x) => '${x['outlet_id']}' == o && x['key'] == key).firstOrNull;
    return r == null ? null : n(r['amount']);
  }

  Future<void> _put(String o, String key, String label, double amount) async {
    final row = {'month': _m, 'outlet_id': o, 'key': key, 'label': label, 'amount': amount, 'updated_at': DateTime.now().toUtc().toIso8601String()};
    await supabase.from('pl_inputs').upsert(row, onConflict: 'month,outlet_id,key');
    final i = _inputs!.indexWhere((x) => '${x['outlet_id']}' == o && x['key'] == key);
    if (i >= 0) {
      _inputs![i] = row;
    } else {
      _inputs!.add(row);
    }
  }

  Future<Map<String, dynamic>> _getExtra({bool force = false}) async {
    if (_extra == null || force) {
      final r = await supabase.from('admin_settings').select('value').eq('key', 'pl_extra:$_m').maybeSingle();
      try {
        _extra = Map<String, dynamic>.from(jsonDecode('${r?['value'] ?? '{}'}') as Map);
      } catch (_) {
        _extra = {};
      }
    }
    return _extra!;
  }

  Future<void> _saveInputs() async {
    if (_plx.isNotEmpty || _plxSel.isNotEmpty) {
      final x = await _getExtra();
      _plx.forEach((k, c) {
        final t = c.text.trim();
        if (t.isEmpty) {
          x.remove(k);
        } else {
          x[k] = n(t);
        }
      });
      _plxSel.forEach((k, v) => x[k] = v);
      try {
        await supabase.from('admin_settings').upsert({'key': 'pl_extra:$_m', 'value': jsonEncode(x)});
      } catch (e) {
        fail(e);
      }
    }
    for (final e in _pl.entries) {
      final parts = e.key.split('|');
      final t = e.value.text.trim();
      if (t.isEmpty && _val(parts[0], parts[1]) == null) continue;
      try {
        await _put(parts[0], parts[1], parts.sublist(2).join('|'), t.isEmpty ? 0 : n(t));
      } catch (er) {
        fail(er);
      }
    }
  }

  Future<void> _go(int page) async {
    if (_busy) return;
    setState(() => _busy = true);
    await _saveInputs();
    _page = page.clamp(0, plPages.length - 1);
    _busy = false;
    await _loadStep();
  }

  Future<void> _loadStep() async {
    for (final c in [..._pl.values, ..._plx.values]) {
      c.dispose();
    }
    _pl.clear();
    _plx.clear();
    _plxSel.clear();
    setState(() {
      _loading = true;
      _err = null;
    });
    try {
      _inputs ??= rows(await supabase.from('pl_inputs').select().eq('month', _m));
      final d = <String, dynamic>{};
      final os = plOutlets();
      final parties = {for (final o in os) if ('${o['restokk_party'] ?? ''}'.isNotEmpty) '${o['restokk_party']}'}.toList();
      switch (_step) {
        case 1:
          final last = rows(await supabase.from('cashbook_events').select('received_at').order('received_at', ascending: false).limit(1));
          d['last'] = last.isEmpty ? null : last[0]['received_at'];
        case 2:
          d['tr'] = rows(await supabase.from('stock_transfers').select().gte('date', _m).lte('date', _to).order('date'));
        case 3:
          d['cs'] = rows(await supabase.from('stock_counts').select().inFilter('count_date', [_m, addDays(_m, -1), _to]));
        case 4:
          try {
            final key = await restokkSavedKey();
            if (key.isNotEmpty && parties.isNotEmpty) {
              d['inv'] = rows(await restokkCall('dayclose_invoices', {'p_key': key, 'p_parties': parties, 'p_from': _m, 'p_to': _to}));
            }
            if (key.isNotEmpty) {
              final t = (await restokkCall('dayclose_sync_health', {'p_key': key}) as Map?) ?? {};
              var s = 'Tally bills in Restockk up to ${t['last_bill'] != null ? fmtDate('${t['last_bill']}') : '—'} · last sync ${agoText(t['last_sync'])}';
              if (t['last_bill'] != null && '${t['last_bill']}'.compareTo(_to) < 0) s += ' — NOT complete for this month yet: sync Tally first.';
              d['sync'] = s;
            }
          } catch (e) {
            d['err'] = niceError(e);
          }
        case 7:
          await _getExtra();
          try {
            final key = await restokkSavedKey();
            if (key.isNotEmpty) d['st'] = await restokkCall('dayclose_store_month', {'p_key': key, 'p_from': _m, 'p_to': _to, 'p_own': parties});
          } catch (e) {
            d['err'] = niceError(e);
          }
          d['sal'] = plStoreSalary(rows(await supabase.from('ujrat_salaries').select().eq('month', _m)));
        case 8:
          await _getExtra();
      }
      _stepData = d;
    } catch (e) {
      _err = niceError(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  // ---- field helpers
  Widget _money(String o, String key, String label, {String? title}) {
    final id = '$o|$key|$label';
    final c = _pl[id] ??= TextEditingController(text: _val(o, key) == null ? '' : qtyText(_val(o, key)));
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: title, hintText: '0', border: const OutlineInputBorder(), prefixText: '₹ '),
      ),
    );
  }

  Widget _fx(String k, String label) {
    final x = _extra ?? {};
    final c = _plx[k] ??= TextEditingController(text: x[k] == null ? '' : qtyText(x[k]));
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: TextField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label, hintText: '0', border: const OutlineInputBorder(), prefixText: '₹ '),
      ),
    );
  }

  Widget _yn(String k, String q) {
    final cur = _plxSel[k] ?? '${(_extra ?? {})[k] ?? ''}';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(q, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Wrap(spacing: 6, children: [
          for (final (v, l) in const [('yes', 'Yes'), ('no', 'No'), ('partly', 'Partly')])
            ChoiceChip(label: Text(l), selected: cur == v, onSelected: (_) => setState(() => _plxSel[k] = cur == v ? '' : v)),
        ]),
      ]),
    );
  }

  Widget _small(String t, {Color? color}) => Padding(padding: const EdgeInsets.only(top: 6), child: Text(t, style: TextStyle(fontSize: 12, color: color ?? kMuted)));

  Widget _table(List<String> head, List<List<String>> body) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 34,
          dataRowMinHeight: 34,
          dataRowMaxHeight: 52,
          horizontalMargin: 6,
          columnSpacing: 16,
          columns: [for (final h in head) DataColumn(label: Text(h, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)))],
          rows: [for (final r in body) DataRow(cells: [for (final c in r) DataCell(Text(c, style: const TextStyle(fontSize: 13)))])],
        ),
      );

  Future<void> _pickMonth() async {
    final cur = DateTime.parse(_m);
    final d = await showDatePicker(
        context: context, initialDate: cur, firstDate: DateTime(2024), lastDate: DateTime(2035), helpText: 'Pick any day in the month', initialDatePickerMode: DatePickerMode.year);
    if (d == null) return;
    _m = '${d.year}-${'${d.month}'.padLeft(2, '0')}-01';
    _inputs = null;
    _extra = null;
    _loadStep();
  }

  Future<void> _otherAdd(Rec o) async {
    await showForm(context,
        title: 'Other cost · ${o['name']}',
        fields: [
          FF('label', 'What (rent, electricity, gas, equipment…)'),
          FF('amt', 'Amount for the month (₹)', type: 'number'),
          FF('eq', 'This is equipment (fryer, utensils…), not a running cost', type: 'check', value: false),
        ],
        onSave: (v) async {
          final l = '${v['label'] ?? ''}'.trim();
          if (l.isEmpty) throw Exception('Write what it is');
          await _put('${o['id']}', '${v['eq'] == true ? 'equip:' : 'other:'}$l', l, n(v['amt']));
        });
    if (mounted) setState(() {});
  }

  Future<void> _otherDel(String o, String k) async {
    try {
      await supabase.from('pl_inputs').delete().eq('month', _m).eq('outlet_id', o).eq('key', k);
      _inputs!.removeWhere((x) => '${x['outlet_id']}' == o && x['key'] == k);
      setState(() {});
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _generate() async {
    setState(() => _busy = true);
    toast('Working out the P&L…', ms: 8000);
    try {
      await _saveInputs();
      final r = await plCompute(_m);
      await savePlReport(r);
      if (mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => PLReportPage(r: r)));
    } catch (e) {
      fail(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  List<Widget> _cards() {
    final os = plOutlets();
    final d = _stepData ?? {};
    switch (_step) {
      case 0:
        return [
          SectionCard(children: [
            OutlinedButton.icon(onPressed: _pickMonth, icon: const Icon(Icons.calendar_month), label: Text(monthName(_m))),
            _small('Do this after the month ends (on the 1st or later), when the closing stock is counted. You can come back to any step; what you type is saved.'),
          ]),
        ];
      case 1:
        return [
          SectionCard(children: [
            const Text('Download the "Consolidated Company Account Statement" Excel for the whole month from CashBook and upload it. This brings every wallet payment into the outlets\' days.',
                style: TextStyle(fontSize: 13)),
            _small('Last upload: ${d['last'] == null ? 'never' : agoText(d['last'])}'),
            const SizedBox(height: 8),
            FilledButton(
                onPressed: _busy
                    ? null
                    : () async {
                        setState(() => _busy = true);
                        try {
                          final r = await importCashbookFile(progress: (m) => toast(m));
                          if (r != null) _cbLast = r;
                        } catch (e) {
                          fail(e);
                        }
                        setState(() => _busy = false);
                        _loadStep();
                      },
                child: const Text('Upload CashBook file (Excel)')),
            if (_cbLast != null)
              _small('Just uploaded: ${_cbLast!['added'] ?? 0} added, ${_cbLast!['matched'] ?? 0} matched, ${_cbLast!['seen_before'] ?? 0} already there'
                  '${(_cbLast!['to_check'] ?? 0) > 0 ? ', ${_cbLast!['to_check']} to check in the Wallet tab' : ''}', color: kInk),
          ]),
        ];
      case 2:
        final tr = (d['tr'] as List<Rec>?) ?? [];
        final sum = tr.fold<double>(0, (a, x) => a + n(x['total_value']));
        final kon = os.where(isKon).firstOrNull ?? (os.isNotEmpty ? os[0] : null);
        return [
          SectionCard(children: [
            const Text('Paste the WhatsApp lists of goods sent (e.g. Kondhwa → Camp). Any date in the month.', style: TextStyle(fontSize: 13)),
            if (tr.isEmpty) _small('None this month'),
            for (final x in tr)
              KV('${App.outletName(x['from_outlet'] as String?)} → ${App.outletName(x['to_outlet'] as String?)} · ${fmtDate('${x['date']}')}'
                  ' · ${(x['lines'] as List? ?? []).length} items${n(x['unpriced']) > 0 ? ' · ${n(x['unpriced']).toInt()} without price' : ''}', inr(x['total_value'] ?? 0)),
            if (tr.isNotEmpty) KV('Total moved', inr(sum), bold: true),
            const SizedBox(height: 8),
            FilledButton(
                onPressed: () async {
                  await newStockTransfer(context);
                  _loadStep();
                },
                child: const Text('📋 Paste a stock-sent list')),
          ]),
          if (kon != null)
            SectionCard(children: [
              const Text('If goods moved from Kondhwa to Camp without notes, Camp + Kondhwa purchases up to this day are added together and shared by each outlet\'s sales. Leave empty if every movement is pasted above.',
                  style: TextStyle(fontSize: 13)),
              _money('${kon['id']}', 'pool_until', 'Pool Camp + Kondhwa purchases up to day', title: 'Share purchases by sales up to day (1–31)'),
            ]),
        ];
      case 3:
        final cs = (d['cs'] as List<Rec>?) ?? [];
        final prev = addDays(_m, -1);
        Rec? cnt(Rec o, String d1, String d2) =>
            cs.where((c) => '${c['outlet_id']}' == '${o['id']}' && (c['count_date'] == d1 || c['count_date'] == d2)).firstOrNull;
        Widget cell(Rec o, Rec? c, String date) => OutlinedButton(
            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8)),
            onPressed: () async {
              await openCount(context, '${o['id']}', date);
              _loadStep();
            },
            child: Text(c == null ? 'Not counted · open' : '${inr(c['total_value'] ?? 0)} · ${c['status']}${n(c['unpriced']) > 0 ? ' · ${n(c['unpriced']).toInt()} no price' : ''}',
                style: const TextStyle(fontSize: 12)));
        return [
          SectionCard(children: [
            Text('Opening = count on ${fmtDate(_m)} (or the night before). Closing = count on ${fmtDate(_to)}. Open a count to paste the WhatsApp list. No count = zero stock.',
                style: const TextStyle(fontSize: 13)),
            for (final o in os)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text('${o['name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                  Row(children: [
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_small('Opening'), () {
                      final a = cnt(o, _m, prev);
                      return cell(o, a, '${a?['count_date'] ?? _m}');
                    }()])),
                    const SizedBox(width: 8),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_small('Closing'), cell(o, cnt(o, _to, _to), _to)])),
                  ]),
                ]),
              ),
          ]),
        ];
      case 4:
        final inv = (d['inv'] as List<Rec>?) ?? [];
        return [
          SectionCard(children: [
            if (d['sync'] != null) _small('${d['sync']}'),
            if (d['err'] != null) Banner2('${d['err']}', kind: 'short'),
            _table(['Outlet', 'Tally party', 'Bills', 'Amount'], [
              for (final o in os)
                () {
                  final mine = inv.where((r) => r['party'] == o['restokk_party']).toList();
                  final amt = mine.fold<double>(0, (a, r) => a + n(r['debit']) - n(r['credit']));
                  return ['${o['name']}', '${o['restokk_party'] ?? '— not linked'}', '${mine.length}', inr(amt)];
                }(),
            ]),
            _small('Counted as paid in cash on the bill date. Disposables are billed here by use. Which Tally party belongs to which outlet: Stock tab → Restokk link.'),
          ]),
        ];
      case 5:
        final q = os.where(isQsr).firstOrNull, one = os.where(isOneNo).firstOrNull, camp = os.where(isCamp).firstOrNull;
        return [
          SectionCard(children: [
            if (q != null) _money('${q['id']}', 'owner:Eggs and milk', 'Eggs and milk (paid by owner)', title: 'Eggs + milk for shakes — QSR only'),
            if (q != null || one != null) ...[
              _money('${(q ?? one)!['id']}', 'ration_total', 'Staff ration (QSR + 1 No.)', title: 'Staff ration goods — QSR + 1 No. together'),
              _small('Split between QSR and 1 No. by number of staff (days worked from UJRAT).'),
            ],
          ]),
          SectionCard(children: [
            _small('Enter the staff-food part you worked out for each outlet. If the vegetable bill is NOT entered in DayClose, also enter the shop (raw material) part.'),
            for (final o in [q, one].whereType<Rec>()) ...[
              _money('${o['id']}', 'veg_staff', 'Vegetables — staff food part', title: '${o['name']} · staff food part'),
              _money('${o['id']}', 'veg_shop', 'Vegetables — raw material (paid outside DayClose)', title: '${o['name']} · raw material, only if not in DayClose'),
            ],
          ]),
          SectionCard(children: [
            _small('Camp / Kondhwa shared items (buns etc. paid by Kondhwa for Camp): enter Camp\'s share; it moves from Kondhwa to Camp.'),
            if (camp != null) _money('${camp['id']}', 'shift_in', 'Camp share of Kondhwa purchases', title: 'Camp\'s share of Kondhwa\'s purchases'),
          ]),
        ];
      case 6:
        final qx = os.where(isQsr).firstOrNull;
        List<Rec> others(Rec o) =>
            (_inputs ?? []).where((x) => '${x['outlet_id']}' == '${o['id']}' && ('${x['key']}'.startsWith('other:') || '${x['key']}'.startsWith('equip:'))).toList();
        return [
          qx == null
              ? SectionCard(children: [_small('No QSR outlet.')])
              : SectionCard(children: [
              _money('${qx['id']}', 'tax', 'Taxes', title: 'Taxes'),
              _small('Total taxes for QSR this month, entered by you. Leave empty if none.'),
            ]),
          SectionCard(children: [
            _small('Rent, electricity bill, gas, Petpooja subscription, internet, transport — only if NOT already entered in DayClose. Equipment is shown separately, not as food cost.'),
            for (final o in os) ...[
              Padding(padding: const EdgeInsets.only(top: 10), child: Text('${o['name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
              for (final x in others(o))
                Row(children: [
                  Expanded(child: Text('${x['label']}${'${x['key']}'.startsWith('equip:') ? ' (equipment)' : ''}')),
                  Text(inr(x['amount'])),
                  IconButton(onPressed: () => _otherDel('${o['id']}', '${x['key']}'), icon: const Icon(Icons.close, size: 18)),
                ]),
              Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: () => _otherAdd(o), child: const Text('+ Add cost'))),
            ],
          ]),
        ];
      case 7:
        final st = d['st'] as Map?;
        final sal = (d['sal'] as Map?) ?? {'total': 0, 'count': 0};
        final firms = ((st?['firms'] as List?) ?? []).cast<Map>();
        final ws = st?['workshop'] as Map?;
        return [
          SectionCard(children: [
            if (d['err'] != null) Banner2('${d['err']}', kind: 'short'),
            const Text('Sales from Tally (real companies), automatic:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            firms.isEmpty
                ? _small('No data')
                : _table(['Firm', 'To own outlets', 'To franchisees', 'Bills up to'], [
                    for (final f in firms) ['${f['firm']}', inr(f['sales_own']), inr(f['sales_franchise']), f['last_bill'] == null ? '—' : fmtDate('${f['last_bill']}')],
                  ]),
            _small('Store staff salaries from UJRAT (Store & Workshop): ${inr(n(sal['total']).round())} (${sal['count']} staff).'),
            const SizedBox(height: 12),
            const Text('From the Tally books / your CA, for the whole Store:', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
            _fx('store_open', 'Opening stock of the Store'),
            _fx('store_purchase', 'Purchases this month — for resale + raw material'),
            _fx('store_close', 'Closing stock of the Store'),
            _fx('store_other_income', 'Other income of the Store'),
          ]),
          SectionCard(children: [
            _small('Only if not already in the Store\'s purchases.'),
            _fx('store_freight', 'Freight / transport / bus charges'),
            _fx('store_rent', 'Rent'),
            _fx('store_power', 'Electricity / gas / water'),
            _fx('store_wages_extra', 'Wages paid outside UJRAT'),
            _fx('store_other_exp', 'Other Store expenses'),
            _fx('store_equip', 'Equipment bought for the Store (not a running cost)'),
          ]),
          SectionCard(children: [
            _small('Entered by you, before the report.'),
            _fx('tax_khatri', 'Taxes — Khatri Trading Company'),
            _fx('tax_classic', 'Taxes — Classic Food'),
            _small(ws?['in_use'] == true
                ? 'Workshop: materials bought ${inr(ws!['materials_bought'])}, products sent ${inr(ws['products_sent'])} (from Restockk)'
                : 'Workshop: not recorded in Restockk yet — its raw material and labour are inside the Store figures.'),
          ]),
        ];
      case 8:
        return [
          SectionCard(children: [
            _fx('drawings', 'Money taken out by the family this month'),
            _small('Shown separately: it does not reduce any outlet\'s profit.'),
          ]),
          SectionCard(children: [
            _fx('bank_store', 'Store bank accounts — Khatri + Classic'),
            _fx('bank_raj', 'QSR + 1 No. bank accounts'),
            _fx('bank_pune', 'Camp + Kondhwa bank accounts'),
            _fx('cash_other', 'Cash kept outside DayClose'),
            _small('Outlets\' cash in hand and wallets are taken from DayClose automatically.'),
          ]),
          SectionCard(children: [
            _yn('chk_parchi', 'Vegetable seller gave separate parchis (staff food / each outlet)?'),
            _yn('chk_tagged', 'Every payment from your own wallet tagged to an outlet or the Store in CashBook?'),
            _yn('chk_stock', 'Stock counted on the last night at all places (incl. the Store)?'),
            _yn('chk_staff', 'Every staff member listed in UJRAT at the place they actually work?'),
            _yn('chk_drawings', 'Family withdrawals kept out of outlet expenses?'),
            _yn('chk_ca', 'CA cleared the Store ↔ QSR / 1 No. balances with a journal entry (every quarter)?'),
            _small('Any "No" is printed on the report, so you know which figures are less exact.'),
          ]),
        ];
      default:
        return [
          SectionCard(children: [
            Text('Makes one statement for each outlet and one for the Store for ${monthName(_m)}, plus the family total (Store + all outlets) and cash at month end.',
                style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: _busy ? null : _generate,
                child: const Text('📊 Generate full report', style: TextStyle(fontSize: 17))),
          ]),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _saveInputs();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Profit & Loss · ${monthName(_m)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            Text('Step ${_page + 1} of ${plPages.length}', style: const TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
          ]),
          toolbarHeight: 64,
        ),
        body: ListView(padding: const EdgeInsets.all(12), children: [
          narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(value: (_page + 1) / plPages.length, minHeight: 6, backgroundColor: kLine, color: kTeal),
            ),
            const SizedBox(height: 14),
            Text(plPages[_page].t, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            if (plPages[_page].h.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(plPages[_page].h, style: const TextStyle(color: kMuted))),
            const SizedBox(height: 8),
            if (_err != null) Banner2(_err!, kind: 'short'),
            if (_loading)
              const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
            else
              () {
                final c = _cards();
                return c.isEmpty ? const SizedBox.shrink() : c[plPages[_page].p < c.length ? plPages[_page].p : 0];
              }(),
            const SizedBox(height: 16),
            Row(children: [
              Expanded(
                  child: _page > 0
                      ? OutlinedButton(
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          onPressed: _busy ? null : () => _go(_page - 1),
                          child: const Text('← Back'))
                      : const SizedBox.shrink()),
              const SizedBox(width: 10),
              Expanded(
                  child: _page < plPages.length - 1
                      ? FilledButton(
                          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                          onPressed: _busy ? null : () => _go(_page + 1),
                          child: Text(_page == plPages.length - 2 ? 'Finish →' : 'Next →'))
                      : const SizedBox.shrink()),
            ]),
            const SizedBox(height: 18),
            Center(
              child: DropdownButton<int>(
                value: _page,
                hint: const Text('Go to step'),
                items: [for (var i = 0; i < plPages.length; i++) DropdownMenuItem(value: i, child: Text('Go to ${i + 1}. ${plPages[i].t}', style: const TextStyle(fontSize: 13)))],
                onChanged: _busy ? null : (v) => v == null ? null : _go(v),
              ),
            ),
          ])),
        ]),
      ),
    );
  }
}

/// Stock-sent paste, reachable from the P&L steps.
Future<void> newStockTransfer(BuildContext context) async {
  final outlets = plOutlets();
  final kon = outlets.where(isKon).firstOrNull, camp = outlets.where(isCamp).firstOrNull;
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
  if (!ok || got == null || !context.mounted) return;
  await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => StockPastePage(
      outletId: '${got!['from']}', toOutlet: '${got!['to']}', date: '${got!['date']}', note: '${got!['note'] ?? ''}')));
}

// =====================================================================
// THE CALCULATION (same as the website's plCompute)
// =====================================================================
Future<Map<String, dynamic>> plCompute(String m) async {
  final to = monthEnd(m), prev = addDays(m, -1);
  final os = plOutlets();
  final q0 = await Future.wait<dynamic>([
    supabase.from('day_summary').select().gte('date', m).lte('date', to).limit(5000),
    supabase.from('entries').select('date,outlet_id,kind,sub,mode,label,amount,category_id').gte('date', m).lte('date', to).limit(50000),
    supabase.from('stock_counts').select().inFilter('count_date', [prev, m, to]),
    supabase.from('stock_transfers').select().gte('date', m).lte('date', to),
    supabase.from('ujrat_salaries').select().eq('month', m),
    supabase.from('pl_inputs').select().eq('month', m),
  ]);
  final dq = rows(q0[0]), eq = rows(q0[1]), cq = rows(q0[2]), tq = rows(q0[3]), sq = rows(q0[4]), iq = rows(q0[5]);
  for (final c in cq) {
    if (c['status'] != 'locked') {
      try {
        final v = await supabase.rpc('value_count', params: {'p_count': c['id']});
        if (v is Map) c.addAll(Map<String, dynamic>.from(v));
      } catch (_) {}
    }
  }
  var inv = <Rec>[];
  final parties = {for (final o in os) if ('${o['restokk_party'] ?? ''}'.isNotEmpty) '${o['restokk_party']}'}.toList();
  var invNote = '';
  final key = await restokkSavedKey();
  try {
    if (key.isNotEmpty && parties.isNotEmpty) inv = rows(await restokkCall('dayclose_invoices', {'p_key': key, 'p_parties': parties, 'p_from': m, 'p_to': to}));
  } catch (e) {
    invNote = 'Store bills could not be read: ${niceError(e)}';
  }
  double inp(String o, String k) => n(iq.where((x) => '${x['outlet_id']}' == o && x['key'] == k).firstOrNull?['amount']);
  String catName(dynamic id) => '${App.cat(id as String?)?['name'] ?? 'Other'}';
  bool isPurchase(Rec e) => e['kind'] == 'expense' && _plPurchase.contains(catName(e['category_id']).trim().toLowerCase());
  double invAmt(Rec r) => n(r['debit']) - n(r['credit']);

  // salaries: each person's month salary shared by days worked at each outlet
  final sal = <String, double>{};
  final salDetail = <String, List<Map<String, dynamic>>>{};
  final byStaff = <String, List<Rec>>{};
  for (final r in sq) {
    (byStaff['${r['staff_name']}'] ??= []).add(r);
  }
  byStaff.forEach((name, rs) {
    final total = rs[0]['paid'] != null ? n(rs[0]['paid']) : n(rs[0]['monthly_salary']);
    final md = rs.fold<double>(0, (a, r) => a + n(r['days']));
    for (final r in rs) {
      final o = outletForUjrat('${r['outlet']}');
      if (o == null) continue;
      final share = md > 0 ? total * n(r['days']) / md : total / rs.length;
      final id = '${o['id']}';
      sal[id] = (sal[id] ?? 0) + share;
      (salDetail[id] ??= []).add({'name': name, 'days': n(r['days']), 'amount': share, 'paid': rs[0]['paid'] != null});
    }
  });
  double staffDays(Rec o) {
    final l = salDetail['${o['id']}'] ?? [];
    final s = l.fold<double>(0, (a, x) => a + n(x['days']));
    return s > 0 ? s : l.length.toDouble();
  }

  final res = <String, Map<String, dynamic>>{};
  for (final o in os) {
    final id = '${o['id']}';
    final days = dq.where((d) => '${d['outlet_id']}' == id).toList();
    final ents = eq.where((e) => '${e['outlet_id']}' == id).toList();
    final sales = days.where((d) => d['petpooja_sales'] != null).fold<double>(0, (a, d) => a + n(d['petpooja_sales']));
    final missing = days.where((d) => d['petpooja_sales'] == null && n(d['expected_sales']) > 0).toList();
    final salesEst = missing.fold<double>(0, (a, d) => a + n(d['expected_sales']));
    final otherIncome = ents.where((e) => e['kind'] == 'sale' && e['sub'] == 'other').fold<double>(0, (a, e) => a + n(e['amount']));
    final open = cq.where((c) => '${c['outlet_id']}' == id && (c['count_date'] == m || c['count_date'] == prev)).firstOrNull;
    final close = cq.where((c) => '${c['outlet_id']}' == id && c['count_date'] == to).firstOrNull;
    final myInv = inv.where((r) => r['party'] != null && r['party'] == o['restokk_party']).toList();
    final expByCat = <String, double>{};
    // salary / advance paid from the outlet's cash or wallet: UJRAT already counts the salary
    bool isSalaryPay(Rec e) =>
        RegExp('staff salary', caseSensitive: false).hasMatch(catName(e['category_id'])) ||
        RegExp(r'sel+ery|salary|advance', caseSensitive: false).hasMatch('${e['label'] ?? ''}');
    final salPaidHere = ents.where((e) => e['kind'] == 'expense' && isSalaryPay(e)).fold<double>(0, (a, e) => a + n(e['amount']));
    for (final e in ents.where((e) => e['kind'] == 'expense' && !isPurchase(e) && !isSalaryPay(e))) {
      expByCat[catName(e['category_id'])] = (expByCat[catName(e['category_id'])] ?? 0) + n(e['amount']);
    }
    res[id] = {
      'o': {'id': id, 'name': o['name'], 'restokk_party': o['restokk_party']},
      'sales': sales, 'salesEst': salesEst, 'missingSales': missing.length, 'closedDays': days.length, 'otherIncome': otherIncome,
      'open': n(open?['total_value']), 'openCount': open != null, 'openUnpriced': n(open?['unpriced']),
      'close': n(close?['total_value']), 'closeCount': close != null, 'closeUnpriced': n(close?['unpriced']),
      'storeBills': myInv.fold<double>(0, (a, r) => a + invAmt(r)), 'storeBillCount': myInv.length,
      'localBuy': ents.where(isPurchase).fold<double>(0, (a, e) => a + n(e['amount'])),
      'tIn': tq.where((t) => '${t['to_outlet']}' == id).fold<double>(0, (a, t) => a + n(t['total_value'])),
      'tOut': tq.where((t) => '${t['from_outlet']}' == id).fold<double>(0, (a, t) => a + n(t['total_value'])),
      'owner': <Map<String, dynamic>>[], 'expByCat': expByCat, 'salPaidHere': salPaidHere,
      'comp': ents.where((e) => e['kind'] == 'adjustment' && e['sub'] == 'complimentary').fold<double>(0, (a, e) => a + n(e['amount'])),
      'short': days.where((d) => n(d['difference']) > 0).fold<double>(0, (a, d) => a + n(d['difference'])),
      'excess': days.where((d) => n(d['difference']) < 0).fold<double>(0, (a, d) => a - n(d['difference'])),
      'others': [for (final x in iq.where((x) => '${x['outlet_id']}' == id && '${x['key']}'.startsWith('other:'))) {'label': x['label'], 'amount': n(x['amount'])}],
      'equip': [for (final x in iq.where((x) => '${x['outlet_id']}' == id && '${x['key']}'.startsWith('equip:'))) {'label': x['label'], 'amount': n(x['amount'])}],
      'salary': sal[id] ?? 0.0, 'salDetail': salDetail[id] ?? <Map<String, dynamic>>[], 'gst': 0, 'shift': 0.0,
    };
  }
  final q = os.where(isQsr).firstOrNull, one = os.where(isOneNo).firstOrNull, camp = os.where(isCamp).firstOrNull, kon = os.where(isKon).firstOrNull;
  List<Map<String, dynamic>> owner(Rec o) => res['${o['id']}']!['owner'] as List<Map<String, dynamic>>;
  if (q != null) {
    final eg = inp('${q['id']}', 'owner:Eggs and milk');
    if (eg != 0) owner(q).add({'label': 'Eggs + milk (paid by owner)', 'amount': eg});
  }
  final ration = q != null ? inp('${q['id']}', 'ration_total') : (one != null ? inp('${one['id']}', 'ration_total') : 0.0);
  if (ration != 0 && (q != null || one != null)) {
    final dq_ = q != null ? staffDays(q) : 0.0, d1 = one != null ? staffDays(one) : 0.0;
    final tot = (dq_ + d1) == 0 ? 1.0 : dq_ + d1;
    if (q != null) owner(q).add({'label': 'Staff ration (share by staff: ${(dq_ / tot * 100).round()}%)', 'amount': ration * dq_ / tot});
    if (one != null) owner(one).add({'label': 'Staff ration (share by staff: ${(d1 / tot * 100).round()}%)', 'amount': ration * d1 / tot});
  }
  for (final o in os) {
    final r = res['${o['id']}']!;
    r['vegStaff'] = inp('${o['id']}', 'veg_staff');
    final shop = inp('${o['id']}', 'veg_shop');
    if (shop != 0) owner(o).add({'label': 'Vegetables — raw material (paid outside DayClose)', 'amount': shop});
  }
  if (camp != null && kon != null) {
    final s = inp('${camp['id']}', 'shift_in');
    if (s != 0) {
      res['${camp['id']}']!['shift'] = n(res['${camp['id']}']!['shift']) + s;
      res['${kon['id']}']!['shift'] = n(res['${kon['id']}']!['shift']) - s;
    }
  }
  final poolDay = n(iq.where((x) => x['key'] == 'pool_until').firstOrNull?['amount']).toInt();
  if (camp != null && kon != null && poolDay > 0) {
    final until = '${m.substring(0, 8)}${'${math.min(poolDay, int.parse(to.substring(8)))}'.padLeft(2, '0')}';
    double buy(Rec o) =>
        eq.where((e) => '${e['outlet_id']}' == '${o['id']}' && '${e['date']}'.compareTo(until) <= 0 && isPurchase(e)).fold<double>(0, (a, e) => a + n(e['amount'])) +
        inv.where((r) => r['party'] != null && r['party'] == o['restokk_party'] && '${r['date']}'.compareTo(until) <= 0).fold<double>(0, (a, r) => a + invAmt(r));
    double sale(Rec o) => dq
        .where((d) => '${d['outlet_id']}' == '${o['id']}' && '${d['date']}'.compareTo(until) <= 0)
        .fold<double>(0, (a, d) => a + n(d['petpooja_sales'] ?? d['expected_sales'] ?? 0));
    final pool = buy(camp) + buy(kon), sc = sale(camp), sk = sale(kon);
    if (sc + sk > 0) {
      final adj = pool * sc / (sc + sk) - buy(camp);
      res['${camp['id']}']!['shift'] = n(res['${camp['id']}']!['shift']) + adj;
      res['${kon['id']}']!['shift'] = n(res['${kon['id']}']!['shift']) - adj;
      final note = '1–$poolDay: Camp + Kondhwa purchases ${inr(pool)} shared by sales (Camp ${(sc / (sc + sk) * 100).round()}%)';
      res['${camp['id']}']!['poolNote'] = note;
      res['${kon['id']}']!['poolNote'] = note;
    }
  }
  // 🔒 private payments from the owner's admin wallet
  final priv = await privList(m);
  for (final x in priv) {
    final r = res['${x['place']}'];
    if (r == null) continue;
    if (x['kind'] == 'expense') (r['others'] as List).add({'label': '🔒 ${x['label']}', 'amount': n(x['amount'])});
    if (x['kind'] == 'equipment') (r['equip'] as List).add({'label': '🔒 ${x['label']}', 'amount': n(x['amount'])});
  }
  final privAdv = priv.where((x) => x['kind'] == 'advance').fold<double>(0, (a, x) => a + n(x['amount']));
  for (final r in res.values) {
    double sumL(String k) => (r[k] as List).fold<double>(0, (a, x) => a + n((x as Map)['amount']));
    r['ownerTotal'] = sumL('owner');
    r['vegStaff'] = n(r['vegStaff']);
    r['purchases'] = n(r['storeBills']) + n(r['localBuy']) + n(r['ownerTotal']) + n(r['tIn']) - n(r['tOut']) + n(r['shift']) - n(r['vegStaff']);
    r['cogs'] = n(r['open']) + n(r['purchases']) - n(r['close']);
    r['income'] = n(r['sales']) + n(r['otherIncome']);
    r['gross'] = n(r['income']) - n(r['cogs']);
    r['expTotal'] = (r['expByCat'] as Map<String, double>).values.fold<double>(0, (a, x) => a + x);
    r['othersTotal'] = sumL('others');
    r['tax'] = n(iq.where((x) => '${x['outlet_id']}' == '${(r['o'] as Map)['id']}' && x['key'] == 'tax').firstOrNull?['amount']);
    r['net'] = n(r['gross']) - n(r['expTotal']) - n(r['vegStaff']) - n(r['salary']) - n(r['tax']) - n(r['othersTotal']) - n(r['short']) + n(r['excess']);
    r['equipTotal'] = sumL('equip');
  }
  // ---- Store (Rajasthan)
  final xq = await supabase.from('admin_settings').select('value').eq('key', 'pl_extra:$m').maybeSingle();
  Map x = {};
  try {
    x = jsonDecode('${xq?['value'] ?? '{}'}') as Map;
  } catch (_) {}
  Map? st;
  var stNote = '';
  try {
    if (key.isNotEmpty) st = await restokkCall('dayclose_store_month', {'p_key': key, 'p_from': m, 'p_to': to, 'p_own': parties}) as Map?;
  } catch (e) {
    stNote = 'Store sales could not be read: ${niceError(e)}';
  }
  final stSal = plStoreSalary(sq);
  double n0(String k) => n(x[k]);
  final firms = ((st?['firms'] as List?) ?? []).map((f) => Map<String, dynamic>.from(f as Map)).toList();
  final store = <String, dynamic>{
    'firms': firms,
    'salesOwn': firms.fold<double>(0, (a, f) => a + n(f['sales_own'])),
    'salesFr': firms.fold<double>(0, (a, f) => a + n(f['sales_franchise'])),
    'otherIncome': n0('store_other_income'), 'open': n0('store_open'), 'purchase': n0('store_purchase'), 'close': n0('store_close'),
    'salary': stSal['total'], 'salDetail': stSal['detail'], 'freight': n0('store_freight'), 'rent': n0('store_rent'), 'power': n0('store_power'),
    'wagesExtra': n0('store_wages_extra'), 'otherExp': n0('store_other_exp'), 'equip': n0('store_equip'), 'note': stNote,
    'taxKhatri': n0('tax_khatri'), 'taxClassic': n0('tax_classic'),
    'privExp': priv.where((x) => x['kind'] == 'expense' && res['${x['place']}'] == null && x['place'] != 'family').fold<double>(0, (a, x) => a + n(x['amount'])),
    'privEquip': priv.where((x) => x['kind'] == 'equipment' && res['${x['place']}'] == null && x['place'] != 'family').fold<double>(0, (a, x) => a + n(x['amount'])),
    'filled': x['store_purchase'] != null || x['store_open'] != null || x['store_close'] != null,
  };
  store['income'] = n(store['salesOwn']) + n(store['salesFr']) + n(store['otherIncome']);
  store['cogs'] = n(store['open']) + n(store['purchase']) - n(store['close']);
  store['gross'] = n(store['income']) - n(store['cogs']);
  store['otherExp'] = n(store['otherExp']) + n(store['privExp']);
  store['equip'] = n(store['equip']) + n(store['privEquip']);
  store['expTotal'] = n(store['salary']) + n(store['freight']) + n(store['rent']) + n(store['power']) + n(store['wagesExtra']) + n(store['otherExp']) + n(store['taxKhatri']) + n(store['taxClassic']);
  store['net'] = n(store['gross']) - n(store['expTotal']);
  // ---- family
  double outletCash = 0;
  for (final o in os) {
    final ds = dq.where((d) => '${d['outlet_id']}' == '${o['id']}').toList()..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
    if (ds.isNotEmpty) outletCash += n(ds.first['closing_cash']);
  }
  double wallets = 0;
  for (final o in os) {
    try {
      wallets += n(await supabase.rpc('wallet_balance', params: {'p_outlet': o['id'], 'p_date': to}));
    } catch (_) {}
  }
  // ---- common expense: payments to local suppliers (kirana, eggs, milk & paneer) of QSR + 1 No. (Restockk, owner only)
  Map<String, dynamic> common = {'total': 0.0, 'suppliers': [], 'note': ''};
  try {
    if (key.isNotEmpty) {
      final c = await restokkCall('dayclose_local_payments', {'p_key': key, 'p_from': m, 'p_to': to}) as Map?;
      common = {'total': n(c?['total']), 'suppliers': c?['suppliers'] ?? [], 'note': ''};
    }
  } catch (e) {
    common['note'] = 'Local supplier payments could not be read: ${niceError(e)}';
  }
  final family = {
    'drawings': n0('drawings') + priv.where((x) => x['kind'] == 'family').fold<double>(0, (a, x) => a + n(x['amount'])),
    'privAdvances': privAdv,
    'bankStore': n0('bank_store'), 'bankRaj': n0('bank_raj'), 'bankPune': n0('bank_pune'), 'cashOther': n0('cash_other'),
    'outletCash': outletCash, 'wallets': wallets,
    'checks': [for (final k in ['chk_parchi', 'chk_tagged', 'chk_stock', 'chk_staff', 'chk_drawings', 'chk_ca']) [k, '${x[k] ?? ''}']],
  };
  return {'m': m, 'to': to, 'res': res, 'store': store, 'family': family, 'common': common, 'invNote': invNote, 'generated': DateTime.now().toUtc().toIso8601String()};
}

Future<void> savePlReport(Map<String, dynamic> r) async {
  final res = (r['res'] as Map).values.cast<Map<String, dynamic>>();
  await supabase.from('pl_reports').upsert([
    for (final x in res)
      {'month': r['m'], 'outlet_id': (x['o'] as Map)['id'], 'data': jsonDecode(jsonEncode({...x, 'o': {'id': (x['o'] as Map)['id'], 'name': (x['o'] as Map)['name']}})), 'generated_at': r['generated']},
  ], onConflict: 'month,outlet_id');
  await supabase.from('admin_settings').upsert({'key': 'pl_report_extra:${r['m']}', 'value': jsonEncode({'store': r['store'], 'family': r['family'], 'common': r['common']})});
}

/// Re-open the last generated month without recalculating.
Future<void> openLastPL(BuildContext context) async {
  try {
    final data = rows(await supabase.from('pl_reports').select().order('generated_at', ascending: false).limit(20));
    if (!context.mounted) return;
    if (data.isEmpty) return openPL(context);
    final m = '${data[0]['month']}';
    final res = <String, Map<String, dynamic>>{};
    for (final x in data.where((d) => '${d['month']}' == m)) {
      final o = App.outlet('${x['outlet_id']}');
      if (o == null) continue;
      res['${o['id']}'] = {...Map<String, dynamic>.from(x['data'] as Map), 'o': {'id': o['id'], 'name': o['name'], 'restokk_party': o['restokk_party']}};
    }
    final ex = await supabase.from('admin_settings').select('value').eq('key', 'pl_report_extra:$m').maybeSingle();
    Map extra = {};
    try {
      extra = jsonDecode('${ex?['value'] ?? '{}'}') as Map;
    } catch (_) {}
    if (!context.mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => PLReportPage(r: {
          'm': m, 'to': monthEnd(m), 'res': res, 'store': extra['store'], 'family': extra['family'], 'common': extra['common'], 'invNote': '', 'generated': data[0]['generated_at'],
        })));
  } catch (e) {
    fail(e);
  }
}

// =====================================================================
// THE REPORT (same layout as the website; printable as PDF)
// =====================================================================
String _esc(dynamic s) => '${s ?? ''}'.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

String plReportHtml(Map<String, dynamic> R) {
  String inrR(dynamic v) => inr(n(v).round());
  String L(String label, dynamic v, [String cls = '']) => '<tr class="$cls"><td>$label</td><td class="r">${v == null ? '' : inrR(v)}</td></tr>';
  String sub(String label, dynamic v) => L('<span style="padding-left:14px">$label</span>', v, 'muted');
  final m = '${R['m']}';
  final all = ((R['res'] as Map).values).map((x) => Map<String, dynamic>.from(x as Map)).toList();
  double T(String k) => all.fold<double>(0, (a, r) => a + n(r[k]));
  String stmt(Map<String, dynamic> r) {
    final o = Map<String, dynamic>.from(r['o'] as Map);
    final warn = <String>[];
    if (r['openCount'] != true && !isQsr(o) && !isOneNo(o)) warn.add('No opening stock count — taken as zero.');
    if (r['closeCount'] != true) warn.add('No closing stock count — taken as zero.');
    final unp = n(r['openUnpriced']) + n(r['closeUnpriced']);
    if (unp > 0) warn.add('${unp.toInt()} stock item(s) have no price.');
    if (n(r['missingSales']) > 0) warn.add('${n(r['missingSales']).toInt()} day(s) without Petpooja/Dwell sales (not counted; their entries add up to ${inr(r['salesEst'])}).');
    if (o['restokk_party'] == null && n(r['storeBillCount']) == 0 && (isQsr(o) || isOneNo(o))) warn.add('Not linked to a Tally party — store bills missing.');
    final net = n(r['net']), gross = n(r['gross']), income = n(r['income']);
    final exp = Map<String, dynamic>.from(r['expByCat'] as Map? ?? {}).entries.toList()..sort((a, b) => n(b.value).compareTo(n(a.value)));
    final salD = (r['salDetail'] as List? ?? []).cast<Map>();
    final owner = (r['owner'] as List? ?? []).cast<Map>();
    final others = (r['others'] as List? ?? []).cast<Map>();
    final equip = (r['equip'] as List? ?? []).cast<Map>();
    final shift = n(r['shift']);
    return '''<div class="card pl-stmt">
      <div class="c"><div class="h">${_esc(o['name'])}</div><div class="small">Profit & Loss Statement for ${monthName(m)}</div></div>
      ${warn.isNotEmpty ? '<div class="note small">${warn.map(_esc).join('<br>')}</div>' : ''}
      <table class="pl-table"><tr><th style="text-align:left">Particulars</th><th class="r">₹</th></tr>
      <tr><td colspan="2"><b>Income</b></td></tr>
      ${sub('Sales (${_esc(posName('${o['id']}'))})', r['sales'])}
      ${n(r['otherIncome']) != 0 ? sub('Other income (oil / gatta)', r['otherIncome']) : ''}
      ${L('<b>Total income</b>', income, 'b')}
      <tr><td colspan="2" style="padding-top:8px"><b>Cost of goods sold</b></td></tr>
      ${sub('Opening stock', r['open'])}
      ${sub('Store bills — Tally (${n(r['storeBillCount']).toInt()})', r['storeBills'])}
      ${n(r['localBuy']) != 0 ? sub('Local purchases (cash / wallet)', r['localBuy']) : ''}
      ${owner.map((x) => sub(_esc(x['label']), x['amount'])).join()}
      ${n(r['tIn']) != 0 ? sub('Stock received from other outlet', r['tIn']) : ''}
      ${n(r['tOut']) != 0 ? sub('Less: stock sent to other outlet', -n(r['tOut'])) : ''}
      ${shift != 0 ? sub(shift > 0 ? 'Share of shared purchases' : 'Less: share given to other outlet', shift) : ''}
      ${n(r['vegStaff']) != 0 ? sub('Less: vegetables used as staff food', -n(r['vegStaff'])) : ''}
      ${sub('Less: closing stock', -n(r['close']))}
      ${L('<b>Cost of goods sold</b>', r['cogs'], 'b')}
      ${L('<b>Gross ${gross < 0 ? 'loss' : 'profit'}</b> <span class="small muted">(${income != 0 ? (gross / income * 100).round() : 0}% of income)</span>', gross, 'b')}
      <tr><td colspan="2" style="padding-top:8px"><b>Expenses</b></td></tr>
      ${sub('Staff salaries (${salD.length})', r['salary'])}
      ${n(r['vegStaff']) != 0 ? sub('Staff food — vegetables', r['vegStaff']) : ''}
      ${exp.map((e) => sub(_esc(e.key), e.value)).join()}
      ${others.map((x) => sub(_esc(x['label']), x['amount'])).join()}
      ${n(r['short']) != 0 ? sub('Cash short', r['short']) : ''}
      ${n(r['excess']) != 0 ? sub('Less: cash excess', -n(r['excess'])) : ''}
      ${n(r['tax']) != 0 ? sub('Taxes', r['tax']) : ''}
      ${L('<b>Total expenses</b>', n(r['expTotal']) + n(r['vegStaff']) + n(r['salary']) + n(r['tax']) + n(r['othersTotal']) + n(r['short']) - n(r['excess']), 'b')}
      <tr class="tot"><td><b>Net ${net < 0 ? 'LOSS' : 'PROFIT'}</b></td><td class="r ${net < 0 ? 'neg' : 'pos'}"><b>${inrR(net.abs())}</b></td></tr>
      </table>
      <div class="small muted" style="margin-top:8px">${n(r['comp']) != 0 ? 'Staff food (complimentary) at menu value: ${inr(r['comp'])} — already inside cost of goods.<br>' : ''}${equip.isNotEmpty ? 'Equipment bought (not in profit): ${equip.map((x) => '${_esc(x['label'])} ${inr(x['amount'])}').join(', ')}<br>' : ''}${r['poolNote'] != null ? '${_esc(r['poolNote'])}<br>' : ''}${n(r['salPaidHere']) != 0 ? 'Salary / advances paid from this outlet\'s cash or wallet: ${inr(r['salPaidHere'])} — not counted again (the salary line above is from UJRAT).<br>' : ''}Store bills counted as paid in cash on the bill date.</div>
      ${salD.isNotEmpty ? '<details><summary class="small">Salary details</summary><div class="small">${salD.map((x) => '${_esc(x['name'])}: ${qtyText(x['days'])} days · ${inrR(x['amount'])}${x['paid'] == true ? '' : ' (monthly rate)'}').join('<br>')}</div></details>' : ''}
    </div>''';
  }

  final totalNet = T('net');
  final sx = R['store'] == null ? null : Map<String, dynamic>.from(R['store'] as Map);
  final f = R['family'] == null ? null : Map<String, dynamic>.from(R['family'] as Map);
  const chk = {
    'chk_parchi': 'Separate vegetable parchis', 'chk_tagged': 'Own-wallet payments tagged', 'chk_stock': 'Stock counted at all places',
    'chk_staff': 'UJRAT staff at the right place', 'chk_drawings': 'Family withdrawals kept out', 'chk_ca': 'CA cleared Store ↔ outlet balances',
  };
  var storeStmt = '';
  if (sx != null) {
    final firms = (sx['firms'] as List? ?? []).cast<Map>();
    final salD = (sx['salDetail'] as List? ?? []).cast<Map>();
    final net = n(sx['net']);
    String opt(String k, String label) => n(sx[k]) != 0 ? sub(label, sx[k]) : '';
    storeStmt = '''<div class="card pl-stmt">
      <div class="c"><div class="h">Store — Khatri Trading + Classic Food + Workshop</div><div class="small">Profit & Loss Statement for ${monthName(m)}</div></div>
      ${sx['filled'] != true ? '<div class="note small">Store opening stock / purchases / closing stock not entered (step 8) — the Store result is not complete.</div>' : ''}
      ${'${sx['note'] ?? ''}'.isNotEmpty ? '<div class="bad small">${_esc(sx['note'])}</div>' : ''}
      <table class="pl-table"><tr><th style="text-align:left">Particulars</th><th class="r">₹</th></tr>
      <tr><td colspan="2"><b>Income</b></td></tr>
      ${firms.map((x) => sub('${_esc(x['firm'])} — sales to franchisees', x['sales_franchise'])).join()}
      ${firms.map((x) => sub('${_esc(x['firm'])} — sales to own outlets', x['sales_own'])).join()}
      ${opt('otherIncome', 'Other income')}
      ${L('<b>Total income</b>', sx['income'], 'b')}
      <tr><td colspan="2" style="padding-top:8px"><b>Cost of goods sold</b></td></tr>
      ${sub('Opening stock', sx['open'])}${sub('Purchases', sx['purchase'])}${sub('Less: closing stock', -n(sx['close']))}
      ${L('<b>Cost of goods sold</b>', sx['cogs'], 'b')}
      ${L('<b>Gross ${n(sx['gross']) < 0 ? 'loss' : 'profit'}</b>', sx['gross'], 'b')}
      <tr><td colspan="2" style="padding-top:8px"><b>Expenses</b></td></tr>
      ${sub('Store & Workshop salaries (${salD.length})', sx['salary'])}
      ${opt('wagesExtra', 'Other wages')}${opt('freight', 'Freight / transport')}${opt('rent', 'Rent')}${opt('power', 'Electricity / gas / water')}${opt('otherExp', 'Other expenses')}${opt('taxKhatri', 'Taxes — Khatri Trading')}${opt('taxClassic', 'Taxes — Classic Food')}
      ${L('<b>Total expenses</b>', sx['expTotal'], 'b')}
      <tr class="tot"><td><b>Net ${net < 0 ? 'LOSS' : 'PROFIT'}</b></td><td class="r ${net < 0 ? 'neg' : 'pos'}"><b>${inrR(net.abs())}</b></td></tr>
      </table>
      <div class="small muted" style="margin-top:8px">Sales to own outlets are the same bills the outlets count as purchases, so in the family total they cancel out.${n(sx['equip']) != 0 ? ' Equipment bought (not in profit): ${inr(sx['equip'])}.' : ''}</div>
      ${salD.isNotEmpty ? '<details><summary class="small">Salary details</summary><div class="small">${salD.map((x) => '${_esc(x['name'])}: ${qtyText(x['days'])} days · ${inrR(x['amount'])}${x['paid'] == true ? '' : ' (monthly rate)'}').join('<br>')}</div></details>' : ''}
    </div>''';
  }
  final cm = (R['common'] as Map?) ?? {};
  final commonExp = n(cm['total']);
  final netAfter = totalNet - commonExp;
  final famNet = netAfter + (sx != null ? n(sx['net']) : 0);
  var familyCard = '';
  if (f != null) {
    final cashTotal = n(f['bankStore']) + n(f['bankRaj']) + n(f['bankPune']) + n(f['cashOther']) + n(f['outletCash']) + n(f['wallets']);
    String opt(String k, String label) => n(f[k]) != 0 ? L(label, f[k]) : '';
    familyCard = '''<div class="card"><h3>Family total · ${monthName(m)}</h3>
      <table class="pl-table">
      ${all.map((r) => L(_esc((r['o'] as Map)['name']), r['net'])).join()}
      ${commonExp != 0 ? L('Common expense — local suppliers (QSR + 1 No.)', -commonExp) : ''}
      ${sx != null ? L('Store (Khatri + Classic + Workshop)', sx['net']) : ''}
      <tr class="tot"><td><b>Family ${famNet < 0 ? 'LOSS' : 'PROFIT'}</b></td><td class="r ${famNet < 0 ? 'neg' : 'pos'}"><b>${inrR(famNet.abs())}</b></td></tr>
      ${n(f['drawings']) != 0 ? L('Taken out by the family (not a cost)', f['drawings']) + L('<b>Left in the business</b>', famNet - n(f['drawings']), 'b') : ''}
      </table>
      ${n(f['privAdvances']) != 0 ? '<div class="small muted" style="margin-top:6px">🔒 Salary advances paid privately: ${inr(f['privAdvances'])} — not counted again (UJRAT counts the salaries).</div>' : ''}
      <div style="margin-top:10px"><b>Cash & bank at month end</b></div>
      <table class="pl-table">
      ${L('Outlets: cash in hand (DayClose)', f['outletCash'])}${L('Outlets: wallets (DayClose)', f['wallets'])}
      ${opt('bankStore', 'Store bank accounts')}${opt('bankRaj', 'QSR + 1 No. bank')}${opt('bankPune', 'Camp + Kondhwa bank')}${opt('cashOther', 'Other cash')}
      ${L('<b>Total cash & bank</b>', cashTotal, 'b')}
      </table>
      <div style="margin-top:10px"><b>Month-end checks</b></div>
      <div class="small">${(f['checks'] as List? ?? []).map((c) {
      final k = '${(c as List)[0]}', v = '${c[1]}';
      return '${v == 'yes' ? '✓' : v == 'no' ? '✗' : v == 'partly' ? '◐' : '—'} ${_esc(chk[k] ?? k)}${v == 'no' ? ' — figures depending on this are estimates' : ''}';
    }).join('<br>')}</div></div>''';
  }
  String cell(double v) => '<td class="r ${v < 0 ? 'neg' : 'pos'}"><b>${v < 0 ? 'Loss ' : ''}${inrR(v.abs())}</b></td>';
  final summary = '''<div class="card"><h3>All outlets · ${monthName(m)}</h3><div class="tw"><table class="pl-table">
    <tr><th style="text-align:left">Outlet</th><th class="r">Income</th><th class="r">Cost of goods</th><th class="r">Gross</th><th class="r">Expenses</th><th class="r">Net</th></tr>
    ${all.map((r) => '<tr><td>${_esc((r['o'] as Map)['name'])}</td><td class="r">${inrR(r['income'])}</td><td class="r">${inrR(r['cogs'])}</td><td class="r">${inrR(r['gross'])}</td><td class="r">${inrR(n(r['gross']) - n(r['net']))}</td>${cell(n(r['net']))}</tr>').join()}
    <tr><td><b>Total</b></td><td class="r"><b>${inrR(T('income'))}</b></td><td class="r"><b>${inrR(T('cogs'))}</b></td><td class="r"><b>${inrR(T('gross'))}</b></td><td class="r"><b>${inrR(T('gross') - totalNet)}</b></td>${cell(totalNet)}</tr>
    ${commonExp != 0 ? '<tr><td colspan="5">Common expense — local suppliers, shop goods + staff food (QSR + 1 No.)${(cm['suppliers'] as List? ?? []).isNotEmpty ? '<div class="small muted">${(cm['suppliers'] as List).map((x) => '${_esc((x as Map)['supplier'])} ${inrR(x['amount'])}').join(' · ')}</div>' : ''}</td><td class="r neg">− ${inrR(commonExp)}</td></tr><tr><td colspan="5"><b>Net profit — all outlets</b></td>${cell(netAfter)}</tr>' : ''}
    </table></div>${'${cm['note'] ?? ''}'.isNotEmpty ? '<div class="bad small">${_esc(cm['note'])}</div>' : ''}${'${R['invNote'] ?? ''}'.isNotEmpty ? '<div class="bad small">${_esc(R['invNote'])}</div>' : ''}</div>''';
  return '''<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>P&L ${monthName(m)}</title><style>
body{font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;color:#17201C;background:#F4F6F5;margin:0;padding:10px;font-size:14px}
.card{background:#fff;border:1px solid #E1E7E4;border-radius:14px;padding:14px;margin-bottom:12px}
h3{margin:0 0 8px;font-size:16px}.c{text-align:center;margin-bottom:6px}.h{font-size:18px;font-weight:700}
.small{font-size:12px}.muted{color:#6B7A73}.r{text-align:right;white-space:nowrap}
.pl-table{width:100%;border-collapse:collapse}.pl-table td,.pl-table th{padding:4px 2px;border-bottom:1px solid #E1E7E4;font-size:14px}
.pl-table tr.b td{font-weight:600}.pl-table tr.muted td:first-child{color:inherit}.pl-table tr.muted td{color:#3D4A44}
.tot td{border-top:2px solid #17201C;font-size:17px;padding-top:6px}.neg{color:#C0392B}.pos{color:#0B6E5F}
.note{background:#FFF6DD;border-radius:10px;padding:8px;margin-bottom:8px}.bad{background:#FDECEA;border-radius:10px;padding:8px;margin:8px 0}
.tw{overflow-x:auto}details{margin-top:6px}
@media print{body{background:#fff;padding:0}.card{border:0;page-break-inside:auto}.pl-stmt{page-break-after:always}details{display:block}details>div{display:block}}
</style></head><body>
<div class="small muted" style="margin:0 2px 8px">Generated ${_esc(fmtDate('${R['generated']}'.substring(0, 10)))}</div>
$familyCard$summary${all.map(stmt).join()}$storeStmt
</body></html>''';
}

String plShareText(Map<String, dynamic> R) {
  final lines = ['*P&L · ${monthName('${R['m']}')}*'];
  double tot = 0;
  for (final r0 in (R['res'] as Map).values) {
    final r = r0 as Map;
    lines.add('${(r['o'] as Map)['name']}: Sales ${inr(n(r['income']).round())} · ${n(r['net']) < 0 ? 'LOSS' : 'Profit'} ${inr(n(r['net']).abs().round())}');
    tot += n(r['net']);
  }
  final ce = n((R['common'] as Map?)?['total']);
  if (ce != 0) {
    lines.add('Common expense (local suppliers, QSR + 1 No.): − ${inr(ce.round())}');
    tot -= ce;
  }
  final s = R['store'] as Map?;
  if (s != null) {
    lines.add('Store: Sales ${inr(n(s['income']).round())} · ${n(s['net']) < 0 ? 'LOSS' : 'Profit'} ${inr(n(s['net']).abs().round())}');
    tot += n(s['net']);
  }
  lines.add('*Family total: ${tot < 0 ? 'LOSS' : 'Profit'} ${inr(tot.abs().round())}*');
  return lines.join('\n');
}

class PLReportPage extends StatefulWidget {
  final Map<String, dynamic> r;
  const PLReportPage({super.key, required this.r});
  @override
  State<PLReportPage> createState() => _PLReportPageState();
}

class _PLReportPageState extends State<PLReportPage> {
  WebViewController? _c;
  late final String _html = plReportHtml(widget.r);

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid || Platform.isIOS) {
      _c = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.disabled)
        ..loadHtmlString(_html);
    }
  }

  Future<void> _print() async {
    try {
      await Printing.layoutPdf(name: 'PL_${widget.r['m']}', onLayout: (format) => Printing.convertHtml(format: format, html: _html));
    } catch (e) {
      // no PDF printing on this device: save the page so it can be opened in a browser and printed
      try {
        final f = await saveTextFile('PL_${widget.r['m']}.html', _html);
        toast('Saved $f — open it in a browser to print', ms: 6000);
      } catch (e2) {
        fail(e2);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = '${widget.r['m']}';
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('P&L · ${monthName(m)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const Text('Statements for each outlet, the Store and the family', style: TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
        ]),
        toolbarHeight: 64,
        actions: [
          IconButton(tooltip: 'Print / save as PDF', onPressed: _print, icon: const Icon(Icons.print)),
          IconButton(
              tooltip: 'WhatsApp summary',
              onPressed: () => launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(plShareText(widget.r))}'), mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.share)),
        ],
      ),
      body: _c != null
          ? WebViewWidget(controller: _c!)
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Text('Tap the printer button to see and print the statements.', textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton.icon(onPressed: _print, icon: const Icon(Icons.print), label: const Text('Print / save as PDF')),
                ]),
              ),
            ),
    );
  }
}
