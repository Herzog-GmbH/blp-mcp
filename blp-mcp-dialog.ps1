# BLP 6: Zwei getrennte Testwerkzeuge, jeweils mit eigener Vorschau. Kein UI-Aufruf.
# Identitaet nur an einem leeren Clientprozess. Die Dialogprobe kennt keine Fortsetzung.
function ProbeDienstadressen {
  foreach ($adresse in $AUTH,$PROJEKT,$CLIENT,$PROZESSDIENST) {
    $uri = $null
    if (-not [uri]::TryCreate($adresse, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne "https" -or
        $uri.UserInfo -or $uri.Query -or $uri.Fragment) { throw "Probe braucht feste HTTPS-Dienstadressen." }
  }
}

function ProbePfad($v) {
  foreach ($segment in $v.projekt,$v.prozess) {
    if ($segment -isnot [string] -or $segment -cnotmatch '\A[\p{L}\d_][\p{L}\d _-]{0,99}\z' -or
        $segment -in 'start','download','continue','cancel') { throw "Ungeeigneter Projekt- oder Prozessname." }
  }
  "$PROZESSDIENST/api/v1/process/$([uri]::EscapeDataString($v.projekt))/$([uri]::EscapeDataString($v.prozess))"
}

function ProbeStruktur($v,[switch]$MitDatei) {
  if ($v.artDesigner -cne "client" -or -not $v.versionGleich -or $v.designerTreffer -ne 1) {
    throw "Kein eindeutiger Clientprozess mit gleicher Designer-Version."
  }
  $q = DienstJson (ProbePfad $v)
  if ($q.id -cne $v.idProzessdienst -or $q.name -cne $v.prozess -or $q.project_id -cne $v.projektIdProzessdienst -or
      "$($q.version)" -cne $v.versionVeroeffentlicht -or $q.label -cne "CLIENT") { throw "Veroeffentlichte Clientdefinition stimmt nicht." }
  $nodes = @(L $q.nodes); $kanten = @(L $q.connectors)
  $nullId = [guid]::Empty.ToString()
  $start = @($nodes | Where-Object { $_.processor_id -ceq $nullId -and $_.id -ceq $nullId -and $_.module_id -ceq $nullId })
  if ($start.Count -ne 1) { throw "Kein eindeutiger Startknoten." }
  if (-not $MitDatei) {
    if ($nodes.Count -ne 1 -or $kanten.Count) { throw "Identitaetsprobe erfordert genau einen Startknoten ohne Verbindungen." }
  } else {
    $core = "ae87224e-0e85-4047-9ca2-1862c7e15944"
    $upload = @($nodes | Where-Object { $_.module_id -ceq $core -and $_.processor_id -ceq "b7ed7be4-0e13-4f84-9de0-7f3b049dea08" })
    $folge = @($nodes | Where-Object { $_.module_id -ceq $core -and $_.processor_id -ceq "79201b98-f235-4e68-80d2-dac7491f83b8" })
    if ($nodes.Count -ne 3 -or $upload.Count -ne 1 -or $folge.Count -ne 1 -or
        -not $upload[0].id -or -not $folge[0].id -or @($nodes.id | Sort-Object -Unique).Count -ne 3 -or
        $upload[0].config -or $kanten.Count -ne 2 -or
        @($kanten | Where-Object { $_.source.node -ceq $nullId -and -not $_.source.port -and $_.target.node -ceq $upload[0].id -and $_.target.port -ceq "input" -and -not $_.split_condition }).Count -ne 1 -or
        @($kanten | Where-Object { $_.source.node -ceq $upload[0].id -and $_.source.port -ceq "output" -and $_.target.node -ceq $folge[0].id -and $_.target.port -ceq "input" -and -not $_.split_condition }).Count -ne 1) {
      throw "Nur die lineare Folge Start, File Upload, Process Starter ist fuer die Dialogprobe zugelassen."
    }
  }
  $daten = ConvertFrom-Json -AsHashtable -DateKind String -Depth 100 -InputObject (JStr @($nodes,$kanten,$q.settings,$q.start_parameters))
  StartHash (JStr (SortiertJson $daten))
}

function ProbeAbschluss($plan,$wer) {
  $v = $plan.vorschau
  $letzte = StartIdentitaet
  if ($letzte.bindung -cne $wer.bindung) { throw "BLP-Anmeldung waehrend der Pruefung gewechselt." }
  $v.prozessdienst = $PROZESSDIENST
  $v.fortsetzung = $false
  $v.pruefwert = StartHash (JStr @($VERSION,$v,$plan.struktur,$AUTH,$PROJEKT,$SYSTEM,$wer.kontoname))
  $plan.fp = StartHash (JStr @($plan.fp,$v,$plan.warnungen,$wer.bindung,$plan.sperre))
  $plan.kontoname = $wer.kontoname
  $plan.anmeldung = $wer.bindung
  $plan
}

function IdentitaetsPlan($a) {
  if ($UMGEBUNG_NAME -cne "test" -or -not $K.aendernErlaubt) { throw "Identitaetsprobe nur in test mit allowChanges." }
  foreach ($arg in $a.PSObject.Properties) {
    if ($arg.Name -cnotin "prozess","freigabe" -or $arg.Value -isnot [string]) { throw "Keine Benutzer, Felder oder Dateiparameter." }
  }
  ProbeDienstadressen
  $wer = StartIdentitaet
  $v = ProzessStand $a.prozess
  $struktur = ProbeStruktur $v
  $v.blpBenutzer = $wer.benutzer
  $v.aktion = "Einmal leerer Clientprozess ohne Datei oder Vorgabe einer Benutzeridentitaet"
  $hash = StartHash (JStr @("blp_probe_identity",$PROZESSDIENST,$v.projektIdProzessdienst,$v.idProzessdienst,$v.versionVeroeffentlicht))
  $sperre = [IO.Path]::Combine($DATEN,"start-sperren","$hash.sent")
  if ([IO.File]::Exists($sperre)) { throw "Identitaetsprobe fuer diese Version bereits reserviert." }
  $plan = @{ vorschau=$v; struktur=$struktur; sperre=$sperre; zielHash=$hash
    warnungen=@("Echte Testtransaktion am leeren Prozess. Nur zurueckgelieferte Datenfelder belegen DAT.Username. Keine Wiederholung.") }
  ProbeAbschluss $plan $wer
}

function DialogPlan($a) {
  $plan = KachelPlan $a
  $wer = StartIdentitaet
  if ($wer.bindung -cne $plan.anmeldung) { throw "BLP-Anmeldung waehrend der Pruefung gewechselt." }
  $v = $plan.vorschau
  $plan.struktur = ProbeStruktur $v -MitDatei
  # Nur veroeffentlichte, einfache Datenfelder (DataField=1), keine frei gesetzten Werte.
  $felder = [ordered]@{}
  foreach ($ebene in $plan.auswahlKnoten) {
    foreach ($feld in @(L $ebene.felder)) {
      if ($feld.name -isnot [string] -or $feld.name -cnotmatch '\A[A-Za-z][A-Za-z0-9_]{0,70}\z' -or
          $feld.name -match 'user|login|owner|identit|benutzer|principal|password|token|secret|credential|konto|domain|account|sender|imperson' -or
          $felder.Contains($feld.name) -or -not (KachelTyp $feld.type 1 "DataField") -or
          $feld.value -isnot [string] -or $feld.value -cnotmatch '\A[\p{L}\d _.-]{1,120}\z') {
        throw "Nur einfache, eindeutige Auswahl-Datenfelder ohne Benutzerbezug."
      }
      $felder[$feld.name] = @($feld.value)
    }
  }
  $plan.felder = $felder
  $plan.dialogProbe = $true
  $v.aktion = "Einmal Kachel mit PDF, Clienttransaktion, Upload und Ruecklesen der eigenen PDF. Halt vor Fortsetzung."
  $v.dialogAusfuehren = $true
  $v.auswahlFelder = @($felder.Keys)
  $v.dateiPruefung = "SHA-256 und Laenge in beiden Caches"
  $plan.warnungen = @(
    "Echte Cache- und Tabaktion und neuer Clientlauf. Keine Oberflaeche, kein Benutzerwechsel."
    "Nur bei passendem Dialogbefehl und wartendem File Upload senden. Keine Fortsetzung, keine automatische Loeschung."
    "Eine offene Transaktion und Cachedateien koennen verbleiben. Serverwirkungen moeglich. Nicht wiederholen."
  )
  ProbeAbschluss $plan $wer
}

# Nur Gleichheit melden. Prozessbesitzer und Konto beweisen kein ausgewertetes DAT.Username.
function ProbeBenutzer($json,$plan) {
  function VergleicheBenutzer($werte) {
    $namen = @(L $werte | Where-Object { $_ -is [string] -and $_.Trim() -and $_ -notmatch '\[.*\]' } | Sort-Object -Unique)
    if (-not $namen.Count) { return "nicht belegt" }
    if ($namen.Count -ne 1) { return "widerspruechlich" }
    if ($plan.kontoname -and $namen[0] -eq $plan.kontoname) { return "BLP-Konto" }
    if ($env:USERNAME -and ($namen[0] -eq $env:USERNAME -or ($env:USERDOMAIN -and $namen[0] -eq "$env:USERDOMAIN\$env:USERNAME"))) {
      return "lokales Windows-Konto"
    }
    "anderer Wert"
  }
  $dat = @(); $besitzer = @()
  foreach ($obj in $json,$json.container,$json.field_container) {
    if ($null -eq $obj) { continue }
    foreach ($feld in @(L $obj.data_fields)) {
      if ($feld -isnot [pscustomobject]) { continue }
      $dat += @(L $feld.Username)
      if ($feld.name -is [string] -and $feld.name -eq "Username") { $dat += @(L $feld.value) }
    }
    # BLP 6 lieferte owner.user im wartenden File-Upload-Schritt.
    $besitzer += @(L $obj.owner.user) + @(L $obj.owner.username) + @(L $obj.owner.user_name)
  }
  [ordered]@{ datUsername = VergleicheBenutzer $dat; ownerUsername = VergleicheBenutzer $besitzer }
}

function ProbeClientStart($plan,$http,$r,$objekte) {
  $v = $plan.vorschau
  # Der Ablageclient kombiniert die veroeffentlichte Projekt-ID und den Prozessnamen aus der Auswahl.
  $projekt = DienstId $v.projektIdProzessdienst
  $url = "$PROZESSDIENST/api/v1/process/$projekt/$([uri]::EscapeDataString($v.prozess))/start"
  $body = JStr @{ client=$true; project=$projekt; process=$v.prozess; label="CLIENT"
    variables=@{}; configurations=@{}; fields=@{}; data_fields=$plan.felder; form_fields=@{}; objects=$objekte }
  $r.clientstartVersucht = $true
  $res = Invoke-WebRequest @http -Method POST -Uri $url -ContentType "application/json; charset=utf-8" -Body $body
  $r.startHttp = [int]$res.StatusCode
  if ($r.startHttp -ne 200) { return }
  $json = JObj ([Text.Encoding]::UTF8.GetString($res.RawContentStream.ToArray()))
  if ($json -isnot [pscustomobject]) { return }
  $r.identitaet = ProbeBenutzer $json $plan
  $r.schritt = StartRueckmeldung $json
  $id = [guid]::Empty
  if ($json.transaction_id -isnot [string] -or -not [guid]::TryParseExact($json.transaction_id,"D",[ref]$id) -or $id -eq [guid]::Empty) { return }
  $r.transaktion = $id.ToString("D")
  $json
}

function IdentitaetsSenden($plan) {
  $r = [ordered]@{ status="Identitaetstest unklar"; versuchUm=[DateTimeOffset]::UtcNow.ToString("o")
    clientstartVersucht=$false; fortgesetzt=$false; danach="Keine Wiederholung. Nur datUsername belegt das Datenfeld." }
  $http = @{ Headers=Header; MaximumRedirection=0; MaximumRetryCount=0; SkipHttpErrorCheck=$true; ErrorAction="Stop"
    ConnectionTimeoutSeconds=$START_WARTEN_SEK; OperationTimeoutSeconds=$START_WARTEN_SEK } + $TLS
  StartSperren $plan.sperre
  try {
    $plan.felder = @{}
    $json = ProbeClientStart $plan $http $r @()
    if ($json -and (KachelTyp $json.state 4 "Done")) { $r.status = "Leerer Clientprozess beendet" }
  } catch { return $r }
  $r
}

function DialogDateiPasst([byte[]]$bytes,$meta) {
  $bytes.Length -eq $meta.bytes -and [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -ceq $meta.sha256
}

function DialogSchritt($plan,$aktion,$dateiId,$http,$r) {
  $v = $plan.vorschau
  $r.danach = "Keine Fortsetzung oder Wiederholung. Transaktion und Datei koennen im Testsystem verbleiben."
  $r.fortgesetzt = $false; $r.clientstartVersucht = $false; $r.uploadVersucht = $false
  $r.status = "Halt nach Kachelantwort"
  $antwort = $r.kachelantwort
  if ($antwort.zustand -cne "Done" -or -not $antwort.dialogAngefordert -or -not $antwort.auswahlPasst -or
      $antwort.projektPasst -eq $false -or -not $antwort.dateiverweisPasst) { return }
  $cmd = $aktion.command.client[0]; $dia = $cmd.dialog_client
  # Kein Umleiten, keine Transaktion von aussen und keine dynamischen Identitaetsvorgaben.
  if ($cmd.role -or $cmd.situation -or $dia.auto -or $dia.fast -or $dia.update_id -or $dia.transaction -or
      $dia.process -or $dia.show_project_selection -or $dia.condition_fields -or
      ($dia.process_category -and $dia.process_category -ine "CLIENT")) { return }
  foreach ($block in $dia.fields,$dia.form_fields,$dia.variables) {
    if ($block -and @($block.PSObject.Properties).Count) { return }
  }
  # Nur bereits gebundene Auswahlwerte oder ein leerer Kachelfilter. Keinen Wert aus der Antwort kopieren.
  if ($dia.data_fields) {
    foreach ($feld in $dia.data_fields.PSObject.Properties) {
      if ($feld.Name -ceq "ActionValue" -and (JStr $feld.Value) -in '[""]','[]') { continue }
      if (-not $plan.felder.Contains($feld.Name) -or (JStr $feld.Value) -cne (JStr $plan.felder[$feld.Name])) { return }
    }
  }
  $r.status = "Datei aus Client-Cache unbestaetigt"
  $res = Invoke-WebRequest @http -Method GET -Uri "$CLIENT/api/v1/cache/$dateiId"
  $r.lesenHttp = [int]$res.StatusCode
  if ($r.lesenHttp -ne 200) { return }
  $bytes = $res.RawContentStream.ToArray()
  $r.clientHashPasst = DialogDateiPasst $bytes $v.datei
  if (-not $r.clientHashPasst) { return }
  # Nach dem Kachelaufruf den tatsaechlich veroeffentlichten Prozess und die Sitzung erneut abgleichen.
  $r.status = "Halt vor Clientstart"
  if ((ProbeStruktur $v -MitDatei) -cne $plan.struktur -or (StartIdentitaet).bindung -cne $plan.anmeldung) { return }
  $objekte = @(@{ id=$dateiId; name=$v.datei.uploadName; type=1; content_type="application/pdf"; action=0
    file=@{}; attributes=@{client_file="1"}; isAddedByUser=$false })
  $r.status = "Clientstart unklar"
  $step = ProbeClientStart $plan $http $r $objekte
  if (-not $step) { return }
  $r.dialogAusgefuehrt = $true
  $r.wartet = (KachelTyp $step.state 3 "Waiting_For_Client") -or (KachelTyp $step.state 3 "WaitingForClient")
  if ($r.wartet) { $r.schritt.prozessStatus = "Waiting_For_Client" }
  $r.fileUpload = (KachelTyp $step.form.type 6 "FileUpload") -or (KachelTyp $step.form.type 6 "file_upload")
  $r.status = "Halt vor Upload"
  if (-not $r.wartet -or -not $r.fileUpload -or $step.form.client_actions.auto_continue -or
      ($step.project_id -and $step.project_id -cne $v.projektIdProzessdienst) -or
      ($step.process_id -and $step.process_id -cne $v.idProzessdienst)) { return }
  $url = "$PROZESSDIENST/api/v1/cache/object/$($r.transaktion)"
  $res = Invoke-WebRequest @http -Method GET -Uri $url
  $r.objekteHttp = [int]$res.StatusCode
  if ($r.objekteHttp -ne 200) { return }
  $summen = JObj ([Text.Encoding]::UTF8.GetString($res.RawContentStream.ToArray()))
  # Wie der Webclient auch eine leere Objektliste ohne serialisiertes keys akzeptieren.
  if ($summen -isnot [pscustomobject] -or (-not $summen.PSObject.Properties["keys"] -and @($summen.PSObject.Properties).Count) -or
      ($null -ne $summen.keys -and $summen.keys -isnot [array])) { return }
  $eintraege = @(L $summen.keys)
  if ($eintraege.Count -gt 1 -or ($eintraege.Count -eq 1 -and ($eintraege[0].id -cne $dateiId -or $eintraege[0].attributes.client_file -cne "1"))) { return }
  # BLP-Webclient: PUT der PDF-Bytes mit Base64-Namen. Kein anschliessendes /continue.
  $put = $http.Clone(); $put.Headers = $http.Headers.Clone()
  $put.Headers["X-Name64"] = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($v.datei.uploadName))
  $r.uploadVersucht = $true; $r.status = "Upload unklar"
  $res = Invoke-WebRequest @put -Method PUT -Uri "$url/$dateiId" -ContentType "application/pdf" -Body $bytes
  $r.uploadHttp = [int]$res.StatusCode
  if ($r.uploadHttp -lt 200 -or $r.uploadHttp -ge 300) { return }
  $r.status = "Upload ohne Hashnachweis"
  $res = Invoke-WebRequest @http -Method GET -Uri "$url/$dateiId"
  $r.ruecklesenHttp = [int]$res.StatusCode
  if ($r.ruecklesenHttp -ne 200) { return }
  $r.prozessHashPasst = DialogDateiPasst ($res.RawContentStream.ToArray()) $v.datei
  if ($r.prozessHashPasst) { $r.status = "PDF im Prozess-Cache bestaetigt, vor Fortsetzung angehalten" }
}

Werkzeug "blp_probe_identity" ("Nur test. Nach Freigabe einmal einen leeren veroeffentlichten Clientprozess ohne Datei starten. " +
  "Vergleicht zurueckgemeldetes DAT.Username und Besitzer getrennt. Keine Benutzervorgabe.") @{
  prozess = @{ type="string"; description="Leerer Clientprozess mit genau einem Startknoten" }
  freigabe = @{ type="string" }
} @("prozess") {
  param($a)
  ZweiSchritte "blp_probe_identity" $a { IdentitaetsPlan $a } { param($plan) IdentitaetsSenden $plan }
} -Schreibt

Werkzeug "blp_probe_dialog" ("Nur test. Nach Freigabe echte Kachel, dann Clienttransaktion bis File Upload mit Hashvergleich. " +
  "Ohne Oberflaeche oder Fortsetzung. Die Transaktion kann offen bleiben. Keine Wiederholung.") @{
  tabId = @{ type="string"; description="_id des veroeffentlichten Tabs" }
  kachelId = @{ type="string"; description="tile_id auf dem Tab" }
  datei = @{ type="string"; description="Neue synthetische PDF in dataDir/start-pdf" }
  freigabe = @{ type="string" }
} @("tabId","kachelId","datei") {
  param($a)
  ZweiSchritte "blp_probe_dialog" $a { DialogPlan $a } { param($plan) KachelSenden $plan }
} -Schreibt
