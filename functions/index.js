// FEEL/FINE OUT – serverdel.
//
// Servern skickar ALDRIG mejl eller SMS. Den gör bara tre saker:
//  1. kopplar ihop två appar med en sexsiffrig kod,
//  2. vidarebefordrar push (FCM) mellan de två apparna (start, incheckning, avslut),
//  3. raderar gamla tillfällen (tid och telefonnummer) och gamla koder.
// Själva larmet schemaläggs lokalt i mottagarens telefon, så det går även om
// servern eller nätet inte svarar.
//
// Alla dokument skrivs bara av servern (klienten har ingen direkt åtkomst till
// Firestore), så projektets befintliga firestore.rules behöver inte ändras.

const { onCall, onRequest, HttpsError } = require("firebase-functions/v2/https");
const { onSchedule } = require("firebase-functions/v2/scheduler");
const { onMessagePublished } = require("firebase-functions/v2/pubsub");
const { getAuth } = require("firebase-admin/auth");
const { GoogleAuth } = require("google-auth-library");
const { initializeApp } = require("firebase-admin/app");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { getMessaging } = require("firebase-admin/messaging");
const crypto = require("crypto");

initializeApp();
const db = getFirestore();

const REGION = "europe-west1";
const MAX_PAIRS = 5;
const CODE_VALID_MS = 15 * 60 * 1000;
const MAX_SESSION_MS = 24 * 60 * 60 * 1000;
// Samma klockslag kan upprepas i högst 7 dagar i följd.
const MAX_DAYS = 7;
// Hur länge efter senaste incheckningstid ett tillfälle får finnas kvar.
const SESSION_KEEP_MS = 12 * 60 * 60 * 1000;

const devices = db.collection("once_devices");
const codes = db.collection("once_codes");
const pairs = db.collection("once_pairs");

const opts = { region: REGION };

// Demokod för App Review: en fast kod som alltid fungerar och kopplar ihop
// granskarens telefon med en låtsaspartner ("Demo (App Review)"). Partnern
// startar direkt ett tillfälle mot granskaren med incheckning om 3 minuter,
// så att hela flödet (ny koppling, tillfälle, larm) syns med en enda telefon.
// Granskaren kan också starta egna tillfällen mot partnern.
const DEMO_CODE = "424242";
const DEMO_UID = "demo-app-review";
const DEMO_NAME = "Demo (App Review)";
const DEMO_PHONE = "+1 555 0100";
const DEMO_DEADLINE_MS = 3 * 60 * 1000;

function requireUid(request) {
  const uid = request.auth && request.auth.uid;
  if (!uid) throw new HttpsError("unauthenticated", "not signed in");
  return uid;
}

function cleanName(v) {
  const s = String(v || "").trim().replace(/\s+/g, " ");
  if (!s || s.length > 40) throw new HttpsError("invalid-argument", "bad name");
  return s;
}

function cleanPhone(v) {
  const s = String(v || "").trim();
  if (!/^\+?[0-9 ()-]{5,20}$/.test(s)) throw new HttpsError("invalid-argument", "bad phone");
  return s;
}

async function pairCount(uid) {
  const snap = await pairs.where("members", "array-contains", uid).count().get();
  return snap.data().count;
}

async function getPairFor(uid, pairId) {
  if (typeof pairId !== "string" || !pairId) throw new HttpsError("invalid-argument", "pairId");
  const ref = pairs.doc(pairId);
  const snap = await ref.get();
  if (!snap.exists || !(snap.data().members || []).includes(uid)) {
    throw new HttpsError("not-found", "pair");
  }
  return { ref, data: snap.data() };
}

function otherOf(data, uid) {
  return data.members.find((m) => m !== uid);
}

