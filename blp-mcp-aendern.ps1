# blp-mcp-aendern.ps1 - Stufe 2 des BLP-MCP-Servers: Bausteine gezielt aendern.
# Wird von blp-mcp.ps1 per Dot-Sourcing eingebunden (nutzt Lies, Blp-Get, Finde, Prozessliste, L, Kurz, Werkzeug, Log).
#
# Aenderungen kommen als Liste von Pfad-Operationen, nicht als ganzer Baustein:
#   pfad  = Segmente mit "/" getrennt
#           Eigenschaft          nodes, parameters, Module.Elo.ActionNode.EloAs (Punkte gehoeren zum Namen)
#           Index                0, 1, ...
#           Auswahl              [id=...], [name=...], [tile_id^=f8d0]  (=  exakt, ^= beginnt mit; genau ein Treffer)
#           #                    in den eingebetteten JSON-String hinein (Parameterwerte sind JSON als Text)
#           -                    am Ende mit aktion "anhaengen": neues Listenelement
#   aktion = setzen (Standard) | anhaengen | entfernen | sortieren (Pfad zeigt auf eine Liste, wert = Feld, Standard display_text)
#            | verschieben (Pfad zeigt auf ein Listenelement, wert = Zielposition: Zahl ab 0, "anfang", "ende",
#              {"vor": "[name=X]"} oder {"nach": "[name=X]"})
#
# Ablauf beim Ausfuehren: Sicherung (GET) -> checkout -> Aenderungen auf die Arbeitskopie -> Pruefen
# (keine null in Listen, Prozessparameter nur Text) -> Speichern (POST) -> commit -> Nachlesen.
# Bei Fehler nach dem checkout: undo. Veroeffentlichen macht ein Mensch im Designer, nicht der MCP.

# Freischaltung je Umgebung ("allowChanges" in der Konfiguration) oder per Schalter -AendernErlauben;
# bei mehreren Umgebungen setzt Setze-Umgebung den Wert vor jedem Aufruf neu.
$AENDERN_ERLAUBT = Erlaubt $K
$DATEN = if ($K) { $K.datenOrdner } else { Join-Path ([IO.Path]::GetTempPath()) "blp-mcp" }
$SICHERUNG = Join-Path $DATEN "sicherung"
$script:Pending = @{}
$TOKEN_SEK = 300

# Bausteine mit erprobtem checkout -> Speichern -> commit. Ein neuer Eintrag mit erprobt = $false
# bekommt in der Vorschau eine Warnung, bis der Weg einmal geprueft ist.
$BAUSTEINE = [ordered]@{
  "processengine"             = @{ erprobt = $true;  text = "Prozess" }
  "objectmanager"             = @{ erprobt = $true;  text = "Geschaeftsobjekt" }
  "client/sidebar/tab/action" = @{ erprobt = $true;  text = "Sidebar-Tab" }
  "smartsearch"               = @{ erprobt = $true;  text = "Smart-Search-Profil" }
  "role"                      = @{ erprobt = $true;  text = "Rolle" }
  # Einzelbaustein ohne ID: GET/POST client/selection, checkout/commit/undo darunter
  # (erprobt: anhaengen, include, sortieren, ganze childs-Liste zurueckschreiben).
  "client/selection"          = @{ erprobt = $true;  text = "Auswahlbaum (Client)"; einzel = $true }
  # Feldverwaltung (Parameter wie ECMServer, Variablen, Datenfelder): Einzelbaustein, gleicher Weg wie der Auswahlbaum
  # (checkout/commit/undo unter fieldmanager). Erprobt 12.11.2026 auf Test (12.0 -> 13.0) und Produktiv (23.0 -> 24.0),
  # Pfad parameters/[name=ECMServer]/value. Die Parameter gelten fuer jeden Prozesslauf (configuration im Bericht).
  "fieldmanager"              = @{ erprobt = $true;  text = "Feldverwaltung"; einzel = $true }
  # Modulkonfiguration (module/<Modul-ID>, z. B. Validation, AI.Foundation): kein checkout/commit/undo (405).
  # Speichern = POST mit dem Lesetoken aus dem GET, ist sofort festgeschrieben (neue Hauptversion).
  # Ein veraltetes Token lehnt der Dienst ab (PRJ050007) und laesst das Modul dabei gesperrt (_locked),
  # bis es erneut gespeichert wird (Befund 10.11.2026 am Modul Office auf Test).
  "module"                    = @{ erprobt = $true;  text = "Modulkonfiguration"; direkt = $true }
  # Datenabfragen eines Add-ins (dataquerymanager/<Modul-ID>/<Add-in-ID>, z. B. SQL, GroupQueries): gleicher Weg wie module,
  # links nennen nur self/update/delete. id = "<Modul-ID>/<Add-in-ID>".
  # Erprobt 10.11.2026 auf Test (SQL: Description gesetzt, v13->v14, nur diese 15 Zeichen anders; zurueck per blp_module_restore v15).
  "dataquery"                 = @{ erprobt = $true;  text = "Datenabfragen (Add-in)"; direkt = $true }
  # Zeitplan-Trigger (triggermanager/<id>): links nennen checkout/commit/update(POST)/undo/delete wie bei Prozessen.
  # Anlegen per PUT triggermanager erprobt 16.11.2026. Aendern per checkout/speichern/commit
  # erprobt 16.11.2026 auf Test (description gesetzt und zurueck, 1.0 -> 2.0 -> 3.0, sonst nichts veraendert).
  "triggermanager"            = @{ erprobt = $true;  text = "Zeitplan-Trigger" }
}

# Adresse eines Bausteins relativ zum Projekt; Einzelbausteine (Auswahlbaum) haben keine ID.
function BausteinPfad([string] $b, [string] $id) { if ($b -eq "dataquery") { "dataquerymanager/$id" } elseif ($id) { "$b/$id" } else { $b } }
function BausteinName($o, [string] $b) {
  if ($b -eq "module" -and $o.module_id) { $m = @(L (Modulliste) | Where-Object { $_.module_id -eq $o.module_id }); if ($m.Count) { return "$($m[0].name)" } }
  if ($b -eq "dataquery" -and $o.addin_id) { $m = @(L (Addinliste) | Where-Object { $_.addin_id -eq $o.addin_id }); if ($m.Count) { return "$($m[0].modul)/$($m[0].name)" } }
  if ($o.name) { $o.name } else { $BAUSTEINE[$b].text }
}

function Blp-Send([string] $Method, [string] $Url, [string] $Json, [string] $ContentType = "application/json; charset=utf-8", [int] $TimeoutSec = 0) {
  for ($versuch = 1; $versuch -le 2; $versuch++) {
    try {
      $h = Header; $h["Content-Type"] = $ContentType
      # Rumpf als String (ein byte[] kaeme als Zahlenfolge an)
      $zeit = @{}; if ($TimeoutSec -gt 0) { $zeit.TimeoutSec = $TimeoutSec }
      $r = Invoke-WebRequest -Uri $Url -Method $Method -Headers $h -Body $Json -UseBasicParsing @TLS @zeit
      return [System.Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray())
    } catch {
      $code = $null; try { $code = [int] $_.Exception.Response.StatusCode } catch {}
      if ($code -eq 401 -and $versuch -eq 1) { Log "401, melde neu an"; $script:Token = $null; continue }
      $detail = $_.ErrorDetails.Message
      throw ("$Method $Url -> " + $(if ($code) { "HTTP $code " } else { "" }) + $(if ($detail) { $detail.Substring(0, [Math]::Min(400, $detail.Length)) } else { $_.Exception.Message }))
    }
  }
}

# -NoEnumerate und Rueckgabe mit Komma: sonst wird ["x"] beim Parsen und bei der Rueckgabe zu "x" entrollt.
function JObj([string] $s) {
  try { return ,(ConvertFrom-Json -InputObject $s -Depth 100 -DateKind String -NoEnumerate) }
  catch {
    if ("$($_.Exception.Message)" -match 'AsHashTable') { throw "JSON mit Schluesseln, die sich nur in Gross-/Kleinschreibung unterscheiden - mit der Pfadsprache nicht aenderbar (nur lesen, Aenderung im Designer). $($_.Exception.Message)" }
    throw
  }
}
# Immer -InputObject: "$o | ConvertTo-Json" entrollt Listen, aus ["x"] wird "x".
function JStr($o) { ConvertTo-Json -InputObject $o -Depth 100 -Compress }
function Kopie($o) { if ($null -eq $o) { return $null }; JObj (JStr $o) }

function Protokoll($eintrag) {
  try {
    New-Item -ItemType Directory -Force $DATEN | Out-Null
    $eintrag.zeit = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss"); $eintrag.umgebung = $UMGEBUNG; $eintrag.windowsBenutzer = $env:USERNAME
    $f = Join-Path $DATEN ("protokoll-" + (Get-Date).ToString("yyyy-MM") + ".jsonl")
    [IO.File]::AppendAllText($f, (Maskiere (JStr $eintrag)) + "`n", [Text.UTF8Encoding]::new($false))
  } catch { Log "Protokoll nicht geschrieben: $_" }
}

# ---------- Pfade ----------

