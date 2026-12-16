# BLP 6 Webclient, Drop auf einen clientseitigen Core-Prozessstarter.
# Nur Cache und Kachelantwort. Kein Dialogclient, kein Prozessaufruf und keine Befehlsausfuehrung.
function KachelZiel($a) {
  $tabId = DienstId $a.tabId
  $tileId = DienstId $a.kachelId
  $j = DienstJson "$CLIENT/api/v1/project"
  $p = ClientProjekt $(if ($j.projects) { $j.projects } else { $j })
  if (-not "$($p._version)".Trim() -or -not $p.last_update) { throw "Veroeffentlichungsstand fehlt." }
  $basis = "$CLIENT/api/v1/project/$($p._id)/client"
  $tabs = DienstJson "$basis/sidebar/tab"
  $liste = if ($tabs.tabs) { $tabs.tabs } elseif ($tabs -is [array]) { $tabs } else { $tabs.action_tabs }
  $treffer = @(L $liste | Where-Object { $_._id -ceq $tabId })
  if ($treffer.Count -ne 1 -or $treffer[0]._project -cne $p._id -or -not (KachelTyp $treffer[0].type 0 "Action")) {
    throw "Kein eindeutiger Aktionstab im veroeffentlichten Client-Projekt."
  }
  $tab = $treffer[0]
  $treffer = @(L $tab.tiles | Where-Object { $_.tile_id -ceq $tileId })
  if ($treffer.Count -ne 1) { throw "Kachel fehlt oder ist mehrdeutig. tile_id des Tabs angeben." }
  $tile = $treffer[0]; $opt = $tile.options
  # tile_action_id identifiziert den Baustein. In die URL gehoert allein die konkrete tile_id.
  if ($tile.module_id -ne "ae87224e-0e85-4047-9ca2-1862c7e15944" -or
      $tile.tile_action_id -ne "1772551c-839a-4338-afa5-df1c934006c0" -or $tile.condition -or
      $opt.run_on_server -isnot [bool] -or $opt.run_on_server -or
      $opt.auto_execute -isnot [bool] -or $opt.auto_execute -or
      $opt.is_visible -isnot [bool] -or -not $opt.is_visible -or
      $opt.allow_drag_and_drop -isnot [bool] -or -not $opt.allow_drag_and_drop) {
    throw "Nur sichtbare clientseitige Core-Prozessstarter mit Drag-and-drop ohne Automatik oder Bedingung."
  }
  $cfg = $tile.parameters.'Module.Core.Action.ProcessStarter.Config'
  if ($cfg -is [string]) { $cfg = ParseJson $cfg }
  if ($cfg -isnot [pscustomobject] -or @($tile.parameters.PSObject.Properties).Count -ne 1 -or
      $cfg.AllowDragAndDrop -isnot [bool] -or -not $cfg.AllowDragAndDrop -or
      ($cfg.ProcessType -isnot [int] -and $cfg.ProcessType -isnot [long]) -or $cfg.ProcessType -ne 0 -or
      $cfg.ServiceAddress -or $cfg.ProjectName -or $cfg.ProcessName -or $cfg.UpdateId -or
      $cfg.Fields -or $cfg.SessionFields -or $cfg.Selection -isnot [string] -or -not $cfg.Selection.Trim() -or
      (JStr $cfg) -match '\[DAT\.Username\]') {
    throw "Nur lokale Auswahl ohne Zielumleitung, direkte Prozessangabe, Benutzer oder Zusatzfelder."
  }
  $aus = AuswahlKnoten (DienstJson "$basis/selection") $cfg.Selection
  if ($aus.pfad -cne $cfg.Selection -or $aus.eingeschlossen -eq $false -or $aus.ziel.childs -or
      $aus.ziel.process -isnot [string] -or -not $aus.ziel.process.Trim()) {
    throw "Technischer Auswahlpfad zum Clientprozess fehlt, ist gesperrt oder uneindeutig."
  }
  foreach ($ebene in $aus.knoten) {
    foreach ($feld in @(L $ebene.felder)) {
      if ($feld.name -match 'user|benutzer|login|identity|owner' -or "$($feld.value)" -match '\[DAT\.Username\]') {
        throw "Keine Benutzerfelder oder Windows-Platzhalter im Auswahlpfad."
      }
    }
  }
  $stand = ProzessStand $aus.ziel.process
  if ($stand.projekt -cne $p.name -or $stand.prozess -cne $aus.ziel.process -or $stand.artDesigner -cne "client" -or
      -not $stand.versionGleich -or $stand.designerTreffer -ne 1) {
    throw "Projekt, Clientprozess oder Version stimmen nicht mit dem Designer ueberein."
  }
  $stand.clientProjektId = $p._id; $stand.projektVersion = $p._version; $stand.veroeffentlicht = $p.last_update
  $stand.tab = $tab.name; $stand.tabId = $tabId; $stand.kachel = $tile.name; $stand.anzeige = $tile.display_text
  $stand.kachelId = $tileId; $stand.auswahl = $aus.pfad; $stand.meldungen = ($cfg.ShowMessageBoxes -eq $true)
  # Vollstaendige Aktion und geerbte Auswahlfelder nur im Fingerabdruck. Reihenfolge von JSON-Schluesseln ist egal.
  $daten = ConvertFrom-Json -AsHashtable -DateKind String -Depth 100 -InputObject (JStr @($tile,$aus.knoten))
  @{ stand = $stand; auswahlKnoten = $aus.knoten; zustand = StartHash (JStr (SortiertJson $daten)) }
}

