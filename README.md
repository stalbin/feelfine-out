# FEEL/FINE OUT (första försöket)

En variant av FEEL/FINE för **ett enskilt tillfälle**, till exempel tonåringen som är ute en kväll
eller maken som kör hem sent. Två appar pratar med varandra, och mottagarens app larmar själv.
Servern skickar inga SMS eller mejl, och appen delar ingen plats.

Paketnamn (beslutat och registrerat i Firebase 2026-12-03): `frl.albinsson.feelfineonce`.
Appnamn: **FEEL/FINE OUT** (hette först ONCE). Paketnamnet är kvar som `frl.albinsson.feelfineonce` och syns inte för användarna.

## Så fungerar det

1. **Ihopkoppling (en gång per par).** Den som ska iväg trycker *Kopplingar → Visa min kod*
   (QR-kod och sex siffror, gäller i 15 minuter). Mottagaren trycker *Skanna en kod*
   (eller skriver in siffrorna). Kopplingen sparas i båda apparna och gäller åt båda hållen.
   Högst 5 kopplingar. Båda kan ta bort kopplingen. Efter ihopkopplingen ber appen om
   tillstånd för notiser, exakta larm och helskärmslarm.
2. **Starta ett tillfälle.** Välj en mottagare, senaste incheckningstid och ditt
   telefonnummer. Mottagaren får direkt en push och en notis: "Erik är ute till kl. 22:00.
   Ha telefonen på."
3. **Incheckning.** Ett tryck på *Allt är bra*. Mottagaren får "Erik har checkat in",
   larmet tas bort och tillfället avslutas.
4. **Larm.** När push med tiden kommer, schemalägger mottagarens app larmet **lokalt**
   (exakt larm i läget `alarmClock`). Därför går larmet även om den som är ute har död
   telefon eller om mottagaren saknar nät. Larmet:
   - spelas med larmljudet, som hörs även på ljudlöst,
   - visas i helskärm på låst skärm,
   - låter tills notisen öppnas,
   - kommer igen var 10:e minut i 3 timmar tills någon reagerar.
5. **Larmskärm.** "Erik har inte checkat in. Kontakta Erik för att höra att allt är bra."
   Den har tre knappar:
   - *Ring* öppnar telefonappen med numret (`tel:`).
   - *Skicka SMS* öppnar SMS-appen med en färdig text (`sms:`). Appen skickar aldrig själv
     och ber inte om `SEND_SMS`.
   - *Jag har fått kontakt, allt är bra* stänger larmet och avslutar tillfället.

   Under knapparna står att man kan kontakta någon i närheten eller ringa 112.
6. **Efter tillfället** raderas tid, incheckning och telefonnummer i båda telefonerna och på
   servern. Kopplingen finns kvar. Servern raderar dessutom tillfällen 12 timmar efter
   senaste incheckningstid.

Den som är ute får också en egen påminnelse en kvart före tiden och när tiden är inne.

## Vad som är gjort

- Flutter-app för Android i `lib/`:
  - `main.dart`: start, namn första gången, startsida, inställningar
  - `pairing.dart`: kopplingar, visa kod (QR), skanna kod
  - `start_screen.dart`: starta ett tillfälle
  - `alarm_screen.dart`: larmskärmen
  - `alarms.dart`: lokala notiser och larm (flutter_local_notifications)
  - `logic.dart`: anrop till Cloud Functions, push (även i bakgrunden), synk med servern
  - `store.dart`: lokal lagring i telefonen
  - `strings.dart`: texter på svenska och engelska, och språkval som i FEEL/FINE
  - `strings_more.dart`: 13 AI-översatta språk (samma som FEEL/FINE), med AI-not i inställningarna
  - `theme.dart`: lila tema och titeln med brandgult snedstreck
- Serverdel i `functions/index.js`. Den har en egen codebase, `once`, och alla funktioner
  heter `once…` så att de inte krockar med FEEL/FINE:s funktioner.
- Ikon: `tool/make_icons.py` färgar om FEEL/FINE-ikonen. Grönt blir lila, bakgrunden blir
  mörklila (`#380E6B`) och snedstrecket behåller sin brandgula färg. Ikonerna genereras med
  `dart run flutter_launcher_icons`.
