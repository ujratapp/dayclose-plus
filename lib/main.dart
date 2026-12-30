import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin.dart';
import 'app_lock.dart';
import 'alerts.dart';
import 'chat.dart';
import 'config.dart';
import 'data.dart';
import 'ui.dart';
import 'updater.dart';

final appNavigatorKey = GlobalKey<NavigatorState>();
String appVersion = '';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Supabase.initialize(url: supabaseUrl, anonKey: supabaseKey);
  try {
    final info = await PackageInfo.fromPlatform();
    appVersion = 'v${info.buildNumber}';
  } catch (_) {}
  await AppLock.load(); // optional fingerprint lock
  runApp(const DayClosePlus());
  cleanupOldUpdateFiles();
  Future.delayed(const Duration(seconds: 3), () {
    final ctx = appNavigatorKey.currentState?.overlay?.context;
    if (ctx != null) checkForUpdate(() => appNavigatorKey.currentState!.overlay!.context);
  });
}

class DayClosePlus extends StatelessWidget {
  const DayClosePlus({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
      scaffoldMessengerKey: messengerKey,
      title: appName,
      debugShowCheckedModeBanner: false,
      theme: dayCloseTheme(),
      // whole app fits the screen: nothing under the Android home / back bar or the camera cut-out,
      // and very large phone font sizes are kept from pushing buttons off the screen
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        return MediaQuery(
          data: mq.copyWith(textScaler: mq.textScaler.clamp(minScaleFactor: 0.9, maxScaleFactor: 1.15)),
          child: ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: SafeArea(top: false, child: AppLockGate(appName: appName, child: child!)),
          ),
        );
      },
      home: const Splash(),
    );
  }
}

/// Opening animation: Wrapstick logo, then "DayClose+", then the app.
class Splash extends StatefulWidget {
  const Splash({super.key});
  @override
  State<Splash> createState() => _SplashState();
}

class _SplashState extends State<Splash> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 700))..forward();
  bool _done = false;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 800), () {
      if (mounted) setState(() => _done = true);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Animation<double> _part(double a, double b) => CurvedAnimation(parent: _c, curve: Interval(a, b, curve: Curves.easeOutCubic));

  @override
  Widget build(BuildContext context) {
    final app = StreamBuilder<AuthState>(
      stream: supabase.auth.onAuthStateChange,
      builder: (context, _) {
        final s = supabase.auth.currentSession;
        return s == null ? const LoginPage() : Gate(key: ValueKey(s.user.id));
      },
    );
    final logo = _part(0, .45), title = _part(.25, .75), tag = _part(.6, 1);
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 350),
      child: _done
          ? app
          : Scaffold(
              key: const ValueKey('splash'),
              backgroundColor: kBar,
              body: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  FadeTransition(
                    opacity: logo,
                    child: SlideTransition(
                      position: Tween(begin: const Offset(0, .15), end: Offset.zero).animate(logo),
                      child: Image.asset('assets/wrapstick_logo_light.png', width: 300),
                    ),
                  ),
                  const SizedBox(height: 22),
                  FadeTransition(
                    opacity: title,
                    child: const Text(appName,
                        style: TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w800, letterSpacing: 1)),
                  ),
                  const SizedBox(height: 10),
                  SizeTransition(
                    sizeFactor: tag,
                    axis: Axis.horizontal,
                    child: Container(width: 90, height: 3, color: kTeal),
                  ),
                  const SizedBox(height: 10),
                  FadeTransition(
                    opacity: tag,
                    child: const Text('दिन का हिसाब · Daily cash close', style: TextStyle(color: Color(0xFF9FB3A9), fontSize: 14)),
                  ),
                ]),
              ),
            ),
    );
  }
}

