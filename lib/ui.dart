import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';

import 'config.dart';
import 'data.dart';

// ---------------------------------------------------------------- colours (same as DayClose)
// Dark look (like DayClose on the phone)
const kBar = Color(0xFF0B110E); // top bars, splash
const kCard = Color(0xFF18211D); // cards, sheets, fields
const kBtnDark = Color(0xFF34423B); // dark buttons (Lock)
const kInk = Color(0xFFE8EEEA); // main text
const kInk2 = Color(0xFFC3CEC8);
const kMuted = Color(0xFF97A59E);
const kLine = Color(0xFF2C3833);
const kBg = Color(0xFF0F1613);
const kSoft = Color(0xFF1D2722);
const kTeal = Color(0xFF14917F);
const kTealD = Color(0xFF5FD3C0);
const kTealL = Color(0xFF12302B);
const kSale = Color(0xFF163A31);
const kWallet = Color(0xFFB8A2FF);
const kWalletL = Color(0xFF261E3F);
const kAdj = Color(0xFF2B2719);
const kAdjT = Color(0xFFE8C46A);
const kShort = Color(0xFFFFA36B);
const kShortL = Color(0xFF3B2517);
const kExcess = Color(0xFF9DB6FF);
const kExcessL = Color(0xFF1B2542);
const kNote = Color(0xFF2E2914);
const kNoteT = Color(0xFFF0D78A);
const kRedBg = Color(0xFF3A1E1C); // light red boxes
const kGreyBg = Color(0xFF1D2622);
const kRed = Color(0xFFFF8A80);

bool get isPhone => !kIsWeb && (Platform.isAndroid || Platform.isIOS);

ThemeData dayCloseTheme() {
  final cs = ColorScheme.fromSeed(seedColor: kTeal, brightness: Brightness.dark).copyWith(
    primary: kTeal,
    onPrimary: Colors.white,
    surface: kCard,
    onSurface: kInk,
    onSurfaceVariant: kMuted,
    outline: kLine,
    outlineVariant: kLine,
    surfaceTint: Colors.transparent,
  );
  final r12 = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: cs,
    dividerColor: kLine,
    scaffoldBackgroundColor: kBg,
    appBarTheme: const AppBarTheme(
      backgroundColor: kBar,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleTextStyle: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700),
    ),
    cardTheme: CardThemeData(
      color: kCard,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: const BorderSide(color: kLine)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kTeal,
        foregroundColor: Colors.white,
        shape: r12,
        minimumSize: const Size(64, 50),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: kInk,
        side: const BorderSide(color: kLine, width: 1.5),
        shape: r12,
        minimumSize: const Size(48, 46),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kCard,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kLine)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kLine)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: kTeal, width: 1.6)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: kCard,
      indicatorColor: kTealL,
      surfaceTintColor: Colors.transparent,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
          fontSize: 13,
          fontWeight: s.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w600,
          color: s.contains(WidgetState.selected) ? kTealD : kMuted)),
    ),
    navigationRailTheme: const NavigationRailThemeData(
      backgroundColor: kCard,
      indicatorColor: kTealL,
      selectedLabelTextStyle: TextStyle(color: kTealD, fontWeight: FontWeight.w700, fontSize: 12),
      unselectedLabelTextStyle: TextStyle(color: kMuted, fontSize: 12),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: kCard,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: kCard,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: kBtnDark,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

// ---------------------------------------------------------------- small helpers
final messengerKey = GlobalKey<ScaffoldMessengerState>();

void toast(String msg, {int ms = 2600}) {
  final m = messengerKey.currentState;
  if (m == null) return;
  m.hideCurrentSnackBar();
  m.showSnackBar(SnackBar(content: Text(msg), duration: Duration(milliseconds: ms)));
}

void fail(Object e) {
  debugPrint('$e');
  toast(niceError(e), ms: 4000);
}

Future<bool> confirmBox(BuildContext context, String text, {String yes = 'Yes', String no = 'Cancel'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(text, style: const TextStyle(fontSize: 16)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(no)),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(yes)),
      ],
    ),
  );
  return r == true;
}