- Inloggningen är anonym (Firebase Auth): inget konto, ingen e-post och inget lösenord.
- Appen läser och skriver **inte** direkt i Firestore. Allt går via funktionerna, så
  projektets `firestore.rules` (FEEL/FINE:s) behöver inte ändras.
- Appen bygger utan Firebase-konfiguration. Den visar då bara "Firebase är inte
  konfigurerat". `google-services`-pluginet används bara om filen
  `android/app/google-services.json` finns.

## Firebase-steg

**Status 2026-12-03: alla steg nedan är gjorda.** Appen är registrerad (via `flutterfire configure`),
anonym inloggning är påslagen och codebase `once` är driftsatt (8 funktioner i `europe-west1`).

**Beslutat (2026-12-03): samma Firebase-projekt som FEEL/FINE (`feelfine-acf3d`).**
Projektet har redan Blaze-planen och Cloud Functions i `europe-west1`. Den nya serverdelen
använder egna samlingar (`once_devices`, `once_codes`, `once_pairs`) och en egen codebase
(`once`). `.firebaserc` pekar på projektet.

1. Firebase Console → projektet → *Lägg till app* → Android, med paketnamnet
   `frl.albinsson.feelfineonce`.
2. Lägg gärna till SHA-1 för nyckeln. Det behövs inte strikt för push (FCM).
3. Kör i `~/feelfine-once`:
   ```bash
   flutterfire configure --project=feelfine-acf3d --platforms=android --android-package-name=frl.albinsson.feelfineonce
   ```
   Det skriver om `lib/firebase_options.dart` och skapar `android/app/google-services.json`.
   Appen märker själv när konfigurationen finns. Du kan också ladda ner
   `google-services.json` manuellt och fylla i `firebase_options.dart` för hand.
4. *Authentication → Sign-in method*: slå på **Anonym** inloggning. FEEL/FINE påverkas
   inte, eftersom den behandlar anonyma användare som utloggade.
5. Driftsätt serverdelen. Kommandot påverkar bara codebase `once`:
   ```bash
   cd ~/feelfine-once/functions && npm install && cd .. && firebase deploy --only functions:once --project feelfine-acf3d
   ```
   Driftsätt **inte** Firestore-regler härifrån.

## Prenumeration

Prenumerationen kostar €1 per år, och den första månaden är gratis. Den gäller per par.

- Före den första kopplingen visas inget om betalning.
- När två telefoner kopplas ihop får båda en popup. Den säger att det är gratis till ett visst
  datum och att en av dem sedan behöver prenumerera. De bestämmer själva vem.
- En prenumeration täcker alla kopplingar för den som betalar, åt båda hållen. Servern
  räknar ut det per par i `pairCoverage`.
- Den som inte har täckning kan inte starta nya tillfällen. Larm som redan är igång fungerar
  som vanligt.
- Ungefär 7 dagar före gratisperiodens slut visas en banderoll på hemskärmen och båda får en
  push.
- Uppsägning:
  1. Inställningar → Prenumeration visar text om hur man säger upp och har knappen
     "Hantera eller säg upp i Google Play".
  2. "Ta bort mig helt" säger upp prenumerationen via Play Developer API. Den tar också bort
     alla kopplingar, i båda telefonerna, och allt på servern.
  3. Överger man appen (ett år utan användning och inga levande FCM-token) säger
     `onceAbandoned` upp prenumerationen och tar bort användaren. Funktionen körs varje vecka.

Serverfunktioner: `onceSubStatus`, `onceVerifySub`, `onceDeleteMe`, `oncePlayNotification`
(RTDN), `onceSubDaily` och `onceAbandoned`.

### Steg i Play Console (görs av dig)

1. Skapa appen `frl.albinsson.feelfineonce` och ladda upp en AAB som har signerats med en
   egen uppladdningsnyckel till intern testning. Det krävs innan prenumerationer kan skapas.
2. Gå till Tjäna pengar → Prenumerationer och skapa produkt-id `feelfine_once_yearly`.
   - Basplan `yearly`: förnyas automatiskt, 1 år, €1 (låt Play räkna om till andra valutor).
   - Erbjudande `freemonth`: 1 månads gratis provperiod, för nya kunder.
