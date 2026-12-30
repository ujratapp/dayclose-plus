import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'alerts.dart';
import 'attendance.dart';
import 'billspace.dart';
import 'bills.dart';
import 'cashbook_import.dart';
import 'chat.dart';
import 'app_lock.dart';
import 'config.dart';
import 'data.dart';
import 'face_page.dart';
import 'pl.dart';
import 'private_pay.dart';
import 'main.dart';
import 'publish_page.dart';
import 'stock.dart';
import 'ui.dart';
import 'updater.dart';

// =====================================================================
// OWNER / MANAGER: bottom bar (phone) or side rail (computer)
// =====================================================================
class AdminShell extends StatefulWidget {
  const AdminShell({super.key});
  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    houseKeep(); // payment screenshots older than 7 days out; storage size for the bundle banner
  }
  static const _dest = [
    (Icons.home_outlined, Icons.home, 'Today'),
    (Icons.list_alt_outlined, Icons.list_alt, 'Reports'),
    (Icons.account_balance_wallet_outlined, Icons.account_balance_wallet, 'Wallet'),
    (Icons.inventory_2_outlined, Icons.inventory_2, 'Stock'),
    (Icons.settings_outlined, Icons.settings, 'Settings'),
  ];

  @override
  Widget build(BuildContext context) {
    final pages = const [HomeTab(), ReportsTab(), WalletTab(), StockTab(), SettingsTab()];
    final wide = MediaQuery.of(context).size.width >= 900;
    final body = IndexedStack(index: _tab, children: pages);
    if (wide) {
      return Scaffold(
        body: Row(children: [
          NavigationRail(
            selectedIndex: _tab,
            labelType: NavigationRailLabelType.all,
            onDestinationSelected: (i) => setState(() => _tab = i),
            leading: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('DC+', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: kTeal)),
            ),
            trailing: Expanded(
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    IconButton.filledTonal(
                      tooltip: 'Check for update',
                      icon: const Icon(Icons.system_update_alt),
                      onPressed: () => checkForUpdate(() => context, tellIfLatest: true),
                    ),
                    const Text('Update', style: TextStyle(fontSize: 12, color: kMuted)),
                    if (App.isOwner) ...[
                      const SizedBox(height: 10),
                      IconButton.filledTonal(
                        tooltip: 'Publish app update',
                        icon: const Icon(Icons.cloud_upload_outlined),
                        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PublishUpdatePage())),
                      ),
                      const Text('Publish', style: TextStyle(fontSize: 12, color: kMuted)),
                    ],
                    const SizedBox(height: 8),
                    Text(appVersion, style: const TextStyle(fontSize: 11, color: kMuted)),
                  ]),
                ),
              ),
            ),
            destinations: [for (final d in _dest) NavigationRailDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3))],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: body),
        ]),
      );
    }
    return Scaffold(
      body: body,
      bottomNavigationBar: NavigationBar(
        height: 74,
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: [for (final d in _dest) NavigationDestination(icon: Icon(d.$1, size: 27), selectedIcon: Icon(d.$2, size: 27), label: d.$3)],
      ),
    );
  }
}

/// Reloads when live data changes; shows a spinner / error.
abstract class LiveState<T extends StatefulWidget> extends State<T> {
  bool loading = true;
  String? error;
  Future<void> fetch();

  @override
  void initState() {
    super.initState();
    App.changes.addListener(_quiet);
    load();
  }

  @override
  void dispose() {
    App.changes.removeListener(_quiet);
    super.dispose();
  }

  void _quiet() => load(quiet: true);

  Future<void> load({bool quiet = false}) async {
    if (!quiet && mounted) setState(() => loading = true);
    try {
      await fetch();
      error = null;
    } catch (e) {
      if (!quiet) error = niceError(e);
    }
    if (mounted) setState(() => loading = false);
  }

  Widget wrap(Widget Function() child) {
    if (loading && error == null && !ready) return const Center(child: CircularProgressIndicator());
    if (error != null && !ready) {
      return Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Banner2(error!, kind: 'short'),
        FilledButton(onPressed: load, child: const Text('Try again')),
      ])));
    }
    return RefreshIndicator(onRefresh: () => load(quiet: true), child: child());
  }

  bool get ready;
}

