<#
Náhradný kanál na skúšky prenosu dávok (.dochs) medzi aplikáciou a HR Accessom. Prenáša súbory cez SFTP na dev-linux.
Len vymyslené údaje: dávky zatiaľ nie sú zašifrované. O obsahu súboru kanál nič nevie, celistvosť overuje Access a aplikácia.

Každá strana má v priečinku kanála dva priečinky, s ktorými pracuje človek:
  HR\odoslat   sem Access uloží dávku pre aplikáciu       HR\prijate   odtiaľto Access prijíma
  APP\odoslat  sem prehliadač stiahne dávku pre HR        APP\prijate  odtiaľto sa nahráva do aplikácie

  Kanal.ps1 -Pokyn kluc                              vytvorí kľúč a vypíše jeho verejnú časť (pre priprav-kanal.sh zaloz)
  Kanal.ps1 -Pokyn server -Hodnota '<ip> ssh-ed25519 AAAA...'   zapamätá si server a jeho kľúč
  Kanal.ps1 -Pokyn prenes -Strana HR                 odošle, čo je v odoslat, a prijme, čo čaká
  Kanal.ps1 -Pokyn uvolni -Strana HR                 zdržané súbory vráti do odoslat (odošle ich najbližší prenos)
  Kanal.ps1 -Pokyn stav

Napodobnenie porúch, vždy len pre jeden beh (-Pokyn prenes ... -Porucha X):
  strata       súbor sa tvári odoslaný, ale nedorazí          zdrzanie    súbor čaká v priečinku zdrzane
  dvakrat      dorazí a po -Pokyn uvolni dorazí znova         poradie     odošle len najnovší, starší čaká v zdrzane
  poskodenie   dorazí so zmeneným bajtom                      skratenie   dorazí len polovica
  prerusenie   spojenie skončí uprostred odosielania          pristup     server odmietne prístup
  siet         server neodpovedá
Návratový kód: 0 v poriadku, 1 chyba alebo súbor, ktorý sa neodoslal.
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('kluc', 'server', 'prenes', 'uvolni', 'stav')][string]$Pokyn,
    [ValidateSet('HR', 'APP')][string]$Strana,
    [ValidateSet('', 'strata', 'zdrzanie', 'dvakrat', 'poradie', 'poskodenie', 'skratenie', 'prerusenie', 'pristup', 'siet')][string]$Porucha = '',
    [string]$Hodnota,
    [string]$Koren = 'C:\dochadzka-test-kanal',
    [int]$Port = 22
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$UCET = 'dochs-kanal'
$domov = if ($env:USERPROFILE) { $env:USERPROFILE } else { $env:HOME }
$kluc = Join-Path (Join-Path $domov '.ssh') 'dochs_kanal'
$znamy = Join-Path $Koren 'server.txt'
$docasne = Join-Path $Koren 'docasne'
$chyby = 0

