# Eingebunden am Ende von test-dienste.ps1. Nur die dort erzeugte isolierte Umgebung verwenden.
if (-not $fixture -or $DATEN -cne $fixture -or $CLIENT -cne "https://client.invalid") { throw "test-dienste.ps1 ausfuehren." }
$script:kTest = @{
  gruppe = ""; dateiId = ""; code = "ok"; posts = @(); ok = $true
  projekt = @{ _id = "c1"; name = "Demo"; _version = "11.0"; last_update = "2026-03-01T10:00:00Z" }
  cfg = @{ ProcessType = 0; AllowDragAndDrop = $true; Selection = "A;B"; Fields = @(); SessionFields = @() }
  aus = @{ name = "B"; process = "Probe"; fields = @(@{ name = "Typ"; value = "INTERN" }) }
  kachel = @{ tile_id = "k1"; name = "Aktion"; display_text = "Testkachel"; module_id = "ae87224e-0e85-4047-9ca2-1862c7e15944"
    tile_action_id = "1772551c-839a-4338-afa5-df1c934006c0"; condition = ""; options = @{
      allow_drag_and_drop = $true; run_on_server = $false; is_visible = $true; auto_execute = $false
    } }
}
function Blp-Get([string] $Url) {
  $t = $script:kTest
  switch -Exact ($Url) {
    "https://login.invalid/api/v2/auth/info" { JStr @{ user_display_name = $script:anzeigename } }
    "https://designer.invalid/api/v1/project" { '{"projects":[{"_id":"d1","name":"Demo"}]}' }
    "https://designer.invalid/api/v1/project/d1/processengine" { '{"client_processes":[{"processes":[{"name":"Probe","_id":"p","_version":"2.0"}]}]}' }
    "https://process.invalid/api/v1/process" { JStr @{ projects = @(@{ id = "p1"; name = "Demo"; processes = @(@{ name = "Probe"; id = "proc"; version = $script:vNr }) }) } }
    "https://client.invalid/api/v1/project" { JStr @{ projects = @($t.projekt) } }
    "https://client.invalid/api/v1/project/c1/client/selection" { JStr @{ selections = @(@{ name = "A"; childs = @($t.aus) }) } }
    "https://client.invalid/api/v1/project/c1/client/sidebar/tab" {
      $t.kachel.parameters = @{ "Module.Core.Action.ProcessStarter.Config" = $t.cfg }
      $tiles = @($t.kachel); if ($t.doppelt) { $tiles += $t.kachel }
      JStr @{ tabs = @(@{ _id = "tab"; _project = "c1"; name = "Tab"; type = 0; tiles = $tiles }) }
    }
    default { $t.ok = $false; throw "Unerwartete Leseroute" }
  }
}
function Invoke-WebRequest {
  param($Uri,$Method,$Headers,$Body,$MaximumRedirection,$MaximumRetryCount,$ConnectionTimeoutSeconds,$OperationTimeoutSeconds,$ContentType,$ErrorAction,$SkipHttpErrorCheck)
  $t = $script:kTest; $t.posts += $Uri
  if ($Method -cne "POST" -or $MaximumRedirection -ne 0 -or $MaximumRetryCount -ne 0 -or
      $OperationTimeoutSeconds -ne 20 -or $ConnectionTimeoutSeconds -ne 20 -or -not $SkipHttpErrorCheck) { $t.ok = $false }
  $http = 200
  if ($Uri -cmatch '^https://client\.invalid/api/v1/cache/([a-f0-9-]{36})$') {
    $t.gruppe = $Matches[1]
    $part = @($Body)[0]; $t.dateiId = $part.Headers.ContentDisposition.Name.Trim('"')
    $bytes = $part.ReadAsByteArrayAsync().GetAwaiter().GetResult()
    if (@($Body).Count -ne 1 -or $t.dateiId -cnotmatch '^[a-f0-9-]{36}$' -or $t.dateiId -eq $t.gruppe -or
        $part.Headers.ContentDisposition.FileName.Trim('"') -cne "test.pdf" -or $part.Headers.ContentType.MediaType -ne "application/pdf" -or
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -ne (Get-FileHash "$eingang/kachel.pdf").Hash) { $t.ok = $false }
    $antwort = @{ result = @{ ($t.dateiId) = "OK" } }
    switch ($t.code) {
      cacheTimeout { throw "PRIVAT" }
      cache401 { $http = 401 }
      cache302 { $http = 302 }
      cacheFalsch { $antwort.result = @{ falsch = "OK" } }
      cacheExtra { $antwort.result.x = "OK" }
      cacheNein { $antwort.result[$t.dateiId] = "PRIVAT" }
    }
  } elseif ($Uri -ceq "https://client.invalid/api/v2/project/c1/client/sidebar/tab/tab/action/k1") {
    $c = (JObj $Body).container; $obj = $c.objects[0]
    if ($ContentType -notlike "application/json*" -or $Body -match "Username|kachel.pdf|PRIVAT|INTERN|%PDF|/start" -or
        $c.objects.Count -ne 1 -or $obj.id -cne $t.dateiId -or $obj.attributes.cache_group -cne $t.gruppe -or
        $obj.type -ne 1 -or $obj.name -cne "test.pdf" -or (JStr $c.owner) -cne "{}" -or (JStr $c.data_fields) -cne '{"ActionValue":[""]}') { $t.ok = $false }
    $antwort = @{ message = "PRIVAT"; state = 3; container = $c; command = @{ type = 7; client = @(
      @{ type = 0; project = "Demo"; dialog_client = @{ selection = @("A","B"); data_fields = @{ a = "PRIVAT" } } }
    ) } }
    switch ($t.code) {
      timeout { throw "PRIVAT" }
      fehler { $http = 500 }
      leer { $antwort = @{} }
      fremd { $obj.attributes.cache_group = "PRIVAT" }
      falscheWahl { $antwort.command.client[0].dialog_client.selection = @("Fremd") }
      weiter { $antwort.command = @{ type = 4; browser = @("PRIVAT") } }
      error { $antwort.state = 5 }
      nurStatus { $antwort = @{ state = "Done"; message = "PRIVAT" } }
      falscheId { $obj.id = "PRIVAT" }
      direkt { $antwort.command.client[0].dialog_client.process = "PRIVAT" }
    }
  } else { $t.ok = $false; throw "Unerwartete Senderoute" }
  @{ StatusCode = $http; RawContentStream = [IO.MemoryStream]::new([Text.Encoding]::UTF8.GetBytes((JStr $antwort))) }
}
function KachelTestAufruf($vor) {
  $eingabe = @{ tabId = "tab"; kachelId = "k1"; datei = "kachel.pdf" }
  if ($vor) { $eingabe.freigabe = $vor.freigabe }
  & $HANDLER.blp_start_tile ([pscustomobject]$eingabe)
}