// Skicka en data-push (utan synlig notis från FCM) till alla tokens för en användare.
// Appen visar själv notisen och schemalägger larmet.
async function push(uid, data) {
  const dev = await devices.doc(uid).get();
  const tokens = (dev.exists && dev.data().tokens) || [];
  if (!tokens.length) return 0;
  const strData = {};
  for (const [k, v] of Object.entries(data)) strData[k] = String(v);
  const res = await getMessaging().sendEachForMulticast({
    tokens,
    data: strData,
    android: { priority: "high", ttl: MAX_SESSION_MS },
    // iPhone: tyst bakgrundspush som väcker appen (ingen synlig notis från servern).
    apns: {
      headers: { "apns-push-type": "background", "apns-priority": "5" },
      payload: { aps: { "content-available": 1 } },
    },
  });
  const gone = [];
  res.responses.forEach((r, i) => {
    const code = r.error && r.error.code;
    if (code === "messaging/registration-token-not-registered" ||
        code === "messaging/invalid-registration-token") {
      gone.push(tokens[i]);
    }
  });
  if (gone.length) {
    await devices.doc(uid).set({ tokens: FieldValue.arrayRemove(...gone) }, { merge: true });
  }
  return res.successCount;
}

function pairView(id, data, uid) {
  const other = otherOf(data, uid);
  const s = data.session || null;
  return {
    pairId: id,
    otherUid: other,
    otherName: (data.names || {})[other] || "?",
    session: s ? {
      id: s.id,
      from: s.from === uid ? "me" : "other",
      deadline: s.deadline,
      more: s.more || [],
      phone: s.phone,
    } : null,
  };
}

// Appen registrerar namn, språk och push-token.
exports.onceRegister = onCall(opts, async (request) => {
  const uid = requireUid(request);
  const { name, token, lang } = request.data || {};
  const update = { updatedAt: FieldValue.serverTimestamp() };
  if (name !== undefined) update.name = cleanName(name);
  if (typeof lang === "string" && lang.length <= 8) update.lang = lang;
  if (typeof token === "string" && token.length < 4096) {
    update.tokens = FieldValue.arrayUnion(token);
  }
  await devices.doc(uid).set(update, { merge: true });
  // Håll namnet i kopplingarna aktuellt.
  if (update.name) {
    const snap = await pairs.where("members", "array-contains", uid).get();
    const batch = db.batch();
    snap.forEach((d) => batch.update(d.ref, { [`names.${uid}`]: update.name }));
    await batch.commit();
  }
  return { ok: true };
});

// Den som ska iväg visar en kod (QR + sex siffror).
exports.onceCreateCode = onCall(opts, async (request) => {
  const uid = requireUid(request);
  if (await pairCount(uid) >= MAX_PAIRS) throw new HttpsError("resource-exhausted", "max_pairs");
  const dev = await devices.doc(uid).get();
  const name = dev.exists && dev.data().name;
  if (!name) throw new HttpsError("failed-precondition", "no_name");
  // Ta bort gamla koder från samma användare.
  const old = await codes.where("uid", "==", uid).get();
  const batch = db.batch();
  old.forEach((d) => batch.delete(d.ref));
  await batch.commit();
  for (let i = 0; i < 10; i++) {
    const code = String(crypto.randomInt(0, 1000000)).padStart(6, "0");
    if (code === DEMO_CODE) continue;
    const ref = codes.doc(code);
    try {
      await ref.create({ uid, name, expiresAt: Date.now() + CODE_VALID_MS });
      return { code, expiresAt: Date.now() + CODE_VALID_MS };
    } catch (e) {
      // Koden finns redan – försök igen.
    }
  }
  throw new HttpsError("unavailable", "no_code");
});