class Banner2 extends StatelessWidget {
  final String text;
  final String kind; // note / short / ok / excess
  final VoidCallback? onTap;
  const Banner2(this.text, {super.key, this.kind = 'note', this.onTap});

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (kind) {
      'short' => (kShortL, kShort),
      'ok' => (kTealL, kTealD),
      'excess' => (kExcessL, kExcess),
      _ => (kNote, kNoteT),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Text(text, style: TextStyle(color: fg, fontWeight: onTap != null ? FontWeight.w600 : FontWeight.w500)),
          ),
        ),
      ),
    );
  }
}

class StatusBadge extends StatelessWidget {
  final String status;
  const StatusBadge(this.status, {super.key});
  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (status) {
      'submitted' => (kNote, kNoteT),
      'mismatch' => (kShortL, kShort),
      'matched' => (kTealL, kTealD),
      'locked' => (kGreyBg, kInk2),
      _ => (kSoft, kMuted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(statusText[status] ?? status, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
    );
  }
}

class Pill extends StatelessWidget {
  final String text;
  final Color bg, fg;
  const Pill(this.text, {super.key, this.bg = kSoft, this.fg = kMuted});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Text(text, style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600)),
      );
}

class KV extends StatelessWidget {
  final String k, v;
  final bool bold;
  final VoidCallback? onTap;
  const KV(this.k, this.v, {super.key, this.bold = false, this.onTap});
  @override
  Widget build(BuildContext context) {
    final st = TextStyle(fontWeight: bold ? FontWeight.w700 : FontWeight.w400, fontSize: bold ? 16 : 15);
    final row = Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        Expanded(child: Text(k, style: st.copyWith(color: bold ? kInk : kMuted))),
        Text(v, style: st),
      ]),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

class SectionCard extends StatelessWidget {
  final String? title;
  final List<Widget> children;
  final Color? color;
  const SectionCard({super.key, this.title, required this.children, this.color});
  @override
  Widget build(BuildContext context) => Card(
        color: color,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(title!.toUpperCase(),
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kMuted, letterSpacing: .5)),
              ),
            ...children,
          ]),
        ),
      );
}

/// Content width limit for big screens.
Widget narrow(Widget child, {double max = 1100}) =>
    Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: max), child: child));

// ---------------------------------------------------------------- generic form (bottom sheet)
class FF {
  final String key, label;
  final String type; // text / number / date / select / check / tel
  final dynamic value;
  final List<(String, String)> options;
  final String? hint;
  FF(this.key, this.label, {this.type = 'text', this.value, this.options = const [], this.hint});
}

/// Shows a form. [onSave] gets the values; throw to show an error and keep the form open.
Future<bool> showForm(
  BuildContext context, {
  required String title,
  required List<FF> fields,
  required Future<void> Function(Map<String, dynamic> v) onSave,
  Future<void> Function()? onDelete,
  String saveLabel = 'Save',
  String deleteLabel = 'Delete',
  String? note,
}) async {
  final r = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (c) => _FormSheet(
        title: title, fields: fields, onSave: onSave, onDelete: onDelete, saveLabel: saveLabel, deleteLabel: deleteLabel, note: note),
  );
  return r == true;
}

class _FormSheet extends StatefulWidget {
  final String title, saveLabel, deleteLabel;
  final String? note;
  final List<FF> fields;
  final Future<void> Function(Map<String, dynamic>) onSave;
  final Future<void> Function()? onDelete;
  const _FormSheet(
      {required this.title,
      required this.fields,
      required this.onSave,
      this.onDelete,
      required this.saveLabel,
      required this.deleteLabel,
      this.note});
  @override
  State<_FormSheet> createState() => _FormSheetState();
}

class _FormSheetState extends State<_FormSheet> {
  final _c = <String, TextEditingController>{};
  final _v = <String, dynamic>{};
  bool _busy = false;
  String? _err;

