import 'dart:convert';
import 'dart:io';

import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

Vereinskennung kennung(String k, [String name = 'KGV Sonnenhang e. V.']) =>
    Vereinskennung(name: name, kennung: k, angelegtAm: DateTime(2026, 12, 1));

void main() {
  late Directory tmp;
  late Directory support;
  late LokalerStand stand;

  final nas = LokalerStand.ortVonOrdner('/Volumes/Cloud 113');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('svg_stand');
    support = Directory('${tmp.path}/geraet/app/support');
    stand = LokalerStand(support, app: 'Kassenbuch');
  });

  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  group('Rückkopplung', () {
    test('nie abgeglichen: nicht schreiben', () async {
      final p = await stand.pruefen(ort: nas, kennungImOrdner: kennung('aaaa'));
      expect(p.status, SchreibStatus.verweigert);
      expect(p.grund, LokalerStandTexte.grundNieAbgeglichen);
    });

    test('gleiche Kennung: schreiben, auch wenn die NAS anders eingebunden ist',
        () async {
      await stand.stempeln(ort: nas, kennung: 'aaaa', verein: 'KGV Sonnenhang');
      final p1 = await stand.pruefen(ort: nas, kennungImOrdner: kennung('aaaa'));
      expect(p1.darfSchreiben, isTrue);
      expect(p1.neuStempeln, isFalse);
      final p2 = await stand.pruefen(
          ort: LokalerStand.ortVonOrdner('/Volumes/Cloud 113-1'),
          kennungImOrdner: kennung('aaaa'));
      expect(p2.darfSchreiben, isTrue);
      expect(p2.neuStempeln, isTrue);
    });

    test('andere Kennung: nicht schreiben, Grund nennt den Verein', () async {
      await stand.stempeln(ort: nas, kennung: 'aaaa');
      final p = await stand.pruefen(
          ort: nas, kennungImOrdner: kennung('bbbb', 'Gartenfreunde Am Wasserturm'));
      expect(p.status, SchreibStatus.verweigert);
      expect(p.grund, contains('andere Vereinskennung'));
      expect(p.grund, contains('Gartenfreunde Am Wasserturm'));
    });

    test('Kennung fehlt im Ordner (geleert/ersetzt): nicht schreiben', () async {
      await stand.stempeln(ort: nas, kennung: 'aaaa');
      final p = await stand.pruefen(
          ort: nas, kennungImOrdner: null, ordnerHatDaten: true);
      expect(p.grund, LokalerStandTexte.grundKennungFehlt);
    });

    test('ohne Kennung: nur selber Ort mit Daten', () async {
      await stand.stempeln(ort: nas);
      expect(
          (await stand.pruefen(ort: nas, kennungImOrdner: null, ordnerHatDaten: true))
              .darfSchreiben,
          isTrue);
      expect(
          (await stand.pruefen(ort: nas, kennungImOrdner: null)).grund,
          LokalerStandTexte.grundOrdnerLeer);
      expect(
          (await stand.pruefen(
                  ort: LokalerStand.ortVonOrdner('/Volumes/Anders'),
                  kennungImOrdner: null,
                  ordnerHatDaten: true))
              .grund,
          LokalerStandTexte.grundAndererOrdner);
    });

    test('Kennung inzwischen angelegt: schreiben und neu stempeln', () async {
      await stand.stempeln(ort: nas);
      final p = await stand.pruefen(
          ort: nas, kennungImOrdner: kennung('cccc'), ordnerHatDaten: true);
      expect(p.darfSchreiben, isTrue);
      expect(p.neuStempeln, isTrue);
      final p2 = await stand.pruefen(ort: nas, kennungImOrdner: kennung('cccc'));
      expect(p2.status, SchreibStatus.verweigert); // ohne Daten im Ordner nicht
    });

    test('nicht lesbar: weder schreiben noch verwerfen', () async {
      await stand.stempeln(ort: nas, kennung: 'aaaa');
      final p = await stand.pruefen(
          ort: nas, kennungImOrdner: null, kennungLesbar: false);
      expect(p.status, SchreibStatus.nichtPruefbar);
      expect(p.darfSchreiben, isFalse);
    });

    test('bewusst übernehmen (Umzug, Ersteinrichtung): immer erlaubt', () async {
      final p = await stand.pruefen(
          ort: nas, kennungImOrdner: kennung('dddd'), bewusstUebernehmen: true);
      expect(p.darfSchreiben, isTrue);
      expect(p.neuStempeln, isTrue);
    });

    test('verwerfen legt den Stand auf dem Gerät ab, nicht im Ordner', () async {
      await stand.stempeln(ort: nas, kennung: 'aaaa', verein: 'Alt');
      final f = await stand.verwerfen(utf8.encode('{"buchungen":[1,2]}'),
          grund: LokalerStandTexte.grundAndererOrdner);
      expect(f.path, startsWith(stand.verworfeneKopien.path));
      expect(stand.verworfeneKopien.path,
          endsWith('backups${Platform.pathSeparator}verworfene_lokale_kopie'));
      expect(await f.readAsString(), '{"buchungen":[1,2]}');
      final info = jsonDecode(await File('${f.path}.info.json').readAsString());
      expect(info['grund'], LokalerStandTexte.grundAndererOrdner);
      expect(info['stempel']['verein'], 'Alt');
      final f2 = await stand.verwerfen(utf8.encode('{}'));
      expect(f2.path, isNot(f.path)); // nichts überschrieben
    });

    test('Meldungen', () {
      final t = LokalerStandTexte.verworfen(LokalerStandTexte.grundOrdnerLeer,
          ablage: '/x/kopie.json');
      expect(t, startsWith('Nicht in den Datenordner geschrieben: Im Ordner'));
      expect(t, contains('Der Stand des Ordners wurde neu geladen.'));
      expect(t, endsWith('liegt unter /x/kopie.json.'));
      expect(LokalerStandTexte.offline(wartend: 2, seit: DateTime(2026, 12, 6, 9, 5)),
          contains('2 Änderungen warten auf die Übertragung (seit 06.12.2026, 09:05)'));
      expect(LokalerStandTexte.uebertragen(1), contains('1 Änderung in den Datenordner'));
    });
  });

  group('Betriebsart', () {
    test('nach dem Umzug: lokaler Ordner getrennt, ohne Verbindung nur lesen',
        () async {
      final lokal = await Directory('${tmp.path}/geraet/app/dokumente/Datenordner')
          .create(recursive: true);
      await stand.aufLokalUmgestellt(ort: LokalerStand.ortVonOrdner(lokal.path));
      expect(await stand.darfLokalenOrdnerBenutzen(lokal.path), isTrue);
      expect(
          await stand.arbeitsweise(gemeinsamGewaehlt: false, erreichbar: true),
          Arbeitsweise.lokal);

      await stand.umzugAbgeschlossen(
          ort: nas,
          kennung: 'aaaa',
          verein: 'KGV Sonnenhang',
          alterLokalerOrdner: lokal.path,
          anzeigeOrt: 'Cloud 113');
      expect(await stand.darfLokalenOrdnerBenutzen(lokal.path), isFalse);
      expect(
          await File('${lokal.path}/${LokalerStand.getrenntHinweisDatei}').readAsString(),
          contains('nicht mehr benutzt'));
      final s = (await stand.lesen())!;
      expect(s.betriebsart, 'gemeinsam');
      expect(s.kennung, 'aaaa');
      expect(s.getrennterOrdner, LokalerStand.ortVonOrdner(lokal.path));

      // verbunden
      expect(
          await stand.arbeitsweise(gemeinsamGewaehlt: true, erreichbar: true),
          Arbeitsweise.gemeinsam);
      // ohne Verbindung und ohne Lesekopie
      expect(
          await stand.arbeitsweise(gemeinsamGewaehlt: true, erreichbar: false),
          Arbeitsweise.keinStand);
      // mit Lesekopie: weiterarbeiten (offline) – nie lokal
      await stand.lesekopieMerken('daten/kassenbuch.json', '{"a":1}',
          ort: nas, kennung: 'aaaa', pruefsumme: 'v3');
      expect(
          await stand.arbeitsweise(gemeinsamGewaehlt: true, erreichbar: false),
          Arbeitsweise.offline);
      // gemeinsamer Betrieb vermerkt, aber Ordnerwahl verloren: nicht lokal
      expect(
          await stand.arbeitsweise(gemeinsamGewaehlt: false, erreichbar: false),
          Arbeitsweise.offline);

      // Stempeln (nach Laden) behält Betriebsart und Trennung
      await stand.stempeln(ort: nas, kennung: 'aaaa');
      expect((await stand.lesen())!.betriebsart, 'gemeinsam');
      expect(await stand.darfLokalenOrdnerBenutzen(lokal.path), isFalse);

      // ausdrücklich zurück auf „Nur auf diesem Gerät“
      final neuLokal = await Directory('${tmp.path}/geraet/app/dokumente/Neu')
          .create(recursive: true);
      await stand.aufLokalUmgestellt(ort: LokalerStand.ortVonOrdner(neuLokal.path));
      expect(await stand.darfLokalenOrdnerBenutzen(neuLokal.path), isTrue);
      expect(
          await stand.arbeitsweise(gemeinsamGewaehlt: false, erreichbar: true),
          Arbeitsweise.lokal);
    });

    test('Lesekopie nur vom selben Verein bzw. Ort', () async {
      await stand.stempeln(ort: nas, kennung: 'aaaa');
      await stand.lesekopieMerken('daten/kassenbuch.json', '{"a":1}',
          ort: nas, kennung: 'aaaa', pruefsumme: 'v3');
      final l = await stand.lesekopieLesen('daten/kassenbuch.json',
          ort: LokalerStand.ortVonOrdner('/Volumes/Cloud 113-1'));
      expect(l, isNotNull); // gleiche Kennung (aus dem Stempel), anderer Einhängepunkt
      expect(l!.text, '{"a":1}');
      expect(l.pruefsumme, 'v3');
      expect(
          await stand.lesekopieLesen('daten/kassenbuch.json',
              ort: nas, kennung: 'bbbb'),
          isNull); // anderer Verein
      expect(await stand.lesekopieLesen('daten/fehlt.json', ort: nas), isNull);

      await stand.lesekopieMerken('daten/ohne.json', '{}', ort: nas);
      final o = LokalerStand(Directory('${tmp.path}/x/y/z'), app: 'Test');
      expect(await o.lesekopieLesen('daten/ohne.json', ort: nas), isNull);
      expect(await stand.lesekopieLesen('daten/ohne.json', ort: nas, kennung: ''),
          isNotNull);
    });
  });

  test('Gerät leeren nennt den Verein des Stempels und entfernt ihn', () async {
    await stand.stempeln(ort: nas, kennung: 'aaaa', verein: 'KGV Sonnenhang');
    final g = GeraetLeeren(
      app: 'Kassenbuch',
      geraet: 'Mac',
      datenbereich: [support],
      einstellungen: const {},
      einstellungenLeeren: () async {},
    );
    final b = await g.pruefen();
    expect(b.zuletztAbgeglichen?.kennung, 'aaaa');
    expect(b.text, contains('gehört zuletzt zu: KGV Sonnenhang'));
    await g.ausfuehren('${tmp.path}/usb', bestaetigt: true);
    expect(await stand.lesen(), isNull);
  });
}
