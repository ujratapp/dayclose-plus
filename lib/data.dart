import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';

typedef Rec = Map<String, dynamic>;

List<Rec> rows(dynamic v) => v == null ? <Rec>[] : List<Rec>.from((v as List).map((e) => Map<String, dynamic>.from(e as Map)));

String newId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Everything the app keeps in memory while logged in.
class App {
  static User? user;
  static Rec? profile;
  static List<Rec> outlets = [], cats = [], items = [], parties = [], people = [];
  static Rec settings = {'comp_in_petpooja': false};

  /// Bumped whenever live data changes (another phone added an entry, a day was matched…).
  static final changes = ValueNotifier<int>(0);

  static String get role => '${profile?['role'] ?? 'pending'}';
  static bool get isAdmin => role == 'owner' || role == 'manager';
  static bool get isOwner => role == 'owner';
  static String? get myOutlet => profile?['outlet_id'] as String?;

  static Rec? outlet(String? id) {
    for (final o in outlets) {
      if (o['id'] == id) return o;
    }
    return null;
  }

  static String outletName(String? id) => '${outlet(id)?['name'] ?? ''}';

  static Rec? cat(String? id) {
    for (final c in cats) {
      if (c['id'] == id) return c;
    }
    return null;
  }

  static List<Rec> get realOutlets => outlets.where((o) => o['kind'] == 'outlet').toList();

  static Future<void> loadRef() async {
    final res = await Future.wait(<Future<dynamic>>[
      supabase.from('outlets').select().eq('active', true).order('sort'),
      supabase.from('categories').select().order('sort'),
      supabase.from('quick_items').select().order('sort'),
      supabase.from('parties').select().order('name'),
      supabase.from('settings').select().eq('id', 1).maybeSingle(),
    ]);
    outlets = rows(res[0]);
    cats = rows(res[1]);
    items = rows(res[2]);
    parties = rows(res[3]);
    if (res[4] != null) settings = Map<String, dynamic>.from(res[4] as Map);
  }

  static void clear() {
    user = null;
    profile = null;
    outlets = [];
    cats = [];
    items = [];
    parties = [];
    people = [];
  }
}

// ---------------------------------------------------------------- items & categories
List<Rec> itemsFor(String? outletId) =>
    App.items.where((i) => i['active'] == true && (i['outlet_id'] == null || i['outlet_id'] == outletId)).toList();

List<String> _kw(dynamic v) => v is List ? v.map((e) => '$e').toList() : <String>[];

Rec? matchItem(String name, String? outletId) {
  final s = name.toLowerCase().trim();
  if (s.isEmpty) return null;
  Rec? best;
  double score = 0;
  for (final it in itemsFor(outletId)) {
    double sc = 0;
    final lab = '${it['label']}'.toLowerCase();
    final hi = '${it['label_hi'] ?? ''}'.toLowerCase();
    if (s == lab || (hi.isNotEmpty && s == hi)) {
      sc = 10;
    } else if (s.contains(lab) || (hi.isNotEmpty && s.contains(hi))) {
      sc = 6 + lab.length / 20;
    }
    for (final k in _kw(it['keywords'])) {
      if (k.length >= 3 && s.contains(k.toLowerCase())) sc = max(sc, 4 + k.length / 20);
    }
    if (sc > score) {
      score = sc;
      best = it;
    }
  }
  return score >= 4 ? best : null;
}

class CatSuggest {
  final List<Rec> sug, all;
  CatSuggest(this.sug, this.all);
}

