#requires -Version 5.1
<#
Prehľad Môj mesiac v klientovi: každému zamestnancovi urobí na súborovom serveri vlastný podpriečinok, ktorý okrem neho číta len HR a správca.
Spúšťa správca priamo na serveri, PowerShell ako správca, až po Nastav-Priecinok-Dochadzky.ps1. Bez -Vykonaj nič nezmení.

  .\Nastav-Moj-Mesiac.ps1 -Priecinok D:\dochadzka -Zamestnanci FIRMA\zamestnanci -HR FIRMA\hr-dochadzka
  ... to isté a na konci  -Vykonaj          urobí to
  ... to isté a na konci  -IbaSkontroluj    porovná skutočné práva s očakávanými, nič nemení

Kto má dostať priečinok, je v zozname mesiac\zamestnanci.txt (osobné číslo a prihlasovacie meno). Píše ho HR Access pri príjme razení z klientov.
Skript spustite znova, keď pribudne zamestnanec alebo sa zmení jeho prihlasovacie meno. Opakované spustenie nič nepokazí.

  mesiac\<osobné číslo>   jeho zamestnanec: čítať | HR: čítať a meniť | správcovia a SYSTEM: všetko | ostatní: nič

Kto už v zozname nie je, tomu sa právo na priečinok odoberie, priečinok ostane. Nakoniec skript zapíše mesiac\prava.txt. HR Access ukladá prehľad len tomu,
kto je v ňom s rovnakým číslom aj menom, takže bez tohto skriptu sa nič nezverejní.
Návratový kód: 0 v poriadku, 1 chyba alebo nezhoda.
#>
param(
    [Parameter(Mandatory = $true)][string]$Priecinok,
    [Parameter(Mandatory = $true)][string]$Zamestnanci,
    [Parameter(Mandatory = $true)][string]$HR,
    [switch]$Vykonaj,
    [switch]$IbaSkontroluj
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

function Chyba([string]$Text) { Write-Host "CHYBA: $Text" -ForegroundColor Red; exit 1 }

# Zoznam z HR. Vráti usporiadaný slovník číslo -> meno; pri akejkoľvek pochybnosti skončí chybou, lebo podľa neho sa dávajú práva.
function CitajZoznam([string[]]$Riadky) {
    $r = @($Riadky | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($r.Count -lt 2 -or $r[0].TrimStart([char]0xFEFF) -cne 'DOCHSZOZNAM;1' -or $r[$r.Count - 1] -cne '#END') { throw 'zoznam zamestnancov nie je úplný. Nech HR v Accesse znova prevezme razenia z klientov.' }
    $z = [ordered]@{}
    $mena = @{}
    for ($i = 1; $i -lt $r.Count - 1; $i++) {
        if ($r[$i] -cnotmatch '^([A-Za-z0-9]{1,20});([a-z0-9._-]{1,64})$') { throw "riadok $($i + 1) zoznamu má nesprávny tvar" }
        $oc = $Matches[1]; $login = $Matches[2]
        if ($oc -match '^(con|prn|aux|nul|com[0-9]|lpt[0-9])$') { throw "osobné číslo $oc sa nedá použiť ako názov priečinka" }
        if ($z.Contains($oc)) { throw "osobné číslo $oc je v zozname dvakrát" }
        if ($mena.ContainsKey($login)) { throw "účet $login je v zozname dvakrát" }
        $z[$oc] = $login; $mena[$login] = $true
    }
    return $z
}
if ($env:DOCHADZKA_SKUSKA -eq 'iba-funkcie') { return }

[Threading.Thread]::CurrentThread.CurrentUICulture = [Globalization.CultureInfo]'en-US'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]'en-US'
function Sid([string]$Meno, [string]$Ucel) {
    try { return (New-Object Security.Principal.NTAccount $Meno).Translate([Security.Principal.SecurityIdentifier]) }
    catch { Chyba "$Ucel $Meno neexistuje alebo ho server nepozná." }
}
function Pravidlo($S, [string]$Prava) {
    return New-Object Security.AccessControl.FileSystemAccessRule($S, [Security.AccessControl.FileSystemRights]$Prava, [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit', [Security.AccessControl.PropagationFlags]'None', [Security.AccessControl.AccessControlType]'Allow')
}
function Riadok($P, [bool]$Zdedene) { return '{0}|{1}|{2}|{3}|{4}|{5}' -f $P.IdentityReference.Value, [int]$P.FileSystemRights, [int]$P.InheritanceFlags, [int]$P.PropagationFlags, $P.AccessControlType, $Zdedene }
# Sedia práva priečinka presne? Čo je navyše alebo chýba, vypíše.
function Sedi([string]$Cesta, $Vlastne) {
    $acl = [IO.Directory]::GetAccessControl($Cesta)
    if ($acl.AreAccessRulesProtected) { Write-Host "NEZHODA  ${Cesta}: nededí práva z priečinka mesiac" -ForegroundColor Yellow; return $false }
    $cakam = @(@($zdedene | ForEach-Object { Riadok $_ $true }) + @($Vlastne | ForEach-Object { Riadok $_ $false }))
    $mam = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { Riadok $_ $_.IsInherited })
    $d = @(Compare-Object $cakam $mam)
    foreach ($x in $d) { Write-Host ("NEZHODA  {0}: {1} {2}" -f $Cesta, $(if ($x.SideIndicator -eq '<=') { 'chýba' } else { 'navyše' }), $x.InputObject) -ForegroundColor Yellow }
    return ($d.Count -eq 0)
}

if ($PSVersionTable.PSEdition -eq 'Core') { Chyba 'spustite vo Windows PowerShelli 5.1 (powershell.exe), nie v PowerShelli 7.' }
$ja = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $ja.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Chyba 'spustite PowerShell ako správca.' }
if ($Vykonaj -and $IbaSkontroluj) { Chyba 'použite buď -Vykonaj, alebo -IbaSkontroluj.' }
if ($Priecinok -notmatch '^[A-Za-z]:\\[^\\/:*?"<>|]') { Chyba 'priečinok zadajte ako miestnu cestu na tomto serveri, napríklad D:\dochadzka.' }
$Priecinok = [IO.Path]::GetFullPath($Priecinok).TrimEnd('\')
$mesiac = Join-Path $Priecinok 'mesiac'
if (-not (Test-Path -LiteralPath $mesiac -PathType Container)) { Chyba "chýba priečinok $mesiac. Najprv spustite Nastav-Priecinok-Dochadzky.ps1 s -Vykonaj." }
if ((Get-Item -LiteralPath $mesiac -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { Chyba "$mesiac je odkaz na iné miesto." }
if ($Zamestnanci -notmatch '^([^\\]+)\\[^\\]+$') { Chyba 'skupinu zamestnancov píšte v tvare DOMENA\skupina.' }
$domena = $Matches[1]

$sZam = Sid $Zamestnanci 'skupina'
$sHR = Sid $HR 'skupina'
$sSys = New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'
$sAdm = New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
$zdedene = @((Pravidlo $sSys 'FullControl'), (Pravidlo $sAdm 'FullControl'), (Pravidlo $sHR 'Modify'))
if (-not (Sedi $mesiac @())) { Chyba "priečinok $mesiac nemá správne práva, zamestnanci by mohli vidieť cudzie údaje. Spustite Nastav-Priecinok-Dochadzky.ps1 s -Vykonaj." }

$zoznam = Join-Path $mesiac 'zamestnanci.txt'
if (-not (Test-Path -LiteralPath $zoznam)) { Chyba "chýba $zoznam. Nech HR v Accesse prevezme razenia z klientov (karta 7), zoznam vznikne pri tom." }
try { $ludia = CitajZoznam ([IO.File]::ReadAllLines($zoznam, [Text.Encoding]::UTF8)) } catch { Chyba $_.Exception.Message }

# meno musí byť účet človeka: skupine by priečinok sprístupnil údaje všetkým jej členom
$plan = [ordered]@{}
$bez = @()
foreach ($oc in $ludia.Keys) {
    $login = $ludia[$oc]
    try {
        $s = (New-Object Security.Principal.NTAccount $domena, $login).Translate([Security.Principal.SecurityIdentifier])
        $h = New-Object DirectoryServices.DirectorySearcher("(&(objectCategory=person)(objectClass=user)(sAMAccountName=$login))", [string[]]('objectSid'))
        $n = @($h.FindAll())
        if ($n.Count -ne 1) { throw 'nie je účet človeka v tejto doméne' }
        if ((New-Object Security.Principal.SecurityIdentifier([byte[]]$n[0].Properties['objectsid'][0], 0)) -ne $s) { throw 'účet v doméne nesedí' }
        $plan[$oc] = $s
    } catch { $bez += "$oc ($login): $($_.Exception.Message -replace '\s+', ' ')" }
}
$cudzie = @(Get-ChildItem -LiteralPath $mesiac -Directory -Force | Where-Object { -not $plan.Contains($_.Name) })
$nove = @($plan.Keys | Where-Object { -not (Test-Path -LiteralPath (Join-Path $mesiac $_)) })

if ($IbaSkontroluj) {
    $zle = 0
    foreach ($oc in $plan.Keys) {
        $c = Join-Path $mesiac $oc
        if (-not (Test-Path -LiteralPath $c)) { Write-Host "NEZHODA  $c neexistuje" -ForegroundColor Yellow; $zle++ }
        elseif (-not (Sedi $c @(Pravidlo $plan[$oc] 'ReadAndExecute'))) { $zle++ }
    }
    foreach ($d in $cudzie) { if (-not (Sedi $d.FullName @())) { $zle++ } }
    foreach ($b in $bez) { Write-Host "BEZ ÚČTU $b" -ForegroundColor Yellow }
    Write-Host "Skontrolovaných priečinkov: $($plan.Count + $cudzie.Count), nezhôd: $zle, ľudí bez účtu: $($bez.Count)"
    if ($zle) { exit 1 } else { exit 0 }
}

Write-Host "Priečinok:   $mesiac"
Write-Host "Ľudí v zozname z HR: $($ludia.Count), z toho nových priečinkov: $($nove.Count)"
foreach ($b in $bez) { Write-Host "BEZ ÚČTU, prehľad nedostane: $b" -ForegroundColor Yellow }
foreach ($d in $cudzie) { Write-Host "Už nie je v zozname, právo sa odoberie: $($d.Name)" }
if (-not $Vykonaj) { Write-Host ''; Write-Host 'Toto bola len ukážka, nič sa nezmenilo. Ak údaje sedia, spustite to isté s -Vykonaj.'; exit 0 }

# počas zmeny HR nezverejňuje: prava.txt sa zapíše až na konci
$prava = Join-Path $mesiac 'prava.txt'
if (Test-Path -LiteralPath $prava) { [IO.File]::Delete($prava) }
function Nastav([string]$Cesta, $Vlastne) {
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($false, $false)
    foreach ($p in $Vlastne) { $acl.AddAccessRule($p) }
    [IO.Directory]::SetAccessControl($Cesta, $acl)
    # súbory vo vnútri majú len zdedené práva
    foreach ($f in [IO.Directory]::GetFiles($Cesta)) {
        $a = New-Object Security.AccessControl.FileSecurity
        $a.SetAccessRuleProtection($false, $false)
        [IO.File]::SetAccessControl($f, $a)
    }
}
$zle = 0
$hotovo = @()
foreach ($d in $cudzie) { Nastav $d.FullName @(); if (-not (Sedi $d.FullName @())) { $zle++ } }
foreach ($oc in $plan.Keys) {
    $c = Join-Path $mesiac $oc
    if (Test-Path -LiteralPath $c) {
        if ((Get-Item -LiteralPath $c -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { Write-Host "NEZHODA  $c je odkaz na iné miesto, vynechané" -ForegroundColor Yellow; $zle++; continue }
        # ak priečinok predtým patril inému účtu, starý prehľad v ňom nesmie ostať čitateľný novému
        $bol = @([IO.Directory]::GetAccessControl($c).GetAccessRules($true, $false, [Security.Principal.SecurityIdentifier]) | ForEach-Object { $_.IdentityReference.Value })
        if ($bol.Count -and $bol -notcontains $plan[$oc].Value) { foreach ($f in [IO.Directory]::GetFiles($c, 'mesiac.txt*')) { [IO.File]::Delete($f) } }
    } else { [void][IO.Directory]::CreateDirectory($c) }
    $mojePravo = @(Pravidlo $plan[$oc] 'ReadAndExecute')
    Nastav $c $mojePravo
    if (Sedi $c $mojePravo) { $hotovo += "$oc;$($ludia[$oc])" } else { $zle++ }
}
[IO.File]::WriteAllLines($prava, [string[]](@('DOCHSPRAVA;1') + $hotovo + @('#END')), (New-Object Text.UTF8Encoding $false))
Write-Host "Hotovo: priečinkov s právami $($hotovo.Count), nezhôd $zle, ľudí bez účtu $($bez.Count)."
Write-Host 'Prehľady sa objavia, keď HR v Accesse najbližšie prevezme razenia z klientov.'
Write-Host 'Potom nech dvaja zamestnanci spustia Skus-Prava-Dochadzky.ps1 s -Mesiac a číslom toho druhého v -CudzieCislo.'
if ($zle) { exit 1 }
exit 0
