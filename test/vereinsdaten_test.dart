import 'dart:io';
import 'dart:typed_data';

import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  late Datenordner ordner;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('vereinsdaten_');
    ordner = Datenordner(tmp.path);
    await ordner.grundordnerAnlegen();
  });
  tearDown(() async => tmp.delete(recursive: true));

  SvgVereinsdatenImOrdner ort() =>
      SvgVereinsdatenImOrdner(ordner, app: 'Test', neuAnlegen: true);

  test('leerer Ordner: Werte der ersten App werden eingetragen', () async {
    final s = await SvgVereinsdatenAbgleich.pruefen(
      ort: ort(),
      appWerte: {'vereinsname': 'KGV Sonnenblume e. V.', 'ort': 'Halle'},
      appLogo: Uint8List.fromList([1, 2, 3]),
      schonAbgeglichen: false,
      geaendertVon: 'Test',
    );
    expect(s.schritt, SvgVereinsdatenSchritt.eingetragen);
    final v = await ort().lesen();
    expect(v!.felder['vereinsname'], 'KGV Sonnenblume e. V.');
    expect(await ort().logoLesen(v.logoPfad), [1, 2, 3]);
  });

  test('neue App ohne eigene Werte übernimmt ohne Rückfrage', () async {
    await SvgVereinsdatenAbgleich.pruefen(
      ort: ort(),
      appWerte: {'vereinsname': 'KGV Sonnenblume e. V.', 'verein.iban': 'DE02 1203 0000 0000 2020 51'},
      schonAbgeglichen: false,
      geaendertVon: 'A',
    );
    final s = await SvgVereinsdatenAbgleich.pruefen(
      ort: ort(),
      appWerte: {'vereinsname': '', 'ort': ''},
      schonAbgeglichen: false,
      geaendertVon: 'B',
    );
    expect(s.schritt, SvgVereinsdatenSchritt.uebernehmen);
    expect(s.werte['verein.iban'], 'DE02120300000000202051');
  });

  test('abweichende Werte führen zum Abgleich, anwenden schreibt die Wahl',
      () async {
    await SvgVereinsdatenAbgleich.pruefen(
      ort: ort(),
      appWerte: {'vereinsname': 'KGV Sonnenblume e. V.', 'ort': 'Halle'},
      schonAbgeglichen: false,
      geaendertVon: 'A',
    );
    final s = await SvgVereinsdatenAbgleich.pruefen(
      ort: ort(),
      appWerte: {'vereinsname': 'Kleingartenverein Sonnenblume e. V.', 'ort': 'Halle'},
      schonAbgeglichen: false,
      geaendertVon: 'B',
    );
    expect(s.schritt, SvgVereinsdatenSchritt.abgleichNoetig);
    expect(s.felder, ['vereinsname']);
    final neu = await SvgVereinsdatenAbgleich.anwenden(
      ort: ort(),
      stand: s,
      nimmApp: {'vereinsname'},
      geaendertVon: 'B',
    );
    expect(neu.werte['vereinsname'], 'Kleingartenverein Sonnenblume e. V.');
    expect((await ort().lesen())!.felder['vereinsname'],
        'Kleingartenverein Sonnenblume e. V.');
  });

  test('teilen schreibt erst nach dem Abgleich', () async {
    await SvgVereinsdatenAbgleich.pruefen(
      ort: ort(),
      appWerte: {'vereinsname': 'A'},
      schonAbgeglichen: false,
      geaendertVon: 'A',
    );
    expect(
        await SvgVereinsdatenAbgleich.teilen(
            ort: ort(),
            appWerte: {'vereinsname': 'B'},
            schonAbgeglichen: false,
            geaendertVon: 'B'),
        isFalse);
    expect(
        await SvgVereinsdatenAbgleich.teilen(
            ort: ort(),
            appWerte: {'vereinsname': 'B'},
            schonAbgeglichen: true,
            geaendertVon: 'B'),
        isTrue);
    expect((await ort().lesen())!.felder['vereinsname'], 'B');
  });

  test('Lücken im gemeinsamen Teil werden ohne Rückfrage gefüllt, auch das Logo',
      () async {
    await SvgVereinsdatenAbgleich.pruefen(
      ort: ort(),
      appWerte: {'vereinsname': 'KGV Sonnenblume e. V.'},
      schonAbgeglichen: false,
      geaendertVon: 'A',
    );
    final s = await SvgVereinsdatenAbgleich.pruefen(
      ort: ort(),
      appWerte: {'vereinsname': 'KGV Sonnenblume e. V.', 'telefon': '0345 123'},
      appLogo: Uint8List.fromList([9, 9]),
      schonAbgeglichen: false,
      geaendertVon: 'B',
    );
    expect(s.schritt, SvgVereinsdatenSchritt.uebernehmen);
    final v = await ort().lesen();
    expect(v!.felder['telefon'], '0345 123');
    expect(await ort().logoLesen(v.logoPfad), [9, 9]);
  });
}