CatSuggest suggestCats(String name) {
  final s = name.toLowerCase();
  final cats = App.cats.where((c) => c['active'] == true && c['kind'] == 'expense').toList();
  final scored = <Rec, int>{};
  for (final c in cats) {
    var sc = 0;
    for (final k in _kw(c['keywords'])) {
      if (k.length >= 3 && s.contains(k.toLowerCase())) sc = max(sc, k.length);
    }
    if (s.isNotEmpty && '${c['name']}'.toLowerCase().split(RegExp(r'\W+')).any((w) => w.length >= 4 && s.contains(w))) {
      sc = max(sc, 3);
    }
    if (sc > 0) scored[c] = sc;
  }
  final sug = scored.keys.toList()..sort((a, b) => scored[b]!.compareTo(scored[a]!));
  final rest = cats.where((c) => !sug.contains(c)).toList();
  return CatSuggest(sug, [...sug, ...rest]);
}

const _hiDigits = '०१२३४५६७८९';

/// "120 bun" → amount 120, name "bun"
({double amount, String name}) parseText(String t) {
  var s = t.split('').map((ch) {
    final i = _hiDigits.indexOf(ch);
    return i >= 0 ? '$i' : ch;
  }).join();
  final m = RegExp(r'(\d[\d,]*(?:\.\d+)?)').firstMatch(s);
  final amount = m == null ? 0.0 : n(m.group(1));
  var name = m == null ? s : s.replaceFirst(m.group(0)!, ' ');
  name = name.replaceAll(RegExp(r'₹|rs\.?|rupees?|rupaye|रुपये|रुपए|रुपया', caseSensitive: false), ' ');
  name = name.replaceAll(RegExp(r'\s+'), ' ').trim();
  return (amount: amount, name: name);
}

// ---------------------------------------------------------------- labels
String tagOf(Rec e) {
  final kind = e['kind'], mode = e['mode'], sub = e['sub'];
  if (kind == 'expense') {
    final t = {'cash': "Today's cash · आज का कैश", 'reserve': 'Reserve cash · पीछे का कैश', 'wallet': 'Wallet · वॉलेट', 'online': 'Bank'}[mode] ?? '';
    return e['source'] == 'cashbook' ? '$t · CashBook' : t;
  }
  if (kind == 'sale' && sub == 'other') return mode == 'cash' ? 'Other income · cash' : 'Other income · online';
  if (kind == 'sale') return {'cash': 'Cash in hand', 'online': 'Online', 'aggregator': 'Bank next day'}[sub] ?? '';
  return {'cancel': 'Not paid · कैंसिल', 'complimentary': 'Complimentary', 'credit': 'Udhaar · will pay later', 'credit_paid': 'Udhaar received · उधार मिला'}[sub] ?? '';
}

const statusText = {
  'open': 'Open · चालू',
  'submitted': 'Closed – waiting match',
  'mismatch': 'Mismatch',
  'matched': 'Matched ✓',
  'locked': 'Locked',
};

// ---------------------------------------------------------------- offline outbox for entries
class Outbox {
  static const _key = 'dayclose-outbox';
  static List<Rec> _cache = [];

  static Future<List<Rec>> get() async {
    try {
      final p = await SharedPreferences.getInstance();
      _cache = rows(jsonDecode(p.getString(_key) ?? '[]'));
    } catch (_) {}
    return _cache;
  }

  static List<Rec> get cached => _cache;

  static Future<void> _set(List<Rec> a) async {
    _cache = a;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_key, jsonEncode(a));
    } catch (_) {}
  }

  /// Saves an entry. Without internet it is kept on the phone and sent later.
  /// Returns true when it was kept on the phone.
  static Future<bool> saveEntry(Rec row) async {
    row['client_id'] ??= newId();
    try {
      await supabase.from('entries').insert(row);
      return false;
    } on PostgrestException catch (e) {
      if (e.code == '23505') return false;
      rethrow;
    } catch (e) {
      if (!isNetError(e)) rethrow;
      final box = await get();
      await _set([...box, {...row, 'created_at': DateTime.now().toUtc().toIso8601String()}]);
      return true;
    }
  }

  /// Sends entries kept on the phone. Returns how many were sent.
  static Future<int> flush() async {
    final box = await get();
    if (box.isEmpty) return 0;
    final left = <Rec>[];
    for (final row in box) {
      final r = Map<String, dynamic>.from(row)..remove('created_at');
      try {
        await supabase.from('entries').insert(r);
      } on PostgrestException catch (e) {
        if (e.code != '23505') debugPrint('Dropped entry: ${e.message}');
      } catch (e) {
        if (isNetError(e)) left.add(row);
      }
    }
    await _set(left);
    return box.length - left.length;
  }
}

