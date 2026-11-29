import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'datenordner.dart';

/// Kennung eines Vereins im gemeinsamen Datenordner: `daten/verein.json`.
///
/// Wird einmal angelegt, wenn ein Verein einen Ordner zum ersten Mal nutzt,
/// und danach nie überschrieben. Jede App prüft beim Auswählen eines Ordners
/// mit [VereinsPruefung.pruefen], ob der Ordner zum eigenen Verein gehört,
/// bevor sie Daten lädt, zusammenführt oder schreibt.
class Vereinskennung {
  Vereinskennung({
    required this.name,
    required this.kennung,
    required this.angelegtAm,
    this.angelegtVon = '',
  });

  /// Vereinsname, wie er beim Anlegen eingetragen war.
  final String name;

  /// Zufällige, feste Kennung (16 Hex-Zeichen).
  final String kennung;

  final DateTime angelegtAm;

  /// App, die die Kennung angelegt hat.
  final String angelegtVon;

  static const String format = 'svg-vereinskennung';

  Map<String, dynamic> toJson() => {
        'format': format,
        'version': 1,
        'name': name,
        'kennung': kennung,
        'angelegtAm': angelegtAm.toIso8601String(),
        'angelegtVon': angelegtVon,
      };

  static Vereinskennung? fromJson(Object? roh) {
    if (roh is! Map) return null;
    final kennung = (roh['kennung'] ?? '').toString().trim();
    if (kennung.isEmpty) return null;
    return Vereinskennung(
      name: (roh['name'] ?? '').toString().trim(),
      kennung: kennung,
      angelegtAm:
          DateTime.tryParse((roh['angelegtAm'] ?? '').toString()) ?? DateTime(2000),
      angelegtVon: (roh['angelegtVon'] ?? '').toString(),
    );
  }

  static String neueKennung() {
    final r = Random.secure();
    return List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
  }
}

/// Ergebnis von [VereinsPruefung.pruefen].
enum VereinsStatus {
  /// Im Ordner liegen noch keine Datendateien: frei für diesen Verein.
  ordnerLeer,

  /// Kennung oder Vereinsname passen.
  gleicherVerein,

  /// Kennung oder Vereinsname weichen ab: nichts laden, nichts schreiben.
  andererVerein,

  /// Es liegen Daten im Ordner, aber kein Vereinsname ist erkennbar:
  /// den Benutzer fragen.
  unklar,
}

class VereinsErgebnis {
  VereinsErgebnis(this.status, {this.imOrdner, this.nameImOrdner = '', this.grund = ''});

  /// Warum nachgefragt wird (nur bei [VereinsStatus.unklar]): `kennungNeu`
  /// = gleicher Name, aber neu angelegter Datenbestand; `nameAehnlich` =
  /// Name nur ähnlich (z. B. „KGV Sonnenhang“ / „Kleingartenverein
  /// Sonnenhang e. V.“); leer = kein Name erkennbar.
  final String grund;

  final VereinsStatus status;

  /// Kennung aus `daten/verein.json`, falls vorhanden.
  final Vereinskennung? imOrdner;

  /// Vereinsname, der im Ordner gefunden wurde (Kennung oder app_daten.json).
  final String nameImOrdner;

  bool get darfWeiter =>
      status == VereinsStatus.ordnerLeer || status == VereinsStatus.gleicherVerein;

