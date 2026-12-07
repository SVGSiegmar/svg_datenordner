import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Zugang telefonisch freischalten (07.12.2026).
///
/// Hat ein Nutzer sein Passwort vergessen, zeigt die App einen Anfragecode
/// (10 Zeichen). Siegmar oder Andreas erzeugen dazu im App-Store des Verbandes
/// (WordPress-Plugin) den Antwortcode. Mit ihm setzt der Nutzer einmal ein
/// neues Passwort.
///
/// Verfahren (identisch im Plugin):
/// * Alphabet Crockford-Base32 `0123456789ABCDEFGHJKMNPQRSTVWXYZ`
/// * Eingabe normalisieren: Großbuchstaben, ohne Bindestriche und
///   Leerzeichen, O→0, I→1, L→1; genau 10 Zeichen
/// * mac = HMAC-SHA256(Schlüssel, "svg-freischaltung-v1|" + anfrage)
/// * Antwort = die ersten 50 Bit von mac als 10 Zeichen Crockford-Base32
///
/// Der Schlüssel (32 Byte, Base64) kommt nur beim Bauen dazu:
/// `--dart-define=SVG_FREISCHALTSCHLUESSEL=<Base64>` (aus 1Password). Ohne
/// ihn ist die Freischaltung in dieser Fassung nicht verfügbar.
class SvgFreischaltung {
  SvgFreischaltung._();

  static const String alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const String _praefix = 'svg-freischaltung-v1|';

  /// Schlüssel aus dem Bau (Base64); leer = nicht eingerichtet.
  static const String schluesselAusBau =
      String.fromEnvironment('SVG_FREISCHALTSCHLUESSEL');

  static bool get eingerichtet => _schluessel(schluesselAusBau) != null;

  /// So lange gilt ein Anfragecode.
  static const Duration gueltig = Duration(minutes: 30);

  /// So viele falsche Antwortcodes sind je Anfrage erlaubt.
  static const int versuche = 5;

  static List<int>? _schluessel(String b64) {
    if (b64.trim().isEmpty) return null;
    try {
      final b = base64.decode(b64.trim());
      return b.length >= 16 ? b : null;
    } catch (_) {
      return null;
    }
  }

  /// Normalisiert eine Eingabe; null, wenn sie keine 10 gültigen Zeichen hat.
  static String? normalisieren(String eingabe) {
    final t = eingabe
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-]'), '')
        .replaceAll('O', '0')
        .replaceAll('I', '1')
        .replaceAll('L', '1');
    if (t.length != 10) return null;
    for (final z in t.split('')) {
      if (!alphabet.contains(z)) return null;
    }
    return t;
  }

  /// Anzeige 3-3-4, z. B. `7K4-92M-Q1XA`.
  static String anzeigen(String code) {
    final t = normalisieren(code) ?? code;
    if (t.length != 10) return t;
    return '${t.substring(0, 3)}-${t.substring(3, 6)}-${t.substring(6)}';
  }

  /// Neuer zufälliger Anfragecode (normalisiert, ohne Bindestriche).
  static String anfrageErzeugen([Random? zufall]) {
    final r = zufall ?? Random.secure();
    return List.generate(10, (_) => alphabet[r.nextInt(32)]).join();
  }

  /// Antwortcode zu [anfrage] mit dem Schlüssel [schluesselBase64].
  /// Wirft [ArgumentError], wenn Anfrage oder Schlüssel ungültig sind.
  static String antwort(String schluesselBase64, String anfrage) {
    final k = _schluessel(schluesselBase64);
    if (k == null) throw ArgumentError('Schlüssel fehlt oder ist ungültig.');
    final a = normalisieren(anfrage);
    if (a == null) throw ArgumentError('Der Anfragecode hat nicht 10 gültige Zeichen.');
    final mac = Hmac(sha256, k).convert(utf8.encode('$_praefix$a')).bytes;
    var n = 0;
    for (var i = 0; i < 7; i++) {
      n = (n << 8) | mac[i];
    }
    n >>= 6; // die ersten 50 Bit
    final zeichen = List.filled(10, '0');
    for (var i = 9; i >= 0; i--) {
      zeichen[i] = alphabet[n & 31];
      n >>= 5;
    }
    return zeichen.join();
  }

  /// Prüft [eingabe] gegen den Antwortcode zu [anfrage] (zeitkonstant).
  static bool pruefen(String schluesselBase64, String anfrage, String eingabe) {
    final e = normalisieren(eingabe);
    if (e == null) return false;
    final soll = antwort(schluesselBase64, anfrage);
    var unterschied = 0;
    for (var i = 0; i < 10; i++) {
      unterschied |= soll.codeUnitAt(i) ^ e.codeUnitAt(i);
    }
    return unterschied == 0;
  }
}

/// Texte, in allen Apps gleich.
class SvgFreischaltTexte {
  SvgFreischaltTexte._();

  static const String knopf = 'Zugang freischalten lassen';
  static const String titel = 'Zugang freischalten lassen';
  static const String erklaerung =
      'Wenn das Passwort vergessen ist: Benutzernamen eintragen und „Anfragecode anzeigen“ '
      'wählen. Den Code telefonisch oder per E-Mail an den Stadtverband geben. Mit dem '
      'Antwortcode lässt sich hier einmal ein neues Passwort setzen. Der Anfragecode gilt 30 Minuten.';
  static const String anfordern = 'Anfragecode anzeigen';
  static const String anfrageLabel = 'Anfragecode für den Stadtverband';
  static const String antwortLabel = 'Antwortcode vom Stadtverband';
  static const String speichern = 'Neues Passwort speichern';
  static const String nichtEingerichtet =
      'Die Freischaltung über den Stadtverband ist in dieser Fassung der App nicht eingerichtet. '
      'Bitte einen Administrator des Vereins bitten, das Passwort zurückzusetzen.';
  static const String erledigt = 'Das neue Passwort ist gespeichert. Bitte jetzt damit anmelden.';
}