function Zapis([string]$Text) {
    $r = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Text
    Write-Host $r
    [IO.File]::AppendAllText((Join-Path $Koren 'kanal.log'), $r + "`r`n", (New-Object Text.UTF8Encoding $false))
}
function Spusti([string]$Program, [string]$Argumenty) {
    # nie cez &: PowerShell 5.1 robí z chybového výstupu programu výnimku
    $i = New-Object Diagnostics.ProcessStartInfo $Program, $Argumenty
    $i.UseShellExecute = $false; $i.CreateNoWindow = $true
    $i.RedirectStandardInput = $true; $i.RedirectStandardOutput = $true; $i.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($i)
    $p.StandardInput.Close()
    $o = $p.StandardOutput.ReadToEndAsync(); $e = $p.StandardError.ReadToEndAsync()
    if (-not $p.WaitForExit(120000)) { $p.Kill(); return [pscustomobject]@{ Kod = 255; Vystup = ''; Chyba = 'program neskončil do 2 minút' } }
    return [pscustomobject]@{ Kod = $p.ExitCode; Vystup = $o.Result; Chyba = $e.Result.Trim() }
}
function Sftp([string[]]$Prikazy) {
    $davka = Join-Path $docasne 'prikazy.txt'
    [IO.File]::WriteAllText($davka, ($Prikazy -join "`n") + "`n", (New-Object Text.UTF8Encoding $false))
    $server = ([IO.File]::ReadAllText($znamy) -split '\s+')[0] -replace '^\[(.+)\]:\d+$', '$1'
    $port = if ($Porucha -eq 'siet') { 1 } else { $Port }
    $k = if ($Porucha -eq 'pristup') { Join-Path $docasne 'neplatny' } else { $kluc }
    $a = '-b "{0}" -P {1} -F none -i "{2}" -o IdentitiesOnly=yes -o IdentityAgent=none -o BatchMode=yes -o PreferredAuthentications=publickey -o StrictHostKeyChecking=yes -o GlobalKnownHostsFile=none -o UserKnownHostsFile="{3}" -o ConnectTimeout=15 -o ServerAliveInterval=15 {4}@{5}' -f `
        $davka.Replace('\', '/'), $port, $k.Replace('\', '/'), $znamy.Replace('\', '/'), $UCET, $server
    return Spusti 'sftp' $a
}
function Dovod($Vysledok) {
    if ($Vysledok.Chyba -match 'Permission denied \(publickey') { return 'server odmietol prístup (skončila jeho platnosť alebo kľúč nesedí)' }
    if ($Vysledok.Chyba -match 'Host key verification failed') { return 'server má iný kľúč, než je zapamätaný. Neprenášajte nič, kým sa to nevysvetlí' }
    if ($Vysledok.Chyba -match 'timed out|refused|No route|Could not resolve|unreachable') { return 'server neodpovedá' }
    return 'prenos zlyhal: ' + ($Vysledok.Chyba -replace '\s+', ' ')
}
function Odtlacok([string]$Subor) { return (Get-FileHash -LiteralPath $Subor -Algorithm SHA256).Hash.ToLower() }
function Popis([string]$Subor) { return '{0} ({1} B, {2})' -f [IO.Path]::GetFileName($Subor), (New-Object IO.FileInfo $Subor).Length, (Odtlacok $Subor).Substring(0, 12) }
function VolneMeno([string]$Priecinok, [string]$Nazov) {
    $c = Join-Path $Priecinok $Nazov
    for ($n = 2; Test-Path -LiteralPath $c; $n++) { $c = Join-Path $Priecinok ('{0}_{1}.dochs' -f [IO.Path]::GetFileNameWithoutExtension($Nazov), $n) }
    return $c
}
function Odloz([string]$Subor) {
    $c = Join-Path $zdrzane ([IO.Path]::GetFileName($Subor))
    [IO.File]::Copy($Subor, $c, $true)
}
function JeCely([string]$Subor) {
    # Access alebo prehliadač ho ešte môže zapisovať
    try { $f = [IO.File]::Open($Subor, 'Open', 'Read', 'None'); $f.Close(); return $true } catch { return $false }
}

if (-not (Test-Path -LiteralPath $Koren)) { [void][IO.Directory]::CreateDirectory($Koren) }
[void][IO.Directory]::CreateDirectory($docasne)

if ($Pokyn -eq 'kluc') {
    if (-not (Test-Path -LiteralPath $kluc)) {
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $kluc))
        $v = Spusti 'ssh-keygen' ('-q -t ed25519 -N "" -C dochs-kanal -f "{0}"' -f $kluc)
        if ($v.Kod -ne 0) { throw ('Kľúč sa nepodarilo vytvoriť: ' + $v.Chyba) }
    }
    Write-Host 'Verejná časť kľúča (súkromná ostáva v tomto profile, neposielajte ju nikam):'
    Write-Output ([IO.File]::ReadAllText($kluc + '.pub').Trim())
    exit 0
}
if ($Pokyn -eq 'server') {
    if ($Hodnota -notmatch '^[0-9A-Za-z.\-]+ ssh-ed25519 [A-Za-z0-9+/=]{60,80}$') { throw 'Hodnota má byť riadok, ktorý vypísal priprav-kanal.sh: <ip> ssh-ed25519 AAAA...' }
    $r = $Hodnota
    if ($Port -ne 22) { $d = $Hodnota -split ' ', 2; $r = '[{0}]:{1} {2}' -f $d[0], $Port, $d[1] }
    [IO.File]::WriteAllText($znamy, $r + "`n", (New-Object Text.UTF8Encoding $false))
    Write-Host 'Server je zapamätaný.'
    exit 0
}

