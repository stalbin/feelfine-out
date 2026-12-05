import 'package:material_ui/material_ui.dart';

// Samma stil som FEEL/FINE, men allt grönt är lila. Snedstrecket är brandgult.
const purpleDark = Color(0xFF4A148C);
const purpleLight = Color(0xFFCE93D8);
const brandOrange = Color(0xFFFF7043);

ThemeData onceTheme(Brightness b) => ThemeData(
    colorSchemeSeed: Colors.purple, brightness: b, useMaterial3: true);

// Titeln FEEL/FINE OUT med mörklila text och brandgult snedstreck (som i ikonen).
Widget appTitle(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final purple = dark ? purpleLight : purpleDark;
  final style = TextStyle(fontWeight: FontWeight.w900, color: purple);
  return Text.rich(
    TextSpan(
      children: [
        TextSpan(text: 'FEEL', style: style),
        const TextSpan(
            text: '/',
            style: TextStyle(fontWeight: FontWeight.w900, color: brandOrange)),
        TextSpan(text: 'FINE', style: style),
        TextSpan(
            text: ' OUT',
            style: style.copyWith(fontWeight: FontWeight.w500, letterSpacing: 2)),
      ],
    ),
  );
}
