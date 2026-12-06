import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'datenordner.dart';
import 'gemeinsame_daten.dart';
import 'lokaler_stand.dart';
import 'schreibsperre.dart';
import 'vereinskennung.dart';

/// Ohne Verbindung und ohne zuletzt geladenen Stand – es gibt nichts, auf
/// dem weitergearbeitet werden könnte.
class OhneVerbindung implements Exception {
  OhneVerbindung([this.text = LokalerStandTexte.keinStand]);

  final String text;

  @override
  String toString() => 'OhneVerbindung: $text';
}

/// Die wartenden Änderungen gehörten nicht zu diesem Ordner/Verein und
/// wurden beiseitegelegt (nicht übertragen). Die App lädt neu.
class ZwischenstandVerworfen implements Exception {
  ZwischenstandVerworfen(this.grund, this.ablage);

  final String grund;
  final File? ablage;

  String get text => LokalerStandTexte.verworfen(grund, ablage: ablage?.path ?? '');

  @override
  String toString() => 'ZwischenstandVerworfen: $grund';
}

enum NachholStatus {
  /// Nichts wartete.
  nichtsOffen,

  /// Alles übertragen, der Zwischenspeicher ist leer.
  uebertragen,

  /// Weiter ohne Verbindung – bleibt im Zwischenspeicher.
  ohneVerbindung,

  /// Gerade speichert eine andere App (Schreibsperre) – später erneut.
  spaeter,

  /// Inzwischen hat ein anderes Gerät gespeichert. Die App fragt:
  /// „Neu laden“ ([ZwischenspeicherDaten.ausstehendVerwerfen]) oder
  /// „Meine Fassung speichern“ ([ZwischenspeicherDaten.meineFassungSpeichern]).
  konflikt,

  /// Gehörte nicht zu diesem Ordner/Verein – beiseitegelegt, nicht übertragen.
  verworfen,
}

class Nachholung {
  Nachholung(this.status, {this.grund = '', this.ablage, this.anzahl = 0});

  final NachholStatus status;
  final String grund;
  final File? ablage;

  /// Übertragene Einträge (Dateien beim [DateiZwischenspeicher]).
  final int anzahl;

  bool get erledigt =>
      status == NachholStatus.nichtsOffen || status == NachholStatus.uebertragen;
}

/// Eine JSON-Datei des gemeinsamen Ordners (NAS, Cloud-Ordner, WebDAV-
/// Laufwerk) mit Zwischenspeicher für die Arbeit ohne Verbindung (ab 0.15.0)
/// – das Gegenstück zu [CloudGemeinsameDaten] für Ordner.
///
/// - Mit Verbindung wie [GemeinsameDaten]; jeder gelesene und gespeicherte
///   Stand wird im Zwischenspeicher gemerkt.
/// - Ohne Verbindung liefert [lesen] den gemerkten Stand ([offline] = true),
///   und [aendern] arbeitet darauf weiter: die Änderung wartet im
///   Zwischenspeicher.
/// - [nachholen] überträgt sie, sobald der Ordner wieder erreichbar ist –
///   mit Prüfsumme (nie über eine fremde Änderung hinweg) und nur in den
///   Ordner desselben Vereins (Vereinskennung). Danach ist der
///   Zwischenspeicher für die Übertragung leer.
/// - Nie Rückfall auf einen lokalen Datenordner.
class ZwischenspeicherDaten {
  ZwischenspeicherDaten(
    this.daten, {
    Directory? zwischenspeicher,
    this.stand,
  })  : assert(zwischenspeicher != null || stand != null),
        zwischenspeicher = zwischenspeicher ??
            Directory('${stand!.geraeteOrdner.path}${Platform.pathSeparator}'
                '${LokalerStand.lesekopieUnterordner}');

  /// Die Datei im gemeinsamen Ordner.
  final GemeinsameDaten daten;

  /// Ordner auf diesem Gerät (Datenbereich der App) für gemerkten Stand und
  /// wartende Änderungen. Standard: `<Datenbereich>/lesekopie` des [stand].
  final Directory zwischenspeicher;

  /// Stempel dieses Geräts; nimmt verworfene Stände auf.
  final LokalerStand? stand;

  /// true, wenn der letzte Zugriff ohne Verbindung war.
  bool offline = false;

  static const JsonEncoder _encoder = JsonEncoder.withIndent('  ');

  Datenordner get ordner => daten.ordner;