/// After login: finds the person's role and opens the right screen.
class Gate extends StatefulWidget {
  const Gate({super.key});
  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> with WidgetsBindingObserver {
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Live.stop();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && App.profile != null) {
      Outbox.flush().then((k) {
        if (k > 0) toast('Pending entries sent ✓');
        App.changes.value++;
      });
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      App.user = supabase.auth.currentUser;
      final p = await supabase.from('profiles').select().eq('user_id', App.user!.id).maybeSingle();
      App.profile = p == null ? null : Map<String, dynamic>.from(p);
      if (App.profile != null && App.role != 'pending' && !(App.role == 'staff' && App.myOutlet == null)) {
        await App.loadRef();
        Live.start();
        Live.initNotifications();
        Outbox.flush();
      }
    } catch (e) {
      _error = niceError(e);
    }
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (_error != null) {
      return Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Banner2(_error!, kind: 'short'),
              FilledButton(onPressed: _load, child: const Text('Try again · फिर कोशिश करें')),
              TextButton(onPressed: () => signOut(context, ask: false), child: const Text('Logout')),
            ]),
          ),
        ),
      );
    }
    final p = App.profile;
    if (p == null || App.role == 'pending' || (App.role == 'staff' && App.myOutlet == null)) {
      return PendingPage(onRecheck: _load);
    }
    if (App.role == 'staff') return ChatPage(outletId: App.myOutlet!, date: todayIST(), staffHome: true);
    return const AdminShell();
  }
}

Future<void> signOut(BuildContext context, {bool ask = true}) async {
  if (ask && !await confirmBox(context, 'Logout from this device? · इस फ़ोन से लॉगआउट करें?', yes: 'Logout')) return;
  Live.stop();
  App.clear();
  await supabase.auth.signOut();
  appNavigatorKey.currentState?.popUntil((r) => r.isFirst);
}

// ---------------------------------------------------------------- login
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _name = TextEditingController(), _id = TextEditingController(), _pin = TextEditingController();
  bool _signup = false, _busy = false;

  Future<void> _go() async {
    final id = _id.text.trim(), pin = _pin.text;
    if (id.isEmpty || pin.isEmpty) return toast('Enter login ID and PIN');
    setState(() => _busy = true);
    try {
      if (_signup) {
        if (_name.text.trim().isEmpty || pin.length < 6) {
          toast('Fill name, ID and a 6-digit PIN');
        } else {
          final r = await supabase.auth.signUp(email: toEmail(id), password: pin, data: {'name': _name.text.trim()});
          if (r.session == null) toast('Account made. In Supabase, turn OFF "Confirm email", then login.', ms: 6000);
        }
      } else {
        await supabase.auth.signInWithPassword(email: toEmail(id), password: pin);
      }
    } on AuthException catch (e) {
      toast(e.message.toLowerCase().contains('invalid') ? 'Wrong ID or PIN · गलत ID या PIN' : e.message);
    } catch (e) {
      fail(e);
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 6),
        child: Text(t, style: const TextStyle(color: Color(0xFFB9C7C0), fontSize: 13, fontWeight: FontWeight.w600)),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBar,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text(appName, textAlign: TextAlign.center, style: TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text(_signup ? 'Create account · नया खाता' : 'Login · लॉगिन करें',
                  textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF9FB3A9))),
              const SizedBox(height: 24),
              if (_signup) ...[
                _label('Your name · आपका नाम'),
                TextField(controller: _name, decoration: const InputDecoration(hintText: 'e.g. Ramesh')),
                const SizedBox(height: 14),
              ],
              _label('Login ID'),
              TextField(controller: _id, decoration: const InputDecoration(hintText: 'e.g. camp1')),
              const SizedBox(height: 14),
              _label('PIN (6 digits)'),
              TextField(
                controller: _pin,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(hintText: '••••••'),
                onSubmitted: (_) => _go(),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: _busy ? null : _go,
                child: _busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Text(_signup ? 'Create account' : 'Login · लॉगिन'),
              ),
              TextButton(
                onPressed: () => setState(() => _signup = !_signup),
                child: Text(_signup ? 'I already have a login' : 'First time? Create account', style: const TextStyle(color: Colors.white70)),
              ),
              Text(appVersion, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white38, fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}

class PendingPage extends StatelessWidget {
  final VoidCallback onRecheck;
  const PendingPage({super.key, required this.onRecheck});
  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Banner2('Your login is created. Ask the manager to approve it and choose your outlet.\nमैनेजर से अपना लॉगिन चालू करवाएँ।'),
                FilledButton(onPressed: onRecheck, child: const Text('Check again · फिर देखें')),
                TextButton(onPressed: () => signOut(context, ask: false), child: const Text('Logout')),
              ]),
            ),
          ),
        ),
      );
}
