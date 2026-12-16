# BLP 6: Die drei Dienste haben eigene Kennungen. Keine Auswahl nach dem ersten Treffer.
# System Integration 5.2, 2.2.1.2.8: direkter PUT, kein Aufruf einer Sidebar-Aktion.
$START_WARTEN_SEK = 20

function StartHash([string] $s) {
  [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($s)))
}

function DienstJson([string] $url) {
  try { JObj (Blp-Get $url) } catch { throw "Dienstabfrage fehlgeschlagen. Keine Rohantwort ausgegeben." }
}

function DienstId($wert) {
  if ($wert -isnot [string] -or $wert -cnotmatch '\A[a-zA-Z0-9_-]{1,100}\z') { throw "Ungueltige Dienst-ID." }
  $wert
}

function DesignerProjekt {
  $liste = (DienstJson "$PROJEKT/api/v1/project").projects
  $id = DienstId $PROJEKT_ID
  $p = @(L $liste | Where-Object { $_._id -ceq $id })
  if ($p.Count -ne 1 -or -not "$($p[0].name)".Trim()) { throw "Konfiguriertes Projekt im Designer nicht eindeutig." }
  $p[0]
}

function ClientProjekt($liste) {
  $id = DienstId $(if ($K.clientProjectId) { $K.clientProjectId } else { $PROJEKT_ID })
  $treffer = @(L $liste | Where-Object { $_._id -ceq $id })
  if ($treffer.Count -ne 1) { throw "Client-Projekt nicht eindeutig. Mit blp_published pruefen=false die IDs pruefen, ggf. clientProjectId konfigurieren." }
  if ($id -cne $PROJEKT_ID -and $treffer[0].name -cne (DesignerProjekt).name) { throw "Client- und Designer-Projekt haben verschiedene Namen." }
  $treffer[0]
}

function StartIdentitaet {
  $info = DienstJson "$AUTH/api/v2/auth/info"
  $anzeige = "$($info.user_display_name)".Trim()
  if (-not $anzeige -or -not $script:Token) { throw "BLP-Identitaet fehlt." }
  # Auch bei gleichen Anzeigenamen keinen Wechsel der Anmeldung durchlassen.
  @{ benutzer = $anzeige; kontoname = $info.username; bindung = StartHash (JStr @($AUTH, $SYSTEM, $anzeige, $info.user_id, $info.user_name, $info.username, $script:Token)) }
}

function Prozessdienst-Prozesse {
  if (-not $PROZESSDIENST) { throw "Adresse des Prozessdienstes fehlt (processUrl)." }
  $projekt = DesignerProjekt
  $id = DienstId $(if ($K.processProjectId) { $K.processProjectId } else { $PROJEKT_ID })
  $alle = (DienstJson "$PROZESSDIENST/api/v1/process").projects
  $treffer = @(L $alle | Where-Object { $_.id -ceq $id })
  if ($treffer.Count -ne 1 -or $treffer[0].name -cne $projekt.name) {
    throw "Projekt-ID oder Name am Prozessdienst passt nicht zum Designer. Abweichende ID separat als processProjectId konfigurieren."
  }
  foreach ($q in @(L $treffer[0].processes)) {
    [pscustomobject]@{ id = $q.id; name = "$($q.name)"; version = "$($q.version)"; projekt = $projekt.name; projektId = $id }
  }
}

