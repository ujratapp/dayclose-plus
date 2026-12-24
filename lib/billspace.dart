// =====================================================================
// DayClose+ · sales source, Dwell live sales, bill photos & storage
// Same rules as the DayClose web app (keep both in step):
//  - each outlet has a sales source name (pos_name): QSR = "Dwell", others "Petpooja"
//  - Dwell sales come from the "dwell-sales" server function (owner / manager)
//  - payment screenshots are deleted after 7 days (entry stays)
//  - invoice photos: at the limit (default 600 MB) the owner downloads a ZIP
//    "<Mon-YYYY>_<from>-<to>_<Outlet>/<Party>/<date>.jpg"; then downloaded photos
//    are deleted except the current month (or week). Bill details always stay.
// =====================================================================
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'bills.dart';
import 'config.dart';
import 'data.dart';
import 'ui.dart';

// ---------------------------------------------------------------- sales source
// Wrapstick (1 No.) bills in Dwell from 24 Dec 2026 (was Petpooja). Dwell's outlet "Wrapstick" = 1 No.;
// every other Dwell counter is QSR's.
const _dwellFrom = {'QSR': '2000-01-01', 'WRAPSTICK': '2026-12-24'};

bool usesDwell(Rec? o, [String? date]) {
  if (o == null) return false;
  final from = _dwellFrom['${o['code'] ?? ''}'.toUpperCase()];
  return '${o['pos_name'] ?? ''}' == 'Dwell' || (from != null && (date ?? todayIST()).compareTo(from) >= 0);
}

String posName(String? outletId, [String? date]) {
  if (usesDwell(App.outlet(outletId), date)) return 'Dwell';
  final v = '${App.outlet(outletId)?['pos_name'] ?? ''}'.trim();
  return v.isEmpty ? 'Petpooja' : v;
}

bool hasLiveSales(Rec o, [String? date]) => usesDwell(o, date);

/// Dwell's 1 No. outlet: "Wrapstick" (also "Wrapstick 1 No." / "1 No" spellings); QSR's counters are "Wrapstick-<counter>"
bool _isWsCounter(dynamic name) {
  final raw = '${name ?? ''}'.trim().toLowerCase();
  final k = raw.replaceAll(RegExp(r'[^a-z0-9]'), '');
  return const {'wrapstick', 'wrapstick1', 'wrapstick1no', 'wrapstickno1'}.contains(k) ||
      RegExp(r'(^|[^a-z0-9])(1\s*no|no\.?\s*1)([^a-z0-9]|$)').hasMatch(raw);
}

/// This outlet's share of a Dwell day (QSR = all counters except "Wrapstick"; Wrapstick = that one).
Map<String, dynamic>? dwellPart(Rec? o, Map<String, dynamic>? w) {
  if (w == null || w['error'] != null) return w;
  final ws = '${o?['code'] ?? ''}'.toUpperCase() == 'WRAPSTICK';
  final cs = (w['counters'] as List? ?? []).whereType<Map>().toList();
  if (cs.isEmpty) return ws ? {...w, 'total': 0, 'bills': 0, 'counters': [], 'all': []} : w;
  final mine = cs.where((c) => _isWsCounter(c['name']) == ws).toList();
  final total = mine.fold<double>(0, (a, c) => a + n(c['total']));
  final bills = mine.fold<double>(0, (a, c) => a + n(c['bills']));
  return {
    ...w,
    'total': (total * 100).round() / 100,
    'bills': bills.round(),
    'counters': mine,
    'all': [for (final c in cs) '${c['name'] ?? ''}'],
  };
}

// ---------------------------------------------------------------- Dwell (QSR)
final Map<String, Map<String, dynamic>> _dwellCache = {};

