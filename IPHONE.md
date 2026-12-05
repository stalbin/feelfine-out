# FEEL/FINE OUT på iPhone

Appen byggs i **Codemagic** (Mac i molnet) från ett Git-repo och laddas upp till TestFlight, precis som FEEL/FINE. Ingen egen Mac behövs.

## Klart i koden
- iOS-projektet (`ios/`): bundle-id `frl.albinsson.feelfineonce`, visningsnamn FEEL/FINE OUT, 15 språk, iOS 15 eller senare.
- Ikon utan genomskinlighet (lila OUT-ikonen).
- Kameratext för QR-skanningen (`NSCameraUsageDescription`).
- Krypteringsfrågan besvarad (`ITSAppUsesNonExemptEncryption` = false).
- Behörigheter i `ios/Runner/Runner.entitlements`: push (`aps-environment`) och tidskänsliga notiser. Bakgrundsläge för push finns i `Info.plist`.
- Larmet på iPhone är en **tidskänslig notis**, som kommer fram även när Fokus är på. Den upprepas var tionde minut, precis som på Android. Appen frågar om notistillstånd vid ihopkopplingen.
- Prenumerationen köps via App Store, och introduktionserbjudandet med en gratis månad läggs på automatiskt. Länken går till App Stores prenumerationssida.
- Egna iPhone-texter på 15 språk (`lib/strings_ios.dart`): App Store i stället för Google Play, och notistillstånd i stället för Androids larmtillstånd.
- Servern skickar pushar som iPhone kan ta emot: tysta bakgrundspushar (`apns` i `push()` i `functions/index.js`). **Inte deployat ännu.**
- `codemagic.yaml`: arbetsflödet `ios-testflight`.

## Skillnader mot Android som inte går att bygga bort
- **Ljudlöst läge:** På Android hörs larmet genom ljudlöst läge, men det går inte på iPhone. Där kräver det Apples särskilda tillstånd för kritiska varningar (*Critical Alerts*), som man ansöker om hos Apple och som sällan beviljas för sådana här appar. Notisen syns och vibrerar ändå.
- **Inget helskärmslarm:** Larmet visas som notis, och larmskärmen öppnas när man trycker på den.
- **Tysta pushar är inte garanterade på iPhone:** iOS kan fördröja dem. Har användaren svept bort appen i appväxlaren kommer de inte fram alls förrän appen öppnas igen. För mottagaren betyder det att larmet kanske inte schemaläggs när den andra startar ett tillfälle. När appen öppnas hämtar den tillfället från servern och schemalägger larmet då. Se ”Kvar att bygga på servern” nedan.

## Det du gör (i den här ordningen)
1. **Apple Developer Program:** samma konto som för FEEL/FINE.
2. **Identifier:** developer.apple.com → Certificates, Identifiers & Profiles → Identifiers → +. Välj App ID med bundle-id `frl.albinsson.feelfineonce` och kryssa i:
   - *Push Notifications*
   - *In-App Purchase*
   - *Time Sensitive Notifications*
3. **App Store Connect → Appar → +:** ny app för iOS med namnet FEEL/FINE OUT och bundle-id `frl.albinsson.feelfineonce`. Skriv upp appens **Apple ID**, som är en siffra.
4. **Firebase Console → projektet feelfine-acf3d → Lägg till app → iOS:** bundle-id `frl.albinsson.feelfineonce`. Ge mig app-id:t (`1:967226356621:ios:…`) och API-nyckeln från `GoogleService-Info.plist`, så lägger jag in dem i `lib/firebase_options.dart`. Utan dem startar appen men kan inte koppla ihop.
5. **Push:** Har du redan laddat upp APNs-nyckeln (`.p8`) för FEEL/FINE i Firebase gäller den för hela utvecklarkontot. Ladda upp samma nyckel under den nya iOS-appen i Firebase Console → Projektinställningar → Cloud Messaging → Apple-appkonfiguration.
6. **Git-repo:** Codemagic bygger från ett Git-repo. OUT har inget repo än. Säg till om jag ska skapa ett privat repo, till exempel `stalbin/feelfine-out`, och pusha koden dit. Nycklar och lösenord följer inte med.
7. **Codemagic:** lägg till repot. API-nyckeln `FEELFINE_ASC` finns redan under Teams → Integrations och fungerar för båda apparna. Sätt `APP_STORE_APPLE_ID` i `codemagic.yaml`; ger du mig siffran gör jag det.
8. **Prenumerationen:** App Store Connect → appen → Prenumerationer:
   - grupp *FEEL/FINE OUT*
   - produkt-id `feelfine_once_yearly` (samma som i Google Play)
   - varaktighet 1 år
   - pris €0,99 eller €1, närmaste prisnivå
   - introduktionserbjudande *Gratis* i 1 månad för nya prenumeranter
9. Starta bygget i Codemagic. Appen hamnar i TestFlight. Installera TestFlight på iPhonen och prova.

## Kvar att bygga på servern (innan iPhone-appen släpps)
- **Deploya pushändringen** (`apns` i `push()`). Den påverkar inte Android.
- **Säkert larm även när pushen inte kommer fram:** Servern skickar en *synlig* push till mottagarens iPhone, både när tillfället startar och när tiden har gått ut utan incheckning. För det behövs en schemalagd kontroll, till exempel varje minut, och notistexter på 15 språk i servern. På Android behövs det inte.
- **Kontroll av köp från App Store:** `onceVerifySub` kan i dag bara kontrollera köp från Google Play. Den ska få kontrollera App Store-köp via App Store Server API och ta emot Apples aviseringar (App Store Server Notifications V2) om förnyelse och uppsägning. Det är samma arbete som i FEEL/FINE och kan delas.
- **Uppsägning vid radering:** Apple låter inte utvecklare säga upp en prenumeration. Appens text säger redan att man själv ska säga upp den i App Store. Servern ska bara låta bli att försöka.
- **Integritetspolicyn** nämner Google Play. Den behöver en mening om App Store.
- **Butikstexter och integritetsuppgifter** i App Store Connect. Texterna i `store/listing.py` kan återanvändas med App Store i stället för Google Play.
