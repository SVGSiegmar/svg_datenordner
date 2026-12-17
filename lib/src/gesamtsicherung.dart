import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'cloud_daten.dart';
import 'datenordner.dart';
import 'gemeinsame_daten.dart';
import 'ordner_liste.dart';
import 'ordner_umzug.dart';
import 'schreibsperre.dart';
import 'svgcloud.dart';
import 'vereinskennung.dart';
import 'zip_einfach.dart';
import 'zwischenspeicher.dart';

/// Gleiche Texte in allen vier Apps (Menüpunkt, Rückfragen, Meldungen).
class GesamtsicherungTexte {
  GesamtsicherungTexte._();

  /// Menüpunkt in den Einstellungen, Abschnitt „Datenordner“.
  static const String menue = 'Gesamtsicherung';
  static const String erstellen = 'Gesamtsicherung erstellen …';
  static const String zurueckspielen = 'Gesamtsicherung zurückspielen …';

  static const String erklaerung =
      'Eine Datei mit allen Daten des Vereins aus allen Apps: Daten, '
      'Dokumente, Rechnungen, Vorlagen, Begehungen, Logos, Benutzer und '
      'Sicherungen. Nicht enthalten sind nur die Einstellungen dieses Geräts '
      '(gewählter Ordner, Fenster, Schriftgröße).';

  static const String zielWaehlen =
      'Wohin soll die Gesamtsicherung gespeichert werden? Am besten auf einen '
      'USB-Stick oder ein anderes Laufwerk – nicht in den Datenordner.';

  static const String zielImDatenordner =
      'Der gewählte Ort liegt im Datenordner. Fällt die NAS oder der '
      'Cloud-Ordner aus, ist die Sicherung mit verloren. '
      'Trotzdem dort speichern?';

  static const String sicherungLaeuft =
      'Gesamtsicherung läuft – bitte warten. Andere Geräte können so lange '
      'nicht speichern.';

  static const String fertig = 'Sicherung fertig';

  static const String zurueckspielenWarnung =
      'Der jetzige Inhalt des Datenordners wird vollständig durch den Stand '
      'der Sicherung ersetzt. Vorher wird der jetzige Stand automatisch unter '
      'backups/vor_wiederherstellung/ gesichert. Alle Apps und Geräte laden '
      'danach neu.';

  static const String zurueckspielenLaeuft =
      'Gesamtsicherung wird zurückgespielt – bitte warten und die App nicht '
      'beenden.';

  static const String zurueckspielenKnopf = 'Jetzt zurückspielen';

  static const String zurueckspielenFertig =
      'Gesamtsicherung zurückgespielt. Die Daten werden neu geladen.';

  static const String abbrechen = 'Abbrechen';
}

enum GesamtsicherungFehlerArt {
  /// Der gewählte Zielordner liegt im Datenordner (Rückfrage nötig).
  zielImDatenordner,

  /// Datenordner nicht erreichbar.
  ordnerFehlt,

  /// Die Datei ist keine Gesamtsicherung.
  keineGesamtsicherung,

  /// Prüfsumme falsch, Datei unvollständig oder unlesbar.
  beschaedigt,

  /// Sicherung aus einer neueren Fassung des Bausteins.
  neuereVersion,

  /// Sicherung gehört zu einem anderen Verein – es wird nichts geändert.
  andererVerein,

  /// Verein nicht sicher erkennbar – Benutzer muss bestätigen.
  rueckfrageNoetig,

  /// Zurückspielen ohne Bestätigung aufgerufen.
  nichtBestaetigt,

  /// Vom Benutzer abgebrochen.
  abgebrochen,

  /// Lesen oder Schreiben gescheitert (Laufwerk voll, Verbindung weg …).
  schreibfehler,

  /// Die Schreibsperre ging während der Sicherung verloren.
  sperreVerloren,
}

/// Fehler der Gesamtsicherung mit fertigem Satz für die Meldung ([text]).
class GesamtsicherungFehler implements Exception {
  GesamtsicherungFehler(this.art, this.text);

  final GesamtsicherungFehlerArt art;
  final String text;

  @override
  String toString() => 'GesamtsicherungFehler(${art.name}): $text';
}

/// Letzter Abgleich eines Geräts mit dem Datenordner (ab 0.11.0).
///
/// Die Gartenbegehung schreibt nach jedem Abgleich mit
/// [GeraeteAbgleich.schreiben] eine kleine Datei
/// `geraete/<app>/<Gerätename>.json`. Die Gesamtsicherung zeigt daraus,
/// welches Gerät länger nicht verbunden war – dessen Begehungen fehlen
/// dann in der Sicherung.
///
/// Ab 0.11.1 auch für Geräte, die direkt mit der SVGCloud arbeiten
/// ([schreibenCloud]): `nochNichtImOrdner` = Änderungen, die ohne Netz im
/// Zwischenspeicher des Geräts warten.
class GeraeteAbgleich {
  GeraeteAbgleich({
    required this.app,
    required this.geraet,
    required this.zeitpunkt,
    this.anzahl = 0,
    this.nochNichtImOrdner = 0,
  });

  static const String format = 'svg-geraeteabgleich';

  final String app;
  final String geraet;
  final DateTime zeitpunkt;

  /// Zahl der Einträge (z. B. Begehungen) dieses Geräts im Datenordner.
  final int anzahl;

  /// Einträge, die beim Abgleich noch nicht in den Ordner geschrieben
  /// werden konnten.
  final int nochNichtImOrdner;

  int tageSeit(DateTime jetzt) => jetzt.difference(zeitpunkt).inDays;

  Map<String, dynamic> toJson() => {
        'format': format,
        'version': 1,
        'app': app,
        'geraet': geraet,
        'zeitpunkt': zeitpunkt.toUtc().toIso8601String(),
        'anzahl': anzahl,
        'nochNichtImOrdner': nochNichtImOrdner,
      };