/// Total sales from Dwell for one day. Today's figure is refreshed after 2 minutes.
Future<Map<String, dynamic>> dwellSales(String date, {bool fresh = false}) async {
  final c = _dwellCache[date];
  if (c != null && !fresh && (date != todayIST() || DateTime.now().difference(c['_at'] as DateTime).inSeconds < 120)) {
    return c;
  }
  Map<String, dynamic> out;
  try {
    final r = await supabase.functions.invoke('dwell-sales', body: {'date': date});
    out = Map<String, dynamic>.from(r.data as Map);
  } on FunctionException catch (e) {
    final det = e.details;
    out = {'error': det is Map && det['error'] != null ? '${det['error']}' : 'Could not read Dwell (${e.status})'};
  } catch (e) {
    out = {'error': 'Could not read Dwell: $e'};
  }
  if (out['error'] == null) {
    out['_at'] = DateTime.now();
    _dwellCache[date] = out;
  }
  return out;
}

String _hm(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'am' : 'pm'}';
}

/// The green box at the bottom of the QSR tile on Today.
class LiveSalesBox extends StatelessWidget {
  final String date;
  final Map<String, dynamic>? data;
  const LiveSalesBox({super.key, required this.date, this.data});

  @override
  Widget build(BuildContext context) {
    final today = date == todayIST();
    final w = data;
    final head = today ? '● Live sales' : 'Dwell sales';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      decoration: BoxDecoration(color: kTealL, borderRadius: BorderRadius.circular(14)),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(w?['error'] != null ? 'Dwell' : head,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: kTealD)),
        if (w == null)
          const Text('loading…', style: TextStyle(fontSize: 11, color: kTealD))
        else if (w['error'] != null)
          const Text('not available', style: TextStyle(fontSize: 11, color: kTealD))
        else ...[
          FittedBox(
            child: Text(inr(w['total']),
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: kTealD, height: 1.15)),
          ),
          Text('${w['bills']} bills${today ? ' · ${_hm(w['_at'] as DateTime)}' : ''}',
              style: const TextStyle(fontSize: 11, color: kTealD)),
          if ((w['counters'] as List? ?? []).isEmpty && w['all'] is List)
            Text(
                "not in Dwell's list: ${(w['all'] as List).isEmpty ? 'no counters' : (w['all'] as List).join(', ')}",
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 10, color: Color(0xFFB42318))),
        ],
      ]),
    );
  }
}

// ---------------------------------------------------------------- storage helpers
const proofKeepDays = 7;
const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String _safe(String s) {
  final t = s.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '-').replaceAll(RegExp(r'\s+'), ' ').trim();
  if (t.isEmpty) return 'Unknown';
  return t.length > 60 ? t.substring(0, 60) : t;
}

String _billDate(Rec b) => '${b['bill_date'] ?? b['date']}';

String billParty(Rec b) {
  final name = '${b['party_name'] ?? ''}'.trim();
  if (name.isNotEmpty) return name;
  for (final p in App.parties) {
    if (p['id'] == b['party_id']) return '${p['name']}';
  }
  return 'Unknown party';
}

List<String> _paths(Rec b) {
  final list = (b['image_paths'] as List?)?.map((e) => '$e').where((e) => e.isNotEmpty).toList() ?? [];
  if (list.isNotEmpty) return list;
  final one = '${b['image_path'] ?? ''}';
  return one.isEmpty ? [] : [one];
}

String bundlePeriod() => App.settings['bill_bundle_period'] == 'week' ? 'week' : 'fortnight';
int bundleLimitMb() => n(App.settings['bill_bundle_limit_mb']) > 0 ? n(App.settings['bill_bundle_limit_mb']).toInt() : 600;

String keepFrom([String? per]) {
  final t = todayIST();
  if ((per ?? bundlePeriod()) != 'week') return '${t.substring(0, 8)}01';
  final d = DateTime.parse(t);
  return addDays(t, -((d.weekday + 6) % 7)); // Monday of this week
}

