import 'dart:io' show Directory, File, Platform;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:material_ui/material_ui.dart';
import 'alarm_screen.dart';
import 'alarms.dart';
import 'logic.dart';
import 'pairing.dart';
import 'start_screen.dart';
import 'store.dart';
import 'subscription.dart';
import 'strings.dart';
import 'theme.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<ScaffoldMessengerState> messengerKey =
    GlobalKey<ScaffoldMessengerState>();

void showSnack(String text) =>
    messengerKey.currentState?.showSnackBar(SnackBar(content: Text(text)));

// Skärmbildsläge för App Store-bilderna: bara i debug-byggen (simulatorn). Läget (out, incoming, start eller
// alarm) står i filen feelfine_shot.txt i appens tmp-mapp, som byggflödet skriver, eller i miljövariabeln
// FEELFINE_SHOT. Exempeldata läggs i telefonens lagring och Firebase används inte.
final String shotMode = _readShotMode();

String _readShotMode() {
  if (!kDebugMode) return '';
  final env = Platform.environment['FEELFINE_SHOT'] ?? '';
  if (env.isNotEmpty) return env;
  try {
    return File('${Directory.systemTemp.path}/feelfine_shot.txt').readAsStringSync().trim();
  } catch (_) {
    return '';
  }
}

Future<void> _seedShot() async {
  final sv = appLang.value == 'sv';
  final mum = sv ? 'Mamma' : 'Mum';
  final now = DateTime.now();
  var at = DateTime(now.year, now.month, now.day, 23);
  if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
  final late = now.subtract(const Duration(minutes: 12)).millisecondsSinceEpoch;
  await Store.setName('Emma');
  await Store.removeIncoming('p2');
  await Store.setOutgoing(null);
  if (shotMode == 'out' || shotMode == 'start') {
    await Store.setPairs([Pair('p1', mum)]);
    if (shotMode == 'out') await Store.setOutgoing(Session('p1', 's1', mum, at.millisecondsSinceEpoch, ''));
  } else {
    await Store.setName(mum);
    await Store.setPairs([Pair('p2', 'Emma')]);
    await Store.putIncoming(Session('p2', 's2', 'Emma',
        shotMode == 'alarm' ? late : at.millisecondsSinceEpoch, '+46701234567'));
  }
  if (shotMode == 'start') {
    Future.delayed(const Duration(seconds: 2), () async {
      final pairs = await Store.pairs();
      navigatorKey.currentState
          ?.push(MaterialPageRoute(builder: (_) => StartScreen(pairs: pairs)));
    });
  }
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  if (firebaseConfigured) {
    FirebaseMessaging.onBackgroundMessage(firebaseBackgroundHandler);
  }
  runApp(const OnceApp());
}

// Öppna larmskärmen (från notis, helskärmslarm eller när tiden har passerat).
String? _alarmOpenFor;
Future<void> openAlarm(String pairId) async {
  if (_alarmOpenFor == pairId) return;
  final s = (await Store.incoming())[pairId];
  final nav = navigatorKey.currentState;
  if (s == null || nav == null) return;
  _alarmOpenFor = pairId;
  await nav.push(MaterialPageRoute(builder: (_) => AlarmScreen(session: s)));
  _alarmOpenFor = null;
}

void _onNotificationTap(NotificationResponse r) => _openPayload(r.payload ?? '');

void _openPayload(String p) {
  if (p.startsWith('alarm|')) {
    openAlarm(p.substring(6));
  } else if (p.startsWith('sub|')) {
    final ctx = navigatorKey.currentContext;
    if (ctx != null) openSubscriptionScreen(ctx);
  } else if (p.startsWith('manage|')) {
    openPlaySubscriptions();
  }
}

Future<void> openOverdueAlarm() async {
  final inc = await Store.incoming();
  for (final s in inc.values) {
    if (s.overdue) {
      await openAlarm(s.pairId);
      return;
    }
  }
}

class OnceApp extends StatelessWidget {
  const OnceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: appLang,
      builder: (context, lang, _) => MaterialApp(
        title: appName,
        navigatorKey: navigatorKey,
        scaffoldMessengerKey: messengerKey,
        locale: localeFor(lang),
        supportedLocales: [for (final c in supportedLangs) localeFor(c)],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: onceTheme(Brightness.light),
        darkTheme: onceTheme(Brightness.dark),
        debugShowCheckedModeBanner: false,
        home: const StartupGate(),
      ),
    );
  }
}

class StartupGate extends StatefulWidget {
  const StartupGate({super.key});

