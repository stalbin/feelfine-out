// Lokal lagring i telefonen. Används även i bakgrunden när push kommer,
// därför SharedPreferencesAsync (ingen cache som kan bli gammal).
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class Pair {
  final String pairId;
  final String otherName;
  Pair(this.pairId, this.otherName);
  Map<String, dynamic> toJson() => {'pairId': pairId, 'otherName': otherName};
  static Pair fromJson(Map m) => Pair(m['pairId'] as String, m['otherName'] as String);
}

/// Ett tillfälle. Som mottagare: [name] är den som är ute och [phone] hens nummer.
/// Som den som är ute: [name] är mottagaren och [phone] är tomt.
class Session {
  final String pairId;
  final String sessionId;
  final String name;
  final int deadline; // millisekunder sedan 1970 (UTC)
  final String phone;
  /// Samma klockslag följande dagar (om tillfället upprepas), i tidsordning.
  final List<int> more;
  Session(this.pairId, this.sessionId, this.name, this.deadline, this.phone,
      [this.more = const []]);
  bool get overdue => DateTime.now().millisecondsSinceEpoch >= deadline;
  /// Sista dagens tid (samma som [deadline] om tillfället inte upprepas).
  int get lastDeadline => more.isEmpty ? deadline : more.last;

  /// Gå vidare till nästa dag i en upprepning.
  Session advance(int next) => Session(pairId, sessionId, name, next, phone,
      [for (final t in more) if (t > next) t]);

  Map<String, dynamic> toJson() => {
        'pairId': pairId, 'sessionId': sessionId, 'name': name,
        'deadline': deadline, 'phone': phone, 'more': more,
      };
  static Session fromJson(Map m) => Session(m['pairId'] as String,
      m['sessionId'] as String, m['name'] as String, m['deadline'] as int,
      m['phone'] as String? ?? '',
      [for (final t in (m['more'] as List? ?? [])) (t as num).toInt()]);

  /// Listan från en push ("t1,t2,…") eller från servern (lista).
  static List<int> parseMore(Object? v) {
    if (v is List) return [for (final t in v) (t as num).toInt()];
    if (v is String && v.isNotEmpty) {
      return [for (final t in v.split(',')) ?int.tryParse(t)];
    }
    return [];
  }
}

class Store {
  static final _p = SharedPreferencesAsync();

  /// Allt raderas ("Ta bort mig helt"). Språket behålls.
  static Future<void> clearAll() => _p.clear(allowList: {'name', 'pairs', 'incoming', 'outgoing', 'pendingEnds'});

  static Future<String?> name() => _p.getString('name');
  static Future<void> setName(String v) => _p.setString('name', v);
  static Future<String?> lang() => _p.getString('lang');
  static Future<void> setLang(String v) => _p.setString('lang', v);

  static Future<List<Pair>> pairs() async {
    final s = await _p.getString('pairs');
    if (s == null) return [];
    return [for (final m in jsonDecode(s) as List) Pair.fromJson(m as Map)];
  }

  static Future<void> setPairs(List<Pair> v) =>
      _p.setString('pairs', jsonEncode([for (final x in v) x.toJson()]));

  static Future<void> addPair(Pair p) async {
    final l = await pairs();
    l.removeWhere((x) => x.pairId == p.pairId);
    l.add(p);
    await setPairs(l);
  }

  static Future<void> removePair(String pairId) async {
    final l = await pairs();
    l.removeWhere((x) => x.pairId == pairId);
    await setPairs(l);
    await removeIncoming(pairId);
    final o = await outgoing();
    if (o?.pairId == pairId) await setOutgoing(null);
  }

  /// Tillfällen där jag är mottagare (en per koppling).
  static Future<Map<String, Session>> incoming() async {
    final s = await _p.getString('incoming');
    if (s == null) return {};
    final m = jsonDecode(s) as Map;
    return {for (final e in m.entries) e.key as String: Session.fromJson(e.value as Map)};
  }

  static Future<void> _setIncoming(Map<String, Session> v) => _p.setString(
      'incoming', jsonEncode({for (final e in v.entries) e.key: e.value.toJson()}));

  static Future<void> putIncoming(Session s) async {
    final m = await incoming();
    m[s.pairId] = s;
    await _setIncoming(m);
  }

  static Future<void> removeIncoming(String pairId) async {
    final m = await incoming();
    if (m.remove(pairId) != null) await _setIncoming(m);
  }

  /// Mitt eget pågående tillfälle (som den som är ute).
  static Future<Session?> outgoing() async {
    final s = await _p.getString('outgoing');
    return s == null ? null : Session.fromJson(jsonDecode(s) as Map);
  }

  static Future<void> setOutgoing(Session? s) async {
    if (s == null) {
      await _p.remove('outgoing');
    } else {
      await _p.setString('outgoing', jsonEncode(s.toJson()));
    }
  }

  /// Avslut som inte nådde servern (t.ex. utan nät) – skickas igen vid nästa start.
  static Future<List<Map<String, String>>> pendingEnds() async {
    final s = await _p.getString('pendingEnds');
    if (s == null) return [];
    return [for (final m in jsonDecode(s) as List) Map<String, String>.from(m as Map)];
  }

  static Future<void> setPendingEnds(List<Map<String, String>> v) =>
      _p.setString('pendingEnds', jsonEncode(v));
}