// =====================================================================
// TODAY
// =====================================================================
class HomeTab extends StatefulWidget {
  const HomeTab({super.key});
  @override
  State<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends LiveState<HomeTab> {
  String _date = todayIST();
  List<Rec>? _days;
  Map<String, dynamic>? _live; // Dwell sales for the QSR tile
  AttData _att = AttData.empty; // staff attendance (Camp, Kondhwa)
  Timer? _liveTimer;
  @override
  bool get ready => _days != null;

  @override
  void initState() {
    super.initState();
    // live sales refresh every 3 minutes
    _liveTimer = Timer.periodic(const Duration(minutes: 3), (_) {
      if (_date == todayIST()) _loadLive(fresh: true);
    });
  }

  @override
  void dispose() {
    _liveTimer?.cancel();
    super.dispose();
  }

  @override
  Future<void> fetch() async {
    final res = await Future.wait<dynamic>([
      supabase.from('day_summary').select().eq('date', _date),
      AttData.load(_date),
    ]);
    _days = rows(res[0]);
    _att = res[1] as AttData;
    _loadLive();
  }

  Future<void> _loadLive({bool fresh = false}) async {
    if (!App.realOutlets.any((o) => hasLiveSales(o, _date))) return;
    final d = _date;
    final w = await dwellSales(d, fresh: fresh);
    if (mounted && d == _date) setState(() => _live = w);
  }

  void _move(int k) {
    final d = addDays(_date, k);
    if (d.compareTo(todayIST()) > 0) return;
    _date = d;
    _live = null;
    load();
  }

  Future<void> _openOutlet(Rec o) async {
    try {
      final d = await supabase.rpc('open_day', params: {'p_outlet': o['id'], 'p_date': _date});
      final day = Map<String, dynamic>.from(d as Map);
      if (!mounted) return;
      if (o['staff_entry'] != true && day['status'] == 'open') {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatPage(outletId: '${o['id']}', date: _date)));
      } else {
        await Navigator.push(context, MaterialPageRoute(builder: (_) => MatchPage(dayId: '${day['id']}')));
      }
      load(quiet: true);
    } catch (e) {
      fail(e);
    }
  }

  /// One WhatsApp message with the day's sales of every outlet.
  String _allOutletsText() {
    final by = {for (final d in _days ?? <Rec>[]) '${d['outlet_id']}': d};
    final lines = <String>['*Day Close · ${fmtDate(_date)}*', ''];
    double totalSale = 0, totalCash = 0, totalOnline = 0, totalExp = 0;
    for (final o in App.realOutlets) {
      final d = by['${o['id']}'];
      final id = '${o['id']}';
      // sale: the POS figure saved on the day, else the live POS sale, else what staff entries say
      double? sale = d?['petpooja_sales'] == null ? null : n(d!['petpooja_sales']);
      var saleNote = '';
      if (sale == null && hasLiveSales(o, _date)) {
        final w = dwellPart(o, _live);
        if (w != null && w['error'] == null && w['total'] != null) {
          sale = n(w['total']);
          saleNote = _date == todayIST() ? ' (live)' : '';
        }
      }
      if (sale == null && d != null && n(d['expected_sales']) != 0) {
        sale = n(d['expected_sales']);
        saleNote = ' (as entered)';
      }
      final cash = n(d?['cash_net']);
      final online = n(d?['online']);
      final exp = n(d?['cash_expenses']) + n(d?['wallet_expenses']) + n(d?['reserve_expenses']);
      totalSale += sale ?? 0;
      totalCash += cash;
      totalOnline += online;
      totalExp += exp;
      lines.add('*${o['name']}*  (${posName(id, _date)})');
      lines.add('Sale - ${sale == null ? 'not yet' : inr(sale)}$saleNote');
      if (cash != 0) lines.add('Cash - ${inr(cash)}');
      if (online != 0) lines.add('Online - ${inr(online)}');
      if (exp != 0) lines.add('Expenses - ${inr(exp)}');
      final diff = n(d?['difference']);
      if (d?['difference'] != null && diff != 0) lines.add(diff > 0 ? 'Short - ${inr(diff)}' : 'Excess - ${inr(-diff)}');
      if (d != null && d['status'] == 'locked') lines.add('✅ Locked');
      lines.add('');
    }
    lines.add('*Total sale - ${inr(totalSale)}*');
    if (totalCash != 0) lines.add('Total cash - ${inr(totalCash)}');
    if (totalOnline != 0) lines.add('Total online - ${inr(totalOnline)}');
    if (totalExp != 0) lines.add('Total expenses - ${inr(totalExp)}');
    return lines.join('\n');
  }

  Future<void> _shareAll() async {
    if (App.realOutlets.any((o) => hasLiveSales(o, _date)) && _live == null) await _loadLive(fresh: true);
    await launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(_allOutletsText())}'),
        mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      floatingActionButton: _days == null
          ? null
          : FloatingActionButton.extended(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
              onPressed: _shareAll,
              icon: const Icon(Icons.send),
              label: const Text('All outlets → WhatsApp', style: TextStyle(fontWeight: FontWeight.w700)),
            ),
      appBar: AppBar(
        toolbarHeight: 64,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${App.profile?['name'] ?? 'Central Manager'}', style: const TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
          const Text('Day Close', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        ]),
        actions: [
          IconButton(
              onPressed: () => checkForUpdate(() => context, tellIfLatest: true), icon: const Icon(Icons.system_update_alt), tooltip: 'Check for update'),
          IconButton(onPressed: () => appLockDialog(context), icon: const Icon(Icons.fingerprint), tooltip: 'Fingerprint lock'),
          IconButton(onPressed: () => signOut(context), icon: const Icon(Icons.logout), tooltip: 'Logout'),
          IconButton(onPressed: () => _move(-1), icon: const Icon(Icons.chevron_left)),
          Center(child: SizedBox(width: 96, child: Text(fmtDate(_date), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)))),
          IconButton(onPressed: _date.compareTo(todayIST()) >= 0 ? null : () => _move(1), icon: const Icon(Icons.chevron_right)),
        ],
      ),
      body: wrap(() {
        final by = {for (final d in _days!) '${d['outlet_id']}': d};
        final reviews = _days!.fold<double>(0, (a, d) => a + n(d['review_count']));
        return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 90), children: [
          narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (App.isAdmin) const HealthCard(),
            if (reviews > 0) Banner2('${reviews.toInt()} new item(s) added by staff — check their category in the outlet\'s match screen.'),
            if (_att.pending > 0)
              Banner2('⏳ ${_att.pending} selfie punch(es) waiting for your OK — tap to approve', kind: 'short', onTap: () async {
                await showAttDetail(context, _date);
                load(quiet: true);
              }),
            if (_att.staff.isNotEmpty)
              _att.notIn().isEmpty
                  ? const Banner2('👥 All staff punched in ✓', kind: 'ok')
                  : Banner2('👥 ${(_date.compareTo(todayIST()) < 0 || istHour() >= 12) ? 'Absent today' : 'Not punched in yet'}: ${_att.notIn().map((p) => p['name']).join(', ')}',
                      kind: (_date.compareTo(todayIST()) < 0 || istHour() >= 12) ? 'short' : 'note'),
            if (billSpace != null && invoiceMb() >= bundleLimitMb())
              Banner2('📦 Invoice photos use ${invoiceMb().toStringAsFixed(0)} MB of the free 1 GB — tap to download the bills bundle',
                  kind: 'short',
                  onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const BillSpacePage()))),
            LayoutBuilder(builder: (context, c) {
              final cols = c.maxWidth >= 760 ? 4 : 2;
              return GridView.count(
                crossAxisCount: cols,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                // taller than wide when a tile shows live sales, so it all fits without scrolling sideways
                childAspectRatio: _att.staff.isNotEmpty ? 0.64 : (App.realOutlets.any(hasLiveSales) ? 0.78 : 1),
                children: [for (final o in App.realOutlets) _tile(o, by['${o['id']}'])],
              );
            }),
          ])),
        ]);
      }),
    );
  }

  Widget _tile(Rec o, Rec? d) {
    String line;
    String big = '';
    if (d == null || n(d['entry_count']) == 0) {
      line = o['staff_entry'] == true ? 'Waiting for staff' : 'You enter this outlet';
    } else {
      line = '${n(d['entry_count']).toInt()} entries · should be ${inr(d['expected_sales'])}';
      if (d['difference'] != null && ['mismatch', 'matched', 'locked'].contains(d['status'])) big = diffText(d['difference']);
    }
    final diff = n(d?['difference']);
    final col = diff > 0 ? kShort : (diff < 0 ? kExcess : kTealD);
    final name = '${o['name'] ?? '?'}';
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22), side: const BorderSide(color: kLine)),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => _openOutlet(o),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            CircleAvatar(
                radius: 23,
                backgroundColor: kTealL,
                child: Text(name.isEmpty ? '?' : name[0], style: const TextStyle(color: kTealD, fontWeight: FontWeight.w800, fontSize: 22))),
            const SizedBox(height: 6),
            Text(name, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            StatusBadge('${d?['status'] ?? 'open'}'),
            const SizedBox(height: 4),
            if (big.isNotEmpty)
              Text(big, textAlign: TextAlign.center, style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: col))
            else
              Text(line, textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(color: kMuted, fontSize: 12)),
            if (d?['status'] == 'submitted')
              Text('Enter ${posName('${o['id']}', _date)} sales', textAlign: TextAlign.center, style: const TextStyle(color: kNoteT, fontSize: 12, fontWeight: FontWeight.w600)),
            AttTileLine(data: _att, outletId: '${o['id']}', date: _date),
            if (hasLiveSales(o, _date)) LiveSalesBox(date: _date, data: dwellPart(o, _live)),
          ]),
        ),
      ),
    );
  }
}

// =====================================================================
// MATCH (Petpooja)
// =====================================================================
class MatchPage extends StatefulWidget {
  final String dayId;
  const MatchPage({super.key, required this.dayId});
  @override
  State<MatchPage> createState() => _MatchPageState();
}

class _MatchPageState extends LiveState<MatchPage> {
  Rec? _d;
  List<Rec> _ents = [];
  double _wal = 0;
  List<Map<String, dynamic>> _priv = []; // 🔒 owner's admin-wallet payments for this outlet & day
  Set<String> _bills = {};
  final _pp = TextEditingController();
  bool _busy = false;
  // QSR bills in Dwell POS: its sales total comes from Dwell automatically
  Map<String, dynamic>? _dwell;
  bool _dwellBusy = false;
  bool get _isDwell => hasLiveSales(App.outlet('${_d?['outlet_id']}') ?? const <String, dynamic>{}, '${_d?['date']}');
  String get _pos => posName('${_d?['outlet_id']}', '${_d?['date']}');
  @override
  bool get ready => _d != null;

  Future<void> _loadDwell({bool force = false}) async {
    final d = _d;
    if (d == null || !_isDwell || d['status'] == 'locked') return;
    if (_dwell != null && !force) return;
    setState(() => _dwellBusy = true);
    final out = dwellPart(App.outlet('${d['outlet_id']}'), await dwellSales('${d['date']}', fresh: force))!;
    if (!mounted) return;
    setState(() {
      _dwell = out;
      _dwellBusy = false;
      if (out['error'] == null && _pp.text.trim().isEmpty && d['petpooja_sales'] == null) {
        _pp.text = qtyText(out['total']);
      }
    });
  }

  @override
  void dispose() {
    _pp.dispose();
    super.dispose();
  }

  @override
  Future<void> fetch() async {
    final res = await Future.wait(<Future<dynamic>>[
      supabase.from('day_summary').select().eq('id', widget.dayId).single(),
      supabase.from('entries').select().eq('day_id', widget.dayId).order('created_at'),
    ]);
    final d = Map<String, dynamic>.from(res[0] as Map);
    _ents = rows(res[1]);
    final more = await Future.wait(<Future<dynamic>>[
      supabase.rpc('wallet_balance', params: {'p_outlet': d['outlet_id'], 'p_date': d['date']}),
      billEntrySet('${d['outlet_id']}', '${d['date']}'),
    ]);
    _wal = n(more[0]);
    _bills = more[1] as Set<String>;
    _priv = App.isAdmin ? (await privList('${d['date']}')).where((x) => x['place'] == '${d['outlet_id']}' && x['date'] == '${d['date']}').toList() : [];
    if (_d == null || _d!['petpooja_sales'] != d['petpooja_sales']) _pp.text = d['petpooja_sales'] == null ? '' : qtyText(d['petpooja_sales']);
    _d = d;
    if (_dwell == null) Future.microtask(_loadDwell);
  }

