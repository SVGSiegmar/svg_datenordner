import 'dart:io';
import 'dart:typed_data';

import 'cloud_daten.dart';
import 'datenordner.dart';
import 'gemeinsame_daten.dart';
import 'svgcloud.dart';

/// Gemeinsame Vereinsdaten aller vier Apps (05.12.2026): `daten/verein.json`,
/// Bereich „vereinsdaten“, Logo unter `logos/`. Dasselbe Format, das die
/// Gartenvergabe seit 05.12.2026 schreibt. Die Schlüssel der Vereinskennung
/// in derselben Datei bleiben unangetastet; unbekannte Felder bleiben
/// erhalten.
///
/// Jede App liefert nur ihre Werte als flache Liste ([felder]-Schlüssel) und
/// übernimmt das Ergebnis in ihre eigenen Einstellungen. Lesen, Schreiben
/// und der Abgleich stehen nur hier ([SvgVereinsdatenAbgleich]).
class SvgVereinsdaten {
  SvgVereinsdaten({Map<String, dynamic>? roh})
      : roh = roh == null ? <String, dynamic>{} : Map.of(roh);

  /// Vollständiger Inhalt des Bereichs (auch Felder anderer Apps).
  final Map<String, dynamic> roh;

  static const bereich = 'vereinsdaten';
  static const zweckVerein = 'Vereinskonto';
  static const zweckSicherheit = 'Sicherheitsleistungen';
  static const logoPng = 'logos/vereinslogo.png';
  static const logoJpg = 'logos/vereinslogo.jpg';

  String _t(String k) => (roh[k] ?? '').toString();

  bool get leer =>
      _t('vereinsname').trim().isEmpty && _t('kurzname').trim().isEmpty;

  String get logoPfad => _t('logo').trim();

  List<Map<String, dynamic>> get _konten => [
        for (final k in (roh['konten'] as List? ?? const []))
          if (k is Map) Map<String, dynamic>.from(k),
      ];

  Map<String, dynamic> _konto(String zweck) => _konten.firstWhere(
        (k) => '${k['zweck'] ?? ''}' == zweck,
        orElse: () => <String, dynamic>{},
      );

  static const einfacheFelder = [
    'vereinsname',
    'kurzname',
    'strasse',
    'plz',
    'ort',
    'telefon',
    'email',
    'website',
    'registergericht',
    'registernummer',
    'steuernummer',
    'glaeubigerId',
  ];

  /// Alle Felder mit Bezeichnung (Reihenfolge = Anzeige im Abgleich).
  static const bezeichnung = {
    'vereinsname': 'Vereinsname',
    'kurzname': 'Kurzname',
    'strasse': 'Straße',
    'plz': 'PLZ',
    'ort': 'Ort',
    'telefon': 'Telefon',
    'email': 'E-Mail',
    'website': 'Website',
    'registergericht': 'Registergericht',
    'registernummer': 'Registernummer',
    'steuernummer': 'Steuernummer',
    'glaeubigerId': 'Gläubiger-ID',
    'verein.bank': 'Vereinskonto – Bank',
    'verein.iban': 'Vereinskonto – IBAN',
    'verein.bic': 'Vereinskonto – BIC',
    'verein.inhaber': 'Vereinskonto – Kontoinhaber',
    'sicherheit.bank': 'Konto Sicherheitsleistungen – Bank',
    'sicherheit.iban': 'Konto Sicherheitsleistungen – IBAN',
    'sicherheit.bic': 'Konto Sicherheitsleistungen – BIC',
    'sicherheit.inhaber': 'Konto Sicherheitsleistungen – Kontoinhaber',
  };