// Mottagaren skannar eller skriver in koden.
exports.onceClaimCode = onCall(opts, async (request) => {
  const uid = requireUid(request);
  const code = String((request.data || {}).code || "").replace(/\D/g, "");
  if (code.length !== 6) throw new HttpsError("invalid-argument", "bad_code");
  const dev = await devices.doc(uid).get();
  const myName = dev.exists && dev.data().name;
  if (!myName) throw new HttpsError("failed-precondition", "no_name");
  if (code === DEMO_CODE) return claimDemo(uid, myName);

  const result = await db.runTransaction(async (tx) => {
    const cref = codes.doc(code);
    const c = await tx.get(cref);
    if (!c.exists || c.data().expiresAt < Date.now()) throw new HttpsError("not-found", "bad_code");
    const owner = c.data().uid;
    if (owner === uid) throw new HttpsError("invalid-argument", "own_code");
    const pairId = [owner, uid].sort().join("_");
    const pref = pairs.doc(pairId);
    const existing = await tx.get(pref);
    tx.delete(cref);
    if (!existing.exists) {
      tx.set(pref, {
        members: [owner, uid],
        names: { [owner]: c.data().name, [uid]: myName },
        createdAt: FieldValue.serverTimestamp(),
        session: null,
      });
    }
    return { pairId, owner, ownerName: c.data().name, isNew: !existing.exists };
  });

  if (result.isNew) {
    // Räkna efter transaktionen (count() kan inte köras i en transaktion).
    if (await pairCount(uid) > MAX_PAIRS || await pairCount(result.owner) > MAX_PAIRS) {
      await pairs.doc(result.pairId).delete();
      throw new HttpsError("resource-exhausted", "max_pairs");
    }
  }
  // Gratisperioden börjar vid ens första koppling (gäller båda).
  const now = Date.now();
  await Promise.all([ensureFreePeriod(uid, now), ensureFreePeriod(result.owner, now)]);
  await push(result.owner, { type: "paired", pairId: result.pairId, name: myName });
  return { pairId: result.pairId, otherUid: result.owner, otherName: result.ownerName };
});

async function claimDemo(uid, myName) {
  const pairId = [DEMO_UID, uid].sort().join("_");
  const pref = pairs.doc(pairId);
  const existing = await pref.get();
  if (!existing.exists && await pairCount(uid) >= MAX_PAIRS) {
    throw new HttpsError("resource-exhausted", "max_pairs");
  }
  const now = Date.now();
  const sessionId = crypto.randomUUID();
  const deadline = now + DEMO_DEADLINE_MS;
  await pref.set({
    members: [DEMO_UID, uid],
    names: { [DEMO_UID]: DEMO_NAME, [uid]: myName },
    createdAt: FieldValue.serverTimestamp(),
    demo: true,
    session: { id: sessionId, from: DEMO_UID, deadline, more: [], phone: DEMO_PHONE, startedAt: now },
  });
  await ensureFreePeriod(uid, now);
  await push(uid, {
    type: "start", pairId, sessionId, name: DEMO_NAME, deadline, phone: DEMO_PHONE, more: "",
  }).catch(() => {});
  return { pairId, otherUid: DEMO_UID, otherName: DEMO_NAME };
}

exports.onceListPairs = onCall(opts, async (request) => {
  const uid = requireUid(request);
  const snap = await pairs.where("members", "array-contains", uid).get();
  return { pairs: snap.docs.map((d) => pairView(d.id, d.data(), uid)) };
});

// Båda kan ta bort kopplingen.
exports.onceUnpair = onCall(opts, async (request) => {
  const uid = requireUid(request);
  const { ref, data } = await getPairFor(uid, (request.data || {}).pairId);
  await ref.delete();
  await push(otherOf(data, uid), { type: "unpaired", pairId: ref.id });
  return { ok: true };
});

// Starta ett tillfälle: välj en mottagare, senaste incheckningstid och ditt telefonnummer.
exports.onceStart = onCall(opts, async (request) => {
  const uid = requireUid(request);
  devices.doc(uid).set({ lastOpenAt: Date.now() }, { merge: true }).catch(() => {});
  const { pairId, deadline, deadlines, phone } = request.data || {};
  const { ref, data } = await getPairFor(uid, pairId);
  // "deadlines" = samma klockslag flera dagar i följd (räknat i telefonens tidszon).
  const list = (Array.isArray(deadlines) && deadlines.length ? deadlines : [deadline]).map(Number);
  const dl = list[0];
  const now = Date.now();
  if (!Number.isFinite(dl) || dl < now + 60 * 1000 || dl > now + MAX_SESSION_MS) {
    throw new HttpsError("invalid-argument", "bad_deadline");
  }
  if (list.length > MAX_DAYS) throw new HttpsError("invalid-argument", "bad_deadline");
  for (let i = 1; i < list.length; i++) {
    const gap = list[i] - list[i - 1];
    // Ett dygn, med marginal för sommar-/vintertid.
    if (!Number.isFinite(list[i]) || gap < 22 * 3600 * 1000 || gap > 26 * 3600 * 1000) {
      throw new HttpsError("invalid-argument", "bad_deadline");
    }
  }
  const more = list.slice(1);
  const isDemo = otherOf(data, uid) === DEMO_UID;
  if (!isDemo && data.session && data.session.from !== uid && data.session.deadline + SESSION_KEEP_MS > now) {
    throw new HttpsError("failed-precondition", "other_active");
  }
  if (!(await pairCoverage(data, uid, now)).ok) {
    throw new HttpsError("failed-precondition", "not_covered");
  }
  const ph = cleanPhone(phone);
  const sessionId = crypto.randomUUID();
  await ref.update({
    session: { id: sessionId, from: uid, deadline: dl, more, phone: ph, startedAt: now },
  });
  const myName = (data.names || {})[uid] || "?";
  const delivered = isDemo ? 1 : await push(otherOf(data, uid), {
    type: "start", pairId: ref.id, sessionId, name: myName, deadline: dl, phone: ph,
    more: more.join(","),
  });
  return { ok: true, sessionId, delivered };
});