  Future<void> _rpc(String fn, Map<String, dynamic> p, [String? ok]) async {
    setState(() => _busy = true);
    try {
      await supabase.rpc(fn, params: p);
      if (ok != null) toast(ok);
      await load(quiet: true);
    } catch (e) {
      fail(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _match() async {
    if (_pp.text.trim().isEmpty) return toast('Enter the sales total');
    await _rpc('match_day', {'p_day': widget.dayId, 'p_petpooja': n(_pp.text)}, 'Result sent to outlet ✓');
  }

  Future<void> _lock() async {
    final diff = n(_d!['difference']);
    if (diff == 0) return _rpc('lock_day', {'p_day': widget.dayId, 'p_note': null}, 'Day locked ✓');
    final ok = await showForm(context,
        title: 'Accept ${diffText(diff)}?',
        fields: [FF('note', 'Reason / note (optional)')],
        note: 'The difference stays recorded in reports.',
        saveLabel: 'Accept & lock',
        onSave: (v) async {
          final note = '${v['note']}';
          await supabase.rpc('lock_day', params: {'p_day': widget.dayId, 'p_note': note.isEmpty ? null : note});
        });
    if (ok) load(quiet: true);
  }

  Future<void> _editOpening() async {
    final ok = await showForm(context,
        title: 'Opening cash',
        fields: [FF('amt', 'Opening cash (₹)', type: 'number', value: n(_d!['opening_cash']))],
        note: "Normally this is yesterday's closing cash. Change it only for the first day or a correction.",
        onSave: (v) async => supabase.rpc('set_opening', params: {'p_day': widget.dayId, 'p_amount': v['amt'] ?? 0}));
    if (ok) load(quiet: true);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: d == null
            ? const Text('Match')
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${d['outlet_name']} · Match', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                Text(fmtDate('${d['date']}'), style: const TextStyle(fontSize: 13, color: Color(0xFFB9C7C0))),
              ]),
        actions: [if (d != null) Padding(padding: const EdgeInsets.only(right: 12), child: Center(child: StatusBadge('${d['status']}')))],
      ),
      body: wrap(() => ListView(padding: const EdgeInsets.all(12), children: [narrow(_content(), max: 900)])),
    );
  }

  Widget _group(String title, List<Rec> list) {
    if (list.isEmpty) return const SizedBox.shrink();
    final expCats = App.cats.where((c) => c['kind'] == 'expense' && c['active'] == true).toList();
    return SectionCard(title: title, children: [
      for (final e in list)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text('${e['label']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                  if (e['needs_review'] == true) const Padding(padding: EdgeInsets.only(left: 6), child: Pill('new', bg: kNote, fg: kNoteT)),
                ]),
                if (e['kind'] == 'expense')
                  DropdownButton<String>(
                    isDense: true,
                    isExpanded: true,
                    value: expCats.any((c) => c['id'] == e['category_id']) ? '${e['category_id']}' : null,
                    hint: const Text('Category'),
                    items: [for (final c in expCats) DropdownMenuItem(value: '${c['id']}', child: Text('${c['name']}', overflow: TextOverflow.ellipsis))],
                    onChanged: (v) async {
                      try {
                        await supabase.from('entries').update({'category_id': v, 'needs_review': false}).eq('id', e['id']);
                        toast('Category saved ✓');
                        load(quiet: true);
                      } catch (err) {
                        fail(err);
                      }
                    },
                  )
                else
                  Text(tagOf(e), style: const TextStyle(color: kMuted, fontSize: 12)),
              ]),
            ),
            if (_bills.contains(e['id'])) TextButton(onPressed: () => showBillForEntry(context, '${e['id']}'), child: const Text('🧾 Bill')),
            if (e['proof_path'] != null)
              TextButton(onPressed: () => showProof(context, '${e['proof_path']}'), child: const Text('📎 Proof')),
            const SizedBox(width: 6),
            Text(inr(e['amount']), style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
    ]);
  }

  Widget _dwellLine(Rec d) {
    final w = _dwell;
    final refresh = TextButton(onPressed: _dwellBusy ? null : () => _loadDwell(force: true), child: Text(w?['error'] != null ? 'Try again' : 'Refresh'));
    if (_dwellBusy && w == null) {
      return const Padding(padding: EdgeInsets.only(top: 8), child: Text('Getting sales from Dwell…', style: TextStyle(color: kMuted)));
    }
    if (w == null) return const SizedBox.shrink();
    if (w['error'] != null) {
      return Row(children: [
        Expanded(child: Text('Dwell: ${w['error']}', style: const TextStyle(color: kRed))),
        refresh,
      ]);
    }
    final counters = (w['counters'] as List? ?? []).cast<Map>();
    final differs = d['petpooja_sales'] != null && n(d['petpooja_sales']) != n(w['total']);
    return Row(children: [
      Expanded(
        child: Text(
          'From Dwell: ${inr(w['total'])} · ${w['bills']} bills'
          '${counters.length > 1 ? ' (${counters.map((c) => '${'${c['name']}'.replaceFirst('Wrapstick-', '')} ${inr(c['total'])}').join(', ')})' : ''}'
          '${differs ? ' · different from the matched figure' : ''}',
          style: TextStyle(color: differs ? kRed : kMuted),
        ),
      ),
      refresh,
    ]);
  }

  // WhatsApp day summary. Purchase = stock bought; every other paid-out category is Expenses.
  static const _purchaseCats = ['vegetables', 'grocery', 'dairy & bakery', 'meat & frozen', 'disposables & packaging', 'supplier payment'];
  String _shareText(Rec d) {
    String catName(Rec e) => '${App.cats.where((c) => c['id'] == e['category_id']).firstOrNull?['name'] ?? ''}'.trim().toLowerCase();
    bool isPurchase(Rec e) => _purchaseCats.contains(catName(e));
    double sum(bool Function(Rec) f) => _ents.where(f).fold<double>(0, (a, e) => a + n(e['amount']));
    final expenses = sum((e) => e['kind'] == 'expense' && !isPurchase(e));
    final purchase = sum((e) => e['kind'] == 'expense' && isPurchase(e));
    final comp = sum((e) => e['kind'] == 'adjustment' && e['sub'] == 'complimentary');
    final sale = d['petpooja_sales'] ?? (_dwell != null && _dwell!['error'] == null ? _dwell!['total'] : null);
    final lines = ['*${d['outlet_name']} · ${fmtDate('${d['date']}')}*'];
    void add(String label, dynamic v) { if (v != null && n(v) != 0) lines.add('$label - ${inr(v)}'); }
    add('Expenses', expenses);
    // 🔒 owner's admin-wallet payments (the share is only made by admins)
    for (final x in _priv) {
      lines.add('Admin wallet 🔒 - ${inr(x['amount'])} (${'${x['label']}'.replaceAll(RegExp(r' \(UJRAT\)$'), '')})');
    }
    add('Purchase', purchase);
    add('Staff complimentary order', comp);
    String cn(dynamic l) => '${l ?? ''}'.replaceFirst(RegExp(r'^Udhaar( received)?\s*·\s*'), '');
    final cg = _ents.where((e) => e['kind'] == 'adjustment' && e['sub'] == 'credit').toList();
    final cp = _ents.where((e) => e['kind'] == 'adjustment' && e['sub'] == 'credit_paid').toList();
    if (cg.isNotEmpty) lines.add('Udhaar given - ${inr(cg.fold<double>(0, (a, e) => a + n(e['amount'])))} (${cg.map((e) => cn(e['label'])).join(', ')})');
    if (cp.isNotEmpty) lines.add('Udhaar received - ${inr(cp.fold<double>(0, (a, e) => a + n(e['amount'])))} (${cp.map((e) => cn(e['label'])).join(', ')})');
    add('Cash in hand', d['cash_net']);
    add('Online / PP', d['online']);
    add('Sale ($_pos)', sale);
    final diff = n(d['difference']);
    if (d['difference'] != null && diff != 0) lines.add(diff > 0 ? 'Short - ${inr(diff)}' : 'Excess - ${inr(-diff)}');
    return lines.join('\n');
  }

  Widget _content() {
    final d = _d!;
    final locked = d['status'] == 'locked';
    final hasPP = d['petpooja_sales'] != null;
    final diff = n(d['difference']);
    final staffOutlet = App.outlet('${d['outlet_id']}')?['staff_entry'] == true;
    final wa = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(_shareText(d))}');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (d['status'] == 'open' && staffOutlet) const Banner2('Staff have not closed this day yet.'),
      if (d['status'] == 'submitted') Banner2('${d['outlet_name']} has closed the day. Enter $_pos sales to match.'),
      SectionCard(children: [
        Text('$_pos total sales – ${d['outlet_name']} (₹)', style: const TextStyle(color: kMuted)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _pp,
              enabled: !locked,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
              decoration: const InputDecoration(prefixText: '₹ ', hintText: '0'),
              onSubmitted: (_) => _match(),
            ),
          ),
          if (!locked) ...[
            const SizedBox(width: 8),
            FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(100, 62)), onPressed: _busy ? null : _match, child: const Text('Match')),
          ],
        ]),
        if (_isDwell && !locked) _dwellLine(d),
      ]),
      if (hasPP)
        Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: diff > 0 ? kShortL : (diff < 0 ? kExcessL : kTealL), borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('RESULT', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kMuted)),
            Text(diffText(d['difference']),
                style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: diff > 0 ? kShort : (diff < 0 ? kExcess : kTealD))),
            Text(diff > 0
                ? 'Cash missing or an expense not entered.'
                : diff < 0
                    ? 'Unbilled sale or a wrong entry.'
                    : 'Cash, online and $_pos agree.'),
          ]),
        ),
      SectionCard(title: 'Sales match', children: [
        KV('Cash in hand (after expenses)', inr(d['cash_net'])),
        KV("+ Paid from today's cash", inr(d['cash_expenses'])),
        KV('+ Online (PP)', inr(d['online'])),
        KV('+ Ownly / aggregator', inr(d['aggregator'])),
        KV('+ Cancelled bills', inr(d['cancelled'])),
        if (App.settings['comp_in_petpooja'] == true) KV('+ Complimentary', inr(d['complimentary'])),
        if (n(d['credit_given']) != 0) KV('+ Udhaar given (pay later)', inr(d['credit_given'])),
        if (n(d['credit_received']) != 0) KV('− Udhaar received (old bills)', inr(-n(d['credit_received']))),
        const Divider(),
        KV('$_pos should show', inr(d['expected_sales']), bold: true),
        if (hasPP) KV('$_pos shows', inr(d['petpooja_sales']), bold: true),
      ]),
      SectionCard(title: 'Cash & wallet (carried forward)', children: [
        KV('Opening cash (reserve brought forward)', inr(d['opening_cash'])),
        if (locked)
          const Text('Unlock the day (button at the bottom) to change the opening cash.', style: TextStyle(color: kMuted, fontSize: 12))
        else
          Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(onPressed: _editOpening, child: const Text('✎ Change opening cash'))),
        KV('+ Cash in hand (today)', inr(d['cash_net'])),
        if (n(d['other_income_cash']) != 0) KV('+ Other income in cash (oil / gatta)', inr(d['other_income_cash'])),
        if (n(d['reserve_expenses']) != 0) KV('− Paid from reserve cash', inr(d['reserve_expenses'])),
        const Divider(),
        KV('Closing cash', inr(d['closing_cash']), bold: true),
        KV('Wallet balance', inr(_wal)),
        KV('Wallet spent today', inr(d['wallet_expenses'])),
      ]),
      _group('Sales', _ents.where((e) => e['kind'] == 'sale' && e['sub'] != 'other').toList()),
      _group('Other income — oil / gatta (not in match)', _ents.where((e) => e['kind'] == 'sale' && e['sub'] == 'other').toList()),
      _group('Adjustments', _ents.where((e) => e['kind'] == 'adjustment').toList()),
      _group("Paid from today's cash (in match)", _ents.where((e) => e['kind'] == 'expense' && e['mode'] == 'cash').toList()),
      _group('Paid from reserve cash (not in match)', _ents.where((e) => e['kind'] == 'expense' && e['mode'] == 'reserve').toList()),
      _group('Wallet / bank payments (not in match)', _ents.where((e) => e['kind'] == 'expense' && !['cash', 'reserve'].contains(e['mode'])).toList()),
      if (_priv.isNotEmpty)
        Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: kWalletL, borderRadius: BorderRadius.circular(14), border: Border.all(color: kWallet.withValues(alpha: 0.6), width: 1.5)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('🔒 Private · admin wallet (not in match) · only you see this', style: TextStyle(color: kWallet, fontWeight: FontWeight.w700, fontSize: 13)),
            for (final x in _priv)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(child: Text('${x['label']}${'${x['note'] ?? ''}'.isNotEmpty ? ' · ${x['note']}' : ''}')),
                  Text(inr(x['amount']), style: const TextStyle(fontWeight: FontWeight.w800)),
                ]),
              ),
          ]),
        ),
      if ('${d['note'] ?? ''}'.isNotEmpty) Banner2('Note: ${d['note']}'),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton(
          onPressed: () async {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => ChatPage(outletId: '${d['outlet_id']}', date: '${d['date']}')));
            load(quiet: true);
          },
          child: const Text('Add / edit entries'),
        ),
        OutlinedButton(onPressed: () => launchUrl(wa, mode: LaunchMode.externalApplication), child: const Text('📤 Share to WhatsApp')),
        if (locked)
          OutlinedButton(onPressed: _busy ? null : () => _rpc('unlock_day', {'p_day': widget.dayId}), child: const Text('Unlock'))
        else if (hasPP)
          FilledButton(style: FilledButton.styleFrom(backgroundColor: kBtnDark), onPressed: _busy ? null : _lock, child: Text(diff != 0 ? 'Accept & lock' : 'Lock day')),
      ]),
    ]);
  }
}