  /// Ort des Ordners ([LokalerStand.ortVonOrdner]).
  String get ort => LokalerStand.ortVonOrdner(ordner.wurzel);

  String get _rel {
    final w = ordner.wurzel.replaceAll('\\', '/');
    final d = daten.datei.path.replaceAll('\\', '/');
    if (d.startsWith('$w/')) return d.substring(w.length + 1);
    return d.split('/').last;
  }

  String get _name => _rel
      .split('/')
      .where((t) => t.isNotEmpty)
      .map(Datenordner.dateinameSicher)
      .join('__');

  File get _standDatei =>
      File('${zwischenspeicher.path}${Platform.pathSeparator}$_name.json');
  File get _ausstehendDatei => File(
      '${zwischenspeicher.path}${Platform.pathSeparator}$_name.ausstehend.txt');

  // ------------------------------------------------------------ Hilfen

  Future<Map<String, dynamic>?> _lies(File f) async {
    try {
      if (!await f.exists()) return null;
      final m = jsonDecode(await f.readAsString());
      return m is Map ? Map<String, dynamic>.from(m) : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _schreib(File f, Map<String, dynamic> m) async {
    await f.parent.create(recursive: true);
    final text = jsonEncode(m);
    final hilf = File('${f.path}.tmp-$pid');
    await hilf.writeAsString(text, flush: true);
    try {
      await hilf.rename(f.path);
    } on FileSystemException {
      await f.writeAsString(text, flush: true);
    }
  }

  Future<String> _kennungImOrdner() async =>
      (await VereinsPruefung.lesen(ordner))?.kennung ?? '';

  Future<String> _kennungSicher() async {
    try {
      return await _kennungImOrdner();
    } catch (_) {
      return '';
    }
  }

  /// Gehört ein gemerkter Eintrag zu diesem Ordner? Ohne Verbindung: über
  /// den Stempel des Geräts oder den Ort.
  Future<bool> _gehoertHierher(Map<String, dynamic> m) async {
    final mk = (m['kennung'] ?? '').toString();
    final sk = (await stand?.lesen())?.kennung ?? '';
    if (mk.isNotEmpty && sk.isNotEmpty) return mk == sk;
    return (m['ort'] ?? '') == ort;
  }

  Future<void> _standMerken(String text, String pruefsumme, String kennung) =>
      _schreib(_standDatei, {
        'ort': ort,
        'kennung': kennung,
        'pruefsumme': pruefsumme,
        'zeit': DateTime.now().toUtc().toIso8601String(),
        'text': text,
      });

  DatenStand? _alsStand(String text) {
    try {
      final roh = jsonDecode(text);
      if (roh is! Map) return null;
      return DatenStand(
          Map<String, dynamic>.from(roh), GemeinsameDaten.pruefsummeVon(text));
    } catch (_) {
      return null;
    }
  }

  /// Gemerkter Stand: wartende Änderung, sonst zuletzt geladener Stand.
  Future<DatenStand?> _gemerkt() async {
    final a = await _lies(_ausstehendDatei);
    if (a != null && await _gehoertHierher(a)) {
      return _alsStand((a['text'] ?? '').toString());
    }
    final s = await _lies(_standDatei);
    if (s != null && await _gehoertHierher(s)) {
      return _alsStand((s['text'] ?? '').toString());
    }
    return null;
  }

  // ------------------------------------------------------------ Lesen/Ändern

  /// Liest den Stand. Ohne Verbindung den gemerkten Stand (mit wartenden
  /// Änderungen) und [offline] = true; ohne gemerkten Stand
  /// [OhneVerbindung].
  Future<DatenStand?> lesen() async {
    if (await ordner.erreichbar()) {
      try {
        final s = await daten.lesen();
        offline = false;
        if (s != null) {
          final text = await daten.datei.readAsString();
          await _standMerken(text, s.pruefsumme, await _kennungSicher());
        }
        if (await hatAusstehendes()) {
          // Noch nicht übertragen: die eigene Fassung zeigen, bis
          // [nachholen] gelaufen ist.
          return await _gemerkt() ?? s;
        }
        return s;
      } on FileSystemException {
        if (await ordner.erreichbar()) rethrow;
      }
    }
    offline = true;
    final g = await _gemerkt();
    if (g == null) throw OhneVerbindung();
    return g;
  }

  /// Ändert die Datei – mit Verbindung wie [GemeinsameDaten.aendern], ohne
  /// Verbindung auf dem gemerkten Stand; die Änderung wartet dann im
  /// Zwischenspeicher ([offline] = true, kein Fehler).
  ///
  /// Warten noch Änderungen und ist die Verbindung wieder da, wird zuerst
  /// [nachholen] versucht: bei Konflikt [DatenWurdenGeaendert], wenn sie
  /// nicht zum Verein gehörten [ZwischenstandVerworfen].
  Future<DatenStand> aendern(
    FutureOr<void> Function(Map<String, dynamic> daten) aenderung, {
    bool neuAnlegenErlaubt = false,
    Duration warteZeit = const Duration(seconds: 20),
    String? erwartetePruefsumme,
  }) async {
    if (await ordner.erreichbar()) {
      if (await hatAusstehendes()) {
        final n = await nachholen();
        if (n.status == NachholStatus.konflikt) {
          throw DatenWurdenGeaendert(daten.datei.path);
        }
        if (n.status == NachholStatus.verworfen) {
          throw ZwischenstandVerworfen(n.grund, n.ablage);
        }
        if (n.status == NachholStatus.uebertragen && erwartetePruefsumme != null) {
          // Die App kennt die Prüfsumme ihrer eigenen (wartenden) Fassung;
          // die ist jetzt der Stand im Ordner.
          final s = await _lies(_standDatei);
          final eigene = (s?['pruefsumme'] ?? '').toString();
          if (eigene.isNotEmpty) erwartetePruefsumme = eigene;
        }
      }
      if (!await hatAusstehendes()) {
        try {
          final s = await daten.aendern(aenderung,
              neuAnlegenErlaubt: neuAnlegenErlaubt,
              warteZeit: warteZeit,
              erwartetePruefsumme: erwartetePruefsumme);
          offline = false;
          final text = await daten.datei.readAsString();
          await _standMerken(text, s.pruefsumme, await _kennungSicher());
          return s;
        } on FileSystemException {
          if (await ordner.erreichbar()) rethrow;
        }
      }
    }
    // Ohne Verbindung (oder noch wartende Änderung): auf dem gemerkten Stand.
    offline = true;
    final basis = await _gemerkt();
    if (basis == null && !neuAnlegenErlaubt) throw OhneVerbindung();
    if (erwartetePruefsumme != null &&
        (basis?.pruefsumme ?? '') != erwartetePruefsumme) {
      throw DatenWurdenGeaendert(daten.datei.path);
    }
    final m = basis?.daten ?? <String, dynamic>{};
    await aenderung(m);
    final text = _encoder.convert(m);
    await _ausstehendMerken(text);
    return DatenStand(m, GemeinsameDaten.pruefsummeVon(text));
  }

  Future<void> _ausstehendMerken(String text) async {
    final alt = await _lies(_ausstehendDatei);
    final s = await _lies(_standDatei);
    await _schreib(_ausstehendDatei, {
      // Basis bleibt der Stand, auf dem die erste wartende Änderung aufbaut.
      'basis': alt?['basis'] ?? s?['pruefsumme'] ?? '',
      'kennung': alt?['kennung'] ?? s?['kennung'] ?? (await stand?.lesen())?.kennung ?? '',
      'ort': alt?['ort'] ?? s?['ort'] ?? ort,
      'seit': alt?['seit'] ?? DateTime.now().toUtc().toIso8601String(),
      'gespeichertAm': DateTime.now().toUtc().toIso8601String(),
      'text': text,
    });
  }

  // ------------------------------------------------------------ Nachholen

  /// Wartet eine Änderung auf die Übertragung?
  Future<bool> hatAusstehendes() => _ausstehendDatei.exists();

  /// Seit wann wartet die erste Änderung (null = nichts wartet)?
  Future<DateTime?> ausstehendSeit() async {
    final a = await _lies(_ausstehendDatei);
    return a == null ? null : DateTime.tryParse('${a['seit']}')?.toLocal();
  }

  /// Überträgt die wartende Änderung in den Ordner (mit Prüfsumme). Danach
  /// ist der Zwischenspeicher für die Übertragung leer. Gehört sie nicht
  /// zum Verein des Ordners, wird sie beiseitegelegt, nicht übertragen.
  Future<Nachholung> nachholen() async {
    final a = await _lies(_ausstehendDatei);
    if (a == null) {
      if (await _ausstehendDatei.exists()) {
        // unlesbar – beiseitelegen statt hängenbleiben
        final ablage = await _beiseite(await _ausstehendDatei.readAsBytes(),
            'Wartende Änderung war nicht lesbar.');
        await _ausstehendDatei.delete();
        return Nachholung(NachholStatus.verworfen,
            grund: 'Wartende Änderung war nicht lesbar.', ablage: ablage);
      }
      return Nachholung(NachholStatus.nichtsOffen);
    }
    if (!await ordner.erreichbar()) return Nachholung(NachholStatus.ohneVerbindung);
    try {
      final k = await _kennungImOrdner();
      final ak = (a['kennung'] ?? '').toString();
      String? grund;
      if (ak.isNotEmpty && k.isNotEmpty && ak != k) {
        grund = LokalerStandTexte.grundAndereKennung(
            (await VereinsPruefung.lesen(ordner))?.name ?? '');
      } else if (ak.isNotEmpty && k.isEmpty) {
        grund = LokalerStandTexte.grundKennungFehlt;
      } else if (ak.isEmpty && (a['ort'] ?? '') != ort) {
        grund = LokalerStandTexte.grundAndererOrdner;
      }
      final text = (a['text'] ?? '').toString();
      if (grund != null) {
        final ablage = await _beiseite(utf8.encode(text), grund);
        await _ausstehendDatei.delete();
        return Nachholung(NachholStatus.verworfen, grund: grund, ablage: ablage);
      }
      final roh = jsonDecode(text);
      if (roh is! Map) throw const FormatException('kein JSON-Objekt');
      final basis = (a['basis'] ?? '').toString();
      final s = await daten.aendern(
        (m) => m
          ..clear()
          ..addAll(Map<String, dynamic>.from(roh)),
        neuAnlegenErlaubt: basis.isEmpty,
        erwartetePruefsumme: basis,
      );
      await _standMerken(
          await daten.datei.readAsString(), s.pruefsumme, k);
      await _ausstehendDatei.delete();
      offline = false;
      return Nachholung(NachholStatus.uebertragen, anzahl: 1);
    } on DatenWurdenGeaendert {
      return Nachholung(NachholStatus.konflikt,
          grund: LokalerStandTexte.konflikt);
    } on SchreibsperreBelegt catch (s) {
      return Nachholung(NachholStatus.spaeter, grund: s.beschreibung);
    } on FormatException {
      final ablage = await _beiseite(
          await _ausstehendDatei.readAsBytes(), 'Wartende Änderung war beschädigt.');
      await _ausstehendDatei.delete();
      return Nachholung(NachholStatus.verworfen,
          grund: 'Wartende Änderung war beschädigt.', ablage: ablage);
    } on FileSystemException {
      if (!await ordner.erreichbar()) {
        return Nachholung(NachholStatus.ohneVerbindung);
      }
      rethrow;
    }
  }

  /// Nach einem Konflikt: die wartende Fassung dieses Geräts trotzdem
  /// speichern (die Änderung des anderen Geräts wird überschrieben).
  Future<DatenStand> meineFassungSpeichern() async {
    final a = await _lies(_ausstehendDatei);
    if (a == null) throw StateError('Es wartet keine Änderung.');
    final roh = jsonDecode((a['text'] ?? '').toString());
    if (roh is! Map) throw const FormatException('kein JSON-Objekt');
    final s = await daten.aendern(
      (m) => m
        ..clear()
        ..addAll(Map<String, dynamic>.from(roh)),
      neuAnlegenErlaubt: true,
    );
    await _standMerken(
        await daten.datei.readAsString(), s.pruefsumme, await _kennungSicher());
    await _ausstehendDatei.delete();
    offline = false;
    return s;
  }

  /// Nach einem Konflikt „Neu laden“: die wartende Fassung beiseitelegen
  /// (nicht löschen) und den Zwischenspeicher leeren. Liefert die Ablage.
  Future<File?> ausstehendVerwerfen() async {
    if (!await _ausstehendDatei.exists()) return null;
    final ablage = await _beiseite(await _ausstehendDatei.readAsBytes(),
        'Nach Konflikt verworfen (Neu laden).');
    await _ausstehendDatei.delete();
    return ablage;
  }

  Future<File> _beiseite(List<int> bytes, String grund) async {
    final s = stand;
    if (s != null) return s.verwerfen(bytes, grund: grund);
    final d = Directory('${zwischenspeicher.path}${Platform.pathSeparator}verworfen');
    await d.create(recursive: true);
    final f = await Datenordner.freieDatei(
        d, '${_name}_${DateTime.now().millisecondsSinceEpoch}.json');
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }
}

/// Zwischenspeicher für Dokumente (PDF, Fotos …), die ohne Verbindung
/// entstehen (ab 0.15.0). [nachholen] legt sie in den Ordner, ohne etwas zu
/// überschreiben, und leert den Zwischenspeicher.
class DateiZwischenspeicher {
  DateiZwischenspeicher(this.zwischenspeicher, {required this.ort});

  /// Ordner auf diesem Gerät (Datenbereich der App).
  final Directory zwischenspeicher;

  /// Ort des gemeinsamen Ordners ([LokalerStand.ortVonOrdner]); jeder Ort
  /// hat seinen eigenen Bereich, damit nichts in einen fremden Ordner gerät.
  final String ort;

  Directory get _bereich => Directory('${zwischenspeicher.path}'
      '${Platform.pathSeparator}dateien_'
      '${sha256.convert(utf8.encode(ort)).toString().substring(0, 12)}');

  File _datei(String relPfad) => File('${_bereich.path}${Platform.pathSeparator}'
      '${relPfad.replaceAll('\\', '/').split('/').where((t) => t.isNotEmpty && t != '..' && t != '.').join(Platform.pathSeparator)}');

  /// Legt ein Dokument zur späteren Übertragung ab ([relPfad] wie im
  /// Datenordner, z. B. `dokumente/Begehung/Parzelle 12/Begehung.pdf`).
  Future<File> ablegen(String relPfad, List<int> bytes) async {
    final f = _datei(relPfad);
    await f.parent.create(recursive: true);
    final ziel = await f.exists()
        ? await Datenordner.freieDatei(f.parent, f.uri.pathSegments.last)
        : f;
    await ziel.writeAsBytes(bytes, flush: true);
    return ziel;
  }

  Future<List<String>> _wartende() async {
    final b = _bereich;
    if (!await b.exists()) return [];
    final liste = <String>[];
    await for (final e in b.list(recursive: true, followLinks: false)) {
      if (e is File && !e.path.contains('.tmp-')) {
        liste.add(e.path.substring(b.path.length + 1).replaceAll('\\', '/'));
      }
    }
    liste.sort();
    return liste;
  }

  /// Zahl der wartenden Dokumente.
  Future<int> anzahl() async => (await _wartende()).length;

  /// Legt die wartenden Dokumente in [ordner] ab. Gibt es eine Datei schon
  /// mit gleichem Inhalt, wird nur der Zwischenspeicher geleert; mit anderem
  /// Inhalt bekommt das Dokument einen freien Namen („(2)“). Nie
  /// überschreiben.
  Future<Nachholung> nachholen(Datenordner ordner) async {
    final liste = await _wartende();
    if (liste.isEmpty) return Nachholung(NachholStatus.nichtsOffen);
    if (LokalerStand.ortVonOrdner(ordner.wurzel) != ort) {
      return Nachholung(NachholStatus.verworfen,
          grund: LokalerStandTexte.grundAndererOrdner);
    }
    if (!await ordner.erreichbar()) return Nachholung(NachholStatus.ohneVerbindung);
    var n = 0;
    try {
      for (final rel in liste) {
        final quelle = _datei(rel);
        final bytes = await quelle.readAsBytes();
        final ziel = File(ordner.pfad(rel.split('/')));
        await ziel.parent.create(recursive: true);
        if (await ziel.exists()) {
          final vorhanden = await ziel.readAsBytes();
          if (sha256.convert(vorhanden) != sha256.convert(bytes)) {
            final frei =
                await Datenordner.freieDatei(ziel.parent, ziel.uri.pathSegments.last);
            await frei.writeAsBytes(bytes, flush: true);
          }
        } else {
          final hilf = File('${ziel.path}.tmp-$pid');
          await hilf.writeAsBytes(bytes, flush: true);
          await hilf.rename(ziel.path);
        }
        await quelle.delete();
        n++;
      }
    } on FileSystemException {
      if (!await ordner.erreichbar()) {
        return Nachholung(NachholStatus.ohneVerbindung, anzahl: n);
      }
      rethrow;
    }
    try {
      await _bereich.delete(recursive: true);
    } on FileSystemException {}
    return Nachholung(NachholStatus.uebertragen, anzahl: n);
  }
}
