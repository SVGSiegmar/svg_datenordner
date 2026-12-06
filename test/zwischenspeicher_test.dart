import 'dart:convert';
import 'dart:io';

import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late String nasPfad;
  late Datenordner ordner;
  late LokalerStand stand;
  late ZwischenspeicherDaten kb;

  Future<void> trennen() => Directory(nasPfad).rename('${nasPfad}_weg');
  Future<void> verbinden() => Directory('${nasPfad}_weg').rename(nasPfad);

  Future<Map<String, dynamic>> imOrdner() async =>
      jsonDecode(await ordner.kassenbuchDatei.readAsString()) as Map<String, dynamic>;

  GemeinsameDaten anderesGeraet() =>
      GemeinsameDaten(ordner, app: 'Kassenbuch', datei: ordner.kassenbuchDatei);

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('svg_zw');
    nasPfad = '${tmp.path}/Volumes/Cloud 113';
    ordner = Datenordner(nasPfad);
    await Directory(nasPfad).create(recursive: true);
    await VereinsPruefung.anlegen(ordner, vereinsname: 'KGV Sonnenhang', app: 'Test');
    await anderesGeraet().aendern((m) => m['a'] = 1, neuAnlegenErlaubt: true);
    stand = LokalerStand(Directory('${tmp.path}/geraet/app/support'), app: 'Kassenbuch');
    kb = ZwischenspeicherDaten(
        GemeinsameDaten(ordner, app: 'Kassenbuch', datei: ordner.kassenbuchDatei),
        stand: stand);
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test('ohne Verbindung weiterarbeiten, danach übertragen, Zwischenspeicher leer',
      () async {
    final s0 = await kb.lesen();
    expect(s0!.daten['a'], 1);
    expect(kb.offline, isFalse);

    await trennen();
    final s1 = await kb.lesen();
    expect(kb.offline, isTrue);
    expect(s1!.daten['a'], 1);
    final s2 = await kb.aendern((m) => m['a'] = 2, erwartetePruefsumme: s1.pruefsumme);
    expect(kb.offline, isTrue);
    expect(await kb.hatAusstehendes(), isTrue);
    expect(await kb.ausstehendSeit(), isNotNull);
    await kb.aendern((m) => m['b'] = 'offline', erwartetePruefsumme: s2.pruefsumme);
    expect((await kb.lesen())!.daten, {'a': 2, 'b': 'offline'});
    expect(
        await stand.arbeitsweise(gemeinsamGewaehlt: true, erreichbar: false),
        Arbeitsweise.offline);
    expect((await kb.nachholen()).status, NachholStatus.ohneVerbindung);

    await verbinden();
    // Vor dem Nachholen zeigt lesen die eigene, noch wartende Fassung
    expect((await kb.lesen())!.daten['b'], 'offline');
    final n = await kb.nachholen();
    expect(n.status, NachholStatus.uebertragen);
    expect(await imOrdner(), {'a': 2, 'b': 'offline'});
    expect(await kb.hatAusstehendes(), isFalse);
    expect((await kb.nachholen()).status, NachholStatus.nichtsOffen);
    expect(kb.offline, isFalse);
  });

  test('nach dem Wiederverbinden überträgt aendern zuerst die wartende Änderung',
      () async {
    await kb.lesen();
    await trennen();
    final s = await kb.aendern((m) => m['a'] = 2);
    await verbinden();
    await kb.aendern((m) => m['c'] = 3, erwartetePruefsumme: s.pruefsumme);
    expect(await imOrdner(), {'a': 2, 'c': 3});
    expect(await kb.hatAusstehendes(), isFalse);
  });

  test('Konflikt: anderes Gerät hat gespeichert – Neu laden oder Meine Fassung',
      () async {
    await kb.lesen();
    await trennen();
    await kb.aendern((m) => m['a'] = 2);
    await verbinden();
    await anderesGeraet().aendern((m) => m['a'] = 9);

    final n = await kb.nachholen();
    expect(n.status, NachholStatus.konflikt);
    expect(n.grund, LokalerStandTexte.konflikt);
    expect(await kb.hatAusstehendes(), isTrue);
    expect((await imOrdner())['a'], 9); // nichts überschrieben
    await expectLater(kb.aendern((m) => m['x'] = 1),
        throwsA(isA<DatenWurdenGeaendert>()));

    // „Meine Fassung speichern“
    await kb.meineFassungSpeichern();
    expect((await imOrdner())['a'], 2);
    expect(await kb.hatAusstehendes(), isFalse);

    // nochmal Konflikt, diesmal „Neu laden“
    await kb.lesen();
    await trennen();
    await kb.aendern((m) => m['a'] = 5);
    await verbinden();
    await anderesGeraet().aendern((m) => m['a'] = 7);
    expect((await kb.nachholen()).status, NachholStatus.konflikt);
    final ablage = await kb.ausstehendVerwerfen();
    expect(ablage, isNotNull);
    expect(ablage!.path, startsWith(stand.verworfeneKopien.path));
    expect(jsonDecode(await ablage.readAsString())['text'], contains('"a": 5'));
    expect(await kb.hatAusstehendes(), isFalse);
    expect((await kb.lesen())!.daten['a'], 7);
  });

  test('fremder Verein am selben Ort: nicht übertragen, beiseitelegen', () async {
    await kb.lesen();
    await trennen();
    await kb.aendern((m) => m['a'] = 2);
    // An derselben Stelle liegt jetzt ein anderer Verein
    await Directory(nasPfad).create(recursive: true);
    await VereinsPruefung.anlegen(ordner, vereinsname: 'Gartenfreunde Am Wasserturm', app: 'Test');
    await anderesGeraet().aendern((m) => m['fremd'] = true, neuAnlegenErlaubt: true);

    final n = await kb.nachholen();
    expect(n.status, NachholStatus.verworfen);
    expect(n.grund, contains('andere Vereinskennung'));
    expect(n.ablage, isNotNull);
    expect(await imOrdner(), {'fremd': true});
    expect(await kb.hatAusstehendes(), isFalse);
  });

  test('ohne Verbindung und ohne gemerkten Stand: OhneVerbindung', () async {
    await trennen();
    await expectLater(kb.lesen(), throwsA(isA<OhneVerbindung>()));
    await expectLater(kb.aendern((m) => m['a'] = 2), throwsA(isA<OhneVerbindung>()));
    expect(
        await stand.arbeitsweise(gemeinsamGewaehlt: true, erreichbar: false),
        Arbeitsweise.keinStand);
  });

  test('gemerkter Stand eines anderen Ordners wird nicht benutzt', () async {
    await kb.lesen();
    final anderer = Datenordner('${tmp.path}/Volumes/Anders');
    final kb2 = ZwischenspeicherDaten(
        GemeinsameDaten(anderer, app: 'Kassenbuch', datei: anderer.kassenbuchDatei),
        stand: LokalerStand(Directory('${tmp.path}/geraet2/app/support'), app: 'Kassenbuch'),
        zwischenspeicher: kb.zwischenspeicher);
    await expectLater(kb2.lesen(), throwsA(isA<OhneVerbindung>()));
  });

  test('Dokumente ohne Verbindung: später ablegen, nie überschreiben', () async {
    final ort = LokalerStand.ortVonOrdner(nasPfad);
    final doks = DateiZwischenspeicher(Directory('${tmp.path}/geraet/app/support/doks'),
        ort: ort);
    await doks.ablegen('dokumente/Begehung/Parzelle 12/Begehung.pdf', utf8.encode('neu'));
    await doks.ablegen('dokumente/Begehung/Parzelle 12/Begehung.pdf', utf8.encode('neu2'));
    await doks.ablegen('dokumente/Pachtvertrag/Parzelle 3/Vertrag.pdf', utf8.encode('v'));
    expect(await doks.anzahl(), 3);

    // im Ordner liegt schon eine andere Begehung.pdf
    final vorhanden = File(ordner.pfad(['dokumente', 'Begehung', 'Parzelle 12', 'Begehung.pdf']));
    await vorhanden.parent.create(recursive: true);
    await vorhanden.writeAsString('alt');

    await trennen();
    expect((await doks.nachholen(ordner)).status, NachholStatus.ohneVerbindung);
    await verbinden();
    final falsch = await doks.nachholen(Datenordner('${tmp.path}/Volumes/Anders'));
    expect(falsch.status, NachholStatus.verworfen);
    final n = await doks.nachholen(ordner);
    expect(n.status, NachholStatus.uebertragen);
    expect(n.anzahl, 3);
    expect(await vorhanden.readAsString(), 'alt');
    final namen = Directory(vorhanden.parent.path)
        .listSync()
        .map((e) => e.uri.pathSegments.last)
        .toSet();
    expect(namen.length, 3); // alt + zwei neue mit freiem Namen
    expect(
        await File(ordner.pfad(['dokumente', 'Pachtvertrag', 'Parzelle 3', 'Vertrag.pdf']))
            .readAsString(),
        'v');
    expect(await doks.anzahl(), 0);
  });

  test('Gesamtsicherung überträgt wartende Änderungen des Ordners vorher', () async {
    await kb.lesen();
    await trennen();
    await kb.aendern((m) => m['a'] = 2);
    await verbinden();
    final w = await Gesamtsicherung.wartendeNachholen(const [], ordnerDaten: [kb]);
    expect(w.allesNachgeholt, isTrue);
    expect(w.nachgeholt, ['kassenbuch.json']);
    expect((await imOrdner())['a'], 2);
  });

  test('Gerät leeren warnt vor wartenden Änderungen', () async {
    await kb.lesen();
    await trennen();
    await kb.aendern((m) => m['a'] = 2);
    final b = await GeraetLeeren(
      app: 'Kassenbuch',
      geraet: 'Mac',
      datenbereich: [stand.geraeteOrdner],
      einstellungen: const {},
      einstellungenLeeren: () async {},
    ).pruefen();
    expect(b.wartendeAenderungen, 1);
    expect(b.text, contains('1 Änderung wartet noch auf die Übertragung'));
  });
}