// =====================================================================
// REPORTS
// =====================================================================
class ReportsTab extends StatefulWidget {
  const ReportsTab({super.key});
  @override
  State<ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends LiveState<ReportsTab> {
  late String _to = todayIST();
  late String _from = '${_to.substring(0, 8)}01';
  String _outlet = '';
  List<Rec>? _days;
  List<Rec> _ents = [];
  @override
  bool get ready => _days != null;

  @override
  Future<void> fetch() async {
    var q = supabase.from('day_summary').select().gte('date', _from).lte('date', _to);
    var qe = supabase.from('entries').select('date,outlet_id,kind,sub,mode,label,amount,category_id').gte('date', _from).lte('date', _to);
    if (_outlet.isNotEmpty) {
      q = q.eq('outlet_id', _outlet);
      qe = qe.eq('outlet_id', _outlet);
    }
    final res = await Future.wait(<Future<dynamic>>[q.order('date', ascending: false).limit(2000), qe.limit(20000)]);
    _days = rows(res[0]);
    _ents = rows(res[1]);
  }

  Future<void> _pickDate(bool from) async {
    final cur = DateTime.parse(from ? _from : _to);
    final d = await showDatePicker(context: context, initialDate: cur, firstDate: DateTime(2024), lastDate: DateTime(2035));
    if (d == null) return;
    final s = '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
    setState(() => from ? _from = s : _to = s);
    load();
  }

  Future<void> _csvDays() => saveCsv('DayClose_days_${_from}_to_$_to.csv', [
        ['Date', 'Outlet', 'Status', 'Opening cash', 'Cash in hand', "Paid from today's cash", 'Online', 'Aggregator', 'Cancelled', 'Complimentary', 'Paid from reserve cash', 'Wallet expenses', 'Should be (Petpooja)', 'Petpooja', 'Difference (+short/-excess)', 'Closing cash', 'Note'],
        for (final d in _days!)
          [d['date'], d['outlet_name'], d['status'], d['opening_cash'], d['cash_net'], d['cash_expenses'], d['online'], d['aggregator'], d['cancelled'], d['complimentary'], d['reserve_expenses'], d['wallet_expenses'], d['expected_sales'], d['petpooja_sales'], d['difference'], d['closing_cash'], d['note']],
      ]);

  Future<void> _csvEntries() {
    final list = [..._ents]..sort((a, b) => '${a['date']}'.compareTo('${b['date']}'));
    return saveCsv('DayClose_entries_${_from}_to_$_to.csv', [
      ['Date', 'Outlet', 'Type', 'Sub-type', 'Paid by', 'Group', 'Category', 'Description', 'Amount'],
      for (final e in list)
        () {
          final c = App.cat(e['category_id'] as String?);
          return [e['date'], App.outletName(e['outlet_id'] as String?), e['kind'], e['sub'], e['mode'], c?['grp'], c?['name'], e['label'], e['amount']];
        }(),
    ]);
  }

  Future<void> _csvBills() async {
    try {
      var q = supabase.from('bill_items').select().gte('date', _from).lte('date', _to);
      if (_outlet.isNotEmpty) q = q.eq('outlet_id', _outlet);
      final data = rows(await q.order('date').limit(20000));
      if (data.isEmpty) return toast('No bill items in this range');
      await saveCsv('DayClose_bill_items_${_from}_to_$_to.csv', [
        ['Date', 'Outlet', 'Party', 'Item', 'Qty', 'Unit', 'Rate', 'Amount'],
        for (final i in data) [i['date'], App.outletName(i['outlet_id'] as String?), i['party_name'], i['name'], i['qty'], i['unit'], i['rate'], i['amount']],
      ]);
    } catch (e) {
      fail(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Reports', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text('${fmtDate(_from)} – ${fmtDate(_to)}', style: const TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
        ]),
        toolbarHeight: 64,
      ),
      body: wrap(() => ListView(padding: const EdgeInsets.all(12), children: [narrow(_content())])),
    );
  }

  Widget _content() {
    final days = _days!;
    double t(String k) => days.fold<double>(0, (a, d) => a + n(d[k]));
    final sales = t('cash_net') + t('cash_expenses') + t('online') + t('aggregator');
    final exp = _ents.where((e) => e['kind'] == 'expense').toList();
    final expTotal = exp.fold<double>(0, (a, e) => a + n(e['amount']));
    final short = days.where((d) => n(d['difference']) > 0).fold<double>(0, (a, d) => a + n(d['difference']));
    final excess = days.where((d) => n(d['difference']) < 0).fold<double>(0, (a, d) => a - n(d['difference']));
    final byCat = <String, double>{};
    for (final e in exp) {
      final c = App.cat(e['category_id'] as String?);
      final k = c == null ? 'Uncategorised' : '${c['grp']} › ${c['name']}';
      byCat[k] = (byCat[k] ?? 0) + n(e['amount']);
    }
    final catRows = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final comp = _ents.where((e) => e['sub'] == 'complimentary').fold<double>(0, (a, e) => a + n(e['amount']));

    Widget stat(String k, String v, {String? sub, Color? bg, Color? fg}) => SizedBox(
          width: 260,
          child: SectionCard(color: bg, title: k, children: [
            Text(v, style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: fg)),
            if (sub != null) Text(sub, style: TextStyle(fontSize: 12, color: fg ?? kMuted)),
          ]),
        );

    const th = TextStyle(fontWeight: FontWeight.w700, color: kMuted, fontSize: 12);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (App.isAdmin)
        SectionCard(title: 'Month end', children: [
          Row(children: [
            Expanded(child: FilledButton(onPressed: () => openPL(context), child: const Text('📊 Generate P&L (month end)'))),
            const SizedBox(width: 8),
            Expanded(child: OutlinedButton(onPressed: () => openLastPL(context), child: const Text('Last P&L'))),
          ]),
        ]),
      SectionCard(children: [
        Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          OutlinedButton.icon(onPressed: () => _pickDate(true), icon: const Icon(Icons.calendar_month, size: 18), label: Text('From ${fmtDate(_from)}')),
          OutlinedButton.icon(onPressed: () => _pickDate(false), icon: const Icon(Icons.calendar_month, size: 18), label: Text('To ${fmtDate(_to)}')),
          SizedBox(
            width: 200,
            child: DropdownButtonFormField<String>(
              initialValue: _outlet,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Outlet', isDense: true),
              items: [
                const DropdownMenuItem(value: '', child: Text('All outlets')),
                for (final o in App.outlets) DropdownMenuItem(value: '${o['id']}', child: Text('${o['name']}')),
              ],
              onChanged: (v) {
                _outlet = v ?? '';
                load();
              },
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(onPressed: _csvDays, child: const Text('Days → Excel (CSV)')),
          OutlinedButton(onPressed: _csvEntries, child: const Text('All entries → Excel (CSV)')),
          OutlinedButton(onPressed: _csvBills, child: const Text('Bill items & prices → Excel (CSV)')),
        ]),
      ]),
      Wrap(spacing: 10, children: [
        stat('Sales received', inr(sales)),
        stat('Expenses entered', inr(expTotal)),
        stat('Sales − expenses', inr(sales - expTotal), sub: 'Before Store invoices & salaries (Phase 2–3)'),
        stat('Short / Excess', '${inr(short)} short', sub: '${inr(excess)} excess', bg: kShortL, fg: kShort),
      ]),
      SectionCard(title: 'Expenses by category', children: [
        if (catRows.isEmpty) const Text('No expenses', style: TextStyle(color: kMuted)),
        for (final r in catRows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Expanded(child: Text(r.key)),
              SizedBox(width: 110, child: Text(inr(r.value), textAlign: TextAlign.right)),
              SizedBox(width: 50, child: Text('${expTotal == 0 ? 0 : (r.value / expTotal * 100).round()}%', textAlign: TextAlign.right, style: const TextStyle(color: kMuted))),
            ]),
          ),
        if (comp > 0) ...[const Divider(), KV('Staff food (complimentary, at menu value)', inr(comp))],
      ]),
      SectionCard(title: 'Days', children: [
        if (days.isEmpty) const Text('No days in this range', style: TextStyle(color: kMuted)),
        if (days.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              showCheckboxColumn: false,
              columnSpacing: 18,
              headingTextStyle: th,
              columns: const [
                DataColumn(label: Text('Date')),
                DataColumn(label: Text('Outlet')),
                DataColumn(label: Text('Status')),
                DataColumn(label: Text('Should be'), numeric: true),
                DataColumn(label: Text('Petpooja'), numeric: true),
                DataColumn(label: Text('Difference'), numeric: true),
                DataColumn(label: Text('Cash exp.'), numeric: true),
                DataColumn(label: Text('Wallet exp.'), numeric: true),
                DataColumn(label: Text('Closing cash'), numeric: true),
              ],
              rows: [
                for (final d in days)
                  DataRow(
                    onSelectChanged: (_) async {
                      await Navigator.push(context, MaterialPageRoute(builder: (_) => MatchPage(dayId: '${d['id']}')));
                      load(quiet: true);
                    },
                    cells: [
                      DataCell(Text(fmtDate('${d['date']}'))),
                      DataCell(Text('${d['outlet_name']}')),
                      DataCell(StatusBadge('${d['status']}')),
                      DataCell(Text(inr(d['expected_sales']))),
                      DataCell(Text(d['petpooja_sales'] == null ? '—' : inr(d['petpooja_sales']))),
                      DataCell(Text(d['difference'] == null ? '—' : diffText(d['difference']),
                          style: TextStyle(color: n(d['difference']) > 0 ? kShort : (n(d['difference']) < 0 ? kExcess : kInk)))),
                      DataCell(Text(inr(d['cash_expenses']))),
                      DataCell(Text(inr(d['wallet_expenses']))),
                      DataCell(Text(inr(d['closing_cash']))),
                    ],
                  ),
              ],
            ),
          ),
      ]),
    ]);
  }
}

