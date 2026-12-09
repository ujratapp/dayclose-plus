// =====================================================================
// CashBook Excel → DayClose
// CashBook → All Reports → Generate New Report →
//   "Consolidated Company Account Statement" → Excel.
// We read the first sheet into rows (header → text) and send them to the
// database function cashbook_import (17_cashbook_import.sql), which adds the
// top-ups and wallet payments and skips anything already in DayClose.
// =====================================================================
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:file_picker/file_picker.dart';

import 'config.dart';

String _xmlText(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAllMapped(RegExp(r'&#(\d+);'), (m) => String.fromCharCode(int.parse(m.group(1)!)))
    .replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 16)))
    .replaceAll('&amp;', '&');

int _colIndex(String ref) {
  var n = 0;
  for (final ch in ref.toUpperCase().codeUnits) {
    if (ch < 65 || ch > 90) break;
    n = n * 26 + (ch - 64);
  }
  return n - 1;
}

/// Reads the first sheet of an .xlsx file into rows of {header: text}.
List<Map<String, String?>> readXlsxRows(List<int> bytes) {
  final arc = ZipDecoder().decodeBytes(bytes);
  String? text(String name) {
    for (final f in arc.files) {
      if (f.isFile && f.name == name) return utf8.decode(f.content as List<int>, allowMalformed: true);
    }
    return null;
  }

  final shared = <String>[];
  final ss = text('xl/sharedStrings.xml');
  if (ss != null) {
    for (final si in RegExp(r'<si>(.*?)</si>', dotAll: true).allMatches(ss)) {
      shared.add(RegExp(r'<t[^>]*>(.*?)</t>', dotAll: true).allMatches(si.group(1)!).map((m) => _xmlText(m.group(1)!)).join());
    }
  }
  var sheet = text('xl/worksheets/sheet1.xml');
  if (sheet == null) {
    for (final f in arc.files) {
      if (f.isFile && f.name.startsWith('xl/worksheets/') && f.name.endsWith('.xml')) {
        sheet = utf8.decode(f.content as List<int>, allowMalformed: true);
        break;
      }
    }
  }
  if (sheet == null) throw Exception('Could not read this Excel file');

  final table = <List<String?>>[];
  final cellRe = RegExp(r'<c\b([^>]*?)(?:/>|>(.*?)</c>)', dotAll: true);
  for (final row in RegExp(r'<row\b[^>]*?(?<!/)>(.*?)</row>', dotAll: true).allMatches(sheet)) {
    final cells = <String?>[];
    var next = 0;
    for (final c in cellRe.allMatches(row.group(1)!)) {
      final attrs = c.group(1) ?? '';
      final inner = c.group(2) ?? '';
      final ref = RegExp(r'\br="([A-Z]+)\d+"').firstMatch(attrs)?.group(1);
      final idx = ref != null ? _colIndex(ref) : next;
      final t = RegExp(r'\bt="(\w+)"').firstMatch(attrs)?.group(1);
      String? v;
      if (t == 'inlineStr') {
        v = RegExp(r'<t[^>]*>(.*?)</t>', dotAll: true).allMatches(inner).map((m) => _xmlText(m.group(1)!)).join();
      } else {
        final raw = RegExp(r'<v>(.*?)</v>', dotAll: true).firstMatch(inner)?.group(1);
        if (raw != null) v = t == 's' ? (int.tryParse(raw) != null && int.parse(raw) < shared.length ? shared[int.parse(raw)] : null) : _xmlText(raw);
      }
      while (cells.length <= idx) {
        cells.add(null);
      }
      cells[idx] = v;
      next = idx + 1;
    }
    table.add(cells);
  }
  if (table.isEmpty) return [];
  final head = table.first.map((h) => (h ?? '').trim()).toList();
  final out = <Map<String, String?>>[];
  for (final r in table.skip(1)) {
    final m = <String, String?>{};
    for (var i = 0; i < head.length && i < r.length; i++) {
      if (head[i].isNotEmpty && r[i] != null && r[i]!.trim().isNotEmpty) m[head[i]] = r[i];
    }
    if ((m['Txn Id'] ?? '').isNotEmpty && (m['Type'] ?? '').isNotEmpty) out.add(m);
  }
  return out;
}

/// Lets the owner pick the CashBook Excel and imports it. Returns the totals,
/// or null if no file was picked.
Future<Map<String, int>?> importCashbookFile({void Function(String msg)? progress}) async {
  final res = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx']);
  if (res.isEmpty) return null;
  final f = res.first;
  List<int>? bytes;
  if (f.path != null) bytes = await File(f.path!).readAsBytes();
  bytes ??= f.bytes;
  if (bytes == null) throw Exception('Could not open the file');

  final rows = readXlsxRows(bytes);
  if (rows.isEmpty || !(rows.first.containsKey('Debit') || rows.first.containsKey('Credit'))) {
    throw Exception('This is not the CashBook "Consolidated Company Account Statement" file');
  }
  final tot = <String, int>{
    'rows': 0, 'new': 0, 'seen_before': 0, 'not_used': 0, 'added': 0,
    'matched': 0, 'other_wallet': 0, 'held': 0, 'errors': 0, 'to_check': 0,
  };
  for (var i = 0; i < rows.length; i += 200) {
    final end = i + 200 < rows.length ? i + 200 : rows.length;
    progress?.call('Importing $end of ${rows.length}…');
    final data = await supabase.rpc('cashbook_import', params: {'p_rows': rows.sublist(i, end)});
    if (data is Map) {
      for (final k in tot.keys.toList()) {
        tot[k] = tot[k]! + ((data[k] as num?)?.toInt() ?? 0);
      }
    }
  }
  return tot;
}