function Segmente([string] $pfad) {
  $s = @($pfad.Trim().Trim('/') -split '/' | Where-Object { $_ -ne "" })
  if ($s.Count -eq 0) { throw "Leerer Pfad." }
  ,$s
}

function Waehle($arr, [string] $seg, [string] $wo) {
  if ($seg -match '^\d+$') {
    $i = [int] $seg
    if ($i -ge @(L $arr).Count) { throw "$wo/$seg : Index ausserhalb (Liste hat $(@(L $arr).Count) Eintraege)." }
    return $i
  }
  # [=wert] / [^=anfang]: Element einer Liste aus reinen Werten (z. B. tiles_order)
  if ($seg -match '^\[(\^?=)(.*)\]$') {
    $op = $Matches[1]; $wert = $Matches[2]; $treffer = @()
    for ($i = 0; $i -lt @(L $arr).Count; $i++) { $v = "$($arr[$i])"; if (($op -eq "=" -and $v -eq $wert) -or ($op -eq "^=" -and $v.StartsWith($wert))) { $treffer += $i } }
    if ($treffer.Count -ne 1) { throw "$wo/$seg : $($treffer.Count) Treffer statt genau einem." }
    return $treffer[0]
  }
  if ($seg -match '^\[([^=^\]]+)(\^?=)(.*)\]$') {
    $feld = $Matches[1]; $op = $Matches[2]; $wert = $Matches[3]; $treffer = @()
    for ($i = 0; $i -lt @(L $arr).Count; $i++) {
      $v = "$($arr[$i].$feld)"
      if (($op -eq "=" -and $v -eq $wert) -or ($op -eq "^=" -and $v.StartsWith($wert))) { $treffer += $i }
    }
    if ($treffer.Count -ne 1) { throw "$wo/$seg : $($treffer.Count) Treffer statt genau einem." }
    return $treffer[0]
  }
  throw "$wo/$seg : In einer Liste nur Index, [feld=wert] / [feld^=anfang] oder bei reinen Werten [=wert]."
}

# Liest den Wert am Pfad; $null mit gefunden=$false, wenn es ihn nicht gibt.
function Hole($wurzel, [string[]] $segs) {
  $n = $wurzel; $wo = ""
  foreach ($seg in $segs) {
    if ($seg -eq "#") {
      if ($n -isnot [string]) { return @{ gefunden = $false; grund = "$wo ist kein JSON-Text" } }
      $n = JObj $n; $wo += "/#"; continue
    }
    if ($n -is [array]) { try { $n = $n[(Waehle $n $seg $wo)] } catch { return @{ gefunden = $false; grund = "$_" } } }
    elseif ($null -ne $n -and $n.PSObject.Properties[$seg]) { $n = $n.$seg }
    else { return @{ gefunden = $false; grund = "$wo/$seg fehlt" } }
    $wo += "/$seg"
  }
  @{ gefunden = $true; wert = $n }
}

# Wendet eine Operation an und gibt den (neuen) Knoten zurueck. Listen sind in PowerShell fest -
# deshalb wird der Elternteil neu gesetzt. Rueckgabe von Listen immer mit Komma (sonst entrollt).
function Setze($n, [string[]] $segs, [int] $i, [string] $aktion, $wert, [string] $wo) {
  $seg = $segs[$i]; $letzter = ($i -eq $segs.Count - 1)
  if ($seg -eq "#") {
    if ($n -isnot [string]) { throw "$wo/# : kein eingebetteter JSON-Text." }
    if ($letzter) { if ($aktion -ne "setzen") { throw "$wo/# : am Ende nur setzen." }; return (JStr $wert) }
    $innen = JObj $n
    $neu = Setze $innen $segs ($i + 1) $aktion $wert "$wo/#"
    return (JStr $neu)
  }
  if ($n -is [array]) {
    $liste = [System.Collections.Generic.List[object]]::new(); foreach ($e in $n) { $liste.Add($e) }
    if ($letzter -and $aktion -eq "anhaengen") {
      if ($seg -ne "-") { throw "$wo/$seg : zum Anhaengen den Pfad mit /- beenden." }
      $liste.Add($wert); return ,($liste.ToArray())
    }
    $k = Waehle $n $seg $wo
    if ($letzter -and $aktion -eq "entfernen") { $liste.RemoveAt($k); return ,($liste.ToArray()) }
    if ($letzter) { $liste[$k] = $wert } else { $liste[$k] = Setze $n[$k] $segs ($i + 1) $aktion $wert "$wo/$seg" }
    return ,($liste.ToArray())
  }
  if ($null -eq $n -or $n -isnot [System.Management.Automation.PSCustomObject]) { throw "$wo/$seg : '$wo' ist kein Objekt." }
  $da = $null -ne $n.PSObject.Properties[$seg]
  if ($letzter) {
    switch ($aktion) {
      "entfernen" { if (-not $da) { throw "$wo/$seg : gibt es nicht." }; $n.PSObject.Properties.Remove($seg) }
      "anhaengen" { throw "$wo/$seg : anhaengen nur an Listen (Pfad mit /- beenden)." }
      default { if ($da) { $n.$seg = $wert } else { $n | Add-Member -NotePropertyName $seg -NotePropertyValue $wert } }
    }
    return $n
  }
  # Anhaengen an eine fehlende oder leere Liste: der Dienst laesst leere Listen weg (z. B. tiles bei einem neuen Tab).
  if (($i + 2 -eq $segs.Count) -and $segs[$i + 1] -eq "-" -and $aktion -eq "anhaengen" -and (-not $da -or $null -eq $n.$seg)) {
    if ($da) { $n.$seg = @($wert) } else { $n | Add-Member -NotePropertyName $seg -NotePropertyValue @($wert) }
    return $n
  }
  if (-not $da) { throw "$wo/$seg : gibt es nicht." }
  $kind = Setze $n.$seg $segs ($i + 1) $aktion $wert "$wo/$seg"
  $n.$seg = $kind
  return $n
}

# Verschiebt ein Element einer Liste. ziel: Zahl (Position in der neuen Liste, ab 0), "anfang", "ende",
# {vor: auswahl} oder {nach: auswahl} mit derselben Auswahl wie im Pfad ([name=X], [tile_id^=ab], Index).
function Verschiebe($liste, [string] $wahl, $ziel, [string] $wo) {
  $k = Waehle $liste $wahl $wo; $el = $liste[$k]
  $rest = [System.Collections.Generic.List[object]]::new(); for ($i = 0; $i -lt $liste.Count; $i++) { if ($i -ne $k) { $rest.Add($liste[$i]) } }
  $pos = $null
  if ($null -eq $ziel) { throw "Pfad $wo : wert fehlt (Zielposition: Zahl ab 0, 'anfang', 'ende', {vor: ...} oder {nach: ...})." }
  if ($ziel -is [string] -and $ziel -eq "anfang") { $pos = 0 }
  elseif ($ziel -is [string] -and $ziel -eq "ende") { $pos = $rest.Count }
  elseif ($ziel -is [int] -or $ziel -is [long] -or ($ziel -is [string] -and $ziel -match '^\d+$')) { $pos = [int]"$ziel"; if ($pos -gt $rest.Count) { throw "Pfad $wo : Position $pos gibt es nicht (0 bis $($rest.Count))." } }
  else {
    $z = if ($ziel -is [System.Collections.IDictionary]) { [pscustomobject]$ziel } else { $ziel }
    $vor = $z.PSObject.Properties["vor"]; $nach = $z.PSObject.Properties["nach"]
    if (($null -eq $vor) -eq ($null -eq $nach)) { throw "Pfad $wo : wert als Zahl, 'anfang', 'ende', {vor: auswahl} oder {nach: auswahl}." }
    $bezug = if ($vor) { "$($vor.Value)" } else { "$($nach.Value)" }
    $j = Waehle $rest.ToArray() $bezug "$wo (Bezug)"
    $pos = if ($vor) { $j } else { $j + 1 }
  }
  if ($pos -eq $k) { throw "Pfad $wo : das Element steht schon an Position $k." }
  $rest.Insert($pos, $el)
  ,($rest.ToArray())
}

# Beschriftung eines Listenelements fuer die Vorschau (name, sonst display_text, sonst Index)
function ListeFeld($liste) { $e = @(L $liste) | Select-Object -First 1; if ($e -and $e.PSObject.Properties["name"]) { "name" } else { "display_text" } }

function LeerWert($v) { $null -eq $v -or ($v -is [bool] -and -not $v) -or (($v -is [array] -or $v -is [System.Collections.IList]) -and $v.Count -eq 0) }
function SortierFeld($c) { if ($c.Contains("wert") -and "$($c.wert)") { "$($c.wert)" } else { "display_text" } }

