import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'datenordner.dart';
import 'gesamtsicherung.dart' show GesamtsicherungFormat;
import 'lokaler_stand.dart';
import 'zip_einfach.dart';

/// Gleiche Texte in allen vier Apps (Einstellungen › Sicherungen).
class GeraetLeerenTexte {
  GeraetLeerenTexte._();

  static const String knopf = 'Gerät leeren …';

  static const String erklaerung =
      'Setzt diese App auf diesem Gerät auf „wie neu installiert“: Daten im '
      'Datenbereich der App, gemerkte Ordner und alle Einstellungen werden '
      'entfernt. Vorher wird automatisch eine Sicherung angelegt. Der '
      'Datenordner des Vereins bleibt unverändert.';

  static const String zielWaehlen =
      'Wohin soll die Sicherung vor dem Leeren gespeichert werden? Am besten '
      'auf einen USB-Stick oder in „Downloads“ – nicht in den Datenbereich '
      'der App.';

  static const String rueckfrage =
      'Wirklich leeren? Danach startet die App auf diesem Gerät wie neu '
      'installiert: Ordner, Einstellungen und Anmeldungen müssen neu gewählt '
      'bzw. eingegeben werden.';

  static const String bestaetigen = 'Jetzt leeren';
  static const String abbrechen = 'Abbrechen';

  static const String laeuft =
      'Sicherung wird angelegt und das Gerät geleert – bitte warten.';

  static const String neuStarten =
      'Bitte die App jetzt beenden und neu öffnen.';
}

enum GeraetLeerenFehlerArt {
  /// Ohne Bestätigung aufgerufen.
  nichtBestaetigt,

  /// Ein Ordner des Datenbereichs ist unzulässig (leer, relativ, zu weit oben).
  unsichererOrdner,

  /// Die Sicherung würde im Datenbereich liegen und mit gelöscht.
  zielImDatenbereich,

  /// Die Sicherung konnte nicht angelegt oder geprüft werden – nichts entfernt.
  sicherungFehlgeschlagen,
}

class GeraetLeerenFehler implements Exception {
  GeraetLeerenFehler(this.art, this.text);

  final GeraetLeerenFehlerArt art;
  final String text;

  @override
  String toString() => 'GeraetLeerenFehler(${art.name}): $text';
}

/// Bericht vor dem Leeren (für die Rückfrage). Ändert nichts.
class GeraetLeerenBericht {
  GeraetLeerenBericht({
    required this.app,
    required this.ordner,
    required this.anzahlDateien,
    required this.bytes,
    required this.anzahlEinstellungen,
    required this.geschuetzt,
    required this.lokalerDatenordner,
    this.zuletztAbgeglichen,
    this.wartendeAenderungen = 0,
  });

  /// Änderungen, die ohne Verbindung entstanden sind und noch auf die
  /// Übertragung warten – sie gingen beim Leeren verloren (stecken aber in
  /// der Sicherung).
  final int wartendeAenderungen;

  final String app;

  /// Stempel dieses Geräts ([LokalerStand]): mit welchem Verein zuletzt
  /// abgeglichen (null = keiner gefunden).
  final LokalerStempel? zuletztAbgeglichen;

  /// Ordner des Datenbereichs, deren Inhalt entfernt wird.
  final List<String> ordner;
  final int anzahlDateien;
  final int bytes;
  final int anzahlEinstellungen;

  /// Geschützte Ordner (Datenordner des Vereins), die liegen bleiben.
  final List<String> geschuetzt;

  /// Lokaler Datenordner („Nur auf diesem Gerät“), der mit entfernt wird.
  final String? lokalerDatenordner;

