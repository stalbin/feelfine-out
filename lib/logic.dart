// Kommunikation med servern (Cloud Functions) och hantering av push
// från den andra appen.
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:material_ui/material_ui.dart';
import 'alarms.dart';
import 'firebase_options.dart';
import 'store.dart';
import 'strings.dart';

/// Ökas när lokalt tillstånd ändras (t.ex. av en push), så att skärmarna ritas om.
final ValueNotifier<int> stateVersion = ValueNotifier<int>(0);
void bump() => stateVersion.value++;

FirebaseFunctions get _fn =>
    FirebaseFunctions.instanceFor(region: 'europe-west1');

Future<Map<String, dynamic>> call(String name, [Map<String, dynamic>? data]) async {
  final r = await _fn.httpsCallable(name).call(data ?? {});
  final v = r.data;
  return v is Map ? Map<String, dynamic>.from(v) : {};
}

/// Felmeddelande att visa för användaren.
String errorText(Object e) {
  if (e is FirebaseFunctionsException) {
    final m = e.message ?? '';
    for (final k in ['max_pairs', 'bad_code', 'own_code', 'bad_phone', 'bad_deadline']) {
      if (m == k) return tr(k);
    }
    if (e.code == 'unavailable' || e.code == 'deadline-exceeded') return tr('err_network');
    return tr('err_generic', {'e': '${e.code} $m'});
  }
  return tr('err_generic', {'e': '$e'});
}

/// false tills `flutterfire configure` har skrivit om firebase_options.dart.
bool get firebaseConfigured {
  try {
    DefaultFirebaseOptions.currentPlatform;
    return true;
  } catch (_) {
    return false;
  }
}

Future<void> initFirebase() async {
  if (Firebase.apps.isNotEmpty) return;
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
}

/// Anonym inloggning: inget konto, inget lösenord, ingen e-post.
Future<void> signIn() async {
  final auth = FirebaseAuth.instance;
  if (auth.currentUser == null) await auth.signInAnonymously();
}

Future<void> registerDevice({String? name}) async {
  String? token;
  try {
    token = await FirebaseMessaging.instance.getToken();
  } catch (_) {}
  final n = name ?? await Store.name();
  await call('onceRegister', {
    'name': ?n,
    'token': ?token,
    'lang': appLang.value,
  });
}

bool _listening = false;

void listenForPush() {
  if (_listening) return;
  _listening = true;
  FirebaseMessaging.onMessage.listen((m) => handlePush(m.data));
  FirebaseMessaging.instance.onTokenRefresh.listen((t) {
    call('onceRegister', {'token': t}).ignore();
  });
}

/// Körs i bakgrunden när appen är stängd.
@pragma('vm:entry-point')
Future<void> firebaseBackgroundHandler(RemoteMessage m) async {
  await initFirebase();
  final l = await Store.lang();
  if (l != null && supportedLangs.contains(l)) appLang.value = l;
  await handlePush(m.data);
}

