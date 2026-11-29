// Geräte-Test der SVGCloud: Anmelden, Dateiliste, Hochladen, Zurücklesen,
// Ändern, Konflikt und Ablegen ohne Überschreiben – mit Zeitmessung.
// Legt nur Dateien unter austausch/_geraetetest/ an; Vereinsdaten bleiben
// unberührt.
//
// WebDAV-Laufwerk (Gerätezugang von svgcloud.de › Cloud-Zugänge):
//   dart run tool/svgcloud_geraetetest.dart --webdav https://svgcloud.de/webdav/club-38/ --benutzer club38-… --ordner Musteranlage
//   (Passwort wird abgefragt und nicht gespeichert)
//
// Datei-API mit Verbindungsschlüssel (bisheriger Weg):
//   dart run tool/svgcloud_geraetetest.dart --schluessel <Verbindungsschlüssel>
//   dart run tool/svgcloud_geraetetest.dart --roh | --vergessen

import 'dart:convert';
import 'dart:io';

import 'package:svg_datenordner/svg_datenordner.dart';

class DateiTokenSpeicher implements SvgCloudTokenSpeicher {
  DateiTokenSpeicher(this.datei);
  final File datei;
  @override
  Future<String?> lesen() async => await datei.exists() ? (await datei.readAsString()).trim() : null;
  @override
  Future<void> speichern(String token) async {
    await datei.writeAsString(token);
    if (!Platform.isWindows) await Process.run('chmod', ['600', datei.path]);
  }

  @override
  Future<void> loeschen() async {
    if (await datei.exists()) await datei.delete();
  }
}

String? wert(List<String> args, String name) {
  final i = args.indexOf(name);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : null;
}

var fehler = 0;

Future<T?> schritt<T>(String name, Future<T> Function() f) async {
  stdout.write('• $name … ');
  final uhr = Stopwatch()..start();
  try {
    final r = await f();
    print('OK (${uhr.elapsedMilliseconds} ms)');
    return r;
  } on SvgCloudFehler catch (e) {
    fehler++;
    print('FEHLER nach ${uhr.elapsedMilliseconds} ms: ${e.meldung}${e.status == null ? '' : ' (HTTP ${e.status})'}');
    return null;
  } catch (e) {
    fehler++;
    print('FEHLER nach ${uhr.elapsedMilliseconds} ms: $e');
    return null;
  }
}