  @override
  void initState() {
    super.initState();
    for (final f in widget.fields) {
      if (f.type == 'check' || f.type == 'select') {
        _v[f.key] = f.type == 'check' ? f.value == true : (f.value == null ? '' : '${f.value}');
        if (f.type == 'select' && f.options.isNotEmpty && !f.options.any((o) => o.$1 == _v[f.key])) _v[f.key] = f.options.first.$1;
      } else {
        _c[f.key] = TextEditingController(text: f.value == null ? '' : (f.type == 'number' ? qtyText(f.value) : '${f.value}'));
      }
    }
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _read() {
    final out = <String, dynamic>{};
    for (final f in widget.fields) {
      if (f.type == 'check' || f.type == 'select') {
        out[f.key] = _v[f.key];
      } else if (f.type == 'number') {
        out[f.key] = nOrNull(_c[f.key]!.text);
      } else {
        out[f.key] = _c[f.key]!.text.trim();
      }
    }
    return out;
  }

  Future<void> _run(Future<void> Function() fn) async {
    setState(() {
      _busy = true;
      _err = null;
    });
    try {
      await fn();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _err = niceError(e);
        });
      }
    }
  }

  Widget _field(FF f, bool first) {
    if (f.type == 'check') {
      return CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(f.label),
        value: _v[f.key] == true,
        onChanged: (x) => setState(() => _v[f.key] = x == true),
      );
    }
    if (f.type == 'select') {
      final has = f.options.any((o) => o.$1 == _v[f.key]);
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: DropdownButtonFormField<String>(
          initialValue: has ? _v[f.key] as String : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: f.label),
          items: [for (final o in f.options) DropdownMenuItem(value: o.$1, child: Text(o.$2, overflow: TextOverflow.ellipsis))],
          onChanged: (x) => _v[f.key] = x ?? '',
        ),
      );
    }
    if (f.type == 'date') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: _c[f.key],
          readOnly: true,
          decoration: InputDecoration(labelText: f.label, suffixIcon: const Icon(Icons.calendar_month)),
          onTap: () async {
            final cur = DateTime.tryParse(_c[f.key]!.text) ?? DateTime.now();
            final d = await showDatePicker(context: context, initialDate: cur, firstDate: DateTime(2024), lastDate: DateTime(2035));
            if (d != null) _c[f.key]!.text = '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
          },
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: _c[f.key],
        autofocus: first,
        keyboardType: f.type == 'number'
            ? const TextInputType.numberWithOptions(decimal: true, signed: true)
            : f.type == 'tel'
                ? TextInputType.phone
                : TextInputType.text,
        decoration: InputDecoration(labelText: f.label, hintText: f.hint),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
          const SizedBox(height: 14),
          for (var i = 0; i < widget.fields.length; i++) _field(widget.fields[i], i == 0 && widget.fields[i].value == null),
          if (widget.note != null) Banner2(widget.note!),
          if (_err != null) Banner2(_err!, kind: 'short'),
          const SizedBox(height: 6),
          FilledButton(
            onPressed: _busy ? null : () => _run(() => widget.onSave(_read())),
            child: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : Text(widget.saveLabel),
          ),
          if (widget.onDelete != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: kShort),
              onPressed: _busy ? null : () => _run(widget.onDelete!),
              child: Text(widget.deleteLabel),
            ),
          ],
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- photos
final _picker = ImagePicker();

Uint8List _shrink(Uint8List b) {
  final im = img.decodeImage(b);
  if (im == null) return b;
  var x = img.bakeOrientation(im);
  final big = x.width > x.height ? x.width : x.height;
  if (big > 1600) {
    x = x.width >= x.height ? img.copyResize(x, width: 1600) : img.copyResize(x, height: 1600);
  }
  return Uint8List.fromList(img.encodeJpg(x, quality: 78));
}

Future<Uint8List> _prep(XFile f) async {
  final b = await f.readAsBytes();
  if (isPhone && b.length < 2500000) return b; // the phone already made it small
  return compute(_shrink, b);
}

