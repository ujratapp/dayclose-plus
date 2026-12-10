import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// DayClose+ uses the SAME database as DayClose (Supabase project yrqvvtnrxecrogtadbqw).
// The publishable key is safe inside the app: row security in the database decides
// what each login can see.
const supabaseUrl = 'https://yrqvvtnrxecrogtadbqw.supabase.co';
const supabaseKey = 'sb_publishable_1_5qjneo3xkUjGJ95CsjUw_l8ZwQUzq';

// Restokk (ordering app) — only used to read Store invoice prices with the DayClose key.
const restokkUrl = 'https://apzbjbkgjkmajbnhsxtj.supabase.co';
const restokkKey = 'sb_publishable_m5ZEf_5uO4jXj6a-fWB2Jw_KuT0pG4X';

const appName = 'DayClose+';
const loginDomain = 'dayclose.app';

final supabase = Supabase.instance.client;

String toEmail(String id) {
  final u = id.trim().toLowerCase();
  return u.contains('@') ? u : '$u@$loginDomain';
}

// ---------------------------------------------------------------- numbers
double n(dynamic v) {
  if (v is num) return v.toDouble();
  return double.tryParse('${v ?? ''}'.replaceAll(',', '').trim()) ?? 0;
}

double? nOrNull(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  final s = '$v'.replaceAll(',', '').trim();
  if (s.isEmpty) return null;
  return double.tryParse(s);
}

final _money = NumberFormat('#,##,##0.##', 'en_IN');
final _money0 = NumberFormat('#,##,##0', 'en_IN');
String inr(dynamic v) {
  final d = n(v);
  // whole rupees from ₹1,000 up (same as the website)
  return '${d < 0 ? '−₹' : '₹'}${(d.abs() >= 1000 ? _money0 : _money).format(d.abs())}';
}

String qtyText(dynamic v) {
  if (v == null) return '';
  final d = n(v);
  return d == d.roundToDouble() ? d.toInt().toString() : d.toString();
}

// ---------------------------------------------------------------- dates (India time)
final _ymd = DateFormat('yyyy-MM-dd');
DateTime _nowIST() => DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
String todayIST() => _ymd.format(_nowIST());

String addDays(String d, int days) {
  final x = DateTime.parse('${d}T00:00:00Z').add(Duration(days: days));
  return _ymd.format(x);
}

String fmtDate(String? d) {
  if (d == null || d.isEmpty) return '';
  final x = DateTime.tryParse(d.length >= 10 ? d.substring(0, 10) : d);
  if (x == null) return d;
  return DateFormat('EEE, d MMM').format(x);
}

String timeOf(String? ts) {
  final x = DateTime.tryParse(ts ?? '');
  if (x == null) return '';
  return DateFormat('h:mm a').format(x.toUtc().add(const Duration(hours: 5, minutes: 30)));
}

String dateTimeOf(String? ts) {
  final x = DateTime.tryParse(ts ?? '');
  if (x == null) return '';
  return DateFormat('d MMM yyyy, h:mm a').format(x.toUtc().add(const Duration(hours: 5, minutes: 30)));
}

bool isValidDate(String? d) => d != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(d) && DateTime.tryParse(d) != null;

bool monthEndHint(String d) {
  final t = DateTime.parse('${d}T00:00:00Z');
  return t.add(const Duration(days: 1)).day == 1 || t.day == 1;
}

String diffText(dynamic d) {
  if (d == null) return '';
  final v = n(d);
  if (v == 0) return 'All matched';
  return v > 0 ? '${inr(v)} Short' : '${inr(-v)} Excess';
}

/// Short readable error for the screen
String niceError(Object e) {
  if (e is PostgrestException) return e.message;
  if (e is AuthException) return e.message;
  if (e is StorageException) return e.message;
  final s = e.toString();
  if (s.contains('SocketException') || s.contains('Failed host lookup') || s.contains('ClientException')) {
    return 'No internet · इंटरनेट नहीं है';
  }
  return s.replaceFirst('Exception: ', '');
}

bool isNetError(Object e) {
  final s = e.toString();
  return s.contains('SocketException') || s.contains('Failed host lookup') || s.contains('ClientException') ||
      s.contains('Connection') || s.contains('TimeoutException');
}