// =====================================================================
// WALLET
// =====================================================================
class WalletTab extends StatefulWidget {
  const WalletTab({super.key});
  @override
  State<WalletTab> createState() => _WalletTabState();
}

class _WalletTabState extends LiveState<WalletTab> {
  List<double>? _bals;
  List<Rec> _tx = [], _pay = [], _cb = [];
  bool _cbOn = false;
  @override
  bool get ready => _bals != null;

  @override
  Future<void> fetch() async {
    final outs = App.realOutlets;
    final res = await Future.wait(<Future<dynamic>>[
      for (final o in outs) supabase.rpc('wallet_balance', params: {'p_outlet': o['id'], 'p_date': todayIST()}),
      supabase.from('wallet_txns').select().order('date', ascending: false).order('created_at', ascending: false).limit(40),
      supabase.from('entries').select().eq('kind', 'expense').eq('mode', 'wallet').order('date', ascending: false).order('created_at', ascending: false).limit(60),
    ]);
    _bals = [for (var i = 0; i < outs.length; i++) n(res[i])];
    _tx = rows(res[outs.length]);
    _pay = rows(res[outs.length + 1]);
    try {
      _cb = rows(await supabase.from('cashbook_events').select('id,type,status,info,amount,txn_date,outlet_id,phone,received_at,payload').order('received_at', ascending: false).limit(60));
      _cbOn = true;
    } catch (_) {
      _cbOn = false;
    }
  }

  String _cbWho(Rec e) {
    final d = (e['payload'] is Map ? (e['payload'] as Map)['data'] : null) as Map?;
    final m = d?['merchant'] is Map ? (d!['merchant'] as Map)['name'] : null;
    final w = '${m ?? d?['upi_remark'] ?? d?['note'] ?? ''}';
    if (w.isNotEmpty) return w;
    return {'virtual_account.transfer.out': 'Top-up', 'virtual_account.transfer.in': 'Taken back', 'virtual_account.loaded': 'Main account loaded'}[e['type']] ?? '${e['type']}';
  }

  static Map<String, int>? _cbLast;
  bool _cbBusy = false;

  Future<void> _cbImport() async {
    setState(() => _cbBusy = true);
    try {
      final t = await importCashbookFile(progress: (m) => toast(m));
      if (t != null) {
        _cbLast = t;
        toast('CashBook: ${t['added']} added, ${t['matched']} matched, ${t['seen_before']} already there', ms: 5000);
      }
    } catch (err) {
      toast('$err', ms: 5000);
    }
    if (mounted) setState(() => _cbBusy = false);
    load(quiet: true);
  }

  Future<void> _cbRetry(Rec e) async {
    try {
      final r = await supabase.rpc('cashbook_retry', params: {'p_event_id': e['id']});
      toast(r == 'done' ? 'Entered ✓' : r == 'held' ? 'Day is still locked' : 'Could not enter — see note');
    } catch (err) {
      toast('$err');
    }
    load(quiet: true);
  }

  Future<void> _cbDismiss(Rec e) async {
    if (!await confirmBox(context, 'Mark this CashBook item as entered by hand?')) return;
    try {
      await supabase.rpc('cashbook_dismiss', params: {'p_event_id': e['id']});
    } catch (err) {
      toast('$err');
    }
    load(quiet: true);
  }