function KachelPlan($a) {
  if ($UMGEBUNG_NAME -cne "test" -or -not $K.aendernErlaubt) { throw "Kachelstart nur in test mit allowChanges." }
  foreach ($arg in $a.PSObject.Properties) {
    if ($arg.Name -cnotin "tabId","kachelId","datei","freigabe" -or $arg.Value -isnot [string]) {
      throw "Unerlaubter Kachelparameter. Nur tabId, kachelId, datei und ggf. freigabe."
    }
  }
  ProbeDienstadressen
  $pdf = StartPdf $a.datei
  $vorher = StartIdentitaet
  $ziel = KachelZiel $a
  $wer = StartIdentitaet
  if ($vorher.bindung -cne $wer.bindung) { throw "BLP-Anmeldung waehrend der Pruefung gewechselt." }
  $v = $ziel.stand
  $v.aktion = "Einmal PDF in den Datei-Cache, bei OK einmal Tabaktion bis zur Kachelantwort"
  $v.dienst = $CLIENT; $v.blpBenutzer = $wer.benutzer; $v.datei = $pdf.meta
  $v.dialogAusfuehren = $false
  $warn = @(
    "Echte Cacheablage und Kachelaktion. Serverseitige Wirkungen sind moeglich. Keine automatische Bereinigung."
    "BLP-Konto. Keine Aussage zur Windows-Identitaet, zur effektiven Rolle oder zum Empfang im Dialog."
    "Keine Befehle aus der Antwort ausfuehren. Bei unklarer Antwort nicht wiederholen."
  )
  # Vergleich nach Ablauf der Vorschau. Die Einmalfreigabe bleibt ausserdem an die Sitzung gebunden.
  $v.pruefwert = StartHash (JStr @($VERSION, $v, $ziel.zustand, $AUTH, $SYSTEM, $PROJEKT, $PROZESSDIENST))
  $hash = StartHash (JStr @("blp_start_tile", $CLIENT, $v.clientProjektId, $v.tabId, $v.kachelId))
  $sperre = [IO.Path]::Combine($DATEN, "start-sperren", (StartHash "$hash/$($pdf.meta.sha256)") + ".sent")
  if ([IO.File]::Exists($sperre)) { throw "PDF fuer diese Kachel bereits reserviert oder gesendet. Nicht wiederholen." }
  @{ vorschau = $v; warnungen = $warn; pdf = $pdf; sperre = $sperre; zielHash = $hash
     auswahlKnoten = $ziel.auswahlKnoten; anmeldung = $wer.bindung
     fp = StartHash (JStr @($v,$warn,$wer.bindung,$PROJEKT,$PROZESSDIENST,$sperre,$ziel.zustand)) }
}