String periodFolder(String d, String per, String outletName) {
  final p = d.split('-').map(int.parse).toList();
  final y = p[0], m = p[1], day = p[2];
  final last = DateTime(y, m + 1, 0).day;
  int from, to;
  if (per == 'week') {
    from = ((day - 1) ~/ 7) * 7 + 1;
    to = from + 6 > last ? last : from + 6;
    if (from == 29) to = last;
  } else {
    from = day <= 15 ? 1 : 16;
    to = day <= 15 ? 15 : last;
  }
  String p2(int v) => v.toString().padLeft(2, '0');
  return '${_mon[m - 1]}-${y}_${p2(from)}-${p2(to)}_${_safe(outletName)}';
}

Map<String, dynamic>? billSpace;
double invoiceMb([Map<String, dynamic>? sp]) {
  final s = sp ?? billSpace;
  if (s == null) return 0;
  final v = n(s['total_mb']) - n(s['proof_mb']);
  return v < 0 ? 0 : v;
}

Future<Map<String, dynamic>?> refreshBillSpace() async {
  try {
    final r = await supabase.rpc('bills_storage');
    billSpace = Map<String, dynamic>.from(r as Map);
  } catch (_) {}
  return billSpace;
}

/// After an owner / manager opens the app: old payment screenshots out, storage size in.
Future<void> houseKeep() async {
  if (!App.isAdmin) return;
  try {
    final old = rows(await supabase.rpc('old_proofs', params: {'p_days': proofKeepDays}));
    for (var i = 0; i < old.length; i += 100) {
      final chunk = old.sublist(i, i + 100 > old.length ? old.length : i + 100);
      await supabase.storage.from('bills').remove([for (final x in chunk) '${x['proof_path']}']);
      await supabase.rpc('clear_proofs', params: {'p_ids': [for (final x in chunk) x['id']]});
    }
  } catch (_) {}
  await refreshBillSpace();
  App.changes.value++;
}

Future<int> freeOldPhotos([String? per]) async {
  final keep = keepFrom(per);
  final data = rows(await supabase
      .from('bills')
      .select('id,image_path,image_paths')
      .not('downloaded_at', 'is', null)
      .isFilter('photos_deleted_at', null)
      .or('bill_date.lt.$keep,and(bill_date.is.null,date.lt.$keep)')
      .limit(5000));
  var count = 0;
  for (var i = 0; i < data.length; i += 50) {
    final chunk = data.sublist(i, i + 50 > data.length ? data.length : i + 50);
    final paths = [for (final b in chunk) ..._paths(b)];
    if (paths.isNotEmpty) await supabase.storage.from('bills').remove(paths);
    await supabase.rpc('bills_mark_photos_deleted', params: {'p_ids': [for (final b in chunk) b['id']]});
    count += chunk.length;
  }
  return count;
}

// =====================================================================
// Bills by party (any outlet, oldest first)
// =====================================================================
class BillsByPartyPage extends StatefulWidget {
  const BillsByPartyPage({super.key});
  @override
  State<BillsByPartyPage> createState() => _BillsByPartyPageState();
}