  Widget _cbCard() {
    final bad = _cb.where((e) => ['held', 'error', 'unverified'].contains(e['status'])).toList();
    String last = 'No message from CashBook yet';
    if (_cb.isNotEmpty) {
      final t = DateTime.tryParse('${_cb.first['received_at']}')?.toLocal();
      if (t != null) last = 'Last message ${fmtDate(t.toIso8601String().substring(0, 10))} ${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    }
    final L = _cbLast;
    return SectionCard(title: 'CashBook', children: [
      FilledButton.icon(
        onPressed: _cbBusy ? null : _cbImport,
        icon: const Icon(Icons.upload_file),
        label: Text(_cbBusy ? 'Importing…' : 'Import CashBook file (Excel)'),
      ),
      const SizedBox(height: 6),
      const Text('CashBook → All Reports → Generate New Report → Consolidated Company Account Statement → Excel. '
          'Pick the file here. Old rows are skipped, so any date range is fine.',
          style: TextStyle(color: kMuted, fontSize: 12)),
      if (L != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
              'Last import: ${L['added']} added · ${L['matched']} matched with entries made by hand · ${L['seen_before']} already imported'
              '${L['to_check']! > 0 ? ' · ${L['to_check']} need a category (⚠ below)' : ''}'
              '${L['held']! > 0 ? ' · ${L['held']} on locked days' : ''}${L['errors']! > 0 ? ' · ${L['errors']} errors' : ''}',
              style: const TextStyle(color: kTealD, fontWeight: FontWeight.w600)),
        ),
      const SizedBox(height: 6),
      Text(last, style: const TextStyle(color: kMuted, fontSize: 12)),
      if (bad.isEmpty && _cb.isNotEmpty)
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('✓ Everything from CashBook is entered', style: TextStyle(color: kTealD))),
      for (final e in bad)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(_cbWho(e), style: const TextStyle(fontWeight: FontWeight.w600))),
              if (e['amount'] != null) Text(inr(e['amount']), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            Text('${e['outlet_id'] != null ? App.outletName(e['outlet_id'] as String?) : (e['phone'] ?? '')}'
                '${e['txn_date'] != null ? ' · ${fmtDate('${e['txn_date']}')}' : ''} · ${e['info'] ?? e['status']}',
                style: const TextStyle(color: kMuted, fontSize: 12)),
            Wrap(spacing: 8, children: [
              if (e['status'] != 'unverified') TextButton(onPressed: () => _cbRetry(e), child: const Text('Try again')),
              TextButton(onPressed: () => _cbDismiss(e), child: const Text('Done by hand')),
            ]),
          ]),
        ),
    ]);
  }

  Future<void> _topup(Rec o) async {
    final ok = await showForm(context,
        title: 'Wallet · ${o['name']}',
        fields: [
          FF('amt', 'Amount issued (₹) — use minus (−) to take back', type: 'number'),
          FF('date', 'Date', type: 'date', value: todayIST()),
          FF('note', 'Note (optional)'),
        ],
        saveLabel: 'Issue money',
        onSave: (v) async {
          if (v['amt'] == null || v['amt'] == 0) throw Exception('Enter amount');
          await supabase.from('wallet_txns').insert({
            'outlet_id': o['id'],
            'amount': v['amt'],
            'date': '${v['date']}'.isEmpty ? todayIST() : v['date'],
            'note': '${v['note']}'.isEmpty ? null : v['note'],
          });
        });
    if (ok) load(quiet: true);
  }

  Future<void> _edit(Rec t) async {
    final ok = await showForm(context,
        title: 'Edit · ${App.outletName(t['outlet_id'] as String?)}',
        fields: [
          FF('amt', 'Amount (₹) — minus (−) means taken back', type: 'number', value: n(t['amount'])),
          FF('date', 'Date', type: 'date', value: t['date']),
          FF('note', 'Note', value: t['note'] ?? ''),
        ],
        onSave: (v) async {
          if (v['amt'] == null || v['amt'] == 0) throw Exception('Enter amount');
          await supabase.from('wallet_txns').update({
            'amount': v['amt'],
            'date': '${v['date']}'.isEmpty ? t['date'] : v['date'],
            'note': '${v['note']}'.isEmpty ? null : v['note'],
          }).eq('id', t['id']);
        },
        onDelete: () async {
          if (!await confirmBox(context, 'Delete this wallet entry?', yes: 'Delete')) throw Exception('Cancelled');
          await supabase.from('wallet_txns').delete().eq('id', t['id']);
        });
    if (ok) load(quiet: true);
  }

  Future<void> _editPay(Rec e) async {
    final b = await supabase.from('bills').select('id').eq('entry_id', e['id']).limit(1);
    if (!mounted) return;
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (c) => EntrySheet(
        draft: EntryDraft(
          outletId: '${e['outlet_id']}',
          date: '${e['date']}',
          dayId: '${e['day_id']}',
          editId: '${e['id']}',
          label: '${e['label']}',
          name: '${e['label']}',
          kind: 'expense',
          mode: '${e['mode']}',
          catId: e['category_id'] as String?,
          amount: qtyText(e['amount']),
          hasBill: rows(b).isNotEmpty,
          proofPath: e['proof_path'] as String?,
        ),
      ),
    );
    if (saved == true) load(quiet: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 64,
        title: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Wallets', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
          Text('Money issued to outlets for payments', style: TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
        ]),
      ),
      body: wrap(() {
        final outs = App.realOutlets;
        return ListView(padding: const EdgeInsets.all(12), children: [
          narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 10, children: [
              for (var i = 0; i < outs.length; i++)
                SizedBox(
                  width: 260,
                  child: Card(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => _topup(outs[i]),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('${outs[i]['name']}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                          Text(inr(_bals![i]), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kWallet)),
                          const Text('Tap to issue money · पैसे दें', style: TextStyle(color: kMuted, fontSize: 12)),
                        ]),
                      ),
                    ),
                  ),
                ),
            ]),
            const PrivateCard(),
            if (_cbOn) _cbCard(),
            SectionCard(title: 'Money issued · tap to edit', children: [
              if (_tx.isEmpty) const Text('Nothing yet', style: TextStyle(color: kMuted)),
              for (final t in _tx)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  onTap: () => _edit(t),
                  title: Text(App.outletName(t['outlet_id'] as String?), style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${fmtDate('${t['date']}')}${'${t['note'] ?? ''}'.isNotEmpty ? ' · ${t['note']}' : ''}'),
                  trailing: Text('${n(t['amount']) > 0 ? '+' : ''}${inr(t['amount'])} ✎',
                      style: TextStyle(fontWeight: FontWeight.w700, color: n(t['amount']) > 0 ? kTealD : kShort)),
                ),
            ]),
            SectionCard(title: 'Payments from wallets · tap to edit', children: [
              if (_pay.isEmpty) const Text('No wallet payments yet', style: TextStyle(color: kMuted)),
              for (final e in _pay)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  onTap: () => _editPay(e),
                  title: Text('${e['label']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${App.outletName(e['outlet_id'] as String?)} · ${fmtDate('${e['date']}')} · ${App.cat(e['category_id'] as String?)?['name'] ?? ''}'
                      '${e['proof_path'] != null ? ' · 📎 proof' : ''}'
                      '${e['source'] == 'cashbook' ? ' · CashBook' : ''}${e['needs_review'] == true ? ' · ⚠ choose category' : ''}',
                      style: const TextStyle(color: kMuted)),
                  trailing: Text('${inr(e['amount'])} ✎', style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
            ]),
          ])),
        ]);
      }),
    );
  }
}

// =====================================================================
// SETTINGS
// =====================================================================
const kindOpts = [('expense', 'Expense'), ('sale', 'Sale'), ('adjustment', 'Adjustment')];
const subOpts = [
  ('', '— (expenses)'),
  ('cash', 'Sale: cash in hand'),
  ('online', 'Sale: online'),
  ('aggregator', 'Sale: aggregator (bank next day)'),
  ('cancel', 'Adjustment: cancelled bill'),
  ('complimentary', 'Adjustment: complimentary'),
  ('other', 'Other income: oil / gatta (not in match)'),
];
const modeOpts = [('cash', "Today's cash"), ('reserve', 'Reserve cash (old cash)'), ('wallet', 'Wallet'), ('online', 'Online / bank'), ('none', 'None')];

List<(String, String)> catOpts([String? kind]) =>
    [('', '—'), for (final c in App.cats.where((c) => kind == null || c['kind'] == kind)) ('${c['id']}', '${c['name']}')];
List<(String, String)> outletOpts(String all) => [('', all), for (final o in App.outlets) ('${o['id']}', '${o['name']}')];
List<(String, String)> staffOutletOpts() => [for (final o in App.realOutlets) ('${o['id']}', '${o['name']}')];
List<(String, String)> roleOpts() => App.isOwner
    ? const [('staff', 'Staff (one outlet)'), ('manager', 'Central manager / accountant'), ('owner', 'Owner / partner'), ('pending', 'Blocked / pending')]
    : const [('staff', 'Staff (one outlet)'), ('pending', 'Blocked / pending')];

