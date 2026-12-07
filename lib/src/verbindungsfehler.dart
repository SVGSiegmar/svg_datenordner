import 'dart:async';
import 'dart:io';

/// Unterscheidet „Datenordner gerade nicht erreichbar“ von echten Fehlern
/// (08.12.2026).
///
/// Ein Netzlaufwerk, das wegbricht (NAS aus, VPN aus, WLAN weg), meldet sich
/// nicht immer mit „Ordner fehlt“, sondern oft mit einer Zeitüberschreitung
/// beim Schreiben („Operation timed out“, „No route to host“, unter Windows
/// „Der Netzwerkpfad wurde nicht gefunden“). Das ist kein Rechte-Problem:
/// Die Apps arbeiten dann mit dem Zwischenspeicher weiter und übertragen
/// später, statt rot „Keine Schreibrechte“ zu melden.
class SvgVerbindungsFehler {
  SvgVerbindungsFehler._();

  static const _mac = {50, 51, 53, 54, 57, 60, 61, 64, 65, 70};
  static const _linux = {100, 101, 103, 104, 107, 110, 111, 112, 113, 116};
  static const _windows = {
    51, 53, 54, 59, 64, 67, 121, 1222, 1231, 1232, 1236, 10050, 10051, 10053, 10054, 10060, 10061, 10064, 10065
  };

  static const _woerter = [
    'timed out',
    'timeout',
    'no route to host',
    'host is down',
    'network is unreachable',
    'network is down',
    'connection reset',
    'connection refused',
    'stale nfs',
    'socket is not connected',
    'network path',
    'network name',
    'netzwerkpfad',
    'netzwerkname',
    'netzwerk',
    'zeitüberschreitung',
    'zeitlimit',
    'semaphor',
  ];

  /// true, wenn [fehler] darauf hindeutet, dass der Ordner bzw. Server nur
  /// gerade nicht erreichbar ist.
  static bool nichtErreichbar(Object fehler) {
    if (fehler is TimeoutException || fehler is SocketException) return true;
    int? code;
    var text = fehler.toString();
    if (fehler is FileSystemException) {
      code = fehler.osError?.errorCode;
      text = '${fehler.osError?.message ?? ''} ${fehler.message}';
    } else if (fehler is OSError) {
      code = fehler.errorCode;
      text = fehler.message;
    }
    if (code != null && code != 0) {
      final liste = Platform.isWindows
          ? _windows
          : Platform.isMacOS || Platform.isIOS
              ? _mac
              : _linux;
      if (liste.contains(code)) return true;
    }
    final t = text.toLowerCase();
    return _woerter.any(t.contains);
  }
}
