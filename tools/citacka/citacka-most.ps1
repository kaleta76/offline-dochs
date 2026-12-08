<#
.SYNOPSIS
    Lokálny most medzi čítačkou bezkontaktných kariet (PC/SC, napr. Trust Ceto) a terminálom Dochádzka (PWA v prehliadači).

.DESCRIPTION
    Prehliadač čítačku PC/SC nevidí. Most beží na počítači s čítačkou, číta číslo karty (UID) cez Windows (winscard.dll)
    a posiela ho stránke terminálu cez WebSocket na 127.0.0.1 (len tento počítač). Nič neinštaluje a nevyžaduje práva správcu.
    Protokol a overenie správ: src/lib/card-reader.ts, návod: docs/CITACKA-KARIET.md.

    Most posiela len číslo karty a ATR. Spojenie prijme len z povolených adries stránky (-Povolene) a len na 127.0.0.1.

.PARAMETER Port
    Port na 127.0.0.1 (predvolene 8765; rovnaký musí byť v paneli „Čítačka kariet“ v termináli).
.PARAMETER Povolene
    Adresy stránok (pôvod, napr. https://offline-dochs.lovable.app), ktorým most smie posielať karty. Viac adries sa oddelí čiarkou (bez medzery).
.PARAMETER Diagnostika
    Nespustí server. Ukáže čítačky, ATR a výsledok príkazu na prečítanie UID a po -Sekundy skončí. Použite pri prvom spustení.
.PARAMETER Sekundy
    Ako dlho beží diagnostika (predvolene 60).
.PARAMETER Simulacia
    Bez čítačky: most predstiera čítačku a každé 3 sekundy priloží a odloží skúšobnú kartu. Na skúšku spojenia s terminálom.
.PARAMETER UkazUid
    V okne mosta ukáže celé číslo karty (UID). Predvolene sa v okne (a v záznamoch, ktoré sa môžu posielať ďalej) zapisuje len posledné 4 znaky.
    Číslo sa nikam neukladá ani neposiela, len sa vypíše do tohto okna.
#>
[CmdletBinding()]
param(
    [ValidateRange(1024, 65535)] [int]$Port = 8765,
    [string[]]$Povolene = @('https://offline-dochs.lovable.app'),
    [switch]$Diagnostika,
    [ValidateRange(10, 600)] [int]$Sekundy = 60,
    [switch]$Simulacia,
    [switch]$UkazUid
)

$ErrorActionPreference = 'Stop'
$VerziaMosta = '0.1.0'

if ($env:OS -ne 'Windows_NT' -and -not $Simulacia) {
    throw 'Most pre čítačku funguje len vo Windows (používa winscard.dll). Na skúšku spojenia bez čítačky použite -Simulacia.'
}

# ---------------------------------------------------------------------------------------------------------------------------
# PC/SC cez winscard.dll. Zámerne len jednoduchý C# (verzia 5), aby ho skompiloval aj Windows PowerShell 5.1.
# Každá funkcia vráti objekt R s kódom chyby PC/SC (0 = v poriadku).
# ---------------------------------------------------------------------------------------------------------------------------
$csharp = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;

namespace CitackaMost
{
    public class R
    {
        public uint Code;
        public IntPtr Handle;
        public int Proto;
        public int State;
        public string[] Names;
        public byte[] Data;
    }

    public static class PcSc
    {
        public const uint NoService = 0x8010001D;
        public const uint ServiceStopped = 0x8010001E;
        public const uint NoReadersAvailable = 0x8010002E;
        public const uint NoSmartcard = 0x8010000C;
        public const uint RemovedCard = 0x80100069;
        public const uint SharingViolation = 0x8010000B;
        public const uint UnresponsiveCard = 0x80100066;
        public const uint UnsupportedCard = 0x80100065;

        [DllImport("winscard.dll")]
        static extern int SCardEstablishContext(int scope, IntPtr reserved1, IntPtr reserved2, out IntPtr context);

        [DllImport("winscard.dll")]
        static extern int SCardReleaseContext(IntPtr context);

        [DllImport("winscard.dll", EntryPoint = "SCardListReadersW", CharSet = CharSet.Unicode)]
        static extern int SCardListReaders(IntPtr context, string groups, char[] readers, ref int length);

        [DllImport("winscard.dll", EntryPoint = "SCardConnectW", CharSet = CharSet.Unicode)]
        static extern int SCardConnect(IntPtr context, string reader, int shareMode, int preferredProtocols, out IntPtr card, out int activeProtocol);

        [DllImport("winscard.dll")]
        static extern int SCardDisconnect(IntPtr card, int disposition);

        [DllImport("winscard.dll", EntryPoint = "SCardStatusW", CharSet = CharSet.Unicode)]
        static extern int SCardStatus(IntPtr card, StringBuilder reader, ref int readerLength, out int state, out int protocol, byte[] atr, ref int atrLength);

        [DllImport("winscard.dll")]
        static extern int SCardTransmit(IntPtr card, IntPtr sendPci, byte[] sendBuffer, int sendLength, IntPtr recvPci, byte[] recvBuffer, ref int recvLength);

        [DllImport("kernel32.dll", CharSet = CharSet.Ansi)]
        static extern IntPtr LoadLibrary(string name);

        [DllImport("kernel32.dll", CharSet = CharSet.Ansi)]
        static extern IntPtr GetProcAddress(IntPtr module, string name);

        static uint U(int value)
        {
            return unchecked((uint)value);
        }

        public static R Establish()
        {
            R r = new R();
            IntPtr context;
            r.Code = U(SCardEstablishContext(0, IntPtr.Zero, IntPtr.Zero, out context));
            r.Handle = context;
            return r;
        }

        public static uint Release(IntPtr context)
        {
            return U(SCardReleaseContext(context));
        }

        public static R ListReaders(IntPtr context)
        {
            R r = new R();
            r.Names = new string[0];
            int length = 0;
            int rc = SCardListReaders(context, null, null, ref length);
            r.Code = U(rc);
            if (rc != 0 || length <= 1) { return r; }
            char[] buffer = new char[length];
            rc = SCardListReaders(context, null, buffer, ref length);
            r.Code = U(rc);
            if (rc != 0) { return r; }
            string all = new string(buffer, 0, length);
            List<string> list = new List<string>();
            foreach (string s in all.Split('\0'))
            {
                if (s.Length > 0) { list.Add(s); }
            }
            r.Names = list.ToArray();
            return r;
        }

        public static R Connect(IntPtr context, string reader)
        {
            R r = new R();
            IntPtr card;
            int protocol;
            // 2 = SCARD_SHARE_SHARED (iné programy môžu čítačku používať súbežne), 3 = protokoly T=0 alebo T=1
            r.Code = U(SCardConnect(context, reader, 2, 3, out card, out protocol));
            r.Handle = card;
            r.Proto = protocol;
            return r;
        }

        public static uint Disconnect(IntPtr card)
        {
            // 0 = SCARD_LEAVE_CARD
            return U(SCardDisconnect(card, 0));
        }

        public static R Status(IntPtr card)
        {
            R r = new R();
            StringBuilder name = new StringBuilder(256);
            int nameLength = 256;
            byte[] atr = new byte[64];
            int atrLength = atr.Length;
            int state;
            int protocol;
            r.Code = U(SCardStatus(card, name, ref nameLength, out state, out protocol, atr, ref atrLength));
            r.State = state;
            r.Proto = protocol;
            if (r.Code == 0)
            {
                r.Data = new byte[atrLength];
                Array.Copy(atr, r.Data, atrLength);
            }
            else
            {
                r.Data = new byte[0];
            }
            return r;
        }

        public static R Transmit(IntPtr card, int protocol, byte[] apdu)
        {
            R r = new R();
            IntPtr library = LoadLibrary("winscard.dll");
            IntPtr pci = GetProcAddress(library, protocol == 1 ? "g_rgSCardT0Pci" : "g_rgSCardT1Pci");
            byte[] receive = new byte[300];
            int receiveLength = receive.Length;
            r.Code = U(SCardTransmit(card, pci, apdu, apdu.Length, IntPtr.Zero, receive, ref receiveLength));
            if (r.Code == 0)
            {
                r.Data = new byte[receiveLength];
                Array.Copy(receive, r.Data, receiveLength);
            }
            else
            {
                r.Data = new byte[0];
            }
            return r;
        }
    }
}
'@

if (-not $Simulacia) {
    if (-not ('CitackaMost.PcSc' -as [type])) {
        Add-Type -TypeDefinition $csharp -Language CSharp
    }
}

# ---------------------------------------------------------------------------------------------------------------------------
# Pomocné funkcie
# ---------------------------------------------------------------------------------------------------------------------------
function Write-Log([string]$text) {
    Write-Host ('{0}  {1}' -f (Get-Date -Format 'HH:mm:ss'), $text)
}

# Text čísla karty do okna: predvolene len koniec, s -UkazUid celé číslo (po dvojiciach, ako v paneli terminálu)
function Show-Uid([string]$uid) {
    if ($UkazUid) {
        $pairs = New-Object System.Collections.ArrayList
        for ($i = 0; $i + 1 -lt $uid.Length; $i += 2) { [void]$pairs.Add($uid.Substring($i, 2)) }
        return ('UID ' + ($pairs -join ':'))
    }
    return ('UID …' + $uid.Substring($uid.Length - 4))
}

function ToHex($bytes) {
    if ($null -eq $bytes -or $bytes.Length -eq 0) { return '' }
    $sb = New-Object System.Text.StringBuilder
    foreach ($b in $bytes) { [void]$sb.Append(([int]$b).ToString('X2')) }
    return $sb.ToString()
}

function CodeText([uint32]$code) {
    switch ($code) {
        2148532253 { return 'služba kariet nebeží (0x8010001D)' }
        2148532254 { return 'služba kariet sa zastavila (0x8010001E)' }
        2148532270 { return 'nie je pripojená žiadna čítačka (0x8010002E)' }
        2148532236 { return 'v čítačke nie je karta (0x8010000C)' }
        2148532235 { return 'čítačku používa iný program výlučne (0x8010000B)' }
        2148532326 { return 'karta neodpovedá (0x80100066)' }
        2148532325 { return 'čítačka nepozná tento typ karty (0x80100065)' }
        2148532329 { return 'karta bola odobratá (0x80100069)' }
        default { return ('chyba PC/SC 0x{0:X8}' -f $code) }
    }
}

# Názov typu pamäťovej karty z ATR. Bezkontaktné karty: 3B 8F 80 01 80 4F 0C A0 00 00 03 06 | štandard (1 bajt) | kód typu (2 bajty) | ...
function Get-CardTypeName($atr) {
    if ($null -eq $atr -or $atr.Length -lt 15) { return '' }
    $hex = ToHex $atr
    if ($hex.Length -lt 30 -or -not $hex.StartsWith('3B8F8001804F0CA000000306')) { return '' }
    $code = $hex.Substring(26, 4)
    switch ($code) {
        '0001' { return 'MIFARE Classic 1K' }
        '0002' { return 'MIFARE Classic 4K' }
        '0003' { return 'MIFARE Ultralight' }
        '0026' { return 'MIFARE Mini' }
        '003A' { return 'MIFARE Ultralight C' }
        default { return ('kód typu {0}' -f $code) }
    }
}

# Príkaz na prečítanie UID (PC/SC, časť 3): FF CA 00 00 Le. Chyba 6C xx a 67 00 znamenajú „zlá dĺžka“, skúsi sa iná.
function Read-Uid($handle, [int]$protocol) {
    $result = @{ Ok = $false; Uid = ''; Sw = ''; Detail = ''; Trace = @() }
    $queue = New-Object System.Collections.Queue
    foreach ($x in @(0, 4, 7, 10)) { $queue.Enqueue([int]$x) }
    $tries = 0
    while ($queue.Count -gt 0 -and $tries -lt 6) {
        $le = [int]$queue.Dequeue()
        $tries++
        $apdu = [byte[]](0xFF, 0xCA, 0x00, 0x00, $le)
        $t = [CitackaMost.PcSc]::Transmit($handle, $protocol, $apdu)
        if ($t.Code -ne 0) {
            $result.Detail = 'prenos zlyhal: ' + (CodeText $t.Code)
            $result.Trace += ('FF CA 00 00 {0:X2} -> {1}' -f $le, $result.Detail)
            return $result
        }
        $d = $t.Data
        if ($d.Length -lt 2) {
            $result.Detail = 'čítačka vrátila príliš krátku odpoveď'
            $result.Trace += ('FF CA 00 00 {0:X2} -> {1}' -f $le, $result.Detail)
            return $result
        }
        $sw1 = [int]$d[$d.Length - 2]
        $sw2 = [int]$d[$d.Length - 1]
        $result.Sw = ('{0:X2}{1:X2}' -f $sw1, $sw2)
        $body = New-Object byte[] ($d.Length - 2)
        [Array]::Copy($d, 0, $body, 0, $d.Length - 2)
        $result.Trace += ('FF CA 00 00 {0:X2} -> {1} SW={2}' -f $le, (ToHex $body), $result.Sw)
        if ($sw1 -eq 0x90 -and $sw2 -eq 0x00 -and $body.Length -gt 0) {
            $result.Ok = $true
            $result.Uid = ToHex $body
            return $result
        }
        if ($sw1 -eq 0x6C) {
            $queue.Clear()
            $queue.Enqueue($sw2)
        }
    }
    $result.Detail = 'čítačka nevydala číslo karty (SW ' + $result.Sw + ')'
    return $result
}

# ---------------------------------------------------------------------------------------------------------------------------
# Diagnostika: čo vidí Windows a vydá čítačka UID?
# ---------------------------------------------------------------------------------------------------------------------------
function Invoke-Diagnostics {
    Write-Host ''
    Write-Host ('Diagnostika čítačky kariet (most {0}), {1} s. Po zobrazení čítačky priložte kartu a nechajte ju ležať.' -f $VerziaMosta, $Sekundy)
    Write-Host ('Windows: {0}, PowerShell {1}' -f [System.Environment]::OSVersion.VersionString, $PSVersionTable.PSVersion)
    $deadline = (Get-Date).AddSeconds($Sekundy)
    $ctxResult = [CitackaMost.PcSc]::Establish()
    if ($ctxResult.Code -ne 0) {
        Write-Host ('PC/SC sa nepodarilo spustiť: ' + (CodeText $ctxResult.Code)) -ForegroundColor Red
        Write-Host 'Skontrolujte službu „Smart Card“ (services.msc) a či je čítačka pripojená.'
        return
    }
    $context = $ctxResult.Handle
    $seen = @{}
    $uidOk = $false
    $cardsSeen = 0
    $lastList = $null
    try {
        while ((Get-Date) -lt $deadline) {
            $lr = [CitackaMost.PcSc]::ListReaders($context)
            $names = @($lr.Names)
            $listText = $names -join ' | '
            if ($listText -ne $lastList) {
                $lastList = $listText
                if ($names.Count -eq 0) { Write-Host ('Čítačky: žiadna (' + (CodeText $lr.Code) + ')') -ForegroundColor Yellow }
                else { Write-Host ('Čítačky: ' + $listText) -ForegroundColor Green }
            }
            foreach ($name in $names) {
                $c = [CitackaMost.PcSc]::Connect($context, $name)
                if ($c.Code -eq 0) {
                    $cardsSeen++
                    Write-Host ''
                    Write-Host ('Karta na čítačke „{0}“, aktívny protokol {1}' -f $name, $c.Proto)
                    $s = [CitackaMost.PcSc]::Status($c.Handle)
                    if ($s.Code -eq 0) {
                        $typeName = Get-CardTypeName $s.Data
                        Write-Host ('  ATR: {0}{1}' -f (ToHex $s.Data), $(if ($typeName) { '  (' + $typeName + ')' } else { '' }))
                    }
                    else { Write-Host ('  ATR sa nepodarilo prečítať: ' + (CodeText $s.Code)) }
                    $u = Read-Uid $c.Handle $c.Proto
                    foreach ($line in $u.Trace) { Write-Host ('  ' + $line) }
                    if ($u.Ok) {
                        $uidOk = $true
                        Write-Host ('  UID: {0}  ({1} bajtov)' -f $u.Uid, ($u.Uid.Length / 2)) -ForegroundColor Green
                    }
                    else { Write-Host ('  UID sa neprečítalo: ' + $u.Detail) -ForegroundColor Red }
                    # počkať na odloženie karty, aby sa nevypisovala dokola
                    $guard = (Get-Date).AddSeconds(15)
                    while ((Get-Date) -lt $guard -and (Get-Date) -lt $deadline) {
                        $st = [CitackaMost.PcSc]::Status($c.Handle)
                        if ($st.Code -ne 0 -or $st.State -eq 1) { break }
                        Start-Sleep -Milliseconds 300
                    }
                    [void][CitackaMost.PcSc]::Disconnect($c.Handle)
                    Write-Host '  Karta odložená.'
                }
                elseif ($c.Code -ne [CitackaMost.PcSc]::NoSmartcard -and $c.Code -ne [CitackaMost.PcSc]::RemovedCard) {
                    $key = $name + '|' + $c.Code
                    if (-not $seen.ContainsKey($key)) {
                        $seen[$key] = $true
                        Write-Host ('Čítačka „{0}“: {1}' -f $name, (CodeText $c.Code)) -ForegroundColor Yellow
                    }
                }
            }
            Start-Sleep -Milliseconds 300
        }
    }
    finally {
        [void][CitackaMost.PcSc]::Release($context)
    }
    Write-Host ''
    Write-Host '--- Súhrn ---'
    Write-Host ('Čítačky: ' + $(if ($lastList) { $lastList } else { 'žiadna' }))
    Write-Host ('Priložené karty: ' + $cardsSeen)
    if ($uidOk) { Write-Host 'Výsledok: čítačka vydáva číslo karty (UID). Most bude fungovať.' -ForegroundColor Green }
    elseif ($cardsSeen -eq 0) { Write-Host 'Výsledok: karta sa nezistila. Priložte kartu (MIFARE/NFC, nie 125 kHz) na stred čítačky a skúste znova.' -ForegroundColor Yellow }
    else { Write-Host 'Výsledok: karta sa zistila, ale číslo sa neprečítalo. Pošlite tento výpis.' -ForegroundColor Red }
}

# ---------------------------------------------------------------------------------------------------------------------------
# Správy pre stránku (protokol verzie 1, pozri src/lib/card-reader.ts). JSON sa skladá ručne: pevný tvar, žiadne prekvapenia.
# ---------------------------------------------------------------------------------------------------------------------------
function JStr([string]$s) {
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append('"')
    foreach ($ch in $s.ToCharArray()) {
        $c = [int]$ch
        if ($c -eq 34) { [void]$sb.Append('\"') }
        elseif ($c -eq 92) { [void]$sb.Append('\\') }
        elseif ($c -lt 32 -or $c -eq 127) { [void]$sb.Append(('\u{0:x4}' -f $c)) }
        else { [void]$sb.Append($ch) }
    }
    [void]$sb.Append('"')
    return $sb.ToString()
}

function Msg-Hello { return '{"v":1,"type":"hello","bridge":"citacka-most","version":' + (JStr $VerziaMosta) + '}' }
function Msg-Ping { return '{"v":1,"type":"ping"}' }
function Msg-Removed { return '{"v":1,"type":"removed"}' }
function Msg-Error([string]$text) { return '{"v":1,"type":"error","message":' + (JStr $text) + '}' }
function Msg-Status($readers, [bool]$card) {
    $parts = @()
    foreach ($r in @($readers)) { if ($null -ne $r) { $parts += (JStr ([string]$r)) } }
    $flag = if ($card) { 'true' } else { 'false' }
    return '{"v":1,"type":"status","readers":[' + ($parts -join ',') + '],"card":' + $flag + '}'
}
function Msg-Card([string]$uid, [string]$atr, [string]$reader) {
    $m = '{"v":1,"type":"card","uid":"' + $uid + '"'
    if ($atr.Length -gt 0) { $m += ',"atr":"' + $atr + '"' }
    $m += ',"reader":' + (JStr $reader) + '}'
    return $m
}

# ---------------------------------------------------------------------------------------------------------------------------
# Stav čítačiek a ich sledovanie
# ---------------------------------------------------------------------------------------------------------------------------
$script:ctx = [IntPtr]::Zero
$script:readerNames = @()
$script:cardState = @{}        # názov čítačky -> @{ Handle; Uid }
$script:connError = @{}        # názov čítačky -> posledný kód chyby, aby sa hlásenie neopakovalo
$script:lastCard = $null       # posledná správa „card“, kým karta leží (pre novo pripojenú stránku)
$script:lastReaderCheck = [datetime]::MinValue
$script:serviceError = ''
$script:simStart = Get-Date
$script:simPhase = -1

function Get-AnyCard { return ($script:cardState.Count -gt 0) }

function Reset-Context {
    foreach ($k in @($script:cardState.Keys)) {
        try { [void][CitackaMost.PcSc]::Disconnect($script:cardState[$k].Handle) } catch { }
    }
    $script:cardState = @{}
    $script:connError = @{}
    if ($script:ctx.ToInt64() -ne 0) {
        try { [void][CitackaMost.PcSc]::Release($script:ctx) } catch { }
    }
    $script:ctx = [IntPtr]::Zero
}

# Jedno kolo sledovania. Vráti zoznam správ, ktoré treba poslať stránke.
function Poll-Real {
    $out = New-Object System.Collections.ArrayList
    $statusChanged = $false

    if ($script:ctx.ToInt64() -eq 0) {
        $e = [CitackaMost.PcSc]::Establish()
        if ($e.Code -ne 0) {
            $text = 'PC/SC sa nepodarilo spustiť: ' + (CodeText $e.Code)
            if ($script:serviceError -ne $text) {
                $script:serviceError = $text
                Write-Log $text
                [void]$out.Add((Msg-Error $text))
            }
            return , $out
        }
        $script:ctx = $e.Handle
        $script:serviceError = ''
        $script:lastReaderCheck = [datetime]::MinValue
    }

    # Zoznam čítačiek sa kontroluje raz za 2 s
    if (((Get-Date) - $script:lastReaderCheck).TotalMilliseconds -ge 2000) {
        $script:lastReaderCheck = Get-Date
        $lr = [CitackaMost.PcSc]::ListReaders($script:ctx)
        if ($lr.Code -eq [CitackaMost.PcSc]::ServiceStopped -or $lr.Code -eq [CitackaMost.PcSc]::NoService) {
            Reset-Context
            $text = 'Služba kariet sa zastavila, pripájam znova'
            Write-Log $text
            [void]$out.Add((Msg-Error $text))
            return , $out
        }
        $names = @($lr.Names)
        if (($names -join '|') -ne ($script:readerNames -join '|')) {
            $script:readerNames = $names
            $statusChanged = $true
            if ($names.Count -eq 0) { Write-Log 'Čítačka nie je pripojená' } else { Write-Log ('Čítačky: ' + ($names -join ', ')) }
        }
        foreach ($k in @($script:cardState.Keys)) {
            if ($names -notcontains $k) {
                try { [void][CitackaMost.PcSc]::Disconnect($script:cardState[$k].Handle) } catch { }
                $script:cardState.Remove($k)
                $script:lastCard = $null
                [void]$out.Add((Msg-Removed))
                $statusChanged = $true
            }
        }
    }

    foreach ($name in $script:readerNames) {
        $st = $script:cardState[$name]
        if ($null -ne $st) {
            $s = [CitackaMost.PcSc]::Status($st.Handle)
            if ($s.Code -ne 0 -or $s.State -eq 1) {
                try { [void][CitackaMost.PcSc]::Disconnect($st.Handle) } catch { }
                $script:cardState.Remove($name)
                $script:lastCard = $null
                Write-Log 'Karta odložená'
                [void]$out.Add((Msg-Removed))
                $statusChanged = $true
            }
            continue
        }
        $c = [CitackaMost.PcSc]::Connect($script:ctx, $name)
        if ($c.Code -eq 0) {
            $script:connError.Remove($name)
            $atr = ''
            $s = [CitackaMost.PcSc]::Status($c.Handle)
            if ($s.Code -eq 0) { $atr = ToHex $s.Data }
            $u = Read-Uid $c.Handle $c.Proto
            $script:cardState[$name] = @{ Handle = $c.Handle; Uid = $u.Uid }
            $statusChanged = $true
            if ($u.Ok -and @(4, 7, 10) -contains ($u.Uid.Length / 2)) {
                $script:lastCard = Msg-Card $u.Uid $atr $name
                # do okna sa predvolene nezapisuje celé číslo karty, len jeho koniec (celé len s -UkazUid)
                Write-Log ('Karta priložená (' + (Show-Uid $u.Uid) + ')')
                [void]$out.Add((Msg-Status $script:readerNames $true))
                [void]$out.Add($script:lastCard)
                $statusChanged = $false
            }
            elseif ($u.Ok) {
                $text = 'Neobvyklá dĺžka čísla karty (' + ($u.Uid.Length / 2) + ' bajtov), terminál ju neprijme'
                Write-Log $text
                [void]$out.Add((Msg-Error $text))
            }
            else {
                $text = 'Kartu sa nepodarilo prečítať: ' + $u.Detail
                Write-Log $text
                [void]$out.Add((Msg-Error $text))
            }
        }
        elseif ($c.Code -eq [CitackaMost.PcSc]::NoSmartcard -or $c.Code -eq [CitackaMost.PcSc]::RemovedCard) {
            # prázdna čítačka alebo karta práve odložená: nie je to chyba (Windows ju ešte chvíľu hlási ako odobratú)
            $script:connError.Remove($name)
        }
        else {
            if (-not $script:connError.ContainsKey($name) -or $script:connError[$name] -ne $c.Code) {
                $script:connError[$name] = $c.Code
                $text = 'Čítačka „' + $name + '“: ' + (CodeText $c.Code)
                Write-Log $text
                [void]$out.Add((Msg-Error $text))
            }
        }
    }

    if ($statusChanged) { [void]$out.Add((Msg-Status $script:readerNames (Get-AnyCard))) }
    return , $out
}

# Simulácia: karta sa každé 3 s priloží a odloží
function Poll-Sim {
    $out = New-Object System.Collections.ArrayList
    $phase = [int][math]::Floor(((Get-Date) - $script:simStart).TotalSeconds / 3)
    if ($phase -eq $script:simPhase) { return , $out }
    $first = ($script:simPhase -lt 0)
    $script:simPhase = $phase
    $name = 'Simulovaná čítačka (bez hardvéru)'
    if ($first) { $script:readerNames = @($name); [void]$out.Add((Msg-Status $script:readerNames $false)) }
    if ($phase % 2 -eq 1) {
        $uid = '08{0:X6}' -f (0x123400 + $phase)
        $script:cardState['sim'] = @{ Handle = [IntPtr]::Zero; Uid = $uid }
        $script:lastCard = Msg-Card $uid '3B8F8001804F0CA0000003060300010000000068' $name
        Write-Log ('Simulovaná karta priložená (' + (Show-Uid $uid) + ')')
        [void]$out.Add((Msg-Status $script:readerNames $true))
        [void]$out.Add($script:lastCard)
    }
    elseif (-not $first) {
        $script:cardState.Remove('sim')
        $script:lastCard = $null
        Write-Log 'Simulovaná karta odložená'
        [void]$out.Add((Msg-Removed))
        [void]$out.Add((Msg-Status $script:readerNames $false))
    }
    return , $out
}

# ---------------------------------------------------------------------------------------------------------------------------
# WebSocket server na 127.0.0.1
# ---------------------------------------------------------------------------------------------------------------------------
$script:clients = New-Object System.Collections.ArrayList
$script:listener = $null
$script:pending = $null
# Pri spustení cez -File (aj cez .cmd) príde zoznam ako jeden text, preto sa delí aj podľa čiarky, bodkočiarky a medzery
$allowed = @($Povolene | ForEach-Object { $_ -split '[,; ]+' } | ForEach-Object { $_.Trim().TrimEnd('/') } | Where-Object { $_.Length -gt 0 })

function Send-To($socket, [string]$text) {
    try {
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
        $segment = New-Object 'System.ArraySegment[byte]' -ArgumentList (, $bytes)
        $task = $socket.SendAsync($segment, [System.Net.WebSockets.WebSocketMessageType]::Text, $true, [System.Threading.CancellationToken]::None)
        return [bool]$task.Wait(2000)
    }
    catch { return $false }
}

function Drop-Client($socket) {
    [void]$script:clients.Remove($socket)
    try { $socket.Abort() } catch { }
    try { $socket.Dispose() } catch { }
}

function Send-All($messages) {
    foreach ($m in $messages) {
        $dead = @()
        foreach ($c in @($script:clients)) {
            if (-not (Send-To $c $m)) { $dead += , $c }
        }
        foreach ($c in $dead) { Drop-Client $c; Write-Log ('Stránka sa odpojila (pripojené: {0})' -f $script:clients.Count) }
    }
}

function Handle-Context($context) {
    $request = $context.Request
    $origin = [string]$request.Headers['Origin']
    $hostHeader = [string]$request.Headers['Host']
    $hostOk = ($hostHeader -eq ('127.0.0.1:' + $Port)) -or ($hostHeader -eq ('localhost:' + $Port))
    $originOk = ($origin.Length -eq 0) -or ($allowed -contains $origin.TrimEnd('/'))
    if (-not $hostOk) {
        $context.Response.StatusCode = 403
        $context.Response.Close()
        return
    }
    if (-not $request.IsWebSocketRequest) {
        $body = [System.Text.Encoding]::UTF8.GetBytes('citacka-most ' + $VerziaMosta + ' beží. Pripojenie je len cez WebSocket z terminálu.')
        $context.Response.StatusCode = 200
        $context.Response.ContentType = 'text/plain; charset=utf-8'
        $context.Response.ContentLength64 = $body.Length
        $context.Response.OutputStream.Write($body, 0, $body.Length)
        $context.Response.Close()
        return
    }
    if (-not $originOk) {
        Write-Log ('Spojenie odmietnuté: stránka {0} nie je povolená (parameter -Povolene)' -f $origin)
        $context.Response.StatusCode = 403
        $context.Response.Close()
        return
    }
    try {
        $wsContext = $context.AcceptWebSocketAsync([NullString]::Value).Result
        $socket = $wsContext.WebSocket
    }
    catch {
        Write-Log ('Spojenie sa nepodarilo prijať: ' + $_.Exception.Message)
        try { $context.Response.Close() } catch { }
        return
    }
    [void]$script:clients.Add($socket)
    Write-Log ('Stránka pripojená (pripojené: {0})' -f $script:clients.Count)
    $first = New-Object System.Collections.ArrayList
    [void]$first.Add((Msg-Hello))
    [void]$first.Add((Msg-Status $script:readerNames (Get-AnyCard)))
    if ($null -ne $script:lastCard) { [void]$first.Add($script:lastCard) }
    foreach ($m in $first) {
        if (-not (Send-To $socket $m)) { Drop-Client $socket; return }
    }
}

function Accept-Pending {
    while ($null -ne $script:pending -and $script:pending.IsCompleted) {
        $context = $null
        try { $context = $script:listener.EndGetContext($script:pending) } catch { $context = $null }
        if (-not $script:listener.IsListening) { return }
        $script:pending = $script:listener.BeginGetContext($null, $null)
        if ($null -ne $context) {
            try { Handle-Context $context } catch { Write-Log ('Chyba pri prijatí spojenia: ' + $_.Exception.Message) }
        }
    }
}

function Start-Bridge {
    $script:listener = New-Object System.Net.HttpListener
    $script:listener.Prefixes.Add('http://127.0.0.1:' + $Port + '/')
    try { $script:listener.Start() }
    catch {
        Write-Host ('Server sa nepodarilo spustiť na porte {0}: {1}' -f $Port, $_.Exception.Message) -ForegroundColor Red
        Write-Host '  - Port môže používať iný program (skúste iný: -Port 8766 a rovnaký v paneli terminálu).'
        Write-Host ('  - Ak je to chyba oprávnenia, raz v príkazovom riadku správcu: netsh http add urlacl url=http://127.0.0.1:{0}/ user=%USERNAME%' -f $Port)
        throw
    }
    $script:pending = $script:listener.BeginGetContext($null, $null)
    Write-Host ''
    Write-Host ('Most pre čítačku kariet {0} beží na ws://127.0.0.1:{1}/' -f $VerziaMosta, $Port) -ForegroundColor Green
    Write-Host ('Povolené stránky: ' + ($allowed -join ', '))
    if ($Simulacia) { Write-Host 'Režim SIMULÁCIA: čítačka sa len predstiera.' -ForegroundColor Yellow }
    Write-Host 'Okno nechajte otvorené. Neklikajte doň myšou (označenie textu most pozastaví; pomôže Enter). Koniec: Ctrl+C.'
    Write-Host ''
}

function Invoke-Bridge {
    Start-Bridge
    $lastPing = Get-Date
    try {
        while ($true) {
            Accept-Pending
            if ($Simulacia) { $messages = Poll-Sim } else {
                try { $messages = Poll-Real }
                catch {
                    Write-Log ('Chyba pri čítaní čítačky: ' + $_.Exception.Message)
                    Reset-Context
                    $messages = New-Object System.Collections.ArrayList
                }
            }
            if ($messages.Count -gt 0) { Send-All $messages }
            if (((Get-Date) - $lastPing).TotalSeconds -ge 5) {
                $lastPing = Get-Date
                if ($script:clients.Count -gt 0) { Send-All @((Msg-Ping)) }
            }
            Start-Sleep -Milliseconds 250
        }
    }
    finally {
        foreach ($c in @($script:clients)) { Drop-Client $c }
        try { $script:listener.Stop(); $script:listener.Close() } catch { }
        if (-not $Simulacia) { Reset-Context }
        Write-Host 'Most zastavený.'
    }
}

if ($Diagnostika) {
    if ($Simulacia) { throw 'Diagnostika a simulácia sa nedajú spojiť.' }
    Invoke-Diagnostics
}
else {
    Invoke-Bridge
}