/// Camera (phone only) or gallery/files (several at once).
Future<List<BillPage>> pickPages({required bool camera}) async {
  final out = <BillPage>[];
  if (camera && isPhone) {
    final x = await _picker.pickImage(source: ImageSource.camera, maxWidth: 1600, maxHeight: 1600, imageQuality: 78);
    if (x != null) out.add(BillPage(await _prep(x)));
  } else {
    // photos or PDF bills (WhatsApp / email invoices)
    final res = await FilePicker.pickFiles(
        type: FileType.custom, allowMultiple: true, withData: true, allowedExtensions: ['jpg', 'jpeg', 'png', 'webp', 'pdf']);
    for (final f in res?.files ?? <PlatformFile>[]) {
      final bytes = f.bytes ?? (f.path != null ? await File(f.path!).readAsBytes() : null);
      if (bytes == null) continue;
      if ((f.extension ?? '').toLowerCase() == 'pdf' || f.name.toLowerCase().endsWith('.pdf')) {
        out.addAll(await pdfPages(bytes));
      } else {
        out.add(BillPage(await compute(_shrink, bytes)));
      }
    }
  }
  return out;
}

/// Each PDF page becomes a picture (max 10 pages), read like a photo.
Future<List<BillPage>> pdfPages(Uint8List pdf) async {
  final out = <BillPage>[];
  try {
    var i = 0;
    await for (final page in Printing.raster(pdf, dpi: 170)) {
      if (i++ >= 10) break;
      final png = await page.toPng();
      out.add(BillPage(await compute(_shrink, png)));
    }
  } catch (e) {
    throw Exception('Could not open the PDF (if it has a password, save it without one)');
  }
  if (out.isEmpty) throw Exception('The PDF has no pages');
  return out;
}

Future<Uint8List?> pickOnePhoto() async {
  final x = await _picker.pickImage(source: ImageSource.gallery, maxWidth: 1400, maxHeight: 1400, imageQuality: 80);
  if (x == null) return null;
  return _prep(x);
}

// ---------------------------------------------------------------- bill card
class BillCard extends StatelessWidget {
  final Rec bill;
  final double? entered;
  final void Function(double v)? onPickTotal;
  const BillCard(this.bill, {super.key, this.entered, this.onPickTotal});

  @override
  Widget build(BuildContext context) {
    final b = bill;
    final total = n(b['total'] ?? b['items_total']);
    final fromItems = (n(b['items_total']) + (b['subtotal'] == null ? n(b['tax']) - n(b['discount']) : 0)).roundToDouble();
    final items = rows(b['items']);
    final sub = [if ((b['bill_no'] ?? '') != '') 'Bill ${b['bill_no']}', if ((b['bill_date'] ?? '') != '') '${b['bill_date']}'].join(' · ');
    final amtWarn = entered != null && entered! > 0 && total > 0 && (entered! - total).abs() > 1;
    const th = TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: kMuted);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kSoft, borderRadius: BorderRadius.circular(12), border: Border.all(color: kLine)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${b['party_name'] ?? 'Bill'}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              if (sub.isNotEmpty) Text(sub, style: const TextStyle(color: kMuted, fontSize: 12)),
            ]),
          ),
          Text(inr(total), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
        ]),
        if (items.isNotEmpty) ...[
          const SizedBox(height: 8),
          Table(
            columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(1.3), 2: FlexColumnWidth(1.4), 3: FlexColumnWidth(1.5)},
            children: [
              const TableRow(children: [Text('Item', style: th), Text('Qty', style: th), Text('Rate', style: th), Text('Amt', style: th, textAlign: TextAlign.right)]),
              for (final i in items)
                TableRow(children: [
                  Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Text('${i['name']}', style: const TextStyle(fontSize: 13))),
                  Text('${qtyText(i['qty'])}${i['unit'] != null ? ' ${i['unit']}' : ''}', style: const TextStyle(fontSize: 13)),
                  Text(i['rate'] != null ? inr(i['rate']) : '', style: const TextStyle(fontSize: 13)),
                  Text(i['amount'] != null ? inr(i['amount']) : '', style: const TextStyle(fontSize: 13), textAlign: TextAlign.right),
                ]),
            ],
          ),
        ],
        if (n(b['tax']) != 0) KV('Tax / GST', inr(b['tax'])),
        if (n(b['discount']) != 0) KV('Discount', '−${inr(b['discount'])}'),
        if (b['adds_up'] == false) ...[
          Banner2('Items add up to ${inr(b['items_total'])} but the bill says ${inr(b['subtotal'] ?? b['total'])} — which is right? · कौन सा सही है?',
              kind: 'short'),
          if (onPickTotal != null)
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => onPickTotal!(fromItems), child: Text('Use ${inr(fromItems)} (items)'))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: () => onPickTotal!(total), child: Text('Use ${inr(total)} (bill total)'))),
            ]),
        ] else if (b['adds_up'] == true)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('✓ Items match the bill total', style: TextStyle(color: kTealD, fontWeight: FontWeight.w600)),
          ),
        if (b['confidence'] == 'low') const Banner2('Some numbers were hard to read — please check them.'),
        if (amtWarn) Banner2('Bill total ${inr(total)} · amount entered ${inr(entered)}'),
        if ('${b['notes'] ?? ''}'.isNotEmpty) Text('${b['notes']}', style: const TextStyle(color: kMuted, fontSize: 12)),
      ]),
    );
  }
}