function ProzessStand($wer) {
  if ($wer -isnot [string] -or -not $wer.Trim()) { throw "Prozess-ID oder exakten Namen angeben." }
  $liste = @(Prozessdienst-Prozesse)
  $treffer = @($liste | Where-Object { $_.id -ceq $wer -or $_.name -eq $wer })
  if ($treffer.Count -ne 1) { throw "Veroeffentlichter Prozess fehlt oder ist mehrdeutig. Exakten Namen oder Dienst-ID angeben." }
  $q = $treffer[0]
  $id = DienstId $q.id
  if (-not $q.name.Trim() -or -not $q.version.Trim() -or @($liste | Where-Object { $_.id -eq $id }).Count -ne 1) {
    throw "Prozess-ID, Name oder veroeffentlichte Version nicht eindeutig."
  }
  try { $d = @(Prozessliste -Frisch | Where-Object { $_.name -ceq $q.name }) }
  catch { throw "Designer-Stand nicht lesbar." }
  $r = [ordered]@{ umgebung = $UMGEBUNG_NAME; projekt = $q.projekt; projektId = $PROJEKT_ID; projektIdProzessdienst = $q.projektId
    prozess = $q.name; idProzessdienst = $id; versionVeroeffentlicht = $q.version; designerTreffer = $d.Count }
  if ($d.Count -eq 1) {
    $r.idDesigner = $d[0].id; $r.versionDesigner = "$($d[0].version)"; $r.artDesigner = $d[0].art
    $r.versionGleich = $r.versionDesigner -ceq $q.version
  }
  $r
}

function AuswahlKnoten($baum, [string] $pfadText) {
  $pfad = @($pfadText.Split(';'))
  if ($pfad.Count -gt 6) { throw "Hoechstens sechs Auswahlebenen." }
  $ebene = $baum.selections; $namen = @(); $pfadKnoten = @()
  # Der allgemeine Auswahlbaum kann include ganz weglassen. Die effektive Sicht braucht die Rolle und Situation.
  $eingeschlossen = $true
  foreach ($name in $pfad) {
    if (-not $name.Trim()) { throw "Auswahl als Bereich;Dokument angeben." }
    $knoten = @(L $ebene | Where-Object { $_.name -eq $name -or $_.display_text -eq $name })
    if ($knoten.Count -ne 1) { throw "Auswahl am Client-Dienst fehlt oder ist mehrdeutig." }
    $ziel = $knoten[0]; $namen += $ziel.name; $ebene = $ziel.childs
    if ($ziel.include -is [bool]) {
      if (-not $ziel.include) { $eingeschlossen = $false }
    } elseif ($eingeschlossen) { $eingeschlossen = $null }
    $pfadKnoten += [ordered]@{ name = $ziel.name; prozess = $ziel.process; felder = $ziel.fields; include = $ziel.include }
  }
  @{ pfad = $namen -join ";"; ziel = $ziel; knoten = $pfadKnoten; eingeschlossen = $eingeschlossen }
}

function ClientAuswahl($a) {
  $j = DienstJson "$CLIENT/api/v1/project"
  $p = ClientProjekt $(if ($j.projects) { $j.projects } else { $j })
  $basis = "$CLIENT/api/v1/project/$($p._id)/client"
  $s = DienstJson "$basis/selection"
  $tabs = DienstJson "$basis/sidebar/tab"
  $auswahl = AuswahlKnoten $s $a.auswahl
  $pfadText = $auswahl.pfad; $auswahlKnoten = $auswahl.ziel
  $eingeschlossen = $auswahl.eingeschlossen
  $tabListe = if ($tabs.tabs) { $tabs.tabs } elseif ($tabs -is [array]) { $tabs } else { $tabs.action_tabs }
  $kacheln = @(foreach ($tab in @(L $tabListe)) {
    foreach ($t in @(L $tab.tiles)) {
      $cfg = $t.parameters.'Module.Core.Action.ProcessStarter.Config'
      if ($cfg -is [string]) { $cfg = ParseJson $cfg }
      if (-not $cfg -or $cfg -is [string] -or $cfg.Selection -ne $pfadText) { continue }
      [ordered]@{ tab = $tab.name; tabId = $tab._id; kachel = $t.name; anzeige = $t.display_text; id = $t.tile_id; prozess = $cfg.ProcessName
        windowsPlatzhalter = ((JStr $cfg) -match '\[DAT\.Username\]') }
    }
  })
  [ordered]@{ projekt = $p.name; clientProjektId = $p._id; veroeffentlicht = $p.last_update; blpBenutzer = (StartIdentitaet).benutzer
    auswahl = $pfadText; eingeschlossen = $eingeschlossen; prozess = $(if ($auswahlKnoten.process -is [string]) { $auswahlKnoten.process })
    tabsGelesen = @(L $tabListe).Count; kacheln = $kacheln
    hinweis = "Allgemeiner Auswahlbaum. Eingeschlossen=null bei fehlenden Angaben. Rolle, Situation, Windows-Sicht und Dateiuebergabe sind ungeprueft." }
}

