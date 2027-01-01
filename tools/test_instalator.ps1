# Skúška inštalátorov Accessu bez Accessu: Access a VBA projekt nahrádzajú jednoduché objekty.
# Spustenie: pwsh tools/test_instalator.ps1
# Overuje len vetvenie inštalátora (čo urobí, keď Access modul neuloží), nie správanie skutočného Accessu.
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
[System.Text.Encoding]::RegisterProvider([System.Text.CodePagesEncodingProvider]::Instance)
$repo = Split-Path -Parent $PSScriptRoot
$script:zle = 0
$script:CloseZlyha = $false; $script:AccessSkoncil = $true
function Over { param([string]$Co, [bool]$Ok) if ($Ok) { Write-Host "OK   $Co" } else { Write-Host "ZLE  $Co" -ForegroundColor Red; $script:zle++ } }

Add-Type -TypeDefinition @'
using System; using System.Collections; using System.Collections.Generic; using System.Management.Automation;
public class Komponenty : IEnumerable {
    public List<object> Z = new List<object>(); public ScriptBlock Urob; public object St;
    public object Add(int typ) { var k = Urob.Invoke("Module1", St)[0]; Z.Add(k); return k; }
    public void Remove(object k) { foreach (var x in Z) { if ((string)PSObject.AsPSObject(x).Properties["Name"].Value == (string)PSObject.AsPSObject(k).Properties["Name"].Value) { Z.Remove(x); return; } } throw new Exception("Remove: nie je v projekte"); }
    public IEnumerator GetEnumerator() { return new List<object>(Z).GetEnumerator(); }
}
'@

# Náhrada Accessu. SaveRezim: ok = uloží; stary = DoCmd.Save nové moduly neuloží (nález 28. 12. 2026). LoadOk: či funguje LoadFromText.
function New-Nahrada {
    param([string]$SaveRezim, [bool]$LoadOk, [string[]]$Ulozene = @())
    $st = [pscustomobject]@{ Ulozene = [System.Collections.ArrayList]@($Ulozene); SaveRezim = $SaveRezim; LoadOk = $LoadOk; Volania = [System.Collections.ArrayList]@(); Texty = @{} }
    $urob = {
        param($Nazov, $St)
        $cm = [pscustomobject]@{ CountOfLines = 0 }
        $cm | Add-Member ScriptMethod DeleteLines { param($a, $b) $this.CountOfLines = 0 }
        $cm | Add-Member ScriptMethod AddFromString { param($t) $this.CountOfLines = 1 }
        $k = [pscustomobject]@{ Name = $Nazov; Type = 1; CodeModule = $cm; St = $St }
        $k | Add-Member ScriptProperty Saved { $this.St.Ulozene -contains $this.Name }
        $k | Add-Member ScriptMethod Export { param($c) }
        return $k
    }
    $vbc = New-Object Komponenty
    $vbc.Urob = $urob; $vbc.St = $st
    foreach ($u in $Ulozene) { $vbc.Z.Add((& $urob $u $st)) }
    $vbp = [pscustomobject]@{ VBComponents = $vbc }
    $do = [pscustomobject]@{ St = $st }
    $do | Add-Member ScriptMethod Save { param($t, $n)
        [void]$this.St.Volania.Add("Save $n")
        if ($this.St.Ulozene -contains $n) { return }
        if ($this.St.SaveRezim -eq 'stary') { throw "Objekt '$n' nie je otvorený." }
        [void]$this.St.Ulozene.Add($n) }
    $cp = [pscustomobject]@{ St = $st }
    $cp | Add-Member ScriptProperty AllModules { foreach ($u in $this.St.Ulozene) { [pscustomobject]@{ Name = $u } } }
    $acc = [pscustomobject]@{ DoCmd = $do; CurrentProject = $cp; St = $st; Vbp = $vbp; Urob = $urob; Visible = $false; AutomationSecurity = 0; UserControl = $false }
    $acc | Add-Member ScriptMethod DCount { param($a, $b, $c) if ($c -match "Name\]='([^']+)'") { return [int]@($this.St.Ulozene | Where-Object { $_ -eq $Matches[1] }).Count }; return 0 }
    $acc | Add-Member ScriptMethod LoadFromText { param($t, $n, $f)
        [void]$this.St.Volania.Add("LoadFromText $n")
        if (-not $this.St.LoadOk) { throw 'LoadFromText zlyhalo' }
        $this.St.Texty[$n] = [System.IO.File]::ReadAllText($f, [System.Text.Encoding]::GetEncoding(1250))
        [void]$this.St.Ulozene.Add($n); $this.Vbp.VBComponents.Z.Add((& $this.Urob $n $this.St)) }
    foreach ($m in 'OpenCurrentDatabase', 'NewCurrentDatabase') { $acc | Add-Member ScriptMethod $m ([scriptblock]::Create("param(`$c) [void]`$this.St.Volania.Add('$m'); [System.IO.File]::WriteAllText(`$c, 'ZMENENA')")) }
    $acc | Add-Member ScriptMethod CloseCurrentDatabase { [void]$this.St.Volania.Add('Close'); if ($script:CloseZlyha) { throw 'databáza sa nedá zatvoriť' } }
    $acc | Add-Member ScriptMethod Quit { param($o) [void]$this.St.Volania.Add("Quit $o") }
    return $acc
}

