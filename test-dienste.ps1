# Nur eigene Fixtures, keine Konfigurations- oder Anmeldedateien des Rechners.
$ErrorActionPreference = "Stop"
$fixture = [IO.Directory]::CreateTempSubdirectory("blp-offline-").FullName
$script:anzahlTests = 0
function Check($ok, $titel) {
  if (-not $ok) { throw "Fehler: $titel" }
  $script:anzahlTests++
}
function Gesperrt([scriptblock] $fn, $muster) {
  $grund = ""
  try { $null = & $fn } catch { $grund = $_.Exception.Message }
  Check ($grund -match $muster) "Abweisung $muster (bekommen: $grund)"
}
function TestPdf($name, $nr) {
  $text = "%PDF-1.4`n%$nr`n"
  $offsets = @()
  foreach ($obj in "/Type /Catalog /Pages 2 0 R", "/Type /Pages /Count 1 /Kids [3 0 R]", "/Type /Page /Parent 2 0 R /MediaBox [0 0 100 100] /Resources << >>") {
    $offsets += $text.Length
    $text += "$($offsets.Count) 0 obj`n<< $obj >>`nendobj`n"
  }
  $start = $text.Length
  $text += "xref`n0 4`n0000000000 65535 f `n"
  foreach ($pos in $offsets) { $text += $pos.ToString("D10") + " 00000 n `n" }
  $text += "trailer`n<< /Size 4 /Root 1 0 R >>`nstartxref`n$start`n%%EOF`n"
  [IO.File]::WriteAllText((Join-Path $eingang $name), $text, [Text.Encoding]::ASCII)
}