Werkzeug "blp_client_selection" "Exakten veroeffentlichten Auswahlpfad und passende Prozessstarter am Client-Dienst lesen, ohne Feldwerte. Sicht des angemeldeten BLP-Kontos." @{
  auswahl = @{ type = "string"; description = "Bereich;Dokument (exakte Namen oder Anzeigetexte)" }
} @("auswahl") { param($a) ClientAuswahl $a }

Werkzeug "blp_process_status" "Version eines veroeffentlichten Prozesses mit dem Designer vergleichen. Optional Auswahl am Client-Dienst gegenpruefen. Kein Start." @{
  prozess = @{ type = "string"; description = "Exakter Name oder Prozessdienst-ID" }
  auswahl = @{ type = "string"; description = "Optional: Bereich;Dokument" }
} @("prozess") {
  param($a)
  $stand = ProzessStand $a.prozess
  if ($a.auswahl) {
    $stand.client = ClientAuswahl $a
    $stand.auswahlPasst = [bool]($stand.client.prozess -and $stand.client.prozess -cin @($stand.prozess, $stand.idDesigner, $stand.idProzessdienst))
  }
  $stand
}

function StartPdf($datei) {
  # Nur der vorbereitete Eingang unter dataDir. Keine absoluten Pfade, UNC, ADS oder Verweise.
  if ($datei -isnot [string] -or $datei -notmatch '\A[a-z0-9][a-z0-9._ -]{0,115}\.pdf\z' -or
      $datei -match '^(con|prn|aux|nul|com[0-9]|lpt[0-9]) *\.') { throw "Einfachen lokalen PDF-Dateinamen im Ordner start-pdf angeben." }
  try {
    $ordner = [IO.DirectoryInfo]::new([IO.Path]::Combine($DATEN, "start-pdf"))
    if ($ordner.FullName.StartsWith("\\") -or [IO.DriveInfo]::new($ordner.Root.FullName).DriveType -eq "Network") { throw "Netz" }
    for ($dir = $ordner; $dir; $dir = $dir.Parent) { if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Verweis" } }
    $pfad = [IO.Path]::Combine($ordner.FullName, $datei)
    if ([IO.File]::GetAttributes($pfad) -band [IO.FileAttributes]::ReparsePoint) { throw "Verweis" }
    $stream = [IO.File]::Open($pfad, "Open", "Read", "Read")
  } catch { throw "Keine regulaere lokale Datei in start-pdf oder Datei nicht lesbar." }
  try {
    if ($stream.Length -lt 32 -or $stream.Length -gt 20MB) { throw "PDF-Groesse unzulaessig (maximal 20 MiB)." }
    $bytes = [byte[]]::new($stream.Length)
    try { $stream.ReadExactly($bytes) } catch { throw "PDF nicht vollstaendig lesbar." }
  } finally { $stream.Dispose() }
  $ende = [Math]::Min(1024, $bytes.Length)
  if ([Text.Encoding]::ASCII.GetString($bytes, 0, 9) -cnotmatch '^%PDF-(1\.[0-7]|2\.0)[\r\n]' -or
      [Text.Encoding]::ASCII.GetString($bytes, $bytes.Length - $ende, $ende) -cnotmatch 'startxref\s+(\d{1,8})\s+%%EOF\s*\z') {
    throw "PDF-Kopf oder PDF-Ende fehlt."
  }
  $offset = [int]$Matches[1]
  if ($offset -lt 9 -or $offset -ge $bytes.Length -or
      [Text.Encoding]::ASCII.GetString($bytes, $offset, [Math]::Min(48, $bytes.Length - $offset)) -cnotmatch '^(xref\s|\d+\s+\d+\s+obj\b)') {
    throw "PDF-Querverweis ungueltig."
  }
  @{ bytes = $bytes; meta = [ordered]@{ datei = $datei; bytes = $bytes.Length
      sha256 = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)); uploadName = "test.pdf" } }
}