  @override
  State<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<StartupGate> {
  late final Future<bool> _init = _start();

  Future<bool> _start() async {
    final l = await Store.lang();
    if (l != null && supportedLangs.contains(l)) appLang.value = l;
    if (shotMode.isNotEmpty) {
      await _seedShot();
      return true;
    }
    await Alarms.init(onTap: _onNotificationTap);
    if (!firebaseConfigured) return false;
    await initFirebase().timeout(const Duration(seconds: 20));
    try {
      await signIn().timeout(const Duration(seconds: 20));
    } catch (e) {
      debugPrint('Sign-in failed (offline?): $e');
    }
    listenForPush();
    // Startades appen av ett larm?
    final launch = await Alarms.plugin.getNotificationAppLaunchDetails();
    final payload = launch?.notificationResponse?.payload ?? '';
    if (launch?.didNotificationLaunchApp ?? false) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _openPayload(payload));
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _init,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(body: Center(child: CircularProgressIndicator()));
        }
        if (snap.hasError || snap.data == false) {
          return Scaffold(
            appBar: AppBar(title: appTitle(context)),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: SelectableText(snap.hasError
                    ? '${tr('startup_error')}:\n${snap.error}'
                    : tr('firebase_missing')),
              ),
            ),
          );
        }
        return const NameGate();
      },
    );
  }
}

/// Första gången: be om förnamn (visas för den man kopplar ihop sig med).
class NameGate extends StatefulWidget {
  const NameGate({super.key});

  @override
  State<NameGate> createState() => _NameGateState();
}

class _NameGateState extends State<NameGate> {
  String? _name;
  bool _loaded = false;
  final _ctrl = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Store.name().then((n) => setState(() {
          _name = n;
          _loaded = true;
        }));
  }

  Future<void> _save() async {
    final n = _ctrl.text.trim();
    if (n.isEmpty) return;
    setState(() => _busy = true);
    try {
      await registerDevice(name: n);
      await Store.setName(n);
      await Store.setLang(appLang.value);
      setState(() => _name = n);
    } catch (e) {
      showSnack(errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_name != null) return const HomeScreen();
    return Scaffold(
      appBar: AppBar(title: appTitle(context)),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            children: [
              Image.asset('assets/logo.png', height: 160),
              const SizedBox(height: 24),
              Text(tr('name_title'), style: const TextStyle(fontSize: 22)),
              const SizedBox(height: 12),
              TextField(
                controller: _ctrl,
                textCapitalization: TextCapitalization.words,
                maxLength: 40,
                decoration: InputDecoration(
                    labelText: tr('name_hint'), border: const OutlineInputBorder()),
                onSubmitted: (_) => _save(),
              ),
              Text(tr('name_info'), textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: _busy ? null : _save, child: Text(tr('continue'))),
              const SizedBox(height: 24),
              LanguagePicker(onChanged: (v) {
                appLang.value = v;
                setState(() {});
              }),
            ],
          ),
        ),
      ),
    );
  }
}

class LanguagePicker extends StatelessWidget {
  final void Function(String) onChanged;
  const LanguagePicker({super.key, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return DropdownButton<String>(
      value: appLang.value,
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
      items: [
        for (final c in supportedLangs)
          DropdownMenuItem(value: c, child: Text(langNames[c]!)),
      ],
    );
  }
}

class _HomeData {
  final List<Pair> pairs;
  final Map<String, Session> incoming;
  final Session? outgoing;
  final bool permOk;
  _HomeData(this.pairs, this.incoming, this.outgoing, this.permOk);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  late Future<_HomeData> _data = _load();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    stateVersion.addListener(_reload);
    _onOpen();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    stateVersion.removeListener(_reload);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _onOpen();
  }

  bool _subStarted = false;