if ($Pokyn -eq 'stav') {
    foreach ($s in 'HR', 'APP') {
        foreach ($d in 'odoslat', 'zdrzane', 'prijate') {
            $p = Join-Path (Join-Path $Koren $s) $d
            $n = @(Get-ChildItem -LiteralPath $p -Filter '*.dochs' -ErrorAction SilentlyContinue)
            Write-Host ('{0}\{1}: {2}' -f $s, $d, $n.Count)
            foreach ($f in $n) { Write-Host ('   ' + (Popis $f.FullName)) }
        }
    }
    exit 0
}

if (-not $Strana) { throw 'Chýba -Strana HR alebo APP.' }
$mojSmer = if ($Strana -eq 'HR') { 'HR_SRV' } else { 'SRV_HR' }
$cudziSmer = if ($Strana -eq 'HR') { 'SRV_HR' } else { 'HR_SRV' }
$odoslat = Join-Path (Join-Path $Koren $Strana) 'odoslat'
$prijate = Join-Path (Join-Path $Koren $Strana) 'prijate'
$zdrzane = Join-Path (Join-Path $Koren $Strana) 'zdrzane'
foreach ($d in $odoslat, $prijate, $zdrzane) { [void][IO.Directory]::CreateDirectory($d) }

if ($Pokyn -eq 'uvolni') {
    $n = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $zdrzane -Filter '*.dochs')) {
        $c = Join-Path $odoslat $f.Name
        if (Test-Path -LiteralPath $c) { Zapis ("$Strana NEUVOĽNENÉ {0}: v odoslat už je súbor s týmto názvom" -f $f.Name); $chyby++; continue }
        [IO.File]::Move($f.FullName, $c); $n++
        Zapis ("$Strana uvoľnené " + (Popis $c))
    }
    Write-Host "Uvoľnených súborov: $n"
    if ($chyby) { exit 1 } else { exit 0 }
}

