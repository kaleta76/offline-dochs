<#
Prenos dávok medzi aplikáciou a HR Accessom, ručne alebo cez Plánovač úloh. Cesty:
  sftp        cez dev-linux; trvalý kanál pre agenta a skúšky, len vymyslené údaje
  priecinok   cez spoločný priečinok, napríklad synchronizovaný OneDrive; prenáša len zašifrované dávky (.dochsx)
O obsahu súboru kanál nič nevie, celistvosť a podpis overuje Access a aplikácia. Prijatie a vytvorenie dávky robí vždy človek.

Každá strana má v priečinku kanála dva priečinky, s ktorými pracuje človek:
  HR\odoslat   sem Access uloží dávku pre aplikáciu       HR\prijate   odtiaľto Access prijíma
  APP\odoslat  sem prehliadač stiahne dávku pre HR        APP\prijate  odtiaľto sa nahráva do aplikácie

  Kanal.ps1 -Pokyn kluc                              vytvorí kľúč a vypíše jeho verejnú časť (pre priprav-kanal.sh zaloz)
  Kanal.ps1 -Pokyn server -Hodnota '<ip> ssh-ed25519 AAAA...'   zapamätá si server a jeho kľúč
  Kanal.ps1 -Pokyn prenes -Strana HR                 odošle, čo je v odoslat, a prijme, čo čaká
  Kanal.ps1 -Pokyn uvolni -Strana HR                 zdržané súbory vráti do odoslat (odošle ich najbližší prenos)
  Kanal.ps1 -Pokyn stav                              čo kde čaká, posledný úspešný prenos a posledná chyba
  Kanal.ps1 -Pokyn priecinok -Hodnota 'C:\...\OneDrive\Dochadzka'   zapamätá si spoločný priečinok (musí už existovať)
  Kanal.ps1 -Pokyn prenes -Strana HR -Cez priecinok  to isté cez spoločný priečinok

Plánovač úloh (beží pod prihláseným používateľom, bez hesla, len kým je prihlásený):
  Kanal.ps1 -Pokyn naplanuj -Strana HR -Minut 15 [-Cez priecinok]     pravidelný prenos; zopakovaním sa zmení
  Kanal.ps1 -Pokyn zrusplan -Strana HR [-Cez priecinok]
  Kanal.ps1 -Pokyn porucha -Strana APP -Porucha strata                porucha pre najbližší plánovaný prenos, ktorý má čo odoslať

Napodobnenie porúch, vždy len pre jeden prenos (-Pokyn prenes ... -Porucha X):
  strata       súbor sa tvári odoslaný, ale nedorazí          zdrzanie    súbor čaká v priečinku zdrzane
  dvakrat      dorazí a po -Pokyn uvolni dorazí znova         poradie     odošle len najnovší, starší čaká v zdrzane
  poskodenie   dorazí so zmeneným bajtom                      skratenie   dorazí len polovica
  prerusenie   spojenie skončí uprostred odosielania          pristup     server odmietne prístup
  siet         server neodpovedá
