# Nur aus dem isolierten Test von test-dienste.ps1, nach den Testdaten aus test-kachel.ps1.
if (-not $fixture -or $DATEN -cne $fixture -or $CLIENT -cne "https://client.invalid") { throw "test-dienste.ps1 ausfuehren." }
$script:vorherLesen = (Get-Command Blp-Get -CommandType Function).ScriptBlock
$script:vorherSenden = (Get-Command Invoke-WebRequest -CommandType Function).ScriptBlock
$script:anzeigename = "Offline"
$script:kTest.aus.fields[0].type = 1; $script:kTest.aus.fields[0].value = "Muster"
$script:kTest.code = "ok"; $script:kTest.posts = @()
$script:dTest = @{ fall = "ok"; leer=$false; struktur="A"; tx="10203040-1000-4000-8000-0123456789ab"; wege=@(); ok=$true }
function Blp-Get([string] $Url) {
  $t = $script:dTest
  if ($Url -ceq "https://login.invalid/api/v2/auth/info") { return '{"username":"offline","user_display_name":"Offline"}' }
  if ($Url -cne "https://process.invalid/api/v1/process/Demo/Probe") { return & $script:vorherLesen $Url }
  $zero = [guid]::Empty.ToString()
  $nodes = @(@{ id=$zero; module_id=$zero; processor_id=$zero; config=@{ config=$t.struktur } })
  $links = @()
  if (-not $t.leer) {
    $core = "ae87224e-0e85-4047-9ca2-1862c7e15944"
    $nodes += @{ id="u"; module_id=$core; processor_id="b7ed7be4-0e13-4f84-9de0-7f3b049dea08" }
    $nodes += @{ id="p"; module_id=$core; processor_id="79201b98-f235-4e68-80d2-dac7491f83b8" }
    $links += @{ source=@{node=$zero;port=""}; target=@{node="u";port="input"} }
    $links += @{ source=@{node="u";port="output"}; target=@{node="p";port="input"} }
    if ($t.fall -eq "umweg") { $links[0].target.node = "p" }
  }
  JStr @{ project_id="p1";id="proc";name="Probe";version="2.0";label="CLIENT";nodes=$nodes;connectors=$links }
}
function Invoke-WebRequest {
  param($Uri,$Method,$Headers,$Body,$MaximumRedirection,$MaximumRetryCount,$ConnectionTimeoutSeconds,$OperationTimeoutSeconds,$ContentType,$ErrorAction,$SkipHttpErrorCheck)
  $t = $script:dTest; $kachel = $script:kTest
  $t.wege += "$Method $Uri"
  if ($MaximumRetryCount -ne 0 -or $MaximumRedirection -ne 0 -or -not $SkipHttpErrorCheck) { $t.ok = $false }
  $http=200; $bytes=$null; $reply=@{}
  $objekt = "https://process.invalid/api/v1/cache/object/$($t.tx)"
  if ($Uri.StartsWith("https://client.invalid/") -and $Method -ceq "POST") {
    $original = & $script:vorherSenden @PSBoundParameters
    if ($Uri -notmatch "/action/k1$") { return $original }
    $reply=JObj ([Text.Encoding]::UTF8.GetString($original.RawContentStream.ToArray()))
    $reply.state = "Done"
    if ($t.fall -ne "fremdeDaten") { $reply.command.client[0].dialog_client.data_fields = [pscustomobject]@{} }
    if ($t.fall -eq "ziel") { $reply.command.client[0].project = "Fremd" }
    if ($t.fall -eq "drift") { $t.struktur = "geaendert" }
  } elseif ($Method -ceq "GET" -and $Uri -ceq "https://client.invalid/api/v1/cache/$($kachel.dateiId)") {
    $bytes = [IO.File]::ReadAllBytes("$eingang/kachel.pdf")
    if ($t.fall -eq "falsch") { $bytes[0]=0 }
    if ($t.fall -eq "cache401") { $http=401 }
  } elseif ($Method -ceq "POST" -and $Uri -ceq "https://process.invalid/api/v1/process/p1/Probe/start") {
    $j=JObj $Body
    if (-not $j.client -or $j.label -cne "CLIENT" -or $Body -match "Username|admin|Offline|%PDF|owner|PRIVAT" -or $j.project -cne "p1" -or $j.process -cne "Probe") { $t.ok=$false }
    if ($t.leer) {
      if ($j.objects.Count -or (JStr $j.data_fields) -cne "{}") { $t.ok=$false }
      $reply=@{ transaction_id=$t.tx; state="Done"; data_fields=@{ Username=@("offline") }; owner=@{user_name="PRIVAT"} }
    } else {
      if ($j.objects.Count -ne 1 -or $j.objects[0].id -cne $kachel.dateiId -or $j.objects[0].attributes.client_file -ne "1" -or
          $j.objects[0].type -ne 1 -or $j.data_fields.Typ[0] -cne "Muster") { $t.ok=$false }
      $reply=@{ transaction_id=$t.tx; state=3; form=@{type=6}; message="PRIVAT"; container=@{data_fields=@{Username=@("offline")}} }
      switch ($t.fall) {
        timeout { throw "PRIVAT" }
        fertig { $reply.state=4 }
        falschesFormular { $reply.form.type=5 }
        falscherProzess { $reply.process_id="fremd" }
        ohneId { $reply.transaction_id="../test" }
        ohneBenutzer {
          # BLP 6 am Upload: Besitzer im Wurzelobjekt, Datenfelder ohne Username.
          $reply.Remove("container"); $reply.owner=@{user="Offline";culture_info="de-DE";machine_name="PRIVAT"}
          $reply.data_fields=@{Typ=@("Muster")}; $reply.state="waiting_for_client"; $reply.form.type="fileupload"
        }
        auto { $reply.form.client_actions=@{auto_continue=$true} }
      }
    }
  } elseif ($Method -ceq "GET" -and $Uri -ceq $objekt) {
    $reply=@{keys=@(@{id=$kachel.dateiId; attributes=@{client_file="1"}})}
    if ($t.fall -eq "besetzt") { $reply.keys[0].attributes.client_file="0" }
    if ($t.fall -eq "fremd") { $reply.keys[0].id="fremd" }
  } elseif ($Method -ceq "PUT" -and $Uri -ceq "$objekt/$($kachel.dateiId)") {
    if ($ContentType -cne "application/pdf" -or $Headers["X-Name64"] -cne "dGVzdC5wZGY=" -or $Body -isnot [byte[]] -or
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($Body)) -cne (Get-FileHash "$eingang/kachel.pdf").Hash) { $t.ok=$false }
    $t.upload=$Body
    if ($t.fall -eq "umleitung") { $http=307 }
  } elseif ($Method -ceq "GET" -and $Uri -ceq "$objekt/$($kachel.dateiId)") {
    $bytes = $t.upload
    if ($t.fall -eq "ruecklesen") { $bytes[0]=0 }
  } else { $t.ok=$false; throw "Unerwarteter Verkehr" }
  if (-not $bytes) { $bytes=[Text.Encoding]::UTF8.GetBytes((JStr $reply)) }
  @{ StatusCode=$http;RawContentStream=[IO.MemoryStream]::new($bytes) }
}
function DialogTestAufruf($vor) {
  $eingabe = @{ tabId="tab";kachelId="k1";datei="kachel.pdf" }
  if ($vor) { $eingabe.freigabe=$vor.freigabe }
  & $HANDLER.blp_probe_dialog ([pscustomobject]$eingabe)
}
function IdentTestAufruf($vor) {
  $eingabe = @{ prozess="Probe" }
  if ($vor) { $eingabe.freigabe=$vor.freigabe }
  & $HANDLER.blp_probe_identity ([pscustomobject]$eingabe)
}

