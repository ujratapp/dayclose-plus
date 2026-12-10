// =====================================================================
// Staff attendance for outlets without a working thumb machine
// (Camp, Kondhwa). Same tables as DayClose web: outlet_staff +
// staff_attendance (18_staff_attendance.sql). Staff mark each person
// Present / Absent / Off; owner sees it on the Today tiles.
// =====================================================================
import 'package:flutter/material.dart';

import 'config.dart';
import 'data.dart';
import 'face_page.dart';
import 'ui.dart';

int istHour() => DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)).hour;

class AttData {
  final List<Map<String, dynamic>> staff;
  final Map<String, String> marks; // staff id -> P / A / O
  final List<Map<String, dynamic>> punches; // today's selfie punches (all outlets)
  final Set<String> faces; // staff ids with a registered face
  AttData(this.staff, this.marks, [this.punches = const [], this.faces = const {}]);
  static final empty = AttData(const [], const {});
  List<Map<String, dynamic>> pendingOf(String staffId) =>
      punches.where((p) => '${p['staff_id']}' == staffId && p['status'] == 'pending').toList();

  /// outlet where the person last punched IN today (ok punches), or null
  String? whereOf(String staffId) {
    final ins = punches.where((p) => '${p['staff_id']}' == staffId && p['status'] == 'ok' && p['kind'] == 'in').toList();
    return ins.isEmpty ? null : '${ins.last['outlet_id']}';
  }

  String? lastInAt(String staffId) {
    final ins = punches.where((p) => '${p['staff_id']}' == staffId && p['status'] == 'ok' && p['kind'] == 'in').toList();
    return ins.isEmpty ? null : '${ins.last['at']}';
  }

  String? outAt(String staffId) {
    final lastIn = lastInAt(staffId);
    if (lastIn == null) return null;
    final outs = punches.where((p) => '${p['staff_id']}' == staffId && p['status'] == 'ok' && p['kind'] == 'out' && '${p['at']}'.compareTo(lastIn) > 0).toList();
    return outs.isEmpty ? null : '${outs.last['at']}';
  }

  List<Map<String, dynamic>> here(String outletId) => [for (final p in staff) if (whereOf('${p['id']}') == outletId) p];
  List<Map<String, dynamic>> notIn() =>
      [for (final p in staff) if (whereOf('${p['id']}') == null && marks['${p['id']}'] != 'P' && marks['${p['id']}'] != 'O') p];
  int get pending => punches.where((p) => p['status'] == 'pending').length;

  static Future<AttData> load(String date, {String? outletId, bool withFaces = false}) async {
    try {
      // Camp + Kondhwa share one staff pool, so everything is loaded (outletId is ignored)
      final res = await Future.wait<dynamic>([
        supabase.from('outlet_staff').select().eq('active', true).order('sort').order('name'),
        supabase.from('staff_attendance').select().eq('date', date),
        supabase.from('staff_punches').select().eq('date', date).neq('status', 'rejected').order('at'),
        withFaces ? supabase.rpc('att_face_list', params: {'p_outlet': null}).catchError((_) => []) : Future.value([]),
      ]);
      return AttData([for (final r in res[0] as List) Map<String, dynamic>.from(r as Map)],
          {for (final m in res[1] as List) '${m['staff_id']}': '${m['status']}'},
          [for (final r in res[2] as List) Map<String, dynamic>.from(r as Map)],
          {for (final f in (res[3] as List? ?? [])) '${(f as Map)['staff_id']}'});
    } catch (_) {
      return empty; // attendance not set up yet
    }
  }

}

String hm(String? iso) {
  if (iso == null) return '';
  final t = DateTime.parse(iso).toUtc().add(const Duration(hours: 5, minutes: 30));
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// Small summary for an outlet tile on the owner's Today screen.
class AttTileLine extends StatelessWidget {
  final AttData data;
  final String outletId, date;
  const AttTileLine({super.key, required this.data, required this.outletId, required this.date});

  @override
  Widget build(BuildContext context) {
    if (data.staff.isEmpty) return const SizedBox.shrink();
    final here = data.here(outletId);
    final code = '${App.outlet(outletId)?['code'] ?? ''}'.toUpperCase();
    if (here.isEmpty && code != 'CAMP' && code != 'KONDHWA') return const SizedBox.shrink();
    final late = date.compareTo(todayIST()) < 0 || istHour() >= 12;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
          color: here.isEmpty && late ? const Color(0xFFFDECEA) : const Color(0xFFF4F6F5), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (here.isEmpty)
          Text('👥 nobody punched in here', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: late ? kShort : kMuted))
        else ...[
          Text('👥 ${here.length} here', style: const TextStyle(fontSize: 12, color: kTealD, fontWeight: FontWeight.w700)),
          for (final p in here.take(4))
            Text('${p['name']} · ${data.outAt('${p['id']}') != null ? 'out ${hm(data.outAt('${p['id']}'))}' : 'in ${hm(data.lastInAt('${p['id']}'))}'}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12)),
        ],
      ]),
    );
  }
}