  static GeraeteAbgleich? fromJson(Object? roh) {
    if (roh is! Map || roh['format'] != format) return null;
    final zeit = DateTime.tryParse((roh['zeitpunkt'] ?? '').toString());
    if (zeit == null) return null;
    int zahl(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
    return GeraeteAbgleich(
      app: (roh['app'] ?? '').toString(),
      geraet: (roh['geraet'] ?? '').toString(),
      zeitpunkt: zeit.toLocal(),
      anzahl: zahl(roh['anzahl']),
      nochNichtImOrdner: zahl(roh['nochNichtImOrdner']),
    );
  }

  /// Schreibt den Abgleich dieses Geräts. Jedes Gerät hat seine eigene
  /// Datei, deshalb ist keine Schreibsperre nötig.
  static Future<void> schreiben(
    Datenordner ordner, {
    required String app,
    required String geraet,
    int anzahl = 0,
    int nochNichtImOrdner = 0,
    DateTime? zeitpunkt,
  }) async {
    final eintrag = GeraeteAbgleich(
      app: app,
      geraet: geraet,
      zeitpunkt: zeitpunkt ?? DateTime.now(),
      anzahl: anzahl,
      nochNichtImOrdner: nochNichtImOrdner,
    );
    final datei = ordner.geraeteAbgleichDatei(app, geraet);
    await datei.parent.create(recursive: true);
    final text = const JsonEncoder.withIndent('  ').convert(eintrag.toJson());
    final hilf = File('${datei.path}.tmp-$pid');
    await hilf.writeAsString(text, flush: true);
    try {
      await hilf.rename(datei.path);
    } on FileSystemException {
      await datei.writeAsString(text, flush: true);
      try {
        await hilf.delete();
      } on FileSystemException {
        // bleibt liegen, schadet nicht
      }
    }
  }

  /// Wie [schreiben], aber für Geräte, die direkt mit der SVGCloud arbeiten
  /// (iPad, iPhone, Android über WebDAV oder Datei-API). Am besten nach
  /// jedem erfolgreichen [CloudGemeinsameDaten.nachholen] und beim Start
  /// aufrufen. Ohne Netz wird [SvgCloudOffline] geworfen – dann einfach
  /// beim nächsten Mal.
  static Future<void> schreibenCloud(
    SvgCloudSpeicher verbindung, {
    required String app,
    required String geraet,
    int anzahl = 0,
    int nochNichtImOrdner = 0,
    DateTime? zeitpunkt,
  }) async {
    final eintrag = GeraeteAbgleich(
      app: app,
      geraet: geraet,
      zeitpunkt: zeitpunkt ?? DateTime.now(),
      anzahl: anzahl,
      nochNichtImOrdner: nochNichtImOrdner,
    );
    final pfad = Datenordner.geraeteAbgleichPfad(app, geraet);
    final bytes = utf8.encode(
        const JsonEncoder.withIndent('  ').convert(eintrag.toJson()));
    for (var versuch = 0;; versuch++) {
      final vorhanden = await verbindung.datei(pfad);
      try {
        await verbindung.speichern(pfad, bytes,
            erwarteteFassung: vorhanden?.fassung ?? '');
        return;
      } on SvgCloudVersionKonflikt {
        if (versuch >= 2) rethrow;
      }
    }
  }

  /// Alle Abgleich-Dateien im Ordner `geraete/`, nach App und Gerät sortiert.
  static Future<List<GeraeteAbgleich>> alleLesen(Datenordner ordner) async {
    final wurzel = ordner.geraeteOrdner;
    final liste = <GeraeteAbgleich>[];
    if (!await wurzel.exists()) return liste;
    try {
      for (final e in await SvgOrdnerListe.eintraege(wurzel, rekursiv: true)) {
        if (e is! File || !e.path.toLowerCase().endsWith('.json')) continue;
        try {
          final g = fromJson(jsonDecode(await e.readAsString()));
          if (g != null) liste.add(g);
        } catch (_) {
          // unlesbare Datei übergehen
        }
      }
    } on FileSystemException {
      // Ordner nicht lesbar – leere Liste
    }
    liste.sort((a, b) {
      final x = a.app.toLowerCase().compareTo(b.app.toLowerCase());
      return x != 0 ? x : a.geraet.toLowerCase().compareTo(b.geraet.toLowerCase());
    });
    return liste;
  }
}

/// Ergebnis von [Gesamtsicherung.wartendeNachholen] (ab 0.11.1).
class WartendeAenderungen {
  WartendeAenderungen({required this.nachgeholt, required this.offen});

  /// Keine wartenden Änderungen auf diesem Gerät.
  static final WartendeAenderungen keine =
      WartendeAenderungen(nachgeholt: const [], offen: const {});

  /// Dateien, deren wartende Änderung jetzt hochgeladen wurde.
  final List<String> nachgeholt;

  /// Dateien, deren Änderung weiter nur auf diesem Gerät liegt, mit Grund.
  final Map<String, String> offen;

  bool get allesNachgeholt => offen.isEmpty;

  /// Satz für Bericht und Meldung (leer, wenn nichts offen ist).
  String get text {
    if (offen.isEmpty) return '';
    final z = StringBuffer(offen.length == 1
        ? 'Auf diesem Gerät wartet noch 1 Änderung auf die SVGCloud. Sie fehlt in der Sicherung:'
        : 'Auf diesem Gerät warten noch ${offen.length} Änderungen auf die SVGCloud. Sie fehlen in der Sicherung:');
    for (final e in offen.entries) {
      z.write('\n• ${e.key}: ${e.value}');
    }
    return z.toString();
  }
}

/// Bericht vor dem Sichern.
class GesamtsicherungBericht {
  GesamtsicherungBericht({
    required this.vereinsname,
    required this.vereinskennung,
    required this.anzahlDateien,
    required this.bytes,
    required this.geraete,
    required this.jetzt,
    required this.nichtVerbundenNach,
    WartendeAenderungen? wartende,
  }) : wartende = wartende ?? WartendeAenderungen.keine;

  /// Änderungen dieser App, die auf diesem Gerät noch auf die SVGCloud
  /// warten (ab 0.11.1).
  final WartendeAenderungen wartende;

  final String vereinsname;
  final String vereinskennung;
  final int anzahlDateien;
  final int bytes;
  final List<GeraeteAbgleich> geraete;
  final DateTime jetzt;
  final Duration nichtVerbundenNach;

  /// Geräte, deren letzter Abgleich länger als [nichtVerbundenNach]
  /// zurückliegt.
  List<GeraeteAbgleich> get langeNichtVerbunden => geraete
      .where((g) => jetzt.difference(g.zeitpunkt) > nichtVerbundenNach)
      .toList();

  bool get hatHinweise =>
      !wartende.allesNachgeholt ||
      langeNichtVerbunden.isNotEmpty ||
      geraete.any((g) => g.nochNichtImOrdner > 0);

  String get text {
    final z = StringBuffer();
    z.writeln(vereinsname.isEmpty
        ? 'Gesamtsicherung des Datenordners'
        : 'Gesamtsicherung für „$vereinsname“');
    z.writeln('${GesamtsicherungFormat.zahl(anzahlDateien)} '
        '${anzahlDateien == 1 ? 'Datei' : 'Dateien'}, '
        '${GesamtsicherungFormat.groesse(bytes)}');
    if (!wartende.allesNachgeholt) z.writeln(wartende.text);
    if (geraete.isEmpty) {
      z.writeln('Bisher hat sich kein Gerät mit eigenem Zwischenspeicher '
          '(Gartenbegehung, SVGCloud auf Tablet/Telefon) im Datenordner gemeldet.');
    } else {
      z.writeln('Letzter Abgleich der Geräte mit dem Datenordner:');
      for (final g in geraete) {
        final teile = <String>[
          '${g.app.isEmpty ? '' : '${g.app}: '}${g.geraet} – '
              '${GesamtsicherungFormat.zeitpunkt(g.zeitpunkt)}',
        ];
        final tage = g.tageSeit(jetzt);
        if (jetzt.difference(g.zeitpunkt) > nichtVerbundenNach) {
          teile.add('seit $tage Tagen nicht verbunden – was nur auf diesem '
              'Gerät liegt, fehlt in der Sicherung');
        }
        if (g.nochNichtImOrdner > 0) {
          teile.add('${g.nochNichtImOrdner} noch nicht im Datenordner '
              '(warten auf dem Gerät, fehlen in der Sicherung)');
        }
        z.writeln('• ${teile.join('; ')}');
      }
      if (hatHinweise) {
        z.writeln('Tipp: Diese Geräte kurz mit dem Datenordner verbinden '
            '(App öffnen, Netz an), dann erst sichern.');
      }
    }
    return z.toString().trimRight();
  }
}

/// Eine Datei laut `sicherung.json`.
class SicherungsDatei {
  SicherungsDatei({
    required this.pfad,
    required this.bytes,
    required this.sha256,
    this.geaendert,
  });

  /// Relativer Pfad im Datenordner, mit „/“ getrennt.
  final String pfad;
  final int bytes;
  final String sha256;
  final DateTime? geaendert;