TestPdf "kachel.pdf" 201
Gesperrt { IdentTestAufruf } "Startknoten"
Gesperrt { IdentitaetsPlan ([pscustomobject]@{prozess="Probe";datei="kachel.pdf"}) } "Keine Benutzer"
Gesperrt { DialogPlan ([pscustomobject]@{tabId="tab";kachelId="k1";datei="kachel.pdf";benutzer="X"}) } "Unerlaubter"
$dTest.fall="umweg"; Gesperrt { DialogTestAufruf } "lineare"; $dTest.fall="ok"
$UMGEBUNG_NAME="anders"; Gesperrt { IdentTestAufruf } "nur in test"; Gesperrt { DialogTestAufruf } "nur in test"; $UMGEBUNG_NAME="test"
$dTest.leer=$true
Gesperrt { DialogTestAufruf } "lineare"
$idVor=IdentTestAufruf
Check (-not $idVor.vorschau.fortsetzung -and $idVor.vorschau.blpBenutzer -eq "Offline" -and $dTest.wege.Count -eq 0) "Vorschau der leeren Probe ohne Versand"
$idErg=(IdentTestAufruf $idVor).ergebnis
Check ($dTest.wege.Count -eq 1 -and $idErg.identitaet.datUsername -eq "BLP-Konto" -and
  $idErg.identitaet.ownerUsername -eq "anderer Wert" -and (JStr $idErg) -notmatch "PRIVAT") "Identitaet und Besitzer getrennt"
