// App Store (iPhone): kontroll av köp och av Apples serveraviseringar (App Store Server Notifications V2).
//
// Appen skickar transaktionen som StoreKit 2 lämnar ut (en JWS, signerad av Apple). Signaturen och
// certifikatkedjan kontrolleras här mot Apples rotcertifikat (certs/AppleRootCA-G3.cer, hämtat från
// https://www.apple.com/certificateauthority/), så det behövs ingen nyckel eller hemlighet. Förnyelser,
// uppsägningar och återbetalningar kommer som aviseringar till funktionen appStoreNotification, vars adress
// läggs in i App Store Connect (App Information → App Store Server Notifications, version 2).
const crypto = require("crypto");
const fs = require("fs");
const path = require("path");

const ROOT = new crypto.X509Certificate(fs.readFileSync(path.join(__dirname, "certs", "AppleRootCA-G3.cer")));
// Apples tillägg som märker certifikaten för App Store-signaturer (samma kontroll som Apples eget bibliotek gör).
const LEAF_OID = "1.2.840.113635.100.6.11.1";
const INTERMEDIATE_OID = "1.2.840.113635.100.6.2.1";

function b64url(s) {
  return Buffer.from(s.replace(/-/g, "+").replace(/_/g, "/"), "base64");
}

// Om certifikatet har tillägget med den angivna OID:en (kodad i DER).
function hasOid(cert, oid) {
  const parts = oid.split(".").map(Number);
  const bytes = [parts[0] * 40 + parts[1]];
  for (const n of parts.slice(2)) {
    const enc = [n & 0x7f];
    for (let v = n >>> 7; v > 0; v >>>= 7) enc.unshift((v & 0x7f) | 0x80);
    bytes.push(...enc);
  }
  const needle = Buffer.from([0x06, bytes.length, ...bytes]);
  return cert.raw.includes(needle);
}

// Kontrollerar en JWS från Apple och returnerar innehållet. Kastar ett fel om något inte stämmer.
// root kan bytas ut i testerna.
function verifyJws(jws, root = ROOT, now = Date.now()) {
  if (typeof jws !== "string") throw new Error("jws-type");
  const parts = jws.split(".");
  if (parts.length !== 3) throw new Error("jws-format");
  const header = JSON.parse(b64url(parts[0]).toString("utf8"));
  if (header.alg !== "ES256" || !Array.isArray(header.x5c) || header.x5c.length < 3) throw new Error("jws-header");
  const chain = header.x5c.slice(0, 3).map((c) => new crypto.X509Certificate(Buffer.from(c, "base64")));
  const [leaf, intermediate, top] = chain;
  // Kedjans översta certifikat ska vara Apples rotcertifikat, och varje länk signerad av nästa.
  if (!top.raw.equals(root.raw)) throw new Error("jws-root");
  if (!leaf.verify(intermediate.publicKey) || !intermediate.verify(root.publicKey)) throw new Error("jws-chain");
  if (!intermediate.ca) throw new Error("jws-intermediate-ca");
  if (root === ROOT && (!hasOid(leaf, LEAF_OID) || !hasOid(intermediate, INTERMEDIATE_OID))) throw new Error("jws-oid");
  const payload = JSON.parse(b64url(parts[1]).toString("utf8"));
  // Certifikaten ska ha gällt när Apple signerade (signedDate), annars nu.
  const at = new Date(payload.signedDate || now);
  for (const c of chain) {
    if (at < new Date(c.validFrom) || at > new Date(c.validTo)) throw new Error("jws-expired-cert");
  }
  const ok = crypto.verify(
    "sha256",
    Buffer.from(parts[0] + "." + parts[1]),
    { key: leaf.publicKey, dsaEncoding: "ieee-p1363" },
    b64url(parts[2])
  );
  if (!ok) throw new Error("jws-signature");
  return payload;
}

// Prenumerationsposten (users/{uid}.sub) för ett App Store-köp, i samma form som för Google Play.
// renewal är Apples förnyelseinfo (från en avisering) om den finns; old är den sparade posten.
function subFromApple(tx, renewal, old, now) {
  const expiry = Number(tx.expiresDate) || 0;
  const revoked = !!tx.revocationDate;
  let autoRenew;
  if (renewal && renewal.autoRenewStatus !== undefined) autoRenew = renewal.autoRenewStatus === 1;
  else if (old && old.store === "app_store" && old.token === String(tx.originalTransactionId)) autoRenew = !!old.autoRenew;
  else autoRenew = true;
  const price = tx.price && tx.currency ? { currency: tx.currency, amount: Number(tx.price) / 1000 } : null;
  return {
    store: "app_store",
    token: String(tx.originalTransactionId),
    transactionId: String(tx.transactionId || ""),
    environment: tx.environment || "",
    state: revoked ? "APPLE_REVOKED" : expiry > now ? "APPLE_ACTIVE" : "APPLE_EXPIRED",
    expiry: revoked ? 0 : expiry,
    autoRenew: revoked ? false : autoRenew,
    productId: tx.productId || "",
    price,
    checkedAt: now,
  };
}

module.exports = { verifyJws, subFromApple, hasOid };
