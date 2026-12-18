import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'svgcloud.dart';

/// Gerätezugang zum WebDAV-Laufwerk der SVGCloud, wie ihn die Seite
/// „Cloud-Zugänge“ auf svgcloud.de anzeigt.
class SvgWebDavZugang {
  SvgWebDavZugang({
    required this.adresse,
    required this.benutzer,
    required this.passwort,
    this.ordner = '',
  });

  /// Verbindungsadresse, z. B. `https://svgcloud.de/webdav/club-38/`.
  final Uri adresse;
  final String benutzer;
  final String passwort;

  /// Unterordner im Vereinslaufwerk, der als Datenordner dient
  /// (z. B. `Musteranlage`); leer = das Vereinslaufwerk selbst.
  final String ordner;

  SvgWebDavZugang mitOrdner(String neuerOrdner) => SvgWebDavZugang(
      adresse: adresse, benutzer: benutzer, passwort: passwort, ordner: neuerOrdner);

  Map<String, dynamic> toJson() =>
      {'adresse': adresse.toString(), 'benutzer': benutzer, 'passwort': passwort, 'ordner': ordner};

  static SvgWebDavZugang? ausJson(String? text) {
    if (text == null || text.trim().isEmpty) return null;
    try {
      final j = jsonDecode(text);
      if (j is! Map) return null;
      final a = '${j['adresse'] ?? ''}'.trim();
      if (a.isEmpty) return null;
      return SvgWebDavZugang(
        adresse: Uri.parse(a),
        benutzer: '${j['benutzer'] ?? ''}',
        passwort: '${j['passwort'] ?? ''}',
        ordner: '${j['ordner'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }
}

/// Ein Unterordner im Vereinslaufwerk (für die Auswahl in der App).
class WebDavOrdner {
  WebDavOrdner(this.name, this.geaendert);
  final String name;
  final DateTime? geaendert;
}

/// Anbindung an das WebDAV-Laufwerk der SVGCloud (ab 0.10.0).
///
/// Für Geräte, die kein Netzlaufwerk einbinden können (iPad, iPhone,
/// Android): Die App spricht selbst mit dem Laufwerk, mit demselben
/// Gerätezugang wie Mac und Windows. Mac/Windows können das Laufwerk
/// stattdessen auch im System verbinden und als normalen Ordner wählen –
/// beide sehen denselben Ordner.
///
/// Versionsprüfung über das ETag des Servers: Gespeichert wird mit
/// `If-Match` (bzw. `If-None-Match: *` für neue Dateien); hat ein anderes
/// Gerät inzwischen gespeichert, antwortet der Server 412 und es wird
/// [SvgCloudVersionKonflikt] geworfen.
///
/// Der Zugang (mit Passwort) liegt nur im [zugangSpeicher] – in der App
/// dem sicheren Speicher des Systems (Schlüsselbund), nie in Vereinsdaten.
class SvgWebDavVerbindung implements SvgCloudSpeicher {
  SvgWebDavVerbindung({
    required this.zugangSpeicher,
    this.zeitlimit = const Duration(seconds: 30),
    HttpClient Function()? clientFabrik,
  }) : _clientFabrik = clientFabrik ?? HttpClient.new;

  /// Hier steht der Zugang als JSON ([SvgWebDavZugang.toJson]).
  final SvgCloudTokenSpeicher zugangSpeicher;
  final Duration zeitlimit;
  final HttpClient Function() _clientFabrik;

  /// Ordner, die bei der Dateiliste übergangen werden.
  static const ausgelasseneOrdner = {'locks', 'temp', '.Trashes', '.fseventsd', '.Spotlight-V100'};

  SvgWebDavZugang? _zugang;

  /// Ordner, von denen in dieser Sitzung bekannt ist, dass es sie gibt
  /// (spart beim Speichern die Nachfrage beim Server).
  final Set<String> _bekannteOrdner = {};

  Future<SvgWebDavZugang?> zugang() async =>
      _zugang ??= SvgWebDavZugang.ausJson(await zugangSpeicher.lesen());

  Future<bool> istGekoppelt() async => (await zugang()) != null;

  /// Prüft den Zugang am Server und speichert ihn bei Erfolg.
  /// Falsches Passwort → [SvgCloudFehler] mit verständlichem Satz.
  Future<void> anmelden(SvgWebDavZugang neu) async {
    var a = neu.adresse;
    if (!a.path.endsWith('/')) a = a.replace(path: '${a.path}/');
    final z = SvgWebDavZugang(
        adresse: a, benutzer: neu.benutzer.trim(), passwort: neu.passwort.trim(), ordner: _norm(neu.ordner));
    if (z.adresse.scheme != 'https' && z.adresse.host != '127.0.0.1' && z.adresse.host != 'localhost') {
      throw SvgCloudFehler('Die Verbindungsadresse muss mit https:// beginnen.');
    }
    // 18.12.2026: häufige Verwechslungen bei der eigenen NAS gleich verständlich melden.
    if (RegExp(r':\d+/?$').hasMatch(Uri.decodeComponent(z.adresse.path))) {
      throw SvgCloudFehler('Der Anschluss (z. B. :5006) gehört direkt hinter den Namen der NAS, nicht ans Ende: '
          'https://name.myds.me:5006/ – den Ordner wählt man danach in der Liste.');
    }
    if (z.adresse.port == 5000 || z.adresse.port == 5001) {
      throw SvgCloudFehler('Anschluss ${z.adresse.port} ist die Bedienoberfläche der Synology, nicht WebDAV. '
          'Für WebDAV mit HTTPS gilt 5006: https://name.myds.me:5006/');
    }
    try {
      await _propfind(z, z.adresse, 0, anmeldung: true);
    } on SvgCloudFehler catch (e) {
      // 18.12.2026: Synology antwortet auf eine Adresse mit Ordnerpfad mit 405.
      if (e.status == 405 || e.status == 404) {
        throw SvgCloudFehler('Unter dieser Adresse gibt es keinen Ordner (${e.status}). Bitte nur die Adresse '
            'des Servers mit Anschluss eingeben, z. B. https://name.myds.me:5006/ – den Datenordner '
            'wählt man danach in der Liste (auch Unterordner wie „Cloud 113/113“).', status: e.status);
      }
      rethrow;
    } on _NichtGefunden {
      throw SvgCloudFehler('Unter dieser Adresse gibt es keinen Ordner (404). Bitte nur die Adresse des '
          'Servers mit Anschluss eingeben, z. B. https://name.myds.me:5006/ – den Datenordner wählt man '
          'danach in der Liste.', status: 404);
    }
    _zugang = z;
    await zugangSpeicher.speichern(jsonEncode(z.toJson()));
  }

  /// Vergisst den Zugang auf diesem Gerät.
  Future<void> abmelden() async {
    _zugang = null;
    await zugangSpeicher.loeschen();
  }

  /// Ordner, die zum Inhalt eines Datenordners gehören – darin wird bei der
  /// Auswahl nicht weiter gesucht.
  static const inhaltsOrdner = {
    'daten', 'dokumente', 'rechnungen', 'backups', 'locks', 'austausch', 'logos', 'begehungen',
    'vorlagen', 'geraete', 'protokoll', 'temp', 'export', 'config', 'belege', 'belegarchiv',
    'journal', 'journaldrucke', 'jahresabschluesse', 'steuer', 'E-Rechnungen',
  };

  /// Unterordner des Vereinslaufwerks (zur Auswahl des Datenordners).
  ///
  /// 18.12.2026: auch eine Ebene tiefer („Cloud 113/113“). Bei der eigenen NAS
  /// zeigt die Adresse `https://<NAS>:5006/` nur die freigegebenen Ordner; der
  /// Datenordner liegt oft darin. Ordner, die zum Inhalt eines Datenordners
  /// gehören (daten, dokumente …), und versteckte (`.`, `#recycle`) entfallen.
  Future<List<WebDavOrdner>> ordnerListe() async {
    final z = await _brauche();
    bool zeigen(String name) =>
        name.isNotEmpty && !name.startsWith('.') && !name.startsWith('#') && !name.startsWith('@');
    final oben = [
      for (final e in await _propfind(z, z.adresse, 1))
        if (e.ordner && zeigen(e.rel(z.adresse)) && !e.rel(z.adresse).contains('/')) e
    ];
    final ergebnis = <WebDavOrdner>[
      for (final e in oben) WebDavOrdner(e.rel(z.adresse), e.geaendert),
    ];
    final tiefer = await Future.wait(oben
        .where((e) => !inhaltsOrdner.contains(e.rel(z.adresse)))
        .map((e) async {
      try {
        return await _propfind(z, e.uri, 1);
      } catch (_) {
        return <_Eintrag>[]; // kein Recht oder nicht erreichbar: nur die obere Ebene zeigen
      }
    }));
    for (final liste in tiefer) {
      for (final e in liste) {
        final rel = e.rel(z.adresse);
        final teile = rel.split('/');
        if (!e.ordner || teile.length != 2) continue;
        if (!zeigen(teile.last) || inhaltsOrdner.contains(teile.last)) continue;
        ergebnis.add(WebDavOrdner(rel, e.geaendert));
      }
    }
    return ergebnis..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Legt einen Unterordner im Vereinslaufwerk an (falls nötig).
  Future<void> ordnerAnlegen(String name) async {
    final z = await _brauche();
    await _ordnerSicherstellen(z, z.adresse, _norm(name).split('/'));
  }

  /// Wählt den Unterordner als Datenordner und speichert die Wahl.
  Future<void> ordnerWaehlen(String name) async {
    final z = (await _brauche()).mitOrdner(_norm(name));
    _zugang = z;
    await zugangSpeicher.speichern(jsonEncode(z.toJson()));
  }

  /// Wie viele Ordner [dateiliste] gleichzeitig abfragt.
  static const gleichzeitig = 6;

  @override
  Future<List<CloudDatei>> dateiliste() async {
    final z = await _brauche();
    final basis = _basis(z);
    final ergebnis = <CloudDatei>[];
    var ebene = <Uri>[basis];
    while (ebene.isNotEmpty) {
      final naechste = <Uri>[];
      for (var i = 0; i < ebene.length; i += gleichzeitig) {
        final stapel = ebene.sublist(i, i + gleichzeitig > ebene.length ? ebene.length : i + gleichzeitig);
        final antworten = await Future.wait(stapel.map((u) async {
          try {
            return MapEntry(u, await _propfind(z, u, 1));
          } on _NichtGefunden {
            return MapEntry(u, <_Eintrag>[]);
          }
        }));
        for (final a in antworten) {
          final selbst = _Eintrag.relVon(a.key, basis);
          for (final e in a.value) {
            final rel = e.rel(basis);
            if (rel.isEmpty || rel == selbst) continue;
            if (e.ordner) _bekannteOrdner.add(e.uri.toString());
            final name = rel.split('/').last;
            if (name.startsWith('._') || name == '.DS_Store' || name.contains('.tmp-')) continue;
            if (e.ordner) {
              if (!ausgelasseneOrdner.contains(name)) naechste.add(e.uri);
            } else {
              ergebnis.add(e.alsDatei(rel));
            }
          }
        }
      }
      ebene = naechste;
    }
    ergebnis.sort((a, b) => a.pfad.compareTo(b.pfad));
    return ergebnis;
  }

  @override
  Future<CloudDatei?> datei(String pfad) async {
    final z = await _brauche();
    final p = SvgCloudVerbindung.pfadNormal(pfad);
    try {
      final e = await _propfind(z, _url(z, p), 0);
      if (e.isEmpty || e.first.ordner) return null;
      return e.first.alsDatei(p);
    } on _NichtGefunden {
      return null;
    }
  }

  @override
  Future<List<int>> herunterladen(CloudDatei datei) async {
    final z = await _brauche();
    final a = await _anfrage(z, 'GET', _url(z, datei.pfad));
    if (a.status == 404) throw SvgCloudFehler('„${datei.pfad}“ gibt es im Vereinsordner nicht mehr.', status: 404);
    _pruefe(a, datei.pfad);
    return a.bytes;
  }

  @override
  Future<CloudDatei> speichern(String pfad, List<int> inhalt, {required String erwarteteFassung}) async {
    final z = await _brauche();
    final p = SvgCloudVerbindung.pfadNormal(pfad);
    final name = p.split('/').last;
    final endung = name.contains('.') ? name.split('.').last.toLowerCase() : '';
    if (!SvgCloudVerbindung.erlaubteEndungen.contains(endung)) {
      throw SvgCloudFehler('Dateien vom Typ „.$endung“ nimmt die SVGCloud/WebDAV nicht an ($name).');
    }
    final grenze = SvgCloudVerbindung.hoechstGroesseFuer(p);
    if (inhalt.length > grenze) {
      throw SvgCloudFehler('„$name“ ist größer als ${grenze ~/ (1024 * 1024)} MB und kann nicht in die SVGCloud/WebDAV geladen werden.');
    }
    final teile = p.split('/');
    if (teile.length > 1) {
      await _ordnerSicherstellen(z, _basis(z), teile.sublist(0, teile.length - 1));
    }
    final kopf = <String, String>{
      if (erwarteteFassung.isEmpty) 'If-None-Match': '*' else 'If-Match': erwarteteFassung,
    };
    final a = await _anfrage(z, 'PUT', _url(z, p),
        body: inhalt, contentType: 'application/octet-stream', kopf: kopf);
    if (a.status == 412) throw SvgCloudVersionKonflikt(p, null);
    if (a.status == 403) throw SvgCloudKeinSchreibrecht(p, a.serverText);
    _pruefe(a, p);
    var etag = a.etag;
    DateTime? geaendert;
    if (etag == null || etag.isEmpty) {
      final neu = await datei(p);
      etag = neu?.fassung;
      geaendert = neu?.geaendert;
    }
    return CloudDatei(
        id: p, pfad: p, version: 0, groesse: inhalt.length, geaendert: geaendert, fassung: etag ?? '');
  }

  // ------------------------------------------------------------- intern

  Future<SvgWebDavZugang> _brauche() async {
    final z = await zugang();
    if (z == null) {
      throw SvgCloudNichtGekoppelt('Dieses Gerät ist nicht mit der SVGCloud/WebDAV verbunden. Bitte '
          'Verbindungsadresse, Benutzername und Passwort des Gerätezugangs eingeben '
          '(SVGCloud: svgcloud.de › Cloud-Zugänge; eigene NAS: Konto auf der NAS).');
    }
    return z;
  }

  static String _norm(String p) => SvgCloudVerbindung.pfadNormal(p);

  Uri _basis(SvgWebDavZugang z) => z.ordner.isEmpty ? z.adresse : _unter(z.adresse, z.ordner, ordner: true);

  Uri _url(SvgWebDavZugang z, String pfad) => _unter(_basis(z), pfad);

  static Uri _unter(Uri basis, String pfad, {bool ordner = false}) {
    final segmente = _norm(pfad).split('/').where((s) => s.isNotEmpty).map(Uri.encodeComponent).join('/');
    var b = basis.toString();
    if (!b.endsWith('/')) b = '$b/';
    return Uri.parse('$b$segmente${ordner ? '/' : ''}');
  }

  Future<void> _ordnerSicherstellen(SvgWebDavZugang z, Uri basis, List<String> teile) async {
    var u = basis;
    for (final t in teile.where((t) => t.isNotEmpty)) {
      u = _unter(u, t, ordner: true);
      if (_bekannteOrdner.contains(u.toString())) continue;
      final a = await _anfrage(z, 'MKCOL', u);
      if (a.status == 201 || a.status == 405 || a.status == 301) _bekannteOrdner.add(u.toString());
      // 201 angelegt, 405 gibt es schon; 301 manche Server bei vorhandenem Ordner
      if (a.status == 201 || a.status == 405 || a.status == 301) continue;
      if (a.status == 403) throw SvgCloudKeinSchreibrecht(_norm(teile.join('/')), a.serverText);
      _pruefe(a, t);
    }
  }

  static const _propfindKoerper = '<?xml version="1.0" encoding="utf-8"?>'
      '<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getetag/>'
      '<d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>';

  Future<List<_Eintrag>> _propfind(SvgWebDavZugang z, Uri u, int tiefe, {bool anmeldung = false}) async {
    final a = await _anfrage(z, 'PROPFIND', u,
        body: utf8.encode(_propfindKoerper),
        contentType: 'application/xml; charset=utf-8',
        kopf: {'Depth': '$tiefe'});
    if (a.status == 404) throw _NichtGefunden();
    if (a.status == 401 && anmeldung) {
      throw SvgCloudFehler('Benutzername oder Passwort wurden nicht angenommen. Bitte die '
          'Angaben des Gerätezugangs prüfen (SVGCloud: svgcloud.de › Cloud-Zugänge; eigene NAS: '
          'Konto auf der NAS mit Recht für WebDAV).', status: 401);
    }
    _pruefe(a, u.path);
    return _Eintrag.umsetzen(_Eintrag.lesen(utf8.decode(a.bytes, allowMalformed: true), u), u);
  }

  void _pruefe(_Antwort a, String was) {
    if (a.status >= 200 && a.status < 300) return;
    if (a.status == 401) {
      throw SvgCloudNichtGekoppelt('Der WebDAV-Server hat den Gerätezugang nicht angenommen (gesperrt '
          'oder Passwort geändert). Bitte den Zugang neu eingeben.');
    }
    if (a.status == 403) throw SvgCloudKeinSchreibrecht(was, a.serverText);
    if (a.status == 413) {
      throw SvgCloudFehler('Die Datei ist für die SVGCloud/WebDAV zu groß (höchstens 100 MB).', status: 413);
    }
    if (a.status == 507) throw SvgCloudFehler('Der Speicherplatz des Vereins in der SVGCloud/WebDAV ist voll.', status: 507);
    throw SvgCloudFehler('Der WebDAV-Server meldet einen Fehler (${a.status}) bei „$was“.', status: a.status);
  }

  Future<_Antwort> _anfrage(
    SvgWebDavZugang z,
    String methode,
    Uri u, {
    List<int>? body,
    String? contentType,
    Map<String, String> kopf = const {},
  }) async {
    final client = _clientFabrik();
    client.connectionTimeout = zeitlimit;
    try {
      final req = await client.openUrl(methode, u).timeout(zeitlimit);
      req.followRedirects = false;
      req.headers.set(HttpHeaders.authorizationHeader,
          'Basic ${base64Encode(utf8.encode('${z.benutzer}:${z.passwort}'))}');
      kopf.forEach(req.headers.set);
      if (contentType != null) req.headers.set(HttpHeaders.contentTypeHeader, contentType);
      if (body != null) {
        req.contentLength = body.length;
        req.add(body);
      } else {
        req.contentLength = 0;
      }
      final res = await req.close().timeout(zeitlimit);
      final bytes = <int>[];
      await for (final teil in res.timeout(zeitlimit)) {
        bytes.addAll(teil);
      }
      return _Antwort(res.statusCode, bytes, res.headers.value('etag'));
    } on SocketException catch (e) {
      throw SvgCloudOffline(e.message);
    } on TimeoutException {
      throw SvgCloudOffline(svgWebDavHinweisZeit);
    } on HandshakeException catch (e) {
      throw SvgCloudOffline('${e.message} – $svgWebDavHinweisZertifikat');
    } on HttpException catch (e) {
      throw SvgCloudOffline(e.message);
    } finally {
      client.close(force: true);
    }
  }
}

/// Erklärung für eine Zeitüberschreitung (12.12.2026, Erfahrung mit der eigenen NAS).
const String svgWebDavHinweisZeit = 'Zeitüberschreitung: Der Server antwortet nicht. Bei einer eigenen NAS '
    'im Vereinsnetz den DNS-Rebind-Schutz der FRITZ!Box prüfen (Ausnahme für den Namen der NAS) und ob der '
    'Name nach einer neuen IP-Adresse schon auf die richtige Adresse zeigt.';

/// Erklärung für einen abgelehnten TLS-Handshake.
const String svgWebDavHinweisZertifikat = 'Die sichere Verbindung wurde abgelehnt: Der Name in der Adresse passt nicht '
    'zum Zertifikat des Servers, oder das Zertifikat ist abgelaufen. Bei einer eigenen NAS die Adresse genau '
    'mit dem Namen aus dem Zertifikat eingeben (z. B. https://name.myds.me:5006/).';

class _NichtGefunden implements Exception {}

class _Antwort {
  _Antwort(this.status, this.bytes, this.etag);
  final int status;
  final List<int> bytes;
  final String? etag;
  String? get serverText {
    if (bytes.isEmpty) return null;
    final t = utf8.decode(bytes, allowMalformed: true).replaceAll(RegExp(r'<[^>]+>'), ' ').trim();
    return t.isEmpty ? null : (t.length > 200 ? t.substring(0, 200) : t);
  }
}

/// Ein Eintrag aus der PROPFIND-Antwort (multistatus).
class _Eintrag {
  _Eintrag(this.uri, this.ordner, this.etag, this.groesse, this.geaendert);
  final Uri uri;
  final bool ordner;
  final String etag;
  final int groesse;
  final DateTime? geaendert;

  /// Pfad relativ zu [basis], ohne Schrägstriche am Rand, dekodiert.
  String rel(Uri basis) => relVon(uri, basis);

  /// Wie [rel] für beliebige Adressen; vergleicht dekodiert, damit
  /// unterschiedliche Schreibweisen (%20, Umlaute) nicht stören.
  static String relVon(Uri u, Uri basis) {
    final b = _dekodiert(basis.path);
    final p = _dekodiert(u.path);
    if (p == b) return '';
    if (b.isEmpty) return p;
    return p.startsWith('$b/') ? p.substring(b.length + 1) : p;
  }

  static String _dekodiert(String p) => p
      .split('/')
      .where((s) => s.isNotEmpty)
      .map((s) {
        try {
          return Uri.decodeComponent(s);
        } catch (_) {
          return s;
        }
      })
      .join('/');

  CloudDatei alsDatei(String pfad) =>
      CloudDatei(id: pfad, pfad: pfad, version: 0, groesse: groesse, geaendert: geaendert, fassung: etag);

  static String _ent(String s) => s
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&')
      .trim();

  static String? _feld(String xml, String name) {
    final m = RegExp('<(?:[A-Za-z0-9_-]+:)?$name(?:\\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_-]+:)?$name>', dotAll: true)
        .firstMatch(xml);
    return m == null ? null : _ent(m.group(1)!);
  }

  /// Manche Server (hinter einem Weiterleitungs-Server) melden die Pfade
  /// ohne den Vorsatz der Adresse, z. B. `/club-38/…` statt
  /// `/webdav/club-38/…`. Dann werden alle Einträge auf die Adresse der
  /// Anfrage umgerechnet, damit sie weiter erreichbar sind.
  static List<_Eintrag> umsetzen(List<_Eintrag> eintraege, Uri anfrage) {
    if (eintraege.isEmpty) return eintraege;
    final a = _dekodiert(anfrage.path);
    // Eintrag der Anfrage selbst suchen: gleicher Pfad oder Pfad als Ende der Anfrage
    _Eintrag? selbst;
    for (final e in eintraege) {
      final p = _dekodiert(e.uri.path);
      if (p == a) return eintraege; // Server meldet dieselben Pfade – nichts zu tun
      if (selbst == null && p.isNotEmpty && a.endsWith('/$p')) selbst = e;
    }
    if (selbst == null) return eintraege;
    final serverSelbst = _dekodiert(selbst.uri.path);
    return [
      for (final e in eintraege)
        () {
          final p = _dekodiert(e.uri.path);
          if (p == serverSelbst) {
            return _Eintrag(anfrage, e.ordner, e.etag, e.groesse, e.geaendert);
          }
          if (!p.startsWith('$serverSelbst/')) return e;
          final rest = p.substring(serverSelbst.length + 1);
          return _Eintrag(SvgWebDavVerbindung._unter(anfrage, rest, ordner: e.ordner), e.ordner, e.etag,
              e.groesse, e.geaendert);
        }()
    ];
  }

  static List<_Eintrag> lesen(String xml, Uri anfrage) {
    final ergebnis = <_Eintrag>[];
    final antworten = RegExp(r'<(?:[A-Za-z0-9_-]+:)?response(?:\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_-]+:)?response>',
            dotAll: true)
        .allMatches(xml);
    for (final m in antworten) {
      final teil = m.group(1)!;
      final href = _feld(teil, 'href');
      if (href == null || href.isEmpty) continue;
      // Nur Angaben aus einem propstat mit Status 200 zählen.
      final ok = RegExp(r'<(?:[A-Za-z0-9_-]+:)?propstat(?:\s[^>]*)?>(.*?)</(?:[A-Za-z0-9_-]+:)?propstat>',
              dotAll: true)
          .allMatches(teil)
          .map((p) => p.group(1)!)
          .where((p) => (_feld(p, 'status') ?? '200').contains(' 200'))
          .join();
      final quelle = ok.isEmpty ? teil : ok;
      final ordner = RegExp(r'<(?:[A-Za-z0-9_-]+:)?collection\s*/?>').hasMatch(quelle);
      final etag = _feld(quelle, 'getetag') ?? '';
      final groesse = int.tryParse(_feld(quelle, 'getcontentlength') ?? '') ?? 0;
      DateTime? geaendert;
      final lm = _feld(quelle, 'getlastmodified');
      if (lm != null && lm.isNotEmpty) {
        try {
          geaendert = HttpDate.parse(lm);
        } catch (_) {}
      }
      ergebnis.add(_Eintrag(anfrage.resolve(href), ordner, etag, groesse, geaendert));
    }
    return ergebnis;
  }
}