  Future<void> _onOpen() async {
    _reload();
    if (shotMode.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => openOverdueAlarm());
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => openOverdueAlarm());
    try {
      await registerDevice();
      await syncWithServer();
      if (!_subStarted) {
        _subStarted = true;
        await SubscriptionService.instance.start();
      } else {
        await SubscriptionService.instance.refresh();
      }
    } catch (e) {
      debugPrint('Sync failed: $e');
    }
    if (mounted) openOverdueAlarm();
  }

  void _reload() {
    if (mounted) setState(() { _data = _load(); });
  }

  Future<_HomeData> _load() async => _HomeData(await Store.pairs(),
      await Store.incoming(), await Store.outgoing(),
      shotMode.isNotEmpty || await Alarms.permissionsOk());

  Future<void> _end(Session o, String reason) async {
    if (reason == 'cancel') {
      final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          content: Text(tr(o.more.isEmpty ? 'cancel_q' : 'cancel_all_q', {'name': o.name})),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
            TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('cancel_session'))),
          ],
        ),
      );
      if (yes != true) return;
    }
    setState(() => _busy = true);
    try {
      await endSession(o.pairId, reason);
    } catch (e) {
      showSnack(errorText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: appTitle(context),
        actions: [
          IconButton(
            icon: const Icon(Icons.people),
            tooltip: tr('pairs_title'),
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const PairsScreen())),
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: tr('settings_title'),
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
          ),
        ],
      ),
      body: FutureBuilder<_HomeData>(
        future: _data,
        builder: (context, snap) {
          final d = snap.data;
          if (d == null) return const Center(child: CircularProgressIndicator());
          final scheme = Theme.of(context).colorScheme;
          return RefreshIndicator(
            onRefresh: () async {
              try {
                await syncWithServer();
              } catch (e) {
                showSnack(errorText(e));
              }
            },
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                ValueListenableBuilder<SubStatus?>(
                  valueListenable: SubscriptionService.instance.status,
                  builder: (context, st, _) {
                    final b = d.pairs.isEmpty ? null : subscriptionBanner(context, st);
                    return b == null
                        ? const SizedBox.shrink()
                        : Padding(padding: const EdgeInsets.only(bottom: 16), child: b);
                  },
                ),
                if (!d.permOk && d.pairs.isNotEmpty) ...[
                  Card(
                    color: scheme.errorContainer,
                    child: ListTile(
                      leading: const Icon(Icons.alarm_off),
                      title: Text(tr('perm_missing')),
                      onTap: () async {
                        await Alarms.requestPermissions();
                        _reload();
                      },
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                // Tillfällen där jag är mottagare.
                for (final s in d.incoming.values) ...[
                  Card(
                    color: s.overdue ? scheme.errorContainer : scheme.secondaryContainer,
                    child: ListTile(
                      leading: Icon(s.overdue ? Icons.alarm : Icons.nightlife),
                      title: Text(s.overdue
                          ? tr('in_overdue', {'name': s.name})
                          : tr('in_reminder', {'name': s.name, 'time': fmtTime(s.deadline)})),
                      subtitle: s.overdue
                          ? Text(tr('open_alarm'))
                          : s.more.isNotEmpty
                              ? Text(tr('repeat_last', {'date': fmtDate(s.lastDeadline)}))
                              : null,
                      onTap: s.overdue ? () => openAlarm(s.pairId) : null,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                const SizedBox(height: 8),
                if (d.outgoing != null)
                  _outgoingView(d.outgoing!)
                else
                  _idleView(d),
                const SizedBox(height: 40),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.settings, size: 18),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(tr('settings_hint'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 14)),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Text(tr('info_footer'),
                    textAlign: TextAlign.center, style: const TextStyle(fontSize: 12)),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _outgoingView(Session o) {
    return Column(
      children: [
        Text(tr('out_until', {'time': fmtTime(o.deadline)}),
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 22)),
        const SizedBox(height: 4),
        Text(tr('out_info', {'name': o.name}), textAlign: TextAlign.center),
        if (o.more.isNotEmpty)
          Text(tr('repeat_last', {'date': fmtDate(o.lastDeadline)}),
              textAlign: TextAlign.center),
        const SizedBox(height: 24),
        Center(
          child: SizedBox(
            width: 220,
            height: 220,
            child: FilledButton(
              onPressed: _busy ? null : () => _end(o, 'ok'),
              style: FilledButton.styleFrom(shape: const CircleBorder()),
              child: Text(tr('checkin_btn'),
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 28)),
            ),
          ),
        ),
        const SizedBox(height: 24),
        TextButton(
            onPressed: _busy ? null : () => _end(o, 'cancel'),
            child: Text(tr('cancel_session'))),
      ],
    );
  }

  Widget _idleView(_HomeData d) {
    return Column(
      children: [
        Image.asset('assets/logo.png', height: 180),
        const SizedBox(height: 32),
        if (d.pairs.isEmpty) ...[
          Text(tr('need_pair'), textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton.icon(
            icon: const Icon(Icons.qr_code),
            label: Text(tr('pairs_title')),
            onPressed: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => const PairsScreen())),
          ),
        ] else
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(tr('start_btn'), style: const TextStyle(fontSize: 20)),
            ),
            onPressed: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => StartScreen(pairs: d.pairs))),
          ),
      ],
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    Store.name().then((n) => _ctrl.text = n ?? '');
  }

  Future<void> _deleteMe() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('delete_me_q')),
        content: Text(tr('delete_me_text')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(tr('delete'), style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await deleteMe();
      showSnack(tr('deleted'));
      navigatorKey.currentState?.pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const StartupGate()), (_) => false);
    } catch (e) {
      showSnack(errorText(e));
    }
  }

  Future<void> _save() async {
    final n = _ctrl.text.trim();
    if (n.isEmpty) return;
    try {
      await registerDevice(name: n);
      await Store.setName(n);
      showSnack(tr('saved'));
    } catch (e) {
      showSnack(errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('settings_title'))),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          TextField(
            controller: _ctrl,
            maxLength: 40,
            textCapitalization: TextCapitalization.words,
            decoration: InputDecoration(
                labelText: tr('your_name'), border: const OutlineInputBorder()),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(onPressed: _save, child: Text(tr('save'))),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Text('${tr('language')}: '),
              LanguagePicker(onChanged: (v) async {
                appLang.value = v;
                await Store.setLang(v);
                registerDevice().ignore();
                setState(() {});
              }),
            ],
          ),
          if (tr('ai_note') != 'ai_note')
            Text(tr('ai_note'),
                style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic)),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            icon: const Icon(Icons.alarm_on),
            label: Text(tr('check_perm')),
            onPressed: Alarms.requestPermissions,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.card_membership),
            label: Text(tr('sub_title')),
            onPressed: () => openSubscriptionScreen(context),
          ),
          const SizedBox(height: 40),
          TextButton.icon(
            icon: const Icon(Icons.delete_forever, color: Colors.red),
            label: Text(tr('delete_me'), style: const TextStyle(color: Colors.red)),
            onPressed: _deleteMe,
          ),
        ],
      ),
    );
  }
}