try {
  $eingang = (New-Item -ItemType Directory -Path "$fixture/start-pdf").FullName
  $configPfad = "$fixture/offline.json"
  $dienst = @{ authUrl = "https://login.invalid"; projectUrl = "https://designer.invalid"; clientUrl = "https://client.invalid"
    processUrl = "https://process.invalid"; reportUrl = "https://report.invalid"; projectId = "d1"; processProjectId = "p1"
    clientProjectId = "c1"; allowChanges = $true; testReaders = @("Muster") }
  @{ environments = @{ test = $dienst }; dataDir = $fixture } | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $configPfad
  [Console]::SetIn([IO.StringReader]::new(""))
  . (Join-Path $PSScriptRoot "blp-mcp.ps1") -Config $configPfad
  Check (-not $script:KonfigFehler -and $DATEN -eq $fixture) "Isolierte Umgebung"
  function Zugangsdaten { throw "Keine Anmeldung im Test" }
  function Invoke-RestMethod { throw "Kein Netz im Test" }
  $script:Token = "synthetisch"; $script:anzeigename = "Offline"
  $script:vNr = "1.0"; $script:sendungen = 0; $script:timeoutTest = $false
  $tx = "10101010-2222-4444-9999-000000000001"
  function Blp-Get([string] $Url) {
    switch -Exact ($Url) {
      "https://login.invalid/api/v2/auth/info" { JStr @{ user_display_name = $script:anzeigename } }
      "https://designer.invalid/api/v1/project" { '{"projects":[{"_id":"d1","name":"Demo"}]}' }
      "https://process.invalid/api/v1/process" { JStr @{ projects = @(
          @{ id = "anderes"; name = "Fremd"; processes = @(@{ id = "x"; name = "Probe"; version = "8.0" }) }
          @{ id = "p1"; name = "Demo"; processes = @(@{ id = "proc"; name = "Probe"; version = $script:vNr }) }
      ) } }
      "https://designer.invalid/api/v1/project/d1/processengine" { '{"server_processes":[{"processes":[{"name":"Probe","_id":"a","_version":"2.0"}]}]}' }
      "https://designer.invalid/api/v1/project/d1/triggermanager" { '{"triggers":[]}' }
      "https://client.invalid/api/v1/project" { '{"projects":[{"_id":"c1","name":"Demo","last_update":"2026-01-01T10:00:00Z"},{"_id":"c2","name":"X","last_update":"2026-12-01T10:00:00Z"}]}' }
      "https://client.invalid/api/v1/project/c1/client/selection" { '{"selections":[{"name":"A","include":true,"childs":[{"name":"B","include":true,"process":"Probe","fields":[{"value":"PRIVAT"}]}]}]}' }
      "https://client.invalid/api/v1/project/c1/client/sidebar/tab" { '{"tabs":[{"name":"T","tiles":[{"name":"K","parameters":{"Module.Core.Action.ProcessStarter.Config":"{\"Selection\":\"A;B\",\"ProcessName\":\"Probe\",\"x\":\"[DAT.Username]\"}"}}]}]}' }
      "https://report.invalid/api/v1/report/10101010-2222-4444-9999-000000000002" { return "" }
      "https://report.invalid/api/v1/report/10101010-2222-4444-9999-000000000003" { return '{"transaction_id":"falsch","message":"PRIVAT"}' }
      "https://report.invalid/api/v1/report/$tx" {
        $st = @{ diagram_node_id = "n"; processor_execution_time = 101; messages = @(@{ level = "Warning"; text = "PRIVAT" }) }
        $layout = @{ nodes = @(@{ id = "n"; module_id = $tx; processor_id = $tx }) }
        JStr @{ transaction_id = $tx; state = "Done"; children = @(
          @{ state = "Done"; start_date = "2026-01-01T10:00:00Z"; execution_time = 200; children = @(@{ process = @{ layout = $layout }; state = "Done"; steps = @($st) }) }
          @{ state = "Warning"; start_date = "2026-01-01T10:00:00.250Z"; execution_time = 500 }
          @{ state = "Done"; start_date = "2026-01-01T10:00:00.650Z"; execution_time = 50 }
        ) }
      }
      "https://designer.invalid/api/v1/module/$tx" { JStr @{ processors = @(@{ info = @{ id = $tx; display_text = "HTTP Request" } }) } }
      "https://client.invalid/api/v1/project/c1/dataquery" { JStr @{ result = @(@{ _project = "c1"; module_id = "mod"; addin_id = "test"
        items = @(@{ name = "Muster"; type = $script:queryTyp; module = "Test"; condition_fields = @(@{ name = "ID" },@{ name = "NR" }) }) }) } }
      default { throw "Unerwartete Route" }
    }
  }
  function Invoke-WebRequest {
    param($Uri,$Method,$Headers,$Body,$MaximumRedirection,$MaximumRetryCount,$ConnectionTimeoutSeconds,$OperationTimeoutSeconds,$ContentType,$ErrorAction)
    if ($Uri -eq "https://client.invalid/api/v1/project/c1/dataquery/mod/test/execute" -and $Method -ceq "POST") {
      if ((JObj $Body).condition_fields.Count -ne 2) { throw "Bedingungen" }
      return @{ RawContentStream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes('{"result":{"rows":[{"inhalt":"PRIVAT"}]}}')) }
    }
    $script:sendungen++
    $script:zielUri = $Uri; $script:verb = $Method
    $script:sicher = ($MaximumRedirection -eq 0 -and $MaximumRetryCount -eq 0 -and $OperationTimeoutSeconds -eq 20)
    if ($Method -eq "PUT") {
      $script:mime = $Body.Headers.ContentType.ToString()
      $script:wire = [Text.Encoding]::ASCII.GetString($Body.ReadAsByteArrayAsync().GetAwaiter().GetResult())
    }
    if ($script:timeoutTest) { throw "Timeout PRIVAT" }
    if ($script:abgelehnt) { throw [Net.Http.HttpRequestException]::new("401 PRIVAT") }
    $json = JStr @{ transaction_id = $tx; antwort = "PRIVAT"; file_count = 1; state = "done"; executed_processors = 0 }
    @{ StatusCode = 200; RawContentStream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes($json)) }
  }
  function Vorschau { & $HANDLER.blp_start_process ([pscustomobject]@{ prozess = "Probe"; datei = "privat.pdf" }) }
  function Freigeben($vor) { & $HANDLER.blp_start_process ([pscustomobject]@{ prozess = "Probe"; datei = "privat.pdf"; freigabe = $vor.freigabe }) }

  $dienstStand = & $HANDLER.blp_published ([pscustomobject]@{ pruefen = $false; prozessdienst = $true })
  Check ($dienstStand.prozessdienstProjekte.Count -eq 2 -and $dienstStand.projekte[0].id -eq "c1") "Dienstkennungen getrennt"
  function Speicherstaende { [pscustomobject]@{ art = "Prozess"; name = "Muster"; geaendert = "2026-03-01T10:00:00Z" } }
  $dienstStand = & $HANDLER.blp_published ([pscustomobject]@{})
  Check ($dienstStand.verglichenesProjekt -eq "c1" -and $dienstStand.nachVeroeffentlichungGespeichert -eq 1) "Kein Vergleich gegen neueres fremdes Projekt"
  $stand = & $HANDLER.blp_process_status ([pscustomobject]@{ prozess = "Probe"; auswahl = "A;B" })
  Check ($stand.auswahlPasst -and $stand.client.kacheln[0].windowsPlatzhalter -and -not $stand.versionGleich) "Version und Client-Auswahl"
  Check ((JStr $stand) -notmatch "PRIVAT") "Keine Feldwerte"
  $K.processProjectId = "anderes"
  Gesperrt { ProzessStand "Probe" } "Projekt-ID"
  $K.processProjectId = "p1"
  Gesperrt { ProzessStand "Prob" } "fehlt"
  Gesperrt { ClientAuswahl ([pscustomobject]@{ auswahl = "A;X" }) } "Auswahl"
  foreach ($name in "../test.pdf","C:\test.pdf","a.pdf:ads","con.pdf","\\server\test.pdf","test.xml","") { Gesperrt { StartPdf $name } "Dateinamen" }
  Gesperrt { StartPdf "fehlt.pdf" } "lokale Datei"
  [IO.File]::WriteAllText("$eingang/privat.pdf", "X" * 100)
  Gesperrt { Vorschau } "PDF-Kopf"
  [IO.File]::WriteAllText("$eingang/privat.pdf", "%PDF-1.4`nkein Objekt`nstartxref`n9`n%%EOF")
  Gesperrt { Vorschau } "Querverweis"
  TestPdf "privat.pdf" 1
  $UMGEBUNG_NAME = "anders"; Gesperrt { Vorschau } "nur in test"; $UMGEBUNG_NAME = "test"
  $AENDERN_ERLAUBT = $false; Gesperrt { Vorschau } "gesperrt"; $AENDERN_ERLAUBT = $true
  Gesperrt { StartPlan ([pscustomobject]@{ prozess = "Probe"; user = "X" }) } "Unerlaubter"
  $vor = Vorschau
  Check ($vor.vorschau.datei.sha256 -ceq (Get-FileHash "$eingang/privat.pdf").Hash -and $vor.vorschau.blpBenutzer -eq "Offline") "Pruefsumme, Konto"
  TestPdf "privat.pdf" 2
  Gesperrt { Freigeben $vor } "geaendert"
  $vor = Vorschau; $script:vNr = "2.0"; Gesperrt { Freigeben $vor } "geaendert"
  $vor = Vorschau; $script:anzeigename = "Andere"; Gesperrt { Freigeben $vor } "geaendert"
  $vor = Vorschau; $script:Token = "andere-Sitzung"; Gesperrt { Freigeben $vor } "geaendert"
  $vor = Vorschau; $script:Pending[$vor.freigabe].ablauf = 0; Gesperrt { Freigeben $vor } "abgelaufen"
  $vor = Vorschau; $parallel = Vorschau
  Check ($script:sendungen -eq 0) "Kein Versand vor Freigabe"
  $erg = Freigeben $vor
  Check ($script:zielUri -ceq "https://process.invalid/api/v1/process/p1/proc/start" -and $script:verb -eq "PUT" -and $script:sicher) "Gesicherter PUT"
  Check ($script:mime -like "multipart/form-data*boundary=*" -and $script:wire.Contains([IO.File]::ReadAllText("$eingang/privat.pdf")) -and
    $script:wire -match 'name="?file' -and $script:wire -match 'filename="?test.pdf' -and $script:wire -notmatch "privat|container") "Binaer, genaues Formular"
  Check ($erg.ergebnis.bericht -eq $tx -and (JStr $erg) -notmatch "PRIVAT") "Transaktion ohne Container"
  $zaehler = $erg.ergebnis.startantwort
  Check ($zaehler.dateien -eq 1 -and $zaehler.prozessStatus -ceq "Done" -and $zaehler.ausgefuehrteBausteine -eq 0) "Dateizahl, Status und Nullwert aus Startantwort"
  $nichts = StartRueckmeldung ([pscustomobject]@{ file_count = -1; executed_processors = "PRIVAT"; state = "PRIVAT"; files = @("PRIVAT") })
  Check ($nichts.Count -eq 0) "Keine Fremdtexte oder ungueltigen Zaehler"
  $code = StartRueckmeldung ([pscustomobject]@{ state = 9; file_count = 0 })
  Check ($code.prozessStatusCode -eq 9 -and -not $code.Contains("prozessStatus") -and $code.dateien -eq 0) "Numerischer Status ohne Interpretation"
  Gesperrt { Freigeben $vor } "benutzt"
  Gesperrt { Freigeben $parallel } "reserviert"
  Gesperrt { StartSperren (Get-ChildItem "$fixture/start-sperren/*.sent")[0].FullName } "reserviert"
  TestPdf "privat.pdf" 3
  $script:timeoutTest = $true
  $erg = Freigeben (Vorschau)
  Check ($erg.ergebnis.status -eq "unklar" -and $script:sendungen -eq 2) "Timeout ohne Wiederholung"
  Gesperrt { Vorschau } "reserviert"
  $script:timeoutTest = $false
  $ohne = [pscustomobject]@{ prozess = "Probe" }
  $alt = & $HANDLER.blp_start_process $ohne
  $null = & $HANDLER.blp_start_process ([pscustomobject]@{ prozess = "Probe"; freigabe = $alt.freigabe })
  Check ($script:verb -ceq "POST" -and $script:sendungen -eq 3) "Start ohne Datei"
  Check ((Get-Content "$fixture/protokoll-*.jsonl" -Raw) -notmatch "privat|%PDF|synthetisch|login.invalid") "Minimiertes Protokoll"
  $script:abgelehnt = $true
  TestPdf "privat.pdf" 4
  $erg = Freigeben (Vorschau)
  Check ($script:sendungen -eq 4 -and $erg.ergebnis.status -eq "unklar" -and (JStr $erg) -notmatch "PRIVAT") "Abweisung ohne weitere Sendung oder Rohfehler"
  TestPdf "anders.pdf" 4
  Gesperrt { & $HANDLER.blp_start_process ([pscustomobject]@{ prozess = "Probe"; datei = "anders.pdf" }) } "reserviert"
  $leerId = "10101010-2222-4444-9999-000000000002"
  $keinBericht = & $HANDLER.blp_reports ([pscustomobject]@{ bericht = $leerId })
  Check ($keinBericht.verfuegbar -eq $false -and -not $keinBericht.Contains("status")) "Leere Einzelantwort ohne Endstatus"
  $gemischt = & $HANDLER.blp_report_timeline ([pscustomobject]@{ berichte = @($leerId,$tx) })
  Check ($gemischt.ohneBericht -eq 1 -and $gemischt.anzahl -eq 5 -and $gemischt.berichte[1].nr -eq 1 -and $gemischt.hinweis -match "offen") "Fehlender Bericht neben vorliegendem Bericht"
  Gesperrt { & $HANDLER.blp_report_timeline ([pscustomobject]@{berichte = @("10101010-2222-4444-9999-000000000003")}) } "Falsche Berichts-ID"
  Gesperrt { & $HANDLER.blp_report_timeline ([pscustomobject]@{berichte = @("10101010-2222-4444-9999-000000000004")}) } "Anfrage abgelehnt"
  $zeit = & $HANDLER.blp_report_timeline ([pscustomobject]@{ berichte = @($tx) })
  Check ($zeit.anzahl -eq 5 -and $zeit.warnungen -eq 1 -and $zeit.httpZeiten[0].ms -eq 101) "HTTP und Warnungen im Enkel"
  Check ($zeit.laeufe[3].pauseMs -eq 50 -and $zeit.laeufe[4].pauseMs -eq -100 -and $zeit.laeufe[2].elternNr -eq 2) "Pausen je Ebene"
  Check ((JStr $zeit) -notmatch "PRIVAT") "Zeitdaten ohne Nutzdaten"
  Gesperrt { & $HANDLER.blp_report_timeline ([pscustomobject]@{ berichte = @("x") }) } "Transaktions-ID"
  # Alte Starts auf frueheren Seiten, UTC-Zeit und exakte Fenstergrenzen.
  function BerichtSeite([int]$n) {
    $r = @(if ($script:vieleSeiten) {
      if ($n -le 61) { @{ start_date = "2026-01-01T12:55:00Z"; execution_time = 1440000 } }
    } else {
      switch ($n) {
        1 { @{ start_date = "2026-01-01T12:55:00Z"; execution_time = 1440000; transaction_id = $tx }
            @{ start_date = "2026-01-01T12:58:00Z"; end_date = "2026-01-01T13:30:00Z" } }
        2 { @{ start_date = "2026-01-01T13:15:00Z"; end_date = "2026-01-01T13:15:00Z"; execution_time = 900000 }
            @{ start_date = "2026-01-01T13:16:00Z" } }
        3 { @{ start_date = "2026-01-01T13:20:00Z"; execution_time = 0 } }
      }
    })
    foreach ($x in $r) { $x.state = "Done"; $x.process = @{ name = "Dialog" } }
    @{ berichte = $r; pages = 3 }
  }
  $suche = [pscustomobject]@{ seit = "2026-01-01T13:15:00Z"; bis = "2026-01-01T13:19:00Z"; alle = $true }
  $liste = & $HANDLER.blp_reports $suche
  Check ($liste.anzahl -eq 2 -and $liste.zeitbezug -eq "start" -and (JStr $liste) -notmatch $tx) "Startzeit bleibt Standard"
  $suche | Add-Member -NotePropertyName zeitbezug -NotePropertyValue "ende"
  $liste = & $HANDLER.blp_reports $suche
  Check ($liste.anzahl -eq 2 -and $liste.ohneEndzeit -eq 1 -and $liste.laeufe[0] -match " bis .*$tx" -and -not $liste.gekuerzt) "Dialogende nach langer Wartezeit und explizite Endzeit"
  $suche.zeitbezug = "ueberlappung"
  Check ((& $HANDLER.blp_reports $suche).anzahl -eq 3) "Laeuft ueber beide Grenzen hinweg"
  $script:vieleSeiten = $true
  $liste = & $HANDLER.blp_reports $suche
  Check ($liste.anzahl -eq 60 -and $liste.gekuerzt -and $liste.hinweis -match "Aeltere") "Begrenzte Rueckschau"
  # Ab 0.16.0: Filter im Berichtsdienst. Synthetischer Dienst mit 25 je Seite, der die Filterausdruecke mitschreibt.
  $script:filter = [Collections.Generic.List[string]]::new(); $script:menge = 30
  $script:Prozessliste = @([pscustomobject]@{ name = "Muster-KI" }, [pscustomobject]@{ name = 'Muster "B"' }, [pscustomobject]@{ name = "Anderes" })
  function BerichtSeite([int]$n, [string]$filter = "*") {
    if ($script:filterKaputt) { throw "GET x -> HTTP 500 Unexpected token" }
    $script:filter.Add($filter)
    $ist = if ($filter -match 'State in') { 1 } else { $script:menge }
    $von = ($n - 1) * 25; $r = @(for ($i = $von; $i -lt [Math]::Min($ist, $von + 25); $i++) {
      @{ transaction_id = "10101010-2222-4444-9999-{0:D12}" -f ($(if ($filter -match "State in") { 9000 } else { 1000 }) + $i); start_date = ([DateTimeOffset]"2026-01-01T10:00:00Z").AddSeconds($i).ToString("o"); execution_time = 5000
        state = $(if ($filter -match 'State in') { "Error" } else { "Done" }); process = @{ name = "Muster-KI" } } })
    @{ berichte = $r; pages = 99; anzahl = $ist }
  }
  $u = [pscustomobject]@{ seit = "2026-01-01T10:00:00Z"; bis = "2026-01-02T10:00:00Z"; prozess = "muster"; mindestMs = 1000 }
  $liste = & $HANDLER.blp_reports $u
  Check ($liste.anzahl -eq 30 -and $liste.gesamtImFilter -eq 30 -and -not $liste.gekuerzt -and $script:filter.Count -eq 2) "Filter: zwei Seiten, vollstaendig"
  Check ($script:filter[0] -ceq 'CreateDate >= "2026-01-01T09:59:59.000Z" AND CreateDate <= "2026-01-02T10:00:01.000Z" AND Process in ("muster", "Muster \"B\"", "Muster-KI") AND ExecutionTime >= 1000') "Filterausdruck: $($script:filter[0])"
  $script:menge = 1600; $script:filter.Clear()
  $liste = & $HANDLER.blp_reports $u
  Check ($liste.gekuerzt -and $liste.anzahl -eq 1500 -and $liste.gesamtImFilter -eq 1600 -and $liste.hinweis -match "1500 Laeufe von 1600") "Kuerzung wird genannt"
  Check ($liste.auffaelligAnzahl -eq 1 -and $liste.hinweis -match "ganzen Zeitraum") "Fehler trotz Kuerzung im ganzen Zeitraum"
  $script:filterKaputt = $true
  Gesperrt { & $HANDLER.blp_reports $u } "HTTP 500"
  $script:filterKaputt = $false
  Gesperrt { & $HANDLER.blp_reports ([pscustomobject]@{ status = @("Kaputt") }) } "unbekannt"
  Gesperrt { & $HANDLER.blp_reports ([pscustomobject]@{ mindestMs = -1 }) } "mindestMs"
  Gesperrt { & $HANDLER.blp_reports ([pscustomobject]@{ volltext = $true }) } "volltext"
  Gesperrt { & $HANDLER.blp_reports ([pscustomobject]@{ antwort = $true }) } "nur mit ki"
  # KI-Lauf: Anfrage erscheint zuerst als Rueckgabe eines anderen Schritts, die Antwort doppelt.
  $anfrage = '{"model":"modell-x","messages":[{"role":"user","content":"INHALT"}],"max_tokens":500,"reasoning_effort":"low"}'
  $antwort = '{"choices":[{"finish_reason":"length","message":{"content":"ANTWORTTEXT","reasoning":"abc"}}],"model":"modell-x","usage":{"prompt_tokens":10,"completion_tokens":500,"completion_tokens_details":{"reasoning_tokens":123}}}'
  function BerichtLesen([string]$id) {
    $http = @{ level = "Message"; text = "Send message with raw body: '{0}...'"; args = @($anfrage) }
    JObj (JStr @{ transaction_id = $id; state = "Done"; start_date = "2026-01-01T10:00:00Z"; process = @{ name = "Muster-KI" }
      steps = @(
        @{ state = "Done"; messages = @(@{ level = "Message"; text = "Use parameter: '{0}' with value: '{1}'"; args = @("parameters", '{"objId":"4711"}') }
            @{ level = "Message"; text = "Function returned '{0}'"; args = @($anfrage) }
            @{ level = "Message"; text = "Use parameter: '{0}' with value: '{1}'"; args = @("x_password", "GANZGEHEIM") }) }
        @{ state = "Done"; processor_execution_time = 4200; messages = @($http, @{ level = "Message"; text = $antwort }, @{ level = "Message"; text = $antwort }, @{ level = "Message"; text = "status code: {0}"; args = @("200") }
            @{ level = "Message"; text = "Authorization: Bearer abcdefghijklmnop1234567890" }) })
      children = @(@{ transaction_id = $id; state = "Error"; start_date = "2026-01-01T10:01:00Z"; process = @{ name = "Kind" }; steps = @(
        @{ state = "Error"; messages = @(@{ level = "Message"; text = 'Run {"objId":"SP4712W1"}' }, $http, @{ level = "Error"; text = "Timeout nach {0}{1}"; args = @("{1}", "s") }) }) }) })
  }
  $ki = & $HANDLER.blp_reports ([pscustomobject]@{ bericht = $tx; ki = $true })
  $k1 = $ki.aufrufe[0]; $k2 = $ki.aufrufe[1]
  Check ($ki.aufrufe.Count -eq 2 -and $k1.objId -eq "4711" -and $k1.schritt -eq 2 -and $k1.finish_reason -eq "length" -and $k1.completion_tokens -eq 500 -and $k1.reasoning_tokens -eq 123 -and $k1.maxTokens -eq 500 -and $k1.ms -eq 4200 -and $k1.httpStatus -eq 200) "KI-Aufruf mit Token und Dauer"
  Check ($k2.objId -eq "SP4712W1" -and $k2.ohneAntwort -and $k2.fehler -eq "Timeout nach {1}s") "KI-Aufruf ohne Antwort im Kind-Lauf, Platzhalter einmal ersetzt"
  Check ((JStr $ki) -notmatch "ANTWORTTEXT|INHALT" -and $ki.zusammenfassung.finish_reason -eq "length=1 ohne=1") "KI ohne Inhalte"
  $ki = & $HANDLER.blp_reports ([pscustomobject]@{ bericht = $tx; ki = $true; objekt = "4712"; antwort = $true })
  Check ($ki.aufrufe.Count -eq 1 -and $ki.aufrufe[0].objId -eq "SP4712W1") "KI nach Objekt"
  Check ((& $HANDLER.blp_reports ([pscustomobject]@{ bericht = $tx; ki = $true; objekt = "471" })).aufrufe.Count -eq 0) "Objekt nicht als Teil einer Zahl"
  $script:menge = 30
  $ki = & $HANDLER.blp_reports ([pscustomobject]@{ seit = "2026-01-01T10:00:00Z"; bis = "2026-01-02T10:00:00Z"; ki = $true; max = 2; antwort = $true })
  Check ($ki.gelesen -eq 2 -and $ki.passendeLaeufe -eq 30 -and $ki.gekuerzt -and $ki.aufrufe[0].antwort -eq "ANTWORTTEXT" -and $ki.mindestMs -eq 1000) "KI ueber Zeitraum, juengste zuerst gewaehlt"
  Check ((KiAntwort '{"choices":[{"finish_reason":"stop","message":{"content":"abgeschn').finish_reason -eq "stop") "Unvollstaendige Antwort"
  $voll = & $HANDLER.blp_reports ([pscustomobject]@{ bericht = $tx; volltext = $true })
  $dateiText = Get-Content -LiteralPath $voll.volltext.datei -Raw
  Check ($voll.volltext.datei.StartsWith((Join-Path $fixture "berichte")) -and $voll.volltext.meldungen -eq 11 -and $dateiText.Contains("ANTWORTTEXT") -and $dateiText.Contains("Timeout nach {1}s")) "Volltextdatei"
  Check ($dateiText -notmatch "GANZGEHEIM|abcdefghijklmnop") "Volltextdatei ohne Geheimnisse"
  $suche | Add-Member -Force -NotePropertyName prozess -NotePropertyValue $null
  $suche.zeitbezug = "anders"
  Gesperrt { & $HANDLER.blp_reports $suche } "zeitbezug"
  $suche.zeitbezug = "ende"; $suche.bis = "2026-01-01T13:00:00Z"
  Gesperrt { & $HANDLER.blp_reports $suche } "bis liegt vor"
  $ab = [pscustomobject]@{ abfrage = "Muster"; bedingungen = @{ ID = "A"; NR = "1" } }
  $script:queryTyp = "reader"
  $anz = & $HANDLER.blp_dataquery_count $ab
  Check ($anz.anzahl -eq 1 -and $anz.bedingungen -eq 2 -and (JStr $anz) -notmatch "PRIVAT") "Nur Zeilenzahl"
  $script:queryTyp = "writer"; Gesperrt { & $HANDLER.blp_dataquery_count $ab } "Reader"; $script:queryTyp = "reader"
  $ab.bedingungen.NR = "*"; Gesperrt { & $HANDLER.blp_dataquery_count $ab } "Platzhalter"
  $ab.bedingungen.Remove("NR"); Gesperrt { & $HANDLER.blp_dataquery_count $ab } "Bedingungsfelder"
  $ab.abfrage = "X"; Gesperrt { & $HANDLER.blp_dataquery_count $ab } "testReaders"
  . (Join-Path $PSScriptRoot "test-kachel.ps1")
  . (Join-Path $PSScriptRoot "test-dialog.ps1")
  Write-Host "Diensttests $script:anzahlTests ok"
} finally {
  $wurzel = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
  $ziel = [IO.Path]::GetFullPath($fixture)
  if ([IO.Path]::GetDirectoryName($ziel) -eq $wurzel.TrimEnd('\','/') -and [IO.Path]::GetFileName($ziel).StartsWith("blp-offline-")) {
    Remove-Item -LiteralPath $ziel -Recurse -Force
  }
}
