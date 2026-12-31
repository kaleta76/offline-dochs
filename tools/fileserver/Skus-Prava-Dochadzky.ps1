#requires -Version 5.1
<#
Skúška práv na zdieľanom priečinku dochádzky. Spustí ju obyčajný zamestnanec a potom človek z HR, každý pod svojím účtom na svojom počítači.
Vytvorí len malé súbory skuska-*.txt. Zamestnanec ich zmazať nemôže (to je správne), zmaže ich skúška spustená človekom z HR.

  .\Skus-Prava-Dochadzky.ps1 -Cesta \\server\dochadzka              zamestnanec
  .\Skus-Prava-Dochadzky.ps1 -Cesta \\server\dochadzka -SomHR       HR, spustiť až po zamestnancovi (-HRPublikuje, ak bolo aj pri nastavení)
  ... -Mesiac 9000001 -CudzieCislo 9000002                          zamestnanec 9000001 navyše skúsi Môj mesiac: svoj číta, cudzí nie

Návratový kód: 0 všetko podľa návrhu, 1 nezhoda.
#>
param(
    [Parameter(Mandatory = $true)][string]$Cesta,
    [switch]$SomHR,
    [switch]$HRPublikuje,
    [ValidatePattern('^[A-Za-z0-9]{1,20}$')][string]$Mesiac,
    [ValidatePattern('^[A-Za-z0-9]{1,20}$')][string]$CudzieCislo
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$zle = 0
function Skus([string]$Nazov, [bool]$MaIst, [scriptblock]$Blok) {
    $preco = ''
    try { [void](& $Blok); $slo = $true } catch { $slo = $false; $preco = $_.Exception.Message -replace '\s+', ' ' }
    $ok = ($slo -eq $MaIst)
    if (-not $ok) { $script:zle++ }
    $co = if ($slo) { 'ide' } else { 'odmietnuté' }
    $t = '{0,-5} {1}: {2}' -f $(if ($ok) { 'OK' } else { 'ZLE' }), $Nazov, $co
    if (-not $ok -and $preco) { $t += " ($preco)" }
    Write-Host $t -ForegroundColor $(if ($ok) { 'Gray' } else { 'Yellow' })
}
$prijem = Join-Path $Cesta 'prijem'
$moj = 'skuska-{0}-{1:yyyyMMddHHmmss}.txt' -f ($env:USERNAME -replace '[^A-Za-z0-9._-]', '_'), (Get-Date)
$f = Join-Path $prijem $moj
Write-Host "Účet: $env:USERDOMAIN\$env:USERNAME, priečinok: $Cesta, skúša sa ako $(if ($SomHR) { 'HR' } else { 'zamestnanec' })"

Skus 'zoznam priečinkov' $true { $n = @([IO.Directory]::GetDirectories($Cesta) | ForEach-Object { [IO.Path]::GetFileName($_) }); foreach ($d in 'prijem', 'konfiguracia', 'klient', 'spracovane', 'chybne') { if ($SomHR -and $n -notcontains $d) { throw "chýba $d" } } }
Skus 'prijem: pridať súbor' $true { $s = New-Object IO.FileStream($f, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None); $s.WriteByte(120); $s.Close() }
Skus 'prijem: pozrieť zoznam súborov' $SomHR.IsPresent { [IO.Directory]::GetFiles($prijem) }
Skus 'prijem: prečítať svoj súbor' $SomHR.IsPresent { [IO.File]::ReadAllText($f) }
Skus 'prijem: zmeniť svoj súbor' $SomHR.IsPresent { $s = New-Object IO.FileStream($f, [IO.FileMode]::Open, [IO.FileAccess]::Write); $s.WriteByte(121); $s.Close() }
Skus 'prijem: vytvoriť podpriečinok' $SomHR.IsPresent { $p = Join-Path $prijem ('skuska-' + [guid]::NewGuid().ToString('N').Substring(0, 8)); [void][IO.Directory]::CreateDirectory($p); if ($SomHR) { [IO.Directory]::Delete($p) } }
Skus 'prijem: zmazať svoj súbor' $SomHR.IsPresent { [IO.File]::Delete($f) }
foreach ($d in 'konfiguracia', 'klient') {
    $g = Join-Path (Join-Path $Cesta $d) $moj
    Skus "${d}: čítať" $true { [IO.Directory]::GetFiles((Join-Path $Cesta $d)) }
    Skus "${d}: zapisovať" ($SomHR -and ($d -ne 'klient' -or $HRPublikuje)) { [IO.File]::WriteAllText($g, 'x'); [IO.File]::Delete($g) }
}
if (Test-Path -LiteralPath (Join-Path $Cesta 'mesiac')) { Skus 'mesiac: zoznam všetkých' $SomHR.IsPresent { [IO.Directory]::GetDirectories((Join-Path $Cesta 'mesiac')) } }
if ($Mesiac) {
    $m = Join-Path (Join-Path $Cesta 'mesiac') $Mesiac
    Skus 'mesiac: čítať svoj priečinok' $true { [IO.Directory]::GetFiles($m) }
    if (-not $SomHR) { Skus 'mesiac: zapisovať do svojho' $false { [IO.File]::WriteAllText((Join-Path $m $moj), 'x') } }
}
if ($CudzieCislo -and -not $SomHR) {
    $m = Join-Path (Join-Path $Cesta 'mesiac') $CudzieCislo
    Skus 'mesiac: pozrieť cudzí priečinok' $false { [IO.Directory]::GetFiles($m) }
    Skus 'mesiac: čítať cudzí prehľad' $false { [IO.File]::ReadAllText((Join-Path $m 'mesiac.txt')) }
}
foreach ($d in 'spracovane', 'chybne') { Skus "${d}: čítať" $SomHR.IsPresent { [IO.Directory]::GetFiles((Join-Path $Cesta $d)) } }

if ($SomHR) {
    $o = @([IO.Directory]::GetFiles($prijem, 'skuska-*.txt'))
    Write-Host "Skúšobné súbory zamestnancov v prijem: $($o.Count) (každá skúška zamestnanca tam mala nechať jeden)"
    foreach ($x in $o) {
        $v = try { [IO.File]::GetAccessControl($x).GetOwner([Security.Principal.NTAccount]).Value } catch { 'nezistený' }
        Write-Host "      $([IO.Path]::GetFileName($x)), vlastník $v"
        [IO.File]::Delete($x)
    }
    if (-not $o.Count) { Write-Host 'POZOR  Buď zamestnanec skúšku ešte nespustil, alebo svoj súbor zmazal, čo nesmie ísť.' -ForegroundColor Yellow }
} else {
    # klient pozná zamestnanca podľa osobného čísla pri účte v doméne; číslo sa nevypisuje
    try {
        $h = New-Object DirectoryServices.DirectorySearcher("(&(objectCategory=person)(sAMAccountName=$($env:USERNAME -replace '([\\*()])', '')))", [string[]]('employeeID', 'employeeNumber'))
        $r = $h.FindOne()
        $kde = @('employeeid', 'employeenumber' | Where-Object { $r -and $r.Properties[$_].Count })
        if ($kde.Count) { Write-Host "OK    osobné číslo pri účte: vyplnené ($($kde[0]))" } else { $zle++; Write-Host 'ZLE   osobné číslo pri účte: chýba (employeeID ani employeeNumber), klient zamestnanca nespozná' -ForegroundColor Yellow }
    } catch { $zle++; Write-Host "ZLE   osobné číslo pri účte sa nedá zistiť: $($_.Exception.Message)" -ForegroundColor Yellow }
}
if ($zle) { Write-Host "Nezhôd: $zle. Pošlite správcovi celý výpis." -ForegroundColor Yellow; exit 1 }
Write-Host 'Práva fungujú podľa návrhu.'
exit 0
