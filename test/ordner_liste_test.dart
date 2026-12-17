import 'dart:io';

import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

void main() {
  tearDown(() {
    SvgOrdnerListe.ersatz = null;
    SvgOrdnerListe.geaendert = null;
  });

  test('ohne Ersatz wie Directory.list', () async {
    final d = await Directory.systemTemp.createTemp('liste');
    await File('${d.path}/a.txt').writeAsString('a');
    await Directory('${d.path}/u').create();
    await File('${d.path}/u/b.txt').writeAsString('b');
    final alle = await SvgOrdnerListe.dateien(d);
    expect(alle.map((f) => f.path.split(Platform.pathSeparator).last).toSet(), {'a.txt', 'b.txt'});
    await d.delete(recursive: true);
  });

  test('verweigertes Auflisten: Ersatz liefert Dateien und Ordner', () async {
    final pfad = '${Directory.systemTemp.path}/gibt_es_nicht_${DateTime.now().microsecondsSinceEpoch}';
    SvgOrdnerListe.ersatz = (p, rekursiv) async => const SvgOrdnerInhalt(
          dateien: ['2026/x/begehung_a.json', 'eins.json'],
          ordner: ['2026', '2026/x'],
        );
    final dateien = await SvgOrdnerListe.dateien(Directory(pfad));
    expect(dateien.length, 2);
    expect(dateien.first.path, endsWith('begehung_a.json'));
  });

  test('eintraegeSync: erst leer, dann Stand aus dem Hintergrund', () async {
    final pfad = '${Directory.systemTemp.path}/gibt_es_nicht_sync_${DateTime.now().microsecondsSinceEpoch}';
    var gerufen = 0;
    SvgOrdnerListe.geaendert = () => gerufen++;
    SvgOrdnerListe.ersatz = (p, rekursiv) async => const SvgOrdnerInhalt(
          dateien: ['Pachtvertrag/Parzelle 1/v.pdf', 'liesmich.txt'],
          ordner: ['Pachtvertrag', 'Pachtvertrag/Parzelle 1'],
        );
    expect(SvgOrdnerListe.eintraegeSync(Directory(pfad)), isEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(gerufen, 1);
    final oben = SvgOrdnerListe.eintraegeSync(Directory(pfad));
    expect(oben.whereType<Directory>().single.path, endsWith('Pachtvertrag'));
    expect(oben.whereType<File>().single.path, endsWith('liesmich.txt'));
    final unter = SvgOrdnerListe.eintraegeSync(Directory('$pfad/Pachtvertrag/Parzelle 1'));
    expect(unter.whereType<File>().single.path, endsWith('v.pdf'));
  });
}
