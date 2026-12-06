# svg_datenordner

Gemeinsamer Datenordner für Kleingartenverwaltung, Gartenvergabe, Gartenbegehung
und Kassenbuch. Version 0.2.0 – Stand 19.11.2026.

Das Paket ist reines Dart (kein Flutter nötig) und hat nur eine Abhängigkeit: `crypto`.


## 0.15.0 (06.12.2026): Weiterarbeiten ohne Verbindung, Übertragung danach

Vorgabe Siegmar: Bei Verbindungsabbruch (NAS, Cloud-Ordner, SVGCloud) muss weitergearbeitet werden können; die neuen Daten werden nach dem Wiederverbinden übertragen, der Zwischenspeicher ist danach leer. Nur-Lesen ohne Verbindung (0.14.0) entfällt. Weiterhin nie Rückfall auf den alten lokalen Ordner.

- `ZwischenspeicherDaten(GemeinsameDaten(…), stand: lokalerStand)` – Gegenstück zu `CloudGemeinsameDaten` für Ordner: mit Verbindung wie `GemeinsameDaten` (jeder Stand wird gemerkt), ohne Verbindung `lesen()` aus dem Zwischenspeicher und `aendern()` auf diesem Stand (`offline = true`, kein Fehler, die Änderung wartet). `nachholen()` überträgt mit Prüfsumme und nur in den Ordner desselben Vereins → `uebertragen` / `ohneVerbindung` / `spaeter` / `konflikt` / `verworfen`. Nach einem Konflikt `meineFassungSpeichern()` oder `ausstehendVerwerfen()` (wird beiseitegelegt). `aendern()` holt nach dem Wiederverbinden selbst zuerst nach. Ohne Verbindung und ohne gemerkten Stand: `OhneVerbindung`.
- `DateiZwischenspeicher(ordner, ort:)` für Dokumente (PDF, Fotos): `ablegen(relPfad, bytes)` ohne Verbindung, `nachholen(datenordner)` legt sie ab, nie überschreibend.
- SVGCloud: `CloudGemeinsameDaten` arbeitet ohne Netz weiter wie bisher (wartende Änderung, `nachholen()`).
- `LokalerStand.arbeitsweise` liefert ohne Verbindung `Arbeitsweise.offline` (statt `nurLesen`, veraltet). Neue Texte `LokalerStandTexte.markeOffline`, `offline(wartend:, seit:)`, `uebertragen(n)`, `konflikt`, `knopfNeuLaden`, `knopfMeineFassung`; `markeNurLesen`, `nurLesen`, `aendernGesperrt` veraltet.
- `Gesamtsicherung.wartendeNachholen(…, ordnerDaten:, ordnerDokumente:)` überträgt vor dem Sichern auch Wartendes des Ordners.
- „Gerät leeren“ warnt im Bericht vor noch nicht übertragenen Änderungen (`wartendeAenderungen`).
- Abwärtskompatibel.

## 0.14.0 (06.12.2026): Schutz vor Rückkopplung und klare Betriebsart

Bisher in jeder App einzeln gebaut, jetzt einmal im Paket (`LokalerStand`), mit denselben Meldungen (`LokalerStandTexte`). „Gerät leeren“ und dieser Schutz nutzen dieselbe Vereinskennung (`daten/verein.json`).

- **Stempel:** `LokalerStand(<Datenbereich der App>, app:)` merkt in `svg_lokaler_stand.json`, mit welchem Ordner (`ortVonOrdner` / `ortVonCloud`) und welcher Vereinskennung der Stand dieses Geräts zuletzt abgeglichen wurde: `stempeln(ort:, kennung:, verein:)` nach jedem Laden aus dem Ordner und nach dem Anlegen eines Bestands.
- **Vor dem Schreiben:** `pruefen(ort:, kennungImOrdner:, kennungLesbar:, ordnerHatDaten:, bewusstUebernehmen:)` → `erlaubt` / `verweigert` (mit Grund) / `nichtPruefbar`. Die Kennung entscheidet, der Ort darf sich ändern (NAS neu eingebunden). Ohne Stempel, mit anderer Kennung, Ordner ohne Kennung oder geleert → verweigert.
- **Verweigert:** `verwerfen(bytes)` legt den Stand des Geräts nach `<Datenbereich>/backups/verworfene_lokale_kopie/<App>_<Zeit>.json` (+ `.info.json`), nie in den Ordner; dann Stand des Ordners laden, stempeln, Meldung `LokalerStandTexte.verworfen(grund, ablage:)`.
- **Betriebsart:** `umzugAbgeschlossen(ort:, kennung:, alterLokalerOrdner:)` trennt nach dem Umzug in einen gemeinsamen Ordner den bisherigen lokalen Datenordner (Hinweisdatei `NICHT_MEHR_BENUTZT.txt`); `darfLokalenOrdnerBenutzen(pfad)` ist danach false. `arbeitsweise(gemeinsamGewaehlt:, erreichbar:)` → `gemeinsam` / `nurLesen` / `keinStand` / `lokal` – bei Verbindungsabbruch nie Rückfall auf den lokalen Ordner. `aufLokalUmgestellt(ort:)` nur bei ausdrücklicher Wahl „Nur auf diesem Gerät“.
- **Lesekopie:** `lesekopieMerken(relPfad, text, ort:, kennung:)` nach jedem Laden/Speichern; `lesekopieLesen(relPfad, ort:)` ohne Verbindung (nur vom selben Verein). Wird nie zurückgeschrieben. Meldungen `markeNurLesen`, `nurLesen(stand)`, `aendernGesperrt`, `keinStand`.
- „Gerät leeren“ nennt im Bericht den Verein des Stempels (`zuletztAbgeglichen`) und entfernt Stempel, Lesekopien und verworfene Kopien mit dem Datenbereich.
- Abwärtskompatibel.