// ---------------------------------------------------------------- bill photos
class BillPage {
  final Uint8List bytes;
  BillPage(this.bytes);
}

const billProblem = {
  'blurry': 'Photo is blurry — hold the phone steady · फोटो धुंधली है',
  'dark': 'Too dark or shiny — use more light · रोशनी कम है',
  'cut_off': 'Part of the bill is cut off — fit the whole bill · पूरा बिल फोटो में लें',
  'too_far': 'Bill is too small — move closer · पास से फोटो लें',
  'not_a_bill': 'This does not look like a bill · यह बिल नहीं लगता',
  'other': 'Could not read the bill · बिल पढ़ा नहीं गया',
};

String problemText(Rec data) {
  final p = billProblem['${data['problem']}'] ?? billProblem['other']!;
  final d = '${data['problem_detail'] ?? ''}'.trim();
  return d.isEmpty ? p : '$p ($d)';
}

/// Sends the pages to the bill reader (Gemini, through the "read-bill" function).
Future<Rec> readBill(List<BillPage> pages, {int tryNo = 0}) async {
  try {
    return await _readBillOnce(pages);
  } catch (e) {
    // Google "high demand" / busy: wait and try once more by itself
    if (tryNo < 1 && RegExp('busy|high demand|overload|unavailable|try again', caseSensitive: false).hasMatch('$e')) {
      await Future.delayed(const Duration(seconds: 6));
      return readBill(pages, tryNo: tryNo + 1);
    }
    rethrow;
  }
}

Future<Rec> _readBillOnce(List<BillPage> pages) async {
  try {
    final res = await supabase.functions.invoke('read-bill', body: {
      'images': [for (final p in pages) {'image': base64Encode(p.bytes), 'mime': 'image/jpeg'}],
    });
    final data = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : <String, dynamic>{};
    if (data['error'] != null) throw Exception('${data['error']}');
    return data;
  } on FunctionException catch (e) {
    var msg = '${e.details is Map ? (e.details as Map)['error'] ?? e.reasonPhrase : e.details ?? e.reasonPhrase}';
    if (e.status == 404) msg = 'Bill reader is not set up yet (read-bill function + Gemini key).';
    throw Exception(msg);
  }
}

String? validDate(dynamic d) => isValidDate('${d ?? ''}') ? '$d' : null;

