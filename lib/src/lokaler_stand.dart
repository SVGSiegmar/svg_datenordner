import 'dart:convert';
import 'dart:io';

import 'datenordner.dart';
import 'gesamtsicherung.dart' show GesamtsicherungFormat;
import 'vereinskennung.dart';

/// Gleiche Meldungen in allen vier Apps (ab 0.14.0).
class LokalerStandTexte {
  LokalerStandTexte._();

  /// Kurzmeldung (Snackbar), wenn der Ordner Vorrang hatte.
  static const String kurz =
      'Nicht in den Datenordner geschrieben – der Ordner hat Vorrang.';

  static const String grundNieAbgeglichen =
      'Der Stand auf diesem Gerät gehört nicht nachweislich zu diesem Verein '
      '(er wurde nie mit diesem Datenordner abgeglichen).';
  static const String grundAndererOrdner =
      'Der Stand auf diesem Gerät stammt nicht aus diesem Ordner.';
  static const String grundKennungFehlt =
      'Im Ordner fehlt die Vereinskennung (daten/verein.json) – er wurde '
      'offenbar geleert oder ersetzt.';
  static const String grundOrdnerLeer =
      'Im Ordner liegen keine Vereinsdaten mehr – er wurde offenbar geleert '
      'oder ersetzt.';
  static const String grundUnlesbar =
      'Die Vereinskennung des Ordners (daten/verein.json) ist gerade nicht '
      'lesbar.';

  static String grundAndereKennung(String name) =>
      'Der Ordner trägt eine andere Vereinskennung'
      '${name.trim().isEmpty ? '' : ' („${name.trim()}“)'}.';

  /// Ausführliche Meldung (Statuszeile, Dialog), nachdem der Stand des
  /// Geräts beiseitegelegt wurde.
  static String verworfen(String grund,
          {String ablage = '', bool ordnerNeuGeladen = true}) =>
      'Nicht in den Datenordner geschrieben: $grund '
      '${ordnerNeuGeladen ? 'Der Stand des Ordners wurde neu geladen.' : 'Bitte den Datenordner in den Einstellungen neu wählen.'}'
      '${ablage.isEmpty ? '' : ' Der bisherige Stand dieses Geräts liegt unter $ablage.'}';

  /// Marke im Kopf (Speicherort) ohne Verbindung (ab 0.15.0).
  static const String markeOffline = 'Ohne Verbindung – wird später übertragen';

  /// Hinweiszeile ohne Verbindung (ab 0.15.0): es wird weitergearbeitet.
  static String offline({int wartend = 0, DateTime? seit}) =>
      'Keine Verbindung zum Datenordner – es wird auf diesem Gerät '
      'weitergearbeitet. '
      '${wartend <= 0 ? '' : '$wartend ${wartend == 1 ? 'Änderung wartet' : 'Änderungen warten'} auf die Übertragung'
          '${seit == null ? '' : ' (seit ${GesamtsicherungFormat.zeitpunkt(seit)})'}. '}'
      'Übertragen wird automatisch, sobald die Verbindung wieder da ist.';

  /// Nach der Übertragung (ab 0.15.0).
  static String uebertragen(int anzahl) =>
      'Verbindung wieder da – ${anzahl == 1 ? '1 Änderung' : '$anzahl Änderungen'} '
      'in den Datenordner übertragen.';

  /// Konflikt beim Übertragen (ab 0.15.0).
  static const String konflikt =
      'Während dieses Gerät ohne Verbindung war, hat ein anderes Gerät '
      'gespeichert. Bitte wählen: „Neu laden“ (die Änderungen dieses Geräts '
      'werden beiseitegelegt) oder „Meine Fassung speichern“ (die Änderungen '
      'des anderen Geräts gehen verloren).';
  static const String knopfNeuLaden = 'Neu laden';
  static const String knopfMeineFassung = 'Meine Fassung speichern';

  @Deprecated('Seit 0.15.0 wird ohne Verbindung weitergearbeitet: markeOffline')
  static const String markeNurLesen = 'Nur Lesen – keine Verbindung';

  @Deprecated('Seit 0.15.0 wird ohne Verbindung weitergearbeitet: offline()')
  static String nurLesen(DateTime? stand) =>
      'Keine Verbindung zum Datenordner – nur Lesen. '
      '${stand == null ? '' : 'Angezeigt wird der Stand vom ${GesamtsicherungFormat.zeitpunkt(stand)}. '}'
      'Ändern ist wieder möglich, sobald der Datenordner erreichbar ist.';

  @Deprecated('Seit 0.15.0 wird ohne Verbindung weitergearbeitet')
  static const String aendernGesperrt =
      'Keine Verbindung zum Datenordner – Änderungen sind gerade nicht '
      'möglich. Bitte die Verbindung herstellen (NAS eingeschaltet? VPN '
      'verbunden? Netz da?).';

  static const String keinStand =
      'Keine Verbindung zum Datenordner, und auf diesem Gerät liegt noch kein '
      'Stand von dort. Bitte die Verbindung herstellen (NAS eingeschaltet? '
      'VPN verbunden? Netz da?).';

  static String umgezogen(String ort) =>
      'Der bisherige Datenordner auf diesem Gerät ist jetzt getrennt und wird '
      'nicht mehr benutzt. Die App arbeitet nur noch mit $ort. Ohne '
      'Verbindung wird mit dem zuletzt geladenen Stand weitergearbeitet; die '
      'Änderungen werden übertragen, sobald die Verbindung wieder da ist.';
}

