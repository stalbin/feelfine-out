// Prenumeration via Google Play, och via App Store på iPhone (samma köpflöde som i FEEL/FINE).
//
// - Inget om betalning före den första kopplingen.
// - En månad gratis från ens första koppling. Därefter behöver en av de två
//   i paret prenumerera; det räcker för båda (och för alla prenumerantens
//   kopplingar). De bestämmer själva vem.
// - Servern bestämmer och kontrollerar allt; appen visar status och startar köpet.
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart';
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'logic.dart';
import 'strings.dart';

const subscriptionId = 'feelfine_once_yearly';
const trialOfferId = 'freemonth';
const packageName = 'frl.albinsson.feelfineonce';

int _int(dynamic v) => v is num ? v.toInt() : 0;

class PairCoverage {
  final String pairId;
  final String otherName;
  final String? by; // "me", "other", "free" eller null
  final int freeUntil;
  PairCoverage(this.pairId, this.otherName, this.by, this.freeUntil);
}

class SubStatus {
  final int freeUntil;
  final int paidUntil;
  final bool autoRenew;
  final List<PairCoverage> pairs;
  SubStatus(this.freeUntil, this.paidUntil, this.autoRenew, this.pairs);

  factory SubStatus.fromMap(Map<String, dynamic> m) => SubStatus(
        _int(m['freeUntil']),
        _int(m['paidUntil']),
        m['autoRenew'] == true,
        [
          for (final p in (m['pairs'] as List? ?? []))
            PairCoverage(
              (p as Map)['pairId'] as String,
              p['otherName'] as String? ?? '?',
              p['by'] as String?,
              _int(p['freeUntil']),
            ),
        ],
      );

  bool isPaid(int now) => paidUntil > now;
  bool get anyUncovered => pairs.any((p) => p.by == null);

  /// Gratisperioden för någon koppling slutar inom en vecka och ingen betalar.
  int? endingSoon(int now) {
    int? soonest;
    for (final p in pairs) {
      if (p.by == 'free' && p.freeUntil - now < 7 * 24 * 3600 * 1000) {
        if (soonest == null || p.freeUntil < soonest) soonest = p.freeUntil;
      }
    }
    return soonest;
  }
}

class SubscriptionService {
  SubscriptionService._();
  static final SubscriptionService instance = SubscriptionService._();

  final InAppPurchase _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _listener;
  List<GooglePlayProductDetails> _products = [];
  // Alla produkter oavsett butik (på iPhone: App Store).
  List<ProductDetails> _all = [];

  bool get _isIOS => defaultTargetPlatform == TargetPlatform.iOS;

  final ValueNotifier<bool> available = ValueNotifier<bool>(false);
  final ValueNotifier<bool> busy = ValueNotifier<bool>(false);
  final ValueNotifier<String?> message = ValueNotifier<String?>(null);
  final ValueNotifier<SubStatus?> status = ValueNotifier<SubStatus?>(null);

  Future<void> start() async {
    _listener ??= _iap.purchaseStream.listen(_onPurchases, onError: (_) {});
    await refresh();
    try {
      available.value = await _iap.isAvailable();
    } catch (_) {
      available.value = false;
    }
    if (!available.value) return;
    await loadProducts();
    try {
      await _iap.restorePurchases();
    } catch (e) {
      debugPrint('restorePurchases failed: $e');
    }
  }

  Future<SubStatus?> refresh() async {
    try {
      status.value = SubStatus.fromMap(await call('onceSubStatus'));
    } catch (e) {
      debugPrint('onceSubStatus failed: $e');
    }
    return status.value;
  }

  Future<void> loadProducts() async {
    try {
      final r = await _iap.queryProductDetails({subscriptionId});
      _all = r.productDetails;
      _products = r.productDetails.whereType<GooglePlayProductDetails>().toList();
    } catch (e) {
      debugPrint('queryProductDetails failed: $e');
    }
  }

  SubscriptionOfferDetailsWrapper? _offerOf(GooglePlayProductDetails p) {
    final list = p.productDetails.subscriptionOfferDetails;
    final i = p.subscriptionIndex;
    if (list == null || i == null || i < 0 || i >= list.length) return null;
    return list[i];
  }

  GooglePlayProductDetails? _pick({required bool trial}) {
    GooglePlayProductDetails? base;
    for (final p in _products) {
      final o = _offerOf(p);
      if (o == null) continue;
      if (trial && o.offerId == trialOfferId) return p;
      if (o.offerId == null) base = p;
    }
    return base;
  }

  /// Ordinarie pris per år, som Google Play visar det (t.ex. "11,50 kr").
  String get price {
    if (_isIOS) return _all.isEmpty ? '€1' : _all.first.price;
    final p = _pick(trial: false);
    final o = p == null ? null : _offerOf(p);
    if (o == null || o.pricingPhases.isEmpty) return '€1';
    return o.pricingPhases.last.formattedPrice;
  }

