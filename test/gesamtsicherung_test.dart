import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:svg_datenordner/src/zip_einfach.dart';
import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

String _rel(String pfad, String wurzel) =>
    pfad.substring(wurzel.length + 1).replaceAll('\\', '/');

/// Alle Dateien eines Ordners mit Inhalt (für Vergleiche).
Future<Map<String, String>> _inhalt(Directory d,
    {bool ohneLocks = true, bool ohneBackups = true}) async {
  final m = <String, String>{};
  await for (final e in d.list(recursive: true)) {
    if (e is! File) continue;
    final rel = _rel(e.path, d.path);
    if (ohneLocks && rel.startsWith('locks/')) continue;
    if (ohneBackups && rel.startsWith('backups/vor_wiederherstellung/')) continue;
    m[rel] = base64Encode(await e.readAsBytes());
  }
  return m;
}

/// Kleiner Ersatz für die SVGCloud im Speicher.
class _ErsatzCloud implements SvgCloudSpeicher {
  final dateien = <String, List<int>>{};
  final versionen = <String, int>{};
  bool aus = false;

  CloudDatei _d(String p) => CloudDatei(id: p, pfad: p, version: versionen[p]!);

  void _netz() {
    if (aus) throw SvgCloudOffline();
  }

  @override
  Future<List<CloudDatei>> dateiliste() async {
    _netz();
    return [for (final p in dateien.keys) _d(p)];
  }

  @override
  Future<CloudDatei?> datei(String pfad) async {
    _netz();
    return dateien.containsKey(pfad) ? _d(pfad) : null;
  }

  @override
  Future<List<int>> herunterladen(CloudDatei datei) async {
    _netz();
    return dateien[datei.pfad]!;
  }

  @override
  Future<CloudDatei> speichern(String pfad, List<int> inhalt,
      {required String erwarteteFassung}) async {
    _netz();
    final jetzt = dateien.containsKey(pfad) ? 'v${versionen[pfad]}' : '';
    if (jetzt != erwarteteFassung) {
      throw SvgCloudVersionKonflikt(pfad, versionen[pfad]);
    }
    dateien[pfad] = inhalt;
    versionen[pfad] = (versionen[pfad] ?? 0) + 1;
    return _d(pfad);
  }
}