function StartPlan($a) {
  $pdf = $null
  foreach ($arg in $a.PSObject.Properties) {
    if ($arg.Name -notin "prozess","datei","freigabe") { throw "Unerlaubter Startparameter. Keine Benutzer, Auswahl oder eigenen Container uebergeben." }
  }
  if ($a.PSObject.Properties["datei"]) {
    if ($UMGEBUNG_NAME -cne "test" -or -not $K.aendernErlaubt) { throw "PDF-Start nur in test mit allowChanges." }
    $pdf = StartPdf $a.datei
  }
  $vorher = StartIdentitaet
  $v = ProzessStand $a.prozess
  $v.aktion = "Einmaliger Direktstart"; $v.dienst = $PROZESSDIENST
  $warn = @("Echter Lauf mit allen Wirkungen der veroeffentlichten Version. Kein Undo. Kein Kachel- oder Dialogtest.")
  if ($pdf) {
    $v.datei = $pdf.meta
    $warn += "Nur kuenstliche Test-PDF. Kein Windows-Benutzer, kein Auswahlpfad. Dateizahl und Prozessstatus in der Antwort getrennt pruefen."
  }
  if ($v.designerTreffer -ne 1) { $warn += "Designer-Zuordnung nicht eindeutig." }
  elseif (-not $v.versionGleich) { $warn += "Die Version im Designer weicht ab." }
  if ($v.idDesigner) {
    try {
      $v.trigger = @(Triggerliste | Where-Object { $_._process -eq $v.idDesigner } | ForEach-Object {
        [ordered]@{ name = $_.name; aktiv = [bool]$_.enabled; zeitplan = ZeitplanText $_.schedule }
      })
      if ($v.trigger.Count) { $warn += "Zeitplan pruefen: Ein Trigger kann einen weiteren Lauf starten." }
    } catch { $warn += "Trigger nicht lesbar." }
  }
  $wer = StartIdentitaet
  if ($vorher.bindung -cne $wer.bindung) { throw "BLP-Anmeldung waehrend der Pruefung gewechselt." }
  $v.blpBenutzer = $wer.benutzer
  $ziel = StartHash (JStr @($PROZESSDIENST, $v.projektIdProzessdienst, $v.idProzessdienst))
  $sperre = $null
  if ($pdf) {
    # Verhindert auch parallele Freigaben, umbenannte Dateien und Wiederholung nach Neustart.
    $sperre = [IO.Path]::Combine($DATEN, "start-sperren", (StartHash "$ziel/$($pdf.meta.sha256)") + ".sent")
    if ([IO.File]::Exists($sperre)) { throw "PDF fuer dieses Ziel bereits reserviert oder gesendet. Berichte pruefen, nicht wiederholen." }
  }
  @{ vorschau = $v; warnungen = $warn; pdf = $pdf; sperre = $sperre; zielHash = $ziel
     fp = StartHash (JStr @($v, $warn, $wer.bindung, $PROJEKT, $sperre)) }
}

function StartSperren([string] $pfad) {
  try {
    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($pfad))
    $f = [IO.File]::Open($pfad, "CreateNew", "Write", "None")
    try { $f.Write([Text.Encoding]::ASCII.GetBytes([DateTimeOffset]::UtcNow.ToString("o"))); $f.Flush($true) }
    finally { $f.Dispose() }
  } catch { throw "PDF bereits reserviert oder Startsperre nicht schreibbar. Kein Versand." }
}

# Die Startantwort kann der einzige Beleg sein. Nie Container, Texte oder Identitaeten ausgeben.
function StartRueckmeldung($antwort) {
  $daten = [ordered]@{}
  if ($antwort -isnot [pscustomobject]) { return $daten }
  foreach ($feld in 'file_count','executed_processors') {
    $zahl = $antwort.$feld
    if (($zahl -is [int] -or $zahl -is [long]) -and $zahl -ge 0 -and $zahl -le 1000000) {
      if ($feld -eq 'file_count') { $daten.dateien = $zahl } else { $daten.ausgefuehrteBausteine = $zahl }
    }
  }
  $zustand = $antwort.state
  if ($zustand -is [string]) {
    foreach ($bekannt in 'Done','Warning','Error','Failed','Aborted','Running','Success','Canceled','Finished') {
      if ($zustand -eq $bekannt) { $daten.prozessStatus = $bekannt; break }
    }
  } elseif (($zustand -is [int] -or $zustand -is [long]) -and $zustand -ge 0 -and $zustand -le 99) {
    $daten.prozessStatusCode = $zustand
  }
  $daten
}

