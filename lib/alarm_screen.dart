// Larmskärmen hos mottagaren.
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'alarms.dart';
import 'logic.dart';
import 'store.dart';
import 'strings.dart';

class AlarmScreen extends StatefulWidget {
  final Session session;
  const AlarmScreen({super.key, required this.session});

  @override
  State<AlarmScreen> createState() => _AlarmScreenState();
}

class _AlarmScreenState extends State<AlarmScreen> {
  @override
  void initState() {
    super.initState();
    // Tysta det larm som ringer nu. Kommande upprepningar ligger kvar
    // tills mottagaren trycker på "Jag har fått kontakt".
    Alarms.silenceRinging(widget.session);
  }

  // Öppnar telefonappen med numret. Appen ringer inte själv.
  Future<void> _call() =>
      launchUrl(Uri(scheme: 'tel', path: widget.session.phone));

  // Öppnar SMS-appen med ett färdigt meddelande. Appen skickar ALDRIG SMS själv.
  Future<void> _sms() => launchUrl(Uri(
        scheme: 'sms',
        path: widget.session.phone,
        queryParameters: {'body': tr('sms_body', {'name': widget.session.name})},
      ));

  Future<void> _resolved() async {
    await endSession(widget.session.pairId, 'resolved');
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final scheme = Theme.of(context).colorScheme;
    final hasPhone = s.phone.isNotEmpty;
    return Scaffold(
      backgroundColor: scheme.errorContainer,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                Icon(Icons.alarm, size: 96, color: scheme.onErrorContainer),
                const SizedBox(height: 16),
                Text(tr('alarm_title', {'name': s.name}),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        color: scheme.onErrorContainer)),
                const SizedBox(height: 12),
                Text(tr('alarm_body', {'name': s.name}),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, color: scheme.onErrorContainer)),
                if (hasPhone) ...[
                  const SizedBox(height: 8),
                  SelectableText(s.phone,
                      style: TextStyle(fontSize: 22, color: scheme.onErrorContainer)),
                ],
                const SizedBox(height: 32),
                if (hasPhone) ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      icon: const Icon(Icons.call),
                      label: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Text(tr('alarm_call'), style: const TextStyle(fontSize: 22)),
                      ),
                      onPressed: _call,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      icon: const Icon(Icons.sms),
                      label: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Text(tr('alarm_sms'), style: const TextStyle(fontSize: 20)),
                      ),
                      onPressed: _sms,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: _resolved,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      child: Text(tr('alarm_ok'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 18)),
                    ),
                  ),
                ),
                const SizedBox(height: 32),
                Text(tr('alarm_help', {'name': s.name}),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, color: scheme.onErrorContainer)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