void main() {
  late Directory tmp;
  late Directory zielTmp;
  late Datenordner ordner;

  Future<void> schreibe(String rel, Object inhalt, {Datenordner? o}) async {
    final f = File((o ?? ordner).pfad(rel.split('/')));
    await f.parent.create(recursive: true);
    if (inhalt is List<int>) {
      await f.writeAsBytes(inhalt);
    } else {
      await f.writeAsString(inhalt.toString());
    }
  }

  Uint8List zufall(int n, [int saat = 1]) {
    final r = Random(saat);
    return Uint8List.fromList(List<int>.generate(n, (_) => r.nextInt(256)));
  }

  Future<void> beispielOrdner() async {
    await VereinsPruefung.anlegen(ordner,
        vereinsname: 'KGV Sonnenhang e. V.', app: 'Test');
    await schreibe('daten/app_daten.json',
        '{"stammdaten":{"vereinsname":"KGV Sonnenhang e. V."}}');
    await schreibe('daten/gartenvergabe.json', '{"vergaben":[]}');
    await schreibe('dokumente/Pachtvertrag/Parzelle 12A/Vertrag 2026.pdf',
        zufall(5000, 2));
    await schreibe('begehungen/2026/b-1/foto.jpg', zufall(200000, 3));
    await schreibe('vorlagen/gartenvergabe/Änderung ß.txt', 'Umlaute äöü');
    await schreibe('logos/logo.png', zufall(300, 4));
    await schreibe('locks/aktive_sitzungen.json', '{"sitzungen":[]}');
    await schreibe('#recycle/alt.txt', 'Papierkorb');
    await schreibe('@eaDir/x.txt', 'Synology');
    await schreibe('.DS_Store', 'mac');
    await schreibe('kgv_kassenbuch.lock', '{}');
    await schreibe('belege/2026/leer.txt', '');
  }

  /// Dateien, die in die Sicherung gehören.
  const erwartet = 8; // verein.json + 7 Dateien aus beispielOrdner

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('svg_gs_ordner');
    zielTmp = await Directory.systemTemp.createTemp('svg_gs_ziel');
    ordner = Datenordner(tmp.path);
  });

  tearDown(() async {
    for (final d in [tmp, zielTmp]) {
      if (await d.exists()) await d.delete(recursive: true);
    }
  });

  Gesamtsicherung gs({String vereinsname = ''}) => Gesamtsicherung(ordner,
      app: 'Testapp',
      appVersion: '1.0.0',
      geraet: 'Testrechner',
      vereinsname: vereinsname,
      warteZeit: const Duration(milliseconds: 500));

  group('ZIP', () {
    test('schreibt und liest Umlaute, leere und große Dateien', () async {
      final f = File('${zielTmp.path}/t.zip');
      final z = await ZipSchreiber.oeffnen(f);
      await z.hinzufuegen('a/Änderung ß.txt', utf8.encode('äöü' * 100));
      await z.hinzufuegen('leer.txt', const []);
      await z.hinzufuegen('zufall.bin', zufall(100000));
      await z.schliessen();
      final l = await ZipLeser.oeffnen(f);
      expect(l.eintraege.map((e) => e.name),
          ['a/Änderung ß.txt', 'leer.txt', 'zufall.bin']);
      expect(utf8.decode(await l.lesen(l.eintraege[0])), 'äöü' * 100);
      expect(l.eintraege[0].methode, 8);
      expect(await l.lesen(l.eintraege[1]), isEmpty);
      expect(await l.lesen(l.eintraege[2]), zufall(100000));
      expect(l.eintraege[2].methode, 0); // Zufall lässt sich nicht packen
      await l.schliessen();
    });

    test('CRC-32 stimmt mit dem Standardwert', () {
      expect(Crc32.berechnen(ascii.encode('123456789')), 0xCBF43926);
    });

    test('entpackt mit dem System-Werkzeug unzip, falls vorhanden', () async {
      final f = File('${zielTmp.path}/t.zip');
      final z = await ZipSchreiber.oeffnen(f);
      await z.hinzufuegen('ordner/datei.txt', utf8.encode('Hallo ' * 50));
      await z.schliessen();
      ProcessResult r;
      try {
        r = await Process.run('unzip', ['-t', f.path]);
      } on ProcessException {
        return; // kein unzip installiert
      }
      expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
    });
  });

  group('Gesamtsicherung erstellen', () {
    test('sichert alles außer Sperren, Papierkorb und Hilfsdateien', () async {
      await beispielOrdner();
      final bericht = await gs().bericht();
      expect(bericht.anzahlDateien, erwartet);
      expect(bericht.vereinsname, 'KGV Sonnenhang e. V.');
      expect(bericht.text, contains('KGV Sonnenhang'));

      var meldungen = 0;
      final e = await gs()
          .erstellen(zielTmp.path, fortschritt: (a, b) => meldungen++);
      expect(meldungen, erwartet);
      expect(e.anzahlDateien, erwartet);
      expect(e.dateiname,
          matches(RegExp(r'^Gesamtsicherung_KGV_Sonnenhang_e_V_\d{4}-\d\d-\d\d_\d{4}\.zip$')));
      expect(e.text, startsWith('Sicherung fertig'));
      // keine Hilfsdatei übrig, Sperre frei
      expect(zielTmp.listSync().length, 1);
      expect(await ordner.schreibsperreDatei.exists(), isFalse);

      final inhalt = await Gesamtsicherung.dateiPruefen(e.datei);
      final pfade = inhalt.dateien.map((d) => d.pfad).toSet();
      expect(pfade, containsAll([
        'daten/verein.json',
        'daten/app_daten.json',
        'vorlagen/gartenvergabe/Änderung ß.txt',
        'begehungen/2026/b-1/foto.jpg',
        'belege/2026/leer.txt',
      ]));
      expect(pfade.any((p) => p.startsWith('locks/')), isFalse);
      expect(pfade.any((p) => p.contains('#recycle') || p.contains('@eaDir')),
          isFalse);
      expect(pfade.contains('.DS_Store'), isFalse);
      expect(pfade.contains('kgv_kassenbuch.lock'), isFalse);
      expect(inhalt.verein, 'KGV Sonnenhang e. V.');
      expect(inhalt.vereinskennung,
          (await VereinsPruefung.lesen(ordner))!.kennung);
      expect(inhalt.app, 'Testapp');
      expect(inhalt.appVersion, '1.0.0');
      expect(inhalt.geraet, 'Testrechner');
      expect(inhalt.bausteinVersion, Gesamtsicherung.bausteinVersion);
      expect(inhalt.dateien.every((d) => d.sha256.length == 64), isTrue);

      // sicherung.json liegt im ZIP neben dem Ordner „datenordner/“
      final l = await ZipLeser.oeffnen(e.datei);
      final namen = l.eintraege.map((x) => x.name).toList();
      await l.schliessen();
      expect(namen, contains('sicherung.json'));
      expect(namen, contains('datenordner/daten/app_daten.json'));
    });

    test('Ziel im Datenordner nur nach Rückfrage, frühere Sicherung nicht doppelt',
        () async {
      await beispielOrdner();
      final imOrdner = ordner.pfad(['backups']);
      expect(gs().liegtImDatenordner(imOrdner), isTrue);
      expect(gs().liegtImDatenordner(ordner.wurzel), isTrue);
      expect(gs().liegtImDatenordner('${ordner.wurzel}2'), isFalse);
      expect(gs().liegtImDatenordner(zielTmp.path), isFalse);

      await expectLater(
          gs().erstellen(imOrdner),
          throwsA(isA<GesamtsicherungFehler>().having(
              (f) => f.art, 'art', GesamtsicherungFehlerArt.zielImDatenordner)));
      expect(await Directory(imOrdner).exists(), isFalse);

      final erste =
          await gs().erstellen(imOrdner, imDatenordnerBestaetigt: true);
      expect(erste.anzahlDateien, erwartet);
      final zweite =
          await gs().erstellen(imOrdner, imDatenordnerBestaetigt: true);
      expect(zweite.anzahlDateien, erwartet); // erste steckt nicht in der zweiten
      expect(zweite.datei.path, isNot(erste.datei.path));
    });

    test('Abbruch mittendrin hinterlässt keine Datei und gibt die Sperre frei',
        () async {
      await beispielOrdner();
      var n = 0;
      await expectLater(
          gs().erstellen(zielTmp.path, abbrechen: () => ++n > 3),
          throwsA(isA<GesamtsicherungFehler>().having(
              (f) => f.art, 'art', GesamtsicherungFehlerArt.abgebrochen)));
      expect(zielTmp.listSync(), isEmpty);
      expect(await ordner.schreibsperreDatei.exists(), isFalse);
    });

    test('wartet auf die Schreibsperre einer anderen App', () async {
      await beispielOrdner();
      final fremd = Schreibsperre(ordner.schreibsperreDatei, app: 'Kassenbuch');
      expect(await fremd.versuchen(), isTrue);
      await expectLater(gs().erstellen(zielTmp.path),
          throwsA(isA<SchreibsperreBelegt>()));
      expect(zielTmp.listSync(), isEmpty);
      await fremd.freigeben();
    });

    test('backups/ gehört dazu, nur temp/ und Sperren nicht', () async {
      await beispielOrdner();
      await schreibe('backups/kassenbuch/kb_2026-12-01.svgsicherung', 'kb');
      await schreibe('backups/Verwaltung 2026-12-01.kgvbak', 'kgv');
      await schreibe('temp/zwischen.txt', 'temp');
      final e = await gs().erstellen(zielTmp.path);
      final pfade = (await Gesamtsicherung.dateiPruefen(e.datei))
          .dateien
          .map((d) => d.pfad)
          .toSet();
      expect(pfade, contains('backups/kassenbuch/kb_2026-12-01.svgsicherung'));
      expect(pfade, contains('backups/Verwaltung 2026-12-01.kgvbak'));
      expect(pfade.any((p) => p.startsWith('temp/')), isFalse);
      expect(e.anzahlDateien, erwartet + 2);
    });

    test('wartende SVGCloud-Änderungen: Hinweis im Bericht, sonst nachholen',
        () async {
      await beispielOrdner();
      final cloud = _ErsatzCloud()
        ..dateien['daten/kassenbuch.json'] = utf8.encode('{"a":1}')
        ..versionen['daten/kassenbuch.json'] = 1;
      final kb = CloudGemeinsameDaten(cloud,
          pfad: 'daten/kassenbuch.json',
          zwischenspeicher: Directory('${zielTmp.path}/zw'));
      await kb.lesen();
      cloud.aus = true;
      await expectLater(kb.aendern((d) => d['a'] = 2),
          throwsA(isA<SvgCloudOffline>()));
      expect(await kb.hatAusstehendes(), isTrue);

      // ohne Netz: bleibt offen, Bericht weist darauf hin
      final w1 = await Gesamtsicherung.wartendeNachholen([kb]);
      expect(w1.allesNachgeholt, isFalse);
      expect(w1.offen.keys, ['daten/kassenbuch.json']);
      final b1 = await gs().bericht(wartende: w1);
      expect(b1.hatHinweise, isTrue);
      expect(b1.text, contains('wartet noch 1 Änderung auf die SVGCloud'));

      // mit Netz: wird vor dem Sichern hochgeladen
      cloud.aus = false;
      final w2 = await Gesamtsicherung.wartendeNachholen([kb]);
      expect(w2.nachgeholt, ['daten/kassenbuch.json']);
      expect(w2.allesNachgeholt, isTrue);
      expect(jsonDecode(utf8.decode(cloud.dateien['daten/kassenbuch.json']!)),
          {'a': 2});
      expect((await gs().bericht(wartende: w2)).hatHinweise, isFalse);

      // Konflikt: ein anderes Gerät hat inzwischen gespeichert
      cloud.aus = true;
      await expectLater(kb.aendern((d) => d['a'] = 3),
          throwsA(isA<SvgCloudOffline>()));
      cloud.aus = false;
      cloud.dateien['daten/kassenbuch.json'] = utf8.encode('{"a":9}');
      cloud.versionen['daten/kassenbuch.json'] = 7;
      final w3 = await Gesamtsicherung.wartendeNachholen([kb]);
      expect(w3.offen['daten/kassenbuch.json'], contains('anderen Gerät'));
      expect(await kb.hatAusstehendes(), isTrue);
    });

    test('Geräte mit SVGCloud melden wartende Änderungen über geraete/',
        () async {
      final cloud = _ErsatzCloud();
      await GeraeteAbgleich.schreibenCloud(cloud,
          app: 'Kassenbuch', geraet: 'iPad Kasse', nochNichtImOrdner: 1);
      await GeraeteAbgleich.schreibenCloud(cloud,
          app: 'Kassenbuch', geraet: 'iPad Kasse', nochNichtImOrdner: 2);
      const pfad = 'geraete/kassenbuch/iPad Kasse.json';
      expect(Datenordner.geraeteAbgleichPfad('Kassenbuch', 'iPad Kasse'), pfad);
      expect(cloud.versionen[pfad], 2);
      final g = GeraeteAbgleich.fromJson(
          jsonDecode(utf8.decode(cloud.dateien[pfad]!)))!;
      expect(g.nochNichtImOrdner, 2);
      expect(g.geraet, 'iPad Kasse');

      // Am Mac (WebDAV-Laufwerk) liegt dieselbe Datei im Datenordner
      await schreibe(pfad, utf8.decode(cloud.dateien[pfad]!));
      final b = await gs().bericht();
      expect(b.hatHinweise, isTrue);
      expect(b.text, contains('2 noch nicht im Datenordner'));
    });

    test('Bericht nennt Geräte, die länger nicht verbunden waren', () async {
      await beispielOrdner();
      final jetzt = DateTime.now();
      await GeraeteAbgleich.schreiben(ordner,
          app: 'Gartenbegehung',
          geraet: 'Tablet 1',
          anzahl: 40,
          zeitpunkt: jetzt.subtract(const Duration(days: 1)));
      await GeraeteAbgleich.schreiben(ordner,
          app: 'Gartenbegehung',
          geraet: 'Tablet 2',
          anzahl: 12,
          nochNichtImOrdner: 3,
          zeitpunkt: jetzt.subtract(const Duration(days: 20, hours: 1)));
      expect(await ordner.geraeteAbgleichDatei('Gartenbegehung', 'Tablet 2').exists(),
          isTrue);
      final b = await gs().bericht();
      expect(b.geraete.map((g) => g.geraet), ['Tablet 1', 'Tablet 2']);
      expect(b.langeNichtVerbunden.map((g) => g.geraet), ['Tablet 2']);
      expect(b.hatHinweise, isTrue);
      expect(b.text, contains('seit 20 Tagen nicht verbunden'));
      expect(b.text, contains('3 noch nicht im Datenordner'));
      // Abgleich-Dateien gehören selbst zur Sicherung
      expect(b.anzahlDateien, erwartet + 2);
    });
  });

  group('Gesamtsicherung zurückspielen', () {
    test('ersetzt den Inhalt, sichert vorher und lässt locks/ in Ruhe',
        () async {
      await beispielOrdner();
      final vorher = await _inhalt(tmp);
      final e = await gs().erstellen(zielTmp.path);

      // Änderungen nach der Sicherung
      await schreibe('daten/app_daten.json', '{"geaendert":true}');
      await schreibe('neu/nach der Sicherung.txt', 'neu');
      await File(ordner.pfad(
              ['dokumente', 'Pachtvertrag', 'Parzelle 12A', 'Vertrag 2026.pdf']))
          .delete();
      await schreibe('locks/aktive_sitzungen.json', '{"sitzungen":["jetzt"]}');

      final bericht = await gs().zurueckspielenPruefen(e.datei);
      expect(bericht.darfWeiter, isTrue);
      expect(bericht.verein.status, VereinsStatus.gleicherVerein);
      expect(bericht.ersetzt, 1);
      expect(bericht.neu, 1);
      expect(bericht.entfernt, 1);
      expect(bericht.unveraendert, erwartet - 2);
      expect(bericht.text, contains('backups/vor_wiederherstellung/'));

      await expectLater(
          gs().zurueckspielen(e.datei, bestaetigt: false),
          throwsA(isA<GesamtsicherungFehler>().having(
              (f) => f.art, 'art', GesamtsicherungFehlerArt.nichtBestaetigt)));

      final w = await gs().zurueckspielen(e.datei, bestaetigt: true);
      expect(w.zurueckgespielt, erwartet);
      expect(w.entfernt, 1);
      expect(w.neuLadenNoetig, isTrue);
      expect(w.vorabSicherung, isNotNull);
      expect(w.vereinskennung, (await VereinsPruefung.lesen(ordner))!.kennung);

      final nachher = await _inhalt(tmp);
      // Inhalt wie zur Sicherung (Papierkorb/Hilfsdateien blieben liegen)
      for (final eintrag in vorher.entries) {
        expect(nachher[eintrag.key], eintrag.value, reason: eintrag.key);
      }
      expect(nachher.containsKey('neu/nach der Sicherung.txt'), isFalse);
      // locks/ unangetastet
      expect(
          await File(ordner.pfad(['locks', 'aktive_sitzungen.json'])).readAsString(),
          '{"sitzungen":["jetzt"]}');
      expect(await ordner.schreibsperreDatei.exists(), isFalse);
      // kein Zwischenordner übrig
      expect(tmp.listSync().where((x) => x.path.contains('.svg-wiederherstellung')),
          isEmpty);

      // Vorab-Sicherung enthält den Stand vor dem Zurückspielen
      final vorab = await Gesamtsicherung.dateiPruefen(w.vorabSicherung!);
      expect(vorab.dateien.map((d) => d.pfad),
          contains('neu/nach der Sicherung.txt'));
      expect(_rel(w.vorabSicherung!.parent.path, tmp.path),
          'backups/vor_wiederherstellung');

      // Zweites Zurückspielen lässt die erste Vorab-Sicherung stehen
      final w2 = await gs().zurueckspielen(e.datei, bestaetigt: true);
      expect(await w.vorabSicherung!.exists(), isTrue);
      expect(await w2.vorabSicherung!.exists(), isTrue);
    });

    test('spielt in einen leeren Ordner (neue NAS) zurück', () async {
      await beispielOrdner();
      final e = await gs().erstellen(zielTmp.path);
      final vorher = await _inhalt(tmp);
      final leer = await Directory.systemTemp.createTemp('svg_gs_leer');
      try {
        final neu = Gesamtsicherung(Datenordner(leer.path), app: 'Testapp');
        final b = await neu.zurueckspielenPruefen(e.datei);
        expect(b.verein.status, VereinsStatus.ordnerLeer);
        final w = await neu.zurueckspielen(e.datei, bestaetigt: true);
        expect(w.vorabSicherung, isNull);
        final nachher = await _inhalt(leer);
        for (final p in [
          'daten/verein.json',
          'daten/app_daten.json',
          'vorlagen/gartenvergabe/Änderung ß.txt',
          'begehungen/2026/b-1/foto.jpg',
        ]) {
          expect(nachher[p], vorher[p], reason: p);
        }
      } finally {
        await leer.delete(recursive: true);
      }
    });

    test('fremder Verein: anhalten, nichts verändern', () async {
      await beispielOrdner();
      final e = await gs().erstellen(zielTmp.path);

      final anderer = await Directory.systemTemp.createTemp('svg_gs_anderer');
      try {
        final o2 = Datenordner(anderer.path);
        await VereinsPruefung.anlegen(o2, vereinsname: 'Gartenfreunde Am Wasserturm');
        await schreibe('daten/app_daten.json', '{"eigene":true}', o: o2);
        final vorher = await _inhalt(anderer);
        final g2 = Gesamtsicherung(o2, app: 'Testapp');

        final b = await g2.zurueckspielenPruefen(e.datei);
        expect(b.verein.status, VereinsStatus.andererVerein);
        expect(b.darfWeiter, isFalse);
        expect(b.text, contains('anderen Verein'));

        await expectLater(
            g2.zurueckspielen(e.datei,
                bestaetigt: true, rueckfrageBestaetigt: true),
            throwsA(isA<GesamtsicherungFehler>().having(
                (f) => f.art, 'art', GesamtsicherungFehlerArt.andererVerein)));
        expect(await _inhalt(anderer, ohneBackups: false), vorher);
      } finally {
        await anderer.delete(recursive: true);
      }
    });

    test('gleicher Name, andere Kennung: nur nach Rückfrage', () async {
      await beispielOrdner();
      final e = await gs().erstellen(zielTmp.path);
      final neuAngelegt = await Directory.systemTemp.createTemp('svg_gs_neu');
      try {
        final o2 = Datenordner(neuAngelegt.path);
        await VereinsPruefung.anlegen(o2, vereinsname: 'KGV Sonnenhang e.V.');
        final g2 = Gesamtsicherung(o2, app: 'Testapp');
        final b = await g2.zurueckspielenPruefen(e.datei);
        expect(b.brauchtRueckfrage, isTrue);
        await expectLater(
            g2.zurueckspielen(e.datei, bestaetigt: true),
            throwsA(isA<GesamtsicherungFehler>().having(
                (f) => f.art, 'art', GesamtsicherungFehlerArt.rueckfrageNoetig)));
        final w = await g2.zurueckspielen(e.datei,
            bestaetigt: true, rueckfrageBestaetigt: true);
        expect(w.vereinskennung, b.inhalt.vereinskennung);
      } finally {
        await neuAngelegt.delete(recursive: true);
      }
    });

    test('beschädigtes oder abgeschnittenes ZIP wird erkannt', () async {
      await beispielOrdner();
      final e = await gs().erstellen(zielTmp.path);
      final bytes = await e.datei.readAsBytes();
      final vorher = await _inhalt(tmp);

      // Ein Byte mitten im Foto (zufällige Daten, ungepackt) verändern
      final kaputt = Uint8List.fromList(bytes);
      kaputt[kaputt.length ~/ 2] ^= 0xFF;
      final k = File('${zielTmp.path}/kaputt.zip');
      await k.writeAsBytes(kaputt);
      await expectLater(Gesamtsicherung.dateiPruefen(k),
          throwsA(isA<GesamtsicherungFehler>().having(
              (f) => f.art, 'art', GesamtsicherungFehlerArt.beschaedigt)));
      await expectLater(gs().zurueckspielen(k, bestaetigt: true),
          throwsA(isA<GesamtsicherungFehler>()));

      final halb = File('${zielTmp.path}/halb.zip');
      await halb.writeAsBytes(bytes.sublist(0, bytes.length ~/ 2));
      await expectLater(gs().zurueckspielenPruefen(halb),
          throwsA(isA<GesamtsicherungFehler>().having(
              (f) => f.art, 'art', GesamtsicherungFehlerArt.beschaedigt)));

      final keinZip = File('${zielTmp.path}/text.zip');
      await keinZip.writeAsString('kein zip');
      await expectLater(Gesamtsicherung.dateiPruefen(keinZip),
          throwsA(isA<GesamtsicherungFehler>()));

      // Ein normales ZIP ohne sicherung.json
      final fremdZip = File('${zielTmp.path}/fremd.zip');
      final z = await ZipSchreiber.oeffnen(fremdZip);
      await z.hinzufuegen('irgendwas.txt', utf8.encode('x'));
      await z.schliessen();
      await expectLater(Gesamtsicherung.dateiPruefen(fremdZip),
          throwsA(isA<GesamtsicherungFehler>().having((f) => f.art, 'art',
              GesamtsicherungFehlerArt.keineGesamtsicherung)));

      expect(await _inhalt(tmp), vorher);
      expect(await ordner.schreibsperreDatei.exists(), isFalse);
    });

    test('Abbruch beim Zurückspielen lässt den Datenordner unverändert',
        () async {
      await beispielOrdner();
      final e = await gs().erstellen(zielTmp.path);
      await schreibe('daten/app_daten.json', '{"geaendert":true}');
      final vorher = await _inhalt(tmp);
      var n = 0;
      await expectLater(
          gs().zurueckspielen(e.datei, bestaetigt: true, abbrechen: () => ++n > 3),
          throwsA(isA<GesamtsicherungFehler>().having(
              (f) => f.art, 'art', GesamtsicherungFehlerArt.abgebrochen)));
      expect(await _inhalt(tmp), vorher);
      expect(tmp.listSync().where((x) => x.path.contains('.svg-wiederherstellung')),
          isEmpty);
      expect(await ordner.schreibsperreDatei.exists(), isFalse);
    });

    test('Sicherung aus neuerer Fassung wird abgelehnt', () async {
      final f = File('${zielTmp.path}/neu.zip');
      final z = await ZipSchreiber.oeffnen(f);
      await z.hinzufuegen('sicherung.json',
          utf8.encode(jsonEncode({'format': 'svg-gesamtsicherung', 'version': 99, 'dateien': []})));
      await z.schliessen();
      await expectLater(Gesamtsicherung.dateiPruefen(f),
          throwsA(isA<GesamtsicherungFehler>().having(
              (x) => x.art, 'art', GesamtsicherungFehlerArt.neuereVersion)));
    });

    test('Pfade außerhalb des Datenordners in der Dateiliste werden abgelehnt',
        () async {
      final f = File('${zielTmp.path}/boese.zip');
      final z = await ZipSchreiber.oeffnen(f);
      await z.hinzufuegen('datenordner/../x.txt', utf8.encode('x'));
      await z.hinzufuegen(
          'sicherung.json',
          utf8.encode(jsonEncode({
            'format': 'svg-gesamtsicherung',
            'version': 1,
            'dateien': [
              {'pfad': '../x.txt', 'bytes': 1, 'sha256': 'a' * 64}
            ],
          })));
      await z.schliessen();
      await expectLater(Gesamtsicherung.dateiPruefen(f),
          throwsA(isA<GesamtsicherungFehler>().having(
              (x) => x.art, 'art', GesamtsicherungFehlerArt.beschaedigt)));
    });
  });

  test('Dateiname', () {
    expect(
        Gesamtsicherung.dateiname(
            'KGV „Am Teich“ e. V.', DateTime(2026, 12, 3, 2, 18)),
        'Gesamtsicherung_KGV_„Am_Teich“_e_V_2026-12-03_0218.zip');
    expect(Gesamtsicherung.dateiname('', DateTime(2026, 1, 5, 9, 7)),
        'Gesamtsicherung_Verein_2026-01-05_0907.zip');
  });

  test('Format für Meldungen', () {
    expect(GesamtsicherungFormat.zahl(1234567), '1.234.567');
    expect(GesamtsicherungFormat.zahl(12), '12');
    expect(GesamtsicherungFormat.groesse(1536 * 1024), '1,5 MB');
    expect(GesamtsicherungFormat.groesse(500), '500 Bytes');
  });
}