// Avsluta: "ok" = incheckning, "cancel" = den som är ute avbryter,
// "resolved" = mottagaren har fått kontakt efter larm.
exports.onceEnd = onCall(opts, async (request) => {
  const uid = requireUid(request);
  const { pairId, reason } = request.data || {};
  if (!["ok", "cancel", "resolved"].includes(reason)) throw new HttpsError("invalid-argument", "reason");
  const { ref, data } = await getPairFor(uid, pairId);
  const s = data.session;
  if (!s) return { ok: true, already: true };
  if (reason === "resolved" ? s.from === uid : s.from !== uid) {
    throw new HttpsError("permission-denied", "wrong_side");
  }
  // Finns fler dagar går incheckning och "fått kontakt" vidare till nästa dag.
  // Avbryt stoppar alla dagar. Annars raderas tid och telefonnummer.
  const more = (s.more || []).filter((t) => t > Date.now());
  const next = reason !== "cancel" && more.length ? more[0] : null;
  await ref.update({ session: next ? { ...s, deadline: next, more: more.slice(1) } : null });
  const myName = (data.names || {})[uid] || "?";
  // Vid incheckning skickas klockslaget med, så att mottagaren ser om den kom tidigt.
  const extra = reason === "ok" ? { at: Date.now(), deadline: s.deadline } : {};
  if (next) extra.next = next;
  await push(otherOf(data, uid), { type: reason, pairId: ref.id, sessionId: s.id, name: myName, ...extra });
  return { ok: true, next };
});

// Städning: gamla tillfällen (med telefonnummer) och utgångna koder raderas.
exports.onceCleanup = onSchedule({ region: REGION, schedule: "every 3 hours" }, async () => {
  const now = Date.now();
  const old = await pairs.where("session.deadline", "<", now - SESSION_KEEP_MS).get();
  const expired = await codes.where("expiresAt", "<", now).get();
  const batch = db.batch();
  const moved = [];
  old.forEach((d) => {
    // Missad incheckning i en serie: gå vidare till nästa dag som inte har passerat.
    const s = d.data().session;
    const more = (s.more || []).filter((t) => t > now);
    if (more.length) {
      batch.update(d.ref, { session: { ...s, deadline: more[0], more: more.slice(1) } });
      moved.push({ data: d.data(), id: d.id, s, next: more[0] });
    } else {
      batch.update(d.ref, { session: null });
    }
  });
  expired.forEach((d) => batch.delete(d.ref));
  await batch.commit();
  for (const m of moved) {
    for (const u of m.data.members || []) {
      await push(u, { type: "next", pairId: m.id, sessionId: m.s.id, next: m.next }).catch(() => {});
    }
  }
});


// =====================================================================
// Prenumeration
//
// - Ingen betalningsinformation före den första kopplingen.
// - Gratisperioden (1 månad) börjar vid ens första koppling.
// - En koppling får starta tillfällen om NÅGON av de två har gratisperiod
//   eller en aktiv prenumeration. En prenumeration räcker alltså för paret,
//   och för alla prenumerantens kopplingar, åt båda hållen.
// - Prenumerationen sägs upp (1) av användaren i Google Play, (2) när man
//   tar bort sig helt i appen, och (3) när appen uppenbart har övergetts
//   (ingen användning på ett år och push går inte längre fram).
// Inga mejl: allt går som push och popup i appen.
// =====================================================================