  String get text {
    final z = StringBuffer();
    z.writeln('$app auf diesem Gerät leeren:');
    z.writeln('• ${GesamtsicherungFormat.zahl(anzahlDateien)} '
        '${anzahlDateien == 1 ? 'Datei' : 'Dateien'} im Datenbereich der App '
        '(${GesamtsicherungFormat.groesse(bytes)})');
    z.writeln('• $anzahlEinstellungen gemerkte Einstellungen '
        '(gewählte Ordner, Fenster, Schriftgröße, Name …)');
    final st = zuletztAbgeglichen;
    if (st != null && (st.verein.isNotEmpty || st.kennung.isNotEmpty)) {
      z.writeln('Der Stand dieses Geräts gehört zuletzt zu: '
          '${st.verein.isNotEmpty ? st.verein : 'Vereinskennung ${st.kennung}'}.');
    }
    if (wartendeAenderungen > 0) {
      z.writeln('Achtung: $wartendeAenderungen '
          '${wartendeAenderungen == 1 ? 'Änderung wartet' : 'Änderungen warten'} '
          'noch auf die Übertragung in den Datenordner. Erst die Verbindung '
          'herstellen und übertragen lassen, sonst stecken sie nur in der Sicherung.');
    }
    final lokal = lokalerDatenordner;
    if (lokal != null && lokal.isNotEmpty) {
      z.writeln('Achtung: Diese App arbeitet „Nur auf diesem Gerät“. Die '
          'Vereinsdaten auf diesem Gerät ($lokal) werden mit entfernt. Sie '
          'stecken in der Sicherung.');
    }
    if (geschuetzt.isNotEmpty) {
      z.writeln('Der Datenordner des Vereins bleibt unverändert.');
    }
    z.writeln('Vorher wird automatisch eine Sicherung angelegt.');
    return z.toString().trimRight();
  }
}

class GeraetLeerenErgebnis {
  GeraetLeerenErgebnis({
    required this.sicherung,
    required this.entfernt,
    required this.nichtEntfernt,
  });

  /// Sicherung des bisherigen Stands (ZIP).
  final File sicherung;

  /// Zahl der entfernten Dateien.
  final int entfernt;

  /// Was nicht entfernt werden konnte (z. B. gerade geöffnete Dateien).
  final List<String> nichtEntfernt;

  bool get vollstaendig => nichtEntfernt.isEmpty;

  String get text {
    final z = StringBuffer('Gerät geleert: ${GesamtsicherungFormat.zahl(entfernt)} '
        'Dateien und alle Einstellungen entfernt.\n'
        'Sicherung: ${sicherung.uri.pathSegments.last}');
    if (nichtEntfernt.isNotEmpty) {
      z.write('\n${nichtEntfernt.length} Einträge ließen sich nicht entfernen '
          '(z. B. ${nichtEntfernt.first}). Nach dem Neustart erneut „Gerät '
          'leeren“ wählen.');
    }
    z.write('\n${GeraetLeerenTexte.neuStarten}');
    return z.toString();
  }
}

/// Inhalt einer Sicherung von „Gerät leeren“ (für ein späteres Zurückholen).
class GeraetLeerenSicherung {
  GeraetLeerenSicherung({required this.angaben, required this.einstellungen});

  final Map<String, dynamic> angaben;

  /// Die gemerkten Einstellungen (Schlüssel → Wert wie in shared_preferences).
  final Map<String, Object?> einstellungen;
}

/// „Gerät leeren“ (ab 0.13.0): setzt eine App auf diesem Gerät auf „wie neu
/// installiert“, ohne die App zu löschen.
///
/// Das Paket kennt weder shared_preferences noch path_provider; die App
/// übergibt deshalb
/// - [datenbereich]: ihre lokalen Ordner (z. B. Application Support,
///   Dokumente der App, Zwischenspeicher der SVGCloud). Entfernt wird der
///   Inhalt, die Ordner selbst bleiben.
/// - [einstellungen]: alle gemerkten Einstellungen (Schlüssel → Wert), damit
///   sie in die Sicherung kommen, und [einstellungenLeeren], das sie löscht
///   (z. B. `prefs.clear()`, gespeicherte Zugangsdaten der SVGCloud).
/// - [geschuetzt]: der Datenordner des Vereins – darin wird nie etwas
///   entfernt, auch wenn er im Datenbereich liegt.
/// - [lokalerDatenordner]: nur in der Betriebsart „Nur auf diesem Gerät“ –
///   wird im Bericht ausdrücklich genannt, weil er mit entfernt wird.
///
/// Ablauf: [pruefen] → Rückfrage mit `bericht.text` und
/// [GeraetLeerenTexte.rueckfrage] → Ziel wählen ([liegtImDatenbereich]
/// prüfen) → [ausfuehren] → Hinweis „App beenden und neu öffnen“.
class GeraetLeeren {
  GeraetLeeren({
    required this.app,
    required this.datenbereich,
    required this.einstellungen,
    required this.einstellungenLeeren,
    this.appVersion = '',
    this.geschuetzt = const [],
    this.lokalerDatenordner,
    String? geraet,
    DateTime Function()? uhr,
  })  : geraet = geraet ?? _rechnername(),
        _uhr = uhr ?? DateTime.now;