  Map<String, dynamic> toJson() => {
        'pfad': pfad,
        'bytes': bytes,
        'sha256': sha256,
        if (geaendert != null) 'geaendert': geaendert!.toUtc().toIso8601String(),
      };
}

/// Inhalt einer geprüften Gesamtsicherung (Angaben aus `sicherung.json`).
class SicherungsInhalt {
  SicherungsInhalt({
    required this.datei,
    required this.verein,
    required this.vereinskennung,
    required this.zeitpunkt,
    required this.geraet,
    required this.app,
    required this.appVersion,
    required this.bausteinVersion,
    required this.dateien,
  });

  final File datei;
  final String verein;
  final String vereinskennung;
  final DateTime? zeitpunkt;
  final String geraet;
  final String app;
  final String appVersion;
  final String bausteinVersion;
  final List<SicherungsDatei> dateien;

  int get anzahlDateien => dateien.length;
  int get bytes => dateien.fold(0, (s, d) => s + d.bytes);

  /// „Sicherung vom 03.12.2026, 02:18 (Kleingartenverwaltung 8.2.0 an Mac-Büro)“
  String get beschreibung {
    final wann = zeitpunkt == null
        ? 'unbekanntem Datum'
        : GesamtsicherungFormat.zeitpunkt(zeitpunkt!);
    final von = [
      [app, appVersion].where((t) => t.isNotEmpty).join(' '),
      if (geraet.isNotEmpty) 'an $geraet',
    ].where((t) => t.isNotEmpty).join(' ');
    return 'Sicherung vom $wann${von.isEmpty ? '' : ' ($von)'}';
  }
}

/// Bericht vor dem Zurückspielen.
class WiederherstellungsBericht {
  WiederherstellungsBericht({
    required this.inhalt,
    required this.verein,
    required this.ersetzt,
    required this.unveraendert,
    required this.neu,
    required this.entfernt,
  });

  final SicherungsInhalt inhalt;

  /// Ergebnis der Vereinsprüfung (wie [VereinsPruefung]).
  final VereinsErgebnis verein;

  /// Dateien, die es jetzt gibt und die durch den Stand der Sicherung
  /// ersetzt werden.
  final int ersetzt;

  /// Dateien, die schon genau so im Datenordner liegen.
  final int unveraendert;

  /// Dateien, die es jetzt nicht (mehr) gibt und die zurückkommen.
  final int neu;

  /// Dateien, die nach der Sicherung dazugekommen sind und entfernt werden
  /// (sie bleiben in der Vorab-Sicherung erhalten).
  final int entfernt;

  bool get darfWeiter => verein.darfWeiter;
  bool get brauchtRueckfrage => verein.status == VereinsStatus.unklar;

  String get text {
    final z = StringBuffer();
    z.writeln(inhalt.beschreibung);
    if (inhalt.verein.isNotEmpty) z.writeln('Verein: ${inhalt.verein}');
    z.writeln('${GesamtsicherungFormat.zahl(inhalt.anzahlDateien)} Dateien, '
        '${GesamtsicherungFormat.groesse(inhalt.bytes)} – alle Prüfsummen stimmen.');
    if (verein.status == VereinsStatus.andererVerein) {
      z.writeln('Diese Sicherung gehört zu einem anderen Verein. '
          'Sie kann hier nicht zurückgespielt werden.');
      return z.toString().trimRight();
    }
    if (verein.status == VereinsStatus.unklar) {
      z.writeln(Gesamtsicherung.rueckfrageText(verein));
    }
    z.writeln('Beim Zurückspielen:');
    z.writeln('• $ersetzt ${ersetzt == 1 ? 'Datei wird' : 'Dateien werden'} '
        'durch den Stand der Sicherung ersetzt');
    z.writeln('• $neu ${neu == 1 ? 'Datei kommt' : 'Dateien kommen'} zurück');
    z.writeln('• $entfernt ${entfernt == 1 ? 'Datei ist' : 'Dateien sind'} '
        'später dazugekommen und ${entfernt == 1 ? 'wird' : 'werden'} entfernt');
    z.writeln('• $unveraendert unverändert');
    z.writeln('Der jetzige Stand wird vorher unter '
        'backups/vor_wiederherstellung/ gesichert.');
    return z.toString().trimRight();
  }
}

class GesamtsicherungErgebnis {
  GesamtsicherungErgebnis({
    required this.datei,
    required this.anzahlDateien,
    required this.bytes,
    required this.dauer,
  });

  final File datei;
  final int anzahlDateien;
  final int bytes;
  final Duration dauer;

  String get dateiname => datei.uri.pathSegments.last;

  String get text => '${GesamtsicherungTexte.fertig}: $dateiname – '
      '${GesamtsicherungFormat.zahl(anzahlDateien)} Dateien, '
      '${GesamtsicherungFormat.groesse(bytes)}. Alle Prüfsummen stimmen.';
}

class WiederherstellungsErgebnis {
  WiederherstellungsErgebnis({
    required this.inhalt,
    required this.vorabSicherung,
    required this.zurueckgespielt,
    required this.entfernt,
    required this.vereinskennung,
  });

  final SicherungsInhalt inhalt;

  /// Gesamtsicherung des Stands vor dem Zurückspielen (null, wenn der
  /// Datenordner leer war).
  final File? vorabSicherung;

  final int zurueckgespielt;
  final int entfernt;

  /// Vereinskennung nach dem Zurückspielen – die App merkt sie sich.
  final String vereinskennung;

  /// Immer true: Alle Apps laden danach neu. Andere Geräte erkennen die
  /// geänderte Prüfsumme der Dateien von selbst.
  bool get neuLadenNoetig => true;

  String get text => '${GesamtsicherungTexte.zurueckspielenFertig}\n'
      '${inhalt.beschreibung}: ${GesamtsicherungFormat.zahl(zurueckgespielt)} '
      'Dateien zurückgespielt'
      '${entfernt > 0 ? ', $entfernt später dazugekommene entfernt' : ''}.'
      '${vorabSicherung == null ? '' : '\nVorheriger Stand: backups/vor_wiederherstellung/${vorabSicherung!.uri.pathSegments.last}'}';
}

/// Zahlen, Größen und Zeitpunkte für die Meldungen.
class GesamtsicherungFormat {
  GesamtsicherungFormat._();

  static String zahl(int n) {
    final s = n.abs().toString();
    final b = StringBuffer(n < 0 ? '-' : '');
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
      b.write(s[i]);
    }
    return b.toString();
  }

  static String groesse(int bytes) {
    const kb = 1024, mb = 1024 * 1024, gb = 1024 * 1024 * 1024;
    String komma(double x) => x.toStringAsFixed(1).replaceAll('.', ',');
    if (bytes >= gb) return '${komma(bytes / gb)} GB';
    if (bytes >= mb) return '${komma(bytes / mb)} MB';
    if (bytes >= kb) return '${(bytes / kb).ceil()} KB';
    return '$bytes Bytes';
  }

  static String zeitpunkt(DateTime t) {
    final l = t.toLocal();
    String zwei(int n) => n.toString().padLeft(2, '0');
    return '${zwei(l.day)}.${zwei(l.month)}.${l.year}, '
        '${zwei(l.hour)}:${zwei(l.minute)}';
  }
}

