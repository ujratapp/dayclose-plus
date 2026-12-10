// =====================================================================
// Face punch / face registration in DayClose+.
// Runs the SAME face engine as the DayClose website (assets/face_host.html,
// built from the website's face.js), so faces registered in either app work
// in both. The page asks this screen to call the database (sb.rpc).
// =====================================================================
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import 'config.dart';
import 'data.dart';
import 'ui.dart';

/// Opens the selfie punch. Returns true when something was saved.
Future<bool> openFacePunch(BuildContext context, {required String outletId, required List<Rec> staff}) =>
    _open(context, {'mode': 'punch', 'outletId': outletId, 'staffList': [for (final p in staff) {'id': p['id'], 'name': p['name']}]});

/// Opens face registration for one person.
Future<bool> openFaceRegister(BuildContext context, {required Rec person, required bool needRegistrar}) =>
    _open(context, {'mode': 'register', 'person': {'id': person['id'], 'name': person['name']}, 'needRegistrar': needRegistrar});

Future<bool> _open(BuildContext context, Map<String, dynamic> cfg) async {
  if (!Platform.isAndroid) {
    toast('Face punch works on the outlet phone (Android) · फ़ोन पर करें');
    return false;
  }
  final cam = await Permission.camera.request();
  if (!cam.isGranted) {
    toast('Allow the camera for DayClose+ in phone settings · कैमरा की अनुमति दें');
    if (cam.isPermanentlyDenied) await openAppSettings();
    return false;
  }
  if (!context.mounted) return false;
  final r = await Navigator.push<bool>(context, MaterialPageRoute(fullscreenDialog: true, builder: (_) => FacePage(cfg: cfg)));
  return r == true;
}

class FacePage extends StatefulWidget {
  final Map<String, dynamic> cfg;
  const FacePage({super.key, required this.cfg});
  @override
  State<FacePage> createState() => _FacePageState();
}

class _FacePageState extends State<FacePage> {
  late final WebViewController _c;
  bool _saved = false, _closing = false;

  @override
  void initState() {
    super.initState();
    _c = WebViewController(onPermissionRequest: (req) => req.grant())
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF0E1512))
      ..addJavaScriptChannel('FaceBridge', onMessageReceived: (m) => _onMessage(m.message));
    final p = _c.platform;
    if (p is AndroidWebViewController) p.setMediaPlaybackRequiresUserGesture(false);
    _load();
  }

  Future<void> _load() async {
    final html = await rootBundle.loadString('assets/face_host.html');
    // https://localhost counts as a secure page, so the camera is allowed
    await _c.loadHtmlString(html, baseUrl: 'https://localhost/');
  }

  Future<void> _onMessage(String raw) async {
    Map<String, dynamic> m;
    try {
      m = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {
      return;
    }
    switch (m['t']) {
      case 'ready':
        await _c.runJavaScript('window.__start(${jsonEncode(widget.cfg)})');
      case 'rpc':
        Map<String, dynamic> res;
        try {
          final data = await supabase.rpc('${m['name']}', params: Map<String, dynamic>.from((m['args'] ?? {}) as Map));
          res = {'data': data, 'error': null};
        } catch (e) {
          res = {'data': null, 'error': {'message': niceError(e)}};
        }
        await _c.runJavaScript('window.__reply(${jsonEncode(m['id'])}, ${jsonEncode(res)})');
      case 'done':
        _saved = true;
      case 'close':
        _close();
    }
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.pop(context, _saved);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0E1512),
        body: SafeArea(child: WebViewWidget(controller: _c)),
      ),
    );
  }
}
