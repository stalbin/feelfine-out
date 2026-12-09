// Starta ett tillfälle: välj EN mottagare, senaste incheckningstid och
// ditt telefonnummer.
import 'package:material_ui/material_ui.dart';
import 'alarms.dart';
import 'logic.dart';
import 'main.dart' show showSnack, shotMode;
import 'store.dart';
import 'subscription.dart';
import 'strings.dart';

class StartScreen extends StatefulWidget {
  final List<Pair> pairs;
  const StartScreen({super.key, required this.pairs});

  @override
  State<StartScreen> createState() => _StartScreenState();
}

class _StartScreenState extends State<StartScreen> {
  String? _pairId;
  TimeOfDay? _time;
  int _days = 1; // samma klockslag så här många dagar i följd (högst 7)
  final _phone = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.pairs.length == 1) _pairId = widget.pairs.first.pairId;
    // Skärmbildsläget: ett ifyllt exempel.
    if (shotMode == 'start') {
      _time = const TimeOfDay(hour: 23, minute: 0);
      _phone.text = '+46 70 123 45 67';
    }
  }

  /// Nästa gång klockslaget inträffar (i dag eller i morgon).
  DateTime? get _deadline {
    final t = _time;
    if (t == null) return null;
    final now = DateTime.now();
    var d = DateTime(now.year, now.month, now.day, t.hour, t.minute);
    if (!d.isAfter(now)) d = d.add(const Duration(days: 1));
    return d;
  }

  /// Samma klockslag [_days] dagar i följd, räknat i telefonens egen tid
  /// (så att sommar- och vintertid blir rätt).
  List<int> get _deadlines {
    final d = _deadline;
    if (d == null) return [];
    return [
      for (var i = 0; i < _days; i++)
        DateTime(d.year, d.month, d.day + i, d.hour, d.minute).millisecondsSinceEpoch
    ];
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: _time ??
          TimeOfDay.fromDateTime(DateTime.now().add(const Duration(hours: 3))),
    );
    if (t != null) setState(() => _time = t);
  }

  Future<void> _start() async {
    final pair = widget.pairs.where((p) => p.pairId == _pairId).firstOrNull;
    final dl = _deadline;
    final phone = _phone.text.trim();
    if (pair == null || dl == null) return;
    if (!RegExp(r'^\+?[0-9 ()-]{5,20}$').hasMatch(phone)) {
      showSnack(tr('bad_phone'));
      return;
    }
    if (dl.difference(DateTime.now()).inSeconds < 60) {
      showSnack(tr('bad_deadline'));
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await call('onceStart', {
        'pairId': pair.pairId,
        'deadline': dl.millisecondsSinceEpoch,
        'deadlines': _deadlines,
        'phone': phone,
      });
      // Mitt eget tillfälle: spara lokalt utan telefonnummer, och påminn mig själv.
      final s = Session(pair.pairId, r['sessionId'] as String? ?? '',
          pair.otherName, dl.millisecondsSinceEpoch, '', _deadlines.skip(1).toList());
      await Store.setOutgoing(s);
      await Alarms.scheduleSelfReminders(s);
      bump();
      final delivered = (r['delivered'] as num?) ?? 0;
      showSnack(delivered > 0
          ? tr('started', {'name': pair.otherName})
          : tr('not_delivered', {'name': pair.otherName}));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (e.toString().contains('not_covered')) {
        if (mounted) setState(() => _busy = false);
        if (mounted) await showNotCovered(context, pair.otherName);
        return;
      }
      final msg = e.toString().contains('other_active')
          ? tr('other_active', {'name': pair.otherName})
          : errorText(e);
      showSnack(msg);
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dl = _deadline;
    final isToday = dl != null && dl.day == DateTime.now().day;
    return Scaffold(
      appBar: AppBar(title: Text(tr('start_title'))),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(tr('choose_recipient'),
              style: const TextStyle(fontWeight: FontWeight.bold)),
          RadioGroup<String>(
            groupValue: _pairId,
            onChanged: (v) => setState(() => _pairId = v),
            child: Column(
              children: [
                for (final p in widget.pairs)
                  RadioListTile<String>(value: p.pairId, title: Text(p.otherName)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(tr('latest_time'), style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.schedule),
            label: Text(dl == null
                ? '--:--'
                : '${fmtTime(dl.millisecondsSinceEpoch)} (${tr(isToday ? 'today' : 'tomorrow')})',
                style: const TextStyle(fontSize: 20)),
            onPressed: _pickTime,
          ),
          const SizedBox(height: 16),
          Text(tr('repeat_label'), style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          DropdownButton<int>(
            value: _days,
            isExpanded: true,
            items: [
              for (var n = 1; n <= 7; n++)
                DropdownMenuItem(
                    value: n,
                    child: Text(n == 1 ? tr('repeat_once') : tr('repeat_n', {'n': '$n'}))),
            ],
            onChanged: (v) => setState(() => _days = v ?? 1),
          ),
          if (_days > 1 && dl != null)
            Text(tr('repeat_last', {'date': fmtDate(_deadlines.last)}),
                style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 24),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            autofillHints: const [AutofillHints.telephoneNumber],
            decoration: InputDecoration(
                labelText: tr('your_phone'), border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          Text(tr('phone_info'), style: const TextStyle(fontSize: 12)),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _busy || _pairId == null || dl == null ? null : _start,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(tr('start_send'), style: const TextStyle(fontSize: 20)),
            ),
          ),
        ],
      ),
    );
  }
}