const PACKAGE_NAME = "frl.albinsson.feelfineonce";
const SUB_ID = "feelfine_once_yearly";
const RTDN_TOPIC = "play-billing-once";
const DAY_MS = 24 * 60 * 60 * 1000;
const FREE_MONTHS = 1;
const REMIND_DAYS = 7;
const ABANDON_MS = 365 * DAY_MS;

const subTokens = db.collection("once_subTokens");

function addMonths(ms, n) {
  const d = new Date(ms);
  const day = d.getUTCDate();
  const r = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + n, 1,
      d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds()));
  const last = new Date(Date.UTC(r.getUTCFullYear(), r.getUTCMonth() + 1, 0)).getUTCDate();
  r.setUTCDate(Math.min(day, last));
  return r.getTime();
}

function paidUntil(dev) {
  const s = dev && dev.sub;
  if (!s || String(s.state || "").startsWith("SUBSCRIPTION_STATE_PENDING")) return 0;
  return Number(s.expiry) || 0;
}

function freeUntil(dev) {
  return Number(dev && dev.freeUntil) || 0;
}

async function ensureFreePeriod(uid, now) {
  const ref = devices.doc(uid);
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    if (snap.exists && snap.data().freeUntil) return;
    tx.set(ref, { freeStart: now, freeUntil: addMonths(now, FREE_MONTHS) }, { merge: true });
  });
}

async function devData(uid) {
  const s = await devices.doc(uid).get();
  return s.exists ? s.data() : {};
}

// Vem täcker kopplingen? "me", "other", "free" eller null.
async function pairCoverage(pairData, uid, now) {
  const other = otherOf(pairData, uid);
  const [me, ot] = await Promise.all([devData(uid), devData(other)]);
  let by = null;
  if (paidUntil(me) > now) by = "me";
  else if (paidUntil(ot) > now) by = "other";
  else if (freeUntil(me) > now || freeUntil(ot) > now) by = "free";
  return {
    ok: by !== null,
    by,
    freeUntil: Math.max(freeUntil(me), freeUntil(ot)),
    me, ot, other,
  };
}

// Status för appen: egen gratisperiod/prenumeration och varje kopplings täckning.
exports.onceSubStatus = onCall(opts, async (request) => {
  const uid = requireUid(request);
  const now = Date.now();
  await devices.doc(uid).set({ lastOpenAt: now }, { merge: true });
  const me = await devData(uid);
  const snap = await pairs.where("members", "array-contains", uid).get();
  const list = [];
  for (const d of snap.docs) {
    const c = await pairCoverage(d.data(), uid, now);
    list.push({
      pairId: d.id,
      otherName: (d.data().names || {})[c.other] || "?",
      by: c.by,
      freeUntil: c.freeUntil,
    });
  }
  const s = me.sub || {};
  return {
    freeUntil: freeUntil(me),
    paidUntil: paidUntil(me),
    autoRenew: !!s.autoRenew,
    pairs: list,
  };
});

// ---- Google Play Developer API (samma som i FEEL/FINE) ----
const playAuth = new GoogleAuth({ scopes: ["https://www.googleapis.com/auth/androidpublisher"] });

async function fetchPlaySubscription(token) {
  const client = await playAuth.getClient();
  const url =
    "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/" +
    `${PACKAGE_NAME}/purchases/subscriptionsv2/tokens/${encodeURIComponent(token)}`;
  const res = await client.request({ url });
  return res.data || {};
}

function subFromPlay(d, token, now) {
  let expiry = 0;
  let autoRenew = false;
  let productId = "";
  for (const it of Array.isArray(d.lineItems) ? d.lineItems : []) {
    const e = Date.parse(it.expiryTime || "") || 0;
    if (e >= expiry) {
      expiry = e;
      autoRenew = !!(it.autoRenewingPlan && it.autoRenewingPlan.autoRenewEnabled);
      productId = it.productId || "";
    }
  }
  return { token, state: d.subscriptionState || "", expiry, autoRenew, productId, checkedAt: now };
}