function KachelTyp($wert, [int] $code, [string] $text) {
  ($wert -is [string] -and $wert -eq $text) -or (($wert -is [long] -or $wert -is [int]) -and $wert -eq $code)
}

function KachelAntwort($antwort, $v, $gruppe, $dateiId) {
  # Nur bekannte Merkmale. Keine Dateien, Befehle, Texte, URLs, Cache-IDs oder Container zurueckgeben.
  if ($antwort -isnot [pscustomobject] -or (-not $antwort.command -and $null -eq $antwort.state)) {
    throw "Kachelantwort nicht erkennbar."
  }
  $r = [ordered]@{ dialogAngefordert = $false; auswahlPasst = $null; projektPasst = $null; dateiverweisPasst = $null }
  $status = StartRueckmeldung $antwort
  if ($status.prozessStatus) { $r.zustand = $status.prozessStatus }
  if ($null -ne $status.prozessStatusCode) { $r.zustandsCode = $status.prozessStatusCode }
  foreach ($paar in @(@(3,"Waiting_For_Client"),@(4,"Done"),@(5,"Error"),@(6,"Warning"),@(8,"Aborted"),@(13,"Running"))) {
    if (KachelTyp $antwort.state $paar[0] $paar[1]) { $r.zustand = $paar[1]; break }
  }
  $r.fehlerGemeldet = $r.zustand -in "Error","Failed"
  if (KachelTyp $antwort.command.type 7 "Client") {
    $cmd = $antwort.command.client
    if ($cmd -is [array] -and $cmd.Count -eq 1 -and (KachelTyp $cmd[0].type 0 "Dialog")) {
      $r.dialogAngefordert = $true
      $dialog = $cmd[0].dialog_client
      if ($cmd[0].project) { $r.projektPasst = $cmd[0].project -is [string] -and $cmd[0].project -cin @($v.projekt,$v.clientProjektId) }
      if ($dialog.selection -is [array]) {
        $r.auswahlPasst = -not $dialog.process -and (JStr $dialog.selection) -ceq (JStr ($v.auswahl.Split(';')))
      }
      if ($dialog.process) { $r.direkterProzess = $true; $r.auswahlPasst = $false }
    }
  }
  $objekte = $antwort.container.objects
  if ($objekte -is [array]) {
    $r.objekte = $objekte.Count
    $r.dateiverweisPasst = $objekte.Count -eq 1 -and (KachelTyp $objekte[0].type 1 "File") -and
      $objekte[0].id -is [string] -and $objekte[0].id -ceq $dateiId -and
      $objekte[0].attributes.cache_group -is [string] -and $objekte[0].attributes.cache_group -ceq $gruppe -and
      $objekte[0].name -is [string] -and $objekte[0].name -ceq $v.datei.uploadName
  }
  $r
}

