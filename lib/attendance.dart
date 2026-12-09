// =====================================================================
// Staff attendance for outlets without a working thumb machine
// (Camp, Kondhwa). Same tables as DayClose web: outlet_staff +
// staff_attendance (18_staff_attendance.sql). Staff mark each person
// Present / Absent / Off; owner sees it on the Today tiles.
// =====================================================================
import 'package:flutter/material.dart';

import 'config.dart';
import 'data.dart';
import 'ui.dart';

int istHour() => DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30)).hour;

class AttData {
  final List<Map<String, dynamic>> staff;
  final Map<String, String> marks; // staff id -> P / A / O
  final List<Map<String, dynamic>> punches; // today's selfie punches (all outlets)
  AttData(this.staff, this.marks, [this.punches = const []]);
  static final empty = AttData(const [], const {});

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

  static Future<AttData> load(String date, {String? outletId}) async {
    try {
      // Camp + Kondhwa share one staff pool, so everything is loaded (outletId is ignored)
      final res = await Future.wait([
        supabase.from('outlet_staff').select().eq('active', true).order('sort').order('name'),
        supabase.from('staff_attendance').select().eq('date', date),
        supabase.from('staff_punches').select().eq('date', date).neq('status', 'rejected').order('at'),
      ]);
      return AttData([for (final r in res[0] as List) Map<String, dynamic>.from(r as Map)],
          {for (final m in res[1] as List) '${m['staff_id']}': '${m['status']}'},
          [for (final r in res[2] as List) Map<String, dynamic>.from(r as Map)]);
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
          const Text('Selfie punch: open the DayClose website on this phone · सेल्फी पंच DayClose वेबसाइट से',
              style: TextStyle(color: kMuted, fontSize: 11)),
        ]),
      );
    }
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
