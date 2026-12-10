// Reads a WhatsApp stock list ("Spicy chicken 90kg", "12pkt tomato ketchup", "Palm oil adha pipa")
// and matches each line to the price list. Used for stock counts and stock sent between outlets.
// Same rules as stockparse.js in the DayClose website.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'config.dart';
import 'data.dart';
import 'ui.dart';

const _unitWords = {
  'kg': 'kg', 'kgs': 'kg', 'kilo': 'kg', 'kilos': 'kg', 'kgm': 'kg',
  'g': 'g', 'gm': 'g', 'gms': 'g', 'gram': 'g', 'grams': 'g', 'grm': 'g', 'grms': 'g', 'gr': 'g',
  'l': 'ltr', 'lt': 'ltr', 'ltr': 'ltr', 'ltrs': 'ltr', 'litre': 'ltr', 'liter': 'ltr', 'litres': 'ltr', 'liters': 'ltr',
  'ml': 'ml',
  'pkt': 'pkt', 'pkts': 'pkt', 'packet': 'pkt', 'packets': 'pkt', 'pack': 'pkt', 'packs': 'pkt', 'pk': 'pkt',
  'pc': 'pc', 'pcs': 'pc', 'pic': 'pc', 'pics': 'pc', 'piece': 'pc', 'pieces': 'pc', 'nos': 'pc', 'no': 'pc', 'nag': 'pc',
  'box': 'box', 'boxes': 'box', 'bx': 'box',
  'bag': 'bag', 'bags': 'bag', 'bori': 'bag',
  'pipa': 'tin', 'tin': 'tin', 'tins': 'tin', 'dabba': 'tin', 'can': 'tin',
  'bottle': 'bottle', 'bottles': 'bottle', 'btl': 'bottle',
  'dozen': 'dozen', 'dz': 'dozen',
};
const _halfWords = {'adha': 0.5, 'aadha': 0.5, 'half': 0.5, 'aadhi': 0.5, 'adhi': 0.5, 'pauna': 0.75, 'sawa': 1.25, 'dedh': 1.5, 'dhai': 2.5};
const _fullWords = {'full', 'pura', 'poora', 'bhara'};
const _aliasWords = {
  'cerrebge': 'carry bag', 'cereebge': 'carry bag', 'carrybag': 'carry bag', 'cary': 'carry', 'bage': 'bag',
  'mall': 'small', 'smole': 'small', 'smol': 'small', 'choti': 'small', 'chota': 'small', 'bada': 'large', 'badi': 'large',
  'frys': 'fries', 'frech': 'french', 'franch': 'french', 'frise': 'fries', 'masal': 'masala',
  'pati': 'patty', 'patti': 'patty', 'pety': 'patty', 'petty': 'patty', 'paty': 'patty',
  'veggie': 'veg', 'veggies': 'veg', 'nuget': 'nuggets', 'nugets': 'nuggets', 'nugget': 'nuggets', 'pop': 'pops',
  'mayo': 'mayonaise', 'mayonnaise': 'mayonaise', 'toping': 'topping', 'topings': 'topping',
  'chiily': 'chilli', 'chilly': 'chilli', 'chili': 'chilli', 'fleks': 'flex', 'flakes': 'flex', 'flake': 'flex',
  'jalpino': 'jalepeno', 'jalapeno': 'jalepeno', 'jalapino': 'jalepeno',
  'oill': 'oil', 'sun': 'sunflower',
  'filer': 'filler', 'fillers': 'filler', 'fillar': 'filler',
  'buket': 'bucket', 'glubs': 'gloves', 'glove': 'gloves',
  'leman': 'lemon', 'lebnese': 'lebanese',
  'paking': 'packing', 'pauch': 'sachete', 'pouch': 'sachete', 'sachet': 'sachete',
  'tomato': 'ketchup', 'strawbery': 'strawberry',
  'garbage': 'garbag', 'papar': 'paper', 'palat': 'plate', 'plat': 'plate',
  'shak': 'shake', 'pepper': 'paper',
  'pyaj': 'onion', 'pyaz': 'onion',
};

