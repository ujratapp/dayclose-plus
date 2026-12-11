// =====================================================================
// 🔒 Private payments (owner's admin wallet). Same storage as the website:
// admin_settings 'private_pay:YYYY-MM' (only the owner/admin can read it).
// Never touches an outlet's cash or day close; the month-end P&L counts them.
// Payments marked "Admin wallet" in UJRAT arrive here by themselves.
// =====================================================================
import 'dart:convert';

import 'package:flutter/material.dart';

import 'config.dart';
import 'data.dart';
import 'pl.dart' show monthName;
import 'ui.dart';

const privKinds = {
  'expense': 'Expense (cost of that place)',
  'equipment': 'Machine / equipment (not in profit)',
  'advance': 'Salary advance (not a cost — UJRAT counts salary)',
  'family': 'Family use (not a business cost)',
};

String _pk(String date) => 'private_pay:${date.substring(0, 7)}';

Future<List<Map<String, dynamic>>> privList(String month) async {
  final r = await supabase.from('admin_settings').select('value').eq('key', _pk(month)).maybeSingle();
  try {
    final a = jsonDecode('${r?['value'] ?? '[]'}');
    return a is List ? [for (final x in a) Map<String, dynamic>.from(x as Map)] : [];
  } catch (_) {
    return [];
  }
}

Future<void> privSave(String month, List<Map<String, dynamic>> list) =>
    supabase.from('admin_settings').upsert({'key': _pk(month), 'value': jsonEncode(list)});

String privPlace(String? id) => id == 'family' ? 'Family' : '${App.outlet(id ?? '')?['name'] ?? '—'}';

class PrivateCard extends StatefulWidget {
  const PrivateCard({super.key});
  @override
  State<PrivateCard> createState() => _PrivateCardState();
}

class _PrivateCardState extends State<PrivateCard> {
  List<Map<String, dynamic>>? _list;
  final String _m = '${todayIST().substring(0, 8)}01';
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await privList(_m);
    l.sort((a, b) => '${b['date']}${b['at']}'.compareTo('${a['date']}${a['at']}'));
    if (mounted) setState(() => _list = l);
  }

  Future<void> _form([Map<String, dynamic>? x]) async {
    final places = [
      for (final o in App.outlets.where((o) => o['kind'] == 'outlet' || RegExp('store', caseSensitive: false).hasMatch('${o['name']}'))) ('${o['id']}', '${o['name']}'),
      ('family', 'Family'),
    ];
    await showForm(context,
        title: x == null ? '🔒 New private payment' : 'Private payment',
        fields: [
          FF('date', 'Date', type: 'date', value: x?['date'] ?? todayIST()),
          FF('place', 'For which place', type: 'select', options: places, value: x?['place'] ?? places.first.$1),
          FF('kind', 'What kind', type: 'select', options: [for (final e in privKinds.entries) (e.key, e.value)], value: x?['kind'] ?? 'expense'),
          FF('label', 'What for (e.g. Raja advance, fryer)', value: x?['label'] ?? ''),
          FF('amount', 'Amount (₹)', type: 'number', value: x?['amount']),
          FF('note', 'Note (optional)', value: x?['note'] ?? ''),
        ],
        note: 'Only you can see this.',
        onSave: (v) async {
          final amt = n(v['amount']);
          if (amt <= 0) throw Exception('Enter the amount');
          if ('${v['label'] ?? ''}'.trim().isEmpty) throw Exception('Write what it was for');
          final date = '${v['date'] ?? todayIST()}';
          final item = {
            'id': x?['id'] ?? newId(),
            'date': date,
            'place': v['place'],
            'kind': v['kind'],
            'label': '${v['label']}'.trim(),
            'amount': amt,
            'note': v['note'] ?? '',
            'at': x?['at'] ?? DateTime.now().toUtc().toIso8601String(),
            if (x?['from'] != null) 'from': x!['from'],
          };
          if (x != null) {
            final old = await privList('${x['date']}');
            await privSave('${x['date']}', old.where((y) => y['id'] != x['id']).toList());
          }
          final cur = await privList(date);
          await privSave(date, [...cur.where((y) => y['id'] != item['id']), item]);
        });
    _load();
  }

  Future<void> _delete(Map<String, dynamic> x) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: const Text('Delete this private payment?'), actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('No')),
              FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
            ]));
    if (ok != true) return;
    final l = await privList('${x['date']}');
    await privSave('${x['date']}', l.where((y) => y['id'] != x['id']).toList());
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final l = _list;
    final tot = (l ?? []).fold<double>(0, (a, x) => a + n(x['amount']));
    return SectionCard(title: '🔒 Private payments · ${monthName(_m)}', children: [
      const Text('Paid from your admin wallet. Only you see these — not in staff screens or day close. Counted in the month-end P&L.',
          style: TextStyle(color: kMuted, fontSize: 12)),
      if (l == null) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator())),
      if (l != null && l.isEmpty) const Padding(padding: EdgeInsets.only(top: 6), child: Text('None this month', style: TextStyle(color: kMuted))),
      for (final x in l ?? <Map<String, dynamic>>[])
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('${x['label']}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${privPlace('${x['place']}')} · ${fmtDate('${x['date']}')} · ${'${privKinds[x['kind']] ?? ''}'.split(' (').first}'),
          trailing: Text(inr(x['amount']), style: const TextStyle(fontWeight: FontWeight.w700)),
          onTap: () => _form(x),
          onLongPress: () => _delete(x),
        ),
      if ((l ?? []).isNotEmpty) KV('Total', inr(tot), bold: true),
      const SizedBox(height: 6),
      FilledButton(onPressed: () => _form(), child: const Text('＋ Private payment')),
      const Text('Tap to edit · hold to delete', style: TextStyle(color: kMuted, fontSize: 11)),
    ]);
  }
}