  /// Satz für eine Meldung an den Benutzer.
  String get text {
    switch (status) {
      case VereinsStatus.ordnerLeer:
        return 'Der Ordner enthält noch keine Vereinsdaten.';
      case VereinsStatus.gleicherVerein:
        return 'Der Ordner gehört zu „$nameImOrdner“.';
      case VereinsStatus.andererVerein:
        return 'Dieser Ordner gehört zu einem anderen Verein'
            '${nameImOrdner.isEmpty ? '' : ' („$nameImOrdner“)'}. '
            'Es wurde nichts geladen und nichts geschrieben. '
            'Bitte den Ordner des eigenen Vereins wählen.';
      case VereinsStatus.unklar:
        if (grund == 'kennungNeu') {
          return 'Der Ordner gehört zu „$nameImOrdner“, wurde aber neu angelegt '
              '(andere Vereinskennung als bisher auf diesem Gerät). '
              'Ist das der Ordner des eigenen Vereins? Nur dann bestätigen.';
        }
        if (grund == 'nameAehnlich') {
          return 'Im Ordner steht „$nameImOrdner“ – ähnlich, aber nicht gleich '
              'geschrieben wie hier. Ist das derselbe Verein? Nur dann bestätigen.';
        }
        return 'Im Ordner liegen bereits Daten, ein Vereinsname ist aber nicht '
            'erkennbar. Bitte prüfen, ob es der Ordner des eigenen Vereins ist.';
    }
  }
}

class VereinsPruefung {
  VereinsPruefung._();

  /// Liest `daten/verein.json`. null, wenn sie fehlt oder unlesbar ist.
  static Future<Vereinskennung?> lesen(Datenordner ordner) async {
    final datei = ordner.vereinDatei;
    if (!await datei.exists()) return null;
    try {
      return Vereinskennung.fromJson(jsonDecode(await datei.readAsString()));
    } catch (_) {
      return null;
    }
  }

  /// Legt die Kennung an, falls noch keine da ist. Eine vorhandene wird nie
  /// überschrieben, sondern zurückgegeben.
  static Future<Vereinskennung> anlegen(
    Datenordner ordner, {
    required String vereinsname,
    String app = '',
  }) async {
    final vorhanden = await lesen(ordner);
    if (vorhanden != null) return vorhanden;
    final neu = Vereinskennung(
      name: vereinsname.trim(),
      kennung: Vereinskennung.neueKennung(),
      angelegtAm: DateTime.now(),
      angelegtVon: app,
    );
    final datei = ordner.vereinDatei;
    await datei.parent.create(recursive: true);
    if (await datei.exists()) return (await lesen(ordner)) ?? neu;
    final hilf = File('${datei.path}.tmp-$pid');
    await hilf.writeAsString(
        const JsonEncoder.withIndent('  ').convert(neu.toJson()),
        flush: true);
    await hilf.rename(datei.path);
    return neu;
  }

  /// Prüft, ob [ordner] zum eigenen Verein gehört.
  ///
  /// [eigeneKennung]: die Kennung, die sich die App für ihren Verein gemerkt
  /// hat (falls schon einmal ein Ordner geprüft wurde). Sie geht vor dem Namen.
  static Future<VereinsErgebnis> pruefen(
    Datenordner ordner, {
    required String eigenerVereinsname,
    String eigeneKennung = '',
  }) async {
    final kennung = await lesen(ordner);
    if (kennung != null) {
      final eigene = eigeneKennung.trim();
      if (eigene.isNotEmpty && eigene == kennung.kennung) {
        return VereinsErgebnis(VereinsStatus.gleicherVerein,
            imOrdner: kennung, nameImOrdner: kennung.name);
      }
      if (eigene.isNotEmpty) {
        // Andere Kennung: neu angelegter Ordner desselben Vereins oder
        // wirklich ein anderer Verein? Bei gleichem Namen fragen.
        return VereinsErgebnis(
          gleicherName(eigenerVereinsname, kennung.name) ||
                  aehnlicherName(eigenerVereinsname, kennung.name)
              ? VereinsStatus.unklar
              : VereinsStatus.andererVerein,
          imOrdner: kennung,
          nameImOrdner: kennung.name,
          grund: 'kennungNeu',
        );
      }
      return _nachName(eigenerVereinsname, kennung.name, imOrdner: kennung);
    }
    if (!await _hatDaten(ordner)) {
      return VereinsErgebnis(VereinsStatus.ordnerLeer);
    }
    final name = await _nameAusVerwaltung(ordner);
    if (name.isEmpty || eigenerVereinsname.trim().isEmpty) {
      return VereinsErgebnis(VereinsStatus.unklar, nameImOrdner: name);
    }
    return _nachName(eigenerVereinsname, name);
  }

