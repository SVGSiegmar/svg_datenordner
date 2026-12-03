import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Schlichtes ZIP-Format für die Gesamtsicherung (ab 0.11.0) – ohne fremdes
/// Paket, damit es in allen vier Apps keine Versionskonflikte gibt.
///
/// - Verfahren „Speichern“ (0) und „Deflate“ (8), Dateinamen in UTF-8.
/// - ZIP64 für Sicherungen über 4 GB oder mit mehr als 65 534 Dateien.
/// - Lesbar mit Finder, Windows-Explorer und jedem Entpackprogramm.

const Endian _le = Endian.little;

/// CRC-32 nach ZIP (IEEE 802.3).
class Crc32 {
  Crc32._();

  static final Uint32List _tabelle = _baueTabelle();

  static Uint32List _baueTabelle() {
    final t = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      t[n] = c;
    }
    return t;
  }

  static int berechnen(List<int> daten) {
    var c = 0xFFFFFFFF;
    for (var i = 0; i < daten.length; i++) {
      c = _tabelle[(c ^ daten[i]) & 0xFF] ^ (c >>> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}

/// Ein Eintrag im Inhaltsverzeichnis einer ZIP-Datei.
class ZipEintrag {
  ZipEintrag({
    required this.name,
    required this.methode,
    required this.crc,
    required this.kompGroesse,
    required this.groesse,
    required this.offset,
    required this.geaendert,
  });

  final String name;
  final int methode;
  final int crc;
  final int kompGroesse;
  final int groesse;
  final int offset;
  final DateTime geaendert;
}

/// Schreibt eine ZIP-Datei Eintrag für Eintrag.
class ZipSchreiber {
  ZipSchreiber._(this._datei);

  final RandomAccessFile _datei;
  final List<ZipEintrag> _eintraege = [];
  int _position = 0;
  bool _geschlossen = false;

  static const int _max32 = 0xFFFFFFFF;
  static const int _max16 = 0xFFFF;

  static Future<ZipSchreiber> oeffnen(File datei) async {
    await datei.parent.create(recursive: true);
    return ZipSchreiber._(await datei.open(mode: FileMode.write));
  }

  int get anzahl => _eintraege.length;

  Future<void> _schreiben(List<int> bytes) async {
    await _datei.writeFrom(bytes);
    _position += bytes.length;
  }

  /// Fügt eine Datei hinzu. [name] mit „/“ getrennt, ohne führenden „/“.
  Future<void> hinzufuegen(
    String name,
    List<int> daten, {
    DateTime? geaendert,
    bool komprimieren = true,
  }) async {
    if (_geschlossen) throw StateError('ZIP-Datei ist schon geschlossen.');
    if (daten.length >= _max32) {
      throw FileSystemException(
          'Eine einzelne Datei über 4 GB kann nicht gesichert werden.', name);
    }
    final namensBytes = utf8.encode(name);
    final crc = Crc32.berechnen(daten);
    var methode = 0;
    List<int> inhalt = daten;
    if (komprimieren && daten.length > 64) {
      final gepackt = ZLibEncoder(raw: true, level: 6).convert(daten);
      if (gepackt.length < daten.length) {
        methode = 8;
        inhalt = gepackt;
      }
    }
    final zeit = geaendert ?? DateTime.now();
    final dos = _dosZeit(zeit);
    final kopf = ByteData(30)
      ..setUint32(0, 0x04034b50, _le)
      ..setUint16(4, 20, _le)
      ..setUint16(6, 0x0800, _le) // Dateiname in UTF-8
      ..setUint16(8, methode, _le)
      ..setUint16(10, dos[0], _le)
      ..setUint16(12, dos[1], _le)
      ..setUint32(14, crc, _le)
      ..setUint32(18, inhalt.length, _le)
      ..setUint32(22, daten.length, _le)
      ..setUint16(26, namensBytes.length, _le)
      ..setUint16(28, 0, _le);
    final offset = _position;
    await _schreiben(kopf.buffer.asUint8List());
    await _schreiben(namensBytes);
    await _schreiben(inhalt);
    _eintraege.add(ZipEintrag(
      name: name,
      methode: methode,
      crc: crc,
      kompGroesse: inhalt.length,
      groesse: daten.length,
      offset: offset,
      geaendert: zeit,
    ));
  }

  /// Schreibt das Inhaltsverzeichnis und schließt die Datei.
  Future<void> schliessen() async {
    if (_geschlossen) return;
    final cdStart = _position;
    for (final e in _eintraege) {
      final namensBytes = utf8.encode(e.name);
      final zip64 = e.offset >= _max32;
      final dos = _dosZeit(e.geaendert);
      final k = ByteData(46)
        ..setUint32(0, 0x02014b50, _le)
        ..setUint16(4, zip64 ? 45 : 20, _le)
        ..setUint16(6, zip64 ? 45 : 20, _le)
        ..setUint16(8, 0x0800, _le)
        ..setUint16(10, e.methode, _le)
        ..setUint16(12, dos[0], _le)
        ..setUint16(14, dos[1], _le)
        ..setUint32(16, e.crc, _le)
        ..setUint32(20, e.kompGroesse, _le)
        ..setUint32(24, e.groesse, _le)
        ..setUint16(28, namensBytes.length, _le)
        ..setUint16(30, zip64 ? 12 : 0, _le)
        ..setUint16(32, 0, _le)
        ..setUint16(34, 0, _le)
        ..setUint16(36, 0, _le)
        ..setUint32(38, 0, _le)
        ..setUint32(42, zip64 ? _max32 : e.offset, _le);
      await _schreiben(k.buffer.asUint8List());
      await _schreiben(namensBytes);
      if (zip64) {
        final extra = ByteData(12)
          ..setUint16(0, 0x0001, _le)
          ..setUint16(2, 8, _le)
          ..setUint64(4, e.offset, _le);
        await _schreiben(extra.buffer.asUint8List());
      }
    }
    final cdGroesse = _position - cdStart;
    final anzahl = _eintraege.length;
    final brauchtZip64 =
        anzahl >= _max16 || cdStart >= _max32 || cdGroesse >= _max32;
    if (brauchtZip64) {
      final z64Position = _position;
      final r = ByteData(56)
        ..setUint32(0, 0x06064b50, _le)
        ..setUint64(4, 44, _le)
        ..setUint16(12, 45, _le)
        ..setUint16(14, 45, _le)
        ..setUint32(16, 0, _le)
        ..setUint32(20, 0, _le)
        ..setUint64(24, anzahl, _le)
        ..setUint64(32, anzahl, _le)
        ..setUint64(40, cdGroesse, _le)
        ..setUint64(48, cdStart, _le);
      await _schreiben(r.buffer.asUint8List());
      final locator = ByteData(20)
        ..setUint32(0, 0x07064b50, _le)
        ..setUint32(4, 0, _le)
        ..setUint64(8, z64Position, _le)
        ..setUint32(16, 1, _le);
      await _schreiben(locator.buffer.asUint8List());
    }
    final ende = ByteData(22)
      ..setUint32(0, 0x06054b50, _le)
      ..setUint16(4, 0, _le)
      ..setUint16(6, 0, _le)
      ..setUint16(8, brauchtZip64 ? _max16 : anzahl, _le)
      ..setUint16(10, brauchtZip64 ? _max16 : anzahl, _le)
      ..setUint32(12, brauchtZip64 ? _max32 : cdGroesse, _le)
      ..setUint32(16, brauchtZip64 ? _max32 : cdStart, _le)
      ..setUint16(20, 0, _le);
    await _schreiben(ende.buffer.asUint8List());
    await _datei.flush();
    await _datei.close();
    _geschlossen = true;
  }

  /// Schließt ohne Inhaltsverzeichnis (bei Abbruch). Die Datei ist danach
  /// unbrauchbar und sollte gelöscht werden.
  Future<void> verwerfen() async {
    if (_geschlossen) return;
    _geschlossen = true;
    try {
      await _datei.close();
    } catch (_) {
      // schon zu oder Laufwerk weg
    }
  }

  static List<int> _dosZeit(DateTime t) {
    final l = t.toLocal();
    final jahr = l.year < 1980 ? 1980 : (l.year > 2107 ? 2107 : l.year);
    final zeit = (l.hour << 11) | (l.minute << 5) | (l.second ~/ 2);
    final datum = ((jahr - 1980) << 9) | (l.month << 5) | l.day;
    return [zeit, datum];
  }
}

/// Liest eine ZIP-Datei. Wirft [FormatException], wenn sie keine gültige
/// oder eine beschädigte ZIP-Datei ist.
class ZipLeser {
  ZipLeser._(this._datei, this.eintraege);

  final RandomAccessFile _datei;
  final List<ZipEintrag> eintraege;

  static const int _max32 = 0xFFFFFFFF;
  static const int _max16 = 0xFFFF;

  static Future<ZipLeser> oeffnen(File datei) async {
    final raf = await datei.open();
    try {
      final eintraege = await _verzeichnisLesen(raf);
      return ZipLeser._(raf, eintraege);
    } catch (_) {
      await raf.close();
      rethrow;
    }
  }

  static Future<List<ZipEintrag>> _verzeichnisLesen(RandomAccessFile raf) async {
    const keinZip = FormatException('Keine gültige ZIP-Datei.');
    final laenge = await raf.length();
    if (laenge < 22) throw keinZip;
    final suchLaenge = laenge < 65557 ? laenge : 65557;
    final suchStart = laenge - suchLaenge;
    await raf.setPosition(suchStart);
    final ende = await raf.read(suchLaenge);
    var pos = -1;
    for (var i = ende.length - 22; i >= 0; i--) {
      if (ende[i] == 0x50 &&
          ende[i + 1] == 0x4b &&
          ende[i + 2] == 0x05 &&
          ende[i + 3] == 0x06) {
        pos = i;
        break;
      }
    }
    if (pos < 0) throw keinZip;
    final eocd = ByteData.sublistView(ende, pos, pos + 22);
    var anzahl = eocd.getUint16(10, _le);
    var cdGroesse = eocd.getUint32(12, _le);
    var cdStart = eocd.getUint32(16, _le);
    if (anzahl == _max16 || cdGroesse == _max32 || cdStart == _max32) {
      final locPosition = suchStart + pos - 20;
      if (locPosition < 0) throw keinZip;
      await raf.setPosition(locPosition);
      final locBytes = await raf.read(20);
      if (locBytes.length < 20) throw keinZip;
      final loc = ByteData.sublistView(locBytes);
      if (loc.getUint32(0, _le) != 0x07064b50) throw keinZip;
      final z64Position = loc.getUint64(8, _le);
      if (z64Position < 0 || z64Position + 56 > laenge) throw keinZip;
      await raf.setPosition(z64Position);
      final rBytes = await raf.read(56);
      if (rBytes.length < 56) throw keinZip;
      final r = ByteData.sublistView(rBytes);
      if (r.getUint32(0, _le) != 0x06064b50) throw keinZip;
      anzahl = r.getUint64(32, _le);
      cdGroesse = r.getUint64(40, _le);
      cdStart = r.getUint64(48, _le);
    }
    if (cdStart < 0 || cdGroesse < 0 || cdStart + cdGroesse > laenge) {
      throw keinZip;
    }
    await raf.setPosition(cdStart);
    final cd = await raf.read(cdGroesse);
    if (cd.length != cdGroesse) throw keinZip;
    final b = ByteData.sublistView(cd);
    final liste = <ZipEintrag>[];
    var p = 0;
    for (var i = 0; i < anzahl; i++) {
      if (p + 46 > cd.length || b.getUint32(p, _le) != 0x02014b50) {
        throw keinZip;
      }
      final flags = b.getUint16(p + 8, _le);
      final methode = b.getUint16(p + 10, _le);
      final zeit = b.getUint16(p + 12, _le);
      final datum = b.getUint16(p + 14, _le);
      final crc = b.getUint32(p + 16, _le);
      var komp = b.getUint32(p + 20, _le);
      var groesse = b.getUint32(p + 24, _le);
      final nameLaenge = b.getUint16(p + 28, _le);
      final extraLaenge = b.getUint16(p + 30, _le);
      final kommentarLaenge = b.getUint16(p + 32, _le);
      var offset = b.getUint32(p + 42, _le);
      final eintragEnde = p + 46 + nameLaenge + extraLaenge + kommentarLaenge;
      if (eintragEnde > cd.length) throw keinZip;
      final nameBytes = cd.sublist(p + 46, p + 46 + nameLaenge);
      final name = (flags & 0x0800) != 0
          ? utf8.decode(nameBytes, allowMalformed: true)
          : latin1.decode(nameBytes);
      var e = p + 46 + nameLaenge;
      final extraEnde = e + extraLaenge;
      while (e + 4 <= extraEnde) {
        final id = b.getUint16(e, _le);
        final len = b.getUint16(e + 2, _le);
        final feldEnde = e + 4 + len;
        if (feldEnde > extraEnde) break;
        if (id == 0x0001) {
          var q = e + 4;
          if (groesse == _max32 && q + 8 <= feldEnde) {
            groesse = b.getUint64(q, _le);
            q += 8;
          }
          if (komp == _max32 && q + 8 <= feldEnde) {
            komp = b.getUint64(q, _le);
            q += 8;
          }
          if (offset == _max32 && q + 8 <= feldEnde) {
            offset = b.getUint64(q, _le);
            q += 8;
          }
        }
        e = feldEnde;
      }
      liste.add(ZipEintrag(
        name: name,
        methode: methode,
        crc: crc,
        kompGroesse: komp,
        groesse: groesse,
        offset: offset,
        geaendert: _ausDos(zeit, datum),
      ));
      p = eintragEnde;
    }
    return liste;
  }

  /// Liest und entpackt einen Eintrag und prüft Länge und CRC.
  Future<Uint8List> lesen(ZipEintrag e) async {
    final beschaedigt = FormatException('„${e.name}“ ist beschädigt.');
    await _datei.setPosition(e.offset);
    final kopfBytes = await _datei.read(30);
    if (kopfBytes.length < 30) throw beschaedigt;
    final k = ByteData.sublistView(kopfBytes);
    if (k.getUint32(0, _le) != 0x04034b50) throw beschaedigt;
    final nameLaenge = k.getUint16(26, _le);
    final extraLaenge = k.getUint16(28, _le);
    await _datei.setPosition(e.offset + 30 + nameLaenge + extraLaenge);
    final roh = await _datei.read(e.kompGroesse);
    if (roh.length != e.kompGroesse) throw beschaedigt;
    Uint8List daten;
    if (e.methode == 0) {
      daten = roh;
    } else if (e.methode == 8) {
      try {
        daten = Uint8List.fromList(ZLibDecoder(raw: true).convert(roh));
      } catch (_) {
        throw beschaedigt;
      }
    } else {
      throw FormatException(
          '„${e.name}“ ist mit einem unbekannten Verfahren gepackt.');
    }
    if (daten.length != e.groesse || Crc32.berechnen(daten) != e.crc) {
      throw beschaedigt;
    }
    return daten;
  }

  Future<void> schliessen() async {
    try {
      await _datei.close();
    } catch (_) {
      // schon zu
    }
  }

  static DateTime _ausDos(int zeit, int datum) {
    final jahr = 1980 + (datum >> 9);
    final monat = (datum >> 5) & 0x0F;
    final tag = datum & 0x1F;
    return DateTime(jahr, monat < 1 ? 1 : monat, tag < 1 ? 1 : tag,
        zeit >> 11, (zeit >> 5) & 0x3F, (zeit & 0x1F) * 2);
  }
}
