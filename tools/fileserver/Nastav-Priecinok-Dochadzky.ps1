#requires -Version 5.1
<#
Nastaví na súborovom serveri s Windows priečinok a zdieľanie pre klienta na razenie v Accesse.
Spúšťa správca priamo na serveri, PowerShell ako správca. Bez -Vykonaj nič nezmení, len vypíše, čo by urobil.

  .\Nastav-Priecinok-Dochadzky.ps1 -Priecinok D:\dochadzka -Zdielanie dochadzka -Zamestnanci FIRMA\zamestnanci -HR FIRMA\hr-dochadzka
  ... to isté a na konci  -Vykonaj          urobí to
  ... to isté a na konci  -IbaSkontroluj    porovná skutočné práva s očakávanými, nič nemení

Skupiny musia existovať, skript ich nevytvára ani nemení. V skupine HR majú byť len ľudia, ktorí spracúvajú dochádzku.

  priečinok      zamestnanci                       HR                správcovia a SYSTEM
  (koreň)        vidia zoznam priečinkov           čítať a meniť     všetko
  prijem         len pridať nový súbor             čítať a meniť     všetko
  konfiguracia   čítať                             čítať a meniť     všetko
  klient         čítať a spustiť                   čítať a spustiť   všetko
  spracovane     nič                               čítať a meniť     všetko
  chybne         nič                               čítať a meniť     všetko
  mesiac         nič, každý len svoj podpriečinok  čítať a meniť     všetko          (Nastav-Moj-Mesiac.ps1)

Do priečinka klient zapisuje len správca, lebo program z neho spúšťajú všetci zamestnanci. Ak má nové verzie klienta zverejňovať HR, pridajte
-HRPublikuje.

Dedenie práv z nadradeného priečinka sa vypne. Firewall, účty, skupiny ani iné zdieľania sa nemenia.
Doterajšie práva existujúceho priečinka sa pred zmenou uložia do súboru, návrat vypíše skript na konci.
Len pre NTFS na Windows Serveri. Na NAS so Sambou (napr. TrueNAS) treba práva nastaviť inak.
Návratový kód: 0 v poriadku, 1 chyba alebo nezhoda.
#>
param(
    [Parameter(Mandatory = $true)][string]$Priecinok,
    [Parameter(Mandatory = $true)][ValidatePattern('^[A-Za-z0-9_-]{1,40}\$?$')][string]$Zdielanie,
    [Parameter(Mandatory = $true)][string]$Zamestnanci,
    [Parameter(Mandatory = $true)][string]$HR,
    [string]$Zaloha = "$env:ProgramData\dochadzka-prava",
    [switch]$HRPublikuje,
    [switch]$AjNeprazdny,
    [switch]$Vykonaj,
    [switch]$IbaSkontroluj
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
# modul SmbShare nemá slovenské texty a pri slovenskom prostredí sa nenačíta
[Threading.Thread]::CurrentThread.CurrentUICulture = [Globalization.CultureInfo]'en-US'
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]'en-US'
$PODPRIECINKY = 'prijem', 'konfiguracia', 'klient', 'spracovane', 'chybne', 'mesiac'
$nezhody = 0

function Chyba([string]$Text) { Write-Host "CHYBA: $Text" -ForegroundColor Red; exit 1 }
function Sid([string]$Meno, [string]$Ucel) {
    try { return (New-Object Security.Principal.NTAccount $Meno).Translate([Security.Principal.SecurityIdentifier]) }
    catch { Chyba "skupina $Meno ($Ucel) neexistuje alebo ju server nepozná. Píšte ju v tvare DOMENA\skupina." }
}
function Meno($S) { try { return $S.Translate([Security.Principal.NTAccount]).Value } catch { return $S.Value } }
function Pravidlo($S, [string]$Prava, [bool]$Dedit) {
    $d = if ($Dedit) { 'ContainerInherit, ObjectInherit' } else { 'None' }
    return New-Object Security.AccessControl.FileSystemAccessRule($S, [Security.AccessControl.FileSystemRights]$Prava, [Security.AccessControl.InheritanceFlags]$d, [Security.AccessControl.PropagationFlags]'None', [Security.AccessControl.AccessControlType]'Allow')
}
function Riadok($P, [bool]$Zdedene) { return '{0}|{1}|{2}|{3}|{4}|{5}' -f $P.IdentityReference.Value, [int]$P.FileSystemRights, [int]$P.InheritanceFlags, [int]$P.PropagationFlags, $P.AccessControlType, $Zdedene }

