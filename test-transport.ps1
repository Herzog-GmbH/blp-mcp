# Lokaler Drahttest ohne BLP, Konfiguration, Proxy oder Anmeldedaten.
$ErrorActionPreference = "Stop"
function Werkzeug {}
function Header { @{} }
function JObj($text) { ConvertFrom-Json -InputObject $text -DateKind String -NoEnumerate }
function JStr($wert) { ConvertTo-Json -InputObject $wert -Depth 20 -Compress }
. (Join-Path $PSScriptRoot "blp-mcp-start.ps1")
. (Join-Path $PSScriptRoot "blp-mcp-kachel.ps1")
. (Join-Path $PSScriptRoot "blp-mcp-dialog.ps1")
function L($x) { if ($null -ne $x) { $x } }
function ProbeStruktur { "offline" }
function StartIdentitaet { @{ bindung="offline" } }
function StartSperren {} # Hier nur HTTP. Die echte Sperre prueft test-dienste.ps1.
$TLS = @{ NoProxy = $true }
$START_WARTEN_SEK = 5
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$listener.Start()
$job = $null
try {
  $PROZESSDIENST = "http://127.0.0.1:$($listener.LocalEndpoint.Port)"
  $CLIENT = $PROZESSDIENST
  $job = Start-ThreadJob -ArgumentList $listener -ScriptBlock {
    param($srv)
    $ErrorActionPreference = "Stop"
    $tx = "e9c2c14f-0000-4000-8000-0123456789ab"
    $datei = "%PDF-1.4`n$([char]255)$([char]0)"
    foreach ($phase in "direkt","cache","aktion","leer","cache","aktion","laden","clientstart","objekte","hochladen","pruefen") {
      $client = $srv.AcceptTcpClient()
      try {
        $client.ReceiveTimeout = 5000
        $stream = $client.GetStream()
        $head = ""
        while (-not $head.EndsWith("`r`n`r`n")) {
          $x = $stream.ReadByte()
          if ($x -lt 0 -or $head.Length -gt 8192) { throw "Ungueltige HTTP-Kopfzeilen." }
          $head += [char]$x
        }
        $lang = if ($head -match 'Content-Length: (\d+)') { [int]$Matches[1] } elseif ($head.StartsWith("GET ")) { 0 } else { throw "HTTP-Laenge fehlt." }
        $b = [byte[]]::new($lang)
        $stream.ReadExactly($b)
        $s = [Text.Encoding]::Latin1.GetString($b)
        if ($phase -in "cache","direkt") {
          if ($head -notmatch 'Content-Type: multipart/form-data; boundary=' -or $s -notmatch 'filename="?test\.pdf' -or
              -not $s.Contains("`r`n`r`n%PDF-1.4`n$([char]255)$([char]0)`r`n") -or $s -match 'container') { throw "Formular oder Binaerdaten falsch." }
        }
        $mime = "application/json"
        switch ($phase) {
          leer {
            if (-not $head.StartsWith("POST /api/v1/process/p1/Leer/start HTTP/") -or $s -match 'username|owner|%PDF') { throw "Leere Probe falsch." }
            $response = '{"transaction_id":"10203040-1000-4000-8000-0123456789ab","state":"done","data_fields":{"Username":["Offline"]}}'
          }
          laden {
            if (-not $head.StartsWith("GET /api/v1/cache/$uuid HTTP/")) { throw "Falsche Datei im Client-Cache." }
            $response = $datei; $mime = "application/pdf"
          }
          clientstart {
            $anfrage = $s | ConvertFrom-Json
            if (-not $head.StartsWith("POST /api/v1/process/p1/Probe/start HTTP/") -or -not $anfrage.client -or
                $anfrage.objects[0].id -cne $uuid -or $anfrage.objects[0].attributes.client_file -cne "1" -or $s -match 'username|owner|%PDF') { throw "Clientstart falsch." }
            $response = @{ transaction_id=$tx; state="waiting_for_client"; form=@{type="fileupload"} } | ConvertTo-Json -Compress
          }
          objekte {
            if (-not $head.StartsWith("GET /api/v1/cache/object/$tx HTTP/")) { throw "Falsche Transaktion." }
            $response = '{"keys":[]}'
          }
          hochladen {
            if (-not $head.StartsWith("PUT /api/v1/cache/object/$tx/$uuid HTTP/") -or $s -cne $datei -or
                $head -notmatch 'X-Name64: dGVzdC5wZGY=' -or $head -notmatch 'Content-Type: application/pdf') { throw "Falscher Upload." }
            $response = '{}'
          }
          pruefen {
            if (-not $head.StartsWith("GET /api/v1/cache/object/$tx/$uuid HTTP/")) { throw "Falscher Objektverweis." }
            $response = $datei; $mime = "application/pdf"
          }
          direkt {
            if ($head -notmatch '^PUT /api/v1/process/projekt/prozess/start HTTP/' -or $s -notmatch 'name="?file"?;') { throw "Direktstart falsch." }
            $response = '{"transaction_id":"10203040-1000-4000-8000-0123456789ab","file_count":1,"state":"warning"}'
          }
          cache {
            if ($head -notmatch '^POST /api/v1/cache/([a-f0-9-]{36}) HTTP/') { throw "Cache-Ziel falsch." }
            $gruppe = $Matches[1]
            if ($s -notmatch 'name="?([a-f0-9-]{36})"?;') { throw "Datei-ID fehlt." }
            $uuid = $Matches[1]
            $response = @{ result = @{ ($uuid) = "OK" } } | ConvertTo-Json -Compress
          }
          aktion {
            if ($head -notmatch '^POST /api/v2/project/c1/client/sidebar/tab/tab/action/k1 HTTP/' -or
                $head -notmatch 'Content-Type: application/json' -or $s -match 'Username|%PDF') { throw "Kachelziel oder Nutzdaten falsch." }
            $container = ($s | ConvertFrom-Json).container
            if ($container.objects.Count -ne 1 -or $container.objects[0].attributes.cache_group -cne $gruppe -or
                $container.objects[0].id -cne $uuid -or $container.objects[0].name -cne "test.pdf") { throw "Dateiverweis falsch." }
            $response = @{ state = "Done"; container = $container; command = @{ type = "client"; client = @(
              @{ type = "dialog"; dialog_client = @{ selection = @("A","B") } }
            ) } } | ConvertTo-Json -Depth 12 -Compress
          }
        }
        $stream.Write([Text.Encoding]::Latin1.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: $mime`r`nContent-Length: $($response.Length)`r`nConnection: close`r`n`r`n$response"))
      } finally { $client.Dispose() }
    }
    $true
  }
  $plan = @{ vorschau = @{ projektIdProzessdienst = "projekt"; idProzessdienst = "prozess" }
             pdf = @{ meta = @{ uploadName = "test.pdf" }; bytes = [byte[]]([Text.Encoding]::ASCII.GetBytes("%PDF-1.4`n") + @(255,0)) } }
  $res = StartSenden $plan
  $kPlan = @{ vorschau = @{ clientProjektId = "c1"; tabId = "tab"; kachelId = "k1"; auswahl = "A;B"; datei = $plan.pdf.meta }; pdf = $plan.pdf }
  $kRes = KachelSenden $kPlan
  $leerPlan = @{ vorschau=@{projekt="Demo";projektIdProzessdienst="p1";prozess="Leer"}; kontoname="Offline" }
  $idRes = IdentitaetsSenden $leerPlan
  if ($idRes.identitaet.datUsername -ne "BLP-Konto") { throw "Identitaetsvergleich fehlgeschlagen." }
  $kPlan.dialogProbe=$true; $kPlan.struktur="offline"; $kPlan.anmeldung="offline"; $kPlan.felder=@{}
  $kPlan.vorschau.projektIdProzessdienst="p1"; $kPlan.vorschau.projekt="Demo"; $kPlan.vorschau.prozess="Probe"
  $kPlan.pdf.meta.bytes=$kPlan.pdf.bytes.Length
  $kPlan.pdf.meta.sha256=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($kPlan.pdf.bytes))
  $dRes = KachelSenden $kPlan
  if (-not $dRes.clientHashPasst -or -not $dRes.prozessHashPasst -or $dRes.fortgesetzt) { throw "Dialogtest fehlgeschlagen. $($dRes.status)" }
  if (-not (Wait-Job -Job $job -Timeout 8) -or -not (Receive-Job -Job $job) -or $res.bericht -ne "10203040-1000-4000-8000-0123456789ab" -or $res.startantwort.dateien -ne 1 -or $res.startantwort.prozessStatus -cne "Warning" -or $listener.Pending()) {
    throw "Drahttest ohne eindeutiges Ergebnis."
  }
  if ($kRes.aktionHttp -ne 200 -or -not $kRes.kachelantwort.auswahlPasst -or -not $kRes.kachelantwort.dateiverweisPasst -or
      -not $kRes.kachelantwort.dialogAngefordert -or $kRes.dialogAusgefuehrt) { throw "Unerwartete Kachelantwort." }
  Write-Host "HTTP-Loopback ok. Direktstart mit einem Multipart-PUT. Kachel ohne Folgeaufruf. Leere Probe und binaerer Dialogupload mit Hashvergleich, keine Fortsetzung."
} finally {
  $listener.Stop()
  if ($job) { Remove-Job -Job $job -Force }
}