$env:DOCH_INSTALATOR_TEST = '1'
$env:DOCH_KLIENT_ZOSTAVOVAC_TEST = '1'
$pracovny = Join-Path ([System.IO.Path]::GetTempPath()) ('inst_' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $pracovny | Out-Null

foreach ($s in @('access/Instaluj-Dochadzku.ps1', 'access/klient/Instaluj-Klienta.ps1')) {
    $chyby = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repo $s), [ref]$null, [ref]$chyby)
    Over "$s sa dá prečítať bez syntaktickej chyby" (@($chyby).Count -eq 0)
    . (Join-Path $repo $s)
    $kod = "Option Explicit`r`n' ľščťžýáíé`r`n"
    foreach ($p in @(@('ok', $true, $true, 0), @('stary', $true, $true, 1), @('stary', $false, $false, 1))) {
        $a = New-Nahrada $p[0] $p[1]
        [void](Set-VbModul $a.Vbp 'mod_X' $kod)
        $v = Save-VbModul $a $a.Vbp 'mod_X' $kod 1250
        Over ("$s Save={0} LoadFromText={1}: výsledok {2}" -f $p[0], $p[1], $v) (($v -eq $p[2]) -and @($a.St.Volania -match 'LoadFromText').Count -eq $p[3])
        if ($p[3] -and $p[1]) { Over "$s náhradné uloženie zachová diakritiku a modul je v projekte raz" ($a.St.Texty['mod_X'] -eq $kod -and $a.Vbp.VBComponents.Z.Count -eq 1) }
    }
}