# --- kontrola prostredia a zadania ---
if ($PSVersionTable.PSEdition -eq 'Core') { Chyba 'spustite vo Windows PowerShelli 5.1 (powershell.exe), nie v PowerShelli 7.' }
$ja = New-Object Security.Principal.WindowsPrincipal ([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $ja.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Chyba 'spustite PowerShell ako správca.' }
if ($Vykonaj -and $IbaSkontroluj) { Chyba 'použite buď -Vykonaj, alebo -IbaSkontroluj.' }
if ($Priecinok -notmatch '^[A-Za-z]:\\[^\\/:*?"<>|]') { Chyba 'priečinok zadajte ako miestnu cestu na tomto serveri, napríklad D:\dochadzka.' }
$Priecinok = [IO.Path]::GetFullPath($Priecinok).TrimEnd('\')
foreach ($s in $env:SystemRoot, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, "$env:SystemDrive\Users") {
    if ($s -and (($Priecinok + '\').StartsWith($s + '\', [StringComparison]::OrdinalIgnoreCase))) { Chyba "priečinok $Priecinok patrí systému, zvoľte iný." }
}
$disk = New-Object IO.DriveInfo ($Priecinok.Substring(0, 1))
if (-not $disk.IsReady -or $disk.DriveType -ne 'Fixed' -or $disk.DriveFormat -ne 'NTFS') { Chyba "disk $($disk.Name) musí byť miestny a vo formáte NTFS." }

$sZam = Sid $Zamestnanci 'zamestnanci'
$sHR = Sid $HR 'HR'
$sSys = New-Object Security.Principal.SecurityIdentifier 'S-1-5-18'
$sAdm = New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'
if ($sZam -eq $sHR) { Chyba 'zamestnanci a HR musia byť dve rôzne skupiny.' }
# Everyone, Authenticated Users, Anonymous, Guests, Users, Domain Guests: na čítanie dochádzky priveľa ľudí
foreach ($x in @($sHR, 'HR'), @($sZam, 'zamestnanci')) {
    $v = $x[0].Value
    if ($v -in 'S-1-1-0', 'S-1-5-7', 'S-1-5-32-546' -or $v -match '^S-1-5-21-.+-514$') { Chyba "skupina $(Meno $x[0]) je priširoká." }
    if ($x[1] -eq 'HR' -and ($v -in 'S-1-5-11', 'S-1-5-32-545' -or $v -match '^S-1-5-21-.+-513$')) { Chyba "skupina HR nesmie byť $(Meno $x[0]), HR číta razenia všetkých." }
}

$koren = @((Pravidlo $sSys 'FullControl' $true), (Pravidlo $sAdm 'FullControl' $true), (Pravidlo $sHR 'Modify' $true), (Pravidlo $sZam 'ReadAndExecute' $false))
$zdedene = $koren[0..2]
$vlastne = @{
    prijem       = @(Pravidlo $sZam 'CreateFiles, ReadAttributes' $false)
    konfiguracia = @(Pravidlo $sZam 'ReadAndExecute' $true)
    # nededí: HR by inak mohla meniť program, ktorý spúšťajú všetci
    klient       = @((Pravidlo $sSys 'FullControl' $true), (Pravidlo $sAdm 'FullControl' $true), (Pravidlo $sHR $(if ($HRPublikuje) { 'Modify' } else { 'ReadAndExecute' }) $true), (Pravidlo $sZam 'ReadAndExecute' $true))
    spracovane   = @()
    chybne       = @()
    mesiac       = @()
}

function SkontrolujPriecinok([string]$Cesta, $Ocakavane) {
    if (-not (Test-Path -LiteralPath $Cesta -PathType Container)) { Write-Host "NEZHODA  $Cesta neexistuje" -ForegroundColor Yellow; $script:nezhody++; return }
    $acl = [IO.Directory]::GetAccessControl($Cesta)
    $je = @($acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | ForEach-Object { Riadok $_ $_.IsInherited })
    $zle = 0
    foreach ($o in $Ocakavane) { if ($je -notcontains $o) { $zle++; $p = $o -split '\|'; Write-Host ("NEZHODA  {0}: chýba {1} = {2}" -f $Cesta, (Meno (New-Object Security.Principal.SecurityIdentifier $p[0])), [Security.AccessControl.FileSystemRights][int]$p[1]) -ForegroundColor Yellow } }
    foreach ($j in $je) { if ($Ocakavane -notcontains $j) { $zle++; $p = $j -split '\|'; Write-Host ("NEZHODA  {0}: navyše {1} = {2} ({3})" -f $Cesta, (Meno (New-Object Security.Principal.SecurityIdentifier $p[0])), [Security.AccessControl.FileSystemRights][int]$p[1], $p[4]) -ForegroundColor Yellow } }
    if ($zle) { $script:nezhody += $zle } else { Write-Host "OK       $Cesta" }
}
function Skontroluj {
    SkontrolujPriecinok $Priecinok @($koren | ForEach-Object { Riadok $_ $false })
    if (Test-Path -LiteralPath $Priecinok) {
        if (-not [IO.Directory]::GetAccessControl($Priecinok).AreAccessRulesProtected) { Write-Host "NEZHODA  ${Priecinok}: dedí práva z nadradeného priečinka" -ForegroundColor Yellow; $script:nezhody++ }
    }
    foreach ($d in $PODPRIECINKY) {
        $z = if ($d -eq 'klient') { @() } else { $zdedene }
        SkontrolujPriecinok (Join-Path $Priecinok $d) @(@($z | ForEach-Object { Riadok $_ $true }) + @($vlastne[$d] | ForEach-Object { Riadok $_ $false }))
    }
    $z = Get-SmbShare -Name $Zdielanie -ErrorAction SilentlyContinue
    if (-not $z) { Write-Host "NEZHODA  zdieľanie $Zdielanie neexistuje" -ForegroundColor Yellow; $script:nezhody++; return }
    if ($z.Path.TrimEnd('\') -ne $Priecinok) { Write-Host "NEZHODA  zdieľanie $Zdielanie ukazuje na $($z.Path)" -ForegroundColor Yellow; $script:nezhody++; return }
    $cakam = @("$($sAdm.Value)|Full|Allow", "$($sHR.Value)|Change|Allow", "$($sZam.Value)|Change|Allow")
    $mam = @(Get-SmbShareAccess -Name $Zdielanie | ForEach-Object {
            $s = try { (New-Object Security.Principal.NTAccount $_.AccountName).Translate([Security.Principal.SecurityIdentifier]).Value } catch { $_.AccountName }
            '{0}|{1}|{2}' -f $s, $_.AccessRight, $_.AccessControlType })
    $r = @(Compare-Object $cakam $mam)
    if ($r.Count) { foreach ($x in $r) { Write-Host ("NEZHODA  zdieľanie: {0} {1}" -f $(if ($x.SideIndicator -eq '<=') { 'chýba' } else { 'navyše' }), $x.InputObject) -ForegroundColor Yellow }; $script:nezhody += $r.Count }
    else { Write-Host "OK       \\$env:COMPUTERNAME\$Zdielanie" }
}

Import-Module SmbShare
if ($IbaSkontroluj) {
    Skontroluj
    if ($nezhody) { Write-Host "Nezhôd: $nezhody"; exit 1 }
    Write-Host 'Práva sú nastavené správne.'; exit 0
}

# --- čo už existuje ---
$existuje = Test-Path -LiteralPath $Priecinok
if ($existuje) {
    if ((Get-Item -LiteralPath $Priecinok -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { Chyba "$Priecinok je odkaz na iné miesto, zvoľte skutočný priečinok." }
    $cudzie = @(Get-ChildItem -LiteralPath $Priecinok -Force | Where-Object { -not ($_.PSIsContainer -and $PODPRIECINKY -contains $_.Name) })
    if ($cudzie.Count -and -not $AjNeprazdny) { Chyba "v priečinku $Priecinok je aj niečo iné ($($cudzie[0].Name)). Zmenili by sa tam práva. Zvoľte prázdny priečinok, alebo pridajte -AjNeprazdny, ak to naozaj chcete." }
}
$zd = Get-SmbShare -Name $Zdielanie -ErrorAction SilentlyContinue
if ($zd -and $zd.Path.TrimEnd('\') -ne $Priecinok) { Chyba "zdieľanie $Zdielanie už existuje a ukazuje na $($zd.Path). Zvoľte iný názov." }
$ine = @(Get-SmbShare | Where-Object { $_.Name -ne $Zdielanie -and -not $_.Special -and $_.Path -and ($Priecinok + '\').StartsWith($_.Path.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase) })

Write-Host "Server:        $env:COMPUTERNAME"
Write-Host "Priečinok:     $Priecinok $(if ($existuje) { '(existuje, práva sa nahradia)' } else { '(vytvorí sa)' })"
Write-Host "Zdieľanie:     \\$env:COMPUTERNAME\$Zdielanie $(if ($zd) { '(existuje, práva sa nahradia)' } else { '(vytvorí sa)' })"
Write-Host "Zamestnanci:   $(Meno $sZam)"
Write-Host "HR:            $(Meno $sHR)"
Write-Host "Podpriečinky:  $($PODPRIECINKY -join ', ')"
Write-Host "Program klienta zverejňuje: $(if ($HRPublikuje) { 'HR a správca' } else { 'len správca' })"
foreach ($i in $ine) { Write-Host "POZOR: priečinok je dostupný aj cez zdieľanie $($i.Name)." -ForegroundColor Yellow }
if (-not $Vykonaj) { Write-Host ''; Write-Host 'Toto bola len ukážka, nič sa nezmenilo. Ak údaje sedia, spustite to isté s -Vykonaj.'; exit 0 }

# --- vykonanie ---
$navrat = ''
if ($existuje) {
    [void][IO.Directory]::CreateDirectory($Zaloha)
    $subor = Join-Path $Zaloha ('prava-{0:yyyyMMdd-HHmmss}.txt' -f (Get-Date))
    & "$env:SystemRoot\System32\icacls.exe" $Priecinok /save $subor /t /c /q | Out-Null
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $subor)) { Chyba 'doterajšie práva sa nepodarilo uložiť, nič sa nezmenilo.' }
    $navrat = 'icacls "{0}" /restore "{1}"' -f (Split-Path -Parent $Priecinok), $subor
}
[void][IO.Directory]::CreateDirectory($Priecinok)
$acl = New-Object Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
foreach ($p in $koren) { $acl.AddAccessRule($p) }
[IO.Directory]::SetAccessControl($Priecinok, $acl)
foreach ($d in $PODPRIECINKY) {
    $c = Join-Path $Priecinok $d
    [void][IO.Directory]::CreateDirectory($c)
    $acl = New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection(($d -eq 'klient'), $false)
    foreach ($p in $vlastne[$d]) { $acl.AddAccessRule($p) }
    [IO.Directory]::SetAccessControl($c, $acl)
}
if (-not $zd) {
    # bez práv Everyone; súbory sa nesmú ukladať do vyrovnávacej pamäte offline, razenie by sa mohlo tváriť ako odoslané
    [void](New-SmbShare -Name $Zdielanie -Path $Priecinok -Description 'Dochádzka: razenia z klienta v Accesse' -CachingMode None -FullAccess (Meno $sAdm) -ChangeAccess (Meno $sHR), (Meno $sZam))
} else {
    Get-SmbShareAccess -Name $Zdielanie | ForEach-Object { [void](Revoke-SmbShareAccess -Name $Zdielanie -AccountName $_.AccountName -Force); [void](Unblock-SmbShareAccess -Name $Zdielanie -AccountName $_.AccountName -Force -ErrorAction SilentlyContinue) }
    [void](Grant-SmbShareAccess -Name $Zdielanie -AccountName (Meno $sAdm) -AccessRight Full -Force)
    foreach ($s in $sHR, $sZam) { [void](Grant-SmbShareAccess -Name $Zdielanie -AccountName (Meno $s) -AccessRight Change -Force) }
    Set-SmbShare -Name $Zdielanie -CachingMode None -Force
}
Write-Host ''
Write-Host 'Hotovo, kontrola:'
Skontroluj
if ($navrat) { Write-Host "Návrat pôvodných práv priečinka: $navrat" }
if ($nezhody) { Write-Host "Nezhôd: $nezhody. Pošlite celý výpis." -ForegroundColor Yellow; exit 1 }
Write-Host ''
Write-Host 'Prehľady Môj mesiac v klientovi zapne Nastav-Moj-Mesiac.ps1, keď HR v Accesse nastaví tento priečinok.'
Write-Host "Teraz skúsi práva zamestnanec a potom HR na svojom počítači: Skus-Prava-Dochadzky.ps1 -Cesta \\$env:COMPUTERNAME\$Zdielanie (HR pridá -SomHR$(if ($HRPublikuje) { ' -HRPublikuje' }))"
exit 0