/// Thumbnails of the pages taken so far + "next page / done" buttons.
class PagesBox extends StatelessWidget {
  final List<BillPage> pages;
  final String? error;
  final VoidCallback onCamera, onGallery, onDone, onClear;
  const PagesBox(
      {super.key, required this.pages, this.error, required this.onCamera, required this.onGallery, required this.onDone, required this.onClear});
  @override
  Widget build(BuildContext context) {
    final k = pages.length;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kSoft, borderRadius: BorderRadius.circular(12), border: Border.all(color: kLine)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Bill pages · बिल के पेज: $k', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        SizedBox(
          height: 86,
          child: ListView(scrollDirection: Axis.horizontal, children: [
            for (var i = 0; i < k; i++)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Stack(children: [
                  ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(pages[i].bytes, height: 86, width: 66, fit: BoxFit.cover)),
                  Positioned(
                      left: 4,
                      top: 4,
                      child: CircleAvatar(radius: 10, backgroundColor: kBtnDark, child: Text('${i + 1}', style: const TextStyle(fontSize: 11, color: Colors.white)))),
                ]),
              ),
          ]),
        ),
        if (error != null)
          Banner2(error!, kind: 'short')
        else
          const Banner2('Is there another page? · क्या बिल का अगला पेज है?\nThe total is usually on the last page.'),
        Row(children: [
          if (isPhone) Expanded(child: OutlinedButton(onPressed: onCamera, child: const Text('＋ Next page · अगला पेज'))),
          if (isPhone) const SizedBox(width: 8),
          Expanded(child: OutlinedButton(onPressed: onGallery, child: Text(isPhone ? 'Gallery / PDF' : '＋ Add page (photo / PDF)'))),
        ]),
        const SizedBox(height: 8),
        FilledButton(onPressed: onDone, child: Text('✓ Done · हो गया — read $k page${k > 1 ? 's' : ''}')),
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: onClear, child: const Text('Start again'))),
      ]),
    );
  }
}

class Reading extends StatelessWidget {
  final String text;
  const Reading({super.key, this.text = 'Reading bill… · बिल पढ़ रहे हैं'});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: kTealL, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600, color: kTealD))),
        ]),
      );
}

// ---------------------------------------------------------------- CSV files (open in Excel)
Future<void> saveCsv(String name, List<List<dynamic>> table) async {
  String cell(dynamic c) {
    final s = c == null ? '' : '$c';
    return RegExp(r'[",\n]').hasMatch(s) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  final csv = '﻿${table.map((r) => r.map(cell).join(',')).join('\r\n')}';
  Directory? dir;
  try {
    if (!isPhone) dir = await getDownloadsDirectory();
  } catch (_) {}
  dir ??= await getApplicationDocumentsDirectory();
  final f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsString(csv);
  toast('Saved: ${f.path}', ms: 4000);
  await OpenFilex.open(f.path);
}

/// Saves a text file (Downloads on a computer, app documents on a phone) and opens it.
Future<String> saveTextFile(String name, String text) async {
  Directory? dir;
  try {
    if (!isPhone) dir = await getDownloadsDirectory();
  } catch (_) {}
  dir ??= await getApplicationDocumentsDirectory();
  final f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsString(text);
  await OpenFilex.open(f.path);
  return f.path;
}
