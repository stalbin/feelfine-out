// Ihopkoppling: den som ska iväg visar en kod (QR + sex siffror),
// mottagaren skannar den eller skriver in siffrorna.
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'alarms.dart';
import 'logic.dart';
import 'main.dart' show showSnack;
import 'store.dart';
import 'subscription.dart';
import 'strings.dart';

const maxPairs = 5;

/// Förklara och be om larmtillstånden (notiser, exakta larm, helskärm).
Future<void> askAlarmPermissions(BuildContext context) async {
  if (await Alarms.permissionsOk()) {
    await Alarms.requestPermissions(); // helskärmstillståndet kontrolleras här
    return;
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('perm_title')),
      content: Text(tr('perm_text')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text(tr('perm_btn'))),
      ],
    ),
  );
  await Alarms.requestPermissions();
}

class PairsScreen extends StatefulWidget {
  const PairsScreen({super.key});

  @override
  State<PairsScreen> createState() => _PairsScreenState();
}

class _PairsScreenState extends State<PairsScreen> {
  late Future<List<Pair>> _pairs = Store.pairs();

  @override
  void initState() {
    super.initState();
    stateVersion.addListener(_reload);
  }

  @override
  void dispose() {
    stateVersion.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (mounted) setState(() { _pairs = Store.pairs(); });
  }

  Future<void> _remove(Pair p) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('remove_q', {'name': p.otherName})),
        content: Text(tr('remove_info')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('remove'))),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await call('onceUnpair', {'pairId': p.pairId});
      await Alarms.cancelAlarm(p.pairId);
      await Alarms.cancelSelfReminders(p.pairId);
      await Store.removePair(p.pairId);
      bump();
    } catch (e) {
      showSnack(errorText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('pairs_title'))),
      body: FutureBuilder<List<Pair>>(
        future: _pairs,
        builder: (context, snap) {
          final pairs = snap.data ?? [];
          final full = pairs.length >= maxPairs;
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(tr('pairs_info')),
              const SizedBox(height: 16),
              if (pairs.isEmpty) Text(tr('no_pairs')),
              for (final p in pairs)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.person),
                    title: Text(p.otherName),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: tr('remove'),
                      onPressed: () => _remove(p),
                    ),
                  ),
                ),
              const SizedBox(height: 24),
              if (full)
                Text(tr('max_pairs'))
              else ...[
                FilledButton.icon(
                  icon: const Icon(Icons.qr_code),
                  label: Text(tr('show_code')),
                  onPressed: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const ShowCodeScreen())),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  icon: const Icon(Icons.qr_code_scanner),
                  label: Text(tr('scan_code')),
                  onPressed: () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => const ScanCodeScreen())),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Den som ska iväg visar sin kod.
class ShowCodeScreen extends StatefulWidget {
  const ShowCodeScreen({super.key});

  @override
  State<ShowCodeScreen> createState() => _ShowCodeScreenState();
}

class _ShowCodeScreenState extends State<ShowCodeScreen> {
  String? _code;
  String? _error;
  Set<String>? _before;

  @override
  void initState() {
    super.initState();
    _create();
    stateVersion.addListener(_check);
  }

  @override
  void dispose() {
    stateVersion.removeListener(_check);
    super.dispose();
  }

  Future<void> _create() async {
    _before = {for (final p in await Store.pairs()) p.pairId};
    try {
      final r = await call('onceCreateCode');
      if (mounted) setState(() => _code = r['code'] as String?);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  // När mottagaren har skannat koden kommer en push ("paired").
  Future<void> _check() async {
    final before = _before;
    if (before == null) return;
    final now = await Store.pairs();
    final added = now.where((p) => !before.contains(p.pairId));
    if (added.isEmpty || !mounted) return;
    stateVersion.removeListener(_check);
    showSnack(tr('paired_with', {'name': added.first.otherName}));
    await askAlarmPermissions(context);
    if (mounted) await showPairedSubscriptionInfo(context);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('show_code'))),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: _error != null
              ? Text(_error!)
              : _code == null
                  ? const CircularProgressIndicator()
                  : Column(
                      children: [
                        Container(
                          color: Colors.white,
                          child: QrImageView(
                              data: 'feelfineonce:$_code', size: 240),
                        ),
                        const SizedBox(height: 16),
                        SelectableText(
                          '${_code!.substring(0, 3)} ${_code!.substring(3)}',
                          style: const TextStyle(
                              fontSize: 40, fontWeight: FontWeight.bold, letterSpacing: 4),
                        ),
                        const SizedBox(height: 16),
                        Text(tr('code_valid'), textAlign: TextAlign.center),
                      ],
                    ),
        ),
      ),
    );
  }
}

/// Mottagaren skannar koden (eller skriver in den).
class ScanCodeScreen extends StatefulWidget {
  const ScanCodeScreen({super.key});

  @override
  State<ScanCodeScreen> createState() => _ScanCodeScreenState();
}

class _ScanCodeScreenState extends State<ScanCodeScreen> {
  final _ctrl = TextEditingController();
  bool _busy = false;
  bool _manual = false;

  Future<void> _claim(String raw) async {
    final code = raw.replaceAll(RegExp(r'\D'), '');
    if (code.length != 6 || _busy) return;
    setState(() => _busy = true);
    try {
      final r = await call('onceClaimCode', {'code': code});
      final name = r['otherName'] as String? ?? '?';
      await Store.addPair(Pair(r['pairId'] as String, name));
      bump();
      showSnack(tr('paired_with', {'name': name}));
      if (!mounted) return;
      await askAlarmPermissions(context);
      if (mounted) await showPairedSubscriptionInfo(context);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      showSnack(errorText(e));
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('scan_code'))),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          if (!_manual) ...[
            Text(tr('camera_hint'), textAlign: TextAlign.center),
            const SizedBox(height: 12),
            AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: MobileScanner(
                  onDetect: (c) {
                    for (final b in c.barcodes) {
                      final v = b.rawValue ?? '';
                      if (v.startsWith('feelfineonce:')) {
                        unawaited(_claim(v));
                        return;
                      }
                    }
                  },
                ),
              ),
            ),
            TextButton(
                onPressed: () => setState(() => _manual = true),
                child: Text(tr('enter_code'))),
          ] else ...[
            TextField(
              controller: _ctrl,
              keyboardType: TextInputType.number,
              maxLength: 7,
              autofocus: true,
              style: const TextStyle(fontSize: 28, letterSpacing: 4),
              decoration: InputDecoration(
                  labelText: tr('code_label'), border: const OutlineInputBorder()),
              onSubmitted: _claim,
            ),
            FilledButton(
                onPressed: _busy ? null : () => _claim(_ctrl.text),
                child: Text(tr('connect'))),
          ],
          if (_busy) const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator())),
        ],
      ),
    );
  }
}