class _BillsByPartyPageState extends State<BillsByPartyPage> {
  String? _outlet = App.realOutlets.isEmpty ? null : '${App.realOutlets.first['id']}';
  List<Rec>? _bills;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_outlet == null) return;
    setState(() => _bills = null);
    try {
      final b = rows(await supabase
          .from('bills')
          .select('id,party_name,party_id,bill_no,bill_date,date,total,adds_up,photos_deleted_at,bundle_name')
          .eq('outlet_id', _outlet!)
          .limit(5000));
      if (mounted) setState(() => _bills = b);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Map<String, (String, List<Rec>)> _groups() {
    final g = <String, (String, List<Rec>)>{};
    for (final b in _bills ?? <Rec>[]) {
      final name = billParty(b);
      final key = name.toLowerCase();
      g.putIfAbsent(key, () => (name, <Rec>[]));
      g[key]!.$2.add(b);
    }
    for (final v in g.values) {
      v.$2.sort((a, b) => _billDate(a).compareTo(_billDate(b)));
    }
    return g;
  }

  Future<void> _openParty(String name, List<Rec> bills) => Navigator.push(
      context,
      MaterialPageRoute(
          builder: (_) => Scaffold(
                appBar: AppBar(title: Text(name)),
                body: ListView(padding: const EdgeInsets.all(12), children: [
                  narrow(SectionCard(
                    title: '${bills.length} bill${bills.length > 1 ? 's' : ''} · '
                        '${inr(bills.fold<double>(0, (a, b) => a + n(b['total'])))} · oldest first',
                    children: [
                      for (final b in bills)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          onTap: () => showBillById(context, '${b['id']}'),
                          title: Text('${fmtDate(_billDate(b))}${b['bill_no'] != null ? ' · Bill ${b['bill_no']}' : ''}'
                              '${b['adds_up'] == false ? ' · check total' : ''}'),
                          subtitle: Text(b['photos_deleted_at'] != null
                              ? '📦 Photo in your bundle ${b['bundle_name'] ?? ''}'
                              : '🧾 Photo available'),
                          trailing: Text(b['total'] != null ? inr(b['total']) : '',
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                    ],
                  )),
                ]),
              )));

  @override
  Widget build(BuildContext context) {
    final groups = _groups().values.toList()..sort((a, b) => a.$1.toLowerCase().compareTo(b.$1.toLowerCase()));
    return Scaffold(
      appBar: AppBar(title: const Text('Bills by party')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionCard(children: [
            DropdownButtonFormField<String>(
              initialValue: _outlet,
              decoration: const InputDecoration(labelText: 'Outlet'),
              items: [
                for (final o in App.realOutlets) DropdownMenuItem(value: '${o['id']}', child: Text('${o['name']}')),
              ],
              onChanged: (v) {
                _outlet = v;
                _load();
              },
            ),
          ]),
          if (_error != null) Banner2(_error!, kind: 'short'),
          if (_bills == null && _error == null)
            const Padding(padding: EdgeInsets.all(30), child: Center(child: CircularProgressIndicator()))
          else
            SectionCard(title: 'Parties · ${groups.length}', children: [
              if (groups.isEmpty) const Text('No bills for this outlet yet', style: TextStyle(color: kMuted)),
              for (final g in groups)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () => _openParty(g.$1, g.$2),
                  title: Text(g.$1, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${g.$2.length} bill${g.$2.length > 1 ? 's' : ''} · '
                      '${fmtDate(_billDate(g.$2.first))} → ${fmtDate(_billDate(g.$2.last))}'),
                  trailing: Text(inr(g.$2.fold<double>(0, (a, b) => a + n(b['total']))),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
            ]),
        ])),
      ]),
    );
  }
}

// =====================================================================
// Bill photos & space: download the bundle, free space
// =====================================================================
class BillSpacePage extends StatefulWidget {
  const BillSpacePage({super.key});
  @override
  State<BillSpacePage> createState() => _BillSpacePageState();
}