String _clean(String s) => s
    .toLowerCase()
    .replaceAllMapped(RegExp(r'(\d)\.(\d)'), (m) => '${m[1]}․${m[2]}')
    .replaceAll(RegExp(r'[^a-z0-9․ऀ-ॿ ]+'), ' ')
    .replaceAll('․', '.')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

class ParsedLine {
  String raw, name, unit;
  double? qty;
  ParsedLine(this.raw, this.name, this.qty, this.unit);
}

bool _isNum(String? w) => w != null && RegExp(r'^\d+(\.\d+)?$').hasMatch(w);

ParsedLine parseStockLine(String raw) {
  var s = ' ${raw.toLowerCase().replaceAllMapped(RegExp(r'(\d),(\d)'), (m) => '${m[1]}${m[2]}')} ';
  s = s.replaceAllMapped(RegExp(r'(\d+(?:\.\d+)?)\s*(kg|kgs|kilo)\s*(\d+)\s*(g|gm|gms|grm|grms|gram|grams)\b'),
      (m) => ' ${double.parse(m[1]!) + double.parse(m[3]!) / 1000}kg ');
  s = s.replaceAllMapped(RegExp(r'(\d+(?:\.\d+)?)\s*(l|lt|ltr|litre|liter)\s*(\d+)\s*ml\b'),
      (m) => ' ${double.parse(m[1]!) + double.parse(m[3]!) / 1000}ltr ');
  s = s.replaceAllMapped(RegExp(r'([a-z])(\d)'), (m) => '${m[1]} ${m[2]}').replaceAllMapped(RegExp(r'(\d)([a-z])'), (m) => '${m[1]} ${m[2]}');
  final words = _clean(s).split(' ').where((w) => w.isNotEmpty).toList();
  double? qty, mult;
  var unit = '';
  final nameWords = <String>[];
  final nums = <(double, int)>[];
  String? at(int i) => i >= 0 && i < words.length ? words[i] : null;
  final unitAt = List.generate(words.length, (i) => i)
      .firstWhere((i) => _unitWords.containsKey(words[i]) && (_isNum(at(i - 1)) || _halfWords.containsKey(at(i - 1))), orElse: () => -1);
  final hasNum = words.any(_isNum);
  for (var i = 0; i < words.length; i++) {
    final w = words[i];
    if (_isNum(w)) {
      if (at(i + 1) == 'inch' || at(i + 1) == 'in') {
        nameWords.add(w);
        i++;
        continue;
      }
      nums.add((double.parse(w), i));
      continue;
    }
    if (_unitWords.containsKey(w) && (i == unitAt || (unitAt < 0 && unit.isEmpty && hasNum))) {
      unit = _unitWords[w]!;
      continue;
    }
    if (_halfWords.containsKey(w)) {
      mult = _halfWords[w];
      continue;
    }
    if (_fullWords.contains(w) &&
        (!hasNum || ['tin', 'bag', 'box'].contains(_unitWords[at(i - 1)] ?? _unitWords[at(i + 1)]))) {
      mult ??= 1;
      continue;
    }
    nameWords.add(w);
  }
  if (nums.length > 1) {
    final q = nums.firstWhere((x) => x.$2 + 1 == unitAt, orElse: () => nums.last);
    qty = q.$1;
    for (final x in nums) {
      if (x != q) nameWords.add(x.$1 == x.$1.roundToDouble() ? '${x.$1.toInt()}' : '${x.$1}');
    }
  } else if (nums.length == 1) {
    qty = nums.first.$1;
  }
  if (mult != null) qty = qty == null ? mult : qty * mult;
  if (unit == 'g') {
    qty = qty == null ? null : qty / 1000;
    unit = 'kg';
  }
  if (unit == 'ml') {
    qty = qty == null ? null : qty / 1000;
    unit = 'ltr';
  }
  return ParsedLine(raw.trim(), nameWords.join(' ').trim(), qty, unit);
}

