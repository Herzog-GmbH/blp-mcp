<div align="center">

# BLP-MCP-Server

**Die ELO-Sidebar per KI pflegen: ACTIWARE Business Logic Provider lesen und gezielt ändern – mit Vorschau, Freigabe und Sicherung.**

[![PowerShell 7](https://img.shields.io/badge/PowerShell-7.5%2B-5391fe)](#kompatibilität)
[![MCP stdio](https://img.shields.io/badge/MCP-stdio-6f42c1)](https://modelcontextprotocol.io/)
[![32 Werkzeuge](https://img.shields.io/badge/Werkzeuge-32-2ea44f)](#werkzeuge)
[![Zweistufige Freigabe](https://img.shields.io/badge/%C3%84ndern-Vorschau%20%2B%20Freigabe-e36209)](#so-läuft-eine-änderung)
<br>
[![Windows](https://img.shields.io/badge/Plattform-Windows-0078d4)](#kompatibilität)
[![Lizenz MIT](https://img.shields.io/github/license/Herzog-GmbH/blp-mcp?label=Lizenz&color=blue)](LICENSE)
[![Letzter Commit](https://img.shields.io/github/last-commit/Herzog-GmbH/blp-mcp?label=letzter%20Commit)](https://github.com/Herzog-GmbH/blp-mcp/commits/main)

[Schnellstart](#schnellstart) · [Werkzeuge](#werkzeuge) · [Änderungen](#so-läuft-eine-änderung) · [Pfadsprache](#pfadsprache) · [Bauplan](#bauplan) · [Sicherheit](#sicherheit) · [Dokumentation](#dokumentation)

</div>

> [!NOTE]
> **English:** MCP server for the ACTIWARE Business Logic Provider (BLP), the designer behind the ELO sidebar. It reads processes, business objects, tabs and tiles, roles, the selection tree and the image package, and changes them through a two-step preview/approval flow with automatic backups, checkout/commit like the Designer and a post-save check. Processes can be exported as a JSON blueprint and built (new, copy or replace) from one. Publishing stays a manual step in the Designer. A single PowerShell 7 script, started by any MCP client over stdio. Docs are in German because BLP's user base is mostly DACH; issues in English are welcome.

Ein [MCP](https://modelcontextprotocol.io/)-Server für den **BLP (ACTIWARE Business Logic Provider)**, also das Werkzeug, mit dem ihr die Sidebar eures ELO-Clients baut: Tabs, Kacheln, Prozesse, Geschäftsobjekte, Rollen. Ihr sagt der KI in normaler Sprache, was ihr wollt, zum Beispiel:

- „Welche Kacheln hat der Tab Buchhaltung, und welcher Prozess hängt an der Kachel Rechnungen?“
- „Leg im Tab Buchhaltung eine Kachel ‚Mahnungen‘ an, wie die Kachel ‚Rechnungen‘, aber mit dem Prozess ‚Mahnung erfassen‘.“
- „Sortier den Bereich Einkauf im Auswahlbaum alphabetisch.“
- „Lade diese drei Symbole hoch und häng sie an die neue Kachel.“
- „Bau einen Prozess: Formular mit Name und Abteilung, dann eine Entscheidung, dann ELOas-Regel X aufrufen.“
- „Wo im Projekt steht noch der alte Server `srv-alt`?“
- „Liefen seit 6 Uhr alle Prozesse sauber? Was war mit dem Lauf mit Warnung?“

Die KI liest die Bausteine über dieselbe REST-API wie der Web-Designer, zeigt euch vor jeder Änderung bisher/neu und ändert erst nach eurer Zustimmung. **Veröffentlichen macht ihr selbst im Designer** – vorher sieht keine Sidebar etwas.

## Auf einen Blick

- **Lesen:** Prozesse mit Knoten, Bausteinnamen und Verbindungen, Geschäftsobjekte mit Feldern, Füllregeln und Kacheln, Sidebar-Tabs, Rollen und Situationen, Feldverwaltung, Datenabfragen, Auswahlbaum, Bildpaket, Stand der Veröffentlichung.
- **Gezielt ändern:** über eine kleine [Pfadsprache](#pfadsprache) statt ganzer JSON-Dokumente – einen Parameter in einem Prozessknoten, eine Kachelfarbe, die Sichtbarkeit eines Tabs in einer Rolle, die Reihenfolge im Auswahlbaum.
- **Neu anlegen:** Prozess als Kopie eines vorhandenen, leerer Sidebar-Tab, Kachel als Kopie einer Vorlage-Kachel, Geschäftsobjekt (leer mit Feldern oder als Kopie).
- **Prozesse bauen:** Prozess als [Bauplan](#bauplan) exportieren (Knoten mit Bausteinnamen, Parameter lesbar entpackt, Verbindungen), ändern oder neu schreiben und daraus einen neuen Prozess, eine Kopie oder den Ersatz des vorhandenen bauen – mit Prüfung von Start, Ausgängen und Erreichbarkeit.
- **Bilder:** PNG-Symbole ins Bildpaket laden, an Kacheln und Tabs hängen, wieder entfernen.
- **Prüfen und suchen:** Laufberichte der Prozesse (Übersicht je Zeitraum, Einzelbericht mit Schritten und Meldungen) und eine Suche über das ganze Projekt (Full Export), z. B. nach einem alten Servernamen, mit Pfaden, die direkt in `blp_change` passen.
- **Zweistufig:** Der erste Aufruf liefert Prüfung, Vorschau und einen Freigabe-Code. Erst der zweite Aufruf mit denselben Argumenten führt aus – fünf Minuten gültig, einmal, nur wenn sich der Baustein seitdem nicht geändert hat.
- **Abgesichert:** Sicherung vor jeder Änderung, checkout/commit wie im Designer, `undo` bei Fehlern, Kontrolle nach dem Speichern, Protokoll, Maskierung von Passwörtern und Tokens. Produktiv ist standardmäßig nur lesbar.
- **Test und Produktiv in einem Server:** mit `-Umgebung test,produktiv` hat jedes Werkzeug den Parameter `umgebung`, jede Umgebung mit eigener Anmeldung und eigenem Schalter fürs Ändern.
- **Kein Dienst, keine Installation:** ein PowerShell-Skript, das euer MCP-Client bei Bedarf startet. Für Claude Desktop gibt es zusätzlich ein Paket zum Doppelklicken.

## Kompatibilität

| | Getestet bzw. vorausgesetzt |
|---|---|
| **BLP** | Business Logic Provider 6 mit Web-Designer und REST-API (`/api/v1/…`) |
| **Konto** | ein Konto, das im BLP-Projekt Bausteine bearbeiten darf. Bei uns ging das nur mit dem BLP-eigenen `admin`; Windows-Konten bekamen trotz Designer-Rechten „User is not authorized“ |
| **PowerShell** | 7.5 oder neuer (`pwsh`, wegen `ConvertFrom-Json -DateKind`), nicht Windows PowerShell 5.1 |
| **System** | Windows: Zugangsdaten verschlüsselt per DPAPI. Andere Systeme über `BLP_USER`/`BLP_PASSWORD`, nicht getestet |
| **MCP** | stdio (JSON-RPC 2.0), Protokollversion `2025-06-18` |
| **KI-Clients** | Vorlagen für Claude Code, Claude Desktop, VS Code/GitHub Copilot, Cursor, Codex CLI und Gemini CLI in [`docs/CLIENTS.md`](docs/CLIENTS.md) |

## Schnellstart

### A) Von eurer KI einrichten lassen

Repo klonen oder als ZIP entpacken, im Ordner einen KI-Agenten starten (Claude Code, Codex CLI, GitHub Copilot im Agent-Modus, Gemini CLI, Cursor o. Ä.) und eingeben:

```text
Richte diesen BLP-MCP-Server auf diesem Rechner ein. Folge AGENTS.md Schritt für Schritt
und frag mich nie nach Passwörtern im Chat.
```

[`AGENTS.md`](AGENTS.md) enthält den ganzen Ablauf mit Fehlersuche. Für Claude Code (`CLAUDE.md`), Gemini CLI (`GEMINI.md`) und GitHub Copilot (`.github/copilot-instructions.md`) liegen Verweise bei.

### B) Von Hand

1. **Konfiguration anlegen** und Adressen eintragen (Identity, Projektdienst, Client-Dienst je Umgebung):

   ```powershell
   Copy-Item config.example.json config.local.json
   notepad config.local.json
   ```

2. **Zugangsdaten hinterlegen.** Das Skript fragt Benutzer und Passwort ab, speichert sie verschlüsselt, meldet sich an und zeigt die Projekte mit ihren IDs. Die richtige ID kommt in `config.local.json` unter `projectId`.

   ```powershell
   .\Set-BlpCredential.ps1
   ```

3. **Im MCP-Client eintragen**, zum Beispiel in Claude Code:

   ```powershell
   claude mcp add blp --scope user -- pwsh -NoProfile -NoLogo -NonInteractive -File "C:\Tools\blp-mcp\blp-mcp.ps1"
   ```

4. **Testen:** „Wer bin ich im BLP?“ – die KI ruft `blp_whoami` auf und zeigt Umgebung, Projekt, Benutzer und ob Ändern freigeschaltet ist.

Test und Produktiv in einem Eintrag: `-Umgebung test,produktiv` anhängen. Jedes Werkzeug hat dann den Parameter `umgebung`, ohne Angabe gilt die erste. Ob geändert werden darf, steht je Umgebung unter `allowChanges`. Zugangsdaten für die zweite Umgebung: `.\Set-BlpCredential.ps1 -Umgebung produktiv`.

### C) Claude Desktop: Paket

1. `blp-mcp-<version>.mcpb` aus dem [Release](https://github.com/Herzog-GmbH/blp-mcp/releases) laden und doppelklicken (oder in Claude Desktop unter *Einstellungen → Erweiterungen → Erweiterte Einstellungen → Erweiterung installieren*).
2. In den Einstellungen der Erweiterung **Umgebung 1** eintragen (z. B. Test): Identity-Dienst mit Port und Projekt-ID. Projektdienst und Client-Dienst leer lassen, wenn sie einen bzw. acht Ports über dem Identity-Dienst liegen (`…01` → `…02`, `…09`). Optional **Umgebung 2** (z. B. Produktiv). „Ändern freischalten“ gibt es je Umgebung, ab Werk aus.
3. Erweiterung einschalten und die KI fragen: „Wer bin ich im BLP?“ Fehlen die Zugangsdaten, nennt die Antwort den genauen Befehl (`pwsh -File "…\Set-BlpCredential.ps1" -Umgebung test`). Den führt ihr einmal je Umgebung selbst in einer Konsole aus. Oder ihr wählt in den Einstellungen eine vorhandene Zugangsdatei.

Das Paket schreibt die Einstellungen bei jedem Start nach `%LOCALAPPDATA%\blp-mcp\mcpb-config.json` (ohne Geheimnisse). Voraussetzung bleibt PowerShell 7 mit `pwsh` im PATH.

## Konfiguration

`config.local.json` liegt neben `blp-mcp.ps1` (oder ihr gebt den Pfad mit `-Config` bzw. `BLP_MCP_CONFIG` an). Vorlage mit Erklärungen: [`config.example.json`](config.example.json).

| Schlüssel | Bedeutung |
|---|---|
| `environments.<name>` | je Umgebung `authUrl` (Identity), `projectUrl` (Projektdienst), `clientUrl` (Client-Dienst), `projectId`, `credentialFile`, `allowChanges`, optional `label`, `skipCertificateCheck`, `reportUrl` (Berichtsdienst, sonst Port +10), `processUrl` (Prozessdienst, sonst Port +2) und `reportUrl` (Berichtsdienst für `blp_reports`; ohne Angabe der Port zehn über dem Identity-Dienst, `…01` → `…11`) |
| `defaultEnvironment` | Umgebung ohne Startschalter; andere mit `-Umgebung <name>`, mehrere mit `-Umgebung test,produktiv` |
| `allowChanges` | ändernde Werkzeuge frei (Standard in der Vorlage: Test ja, Produktiv nein). Überschreiben nur bewusst mit `-AendernErlauben`, das geht nur mit einer Umgebung |
| `skipCertificateCheck` | nur für selbstsignierte Zertifikate, die der Rechner nicht kennt |
| `images` | Name des Bildpakets, eigener Symbolordner (`<farbe>\<motiv>_<24\|32\|64>.png`) und welcher Container zu welcher Farbe gehört |
| `organization`, `extraInstructions` | erscheinen in den Anweisungen an die KI (Firma, Hausregeln) |
| `dataDir` | Ordner für Sicherungen, Protokoll und exportierte Baupläne, Standard `%LOCALAPPDATA%\blp-mcp` |

Zugangsdaten stehen **nie** in der Konfiguration, sondern in der DPAPI-Datei aus `Set-BlpCredential.ps1` oder in `BLP_USER`/`BLP_PASSWORD`.

## Werkzeuge

### Lesen

| Werkzeug | Zweck |
|---|---|
| `blp_whoami` | Umgebung, Projekt, Benutzer, Designer-Rechte, ob Ändern freigeschaltet ist |
| `blp_processes` | alle Prozesse flach (Server, Client, Sub, Vorlagen) mit Ordner, Version, letzter Änderung; Filter |
| `blp_process` | Prozess mit Knoten (Bausteinname, Beschreibung, Parameter gekürzt) und Verbindungen; `knoten` = volle Parameter eines Knotens mit Ein- und Ausgängen; `roh` = ganzes JSON |
| `blp_objects` / `blp_object` | Geschäftsobjekte; Detail mit Feldern, Füllregeln, Suche und Kacheln |
| `blp_tabs` / `blp_tab` | Sidebar-Tabs; Detail mit allen Kacheln (Aktion, Prozess, Farbe, Sichtbarkeit, Bedingung) |
| `blp_roles` | Rollen und Situationen mit Tabs an/aus; mit `rolle` die Kacheln je Tab |
| `blp_fields` | Feldverwaltung: Parameter (gehen bei jedem Prozesslauf mit), Variablen, Datenfelder; ändern mit `blp_change` und `baustein: fieldmanager` |
| `blp_dataqueries` | Datenabfragen (Name, Modul, Bedingungs- und Ergebnisfelder, ohne Verbindungsdaten) |
| `blp_dataquery` | Datenabfragen mit Inhalt: SQL-Text, Feldzuordnung, Schalter, Quelle und Anmeldeprofil (SQL/OleDb), Teilabfragen und Spalten (GroupQueries), mit Pfaden zum Ändern; ohne `abfrage` die Übersicht je Add-in; Verbindungszeichenfolgen ausgeblendet |
| `blp_selection` | Auswahlbaum des Clients (`client/selection`): Bereich › Dokument › Prozess › Felder, je Bereich ob sortiert |
| `blp_images` | Bildpaket: Container mit Bildern; mit `bild` auch, wo ein Bild benutzt wird |
| `blp_published` | letzte Veröffentlichung am Client-Dienst und welche Bausteine danach gespeichert wurden (Prozesse, Objekte, Tabs, Rollen, Suchprofile, Trigger, Auswahlbaum, Feldverwaltung), also noch nicht in der Sidebar sind |
| `blp_read_path` | Wert an einem Pfad lesen (zum Vorbereiten einer Änderung) |
| `blp_get` | beliebiger lesender GET am Projekt- oder Client-Dienst (nur Pfade, keine fremden Adressen) |
| `blp_process_export` | Prozess als [Bauplan](#bauplan) (JSON); große Baupläne als Datei. Ohne `prozess`: Liste der Bausteine (Prozessoren aller Module) mit ihren Ausgängen |
| `blp_modules` | Module mit Softwareversion und ihrer Modulkonfiguration im Projekt (Version, letzte Änderung, Parameter-Schlüssel und Größe, Sperre) |
| `blp_desktop_plugins` | Installierte Desktop-Plug-ins mit Modul, IDs und Konfigurationsrouten für den Designer |
| `blp_smartsearch_commands` | Befehle eines Smart-Search-Profils mit Optionen, Plug-in-Zuordnung und Pfaden für `blp_read_path` und `blp_change` |
| `blp_module_install` | `.mod`-Paket nach Vorschau und Freigabe importieren, bisherigen Stand sichern und den Import per SHA-256 verifizieren |
| `blp_module` | Modulkonfiguration eines Moduls, eingebettetes JSON ausgepackt. Kurzansicht für Validation (Dokumenttypen, Blöcke, Felder, Regeln) und AI.Foundation (Prompts, Modellprofile, Anbieter), sonst Gliederung; `voll` = alles, große Konfigurationen als Datei (maskiert) |
| `blp_reports` | Laufberichte (Berichtsdienst): Läufe seit/bis je Prozess mit Status, Kind-Läufe, die nicht `Done` sind, auffällige Läufe mit `transaction_id`; mit `bericht` ein Einzelbericht (Benutzer, mitgegebene Parameter, Schritte mit Baustein, Status und Ausgang, Warn- und Fehlermeldungen, Kind-Läufe), mit `suche` alle Meldungen mit einem Text. Siehe [Laufberichte](#laufberichte) |
| `blp_triggers` | Zeitplan-Trigger: welcher Prozess wann läuft (als Satz, z. B. „wöchentlich Mo-Sa, 06:00-17:00, alle 10 Minuten“), aktiv oder aus; mit `trigger` ein Trigger mit Zeitplan und Pfaden zum Ändern. Siehe [Zeitplan-Trigger](#zeitplan-trigger) |
| `blp_search` | Text im ganzen Projekt suchen (Full Export: Prozesse, Objekte, Feldverwaltung, Rollen, Module, Datenabfragen, Zugangsdaten-Einträge, Richtlinien mit Service-Pools …), auch in eingebettetem JSON; je Treffer Bereich, Objekt, Pfad und Ausschnitt. Siehe [Suche im Projekt](#suche-im-projekt) |

Namen findet der Server tolerant: ID, exakter Name oder Anzeigetext, dann „Name (Zusatz)“, dann Namensteil. Bei mehreren Treffern kommt die Liste zurück.

### Ändern (zweistufig)

| Werkzeug | Zweck |
|---|---|
| `blp_change` | Baustein gezielt ändern: Liste von `{pfad, wert, aktion}`. Freigegeben für `processengine`, `objectmanager`, `client/sidebar/tab/action`, `smartsearch`, `role`, `client/selection`, `fieldmanager` (Feldverwaltung, ohne `objekt`), `module` (siehe [Modulkonfiguration](#modulkonfiguration)), `dataquery` (siehe [Datenabfragen](#datenabfragen)), `triggermanager` (siehe [Zeitplan-Trigger](#zeitplan-trigger)). Aktionen `setzen`, `anhaengen`, `entfernen`, `sortieren` und `verschieben` (Element an Position, `anfang`, `ende`, `{vor: …}` oder `{nach: …}`); beim Entfernen einer Kachel nennt die Vorschau ihre Rolleneinträge |
| `blp_module_restore` | Sicherung einer Modulkonfiguration oder der Datenabfragen eines Add-ins zurückspielen (der Stand davor wird wieder gesichert) |
| `blp_create_process` | neuer Prozess als Kopie eines vorhandenen, optional mit Pfad-Änderungen an der Kopie |
| `blp_create_tab` | neuer, leerer Sidebar-Tab |
| `blp_add_tile` | neue Kachel an Tab oder Geschäftsobjekt als Kopie einer Vorlage-Kachel (Aktion, Bilder, Farbe), mit eigenem Namen und Änderungen |
| `blp_process_build` | Prozess aus einem Bauplan bauen: neu, als Kopie unter neuem Namen (`name`) oder als Ersatz eines vorhandenen (`prozess`); auch eine Sicherung zurückspielen |
| `blp_create_object` | neues Geschäftsobjekt, leer mit `felder` oder als Kopie einer `vorlage` (Felder, Füllregeln, Suche, ohne Kacheln) |
| `blp_image_upload` | PNGs ins Bildpaket laden und optional gleich an Kachel (24/32/64 px) oder Tab (24 px) hängen |
| `blp_create_trigger` | neuer Zeitplan-Trigger für einen Prozess: täglich oder wöchentlich, Zeitfenster, Wiederholung, aus oder an; Triggerliste wird vorher gesichert |
| `blp_create_folder` | neuer Prozessordner (Server, Client, Teilprozess oder Vorlage), z. B. ein eigener Ordner je Projekt |
| `blp_move_process` | bis zu 20 Prozesse in einen anderen Ordner derselben Art verschieben; je Prozess Sicherung, checkout, speichern, commit. ID und Trigger bleiben |
| `blp_start_process` | einen veröffentlichten Prozess einmal auf dem Prozessdienst starten, wie im Designer „Werkzeuge > Einen Prozess starten > Prozess ohne Datei ausführen“. Vorschau mit veröffentlichter Version, Designer-Stand und Triggern; echter Lauf, danach `blp_reports` |
| `blp_image_remove` | Bilder aus einem Container nehmen; verweigert, solange sie noch benutzt werden; `endgueltig` löscht auch die Datei |

Bewusst **nicht** dabei: Veröffentlichen, Löschen ganzer Bausteine.

### Modulkonfiguration

Die Konfiguration eines Moduls im Projekt (`module/<Modul-ID>`, z. B. Validation, AI.Foundation, AI OCR, PDF-Processor, elo) ändert `blp_change` mit `baustein: module` und `objekt` = Modulname. Die Werte unter `parameters` sind JSON als Text, also mit `#` hinein:

```json
{ "baustein": "module", "objekt": "Validation",
  "aenderungen": [ { "pfad": "parameters/Module.Document.Processing.Config/#/validatorConfig/documentTypes/[key=purchase_invoice_data_f2v]/displayName", "wert": "Eingangsrechnung" } ] }
```

Anders als bei den übrigen Bausteinen:

- **Kein checkout, kein undo.** Speichern ist sofort festgeschrieben (neue Hauptversion). Vorher schreibt der Server eine Sicherung; `blp_module_restore` mit dieser Datei setzt zurück.
- Die Konfiguration gilt für das ganze Projekt, also für alle Prozesse, die das Modul benutzen.
- Werte mit `***` werden abgelehnt: Wer eine maskierte Antwort abschreibt und zurückschreibt, würde Zugangsdaten oder Schlüssel zerstören. Pfad so eng setzen, dass nur das Geänderte drinsteht.
- Konfigurationen mit Schlüsseln, die sich nur in Groß-/Kleinschreibung unterscheiden (z. B. Office), zeigt `blp_module` an, ändern geht dort nur im Designer.

### Desktop-Plug-ins und Smart Search

`blp_desktop_plugins` zeigt die installierten Plug-ins und welche davon ein Konfigurationsformular im Designer haben. `blp_smartsearch_commands` mit `profil` und optional `befehl` zeigt die Menübefehle und ihre Pfade. Parameter liest `blp_read_path` und ändert `blp_change` mit `baustein: smartsearch`. Mit `/#/` geht es in einen als JSON-Text gespeicherten Parameterwert.

`blp_module_install` mit `datei` importiert ein lokales `.mod`-Paket. Die Vorschau nennt die bisherige und die neue Version. Beim Ersetzen legt das Werkzeug eine Kopie des bisherigen Pakets für einen späteren Rückimport ab. Es prüft den neuen Download gegen die SHA-256-Prüfsumme der lokalen Datei. Der Designer zeigt den Import nach dem Neuladen. Die Sidebar erhält das Modul nach dem Veröffentlichen.

### Datenabfragen

Die SQL-, OleDb- und Gruppenabfragen (und die Abfragen der Add-ins IX Query, OData, SAP SOAP) liegen je Add-in unter `dataquerymanager/<Modul-ID>/<Add-in-ID>`, nicht in der Modulkonfiguration. `blp_dataquery` zeigt eine Abfrage samt Pfaden, `blp_change` mit `baustein: dataquery` und `objekt` = Add-in (`SQL`, `GroupQueries`, …) ändert sie:

```json
{ "baustein": "dataquery", "objekt": "SQL",
  "aenderungen": [ { "pfad": "parameters/Module.DataConnect.DataQuery.SQL.Config/#/Sources/[Name=ERP-Database]/DataQueries/[Name=ERP_Customer]/DataQueryString", "wert": "SELECT ..." } ] }
```

Es gilt dasselbe wie bei der Modulkonfiguration: kein checkout und kein undo, Sicherung vorher, zurück mit `blp_module_restore`. Werte mit `***` werden abgelehnt. Eine geänderte SQL-Abfrage wirkt in allen Gruppenabfragen und Prozessen, die sie benutzen (`blp_dataquery` nennt die Gruppenabfragen). Zugangsdaten hängen über das Anmeldeprofil am Credential Store und werden hier weder gezeigt noch geändert.

### Laufberichte

`blp_reports` liest den Berichtsdienst des BLP: zu jedem Prozesslauf ein Bericht mit Schritten und Meldungen, 28 Tage aufbewahrt. Typisch nach einer Umstellung: „Liefen seit 05:40 alle Läufe sauber?“

```text
blp_reports  seit: "05:40"                     → Anzahl je Prozess, Status, auffällige Läufe mit transaction_id
blp_reports  seit: "4h", prozess: "Rechnung", alle: true
blp_reports  bericht: "<transaction_id>", suche: "srv-alt"
```

- `seit`/`bis`: `05:40` (heute), `2026-11-12 05:40`, `4h`, `30m`, `2d`; ohne Angabe die letzten 24 Stunden. Zeiten in der Antwort in Ortszeit, der Dienst selbst liefert UTC.
- Kind-Läufe mit `Warning` werden nur gezählt (manche Container-Prozesse haben sie immer), `kinderWarnungen: true` zeigt sie einzeln.
- Der Einzelbericht nennt bei `Warning` ohne Warnmeldung die Schritte, die ohne Ausgang endeten – das ist meist der Grund.
- Der Bericht enthält die Zugangsdaten der Message-Queue; sie erscheinen wie alle Geheimnisse als `***`. Berichte bleiben 28 Tage.
- Die Seitenzählung des Dienstes stimmt nicht verlässlich (`pages`, `has_next_page`); der Server sucht das Ende selbst und springt per Halbierung zum Zeitraum.

### Zeitplan-Trigger

Trigger starten Serverprozesse nach Zeitplan (im Designer: *Trigger*). `blp_triggers` zeigt sie mit Prozess und Zeitplan als Satz, `blp_create_trigger` legt einen an, `blp_change` mit `baustein: triggermanager` ändert, schaltet ein oder aus.

```text
blp_triggers
blp_create_trigger  name: "Belegabgleich", prozess: "Belegabgleich", wochentage: "Mo-Sa", von: "06:00", bis: "17:00", alle: 10, aktiv: true
blp_change  baustein: "triggermanager", objekt: "Belegabgleich", aenderungen: [{pfad: "enabled", wert: false}]
blp_change  baustein: "triggermanager", objekt: "Belegabgleich", aenderungen: [{pfad: "schedule/repeat/every", wert: 15}]
```

Wie alles andere wirkt ein Trigger erst nach dem Veröffentlichen. Ob er läuft, zeigt `blp_reports` mit `prozess`. Monatliche Zeitpläne und Löschen bleiben im Designer. Startet schon ein anderer Trigger denselben Prozess, warnt die Vorschau.

### Suche im Projekt

`blp_search` holt den Full Export des Projekts (wie *Dashboard → Export project → full export* im Designer) und durchsucht ihn ganz, auch eingebettetes JSON in Prozessparametern. So findet ihr Reste, die in keinem einzelnen Baustein auffallen, etwa einen alten Server in einem Zugangsdaten-Eintrag oder einem Service-Pool der Richtlinie.

```text
blp_search  text: "srv-alt"
blp_search  text: "ECMServer", bereich: "FieldManager,Processes"
```

- Treffer in `Processes`, `BusinessObjects`, `FieldManager`, `RolesAndSituations`, `SmartSearchProfiles` und `ModuleConfigs` kommen mit `baustein`, `objekt` und `pfad`, die direkt in `blp_read_path`/`blp_change` passen.
- Andere Bereiche (Richtlinien, Service-Pools, Zugangsdaten, Bereitstellungsprofile, Datenabfrage-Quellen) zeigt die Suche nur; geändert werden sie im Designer.
- Der Export ohne Dateikennwort enthält Zugangsdaten im Klartext. Er bleibt nur im Speicher (drei Minuten für weitere Suchen, `neu: true` lädt neu), wird nie gespeichert, und Werte unter Schlüsseln mit pass/secret/token/credential/connectionstring erscheinen als `***`.
- Das Bildpaket (base64, mehrere MB) wird nur mit `bereich: "ImageRepositryPackages"` durchsucht.

## So läuft eine Änderung

```text
Du:   Mach im Tab Buchhaltung die Kachel „Rechnungen“ grün.
KI:   (blp_change ohne freigabe)
      Vorschau – noch nichts geändert
      Tab Buchhaltung v3.0, Pfad tiles/[name=Rechnungen]/layout/color_id
      bisher "SkyBlue" → neu "Green"
      Wirksam erst nach Veröffentlichen im Designer. Soll ich?
Du:   Ja.
KI:   (blp_change mit denselben Argumenten + freigabe)
      Ausgeführt: v3.0 → v4.0, Kontrolle: alle Werte wie gewünscht.
      Sicherung: %LOCALAPPDATA%\blp-mcp\sicherung\client_sidebar_tab_action-…-vorher.json
```

Beim Ausführen: Baustein lesen → Sicherung als JSON → `checkout` → Änderung auf die Arbeitskopie → Prüfung (keine `null` in Listen, Prozessparameter nur Text) → Speichern → `commit` → nachlesen und je Pfad kontrollieren. Geht nach dem `checkout` etwas schief, verwirft `undo` die Arbeitskopie. Jede Ausführung landet im Protokoll `%LOCALAPPDATA%\blp-mcp\protokoll-JJJJ-MM.jsonl`.

## Pfadsprache

Segmente mit `/`:

| Segment | Bedeutung | Beispiel |
|---|---|---|
| Name | Eigenschaft (Punkte gehören zum Namen) | `nodes`, `parameters`, `Module.Elo.ActionNode.EloAs` |
| Zahl | Listenindex | `tiles/0` |
| `[feld=wert]`, `[feld^=anfang]` | Listenelement, genau ein Treffer | `tiles/[tile_id^=f8d0]`, `selections/[name=Einkauf]` |
| `[=wert]`, `[^=anfang]` | Element einer Liste aus reinen Werten | `tiles_order/[^=f8d0]` |
| `#` | in den eingebetteten JSON-Text hinein (Parameterwerte sind JSON als Text) | `…/Module.Core.Action.ProcessStarter.Config/#/ProcessName` |
| `-` | neues Listenelement (mit `aktion: anhaengen`) | `selections/[name=Einkauf]/childs/-` |

Aktionen: `setzen` (Standard), `anhaengen`, `entfernen`, `sortieren` (Liste am Pfad alphabetisch nach de-DE, Feld in `wert`, Standard `display_text`).

```json
{ "baustein": "processengine", "objekt": "Rechnung prüfen",
  "aenderungen": [ { "pfad": "nodes/[id^=1a2b3c4d]/parameters/Module.Elo.ActionNode.EloAs/#/AsDefinitions/0/RuleSetName",
                     "wert": "Rechnung_pruefen_v2" } ] }
```

Weitere Beispiele (Tab in einer Rolle ausblenden, Dokument im Auswahlbaum anhängen, Kachel entfernen) in [`docs/USAGE.md`](docs/USAGE.md).

## Bauplan

Für größere Umbauten oder ganz neue Prozesse arbeitet die KI nicht mit Pfaden, sondern mit dem ganzen Prozess als Bauplan: `blp_process_export` liefert ihn, `blp_process_build` baut daraus.

```json
{ "name": "Gutschrift prüfen", "ordner": "Logik",
  "knoten": [
    { "key": "start", "baustein": "Start", "x": 0, "y": 0 },
    { "key": "frage", "baustein": "Decision", "x": 0, "y": 150,
      "parameter": { "Module.Core.Decision.Config": { "Content": "\"[VAR.Betrag]\" != \"\"" } } },
    { "key": "regel", "baustein": "ELO Direct - Start AS Task", "x": 0, "y": 300, "parameter": { "…": "…" } },
    { "key": "stopp", "baustein": "Abort Process (deprecated)", "x": 300, "y": 300, "parameter": { "…": "…" } } ],
  "verbindungen": [ ["start", "START", "frage"], ["frage", "output_true", "regel"], ["frage", "output_false", "stopp"] ] }
```

- **Knoten:** `key` (kurz, eindeutig; der Export nimmt den Anfang der Knoten-ID), `baustein` (Anzeigename des Prozessors, Liste mit `blp_process_export` ohne `prozess`), `beschreibung`, Position `x`/`y`, `parameter` mit **entpacktem** eingebettetem JSON, `felder` (Ausgabefelder, z. B. die Feldnamen eines Eingabeformulars).
- **Verbindungen:** `[von, port, nach]`, optional mit Kommentar als viertem Wert. `port` ist ein Ausgang des Bausteins (`output`, `output_true`/`output_false`, beim Start `START`).
- **Bauen:** ohne `prozess` neu im Ordner aus dem Bauplan, mit `name` als Kopie, mit `prozess` als Ersatz des vorhandenen (Name und Ordner bleiben, vorhandene Knoten behalten ihre IDs). Eine Sicherungsdatei lässt sich direkt als `datei` zurückspielen.
- **Prüfungen vor dem Speichern:** genau ein Start, jeden Baustein und Ausgang gibt es, ein Ausgang hat genau ein Ziel, alle Knoten sind vom Start aus erreichbar, Parameter sind Text, keine `null` in Listen, keine maskierten Werte (`***`) aus einer Antwort. Nach dem Speichern wird der Prozess gegen den Bauplan verglichen.

Format, Beispiele und Fallen: [`docs/USAGE.md`](docs/USAGE.md#bauplan).

## Sicherheit

- **Ändern nur, wo erlaubt:** `allowChanges` je Umgebung, in der Vorlage nur für Test. Produktiv bleibt lesend, bis ein Mensch es bewusst freischaltet.
- **Nichts ohne Zustimmung:** Ändernde Werkzeuge liefern zuerst eine Vorschau. Der Freigabe-Code gilt fünf Minuten, einmal, nur für dieselben Argumente und nur, solange sich Version und Zeitstempel des Bausteins nicht geändert haben.
- **Veröffentlichen bleibt beim Menschen:** Der Server kann es nicht. Erst nach dem Veröffentlichen im Designer sieht die Sidebar eine Änderung.
- **Sicherung und Protokoll:** vor jeder Änderung der ganze Baustein als JSON, jede Ausführung mit Argumenten und Ergebnis im Protokoll.
- **Keine maskierten Werte zurückschreiben:** Ein Bauplan mit `***` (aus einer maskierten Antwort) wird abgelehnt; zum Kopieren solcher Prozesse dient die Bauplan-Datei.
- **Maskierung:** Schlüssel mit pass/pwd/secret/token/credential/apikey (auch in eingebetteten JSON-Texten) und `Password=…` in Verbindungszeichenfolgen werden in jeder Antwort zu `***`.
- **Zugangsdaten:** DPAPI-verschlüsselt, nur für das eigene Windows-Konto lesbar. Nie in der Konfiguration, nie im Chat.
- **Nur die eigenen Dienste:** `blp_get` nimmt nur Pfade, keine Adressen.
- **Full Export nur im Speicher:** `blp_search` schreibt den Export nie auf die Platte und zeigt Geheimnisse als `***`.
- Sicherheitslücken bitte **nicht** als öffentliches Issue melden, sondern wie in [`SECURITY.md`](SECURITY.md) beschrieben.

## Dokumentation

| Datei | Inhalt |
|---|---|
| [`AGENTS.md`](AGENTS.md) | Einrichtung für KI-Agenten, inkl. Fehlersuche |
| [`docs/CLIENTS.md`](docs/CLIENTS.md) | Eintrag für alle gängigen MCP-Clients |
| [`docs/USAGE.md`](docs/USAGE.md) | Beispiel-Prompts und Änderungsrezepte |
| [`docs/BLP-API.md`](docs/BLP-API.md) | Was wir über die Designer-API wissen: Endpunkte, checkout/commit, Eigenheiten und Fallen |
| [`config.example.json`](config.example.json) | kommentierte Beispiel-Konfiguration |
| [`SECURITY.md`](SECURITY.md) | Sicherheitslücken vertraulich melden |

## Entwickeln

Der Server besteht aus `blp-mcp.ps1` (Protokoll, Anmeldung, Lesewerkzeuge) und den per Dot-Sourcing eingebundenen Dateien `blp-mcp-konfig.ps1`, `blp-mcp-aendern.ps1` (Pfadsprache, Ändern, Neuanlage), `blp-mcp-bilder.ps1` (Bildpaket), `blp-mcp-bauen.ps1` (Bauplan, Geschäftsobjekt anlegen), `blp-mcp-module.ps1` (Modulkonfiguration, Datenabfragen) und `blp-mcp-berichte.ps1` (Laufberichte, Suche im Projekt) und `blp-mcp-trigger.ps1` (Zeitplan-Trigger). Offline-Tests (kein BLP, keine Zugangsdaten nötig):

```powershell
pwsh -NoProfile -File test-offline.ps1
```

Testlauf gegen einen BLP ohne MCP-Client:

```powershell
python -I test-blp-mcp.py beispiel-aufrufe.json
```

`MCP_ARGS` reicht Schalter an den Server durch (z. B. `-Umgebung test,produktiv`), `MCP_TEST_LIMIT` kürzt die Ausgabe. Ändernde Aufrufe paarweise: erst ohne `freigabe`, dann mit `"freigabe": "$TOKEN"` (= Code der letzten Vorschau). Nach Änderungen am Code den Server im Client neu laden.

Paket für Claude Desktop bauen (prüft Version in `mcpb\manifest.json`, `blp-mcp.ps1` und `CHANGELOG.md`, trägt SHA-256 und Download-Adresse in `server.json` ein):

```powershell
pwsh -NoProfile -File tools\build-mcpb.ps1
```

## Mitmachen

Hilft euch der Server, freuen wir uns über einen ⭐ oben rechts auf der Seite: So finden ihn andere, die mit dem BLP arbeiten leichter. Noch mehr hilft uns eine kurze Rückmeldung als [Issue](https://github.com/Herzog-GmbH/blp-mcp/issues): wofür ihr ihn nutzt und was euch fehlt.

Issues und Pull Requests sind willkommen. Bitte in Issues **keine** Logs mit Hostnamen, Projekt-IDs, Benutzernamen oder Tokens posten, sondern vorher schwärzen. Neue Bausteine für `blp_change` bitte erst auf einer Test-Umgebung erproben und den Weg (checkout, Speichern, commit) im Pull Request beschreiben.

## Lizenz

[MIT](LICENSE). Entstanden bei der herzog GmbH für die eigene ELO-Sidebar. Kein offizielles Produkt der ACTIWARE GmbH oder der ELO Digital Office GmbH; die Schnittstelle ist nicht offiziell dokumentiert und kann sich mit jeder BLP-Version ändern. Business Logic Provider ist ein Produkt der ACTIWARE GmbH, ELO ist eine Marke der ELO Digital Office GmbH.
