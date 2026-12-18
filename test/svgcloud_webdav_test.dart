import 'dart:convert';
import 'dart:io';

import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

/// Kleiner WebDAV-Ersatzserver mit ETags, If-Match/If-None-Match und Basic-Auth.
class ErsatzWebDav {
  late HttpServer server;
  final dateien = <String, Map<String, Object>>{}; // rel. Pfad -> {bytes, etag}
  final ordner = <String>{''};
  var zaehler = 0;
  bool hrefOhneVorsatz = false;
  static const vorsatz = '/webdav/club-38';

  Uri get adresse => Uri.parse('http://${server.address.host}:${server.port}$vorsatz/');

  Future<void> starten() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_bearbeiten);
  }

  Future<void> stoppen() => server.close(force: true);

  static String _rel(String pfad) {
    final p = Uri.decodeComponent(pfad);
    var r = p.startsWith(vorsatz) ? p.substring(vorsatz.length) : p;
    return r.split('/').where((s) => s.isNotEmpty).join('/');
  }

  String _href(String rel, bool istOrdner) {
    final teile = rel.isEmpty ? <String>[] : rel.split('/');
    final enc = teile.map(Uri.encodeComponent).join('/');
    final v = hrefOhneVorsatz ? '/club-38' : vorsatz;
    return '$v/$enc${istOrdner && rel.isNotEmpty ? '/' : ''}';
  }

  String _eintrag(String rel) {
    final istOrdner = ordner.contains(rel);
    final d = dateien[rel];
    return '<D:response><D:href>${_href(rel, istOrdner)}</D:href><D:propstat><D:prop>'
        '<D:resourcetype>${istOrdner ? '<D:collection/>' : ''}</D:resourcetype>'
        '${d == null ? '' : '<D:getetag>&quot;${d['etag']}&quot;</D:getetag><D:getcontentlength>${(d['bytes'] as List).length}</D:getcontentlength>'}'
        '<D:getlastmodified>${HttpDate.format(DateTime.utc(2026, 11, 29, 10))}</D:getlastmodified>'
        '</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>';
  }

  Future<void> _bearbeiten(HttpRequest req) async {
    final res = req.response;
    final roh = await req.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
    final erwartet = 'Basic ${base64Encode(utf8.encode('club38-test:geheim'))}';
    if (req.headers.value(HttpHeaders.authorizationHeader) != erwartet) {
      res.statusCode = 401;
      return res.close();
    }
    final rel = _rel(req.uri.path);
    final eltern = rel.contains('/') ? rel.substring(0, rel.lastIndexOf('/')) : '';
    switch (req.method) {
      case 'PROPFIND':
        if (!ordner.contains(rel) && !dateien.containsKey(rel)) {
          res.statusCode = 404;
          return res.close();
        }
        final teile = <String>[_eintrag(rel)];
        if (req.headers.value('depth') == '1' && ordner.contains(rel)) {
          for (final k in [...ordner, ...dateien.keys]) {
            if (k.isEmpty || k == rel) continue;
            final kEltern = k.contains('/') ? k.substring(0, k.lastIndexOf('/')) : '';
            if (kEltern == rel) teile.add(_eintrag(k));
          }
        }
        res.statusCode = 207;
        res.headers.contentType = ContentType('application', 'xml', charset: 'utf-8');
        res.write('<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">${teile.join()}</D:multistatus>');
        return res.close();
      case 'MKCOL':
        if (ordner.contains(rel) || dateien.containsKey(rel)) {
          res.statusCode = 405;
        } else if (!ordner.contains(eltern)) {
          res.statusCode = 409;
        } else {
          ordner.add(rel);
          res.statusCode = 201;
        }
        return res.close();
      case 'GET':
        final d = dateien[rel];
        if (d == null) {
          res.statusCode = 404;
          return res.close();
        }
        res.headers.set('etag', '"${d['etag']}"');
        res.add(d['bytes'] as List<int>);
        return res.close();
      case 'PUT':
        if (!ordner.contains(eltern)) {
          res.statusCode = 409;
          return res.close();
        }
        final d = dateien[rel];
        final ifMatch = req.headers.value('if-match');
        final ifNone = req.headers.value('if-none-match');
        if ((ifNone == '*' && d != null) || (ifMatch != null && (d == null || ifMatch != '"${d['etag']}"'))) {
          res.statusCode = 412;
          return res.close();
        }
        final etag = 'e${++zaehler}';
        dateien[rel] = {'bytes': roh, 'etag': etag};
        res.statusCode = d == null ? 201 : 204;
        res.headers.set('etag', '"$etag"');
        return res.close();
    }
    res.statusCode = 405;
    return res.close();
  }
}