List<ParsedLine> parseStockList(String text) {
  final out = <ParsedLine>[];
  ParsedLine? prev;
  for (final line in text.split(RegExp(r'\r?\n'))) {
    final t = line.replaceFirst(RegExp(r'^[\s.\-*•·\d]+[.)]\s+'), '').trim();
    if (t.isEmpty || t.startsWith('#')) continue;
    if (RegExp(r'^(this is|ye|yeh|total|for kondhwa|for camp|camp|kondhwa|stock|opening|closing)\b', caseSensitive: false).hasMatch(t) &&
        !RegExp(r'\d').hasMatch(t)) {
      continue;
    }
    final p = parseStockLine(t);
    if (p.name.isEmpty && p.qty != null && prev != null && prev.qty == null) {
      prev.qty = p.qty;
      if (prev.unit.isEmpty) prev.unit = p.unit;
      prev.raw = '${prev.raw} ${p.raw}';
      continue;
    }
    if (p.name.isEmpty) continue;
    out.add(p);
    prev = p;
  }
  return out;
}

List<String> _tokens(String s) => _clean(s.replaceAllMapped(RegExp(r'(\d)\s*("|inch\b|in\b)', caseSensitive: false), (m) => '${m[1]} '))
    .split(' ')
    .where((w) => w.isNotEmpty && w != 'inch' && w != 'of')
    .expand((w) => (_aliasWords[w] ?? w).split(' '))
    .toList();

int _lev(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty || b.isEmpty) return math.max(a.length, b.length);
  var prev = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final cur = <int>[i];
    for (var j = 1; j <= b.length; j++) {
      cur.add(math.min(math.min(prev[j] + 1, cur[j - 1] + 1), prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)));
    }
    prev = cur;
  }
  return prev[b.length];
}

double _wordSim(String a, String b) {
  if (a == b) return 1;
  if (a.length >= 4 && b.length >= 4 && (a.startsWith(b) || b.startsWith(a))) return 0.85;
  final d = _lev(a, b), l = math.max(a.length, b.length);
  return l >= 4 && d <= math.max(1, l ~/ 4) ? 1 - d / l : 0;
}

double stockSimilarity(String name, String itemName) {
  final a = _tokens(name), b = _tokens(itemName);
  if (a.isEmpty || b.isEmpty) return 0;
  double best(String w, List<String> other) => other.map((x) => _wordSim(w, x)).fold(0.0, math.max);
  final hit = a.map((w) => best(w, b)).fold(0.0, (x, y) => x + y);
  final back = b.map((w) => best(w, a)).fold(0.0, (x, y) => x + y);
  return (hit / a.length) * 0.65 + (back / b.length) * 0.35;
}

String stockAliasKey(String name) => _tokens(name).join(' ');

class CatItem {
  final String key, name, nameHi, unit;
  final double? rate;
  CatItem(this.key, this.name, this.nameHi, this.unit, this.rate);
}

class MatchedLine {
  final ParsedLine p;
  final CatItem? match;
  final List<CatItem> options;
  final bool remembered;
  String pick; // item key / 'new' / 'skip'
  final TextEditingController qty;
  MatchedLine(this.p, this.match, this.options, this.remembered, this.pick)
      : qty = TextEditingController(text: p.qty == null ? '' : qtyText(p.qty));
}

List<MatchedLine> matchStockList(List<ParsedLine> lines, List<CatItem> catalog, Map<String, dynamic> aliases) {
  return [
    for (final p in lines)
      () {
        final fixedKey = aliases[stockAliasKey(p.name)];
        final fixed = fixedKey == null ? null : catalog.where((c) => c.key == fixedKey).firstOrNull;
        final scored = [
          for (final c in catalog)
            (c, math.max(stockSimilarity(p.name, c.name), c.nameHi.isEmpty ? 0.0 : stockSimilarity(p.name, c.nameHi)))
        ].where((x) => x.$2 > 0.2).toList()
          ..sort((x, y) => y.$2.compareTo(x.$2));
        final best = fixed != null ? (fixed, 1.0) : (scored.isEmpty ? null : scored.first);
        final m = best != null && best.$2 >= 0.6 ? best.$1 : null;
        return MatchedLine(p, m, scored.take(6).map((x) => x.$1).toList(), fixed != null, m?.key ?? (p.name.isEmpty ? 'skip' : 'new'));
      }()
  ];
}

String _newKey(String name) {
  final k = 'm:${stockAliasKey(name).replaceAll(RegExp(r'\s+'), '-')}';
  return k.length > 62 ? k.substring(0, 62) : k;
}