  static const String format = 'svg-geraet-leeren';
  static const int formatVersion = 1;
  static const String angabenDatei = 'geraet.json';
  static const String einstellungenDatei = 'einstellungen.json';
  static const String dateinameAnfang = 'Geraet_leeren_';

  final String app;
  final String appVersion;
  final List<Directory> datenbereich;
  final Map<String, Object?> einstellungen;
  final Future<void> Function() einstellungenLeeren;
  final List<String> geschuetzt;
  final String? lokalerDatenordner;
  final String geraet;
  final DateTime Function() _uhr;

  /// Dateien, die nicht gesichert werden konnten – sie bleiben liegen.
  final Set<String> _ungesichert = {};

  static String _rechnername() {
    try {
      return Platform.localHostname;
    } catch (_) {
      return 'unbekannt';
    }
  }

  // ------------------------------------------------------------ Pfade

  static String _normal(String pfad) {
    var p = pfad.trim();
    if (p.isEmpty) return '';
    try {
      p = Directory(p).absolute.path;
    } catch (_) {}
    p = _echt(p);
    return p.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '').toLowerCase();
  }

  /// Löst Verknüpfungen auf (z. B. macOS /var → /private/var), auch wenn
  /// das Ende des Pfads noch nicht existiert.
  static String _echt(String p) {
    var basis = p;
    final rest = <String>[];
    for (var i = 0; i < 64; i++) {
      try {
        if (FileSystemEntity.typeSync(basis, followLinks: false) !=
            FileSystemEntityType.notFound) {
          final r = File(basis).resolveSymbolicLinksSync();
          return rest.isEmpty
              ? r
              : '$r${Platform.pathSeparator}'
                  '${rest.reversed.join(Platform.pathSeparator)}';
        }
      } catch (_) {
        return p;
      }
      final eltern = File(basis).parent.path;
      if (eltern == basis) return p;
      rest.add(basis.substring(eltern.length).replaceAll(RegExp(r'^[/\\]+'), ''));
      basis = eltern;
    }
    return p;
  }

  static bool _gleichOderDarin(String pfad, String wurzel) =>
      wurzel.isNotEmpty && (pfad == wurzel || pfad.startsWith('$wurzel/'));

  late final List<String> _geschuetztNormal =
      geschuetzt.map(_normal).where((p) => p.isNotEmpty).toList();

  bool _istGeschuetzt(String normal) =>
      _geschuetztNormal.any((g) => _gleichOderDarin(normal, g));

  bool _enthaeltGeschuetztes(String normal) =>
      _geschuetztNormal.any((g) => g.startsWith('$normal/'));

  /// Ein Ordner des Datenbereichs muss absolut sein, darf nicht das
  /// Laufwerk, der Benutzerordner oder ein Ordner direkt darunter sein.
  static String? _unsicher(Directory d) {
    final roh = d.path.trim();
    if (roh.isEmpty) return 'leerer Pfad';
    if (!d.isAbsolute) return 'kein vollständiger Pfad ($roh)';
    final n = _normal(roh);
    // 08.12.2026: Pfad so wie angegeben und mit aufgelösten Verknüpfungen
    // prüfen – auf dem Mac ist /home eine Verknüpfung nach
    // /System/Volumes/Data/home, dann würde die Regel sonst nicht greifen.
    final wieAngegeben = roh.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '').toLowerCase();
    for (final pfad in {n, wieAngegeben}) {
      final teile = pfad.split('/').where((t) => t.isNotEmpty).toList();
      if (RegExp(r'^[a-z]:$').hasMatch(teile.isEmpty ? '' : teile.first)) {
        teile.removeAt(0);
      }
      if (teile.length >= 3 && teile[0] == 'system' && teile[1] == 'volumes' && teile[2] == 'data') {
        teile.removeRange(0, 3);
      }
      if (teile.length < 3) return 'zu weit oben im Dateisystem ($roh)';
      // Ordner direkt im Benutzerordner (Dokumente, Schreibtisch, Downloads …)
      // gehören nicht der App – unter Windows und Linux liefert
      // getApplicationDocumentsDirectory() genau so einen Ordner.
      if ((teile.first == 'users' || teile.first == 'home') && teile.length < 4) {
        return 'Ordner im Benutzerordner, gehört nicht der App ($roh)';
      }
    }
    for (final v in ['HOME', 'USERPROFILE']) {
      final h = Platform.environment[v];
      if (h != null && h.isNotEmpty) {
        final hn = _normal(h);
        if (n == hn || hn.startsWith('$n/')) return 'Benutzerordner ($roh)';
      }
    }
    return null;
  }

  void _ordnerPruefen() {
    for (final d in datenbereich) {
      final grund = _unsicher(d);
      if (grund != null) {
        throw GeraetLeerenFehler(GeraetLeerenFehlerArt.unsichererOrdner,
            'Dieser Ordner wird nicht geleert: $grund. Es wurde nichts verändert.');
      }
    }
  }

  /// true, wenn [pfad] in einem Ordner des Datenbereichs liegt (dann wäre
  /// eine Sicherung dort nach dem Leeren weg).
  bool liegtImDatenbereich(String pfad) {
    final p = _normal(pfad);
    if (p.isEmpty) return false;
    return datenbereich.any((d) => _gleichOderDarin(p, _normal(d.path)));
  }

  /// Alle Dateien, die gesichert und entfernt werden: (Ordner-Nr., relativer
  /// Pfad, Datei).
  Future<List<(int, String, File)>> _dateien() async {
    final liste = <(int, String, File)>[];
    for (var i = 0; i < datenbereich.length; i++) {
      final d = datenbereich[i];
      final wurzelN = _normal(d.path);
      if (_istGeschuetzt(wurzelN)) continue;
      if (!await d.exists()) continue;
      Future<void> gehe(Directory ordner, String relativ) async {
        await for (final e in ordner.list(followLinks: false)) {
          final name = e.path.replaceAll('\\', '/').split('/').last;
          if (name.isEmpty) continue;
          final rel = relativ.isEmpty ? name : '$relativ/$name';
          final n = _normal(e.path);
          if (_istGeschuetzt(n)) continue;
          if (e is Directory) {
            await gehe(e, rel);
          } else if (e is File) {
            liste.add((i, rel, e));
          }
        }
      }

      await gehe(d, '');
    }
    return liste;
  }

  static String _ordnerName(int i, Directory d) {
    final teile =
        d.path.replaceAll('\\', '/').split('/').where((t) => t.isNotEmpty);
    final name = teile.isEmpty ? 'ordner' : teile.last;
    return '${i + 1}_${Datenordner.dateinameSicher(name)}';
  }

  /// Dateiname `Geraet_leeren_<App>_<Gerät>_<JJJJ-MM-TT_HHMM>.zip`.
  static String dateiname(String app, String geraet, DateTime zeit) {
    String kurz(String s) {
      final k = Datenordner.dateinameSicher(s)
          .replaceAll('.', '')
          .replaceAll(RegExp(r'\s+'), '_')
          .replaceAll(RegExp(r'_+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      return k.isEmpty ? 'unbekannt' : k;
    }

    String zwei(int n) => n.toString().padLeft(2, '0');
    final l = zeit.toLocal();
    return '$dateinameAnfang${kurz(app)}_${kurz(geraet)}_'
        '${l.year}-${zwei(l.month)}-${zwei(l.day)}_${zwei(l.hour)}${zwei(l.minute)}.zip';
  }

  // ------------------------------------------------------------ Prüfen

  /// Bericht für die Rückfrage. Ändert nichts.
  Future<GeraetLeerenBericht> pruefen() async {
    _ordnerPruefen();
    final dateien = await _dateien();
    var wartend = 0;
    for (final d in dateien) {
      final n = d.$2.split('/').last;
      final imDateiSpeicher = d.$2.split('/').any((t) => t.startsWith('dateien_'));
      if (n.endsWith('.ausstehend.txt') || n.endsWith('.ausstehend.json') || imDateiSpeicher) {
        wartend++;
      }
    }
    var bytes = 0;
    for (final d in dateien) {
      try {
        bytes += await d.$3.length();
      } on FileSystemException {
        // Größe unbekannt
      }
    }
    LokalerStempel? stempel;
    for (final d in datenbereich) {
      final f = File('${d.path}${Platform.pathSeparator}${LokalerStand.dateiname}');
      try {
        if (await f.exists()) {
          stempel = LokalerStempel.fromJson(jsonDecode(await f.readAsString()));
          if (stempel != null) break;
        }
      } catch (_) {}
    }
    return GeraetLeerenBericht(
      app: app,
      zuletztAbgeglichen: stempel,
      wartendeAenderungen: wartend,
      ordner: [for (final d in datenbereich) d.path],
      anzahlDateien: dateien.length,
      bytes: bytes,
      anzahlEinstellungen: einstellungen.length,
      geschuetzt: geschuetzt,
      lokalerDatenordner: lokalerDatenordner,
    );
  }

  // ------------------------------------------------------------ Ausführen

  /// Legt die Sicherung in [zielOrdner] an, prüft sie, entfernt dann den
  /// Inhalt des Datenbereichs (außer [geschuetzt]) und ruft
  /// [einstellungenLeeren] auf. Scheitert die Sicherung, wird nichts
  /// entfernt.
  Future<GeraetLeerenErgebnis> ausfuehren(
    String zielOrdner, {
    required bool bestaetigt,
    void Function(int erledigt, int gesamt)? fortschritt,
  }) async {
    if (!bestaetigt) {
      throw GeraetLeerenFehler(GeraetLeerenFehlerArt.nichtBestaetigt,
          'Gerät leeren nur nach Bestätigung.');
    }
    _ordnerPruefen();
    if (zielOrdner.trim().isEmpty || liegtImDatenbereich(zielOrdner)) {
      throw GeraetLeerenFehler(
          GeraetLeerenFehlerArt.zielImDatenbereich,
          'Die Sicherung darf nicht im Datenbereich der App liegen, sonst wird '
          'sie mit gelöscht. Bitte einen anderen Ort wählen.');
    }

    final dateien = await _dateien();
    final sicherung = await _sichern(Directory(zielOrdner), dateien, fortschritt);

    // Entfernen – ab hier gibt es eine geprüfte Sicherung.
    final nicht = <String>[];
    var entfernt = 0;
    for (final d in datenbereich) {
      final n = _normal(d.path);
      if (_istGeschuetzt(n) || !await d.exists()) continue;
      entfernt += await _leeren(d, nicht);
    }
    try {
      await einstellungenLeeren();
    } catch (e) {
      nicht.add('Einstellungen ($e)');
    }
    return GeraetLeerenErgebnis(
        sicherung: sicherung, entfernt: entfernt, nichtEntfernt: nicht);
  }

  /// Entfernt den Inhalt von [ordner], lässt Geschütztes stehen. Liefert die
  /// Zahl der entfernten Dateien.
  Future<int> _leeren(Directory ordner, List<String> nicht) async {
    var anzahl = 0;
    final eintraege = <FileSystemEntity>[];
    try {
      await for (final e in ordner.list(followLinks: false)) {
        eintraege.add(e);
      }
    } on FileSystemException catch (f) {
      nicht.add('${ordner.path} (${f.message})');
      return 0;
    }
    for (final e in eintraege) {
      final n = _normal(e.path);
      if (_istGeschuetzt(n)) continue;
      try {
        if (e is Directory) {
          if (_enthaeltGeschuetztes(n) ||
              _ungesichert.any((u) => u.startsWith('$n/'))) {
            anzahl += await _leeren(e, nicht);
          } else {
            anzahl += await _zaehlen(e);
            await e.delete(recursive: true);
          }
        } else {
          if (_ungesichert.contains(n)) {
            nicht.add('${e.path} (nicht gesichert, deshalb nicht entfernt)');
            continue;
          }
          if (e is File) anzahl++;
          await e.delete();
        }
      } on FileSystemException catch (f) {
        nicht.add('${e.path} (${f.message})');
      }
    }
    return anzahl;
  }

  static Future<int> _zaehlen(Directory d) async {
    var n = 0;
    try {
      await for (final e in d.list(recursive: true, followLinks: false)) {
        if (e is File) n++;
      }
    } on FileSystemException {
      // ungefähr reicht
    }
    return n;
  }

  Future<File> _sichern(
    Directory ziel,
    List<(int, String, File)> dateien,
    void Function(int erledigt, int gesamt)? fortschritt,
  ) async {
    final start = _uhr();
    File? hilf;
    ZipSchreiber? zip;
    var fertig = false;
    try {
      await ziel.create(recursive: true);
      final zipDatei =
          await Datenordner.freieDatei(ziel, dateiname(app, geraet, start));
      final h = File('${zipDatei.path}.tmp-$pid');
      hilf = h;
      final z = await ZipSchreiber.oeffnen(h);
      zip = z;
      final liste = <Map<String, dynamic>>[];
      final pruef = <String, String>{};
      for (var i = 0; i < dateien.length; i++) {
        final (nr, rel, datei) = dateien[i];
        Uint8List inhalt;
        DateTime geaendert;
        try {
          inhalt = await datei.readAsBytes();
          geaendert = await datei.lastModified();
        } on FileSystemException {
          // Gesperrt oder verschwunden: nicht gesichert – dann wird sie
          // auch nicht entfernt.
          _ungesichert.add(_normal(datei.path));
          continue;
        }
        final name = 'datenbereich/${_ordnerName(nr, datenbereich[nr])}/$rel';
        await z.hinzufuegen(name, inhalt, geaendert: geaendert);
        final sha = sha256.convert(inhalt).toString();
        pruef[name] = sha;
        liste.add({
          'ordner': nr + 1,
          'pfad': rel,
          'bytes': inhalt.length,
          'sha256': sha,
        });
        fortschritt?.call(i + 1, dateien.length);
      }
      final einstellungenText =
          JsonEncoder.withIndent('  ', (o) => o.toString()).convert(einstellungen);
      final einstellungenBytes = utf8.encode(einstellungenText);
      await z.hinzufuegen(einstellungenDatei, einstellungenBytes,
          geaendert: start);
      pruef[einstellungenDatei] = sha256.convert(einstellungenBytes).toString();
      final angaben = <String, dynamic>{
        'format': format,
        'version': formatVersion,
        'app': app,
        'appVersion': appVersion,
        'geraet': geraet,
        'zeitpunkt': start.toUtc().toIso8601String(),
        'ordner': [
          for (var i = 0; i < datenbereich.length; i++)
            {'nr': i + 1, 'pfad': datenbereich[i].path},
        ],
        'lokalerDatenordner': lokalerDatenordner,
        'anzahlEinstellungen': einstellungen.length,
        'anzahlDateien': liste.length,
        'dateien': liste,
      };
      await z.hinzufuegen(angabenDatei,
          utf8.encode(const JsonEncoder.withIndent('  ').convert(angaben)),
          geaendert: start);
      await z.schliessen();
      zip = null;

      // Neu öffnen und jede Prüfsumme vergleichen.
      final leser = await ZipLeser.oeffnen(h);
      try {
        final namen = {for (final e in leser.eintraege) e.name: e};
        for (final p in pruef.entries) {
          final e = namen[p.key];
          if (e == null ||
              sha256.convert(await leser.lesen(e)).toString() != p.value) {
            throw const FormatException('Prüfsumme');
          }
        }
      } finally {
        await leser.schliessen();
      }
      try {
        await h.rename(zipDatei.path);
      } on FileSystemException {
        await h.copy(zipDatei.path);
        try {
          await h.delete();
        } on FileSystemException {}
      }
      fertig = true;
      return zipDatei;
    } on FormatException {
      throw GeraetLeerenFehler(
          GeraetLeerenFehlerArt.sicherungFehlgeschlagen,
          'Die Sicherung ist nach dem Schreiben nicht in Ordnung. '
          'Es wurde nichts entfernt.');
    } on FileSystemException catch (f) {
      throw GeraetLeerenFehler(
          GeraetLeerenFehlerArt.sicherungFehlgeschlagen,
          'Die Sicherung konnte nicht angelegt werden (${f.message}). '
          'Es wurde nichts entfernt.');
    } finally {
      if (!fertig) {
        await zip?.verwerfen();
        final h = hilf;
        if (h != null) {
          try {
            if (await h.exists()) await h.delete();
          } on FileSystemException {}
        }
      }
    }
  }

  // ------------------------------------------------------------ Lesen

  /// Liest Angaben und Einstellungen aus einer Sicherung von „Gerät leeren“
  /// (z. B. um einzelne Einstellungen zurückzuholen).
  static Future<GeraetLeerenSicherung> sicherungLesen(File zipDatei) async {
    final leser = await ZipLeser.oeffnen(zipDatei);
    try {
      ZipEintrag? a;
      ZipEintrag? e;
      for (final x in leser.eintraege) {
        if (x.name == angabenDatei) a = x;
        if (x.name == einstellungenDatei) e = x;
      }
      if (a == null || e == null) {
        throw const FormatException('Keine Sicherung von „Gerät leeren“.');
      }
      final angaben = jsonDecode(utf8.decode(await leser.lesen(a)));
      final einst = jsonDecode(utf8.decode(await leser.lesen(e)));
      if (angaben is! Map || angaben['format'] != format || einst is! Map) {
        throw const FormatException('Keine Sicherung von „Gerät leeren“.');
      }
      return GeraetLeerenSicherung(
        angaben: Map<String, dynamic>.from(angaben),
        einstellungen: Map<String, Object?>.from(einst),
      );
    } finally {
      await leser.schliessen();
    }
  }
}