function tokenKey(token) {
  return crypto.createHash("sha256").update(token).digest("hex");
}

// Hämtar köpet från Google Play och sparar det på rätt användare.
async function syncPurchase(token, expectUid, now) {
  const d = await fetchPlaySubscription(token);
  const sub = subFromPlay(d, token, now);
  if (sub.productId && sub.productId !== SUB_ID) throw new Error("wrong-product");
  const owner = d.externalAccountIdentifiers && d.externalAccountIdentifiers.obfuscatedExternalAccountId;
  const keyRef = subTokens.doc(tokenKey(token));
  let uid = expectUid || owner || null;
  if (!uid) {
    const k = await keyRef.get();
    if (k.exists) uid = k.data().uid;
  }
  if (!uid) return { uid: null, isNew: false };
  const ref = devices.doc(uid);
  let isNew = false;
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const k = await tx.get(keyRef);
    const old = snap.exists ? snap.data().sub : null;
    isNew = !old || paidUntil({ sub: old }) <= now;
    if (!old || old.token === token || sub.expiry >= (old.expiry || 0)) {
      tx.set(ref, { sub }, { merge: true });
    }
    // Ny installation (nytt anonymt id) med samma Google-konto: köpet flyttas hit.
    tx.set(keyRef, { uid, updatedAt: now }, { merge: true });
    if (k.exists && k.data().uid !== uid) {
      tx.set(devices.doc(k.data().uid), { sub: FieldValue.delete() }, { merge: true });
    }
  });
  return { uid, isNew: isNew && paidUntil({ sub }) > now };
}

// ---- App Store (iPhone): samma kontroll som i FEEL/FINE (functions/appstore.js) ----
const appstore = require("./appstore");

// Kontrollerar en App Store-transaktion (JWS från StoreKit 2 eller från Apples avisering) och sparar den.
// Ny installation (nytt anonymt id) med samma Apple-ID: köpet flyttas hit, som för Google Play.
async function syncApplePurchase(jws, expectUid, now, renewal) {
  const t = appstore.verifyJws(jws);
  if (t.bundleId !== PACKAGE_NAME) throw new HttpsError("invalid-argument", "wrong-app");
  if (t.productId !== SUB_ID) throw new HttpsError("invalid-argument", "wrong-product");
  const orig = String(t.originalTransactionId || "");
  if (!orig) throw new HttpsError("invalid-argument", "no-transaction");
  const keyRef = subTokens.doc(tokenKey("apple:" + orig));
  let uid = expectUid || null;
  if (!uid) {
    const k = await keyRef.get();
    if (k.exists) uid = k.data().uid;
  }
  if (!uid) return { uid: null, isNew: false };
  const ref = devices.doc(uid);
  let isNew = false;
  let sub = null;
  await db.runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const k = await tx.get(keyRef);
    const old = snap.exists ? snap.data().sub : null;
    sub = appstore.subFromApple(t, renewal, old, now);
    sub.signedAt = Number(t.signedDate) || now;
    isNew = !old || paidUntil({ sub: old }) <= now;
    const same = old && old.store === "app_store" && old.token === sub.token;
    if (!old || (same ? sub.signedAt >= (old.signedAt || 0) : sub.expiry >= (old.expiry || 0))) {
      tx.set(ref, { sub }, { merge: true });
    }
    tx.set(keyRef, { uid, updatedAt: now, store: "app_store" }, { merge: true });
    if (k.exists && k.data().uid !== uid) {
      tx.set(devices.doc(k.data().uid), { sub: FieldValue.delete() }, { merge: true });
    }
  });
  return { uid, isNew: isNew && paidUntil({ sub }) > now };
}