## 0.13.0 (06.12.2026): Gerät leeren

Setzt eine App auf diesem Gerät auf „wie neu installiert“, ohne sie zu löschen – gleich in allen vier Apps (Einstellungen › Sicherungen, Knopf `GeraetLeerenTexte.knopf`).

- `GeraetLeeren(app:, appVersion:, datenbereich: [Ordner der App], einstellungen: {Schlüssel: Wert}, einstellungenLeeren: () async {…}, geschuetzt: [Datenordner des Vereins], lokalerDatenordner: …)` – das Paket kennt weder shared_preferences noch path_provider; die App übergibt Ordner, Einstellungen und das Löschen der Einstellungen.
- `pruefen()`: Bericht für die Rückfrage (Dateien, Größe, Einstellungen, Warnung bei „Nur auf diesem Gerät“). Ändert nichts.
- `liegtImDatenbereich(ziel)` / `ausfuehren(ziel, bestaetigt: true)`: zuerst Sicherung `Geraet_leeren_<App>_<Gerät>_<JJJJ-MM-TT_HHMM>.zip` (Datenbereich, `einstellungen.json`, `geraet.json` mit Prüfsummen), neu öffnen und jede Prüfsumme vergleichen; erst dann Inhalt des Datenbereichs entfernen (Ordner bleiben) und `einstellungenLeeren` aufrufen. Scheitert die Sicherung, wird nichts entfernt; nicht gesicherte Dateien bleiben liegen.
- Im Datenordner des Vereins (`geschuetzt`) wird nie etwas entfernt, auch wenn er im Datenbereich liegt. Unsichere Ordner (leer, relativ, Laufwerk, Benutzerordner und Ordner direkt darin wie Dokumente/Downloads, zu weit oben) werden abgelehnt.
- `GeraetLeeren.sicherungLesen(zip)`, `GeraetLeerenTexte`.
- Abwärtskompatibel.

## 0.11.1 (03.12.2026): Gesamtsicherung – wartende SVGCloud-Änderungen

- `Gesamtsicherung.wartendeNachholen([CloudGemeinsameDaten …])`: lädt Änderungen hoch, die auf diesem Gerät ohne Netz im Zwischenspeicher warten (vor dem Bericht aufrufen). Ohne Netz oder bei Konflikt bleiben sie liegen und werden im Ergebnis genannt; `bericht(wartende: …)` zeigt dann „Auf diesem Gerät warten noch n Änderungen auf die SVGCloud. Sie fehlen in der Sicherung“.
- `GeraeteAbgleich.schreibenCloud(verbindung, app:, geraet:, nochNichtImOrdner:)`: Geräte, die direkt mit der SVGCloud arbeiten (Tablet, Telefon), melden ihre wartenden Änderungen in `geraete/<app>/<Gerät>.json`. Die Gesamtsicherung am Mac/PC zeigt sie im Bericht.
- `Datenordner.geraeteAbgleichPfad(app, geraet)`.
- Klargestellt und getestet: `backups/` gehört zur Gesamtsicherung (auch `backups/kassenbuch/`); ausgenommen sind nur Sperren (`locks/`, `*.lock`), `temp/`, NAS-Papierkorb und Hilfsdateien sowie `backups/vor_wiederherstellung/` und frühere `Gesamtsicherung_*.zip`.

## 0.11.0 (03.12.2026): Gesamtsicherung und Wiederherstellung

Grundsatz ab jetzt: **Alles, was ein Verein braucht, liegt im Datenordner.** Nur Geräte-Einstellungen (gewählter Ordner, Fenster, Schriftgröße) bleiben lokal. Eine Gesamtsicherung ist deshalb eine einzige Datei mit allem.

- `Gesamtsicherung(ordner, app:, appVersion:, benutzer:, vereinsname:)` – gleich für gemeinsamen Ordner und „Nur auf diesem Gerät“ (dann den lokalen Datenordner der App übergeben).
- `bericht()`: Größe, Anzahl Dateien, je Gerät der letzte Abgleich mit dem Datenordner (aus `geraete/`), Hinweis bei Geräten, die länger als 14 Tage nicht verbunden waren. Ändert nichts.
- `liegtImDatenordner(ziel)` / `erstellen(ziel, imDatenordnerBestaetigt:)`: ZIP `Gesamtsicherung_<Verein>_<JJJJ-MM-TT_HHMM>.zip` mit dem ganzen Ordner unter `datenordner/` und `sicherung.json` (Verein, Vereinskennung, Zeitpunkt, Gerät, App und Version, Baustein-Version, Anzahl Dateien, SHA-256 je Datei). Ausgenommen: `locks/`, `#recycle`, `@eaDir`, Hilfsdateien wie bei `OrdnerUmzug`, `backups/vor_wiederherstellung/` und frühere `Gesamtsicherung_*.zip`. Während des Packens wird die gemeinsame Schreibsperre gehalten (und frisch gehalten). Danach wird das ZIP neu geöffnet und jede Prüfsumme verglichen – erst dann „Sicherung fertig“. Bei Fehler oder Abbruch bleibt keine halbe Datei liegen.
- Ziel im Datenordner → `GesamtsicherungFehler` mit Art `zielImDatenordner` (Rückfrage, dann mit `imDatenordnerBestaetigt: true`).
- `Gesamtsicherung.dateiPruefen(zip)`: prüft `sicherung.json` und alle Prüfsummen.
- `zurueckspielenPruefen(zip, eigeneKennung:)`: Vereinskennung (anderer Verein → anhalten, ähnlicher Name/andere Kennung → Rückfrage), Bericht mit Datum der Sicherung und was ersetzt, zurückkommt oder entfernt wird. Ändert nichts.
- `zurueckspielen(zip, bestaetigt: true, rueckfrageBestaetigt:)`: jetziger Stand als Gesamtsicherung nach `backups/vor_wiederherstellung/`, Inhalt in einen Zwischenordner entpacken (bis hier unverändert, Abbruch möglich), dann unter Schreibsperre ersetzen; `locks/` und `backups/vor_wiederherstellung/` bleiben unangetastet. Danach Nachprüfung jeder Datei. Die App lädt neu; andere Geräte erkennen die geänderte Prüfsumme.
- `GeraeteAbgleich.schreiben(ordner, app:, geraet:, anzahl:, nochNichtImOrdner:)` – je Gerät `geraete/<app>/<Gerät>.json` (für die Gartenbegehung).
- Neue Pfade in `Datenordner`: `begehungenOrdner`, `vorlagenOrdner(app)`, `logosOrdner`, `backupsOrdner`, `vorWiederherstellungOrdner`, `geraeteOrdner`, `geraeteAbgleichDatei`.
- `GesamtsicherungTexte`: gleiche Texte für den Menüpunkt in allen vier Apps.
- `Schreibsperre.auffrischen()`, `OrdnerUmzug.istHilfsdatei()`.
- ZIP ohne fremdes Paket (Deflate, UTF-8-Dateinamen, ZIP64 über 4 GB) – lesbar mit Finder und Windows-Explorer.
- Abwärtskompatibel.