/// Attendance strip at the top of an outlet's day screen.
class AttendanceBar extends StatefulWidget {
  final String outletId, date;
  final bool canEdit;
  const AttendanceBar({super.key, required this.outletId, required this.date, required this.canEdit});
  @override
  State<AttendanceBar> createState() => _AttendanceBarState();
}

class _AttendanceBarState extends State<AttendanceBar> {
  AttData _d = AttData.empty;
  bool _open = false;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AttendanceBar old) {
    super.didUpdateWidget(old);
    if (old.date != widget.date || old.outletId != widget.outletId) _load();
  }

  Future<void> _load() async {
    final d = await AttData.load(widget.date, outletId: widget.outletId);
    if (mounted) setState(() => _d = d);
  }

  Future<void> _mark(String id, String k) async {
    final cur = _d.marks[id];
    setState(() => _busy.add(id));
    try {
      await supabase.rpc('att_mark', params: {'p_staff': id, 'p_date': widget.date, 'p_status': cur == k ? '' : k});
      await _load();
    } catch (e) {
      fail(e);
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = _d.staff;
    if (st.isEmpty) return const SizedBox.shrink();
    if (!widget.canEdit) {
      final here = _d.here(widget.outletId);
      final notIn = _d.notIn();
      return Container(
        width: double.infinity,
        color: kTealL,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('👥 Here today: ${here.isEmpty ? 'nobody yet' : here.map((p) => '${p['name']} ${hm(_d.lastInAt('${p['id']}'))}').join(', ')}',
              style: const TextStyle(color: kTealD, fontWeight: FontWeight.w600, fontSize: 13)),
          if (notIn.isNotEmpty)
            Text('Not in yet: ${notIn.map((p) => p['name']).join(', ')}', style: const TextStyle(color: kShort, fontSize: 12, fontWeight: FontWeight.w600)),
          if (widget.date == todayIST())
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: kTealD, minimumSize: const Size.fromHeight(46)),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Punch in / out · सेल्फी हाज़िरी', style: TextStyle(fontWeight: FontWeight.w700)),
                onPressed: () async {
                  await openFacePunch(context, outletId: widget.outletId, staff: _d.staff);
                  _load();
                },
              ),
            ),
        ]),
      );
    }
    // admin: who is where + details (approvals, marks, punches by hand)
    {
      final here = _d.here(widget.outletId);
      final notIn = _d.notIn();
      final pend = _d.pending;
      return Material(
        color: pend > 0 ? const Color(0xFFFFF4F2) : kTealL,
        child: InkWell(
          onTap: () async {
            await showAttDetail(context, widget.date);
            _load();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('👥 Here: ${here.isEmpty ? 'nobody yet' : here.map((p) => '${p['name']} ${hm(_d.lastInAt('${p['id']}'))}').join(', ')}',
                      style: const TextStyle(color: kTealD, fontWeight: FontWeight.w600, fontSize: 13)),
                  if (notIn.isNotEmpty)
                    Text('Not in: ${notIn.map((p) => p['name']).join(', ')}', style: const TextStyle(color: kShort, fontSize: 12)),
                  if (pend > 0) Text('⏳ $pend punch(es) waiting for your OK', style: const TextStyle(color: kShort, fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              ),
              const Text('Details', style: TextStyle(color: kTealD, fontSize: 12, decoration: TextDecoration.underline)),
            ]),
          ),
        ),
      );
    }
    // ignore: dead_code
    final marked = st.where((p) => _d.marks.containsKey('${p['id']}')).length;
    final all = marked == st.length;
    final late = widget.date == todayIST() && istHour() >= 11 && !all;
    if (all && !_open) {
      final pc = st.where((p) => _d.marks['${p['id']}'] == 'P').length;
      final ab = [for (final p in st) if (_d.marks['${p['id']}'] == 'A') '${p['name']}'];
      return Material(
        color: kTealL,
        child: InkWell(
          onTap: () => setState(() => _open = true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(children: [
              Expanded(
                child: Text('👥 Staff: $pc present${ab.isNotEmpty ? ' · ${ab.length} absent (${ab.join(', ')})' : ''}',
                    style: const TextStyle(color: kTealD, fontWeight: FontWeight.w600, fontSize: 13)),
              ),
              Text(widget.canEdit ? 'Change' : 'View',
                  style: const TextStyle(color: kTealD, fontSize: 12, decoration: TextDecoration.underline)),
            ]),
          ),
        ),
      );
    }
    Widget btn(String id, String k, String label) {
      final on = _d.marks[id] == k;
      final col = k == 'P' ? kTealD : (k == 'A' ? kShort : const Color(0xFF555555));
      return Padding(
        padding: const EdgeInsets.only(left: 6),
        child: SizedBox(
          height: 42,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(64, 42),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              backgroundColor: on ? col.withValues(alpha: 0.12) : Colors.white,
              side: BorderSide(color: on ? col : kLine, width: 2),
              foregroundColor: on ? col : kInk,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onPressed: widget.canEdit && !_busy.contains(id) ? () => _mark(id, k) : null,
            child: Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        ),
      );
    }

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.45),
      decoration: BoxDecoration(
        color: late ? const Color(0xFFFFF4F2) : Colors.white,
        border: Border(bottom: BorderSide(color: late ? kShort : kLine, width: late ? 2 : 1)),
      ),
      child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(14, 8, 14, 8), children: [
        Row(children: [
          const Expanded(child: Text('Staff attendance · हाज़िरी', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15))),
          all
              ? TextButton(onPressed: () => setState(() => _open = false), child: const Text('Done'))
              : Text('$marked/${st.length}', style: const TextStyle(color: kMuted)),
        ]),
        if (late)
          const Padding(
            padding: EdgeInsets.only(bottom: 4),
            child: Text('Please mark now · अभी हाज़िरी लगाएँ', style: TextStyle(color: kShort, fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        for (final p in st)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: const BoxDecoration(border: Border(top: BorderSide(color: kLine))),
            child: Row(children: [
              Expanded(
                child: Text('${p['name']}', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              ),
              btn('${p['id']}', 'P', 'Present'),
              btn('${p['id']}', 'A', 'Absent'),
              btn('${p['id']}', 'O', 'Off'),
            ]),
          ),
      ]),
    );
  }
}


