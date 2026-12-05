import 'dart:ui' show PlatformDispatcher;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, TargetPlatform;
import 'strings_ios.dart';
import 'strings_more.dart';
import 'strings_sub.dart';

const appName = 'FEEL/FINE OUT';

// Samma 15 språk och samma språkval som i FEEL/FINE.
// Svenska och engelska finns här; övriga (AI-översatta) i strings_more.dart.
const supportedLangs = ['en', 'fr', 'es', 'de', 'pl', 'sv', 'da', 'no', 'fi', 'pt', 'it', 'uk', 'ja', 'zh', 'zh-TW'];
const langNames = {
  'en': 'English',
  'fr': 'Français',
  'es': 'Español',
  'de': 'Deutsch',
  'pl': 'Polski',
  'sv': 'Svenska',
  'da': 'Dansk',
  'no': 'Norsk',
  'fi': 'Suomi',
  'pt': 'Português',
  'it': 'Italiano',
  'uk': 'Українська',
  'ja': '日本語',
  'zh': '简体中文',
  'zh-TW': '繁體中文',
};

String detectLang() {
  final loc = PlatformDispatcher.instance.locale;
  var code = loc.languageCode;
  if (code == 'nb' || code == 'nn') code = 'no';
  if (code == 'zh') {
    final trad = loc.scriptCode == 'Hant' ||
        loc.countryCode == 'TW' ||
        loc.countryCode == 'HK' ||
        loc.countryCode == 'MO';
    code = trad ? 'zh-TW' : 'zh';
  }
  return supportedLangs.contains(code) ? code : 'en';
}

Locale localeFor(String c) {
  if (c == 'zh-TW') {
    return const Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW');
  }
  if (c == 'zh') {
    return const Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hans', countryCode: 'CN');
  }
  return Locale(c);
}

final ValueNotifier<String> appLang = ValueNotifier<String>(detectLang());

String tr(String key, [Map<String, String> args = const {}]) {
  final l = appLang.value;
  // På iPhone: App Store i stället för Google Play, och iPhones notistillstånd.
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  final String? iosText = ios ? (iosStrings[l]?[key] ?? iosStrings['en']?[key]) : null;
  var s = iosText ??
      subStrings[l]?[key] ??
      strings[l]?[key] ??
      moreStrings[l]?[key] ??
      subStrings['en']?[key] ??
      strings['en']![key] ??
      key;
  args.forEach((k, v) => s = s.replaceAll('{$k}', v));
  return s;
}

/// Klockslag utan BuildContext (behövs i bakgrunden när push kommer).
String fmtTime(int epochMs) {
  final t = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final mm = t.minute.toString().padLeft(2, '0');
  if (appLang.value == 'en') {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    return '$h:$mm ${t.hour < 12 ? 'AM' : 'PM'}';
  }
  return '${t.hour.toString().padLeft(2, '0')}:$mm';
}

const _monthsEn = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// Datum utan BuildContext (behövs i bakgrunden när push kommer).
String fmtDate(int epochMs) {
  final d = DateTime.fromMillisecondsSinceEpoch(epochMs);
  String two(int n) => n.toString().padLeft(2, '0');
  switch (appLang.value) {
    case 'en':
      return '${d.day} ${_monthsEn[d.month - 1]} ${d.year}';
    case 'sv':
    case 'ja':
    case 'zh':
    case 'zh-TW':
      return '${d.year}-${two(d.month)}-${two(d.day)}';
    case 'fr':
    case 'es':
    case 'pt':
    case 'it':
      return '${two(d.day)}/${two(d.month)}/${d.year}';
    default:
      return '${two(d.day)}.${two(d.month)}.${d.year}';
  }
}