## 0.10.4 (01.12.2026): Größere Dateien in der SVGCloud

- Der Server nimmt seit 01.12.2026 Dateien bis 100 MiB an. `hoechstGroesse` und `hoechstGroesseSicherung` sind deshalb beide 100 MiB.
- Freigegebene Endungen auf dem Server: alle bisherigen sowie `.kgvbak`, `.svgsicherung`, `.svgsicherung.zip`, `.zip`.

## 0.10.3 (01.12.2026): Sicherungen mit eigener Endung in der SVGCloud

- `erlaubteEndungen` enthält jetzt `kgvbak` (Kleingartenverwaltung) und `svgsicherung` (Gartenvergabe, Gartenbegehung).
- `hoechstGroesseFuer`: 50 MB gilt unter `backups/` für `.zip`, `.kgvbak` und `.svgsicherung`, sonst 10 MB.
- Gilt für die API-Verbindung und für WebDAV. Auf dem Server müssen beide Endungen in `backups/` freigegeben sein.

## 0.10.2 (29.11.2026): Vereinsprüfung – Schreibweisen und neu angelegte Ordner

- Vereinsnamen gelten als gleich auch bei „e. V.“ / „e.V.“ / „eV“ / ohne Zusatz, mit geschütztem oder schmalem Leerzeichen, Groß-/Kleinschreibung, zerlegten Umlauten.
- `aehnlicherName` / `kernSchluessel`: gleich ohne übliche Vorsätze („KGV Sonnenhang“ / „Kleingartenverein Sonnenhang e. V.“) → **Rückfrage** (`unklar`, `grund: 'nameAehnlich'`), nie automatisch „gleich“.
- **Neu angelegter Ordner desselben Vereins:** Kennung im Ordner ≠ gemerkte Kennung, Name aber gleich bzw. ähnlich → `unklar` mit `grund: 'kennungNeu'` und fertigem Satz (`text`) statt „anderer Verein“. Bestätigt der Benutzer, merkt sich die App `ergebnis.imOrdner!.kennung`.
- Wirklich anderer Name → weiterhin `andererVerein`.

## 0.10.1 (29.11.2026): WebDAV-Feinschliff nach dem Gerätetest

- svgcloud.de meldet Pfade ohne `/webdav`-Vorsatz; die Einträge werden jetzt auf die Verbindungsadresse umgerechnet (Ordnerliste zeigte „club-38/…“, Dateiliste fand Unterordner nicht).
- Schneller: bekannte Ordner werden beim Speichern nicht erneut angelegt; die Dateiliste fragt bis zu 6 Ordner gleichzeitig ab.
- Gemessen (Gerätetest 29.11., Hausanschluss): Anmelden 0,2 s, Lesen 0,2–0,3 s, Hochladen 0,6–0,7 s.

## 0.10.0 (29.11.2026): SVGCloud über das WebDAV-Laufwerk

Die SVGCloud stellt jedem Verein ein WebDAV-Laufwerk bereit (`https://svgcloud.de/webdav/club-<Nr>/`) mit **Gerätezugängen** (Benutzername + Passwort, svgcloud.de › Cloud-Zugänge). Mac und Windows können es im System verbinden und als normalen Ordner wählen. Für iPad, iPhone und Android spricht die App jetzt selbst mit dem Laufwerk – dieselben Daten, derselbe Ordner.

