import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'admin.dart';
import 'alerts.dart';
import 'attendance.dart';
import 'bills.dart';
import 'app_lock.dart';
import 'config.dart';
import 'data.dart';
import 'main.dart';
import 'private_pay.dart';
import 'stock.dart';
import 'ui.dart';
import 'updater.dart';

// =====================================================================
// STAFF DAY SCREEN (also used by the manager for Wrapstick / QSR)
// =====================================================================
class ChatPage extends StatefulWidget {
  final String outletId, date;
  final bool staffHome;
  const ChatPage({super.key, required this.outletId, required this.date, this.staffHome = false});
  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late String _date = widget.date;
  Rec? _day;
  List<Rec> _entries = [], _msgs = [];
  double _wallet = 0;
  List<Map<String, dynamic>> _priv = []; // 🔒 owner's admin-wallet payments (owner only)
  List<Rec> _credits = []; // 📒 udhaar still to come from customers (this outlet)
  Set<String> _billSet = {};
  bool _loading = true;
  String? _error;
  final _text = TextEditingController();
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    App.changes.addListener(_quiet);
    _text.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    App.changes.removeListener(_quiet);
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _quiet() => _load(quiet: true);

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _loading = true);
    try {
      // staff phone left open overnight: jump to today
      if (widget.staffHome && quiet && _date != todayIST() && _date == addDays(todayIST(), -1)) _date = todayIST();
      final d = await supabase.rpc('open_day', params: {'p_outlet': widget.outletId, 'p_date': _date});
      final dayId = '${(d as Map)['id']}';
      final res = await Future.wait(<Future<dynamic>>[
        supabase.from('day_summary').select().eq('id', dayId).maybeSingle(),
        supabase.from('entries').select().eq('day_id', dayId).order('created_at'),
        supabase.from('messages').select().eq('day_id', dayId).order('created_at'),
        supabase.rpc('wallet_balance', params: {'p_outlet': widget.outletId, 'p_date': _date}),
        billEntrySet(widget.outletId, _date),
        Outbox.get(),
      ]);
      _day = Map<String, dynamic>.from(res[0] as Map);
      _entries = rows(res[1]);
      _msgs = rows(res[2]);
      _wallet = n(res[3]);
      _billSet = res[4] as Set<String>;
      _priv = App.isAdmin ? (await privList(_date)).where((x) => x['place'] == widget.outletId && x['date'] == _date).toList() : [];
      try {
        _credits = rows(await supabase.from('credits_open').select().eq('outlet_id', widget.outletId).order('date'));
      } catch (_) {
        _credits = [];
      }
      _countSent = false;
      if (monthEndHint(_date)) {
        final sc = await supabase.from('stock_counts').select('status').eq('outlet_id', widget.outletId).eq('count_date', _date).maybeSingle();
        _countSent = sc != null && sc['status'] != 'draft';
      }
      _error = null;
    } catch (e) {
      if (!quiet || _day == null) _error = niceError(e);
    }
    if (!mounted) return;
    setState(() => _loading = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  bool _countSent = false;
  String get _dayId => '${_day!['id']}';
  bool get _editable => !['matched', 'locked'].contains(_day?['status']) || App.isAdmin;

  void _changeDay(int k) {
    final d = addDays(_date, k);
    if (d.compareTo(todayIST()) > 0) return;
    setState(() => _date = d);
    _load();
  }

  // ---- 📒 Udhaar: customer will pay later
  String _credName(dynamic l) => '${l ?? ''}'.replaceFirst(RegExp(r'^Udhaar\s*·\s*'), '');

  Future<void> _credit(String amount, String? itemId) async {
    final ok = await showForm(context,
        title: '📒 Udhaar · उधार (pay later)',
        fields: [
          FF('name', 'Customer name · ग्राहक का नाम'),
          FF('amount', 'Amount · रकम (₹)', type: 'number', value: amount.isEmpty ? null : n(amount)),
          FF('phone', 'Phone (optional) · फ़ोन'),
        ],
        note: 'Bill is in Petpooja but money not received yet. Reminder every 3 days until paid. · हर 3 दिन याद दिलाएंगे।',
        onSave: (v) async {
          final name = '${v['name'] ?? ''}'.trim();
          if (name.isEmpty) throw Exception('Write the customer name · नाम लिखें');
          if (n(v['amount']) <= 0) throw Exception('Enter amount · रकम डालें');
          await Outbox.saveEntry({
            'day_id': _dayId, 'kind': 'adjustment', 'sub': 'credit', 'mode': 'none', 'quick_item_id': itemId,
            'label': 'Udhaar · $name', 'note': '${v['phone'] ?? ''}'.trim().isEmpty ? null : '${v['phone']}'.trim(),
            'amount': n(v['amount']), 'source': 'button',
          });
        });
    if (ok) {
      _text.clear();
      _load(quiet: true);
    }
  }

  Future<void> _creditPay(Rec c) async {
    final ok = await showForm(context,
        title: 'Udhaar received · ${_credName(c['label'])}',
        fields: [
          FF('amount', 'Amount received (₹)', type: 'number', value: n(c['due'])),
          FF('mode', 'Paid how · कैसे मिला', type: 'select', options: const [('cash', 'Cash · कैश (in drawer)'), ('online', 'Online / PP · ऑनलाइन')], value: 'cash'),
        ],
        note: "It goes into today's cash or online count. It is not today's sale, so the match takes it off. · आज की बिक्री नहीं।",
        onSave: (v) async {
          final amt = n(v['amount']);
          if (amt <= 0) throw Exception('Enter amount');
          if (amt > n(c['due']) + 0.01) throw Exception('More than the udhaar (${inr(c['due'])})');
          await Outbox.saveEntry({
            'day_id': _dayId, 'kind': 'adjustment', 'sub': 'credit_paid', 'mode': v['mode'] == 'online' ? 'online' : 'cash',
            'label': 'Udhaar received · ${_credName(c['label'])}', 'ref_id': c['id'], 'amount': amt, 'source': 'button',
          });
        });
    if (ok) _load(quiet: true);
  }

  Future<void> _creditList() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                const Expanded(child: Text('📒 Udhaar baaki · उधार बाकी', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
                IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
              ]),
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final x in _credits)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${_credName(x['label'])}${'${x['note'] ?? ''}'.isNotEmpty ? ' · ${x['note']}' : ''}',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${fmtDate('${x['date']}')} · ${x['days']} din${n(x['paid']) > 0 ? ' · paid ${inr(x['paid'])} of ${inr(x['amount'])}' : ''}'),
                      trailing: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(inr(x['due']), style: const TextStyle(fontWeight: FontWeight.w800)),
                        SizedBox(
                          height: 30,
                          child: FilledButton(
                              style: FilledButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10)),
                              onPressed: () {
                                Navigator.pop(c);
                                _creditPay(x);
                              },
                              child: const Text('Received ✓', style: TextStyle(fontSize: 12))),
                        ),
                      ]),
                    ),
                ]),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _openEntry(EntryDraft s) async {
    if (s.sub == 'credit' && s.editId == null) return _credit(s.amount, s.itemId);
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (c) => EntrySheet(draft: s),
    );
    if (saved == true) {
      _text.clear();
      _load(quiet: true);
    }
  }

  EntryDraft _fromItem(Rec it, String amount) => EntryDraft(
        outletId: widget.outletId,
        date: _date,
        dayId: _dayId,
        itemId: '${it['id']}',
        label: '${it['label']}${(it['label_hi'] ?? '') != '' ? ' · ${it['label_hi']}' : ''}',
        kind: '${it['kind']}',
        sub: it['sub'] as String?,
        catId: it['category_id'] as String?,
        partyId: it['party_id'] as String?,
        mode: it['kind'] == 'expense'
            ? (['wallet', 'reserve'].contains(it['default_mode']) ? '${it['default_mode']}' : 'cash')
            : it['sub'] == 'other'
                ? (it['default_mode'] == 'online' ? 'online' : 'cash')
                : (it['sub'] == 'cash' ? 'cash' : (it['kind'] == 'sale' ? 'online' : 'none')),
        amount: amount,
      );

  void _newItem({String name = '', String amount = ''}) => _openEntry(EntryDraft(
      outletId: widget.outletId, date: _date, dayId: _dayId, isNewItem: true, kind: 'expense', mode: 'cash', name: name, amount: amount));

  void _send() {
    final t = _text.text.trim();
    if (t.isEmpty) return;
    final p = parseText(t);
    if (p.name.isEmpty && p.amount == 0) return;
    final amt = p.amount > 0 ? qtyText(p.amount) : '';
    final it = matchItem(p.name, widget.outletId);
    if (it != null) {
      _openEntry(_fromItem(it, amt)..source = 'text');
    } else {
      final nm = p.name.isEmpty ? '' : p.name[0].toUpperCase() + p.name.substring(1);
      _newItem(name: nm, amount: amt);
    }
  }

  Future<void> _editEntry(Rec e) async {
    try {
      final b = await supabase.from('bills').select('id').eq('entry_id', e['id']).limit(1);
      if (!mounted) return;
      _openEntry(EntryDraft(
        outletId: '${e['outlet_id']}',
        date: '${e['date']}',
        dayId: '${e['day_id']}',
        editId: '${e['id']}',
        label: '${e['label']}',
        name: '${e['label']}',
        kind: '${e['kind']}',
        sub: e['sub'] as String?,
        mode: '${e['mode']}',
        catId: e['category_id'] as String?,
        partyId: e['party_id'] as String?,
        amount: qtyText(e['amount']),
        hasBill: rows(b).isNotEmpty,
        proofPath: e['proof_path'] as String?,
      ));
    } catch (err) {
      fail(err);
    }
  }

  Future<void> _closeDay() async {
    try {
      final d = await supabase.from('day_summary').select().eq('id', _dayId).single();
      if (n(d['entry_count']) == 0) return toast('No entries yet · अभी कोई एंट्री नहीं');
      if (Outbox.cached.any((e) => e['day_id'] == _dayId)) return toast('Some entries are waiting for internet ⏳');
      if (!mounted) return;
      final ok = await showModalBottomSheet<bool>(context: context, isScrollControlled: true, builder: (c) => _CloseDaySheet(d: d));
      if (ok == true) {
        toast('Sent to manager ✓ · मैनेजर को भेज दिया');
        _load(quiet: true);
      }
    } catch (e) {
      fail(e);
    }
  }

  void _menu() {
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('${App.profile?['name'] ?? 'Menu'}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: () {
                  Navigator.pop(c);
                  openCount(context, App.myOutlet!, todayIST());
                },
                child: const Text('Stock count · स्टॉक गिनती')),
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: () {
                  Navigator.pop(c);
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const ScanPage()));
                },
                child: const Text('📷 Scan supplier bill · बिल स्कैन')),
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: () {
                  Navigator.pop(c);
                  showFaceList(context);
                },
                child: const Text('🙂 Register a face · चेहरा रजिस्टर')),
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: () async {
                  Navigator.pop(c);
                  await turnOnAlerts();
                },
                child: const Text('Turn on alerts · अलर्ट चालू करें')),
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: () {
                  Navigator.pop(c);
                  checkForUpdate(() => context, tellIfLatest: true);
                },
                child: const Text('⬆ Check for update · ऐप अपडेट')),
            const SizedBox(height: 8),
            OutlinedButton(
                onPressed: () {
                  Navigator.pop(c);
                  appLockDialog(context);
                },
                child: const Text('🔒 Fingerprint lock · फ़िंगरप्रिंट लॉक')),
            const SizedBox(height: 8),
            OutlinedButton(
                style: OutlinedButton.styleFrom(foregroundColor: kShort),
                onPressed: () {
                  Navigator.pop(c);
                  signOut(context);
                },
                child: const Text('Logout · लॉगआउट (change phone / outlet)')),
            const SizedBox(height: 8),
            Text('$appName $appVersion · ${App.profile?['login_id'] ?? ''}',
                textAlign: TextAlign.center, style: const TextStyle(color: kMuted, fontSize: 12)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final admin = App.isAdmin;
    final outlet = App.outlet(widget.outletId);
    final isToday = _date == todayIST();
    final d = _day;
    final title = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${outlet?['name'] ?? ''} · Day Close', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      Row(children: [
        InkWell(onTap: () => _changeDay(-1), child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.chevron_left, size: 20))),
        Text('${isToday ? 'आज · ' : ''}${fmtDate(_date)}', style: const TextStyle(fontSize: 13, color: Color(0xFFB9C7C0))),
        if (!isToday)
          InkWell(onTap: () => _changeDay(1), child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.chevron_right, size: 20))),
      ]),
    ]);
    final actions = <Widget>[
      if (d != null && admin)
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(60, 38)),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => MatchPage(dayId: _dayId))),
            child: const Text('Match'),
          ),
        ),
      if (d != null && !admin)
        _editable
            ? Padding(
                padding: const EdgeInsets.only(right: 4),
                child: FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(60, 38)),
                  onPressed: _closeDay,
                  child: Text(d['status'] == 'mismatch' && n(d['difference']) > 0 ? 'Resend' : 'Close Day'),
                ),
              )
            : Padding(padding: const EdgeInsets.only(right: 4), child: Center(child: StatusBadge('${d['status']}'))),
      if (!admin) IconButton(onPressed: _menu, icon: const Icon(Icons.more_vert), tooltip: 'Menu and logout'),
    ];

    Widget body;
    if (_loading && d == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null && d == null) {
      body = Center(child: Padding(padding: const EdgeInsets.all(20), child: Column(mainAxisSize: MainAxisSize.min, children: [
        Banner2(_error!, kind: 'short'),
        FilledButton(onPressed: _load, child: const Text('Try again')),
      ])));
    } else {
      body = _content(admin);
    }
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !widget.staffHome,
        titleSpacing: widget.staffHome ? 16 : 0,
        title: title,
        actions: actions,
        toolbarHeight: 64,
      ),
      body: body,
    );
  }

  Widget _content(bool admin) {
    final d = _day!;
    final pending = Outbox.cached.where((e) => e['day_id'] == _dayId).map((e) => {...e, '_pending': true}).toList();
    final all = [..._entries, ...pending];
    double sumBy(bool Function(Rec) f) => all.where(f).fold<double>(0, (a, e) => a + n(e['amount']));
    final cashOut = sumBy((e) => e['kind'] == 'expense' && (e['mode'] == 'cash' || e['mode'] == 'reserve'));
    final walOut = sumBy((e) => e['kind'] == 'expense' && e['mode'] == 'wallet');
    final salesIn = sumBy((e) => e['kind'] == 'sale' && e['sub'] != 'other');
    // cash at the outlet = opening (reserve brought forward) + cash sale + oil/gatta cash − paid from reserve
    final cashAvail = n(d['opening_cash']) +
        sumBy((e) => e['kind'] == 'sale' && (e['sub'] == 'cash' || (e['sub'] == 'other' && e['mode'] == 'cash'))) -
        sumBy((e) => e['kind'] == 'expense' && e['mode'] == 'reserve');
    final timeline = <({String at, Rec? e, Rec? m})>[
      for (final e in all) (at: '${e['created_at']}', e: e, m: null),
      for (final m in _msgs) (at: '${m['created_at']}', e: null, m: m),
    ]..sort((a, b) => a.at.compareTo(b.at));
    final items = itemsFor(widget.outletId);
    final saleChips = items.where((i) => i['kind'] != 'expense').toList();
    final expChips = items.where((i) => i['kind'] == 'expense').toList();

    Widget strip(String k, String v, {Color? bg}) => Expanded(
          child: Container(
            color: bg ?? kCard,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(k, style: const TextStyle(fontSize: 11, color: kMuted)),
              Text(v, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ]),
          ),
        );

    final list = <Widget>[
      Center(child: _sys('Opening cash ${inr(d['opening_cash'])} · Wallet balance ${inr(_wallet)}')),
      if (timeline.isEmpty) Center(child: _sys('Tap a button below to add today\'s entries\nनीचे बटन दबाकर आज का हिसाब डालें', light: true)),
      for (final x in timeline) x.m != null ? _msgBubble(x.m!) : _entryBubble(x.e!),
      if (admin) for (final p in _priv) _privBubble(p),
      if (!admin && monthEndHint(_date))
        _countSent
            ? const Banner2('Month-end stock count sent ✓ · स्टॉक गिनती भेज दी', kind: 'ok')
            : Banner2("📦 Month-end: enter today's CLOSING STOCK — tap to count\nमहीने का आखिरी दिन: आज का बचा हुआ स्टॉक गिनें और भेजें",
                kind: 'short', onTap: () => openCount(context, App.myOutlet!, todayIST())),
      if (d['status'] == 'mismatch' && !admin && n(d['difference']) > 0)
        Banner2('${diffText(d['difference'])} — add the missing entry, then tap Resend.\nजो एंट्री छूट गई है वो डालें, फिर Resend दबाएँ।', kind: 'short'),
      if (d['status'] == 'matched' || d['status'] == 'locked') const Banner2('Day matched ✓ · हिसाब सही है', kind: 'ok'),
      if (_credits.isNotEmpty)
        Banner2(
            '📒 Udhaar baaki: ${_credits.length} · ${inr(_credits.fold<double>(0, (a, c) => a + n(c['due'])))}${_credits.any((c) => n(c['days']) >= 3) ? ' ⏰' : ''} — tap when paid · मिलने पर दबाएँ',
            kind: 'note',
            onTap: _creditList),
    ];

    Widget chip(Rec i) {
      final isSale = i['kind'] == 'sale', isAdj = i['kind'] == 'adjustment';
      return Padding(
        padding: const EdgeInsets.only(right: 6),
        child: ActionChip(
          backgroundColor: isSale ? kSale : (isAdj ? kAdj : kCard),
          side: const BorderSide(color: kLine),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          label: Text('${i['label']}${(i['label_hi'] ?? '') != '' ? ' · ${i['label_hi']}' : ''}',
              style: TextStyle(color: isAdj ? kAdjT : kInk, fontWeight: FontWeight.w600)),
          onPressed: () => _openEntry(_fromItem(i, '')),
        ),
      );
    }

    return Column(children: [
      Container(
        decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kLine))),
        child: Row(children: [
          strip('Cash out · नकद', inr(cashOut)),
          strip('Wallet · वॉलेट', inr(walOut)),
          admin ? strip('Sales · बिक्री', inr(salesIn), bg: kTealL) : strip('Cash at outlet · कुल कैश', inr(cashAvail), bg: kTealL),
        ]),
      ),
      AttendanceBar(
          outletId: widget.outletId,
          date: _date,
          canEdit: admin),
      Expanded(
        child: RefreshIndicator(
          onRefresh: () => _load(quiet: true),
          child: narrow(
            ListView(controller: _scroll, padding: const EdgeInsets.all(12), children: list),
            max: 760,
          ),
        ),
      ),
      if (_editable)
        Container(
          color: kCard,
          child: SafeArea(
            top: false,
            child: narrow(
              Column(children: [
                const SizedBox(height: 6),
                SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 10), children: [for (final i in saleChips) chip(i)])),
                SizedBox(height: 44, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 10), children: [for (final i in expChips) chip(i)])),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                  child: Row(children: [
                    IconButton.filledTonal(onPressed: () => _newItem(), icon: const Icon(Icons.add), tooltip: 'New item'),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: _text,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: 'Type e.g. 120 bun · लिखें',
                          isDense: true,
                          fillColor: kSoft,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filled(
                      onPressed: _text.text.trim().isEmpty ? () => toast('Use the 🎤 on your keyboard to speak · कीबोर्ड का माइक दबाएँ', ms: 3500) : _send,
                      icon: Icon(_text.text.trim().isEmpty ? Icons.mic : Icons.send),
                    ),
                  ]),
                ),
              ]),
              max: 760,
            ),
          ),
        ),
    ]);
  }

  // 🔒 owner's admin-wallet payment: shown only on the owner's screen, never to staff
  Widget _privBubble(Map<String, dynamic> p) => Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: kWalletL, borderRadius: BorderRadius.circular(14), border: Border.all(color: kWallet.withValues(alpha: 0.6), width: 1.5)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('🔒 ${p['label']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('Private · only you see this${'${p['note'] ?? ''}'.isNotEmpty ? ' · ${p['note']}' : ''}', style: const TextStyle(color: kMuted, fontSize: 12)),
            const SizedBox(height: 4),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(inr(p['amount']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
              const SizedBox(width: 8),
              const Text('Admin wallet', style: TextStyle(color: kWallet, fontSize: 12, fontWeight: FontWeight.w600)),
            ]),
          ]),
        ),
      );

  Widget _sys(String t, {bool light = false}) => Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(color: light ? kCard : kSoft, borderRadius: BorderRadius.circular(10)),
        child: Text(t, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: kInk2)),
      );

  Widget _msgBubble(Rec m) {
    final mine = m['from_user'] == App.user?.id;
    final b = '${m['body']}';
    final low = b.toLowerCase();
    final (bg, fg) = mine
        ? (kTealL, kInk)
        : low.contains('short')
            ? (kShortL, kShort)
            : low.contains('excess')
                ? (kExcessL, kExcess)
                : low.contains('matched')
                    ? (kTealL, kTealD)
                    : (kCard, kInk);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(10),
        constraints: const BoxConstraints(maxWidth: 520),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: kLine)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(b, style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
          Text(timeOf(m['created_at'] as String?), style: const TextStyle(fontSize: 11, color: kMuted)),
        ]),
      ),
    );
  }

  Widget _entryBubble(Rec e) {
    final pend = e['_pending'] == true;
    final kind = e['kind'];
    final cat = App.cat(e['category_id'] as String?);
    final bg = kind == 'sale' ? kSale : (kind == 'adjustment' ? kAdj : kCard);
    final catLine = kind == 'expense' && cat != null
        ? '${cat['name']}${e['needs_review'] == true ? ' · new' : ''}${_billSet.contains(e['id']) ? ' · 🧾 bill' : ''}'
            '${e['proof_path'] != null ? ' · 📎 proof' : ''}'
        : null;
    return Align(
      alignment: Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        constraints: const BoxConstraints(maxWidth: 420, minWidth: 200),
        child: Material(
          color: bg,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: pend || !_editable ? null : () => _editEntry(e),
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: kLine)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${e['label']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                if (catLine != null)
                  Text(catLine, style: const TextStyle(fontSize: 12, color: kMuted)),
                const SizedBox(height: 4),
                Row(children: [
                  Text(inr(e['amount']), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                  const Spacer(),
                  Text('${tagOf(e)} ${pend ? '⏳' : '✓'}',
                      style: TextStyle(fontSize: 12, color: e['mode'] == 'wallet' ? kWallet : kMuted, fontWeight: FontWeight.w600)),
                ]),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _CloseDaySheet extends StatefulWidget {
  final Rec d;
  const _CloseDaySheet({required this.d});
  @override
  State<_CloseDaySheet> createState() => _CloseDaySheetState();
}

class _CloseDaySheetState extends State<_CloseDaySheet> {
  bool _busy = false;
  @override
  Widget build(BuildContext context) {
    final d = widget.d;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Close day · दिन बंद करें', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          KV('Cash in hand · नकद', inr(d['cash_net'])),
          KV('Online / PP', inr(d['online'])),
          KV('Ownly', inr(d['aggregator'])),
          KV('Cancelled · कैंसिल', inr(d['cancelled'])),
          KV("Paid from today's cash · आज के कैश से", inr(d['cash_expenses'])),
          const Divider(),
          KV('Total sales · कुल बिक्री', inr(d['expected_sales']), bold: true),
          const Padding(padding: EdgeInsets.only(top: 6), child: Text('Not in sales · बिक्री में नहीं:', style: TextStyle(color: kMuted, fontSize: 12))),
          KV('Paid from reserve cash · पीछे के कैश से', inr(d['reserve_expenses'])),
          KV('Paid from wallet · वॉलेट से', inr(d['wallet_expenses'])),
          if (n(d['other_income_cash']) + n(d['other_income_online']) != 0)
            KV('Oil / Gatta sale · तेल / गत्ता', inr(n(d['other_income_cash']) + n(d['other_income_online']))),
          if (n(d['cash_net']) == 0) const Banner2('Cash in hand is ₹0. Did you forget to add "Cash"? · "Cash" डालना भूल गए?', kind: 'short'),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: _busy
                ? null
                : () async {
                    setState(() => _busy = true);
                    try {
                      await supabase.rpc('submit_day', params: {'p_day': d['id']});
                      if (context.mounted) Navigator.pop(context, true);
                    } catch (e) {
                      fail(e);
                      if (mounted) setState(() => _busy = false);
                    }
                  },
            child: const Text('Send to manager · मैनेजर को भेजें'),
          ),
        ]),
      ),
    );
  }
}