TestPdf "kachel.pdf" 100
$script:anzeigename = "Offline"; $script:vNr = "2.0"
$optTest = $kTest.kachel.options
$tVor = KachelTestAufruf
Check ($tVor.vorschau.anzeige -ceq "Testkachel" -and $tVor.vorschau.auswahl -ceq "A;B" -and
  $tVor.vorschau.blpBenutzer -ceq "Offline" -and $tVor.vorschau.versionVeroeffentlicht -ceq "2.0" -and
  $tVor.vorschau.projektVersion -eq "11.0" -and $tVor.vorschau.datei.sha256 -ceq (Get-FileHash "$eingang/kachel.pdf").Hash -and
  (JStr $tVor) -notmatch "PRIVAT|INTERN") "Kachelvorschau, Version und Dateibindung"
$sicht = ClientAuswahl ([pscustomobject]@{auswahl="A;B"})
Check ($null -eq $sicht.eingeschlossen -and $sicht.kacheln[0].tabId -eq "tab") "Fehlendes include ist keine Rollenaussage"
$UMGEBUNG_NAME = "anders"; Gesperrt { KachelTestAufruf } "nur in test"; $UMGEBUNG_NAME = "test"
$K.aendernErlaubt = $false; Gesperrt { KachelTestAufruf } "allowChanges"; $K.aendernErlaubt = $true
Gesperrt { KachelPlan ([pscustomobject]@{ benutzer = "X" }) } "Unerlaubter"
Gesperrt { KachelPlan ([pscustomobject]@{ container = @{} }) } "Unerlaubter"
$optTest.run_on_server = $true; Gesperrt { KachelTestAufruf } "clientseitige"; $optTest.run_on_server = $false
$optTest.auto_execute = $true; Gesperrt { KachelTestAufruf } "clientseitige"; $optTest.auto_execute = $false
$optTest.allow_drag_and_drop = $false; Gesperrt { KachelTestAufruf } "clientseitige"; $optTest.allow_drag_and_drop = $true
$kTest.doppelt = $true; Gesperrt { KachelTestAufruf } "mehrdeutig"; $kTest.doppelt = $false
$kTest.cfg.ServiceAddress = "fremd"; Gesperrt { KachelTestAufruf } "Umleitung"; $kTest.cfg.ServiceAddress = ""
$kTest.cfg.Fields = @("x"); Gesperrt { KachelTestAufruf } "Zusatzfelder"; $kTest.cfg.Fields = @()
$kTest.aus.fields[0].name = "DAT.Username"; Gesperrt { KachelTestAufruf } "Benutzerfelder"; $kTest.aus.fields[0].name = "Typ"
$kTest.projekt.name = "X"; Gesperrt { KachelTestAufruf } "verschiedene Namen"; $kTest.projekt.name = "Demo"
$script:vNr = "3.0"; Gesperrt { KachelTestAufruf } "Version"; $script:vNr = "2.0"
TestPdf "kachel.pdf" 101; Gesperrt { KachelTestAufruf $tVor } "geaendert"
$tVor = KachelTestAufruf
Check ($tVor.vorschau.pruefwert -cmatch '^[A-F0-9]{64}$' -and $tVor.vorschau.pruefwert -ceq (KachelTestAufruf).vorschau.pruefwert) "Stabiler Pruefwert"
$kTest.aus.fields[0].value = "neu"; Gesperrt { KachelTestAufruf $tVor } "geaendert"
Check ($tVor.vorschau.pruefwert -cne (KachelTestAufruf).vorschau.pruefwert) "Auswahlfelder beeinflussen Pruefwert"
$tVor = KachelTestAufruf; $kTest.projekt._version = "11.1"; Gesperrt { KachelTestAufruf $tVor } "geaendert"
$tVor = KachelTestAufruf; $kTest.cfg.ShowMessageBoxes = $true; Gesperrt { KachelTestAufruf $tVor } "geaendert"
$tVor = KachelTestAufruf; $script:Token = "synthetisch"; Gesperrt { KachelTestAufruf $tVor } "geaendert"
$tVor = KachelTestAufruf; $script:anzeigename = "Anderes Konto"; Gesperrt { KachelTestAufruf $tVor } "geaendert"
$tVor = KachelTestAufruf; $script:Pending[$tVor.freigabe].ablauf = 0; Gesperrt { KachelTestAufruf $tVor } "abgelaufen"
Check ($kTest.posts.Count -eq 0) "Kein Upload vor wirksamer Zustimmung"
$nr = 110
foreach ($fall in "ok","cacheTimeout","cache401","cache302","cacheFalsch","cacheExtra","cacheNein","timeout","fehler","leer","fremd","falscheWahl","weiter","error","nurStatus","falscheId","direkt") {
  $nr++; TestPdf "kachel.pdf" $nr
  $kTest.posts = @(); $kTest.code = $fall
  $tVor = KachelTestAufruf; $gleichzeitig = KachelTestAufruf
  $rTest = (KachelTestAufruf $tVor).ergebnis
  $ka = $rTest.kachelantwort
  Check ($kTest.ok -and -not $rTest.dialogAusgefuehrt -and (JStr $rTest) -notmatch "PRIVAT|$($kTest.gruppe)|$($kTest.dateiId)") "Kachel $fall nur sichere Antwort und erlaubte Routen"
  if ($fall.StartsWith("cache")) {
    Check ($kTest.posts.Count -eq 1 -and -not $rTest.cacheBestaetigt -and -not $rTest.aktionVersucht) "Keine Kachel nach $fall"
  } else {
    Check ($kTest.posts.Count -eq 2 -and $rTest.cacheBestaetigt -and $rTest.aktionVersucht) "Genau zwei POSTs bei $fall"
  }
  switch ($fall) {
    ok { Check ($ka.dialogAngefordert -and $ka.auswahlPasst -and $ka.projektPasst -and $ka.dateiverweisPasst -and $ka.zustandsCode -eq 3) "Passender Dialogbefehl und Dateiverweis" }
    fremd { Check ($ka.dateiverweisPasst -eq $false) "Falsche Gruppe" }
    falscheWahl { Check ($ka.auswahlPasst -eq $false) "Falsche Auswahl" }
    weiter { Check (-not $ka.dialogAngefordert) "Kein Browserbefehl" }
    error { Check ($ka.fehlerGemeldet) "Fehler der Kachel" }
    nurStatus { Check (-not $ka.dialogAngefordert -and $null -eq $ka.dateiverweisPasst -and $ka.zustand -eq "Done") "Done allein belegt keinen Dialog" }
    falscheId { Check ($ka.dateiverweisPasst -eq $false) "Falsche Datei-ID" }
    direkt { Check ($ka.direkterProzess -and $ka.auswahlPasst -eq $false) "Prozess uebersteuert die Auswahl" }
    { $_ -in "timeout","fehler","leer" } { Check ($rTest.status -match "unklar" -and -not $ka) "Keine Bestätigung bei $fall" }
  }
  Gesperrt { KachelTestAufruf $tVor } "benutzt"
  Gesperrt { KachelTestAufruf $gleichzeitig } "reserviert"
}
TestPdf "umbenannt.pdf" $nr
Gesperrt { KachelPlan ([pscustomobject]@{ tabId="tab"; kachelId="k1"; datei="umbenannt.pdf" }) } "reserviert"
Check ((Get-Content "$fixture/protokoll-*.jsonl" -Raw) -notmatch "kachel.pdf|INTERN|PRIVAT|$($kTest.gruppe)|$($kTest.dateiId)") "Minimiertes Kachelaudit"