# Kein Blp-Send/Blp-Bytes: weder 401 wiederholen noch Redirects folgen oder Fehlertexte ausliefern.
function StartSenden($plan) {
  $v = $plan.vorschau
  $url = "$PROZESSDIENST/api/v1/process/$($v.projektIdProzessdienst)/$($v.idProzessdienst)/start"
  $p = @{ Uri = $url; Headers = Header; MaximumRedirection = 0; MaximumRetryCount = 0
    ConnectionTimeoutSeconds = $START_WARTEN_SEK; OperationTimeoutSeconds = $START_WARTEN_SEK; ErrorAction = "Stop" } + $TLS
  $form = $null
  try {
    if ($plan.pdf) {
      $form = [Net.Http.MultipartFormDataContent]::new()
      $teil = [Net.Http.ByteArrayContent]::new($plan.pdf.bytes)
      $teil.Headers.ContentType = [Net.Http.Headers.MediaTypeHeaderValue]::new("application/pdf")
      $form.Add($teil, "file", $plan.pdf.meta.uploadName)
      $p.Method = "PUT"; $p.Body = $form
      StartSperren $plan.sperre
    } else {
      $p.Method = "POST"; $p.ContentType = "application/x-www-form-urlencoded"
      $p.Body = '{"fields":{},"data_fields":{},"variables":{}}'
    }
    $r = [ordered]@{ status = "unklar"; versuchUm = [DateTimeOffset]::UtcNow.ToString("o")
      danach = "Nicht erneut senden. Lauf und Unterprozesse nach Laufende im Berichtsdienst pruefen." }
    if ($plan.pdf) { $r.sha256 = $plan.pdf.meta.sha256 }
    try {
      $antwort = Invoke-WebRequest @p
      $r.http = [int]$antwort.StatusCode
      if ($r.http -ge 200 -and $r.http -lt 300) {
        $json = JObj ([Text.Encoding]::UTF8.GetString($antwort.RawContentStream.ToArray()))
        $id = [guid]::Empty
        if ([guid]::TryParseExact("$($json.transaction_id)", "D", [ref]$id) -and $id -ne [guid]::Empty) {
          $r.bericht = $id.ToString(); $r.status = "Transaktion empfangen"
          $r.startantwort = StartRueckmeldung $json
          $r.danach = "Mit blp_report_timeline pruefen. Transaktions-ID und Dateizahl belegen keinen fehlerfreien Lauf. Nicht wiederholen."
          if ($plan.pdf -and $null -ne $r.startantwort.dateien -and $r.startantwort.dateien -ne 1) {
            $r.warnung = "Unerwartete Dateizahl in der Startantwort. Keine automatische Wiederholung."
          }
        }
      }
    } catch {
      if ($_.Exception.Response.StatusCode) { $r.http = [int]$_.Exception.Response.StatusCode }
    }
    $r
  } finally { if ($form) { $form.Dispose() } }
}

Werkzeug "blp_start_process" ("Echter Direktstart des veroeffentlichten Prozesses, zweistufig. Optional eine synthetische PDF in test. " +
  "Kein Kachelstart, kein Benutzerwechsel. Bei unklarer Antwort nicht wiederholen.") @{
  prozess = @{ type = "string"; description = "Exakter Name oder Prozessdienst-ID" }
  datei = @{ type = "string"; description = "Nur Dateiname einer Test-PDF unter dataDir/start-pdf (max. 20 MiB)" }
  freigabe = @{ type = "string" }
} @("prozess") {
  param($a)
  ZweiSchritte "blp_start_process" $a { StartPlan $a } { param($plan) StartSenden $plan }
} -Schreibt