  bool get hasProduct => _isIOS ? _all.isNotEmpty : _pick(trial: false) != null;

  /// Startar köpet. Har man gratisperiod kvar används erbjudandet med en
  /// gratis månad (om det finns i Play Console), så att man inte betalar
  /// för dagar man redan har gratis.
  Future<void> buy() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    if (_all.isEmpty) await loadProducts();
    if (_isIOS) {
      // App Store: introduktionserbjudandet (gratis månad) läggs på automatiskt
      // för nya prenumeranter. Köpet kopplas till kontot när servern kontrollerar det.
      if (_all.isEmpty) {
        message.value = 'sub_unavailable';
        return;
      }
      message.value = null;
      busy.value = true;
      try {
        await _iap.buyNonConsumable(purchaseParam: PurchaseParam(productDetails: _all.first));
      } catch (e) {
        debugPrint('buy failed: $e');
        busy.value = false;
        message.value = 'sub_error';
      }
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final s = status.value;
    final p = _pick(trial: s != null && now < s.freeUntil);
    final o = p == null ? null : _offerOf(p);
    if (p == null || o == null) {
      message.value = 'sub_unavailable';
      return;
    }
    message.value = null;
    busy.value = true;
    try {
      await _iap.buyNonConsumable(
        purchaseParam: GooglePlayPurchaseParam(
          productDetails: p,
          applicationUserName: uid,
          offerToken: o.offerIdToken,
        ),
      );
    } catch (e) {
      debugPrint('buy failed: $e');
      busy.value = false;
      message.value = 'sub_error';
    }
  }

  Future<bool> _verify(String token) async {
    try {
      await call('onceVerifySub', {'token': token, 'store': _isIOS ? 'app_store' : 'play'});
      return true;
    } catch (e) {
      debugPrint('onceVerifySub failed: $e');
      return false;
    }
  }

  Future<void> _onPurchases(List<PurchaseDetails> list) async {
    for (final p in list) {
      if (p.productID != subscriptionId) continue;
      switch (p.status) {
        case PurchaseStatus.pending:
          message.value = 'sub_pending';
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          final ok = await _verify(p.verificationData.serverVerificationData);
          // Köpet bekräftas bara när servern har godkänt det. Annars
          // levereras det igen nästa gång appen startar.
          if (ok && p.pendingCompletePurchase) {
            try {
              await _iap.completePurchase(p);
            } catch (e) {
              debugPrint('completePurchase failed: $e');
            }
          }
          if (p.status == PurchaseStatus.purchased) {
            busy.value = false;
            message.value = ok ? 'sub_done' : 'sub_verify_error';
          }
          await refresh();
        case PurchaseStatus.error:
          busy.value = false;
          message.value = 'sub_error';
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
        case PurchaseStatus.canceled:
          busy.value = false;
          if (p.pendingCompletePurchase) await _iap.completePurchase(p);
      }
    }
  }
}

/// Öppnar prenumerationen i Google Play eller App Store (där man säger upp den).
Future<void> openPlaySubscriptions() async {
  final uri = Uri.parse(defaultTargetPlatform == TargetPlatform.iOS
      ? 'https://apps.apple.com/account/subscriptions'
      : 'https://play.google.com/store/account/subscriptions?sku=$subscriptionId&package=$packageName');
  try {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (e) {
    debugPrint('Could not open Play subscriptions: $e');
  }
}

/// Apples standardvillkor (EULA) gäller för prenumerationen i App Store.
const termsUrl = 'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/';

/// Integritetspolicyn på svenska eller engelska.
String privacyUrl() => appLang.value == 'sv'
    ? 'https://feelfine-out.web.app/privacy-sv.html'
    : 'https://feelfine-out.web.app/privacy.html';

Future<void> _open(String url) async {
  try {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (e) {
    debugPrint('Could not open $url: $e');
  }
}

void openSubscriptionScreen(BuildContext context) {
  Navigator.push(
      context, MaterialPageRoute(builder: (_) => const SubscriptionScreen()));
}

/// Visas för båda direkt efter en ny koppling: en månad gratis, sedan
/// behöver en av er prenumerera, och ni bestämmer själva vem.
Future<void> showPairedSubscriptionInfo(BuildContext context) async {
  final s = await SubscriptionService.instance.refresh();
  if (s == null || !context.mounted) return;
  final now = DateTime.now().millisecondsSinceEpoch;
  if (s.isPaid(now)) return; // jag betalar redan: inget att säga
  final until = s.freeUntil;
  if (until <= now) return;
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('pair_sub_title')),
      content: Text(tr('pair_sub_text', {
        'date': fmtDate(until),
        'price': SubscriptionService.instance.price,
      })),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('ok'))),
        TextButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('sub_title'))),
      ],
    ),
  );
  if (go == true && context.mounted) openSubscriptionScreen(context);
}

