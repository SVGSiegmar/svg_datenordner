import 'dart:async';
import 'dart:io';

import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

void main() {
  test('Zeitüberschreitung und Netzfehler gelten als „nicht erreichbar“', () {
    expect(SvgVerbindungsFehler.nichtErreichbar(TimeoutException('x')), isTrue);
    expect(
        SvgVerbindungsFehler.nichtErreichbar(
            const FileSystemException('Cannot create file', '/Volumes/Cloud 113/locks/x', OSError('Operation timed out', 60))),
        isTrue);
    expect(
        SvgVerbindungsFehler.nichtErreichbar(
            const FileSystemException('Cannot open', 'x', OSError('No route to host', 65))),
        isTrue);
  });

  test('fehlende Rechte bleiben ein echter Fehler', () {
    expect(
        SvgVerbindungsFehler.nichtErreichbar(
            const FileSystemException('Cannot create file', 'x', OSError('Permission denied', 13))),
        isFalse);
    expect(SvgVerbindungsFehler.nichtErreichbar(const FormatException('kaputt')), isFalse);
  });
}