class _BillSpacePageState extends State<BillSpacePage> {
  Map<String, dynamic>? _sp;
  int _pending = 0, _freeable = 0;
  bool _loading = true, _busy = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      _sp = await refreshBillSpace();
      final keep = keepFrom();
      final p = await supabase
          .from('bills')
          .select('id')
          .isFilter('downloaded_at', null)
          .isFilter('photos_deleted_at', null)
          .count(CountOption.exact);
      final f = await supabase
          .from('bills')
          .select('id')
          .not('downloaded_at', 'is', null)
          .isFilter('photos_deleted_at', null)
          .or('bill_date.lt.$keep,and(bill_date.is.null,date.lt.$keep)')
          .count(CountOption.exact);
      _pending = p.count;
      _freeable = f.count;
    } catch (e) {
      fail(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _setPeriod(String v) async {
    try {
      await supabase.from('settings').update({'bill_bundle_period': v}).eq('id', 1);
      App.settings['bill_bundle_period'] = v;
      await _load();
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _free() async {
    if (!await confirmBox(context, 'Delete the photos of bills you have already downloaded? Bill details stay in DayClose.',
        yes: 'Delete photos')) {
      return;
    }
    setState(() => _busy = true);
    try {
      final c = await freeOldPhotos();
      toast('$c bill photo(s) deleted ✓');
    } catch (e) {
      fail(e);
    }
    if (mounted) setState(() => _busy = false);
    await _load();
  }

  void _say(String s) {
    if (mounted) setState(() => _status = s);
  }

  Future<void> _makeBundle() async {
    setState(() => _busy = true);
    Directory? tmp;
    try {
      _say('Collecting bills…');
      final bills = rows(await supabase
          .from('bills')
          .select('id,outlet_id,party_name,party_id,bill_no,bill_date,date,image_path,image_paths')
          .isFilter('downloaded_at', null)
          .isFilter('photos_deleted_at', null)
          .limit(10000))
        ..sort((a, b) => _billDate(a).compareTo(_billDate(b)));
      final per = bundlePeriod();
      final files = <(String bill, String path, String name)>[];
      final used = <String>{};
      for (final b in bills) {
        final d = _billDate(b);
        final paths = _paths(b);
        final dir = '${periodFolder(d, per, App.outletName('${b['outlet_id']}'))}/${_safe(billParty(b))}';
        for (var k = 0; k < paths.length; k++) {
          final base = '$d${b['bill_no'] != null ? ' - ${_safe('${b['bill_no']}')}' : ''}${paths.length > 1 ? ' p${k + 1}' : ''}';
          var name = '$dir/$base.jpg';
          var c = 2;
          while (used.contains(name.toLowerCase())) {
            name = '$dir/$base (${c++}).jpg';
          }
          used.add(name.toLowerCase());
          files.add(('${b['id']}', paths[k], name));
        }
      }
      if (files.isEmpty) {
        toast('No new bill photos');
        return;
      }
      final zipName = 'DayClose bills upto ${todayIST()}.zip';
      String target;
      if (!isPhone) {
        final folder = await FilePicker.getDirectoryPath(dialogTitle: 'Choose the folder to save the bills bundle');
        if (folder == null) return;
        target = '$folder${Platform.pathSeparator}$zipName';
      } else {
        Directory dir = Directory('/storage/emulated/0/Download');
        if (!await dir.exists()) dir = await getApplicationDocumentsDirectory();
        target = '${dir.path}/$zipName';
      }
      tmp = await Directory.systemTemp.createTemp('dcbundle');
      _say('Preparing download links…');
      final urls = <String, String>{};
      for (var i = 0; i < files.length; i += 100) {
        final part = files.sublist(i, i + 100 > files.length ? files.length : i + 100);
        final signed = await supabase.storage.from('bills').createSignedUrls([for (final f in part) f.$2], 3600);
        for (final s in signed) {
          urls[s.path] = s.signedUrl;
        }
      }
      final enc = ZipFileEncoder();
      enc.create(target);
      final missing = <String>{};
      for (var i = 0; i < files.length; i++) {
        final f = files[i];
        _say('Adding photo ${i + 1} of ${files.length}…');
        try {
          final u = urls[f.$2];
          if (u == null) throw 'no link';
          final r = await http.get(Uri.parse(u));
          if (r.statusCode != 200) throw 'status ${r.statusCode}';
          final local = File('${tmp.path}${Platform.pathSeparator}$i.jpg');
          await local.writeAsBytes(r.bodyBytes);
          await enc.addFile(local, f.$3);
          await local.delete();
        } catch (_) {
          missing.add(f.$1);
        }
      }
      await enc.close();
      final ok = [for (final b in bills) if (_paths(b).isNotEmpty && !missing.contains('${b['id']}')) '${b['id']}'];
      _say('ZIP saved: $target${missing.isNotEmpty ? ' · ${missing.length} bill(s) could not be added and stay in DayClose' : ''}');
      if (!mounted) return;
      final keepText = per == 'week' ? 'this week' : 'this month';
      final sure = await confirmBox(
          context,
          'The bundle is saved here:\n$target\n\nOpen it and check the photos. Is it saved and opening correctly?\n\n'
          'Yes = DayClose remembers these ${ok.length} bills as downloaded and deletes their photos (except $keepText).',
          yes: 'Yes, delete photos',
          no: 'Not yet');
      if (!sure) return;
      for (var i = 0; i < ok.length; i += 200) {
        await supabase.rpc('bills_mark_downloaded', params: {
          'p_ids': ok.sublist(i, i + 200 > ok.length ? ok.length : i + 200),
          'p_bundle': zipName.replaceAll(RegExp(r'\.zip$'), ''),
        });
      }
      _say('Deleting downloaded photos…');
      final c = await freeOldPhotos(per);
      final sp = await refreshBillSpace();
      toast('Bundle done ✓ · $c bill photo(s) deleted');
      if (sp != null && invoiceMb(sp) >= bundleLimitMb() && per == 'fortnight' && mounted) {
        await confirmBox(
            context,
            'Invoice photos still use ${invoiceMb(sp).toStringAsFixed(0)} MB (this month\'s bills).\n'
            'Switch to "By week · keep this week" and tap "Free space now" to keep only this week\'s photos.',
            yes: 'OK',
            no: 'Close');
      }
    } catch (e) {
      fail(e);
    } finally {
      try {
        await tmp?.delete(recursive: true);
      } catch (_) {}
      if (mounted) setState(() => _busy = false);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final per = bundlePeriod();
    final inv = invoiceMb(_sp), lim = bundleLimitMb();
    return Scaffold(
      appBar: AppBar(title: const Text('Bill photos & space')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(12), children: [
              narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SectionCard(title: 'Space used (free limit 1 GB)', children: [
                  KV('Invoice photos', _sp == null ? '—' : '${inv.toStringAsFixed(0)} MB', bold: true),
                  KV('Payment screenshots (kept $proofKeepDays days)',
                      _sp == null ? '—' : '${n(_sp!['proof_mb']).toStringAsFixed(0)} MB'),
                  Text('You are asked to download the bundle when invoice photos reach $lim MB.',
                      style: const TextStyle(color: kMuted, fontSize: 13)),
                  if (_sp != null && inv >= lim) Banner2('Over $lim MB — please download the bundle below.', kind: 'short'),
                ]),
                SectionCard(title: 'Download bundle', children: [
                  Text(
                      'All invoice photos not downloaded before ($_pending bill${_pending == 1 ? '' : 's'}), in one ZIP:\n'
                      '${per == 'week' ? 'Dec-2026_01-07' : 'Dec-2026_01-15'}_Camp → Party name → 2026-12-03.jpg\n'
                      'After you confirm the ZIP is saved, photos are deleted from DayClose except '
                      '${per == 'week' ? 'this week' : 'this month'}. Bill details always stay.',
                      style: const TextStyle(color: kMuted, fontSize: 13)),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'fortnight', label: Text('By fortnight · keep month')),
                      ButtonSegment(value: 'week', label: Text('By week · keep week')),
                    ],
                    selected: {per},
                    onSelectionChanged: _busy ? null : (s) => _setPeriod(s.first),
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _busy || _pending == 0 ? null : _makeBundle,
                    icon: const Icon(Icons.download),
                    label: Text('Download bundle ($_pending bill${_pending == 1 ? '' : 's'})'),
                  ),
                  if (_status.isNotEmpty)
                    Padding(padding: const EdgeInsets.only(top: 8), child: Text(_status, style: const TextStyle(fontSize: 13))),
                  const Text('Best on the computer: it asks where to save the ZIP.',
                      style: TextStyle(color: kMuted, fontSize: 12)),
                ]),
                if (_freeable > 0)
                  SectionCard(title: 'Free space now', children: [
                    Text('$_freeable bill${_freeable == 1 ? '' : 's'} already downloaded and older than '
                        '${per == 'week' ? 'this week' : 'this month'}.',
                        style: const TextStyle(color: kMuted, fontSize: 13)),
                    const SizedBox(height: 8),
                    OutlinedButton(onPressed: _busy ? null : _free, child: const Text('Delete these photos from DayClose')),
                  ]),
              ])),
            ]),
    );
  }
}