/// Gesamtsicherung und Wiederherstellung des ganzen Datenordners (ab 0.11.0).
///
/// Grundsatz: Alles, was ein Verein braucht, liegt im Datenordner. Eine
/// Gesamtsicherung ist eine ZIP-Datei mit dem ganzen Ordner und einer
/// `sicherung.json` (Verein, Vereinskennung, Zeitpunkt, Gerät, App, Version,
/// Prüfsumme je Datei). Ausgenommen sind nur `locks/`, der NAS-Papierkorb
/// (`#recycle`, `@eaDir`), Hilfsdateien (wie bei [OrdnerUmzug]),
/// `backups/vor_wiederherstellung/` und frühere Gesamtsicherungen im Ordner.
///
/// Für „Nur auf diesem Gerät“ dieselbe Klasse mit dem lokalen Datenordner
/// der App verwenden.
///
/// Ablauf Erstellen: [bericht] anzeigen → Ziel wählen lassen →
/// [liegtImDatenordner] prüfen (Rückfrage) → [erstellen].
///
/// Ablauf Zurückspielen: Datei wählen lassen → [zurueckspielenPruefen]
/// (Bericht, ändert nichts) → Bestätigung → [zurueckspielen] → neu laden.
class Gesamtsicherung {
  Gesamtsicherung(
    this.ordner, {
    required this.app,
    this.appVersion = '',
    this.benutzer = '',
    this.vereinsname = '',
    String? geraet,
    this.warteZeit = const Duration(seconds: 30),
    DateTime Function()? uhr,
  })  : geraet = geraet ?? _rechnername(),
        _uhr = uhr ?? DateTime.now;

  static const String bausteinVersion = '0.15.0';
  static const String format = 'svg-gesamtsicherung';
  static const int formatVersion = 1;

  /// Im ZIP liegt der Datenordner unter diesem Ordner, daneben die
  /// `sicherung.json`.
  static const String inhaltOrdner = 'datenordner';
  static const String angabenDatei = 'sicherung.json';
  static const String dateinameAnfang = 'Gesamtsicherung_';
  static const String vorWiederherstellung = 'backups/vor_wiederherstellung';
  static const Duration standardNichtVerbundenNach = Duration(days: 14);

  final Datenordner ordner;
  final String app;
  final String appVersion;
  final String benutzer;

  /// Vereinsname, falls `daten/verein.json` fehlt.
  final String vereinsname;
  final String geraet;

  /// Wie lange auf die Schreibsperre gewartet wird.
  final Duration warteZeit;

  final DateTime Function() _uhr;

  static const String _zwischenAnfang = '.svg-wiederherstellung';
  static const Duration _auffrischenNach = Duration(seconds: 20);

  // ---------------------------------------------------------------- Dateien

