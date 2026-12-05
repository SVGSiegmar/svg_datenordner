import 'dart:convert';
import 'dart:io';

import 'package:svg_datenordner/src/zip_einfach.dart';
import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late Directory support; // z. B. Application Support der App
  late Directory dokumente; // z. B. Dokumente der App
  late Directory ziel;
  late Map<String, Object?> prefs;
  late bool geleert;

  Future<File> schreibe(Directory d, String rel, String inhalt) async {
    final f = File('${d.path}/$rel');
    await f.parent.create(recursive: true);
    await f.writeAsString(inhalt);
    return f;
  }

  Future<List<String>> dateien(Directory d) async => [
        await for (final e in d.list(recursive: true))
          if (e is File) e.path.substring(d.path.length + 1).replaceAll('\\', '/')
      ]..sort();

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('svg_leeren');
    support = await Directory('${tmp.path}/geraet/app/support').create(recursive: true);
    dokumente = await Directory('${tmp.path}/geraet/app/dokumente').create(recursive: true);
    ziel = Directory('${tmp.path}/usb/sicherungen');
    prefs = {
      'flutter.gemeinsamerDatenPfad': '/Volumes/Cloud 113',
      'flutter.schriftgroesse': 1.2,
      'flutter.meinName': 'Siegmar',
      'flutter.offeneBereiche': ['vereinsdaten', 'sicherungen'],
      'flutter.ersterStart': false,
    };
    geleert = false;
    await schreibe(support, 'cloud/daten__app_daten.json.stand.json', '{"alt":1}');
    await schreibe(support, 'testdaten/fremder_verein.json', '{"verein":"Fremd"}');
    await schreibe(dokumente, 'Begehungen/b1.json', '{"b":1}');
    await schreibe(dokumente, 'logo.png', 'png');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  GeraetLeeren baustein({
    List<String> geschuetzt = const [],
    String? lokal,
    List<Directory>? bereich,
  }) =>
      GeraetLeeren(
        app: 'Gartenbegehung',
        appVersion: '4.4.0',
        geraet: 'iPad Vorstand',
        datenbereich: bereich ?? [support, dokumente],
        einstellungen: prefs,
        einstellungenLeeren: () async => geleert = true,
        geschuetzt: geschuetzt,
        lokalerDatenordner: lokal,
      );

  test('Bericht nennt Dateien und Einstellungen, ändert nichts', () async {
    final b = await baustein().pruefen();
    expect(b.anzahlDateien, 4);
    expect(b.anzahlEinstellungen, 5);
    expect(b.text, contains('Gartenbegehung auf diesem Gerät leeren'));
    expect(b.text, contains('Vorher wird automatisch eine Sicherung angelegt'));
    expect((await dateien(support)).length, 2);
    expect(geleert, isFalse);
  });

  test('sichert, prüft und leert dann; Ordner selbst bleiben', () async {
    await expectLater(
        baustein().ausfuehren(ziel.path, bestaetigt: false),
        throwsA(isA<GeraetLeerenFehler>().having(
            (f) => f.art, 'art', GeraetLeerenFehlerArt.nichtBestaetigt)));
    expect((await dateien(support)).length, 2);

    var meldungen = 0;
    final e = await baustein()
        .ausfuehren(ziel.path, bestaetigt: true, fortschritt: (a, b) => meldungen++);
    expect(meldungen, 4);
    expect(e.entfernt, 4);
    expect(e.vollstaendig, isTrue);
    expect(geleert, isTrue);
    expect(await support.exists(), isTrue);
    expect(await dokumente.exists(), isTrue);
    expect(await dateien(support), isEmpty);
    expect(await dateien(dokumente), isEmpty);
    expect(e.text, contains('Bitte die App jetzt beenden und neu öffnen'));
    expect(e.sicherung.uri.pathSegments.last,
        matches(RegExp(r'^Geraet_leeren_Gartenbegehung_iPad_Vorstand_\d{4}-\d\d-\d\d_\d{4}\.zip$')));
    expect(ziel.listSync().length, 1); // keine Hilfsdatei übrig

    // Inhalt der Sicherung
    final s = await GeraetLeeren.sicherungLesen(e.sicherung);
    expect(s.einstellungen, prefs);
    expect(s.angaben['app'], 'Gartenbegehung');
    expect(s.angaben['geraet'], 'iPad Vorstand');
    expect(s.angaben['anzahlDateien'], 4);
    final l = await ZipLeser.oeffnen(e.sicherung);
    final namen = {for (final x in l.eintraege) x.name: x};
    expect(namen.keys, contains('datenbereich/1_support/testdaten/fremder_verein.json'));
    expect(namen.keys, contains('datenbereich/2_dokumente/Begehungen/b1.json'));
    expect(
        utf8.decode(await l.lesen(namen['datenbereich/2_dokumente/Begehungen/b1.json']!)),
        '{"b":1}');
    await l.schliessen();
  });

  test('Datenordner des Vereins bleibt unberührt, auch im Datenbereich', () async {
    final verein = Directory('${dokumente.path}/Datenordner');
    await schreibe(verein, 'daten/app_daten.json', '{"verein":"echt"}');
    final draussen = Directory('${tmp.path}/nas/Cloud 113');
    await schreibe(draussen, 'daten/app_daten.json', '{"nas":1}');

    final g = baustein(geschuetzt: [verein.path, draussen.path]);
    final b = await g.pruefen();
    expect(b.anzahlDateien, 4); // Datenordner zählt nicht mit
    expect(b.text, contains('Datenordner des Vereins bleibt unverändert'));
    final e = await g.ausfuehren(ziel.path, bestaetigt: true);
    expect(e.entfernt, 4);
    expect(await dateien(dokumente), ['Datenordner/daten/app_daten.json']);
    expect(await File('${draussen.path}/daten/app_daten.json').readAsString(),
        '{"nas":1}');
    final l = await ZipLeser.oeffnen(e.sicherung);
    expect(l.eintraege.any((x) => x.name.contains('Datenordner/')), isFalse);
    await l.schliessen();
  });

  test('Ordner des Datenbereichs im Datenordner wird übergangen', () async {
    final g = baustein(geschuetzt: [support.path]);
    final e = await g.ausfuehren(ziel.path, bestaetigt: true);
    expect((await dateien(support)).length, 2);
    expect(await dateien(dokumente), isEmpty);
    expect(e.entfernt, 2);
  });

  test('„Nur auf diesem Gerät“: Bericht warnt, lokale Vereinsdaten gehen mit', () async {
    final lokal = Directory('${dokumente.path}/Datenordner');
    await schreibe(lokal, 'daten/app_daten.json', '{"lokal":1}');
    final g = baustein(lokal: lokal.path);
    final b = await g.pruefen();
    expect(b.text, contains('Nur auf diesem Gerät'));
    expect(b.anzahlDateien, 5);
    final e = await g.ausfuehren(ziel.path, bestaetigt: true);
    expect(await dateien(dokumente), isEmpty);
    final l = await ZipLeser.oeffnen(e.sicherung);
    expect(l.eintraege.map((x) => x.name),
        contains('datenbereich/2_dokumente/Datenordner/daten/app_daten.json'));
    await l.schliessen();
  });

  test('Sicherung im Datenbereich wird abgelehnt, nichts entfernt', () async {
    final g = baustein();
    expect(g.liegtImDatenbereich('${support.path}/x'), isTrue);
    expect(g.liegtImDatenbereich(support.path), isTrue);
    expect(g.liegtImDatenbereich('${support.path}2'), isFalse);
    expect(g.liegtImDatenbereich(ziel.path), isFalse);
    await expectLater(
        g.ausfuehren('${dokumente.path}/sicherung', bestaetigt: true),
        throwsA(isA<GeraetLeerenFehler>().having(
            (f) => f.art, 'art', GeraetLeerenFehlerArt.zielImDatenbereich)));
    expect((await dateien(support)).length, 2);
    expect((await dateien(dokumente)).length, 2);
    expect(geleert, isFalse);
  });

  test('scheitert die Sicherung, wird nichts entfernt', () async {
    // Ziel ist eine Datei statt eines Ordners → Sicherung unmöglich
    final keinOrdner = await schreibe(Directory('${tmp.path}/usb'), 'datei.txt', 'x');
    await expectLater(
        baustein().ausfuehren(keinOrdner.path, bestaetigt: true),
        throwsA(isA<GeraetLeerenFehler>().having((f) => f.art, 'art',
            GeraetLeerenFehlerArt.sicherungFehlgeschlagen)));
    expect((await dateien(support)).length, 2);
    expect((await dateien(dokumente)).length, 2);
    expect(geleert, isFalse);
  });

  test('unsichere Ordner werden nie geleert', () async {
    for (final d in [
      Directory(''),
      Directory('relativ/ordner'),
      Directory('/'),
      Directory('/tmp'),
      Directory('/Users/siegmar/Documents'),
      Directory('/home/runner/Dokumente'),
      if (Platform.environment['HOME'] != null)
        Directory(Platform.environment['HOME']!),
    ]) {
      await expectLater(
          baustein(bereich: [support, d]).pruefen(),
          throwsA(isA<GeraetLeerenFehler>().having(
              (f) => f.art, 'art', GeraetLeerenFehlerArt.unsichererOrdner)),
          reason: d.path);
    }
    expect((await dateien(support)).length, 2);
  });

  test('fehlender Ordner im Datenbereich stört nicht', () async {
    final fehlt = Directory('${tmp.path}/geraet/app/gibtsnicht');
    final e = await baustein(bereich: [support, fehlt]).ausfuehren(ziel.path, bestaetigt: true);
    expect(e.entfernt, 2);
    expect(e.vollstaendig, isTrue);
  });

  test('Dateiname', () {
    expect(
        GeraetLeeren.dateiname('Kleingartenverwaltung', 'Mac-Büro.local',
            DateTime(2026, 12, 6, 0, 28)),
        'Geraet_leeren_Kleingartenverwaltung_Mac-Bürolocal_2026-12-06_0028.zip');
  });
}