// =====================================================================
// ADD / EDIT ONE ENTRY
// =====================================================================
class EntryDraft {
  final String outletId, date, dayId;
  String? editId, itemId, sub, catId, partyId, proofPath;
  String label, kind, mode, name, amount, source;
  bool isNewItem, hasBill;
  EntryDraft({
    required this.outletId,
    required this.date,
    required this.dayId,
    this.editId,
    this.itemId,
    this.label = '',
    required this.kind,
    this.sub,
    this.catId,
    this.partyId,
    required this.mode,
    this.name = '',
    this.amount = '',
    this.isNewItem = false,
    this.hasBill = false,
    this.proofPath,
    this.source = 'button',
  });
}

class EntrySheet extends StatefulWidget {
  final EntryDraft draft;
  const EntrySheet({super.key, required this.draft});
  @override
  State<EntrySheet> createState() => _EntrySheetState();
}

class _EntrySheetState extends State<EntrySheet> {
  EntryDraft get s => widget.draft;
  late final _amount = TextEditingController(text: s.amount);
  late final _name = TextEditingController(text: s.name);
  List<BillPage> _pages = [];
  Rec? _bill;
  String? _billErr;
  bool _billBusy = false, _saving = false;
  Uint8List? _proof;
  String? _proofUrl;
  bool _catTouched = false;