void main() {
  late ErsatzWebDav s;
  late Directory tmp;

  setUp(() async {
    s = ErsatzWebDav();
    await s.starten();
    tmp = await Directory.systemTemp.createTemp('webdav_test');
  });
  tearDown(() async {
    await s.stoppen();
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Future<SvgWebDavVerbindung> angemeldet([String ordner = '']) async {
    final v = SvgWebDavVerbindung(zugangSpeicher: SvgCloudTokenImSpeicher());
    await v.anmelden(SvgWebDavZugang(adresse: s.adresse, benutzer: 'club38-test', passwort: 'geheim'));
    if (ordner.isNotEmpty) {
      await v.ordnerAnlegen(ordner);
      await v.ordnerWaehlen(ordner);
    }
    return v;
  }

  test('Anmeldung: falsches Passwort verständlich abgelehnt, richtiges gespeichert', () async {
    final speicher = SvgCloudTokenImSpeicher();
    final v = SvgWebDavVerbindung(zugangSpeicher: speicher);
    expect(await v.istGekoppelt(), isFalse);
    await expectLater(
        v.anmelden(SvgWebDavZugang(adresse: s.adresse, benutzer: 'club38-test', passwort: 'falsch')),
        throwsA(isA<SvgCloudFehler>().having((e) => e.status, 'status', 401)));
    await v.anmelden(SvgWebDavZugang(adresse: s.adresse, benutzer: ' club38-test', passwort: 'geheim '));
    expect(await v.istGekoppelt(), isTrue);
    expect(SvgWebDavZugang.ausJson(await speicher.lesen())!.benutzer, 'club38-test');
    await v.abmelden();
    await expectLater(v.dateiliste(), throwsA(isA<SvgCloudNichtGekoppelt>()));
  });

  test('Ordner anlegen, auflisten und wählen', () async {
    final v = await angemeldet();
    await v.ordnerAnlegen('Musteranlage');
    await v.ordnerAnlegen('Testanbindung SVG-Apps');
    final liste = await v.ordnerListe();
    expect(liste.map((o) => o.name), ['Musteranlage', 'Testanbindung SVG-Apps']);
    await v.ordnerWaehlen('Testanbindung SVG-Apps');
    await v.speichern('daten/verein.json', utf8.encode('{}'), erwarteteFassung: '');
    expect(s.dateien.containsKey('Testanbindung SVG-Apps/daten/verein.json'), isTrue);
  });

  test('gemeinsame Daten über WebDAV: anlegen, lesen, Konflikt zweier Geräte', () async {
    final va = await angemeldet('Musteranlage');
    final vb = await angemeldet('Musteranlage');
    final a = CloudGemeinsameDaten(va, pfad: 'daten/app_daten.json', zwischenspeicher: Directory('${tmp.path}/a'));
    final b = CloudGemeinsameDaten(vb, pfad: 'daten/app_daten.json', zwischenspeicher: Directory('${tmp.path}/b'));
    expect(await a.lesen(), isNull);
    await a.aendern((d) => d['stammdaten'] = {'vereinsname': 'KGV Test'}, neuAnlegenErlaubt: true);
    final gelesenB = await b.lesen();
    expect(gelesenB!.daten['stammdaten']['vereinsname'], 'KGV Test');
    await a.aendern((d) => d['x'] = 1);
    await expectLater(b.aendern((d) => d['y'] = 2, erwartetePruefsumme: gelesenB.pruefsumme),
        throwsA(isA<DatenWurdenGeaendert>()));
    final ok = await b.aendern((d) => d['y'] = 2);
    expect(ok.daten['x'], 1);
    expect(ok.daten['y'], 2);
  });

  test('Dateiliste rekursiv, Hilfsdateien übergangen, Dokumente nie überschrieben', () async {
    final v = await angemeldet('Musteranlage');
    await cloudDokumentAblegen(v, 'dokumente/Begehung/Parzelle 7/Protokoll Größe.pdf', [1]);
    final zweit = await cloudDokumentAblegen(v, 'dokumente/Begehung/Parzelle 7/Protokoll Größe.pdf', [2]);
    expect(zweit.pfad, 'dokumente/Begehung/Parzelle 7/Protokoll Größe (2).pdf');
    s.dateien['Musteranlage/dokumente/._Protokoll.pdf'] = {'bytes': <int>[0], 'etag': 'x'};
    final liste = (await v.dateiliste()).map((d) => d.pfad).toList();
    expect(liste, [
      'dokumente/Begehung/Parzelle 7/Protokoll Größe (2).pdf',
      'dokumente/Begehung/Parzelle 7/Protokoll Größe.pdf',
    ]);
    expect(await v.herunterladen((await v.datei('dokumente/Begehung/Parzelle 7/Protokoll Größe.pdf'))!), [1]);
    await expectLater(v.speichern('x/bild.exe', [1], erwarteteFassung: ''), throwsA(isA<SvgCloudFehler>()));
  });

  test('ohne Netz: letzter Stand aus dem Zwischenspeicher, Änderung wird nachgeholt', () async {
    final v = await angemeldet('Musteranlage');
    final c = CloudGemeinsameDaten(v, pfad: 'daten/kassenbuch.json', zwischenspeicher: Directory('${tmp.path}/c'));
    await c.aendern((d) => d['buchungen'] = [1], neuAnlegenErlaubt: true);
    final port = s.server.port;
    await s.stoppen();
    final offline = await c.lesen();
    expect(c.offline, isTrue);
    expect(offline!.daten['buchungen'], [1]);
    await expectLater(c.aendern((d) => (d['buchungen'] as List).add(2)), throwsA(isA<SvgCloudOffline>()));
    expect(await c.hatAusstehendes(), isTrue);
    s.server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    s.server.listen(s._bearbeiten);
    final nach = await c.nachholen();
    expect(nach!.daten['buchungen'], [1, 2]);
    expect(await c.hatAusstehendes(), isFalse);
  });

  test('Eigene NAS: Datenordner eine Ebene unter der Freigabe wählbar', () async {
    final v = await angemeldet();
    s.ordner.addAll({'Cloud 113', 'Cloud 113/113', 'Cloud 113/daten', 'Cloud 113/#recycle', 'Cloud 113/113/daten'});
    expect((await v.ordnerListe()).map((o) => o.name), ['Cloud 113', 'Cloud 113/113']);
    await v.ordnerWaehlen('Cloud 113/113');
    await v.speichern('daten/verein.json', utf8.encode('{}'), erwarteteFassung: '');
    expect(s.dateien.containsKey('Cloud 113/113/daten/verein.json'), isTrue);
  });

  test('Anschluss am Ende oder 5001: verständliche Meldung', () async {
    final v = SvgWebDavVerbindung(zugangSpeicher: SvgCloudTokenImSpeicher());
    await expectLater(
        v.anmelden(SvgWebDavZugang(
            adresse: Uri.parse('https://name.myds.me/Cloud%20113/113:5001'), benutzer: 'a', passwort: 'b')),
        throwsA(isA<SvgCloudFehler>().having((e) => e.meldung, 'meldung', contains('direkt hinter'))));
    await expectLater(
        v.anmelden(SvgWebDavZugang(adresse: Uri.parse('https://name.myds.me:5001/'), benutzer: 'a', passwort: 'b')),
        throwsA(isA<SvgCloudFehler>().having((e) => e.meldung, 'meldung', contains('5006'))));
  });

  test('Adresse mit nicht vorhandenem Ordner: verständliche Meldung', () async {
    final v = SvgWebDavVerbindung(zugangSpeicher: SvgCloudTokenImSpeicher());
    await expectLater(
        v.anmelden(SvgWebDavZugang(
            adresse: s.adresse.resolve('gibt-es-nicht/'), benutzer: 'club38-test', passwort: 'geheim')),
        throwsA(isA<SvgCloudFehler>().having((e) => e.meldung, 'meldung', contains('in der Liste'))));
  });

  test('Server meldet Pfade ohne /webdav-Vorsatz (wie svgcloud.de)', () async {
    s.hrefOhneVorsatz = true;
    final v = await angemeldet();
    await v.ordnerAnlegen('Musteranlage');
    await v.ordnerAnlegen('Testanbindung SVG-Apps');
    expect((await v.ordnerListe()).map((o) => o.name), ['Musteranlage', 'Testanbindung SVG-Apps']);
    await v.ordnerWaehlen('Musteranlage');
    await v.speichern('daten/verein.json', utf8.encode('{}'), erwarteteFassung: '');
    await cloudDokumentAblegen(v, 'dokumente/Begehung/Parzelle 7/Protokoll.pdf', [1]);
    expect((await v.dateiliste()).map((d) => d.pfad),
        ['daten/verein.json', 'dokumente/Begehung/Parzelle 7/Protokoll.pdf']);
  });
}