3. Gå till Tjäna pengar → Inställningar och ange följande ämne för realtidsaviseringar:
   `projects/feelfine-acf3d/topics/play-billing-once`
   - Skapa ämnet i Google Cloud (Pub/Sub) om det inte finns.
   - Ge `google-play-developer-notifications@system.gserviceaccount.com` rollen
     *Pub/Sub Publisher* på ämnet.
4. Gå till Användare och behörigheter och bjud in
   `967226356621-compute@developer.gserviceaccount.com`. Ge kontot behörighet att se
   ekonomiska data och hantera beställningar och prenumerationer för OUT-appen.
5. Under Datasäkerhet anger du att köphistorik samlas in.
6. Under Licenstestning lägger du till testkonton, så kan du köpa utan att betala.

Tills produkten finns i Play visar köpknappen "Google Play är inte tillgängligt just nu".
Gratisperioden och täckningen fungerar ändå.

## Intern testning i Google Play

AAB:n byggs med `flutter build appbundle --release`. Den signeras med uppladdningsnyckeln i
`android/key.properties`, som är samma nyckel som FEEL/FINE använder. Höj `version:` i
`pubspec.yaml` (talet efter `+`) inför varje ny uppladdning.

1. Gå till Play Console → Skapa app.
   - Namn: FEEL/FINE OUT.
   - Standardspråk: svenska.
   - Typ: app, gratis. Prenumerationen är ett köp i appen.
2. Gå till Testa och släpp → Testning → Intern testning och skapa en version.
   - Låt Google hantera appsigneringen (Play App Signing).
   - Ladda upp `feelfine-out-1.0.0-1.aab`.
3. Lägg till testare (e-postlista) och skicka länken till dem. Ni måste avinstallera den
   gamla appen först, eftersom den är signerad med debug-nyckeln.
4. Fyll i App-innehåll i den mån Play kräver det för intern testning:
   - integritetspolicy: https://feelfine-out.web.app/privacy-sv.html (engelska: privacy.html),
   - datasäkerhet: enhets-id/FCM-token, namn, telefonnummer och köphistorik; ingen plats,
   - målgrupp,
   - behörigheter: exakta larm och helskärmsnotiser, med motiveringen "larm".
5. Gör sedan prenumerationsstegen ovan. Appen använder bara anonym inloggning och FCM, så
   Firebase behöver inga SHA-fingeravtryck.

## Bygga

```bash
cd ~/feelfine-once && JAVA_HOME=/usr/lib/jvm/java-17-openjdk-amd64 flutter build apk --debug
```

APK:n hamnar i `build/app/outputs/flutter-apk/`. Ingen egen uppladdningsnyckel är vald ännu.
Release-byggen signeras därför med debug-nyckeln och kan inte laddas upp till Google Play.

## Vad som återstår

- Appnamnet kan ändras senare i `AndroidManifest.xml` och `lib/strings.dart`.
- Egen uppladdningsnyckel för Google Play (`android/key.properties`), som i FEEL/FINE.
- Testa på riktiga telefoner:
  - push när appen ligger i bakgrunden,
  - larm på ljudlöst,
  - helskärm på låst skärm,
  - Honors batterisparläge. Appen kan behöva undantas från batterioptimering; en guide i
    appen kan vara värd att lägga till.
- "Stör ej": larmljudet går normalt igenom om larm är tillåtna i Stör ej. För att vara helt
  säker behövs `ACCESS_NOTIFICATION_POLICY` och en notiskanal med `bypassDnd`.
- Deklaration i Google Play för exakta larm (`SCHEDULE_EXACT_ALARM`) och helskärmsnotiser
  (`USE_FULL_SCREEN_INTENT`). Larmappar är ett godkänt användningsområde.
- Larmtexten använder namnet i stället för "henne/honom", så att appen inte behöver gissa kön.
- Är mottagarens telefon avstängd när tillfället startar, får den tiden först när den slås på.
  FCM sparar meddelandet i 24 timmar, och appen synkar när den öppnas. Den som startar får
  besked om att telefonen inte gick att nå.
- Checkar den som är ute in utan nät, visas ett fel och incheckningen räknas inte. Hen får
  försöka igen. Annars skulle appen visa att allt är klart fast mottagarens larm ändå går.
- Inga automatiska tester ännu.

## iPhone
Se [IPHONE.md](IPHONE.md): Codemagic, TestFlight, vad som är klart och vad du gör.