Future<void> main(List<String> args) async {
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? '.';
  late final SvgCloudSpeicher speicher;

  final webdav = wert(args, '--webdav');
  if (webdav != null) {
    final benutzer = wert(args, '--benutzer') ?? '';
    var passwort = Platform.environment['SVGCLOUD_PASSWORT'] ?? '';
    if (passwort.isEmpty) {
      stdout.write('Passwort des Gerätezugangs: ');
      try {
        stdin.echoMode = false;
      } catch (_) {}
      passwort = stdin.readLineSync() ?? '';
      try {
        stdin.echoMode = true;
      } catch (_) {}
      print('');
    }
    final v = SvgWebDavVerbindung(zugangSpeicher: SvgCloudTokenImSpeicher());
    final ok = await schritt('Anmelden am WebDAV-Laufwerk',
        () => v.anmelden(SvgWebDavZugang(adresse: Uri.parse(webdav), benutzer: benutzer, passwort: passwort)));
    if (ok == null && fehler > 0) exit(2);
    final liste = await schritt('Ordner im Vereinslaufwerk lesen', v.ordnerListe);
    if (liste != null) print('    ${liste.map((o) => o.name).join(', ')}');
    final ordner = wert(args, '--ordner') ?? '';
    if (ordner.isNotEmpty) {
      await schritt('Ordner „$ordner“ wählen', () async {
        await v.ordnerAnlegen(ordner);
        await v.ordnerWaehlen(ordner);
      });
    }
    speicher = v;
  } else {
    final tokenSpeicher = DateiTokenSpeicher(File('$home/.svgcloud_geraetetest_token'));
    if (args.contains('--vergessen')) {
      await tokenSpeicher.loeschen();
      print('Gemerkter Test-Token gelöscht.');
      return;
    }
    final cloud = SvgCloudVerbindung(tokenSpeicher: tokenSpeicher);
    if (args.contains('--roh')) cloud.hochladeArt = SvgCloudHochladeArt.roh;
    final schluessel = wert(args, '--schluessel');
    if (schluessel != null) {
      await schritt('Gerät koppeln', () => cloud.koppeln(schluessel, geraetename: 'Gerätetest ${Platform.localHostname}', app: 'Geraetetest'));
    }
    if (!await cloud.istGekoppelt()) {
      print('Nicht gekoppelt. Bitte mit --webdav … oder --schluessel … aufrufen.');
      exit(1);
    }
    final ping = await schritt('Verbindung prüfen (ping)', cloud.pruefen);
    if (ping != null) print('    Antwort: ${jsonEncode(ping)}');
    speicher = cloud;
  }

  final stempel = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
  final pfad = 'austausch/_geraetetest/test_$stempel.txt';
  const text1 = 'SVGCloud Gerätetest – erste Fassung äöüß';
  const text2 = 'SVGCloud Gerätetest – zweite Fassung';

  final d1 = await schritt('Neue Datei hochladen ($pfad)',
      () => speicher.speichern(pfad, utf8.encode(text1), erwarteteFassung: ''));
  if (d1 != null) print('    Fassung laut Server: ${d1.fassung.isEmpty ? '(keine – Versionsprüfung nicht möglich!)' : d1.fassung}');

  final gelesen = await schritt('Datei über den Pfad finden', () => speicher.datei(pfad));
  final inhalt = gelesen == null ? null : await schritt('Datei wieder lesen', () => speicher.herunterladen(gelesen));
  if (inhalt != null) {
    final t = utf8.decode(inhalt, allowMalformed: true);
    if (t == text1) {
      print('    Inhalt stimmt überein (auch Umlaute).');
    } else {
      fehler++;
      print('    ABWEICHUNG – gelesen: ${t.length > 200 ? '${t.substring(0, 200)}…' : t}');
    }
  }

  final f1 = d1?.fassung ?? gelesen?.fassung ?? '';
  final d2 = await schritt('Datei ändern (mit Fassung $f1)',
      () => speicher.speichern(pfad, utf8.encode(text2), erwarteteFassung: f1));
  if (d2 != null) print('    neue Fassung: ${d2.fassung}');

  stdout.write('• Konflikt prüfen (nochmals mit der alten Fassung) … ');
  try {
    await speicher.speichern(pfad, utf8.encode('darf nicht ankommen'), erwarteteFassung: f1);
    fehler++;
    print('FEHLER: Der Server hat die veraltete Fassung angenommen – keine Versionsprüfung (If-Match/412 bzw. 409).');
  } on SvgCloudVersionKonflikt {
    print('OK (abgelehnt)');
  } on SvgCloudFehler catch (e) {
    fehler++;
    print('FEHLER: ${e.meldung} (HTTP ${e.status})');
  }

  stdout.write('• Neue Datei unter vorhandenem Namen (darf nicht überschreiben) … ');
  try {
    await speicher.speichern(pfad, utf8.encode('darf nicht ankommen'), erwarteteFassung: '');
    fehler++;
    print('FEHLER: vorhandene Datei wurde überschrieben (If-None-Match fehlt).');
  } on SvgCloudVersionKonflikt {
    print('OK (abgelehnt)');
  } on SvgCloudFehler catch (e) {
    fehler++;
    print('FEHLER: ${e.meldung} (HTTP ${e.status})');
  }

  final d3 = await schritt('Dokument ablegen ohne Überschreiben', () => cloudDokumentAblegen(speicher, pfad, utf8.encode('Kopie')));
  if (d3 != null) print('    abgelegt als: ${d3.pfad}');

  final alle = await schritt('Ganze Dateiliste des Datenordners lesen', speicher.dateiliste);
  if (alle != null) print('    ${alle.length} Dateien');

  print('');
  print(fehler == 0
      ? 'Alles bestanden. Die Testdateien liegen unter austausch/_geraetetest/ und können gelöscht werden.'
      : '$fehler Schritt(e) fehlgeschlagen – bitte diese Ausgabe an Andreas bzw. den Datensync-Chat geben.');
  exit(fehler == 0 ? 0 : 2);
}