/// Ruta på startsidan när gratisperioden snart slutar eller är slut.
Widget? subscriptionBanner(BuildContext context, SubStatus? s) {
  if (s == null) return null;
  final now = DateTime.now().millisecondsSinceEpoch;
  final soon = s.endingSoon(now);
  final String text;
  final bool red;
  if (s.anyUncovered) {
    text = tr('banner_none');
    red = true;
  } else if (soon != null) {
    text = tr('banner_soon', {'date': fmtDate(soon)});
    red = false;
  } else {
    return null;
  }
  return Card(
    color: red ? Colors.red.shade100 : Colors.amber.shade100,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(text, textAlign: TextAlign.center, style: const TextStyle(color: Colors.black)),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => openSubscriptionScreen(context),
            child: Text(tr('sub_title')),
          ),
        ],
      ),
    ),
  );
}

/// Dialog när ett tillfälle inte kan startas för att ingen i paret betalar.
Future<void> showNotCovered(BuildContext context, String name) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(tr('not_covered_title')),
      content: Text(tr('not_covered_text', {'name': name})),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(tr('sub_title'))),
      ],
    ),
  );
  if (go == true && context.mounted) openSubscriptionScreen(context);
}

class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({super.key});

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  final _service = SubscriptionService.instance;

  @override
  void initState() {
    super.initState();
    _service.message.value = null;
    _service.refresh();
    if (_service.available.value && !_service.hasProduct) {
      _service.loadProducts().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  String _statusText(SubStatus s, int now) {
    if (s.isPaid(now)) {
      return tr(s.autoRenew ? 'sub_paid_renew' : 'sub_paid_ends',
          {'date': fmtDate(s.paidUntil)});
    }
    if (s.freeUntil > now) return tr('sub_free', {'date': fmtDate(s.freeUntil)});
    return tr('sub_none');
  }

  String _coverText(PairCoverage p) => switch (p.by) {
        'me' => tr('cov_me'),
        'other' => tr('cov_other', {'name': p.otherName}),
        'free' => tr('cov_free', {'date': fmtDate(p.freeUntil)}),
        _ => tr('cov_none'),
      };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('sub_title'))),
      body: ValueListenableBuilder<SubStatus?>(
        valueListenable: _service.status,
        builder: (context, s, _) {
          final now = DateTime.now().millisecondsSinceEpoch;
          final price = _service.price;
          final paid = s?.isPaid(now) ?? false;
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (s != null) ...[
                Text(_statusText(s, now), style: const TextStyle(fontSize: 16)),
                const SizedBox(height: 16),
                if (s.pairs.isNotEmpty) ...[
                  Text(tr('sub_pairs_header'),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  for (final p in s.pairs)
                    ListTile(
                      dense: true,
                      leading: Icon(p.by == null ? Icons.error_outline : Icons.check_circle_outline,
                          color: p.by == null ? Colors.red : null),
                      title: Text(p.otherName),
                      subtitle: Text(_coverText(p)),
                    ),
                  const SizedBox(height: 8),
                ],
              ],
              if (defaultTargetPlatform == TargetPlatform.iOS) ...[
                Text(tr('sub_name'), style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
              ],
              Text(tr('sub_price', {'price': price})),
              const SizedBox(height: 24),
              if (!paid)
                ValueListenableBuilder<bool>(
                  valueListenable: _service.available,
                  builder: (context, available, _) {
                    if (!available) return Text(tr('sub_unavailable'));
                    return ValueListenableBuilder<bool>(
                      valueListenable: _service.busy,
                      builder: (context, busy, _) => FilledButton(
                        onPressed: busy ? null : _service.buy,
                        child: busy
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(strokeWidth: 2))
                            : Text(tr('sub_btn', {'price': price})),
                      ),
                    );
                  },
                ),
              ValueListenableBuilder<String?>(
                valueListenable: _service.message,
                builder: (context, msg, _) => msg == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(tr(msg), textAlign: TextAlign.center),
                      ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: openPlaySubscriptions,
                child: Text(tr('sub_manage')),
              ),
              const SizedBox(height: 24),
              Text(tr('sub_info'), style: const TextStyle(fontSize: 12)),
              if (defaultTargetPlatform == TargetPlatform.iOS) ...[
                const SizedBox(height: 16),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => _open(termsUrl),
                      child: Text(tr('sub_terms')),
                    ),
                    TextButton(
                      onPressed: () => _open(privacyUrl()),
                      child: Text(tr('sub_privacy')),
                    ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