// Aviseringar från App Store (App Store Server Notifications V2). Adressen läggs in i App Store Connect.
exports.onceAppStoreNotification = onRequest({ region: REGION }, async (req, res) => {
  if (req.method !== "POST") {
    res.status(405).send("POST only");
    return;
  }
  let n;
  try {
    n = appstore.verifyJws(req.body && req.body.signedPayload);
  } catch (err) {
    console.error("onceAppStoreNotification: bad payload", err.message || err);
    res.status(400).send("bad payload");
    return;
  }
  const d = n.data || {};
  if (n.notificationType === "TEST") {
    console.log("App Store test notification received", d.environment);
    res.status(200).send("ok");
    return;
  }
  if (d.bundleId && d.bundleId !== PACKAGE_NAME) {
    res.status(200).send("other app");
    return;
  }
  try {
    const renewal = d.signedRenewalInfo ? appstore.verifyJws(d.signedRenewalInfo) : null;
    if (d.signedTransactionInfo) {
      const r = await syncApplePurchase(d.signedTransactionInfo, null, Date.now(), renewal);
      if (r.uid && r.isNew) await tellPartnersSubscribed(r.uid);
    }
    res.status(200).send("ok");
  } catch (err) {
    console.error("onceAppStoreNotification failed", n.notificationType, err.message || err);
    res.status(500).send("error");
  }
});

// Berätta för kopplingarna att någon har börjat prenumerera.
async function tellPartnersSubscribed(uid) {
  const me = await devData(uid);
  const snap = await pairs.where("members", "array-contains", uid).get();
  for (const d of snap.docs) {
    await push(otherOf(d.data(), uid), { type: "sub", pairId: d.id, name: me.name || "?" });
  }
}

exports.onceVerifySub = onCall(opts, async (request) => {
  const uid = requireUid(request);
  const token = request.data && request.data.token;
  const apple = request.data && request.data.store === "app_store";
  if (typeof token !== "string" || token.length < 10 || token.length > (apple ? 16384 : 4096)) {
    throw new HttpsError("invalid-argument", "token");
  }
  let r;
  try {
    r = apple ? await syncApplePurchase(token, uid, Date.now(), null) : await syncPurchase(token, uid, Date.now());
  } catch (err) {
    console.error("onceVerifySub failed for", uid, apple ? "(App Store)" : "(Play)", err.message || err);
    if (err instanceof HttpsError) throw err;
    throw new HttpsError(apple ? "invalid-argument" : "unavailable", apple ? "app-store" : "play-api");
  }
  if (r.isNew) await tellPartnersSubscribed(uid);
  return { ok: true };
});

// Realtidsnotiser från Google Play (förnyelse, uppsägning ...).
exports.oncePlayNotification = onMessagePublished({ topic: RTDN_TOPIC, region: REGION }, async (event) => {
  const msg = event.data && event.data.message && event.data.message.json;
  if (!msg || msg.testNotification) {
    console.log("Play test notification received");
    return;
  }
  if (msg.packageName !== PACKAGE_NAME) return;
  const n = msg.subscriptionNotification;
  if (!n || !n.purchaseToken) return;
  try {
    const r = await syncPurchase(n.purchaseToken, null, Date.now());
    if (r.uid && r.isNew) await tellPartnersSubscribed(r.uid);
  } catch (err) {
    console.error("oncePlayNotification failed", n.notificationType, err.message || err);
  }
});

// Säger upp prenumerationen i Google Play. Den betalda tiden gäller ut.
async function cancelPlaySubscription(dev, uid) {
  const s = dev && dev.sub;
  if (!s || !s.token || !s.autoRenew || !s.expiry || s.expiry <= Date.now()) return false;
  // En prenumeration i App Store kan bara användaren själv säga upp.
  if (s.store === "app_store") return false;
  try {
    const client = await playAuth.getClient();
    await client.request({
      method: "POST",
      url:
        "https://androidpublisher.googleapis.com/androidpublisher/v3/applications/" +
        `${PACKAGE_NAME}/purchases/subscriptions/${SUB_ID}/tokens/${encodeURIComponent(s.token)}:cancel`,
    });
    console.log("Cancelled Play subscription for", uid);
    return true;
  } catch (err) {
    console.error("Could not cancel Play subscription for", uid, err.message || err);
    return false;
  }
}