List<String> _words(dynamic s) => '${s ?? ''}'.split(',').map((x) => x.trim().toLowerCase()).where((x) => x.isNotEmpty).toList();
String? _nz(dynamic s) => '${s ?? ''}'.isEmpty ? null : '$s';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});
  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  String _tab = 'buttons';
  List<Rec> _people = [];
  List<Rec> _attStaff = [];
  Set<String> _faces = {};
  String? _err;

  Future<void> _reloadRef() async {
    try {
      await App.loadRef();
      if (_tab == 'people') _people = rows(await supabase.from('profiles').select().order('created_at'));
      if (_tab == 'attendance') {
        _attStaff = rows(await supabase.from('outlet_staff').select().order('sort').order('name'));
        try {
          final fl = await supabase.rpc('att_face_list', params: {'p_outlet': null}) as List;
          _faces = {for (final f in fl) '${(f as Map)['staff_id']}'};
        } catch (_) {}
      }
      _err = null;
    } catch (e) {
      _err = niceError(e);
    }
    if (mounted) setState(() {});
  }

  void _setTab(String t) {
    setState(() => _tab = t);
    if (t == 'people' || t == 'attendance') _reloadRef();
  }

  Future<void> _editAttStaff(Rec? p0, [String? outletId]) async {
    final p = p0 ?? {'outlet_id': outletId, 'active': true, 'sort': 0};
    final ok = await showForm(context,
        title: p0 == null ? 'Add staff' : 'Edit staff',
        note: p0 == null ? null : 'Someone who left: untick "Working". Their past attendance stays.',
        fields: [
          FF('name', 'Name', value: p['name'] ?? ''),
          FF('outlet_id', 'Outlet', type: 'select', options: staffOutletOpts(), value: '${p['outlet_id'] ?? ''}'),
          FF('sort', 'Order in the list', type: 'number', value: n(p['sort'])),
          FF('can_register', '⭐ Can register faces on the outlet phone', type: 'check', value: p['can_register'] == true),
          FF('active', 'Working (show in attendance)', type: 'check', value: p['active'] == true),
          if (p0 != null && _faces.contains('${p0['id']}')) FF('forget_face', 'Forget the registered face (they must register again)', type: 'check', value: false),
        ],
        onSave: (v) async {
          if ('${v['name']}'.trim().isEmpty) throw Exception('Name needed');
          if (p0 != null && v['forget_face'] == true) await supabase.rpc('att_face_forget', params: {'p_staff': p0['id']});
          final row = {'name': '${v['name']}'.trim(), 'outlet_id': v['outlet_id'], 'sort': n(v['sort']).toInt(), 'active': v['active'] == true, 'can_register': v['can_register'] == true};
          if (p0 != null) {
            await supabase.from('outlet_staff').update(row).eq('id', p0['id']);
          } else {
            await supabase.from('outlet_staff').insert(row);
          }
        });
    if (ok) _reloadRef();
  }

  Future<void> _editItem([Rec? it0]) async {
    final it = it0 ?? {'kind': 'expense', 'default_mode': 'cash', 'sort': 50, 'active': true, 'keywords': []};
    final ok = await showForm(context,
        title: it0 == null ? 'New button' : 'Edit button',
        fields: [
          FF('label', 'Name (English)', value: it['label']),
          FF('label_hi', 'Name (Hindi)', value: it['label_hi'] ?? ''),
          FF('kind', 'Type', type: 'select', options: kindOpts, value: it['kind']),
          FF('sub', 'Sale / adjustment type', type: 'select', options: subOpts, value: it['sub'] ?? ''),
          FF('category_id', 'Category', type: 'select', options: catOpts(), value: it['category_id'] ?? ''),
          FF('default_mode', 'Usually paid by', type: 'select', options: modeOpts, value: it['default_mode']),
          FF('outlet_id', 'Show at', type: 'select', options: outletOpts('All outlets'), value: it['outlet_id'] ?? ''),
          FF('keywords', 'Words staff may type (comma separated)', value: (it['keywords'] as List? ?? []).join(', ')),
          FF('sort', 'Order (small = first)', type: 'number', value: it['sort']),
          FF('active', 'Show this button', type: 'check', value: it['active'] == true),
        ],
        onSave: (v) async {
          if ('${v['label']}'.isEmpty) throw Exception('Name needed');
          final row = {
            ...v,
            'sub': _nz(v['sub']),
            'category_id': _nz(v['category_id']),
            'outlet_id': _nz(v['outlet_id']),
            'label_hi': _nz(v['label_hi']),
            'sort': v['sort'] ?? 50,
            'keywords': _words(v['keywords']),
          };
          if (it0 == null) {
            await supabase.from('quick_items').insert(row);
          } else {
            await supabase.from('quick_items').update(row).eq('id', it0['id']);
          }
        },
        onDelete: it0 == null ? null : () async => supabase.from('quick_items').update({'active': false}).eq('id', it0['id']),
        deleteLabel: 'Hide button');
    if (ok) _reloadRef();
  }

  Future<void> _editCat([Rec? c0]) async {
    final c = c0 ?? {'kind': 'expense', 'grp': 'Other', 'sort': 100, 'active': true, 'keywords': []};
    final groups = {for (final x in App.cats) '${x['grp']}'}.take(4).join(', ');
    final ok = await showForm(context,
        title: c0 == null ? 'New category' : 'Edit category',
        fields: [
          FF('name', 'Name', value: c['name']),
          FF('name_hi', 'Hindi name', value: c['name_hi'] ?? ''),
          FF('grp', 'P&L group (e.g. $groups)', value: c['grp']),
          FF('kind', 'Type', type: 'select', options: kindOpts, value: c['kind']),
          FF('keywords', 'Words that suggest this category (comma separated)', value: (c['keywords'] as List? ?? []).join(', ')),
          FF('sort', 'Order', type: 'number', value: c['sort']),
          FF('active', 'Active', type: 'check', value: c['active'] == true),
        ],
        onSave: (v) async {
          if ('${v['name']}'.isEmpty) throw Exception('Name needed');
          final row = {...v, 'name_hi': _nz(v['name_hi']), 'grp': _nz(v['grp']) ?? 'Other', 'sort': v['sort'] ?? 100, 'keywords': _words(v['keywords'])};
          if (c0 == null) {
            await supabase.from('categories').insert(row);
          } else {
            await supabase.from('categories').update(row).eq('id', c0['id']);
          }
        });
    if (ok) _reloadRef();
  }

  Future<void> _editParty([Rec? p0]) async {
    final p = p0 ?? {'default_mode': 'cash', 'active': true};
    final ok = await showForm(context,
        title: p0 == null ? 'New party / supplier' : 'Edit party',
        fields: [
          FF('name', 'Party name', value: p['name']),
          FF('category_id', 'Category', type: 'select', options: catOpts('expense'), value: p['category_id'] ?? ''),
          FF('default_mode', 'Usually paid by', type: 'select', options: const [('cash', "Today's cash"), ('reserve', 'Reserve cash (old cash)'), ('wallet', 'Wallet')], value: p['default_mode']),
          FF('phone', 'Phone (optional)', type: 'tel', value: p['phone'] ?? ''),
          FF('active', 'Active', type: 'check', value: p['active'] == true),
          if (p0 == null) FF('button', 'Also add a quick button for staff', type: 'check', value: true),
        ],
        onSave: (v) async {
          if ('${v['name']}'.isEmpty) throw Exception('Name needed');
          final button = v.remove('button') == true;
          v['category_id'] = _nz(v['category_id']);
          v['phone'] = _nz(v['phone']);
          if (p0 != null) {
            await supabase.from('parties').update(v).eq('id', p0['id']);
          } else {
            final made = await supabase.from('parties').insert(v).select().single();
            if (button) {
              await supabase.from('quick_items').insert({
                'label': made['name'],
                'kind': 'expense',
                'category_id': made['category_id'],
                'party_id': made['id'],
                'default_mode': made['default_mode'],
                'keywords': ['${made['name']}'.toLowerCase().split(' ').first],
                'sort': 30,
              });
            }
          }
        });
    if (ok) _reloadRef();
  }

  Future<void> _addPerson() async {
    final ok = await showForm(context,
        title: 'Add staff login',
        fields: [
          FF('name', 'Name'),
          FF('login', 'Login ID (e.g. camp1)', hint: 'camp1'),
          FF('pin', 'PIN (6 digits)', type: 'tel'),
          FF('role', 'Role', type: 'select', options: roleOpts(), value: 'staff'),
          FF('outlet', 'Outlet (for staff)', type: 'select', options: staffOutletOpts()),
        ],
        note: 'Give the staff member their Login ID and PIN. They log in once; the phone remembers.',
        saveLabel: 'Create login',
        onSave: (v) async {
          final pin = '${v['pin']}';
          if ('${v['name']}'.isEmpty || '${v['login']}'.isEmpty || !RegExp(r'^\d{6,}$').hasMatch(pin)) {
            throw Exception('Name, login ID and a 6-digit PIN are needed');
          }
          // a separate connection, so the manager stays logged in
          final tmp = SupabaseClient(supabaseUrl, supabaseKey,
              authOptions: const AuthClientOptions(autoRefreshToken: false, authFlowType: AuthFlowType.implicit));
          try {
            final r = await tmp.auth.signUp(email: toEmail('${v['login']}'), password: pin, data: {'name': v['name']});
            final u = r.user;
            if (u == null || (u.identities != null && u.identities!.isEmpty)) throw Exception('This login ID already exists');
            await supabase.rpc('set_profile', params: {'p_user': u.id, 'p_name': v['name'], 'p_role': v['role'], 'p_outlet': _nz(v['outlet'])});
          } finally {
            tmp.dispose();
          }
          toast('Login created: ${v['login']} / $pin', ms: 6000);
        });
    if (ok) _reloadRef();
  }

  Future<void> _editPerson(Rec p) async {
    final ok = await showForm(context,
        title: '${p['name'] ?? p['login_id']}',
        fields: [
          FF('name', 'Name', value: p['name'] ?? ''),
          FF('role', 'Role', type: 'select', options: roleOpts(), value: p['role']),
          FF('outlet', 'Outlet (for staff)', type: 'select', options: staffOutletOpts(), value: p['outlet_id'] ?? ''),
        ],
        note: 'Login ID: ${p['login_id']}. To change a forgotten PIN, delete the user in Supabase → Authentication and create the login again.',
        onSave: (v) async => supabase.rpc('set_profile',
            params: {'p_user': p['user_id'], 'p_name': v['name'], 'p_role': v['role'], 'p_outlet': _nz(v['outlet'])}));
    if (ok) _reloadRef();
  }

  Widget _li(String title, String sub, VoidCallback onTap, {Widget? trailing}) => ListTile(
        contentPadding: EdgeInsets.zero,
        onTap: onTap,
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: trailing,
      );

  @override
  Widget build(BuildContext context) {
    const tabs = [('buttons', 'Buttons'), ('categories', 'Categories'), ('parties', 'Parties'), ('people', 'People'), ('attendance', 'Attendance'), ('options', 'Options'), ('app', 'App update')];
    final hidden = const Pill('hidden');
    Widget content;
    switch (_tab) {
      case 'buttons':
        content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(onPressed: () => _editItem(), child: const Text('+ Add button')),
          SectionCard(children: [
            for (final i in App.items)
              _li('${i['label']}${(i['label_hi'] ?? '') != '' ? ' · ${i['label_hi']}' : ''}',
                  '${i['kind']}${i['sub'] != null ? ' / ${i['sub']}' : ''} · ${App.cat(i['category_id'] as String?)?['name'] ?? '—'} · ${i['default_mode']} · ${i['outlet_id'] != null ? App.outletName(i['outlet_id'] as String?) : 'All outlets'}',
                  () => _editItem(i),
                  trailing: i['active'] == true ? Text('#${i['sort']}', style: const TextStyle(color: kMuted)) : hidden),
          ]),
        ]);
      case 'categories':
        content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(onPressed: () => _editCat(), child: const Text('+ Add category')),
          SectionCard(children: [
            for (final c in App.cats)
              _li('${c['name']}${(c['name_hi'] ?? '') != '' ? ' · ${c['name_hi']}' : ''}',
                  '${c['grp']} · ${c['kind']}${(c['keywords'] as List? ?? []).isNotEmpty ? ' · ${(c['keywords'] as List).take(6).join(', ')}' : ''}', () => _editCat(c),
                  trailing: c['active'] == true ? null : hidden),
          ]),
        ]);
      case 'attendance':
        final outs = App.realOutlets;
        content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionCard(children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Outlet phones can register faces', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('ON: the Camp / Kondhwa logins can register anyone (menu ⋮ → Register a face); you get an alert for each. Switch OFF when everyone is registered.',
                  style: TextStyle(fontSize: 12)),
              value: App.settings['face_open'] == true,
              onChanged: (on) async {
                try {
                  await supabase.from('settings').update({'face_open': on}).eq('id', 1);
                  App.settings['face_open'] = on;
                  if (mounted) setState(() {});
                } catch (e) {
                  fail(e);
                }
              },
            ),
          ]),
          const Text('Camp and Kondhwa share one staff list. Register each face once (any outlet, website or DayClose+ — same faces). '
              'Staff punch with a selfie; ⭐ = can register faces on the outlet phone.',
              style: TextStyle(color: kMuted, fontSize: 12)),
          const SizedBox(height: 8),
          for (final o in outs)
            SectionCard(title: '${o['name']}', children: [
              for (final p in _attStaff.where((p) => '${p['outlet_id']}' == '${o['id']}'))
                _li('${p['can_register'] == true ? '⭐ ' : ''}${p['name']}',
                    '${p['active'] == true ? 'Working' : 'Not working'} · ${_faces.contains('${p['id']}') ? '✓ face registered' : '✗ no face yet'}', () => _editAttStaff(p),
                    trailing: p['active'] == true
                        ? TextButton(
                            onPressed: () async {
                              final ok = await openFaceRegister(context, person: p, needRegistrar: false);
                              if (ok) toast('Face saved ✓');
                              _reloadRef();
                            },
                            child: Text(_faces.contains('${p['id']}') ? 'Re-register' : 'Register face'))
                        : hidden),
              if (!_attStaff.any((p) => '${p['outlet_id']}' == '${o['id']}'))
                const Text('No staff list — attendance is off for this outlet', style: TextStyle(color: kMuted, fontSize: 12)),
              OutlinedButton(onPressed: () => _editAttStaff(null, '${o['id']}'), child: Text('+ Add staff to ${o['name']}')),
            ]),
        ]);
      case 'parties':
        content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(onPressed: () => _editParty(), child: const Text('+ Add party / supplier')),
          SectionCard(children: [
            if (App.parties.isEmpty) const Text('No parties yet', style: TextStyle(color: kMuted)),
            for (final p in App.parties)
              _li('${p['name']}', '${App.cat(p['category_id'] as String?)?['name'] ?? '—'} · usually ${p['default_mode']}${p['phone'] != null ? ' · ${p['phone']}' : ''}',
                  () => _editParty(p)),
          ]),
        ]);
      case 'people':
        content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(onPressed: _addPerson, child: const Text('+ Add staff login')),
          SectionCard(children: [
            for (final p in _people)
              _li('${p['name'] ?? p['login_id']}',
                  'Login: ${p['login_id']} · ${p['role']}${p['outlet_id'] != null ? ' · ${App.outletName(p['outlet_id'] as String?)}' : ''}', () => _editPerson(p),
                  trailing: p['role'] == 'pending' ? const Pill('approve', bg: kNote, fg: kNoteT) : null),
          ]),
        ]);
      case 'options':
        content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionCard(title: 'Matching', children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Petpooja total includes complimentary (staff food) bills'),
              subtitle: const Text("Turn on only if Petpooja's sales figure counts complimentary bills"),
              value: App.settings['comp_in_petpooja'] == true,
              onChanged: (v) async {
                try {
                  await supabase.from('settings').update({'comp_in_petpooja': v}).eq('id', 1);
                  setState(() => App.settings['comp_in_petpooja'] = v);
                  toast('Saved ✓');
                } catch (e) {
                  fail(e);
                }
              },
            ),
          ]),
          SectionCard(title: 'Alerts on this device', children: [
            OutlinedButton(onPressed: turnOnAlerts, child: const Text('Turn on alerts')),
          ]),
        ]);
      default:
        content = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionCard(title: 'App version & updates', children: [
            Text('$appName $appVersion · logged in as ${App.profile?['login_id']} (${App.role})', style: const TextStyle(color: kMuted)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton(
                  onPressed: () => checkForUpdate(() => context, tellIfLatest: true), child: const Text('Check for update')),
              if (App.isOwner)
                OutlinedButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const PublishUpdatePage())),
                    child: const Text('Publish app update')),
              OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: kShort), onPressed: () => signOut(context), child: const Text('Logout')),
            ]),
          ]),
        ]);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700))),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        narrow(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final t in tabs)
                Padding(
                  padding: const EdgeInsets.only(right: 6, bottom: 8),
                  child: ChoiceChip(label: Text(t.$2), selected: _tab == t.$1, onSelected: (_) => _setTab(t.$1)),
                ),
            ]),
          ),
          if (_err != null) Banner2(_err!, kind: 'short'),
          content,
        ]), max: 900),
      ]),
    );
  }
}