/// Push från den andra appen.
Future<void> handlePush(Map<String, dynamic> d) async {
  final type = d['type'];
  final pairId = d['pairId'] as String? ?? '';
  final name = d['name'] as String? ?? '?';
  final id = Alarms.baseId(pairId) + 95;
  switch (type) {
    case 'start':
      // Jag är mottagare: spara tiden och schemalägg larmet direkt.
      final s = Session(pairId, d['sessionId'] as String? ?? '', name,
          int.tryParse('${d['deadline']}') ?? 0, d['phone'] as String? ?? '',
          Session.parseMore(d['more']));
      await Store.putIncoming(s);
      await Alarms.scheduleAlarm(s);
      await Alarms.showInfo(
          id,
          tr('notif_start_title', {'name': name, 'time': fmtTime(s.deadline)}),
          tr('notif_start_body', {'name': name}),
          payload: 'info|$pairId');
    case 'ok':
    case 'cancel':
      final cur = (await Store.incoming())[pairId];
      // En push från ett äldre tillfälle får inte stänga av ett nyare larm.
      if (cur != null && cur.sessionId.isNotEmpty && d['sessionId'] != null &&
          cur.sessionId != d['sessionId']) {
        break;
      }
      await Alarms.cancelAlarm(pairId);
      final next = int.tryParse('${d['next'] ?? ''}');
      if (next != null && cur != null) {
        // Upprepning: samma tid nästa dag gäller, larmet schemaläggs för den.
        final n = cur.advance(next);
        await Store.putIncoming(n);
        await Alarms.scheduleAlarm(n);
      } else {
        await Store.removeIncoming(pairId);
      }
      final at = int.tryParse('${d['at'] ?? ''}');
      final dl = int.tryParse('${d['deadline'] ?? ''}');
      if (type == 'ok' && at != null && dl != null) {
        // Klockslaget visas alltid; kom incheckningen minst 30 min före utsatt tid
        // nämns även den tiden, så att mottagaren kan höra av sig om det verkar konstigt.
        final early = dl - at >= const Duration(minutes: 30).inMilliseconds;
        final body = [
          if (early) tr('notif_ok_early_body', {'deadline': fmtTime(dl)})
          else if (next == null) tr('notif_ok_body'),
          if (next != null) nextText(next),
        ].join(' ');
        await Alarms.showInfo(
            id, tr('notif_ok_at_title', {'name': name, 'time': fmtTime(at)}), body);
      } else {
        await Alarms.showInfo(id, tr('notif_${type}_title', {'name': name}),
            tr('notif_${type}_body'));
      }
    case 'resolved':
      // Jag är den som är ute och mottagaren har fått kontakt.
      await Alarms.cancelSelfReminders(pairId);
      final o = await Store.outgoing();
      final next = int.tryParse('${d['next'] ?? ''}');
      if (o?.pairId == pairId) {
        if (next != null) {
          final n = o!.advance(next);
          await Store.setOutgoing(n);
          await Alarms.scheduleSelfReminders(n);
        } else {
          await Store.setOutgoing(null);
        }
      }
      await Alarms.showInfo(id, tr('notif_resolved_title', {'name': name}),
          next != null ? nextText(next) : tr('notif_resolved_body'));
    case 'next':
      // En missad dag i en upprepning: servern har gått vidare till nästa dag.
      final next = int.tryParse('${d['next'] ?? ''}');
      if (next == null) break;
      final inc = (await Store.incoming())[pairId];
      if (inc != null && inc.sessionId == d['sessionId']) {
        final n = inc.advance(next);
        await Store.putIncoming(n);
        await Alarms.scheduleAlarm(n);
      }
      final o = await Store.outgoing();
      if (o != null && o.pairId == pairId && o.sessionId == d['sessionId']) {
        final n = o.advance(next);
        await Store.setOutgoing(n);
        await Alarms.scheduleSelfReminders(n);
      }
    case 'paired':
      await Store.addPair(Pair(pairId, name));
      await Alarms.showInfo(id, appName, tr('notif_paired', {'name': name}));
    case 'sub':
      // Den andra i paret har börjat prenumerera.
      await Alarms.showInfo(id, tr('notif_sub_title', {'name': name}), tr('notif_sub_body'),
          payload: 'sub|');
    case 'sub_remind':
      final date = fmtDate(int.tryParse('${d['date']}') ?? 0);
      await Alarms.showInfo(Alarms.subNotifId, tr('notif_remind_title'),
          tr('notif_remind_body', {'date': date}), payload: 'sub|');
    case 'sub_ended':
      await Alarms.showInfo(Alarms.subNotifId, tr('notif_ended_title'), tr('notif_ended_body'),
          payload: 'sub|');
    case 'sub_renew':
      final date = fmtDate(int.tryParse('${d['date']}') ?? 0);
      await Alarms.showInfo(Alarms.subNotifId, tr('notif_renew_title'),
          tr('notif_renew_body', {'date': date}), payload: 'manage|');
    case 'ping':
      // Servern kontrollerar bara att appen finns kvar.
      return;
    case 'unpaired':
      final p = (await Store.pairs()).where((x) => x.pairId == pairId);
      await Alarms.cancelAlarm(pairId);
      await Alarms.cancelSelfReminders(pairId);
      await Store.removePair(pairId);
      if (p.isNotEmpty) {
        await Alarms.showInfo(id, appName, tr('notif_unpaired', {'name': p.first.otherName}));
      }
  }
  bump();
}