  /// Werte als flache Liste „Feld → Wert“.
  Map<String, String> get felder {
    final v = _konto(zweckVerein), s = _konto(zweckSicherheit);
    String k(Map m, String f) => '${m[f] ?? ''}';
    return {
      for (final f in einfacheFelder) f: _t(f),
      'verein.bank': k(v, 'bank'),
      'verein.iban': k(v, 'iban'),
      'verein.bic': k(v, 'bic'),
      'verein.inhaber': k(v, 'inhaber'),
      'sicherheit.bank': k(s, 'bank'),
      'sicherheit.iban': k(s, 'iban'),
      'sicherheit.bic': k(s, 'bic'),
      'sicherheit.inhaber': k(s, 'inhaber'),
    };
  }

  /// Kurzname, sonst Vereinsname (für die Seitenleiste).
  String get anzeigeName {
    final k = _t('kurzname').trim();
    return k.isNotEmpty ? k : _t('vereinsname').trim();
  }

  /// Setzt die übergebenen Felder (fehlende Schlüssel bleiben, übrige Konten
  /// und unbekannte Felder bleiben).
  void felderSetzen(Map<String, String> werte) {
    for (final f in einfacheFelder) {
      if (werte.containsKey(f)) roh[f] = werte[f]!.trim();
    }
    final konten = _konten;
    void konto(String zweck, String vorsilbe) {
      if (!['bank', 'iban', 'bic', 'inhaber']
          .any((f) => werte.containsKey('$vorsilbe.$f'))) {
        return;
      }
      var k = konten.firstWhere(
        (x) => '${x['zweck'] ?? ''}' == zweck,
        orElse: () => <String, dynamic>{},
      );
      if (k.isEmpty) {
        k = <String, dynamic>{'zweck': zweck};
        konten.add(k);
      }
      for (final f in ['bank', 'iban', 'bic', 'inhaber']) {
        final w = werte['$vorsilbe.$f'];
        if (w == null) continue;
        k[f] = f == 'iban'
            ? w.replaceAll(RegExp(r'\s'), '').toUpperCase()
            : w.trim();
      }
    }

    konto(zweckVerein, 'verein');
    konto(zweckSicherheit, 'sicherheit');
    roh['konten'] = konten;
    roh['format'] = 1;
  }

  /// Felder, deren Werte sich unterscheiden (IBAN/BIC ohne Leerzeichen und
  /// Groß-/Kleinschreibung, sonst genau; Leerzeichen am Rand egal). Nur
  /// Schlüssel, die in [b] vorkommen, werden verglichen.
  static List<String> unterschiede(
      Map<String, String> a, Map<String, String> b) {
    String n(String feld, String w) {
      final t = w.trim();
      return feld.endsWith('iban') || feld.endsWith('bic')
          ? t.replaceAll(RegExp(r'\s'), '').toUpperCase()
          : t;
    }

    return [
      for (final f in bezeichnung.keys)
        if (b.containsKey(f) && n(f, a[f] ?? '') != n(f, b[f] ?? '')) f,
    ];
  }

  void vermerken(String von) {
    roh['geaendertAm'] = DateTime.now().toIso8601String();
    roh['geaendertVon'] = von;
  }

  static String logoDateiname(Uint8List bytes) =>
      bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8
          ? logoJpg
          : logoPng;