# --- dôveryhodné umiestnenia ---------------------------------------------------------------------
Over 'prvý priečinok dostane záznam Dochadzka' ((Get-NazovLokality @{ 'Location0' = 'C:\Iny\' } 'C:\a') -eq 'Dochadzka')
Over 'ten istý priečinok použije svoj záznam' ((Get-NazovLokality @{ 'Dochadzka' = 'C:\a\'; 'Dochadzka2' = 'C:\B\' } 'c:\b') -eq 'Dochadzka2')
Over 'iný priečinok predošlý záznam neprepíše' ((Get-NazovLokality @{ 'Dochadzka' = 'C:\a\'; 'Dochadzka2' = 'C:\b\' } 'C:\c') -eq 'Dochadzka3')

# --- celý priebeh aktualizácie HR ---------------------------------------------------------------
. (Join-Path $repo 'access/Instaluj-Dochadzku.ps1')
function Test-JeWindows { $true }
function Test-AccessNainstalovany { $true }
function Get-OfficeVerzia { '16.0' }
function Get-AnsiKodovaStranka { 1250 }
function Enable-VbomPristup { param($v) $null }
function Restore-VbomPristup { param($s) }
function Add-DoveryhodnaLokalita { param($v, $p) $script:lokality += $p }
function New-AccessAplikacia { $script:acc }
function Get-VbProjekt { param($a, $c) $a.Vbp }
function Get-DatabazyVPriecinku { param($a, $p) @() }
function Invoke-KompilaciaVba { param($a) $true }
function New-AutoExecMakro { param($a) $true }
function Close-VsetkyFormulare { param($a) }
function Invoke-AccessRun { param($Acc, $Nazov, $Argumenty) '' }
function Wait-AccessKoniec { param($p) $script:AccessSkoncil }
function Get-Manifest { '{"balik":"9.9.9","zrusene":[],"moduly":{"mod_A":{"subor":"a","verzia":"1","sha256":"x"},"mod_N":{"subor":"n","verzia":"1","sha256":"y"}}}' | ConvertFrom-Json }
function Test-IntegritaBalika { param($m) @() }
function Get-KodModulu { param($s) "Option Explicit`r`n" }
$Tiho = $true; $NeOtvarat = $true; $BezKompilacie = $false; $BezDoveryhodnejLokality = $false; $VsetkyModuly = $false; $IbaOtestuj = $false; $ZdrojovaDatabaza = ''

function Spusti {
    param([string]$Rezim, [bool]$LoadOk, [string]$C, [bool]$Existuje = $true)
    if ($Existuje) { [System.IO.File]::WriteAllText($C, 'POVODNA') }
    $script:lokality = @(); $script:LogFile = $null; $script:Varovania.Clear()
    $script:acc = New-Nahrada $Rezim $LoadOk @('mod_A')
    $Cesta = $C
    return (Invoke-Instalacia | Select-Object -Last 1)
}
$db = Join-Path $pracovny 'hr.accdb'
Over 'aktualizácia, Save funguje: kód 0' ((Spusti 'ok' $true $db) -eq 0)
Over '  Access ukončený s uložením' ($acc.St.Volania -contains 'Close' -and $acc.St.Volania -contains 'Quit 1')
Over 'aktualizácia, Save neuloží nový modul: náhradný spôsob, kód 0' ((Spusti 'stary' $true $db) -eq 0)
Over '  databáza je aktualizovaná a obsahuje nový modul' ([System.IO.File]::ReadAllText($db) -eq 'ZMENENA' -and $acc.St.Ulozene -contains 'mod_N')
Over 'aktualizácia, neuloží sa nijako: kód 6' ((Spusti 'stary' $false $db) -eq 6)
Over '  Access ukončený bez uloženia a bez zatvárania databázy' ($acc.St.Volania -contains 'Quit 2' -and $acc.St.Volania -notcontains 'Close')
Over '  databáza je vrátená zo zálohy' ([System.IO.File]::ReadAllText($db) -eq 'POVODNA')
Over '-Cesta je priečinok: kód 1' ((Spusti 'ok' $true $pracovny $false) -eq 1)
Over '  Access sa nespustil a dôveryhodné umiestnenie sa nepridalo' ($acc.St.Volania.Count -eq 0 -and $lokality.Count -eq 0)
Over '-Cesta končí lomkou: kód 1' ((Spusti 'ok' $true 'C:\neexistuje\' $false) -eq 1)
Over 'koreň disku sa rozpozná' ((Test-KorenDisku '/') -and -not (Test-KorenDisku $pracovny))

$script:CloseZlyha = $true
Over 'zatvorenie databázy zlyhá: kód 9, nie úspech' ((Spusti 'ok' $true $db) -eq 9)
Over '  Access sa aj tak ukončí' ($acc.St.Volania -contains 'Quit 1')
$script:CloseZlyha = $false; $script:AccessSkoncil = $false
Over 'Access ostane bežať: kód 9' ((Spusti 'ok' $true $db) -eq 9)

# --- celý priebeh zostavenia klienta ------------------------------------------------------------
. (Join-Path $repo 'access/klient/Instaluj-Klienta.ps1')
function Test-JeWindows { $true }
function Test-AccessNainstalovany { $true }
function Get-OfficeVerzia { '16.0' }
function Get-AnsiKodovaStranka { 1250 }
function Enable-VbomPristup { param($v) $null }
function Restore-VbomPristup { param($s) }
function New-AccessAplikacia { $script:acc }
function Get-VbProjekt { param($a, $c) $a.Vbp }
function Invoke-KompilaciaVba { param($a) $true }
function New-AutoExecMakro { param($a) $true }
function Close-VsetkyFormulare { param($a) }
function Invoke-AccessRun { param($Acc, $Nazov, $Argumenty) if ($Nazov -eq 'SamoTestKlienta') { 0 } else { '' } }
function Wait-AccessKoniec { param($p) $script:AccessSkoncil }
$Tiho = $true; $IbaOtestuj = $false
function Zostav {
    $script:LogFile = $null; $script:Varovania.Clear()
    $script:acc = New-Nahrada 'ok' $true
    $Vystup = Join-Path $pracovny ('v_' + [guid]::NewGuid().ToString('N'))
    $Publikuj = Join-Path $Vystup 'server'
    $k = Invoke-Zostavenie | Select-Object -Last 1
    return ('{0}|{1}|{2}' -f $k, (Test-Path (Join-Path $Vystup 'verzia.txt')), (Test-Path (Join-Path $Publikuj 'verzia.txt')))
}
Over 'klient, Access ostane bežať: kód 9, nič sa nepublikuje' ((Zostav) -eq '9|False|False')
$script:AccessSkoncil = $true
Over 'klient, všetko v poriadku: kód 0 a publikované' ((Zostav) -eq '0|True|True')
$script:CloseZlyha = $true
Over 'klient, zatvorenie zlyhá: kód 9, nič sa nepublikuje' ((Zostav) -eq '9|False|False')

Remove-Item -Recurse -Force -LiteralPath $pracovny
Write-Host ''
Write-Host ('ZLE: {0}' -f $script:zle)
exit ([int]($script:zle -gt 0))