Návratový kód: 0 v poriadku, 1 chyba alebo súbor, ktorý sa neodoslal.
#>
param(
    [Parameter(Mandatory = $true)][ValidateSet('kluc', 'server', 'priecinok', 'prenes', 'uvolni', 'stav', 'naplanuj', 'zrusplan', 'porucha')][string]$Pokyn,
    [ValidateSet('HR', 'APP')][string]$Strana,
    [ValidateSet('', 'strata', 'zdrzanie', 'dvakrat', 'poradie', 'poskodenie', 'skratenie', 'prerusenie', 'pristup', 'siet')][string]$Porucha = '',
    [ValidateSet('sftp', 'priecinok')][string]$Cez = 'sftp',
    [ValidateRange(1, 1440)][int]$Minut = 15,
    [switch]$Ticho,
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
    $l = New-Object IO.FileInfo (Join-Path $Koren 'kanal.log')
    if ($l.Exists -and $l.Length -gt 1MB) { [IO.File]::Copy($l.FullName, $l.FullName + '.1', $true); [IO.File]::Delete($l.FullName) }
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
    if ($Vysledok.Chyba -match 'spoločný priečinok') { return $Vysledok.Chyba }
    return 'prenos zlyhal: ' + ($Vysledok.Chyba -replace '\s+', ' ')
}
# --- cesta: vracia Kod 0 = v poriadku, Vystup = názvy, Chyba = text ---
function Vysledok([int]$Kod, [string]$Vystup = '', [string]$Chyba = '') { return [pscustomobject]@{ Kod = $Kod; Vystup = $Vystup; Chyba = $Chyba } }
function Spolocny([string]$Smer) {
    if ($Porucha -in 'pristup', 'siet') { throw 'spoločný priečinok nie je dostupný' }
    $p = [IO.File]::ReadAllText((Join-Path $Koren 'priecinok.txt')).Trim()
    # nevytvára sa: keď sa OneDrive odhlási, súbory by ostávali v obyčajnom priečinku a nikto by to nezistil
    if (-not (Test-Path -LiteralPath $p -PathType Container)) { throw 'spoločný priečinok nie je dostupný' }
    $c = Join-Path $p $Smer
    [void][IO.Directory]::CreateDirectory($c)
    return $c
}
function CestaPosli([string]$Smer, [string]$Kopia, [string]$Nazov, [bool]$Dokonci) {
    if ($Cez -eq 'sftp') {
        $p = @("cd $Smer", ('put "{0}" "{1}.part"' -f $Kopia.Replace('\', '/'), $Nazov))
        if ($Dokonci) { $p += ('rename "{0}.part" "{0}"' -f $Nazov) }
        return Sftp $p
    }
    try {
        $c = Join-Path (Spolocny $Smer) $Nazov
        [IO.File]::Copy($Kopia, $c + '.part', $true)
        if ($Dokonci) { if (Test-Path -LiteralPath $c) { [IO.File]::Delete($c) }; [IO.File]::Move($c + '.part', $c) }
        return Vysledok 0
    } catch { return Vysledok 1 '' $_.Exception.Message }
}
function CestaZoznam([string]$Smer) {
    if ($Cez -eq 'sftp') { return Sftp @("cd $Smer", 'ls -1') }
    try { return Vysledok 0 ((@(Get-ChildItem -LiteralPath (Spolocny $Smer) -File | ForEach-Object { $_.Name })) -join "`n") } catch { return Vysledok 1 '' $_.Exception.Message }
}
function CestaVezmi([string]$Smer, [string]$Nazov, [string]$Kopia) {
    if ($Cez -eq 'sftp') { return Sftp @("cd $Smer", ('get "{0}" "{1}"' -f $Nazov, $Kopia.Replace('\', '/'))) }
    try { [IO.File]::Copy((Join-Path (Spolocny $Smer) $Nazov), $Kopia, $true); return Vysledok 0 } catch { return Vysledok 1 '' $_.Exception.Message }
}
function CestaZmaz([string]$Smer, [string]$Nazov) {
    if ($Cez -eq 'sftp') { return Sftp @("cd $Smer", ('rm "{0}"' -f $Nazov)) }
    try { [IO.File]::Delete((Join-Path (Spolocny $Smer) $Nazov)); return Vysledok 0 } catch { return Vysledok 1 '' $_.Exception.Message }
}
function SmerObalu([string]$Subor) {
    # názov prenos_*.dochsx smer neprezrádza, je v nešifrovanej hlavičke
    $f = [IO.File]::OpenRead($Subor)
    try { $b = New-Object byte[] 400; $n = $f.Read($b, 0, 400) } finally { $f.Close() }
    $t = [Text.Encoding]::ASCII.GetString($b, 0, $n)
    if ($t -cmatch '^#DOCHS-OBAL;\d+\n(?:.*\n)*?direction=(SRV_HR|HR_SRV)\n') { return $Matches[1] }
    return ''
}
function Odtlacok([string]$Subor) { return (Get-FileHash -LiteralPath $Subor -Algorithm SHA256).Hash.ToLower() }
function Popis([string]$Subor) { return '{0} ({1} B, {2})' -f [IO.Path]::GetFileName($Subor), (New-Object IO.FileInfo $Subor).Length, (Odtlacok $Subor).Substring(0, 12) }
function VolneMeno([string]$Priecinok, [string]$Nazov) {
    $c = Join-Path $Priecinok $Nazov
    for ($n = 2; Test-Path -LiteralPath $c; $n++) { $c = Join-Path $Priecinok ('{0}_{1}{2}' -f [IO.Path]::GetFileNameWithoutExtension($Nazov), $n, [IO.Path]::GetExtension($Nazov)) }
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

if ($Pokyn -eq 'priecinok') {
    if (-not $Hodnota -or -not (Test-Path -LiteralPath $Hodnota -PathType Container)) { throw 'Hodnota má byť cesta k existujúcemu priečinku.' }
    [IO.File]::WriteAllText((Join-Path $Koren 'priecinok.txt'), (Resolve-Path -LiteralPath $Hodnota).ProviderPath, (New-Object Text.UTF8Encoding $false))
    Write-Host 'Spoločný priečinok je zapamätaný.'
    exit 0
}

if ($Pokyn -eq 'stav') {
    foreach ($f in @(Get-ChildItem -LiteralPath $Koren -Filter 'beh_*.txt' | Sort-Object Name)) { Write-Host ($f.BaseName.Substring(4) + ': ' + [IO.File]::ReadAllText($f.FullName).Trim()) }
    foreach ($s in 'HR', 'APP') {
        foreach ($d in 'odoslat', 'zdrzane', 'prijate') {
            $p = Join-Path (Join-Path $Koren $s) $d
            $n = @(Get-ChildItem -LiteralPath $p -Filter '*.dochs*' -ErrorAction SilentlyContinue)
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

$uloha = "DOCHS prenos $Strana $Cez"
if ($Pokyn -eq 'naplanuj') {
    $treba = if ($Cez -eq 'sftp') { 'server.txt' } else { 'priecinok.txt' }
    if (-not (Test-Path -LiteralPath (Join-Path $Koren $treba))) { throw "Najprv nastavte cestu: -Pokyn $($treba -replace '\.txt$', '')." }
    $arg = '-NoProfile -NonInteractive -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}" -Pokyn prenes -Strana {1} -Cez {2} -Ticho -Koren "{3}" -Port {4}' -f $PSCommandPath, $Strana, $Cez, $Koren, $Port
    # bez okna: samotné -WindowStyle Hidden okno najprv ukáže a na chvíľu vezme klávesnicu tomu, kto píše
    $akcia = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\conhost.exe" -Argument ('--headless "{0}\System32\WindowsPowerShell\v1.0\powershell.exe" {1}' -f $env:SystemRoot, $arg)
    # strany sa rozbiehajú o minútu, aby na seba nečakali
    $spustac = New-ScheduledTaskTrigger -Once -At (Get-Date).Date.AddMinutes($(if ($Strana -eq 'HR') { 1 } else { 0 })) -RepetitionInterval (New-TimeSpan -Minutes $Minut)
    $nast = New-ScheduledTaskSettingsSet -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    $kto = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited
    [void](Register-ScheduledTask -TaskName $uloha -Action $akcia -Trigger $spustac -Settings $nast -Principal $kto -Description 'Prenos dávok dochádzky (Kanal.ps1)' -Force)
    Zapis "$Strana $Cez naplánované každých $Minut min"
    exit 0
}
if ($Pokyn -eq 'zrusplan') {
    Unregister-ScheduledTask -TaskName $uloha -Confirm:$false
    # stav zrušenej cesty by vyzeral ako platný
    [IO.File]::Delete((Join-Path $Koren "beh_${Strana}_$Cez.txt"))
    Zapis "$Strana $Cez plán zrušený"
    exit 0
}
$ohlasena = Join-Path (Join-Path $Koren $Strana) 'porucha.txt'
if ($Pokyn -eq 'porucha') {
    if (-not $Porucha) { throw 'Chýba -Porucha.' }
    [IO.File]::WriteAllText($ohlasena, $Porucha)
    Zapis "$Strana ohlásená porucha pre najbližší prenos: $Porucha"
    exit 0
}

if ($Pokyn -eq 'uvolni') {
    $n = 0
    foreach ($f in @(Get-ChildItem -LiteralPath $zdrzane -Filter '*.dochs*')) {
        $c = Join-Path $odoslat $f.Name
        if (Test-Path -LiteralPath $c) { Zapis ("$Strana NEUVOĽNENÉ {0}: v odoslat už je súbor s týmto názvom" -f $f.Name); $chyby++; continue }
        [IO.File]::Move($f.FullName, $c); $n++
        Zapis ("$Strana uvoľnené " + (Popis $c))
    }
    Write-Host "Uvoľnených súborov: $n"
    if ($chyby) { exit 1 } else { exit 0 }
}

# --- prenes ---
if ($Cez -eq 'sftp' -and -not (Test-Path -LiteralPath $znamy)) { throw 'Najprv zadajte server: -Pokyn server.' }
if ($Cez -eq 'priecinok' -and -not (Test-Path -LiteralPath (Join-Path $Koren 'priecinok.txt'))) { throw 'Najprv zadajte spoločný priečinok: -Pokyn priecinok.' }
$zamok = $null
for ($i = 0; -not $zamok; $i++) {
    try { $zamok = [IO.File]::Open((Join-Path $Koren 'kanal.zamok'), 'OpenOrCreate', 'ReadWrite', 'None') }
    catch { if ($i -ge 60) { Zapis "$Strana prenos vynechaný: iný prenos beží dlhšie než minútu"; exit 1 }; Start-Sleep -Seconds 1 }
}
try {
    if ($Porucha) { Zapis "$Strana SIMULOVANÁ PORUCHA: $Porucha" }
    $tvar = '(prenos_[0-9a-f]{8}\.dochsx|(davka_[A-Z0-9]{1,12}_{0}_[0-9]{6,}|potvrdenie_[A-Z0-9]{1,12}_{0})_[0-9a-f]{8}\.dochs)'
    if ($Cez -eq 'priecinok') { $tvar = 'prenos_[0-9a-f]{8}\.dochsx' }

    # najprv odoslať
    $moje = @()
    foreach ($f in @(Get-ChildItem -LiteralPath $odoslat -File | Sort-Object LastWriteTime, Name)) {
        # verejný kľúč sa odovzdáva ručne s porovnaním odtlačku; nie je to chyba prenosu
        if ($f.Name -like '*.dochsk') { if (-not $Ticho) { Zapis "$Strana kľúč $($f.Name) sa neprenáša, odovzdajte ho správcovi ručne" }; continue }
        if ($f.Name -cnotmatch ('^' + $tvar.Replace('{0}', $mojSmer) + '$')) {
            $preco = if ($Cez -eq 'priecinok' -and $f.Name -clike '*.dochs') { 'cez spoločný priečinok smú ísť len zašifrované dávky (.dochsx)' } else { "nie je to súbor smeru $mojSmer alebo ho prehliadač premenoval" }
            Zapis "$Strana NEODOSLANÉ $($f.Name): $preco"; $chyby++; continue
        }
        if ($f.Name -clike 'prenos_*' -and (SmerObalu $f.FullName) -cne $mojSmer) { Zapis "$Strana NEODOSLANÉ $($f.Name): nie je to dávka smeru $mojSmer"; $chyby++; continue }
        if (-not (JeCely $f.FullName)) { Zapis "$Strana NEODOSLANÉ $($f.Name): súbor je ešte otvorený"; $chyby++; continue }
        $moje += $f
    }
    if (-not $Porucha -and $moje.Count -and (Test-Path -LiteralPath $ohlasena)) {
        $Porucha = [IO.File]::ReadAllText($ohlasena).Trim()
        [IO.File]::Delete($ohlasena)
        Zapis "$Strana SIMULOVANÁ PORUCHA: $Porucha"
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
        $v = CestaPosli $mojSmer $kopia $f.Name ($Porucha -ne 'prerusenie')
        [IO.File]::Delete($kopia)
        if ($v.Kod -ne 0) { Zapis ("$Strana NEODOSLANÉ ${popis}: " + (Dovod $v)); $chyby++; break }
        if ($Porucha -eq 'prerusenie') { Zapis "$Strana NEODOSLANÉ ${popis}: spojenie sa prerušilo"; $chyby++; break }
        if ($Porucha -in 'dvakrat', 'poskodenie', 'skratenie') { Odloz $f.FullName }
        # odoslaný súbor sa neuchováva (dni PN); stratený nahradí ďalšia dávka
        [IO.File]::Delete($f.FullName)
        Zapis "$Strana odoslané $popis"
    }

    # potom prijať
    $v = CestaZoznam $cudziSmer
    if ($v.Kod -ne 0) { Zapis ("$Strana NEPRIJATÉ: " + (Dovod $v)); $chyby++ }
    else {
        $nazvy = @($v.Vystup -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ -cmatch ('^' + $tvar.Replace('{0}', $cudziSmer) + '$') } | Sort-Object)
        foreach ($n in $nazvy) {
            $kopia = Join-Path $docasne 'prijimany'
            if (Test-Path -LiteralPath $kopia) { [IO.File]::Delete($kopia) }
            $v = CestaVezmi $cudziSmer $n $kopia
            if ($v.Kod -ne 0) { Zapis ("$Strana NEPRIJATÉ ${n}: " + (Dovod $v)); $chyby++; break }
            $ciel = Join-Path $prijate $n
            if ((Test-Path -LiteralPath $ciel) -and (Odtlacok $ciel) -eq (Odtlacok $kopia)) { [IO.File]::Delete($kopia); Zapis ("$Strana prijaté znova, rovnaký súbor " + (Popis $ciel)) }
            else { $ciel = VolneMeno $prijate $n; [IO.File]::Move($kopia, $ciel); Zapis ("$Strana prijaté " + (Popis $ciel)) }
            # zo servera zmizne, až keď je tu celý; ak sa zmazanie nepodarí, príde ešte raz a prijímateľ ho spozná
            $v = CestaZmaz $cudziSmer $n
            if ($v.Kod -ne 0) { Zapis ("$Strana na serveri ostalo ${n}: " + (Dovod $v)); $chyby++; break }
        }
        if ($nazvy.Count -eq 0 -and -not $Ticho) { Zapis "$Strana nič nečaká" }
    }
    # pre -Pokyn stav: kedy naposledy prenos prešiel a či je teraz chyba
    $beh = Join-Path $Koren "beh_${Strana}_$Cez.txt"
    $teraz = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    if ($chyby) {
        $ok = if (Test-Path -LiteralPath $beh) { [regex]::Match([IO.File]::ReadAllText($beh), 'naposledy v poriadku ([0-9: -]{19})').Groups[1].Value } else { '' }
        [IO.File]::WriteAllText($beh, "CHYBA $teraz, naposledy v poriadku $(if ($ok) { $ok } else { 'nikdy' }), podrobnosti sú v kanal.log")
    } else { [IO.File]::WriteAllText($beh, "naposledy v poriadku $teraz") }
} finally { $zamok.Close() }
if ($chyby) { exit 1 } else { exit 0 }