function Wende($obj, $aenderungen) {
  foreach ($c in @(L $aenderungen)) {
    $aktion = if ($c.aktion) { "$($c.aktion)" } else { "setzen" }
    if ($aktion -notin "setzen", "anhaengen", "entfernen", "sortieren", "verschieben") { throw "aktion '$aktion' unbekannt (setzen, anhaengen, entfernen, sortieren, verschieben)." }
    if ($aktion -eq "verschieben") {
      $segs = Segmente "$($c.pfad)"
      if ($segs.Count -lt 2) { throw "Pfad $($c.pfad): verschieben braucht den Pfad auf ein Listenelement, z. B. tiles/[name=X]." }
      $elternSegs = @($segs[0..($segs.Count - 2)]); $h = Hole $obj $elternSegs
      if (-not $h.gefunden) { throw "Pfad $($c.pfad): $($h.grund)" }
      if ($h.wert -isnot [array]) { throw "Pfad $($c.pfad): das vorletzte Segment muss eine Liste sein." }
      $obj = Setze $obj $elternSegs 0 "setzen" (Verschiebe $h.wert $segs[-1] $c.wert "$($c.pfad)") ""
      continue
    }
    if ($aktion -eq "sortieren") {
      # Liste am Pfad lesen, sortiert zuruecksetzen - so gilt fuer sortieren dieselbe Pruefung wie fuer setzen.
      $segs = Segmente "$($c.pfad)"; $h = Hole $obj $segs
      if (-not $h.gefunden) { throw "Pfad $($c.pfad): $($h.grund)" }
      if ($h.wert -isnot [array]) { throw "Pfad $($c.pfad): sortieren geht nur bei Listen (Pfad auf die Liste selbst, z. B. .../childs)." }
      $obj = Setze $obj $segs 0 "setzen" (SortiereListe $h.wert (SortierFeld $c)) ""
      continue
    }
    $wert = $null
    if ($aktion -ne "entfernen") {
      if (-not ($c.Contains("wert"))) { throw "Pfad $($c.pfad): wert fehlt." }
      $wert = if ($null -eq $c.wert) { $null } else { JObj (JStr $c.wert) }   # Hashtables aus dem Aufruf -> gleiche Objektart wie der Baustein
    }
    $obj = Setze $obj (Segmente "$($c.pfad)") 0 $aktion $wert ""
  }
  $obj
}

function Pruefe($obj, [string] $baustein) {
  $fehler = [System.Collections.Generic.List[string]]::new()
  function Suche($n, [string] $wo) {
    if ($n -is [array]) {
      for ($i = 0; $i -lt $n.Count; $i++) {
        if ($null -eq $n[$i]) { $fehler.Add("$wo/$i ist null - der Dienst bricht dann die Verbindung ab.") } else { Suche $n[$i] "$wo/$i" }
      }
    } elseif ($n -is [System.Management.Automation.PSCustomObject]) {
      foreach ($p in $n.PSObject.Properties) { Suche $p.Value "$wo/$($p.Name)" }
    }
  }
  Suche $obj ""
  if ($baustein -eq "processengine") {
    foreach ($nd in @(L $obj.nodes)) {
      foreach ($p in @(L $nd.parameters.PSObject.Properties)) {
        if ($p.Value -isnot [string]) { $fehler.Add("nodes/[id=$($nd.id)]/parameters/$($p.Name) muss Text sein (eingebettetes JSON mit /# aendern).") }
      }
    }
  }
  if ($baustein -in "module", "dataquery") {
    foreach ($p in @(L $obj.parameters.PSObject.Properties)) {
      if ($p.Value -isnot [string]) { $fehler.Add("parameters/$($p.Name) muss Text sein (eingebettetes JSON mit /# aendern).") }
    }
  }
  if ($baustein -eq "triggermanager") { foreach ($f in @(L (TriggerPruefen $obj))) { $fehler.Add($f) } }   # blp-mcp-trigger.ps1
  $fehler
}

# Maskierte Werte duerfen nie zurueckgeschrieben werden: Wer eine Antwort mit *** abschreibt und als wert
# einsetzt, wuerde Geheimnisse (credentialId, encryptionSecret, ...) durch *** ersetzen.
function MaskenZahl([string] $s) { ([regex]::Matches($s, '\*\*\*')).Count }
function PruefeMasken($ist, $neu) {
  if ((MaskenZahl (JStr $neu)) -gt (MaskenZahl (JStr $ist))) {
    throw "Ein neuer Wert enthaelt '***' - das sieht nach einem abgeschriebenen, maskierten Wert aus und wuerde Zugangsdaten oder Schluessel zerstoeren. Nur die Teile aendern, die wirklich neu sind (Pfad enger setzen)."
  }
}

function BausteinFinden([string] $baustein, [string] $wer) {
  if ($BAUSTEINE.Contains($baustein) -and $BAUSTEINE[$baustein].einzel) { return "" }   # Einzelbaustein, objekt entfaellt
  if (-not $wer) { throw "objekt fehlt (ID oder Name; nur beim Auswahlbaum client/selection und bei der Feldverwaltung fieldmanager entbehrlich)." }
  switch ($baustein) {
    "processengine" { $e = Finde (Prozessliste) $wer "Prozess"; return $e.id }
    "objectmanager" { return (Finde ((Lies "objectmanager").objects) $wer "Objekt")._id }
    "client/sidebar/tab/action" { return (Finde ((Lies "client/sidebar/tab/action").tabs) $wer "Tab")._id }
    "smartsearch" { $d = Lies "smartsearch"; $l = if ($d.lists) { $d.lists } else { $d }; return (Finde $l $wer "Suchprofil")._id }
    "role" { return (Finde ((Lies "role").roles) $wer "Rolle")._id }
    "module" { return (ModulFinden $wer).module_id }
    "dataquery" { return (AddinFinden $wer).id }
    "triggermanager" { return (Finde ((Lies "triggermanager").triggers) $wer "Trigger")._id }
  }
  throw "Baustein '$baustein' wird nicht unterstuetzt: $($BAUSTEINE.Keys -join ', ')."
}

function SortiertJson($o) {
  if ($o -is [System.Collections.IDictionary]) { $h = [ordered]@{}; foreach ($k in ($o.Keys | Sort-Object)) { $h[$k] = SortiertJson $o[$k] }; return $h }
  if ($o -is [array]) { return ,@($o | ForEach-Object { SortiertJson $_ }) }
  $o
}