const Map<String, Map<String, String>> strings = {
  'sv': {
    'settings_hint': 'Byt språk eller ditt namn genom att trycka på kugghjulet uppe till höger.',
    'name_title': 'Vad heter du?',
    'name_hint': 'Ditt förnamn',
    'name_info': 'Namnet visas för dem du kopplar ihop dig med.',
    'continue': 'Fortsätt',
    'start_btn': 'Starta ett tillfälle',
    'need_pair': 'Koppla ihop dig med någon först. Den som ska få larmet skannar din kod.',
    'pairs_title': 'Kopplingar',
    'pairs_info': 'Du kan ha högst 5 kopplingar. En koppling gäller åt båda hållen: båda kan starta ett tillfälle.',
    'show_code': 'Visa min kod',
    'scan_code': 'Skanna en kod',
    'enter_code': 'Skriv in koden i stället',
    'code_label': 'Sexsiffrig kod',
    'code_valid': 'Koden gäller i 15 minuter. Låt den som ska få larmet skanna den med FEEL/FINE OUT.',
    'connect': 'Koppla ihop',
    'paired_with': 'Du är ihopkopplad med {name}.',
    'remove': 'Ta bort',
    'remove_q': 'Ta bort kopplingen med {name}?',
    'remove_info': 'Kopplingen tas bort i båda telefonerna.',
    'cancel': 'Avbryt',
    'max_pairs': 'Någon av er har redan 5 kopplingar. Ta bort en först.',
    'bad_code': 'Koden stämmer inte eller har gått ut.',
    'own_code': 'Det där är din egen kod.',
    'no_pairs': 'Inga kopplingar än.',
    'camera_hint': 'Rikta kameran mot QR-koden.',
    'start_title': 'Nytt tillfälle',
    'choose_recipient': 'Vem ska få larm om du inte checkar in?',
    'latest_time': 'Senaste incheckning',
    'today': 'i dag',
    'tomorrow': 'i morgon',
    'your_phone': 'Ditt telefonnummer',
    'phone_info': 'Numret visas för mottagaren så att hen kan ringa dig om larmet går. Det raderas när tillfället är slut.',
    'start_send': 'Starta',
    'bad_phone': 'Skriv ett giltigt telefonnummer.',
    'bad_deadline': 'Välj en tid som ligger minst en minut fram.',
    'started': '{name} har fått tiden.',
    'not_delivered': 'Tiden är sparad, men {name}s telefon kunde inte nås just nu. Be {name} öppna appen.',
    'other_active': '{name} har redan ett tillfälle igång med dig.',
    'out_until': 'Du är ute till kl. {time}.',
    'out_info': '{name} får larm om du inte checkar in.',
    'checkin_btn': 'Allt är bra',
    'cancel_session': 'Avbryt tillfället',
    'cancel_q': 'Avbryta tillfället? {name} får veta att inget larm kommer.',
    'in_reminder': '{name} är ute till kl. {time}. Ha telefonen på.',
    'in_overdue': '{name} har inte checkat in.',
    'open_alarm': 'Öppna larmet',
    'notif_start_title': '{name} är ute till kl. {time}',
    'notif_start_body': 'Ha telefonen på. Du får larm om {name} inte checkar in.',
    'notif_ok_title': '{name} har checkat in',
    'notif_ok_body': 'Allt är bra. Tillfället är avslutat.',
    'notif_cancel_title': '{name} har avbrutit tillfället',
    'notif_cancel_body': 'Inget larm kommer.',
    'notif_resolved_title': '{name} har fått kontakt med dig',
    'notif_resolved_body': 'Tillfället är avslutat.',
    'notif_paired': 'Du är nu ihopkopplad med {name}.',
    'notif_unpaired': '{name} har tagit bort kopplingen.',
    'alarm_title': '{name} har inte checkat in',
    'alarm_body': 'Kontakta {name} för att höra att allt är bra.',
    'alarm_call': 'Ring',
    'alarm_sms': 'Skicka SMS',
    'alarm_ok': 'Jag har fått kontakt, allt är bra',
    'alarm_help': 'Svarar inte {name}? Hör med någon som kan vara i närheten. I nödfall kan du ringa 112.',
    'sms_body': 'Hej {name}! Du har inte checkat in i FEEL/FINE OUT. Hör av dig och berätta att allt är bra.',
    'self_remind_title': 'Glöm inte att checka in',
    'self_remind_body': 'Senast kl. {time}. Annars får {name} larm.',
    'self_due_title': 'Checka in nu',
    'self_due_body': '{name} får larm om du inte checkar in.',
    'channel_alarm': 'Larm',
    'channel_info': 'Påminnelser',
    'perm_title': 'Tillåt larm',
    'perm_text': 'För att larmet ska höras även på ljudlöst och synas på låst skärm behöver appen tillåtelse att visa notiser, ställa in exakta larm och visa larm i helskärm.',
    'perm_btn': 'Fortsätt',
    'perm_missing': 'Larmen är inte fullt tillåtna. Tryck här för att rätta.',
    'settings_title': 'Inställningar',
    'language': 'Språk',
    'your_name': 'Ditt namn',
    'save': 'Spara',
    'saved': 'Sparat.',
    'check_perm': 'Kontrollera larmtillstånden',
    'err_network': 'Ingen internetanslutning.',
    'err_generic': 'Något gick fel: {e}',
    'firebase_missing': 'Firebase är inte konfigurerat än för den här appen. Se README.md (flutterfire configure).',
    'startup_error': 'Startfel',
    'info_footer': 'Ingen plats delas. Appen skickar aldrig SMS eller mejl själv.',
  },
  'en': {
    'settings_hint': 'To change the language or your name, tap the gear icon in the top right corner.',
    'name_title': 'What is your name?',
    'name_hint': 'Your first name',
    'name_info': 'Your name is shown to the people you pair with.',
    'continue': 'Continue',
    'start_btn': 'Start an outing',
    'need_pair': 'Pair with someone first. The person who should get the alarm scans your code.',
    'pairs_title': 'Pairings',
    'pairs_info': 'You can have at most 5 pairings. A pairing works both ways: either of you can start an outing.',
    'show_code': 'Show my code',
    'scan_code': 'Scan a code',
    'enter_code': 'Type the code instead',
    'code_label': 'Six-digit code',
    'code_valid': 'The code is valid for 15 minutes. Let the person who should get the alarm scan it with FEEL/FINE OUT.',
    'connect': 'Pair',
    'paired_with': 'You are paired with {name}.',
    'remove': 'Remove',
    'remove_q': 'Remove the pairing with {name}?',
    'remove_info': 'The pairing is removed on both phones.',
    'cancel': 'Cancel',
    'max_pairs': 'One of you already has 5 pairings. Remove one first.',
    'bad_code': 'The code is wrong or has expired.',
    'own_code': 'That is your own code.',
    'no_pairs': 'No pairings yet.',
    'camera_hint': 'Point the camera at the QR code.',
    'start_title': 'New outing',
    'choose_recipient': 'Who should get the alarm if you don\'t check in?',
    'latest_time': 'Check in by',
    'today': 'today',
    'tomorrow': 'tomorrow',
    'your_phone': 'Your phone number',
    'phone_info': 'The number is shown to the recipient so they can call you if the alarm goes off. It is deleted when the outing ends.',
    'start_send': 'Start',
    'bad_phone': 'Enter a valid phone number.',
    'bad_deadline': 'Choose a time at least one minute ahead.',
    'started': '{name} has received the time.',
    'not_delivered': 'The time is saved, but {name}\'s phone could not be reached right now. Ask {name} to open the app.',
    'other_active': '{name} already has an outing running with you.',
    'out_until': 'You are out until {time}.',
    'out_info': '{name} gets an alarm if you don\'t check in.',
    'checkin_btn': 'All is well',
    'cancel_session': 'Cancel the outing',
    'cancel_q': 'Cancel the outing? {name} will be told that no alarm will come.',
    'in_reminder': '{name} is out until {time}. Keep your phone on.',
    'in_overdue': '{name} has not checked in.',
    'open_alarm': 'Open the alarm',
    'notif_start_title': '{name} is out until {time}',
    'notif_start_body': 'Keep your phone on. You get an alarm if {name} doesn\'t check in.',
    'notif_ok_title': '{name} has checked in',
    'notif_ok_body': 'All is well. The outing has ended.',
    'notif_cancel_title': '{name} cancelled the outing',
    'notif_cancel_body': 'No alarm will come.',
    'notif_resolved_title': '{name} has reached you',
    'notif_resolved_body': 'The outing has ended.',
    'notif_paired': 'You are now paired with {name}.',
    'notif_unpaired': '{name} removed the pairing.',
    'alarm_title': '{name} has not checked in',
    'alarm_body': 'Contact {name} to hear that all is well.',
    'alarm_call': 'Call',
    'alarm_sms': 'Send text',
    'alarm_ok': 'I have reached them, all is well',
    'alarm_help': 'No answer from {name}? Check with someone who may be nearby. In an emergency, call your local emergency number.',
    'sms_body': 'Hi {name}! You haven\'t checked in on FEEL/FINE OUT. Please get in touch and let me know all is well.',
    'self_remind_title': 'Remember to check in',
    'self_remind_body': 'By {time} at the latest. Otherwise {name} gets an alarm.',
    'self_due_title': 'Check in now',
    'self_due_body': '{name} gets an alarm if you don\'t check in.',
    'channel_alarm': 'Alarms',
    'channel_info': 'Reminders',
    'perm_title': 'Allow alarms',
    'perm_text': 'For the alarm to sound even in silent mode and show on the lock screen, the app needs permission to show notifications, set exact alarms and show full-screen alarms.',
    'perm_btn': 'Continue',
    'perm_missing': 'Alarms are not fully allowed. Tap here to fix.',
    'settings_title': 'Settings',
    'language': 'Language',
    'your_name': 'Your name',
    'save': 'Save',
    'saved': 'Saved.',
    'check_perm': 'Check alarm permissions',
    'err_network': 'No internet connection.',
    'err_generic': 'Something went wrong: {e}',
    'firebase_missing': 'Firebase is not configured for this app yet. See README.md (flutterfire configure).',
    'startup_error': 'Startup error',
    'info_footer': 'No location is shared. The app never sends texts or emails itself.',
  },
};