- `SvgWebDavVerbindung(zugangSpeicher: …)`: `anmelden(SvgWebDavZugang(adresse, benutzer, passwort))` prüft den Zugang und speichert ihn (als JSON im `SvgCloudTokenSpeicher`, in der App also im Schlüsselbund); `ordnerListe()`, `ordnerAnlegen(name)`, `ordnerWaehlen(name)` für den Datenordner im Vereinslaufwerk; `abmelden()`.
- Gemeinsame Schnittstelle `SvgCloudSpeicher` (`dateiliste`, `datei`, `herunterladen`, `speichern(pfad, bytes, erwarteteFassung:)`), umgesetzt von `SvgWebDavVerbindung` und `SvgCloudVerbindung`. `CloudGemeinsameDaten` und `cloudDokumentAblegen` nehmen beide.
- Versionsprüfung über das **ETag**: `If-Match` beim Ändern, `If-None-Match: *` bei neuen Dateien; 412 → `SvgCloudVersionKonflikt` → in `CloudGemeinsameDaten` wie gewohnt `DatenWurdenGeaendert`. Ohne Netz: letzter Stand aus dem Zwischenspeicher, Änderung wird mit `nachholen()` gespeichert.
- `CloudDatei.fassung` (ETag bzw. `v<Version>`) ist die Prüfsumme im `DatenStand`. Gemerkte Stände aus 0.7.0–0.9.x werden weiter gelesen.
- Fehlende Unterordner legt `speichern` selbst an (MKCOL). Hilfsdateien (`._…`, `.DS_Store`, `.tmp-…`) und `locks/` übergeht die Dateiliste.
- Gerätetest: `dart run tool/svgcloud_geraetetest.dart --webdav https://svgcloud.de/webdav/club-38/ --benutzer club38-… --ordner Musteranlage` (Passwort wird abgefragt, nicht gespeichert; mit Zeitmessung je Schritt).
- Der Weg über den Verbindungsschlüssel (`SvgCloudVerbindung`, Datei-API) bleibt erhalten, wird aber derzeit vom Server nicht angeboten.

## 0.9.1 (29.11.2026): Umzug übersteht kurze Verbindungsabbrüche

- `OrdnerUmzug.ausfuehren()` versucht eine Datei, die nicht kopiert werden konnte, nach 3, 10 und 30 Sekunden erneut (`wartezeiten`, im Konstruktor einstellbar) – z. B. beim WLAN-Wechsel oder mit dem WebDAV-Laufwerk der SVGCloud. Liegengebliebene Hilfsdateien (`.tmp-umzug-…`) werden dabei entfernt.
- Fehlt die Quelldatei, wird nicht gewartet.
- `UmzugErgebnis.hinweis`: fertiger Satz für die Meldung, wenn trotzdem Dateien fehlen („noch einmal Ordner auswählen – Fehlendes wird nachgeholt“).
- Abwärtskompatibel.
## Was es kann

| Baustein | Aufgabe |
| --- | --- |
| `DatenordnerEinstellung` | Speicherart pro Gerät: `lokal`, `ordner` (NAS, FRITZ!Box, OneDrive, iCloud …), `svgCloud` (später). Wird bei der Einrichtung abgefragt und lokal gespeichert, nie in der gemeinsamen Datei. |
| `Datenordner` | Alle Pfade im Ordner: `daten/app_daten.json`, `locks/`, `rechnungen/` und die Dokumentenordner der Parzellen `dokumente/<Kategorie>/Parzelle <Nr>/` – exakt wie in der Kleingartenverwaltung. `freieDatei` liefert einen Dateinamen, der nichts überschreibt. |
| `Schreibsperre` | Kurze Sperre nur während des Speicherns (`locks/schreibsperre.json`). Verwaist nach 2 Minuten. |
| `GemeinsameDaten` | Lesen, Prüfsumme (SHA-256 wie in der Kleingartenverwaltung) und **sicheres Ändern**: Sperre → frisch lesen → ändern → schreiben → Sperre frei. |
| `KgvDaten` | Bequemer Zugriff auf Verein, Parzellen und Mitglieder im Format der Kleingartenverwaltung; neues Mitglied anlegen; Vorpächter austragen; Datum TT.MM.JJJJ. |

Bei „lokal“ übergibt die App ihren Dokumentenordner als Wurzel. Dann gilt derselbe
Aufbau auf dem Gerät, und der Code ist für beide Fälle gleich.

## Neu in 0.2.0: eigene Datei für das Kassenbuch

Das Kassenbuch speichert in `daten/kassenbuch.json` (neben `app_daten.json`),
mit derselben Schreibsperre. So wachsen Buchungen und Änderungsprotokoll nicht in
die gemeinsame Datei der anderen Apps hinein; lesen können diese sie trotzdem.

```dart
final kb = GemeinsameDaten(ordner,
    app: 'Kassenbuch', benutzer: benutzer, datei: ordner.kassenbuchDatei);
final stand = await kb.lesen();
await kb.aendern((d) { /* … */ },
    neuAnlegenErlaubt: true, erwartetePruefsumme: stand?.pruefsumme ?? '');
```

Mit `erwartetePruefsumme` schreibt `aendern` nur, wenn die Datei seit dem letzten
Lesen unverändert ist – sonst kommt `DatenWurdenGeaendert` und nichts wird
überschrieben. Ohne den Parameter verhält sich alles wie in 0.1.0.

## Neu in 0.5.0: verschlüsselte Sicherungen (`SvgSicherung`)

Beschluss: Sicherungen aller Verbands-Apps werden echt verschlüsselt.
`SvgSicherung` ist das gemeinsame Verfahren – einmal gebaut, für alle vier Apps:

- Schlüssel aus dem Passwort: PBKDF2-HMAC-SHA256, zufälliges Salz,
  200.000 Durchläufe (Zahl steht in der Datei und kann später steigen)
- Inhalt gzip-komprimiert, verschlüsselt mit AES-256-GCM (mit Prüfsumme:
  falsches Passwort oder veränderte Datei werden erkannt)
- Datei = JSON mit lesbarem Kopf (`format: svg-sicherung`, App, Datum);
  das Passwort wird nirgends gespeichert

```dart
final datei = await SvgSicherung.verschluesseln(utf8.encode(json), passwort,
    app: 'Kassenbuch');
final inhalt = await SvgSicherung.entschluesseln(datei, passwort);
```

Die bisherigen Sicherungen mit XOR-Verfahren sind **keine** echte
Verschlüsselung; die Apps lesen sie weiter ein, schreiben aber nur noch das
neue Format.