function ZweiSchritte([string] $name, $a, [scriptblock] $pruefen, [scriptblock] $ausfuehren) {
  if (-not $AENDERN_ERLAUBT) { throw "Aendern ist in der Umgebung $UMGEBUNG gesperrt (allowChanges in der Konfiguration$(if (-not $MEHRERE) { " oder Schalter -AendernErlauben" }), beim Paket fuer Claude Desktop der Schalter in den Einstellungen; das entscheidet ein Mensch)." }
  $ohne = [ordered]@{}; foreach ($p in $a.PSObject.Properties) { if ($p.Name -ne "freigabe") { $ohne[$p.Name] = $p.Value } }
  $key = JStr (SortiertJson $ohne)
  $plan = & $pruefen
  $jetzt = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
  if (-not $a.freigabe) {
    foreach ($t in @($script:Pending.Keys)) { if ($script:Pending[$t].ablauf -lt $jetzt) { $script:Pending.Remove($t) } }
    $tok = ([guid]::NewGuid().ToString()).Substring(0, 13)
    $script:Pending[$tok] = @{ name = $name; key = $key; fp = $plan.fp; ablauf = $jetzt + $TOKEN_SEK; umgebung = $UMGEBUNG_NAME }
    # Feld heisst "freigabe", nicht "token": Maskiere blendet alles mit "token" im Namen aus.
    return [ordered]@{ modus = "Vorschau - noch nichts geaendert"; vorschau = $plan.vorschau; warnungen = @(L $plan.warnungen); freigabe = $tok
      naechsterSchritt = "Vorschau dem Anwender zeigen. Nach Zustimmung dasselbe Werkzeug mit denselben Argumenten und freigabe=`"$tok`" aufrufen. Gueltig 5 Minuten, einmal." }
  }
  $p = $script:Pending["$($a.freigabe)"]; $script:Pending.Remove("$($a.freigabe)")
  if (-not $p) { throw "freigabe unbekannt oder schon benutzt. Bitte neue Vorschau holen (Aufruf ohne freigabe)." }
  if ($p.ablauf -lt $jetzt) { throw "freigabe abgelaufen. Bitte neue Vorschau holen." }
  if ($p.umgebung -ne $UMGEBUNG_NAME) { throw "freigabe gehoert zur Umgebung $($p.umgebung), nicht zu $UMGEBUNG_NAME. Bitte neue Vorschau in der gewuenschten Umgebung holen." }
  if ($p.name -ne $name -or $p.key -ne $key) { throw "Argumente weichen von der Vorschau ab. Bitte neue Vorschau holen." }
  if ($p.fp -ne $plan.fp) { throw "Der Baustein (oder die Bauplan-Datei) hat sich seit der Vorschau geaendert. Bitte neue Vorschau holen." }
  try { $res = & $ausfuehren $plan }
  catch { Protokoll ([ordered]@{ werkzeug = $name; argumente = $ohne; fehler = "$($_.Exception.Message)" }); throw }
  Protokoll ([ordered]@{ werkzeug = $name; argumente = $ohne; ergebnis = $res })
  [ordered]@{ modus = "ausgefuehrt"; ergebnis = $res }
}

# ---------- Werkzeuge ----------

Werkzeug "blp_read_path" ("Liest den Wert an einem Pfad eines Bausteins (gleiche Pfadsprache wie blp_change), z. B. 'nodes/[id^=23d05bc3]/parameters/Module.Elo.ActionNode.EloAs/#/AsDefinitions/0' " +
  "oder beim Auswahlbaum (client/selection, ohne objekt) 'selections/[name=Einkauf]/childs/[name=Rechnung]', bei der Feldverwaltung (fieldmanager, ohne objekt) 'parameters/[name=ECMServer]/value'. Zum Vorbereiten von Aenderungen.") @{
  baustein = @{ type = "string"; enum = @($BAUSTEINE.Keys) }
  objekt = @{ type = "string"; description = "ID oder Name des Bausteins (Prozess, Objekt, Tab, Suchprofil, Rolle, Modul, Datenabfrage-Add-in wie SQL, Trigger); entfaellt bei client/selection und fieldmanager" }
  pfad = @{ type = "string" } } @("baustein", "pfad") {
  param($a)
  $id = BausteinFinden $a.baustein $a.objekt
  $o = JObj (Blp-Get (P (BausteinPfad $a.baustein $id)))
  $h = Hole $o (Segmente $a.pfad)
  if (-not $h.gefunden) { throw "Pfad nicht gefunden: $($h.grund)" }
  [ordered]@{ baustein = $a.baustein; id = $id; name = (BausteinName $o $a.baustein); version = $o._version; pfad = $a.pfad; wert = $h.wert }
}

# Plan und Ausfuehrung einer Pfad-Aenderung - gemeinsam fuer blp_change und blp_add_tile.
# Rollen/Situationen, deren Tab-Eintraege eine Kachel (action_id = tile_id) nennen
function RollenMitKachel([string] $tileId) {
  foreach ($r in @(L (Lies "role").roles)) {
    foreach ($si in @(L $r.situations)) {
      foreach ($at in @(L $si.action_tabs)) {
        if (@(L $at.actions | Where-Object { $_.action_id -eq $tileId }).Count) { "$($r.name) / $($si.name)" }
      }
    }
  }
}

function AenderungPlan([string] $baustein, [string] $objekt, $aenderungen, [string] $aktionText) {
  if (-not $BAUSTEINE.Contains($baustein)) { throw "Baustein '$baustein' nicht freigegeben." }
  if (@(L $aenderungen).Count -eq 0) { throw "aenderungen ist leer." }
  $id = BausteinFinden $baustein $objekt
  $roh = Blp-Get (P (BausteinPfad $baustein $id)); $ist = JObj $roh
  $neu = Wende (Kopie $ist) $aenderungen
  $fehler = @(L (Pruefe $neu $baustein))
  if ($fehler.Count) { throw ("Aenderung ergaebe einen ungueltigen Baustein:`n- " + ($fehler -join "`n- ")) }
  PruefeMasken $ist $neu
  $zeilen = foreach ($c in @(L $aenderungen)) {
    $segs = Segmente "$($c.pfad)"; $vor = Hole $ist $segs; $nach = Hole $neu $segs
    if ("$($c.aktion)" -eq "verschieben") {
      $es = @($segs[0..($segs.Count - 2)]); $lv = (Hole $ist $es).wert; $ln = (Hole $neu $es).wert; $f = ListeFeld $lv
      [ordered]@{ pfad = $c.pfad; aktion = "verschieben"; bisher = (Kurz (ListenText $lv $f) 3000); neu = (Kurz (ListenText $ln $f) 3000) }
      continue
    }
    if ("$($c.aktion)" -eq "sortieren") {
      # Reihenfolge zeigen statt der ganzen Liste
      $f = SortierFeld $c
      [ordered]@{ pfad = $c.pfad; aktion = "sortieren nach $f"; bisher = (Kurz (ListenText $vor.wert $f) 3000); neu = (Kurz (ListenText $nach.wert $f) 3000) }
      continue
    }
    [ordered]@{ pfad = $c.pfad; aktion = $(if ($c.aktion) { $c.aktion } else { "setzen" })
      bisher = $(if ($vor.gefunden) { Kurz $vor.wert 500 } else { "(nicht vorhanden)" }); neu = $(if ($nach.gefunden) { Kurz $nach.wert 500 } elseif ("$($c.aktion)" -eq "anhaengen") { Kurz $c.wert 800 } else { "(entfernt)" }) }
  }
  $warn = @()
  if (-not $BAUSTEINE[$baustein].erprobt) { $warn += "Baustein '$baustein' wurde bisher noch nie per API geaendert - Ergebnis im Designer pruefen." }
  if ($baustein -eq "client/sidebar/tab/action") {
    foreach ($c in @(L $aenderungen | Where-Object { "$($_.aktion)" -eq "entfernen" })) {
      $weg = (Hole $ist (Segmente "$($c.pfad)")).wert
      if ($weg -and $weg.PSObject.Properties["tile_id"]) {
        $r = @(RollenMitKachel $weg.tile_id)
        if ($r.Count) { $warn += "Kachel '$($weg.name)' [$($weg.tile_id)] steht in $($r.Count) Rolleneintrag/-eintraegen: $(($r | Select-Object -First 10) -join '; '). Bisher beobachtet: nach dem Entfernen standen in den Rollen nur noch die verbliebenen Kacheln; ob der Dienst sie mit entfernt hat, zeigt das Ergebnis (rollenEintraege). Bleiben welche stehen: danach mit blp_change baustein=role aufraeumen." }
      }
    }
  }
  if ((JStr $ist) -eq (JStr $neu)) { throw "Keine Aenderung - alle Werte sind schon so." }
  if ($BAUSTEINE[$baustein].direkt) {
    # Gesperrt heisst bei Modulen meist: ein Speichern mit veraltetem Token ist gescheitert. Erfolgreiches Speichern hebt die Sperre auf.
    if ($ist._locked) { $warn += "$($BAUSTEINE[$baustein].text) steht als gesperrt von $($ist._locked_by_user) seit $($ist._locked_on) (meist ein gescheitertes Speichern). Speichern hebt die Sperre auf - vorher klaeren, ob gerade jemand im Designer daran arbeitet." }
    $warn += "Modulkonfigurationen und Datenabfragen kennen kein checkout/undo: Speichern ist sofort festgeschrieben (neue Hauptversion). Vorher wird eine Sicherung geschrieben; zurueck mit blp_module_restore."
    $warn += $(if ($baustein -eq "dataquery") { "Die Datenabfragen gelten fuer das ganze Projekt, also fuer alle Prozesse, Gruppenabfragen und Objekte, die sie benutzen (Verwendung im Designer pruefen)." } else { "Die Modulkonfiguration gilt fuer das ganze Projekt, also fuer alle Prozesse, die das Modul benutzen." })
  }
  $warn += "Wirksam erst nach Veroeffentlichen im Designer."
  @{ vorschau = [ordered]@{ aktion = $(if ($aktionText) { $aktionText } else { "$($BAUSTEINE[$baustein].text) aendern" }); baustein = $baustein; id = $id; name = (BausteinName $ist $baustein); version = $ist._version; umgebung = $UMGEBUNG; aenderungen = @($zeilen) }
     warnungen = $warn; fp = "$id|$($ist._version)|$($ist._last_modified_date)"; id = $id; roh = $roh }
}

function AenderungAusfuehren([string] $b, $plan, $aenderungen) {
  $id = $plan.id; $adr = BausteinPfad $b $id
  New-Item -ItemType Directory -Force $SICHERUNG | Out-Null
  # Version und Millisekunden im Namen: zwei Aenderungen in derselben Sekunde ueberschrieben sonst die erste Sicherung (Befund 12.11.2026)
  $vers = "$((JObj $plan.roh)._version)" -replace '[^0-9.]', ''
  $sich = Join-Path $SICHERUNG ("{0}-{1}-v{2}-{3}-vorher.json" -f ($b -replace '/', '_'), $(if ($id) { $id -replace '/', '_' } else { "einzel" }), $vers, (Get-Date).ToString("yyyyMMdd-HHmmss-fff"))
  [IO.File]::WriteAllText($sich, $plan.roh, [Text.UTF8Encoding]::new($false))
  $ist = JObj $plan.roh
  if ($BAUSTEINE[$b].direkt) {
    # Modulkonfiguration / Datenabfragen: ohne checkout, direkt mit dem Lesetoken aus dem frischen GET (plan.roh) speichern.
    $neu = Wende (Kopie $ist) $aenderungen
    $fehler = @(L (Pruefe $neu $b)); if ($fehler.Count) { throw ("Pruefung: " + ($fehler -join "; ")) }
    PruefeMasken $ist $neu
    try { $null = Blp-Send "POST" (P $adr) (JStr $neu) }
    catch {
      $fehlerText = "$($_.Exception.Message) - nichts gespeichert."
      try { $jetzt = JObj (Blp-Get (P $adr)); if ($jetzt._locked) { $fehlerText += " $($BAUSTEINE[$b].text) steht jetzt als gesperrt ($($jetzt._locked_by_user)); ein erfolgreiches Speichern (neue Vorschau, dann ausfuehren) hebt das auf." } } catch {}
      throw $fehlerText
    }
  } else {
  $wkText = Blp-Send "POST" (P "$adr/checkout") (JStr @{ _read_token = $ist._read_token })
  $wk = JObj $wkText
  if (-not $wk._read_token) { throw "checkout lieferte keine Arbeitskopie: $(Kurz $wkText 300)" }
  $token = $wk._read_token
  try {
    $neu = Wende $wk $aenderungen
    $fehler = @(L (Pruefe $neu $b)); if ($fehler.Count) { throw ("Pruefung nach checkout: " + ($fehler -join "; ")) }
    $gespeichert = JObj (Blp-Send "POST" (P $adr) (JStr $neu))
    if ($gespeichert._read_token) { $token = $gespeichert._read_token }
    $null = Blp-Send "POST" (P "$adr/commit") (JStr @{ _read_token = $token })
  } catch {
    $fehlerText = "$($_.Exception.Message)"
    try { Blp-Send "POST" (P "$adr/undo") (JStr @{ _read_token = $token }) | Out-Null; $fehlerText += " (Arbeitskopie per undo verworfen)" }
    catch { $fehlerText += " (undo fehlgeschlagen: $($_.Exception.Message) - Baustein evtl. noch ausgecheckt, im Designer pruefen)" }
    throw $fehlerText
  }
  }
  $nach = JObj (Blp-Get (P $adr)); $abweichung = @()   # mit -DateKind String, sonst wirken Datumstexte veraendert
  foreach ($c in @(L $aenderungen)) {
    $segs = Segmente "$($c.pfad)"
    if ("$($c.aktion)" -eq "anhaengen") { continue }
    if ("$($c.aktion)" -eq "sortieren") {
      $h = Hole $nach $segs; $f = SortierFeld $c
      if (-not $h.gefunden -or (ListenText $h.wert $f) -ne (ListenText (SortiereListe $h.wert $f) $f)) { $abweichung += "$($c.pfad) ist nach dem Speichern nicht sortiert" }
      continue
    }
    if ("$($c.aktion)" -eq "verschieben") {
      # Reihenfolge der ganzen Liste gegen die geplante vergleichen (der Wert am Pfad ist ja das verschobene Element, nicht das Ziel)
      $es = @($segs[0..($segs.Count - 2)]); $soll = (Hole (Wende (JObj $plan.roh) $aenderungen) $es).wert; $ist2 = (Hole $nach $es).wert; $f = ListeFeld $soll
      if ((ListenText $ist2 $f) -ne (ListenText $soll $f)) { $abweichung += "$($c.pfad): Reihenfolge nach dem Speichern anders als geplant" }
      continue
    }
    $h = Hole $nach $segs
    # Entfernen: bei Name oder Auswahl [..] darf der Pfad danach nicht mehr gefunden werden; bei einem Index rueckt das naechste Element nach.
    if ("$($c.aktion)" -eq "entfernen") { if ($h.gefunden -and ($segs[-1] -notmatch '^\d+$')) { $abweichung += "$($c.pfad) noch vorhanden" }; continue }
    # false und leere Listen laesst der Dienst beim Speichern weg (z. B. include=false am Auswahlbaum) - fehlt dann = richtig.
    if (-not $h.gefunden -and (LeerWert $c.wert) -and $segs[-1] -notmatch '^(\d+|\[.*\])$') { continue }
    if (-not $h.gefunden -or (JStr $h.wert) -ne (JStr (JObj (JStr $c.wert)))) { $abweichung += "$($c.pfad) weicht nach dem Speichern ab" }
  }
  [ordered]@{ baustein = $b; id = $id; name = (BausteinName $nach $b); versionVorher = $ist._version; versionNachher = $nach._version
    kontrolle = $(if ($abweichung.Count) { $abweichung } else { "alle Werte wie gewuenscht" }); sicherung = $sich; nachher = $nach
    danach = "Im Designer veroeffentlichen, erst dann sieht die Sidebar die Aenderung." }
}

Werkzeug "blp_change" ("Aendert einen BLP-Baustein gezielt ueber Pfade (zweistufig: Vorschau mit bisher/neu, dann mit freigabe ausfuehren). " +
  "Bausteine: processengine, objectmanager, client/sidebar/tab/action, smartsearch, role, client/selection (Auswahlbaum, ohne objekt), " +
  "fieldmanager (Feldverwaltung, ohne objekt; Parameter wie ECMServer gelten fuer jeden Prozesslauf, Pfad z. B. parameters/[name=ECMServer]/value), " +
  "module (Modulkonfiguration, objekt = Modulname wie Validation oder AI.Foundation; Pfad z. B. parameters/Module.Document.Processing.Config/#/validatorConfig/...; " +
  "ohne checkout/undo sofort festgeschrieben, Sicherung vorher, zurueck mit blp_module_restore), " +
  "dataquery (Datenabfragen eines Add-ins, objekt = SQL, GroupQueries, OleDb ...; Pfad wie ihn blp_dataquery nennt, z. B. " +
  "parameters/Module.DataConnect.DataQuery.SQL.Config/#/Sources/[Name=ERP-Database]/DataQueries/[Name=ERP_Customer]/DataQueryString; gleicher Speicherweg wie module), " +
  "triggermanager (Zeitplan-Trigger, objekt = Triggername oder ID aus blp_triggers; Pfade z. B. enabled, schedule/repeat/every, schedule/time_range/end/hour, schedule/weekdays/sat). " +
  "Pfad: Segmente mit '/', Listen per Index oder [feld=wert]/[feld^=anfang], '#' = in eingebettetes JSON, '/-' + aktion anhaengen = neues Element, " +
  "aktion sortieren = Liste am Pfad alphabetisch (de-DE) nach Feld wert (Standard display_text), z. B. selections/[name=Einkauf]/childs. " +
  "aktion verschieben = Element am Pfad an eine andere Stelle derselben Liste, wert = Position ab 0, 'anfang', 'ende', {vor: '[name=X]'} oder {nach: '[name=X]'}, " +
  "z. B. Kachel im Tab: baustein client/sidebar/tab/action, objekt = Tab, pfad tiles/[name=Kachel]. Kachel entfernen: aktion entfernen, pfad tiles/[name=Kachel]; die Vorschau nennt Rolleneintraege dieser Kachel. " +
  "Ablauf: Sicherung, checkout, Aenderung, Pruefung (keine null in Listen, Prozessparameter nur Text), speichern, commit, nachlesen; bei Fehler undo. " +
  "Veroeffentlichen macht ein Mensch im Designer. Nur in Umgebungen mit allowChanges.") @{
  baustein = @{ type = "string"; enum = @($BAUSTEINE.Keys) }
  objekt = @{ type = "string"; description = "ID oder Name (bei module: Modulname oder Modul-ID; bei dataquery: Add-in wie SQL oder GroupQueries; bei triggermanager: Triggername); entfaellt bei client/selection und fieldmanager" }
  aenderungen = @{ type = "array"; description = "Liste von {pfad, wert, aktion}"; items = @{ type = "object"; properties = @{
      pfad = @{ type = "string" }; wert = @{ description = "Neuer Wert (beliebiges JSON); entfaellt bei entfernen; bei sortieren das Feld (Standard display_text)" }
      aktion = @{ type = "string"; enum = @("setzen", "anhaengen", "entfernen", "sortieren", "verschieben") } }; required = @("pfad") } }
  freigabe = @{ type = "string"; description = "Leer fuer die Vorschau; zum Ausfuehren der Freigabe-Code aus der Vorschau" } } @("baustein", "aenderungen") {
  param($a)
  ZweiSchritte "blp_change" $a { AenderungPlan "$($a.baustein)" "$($a.objekt)" $a.aenderungen "" } {
    param($plan)
    $r = AenderungAusfuehren "$($a.baustein)" $plan $a.aenderungen
    if ("$($a.baustein)" -eq "client/sidebar/tab/action") {
      $ist = JObj $plan.roh; $rest = @()
      foreach ($c in @(L $a.aenderungen | Where-Object { "$($_.aktion)" -eq "entfernen" })) {
        $weg = (Hole $ist (Segmente "$($c.pfad)")).wert
        if ($weg -and $weg.PSObject.Properties["tile_id"]) { $rest += @(RollenMitKachel $weg.tile_id | ForEach-Object { "$($weg.name): $_" }) }
      }
      if (@(L $a.aenderungen | Where-Object { "$($_.aktion)" -eq "entfernen" }).Count) { $r.rollenEintraege = $(if ($rest.Count) { $rest } else { "keine mehr" }) }
    }
    $r.Remove("nachher"); $r
  }
} -Schreibt

# ---------- Neuanlage ----------

# Feste GUID aus einem Text (gleiche Eingabe -> gleiche ID), damit Vorschau und Ausfuehrung dieselbe ID zeigen.
function FesteGuid([string] $text) {
  $h = [System.Security.Cryptography.MD5]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes("blp-mcp." + $text))
  $h[6] = ($h[6] -band 0x0f) -bor 0x30; $h[8] = ($h[8] -band 0x3f) -bor 0x80   # Version 3, RFC-4122
  $x = ($h | ForEach-Object { $_.ToString("x2") }) -join ""
  "{0}-{1}-{2}-{3}-{4}" -f $x.Substring(0, 8), $x.Substring(8, 4), $x.Substring(12, 4), $x.Substring(16, 4), $x.Substring(20, 12)
}

function Sprachcode([string] $prefix, [string] $name) {
  $n = $name.ToUpperInvariant() -replace 'Ä', 'AE' -replace 'Ö', 'OE' -replace 'Ü', 'UE' -replace 'ß', 'SS' -replace '[^A-Z0-9]+', '_'
  "$prefix" + $n.Trim('_')
}

function Prozessordner {
  $d = Lies "processengine"; $out = @()
  foreach ($art in "server_processes", "client_processes", "sub_processes", "templates") {
    foreach ($o in @(L $d.$art)) { $out += [pscustomobject]@{ id = $o._id; name = $o.name; art = $art } }
  }
  $out
}

function KachelFinden([string] $wer) {
  # sucht eine Kachel (tile_id oder Name) in allen Tabs und Objekten
  $treffer = @()
  foreach ($t in @(L (Lies "client/sidebar/tab/action").tabs)) { foreach ($k in @(L $t.tiles)) { if ($k.tile_id -eq $wer -or $k.tile_id -like "$wer*" -or $k.name -eq $wer) { $treffer += [pscustomobject]@{ kachel = $k; wo = "Tab $($t.name)" } } } }
  foreach ($o in @(L (Lies "objectmanager").objects)) { foreach ($k in @(L $o.tiles)) { if ($k.tile_id -eq $wer -or $k.tile_id -like "$wer*" -or $k.name -eq $wer) { $treffer += [pscustomobject]@{ kachel = $k; wo = "Objekt $($o.name)" } } } }
  if ($treffer.Count -eq 0) { throw "Vorlage-Kachel nicht gefunden: $wer" }
  # Dieselbe Kachel (gleiche tile_id) kann in mehreren Tabs stecken, z. B. in einer Tab-Kopie - dann ist es egal, welche.
  if (@($treffer | ForEach-Object { $_.kachel.tile_id } | Select-Object -Unique).Count -eq 1) { return $treffer[0] }
  if ($treffer.Count -gt 1) { throw "Vorlage-Kachel mehrdeutig: " + (($treffer | ForEach-Object { "$($_.kachel.name) [$($_.kachel.tile_id)] in $($_.wo)" }) -join "; ") + " - tile_id angeben." }
  $treffer[0]
}

Werkzeug "blp_create_process" ("Legt einen neuen BLP-Prozess als Kopie eines vorhandenen an (zweistufig): PUT processengine mit der ganzen Definition, " +
  "nicht 'duplicate' (der Klon kaeme ohne Namen/Ordner an und waere im Designer unsichtbar). Optional Pfad-Aenderungen an der Kopie (gleiche Pfadsprache wie blp_change). Nur in Umgebungen mit allowChanges.") @{
  vorlage = @{ type = "string"; description = "Prozess, der kopiert wird (ID oder Name)" }
  name = @{ type = "string"; description = "Name des neuen Prozesses, z. B. 'Rechnung pruefen (Kopie)'" }
  ordner = @{ type = "string"; description = "Ordner-ID oder -Name; Standard: Ordner der Vorlage" }
  aenderungen = @{ type = "array"; description = "Optional: Liste von {pfad, wert, aktion} fuer die Kopie"; items = @{ type = "object" } }
  freigabe = @{ type = "string" } } @("vorlage", "name") {
  param($a)
  ZweiSchritte "blp_create_process" $a {
    $q = Finde (Prozessliste) $a.vorlage "Prozess"
    $name = "$($a.name)".Trim(); if (-not $name) { throw "name ist leer." }
    if (@(L (Prozessliste) | Where-Object { $_.name -eq $name }).Count) { throw "Es gibt schon einen Prozess '$name'." }
    $ordnerListe = Prozessordner
    $ordner = if ($a.ordner) { Finde $ordnerListe "$($a.ordner)" "Ordner" } else { $ordnerListe | Where-Object { $_.name -eq $q.ordner -and $_.art -like "$($q.art)*" } | Select-Object -First 1 }
    if (-not $ordner) { throw "Ordner nicht bestimmbar - ordner angeben." }
    $roh = Blp-Get (P "processengine/$($q.id)"); $src = JObj $roh
    $def = [pscustomobject][ordered]@{ internal_id = "00000000-0000-0000-0000-000000000000"; type = $src.type; name = $name; folder = $ordner.id
      nodes = $src.nodes; connectors = $src.connectors; childs = $src.childs; options = $src.options }
    $zeilen = @()
    if (@(L $a.aenderungen).Count) {
      $vorher = Kopie $def
      $def = Wende $def $a.aenderungen
      $zeilen = foreach ($c in @(L $a.aenderungen)) { $s = Segmente "$($c.pfad)"; $v = Hole $vorher $s; $n = Hole $def $s
        [ordered]@{ pfad = $c.pfad; bisher = $(if ($v.gefunden) { Kurz $v.wert 300 } else { "(nicht vorhanden)" }); neu = $(if ($n.gefunden) { Kurz $n.wert 300 } else { "(entfernt)" }) } }
    }
    $fehler = @(L (Pruefe $def "processengine")); if ($fehler.Count) { throw ("Neuer Prozess waere ungueltig:`n- " + ($fehler -join "`n- ")) }
    @{ vorschau = [ordered]@{ aktion = "Prozess anlegen"; name = $name; vorlage = "$($q.name) [$($q.id)] v$($q.version)"; ordner = "$($ordner.name) [$($ordner.id)]"
         knoten = @(L $def.nodes).Count; verbindungen = @(L $def.connectors).Count; aenderungen = @($zeilen); umgebung = $UMGEBUNG }
       warnungen = @("Der neue Prozess wird erst nach Veroeffentlichen im Designer wirksam; eine Kachel dazu mit blp_add_tile.")
       fp = "neu|$name|$($q.id)|$($q.version)"; def = $def; name = $name }
  } {
    param($plan)
    $antwort = Blp-Send "PUT" (P "processengine") (JStr $plan.def)
    $neu = $null; try { $neu = JObj $antwort } catch {}
    $script:Prozessliste = $null
    $p = @(L (Prozessliste) | Where-Object { $_.name -eq $plan.name })
    if ($p.Count -ne 1) { throw "Anlage unklar: $($p.Count) Prozesse '$($plan.name)' gefunden. Antwort: $(Kurz $antwort 300)" }
    $chk = JObj (Blp-Get (P "processengine/$($p[0].id)"))
    [ordered]@{ id = $p[0].id; name = $chk.name; version = $chk._version; ordner = $p[0].ordner; knoten = @(L $chk.nodes).Count; verbindungen = @(L $chk.connectors).Count
      danach = "Im Designer pruefen und veroeffentlichen. Kachel mit blp_add_tile anlegen." }
  }
} -Schreibt

# ---------- Prozessordner ----------
# Designer-API (Bundle index-ddc35882.js, Aktionen process/folder/create|update|delete, belegt 04.12.2026):
#   PUT    processengine/folder        Rumpf {name, type} -> neuer Ordner (type 0 Server, 1 Client, 2 Teilprozess, 3 Vorlage)
#   POST   processengine/folder/<id>   umbenennen ({...ordner, processes: []}); DELETE loescht samt Prozessen (bietet der MCP nicht an)
# Verschieben gibt es als eigene Route nicht: Der Designer speichert den Prozess mit neuem "folder" (checkout, speichern, commit).
$ORDNER_ART = [ordered]@{ server = 0; client = 1; teilprozess = 2; vorlage = 3 }
$ORDNER_LISTE = [ordered]@{ server_processes = 0; client_processes = 1; sub_processes = 2; templates = 3 }

function OrdnerMitTyp {
  $d = Lies "processengine"; $out = @()
  foreach ($art in $ORDNER_LISTE.Keys) {
    foreach ($o in @(L $d.$art)) { $out += [pscustomobject]@{ id = $o._id; name = $o.name; type = $ORDNER_LISTE[$art]; art = $art; prozesse = @(L $o.processes).Count } }
  }
  $out
}
function OrdnerArtText([int] $t) { foreach ($k in $ORDNER_ART.Keys) { if ($ORDNER_ART[$k] -eq $t) { return $k } }; "Typ $t" }

Werkzeug "blp_create_folder" ("Legt einen Prozessordner im Designer an (zweistufig; PUT processengine/folder), z. B. einen eigenen Ordner fuer die Server-Prozesse eines Projekts. " +
  "Prozesse danach mit blp_move_process hineinschieben. Nur in Umgebungen mit allowChanges.") @{
  name = @{ type = "string"; description = "Name des Ordners, z. B. 'Kundenportal'" }
  art = @{ type = "string"; enum = @($ORDNER_ART.Keys); description = "Art der Prozesse im Ordner, Standard server" }
  freigabe = @{ type = "string" } } @("name") {
  param($a)
  ZweiSchritte "blp_create_folder" $a {
    $name = "$($a.name)".Trim(); if (-not $name) { throw "name ist leer." }
    $art = if ($a.art) { "$($a.art)" } else { "server" }
    if (-not $ORDNER_ART.Contains($art)) { throw "art '$art': server, client, teilprozess oder vorlage." }
    $typ = $ORDNER_ART[$art]; $liste = @(OrdnerMitTyp)
    $gleich = @($liste | Where-Object { $_.type -eq $typ -and $_.name -eq $name })
    if ($gleich.Count) { throw "Es gibt schon einen Ordner '$name' ($art) [$($gleich[0].id)] mit $($gleich[0].prozesse) Prozess(en) - Prozesse mit blp_move_process hineinschieben." }
    $daneben = @($liste | Where-Object { $_.type -eq $typ } | ForEach-Object { "$($_.name) ($($_.prozesse))" })
    @{ vorschau = [ordered]@{ aktion = "Prozessordner anlegen"; name = $name; art = $art; typ = $typ; vorhandeneOrdner = $daneben; umgebung = $UMGEBUNG }
       warnungen = @("Der Ordner ist leer, bis Prozesse mit blp_move_process hineinkommen. Im Designer nach Neuladen sichtbar.")
       fp = "neu|$name|$typ|$($liste.Count)"; name = $name; typ = $typ }
  } {
    param($plan)
    $antwort = Blp-Send "PUT" (P "processengine/folder") (JStr ([ordered]@{ name = $plan.name; type = $plan.typ }))
    $script:Prozessliste = $null
    $o = @(OrdnerMitTyp | Where-Object { $_.type -eq $plan.typ -and $_.name -eq $plan.name })
    if ($o.Count -ne 1) { throw "Anlage unklar: $($o.Count) Ordner '$($plan.name)' gefunden. Antwort: $(Kurz $antwort 300)" }
    [ordered]@{ id = $o[0].id; name = $o[0].name; art = (OrdnerArtText $o[0].type)
      danach = "Prozesse mit blp_move_process prozesse=[...] ordner='$($plan.name)' verschieben, dann im Designer veroeffentlichen." }
  }
} -Schreibt

Werkzeug "blp_move_process" ("Verschiebt Prozesse in einen anderen Prozessordner derselben Art (zweistufig). Je Prozess wie im Designer: Sicherung, checkout, folder setzen, speichern, commit, nachlesen. " +
  "ID, Name, Knoten und Trigger bleiben, die Version steigt. Ordner neu anlegen mit blp_create_folder. Wirksam erst nach Veroeffentlichen. Nur in Umgebungen mit allowChanges.") @{
  prozesse = @{ type = "array"; items = @{ type = "string" }; description = "Prozesse (ID oder Name), hoechstens 20" }
  ordner = @{ type = "string"; description = "Zielordner (ID oder Name)" }
  freigabe = @{ type = "string" } } @("prozesse", "ordner") {
  param($a)
  ZweiSchritte "blp_move_process" $a {
    $wer = @(L $a.prozesse | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    if ($wer.Count -eq 0) { throw "prozesse ist leer." }
    if ($wer.Count -gt 20) { throw "Hoechstens 20 Prozesse je Aufruf." }
    $ziel = Finde @(OrdnerMitTyp) "$($a.ordner)" "Ordner"
    $plaene = @(); $zeilen = @(); $fps = @()
    foreach ($w in $wer) {
      $q = Finde (Prozessliste) $w "Prozess"
      if (@($plaene | Where-Object { $_.id -eq $q.id }).Count) { throw "Prozess '$($q.name)' steht doppelt in prozesse." }
      $def = JObj (Blp-Get (P "processengine/$($q.id)"))
      if ("$($def.folder)" -eq "$($ziel.id)") { throw "Prozess '$($q.name)' liegt schon in '$($ziel.name)'." }
      if ([int] $def.type -ne [int] $ziel.type) { throw "Prozess '$($q.name)' ist $(OrdnerArtText ([int] $def.type)), Ordner '$($ziel.name)' ist $(OrdnerArtText ([int] $ziel.type)) - nur innerhalb derselben Art verschieben." }
      if ($def._locked) { throw "Prozess '$($q.name)' ist ausgecheckt von $($def._locked_by_user) seit $($def._locked_on) - erst im Designer klaeren." }
      $p = AenderungPlan "processengine" $q.id @(@{ pfad = "folder"; wert = "$($ziel.id)" }) "Prozess verschieben"
      $plaene += [pscustomobject]@{ id = $q.id; name = $q.name; plan = $p }
      $fps += $p.fp
      $zeilen += [ordered]@{ prozess = "$($q.name) [$($q.id)] v$($q.version)"; von = $q.ordner; nach = $ziel.name }
    }
    @{ vorschau = [ordered]@{ aktion = "Prozesse verschieben"; ziel = "$($ziel.name) [$($ziel.id)], $(OrdnerArtText $ziel.type)"; prozesse = $zeilen; umgebung = $UMGEBUNG }
       warnungen = @("Je Prozess eine neue Version (checkout, speichern, commit), vorher Sicherung. Trigger und Kacheln verweisen auf die Prozess-ID und laufen weiter.",
                     "Wirksam erst nach Veroeffentlichen im Designer.")
       fp = ($fps -join ";"); plaene = $plaene; zielId = "$($ziel.id)" }
  } {
    param($plan)
    $erg = @()
    foreach ($x in $plan.plaene) {
      try {
        $r = AenderungAusfuehren "processengine" $x.plan @(@{ pfad = "folder"; wert = $plan.zielId })
        $erg += [ordered]@{ prozess = $x.name; versionVorher = $r.versionVorher; versionNachher = $r.versionNachher; kontrolle = $r.kontrolle; sicherung = $r.sicherung }
      } catch {
        $erg += [ordered]@{ prozess = $x.name; fehler = "$($_.Exception.Message)" }
        break
      }
    }
    $script:Prozessliste = $null
    $o = [ordered]@{ ergebnis = $erg }
    if (@($erg | Where-Object { $_.fehler }).Count) { $o.hinweis = "Abgebrochen beim ersten Fehler; die Prozesse davor sind verschoben, die danach nicht." }
    $o.danach = "Im Designer veroeffentlichen."
    $o
  }
} -Schreibt

$START_WARTEN_SEK = 20

# Veroeffentlichte Prozesse laut Prozessdienst (eigene IDs, Namen wie im Designer)
function Prozessdienst-Prozesse {
  if (-not $PROZESSDIENST) { throw "Keine Adresse des Prozessdienstes: processUrl in der Konfiguration setzen (z. B. https://<server>:30003; leer = Port zwei ueber authUrl)." }
  $o = Blp-Get "$PROZESSDIENST/api/v1/process" | ConvertFrom-Json -Depth 50
  $liste = @()
  foreach ($pj in @(L $o.projects)) {
    foreach ($q in @(L $pj.processes)) { $liste += [pscustomobject]@{ id = "$($q.id)"; name = "$($q.name)"; version = "$($q.version)"; projekt = "$($pj.name)" } }
  }
  if ($liste.Count -eq 0) { throw "Der Prozessdienst $PROZESSDIENST meldet keine veroeffentlichten Prozesse." }
  $liste
}

Werkzeug "blp_start_process" ("Startet einen veroeffentlichten Prozess einmal auf dem Prozessdienst (zweistufig), wie im Designer Werkzeuge > Einen Prozess starten > Prozess ohne Datei ausfuehren. " +
  "Echter Lauf mit allen Wirkungen (schreibt, verschickt, legt an), es laeuft die veroeffentlichte Version, nicht der Entwurf. Ergebnis danach mit blp_reports. Nur in Umgebungen mit allowChanges.") @{
  prozess = @{ type = "string"; description = "Prozess: Name wie im Designer (oder eindeutiger Namensteil) oder ID aus dem Prozessdienst" }
  freigabe = @{ type = "string" } } @("prozess") {
  param($a)
  ZweiSchritte "blp_start_process" $a {
    $w = "$($a.prozess)".Trim(); if (-not $w) { throw "prozess ist leer." }
    $q = Finde @(Prozessdienst-Prozesse) $w "Veroeffentlichter Prozess"
    $warn = @("Echter Lauf auf dem Prozessdienst $PROZESSDIENST mit allen Wirkungen des Prozesses (Daten schreiben, Mails, Dateien). Nicht rueckgaengig zu machen.",
              "Es laeuft die veroeffentlichte Version $($q.version); Aenderungen im Entwurf seit dem Veroeffentlichen gelten nicht.")
    $trig = @(); $entwurf = $null
    try {
      $d = @(L (Prozessliste) | Where-Object { $_.name -eq $q.name })
      if ($d.Count -eq 1) {
        $entwurf = "v$($d[0].version) [$($d[0].id)]"
        $trig = @(L (Triggerliste) | Where-Object { "$($_._process)" -eq "$($d[0].id)" } | ForEach-Object { "$($_.name): $(if ($_.enabled) { 'aktiv' } else { 'inaktiv' }), $(ZeitplanText $_.schedule)" })
        if ($trig.Count) { $warn += "Der Prozess hat Trigger; ein Lauf zur selben Zeit kann sich mit dem Start hier ueberschneiden." }
      }
    } catch { $warn += "Designer-Stand und Trigger nicht lesbar: $($_.Exception.Message)" }
    @{ vorschau = [ordered]@{ aktion = "Prozess einmal starten"; prozess = $q.name; projekt = $q.projekt; idProzessdienst = $q.id; versionVeroeffentlicht = $q.version
                                entwurfImDesigner = $entwurf; trigger = $trig; umgebung = $UMGEBUNG }
       warnungen = $warn; fp = "$($q.id)|$($q.version)"; q = $q }
  } {
    param($plan)
    $q = $plan.q
    $url = "$PROZESSDIENST/api/v1/process/$([Uri]::EscapeDataString($q.projekt))/$([Uri]::EscapeDataString($q.name))/start"
    $body = '{"fields":{},"data_fields":{},"variables":{}}'
    # Der Prozessdienst antwortet erst am Laufende (05.12.2026: 7 min). Nicht so lange blockieren:
    # Nach kurzer Wartezeit gilt der Start als abgeschickt, der Lauf geht auf dem BLP weiter.
    $gestartet = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    try { $antwort = Blp-Send "POST" $url $body "application/x-www-form-urlencoded" $START_WARTEN_SEK }
    catch {
      if ("$($_.Exception.Message)" -notmatch "Timeout|timed out|canceled|abgebrochen") { throw }
      return [ordered]@{ gestartet = "$($q.name) v$($q.version)"; gestartetUm = $gestartet
        antwort = "Keine Antwort in $START_WARTEN_SEK s - normal: Der Prozessdienst antwortet erst, wenn der Lauf fertig ist. Der Lauf geht auf dem BLP weiter."
        danach = "Ergebnis mit blp_reports (prozess '$($q.name)', seit gestartetUm); der Bericht erscheint erst nach dem Laufende." }
    }
    $kurz = "$antwort"; if ($kurz.Length -gt 1500) { $kurz = $kurz.Substring(0, 1500) + " ..." }
    $erg = $null; try { $erg = $antwort | ConvertFrom-Json -Depth 20 } catch {}
    [ordered]@{ gestartet = "$($q.name) v$($q.version)"; gestartetUm = $gestartet; antwort = $(if ($erg -and $kurz.Length -le 1500) { $erg } else { $kurz })
      danach = "Lauf mit blp_reports pruefen (prozess '$($q.name)', seit gestartetUm). Lange Prozesse laufen nach dieser Antwort weiter." }
  }
} -Schreibt

Werkzeug "blp_create_tab" ("Legt einen neuen, leeren Sidebar-Tab an (zweistufig; PUT client/sidebar/tab/action). Kacheln danach mit blp_add_tile. " +
  "Achtung: ein neuer Tab steht in ALLEN Rollen auf eingeschlossen, bis er dort abgewaehlt wird. Nur in Umgebungen mit allowChanges.") @{
  name = @{ type = "string" }; anzeige = @{ type = "string"; description = "Anzeigetext, Standard = name" }
  beschreibung = @{ type = "string" }
  bild = @{ type = "string"; description = "Optional: item_id eines Bildes aus dem Bildpaket" }
  freigabe = @{ type = "string" } } @("name") {
  param($a)
  ZweiSchritte "blp_create_tab" $a {
    $name = "$($a.name)".Trim(); if (-not $name) { throw "name ist leer." }
    $tabs = @(L (Lies "client/sidebar/tab/action").tabs)
    if (@($tabs | Where-Object { $_.name -eq $name }).Count) { throw "Es gibt schon einen Tab '$name'." }
    $typ = if ($tabs.Count) { $tabs[0].type } else { 0 }
    $tab = [pscustomobject][ordered]@{ name = $name; type = $typ; address = ""; smart_search_profile = ""; ai_assistant = ""
      display_text = $(if ($a.anzeige) { "$($a.anzeige)" } else { $name }); description = "$($a.beschreibung)"
      language_code = (Sprachcode "LC_TAB_" $name); language_code_description = (Sprachcode "TAB_DESC_" $name)
      image = [pscustomobject]@{ repository_id = ""; item_id = "$($a.bild)" }; tiles = @() }
    $rollen = @(L (Lies "role").roles | ForEach-Object { $_.name })
    @{ vorschau = [ordered]@{ aktion = "Sidebar-Tab anlegen"; tab = $tab; umgebung = $UMGEBUNG }
       warnungen = @("Der BLP traegt den neuen Tab beim Anlegen in alle Rollen mit Situation ein, eingeschlossen ($($rollen -join ', ')). Abwaehlen je Rolle: blp_change baustein=role, pfad situations/0/action_tabs/[tab_id=<neue ID>]/include, wert false.",
         "Wird der Tab spaeter geloescht, bleiben diese Rollen-Eintraege stehen - dann mit blp_change ... aktion entfernen aufraeumen, und zwar erst NACH dem Loeschen des Tabs.", "Wirksam erst nach Veroeffentlichen im Designer.")
       fp = "neu|$name|$($tabs.Count)"; tab = $tab; name = $name }
  } {
    param($plan)
    $antwort = Blp-Send "PUT" (P "client/sidebar/tab/action") (JStr $plan.tab)
    $t = @(L (Lies "client/sidebar/tab/action").tabs | Where-Object { $_.name -eq $plan.name })
    if ($t.Count -ne 1) { throw "Anlage unklar: $($t.Count) Tabs '$($plan.name)'. Antwort: $(Kurz $antwort 300)" }
    [ordered]@{ id = $t[0]._id; name = $t[0].name; version = $t[0]._version; danach = "Kacheln mit blp_add_tile; Sichtbarkeit in den Rollen pruefen; im Designer veroeffentlichen." }
  }
} -Schreibt

Werkzeug "blp_add_tile" ("Haengt eine neue Kachel an einen Tab oder ein Geschaeftsobjekt (zweistufig). Die Kachel ist eine Kopie einer vorhandenen Vorlage-Kachel (gleiche Aktion, Farbe, Bilder) " +
  "mit neuer fester ID, neuem Namen und optionalen Pfad-Aenderungen relativ zur Kachel, z. B. 'parameters/Module.Core.Action.ProcessStarter.Config/#/ProcessName' oder 'layout/color_id'. " +
  "Bei Objekten wird auch tiles_order ergaenzt. Nur in Umgebungen mit allowChanges.") @{
  ziel = @{ type = "string"; enum = @("tab", "objekt") }
  zielname = @{ type = "string"; description = "Tab bzw. Geschaeftsobjekt (ID oder Name)" }
  vorlage = @{ type = "string"; description = "Vorlage-Kachel: tile_id (auch Anfang) oder eindeutiger Name, aus einem beliebigen Tab oder Objekt" }
  name = @{ type = "string"; description = "Name der neuen Kachel" }
  anzeige = @{ type = "string"; description = "Anzeigetext, Standard = name" }
  beschreibung = @{ type = "string" }
  aenderungen = @{ type = "array"; description = "Optional: {pfad, wert, aktion} relativ zur neuen Kachel"; items = @{ type = "object" } }
  freigabe = @{ type = "string" } } @("ziel", "zielname", "vorlage", "name") {
  param($a)
  $b = if ($a.ziel -eq "tab") { "client/sidebar/tab/action" } else { "objectmanager" }
  $kachelPlan = {
    $v = KachelFinden "$($a.vorlage)"
    $name = "$($a.name)".Trim(); if (-not $name) { throw "name ist leer." }
    $k = Kopie $v.kachel
    $k.tile_id = FesteGuid "$b|$($a.zielname)|$name"
    $k.inherited_from = "000000000000000000000000"
    $k.name = $name; $k.display_text = $(if ($a.anzeige) { "$($a.anzeige)" } else { $name })
    if ($null -ne $a.beschreibung) { $k.description = "$($a.beschreibung)" }
    $k.language_code = Sprachcode "LC_" $name
    if (@(L $a.aenderungen).Count) { $k = Wende $k $a.aenderungen }
    $aend = @(@{ pfad = "tiles/-"; aktion = "anhaengen"; wert = $k })
    if ($b -eq "objectmanager") { $aend += @{ pfad = "tiles_order/-"; aktion = "anhaengen"; wert = $k.tile_id } }
    @{ kachel = $k; vorlage = $v; aend = $aend }
  }
  ZweiSchritte "blp_add_tile" $a {
    $kp = & $kachelPlan
    $ziel = JObj (Blp-Get (P "$b/$(BausteinFinden $b "$($a.zielname)")"))
    if (@(L $ziel.tiles | Where-Object { $_.name -eq $kp.kachel.name }).Count) { throw "Im Ziel gibt es schon eine Kachel '$($kp.kachel.name)'." }
    if (@(L $ziel.tiles | Where-Object { $_.tile_id -eq $kp.kachel.tile_id }).Count) { throw "Kachel-ID $($kp.kachel.tile_id) gibt es im Ziel schon." }
    $plan = AenderungPlan $b "$($a.zielname)" $kp.aend "Kachel anlegen"
    $plan.vorschau.Remove("aenderungen")
    $plan.vorschau.kachel = KachelKurz $kp.kachel
    $plan.vorschau.vorlage = "$($kp.vorlage.kachel.name) [$($kp.vorlage.kachel.tile_id)] aus $($kp.vorlage.wo)"
    $plan.warnungen = @("Kachelbild und Farbe kommen von der Vorlage; Sichtbarkeit je Rolle im Designer pruefen.") + @(L $plan.warnungen)
    $plan.aend = $kp.aend; $plan.tileId = $kp.kachel.tile_id
    $plan
  } {
    param($plan)
    $r = AenderungAusfuehren $b $plan $plan.aend
    $da = @(L $r.nachher.tiles | Where-Object { $_.tile_id -eq $plan.tileId }).Count -eq 1
    $r.Remove("nachher")
    $r.kachelId = $plan.tileId; $r.kontrolle = $(if ($da) { "Kachel vorhanden" } else { "Kachel nach dem Speichern NICHT gefunden" })
    $r
  }
} -Schreibt