enum SchreibStatus {
  /// Der Stand dieses Geräts gehört zum Ordner – schreiben.
  erlaubt,

  /// Gehört nachweislich nicht dazu – nicht schreiben, Stand des Geräts
  /// beiseitelegen ([LokalerStand.verwerfen]), Stand des Ordners laden.
  verweigert,

  /// Nicht prüfbar (Kennung des Ordners nicht lesbar, z. B. ohne Netz) –
  /// nicht schreiben, aber auch nichts verwerfen.
  nichtPruefbar,
}

class SchreibPruefung {
  SchreibPruefung(this.status, {this.grund = '', this.neuStempeln = false});

  final SchreibStatus status;

  /// Satz für [LokalerStandTexte.verworfen] (leer bei „erlaubt“).
  final String grund;

  /// true: nach dem Schreiben [LokalerStand.stempeln] mit Ort und Kennung
  /// des Ordners aufrufen (z. B. Ordner neu eingebunden, Kennung inzwischen
  /// angelegt).
  final bool neuStempeln;

  bool get darfSchreiben => status == SchreibStatus.erlaubt;
}

/// Wie die App gerade arbeitet ([LokalerStand.arbeitsweise]).
enum Arbeitsweise {
  /// Betriebsart „Nur auf diesem Gerät“.
  lokal,

  /// Gemeinsamer Ordner (NAS, Cloud-Ordner, SVGCloud) erreichbar.
  gemeinsam,

  /// Gemeinsamer Ordner nicht erreichbar (ab 0.15.0): auf dem zuletzt
  /// geladenen Stand weiterarbeiten, Änderungen warten im Zwischenspeicher
  /// ([ZwischenspeicherDaten], [CloudGemeinsameDaten]) und werden nach dem
  /// Wiederverbinden übertragen. Nie Rückfall auf den lokalen Ordner.
  offline,

  @Deprecated('Seit 0.15.0: offline (wird nicht mehr geliefert)')
  nurLesen,

  /// Gemeinsamer Ordner nicht erreichbar und noch keine Lesekopie.
  keinStand,
}

/// Der „Stempel“ dieses Geräts: mit welchem Ordner und Verein der Stand der
/// App zuletzt abgeglichen wurde.
class LokalerStempel {
  LokalerStempel({
    required this.app,
    required this.ort,
    this.kennung = '',
    this.verein = '',
    this.betriebsart = '',
    this.getrennterOrdner = '',
    this.getrenntAm,
    DateTime? seit,
  }) : seit = seit ?? DateTime.now();

  static const String format = 'svg-lokaler-stand';

  final String app;

  /// Ort des Ordners ([LokalerStand.ortVonOrdner] oder
  /// [LokalerStand.ortVonCloud]).
  final String ort;

  /// Vereinskennung des Ordners beim letzten Abgleich ('' = ohne Kennung).
  final String kennung;
  final String verein;

  /// 'lokal' oder 'gemeinsam' ('' = unbekannt, ältere Fassung).
  final String betriebsart;

  /// Früherer lokaler Datenordner, der nach dem Umzug getrennt wurde.
  final String getrennterOrdner;
  final DateTime? getrenntAm;
  final DateTime seit;

  Map<String, dynamic> toJson() => {
        'format': format,
        'version': 1,
        'app': app,
        'ort': ort,
        'kennung': kennung,
        'verein': verein,
        'betriebsart': betriebsart,
        'getrennterOrdner': getrennterOrdner,
        if (getrenntAm != null) 'getrenntAm': getrenntAm!.toUtc().toIso8601String(),
        'seit': seit.toUtc().toIso8601String(),
      };

