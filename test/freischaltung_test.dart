import 'dart:io';

import 'package:svg_datenordner/svg_datenordner.dart';
import 'package:test/test.dart';

/// Öffentlicher TESTSCHLÜSSEL (Bytes 0..31), nie produktiv.
const testSchluessel = 'AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8=';

void main() {
  group('SvgFreischaltung (Prüfwerte wie im App-Store-Plugin)', () {
    test('Antwortcodes zum Testschlüssel', () {
      expect(SvgFreischaltung.antwort(testSchluessel, '7K4-92M-Q1XA'), 'CHNEMBA31X');
      expect(SvgFreischaltung.antwort(testSchluessel, '000-000-0000'), '6JQP3KBHFJ');
      expect(SvgFreischaltung.antwort(testSchluessel, 'ZZZ-ZZZ-ZZZZ'), '14NA8GJCH7');
    });

    test('Eingabe wird normalisiert (Kleinbuchstaben, O/I/L, Trennzeichen)', () {
      expect(SvgFreischaltung.normalisieren(' 7k4 92m-q1xa '), '7K492MQ1XA');
      expect(SvgFreischaltung.normalisieren('OIL-OIL-OILO'), '011011011' '0');
      expect(SvgFreischaltung.normalisieren('123'), isNull);
      expect(SvgFreischaltung.normalisieren('UUUUUUUUUU'), isNull);
      expect(SvgFreischaltung.anzeigen('chnemba31x'), 'CHN-EMB-A31X');
      expect(SvgFreischaltung.pruefen(testSchluessel, '7K492MQ1XA', 'chn-emb-a31x'), isTrue);
      expect(SvgFreischaltung.pruefen(testSchluessel, '7K492MQ1XA', 'CHN-EMB-A31Y'), isFalse);
    });

    test('Anfragecodes sind zufällig und gültig', () {
      final a = SvgFreischaltung.anfrageErzeugen();
      final b = SvgFreischaltung.anfrageErzeugen();
      expect(SvgFreischaltung.normalisieren(a), a);
      expect(a, isNot(b));
    });
  });

  group('Benutzerverwaltung: Freischaltung', () {
    late Directory tmp;
    late SvgBenutzerverwaltung kb;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('svg_frei_');
      kb = SvgBenutzerverwaltung(SvgBenutzerDatei.imOrdner(Datenordner(tmp.path), app: 'Kassenbuch'),
          app: SvgRechte.kassenbuch)
        ..durchlaeufe = 1000;
      await kb.anlegen(name: 'Kasse', passwort: 'geheim123', admin: true);
    });

    tearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('ohne Schlüssel nicht eingerichtet', () async {
      await expectLater(kb.freischaltAnfrage('Kasse', schluessel: ''), throwsA(isA<SvgBenutzerFehler>()));
    });

    test('Anfrage, Antwort, neues Passwort; danach verbraucht', () async {
      final a = await kb.freischaltAnfrage('Kasse', schluessel: testSchluessel);
      final antwort = SvgFreischaltung.antwort(testSchluessel, a);
      await expectLater(
          kb.mitFreischaltungZuruecksetzen('Kasse', '0000000000', 'neuesPasswort1', schluessel: testSchluessel),
          throwsA(isA<SvgBenutzerFehler>()));
      await kb.mitFreischaltungZuruecksetzen('Kasse', SvgFreischaltung.anzeigen(antwort), 'neuesPasswort1',
          schluessel: testSchluessel);
      expect((await kb.anmelden('Kasse', 'neuesPasswort1')).erfolgreich, isTrue);
      await expectLater(
          kb.mitFreischaltungZuruecksetzen('Kasse', antwort, 'nochEinPasswort', schluessel: testSchluessel),
          throwsA(isA<SvgBenutzerFehler>()));
    });

    test('nach fünf falschen Versuchen gesperrt', () async {
      final a = await kb.freischaltAnfrage('Kasse', schluessel: testSchluessel);
      for (var i = 0; i < SvgFreischaltung.versuche; i++) {
        await expectLater(
            kb.mitFreischaltungZuruecksetzen('Kasse', '000000000$i', 'neuesPasswort1', schluessel: testSchluessel),
            throwsA(isA<SvgBenutzerFehler>()));
      }
      await expectLater(
          kb.mitFreischaltungZuruecksetzen('Kasse', SvgFreischaltung.antwort(testSchluessel, a), 'neuesPasswort1',
              schluessel: testSchluessel),
          throwsA(isA<SvgBenutzerFehler>()));
    });
  });
}