// Tar bort en användare helt: säger upp prenumerationen, tar bort
// kopplingarna (den andra telefonen får veta det) och raderar allt.
async function deleteUser(uid) {
  const dev = await devData(uid);
  await cancelPlaySubscription(dev, uid);
  const snap = await pairs.where("members", "array-contains", uid).get();
  for (const d of snap.docs) {
    await d.ref.delete();
    await push(otherOf(d.data(), uid), { type: "unpaired", pairId: d.id }).catch(() => {});
  }
  const cs = await codes.where("uid", "==", uid).get();
  const batch = db.batch();
  cs.forEach((c) => batch.delete(c.ref));
  batch.delete(devices.doc(uid));
  await batch.commit();
  await getAuth().deleteUser(uid).catch(() => {});
  console.log("Deleted once user", uid);
}

// (2) "Ta bort mig helt" i appen.
exports.onceDeleteMe = onCall(opts, async (request) => {
  const uid = requireUid(request);
  await deleteUser(uid);
  return { ok: true };
});

function lastUse(dev) {
  const t = (v) => (v && typeof v.toMillis === "function" ? v.toMillis() : Number(v) || 0);
  return Math.max(t(dev.lastOpenAt), t(dev.updatedAt), t(dev.freeStart));
}

// Påminnelser en gång om dagen: gratisperioden slutar snart / är slut,
// och prenumerationen förnyas snart.
exports.onceSubDaily = onSchedule({ region: REGION, schedule: "every day 10:00", timeZone: "Europe/Stockholm" }, async () => {
  const now = Date.now();
  const soon = await devices.where("freeUntil", ">", now).where("freeUntil", "<=", now + REMIND_DAYS * DAY_MS).get();
  for (const d of soon.docs) {
    const dev = d.data();
    if (paidUntil(dev) > now || (dev.subPush || {}).end7) continue;
    // Bara kopplingar som inte täcks av något annat efter gratisperioden.
    const ps = await pairs.where("members", "array-contains", d.id).get();
    for (const p of ps.docs) {
      const other = otherOf(p.data(), d.id);
      const ot = await devData(other);
      if (paidUntil(ot) > dev.freeUntil || freeUntil(ot) > dev.freeUntil) continue;
      await push(d.id, { type: "sub_remind", date: dev.freeUntil });
      await push(other, { type: "sub_remind", date: dev.freeUntil });
    }
    await d.ref.set({ subPush: { end7: true } }, { merge: true });
  }
  const ended = await devices.where("freeUntil", "<=", now).where("freeUntil", ">", now - 3 * DAY_MS).get();
  for (const d of ended.docs) {
    const dev = d.data();
    if (paidUntil(dev) > now || (dev.subPush || {}).ended) continue;
    const ps = await pairs.where("members", "array-contains", d.id).get();
    let uncovered = false;
    for (const p of ps.docs) {
      if (!(await pairCoverage(p.data(), d.id, now)).ok) uncovered = true;
    }
    if (uncovered) await push(d.id, { type: "sub_ended" });
    await d.ref.set({ subPush: { ended: true } }, { merge: true });
  }
  const renew = await devices.where("sub.expiry", ">", now).where("sub.expiry", "<=", now + REMIND_DAYS * DAY_MS).get();
  for (const d of renew.docs) {
    const dev = d.data();
    if (!dev.sub.autoRenew || (dev.subPush || {}).renew === dev.sub.expiry) continue;
    await push(d.id, { type: "sub_renew", date: dev.sub.expiry });
    await d.ref.set({ subPush: { renew: dev.sub.expiry } }, { merge: true });
  }
});

// (3) Övergivna appar, en gång i veckan: ingen användning på ett år.
// En tyst push visar om appen finns kvar (FCM svarar "not registered"
// när appen är borttagen, och push() tar då bort token). Finns inga
// tokens kvar säger vi upp prenumerationen och tar bort användaren.
exports.onceAbandoned = onSchedule({ region: REGION, schedule: "every monday 04:00", timeZone: "Europe/Stockholm" }, async () => {
  const now = Date.now();
  const snap = await devices.get();
  for (const d of snap.docs) {
    const dev = d.data();
    if (d.id === DEMO_UID || lastUse(dev) > now - ABANDON_MS) continue;
    await push(d.id, { type: "ping" }).catch(() => {});
    const after = await devData(d.id);
    if (!(after.tokens || []).length) await deleteUser(d.id);
  }
});