## Die eine Regel für alle Apps

**Neu lesen – Änderung einfügen – schreiben.** Eine App schreibt nie ihren ganzen
Datenstand zurück, sondern holt sich unter der Sperre den aktuellen Stand und ändert
nur das, was sie ändern will. Alles andere (auch Bereiche, die sie gar nicht kennt,
wie Rechnungen oder Benutzer) bleibt unverändert.

## Schritt 1: Tests auf dem Mac ausführen

```bash
cd ~/X-Code-Projekte/Pakete/svg_datenordner
dart pub get
dart test
```

Alle Tests müssen grün sein. Sie prüfen u. a., dass zwei Apps gleichzeitig
speichern und trotzdem keine Änderung verloren geht.

## Schritt 2: Als eigenes GitHub-Repository anlegen

Weil die Apps über GitHub gebaut werden, funktioniert ein lokaler Pfad
(`path: ../..`) dort nicht. Deshalb das Paket als eigenes Repository anlegen,
z. B. `svg_datenordner`, und mit einer Versionsmarke versehen:

```bash
cd ~/X-Code-Projekte/Pakete/svg_datenordner
git init && git add . && git commit -m "svg_datenordner 0.1.0"
git tag v0.1.0
# Repository auf GitHub anlegen, dann:
git remote add origin https://github.com/<Konto>/svg_datenordner.git
git push -u origin main --tags
```

Ist das Repository privat, braucht der GitHub-Build der Apps Lesezugriff darauf
(z. B. über einen Deploy-Key oder ein Token in den Actions-Secrets).

## Schritt 3: In einer App einbinden

In der `pubspec.yaml` der App:

```yaml
dependencies:
  svg_datenordner:
    git:
      url: https://github.com/<Konto>/svg_datenordner.git
      ref: v0.1.0
```

Danach `flutter pub get`.

## Beispiel Gartenvergabe: Daten übernehmen

```dart
import 'package:svg_datenordner/svg_datenordner.dart';

final ordner = Datenordner(einstellung.pfad);
final gd = GemeinsameDaten(ordner, app: 'Gartenvergabe', benutzer: benutzername);

final stand = await gd.lesen();          // null = noch keine Daten im Ordner
if (stand != null) {
  final kgv = KgvDaten(stand.daten);
  settings.clubName = kgv.vereinsname;
  settings.clubAddress = kgv.vereinsanschrift;
  settings.place = kgv.vereinsort;
  settings.chairperson = kgv.vorsitz;

  final freieGaerten = kgv.parzellennummern(nurLeerstand: true);
  final p = kgv.parzelle(gewaehlteNummer);
  assignment.gardenArea = (p?['pachtflaeche'] ?? '').toString();
  assignment.waterMeterNumber = (p?['wasserZaehler'] ?? '').toString();
  assignment.electricityMeterNumber = (p?['stromZaehler'] ?? '').toString();

  final vorpaechter = kgv.paechterVon(gewaehlteNummer);   // für Verkäufer der Laube
}
```

## Beispiel Gartenvergabe: neuen Pächter übergeben

```dart
await gd.aendern((daten) {
  final kgv = KgvDaten(daten);
  final neu = kgv.neuesMitglied({
    'vorname': a.firstName,
    'name': a.lastName,
    'adresse': a.street,
    'plz': a.postalCode,
    'ort': a.city,
    'telefon': a.phone,
    'email': a.email,
    'geburtstag': a.birthDate == null ? '' : KgvDaten.datumKgv(a.birthDate!),
    'garten': a.gardenNumber,
    'eintrittsdatum': KgvDaten.datumKgv(a.takeoverDate!),
  });
  kgv.bisherigePaechterAustragen(
    a.gardenNumber,
    a.takeoverDate!,
    ausser: {neu['id'] as int},
  );
});
```

Kann die Sperre nicht geholt werden, kommt `SchreibsperreBelegt`. Deren
`beschreibung` (z. B. „Kleingartenverwaltung (Siegmar an MacBook) speichert gerade.“)
kann direkt angezeigt werden.

## Beispiel Gartenbegehung: PDF bei der Parzelle ablegen

PDFs und Fotos der Begehung entstehen nur in der Gartenbegehung. Jede Datei
bekommt einen eigenen Namen, nichts wird überschrieben – deshalb ist dafür
**keine Schreibsperre nötig**. Die Kleingartenverwaltung zeigt die Kategorie
„Begehung“ automatisch bei den Dokumenten der Parzelle an.

```dart
final kgv = KgvDaten((await gd.lesen())!.daten);
// Schreibweise aus app_daten.json übernehmen, damit der Ordner exakt passt
final parzelle = (kgv.parzelle(gartennummer)?['parzelle'] ?? gartennummer).toString();

final zielOrdner = ordner.dokumentOrdner('Begehung', parzelle);
final datum = begehungsDatum.toIso8601String().substring(0, 10); // 2026-11-17
final ziel = await Datenordner.freieDatei(zielOrdner, 'Begehung_${parzelle}_$datum.pdf');
await ziel.writeAsBytes(pdfBytes, flush: true);
```

Ergebnis z. B.: `dokumente/Begehung/Parzelle 12A/Begehung_12A_2026-11-17.pdf`

**Keine Datumsordner:** Die Kleingartenverwaltung zeigt beim Pächter nur Dateien,
die direkt im Ordner `Parzelle <Nr>` liegen. Das Datum gehört in den Dateinamen.

Dasselbe gilt für die Gartenvergabe mit der Kategorie „Pachtvertrag“. Auch extern
erstellte Pachtverträge landen so an derselben Stelle.