/// Hämta kopplingar och tillfällen från servern, ifall någon push har missats.
Future<void> syncWithServer() async {
  // Skicka först avslut som inte nådde fram tidigare.
  final pending = await Store.pendingEnds();
  final left = <Map<String, String>>[];
  for (final e in pending) {
    try {
      await call('onceEnd', e);
    } catch (_) {
      left.add(e);
    }
  }
  if (pending.isNotEmpty) await Store.setPendingEnds(left);

  final r = await call('onceListPairs');
  final list = [for (final p in (r['pairs'] as List? ?? [])) Map<String, dynamic>.from(p as Map)];
  await Store.setPairs([for (final p in list) Pair(p['pairId'], p['otherName'])]);

  final incoming = await Store.incoming();
  final out = await Store.outgoing();
  final pendingIds = {for (final e in left) e['pairId']};
  var outSeen = false;
  for (final p in list) {
    final pairId = p['pairId'] as String;
    final s = p['session'] == null ? null : Map<String, dynamic>.from(p['session'] as Map);
    if (s != null && s['from'] == 'other' && !pendingIds.contains(pairId)) {
      final local = incoming[pairId];
      if (local == null || local.deadline != s['deadline']) {
        final sess = Session(pairId, s['id'] as String? ?? '', p['otherName'], (s['deadline'] as num).toInt(),
            s['phone'] as String? ?? '', Session.parseMore(s['more']));
        await Store.putIncoming(sess);
        await Alarms.scheduleAlarm(sess);
      }
    } else if (incoming.containsKey(pairId)) {
      // Tillfället är avslutat på servern (push missad): stäng av larmet.
      await Alarms.cancelAlarm(pairId);
      await Store.removeIncoming(pairId);
    }
    if (s != null && s['from'] == 'me' && out?.pairId == pairId) {
      outSeen = true;
      // Servern har gått vidare till en annan dag (push missad).
      final dl = (s['deadline'] as num).toInt();
      if (out!.deadline != dl && !pendingIds.contains(pairId)) {
        final n = out.advance(dl);
        await Store.setOutgoing(n);
        await Alarms.scheduleSelfReminders(n);
      }
    }
  }
  // Kopplingar som inte längre finns.
  final ids = {for (final p in list) p['pairId']};
  for (final k in incoming.keys.where((k) => !ids.contains(k))) {
    await Alarms.cancelAlarm(k);
    await Store.removeIncoming(k);
  }
  if (out != null && !outSeen && !pendingIds.contains(out.pairId)) {
    await Alarms.cancelSelfReminders(out.pairId);
    await Store.setOutgoing(null);
  }
  bump();
}

/// Avsluta ett tillfälle.
/// "resolved" (mottagaren har fått kontakt) gäller lokalt direkt, även utan nät,
/// och skickas till servern så snart det går. Incheckning ("ok") och avbrott
/// ("cancel") räknas först när servern har tagit emot dem – annars skulle
/// mottagaren få larm trots att den som är ute tror att allt är klart.
Future<void> endSession(String pairId, String reason) async {
  final e = {'pairId': pairId, 'reason': reason};
  if (reason == 'resolved') {
    await Alarms.cancelAlarm(pairId);
    // Upprepas tillfället gäller samma tid nästa dag.
    final cur = (await Store.incoming())[pairId];
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = cur?.more.where((t) => t > now).firstOrNull;
    if (cur != null && next != null) {
      final n = cur.advance(next);
      await Store.putIncoming(n);
      await Alarms.scheduleAlarm(n);
    } else {
      await Store.removeIncoming(pairId);
    }
    bump();
    try {
      await call('onceEnd', e);
    } catch (_) {
      final l = await Store.pendingEnds();
      l.add(e);
      await Store.setPendingEnds(l);
    }
    return;
  }
  final r = await call('onceEnd', e);
  await Alarms.cancelSelfReminders(pairId);
  final next = (r['next'] as num?)?.toInt();
  final o = await Store.outgoing();
  if (next != null && o != null && o.pairId == pairId) {
    // Incheckad för i dag; samma tid gäller nästa dag.
    final n = o.advance(next);
    await Store.setOutgoing(n);
    await Alarms.scheduleSelfReminders(n);
  } else {
    await Store.setOutgoing(null);
  }
  bump();
}

/// "Nästa incheckning: fre 6 dec kl. 23:00."
String nextText(int next) =>
    tr('next_checkin', {'date': fmtDate(next), 'time': fmtTime(next)});

/// "Ta bort mig helt": servern säger upp prenumerationen, tar bort alla
/// kopplingar (den andra telefonen får veta det) och raderar allt om mig.
Future<void> deleteMe() async {
  await call('onceDeleteMe');
  await Alarms.plugin.cancelAll();
  await Store.clearAll();
  await FirebaseAuth.instance.signOut();
  bump();
}