/// Paste screen. countId set = add to that stock count; else a stock transfer from [outletId] to [toOutlet].
class StockPastePage extends StatefulWidget {
  final String outletId, date;
  final String? countId, toOutlet, note;
  const StockPastePage({super.key, required this.outletId, required this.date, this.countId, this.toOutlet, this.note});
  @override
  State<StockPastePage> createState() => _StockPastePageState();
}

class _StockPastePageState extends State<StockPastePage> {
  final _text = TextEditingController();
  List<MatchedLine>? _lines;
  List<CatItem> _cat = [];
  Map<String, dynamic> _aliases = {};
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    for (final l in _lines ?? <MatchedLine>[]) {
      l.qty.dispose();
    }
    super.dispose();
  }

  Future<void> _read() async {
    final parsed = parseStockList(_text.text);
    if (parsed.isEmpty) return toast('No items found in the text');
    setState(() => _busy = true);
    try {
      final g = priceGroupOf(widget.outletId) ?? '';
      final res = await Future.wait(<Future<dynamic>>[
        supabase.from('prices').select('item_key,name,name_hi,unit,rate').eq('price_group', g),
        supabase.from('admin_settings').select('value').eq('key', 'stock_aliases').maybeSingle(),
      ]);
      _cat = [
        for (final p in rows(res[0]))
          CatItem('${p['item_key']}', '${p['name'] ?? p['item_key']}', '${p['name_hi'] ?? ''}', '${p['unit'] ?? ''}',
              p['rate'] == null ? null : n(p['rate']))
      ];
      try {
        _aliases = Map<String, dynamic>.from(jsonDecode('${(res[1] as Map?)?['value'] ?? '{}'}') as Map);
      } catch (_) {
        _aliases = {};
      }
      _lines = matchStockList(parsed, _cat, _aliases);
    } catch (e) {
      fail(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save() async {
    final out = <(MatchedLine, CatItem?, double)>[];
    for (final l in _lines!) {
      if (l.pick == 'skip') continue;
      final q = double.tryParse(l.qty.text.trim());
      if (q == null) continue;
      out.add((l, l.pick == 'new' ? null : _cat.where((c) => c.key == l.pick).firstOrNull, q));
    }
    if (out.isEmpty) return toast('Nothing to save');
    setState(() => _busy = true);
    try {
      final al = Map<String, dynamic>.from(_aliases);
      for (final r in out) {
        if (r.$2 != null && r.$1.p.name.isNotEmpty) al[stockAliasKey(r.$1.p.name)] = r.$2!.key;
      }
      await supabase.from('admin_settings').upsert({'key': 'stock_aliases', 'value': jsonEncode(al)});
      String nm(MatchedLine l, CatItem? c) =>
          c?.name ?? l.p.name.split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1)).join(' ');
      if (widget.countId != null) {
        await supabase.from('stock_count_lines').upsert([
          for (final r in out)
            {
              'count_id': widget.countId, 'outlet_id': widget.outletId, 'item_key': r.$2?.key ?? _newKey(r.$1.p.name),
              'name': nm(r.$1, r.$2), 'unit': (r.$2?.unit ?? r.$1.p.unit).isEmpty ? null : (r.$2?.unit ?? r.$1.p.unit), 'qty': r.$3, 'sort': 100,
            }
        ], onConflict: 'count_id,item_key');
        toast('${out.length} items added to the count ✓');
      } else {
        final lines = [
          for (final r in out)
            {
              'item_key': r.$2?.key ?? _newKey(r.$1.p.name), 'name': nm(r.$1, r.$2), 'unit': r.$2?.unit ?? r.$1.p.unit,
              'qty': r.$3, 'rate': r.$2?.rate,
              'value': r.$2?.rate == null ? null : (r.$3 * r.$2!.rate! * 100).round() / 100, 'from_text': r.$1.p.raw,
            }
        ];
        await supabase.from('stock_transfers').insert({
          'date': widget.date, 'from_outlet': widget.outletId, 'to_outlet': widget.toOutlet,
          'note': (widget.note ?? '').isEmpty ? null : widget.note, 'lines': lines, 'source_text': _text.text,
          'total_value': lines.fold<double>(0, (a, x) => a + ((x['value'] as num?)?.toDouble() ?? 0)),
          'unpriced': lines.where((x) => x['value'] == null).length,
        });
        toast('Stock sent saved ✓ (${out.length} items)');
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      fail(e);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.countId != null
        ? 'Paste stock list · ${App.outletName(widget.outletId)}'
        : 'Stock sent · ${App.outletName(widget.outletId)} → ${App.outletName(widget.toOutlet)}';
    final lines = _lines;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          Text('${fmtDate(widget.date)} · ${lines == null ? 'paste the WhatsApp message' : 'check each line, then Save'}',
              style: const TextStyle(fontSize: 12, color: Color(0xFFB9C7C0))),
        ]),
      ),
      body: lines == null
          ? ListView(padding: const EdgeInsets.all(12), children: [
              TextField(
                controller: _text,
                minLines: 12,
                maxLines: 30,
                decoration: const InputDecoration(labelText: 'WhatsApp list', hintText: 'Spicy chicken 90kg\n12pkt tomato ketchup\nPalm oil adha pipa', alignLabelWithHint: true),
              ),
              const SizedBox(height: 6),
              const Text('One item per line, any order: "Mayo 20 box", "12pkt ketchup", "1kg500grm", "adha pipa" all work.',
                  style: TextStyle(color: kMuted, fontSize: 12)),
              const SizedBox(height: 10),
              FilledButton(onPressed: _busy ? null : _read, child: const Text('Read list')),
            ])
          : ListView(padding: const EdgeInsets.all(12), children: [
              Banner2(
                  '${lines.where((l) => l.match != null).length} of ${lines.length} lines matched by themselves. Check the quantity is in the item\'s unit (shown in brackets).',
                  kind: lines.every((l) => l.match != null) ? 'ok' : 'note'),
              for (final l in lines) _row(l),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: _busy ? null : () => setState(() => _lines = null), child: const Text('Edit text'))),
                const SizedBox(width: 8),
                Expanded(child: FilledButton(onPressed: _busy ? null : _save, child: const Text('Save'))),
              ]),
            ]),
    );
  }

  Widget _row(MatchedLine l) {
    final all = [..._cat]..sort((a, b) => a.name.compareTo(b.name));
    final keys = <String>{};
    final items = <DropdownMenuItem<String>>[];
    void add(String v, String label, {bool bold = false}) {
      if (!keys.add(v)) return;
      items.add(DropdownMenuItem(value: v, child: Text(label, overflow: TextOverflow.ellipsis, style: bold ? const TextStyle(fontWeight: FontWeight.w600) : null)));
    }
    for (final c in l.options) {
      add(c.key, '${c.name}${c.unit.isEmpty ? '' : ' (${c.unit})'}', bold: true);
    }
    add('new', '+ New item: ${l.p.name}');
    add('skip', '— Skip this line —');
    for (final c in all) {
      add(c.key, '${c.name}${c.unit.isEmpty ? '' : ' (${c.unit})'}');
    }
    final sel = _cat.where((c) => c.key == l.pick).firstOrNull;
    final unitWarn = sel != null && l.p.unit.isNotEmpty && sel.unit.isNotEmpty &&
        !sel.unit.toLowerCase().startsWith(l.p.unit.substring(0, math.min(2, l.p.unit.length)));
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('“${l.p.raw}”${l.remembered ? ' · remembered' : ''}', style: const TextStyle(color: kMuted, fontSize: 12)),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: l.pick,
                isExpanded: true,
                items: items,
                decoration: InputDecoration(isDense: true, enabledBorder: l.match == null ? const OutlineInputBorder(borderSide: BorderSide(color: kShort)) : null),
                onChanged: (v) => setState(() => l.pick = v ?? l.pick),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: 84,
              child: TextField(controller: l.qty, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(isDense: true, hintText: 'qty')),
            ),
            const SizedBox(width: 6),
            SizedBox(
              width: 46,
              child: Text('${l.p.unit}${unitWarn ? ' ⚠' : ''}',
                  style: TextStyle(fontSize: 12, color: unitWarn ? kShort : null, fontWeight: unitWarn ? FontWeight.w600 : null)),
            ),
          ]),
        ]),
      ),
    );
  }
}