function KachelSenden($plan) {
  $v = $plan.vorschau
  $gruppe = [guid]::NewGuid().ToString("D"); $dateiId = [guid]::NewGuid().ToString("D")
  $cache = "$CLIENT/api/v1/cache/$gruppe"
  $aktion = "$CLIENT/api/v2/project/$($v.clientProjektId)/client/sidebar/tab/$($v.tabId)/action/$($v.kachelId)"
  # Dieselbe Anmeldung fuer beide POSTs. Kein Login nach 401, keine Redirects oder Wiederholungen.
  $p = @{ Method = "POST"; Headers = Header; MaximumRedirection = 0; MaximumRetryCount = 0
    ConnectionTimeoutSeconds = $START_WARTEN_SEK; OperationTimeoutSeconds = $START_WARTEN_SEK
    SkipHttpErrorCheck = $true; ErrorAction = "Stop" } + $TLS
  $r = [ordered]@{ status = "Cache unklar"; versuchUm = [DateTimeOffset]::UtcNow.ToString("o")
    sha256 = $v.datei.sha256; cacheBestaetigt = $false; aktionVersucht = $false; dialogAusgefuehrt = $false
    danach = "Ende vor dem Dialog. Keine erneute Sendung. Serverwirkungen getrennt pruefen." }
  $form = [Net.Http.MultipartFormDataContent]::new()
  try {
    $teil = [Net.Http.ByteArrayContent]::new($plan.pdf.bytes)
    $teil.Headers.ContentType = [Net.Http.Headers.MediaTypeHeaderValue]::new("application/pdf")
    $form.Add($teil, $dateiId, $v.datei.uploadName)
    StartSperren $plan.sperre
    try {
      $res = Invoke-WebRequest @p -Uri $cache -Body $form
      $r.cacheHttp = [int]$res.StatusCode
      if ($r.cacheHttp -lt 200 -or $r.cacheHttp -ge 300) { return $r }
      $antwort = JObj ([Text.Encoding]::UTF8.GetString($res.RawContentStream.ToArray()))
      if ($antwort -isnot [pscustomobject] -or $antwort.result -isnot [pscustomobject]) { return $r }
      $quittung = @($antwort.result.PSObject.Properties)
      if ($quittung.Count -ne 1 -or $quittung[0].Name -cne $dateiId -or
          $quittung[0].Value -isnot [string] -or $quittung[0].Value -cne "OK") { return $r }
      $r.cacheBestaetigt = $true; $r.status = "Kachelantwort unklar"
      # Wie generateContainer im Webclient. Das File-Objekt serialisiert als {}, die Bytes liegen im Cache.
      $jetzt = [DateTime]::UtcNow
      $body = JStr @{ container = @{
        create_date = $jetzt.ToString("yyyy-MM-ddTHH:mm:ss.fffZ"); retention = $jetzt.AddHours(1).ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
        data_fields = @{ ActionValue = @("") }; owner = @{}
        objects = @(@{ id = $dateiId; name = $v.datei.uploadName; type = 1; file = @{}; attributes = @{ cache_group = $gruppe } })
      } }
      $r.aktionVersucht = $true
      $res = Invoke-WebRequest @p -Uri $aktion -ContentType "application/json; charset=utf-8" -Body $body
      $r.aktionHttp = [int]$res.StatusCode
      if ($r.aktionHttp -lt 200 -or $r.aktionHttp -ge 300) { return $r }
      $json = JObj ([Text.Encoding]::UTF8.GetString($res.RawContentStream.ToArray()))
      $r.kachelantwort = KachelAntwort $json $v $gruppe $dateiId
      $r.status = if ($r.kachelantwort.fehlerGemeldet) { "Kachel meldet Fehler" } else { "Kachelantwort empfangen" }
      if ($plan.dialogProbe) {
        $p.Remove("Method")
        DialogSchritt $plan $json $dateiId $p $r
      }
    } catch { return $r }
    $r
  } finally { $form.Dispose() }
}

Werkzeug "blp_start_tile" ("Nur test. Nach Vorschau und Zustimmung einmal eine kuenstliche PDF an eine veroeffentlichte Drag-and-drop-Kachel senden. " +
  "Echter Datei-Cache und Tabaktion bis zur Kachelantwort. Kein Dialog, kein direkter Prozessstart. Nie wiederholen.") @{
  tabId = @{ type = "string"; description = "_id des veroeffentlichten Aktionstabs" }
  kachelId = @{ type = "string"; description = "tile_id auf diesem Tab (nicht tile_action_id)" }
  datei = @{ type = "string"; description = "Dateiname einer synthetischen Test-PDF in dataDir/start-pdf" }
  freigabe = @{ type = "string" }
} @("tabId","kachelId","datei") {
  param($a)
  ZweiSchritte "blp_start_tile" $a { KachelPlan $a } { param($plan) KachelSenden $plan }
} -Schreibt