// =====================================================================
// Admin: staff detail for a day (same as the website's "Details" sheet)
// =====================================================================
Future<void> showAttDetail(BuildContext context, String date) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => _AttDetail(date: date),
    );

class _AttDetail extends StatefulWidget {
  final String date;
  const _AttDetail({required this.date});
  @override
  State<_AttDetail> createState() => _AttDetailState();
}

class _AttDetailState extends State<_AttDetail> {
  AttData? _d;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await AttData.load(widget.date, withFaces: true);
    if (mounted) setState(() => _d = d);
  }

  Future<void> _run(Future<void> Function() f) async {
    setState(() => _busy = true);
    try {
      await f();
      await _load();
    } catch (e) {
      fail(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  String _line(Rec p, AttData d) {
    final id = '${p['id']}';
    final bits = <String>[];
    final w = d.whereOf(id);
    if (w != null) bits.add('${App.outletName(w)} · in ${hm(d.lastInAt(id))}${d.outAt(id) != null ? ' · out ${hm(d.outAt(id))}' : ''}');
    final mk = d.marks[id];
    if (mk == 'P' && w == null) bits.add('Present (marked by hand)');
    if (mk == 'O') bits.add('Off');
    if (mk == 'A') bits.add('Absent (marked)');
    if (bits.isEmpty) bits.add(widget.date.compareTo(todayIST()) < 0 || istHour() >= 12 ? 'Absent — no punch' : 'Not in yet');
    return bits.join(' · ');
  }

  Future<void> _manual(Rec p, AttData d) async {
    final id = '${p['id']}';
    final w = d.whereOf(id);
    final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
    await showForm(context,
        title: 'Add punch by hand · ${p['name']}',
        fields: [
          FF('outlet', 'Where', type: 'select', options: [for (final o in App.realOutlets) ('${o['id']}', '${o['name']}')], value: w ?? '${p['outlet_id'] ?? ''}'),
          FF('kind', 'In or out', type: 'select', options: const [('in', 'IN (came)'), ('out', 'OUT (left)')], value: w != null && d.outAt(id) == null ? 'out' : 'in'),
          FF('time', 'Time (24h, e.g. 10:30 or 22:30)', value: '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}'),
        ],
        onSave: (v) async {
          if (!RegExp(r'^\d{1,2}:\d{2}$').hasMatch('${v['time']}')) throw Exception('Time like 10:30');
          await supabase.rpc('att_punch_manual', params: {'p_staff': id, 'p_outlet': v['outlet'], 'p_date': widget.date, 'p_kind': v['kind'], 'p_time': v['time']});
        });
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.88),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text('Staff · ${fmtDate(widget.date)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
            const Text('Punches come from the selfie. Present / Absent / Off and + are only for when a phone or face check fails.',
                style: TextStyle(color: kMuted, fontSize: 12)),
            const SizedBox(height: 6),
            if (d == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
            if (d != null)
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final p in d.staff)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: const BoxDecoration(border: Border(bottom: BorderSide(color: kLine))),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(
                            child: Text('${p['name']}${d.faces.contains('${p['id']}') ? '' : '  · no face'}',
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15), maxLines: 1, overflow: TextOverflow.ellipsis),
                          ),
                          for (final k in const ['P', 'A', 'O'])
                            Padding(
                              padding: const EdgeInsets.only(left: 4),
                              child: ChoiceChip(
                                label: Text(k == 'P' ? 'Present' : k == 'A' ? 'Absent' : 'Off', style: const TextStyle(fontSize: 12)),
                                selected: d.marks['${p['id']}'] == k,
                                visualDensity: VisualDensity.compact,
                                onSelected: _busy
                                    ? null
                                    : (_) => _run(() async => supabase.rpc('att_mark', params: {
                                          'p_staff': p['id'], 'p_date': widget.date, 'p_status': d.marks['${p['id']}'] == k ? '' : k})),
                              ),
                            ),
                          IconButton(tooltip: 'Add punch by hand', onPressed: _busy ? null : () => _manual(p, d), icon: const Icon(Icons.add_circle_outline)),
                        ]),
                        Text(_line(p, d), style: const TextStyle(color: kMuted, fontSize: 12)),
                        for (final x in d.pendingOf('${p['id']}'))
                          Container(
                            margin: const EdgeInsets.only(top: 6),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(color: const Color(0xFFFFF4F2), borderRadius: BorderRadius.circular(10)),
                            child: Row(children: [
                              Expanded(
                                child: Text('⏳ ${'${x['kind']}'.toUpperCase()} ${hm('${x['at']}')} at ${App.outletName('${x['outlet_id']}')} — face not recognised',
                                    style: const TextStyle(fontSize: 12)),
                              ),
                              TextButton(onPressed: _busy ? null : () => _run(() async => supabase.rpc('att_punch_decide', params: {'p_id': x['id'], 'p_ok': true})), child: const Text('OK')),
                              TextButton(
                                  onPressed: _busy ? null : () => _run(() async => supabase.rpc('att_punch_decide', params: {'p_id': x['id'], 'p_ok': false})),
                                  child: const Text('Reject', style: TextStyle(color: kShort))),
                            ]),
                          ),
                      ]),
                    ),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}