  bool get _isExp => s.kind == 'expense';
  bool get _isOther => s.kind == 'sale' && s.sub == 'other';

  Widget _modeBtn(String m, String t, String hi, Color c) {
    final on = s.mode == m || (m == 'online' && _isOther && s.mode != 'cash');
    return Expanded(
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 56),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          backgroundColor: on ? c.withValues(alpha: .10) : null,
          side: BorderSide(color: on ? c : kLine, width: on ? 2 : 1.5),
          foregroundColor: on ? c : kInk,
        ),
        onPressed: () => setState(() => s.mode = m),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(t, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          Text(hi, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 11)),
        ]),
      ),
    );
  }

  @override
  void dispose() {
    _amount.dispose();
    _name.dispose();
    super.dispose();
  }

  String _catText() => [_name.text, ...rows(_bill?['items']).map((i) => '${i['name']}')].join(' ');

  Future<void> _addPages(bool camera) async {
    try {
      final add = await pickPages(camera: camera);
      if (add.isEmpty) return;
      setState(() {
        _pages = [..._pages, ...add];
        _bill = null;
        _billErr = null;
      });
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _read() async {
    if (_pages.isEmpty) return;
    setState(() {
      _billErr = null;
      _billBusy = true;
    });
    try {
      final data = await readBill(_pages);
      if (data['usable'] != true) {
        _billErr = '${problemText(data)}. Tap "Start again" and take the photos again · दोबारा फोटो लें';
      } else {
        _bill = data;
        final total = n(data['total'] ?? data['items_total']);
        if (total > 0 && n(_amount.text) == 0) _amount.text = qtyText(total);
        if (s.isNewItem && _name.text.trim().isEmpty && (data['party_name'] ?? '') != '') _name.text = '${data['party_name']}';
      }
    } catch (e) {
      _billErr = isNetError(e) ? 'Bill photo needs internet · बिल के लिए इंटरनेट चाहिए' : 'Could not read the bill: ${niceError(e)}';
    }
    if (mounted) setState(() => _billBusy = false);
  }

  void _useTotal(double v) {
    setState(() {
      _bill!['total'] = v;
      if (_bill!['subtotal'] != null && (v - n(_bill!['items_total'])).abs() <= 2) _bill!['subtotal'] = v;
      _bill!['adds_up'] = true;
      _amount.text = qtyText(v);
    });
    toast('Amount set to ${inr(v)}');
  }

  Future<void> _pickProof() async {
    try {
      final b = await pickOnePhoto();
      if (b != null) setState(() => _proof = b);
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _viewProof() async {
    try {
      final u = await supabase.storage.from('bills').createSignedUrl(s.proofPath!, 600);
      setState(() => _proofUrl = u);
    } catch (e) {
      fail(e);
    }
  }

  Future<void> _save() async {
    final amount = n(_amount.text);
    if (!(amount > 0)) return toast('Enter amount · रकम डालें');
    if (_billBusy) return toast('Wait — reading bill… · बिल पढ़ रहे हैं');
    if (_pages.isNotEmpty && _bill == null) {
      return toast('Tap "Done, read bill" first, or "Start again" to remove the photos · पहले "हो गया" दबाएँ', ms: 4000);
    }
    final billTotal = _bill == null ? 0.0 : n(_bill!['total'] ?? _bill!['items_total']);
    if (billTotal > 0 && (billTotal - amount).abs() > 1) {
      if (!await confirmBox(context, 'Bill total is ${inr(billTotal)} but amount is ${inr(amount)}. Save anyway? · फिर भी सेव करें?', yes: 'Save')) return;
    }
    setState(() => _saving = true);
    try {
      String? proofPath;
      if (_proof != null) proofPath = await uploadProof(s.outletId, s.date, _proof!);
      final withBill = _bill != null && _pages.isNotEmpty;
      if (s.editId != null) {
        final patch = <String, dynamic>{'amount': amount};
        if (_isExp || _isOther) patch['mode'] = s.mode;
        if (proofPath != null) patch['proof_path'] = proofPath;
        if (_isExp && s.catId != null) {
          patch['category_id'] = s.catId;
          patch['needs_review'] = false;
        }
        await supabase.from('entries').update(patch).eq('id', s.editId!);
        if (withBill) {
          try {
            await attachBill(entryId: s.editId, outletId: s.outletId, date: s.date, bill: _bill!, pages: _pages, partyId: s.partyId);
          } catch (e) {
            toast('Saved, but bill photo failed: ${niceError(e)}', ms: 5000);
          }
        }
      } else {
        Rec row;
        if (s.isNewItem) {
          final name = _name.text.trim();
          if (name.isEmpty) {
            setState(() => _saving = false);
            return toast('Type what it is for · नाम लिखें');
          }
          String? catId = s.catId == 'ASK'
              ? App.cats.where((c) => c['name'] == 'Other').map((c) => c['id'] as String?).firstOrNull
              : (s.catId ?? suggestCats(_catText()).sug.map((c) => c['id'] as String?).firstOrNull);
          if (catId == null) {
            setState(() => _saving = false);
            return toast('Choose a category · श्रेणी चुनें');
          }
          // keep it as a button for next time (same name at this outlet → reuse)
          var item = App.items
              .where((i) => '${i['label']}'.toLowerCase() == name.toLowerCase() && (i['outlet_id'] == null || i['outlet_id'] == s.outletId))
              .firstOrNull;
          if (item == null) {
            try {
              final made = await supabase
                  .from('quick_items')
                  .insert({
                    'label': name,
                    'kind': 'expense',
                    'category_id': catId,
                    'default_mode': s.mode,
                    'outlet_id': s.outletId,
                    'keywords': [name.toLowerCase()],
                    'sort': 60,
                  })
                  .select()
                  .single();
              item = Map<String, dynamic>.from(made);
              App.items.add(item);
            } catch (_) {}
          }
          row = {
            'day_id': s.dayId,
            'kind': 'expense',
            'mode': s.mode,
            'category_id': catId,
            'quick_item_id': item?['id'],
            'label': name,
            'amount': amount,
            'source': 'new',
            'needs_review': s.catId == 'ASK' || !App.isAdmin,
            'proof_path': proofPath,
          };
        } else {
          row = {
            'day_id': s.dayId,
            'kind': s.kind,
            'sub': s.sub,
            'mode': s.mode,
            'category_id': s.catId,
            'party_id': s.partyId,
            'quick_item_id': s.itemId,
            'label': s.label,
            'amount': amount,
            'source': s.source,
            'proof_path': proofPath,
          };
        }
        if (withBill) {
          row['client_id'] = newId();
          final made = await supabase.from('entries').insert(row).select('id').single();
          try {
            await attachBill(entryId: '${made['id']}', outletId: s.outletId, date: s.date, bill: _bill!, pages: _pages, partyId: s.partyId);
          } catch (e) {
            toast('Entry saved, but the bill photo could not be saved: ${niceError(e)}', ms: 5000);
          }
        } else {
          final kept = await Outbox.saveEntry(row);
          if (kept) toast('Saved on phone · इंटरनेट आने पर भेज देंगे');
        }
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      fail(e);
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    if (!await confirmBox(context, 'Delete this entry? · यह एंट्री हटाएँ?', yes: 'Delete')) return;
    try {
      await supabase.from('entries').delete().eq('id', s.editId!);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      fail(e);
    }
  }

  Widget _catChips() {
    final sg = suggestCats(_catText());
    final chosen = s.catId ?? (sg.sug.isEmpty ? null : sg.sug.first['id']);
    return Wrap(spacing: 6, runSpacing: 6, children: [
      for (final c in sg.all.take(14))
        ChoiceChip(
          label: Text('${sg.sug.contains(c) ? '★ ' : ''}${c['name']}'),
          selected: c['id'] == chosen,
          onSelected: (_) => setState(() {
            s.catId = '${c['id']}';
            _catTouched = true;
          }),
        ),
      ChoiceChip(
        label: const Text('Not sure – ask manager'),
        selected: s.catId == 'ASK',
        onSelected: (_) => setState(() => s.catId = 'ASK'),
      ),
    ]);
  }

  Widget _billSection() {
    if (_billBusy) return const Reading();
    if (_bill == null && _pages.isNotEmpty) {
      return PagesBox(
        pages: _pages,
        error: _billErr,
        onCamera: () => _addPages(true),
        onGallery: () => _addPages(false),
        onDone: _read,
        onClear: () => setState(() {
          _pages = [];
          _billErr = null;
        }),
      );
    }
    if (_bill != null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        BillCard(_bill!, entered: n(_amount.text), onPickTotal: _bill!['adds_up'] == false ? _useTotal : null),
        Row(children: [
          TextButton(
              onPressed: () {
                setState(() {
                  _bill = null;
                  _pages = [];
                });
                _addPages(isPhone);
              },
              child: const Text('Retake · फिर से')),
          TextButton(
              onPressed: () => setState(() {
                    _bill = null;
                    _pages = [];
                    _billErr = null;
                  }),
              child: const Text('Remove bill')),
        ]),
      ]);
    }
    if (s.hasBill && s.editId != null) {
      return OutlinedButton(onPressed: () => showBillForEntry(context, s.editId!), child: const Text('🧾 View bill · बिल देखें'));
    }
    return Row(children: [
      if (isPhone) Expanded(child: OutlinedButton(onPressed: () => _addPages(true), child: const Text('📷 Bill photo · बिल फोटो'))),
      if (isPhone) const SizedBox(width: 8),
      Expanded(child: OutlinedButton(onPressed: () => _addPages(false), child: Text(isPhone ? 'Gallery / PDF' : '🧾 Bill photo / PDF'))),
    ]);
  }

  Widget _proofSection() {
    const need = false; // screenshot is optional
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: need ? kWalletL : kSoft, borderRadius: BorderRadius.circular(12), border: Border.all(color: need ? kWallet : kLine)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const Text('📎 Payment screenshot (optional) · स्क्रीनशॉट (ज़रूरी नहीं)', style: TextStyle(fontWeight: FontWeight.w600)),
        if (_proof != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(_proof!, height: 200, fit: BoxFit.contain)))
        else if (_proofUrl != null)
          Padding(padding: const EdgeInsets.only(top: 8), child: ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.network(_proofUrl!, height: 200, fit: BoxFit.contain))),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          if (s.proofPath != null && _proof == null && _proofUrl == null) OutlinedButton(onPressed: _viewProof, child: const Text('View screenshot')),
          (_proof != null || s.proofPath != null)
              ? OutlinedButton(onPressed: _pickProof, child: const Text('Change'))
              : FilledButton(onPressed: _pickProof, child: const Text('Attach screenshot · जोड़ें')),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isNew = s.isNewItem;
    final catList = s.editId != null && _isExp && !isNew ? suggestCats(s.name).all : <Rec>[];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(isNew ? 'New item · नया' : s.label, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          if (isNew) ...[
            TextField(
              controller: _name,
              autofocus: s.name.isEmpty,
              decoration: const InputDecoration(labelText: 'What is it for? · किस लिए? (e.g. Marker)'),
              onChanged: (_) => setState(() {
                if (!_catTouched && s.catId != 'ASK') s.catId = null;
              }),
            ),
            const SizedBox(height: 10),
            const Text('Which category? · कौन सी श्रेणी?', style: TextStyle(color: kMuted)),
            const SizedBox(height: 6),
            _catChips(),
            const SizedBox(height: 12),
          ],
          if (_isExp) ...[
            Row(children: [
              _modeBtn('cash', "Today's cash", 'आज के कैश से', kTeal),
              const SizedBox(width: 6),
              _modeBtn('reserve', 'Reserve cash', 'पीछे के कैश से', kAdjT),
              const SizedBox(width: 6),
              _modeBtn('wallet', 'Wallet', 'वॉलेट से', kWallet),
            ]),
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 10),
              child: Text(
                  s.mode == 'reserve'
                      ? "Old saved cash (e.g. boneless chicken, Anmol Traders) — not counted in today's sales match"
                      : s.mode == 'wallet'
                          ? "Paid from the wallet — not counted in today's sales match"
                          : "Paid from today's sale cash — counted in the sales match",
                  style: const TextStyle(color: kMuted, fontSize: 12)),
            ),
          ],
          if (_isOther) ...[
            Row(children: [
              _modeBtn('cash', 'Cash', 'नकद', kTeal),
              const SizedBox(width: 6),
              _modeBtn('online', 'Online', 'ऑनलाइन', kTeal),
            ]),
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 10),
              child: Text('Not a food sale — not counted in the Petpooja match · Petpooja मिलान में नहीं गिना जाएगा',
                  style: TextStyle(color: kMuted, fontSize: 12)),
            ),
          ],
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: TextField(
                controller: _amount,
                autofocus: !isNew || s.name.isNotEmpty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                textInputAction: TextInputAction.done,
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
                decoration: const InputDecoration(labelText: 'Amount · रकम (₹)', prefixText: '₹ '),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _save(),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 64,
              child: FilledButton(
                style: FilledButton.styleFrom(backgroundColor: kBtnDark, minimumSize: const Size(92, 64)),
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(s.editId != null ? 'Save' : 'Add', style: const TextStyle(fontSize: 17)),
                        Text(s.editId != null ? 'सेव' : 'जोड़ें', style: const TextStyle(fontSize: 11)),
                      ]),
              ),
            ),
          ]),
          if (_isExp && s.mode == 'wallet') _proofSection(),
          if (_isExp) ...[const SizedBox(height: 6), _billSection()],
          if (catList.isNotEmpty) ...[
            const SizedBox(height: 10),
            DropdownButtonFormField<String>(
              initialValue: catList.any((c) => c['id'] == s.catId) ? s.catId : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [for (final c in catList) DropdownMenuItem(value: '${c['id']}', child: Text('${c['name']}'))],
              onChanged: (v) => s.catId = v,
            ),
          ],
          if (s.editId != null) ...[
            const SizedBox(height: 14),
            const SizedBox(height: 8),
            OutlinedButton(style: OutlinedButton.styleFrom(foregroundColor: kShort), onPressed: _saving ? null : _delete, child: const Text('Delete · हटाएँ')),
          ],
        ]),
      ),
    );
  }
}