## Was die Kleingartenverwaltung noch braucht

Die Kleingartenverwaltung erkennt fremde Änderungen schon heute über die Prüfsumme
und zeigt nach spätestens 30 Sekunden „Jetzt neu laden“. Zwei Dinge fehlen:

1. **Speichern unter der Schreibsperre.** In `speichereAlleDatenJetzt` die Prüfung
   der Prüfsumme und das Schreiben zwischen `Schreibsperre.erwerben()` und
   `freigeben()` legen. Sonst kann die Gartenvergabe genau zwischen Prüfen und
   Schreiben speichern.
2. **„Meine Fassung speichern“ entschärfen.** Dieser Knopf im Konfliktdialog schreibt
   den ganzen eigenen Stand und löscht damit z. B. einen Pächter, den die
   Gartenvergabe gerade angelegt hat. Besser: nur „Neu laden“ anbieten, oder die
   eigene Änderung nach dem Neuladen erneut anwenden.

## Grenzen

- **NAS / FRITZ!Box:** Sperre und Prüfsumme greifen sofort, mehrere Personen sind möglich.
- **OneDrive, iCloud, MagentaCloud:** Diese Ordner gleichen sich mit Verzögerung ab.
  Die Sperre kommt beim anderen Rechner evtl. zu spät an, es können Konfliktkopien
  entstehen. Empfehlung: dort jeweils nur eine Person zur Zeit.
- **iPad / Android:** kein frei einstellbarer Pfad. Ein Ordner muss einmal über die
  Dateien-App bzw. die Android-Ordnerauswahl freigegeben werden; SMB-Freigaben sind
  dort unzuverlässig.

## 0.3.0 (22.11.2026)

- Ordner `austausch/` für den Datenaustausch Kleingartenverwaltung ↔ Kassenbuch,
  wird von `grundordnerAnlegen()` mit angelegt.
- `austauschOrdner`, `verwaltungForderungenDatei`
  (`austausch/verwaltung_forderungen.json`, schreibt die Verwaltung),
  `kassenbuchZahlungenDatei` (`austausch/kassenbuch_zahlungen.json`, schreibt das
  Kassenbuch).
- `gartenvergabeDatei` (`daten/gartenvergabe.json`).
- Abwärtskompatibel zu 0.1.0 und 0.2.0.

## 0.9.0 (28.11.2026): gemeinsame Benutzer und Rechte (`daten/benutzer.json`)

Festlegung vom 27.11.2026 für Kassenbuch und Kleingartenverwaltung: Die Apps starten ohne Anmeldung (nach der Aktivierung mit der Seriennummer). Die Benutzerverwaltung in den Einstellungen ist freiwillig; die Anmeldung lässt sich erst einschalten, wenn mindestens ein Administrator mit E-Mail-Adresse angelegt ist. Eine Person = ein Konto für beide Apps.

- **Datei:** `daten/benutzer.json` im Datenordner (`Datenordner.benutzerDatei`), ohne Datenordner dieselbe Datei im Datenbereich der App (`SvgBenutzerDatei.lokal`), in der SVGCloud über `SvgBenutzerCloud`. Geschrieben wird unter der gemeinsamen Schreibsperre (bzw. mit der Versionsprüfung der SVGCloud); unbekannte Felder bleiben erhalten.
- **Passwörter** nur als PBKDF2-SHA256 mit Salz, 100 000 Durchläufe (`pbkdf2-sha256$n$salz$wert`, dasselbe Format wie bisher im Kassenbuch). Alte Prüfwerte (SHA-256 ohne Salz) werden erkannt und bei der nächsten Anmeldung umgestellt. Berechnet wird in einem eigenen Isolate.
- **Rechte je App** im Konto: `"rechte": {"kassenbuch": [...], "kleingartenverwaltung": [...]}`; Kataloge in `SvgRechte` (Kassenbuch: Buchungen ansehen/erfassen/ändern und stornieren, Kontoauszug einlesen, Forderungen übernehmen, Zahlungen zurückmelden, Jahresabschluss, Einstellungen; Kleingartenverwaltung: je Bereich `.sehen`/`.aendern`). Administratoren dürfen alles, die Benutzerverwaltung nur sie.
- **Regeln** (`SvgBenutzerStand.pruefen`, bei jeder Änderung): Name und E-Mail eindeutig, der letzte aktive Administrator kann nicht gelöscht, gesperrt oder herabgestuft werden, eingeschaltete Anmeldung braucht einen Administrator mit E-Mail.
- **Passwort vergessen:** Ein Administrator setzt es zurück (`passwortSetzen`), oder `codeErzeugen` legt einen sechsstelligen Code (15 Minuten gültig, 5 Versuche, nur als Prüfwert gespeichert) an, den die App über den Postausgang des Vereins verschickt; `mitCodeZuruecksetzen` setzt das neue Passwort. Das Wiederherstellungs-PDF entfällt.
- **Übernahme** der bisherigen Benutzer der Kleingartenverwaltung: `ausKleingartenverwaltungUebernehmen` (nur solange `benutzer.json` leer ist).

```dart
final verwaltung = SvgBenutzerverwaltung(
  SvgBenutzerDatei.imOrdner(Datenordner(pfad), app: 'Kassenbuch', benutzer: meinName),
  app: SvgRechte.kassenbuch,
);
final stand = await verwaltung.lesen();
if (stand.anmeldungAktiv) {
  final a = await verwaltung.anmelden(eingabeName, eingabePasswort);
  if (!a.erfolgreich) zeigeMeldung(a.meldung);
}
final darfRueckmelden = verwaltung.darf(angemeldet, 'zahlungen_zurueckmelden', anmeldungAktiv: stand.anmeldungAktiv);
```