  static LokalerStempel? fromJson(Object? roh) {
    if (roh is! Map || roh['format'] != format) return null;
    String s(String k) => (roh[k] ?? '').toString();
    return LokalerStempel(
      app: s('app'),
      ort: s('ort'),
      kennung: s('kennung'),
      verein: s('verein'),
      betriebsart: s('betriebsart'),
      getrennterOrdner: s('getrennterOrdner'),
      getrenntAm: DateTime.tryParse(s('getrenntAm'))?.toLocal(),
      seit: DateTime.tryParse(s('seit'))?.toLocal(),
    );
  }
}

/// Zuletzt geladener Stand einer Datei des gemeinsamen Ordners.
class Lesekopie {
  Lesekopie({
    required this.text,
    required this.zeit,
    required this.ort,
    this.kennung = '',
    this.pruefsumme = '',
  });

  final String text;
  final DateTime zeit;
  final String ort;
  final String kennung;
  final String pruefsumme;
}

/// Schutz vor Rückkopplung und klare Betriebsart (ab 0.14.0) – eine
/// gemeinsame Umsetzung für alle vier Apps.
///
/// **Rückkopplung:** Der Stand der App auf diesem Gerät (Speicher,
/// Rückfallkopie, wartende Änderungen) trägt einen Stempel: Ort und
/// Vereinskennung des Ordners, mit dem er zuletzt abgeglichen wurde. Vor
/// dem Schreiben prüft [pruefen], ob der Stempel zum gewählten Ordner passt.
/// Passt er nicht, wird nichts geschrieben: [verwerfen] legt den Stand des
/// Geräts nach `<geraeteOrdner>/backups/verworfene_lokale_kopie/`, die App
/// lädt den Stand des Ordners und ruft [stempeln] auf.
///
/// **Betriebsart:** Nach dem Umzug in einen gemeinsamen Ordner ruft die App
/// [umzugAbgeschlossen] auf. Ab dann ist der frühere lokale Datenordner
/// getrennt ([darfLokalenOrdnerBenutzen] = false), und [arbeitsweise]
/// liefert bei Verbindungsabbruch [Arbeitsweise.offline]: weiterarbeiten
/// auf dem zuletzt geladenen Stand des gemeinsamen Ordners, Übertragung
/// nach dem Wiederverbinden – nie den alten lokalen Ordner.
///
/// Der Stempel liegt als Datei im [geraeteOrdner] (Datenbereich der App,
/// z. B. Application Support). „Gerät leeren“ entfernt ihn mit.
class LokalerStand {
  LokalerStand(this.geraeteOrdner, {required this.app, DateTime Function()? uhr})
      : _uhr = uhr ?? DateTime.now;

  static const String dateiname = 'svg_lokaler_stand.json';
  static const String verworfenUnterordner = 'backups/verworfene_lokale_kopie';
  static const String lesekopieUnterordner = 'lesekopie';
  static const String getrenntHinweisDatei = 'NICHT_MEHR_BENUTZT.txt';

  /// Datenbereich der App auf diesem Gerät (nicht der Datenordner).
  final Directory geraeteOrdner;
  final String app;
  final DateTime Function() _uhr;

  String get _sep => Platform.pathSeparator;

  File get datei => File('${geraeteOrdner.path}$_sep$dateiname');

  Directory get verworfeneKopien => Directory(
      '${geraeteOrdner.path}$_sep${verworfenUnterordner.replaceAll('/', _sep)}');

  Directory get _lesekopien =>
      Directory('${geraeteOrdner.path}$_sep$lesekopieUnterordner');

  // ------------------------------------------------------------ Orte