  static bool gleicheBytes(Uint8List? a, Uint8List? b) {
    if (a == null || b == null) return a == b;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// Wo die gemeinsamen Vereinsdaten liegen: Datenordner oder SVGCloud.
abstract class SvgVereinsdatenOrt {
  Future<SvgVereinsdaten?> lesen();
  Future<Uint8List?> logoLesen(String pfad);

  /// Schreibt nur den Bereich „vereinsdaten“.
  Future<void> schreiben(SvgVereinsdaten v,
      {required String geaendertVon, String benutzer = ''});

  /// Legt das Logo ab und trägt den Pfad in [v] ein (null = Logo entfernen;
  /// die Datei bleibt liegen).
  Future<void> logoSchreiben(SvgVereinsdaten v, Uint8List? bytes);
}

/// Vereinsdaten im Datenordner (NAS, FRITZ!Box, Cloud-Ordner oder der
/// lokale Datenordner der App).
class SvgVereinsdatenImOrdner implements SvgVereinsdatenOrt {
  SvgVereinsdatenImOrdner(this.ordner, {required this.app, this.neuAnlegen = false});

  final Datenordner ordner;
  final String app;

  /// Nur für den Datenordner dieses Geräts („Nur auf diesem Gerät“): legt
  /// daten/verein.json an, wenn es sie noch nicht gibt.
  final bool neuAnlegen;

  @override
  Future<SvgVereinsdaten?> lesen() async {
    if (!await ordner.vereinDatei.exists()) return null;
    final stand =
        await GemeinsameDaten(ordner, app: app, datei: ordner.vereinDatei)
            .lesen();
    final b = stand?.daten[SvgVereinsdaten.bereich];
    return b is Map ? SvgVereinsdaten(roh: Map<String, dynamic>.from(b)) : null;
  }

  @override
  Future<Uint8List?> logoLesen(String pfad) async {
    if (pfad.isEmpty) return null;
    final f = File(ordner.pfad(pfad.split('/')));
    return await f.exists() ? f.readAsBytes() : null;
  }

  @override
  Future<void> schreiben(SvgVereinsdaten v,
      {required String geaendertVon, String benutzer = ''}) async {
    if (!neuAnlegen && !await ordner.vereinDatei.exists()) return;
    v.vermerken(geaendertVon);
    await GemeinsameDaten(ordner,
            app: app, benutzer: benutzer, datei: ordner.vereinDatei)
        .aendern((d) => d[SvgVereinsdaten.bereich] = v.roh,
            neuAnlegenErlaubt: neuAnlegen);
  }

  @override
  Future<void> logoSchreiben(SvgVereinsdaten v, Uint8List? bytes) async {
    if (bytes == null) {
      v.roh['logo'] = '';
      return;
    }
    final pfad = SvgVereinsdaten.logoDateiname(bytes);
    final f = File(ordner.pfad(pfad.split('/')));
    await f.parent.create(recursive: true);
    final hilf = File('${f.path}.tmp-$pid');
    await hilf.writeAsBytes(bytes, flush: true);
    await hilf.rename(f.path);
    v.roh['logo'] = pfad;
  }
}

/// Vereinsdaten in der SVGCloud.
class SvgVereinsdatenInDerCloud implements SvgVereinsdatenOrt {
  SvgVereinsdatenInDerCloud({required this.vereinDatei, required this.speicher});

  /// `daten/verein.json` in der Cloud.
  final CloudGemeinsameDaten vereinDatei;

  /// Für das Logo.
  final SvgCloudSpeicher speicher;

  @override
  Future<SvgVereinsdaten?> lesen() async {
    final stand = await vereinDatei.lesen();
    final b = stand?.daten[SvgVereinsdaten.bereich];
    return b is Map ? SvgVereinsdaten(roh: Map<String, dynamic>.from(b)) : null;
  }

  @override
  Future<Uint8List?> logoLesen(String pfad) async {
    if (pfad.isEmpty) return null;
    final d = await speicher.datei(pfad);
    if (d == null) return null;
    return Uint8List.fromList(await speicher.herunterladen(d));
  }

  @override
  Future<void> schreiben(SvgVereinsdaten v,
      {required String geaendertVon, String benutzer = ''}) async {
    v.vermerken(geaendertVon);
    await vereinDatei.aendern((d) => d[SvgVereinsdaten.bereich] = v.roh);
  }

  @override
  Future<void> logoSchreiben(SvgVereinsdaten v, Uint8List? bytes) async {
    if (bytes == null) {
      v.roh['logo'] = '';
      return;
    }
    final pfad = SvgVereinsdaten.logoDateiname(bytes);
    final vorhanden = await speicher.datei(pfad);
    await speicher.speichern(pfad, bytes,
        erwarteteFassung: vorhanden?.fassung ?? '');
    v.roh['logo'] = pfad;
  }
}

/// Was nach dem Prüfen zu tun ist.
enum SvgVereinsdatenSchritt {
  /// Nichts zu tun (z. B. App hat noch keinen Vereinsnamen, Ordner leer).
  nichts,

  /// Gemeinsamer Teil war leer: die Werte dieser App wurden eingetragen.
  eingetragen,

  /// Gemeinsamer Teil gilt: [SvgVereinsdatenStand.werte] und
  /// [SvgVereinsdatenStand.logo] in die App übernehmen.
  uebernehmen,

  /// Werte weichen ab: Abgleich Feld für Feld anzeigen, dann
  /// [SvgVereinsdatenAbgleich.anwenden].
  abgleichNoetig,
}

class SvgVereinsdatenStand {
  SvgVereinsdatenStand(this.schritt,
      {this.gemeinsam,
      this.werte = const {},
      this.appWerte = const {},
      this.felder = const [],
      this.logo,
      this.appLogo});

  final SvgVereinsdatenSchritt schritt;
  final SvgVereinsdaten? gemeinsam;

  /// Gemeinsame Werte (bei [SvgVereinsdatenSchritt.uebernehmen]: zu
  /// übernehmen).
  final Map<String, String> werte;
  final Map<String, String> appWerte;

  /// Abweichende Felder (nur bei [SvgVereinsdatenSchritt.abgleichNoetig]).
  final List<String> felder;

  /// Gemeinsames Logo.
  final Uint8List? logo;

  /// Logo dieser App, nur wenn es vom gemeinsamen abweicht.
  final Uint8List? appLogo;
}

/// Ablauf, in allen Apps gleich:
/// * Beim Verbinden [pruefen]: Gemeinsamer Teil leer → Werte dieser App
///   eintragen. Schon abgeglichen (einmal je Gerät und Ordner) → gemeinsamen
///   Teil übernehmen. Leere Felder werden ohne Rückfrage gefüllt (in beide
///   Richtungen, auch das Logo); gefragt wird nur bei echten Abweichungen.
/// * Nach dem Abgleich [anwenden].
/// * Nach „Speichern“ der Vereinsdaten in der App [teilen].
class SvgVereinsdatenAbgleich {
  SvgVereinsdatenAbgleich._();

  static Future<SvgVereinsdatenStand> pruefen({
    required SvgVereinsdatenOrt ort,
    required Map<String, String> appWerte,
    Uint8List? appLogo,
    required bool schonAbgeglichen,
    required String geaendertVon,
    String benutzer = '',
  }) async {
    final gemeinsam = await ort.lesen();
    if (gemeinsam == null || gemeinsam.leer) {
      if ((appWerte['vereinsname'] ?? '').trim().isEmpty) {
        return SvgVereinsdatenStand(SvgVereinsdatenSchritt.nichts);
      }
      final v = gemeinsam ?? SvgVereinsdaten();
      v.felderSetzen(appWerte);
      if (appLogo != null) await ort.logoSchreiben(v, appLogo);
      await ort.schreiben(v, geaendertVon: geaendertVon, benutzer: benutzer);
      return SvgVereinsdatenStand(SvgVereinsdatenSchritt.eingetragen,
          gemeinsam: v, werte: v.felder, logo: appLogo);
    }
    var g = gemeinsam.felder;
    var gLogo = await ort.logoLesen(gemeinsam.logoPfad);
    if (schonAbgeglichen) {
      return SvgVereinsdatenStand(SvgVereinsdatenSchritt.uebernehmen,
          gemeinsam: gemeinsam, werte: g, logo: gLogo);
    }
    // Lücken füllen ohne Rückfrage: Ist ein Feld im gemeinsamen Teil leer und
    // hat diese App einen Wert, gilt der Wert dieser App. Ebenso das Logo.
    final luecken = <String, String>{
      for (final e in appWerte.entries)
        if (SvgVereinsdaten.bezeichnung.containsKey(e.key) &&
            e.value.trim().isNotEmpty &&
            (g[e.key] ?? '').trim().isEmpty)
          e.key: e.value,
    };
    final logoFehlt = gLogo == null && appLogo != null;
    if (luecken.isNotEmpty || logoFehlt) {
      gemeinsam.felderSetzen(luecken);
      if (logoFehlt) await ort.logoSchreiben(gemeinsam, appLogo);
      await ort.schreiben(gemeinsam, geaendertVon: geaendertVon, benutzer: benutzer);
      g = gemeinsam.felder;
      if (logoFehlt) gLogo = appLogo;
    }
    // Nur echte Abweichungen fragen: beide Seiten haben einen Wert.
    final felder = [
      for (final f in SvgVereinsdaten.unterschiede(g, appWerte))
        if ((appWerte[f] ?? '').trim().isNotEmpty) f,
    ];
    final logoAnders =
        appLogo != null && !SvgVereinsdaten.gleicheBytes(gLogo, appLogo);
    if (felder.isEmpty && !logoAnders) {
      return SvgVereinsdatenStand(SvgVereinsdatenSchritt.uebernehmen,
          gemeinsam: gemeinsam, werte: g, logo: gLogo);
    }
    return SvgVereinsdatenStand(SvgVereinsdatenSchritt.abgleichNoetig,
        gemeinsam: gemeinsam,
        werte: g,
        appWerte: appWerte,
        felder: felder,
        logo: gLogo,
        appLogo: logoAnders ? appLogo : null);
  }

  /// Ergebnis des Abgleichs schreiben. [nimmApp] = Felder, für die der Wert
  /// dieser App gelten soll. Liefert den neuen gemeinsamen Stand (Werte und
  /// Logo zum Übernehmen in die App).
  static Future<SvgVereinsdatenStand> anwenden({
    required SvgVereinsdatenOrt ort,
    required SvgVereinsdatenStand stand,
    required Set<String> nimmApp,
    bool logoDieserApp = false,
    required String geaendertVon,
    String benutzer = '',
  }) async {
    final werte = Map<String, String>.of(stand.werte);
    for (final f in stand.felder) {
      if (nimmApp.contains(f)) werte[f] = stand.appWerte[f] ?? '';
    }
    final v = (stand.gemeinsam ?? SvgVereinsdaten())..felderSetzen(werte);
    final nimmLogo = logoDieserApp && stand.appLogo != null;
    if (nimmLogo) await ort.logoSchreiben(v, stand.appLogo);
    await ort.schreiben(v, geaendertVon: geaendertVon, benutzer: benutzer);
    return SvgVereinsdatenStand(SvgVereinsdatenSchritt.uebernehmen,
        gemeinsam: v, werte: v.felder, logo: nimmLogo ? stand.appLogo : stand.logo);
  }

  /// Nach „Speichern“ in der App: gemeinsame Felder schreiben – erst nach
  /// dem einmaligen Abgleich (sonst nichts, beim Verbinden wird gefragt).
  /// [logoAendern]: das Logo dieser App ebenfalls schreiben.
  static Future<bool> teilen({
    required SvgVereinsdatenOrt ort,
    required Map<String, String> appWerte,
    Uint8List? appLogo,
    bool logoAendern = false,
    required bool schonAbgeglichen,
    required String geaendertVon,
    String benutzer = '',
  }) async {
    final gemeinsam = await ort.lesen();
    final leer = gemeinsam == null || gemeinsam.leer;
    if (!leer && !schonAbgeglichen) return false;
    if ((appWerte['vereinsname'] ?? '').trim().isEmpty) return false;
    final v = gemeinsam ?? SvgVereinsdaten();
    v.felderSetzen(appWerte);
    if (logoAendern) await ort.logoSchreiben(v, appLogo);
    await ort.schreiben(v, geaendertVon: geaendertVon, benutzer: benutzer);
    return true;
  }
}