Tests: `dart test test/benutzer_test.dart`.

## 0.8.0 (27.11.2026): SVGCloud mit der Vereinsordner-API des Servers

Angepasst an die Schnittstelle, die Andreas am 27.11.2026 auf svgcloud.de in Betrieb genommen hat. Für die Apps ändert sich nichts gegenüber 0.7.0 (gleiche Klassen und Aufrufe).

| Aufruf | Anfrage | Antwort |
| --- | --- | --- |
| `POST /api/v1/connections/pair` | wie bisher (Gerät koppeln) | `{"device_token": "…"}` |
| `POST /api/v1/connections/ping` | Bearer-Token | 200 |
| `GET /api/v2/club-files/files` | Bearer-Token | Liste mit `path`, `version`, `size`, `updated_at` – ein gemeinsamer Ordner je Verein |
| `GET /api/v2/club-files/file?path=…` | Bearer-Token | Dateiinhalt (roh oder JSON mit `content_base64`) |
| `PUT /api/v2/club-files/file?path=…&expected_version=…` | multipart `path`, `expected_version`, `file` (umschaltbar auf rohe Bytes: `hochladeArt = SvgCloudHochladeArt.roh`) | 200 mit neuer `version`; **409** mit `current_version` bei Konflikt |

- `herunterladenPfad(pfad)` neu; `herunterladen(datei)` nutzt jetzt den Pfad.
- `ordnerEinrichten()` ruft nur noch die Dateiliste ab (der Server legt den Ordner selbst an).
- `dateiId` bei `hochladen` wird nicht mehr gebraucht (bleibt erlaubt).
- **Gerätetest:** `dart run tool/svgcloud_geraetetest.dart --schluessel <Verbindungsschlüssel>` koppelt, listet, lädt unter `austausch/_geraetetest/` hoch, liest zurück, ändert und prüft den Konflikt (409). Ohne `--schluessel` wird der gemerkte Test-Token genutzt; `--roh` testet die Übertragung ohne multipart; `--vergessen` löscht den Test-Token (`~/.svgcloud_geraetetest_token`).
- Schreibrechte je Programm prüft der Server; verweigert er (403), wirft `hochladen` `SvgCloudKeinSchreibrecht` mit fertigem Satz (401 bleibt „nicht gekoppelt“).
- Dateitypen: json, csv, txt, pdf, xls, xlsx, zip, png, jpg/jpeg, md. Höchstens 10 MB, ZIP-Sicherungen unter `backups/` bis 25 MB (`hoechstGroesseFuer(pfad)`).
- Testdateien des Gerätetests liegen unter `austausch/_geraetetest/` und werden auf dem Server administrativ entfernt.

## 0.7.0 (27.11.2026): SVGCloud als Speicherort

Die Apps lesen und schreiben ihre Dateien **direkt** über die Datei-API der SVGCloud – kein Ordner-Abgleich, kein Hintergrund-Sync. Die Serverversion (`expected_version`) ersetzt die Sperrdatei. Läuft auf allen Systemen, auch iPad/iPhone.

- `SvgCloudVerbindung(tokenSpeicher: …)`: `koppeln(verbindungsschluessel)`, `pruefen()`, `ordnerEinrichten()`, `dateiliste()`, `datei(pfad)`, `herunterladen(datei)`, `hochladen(pfad, bytes, erwarteteVersion: …)`, `entkoppeln()`.
- `SvgCloudTokenSpeicher`: jede App setzt ihn mit dem sicheren Speicher des Systems um (z. B. `flutter_secure_storage`). Der Token steht nie in Vereinsdaten.
- `CloudGemeinsameDaten(verbindung, pfad: 'daten/app_daten.json', zwischenspeicher: …)`: wie `GemeinsameDaten` – `lesen()`, `aendern(...)` mit `erwartetePruefsumme` (hier `v<Version>`), Konflikt → `DatenWurdenGeaendert`. Ohne Netz: `lesen()` liefert den zuletzt geladenen Stand (`offline == true`), `aendern()` merkt die Änderung als ausstehend und wirft `SvgCloudOffline`; `nachholen()` lädt sie später mit Versionsprüfung hoch, `ausstehendeFassung()` / `ausstehendVerwerfen()` für die bekannte Rückfrage.
- `cloudDokumentAblegen(verbindung, pfad, bytes)`: PDFs ablegen, nie überschreiben („(2)“, „(3)“ …).
- Fehler mit fertigem Satz für die Meldung: `SvgCloudNichtGekoppelt`, `SvgCloudOffline`, `SvgCloudVersionKonflikt`, `SvgCloudFehler`.

### Annahmen zur Schnittstelle (Stand 0.7.0, abgelöst durch 0.8.0)

| Aufruf | Anfrage | Antwort |
| --- | --- | --- |
| `POST /api/v1/connections/pair` | JSON `connection_key`, `device_name`, `app`, `platform` | `{"device_token": "…"}` |
| `POST /api/v1/connections/ping` | Bearer-Token | 200 |
| `POST /api/v1/shared-folder/init` | Bearer-Token | 200 |
| `GET /api/v1/shared-folder/files` | Bearer-Token | `{"files": [{"file_id", "path", "version", "size", "updated_at"}]}` – **ein gemeinsamer Bereich je Verein für alle vier Programme** |
| `PUT /api/v1/shared-folder/files/{file_id}` | multipart: `expected_version`, `path`, `file`. Neue Datei: `{file_id}` = URL-kodierter Pfad, `expected_version=0` | 200 mit der Datei (neue Version); **409 mit `current_version` bei Konflikt** |
| `GET /api/v1/shared-folder/files/{file_id}` | Bearer-Token | Dateiinhalt |