/// Saves the bill photos + what was read. Returns the bill id.
Future<String> attachBill({
  required String? entryId,
  required String outletId,
  required String date,
  required Rec bill,
  required List<BillPage> pages,
  String? partyId,
}) async {
  final base = '$outletId/$date/${newId()}';
  final paths = <String>[];
  for (var k = 0; k < pages.length; k++) {
    final p = pages.length > 1 ? '$base-p${k + 1}.jpg' : '$base.jpg';
    // the stored copy is smaller (about half the space); the bill was already read from the sharp one
    await supabase.storage.from('bills').uploadBinary(p, await compute(storeCopy, pages[k].bytes),
        fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
    paths.add(p);
  }
  final saved = await supabase
      .from('bills')
      .insert({
        'entry_id': entryId,
        'outlet_id': outletId,
        'date': date,
        'party_name': bill['party_name'],
        'party_id': partyId,
        'bill_no': bill['bill_no'],
        'bill_date': validDate(bill['bill_date']),
        'subtotal': nOrNull(bill['subtotal']),
        'tax': nOrNull(bill['tax']),
        'discount': nOrNull(bill['discount']),
        'total': nOrNull(bill['total']),
        'items_total': nOrNull(bill['items_total']),
        'adds_up': bill['adds_up'],
        'confidence': bill['confidence'],
        'image_path': paths.first,
        'image_paths': paths,
        'raw': bill,
      })
      .select('id')
      .single();
  final billId = '${saved['id']}';
  final items = rows(bill['items']);
  if (items.isNotEmpty) {
    await supabase.from('bill_items').insert([
      for (var k = 0; k < items.length; k++)
        {
          'bill_id': billId,
          'outlet_id': outletId,
          'date': date,
          'party_name': bill['party_name'],
          'name': '${items[k]['name']}'.length > 200 ? '${items[k]['name']}'.substring(0, 200) : '${items[k]['name']}',
          'qty': nOrNull(items[k]['qty']),
          'unit': items[k]['unit'],
          'rate': nOrNull(items[k]['rate']),
          'amount': nOrNull(items[k]['amount']),
          'sort': k,
        }
    ]);
  }
  return billId;
}

Future<String> uploadProof(String outletId, String date, Uint8List bytes) async {
  final path = '$outletId/$date/proof-${newId()}.jpg';
  // payment screenshots are kept only 7 days, so a light copy is enough
  await supabase.storage.from('bills').uploadBinary(path, await compute(proofCopy, bytes),
      fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: false));
  return path;
}

Future<Set<String>> billEntrySet(String outletId, String date) async {
  try {
    final r = await supabase.from('bills').select('entry_id').eq('outlet_id', outletId).eq('date', date);
    return {for (final b in rows(r)) if (b['entry_id'] != null) '${b['entry_id']}'};
  } catch (_) {
    return {};
  }
}

// ---------------------------------------------------------------- Restokk link
Future<dynamic> restokkCall(String fn, Map<String, dynamic> body) async {
  final res = await http.post(
    Uri.parse('$restokkUrl/rest/v1/rpc/$fn'),
    headers: {'apikey': restokkKey, 'Authorization': 'Bearer $restokkKey', 'Content-Type': 'application/json'},
    body: jsonEncode(body),
  );
  dynamic j;
  try {
    j = jsonDecode(utf8.decode(res.bodyBytes));
  } catch (_) {}
  if (res.statusCode >= 300) {
    final m = j is Map ? '${j['message'] ?? 'Restokk error ${res.statusCode}'}' : 'Restokk error ${res.statusCode}';
    if (m.toLowerCase().contains('wrong dayclose key')) throw Exception('Wrong Restokk key — check Restokk link setup');
    if (m.toLowerCase().contains('could not find the function')) throw Exception('Run update 25 in Restokk first');
    throw Exception(m);
  }
  return j;
}

Future<String> restokkSavedKey() async {
  final r = await supabase.from('admin_settings').select('value').eq('key', 'restokk_key').maybeSingle();
  return '${r?['value'] ?? ''}';
}

String? priceGroupOf(String? outletId) {
  final o = App.outlet(outletId);
  return (o?['price_group'] ?? o?['code']) as String?;
}

String groupLabel(String g) {
  final os = App.outlets.where((o) => o['price_group'] == g).map((o) => o['name']).toList();
  return os.isEmpty ? g : '$g (${os.join(' + ')})';
}


/// Smaller JPEG for storage: bills 1280 px / quality 60, screenshots 1100 px / quality 60.
Uint8List _smaller(Uint8List b, int max) {
  final im = img.decodeImage(b);
  if (im == null) return b;
  var x = img.bakeOrientation(im);
  final big = x.width > x.height ? x.width : x.height;
  if (big > max) x = x.width >= x.height ? img.copyResize(x, width: max) : img.copyResize(x, height: max);
  final out = Uint8List.fromList(img.encodeJpg(x, quality: 60));
  return out.length < b.length ? out : b;
}

Uint8List storeCopy(Uint8List b) => _smaller(b, 1280);
Uint8List proofCopy(Uint8List b) => _smaller(b, 1100);