  static String _normal(String pfad) {
    var p = pfad.trim();
    try {
      p = Directory(p).absolute.path;
    } catch (_) {}
    return p.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '').toLowerCase();
  }

  /// true, wenn [zielOrdner] der Datenordner selbst ist oder darin liegt.
  bool liegtImDatenordner(String zielOrdner) {
    final w = _normal(ordner.wurzel);
    final z = _normal(zielOrdner);
    if (w.isEmpty || z.isEmpty) return false;
    if (z == w || z.startsWith('$w/')) return true;
    // Auch über Verknüpfungen (z. B. /Volumes/… und ~/NAS) erkennen.
    try {
      final wEcht = _normal(Directory(ordner.wurzel).resolveSymbolicLinksSync());
      final zEcht = _normal(Directory(zielOrdner).resolveSymbolicLinksSync());
      return zEcht == wEcht || zEcht.startsWith('$wEcht/');
    } catch (_) {
      return false;
    }
  }

  File _datei(String relativ) => File('${ordner.wurzel}${Platform.pathSeparator}'
      '${relativ.replaceAll('/', Platform.pathSeparator)}');

  static bool _istGesamtsicherungsDatei(String name) =>
      name.startsWith(dateinameAnfang) && name.toLowerCase().endsWith('.zip');

  /// Alle zu sichernden Dateien als relative Pfade (mit „/“), sortiert.
  Future<List<String>> _dateien() async {
    final wurzel = Directory(ordner.wurzel);
    final ergebnis = <String>[];
    Future<void> gehe(Directory d, String relativ) async {
      for (final e in await SvgOrdnerListe.eintraege(d)) {
        final name = e.path
            .replaceAll('\\', '/')
            .split('/')
            .where((t) => t.isNotEmpty)
            .last;
        final pfad = relativ.isEmpty ? name : '$relativ/$name';
        if (e is Directory) {
          if (OrdnerUmzug.ausgelasseneOrdner.contains(name)) continue;
          if (name.startsWith(_zwischenAnfang)) continue;
          if (pfad == vorWiederherstellung) continue;
          await gehe(e, pfad);
        } else if (e is File) {
          if (OrdnerUmzug.istHilfsdatei(name)) continue;
          if (_istGesamtsicherungsDatei(name)) continue;
          ergebnis.add(pfad);
        }
      }
    }

    await gehe(wurzel, '');
    ergebnis.sort();
    return ergebnis;
  }

  Future<void> _ordnerPruefen() async {
    if (!await ordner.erreichbar()) {
      throw GesamtsicherungFehler(
          GesamtsicherungFehlerArt.ordnerFehlt,
          'Der Datenordner ist nicht erreichbar (${ordner.wurzel}). '
          'Ist die NAS eingeschaltet und verbunden?');
    }
  }

  Schreibsperre _sperre() => Schreibsperre(
        ordner.schreibsperreDatei,
        app: '$app (Gesamtsicherung)',
        rechner: geraet,
        benutzer: benutzer,
      );

  static String _rechnername() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return 'unbekannt';
    }
  }

  /// Dateiname `Gesamtsicherung_<Verein>_<JJJJ-MM-TT_HHMM>.zip`.
  static String dateiname(String verein, DateTime zeit) {
    var kurz = Datenordner.dateinameSicher(verein.isEmpty ? 'Verein' : verein)
        .replaceAll('.', '')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (kurz.isEmpty) kurz = 'Verein';
    String zwei(int n) => n.toString().padLeft(2, '0');
    final l = zeit.toLocal();
    return '$dateinameAnfang${kurz}_${l.year}-${zwei(l.month)}-${zwei(l.day)}_'
        '${zwei(l.hour)}${zwei(l.minute)}.zip';
  }

  static const _schonGepackt = {
    'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'heif', 'zip', 'gz', '7z',
    'mp4', 'mov', 'm4a', 'mp3', 'docx', 'xlsx', 'pptx', 'kgvbak',
  };

  static bool _lohntPacken(String pfad) {
    final punkt = pfad.lastIndexOf('.');
    if (punkt < 0 || punkt < pfad.lastIndexOf('/')) return true;
    return !_schonGepackt.contains(pfad.substring(punkt + 1).toLowerCase());
  }

  // ----------------------------------------------------------------- Bericht

  /// Bericht vor dem Sichern: Größe, Anzahl Dateien, letzter Abgleich je
  /// Gerät. Ändert nichts.
  ///
  /// [wartende]: Ergebnis von [wartendeNachholen], wenn diese App auf
  /// diesem Gerät mit der SVGCloud arbeitet.
  Future<GesamtsicherungBericht> bericht({
    Duration nichtVerbundenNach = standardNichtVerbundenNach,
    WartendeAenderungen? wartende,
  }) async {
    await _ordnerPruefen();
    final dateien = await _dateien();
    var bytes = 0;
    for (final rel in dateien) {
      try {
        bytes += await _datei(rel).length();
      } on FileSystemException {
        // Größe unbekannt
      }
    }
    final kennung = await VereinsPruefung.lesen(ordner);
    return GesamtsicherungBericht(
      vereinsname: (kennung != null && kennung.name.isNotEmpty)
          ? kennung.name
          : vereinsname,
      vereinskennung: kennung?.kennung ?? '',
      anzahlDateien: dateien.length,
      bytes: bytes,
      geraete: await GeraeteAbgleich.alleLesen(ordner),
      jetzt: _uhr(),
      nichtVerbundenNach: nichtVerbundenNach,
      wartende: wartende,
    );
  }

  /// Lädt Änderungen hoch, die auf diesem Gerät ohne Netz im Zwischenspeicher
  /// warten (SVGCloud, ab 0.11.1). Vor [bericht] aufrufen und das Ergebnis
  /// dort übergeben. Konflikte werden nicht aufgelöst, sondern gemeldet –
  /// die App klärt sie wie gewohnt („Neu laden“ / „Meine Fassung speichern“).
  ///
  /// Ab 0.15.0 auch für den gemeinsamen Ordner ([ordnerDaten],
  /// [ordnerDokumente]).
  static Future<WartendeAenderungen> wartendeNachholen(
    Iterable<CloudGemeinsameDaten> dateien, {
    Iterable<ZwischenspeicherDaten> ordnerDaten = const [],
    Map<DateiZwischenspeicher, Datenordner> ordnerDokumente = const {},
  }) async {
    final nachgeholt = <String>[];
    final offen = <String, String>{};
    for (final d in ordnerDaten) {
      if (!await d.hatAusstehendes()) continue;
      final rel = d.daten.datei.uri.pathSegments.last;
      final n = await d.nachholen();
      if (n.erledigt) {
        nachgeholt.add(rel);
      } else {
        offen[rel] = n.status == NachholStatus.ohneVerbindung
            ? 'keine Verbindung zum Datenordner'
            : n.grund;
      }
    }
    for (final e in ordnerDokumente.entries) {
      final vorher = await e.key.anzahl();
      if (vorher == 0) continue;
      final n = await e.key.nachholen(e.value);
      if (n.erledigt) {
        nachgeholt.add('$vorher Dokumente');
      } else {
        offen['$vorher Dokumente'] = n.status == NachholStatus.ohneVerbindung
            ? 'keine Verbindung zum Datenordner'
            : n.grund;
      }
    }
    for (final d in dateien) {
      if (!await d.hatAusstehendes()) continue;
      try {
        await d.nachholen();
        nachgeholt.add(d.pfad);
      } on SvgCloudOffline {
        offen[d.pfad] = 'keine Verbindung zur SVGCloud';
      } on DatenWurdenGeaendert {
        offen[d.pfad] = 'inzwischen auf einem anderen Gerät geändert – in der '
            'App „Neu laden“ oder „Meine Fassung speichern“ wählen';
      } on SvgCloudFehler catch (f) {
        offen[d.pfad] = f.meldung;
      }
    }
    return WartendeAenderungen(nachgeholt: nachgeholt, offen: offen);
  }

  // --------------------------------------------------------------- Erstellen

  /// Erstellt die Gesamtsicherung in [zielOrdner].
  ///
  /// Liegt das Ziel im Datenordner, wird ohne [imDatenordnerBestaetigt]
  /// [GesamtsicherungFehler] mit `zielImDatenordner` geworfen (Rückfrage mit
  /// [GesamtsicherungTexte.zielImDatenordner], dann erneut aufrufen).
  ///
  /// Hält während des Packens die gemeinsame Schreibsperre. Nach dem
  /// Schreiben wird das ZIP neu geöffnet und jede Prüfsumme verglichen; erst
  /// dann kommt das Ergebnis zurück. Bei Fehler oder Abbruch bleibt keine
  /// halbe Datei liegen.
  Future<GesamtsicherungErgebnis> erstellen(
    String zielOrdner, {
    bool imDatenordnerBestaetigt = false,
    void Function(int erledigt, int gesamt)? fortschritt,
    bool Function()? abbrechen,
  }) async {
    if (zielOrdner.trim().isEmpty) {
      throw ArgumentError('Kein Zielordner angegeben.');
    }
    await _ordnerPruefen();
    if (liegtImDatenordner(zielOrdner) && !imDatenordnerBestaetigt) {
      throw GesamtsicherungFehler(GesamtsicherungFehlerArt.zielImDatenordner,
          GesamtsicherungTexte.zielImDatenordner);
    }
    final sperre = _sperre();
    await sperre.erwerben(warteZeit: warteZeit);
    try {
      return await _packen(Directory(zielOrdner), sperre,
          fortschritt: fortschritt, abbrechen: abbrechen);
    } finally {
      await sperre.freigeben();
    }
  }

  Future<void> _sperreHalten(Schreibsperre sperre) async {
    if (!await sperre.auffrischen()) {
      throw GesamtsicherungFehler(
          GesamtsicherungFehlerArt.sperreVerloren,
          'Eine andere App hat während der Sicherung gespeichert. '
          'Bitte die Gesamtsicherung noch einmal starten.');
    }
  }

  Future<GesamtsicherungErgebnis> _packen(
    Directory ziel,
    Schreibsperre sperre, {
    void Function(int erledigt, int gesamt)? fortschritt,
    bool Function()? abbrechen,
  }) async {
    final start = _uhr();
    final uhrStart = DateTime.now();
    final kennung = await VereinsPruefung.lesen(ordner);
    final verein =
        (kennung != null && kennung.name.isNotEmpty) ? kennung.name : vereinsname;
    final dateien = await _dateien();

    File? hilf;
    ZipSchreiber? zip;
    var fertig = false;
    try {
      await ziel.create(recursive: true);
      final zipDatei = await Datenordner.freieDatei(ziel, dateiname(verein, start));
      final h = File('${zipDatei.path}.tmp-$pid');
      hilf = h;
      final z = await ZipSchreiber.oeffnen(h);
      zip = z;
      final liste = <SicherungsDatei>[];
      var bytes = 0;
      var aufgefrischt = DateTime.now();
      for (var i = 0; i < dateien.length; i++) {
        if (abbrechen != null && abbrechen()) {
          throw GesamtsicherungFehler(GesamtsicherungFehlerArt.abgebrochen,
              'Die Gesamtsicherung wurde abgebrochen. Es wurde keine Datei angelegt.');
        }
        final rel = dateien[i];
        final datei = _datei(rel);
        Uint8List inhalt;
        DateTime geaendert;
        try {
          inhalt = await datei.readAsBytes();
          geaendert = await datei.lastModified();
        } on FileSystemException catch (f) {
          throw GesamtsicherungFehler(
              GesamtsicherungFehlerArt.schreibfehler,
              '„$rel“ konnte nicht gelesen werden (${f.message}). '
              'Es wurde keine Sicherung angelegt.');
        }
        await z.hinzufuegen('$inhaltOrdner/$rel', inhalt,
            geaendert: geaendert, komprimieren: _lohntPacken(rel));
        liste.add(SicherungsDatei(
          pfad: rel,
          bytes: inhalt.length,
          sha256: sha256.convert(inhalt).toString(),
          geaendert: geaendert,
        ));
        bytes += inhalt.length;
        if (DateTime.now().difference(aufgefrischt) > _auffrischenNach) {
          await _sperreHalten(sperre);
          aufgefrischt = DateTime.now();
        }
        fortschritt?.call(i + 1, dateien.length);
      }
      final angaben = <String, dynamic>{
        'format': format,
        'version': formatVersion,
        'verein': verein,
        'vereinskennung': kennung?.kennung ?? '',
        'zeitpunkt': start.toUtc().toIso8601String(),
        'geraet': geraet,
        'benutzer': benutzer,
        'app': app,
        'appVersion': appVersion,
        'bausteinVersion': bausteinVersion,
        'anzahlDateien': liste.length,
        'bytes': bytes,
        'ausgenommen': const [
          'locks/',
          '#recycle/, @eaDir/ (NAS-Papierkorb)',
          'Hilfsdateien (.DS_Store, ._*, *.lock, *.tmp-*)',
          '$vorWiederherstellung/',
          'frühere Gesamtsicherung_*.zip',
        ],
        'dateien': liste.map((d) => d.toJson()).toList(),
      };
      await z.hinzufuegen(angabenDatei,
          utf8.encode(const JsonEncoder.withIndent('  ').convert(angaben)),
          geaendert: start);
      await z.schliessen();
      zip = null;

      // Neu öffnen und jede Prüfsumme vergleichen.
      final geprueft = await dateiPruefen(h);
      if (geprueft.anzahlDateien != liste.length) {
        throw GesamtsicherungFehler(GesamtsicherungFehlerArt.beschaedigt,
            'Die Sicherung ist unvollständig geschrieben worden.');
      }
      for (var i = 0; i < liste.length; i++) {
        if (geprueft.dateien[i].pfad != liste[i].pfad ||
            geprueft.dateien[i].sha256 != liste[i].sha256) {
          throw GesamtsicherungFehler(GesamtsicherungFehlerArt.beschaedigt,
              'Die Prüfsumme von „${liste[i].pfad}“ stimmt nach dem Schreiben nicht.');
        }
      }

      try {
        await h.rename(zipDatei.path);
      } on FileSystemException {
        await h.copy(zipDatei.path);
        try {
          await h.delete();
        } on FileSystemException {
          // bleibt liegen, schadet nicht
        }
      }
      fertig = true;
      return GesamtsicherungErgebnis(
        datei: zipDatei,
        anzahlDateien: liste.length,
        bytes: bytes,
        dauer: DateTime.now().difference(uhrStart),
      );
    } on FileSystemException catch (f) {
      throw GesamtsicherungFehler(
          GesamtsicherungFehlerArt.schreibfehler,
          'Die Sicherung konnte nicht geschrieben werden (${f.message}'
          '${f.path == null ? '' : ', ${f.path}'}). '
          'Ist das Laufwerk voll oder nicht mehr verbunden? '
          'Es wurde keine Sicherung angelegt.');
    } finally {
      if (!fertig) {
        await zip?.verwerfen();
        final h = hilf;
        if (h != null) {
          try {
            if (await h.exists()) await h.delete();
          } on FileSystemException {
            // Laufwerk weg – bleibt liegen
          }
        }
      }
    }
  }

  // ------------------------------------------------------------------ Prüfen

  static GesamtsicherungFehler _beschaedigt([String? was]) =>
      GesamtsicherungFehler(
          GesamtsicherungFehlerArt.beschaedigt,
          'Die Gesamtsicherung ist beschädigt oder unvollständig'
          '${was == null ? '' : ' ($was)'}. Bitte eine andere Sicherung wählen.');

  static bool _pfadZulaessig(String pfad) {
    if (pfad.isEmpty || pfad.startsWith('/') || pfad.contains('\\')) {
      return false;
    }
    if (RegExp(r'^[a-zA-Z]:').hasMatch(pfad)) return false;
    for (final teil in pfad.split('/')) {
      if (teil.isEmpty || teil == '.' || teil == '..') return false;
    }
    return true;
  }

  static Future<SicherungsInhalt> _angabenLesen(
      File zipDatei, ZipLeser leser) async {
    ZipEintrag? eintrag;
    for (final e in leser.eintraege) {
      if (e.name == angabenDatei) eintrag = e;
    }
    if (eintrag == null) {
      throw GesamtsicherungFehler(GesamtsicherungFehlerArt.keineGesamtsicherung,
          'Die Datei ist keine Gesamtsicherung (sicherung.json fehlt).');
    }
    final Map<String, dynamic> m;
    try {
      final roh = jsonDecode(utf8.decode(await leser.lesen(eintrag)));
      if (roh is! Map) throw const FormatException();
      m = Map<String, dynamic>.from(roh);
    } on FormatException {
      throw _beschaedigt('sicherung.json');
    }
    if (m['format'] != format) {
      throw GesamtsicherungFehler(GesamtsicherungFehlerArt.keineGesamtsicherung,
          'Die Datei ist keine Gesamtsicherung.');
    }
    final version = m['version'];
    if (version is! num || version.toInt() > formatVersion) {
      throw GesamtsicherungFehler(
          GesamtsicherungFehlerArt.neuereVersion,
          'Die Gesamtsicherung stammt aus einer neueren App-Version. '
          'Bitte zuerst die App aktualisieren.');
    }
    final dateien = <SicherungsDatei>[];
    final roheListe = m['dateien'];
    if (roheListe is! List) throw _beschaedigt('Dateiliste');
    for (final r in roheListe) {
      if (r is! Map) throw _beschaedigt('Dateiliste');
      final pfad = (r['pfad'] ?? '').toString();
      final sha = (r['sha256'] ?? '').toString();
      final bytes = r['bytes'];
      if (!_pfadZulaessig(pfad) || sha.length != 64 || bytes is! num) {
        throw _beschaedigt('Dateiliste');
      }
      dateien.add(SicherungsDatei(
        pfad: pfad,
        bytes: bytes.toInt(),
        sha256: sha,
        geaendert: DateTime.tryParse((r['geaendert'] ?? '').toString()),
      ));
    }
    String s(String k) => (m[k] ?? '').toString();
    return SicherungsInhalt(
      datei: zipDatei,
      verein: s('verein'),
      vereinskennung: s('vereinskennung'),
      zeitpunkt: DateTime.tryParse(s('zeitpunkt'))?.toLocal(),
      geraet: s('geraet'),
      app: s('app'),
      appVersion: s('appVersion'),
      bausteinVersion: s('bausteinVersion'),
      dateien: dateien,
    );
  }

  static Future<ZipLeser> _oeffnen(File zipDatei) async {
    if (!await zipDatei.exists()) {
      throw GesamtsicherungFehler(GesamtsicherungFehlerArt.keineGesamtsicherung,
          'Die Datei wurde nicht gefunden.');
    }
    try {
      return await ZipLeser.oeffnen(zipDatei);
    } on FormatException {
      throw _beschaedigt('keine lesbare ZIP-Datei');
    } on FileSystemException catch (f) {
      throw GesamtsicherungFehler(GesamtsicherungFehlerArt.schreibfehler,
          'Die Datei kann nicht geöffnet werden (${f.message}).');
    }
  }

  /// Geht alle Dateien der Sicherung durch, prüft jede Prüfsumme und ruft
  /// [jeDatei] mit dem Inhalt auf.
  static Future<SicherungsInhalt> _durchgehen(
    File zipDatei, {
    Future<void> Function(SicherungsDatei d, Uint8List inhalt)? jeDatei,
    void Function(int erledigt, int gesamt)? fortschritt,
    bool Function()? abbrechen,
  }) async {
    final leser = await _oeffnen(zipDatei);
    try {
      final inhalt = await _angabenLesen(zipDatei, leser);
      final eintraege = <String, ZipEintrag>{
        for (final e in leser.eintraege) e.name: e,
      };
      for (var i = 0; i < inhalt.dateien.length; i++) {
        if (abbrechen != null && abbrechen()) {
          throw GesamtsicherungFehler(GesamtsicherungFehlerArt.abgebrochen,
              'Abgebrochen. Der Datenordner ist unverändert.');
        }
        final d = inhalt.dateien[i];
        final e = eintraege['$inhaltOrdner/${d.pfad}'];
        if (e == null) throw _beschaedigt('„${d.pfad}“ fehlt');
        final Uint8List bytes;
        try {
          bytes = await leser.lesen(e);
        } on FormatException {
          throw _beschaedigt('„${d.pfad}“');
        }
        if (bytes.length != d.bytes ||
            sha256.convert(bytes).toString() != d.sha256) {
          throw _beschaedigt('Prüfsumme von „${d.pfad}“');
        }
        if (jeDatei != null) await jeDatei(d, bytes);
        fortschritt?.call(i + 1, inhalt.dateien.length);
      }
      return inhalt;
    } on FileSystemException catch (f) {
      throw GesamtsicherungFehler(GesamtsicherungFehlerArt.schreibfehler,
          'Die Sicherung konnte nicht gelesen werden (${f.message}).');
    } finally {
      await leser.schliessen();
    }
  }

  /// Prüft eine Gesamtsicherung vollständig (sicherung.json und jede
  /// Prüfsumme). Ändert nichts.
  static Future<SicherungsInhalt> dateiPruefen(
    File zipDatei, {
    void Function(int erledigt, int gesamt)? fortschritt,
  }) =>
      _durchgehen(zipDatei, fortschritt: fortschritt);

  // ----------------------------------------------------------- Zurückspielen

  /// Diese Pfade werden nie zurückgespielt.
  static bool _nichtZurueckspielen(String pfad) =>
      pfad == 'locks' ||
      pfad.startsWith('locks/') ||
      pfad.startsWith('$vorWiederherstellung/');

  VereinsErgebnis _vereinVergleichen(
      SicherungsInhalt s, Vereinskennung? imOrdner, String eigeneKennung,
      {required bool ordnerHatDateien}) {
    final kennungOrdner = (imOrdner?.kennung ?? '').trim();
    final referenz = kennungOrdner.isNotEmpty ? kennungOrdner : eigeneKennung.trim();
    final referenzName =
        (imOrdner != null && imOrdner.name.isNotEmpty) ? imOrdner.name : vereinsname;
    final kennungSicherung = s.vereinskennung.trim();

    VereinsErgebnis nachName() {
      if (referenzName.trim().isEmpty || s.verein.trim().isEmpty) {
        return ordnerHatDateien
            ? VereinsErgebnis(VereinsStatus.unklar, nameImOrdner: s.verein)
            : VereinsErgebnis(VereinsStatus.ordnerLeer, nameImOrdner: s.verein);
      }
      if (VereinsPruefung.gleicherName(referenzName, s.verein)) {
        return VereinsErgebnis(VereinsStatus.gleicherVerein,
            nameImOrdner: s.verein);
      }
      if (VereinsPruefung.aehnlicherName(referenzName, s.verein)) {
        return VereinsErgebnis(VereinsStatus.unklar,
            nameImOrdner: s.verein, grund: 'nameAehnlich');
      }
      return VereinsErgebnis(VereinsStatus.andererVerein, nameImOrdner: s.verein);
    }

    if (referenz.isEmpty || kennungSicherung.isEmpty) return nachName();
    if (referenz == kennungSicherung) {
      return VereinsErgebnis(VereinsStatus.gleicherVerein, nameImOrdner: s.verein);
    }
    final aehnlich = referenzName.trim().isNotEmpty &&
        (VereinsPruefung.gleicherName(referenzName, s.verein) ||
            VereinsPruefung.aehnlicherName(referenzName, s.verein));
    return VereinsErgebnis(
      aehnlich ? VereinsStatus.unklar : VereinsStatus.andererVerein,
      nameImOrdner: s.verein,
      grund: 'kennungNeu',
    );
  }

  /// Satz für die Rückfrage, wenn der Verein der Sicherung nicht sicher
  /// erkennbar ist.
  static String rueckfrageText(VereinsErgebnis v) {
    final name = v.nameImOrdner;
    if (v.grund == 'kennungNeu') {
      return 'Die Sicherung gehört zu „$name“, hat aber eine andere '
          'Vereinskennung als dieser Datenordner. Ist das wirklich eine '
          'Sicherung des eigenen Vereins? Nur dann bestätigen.';
    }
    if (v.grund == 'nameAehnlich') {
      return 'In der Sicherung steht „$name“ – ähnlich, aber nicht gleich '
          'geschrieben wie hier. Ist das derselbe Verein? Nur dann bestätigen.';
    }
    return 'Der Verein der Sicherung ist nicht sicher erkennbar'
        '${name.isEmpty ? '' : ' („$name“)'}. Ist das eine Sicherung des '
        'eigenen Vereins? Nur dann bestätigen.';
  }

  /// Prüft eine Gesamtsicherung vor dem Zurückspielen: sicherung.json,
  /// alle Prüfsummen, Vereinskennung, und was ersetzt würde. Ändert nichts.
  ///
  /// [eigeneKennung]: die Vereinskennung, die sich die App gemerkt hat
  /// (wichtig, wenn der Datenordner noch leer ist).
  Future<WiederherstellungsBericht> zurueckspielenPruefen(
    File zipDatei, {
    String eigeneKennung = '',
    void Function(int erledigt, int gesamt)? fortschritt,
  }) async {
    await _ordnerPruefen();
    final inhalt = await dateiPruefen(zipDatei, fortschritt: fortschritt);
    final aktuelle = await _dateien();
    final verein = _vereinVergleichen(
        inhalt, await VereinsPruefung.lesen(ordner), eigeneKennung,
        ordnerHatDateien: aktuelle.isNotEmpty);
    final soll = <String, SicherungsDatei>{
      for (final d in inhalt.dateien)
        if (!_nichtZurueckspielen(d.pfad)) d.pfad: d,
    };
    var ersetzt = 0, unveraendert = 0, entfernt = 0;
    final vorhanden = aktuelle.toSet();
    for (final rel in aktuelle) {
      final d = soll[rel];
      if (d == null) {
        entfernt++;
        continue;
      }
      try {
        final f = _datei(rel);
        if (await f.length() == d.bytes &&
            sha256.convert(await f.readAsBytes()).toString() == d.sha256) {
          unveraendert++;
        } else {
          ersetzt++;
        }
      } on FileSystemException {
        ersetzt++;
      }
    }
    final neu = soll.keys.where((p) => !vorhanden.contains(p)).length;
    return WiederherstellungsBericht(
      inhalt: inhalt,
      verein: verein,
      ersetzt: ersetzt,
      unveraendert: unveraendert,
      neu: neu,
      entfernt: entfernt,
    );
  }

  /// Spielt eine Gesamtsicherung zurück – die einzige Stelle, an der der
  /// Datenordner bewusst überschrieben wird.
  ///
  /// 1. Nur mit [bestaetigt] (Rückfrage mit dem Text aus
  ///    [zurueckspielenPruefen]).
  /// 2. Sicherung und Vereinskennung werden erneut geprüft; anderer Verein →
  ///    `andererVerein`, nichts wird geändert. Unklarer Verein nur mit
  ///    [rueckfrageBestaetigt].
  /// 3. Unter der Schreibsperre: jetziger Stand als Gesamtsicherung nach
  ///    `backups/vor_wiederherstellung/`, dann Inhalt der Sicherung in einen
  ///    Zwischenordner entpacken (bis hier ist der Datenordner unverändert;
  ///    [abbrechen] wirkt nur hier), dann ersetzen. `locks/` und
  ///    `backups/vor_wiederherstellung/` bleiben unangetastet.
  /// 4. Danach jede Datei gegen ihre Prüfsumme nachprüfen.
  ///
  /// Anschließend muss die App ihre Daten neu laden.
  Future<WiederherstellungsErgebnis> zurueckspielen(
    File zipDatei, {
    required bool bestaetigt,
    bool rueckfrageBestaetigt = false,
    String eigeneKennung = '',
    void Function(int erledigt, int gesamt)? fortschritt,
    bool Function()? abbrechen,
  }) async {
    if (!bestaetigt) {
      throw GesamtsicherungFehler(GesamtsicherungFehlerArt.nichtBestaetigt,
          'Zurückspielen nur nach Bestätigung.');
    }
    await _ordnerPruefen();
    final inhalt = await dateiPruefen(zipDatei);
    final verein = _vereinVergleichen(
        inhalt, await VereinsPruefung.lesen(ordner), eigeneKennung,
        ordnerHatDateien: (await _dateien()).isNotEmpty);
    if (verein.status == VereinsStatus.andererVerein) {
      throw GesamtsicherungFehler(
          GesamtsicherungFehlerArt.andererVerein,
          'Diese Gesamtsicherung gehört zu einem anderen Verein'
          '${inhalt.verein.isEmpty ? '' : ' („${inhalt.verein}“)'}. '
          'Es wurde nichts verändert.');
    }
    if (verein.status == VereinsStatus.unklar && !rueckfrageBestaetigt) {
      throw GesamtsicherungFehler(GesamtsicherungFehlerArt.rueckfrageNoetig,
          rueckfrageText(verein));
    }

    final sperre = _sperre();
    await sperre.erwerben(warteZeit: warteZeit);
    try {
      // 1. Vorab-Sicherung des jetzigen Stands
      File? vorab;
      if ((await _dateien()).isNotEmpty) {
        final e = await _packen(
            Directory(_datei(vorWiederherstellung).path), sperre);
        vorab = e.datei;
      }
      final vorabText = vorab == null
          ? ''
          : ' Der Stand vor dem Zurückspielen liegt in '
              '$vorWiederherstellung/${vorab.uri.pathSegments.last}.';

      final soll = [
        for (final d in inhalt.dateien)
          if (!_nichtZurueckspielen(d.pfad)) d,
      ];
      final sollPfade = {for (final d in soll) d.pfad};

      // 2. In den Zwischenordner entpacken (Datenordner bleibt unverändert)
      final zwischen = Directory(_datei('$_zwischenAnfang-$pid').path);
      File imZwischen(String rel) => File('${zwischen.path}'
          '${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}');
      var aufgefrischt = DateTime.now();
      try {
        if (await zwischen.exists()) await zwischen.delete(recursive: true);
        await _durchgehen(
          zipDatei,
          abbrechen: abbrechen,
          fortschritt: fortschritt,
          jeDatei: (d, bytes) async {
            if (!sollPfade.contains(d.pfad)) return;
            final f = imZwischen(d.pfad);
            await f.parent.create(recursive: true);
            await f.writeAsBytes(bytes, flush: true);
            if (DateTime.now().difference(aufgefrischt) > _auffrischenNach) {
              await _sperreHalten(sperre);
              aufgefrischt = DateTime.now();
            }
          },
        );
      } on GesamtsicherungFehler catch (f) {
        await _entfernen(zwischen);
        if (f.art == GesamtsicherungFehlerArt.abgebrochen) {
          throw GesamtsicherungFehler(GesamtsicherungFehlerArt.abgebrochen,
              'Zurückspielen abgebrochen. Der Datenordner ist unverändert.');
        }
        throw GesamtsicherungFehler(
            f.art, '${f.text} Der Datenordner ist unverändert.');
      } on FileSystemException catch (f) {
        await _entfernen(zwischen);
        throw GesamtsicherungFehler(
            GesamtsicherungFehlerArt.schreibfehler,
            'Die Sicherung konnte nicht entpackt werden (${f.message}). '
            'Der Datenordner ist unverändert.');
      } catch (_) {
        await _entfernen(zwischen);
        rethrow;
      }

      // 3. Ersetzen – ab hier kein Abbruch mehr
      var entfernt = 0;
      try {
        await _sperreHalten(sperre);
        for (final rel in await _dateien()) {
          if (sollPfade.contains(rel)) continue;
          await _datei(rel).delete();
          entfernt++;
        }
        for (final d in soll) {
          final quelle = imZwischen(d.pfad);
          final ziel = _datei(d.pfad);
          await ziel.parent.create(recursive: true);
          final leererOrdner = Directory(ziel.path);
          if (await leererOrdner.exists()) {
            // Früher ein Ordner, in der Sicherung eine Datei
            await leererOrdner.delete();
          }
          try {
            await quelle.rename(ziel.path);
          } on FileSystemException {
            await quelle.copy(ziel.path);
          }
          final g = d.geaendert;
          if (g != null) {
            try {
              await ziel.setLastModified(g.toLocal());
            } on FileSystemException {
              // manche Laufwerke erlauben das nicht
            }
          }
          if (DateTime.now().difference(aufgefrischt) > _auffrischenNach) {
            await sperre.auffrischen();
            aufgefrischt = DateTime.now();
          }
        }
      } on FileSystemException catch (f) {
        throw GesamtsicherungFehler(
            GesamtsicherungFehlerArt.schreibfehler,
            'Das Zurückspielen wurde unterbrochen (${f.message}). '
            'Der Datenordner ist jetzt unvollständig.$vorabText '
            'Bitte diese Sicherung mit „Gesamtsicherung zurückspielen“ '
            'einspielen oder die gewählte Sicherung noch einmal zurückspielen.');
      } finally {
        await _entfernen(zwischen);
      }

      // 4. Nachprüfen
      final falsch = <String>[];
      for (final d in soll) {
        try {
          final bytes = await _datei(d.pfad).readAsBytes();
          if (sha256.convert(bytes).toString() != d.sha256) falsch.add(d.pfad);
        } on FileSystemException {
          falsch.add(d.pfad);
        }
      }
      if (falsch.isNotEmpty) {
        throw GesamtsicherungFehler(
            GesamtsicherungFehlerArt.beschaedigt,
            '${falsch.length} Dateien stimmen nach dem Zurückspielen nicht '
            '(z. B. „${falsch.first}“).$vorabText '
            'Bitte das Zurückspielen wiederholen.');
      }

      final kennungNeu = await VereinsPruefung.lesen(ordner);
      return WiederherstellungsErgebnis(
        inhalt: inhalt,
        vorabSicherung: vorab,
        zurueckgespielt: soll.length,
        entfernt: entfernt,
        vereinskennung: kennungNeu?.kennung ?? inhalt.vereinskennung,
      );
    } finally {
      await sperre.freigeben();
    }
  }

  static Future<void> _entfernen(Directory d) async {
    try {
      if (await d.exists()) await d.delete(recursive: true);
    } on FileSystemException {
      // bleibt liegen; wird von Sicherung und Umzug übergangen
    }
  }
}