401/403 = Gerät nicht gekoppelt, 413 = zu groß. Dateitypen: JSON, CSV, TXT, PDF, XLS, XLSX, ZIP, dazu beantragt PNG, JPG, MD. Höchstens 10 MB je Datei.

### Einbau in einer App (Skizze)

```dart
final cloud = SvgCloudVerbindung(tokenSpeicher: MeinSichererTokenSpeicher());
await cloud.koppeln(schluessel, app: 'Kleingartenverwaltung');   // einmalig
await cloud.ordnerEinrichten();
final daten = CloudGemeinsameDaten(cloud,
    pfad: 'daten/app_daten.json', zwischenspeicher: appDatenbereich('svgcloud'));
final stand = await daten.lesen();
try {
  await daten.aendern((d) { /* nur das Eigene ändern */ }, erwartetePruefsumme: stand?.pruefsumme);
} on DatenWurdenGeaendert { /* Rückfrage: Neu laden / Meine Fassung */ }
  on SvgCloudOffline catch (e) { /* e.meldung anzeigen, später nachholen() */ }
```

## 0.6.0 (26.11.2026): Sicherung, Vereinskennung und Importregeln in einer Fassung

Fasst die beiden Stände zusammen, die parallel als „0.5.0“ entstanden sind:
`SvgSicherung` (Zweig `sicherung-0.5.0`, vom Kassenbuch genutzt) und die
Vereinskennung (Tag `0.5.0`). Dazu kommen die **Importregeln**.

- `SvgSicherung` – verschlüsselte Sicherung (AES-256-GCM, Schlüssel aus dem
  Passwort mit PBKDF2, Datei `.svgsicherung`). Siehe Abschnitt zur Sicherung.
- `Vereinskennung` / `VereinsPruefung` – unverändert wie 0.5.0.
- **Importregeln** (Bauplan „Importregeln“ vom 25.11.2026): Zeichensatz
  (UTF-8/Windows-1252), Trennzeichen mit Rückfrage, CSV mit mehrzeiligen
  Feldern, Zahlen je Spalte (deutsch/englisch, Einheiten, Minus hinten),
  Datum (TT.MM.JJJJ, ISO, Excel-Zahl, nie raten), Platzhalter, Gartennummer,
  Telefon, PLZ, Nummern als Text, IBAN mit Prüfziffer, Summenzeilen,
  Tabellenmodell `ImportTabelle` und `importTabelleAusCsv`.
  Excel-Dateien liest jede App selbst (Paket „excel“) und füllt damit eine
  `ImportTabelle`; Vorlage dafür: `lib/core/excel_hilfe.dart` im Kassenbuch
  (`importTabelleAusExcel`: Formelergebnisse, Kommentare, Ausgeblendetes).

Einbinden ohne Präfix, wenn das Paket sonst mit `as svg` importiert ist:

```dart
import 'package:svg_datenordner/import_regeln.dart';
```

## 0.5.0 (26.11.2026): Vereinskennung

Schützt davor, Daten zweier Vereine oder Test- und Echtdaten (Musteranlage) zu mischen.

- `daten/verein.json` mit Vereinsname, fester Kennung, Datum und App. Wird einmal angelegt und nie überschrieben.
- `VereinsPruefung.pruefen(ordner, eigenerVereinsname: …, eigeneKennung: …)` liefert `ordnerLeer`, `gleicherVerein`, `andererVerein` oder `unklar`, dazu `darfWeiter` und einen fertigen Satz `text` für die Meldung.
- Ordner ohne `verein.json` (vor 0.5.0): Der Vereinsname wird aus `app_daten.json` gelesen und verglichen (ohne Groß-/Kleinschreibung, Satzzeichen und „e. V.“).
- `VereinsPruefung.anlegen(ordner, vereinsname: …, app: …)` legt die Kennung an, falls sie fehlt.

Einbau in jeder App beim „Ordner auswählen“, **bevor** etwas geladen, zusammengeführt oder geschrieben wird:

```dart
final ordner = Datenordner(pfad);
final pruefung = await VereinsPruefung.pruefen(ordner,
    eigenerVereinsname: vereinsname, eigeneKennung: gemerkteKennung);
if (pruefung.status == VereinsStatus.andererVerein) { meldung(pruefung.text); return; }
if (pruefung.status == VereinsStatus.unklar && !await rueckfrage(pruefung.text)) return;
final kennung = await VereinsPruefung.anlegen(ordner, vereinsname: vereinsname, app: 'Kleingartenverwaltung');
gemerkteKennung = kennung.kennung; // je Gerät in den Einstellungen merken
```

Eine App ohne eigenen Vereinsnamen (neue Installation) übernimmt Name und Kennung aus dem Ordner.

## 0.4.0 (22.11.2026)

- `OrdnerUmzug(alt, neu)`: nimmt beim Wechsel des Datenordners den Inhalt des
  bisherigen Ordners mit – ohne Terminal oder Finder.
  - `pruefen()` liefert einen `UmzugBestand` (Datendateien, Rechnungen, Dokumente,
    weitere Dateien, `schonImZiel`, `beschreibung` für die Rückfrage).
  - `ausfuehren(fortschritt: …)` kopiert wie `rsync --ignore-existing`: Ordner
    zusammenführen, vorhandene Dateien nie überschreiben, `locks/`, `temp/`,
    Papierkorb, `*.lock` und Hilfsdateien auslassen; der alte Ordner bleibt.
- Empfohlener Ablauf in jeder App beim „Ordner auswählen“: `pruefen()`, bei
  `!leer` fragen („Im bisherigen Ordner liegen … – in den neuen Ordner
  mitnehmen?“), dann `ausfuehren()` und das Ergebnis anzeigen.