  /// Ort eines Ordners im Dateisystem (für Stempel und Vergleich).
  static String ortVonOrdner(String pfad) {
    var p = pfad.trim();
    if (p.isEmpty) return '';
    try {
      p = Directory(p).absolute.path;
    } catch (_) {}
    return p.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '').toLowerCase();
  }

  /// Ort in der SVGCloud, z. B. `svgcloud:club-38`.
  static String ortVonCloud(String vereinsbereich) =>
      'svgcloud:${vereinsbereich.trim().toLowerCase()}';

  // ------------------------------------------------------------ Stempel

  Future<LokalerStempel?> lesen() async {
    try {
      if (!await datei.exists()) return null;
      return LokalerStempel.fromJson(jsonDecode(await datei.readAsString()));
    } catch (_) {
      return null;
    }
  }

  Future<void> _schreiben(LokalerStempel s) async {
    await geraeteOrdner.create(recursive: true);
    final text = const JsonEncoder.withIndent('  ').convert(s.toJson());
    final hilf = File('${datei.path}.tmp-$pid');
    await hilf.writeAsString(text, flush: true);
    try {
      await hilf.rename(datei.path);
    } on FileSystemException {
      await datei.writeAsString(text, flush: true);
      try {
        await hilf.delete();
      } on FileSystemException {}
    }
  }

  /// Vermerkt, dass der Stand dieses Geräts jetzt zum Ordner [ort] mit der
  /// Vereinskennung [kennung] gehört. Aufrufen nach jedem erfolgreichen
  /// Laden aus dem Ordner, nach dem Anlegen eines neuen Bestands und wenn
  /// [SchreibPruefung.neuStempeln] gesetzt ist. Betriebsart und Trennung
  /// bleiben erhalten, wenn nicht angegeben.
  Future<LokalerStempel> stempeln({
    required String ort,
    String kennung = '',
    String verein = '',
    String? betriebsart,
  }) async {
    final alt = await lesen();
    final s = LokalerStempel(
      app: app,
      ort: ort,
      kennung: kennung.trim(),
      verein: verein.trim(),
      betriebsart: betriebsart ?? alt?.betriebsart ?? '',
      getrennterOrdner: alt?.getrennterOrdner ?? '',
      getrenntAm: alt?.getrenntAm,
      seit: _uhr(),
    );
    await _schreiben(s);
    return s;
  }

  // ------------------------------------------------------------ Prüfen

  /// Darf der Stand dieses Geräts in den Ordner [ort] geschrieben werden?
  ///
  /// - [kennungImOrdner]: `VereinsPruefung.lesen(ordner)` bzw. aus der
  ///   SVGCloud; null = Ordner ohne `daten/verein.json`.
  /// - [kennungLesbar]: false, wenn die Kennung nicht gelesen werden konnte
  ///   (ohne Netz) → [SchreibStatus.nichtPruefbar].
  /// - [ordnerHatDaten]: liegt die Datei der App im Ordner schon?
  /// - [bewusstUebernehmen]: der Benutzer hat ausdrücklich bestätigt, den
  ///   Stand mitzunehmen (Umzug „Daten mitnehmen“, Ersteinrichtung,
  ///   Sicherung zurückspielen) → immer erlaubt, danach stempeln.
  ///
  /// Nur aufrufen, wenn der Stand des Geräts Inhalt hat – ein leerer Stand
  /// braucht keinen Schutz.
  Future<SchreibPruefung> pruefen({
    required String ort,
    required Vereinskennung? kennungImOrdner,
    bool kennungLesbar = true,
    bool ordnerHatDaten = false,
    bool bewusstUebernehmen = false,
  }) async {
    if (bewusstUebernehmen) {
      return SchreibPruefung(SchreibStatus.erlaubt, neuStempeln: true);
    }
    if (!kennungLesbar) {
      return SchreibPruefung(SchreibStatus.nichtPruefbar,
          grund: LokalerStandTexte.grundUnlesbar);
    }
    final k = kennungImOrdner?.kennung.trim() ?? '';
    final name = kennungImOrdner?.name ?? '';
    final s = await lesen();
    final sk = s?.kennung.trim() ?? '';
    final so = s?.ort ?? '';
    SchreibPruefung nein(String grund) =>
        SchreibPruefung(SchreibStatus.verweigert, grund: grund);

    if (s == null || (sk.isEmpty && so.isEmpty)) {
      return nein(LokalerStandTexte.grundNieAbgeglichen);
    }
    if (k.isNotEmpty) {
      // Die Kennung entscheidet – der Ort darf sich ändern (NAS neu
      // eingebunden, „Cloud 113-1“).
      if (sk == k) {
        return SchreibPruefung(SchreibStatus.erlaubt, neuStempeln: so != ort);
      }
      if (sk.isEmpty && so == ort && ordnerHatDaten) {
        // Kennung wurde inzwischen angelegt (z. B. von einer anderen App).
        return SchreibPruefung(SchreibStatus.erlaubt, neuStempeln: true);
      }
      return nein(sk.isEmpty
          ? LokalerStandTexte.grundAndererOrdner
          : LokalerStandTexte.grundAndereKennung(name));
    }
    // Ordner ohne Kennung
    if (sk.isNotEmpty) return nein(LokalerStandTexte.grundKennungFehlt);
    if (so != ort) return nein(LokalerStandTexte.grundAndererOrdner);
    if (!ordnerHatDaten) return nein(LokalerStandTexte.grundOrdnerLeer);
    return SchreibPruefung(SchreibStatus.erlaubt);
  }

  /// Legt den Stand dieses Geräts beiseite (nicht in den Ordner!), z. B. die
  /// Sicherung im Format der App, damit er sich wieder einlesen lässt.
  /// Liefert die angelegte Datei.
  Future<File> verwerfen(
    List<int> inhalt, {
    String endung = 'json',
    String grund = '',
  }) async {
    final ordner = verworfeneKopien;
    await ordner.create(recursive: true);
    String zwei(int n) => n.toString().padLeft(2, '0');
    final t = _uhr().toLocal();
    final stamm = '${Datenordner.dateinameSicher(app).replaceAll(' ', '_')}_'
        '${t.year}-${zwei(t.month)}-${zwei(t.day)}_'
        '${zwei(t.hour)}${zwei(t.minute)}${zwei(t.second)}';
    final datei = await Datenordner.freieDatei(ordner, '$stamm.$endung');
    await datei.writeAsBytes(inhalt, flush: true);
    final s = await lesen();
    final info = File('${datei.path}.info.json');
    try {
      await info.writeAsString(
          const JsonEncoder.withIndent('  ').convert({
            'app': app,
            'verworfenAm': t.toIso8601String(),
            'grund': grund,
            'stempel': s?.toJson(),
          }),
          flush: true);
    } on FileSystemException {
      // Hinweisdatei ist nur eine Hilfe
    }
    return datei;
  }

  // ------------------------------------------------------------ Betriebsart

  /// Nach dem Umzug in einen gemeinsamen Ordner (NAS, Cloud-Ordner,
  /// SVGCloud): stempelt den neuen Ort, trennt den bisherigen lokalen
  /// Datenordner und legt dort einen Hinweis ab. Ab jetzt nie wieder
  /// Rückfall auf ihn.
  Future<void> umzugAbgeschlossen({
    required String ort,
    String kennung = '',
    String verein = '',
    String? alterLokalerOrdner,
    String anzeigeOrt = '',
  }) async {
    final jetzt = _uhr();
    final alt = await lesen();
    final getrennt = (alterLokalerOrdner ?? '').trim();
    await _schreiben(LokalerStempel(
      app: app,
      ort: ort,
      kennung: kennung.trim(),
      verein: verein.trim(),
      betriebsart: 'gemeinsam',
      getrennterOrdner:
          getrennt.isNotEmpty ? ortVonOrdner(getrennt) : (alt?.getrennterOrdner ?? ''),
      getrenntAm: getrennt.isNotEmpty ? jetzt : alt?.getrenntAm,
      seit: jetzt,
    ));
    if (getrennt.isNotEmpty && await Directory(getrennt).exists()) {
      try {
        await File('$getrennt$_sep$getrenntHinweisDatei').writeAsString(
            'Dieser Ordner war bis ${GesamtsicherungFormat.zeitpunkt(jetzt)} der '
            'Datenordner von $app auf diesem Gerät.\n'
            'Seit dem Umzug${anzeigeOrt.isEmpty ? '' : ' nach $anzeigeOrt'} wird er '
            'nicht mehr benutzt – auch nicht bei Verbindungsabbruch.\n'
            'Er bleibt nur als Sicherung liegen und wird mit „Gerät leeren“ entfernt.\n',
            flush: true);
      } on FileSystemException {
        // Hinweis ist nur eine Hilfe
      }
    }
  }

  /// Der Benutzer hat ausdrücklich „Nur auf diesem Gerät“ gewählt (z. B.
  /// über die Ordnerwahl): ab jetzt lokaler Betrieb mit [ort].
  Future<void> aufLokalUmgestellt({
    required String ort,
    String kennung = '',
    String verein = '',
  }) async {
    await _schreiben(LokalerStempel(
      app: app,
      ort: ort,
      kennung: kennung.trim(),
      verein: verein.trim(),
      betriebsart: 'lokal',
      seit: _uhr(),
    ));
  }

  /// Darf die App den lokalen Ordner [pfad] als Datenordner benutzen?
  /// Nein, solange der gemeinsame Betrieb gilt oder [pfad] der getrennte
  /// frühere Ordner ist.
  Future<bool> darfLokalenOrdnerBenutzen(String pfad) async {
    final s = await lesen();
    if (s == null) return true;
    if (s.betriebsart == 'gemeinsam') return false;
    return s.getrennterOrdner.isEmpty || s.getrennterOrdner != ortVonOrdner(pfad);
  }

  /// Wie arbeitet die App jetzt? Im gemeinsamen Betrieb ohne Verbindung
  /// [Arbeitsweise.offline] (weiterarbeiten, später übertragen) – nie
  /// Rückfall auf den lokalen Ordner. [standVorhanden]: gibt es einen
  /// zuletzt geladenen Stand (z. B. Zwischenspeicher der SVGCloud)? Ohne
  /// Angabe wird im Ordner der Lesekopien nachgesehen.
  Future<Arbeitsweise> arbeitsweise({
    required bool gemeinsamGewaehlt,
    required bool erreichbar,
    bool? standVorhanden,
  }) async {
    Future<Arbeitsweise> ohne() async =>
        (standVorhanden ?? await _hatLesekopie())
            ? Arbeitsweise.offline
            : Arbeitsweise.keinStand;
    if (!gemeinsamGewaehlt) {
      final s = await lesen();
      // Gemeinsamer Betrieb vermerkt, aber kein Ordner gewählt (z. B.
      // Einstellung verloren): nicht stillschweigend lokal weiterarbeiten.
      if (s != null && s.betriebsart == 'gemeinsam') return ohne();
      return Arbeitsweise.lokal;
    }
    if (erreichbar) return Arbeitsweise.gemeinsam;
    return ohne();
  }

  // ------------------------------------------------------------ Lesekopie

  File _lesekopieDatei(String relPfad) {
    final name = relPfad
        .replaceAll('\\', '/')
        .split('/')
        .where((t) => t.trim().isNotEmpty)
        .map(Datenordner.dateinameSicher)
        .join('__');
    return File('${_lesekopien.path}$_sep$name.json');
  }

  Future<bool> _hatLesekopie() async {
    try {
      if (!await _lesekopien.exists()) return false;
      return await _lesekopien.list().any((e) => e is File && e.path.endsWith('.json'));
    } on FileSystemException {
      return false;
    }
  }

  /// Merkt sich den zuletzt geladenen Stand einer Datei des gemeinsamen
  /// Ordners (nach jedem Laden und Speichern aufrufen). Wird nie
  /// zurückgeschrieben, nur ohne Verbindung zum Lesen angezeigt.
  Future<void> lesekopieMerken(
    String relPfad,
    String text, {
    required String ort,
    String kennung = '',
    String pruefsumme = '',
  }) async {
    final f = _lesekopieDatei(relPfad);
    await f.parent.create(recursive: true);
    final inhalt = jsonEncode({
      'ort': ort,
      'kennung': kennung,
      'pruefsumme': pruefsumme,
      'zeit': _uhr().toUtc().toIso8601String(),
      'text': text,
    });
    final hilf = File('${f.path}.tmp-$pid');
    await hilf.writeAsString(inhalt, flush: true);
    try {
      await hilf.rename(f.path);
    } on FileSystemException {
      await f.writeAsString(inhalt, flush: true);
    }
  }

  /// Zuletzt geladener Stand von [relPfad] – nur vom selben Verein
  /// (Vereinskennung; ohne Angabe die des Stempels) oder, ohne Kennung, vom
  /// selben Ort [ort]. Nie der Stand eines anderen Ordners oder Vereins.
  Future<Lesekopie?> lesekopieLesen(
    String relPfad, {
    required String ort,
    String kennung = '',
  }) async {
    try {
      final f = _lesekopieDatei(relPfad);
      if (!await f.exists()) return null;
      final m = jsonDecode(await f.readAsString());
      if (m is! Map) return null;
      var k = kennung.trim();
      if (k.isEmpty) k = (await lesen())?.kennung ?? '';
      final mk = (m['kennung'] ?? '').toString();
      final passt = (k.isNotEmpty && mk.isNotEmpty) ? mk == k : (m['ort'] ?? '') == ort;
      if (!passt) return null;
      return Lesekopie(
        text: (m['text'] ?? '').toString(),
        zeit: DateTime.tryParse((m['zeit'] ?? '').toString())?.toLocal() ??
            DateTime.fromMillisecondsSinceEpoch(0),
        ort: ort,
        kennung: (m['kennung'] ?? '').toString(),
        pruefsumme: (m['pruefsumme'] ?? '').toString(),
      );
    } catch (_) {
      return null;
    }
  }
}