  static VereinsErgebnis _nachName(String eigener, String imOrdnerName, {Vereinskennung? imOrdner}) {
    if (gleicherName(eigener, imOrdnerName)) {
      return VereinsErgebnis(VereinsStatus.gleicherVerein, imOrdner: imOrdner, nameImOrdner: imOrdnerName);
    }
    if (aehnlicherName(eigener, imOrdnerName)) {
      return VereinsErgebnis(VereinsStatus.unklar,
          imOrdner: imOrdner, nameImOrdner: imOrdnerName, grund: 'nameAehnlich');
    }
    return VereinsErgebnis(VereinsStatus.andererVerein, imOrdner: imOrdner, nameImOrdner: imOrdnerName);
  }

  /// Vergleicht zwei Vereinsnamen ohne Groß-/Kleinschreibung, Satzzeichen,
  /// Leerzeichen und den Zusatz „e. V.“.
  static bool gleicherName(String a, String b) {
    final x = namensSchluessel(a), y = namensSchluessel(b);
    return x.isNotEmpty && x == y;
  }

  /// Alle Leerzeichen-Arten (auch geschützte und schmale) als normales
  /// Leerzeichen, zerlegte Umlaute (a + ¨) als ä/ö/ü.
  static String _vereinheitlicht(String name) {
    var s = name
        .replaceAll(RegExp('[  -​  　﻿\t\r\n]'), ' ')
        .replaceAll('ä', 'ä')
        .replaceAll('ö', 'ö')
        .replaceAll('ü', 'ü')
        .replaceAll('Ä', 'Ä')
        .replaceAll('Ö', 'Ö')
        .replaceAll('Ü', 'Ü')
        .toLowerCase()
        .replaceAll('ß', 'ss');
    // „e. V.“, „e.V.“, „eV“, „e V“ – auch mitten im Namen, mit jeder Leerzeichenart
    s = s.replaceAll(RegExp(r'(^|[^a-zäöü0-9])e\s*\.?\s*v(\s*\.)?(?=$|[^a-zäöü0-9])'), ' ');
    s = s.replaceAll('eingetragener verein', ' ');
    return s;
  }

  static String namensSchluessel(String name) =>
      _vereinheitlicht(name).replaceAll(RegExp(r'[^a-z0-9äöü]'), '');

  static const _vorsaetze = [
    'kleingartenanlage', 'kleingartenverein', 'kleingärtnerverein', 'gartenverein',
    'gartenfreunde', 'gartensparte', 'sparte', 'verein', 'kgav', 'kga', 'kgv', 'gv',
    'der', 'die', 'das',
  ];

  /// Name ohne übliche Vorsätze („Kleingartenverein“, „KGV“, „Gartensparte“ …).
  static String kernSchluessel(String name) {
    final woerter = _vereinheitlicht(name)
        .split(RegExp(r'[^a-z0-9äöü]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    while (woerter.length > 1 && _vorsaetze.contains(woerter.first)) {
      woerter.removeAt(0);
    }
    return woerter.join();
  }

  /// Ähnlich: gleich ohne übliche Vorsätze. Wird nie automatisch als
  /// gleicher Verein gewertet, sondern führt zur Rückfrage.
  static bool aehnlicherName(String a, String b) {
    final x = kernSchluessel(a), y = kernSchluessel(b);
    return x.length >= 3 && x == y;
  }

  static Future<bool> _hatDaten(Datenordner ordner) async {
    for (final f in [
      ordner.datenDatei,
      ordner.kassenbuchDatei,
      ordner.gartenvergabeDatei,
    ]) {
      if (await f.exists()) return true;
    }
    return false;
  }

  static Future<String> _nameAusVerwaltung(Datenordner ordner) async {
    try {
      final f = ordner.datenDatei;
      if (!await f.exists()) return '';
      final d = jsonDecode(await f.readAsString());
      if (d is Map && d['stammdaten'] is Map) {
        return ((d['stammdaten'] as Map)['vereinsname'] ?? '').toString().trim();
      }
    } catch (_) {}
    return '';
  }
}
