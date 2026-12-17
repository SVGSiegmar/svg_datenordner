import 'dart:async';
import 'dart:io';

/// Antwort der App auf „liste“ (iOS): Dateien und Ordner relativ zu [pfad],
/// mit „/“ getrennt.
class SvgOrdnerInhalt {
  const SvgOrdnerInhalt({this.dateien = const [], this.ordner = const []});
  final List<String> dateien;
  final List<String> ordner;
}

/// Listet einen Ordner der App über das Betriebssystem auf.
typedef SvgOrdnerListeErsatz = Future<SvgOrdnerInhalt> Function(
    String pfad, bool rekursiv);

/// Ordner auflisten – auch dort, wo iOS das Auflisten aus Dart verweigert.
///
/// 17.12.2026: Auf einer SMB-Freigabe aus der Dateien-App (iPad, iPhone)
/// gehen Lesen und Schreiben, `Directory.list` endet aber mit „Directory
/// listing failed … Operation not permitted“. Die Dateien-App zeigt den
/// Ordner. Dann listet die App über iOS selbst ([ersatz], gesetzt mit
/// `svgOrdnerListeAnmelden()` aus svg_oberflaeche; Kanal „svg/ordner“,
/// Methode „liste“ in ios/Runner/AppDelegate.swift).
///
/// Auf allen anderen Systemen und solange Dart auflisten darf, ändert sich
/// nichts.
class SvgOrdnerListe {
  SvgOrdnerListe._();

  /// Von der App gesetzt (nur iOS). null = kein Ersatz, Fehler wie bisher.
  static SvgOrdnerListeErsatz? ersatz;

  /// Wird gerufen, wenn sich ein im Hintergrund nachgeladener Ordnerinhalt
  /// geändert hat (für [eintraegeSync]); die App zeichnet dann neu.
  static void Function()? geaendert;

  /// Frühestens so oft wird ein Ordner für [eintraegeSync] neu über das System geholt.
  static Duration nachladenFruehestens = const Duration(seconds: 15);

  /// Zuletzt über [ersatz] geholter Inhalt je Ordner (rekursiv).
  static final Map<String, SvgOrdnerInhalt> _stand = {};
  static final Map<String, DateTime> _geholt = {};
  static final Set<String> _laeuft = {};

  static String _norm(String p) {
    var s = p.replaceAll('\\', '/');
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  static String _verbinden(String basis, String rel) =>
      rel.isEmpty ? basis : '$basis${Platform.pathSeparator}${rel.replaceAll('/', Platform.pathSeparator)}';

  /// Alle Dateien in [ordner].
  static Future<List<File>> dateien(Directory ordner, {bool rekursiv = true}) async {
    return (await eintraege(ordner, rekursiv: rekursiv)).whereType<File>().toList();
  }

  /// Dateien und Ordner in [ordner] (wie `Directory.list`, ohne Verknüpfungen).
  static Future<List<FileSystemEntity>> eintraege(Directory ordner,
      {bool rekursiv = false}) async {
    try {
      return await ordner.list(recursive: rekursiv, followLinks: false).toList();
    } on FileSystemException catch (fehler) {
      final e = ersatz;
      if (e == null) rethrow;
      final SvgOrdnerInhalt inhalt;
      try {
        inhalt = await e(ordner.path, rekursiv);
      } catch (f) {
        throw FileSystemException(
            '${fehler.message} (auch über das System nicht: $f)', ordner.path, fehler.osError);
      }
      if (rekursiv) _merken(ordner.path, inhalt);
      return _alsEintraege(ordner.path, inhalt);
    }
  }

  /// Wie `Directory.listSync`. Verweigert iOS das Auflisten, kommt der zuletzt
  /// über das System geholte Inhalt (beim ersten Mal leer); der aktuelle Stand
  /// wird im Hintergrund geholt und [geaendert] gerufen, wenn er abweicht.
  static List<FileSystemEntity> eintraegeSync(Directory ordner, {bool rekursiv = false}) {
    try {
      return ordner.listSync(recursive: rekursiv, followLinks: false);
    } on FileSystemException {
      if (ersatz == null) rethrow;
      final p = _norm(ordner.path);
      // Stand dieses Ordners oder eines übergeordneten Ordners.
      String? quelle;
      for (final k in _stand.keys) {
        if (p == k || p.startsWith('$k/')) {
          if (quelle == null || k.length > quelle.length) quelle = k;
        }
      }
      _nachladen(quelle ?? p);
      if (quelle == null) return const [];
      final s = _stand[quelle]!;
      final vorsatz = p == quelle ? '' : '${p.substring(quelle.length + 1)}/';
      String? rest(String r) => r.startsWith(vorsatz) ? r.substring(vorsatz.length) : null;
      final inhalt = SvgOrdnerInhalt(
        dateien: [for (final d in s.dateien) if (rest(d) case final r?) r],
        ordner: [for (final o in s.ordner) if (rest(o) case final r? when r.isNotEmpty) r],
      );
      return _alsEintraege(ordner.path, rekursiv ? inhalt : _eineEbene(inhalt));
    }
  }

  static SvgOrdnerInhalt _eineEbene(SvgOrdnerInhalt i) {
    final ordner = <String>{
      for (final o in i.ordner) o.split('/').first,
      for (final d in i.dateien) if (d.contains('/')) d.split('/').first,
    };
    return SvgOrdnerInhalt(
      dateien: [for (final d in i.dateien) if (!d.contains('/')) d],
      ordner: ordner.toList()..sort(),
    );
  }

  static List<FileSystemEntity> _alsEintraege(String basis, SvgOrdnerInhalt i) {
    final b = basis.replaceAll(RegExp(r'[\\/]+$'), '');
    return [
      for (final o in i.ordner) Directory(_verbinden(b, o)),
      for (final d in i.dateien) File(_verbinden(b, d)),
    ];
  }

  static void _merken(String pfad, SvgOrdnerInhalt roh) {
    // 0.19.1: sortiert – iOS liefert die Reihenfolge nicht immer gleich; sonst sähe
    // jedes Nachladen wie eine Änderung aus und die App zeichnete ständig neu.
    final inhalt = SvgOrdnerInhalt(
      dateien: [...roh.dateien]..sort(),
      ordner: [...roh.ordner]..sort(),
    );
    final p = _norm(pfad);
    final alt = _stand[p];
    _stand[p] = inhalt;
    _geholt[p] = DateTime.now();
    if (alt != null &&
        (alt.dateien.join('\n') != inhalt.dateien.join('\n') ||
            alt.ordner.join('\n') != inhalt.ordner.join('\n'))) {
      geaendert?.call();
    }
  }

  static void _nachladen(String pfad) {
    final e = ersatz;
    if (e == null || _laeuft.contains(pfad)) return;
    final zuletzt = _geholt[pfad];
    if (zuletzt != null && DateTime.now().difference(zuletzt) < nachladenFruehestens) return;
    _laeuft.add(pfad);
    final neu = !_stand.containsKey(pfad);
    unawaited(e(pfad, true).then((inhalt) {
      _merken(pfad, inhalt);
      if (neu) geaendert?.call();
    }).catchError((_) {
      _geholt[pfad] = DateTime.now();
    }).whenComplete(() => _laeuft.remove(pfad)));
  }
}