Gesperrt { IdentTestAufruf $idVor } "benutzt"
Gesperrt { IdentTestAufruf } "reserviert"
$dTest.leer=$false
$altPlan=DialogTestAufruf
$dTest.struktur="B"
Gesperrt { DialogTestAufruf $altPlan } "geaendert"
$tilePlan=KachelTestAufruf
Gesperrt { DialogTestAufruf $tilePlan } "Argumente"
$vergleich = ProbeBenutzer (JObj '{"owner":{"user":"Offline"},"data_fields":{"Username":["PRIVAT"]}}') @{kontoname="Offline"}
Check ($vergleich.ownerUsername -eq "BLP-Konto" -and $vergleich.datUsername -eq "anderer Wert" -and
  (JStr $vergleich) -notmatch "PRIVAT") "Besitzer und Datenfeld duerfen voneinander abweichen"
$vergleich = ProbeBenutzer (JObj '{"owner":{"user":"Offline","user_name":"PRIVAT"},"data_fields":{"Username":["[DAT.Username]"]}}') @{kontoname="Offline"}
Check ($vergleich.ownerUsername -eq "widerspruechlich" -and $vergleich.datUsername -eq "nicht belegt") "Kein Raten bei Konflikt oder Platzhalter"
$nr=230
foreach ($fall in "ok","ziel","fremdeDaten","falsch","cache401","drift","timeout","fertig","falschesFormular","falscherProzess","ohneId","ohneBenutzer","auto","besetzt","fremd","umleitung","ruecklesen") {
  $nr++; TestPdf "kachel.pdf" $nr
  $dTest.wege=@(); $dTest.fall=$fall; $dTest.struktur="B"
  $dialogVor=DialogTestAufruf
  Check ($dTest.wege.Count -eq 0 -and $dialogVor.vorschau.dialogAusfuehren -and -not $dialogVor.vorschau.fortsetzung -and
    (JStr $dialogVor) -notmatch "Muster|PRIVAT") "Vorschau ohne Upload oder Feldwerte $fall"
  $dr=(DialogTestAufruf $dialogVor).ergebnis
  $nrSoll = switch ($fall) {
    { $_ -in "ziel","fremdeDaten" } {2;break}
    { $_ -in "falsch","cache401","drift" } {3;break}
    { $_ -in "timeout","fertig","falschesFormular","falscherProzess","ohneId","auto" } {4;break}
    { $_ -in "besetzt","fremd" } {5;break}
    umleitung {6}
    default {7}
  }
  Check ($kTest.ok -and $dTest.ok -and $dTest.wege.Count -eq $nrSoll -and -not ($dTest.wege -match "continue|cancel") -and
    -not $dr.fortgesetzt) "Erwarteter Halt bei $fall ($($dTest.wege.Count) statt $nrSoll, $($dr.status))"
  Check ((JStr $dr) -notmatch "PRIVAT|Muster|$($kTest.gruppe)|$($kTest.dateiId)") "Antwort ohne Inhalte oder Cache-IDs $fall"
  if ($fall -eq "ok") {
    Check ($dr.clientHashPasst -and $dr.prozessHashPasst -and $dr.fileUpload -and $dr.uploadVersucht -and
      $dr.identitaet.datUsername -eq "BLP-Konto" -and $dr.transaktion -eq $dTest.tx) "Identischer Upload in eigener Transaktion"
  }
  if ($fall -eq "ohneBenutzer") {
    Check ($dr.identitaet.datUsername -eq "nicht belegt") "Keine Ableitung aus Anmeldung"
    Check ($dr.identitaet.ownerUsername -eq "BLP-Konto" -and $dr.schritt.prozessStatus -ceq "Waiting_For_Client" -and
      $dr.prozessHashPasst -and -not $dr.fortgesetzt) "BLP 6 owner.user mit getrenntem Status"
  }
  if ($fall -eq "ruecklesen") { Check ($dr.prozessHashPasst -eq $false) "Defekter Ruecklauf erkannt" }
  Gesperrt { DialogTestAufruf } "reserviert"
  Gesperrt { KachelTestAufruf } "reserviert"
}
Check ((Get-Content "$fixture/protokoll-*.jsonl" -Raw) -notmatch "kachel.pdf|INTERN|PRIVAT|Muster|$($dTest.tx)|$($kTest.dateiId)") "Protokoll enthaelt keine Testdaten"