// =====================================================================
// Register a face: list of staff (outlet phone menu, and admin settings)
// =====================================================================
Future<void> showFaceList(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (c) => const _FaceList(),
    );

class _FaceList extends StatefulWidget {
  const _FaceList();
  @override
  State<_FaceList> createState() => _FaceListState();
}

class _FaceListState extends State<_FaceList> {
  AttData? _d;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final d = await AttData.load(todayIST(), withFaces: true);
    if (mounted) setState(() => _d = d);
  }

  @override
  Widget build(BuildContext context) {
    final d = _d;
    final open = App.settings['face_open'] == true;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(child: Text('Register a face · चेहरा रजिस्टर', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700))),
              IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
            ]),
            Text(
                open || App.isAdmin
                    ? 'Tap a name, then that person looks at the camera and follows the moves. The owner gets an alert.'
                    : "Only ⭐ staff can register faces. First the ⭐ person's face is checked, then the new person's. The owner gets an alert.",
                style: const TextStyle(color: kMuted, fontSize: 12)),
            const SizedBox(height: 6),
            if (d == null) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
            if (d != null)
              Flexible(
                child: ListView(shrinkWrap: true, children: [
                  for (final p in d.staff)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('${p['can_register'] == true ? '⭐ ' : ''}${p['name']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(d.faces.contains('${p['id']}') ? '✓ registered — tap to register again' : '✗ not registered'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        final ok = await openFaceRegister(context, person: p, needRegistrar: !App.isAdmin && !open);
                        if (ok) toast('Face saved ✓');
                        _load();
                      },
                    ),
                ]),
              ),
          ]),
        ),
      ),
    );
  }
}