# --- prenes ---
if (-not (Test-Path -LiteralPath $znamy)) { throw 'Najprv zadajte server: -Pokyn server.' }
try { $zamok = [IO.File]::Open((Join-Path $Koren 'kanal.zamok'), 'OpenOrCreate', 'ReadWrite', 'None') } catch { throw 'Iný prenos práve beží.' }
try {
    if ($Porucha) { Zapis "$Strana SIMULOVANÁ PORUCHA: $Porucha" }
    $tvar = '(davka_[A-Z0-9]{1,12}_{0}_[0-9]{6,}|potvrdenie_[A-Z0-9]{1,12}_{0})_[0-9a-f]{8}\.dochs'

    # najprv odoslať
    $moje = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $odoslat -File | Sort-Object LastWriteTime, Name)) {
        if ($f.Name -cnotmatch ('^' + $tvar.Replace('{0}', $mojSmer) + '$')) { Zapis "$Strana NEODOSLANÉ $($f.Name): nie je to súbor smeru $mojSmer alebo ho prehliadač premenoval"; $chyby++; continue }
        if (-not (JeCely $f.FullName)) { Zapis "$Strana NEODOSLANÉ $($f.Name): súbor je ešte otvorený"; $chyby++; continue }
        $moje += $f
    }
    for ($i = 0; $i -lt $moje.Count; $i++) {
        $f = $moje[$i]; $popis = Popis $f.FullName
        if ($Porucha -eq 'strata') { [IO.File]::Delete($f.FullName); Zapis "$Strana odoslané $popis"; continue }
        if ($Porucha -eq 'zdrzanie' -or ($Porucha -eq 'poradie' -and $i -lt $moje.Count - 1)) { Odloz $f.FullName; [IO.File]::Delete($f.FullName); Zapis "$Strana zdržané $popis"; continue }
        $kopia = Join-Path $docasne 'odosielany'
        $b = [IO.File]::ReadAllBytes($f.FullName)
        if ($Porucha -eq 'poskodenie') { $m = [int]($b.Length / 2); $b[$m] = $b[$m] -bxor 1 }
        if ($Porucha -eq 'skratenie' -or $Porucha -eq 'prerusenie') { $b = [byte[]]$b[0..([int]($b.Length / 2) - 1)] }
        [IO.File]::WriteAllBytes($kopia, $b)
        # na serveri sa objaví pod svojím názvom, až keď je celý
        $p = @("cd $mojSmer", ('put "{0}" "{1}.part"' -f $kopia.Replace('\', '/'), $f.Name))
        if ($Porucha -ne 'prerusenie') { $p += ('rename "{0}.part" "{0}"' -f $f.Name) }
        $v = Sftp $p
        [IO.File]::Delete($kopia)
        if ($v.Kod -ne 0) { Zapis ("$Strana NEODOSLANÉ ${popis}: " + (Dovod $v)); $chyby++; break }
        if ($Porucha -eq 'prerusenie') { Zapis "$Strana NEODOSLANÉ ${popis}: spojenie sa prerušilo"; $chyby++; break }
        if ($Porucha -in 'dvakrat', 'poskodenie', 'skratenie') { Odloz $f.FullName }
        # odoslaný súbor sa neuchováva (dni PN); stratený nahradí ďalšia dávka
        [IO.File]::Delete($f.FullName)
        Zapis "$Strana odoslané $popis"
    }

    # potom prijať
    $v = Sftp @("cd $cudziSmer", 'ls -1')
    if ($v.Kod -ne 0) { Zapis ("$Strana NEPRIJATÉ: " + (Dovod $v)); $chyby++ }
    else {
        $nazvy = @($v.Vystup -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -cmatch ('^' + $tvar.Replace('{0}', $cudziSmer) + '$') } | Sort-Object)
        foreach ($n in $nazvy) {
            $kopia = Join-Path $docasne 'prijimany'
            if (Test-Path -LiteralPath $kopia) { [IO.File]::Delete($kopia) }
            $v = Sftp @("cd $cudziSmer", ('get "{0}" "{1}"' -f $n, $kopia.Replace('\', '/')))
            if ($v.Kod -ne 0) { Zapis ("$Strana NEPRIJATÉ ${n}: " + (Dovod $v)); $chyby++; break }
            $ciel = Join-Path $prijate $n
            if ((Test-Path -LiteralPath $ciel) -and (Odtlacok $ciel) -eq (Odtlacok $kopia)) { [IO.File]::Delete($kopia); Zapis ("$Strana prijaté znova, rovnaký súbor " + (Popis $ciel)) }
            else { $ciel = VolneMeno $prijate $n; [IO.File]::Move($kopia, $ciel); Zapis ("$Strana prijaté " + (Popis $ciel)) }
            # zo servera zmizne, až keď je tu celý; ak sa zmazanie nepodarí, príde ešte raz a prijímateľ ho spozná
            $v = Sftp @("cd $cudziSmer", ('rm "{0}"' -f $n))
            if ($v.Kod -ne 0) { Zapis ("$Strana na serveri ostalo ${n}: " + (Dovod $v)); $chyby++; break }
        }
        if ($nazvy.Count -eq 0) { Zapis "$Strana nič nečaká" }
    }
} finally { $zamok.Close() }
if ($chyby) { exit 1 } else { exit 0 }
