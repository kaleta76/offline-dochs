Attribute VB_Name = "mod_19_TerminalImport"
'@Verzia 1.11.2
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_19_TerminalImport
' POPIS: Import razení zo súboru terminála (kontrakt v1: punches_*.csv) do Accessu.
'        Súbor sa najprv OVERÍ (hlavička, počet riadkov, SHA-256 pätičky, hash reťaz po používateľovi),
'        potom sa kódy terminála (code + direction) PREVEDÚ na prerušenia a kódy razenia Accessu
'        (tabuľka TerminalMapaKodov) a razenia sa uložia do TerminalInbox (idempotentne podľa external_id).
'        Spracovanie inboxu do DochadzkaImport robí mod_12_TerminalPriprava.SpracujInbox
'        (neznáme osobné číslo -> CHYBA, uzavretý mesiac -> UZAVRETY, duplicita -> DUPLICITA).
'
'        Pravidlá párovania (za zamestnanca a lokálny deň, podľa času):
'          WORK/IN        po otvorenom prerušení = jeho koniec (K), inak príchod (Z č. 1)
'          WORK/OUT       posledný WORK/OUT dňa (po ňom už nie je WORK/IN) = odchod (K č. 1);
'                         WORK/OUT medzi príchodmi = začiatok obeda (nastavenie TerminalOdchodBezDovodu = OBED)
'                         alebo odchod (= ODCHOD; potom ďalší WORK/IN je nový príchod)
'          X/OUT          začiatok prerušenia, ktoré je pre kód X v TerminalMapaKodov (Z)
'        Nezmyselné poradie (dvojitý príchod, koniec bez začiatku ...) importér NEOPRAVUJE: razenie sa
'        uloží tak, ako prišlo, a anomáliu rozpozná výpočet dňa (mod_08_UdalostiDna), rovnako ako pri iných zdrojoch.
'
'        PÁROVANIE CELÉHO DŇA (1.5.0): razenia jedného dňa môžu prísť v rôznych dávkach (kiosk a klient v Accesse, oprava schválená
'        po importe, neskoro odoslané razenie, zneplatnenie). Po každom príjme sa preto dotknuté dni spárujú znova zo VŠETKÝCH platných
'        razení dňa bez ohľadu na zdroj (PreparujDni, pôvodný kód a smer sú v TerminalInbox.Payload). Nemení sa uzavretý mesiac ani deň,
'        ktorý HR ručne upravila alebo má razenia z iného zdroja; také dni report vypíše na kontrolu.
'
'        Identita: terminál pozná len osobné číslo SAP. TerminalMapaOsob (voliteľná) ho prevedie na OsobneCislo;
'        inak sa hľadá presná zhoda a zhoda po odstránení / doplnení úvodných núl.
'
'        DIERA V REŤAZI (1.6.0): keď pri razení uprostred súboru chýba predchádzajúce razenie toho istého používateľa, import sa
'        nezastaví (contract/CHANGELOG 1.0.1): razenie sa prijme, v TerminalInbox dostane značku Kontrola a vypíše ho kontrola pred
'        uzávierkou. Import zastaví nesediaci hash záznamu, vetvenie reťaze a odkaz na cudzí alebo neskorší záznam.
'
'        ODCHÝLKA ČASU (1.8.0): razenie, ktoré prišlo na server o viac než TerminalOdchylkaMin minút neskôr (predvolene 60, 0 = nekontrolovať),
'        alebo má čas viac než 5 minút pred časom servera, sa prijme a dostane značku Kontrola. Počíta sa ako ostatné. Opravy
'        schválené vedúcim sa nekontrolujú. Rozdiel sa počíta z časov, ktoré chráni hash záznamu, nie zo stĺpca drift_minutes.
'
'        ČAS SÚBORU (1.9.0): pri ostrom importe sa uloží, kedy vznikol najnovší súbor za mesiac (čas súboru vo Windows). Kontrola pred
'        uzávierkou podľa neho pozná súbor stiahnutý pred koncom mesiaca. Uloženie prílohy z e-mailu tento čas zmení, vtedy to nezistí.
'
'        ZNEPLATNENÉ RAZENIA (kontrakt v1.1, voids_RRRRMM.csv): razenie, ktoré zamestnanec zneplatnil v terminále (napr. duplicita) a vedúci
'        schválil, sa v Accesse NEMAŽE: riadok DochadzkaImport dostane Platnost = False a DovodNeplatnosti = 'ZNEPLATNENE_V_TERMINALI'.
'        Zneplatnenia sa ukladajú do TerminalZneplatnenia a použijú sa, až keď je razenie v dochádzke a mesiac nie je uzavretý.
'
'        OVERENIE ZARIADENÍ (1.3.0): príznak device_verification (verified / unverified / confirmed) a ID zariadenia sa ukladajú
'        do TerminalInbox (Overenie, ZariadenieID). Report importu hlási razenia z neschválených zariadení a zamestnancov s viac než
'        jedným overeným zariadením v súbore. Razenia sa tým nemenia ani nezastavujú, počítajú sa ako doteraz. Ak vedúci neoverené
'        razenie v termináli potvrdí, pri ďalšom importe sa zmení iba príznak (AktualizujOverenie).
'
'        SAMOČINNÝ TEST (SamoTestTerminalu) overí SHA-256 na známych vektoroch, mapovanie kódov, načíta testovací
'        súbor "nanečisto", na požiadanie ho importuje pre testovacích zamestnancov 90000xx, prepočíta mesiac a
'        zapíše súbory terminal_test_report.txt a terminal_test_access_vysledky.csv (na porovnanie s terminálom).
' ZOZNAM VEREJNÝCH PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - ZabezpecTabulky(db)                      : Vytvorí TerminalMapaKodov (s predvoľbou) a TerminalMapaOsob.
' - NastavPredvolbuMapovania(db)             : Zapíše predvolené mapovanie siedmich kódov terminála na prerušenia.
' - ImportujSubor(cesta, nanecisto, prisne)  : Overí a importuje súbor; vráti textový report.
' - MesiacZNazvuSuboru(nazov, peciatka) / CasVznikuSuboru(...) : Ktorý mesiac súbor nesie a kedy vznikol (pre kontrolu pred uzávierkou).
' - PocetyImportu(nove, zname, zle) / OrganizaciaSuboru() : Výsledok posledného importu pre dávky (mod_28_Davky); False = nezapísalo sa všetko.
' - PrevedRazeniaKlienta(...)                : Párovanie razení z klienta v Accesse (mod_22_KlientRazenia) rovnako ako pri termináli.
' - PreparujDni(db, dni)                      : Znova spáruje dni (slovník "osobné číslo|RRRR-MM-DD") zo všetkých zdrojov; vráti report.
' - PreparujMesiac(rok, mesiac)              : To isté pre všetky dni mesiaca s razeniami z terminála alebo klienta (dni prijaté pred 1.5.0).
' - JeTvarKodu(kod)                          : Má text tvar kódu razenia?
' - SamoTestTerminalu(cestaCSV)              : Test s reportom (súbory v priečinku databázy).
' - OdstranTestoveData()                     : Zmaže testovacie údaje zamestnancov 9000001 až 9000099.
' - JeSuborZneplatneni(cesta)                : Je súbor zoznam zneplatnených razení (voids_*.csv, kontrakt v1.1)?
' - ImportujZneplatnenia(cesta, nanecisto, prepocitat) : Overí a uloží zneplatnenia, použije ich na razenia v dochádzke.
' - SpracujZneplatnenia(prepocitat)           : Znova skúsi použiť čakajúce zneplatnenia (razenie importované neskôr, otvorený mesiac).
' - SamoTestZneplatneni(cestaCSV)             : Test zneplatnení nad testovacími údajmi 90000xx, prepočet a výsledky na porovnanie.
'===============================================================================

Private Type TRazenie
    PunchID As Long
    ExterneID As String
    Osc As String             ' osobné číslo SAP z terminála
    Kod As String             ' WORK, DOCTOR, TRIP, ...
    Smer As String            ' IN / OUT
    Lokalny As Date           ' lokálny čas razenia (Europe/Bratislava)
    Den As String             ' lokálny deň RRRR-MM-DD
    CasUtc As String          ' RRRR-MM-DDTHH:MM:SS (bez Z)
    CasServer As String       ' RRRR-MM-DDTHH:MM:SS (bez Z)
    UserUuid As String
    PrevHash As String
    RecHash As String
    DeviceID As String
    Zdroj As String           ' terminal / correction
    Overenie As String        ' verified / unverified / confirmed
    Riadok As String          ' pôvodný riadok súboru (do Payload)
    CisloPrer As Long         ' výsledné prerušenie v Accesse (0 = neurčené)
    SmerAccess As String      ' Z / K
    KodRazenia As Long        ' kód razenia v Accesse (100 až 133)
    Chyba As String
    Diera As Boolean          ' v súbore chýba predchádzajúce razenie používateľa (hash reťaz)
    Odchylka As String        ' dôvod kontroly pre rozdiel času zariadenia a servera ("" = v poriadku)
End Type

Private mP2(0 To 30) As Long
Private mK(0 To 63) As Long
Private mInit As Boolean

Private mImpOk As Boolean          ' posledný import prebehol celý (pozri PocetyImportu)
Private mImpNove As Long
Private mImpZname As Long
Private mImpZle As Long
Private mImpOrg As String

'===============================================================================
' SHA-256 (čistý VBA, bez .NET) - 32-bitové Long so znamienkom, preto vlastné sčítanie a posuny
'===============================================================================
Private Sub InitSha()
    Dim i As Long
    If mInit Then Exit Sub
    mP2(0) = 1
    For i = 1 To 30
        mP2(i) = mP2(i - 1) * 2
    Next i
    mK(0) = &H428A2F98
    mK(1) = &H71374491
    mK(2) = &HB5C0FBCF
    mK(3) = &HE9B5DBA5
    mK(4) = &H3956C25B
    mK(5) = &H59F111F1
    mK(6) = &H923F82A4
    mK(7) = &HAB1C5ED5
    mK(8) = &HD807AA98
    mK(9) = &H12835B01
    mK(10) = &H243185BE
    mK(11) = &H550C7DC3
    mK(12) = &H72BE5D74
    mK(13) = &H80DEB1FE
    mK(14) = &H9BDC06A7
    mK(15) = &HC19BF174
    mK(16) = &HE49B69C1
    mK(17) = &HEFBE4786
    mK(18) = &H0FC19DC6
    mK(19) = &H240CA1CC
    mK(20) = &H2DE92C6F
    mK(21) = &H4A7484AA
    mK(22) = &H5CB0A9DC
    mK(23) = &H76F988DA
    mK(24) = &H983E5152
    mK(25) = &HA831C66D
    mK(26) = &HB00327C8
    mK(27) = &HBF597FC7
    mK(28) = &HC6E00BF3
    mK(29) = &HD5A79147
    mK(30) = &H06CA6351
    mK(31) = &H14292967
    mK(32) = &H27B70A85
    mK(33) = &H2E1B2138
    mK(34) = &H4D2C6DFC
    mK(35) = &H53380D13
    mK(36) = &H650A7354
    mK(37) = &H766A0ABB
    mK(38) = &H81C2C92E
    mK(39) = &H92722C85
    mK(40) = &HA2BFE8A1
    mK(41) = &HA81A664B
    mK(42) = &HC24B8B70
    mK(43) = &HC76C51A3
    mK(44) = &HD192E819
    mK(45) = &HD6990624
    mK(46) = &HF40E3585
    mK(47) = &H106AA070
    mK(48) = &H19A4C116
    mK(49) = &H1E376C08
    mK(50) = &H2748774C
    mK(51) = &H34B0BCB5
    mK(52) = &H391C0CB3
    mK(53) = &H4ED8AA4A
    mK(54) = &H5B9CCA4F
    mK(55) = &H682E6FF3
    mK(56) = &H748F82EE
    mK(57) = &H78A5636F
    mK(58) = &H84C87814
    mK(59) = &H8CC70208
    mK(60) = &H90BEFFFA
    mK(61) = &HA4506CEB
    mK(62) = &HBEF9A3F7
    mK(63) = &HC67178F2
    mInit = True
End Sub

' súčet modulo 2^32
Private Function Sc(ByVal a As Long, ByVal b As Long) As Long
    Dim lo As Long, hi As Long
    lo = (a And &HFFFF&) + (b And &HFFFF&)
    hi = (((a And &HFFFF0000) \ &H10000) And &HFFFF&) + (((b And &HFFFF0000) \ &H10000) And &HFFFF&) + (lo \ &H10000)
    hi = hi And &HFFFF&
    Sc = ((hi And &H7FFF&) * &H10000) Or (lo And &HFFFF&)
    If (hi And &H8000&) <> 0 Then Sc = Sc Or &H80000000
End Function

' logický posun doprava, 1 <= n <= 30
Private Function ShrL(ByVal x As Long, ByVal n As Long) As Long
    If x >= 0 Then
        ShrL = x \ mP2(n)
    Else
        ShrL = ((x And &H7FFFFFFF) \ mP2(n)) Or mP2(31 - n)
    End If
End Function

' posun doľava, 7 <= k <= 30 (vyššie bity sa zahodia)
Private Function ShlL(ByVal x As Long, ByVal k As Long) As Long
    Dim m As Long
    m = x And (mP2(32 - k) - 1)
    ShlL = (m And (mP2(31 - k) - 1)) * mP2(k)
    If (m And mP2(31 - k)) <> 0 Then ShlL = ShlL Or &H80000000
End Function

Private Function RotR(ByVal x As Long, ByVal n As Long) As Long
    RotR = ShrL(x, n) Or ShlL(x, 32 - n)
End Function

Private Sub BlokSha(ByRef h() As Long, ByRef w() As Long)
    Dim a As Long, b As Long, c As Long, d As Long, e As Long, f As Long, g As Long, hh As Long
    Dim t As Long, t1 As Long, t2 As Long, s0 As Long, s1 As Long
    For t = 16 To 63
        s0 = RotR(w(t - 15), 7) Xor RotR(w(t - 15), 18) Xor ShrL(w(t - 15), 3)
        s1 = RotR(w(t - 2), 17) Xor RotR(w(t - 2), 19) Xor ShrL(w(t - 2), 10)
        w(t) = Sc(Sc(Sc(w(t - 16), s0), w(t - 7)), s1)
    Next t
    a = h(0): b = h(1): c = h(2): d = h(3): e = h(4): f = h(5): g = h(6): hh = h(7)
    For t = 0 To 63
        s1 = RotR(e, 6) Xor RotR(e, 11) Xor RotR(e, 25)
        t1 = Sc(Sc(Sc(Sc(hh, s1), (e And f) Xor ((Not e) And g)), mK(t)), w(t))
        s0 = RotR(a, 2) Xor RotR(a, 13) Xor RotR(a, 22)
        t2 = Sc(s0, (a And b) Xor (a And c) Xor (b And c))
        hh = g: g = f: f = e: e = Sc(d, t1): d = c: c = b: b = a: a = Sc(t1, t2)
    Next t
    h(0) = Sc(h(0), a): h(1) = Sc(h(1), b): h(2) = Sc(h(2), c): h(3) = Sc(h(3), d)
    h(4) = Sc(h(4), e): h(5) = Sc(h(5), f): h(6) = Sc(h(6), g): h(7) = Sc(h(7), hh)
End Sub

' bajt doplnenej správy na pozícii p (0 .. lCelkom - 1)
Private Function BajtSpravy(ByRef b() As Byte, ByVal lOd As Long, ByVal lDlzka As Long, ByVal lCelkom As Long, ByVal lBitov As Long, ByVal p As Long) As Long
    If p < lDlzka Then
        BajtSpravy = b(lOd + p)
    ElseIf p = lDlzka Then
        BajtSpravy = 128
    ElseIf p >= lCelkom - 4 Then
        Select Case p - (lCelkom - 4)
            Case 0: BajtSpravy = (lBitov \ &H1000000) And &HFF&
            Case 1: BajtSpravy = (lBitov \ &H10000) And &HFF&
            Case 2: BajtSpravy = (lBitov \ &H100&) And &HFF&
            Case Else: BajtSpravy = lBitov And &HFF&
        End Select
    Else
        BajtSpravy = 0
    End If
End Function

' SHA-256 z lDlzka bajtov poľa b od indexu lOd; vráti 64 malých hexadecimálnych znakov
Public Function Sha256Hex(ByRef b() As Byte, ByVal lOd As Long, ByVal lDlzka As Long) As String
    Dim h(0 To 7) As Long, w(0 To 63) As Long, x(0 To 3) As Long
    Dim bl As Long, j As Long, k As Long, p As Long, lCelkom As Long, lBitov As Long, s As String
    Call InitSha
    If lDlzka > 100000000 Then Err.Raise vbObjectError + 1900, "mod_19_TerminalImport.Sha256Hex", "Súbor je príliš veľký na kontrolu SHA-256."
    h(0) = &H6A09E667
    h(1) = &HBB67AE85
    h(2) = &H3C6EF372
    h(3) = &HA54FF53A
    h(4) = &H510E527F
    h(5) = &H9B05688C
    h(6) = &H1F83D9AB
    h(7) = &H5BE0CD19
    lCelkom = ((lDlzka + 8) \ 64 + 1) * 64
    lBitov = lDlzka * 8
    For bl = 0 To lCelkom \ 64 - 1
        For j = 0 To 15
            For k = 0 To 3
                p = bl * 64 + j * 4 + k
                x(k) = BajtSpravy(b, lOd, lDlzka, lCelkom, lBitov, p)
            Next k
            w(j) = ((x(0) And &H7F&) * &H1000000) Or (x(1) * &H10000) Or (x(2) * &H100&) Or x(3)
            If (x(0) And &H80&) <> 0 Then w(j) = w(j) Or &H80000000
        Next j
        Call BlokSha(h, w)
    Next bl
    For j = 0 To 7
        s = s & LCase$(Right$("00000000" & Hex$(h(j)), 8))
    Next j
    Sha256Hex = s
End Function

Public Function Sha256Text(ByVal strText As String) As String
    Dim b() As Byte, n As Long
    b = StrConv(strText, vbFromUnicode)
    n = Len(strText)
    If n > 0 Then n = UBound(b) + 1
    Sha256Text = Sha256Hex(b, 0, n)
End Function

'===============================================================================
' Pomocné funkcie
'===============================================================================
Private Sub Pis(ByRef rep As String, ByVal s As String)
    rep = rep & s & vbCrLf
End Sub

'-------------------------------------------------------------------------------
' Overenie zariadení v súbore (1.3.0): koľko razení je z neschválených zariadení (device_verification = unverified)
' a ktorí zamestnanci razili z viac než jedného overeného zariadenia. Len hlásenie, nič sa nemení ani nezastavuje.
' Každý riadok výsledku končí vbCrLf.
'-------------------------------------------------------------------------------
Private Function PrehladOvereniaZariadeni(ByRef r() As TRazenie, ByVal n As Long) As String
    Dim neov As Object, zar As Object, i As Long, k As Variant
    Dim nVsetkoNeov As Long, nZoz As Long, nZar As Long, strNeov As String, strZm As String

    Set neov = CreateObject("Scripting.Dictionary")   ' osobné číslo -> počet neoverených razení
    Set zar = CreateObject("Scripting.Dictionary")    ' osobné číslo -> "|id|id|" rôzne overené zariadenia
    For i = 0 To n - 1
        If Len(r(i).Chyba) = 0 Then
            If r(i).Overenie = "unverified" Then
                nVsetkoNeov = nVsetkoNeov + 1
                If neov.Exists(r(i).Osc) Then
                    neov(r(i).Osc) = neov(r(i).Osc) + 1
                Else
                    neov.Add r(i).Osc, 1
                End If
            ElseIf Len(r(i).DeviceID) > 0 Then
                If zar.Exists(r(i).Osc) Then
                    If InStr(1, zar(r(i).Osc), "|" & r(i).DeviceID & "|") = 0 Then zar(r(i).Osc) = zar(r(i).Osc) & r(i).DeviceID & "|"
                Else
                    zar.Add r(i).Osc, "|" & r(i).DeviceID & "|"
                End If
            End If
        End If
    Next i

    If nVsetkoNeov = 0 Then
        strNeov = "Overenie zariadení: všetky razenia sú z overených zariadení alebo ich potvrdil vedúci." & vbCrLf
    Else
        strNeov = "Overenie zariadení: " & nVsetkoNeov & " razení je z neschválených zariadení (príznak 'neoverené'), zamestnanci:" & vbCrLf
        nZoz = 0
        For Each k In neov.Keys
            nZoz = nZoz + 1
            If nZoz <= 10 Then strNeov = strNeov & "  " & k & ": " & neov(k) & vbCrLf
        Next k
        If neov.Count > 10 Then strNeov = strNeov & "  ... ďalších " & (neov.Count - 10) & " zamestnancov" & vbCrLf
        strNeov = strNeov & "  Razenia sa počítajú, kým ich vedúci nepotvrdí v termináli (Môj tím > Zariadenia). Skontrolujte ich pred uzávierkou mesiaca." & vbCrLf
    End If

    nZoz = 0
    For Each k In zar.Keys
        nZar = UBound(Split(zar(k), "|")) - 1       ' "|a|b|" -> 2 zariadenia
        If nZar > 1 Then
            nZoz = nZoz + 1
            If nZoz <= 10 Then strZm = strZm & "  " & k & ": " & nZar & " overené zariadenia" & vbCrLf
        End If
    Next k
    If nZoz > 0 Then
        strZm = "Zmena zariadenia: v súbore razili z viac než jedného overeného zariadenia (skontrolujte, či ide o zámernú výmenu):" & vbCrLf & strZm
        If nZoz > 10 Then strZm = strZm & "  ... ďalších " & (nZoz - 10) & " zamestnancov" & vbCrLf
    End If
    PrehladOvereniaZariadeni = strNeov & strZm
End Function

'-------------------------------------------------------------------------------
' ExterneID razení, ktoré sú vo fronte TerminalInbox označené "unverified" (ak stĺpec Overenie ešte nie je, vráti prázdny zoznam).
'-------------------------------------------------------------------------------
Private Function NacitajNeoverene(ByRef db As DAO.Database) As Object
    Dim d As Object, rs As DAO.Recordset
    Set d = CreateObject("Scripting.Dictionary")
    On Error Resume Next
    If mod_00_Common.PoleExistujeDB(db, "TerminalInbox", "Overenie") Then
        Set rs = db.OpenRecordset("SELECT ExterneID FROM TerminalInbox WHERE Overenie = 'unverified';", dbOpenSnapshot)
        If Not rs Is Nothing Then
            Do While Not rs.EOF
                d(CStr(rs!ExterneID)) = True
                rs.MoveNext
            Loop
            rs.Close
        End If
    End If
    Set NacitajNeoverene = d
End Function

Public Function CitajBajty(ByVal strCesta As String, ByRef b() As Byte) As Long
    Dim f As Integer, n As Long
    f = FreeFile
    Open strCesta For Binary Access Read As #f
    n = LOF(f)
    If n > 0 Then
        ReDim b(0 To n - 1)
        Get #f, 1, b
    End If
    Close #f
    CitajBajty = n
End Function

' Rozdelí riadok CSV podľa ";" (texty môžu byť v úvodzovkách, "" = úvodzovka). Vráti počet polí.
Private Function RozdelRiadok(ByVal s As String, ByRef pole() As String) As Long
    Dim i As Long, n As Long, c As String, bUv As Boolean, cur As String
    ReDim pole(0 To 63)
    i = 1
    Do While i <= Len(s)
        c = Mid$(s, i, 1)
        If bUv Then
            If c = """" Then
                If Mid$(s, i + 1, 1) = """" Then
                    cur = cur & """"
                    i = i + 1
                Else
                    bUv = False
                End If
            Else
                cur = cur & c
            End If
        ElseIf c = """" Then
            bUv = True
        ElseIf c = ";" Then
            If n < 63 Then pole(n) = cur
            n = n + 1
            cur = ""
        Else
            cur = cur & c
        End If
        i = i + 1
    Loop
    If n < 63 Then pole(n) = cur
    n = n + 1
    If n > 64 Then n = 64
    RozdelRiadok = n
End Function

' RRRR-MM-DD HH:MM:SS -> Date
Private Function ParsujLokalny(ByVal s As String, ByRef d As Date) As Boolean
    On Error GoTo Zle
    If Len(s) < 19 Then Exit Function
    d = DateSerial(CInt(Mid$(s, 1, 4)), CInt(Mid$(s, 6, 2)), CInt(Mid$(s, 9, 2))) + _
        TimeSerial(CInt(Mid$(s, 12, 2)), CInt(Mid$(s, 15, 2)), CInt(Mid$(s, 18, 2)))
    ParsujLokalny = True
    Exit Function
Zle:
    ParsujLokalny = False
End Function

Private Function SkupinaKluc(ByRef r As TRazenie) As String
    SkupinaKluc = r.Osc & "|" & r.Den
End Function

Private Sub ZoradKluce(ByRef kl() As String, ByRef ix() As Long, ByVal lo As Long, ByVal hi As Long)
    Dim i As Long, j As Long, pv As String, tk As String, ti As Long
    i = lo: j = hi
    pv = kl((lo + hi) \ 2)
    Do While i <= j
        Do While StrComp(kl(i), pv, vbBinaryCompare) < 0
            i = i + 1
        Loop
        Do While StrComp(kl(j), pv, vbBinaryCompare) > 0
            j = j - 1
        Loop
        If i <= j Then
            tk = kl(i): kl(i) = kl(j): kl(j) = tk
            ti = ix(i): ix(i) = ix(j): ix(j) = ti
            i = i + 1: j = j - 1
        End If
    Loop
    If lo < j Then Call ZoradKluce(kl, ix, lo, j)
    If i < hi Then Call ZoradKluce(kl, ix, i, hi)
End Sub

Private Function Doplnit(ByVal s As String, ByVal n As Long) As String
    If Len(s) < n Then Doplnit = String$(n - Len(s), "0") & s Else Doplnit = s
End Function

'===============================================================================
' Tabuľky a mapovanie
'===============================================================================
Public Sub ZabezpecTabulky(ByRef db As DAO.Database)
    If Not mod_00_Common.TabulkaExistujeDB(db, "TerminalMapaKodov") Then
        db.Execute "CREATE TABLE TerminalMapaKodov (Kod TEXT(20) PRIMARY KEY, CisloPreruseni LONG, Poznamka TEXT(120))", dbFailOnError
        Call NastavPredvolbuMapovania(db)
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, "TerminalMapaOsob") Then
        db.Execute "CREATE TABLE TerminalMapaOsob (SapCislo TEXT(20) PRIMARY KEY, OsobneCislo TEXT(20))", dbFailOnError
    End If
    Call ZabezpecTabulkuZneplatneni(db)
End Sub

' Predvolené mapovanie kódov terminála na čísla prerušení v Accesse (upraviteľné v tabuľke TerminalMapaKodov).
Public Sub NastavPredvolbuMapovania(ByRef db As DAO.Database)
    Dim v As Variant, p As Variant
    db.Execute "DELETE FROM TerminalMapaKodov", dbFailOnError
    For Each v In Array("WORK|1|Pracovná doba (príchod / odchod)", "DOCTOR|2|Návšteva lekára", "TRIP|12|Služobná cesta", _
                        "FAMILY|16|Ošetrenie člena rodiny (overiť)", "LEAVE|8|Dovolenka", "SICK|11|Nemoc", "PRIV|13|Ostatné osobné prekážky (overiť)")
        p = Split(CStr(v), "|")
        db.Execute "INSERT INTO TerminalMapaKodov (Kod, CisloPreruseni, Poznamka) VALUES (" & mod_00_Common.SqlText(CStr(p(0))) & ", " & CLng(p(1)) & ", " & _
                   mod_00_Common.SqlText(CStr(p(2))) & ")", dbFailOnError
    Next v
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.NastavPredvolbuMapovania", "INFO", "Predvolené mapovanie kódov terminála zapísané.")
End Sub

Private Function KodRazeniaPre(ByVal lCislo As Long, ByVal strSmer As String, ByRef dic As Object) As Long
    Dim k As String, v As Variant
    If lCislo <= 0 Then Exit Function
    k = lCislo & "|" & strSmer
    If dic.Exists(k) Then
        KodRazeniaPre = dic(k)
        Exit Function
    End If
    v = DLookup("KodRazenia", "KodyRazeni", "CisloPreruseni = " & lCislo & " AND Smer = '" & strSmer & "'")
    If IsNull(v) Then KodRazeniaPre = 0 Else KodRazeniaPre = CLng(v)
    dic(k) = KodRazeniaPre
End Function

Private Function NajdiOsobneCislo(ByVal strSap As String, ByRef dic As Object) As String
    Dim s As String, v As Variant, k As Variant, res As String
    strSap = Trim$(strSap)
    If dic.Exists(strSap) Then
        NajdiOsobneCislo = dic(strSap)
        Exit Function
    End If
    res = strSap
    v = DLookup("OsobneCislo", "TerminalMapaOsob", "SapCislo = " & mod_00_Common.SqlText(strSap))
    If Not IsNull(v) Then
        res = CStr(v)
    ElseIf mod_32_CislaAplikacie.JeNahradne() Then
        ' pri náhradných číslach sa nič neháda: neznáme číslo môže byť zhodou okolností skutočné číslo niekoho iného
        res = mod_32_CislaAplikacie.NEZNAME & strSap
    Else
        s = strSap
        Do While Len(s) > 1 And Left$(s, 1) = "0"
            s = Mid$(s, 2)
        Loop
        For Each k In Array(strSap, s, Doplnit(s, 7), Doplnit(s, 8))
            If DCount("*", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(CStr(k))) > 0 Then
                res = CStr(k)
                Exit For
            End If
        Next k
    End If
    dic(strSap) = res
    NajdiOsobneCislo = res
End Function

' Načíta mapovanie kódov terminála do slovníka Kod -> číslo prerušenia.
Private Function NacitajMapuKodov(ByRef db As DAO.Database) As Object
    Dim dic As Object, rs As DAO.Recordset
    Set dic = CreateObject("Scripting.Dictionary")
    Set rs = db.OpenRecordset("SELECT Kod, CisloPreruseni FROM TerminalMapaKodov;", dbOpenSnapshot)
    Do While Not rs.EOF
        dic(UCase$(Trim$(CStr(rs!Kod)))) = CLng(Nz(rs!CisloPreruseni, 0))
        rs.MoveNext
    Loop
    rs.Close
    Set NacitajMapuKodov = dic
End Function

'===============================================================================
' Párovanie: z kódu terminála (code + direction) a poradia razení za deň urči prerušenie a smer Z/K
'===============================================================================
Private Sub SparujRazenia(ByRef r() As TRazenie, ByRef ix() As Long, ByVal n As Long, ByVal bObed As Boolean, _
                          ByRef mapa As Object, ByRef kodDic As Object)
    Dim g0 As Long, g1 As Long, i As Long, k As Long, lastIn As Long, openNo As Long
    Dim cislo As Long, strSmer As String, lObed As Long
    Dim bVPraci As Boolean, bNadcasZvonku As Boolean, dNadcas As Date
    lObed = CLng(Val(mod_00_Common.GetNastavenie("TerminalObedCislo", "7")))
    g0 = 0
    Do While g0 < n
        g1 = g0
        Do While g1 + 1 < n
            If SkupinaKluc(r(ix(g1 + 1))) <> SkupinaKluc(r(ix(g0))) Then Exit Do
            g1 = g1 + 1
        Loop
        lastIn = -1
        For k = g0 To g1
            If r(ix(k)).Kod = "WORK" And r(ix(k)).Smer = "IN" Then lastIn = k
        Next k
        openNo = 0
        bVPraci = False: bNadcasZvonku = False
        For k = g0 To g1
            i = ix(k)
            If Len(r(i).Chyba) = 0 Then
                cislo = 0: strSmer = ""
                If r(i).Kod = "WORK" Then
                    If r(i).Smer = "IN" Then
                        If openNo = mod_24_Nadcas.CISLO_NADCAS And bNadcasZvonku And DateDiff("n", dNadcas, r(i).Lokalny) = 0 Then
                            ' príchod v minúte nadčasu, keď zamestnanec predtým nebol v práci, je príchod do nadčasu, nie jeho koniec;
                            ' na poradí razení nezáleží (opravy majú čísla podľa schválenia). Rovnaké pravidlo má aplikácia (engine.ts, pair).
                            cislo = 1: strSmer = "Z": bNadcasZvonku = False
                        ElseIf openNo <> 0 Then
                            cislo = openNo: strSmer = "K": openNo = 0
                        Else
                            cislo = 1: strSmer = "Z"
                        End If
                        bVPraci = True
                    Else
                        If k > lastIn Then
                            cislo = 1: strSmer = "K": openNo = 0: bVPraci = False
                        ElseIf bObed Then
                            cislo = lObed: strSmer = "Z": openNo = lObed
                        Else
                            cislo = 1: strSmer = "K": openNo = 0: bVPraci = False
                        End If
                    End If
                ElseIf mapa.Exists(r(i).Kod) Then
                    cislo = CLng(mapa(r(i).Kod))
                    If r(i).Smer = "OUT" Then
                        ' mimo práce je aj ten, kto má otvorené iné prerušenie (obed po odchode bez dôvodu, lekár)
                        bNadcasZvonku = (cislo = mod_24_Nadcas.CISLO_NADCAS And (Not bVPraci Or (openNo <> 0 And openNo <> mod_24_Nadcas.CISLO_NADCAS)))
                        strSmer = "Z": openNo = cislo
                        If bNadcasZvonku Then dNadcas = r(i).Lokalny
                    Else
                        strSmer = "K"
                        If openNo = cislo Then openNo = 0: bVPraci = True
                    End If
                Else
                    r(i).Chyba = "Kód '" & r(i).Kod & "' nie je v TerminalMapaKodov"
                End If
                If Len(r(i).Chyba) = 0 Then
                    r(i).CisloPrer = cislo
                    r(i).SmerAccess = strSmer
                    r(i).KodRazenia = KodRazeniaPre(cislo, strSmer, kodDic)
                    If r(i).KodRazenia = 0 Then r(i).Chyba = "V KodyRazeni chýba prerušenie č. " & cislo & " smer " & strSmer
                End If
            End If
        Next k
        g0 = g1 + 1
    Loop
End Sub

'-------------------------------------------------------------------------------
' Prevod razení z klienta v Accesse (mod_22_KlientRazenia, 1.4.0): z kódu (WORK, DOCTOR, ...), smeru (IN / OUT) a poradia razení
' zamestnanca za deň urči kód razenia Accessu TÝM ISTÝM párovaním ako pri súbore z terminála (SparujRazenia), takže výpočet dňa,
' editor, výkazy a uzávierka sa správajú rovnako bez ohľadu na zdroj. Nič nezapisuje.
' Všetky polia majú rovnaký rozsah 0 až n - 1 (poradie v poliach je jedno, zoradí sa tu). strOsc je osobné číslo Accessu.
' strCasUtc má tvar RRRR-MM-DDTHH:MM:SS (rozhoduje pri rovnakom lokálnom čase pri zmene času). Vráti počet razení bez chyby;
' pri chybe je v strChyba dôvod a lKodRazenia = 0.
'-------------------------------------------------------------------------------
Public Function PrevedRazeniaKlienta(ByRef strOsc() As String, ByRef strKod() As String, ByRef strSmer() As String, _
                                     ByRef dtLokalny() As Date, ByRef strCasUtc() As String, ByVal n As Long, _
                                     ByRef lKodRazenia() As Long, ByRef strChyba() As String) As Long
    On Error GoTo Chyba
    Dim r() As TRazenie, kl() As String, ix() As Long, db As DAO.Database, mapa As Object, kodDic As Object
    Dim i As Long, bObed As Boolean, nOk As Long
    If n <= 0 Then Exit Function
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    ReDim r(0 To n - 1)
    ReDim kl(0 To n - 1)
    ReDim ix(0 To n - 1)
    For i = 0 To n - 1
        r(i).PunchID = i + 1
        r(i).Osc = Trim$(strOsc(i))
        r(i).Kod = UCase$(Trim$(strKod(i)))
        r(i).Smer = UCase$(Trim$(strSmer(i)))
        r(i).Lokalny = dtLokalny(i)
        r(i).Den = Format$(dtLokalny(i), "yyyy\-mm\-dd")
        r(i).CasUtc = strCasUtc(i)
        ix(i) = i
        kl(i) = r(i).Osc & "|" & r(i).Den & "|" & r(i).CasUtc & "|" & Format$(i, "0000000000")
    Next i
    Call ZoradKluce(kl, ix, 0, n - 1)
    Set mapa = NacitajMapuKodov(db)
    Set kodDic = CreateObject("Scripting.Dictionary")
    bObed = (UCase$(mod_00_Common.GetNastavenie("TerminalOdchodBezDovodu", "OBED")) <> "ODCHOD")
    Call SparujRazenia(r, ix, n, bObed, mapa, kodDic)
    For i = 0 To n - 1
        lKodRazenia(i) = r(i).KodRazenia
        strChyba(i) = r(i).Chyba
        If Len(r(i).Chyba) = 0 Then nOk = nOk + 1
    Next i
    PrevedRazeniaKlienta = nOk
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.PrevedRazeniaKlienta", "ERROR", Err.Description)
    For i = 0 To n - 1
        lKodRazenia(i) = 0
        strChyba(i) = "Prevod razení zlyhal: " & Err.Description
    Next i
    PrevedRazeniaKlienta = 0
End Function

'===============================================================================
' Párovanie celého dňa zo všetkých zdrojov (1.5.0)
'===============================================================================
' O koľko minút je čas servera neskorší než čas razenia (oba RRRR-MM-DDTHH:MM:SS v UTC). Neplatný text = 0.
Private Function OdchylkaMinut(ByVal strCasUtc As String, ByVal strCasServer As String) As Long
    Dim dZar As Date, dSrv As Date
    If Len(strCasUtc) < 19 Or Len(strCasServer) < 19 Then Exit Function
    dZar = DateSerial(CInt(Val(Mid$(strCasUtc, 1, 4))), CInt(Val(Mid$(strCasUtc, 6, 2))), CInt(Val(Mid$(strCasUtc, 9, 2)))) + _
           TimeSerial(CInt(Val(Mid$(strCasUtc, 12, 2))), CInt(Val(Mid$(strCasUtc, 15, 2))), CInt(Val(Mid$(strCasUtc, 18, 2))))
    dSrv = DateSerial(CInt(Val(Mid$(strCasServer, 1, 4))), CInt(Val(Mid$(strCasServer, 6, 2))), CInt(Val(Mid$(strCasServer, 9, 2)))) + _
           TimeSerial(CInt(Val(Mid$(strCasServer, 12, 2))), CInt(Val(Mid$(strCasServer, 15, 2))), CInt(Val(Mid$(strCasServer, 18, 2))))
    OdchylkaMinut = CLng((CDbl(dSrv) - CDbl(dZar)) * 1440)
End Function

' Dôvod kontroly pre odchýlku v minútach; "" = v poriadku. lMax = 0 vypne celú kontrolu.
Private Function TextOdchylky(ByVal lMinut As Long, ByVal lMax As Long) As String
    If lMax <= 0 Then Exit Function
    If lMinut > lMax Then
        TextOdchylky = "na server prišlo o " & lMinut & " min neskôr"
    ElseIf lMinut < -5 Then
        TextOdchylky = "hodiny zariadenia boli o " & -lMinut & " min popredu"
    End If
End Function

' Kód razenia: veľké písmená, číslice a podčiarkovník, začína písmenom, 1 až 20 znakov (rovnaký tvar ako v termináli).
' Či kód naozaj platí, rozhoduje tabuľka TerminalMapaKodov, nie pevný zoznam (HR môže pridať vlastné tlačidlá).
Public Function JeTvarKodu(ByVal s As String) As Boolean
    Dim i As Long, c As Long
    If Len(s) < 1 Or Len(s) > 20 Then Exit Function
    For i = 1 To Len(s)
        c = AscW(Mid$(s, i, 1))
        If c >= 65 And c <= 90 Then
            ' veľké písmeno je povolené všade
        ElseIf i > 1 And ((c >= 48 And c <= 57) Or c = 95) Then
            ' číslica a podčiarkovník nie na začiatku
        Else
            Exit Function
        End If
    Next i
    JeTvarKodu = True
End Function

' Pôvodný kód, smer a čas UTC razenia z TerminalInbox.Payload: text súboru .rzn (klient) alebo riadok CSV (terminál, kontrakt v1).
' strPoradie rozhoduje pri rovnakom čase UTC. False = pôvodné razenie sa nedá zistiť.
Private Function PovodneRazenie(ByVal strPayload As String, ByVal strExterneID As String, ByRef strKod As String, ByRef strSmer As String, _
                                ByRef strCasUtc As String, ByRef strPoradie As String) As Boolean
    Dim riadky() As String, pole() As String, i As Long, n As Long, s As String
    strKod = "": strSmer = "": strCasUtc = ""
    If Left$(strPayload, 10) = "DOCHSRZN;1" Then
        riadky = Split(Replace(strPayload, vbCr, ""), vbLf)
        For i = 1 To UBound(riadky)
            s = riadky(i)
            If Left$(s, 4) = "kod=" Then strKod = Mid$(s, 5)
            If Left$(s, 5) = "smer=" Then strSmer = Mid$(s, 6)
            If Left$(s, 4) = "utc=" Then strCasUtc = Mid$(s, 5)
        Next i
        strPoradie = "1" & strExterneID
    Else
        ' poradie stĺpcov určuje kontrakt v1: 0 verzia, 2 punch_id, 3 external_id, 5 code, 6 direction, 8 client_time_utc
        n = RozdelRiadok(strPayload, pole)
        If n < 17 Then Exit Function
        If pole(0) <> "1" Or StrComp(Trim$(pole(3)), strExterneID, vbTextCompare) <> 0 Then Exit Function
        strKod = UCase$(Trim$(pole(5)))
        strSmer = UCase$(Trim$(pole(6)))
        strCasUtc = Left$(Trim$(pole(8)), 19)
        strPoradie = "0" & Format$(CLng(Val(pole(2))), "0000000000")
    End If
    PovodneRazenie = (JeTvarKodu(strKod) And (strSmer = "IN" Or strSmer = "OUT") And Len(strCasUtc) = 19)
End Function

' Spáruje jeden deň zamestnanca. Vráti: ZMENENY, ROVNAKY, RUCNY (ručne upravený alebo iný zdroj), UZAVRETY, NEDA_SA, CHYBA.
Private Function PreparujDen(ByRef db As DAO.Database, ByVal strOC As String, ByVal dDen As Date, ByRef mapa As Object, ByRef kodDic As Object, _
                             ByVal bObed As Boolean, ByRef lZmien As Long) As String
    Dim rs As DAO.Recordset, strKrit As String, n As Long, i As Long, nVsetky As Long, lStary() As Long, lIdImp() As Long, lIdInb() As Long
    Dim r() As TRazenie, kl() As String, ix() As Long, strKod As String, strSmer As String, strUtc As String, strPor As String, bTrans As Boolean
    On Error GoTo Chyba
    lZmien = 0
    If mod_18_Uzavierka.JeUzavretyDen(strOC, dDen) Then PreparujDen = "UZAVRETY": Exit Function
    strKrit = "OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Datum = " & mod_00_Common.SqlDatum(dDen)
    If mod_00_Common.TabulkaExistujeDB(db, "DochadzkaUpraveneDni") Then
        If DCount("*", "DochadzkaUpraveneDni", strKrit) > 0 Then PreparujDen = "RUCNY": Exit Function
    End If
    nVsetky = DCount("*", "DochadzkaImport", strKrit & " AND " & mod_00_Common.SqlPlatne())
    If nVsetky = 0 Then PreparujDen = "ROVNAKY": Exit Function
    If DCount("*", "DochadzkaImport", strKrit & " AND " & mod_00_Common.SqlPlatne() & _
              " AND (ZdrojZapisu IS NULL OR ZdrojZapisu <> 'TERMINAL' OR RucneUpravene = True)") > 0 Then PreparujDen = "RUCNY": Exit Function

    ReDim r(0 To nVsetky - 1)
    ReDim kl(0 To nVsetky - 1)
    ReDim ix(0 To nVsetky - 1)
    ReDim lStary(0 To nVsetky - 1)
    ReDim lIdImp(0 To nVsetky - 1)
    ReDim lIdInb(0 To nVsetky - 1)
    Set rs = db.OpenRecordset("SELECT D.ID AS IdImp, D.KodPrerusenia, D.ExterneID, T.ID AS IdInb, T.CasRazenia, T.Payload " & _
                              "FROM DochadzkaImport AS D INNER JOIN TerminalInbox AS T ON D.ExterneID = T.ExterneID " & _
                              "WHERE D.OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND D.Datum = " & mod_00_Common.SqlDatum(dDen) & _
                              " AND " & mod_00_Common.SqlPlatne("D") & ";", dbOpenSnapshot)
    Do While Not rs.EOF
        If n >= nVsetky Then n = n + 1: Exit Do
        If Not PovodneRazenie(CStr(Nz(rs!Payload, "")), CStr(Nz(rs!ExterneID, "")), strKod, strSmer, strUtc, strPor) Then
            rs.Close
            PreparujDen = "NEDA_SA"
            Exit Function
        End If
        r(n).PunchID = n + 1
        r(n).Osc = strOC
        r(n).Kod = strKod
        r(n).Smer = strSmer
        r(n).Lokalny = CDate(rs!CasRazenia)
        r(n).Den = Format$(dDen, "yyyy\-mm\-dd")
        r(n).CasUtc = strUtc
        lStary(n) = CLng(Nz(rs!KodPrerusenia, 0))
        lIdImp(n) = CLng(rs!IdImp)
        lIdInb(n) = CLng(rs!IdInb)
        ix(n) = n
        kl(n) = strUtc & "|" & strPor
        n = n + 1
        rs.MoveNext
    Loop
    rs.Close
    If n <> nVsetky Then PreparujDen = "NEDA_SA": Exit Function

    Call ZoradKluce(kl, ix, 0, n - 1)
    Call SparujRazenia(r, ix, n, bObed, mapa, kodDic)
    For i = 0 To n - 1
        If Len(r(i).Chyba) > 0 Then PreparujDen = "NEDA_SA": Exit Function
        If r(i).KodRazenia <> lStary(i) Then lZmien = lZmien + 1
    Next i
    If lZmien = 0 Then PreparujDen = "ROVNAKY": Exit Function

    DBEngine.Workspaces(0).BeginTrans
    bTrans = True
    For i = 0 To n - 1
        If r(i).KodRazenia <> lStary(i) Then
            db.Execute "UPDATE DochadzkaImport SET KodPrerusenia = " & r(i).KodRazenia & ", CisloPreruseni = " & r(i).CisloPrer & _
                       ", Smer = '" & r(i).SmerAccess & "', UzivatelZmeny = 'PAROVANIE', DatumZmeny = Now() WHERE ID = " & lIdImp(i), dbFailOnError
            db.Execute "UPDATE TerminalInbox SET KodRazenia = " & r(i).KodRazenia & " WHERE ID = " & lIdInb(i), dbFailOnError
        End If
    Next i
    DBEngine.Workspaces(0).CommitTrans
    bTrans = False
    PreparujDen = "ZMENENY"
    Exit Function
Chyba:
    strKod = Err.Description
    On Error Resume Next
    If bTrans Then DBEngine.Workspaces(0).Rollback
    lZmien = 0
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.PreparujDen", "ERROR", strKod, "OC=" & strOC & " " & Format$(dDen, "yyyy\-mm\-dd"))
    PreparujDen = "CHYBA"
End Function

'-------------------------------------------------------------------------------
' Znova spáruje dni zo slovníka (kľúč "osobné číslo|RRRR-MM-DD"). Vráti text reportu ("" = nič na hlásenie). Mesiace neprepočítava.
'-------------------------------------------------------------------------------
Public Function PreparujDni(ByRef db As DAO.Database, ByRef dicDni As Object) As String
    Dim mapa As Object, kodDic As Object, bObed As Boolean, k As Variant, p As Long, strOC As String, dDen As Date, strStav As String
    Dim lZmien As Long, nZmDni As Long, nZmRaz As Long, nRucne As Long, nNeda As Long, strZm As String, strRucne As String, strNeda As String, strDen As String
    On Error GoTo Chyba
    If dicDni Is Nothing Then Exit Function
    If dicDni.Count = 0 Then Exit Function
    Set mapa = NacitajMapuKodov(db)
    Set kodDic = CreateObject("Scripting.Dictionary")
    bObed = (UCase$(mod_00_Common.GetNastavenie("TerminalOdchodBezDovodu", "OBED")) <> "ODCHOD")
    For Each k In dicDni.Keys
        p = InStrRev(CStr(k), "|")
        strOC = Left$(CStr(k), p - 1)
        strDen = Mid$(CStr(k), p + 1)
        dDen = DateSerial(CInt(Left$(strDen, 4)), CInt(Mid$(strDen, 6, 2)), CInt(Mid$(strDen, 9, 2)))
        strStav = PreparujDen(db, strOC, dDen, mapa, kodDic, bObed, lZmien)
        Select Case strStav
            Case "ZMENENY"
                nZmDni = nZmDni + 1
                nZmRaz = nZmRaz + lZmien
                If nZmDni <= 20 Then strZm = strZm & "  " & strOC & " " & strDen & ": zmenených razení " & lZmien & vbCrLf
            Case "RUCNY"
                nRucne = nRucne + 1
                If nRucne <= 20 Then strRucne = strRucne & "  " & strOC & " " & strDen & vbCrLf
            Case "NEDA_SA", "CHYBA"
                nNeda = nNeda + 1
                If nNeda <= 20 Then strNeda = strNeda & "  " & strOC & " " & strDen & IIf(strStav = "CHYBA", " (chyba, pozri protokol)", "") & vbCrLf
        End Select
    Next k
    If nZmDni > 0 Then
        PreparujDni = "Párovanie celého dňa: v " & nZmDni & " dňoch sa zmenil význam " & nZmRaz & " razení (časy sa nemenia). Prepočítajte dotknuté mesiace." & vbCrLf & strZm
        If nZmDni > 20 Then PreparujDni = PreparujDni & "  ... ďalších " & (nZmDni - 20) & " dní" & vbCrLf
        Call mod_00_Common.ZapisLog("mod_19_TerminalImport.PreparujDni", "INFO", "zmenené dni " & nZmDni & ", razenia " & nZmRaz)
    End If
    If nRucne > 0 Then
        PreparujDni = PreparujDni & "SKONTROLUJTE v editore dňa dni, ktoré ste ručne upravili alebo majú razenia z viacerých zdrojov (" & nRucne & "). Pribudli do nich nové razenia:" & vbCrLf & strRucne
        If nRucne > 20 Then PreparujDni = PreparujDni & "  ... ďalších " & (nRucne - 20) & " dní" & vbCrLf
    End If
    If nNeda > 0 Then
        PreparujDni = PreparujDni & "SKONTROLUJTE v editore dňa: " & nNeda & " dní sa nedalo znova spárovať:" & vbCrLf & strNeda
        If nNeda > 20 Then PreparujDni = PreparujDni & "  ... ďalších " & (nNeda - 20) & " dní" & vbCrLf
    End If
    Exit Function
Chyba:
    PreparujDni = PreparujDni & "CHYBA párovania celého dňa: " & Err.Description & vbCrLf
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.PreparujDni", "ERROR", Err.Description)
End Function

' Znova spáruje všetky dni mesiaca, v ktorých sú razenia z terminála alebo z klienta (na dni prijaté staršou verziou). Vráti report.
Public Function PreparujMesiac(ByVal lRok As Long, ByVal lMes As Long) As String
    Dim db As DAO.Database, rs As DAO.Recordset, dic As Object, strRep As String
    On Error GoTo Chyba
    Set db = CurrentDb
    Set dic = CreateObject("Scripting.Dictionary")
    Set rs = db.OpenRecordset("SELECT DISTINCT OsobneCislo, Datum FROM DochadzkaImport WHERE ZdrojZapisu = 'TERMINAL' AND Datum >= " & _
                              mod_00_Common.SqlDatum(DateSerial(lRok, lMes, 1)) & " AND Datum < " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes + 1, 1)) & ";", dbOpenSnapshot)
    Do While Not rs.EOF
        dic(CStr(rs!OsobneCislo) & "|" & Format$(CDate(rs!Datum), "yyyy\-mm\-dd")) = 1
        rs.MoveNext
    Loop
    rs.Close
    strRep = PreparujDni(db, dic)
    PreparujMesiac = "Mesiac " & lMes & "/" & lRok & ": skontrolovaných dní " & dic.Count & "." & vbCrLf & IIf(Len(strRep) > 0, strRep, "Význam razení sa nezmenil." & vbCrLf)
    Exit Function
Chyba:
    PreparujMesiac = "CHYBA párovania mesiaca: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.PreparujMesiac", "ERROR", Err.Description)
End Function

' Mesiac z názvu súboru z terminála: RRRRMM = punches_RRRRMM.csv (aj "(1)" od prehliadača), -1 = prírastok punches_RRRRMMDD_HHMM.csv
' (nesie všetky mesiace), 0 = z názvu sa nedá určiť. Pri prírastku vráti v strPeciatka čas vytvorenia, ktorý je v názve.
Public Function MesiacZNazvuSuboru(ByVal strNazov As String, ByRef strPeciatka As String) As Long
    Dim s As String, n As Long, lM As Long
    strPeciatka = ""
    If LCase$(Left$(strNazov, 8)) <> "punches_" Then Exit Function
    s = Mid$(strNazov, 9)
    Do While n < Len(s)
        If InStr("0123456789", Mid$(s, n + 1, 1)) = 0 Then Exit Do
        n = n + 1
    Loop
    If n <> 6 And n <> 8 Then Exit Function
    lM = CLng(Val(Mid$(s, 5, 2)))
    If lM < 1 Or lM > 12 Then Exit Function
    If n = 6 Then
        MesiacZNazvuSuboru = CLng(Val(Left$(s, 6)))
        Exit Function
    End If
    If Mid$(s, 9, 1) <> "_" Or Not IsNumeric(Mid$(s, 10, 4)) Then Exit Function
    strPeciatka = Left$(s, 4) & "-" & Mid$(s, 5, 2) & "-" & Mid$(s, 7, 2) & " " & Mid$(s, 10, 2) & ":" & Mid$(s, 12, 2) & ":00"
    MesiacZNazvuSuboru = -1
End Function

' Kedy súbor vznikol: čas poslednej zmeny vo Windows, pri prírastku skorší z neho a z času v názve. "" = nedá sa určiť
' (čas sa nezistil alebo je viac než 5 minút v budúcnosti, teda nesedia hodiny). Všetky časy sú text RRRR-MM-DD HH:MM:SS.
Public Function CasVznikuSuboru(ByVal strZmena As String, ByVal strPeciatka As String, ByVal strTerazPlus5 As String) As String
    If Len(strZmena) = 0 Then Exit Function
    If strZmena > strTerazPlus5 Then Exit Function
    CasVznikuSuboru = strZmena
    If Len(strPeciatka) > 0 And strPeciatka < strZmena Then CasVznikuSuboru = strPeciatka
End Function

Private Function CasZmenySuboru(ByVal strCesta As String) As String
    On Error GoTo Chyba
    CasZmenySuboru = Format$(FileDateTime(strCesta), "yyyy\-mm\-dd hh\:nn\:ss")
    Exit Function
Chyba:
    CasZmenySuboru = ""
End Function

' Zapamätá si, kedy vznikol najnovší importovaný súbor za mesiac (kľúč TerminalSuborCas_RRRRMM, prírastok TerminalSuborCas_PRIRASTOK).
' Číta to kontrola pred uzávierkou: čas importu nestačí, po konci mesiaca sa dá importovať aj súbor stiahnutý skôr.
' strVznikol = čas vzniku z hlavičky dávky (miestny čas); vtedy sa čas súboru vo Windows nepoužije.
Private Sub ZapisCasSuboru(ByVal strCesta As String, ByRef rep As String, ByVal strVznikol As String)
    On Error GoTo Chyba   ' chyba tu nesmie zastaviť import
    Dim lYM As Long, strPec As String, strCas As String, strKluc As String, strKoniec As String
    lYM = MesiacZNazvuSuboru(Mid$(strCesta, InStrRev(strCesta, "\") + 1), strPec)
    If lYM = 0 Then
        Pis rep, "SKONTROLUJTE: z názvu súboru sa nedá určiť mesiac (má byť punches_RRRRMM.csv). Kontrola pred uzávierkou si vypýta súbor s pôvodným názvom."
        Exit Sub
    End If
    If Len(strVznikol) = 0 Then strVznikol = CasZmenySuboru(strCesta)
    strCas = CasVznikuSuboru(strVznikol, strPec, Format$(DateAdd("n", 5, Now), "yyyy\-mm\-dd hh\:nn\:ss"))
    If Len(strCas) = 0 Then
        Pis rep, "SKONTROLUJTE: čas súboru sa nedá použiť (nezistil sa alebo je v budúcnosti). Kontrola pred uzávierkou si vypýta nový súbor."
        Exit Sub
    End If
    Pis rep, "Súbor vznikol: " & Left$(strCas, 16)
    strKluc = "TerminalSuborCas_" & IIf(lYM = -1, "PRIRASTOK", CStr(lYM))
    If strCas > mod_00_Common.GetNastavenie(strKluc, "") Then Call mod_00_Common.SetNastavenie(strKluc, strCas, "Kedy vznikol najnovší importovaný súbor razení z terminála")
    If lYM > 0 Then
        strKoniec = Format$(DateSerial(lYM \ 100, lYM Mod 100 + 1, 1), "yyyy\-mm\-dd hh\:nn\:ss")
        If strCas < strKoniec Then Pis rep, "Súbor vznikol pred koncom mesiaca " & (lYM Mod 100) & "/" & (lYM \ 100) & ". Pred uzávierkou importujte nový, stiahnutý po skončení mesiaca."
    End If
    Exit Sub
Chyba:
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.ZapisCasSuboru", "ERROR", Err.Description)
End Sub

'===============================================================================
' Import súboru
'===============================================================================

' Výsledok posledného volania ImportujSubor alebo ImportujZneplatnenia. False = súbor sa odmietol, alebo sa niečo nezapísalo či nespárovalo.
' lNove = nové riadky (aj tie, čo čakajú alebo majú chybu vo fronte), lZname = už prijaté, lZle = riadky súboru, ktoré sa prijať nedajú.
Public Function PocetyImportu(ByRef lNove As Long, ByRef lZname As Long, ByRef lZle As Long) As Boolean
    lNove = mImpNove: lZname = mImpZname: lZle = mImpZle
    PocetyImportu = mImpOk
End Function

Public Function OrganizaciaSuboru() As String
    OrganizaciaSuboru = mImpOrg
End Function

Private Sub ZacniPocty()
    mImpOk = False: mImpNove = 0: mImpZname = 0: mImpZle = 0: mImpOrg = ""
End Sub

' Ostrý import sa skončil: v poriadku je, len keď sa dokončil prenos do dochádzky, párovanie dní aj zneplatnenia.
Private Sub DokonciPocty(ByVal rep As String)
    mImpOk = (InStr(rep, "Chyba spracovania inboxu") = 0 And InStr(rep, "CHYBA párovania") = 0 And InStr(rep, "CHYBA spracovania zneplatnení") = 0)
End Sub

Public Function ImportujSubor(ByVal strCesta As String, Optional ByVal bNanecisto As Boolean = False, Optional ByVal bPrisne As Boolean = True, _
                              Optional ByVal strVznikol As String = "") As String
    On Error GoTo Chyba
    Dim rep As String, b() As Byte, lN As Long, lStart As Long, p As Long, lHashDlzka As Long
    Dim strPatickaText As String, vP As Variant, i As Long, k As Long
    Dim strRowsP As String, strShaP As String, strShaVyp As String, lRowsP As Long
    Dim strCely As String, strTelo As String, riadky() As String, pole() As String, nPol As Long
    Dim hdr As Object, hlav() As String, nH As Long, kolko As Long
    Dim lMaxOdch As Long, nOdch As Long, nOdchNove As Long, strKontrola As String
    Dim r() As TRazenie, n As Long, nChybRiadkov As Long, nTvrde As Long
    Dim lMaxId As Long, strOrg As String, strOrgUlozena As String
    Dim strVstup As String, strHash As String, nRetaz As Long, nMimo As Long, nPrvych As Long
    Dim hashUser As Object, hashPid As Object, videnyUser As Object, predchodcovia As Object
    Dim strPrev As String, strChybaRetaze As String, nDier As Long, nDierNove As Long, nOznac As Long
    Dim kl() As String, ix() As Long, db As DAO.Database, mapa As Object, kodDic As Object, oscDic As Object
    Dim bObed As Boolean, nImp As Long, nDup As Long, nErrIn As Long, lID As Long, strZar As String, dtLok As Date
    Dim colNazvy As Variant, c As Variant, strZn As String
    Dim unvDic As Object, nOverZm As Long, nNezap As Long

    Call ZacniPocty
    Pis rep, "Import z terminála: " & strCesta & IIf(bNanecisto, "   [NANEČISTO - nič sa nezapíše]", "")
    If Len(Dir(strCesta)) = 0 Then
        Pis rep, "CHYBA: súbor sa nenašiel."
        ImportujSubor = rep: Exit Function
    End If

    lN = CitajBajty(strCesta, b)
    If lN < 20 Then
        Pis rep, "CHYBA: súbor je prázdny alebo príliš krátky."
        ImportujSubor = rep: Exit Function
    End If
    If lN > 3 Then
        If b(0) = &HEF And b(1) = &HBB And b(2) = &HBF Then lStart = 3
    End If

    ' --- pätička #END;rows=N;sha256=... ---
    p = -1
    For i = lN - 5 To lStart Step -1
        If b(i) = 35 And b(i + 1) = 69 And b(i + 2) = 78 And b(i + 3) = 68 And b(i + 4) = 59 Then
            If i = lStart Then
                p = i: Exit For
            ElseIf b(i - 1) = 10 Then
                p = i: Exit For
            End If
        End If
    Next i
    If p < 0 Then
        Pis rep, "CHYBA: chýba pätička #END (súbor je neúplný)."
        ImportujSubor = rep: Exit Function
    End If
    lHashDlzka = p - lStart
    strCely = StrConv(b, vbUnicode)
    strPatickaText = Trim$(Replace(Replace(Mid$(strCely, p + 1), vbCr, ""), vbLf, ""))
    For Each vP In Split(strPatickaText, ";")
        If LCase$(Left$(CStr(vP), 5)) = "rows=" Then strRowsP = Mid$(CStr(vP), 6)
        If LCase$(Left$(CStr(vP), 7)) = "sha256=" Then strShaP = LCase$(Mid$(CStr(vP), 8))
    Next vP
    lRowsP = CLng(Val(strRowsP))

    ' --- SHA-256 pätičky ---
    strShaVyp = Sha256Hex(b, lStart, lHashDlzka)
    If strShaVyp = strShaP Then
        Pis rep, "SHA-256 pätičky: OK (" & strShaVyp & ")"
    Else
        Pis rep, "SHA-256 pätičky: NESEDÍ  v súbore " & strShaP & "  vypočítané " & strShaVyp
        nTvrde = nTvrde + 1
    End If

    ' --- hlavička a riadky ---
    strTelo = Mid$(strCely, lStart + 1, lHashDlzka)
    riadky = Split(strTelo, vbCrLf)
    nH = RozdelRiadok(riadky(0), hlav)
    Set hdr = CreateObject("Scripting.Dictionary")
    For i = 0 To nH - 1
        hdr(Trim$(hlav(i))) = i
    Next i
    colNazvy = Array("contract_version", "punch_id", "external_id", "personnel_number", "code", "direction", "client_time_local", _
                     "client_time_utc", "server_time_utc", "source", "device_verification", "device_id", "user_uuid", "prev_hash", "record_hash", "organization_id")
    For Each c In colNazvy
        If Not hdr.Exists(CStr(c)) Then
            Pis rep, "CHYBA: v hlavičke chýba stĺpec " & CStr(c)
            ImportujSubor = rep: Exit Function
        End If
    Next c

    ReDim r(0 To UBound(riadky))
    lMaxOdch = CLng(Val(mod_00_Common.GetNastavenie("TerminalOdchylkaMin", "60")))
    For i = 1 To UBound(riadky)
        If Len(Trim$(riadky(i))) > 0 Then
            nPol = RozdelRiadok(riadky(i), pole)
            With r(n)
                .Riadok = riadky(i)
                If nPol < nH Then
                    .Chyba = "Riadok " & (i + 1) & ": menej polí než hlavička"
                Else
                    If CStr(pole(hdr("contract_version"))) <> "1" Then .Chyba = "Riadok " & (i + 1) & ": nepodporovaná verzia kontraktu " & pole(hdr("contract_version"))
                    .PunchID = CLng(Val(pole(hdr("punch_id"))))
                    .ExterneID = Trim$(pole(hdr("external_id")))
                    .Osc = Trim$(pole(hdr("personnel_number")))
                    .Kod = UCase$(Trim$(pole(hdr("code"))))
                    .Smer = UCase$(Trim$(pole(hdr("direction"))))
                    .CasUtc = Left$(Trim$(pole(hdr("client_time_utc"))), 19)
                    .CasServer = Left$(Trim$(pole(hdr("server_time_utc"))), 19)
                    .UserUuid = Trim$(pole(hdr("user_uuid")))
                    .PrevHash = Trim$(pole(hdr("prev_hash")))
                    .RecHash = LCase$(Trim$(pole(hdr("record_hash"))))
                    .DeviceID = Trim$(pole(hdr("device_id")))
                    .Zdroj = LCase$(Trim$(pole(hdr("source"))))
                    .Overenie = LCase$(Trim$(pole(hdr("device_verification"))))
                    If .Zdroj <> "correction" Then .Odchylka = TextOdchylky(OdchylkaMinut(.CasUtc, .CasServer), lMaxOdch)
                    strOrg = Trim$(pole(hdr("organization_id")))
                    If Not ParsujLokalny(Trim$(pole(hdr("client_time_local"))), .Lokalny) Then
                        If Len(.Chyba) = 0 Then .Chyba = "Riadok " & (i + 1) & ": neplatný lokálny čas '" & pole(hdr("client_time_local")) & "'"
                    Else
                        .Den = Format$(.Lokalny, "yyyy\-mm\-dd")
                    End If
                    If Len(.Osc) = 0 Or Len(.ExterneID) = 0 Then
                        If Len(.Chyba) = 0 Then .Chyba = "Riadok " & (i + 1) & ": chýba osobné číslo alebo external_id"
                    End If
                    If .Smer <> "IN" And .Smer <> "OUT" Then
                        If Len(.Chyba) = 0 Then .Chyba = "Riadok " & (i + 1) & ": smer musí byť IN alebo OUT"
                    End If
                End If
                If Len(.Chyba) > 0 Then nChybRiadkov = nChybRiadkov + 1
                If .PunchID > lMaxId Then lMaxId = .PunchID
            End With
            n = n + 1
        End If
    Next i
    Pis rep, "Riadkov v súbore: " & n & "  (pätička uvádza " & lRowsP & ")" & IIf(n = lRowsP, "  OK", "  NESEDÍ")
    If n <> lRowsP Then nTvrde = nTvrde + 1
    If n = 0 Then
        ' prázdny mesiac je platný súbor: razenia nepribudnú, ale kontrola pred uzávierkou musí vedieť, že prišiel
        If nTvrde > 0 Then
            Pis rep, "IMPORT ZASTAVENÝ: súbor nespĺňa kontrakt (pozri vyššie). Nič sa nezapísalo."
        ElseIf bNanecisto Then
            Pis rep, "Súbor neobsahuje žiadne razenia."
            mImpOk = True
        Else
            Pis rep, "Súbor neobsahuje žiadne razenia."
            Call mod_00_Common.SetNastavenie("TerminalPoslednyImport", Format$(Now, "yyyy\-mm\-dd hh\:nn\:ss"), "Čas posledného importu razení z terminála")
            Call ZapisCasSuboru(strCesta, rep, strVznikol)
            mImpOk = True
        End If
        ImportujSubor = rep: Exit Function
    End If

    ' --- hash reťaz po používateľovi (pravidlá ako contract/tools/verify_export.py) ---
    ' Chyby: nesedí hash záznamu, vetvenie, odkaz na iného používateľa alebo na neskorší záznam, GENESIS uprostred.
    ' Chýbajúci predchodca uprostred súboru nie je chyba: razenie sa importuje a označí na kontrolu (Diera).
    Set hashUser = CreateObject("Scripting.Dictionary")     ' record_hash -> používateľ
    Set hashPid = CreateObject("Scripting.Dictionary")      ' record_hash -> punch_id
    For i = 0 To n - 1
        If Len(r(i).Chyba) = 0 Then
            hashUser(r(i).RecHash) = r(i).UserUuid
            hashPid(r(i).RecHash) = r(i).PunchID
        End If
    Next i
    Set videnyUser = CreateObject("Scripting.Dictionary")   ' používatelia, ktorí už v súbore mali razenie
    Set predchodcovia = CreateObject("Scripting.Dictionary") ' "používateľ|prev_hash" kvôli vetveniu
    For i = 0 To n - 1
        If Len(r(i).Chyba) = 0 Then
            strVstup = r(i).PrevHash & "|" & r(i).UserUuid & "|" & r(i).Kod & "|" & r(i).Smer & "|" & r(i).CasUtc & "|" & r(i).CasServer & "|" & r(i).ExterneID
            If Len(r(i).DeviceID) > 0 Then strVstup = strVstup & "|" & r(i).DeviceID
            strHash = Sha256Text(strVstup)
            ' kód v súbore je v pôvodnej podobe (veľké písmená), hash sa počíta z toho istého textu
            If strHash <> r(i).RecHash Then
                nRetaz = nRetaz + 1
                If nRetaz <= 5 Then Pis rep, "  hash záznamu NESEDÍ: punch_id " & r(i).PunchID
            End If
            strPrev = LCase$(r(i).PrevHash)
            strChybaRetaze = ""
            If predchodcovia.Exists(r(i).UserUuid & "|" & strPrev) Then
                strChybaRetaze = "vetvenie, dva záznamy s rovnakým predchodcom"
            ElseIf strPrev = "genesis" Then
                If videnyUser.Exists(r(i).UserUuid) Then strChybaRetaze = "začiatok reťaze uprostred"
            ElseIf hashUser.Exists(strPrev) Then
                If hashUser(strPrev) <> r(i).UserUuid Then
                    strChybaRetaze = "predchodca patrí inému používateľovi"
                ElseIf hashPid(strPrev) >= r(i).PunchID Then
                    strChybaRetaze = "predchodca je neskorší záznam"
                End If
            ElseIf videnyUser.Exists(r(i).UserUuid) Then
                r(i).Diera = True
                nDier = nDier + 1
                If nDier <= 5 Then Pis rep, "  chýba predchádzajúce razenie: punch_id " & r(i).PunchID
            Else
                nMimo = nMimo + 1
            End If
            If Len(strChybaRetaze) > 0 Then
                nRetaz = nRetaz + 1
                If nRetaz <= 5 Then Pis rep, "  reťaz sa nenadväzuje (" & strChybaRetaze & "): punch_id " & r(i).PunchID
            End If
            predchodcovia(r(i).UserUuid & "|" & strPrev) = True
            If Not videnyUser.Exists(r(i).UserUuid) Then
                videnyUser(r(i).UserUuid) = True
                nPrvych = nPrvych + 1
            End If
        End If
    Next i
    If nRetaz = 0 Then
        Pis rep, "Hash reťaz: OK (používateľov v súbore " & nPrvych & ", z toho s predchodcom mimo súboru " & nMimo & " - upozornenie, nie chyba)"
    Else
        Pis rep, "Hash reťaz: CHYBY " & nRetaz
        nTvrde = nTvrde + 1
    End If
    If nDier > 0 Then Pis rep, "SKONTROLUJTE: pri " & nDier & " razeniach v súbore chýba predchádzajúce razenie. Import pokračuje, nové z nich sa označia na kontrolu."
    Pis rep, "Poznámka: nadväznosť na predchádzajúci import (posledný hash používateľa) sa zatiaľ nekontroluje."

    If nTvrde > 0 And bPrisne Then
        Pis rep, "IMPORT ZASTAVENÝ: súbor nespĺňa kontrakt (pozri vyššie). Nič sa nezapísalo."
        ImportujSubor = rep: Exit Function
    End If

    ' --- organizácia ---
    mImpOrg = strOrg
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strOrgUlozena = mod_00_Common.GetNastavenie("TerminalOrganizationId", "")
    If Len(strOrgUlozena) > 0 And Len(strOrg) > 0 And strOrg <> strOrgUlozena Then
        Pis rep, "IMPORT ZASTAVENÝ: súbor je z inej organizácie terminála (" & strOrg & ") než predchádzajúce importy (" & strOrgUlozena & ")."
        ImportujSubor = rep: Exit Function
    End If

    ' --- zoradenie podľa zamestnanca, dňa, času ---
    ReDim kl(0 To n - 1): ReDim ix(0 To n - 1)
    For i = 0 To n - 1
        ix(i) = i
        kl(i) = r(i).Osc & "|" & r(i).Den & "|" & r(i).CasUtc & "|" & Format$(r(i).PunchID, "0000000000")
    Next i
    Call ZoradKluce(kl, ix, 0, n - 1)

    ' --- párovanie ---
    Set mapa = NacitajMapuKodov(db)
    Set kodDic = CreateObject("Scripting.Dictionary")
    bObed = (UCase$(mod_00_Common.GetNastavenie("TerminalOdchodBezDovodu", "OBED")) <> "ODCHOD")
    Call SparujRazenia(r, ix, n, bObed, mapa, kodDic)
    nErrIn = 0
    For i = 0 To n - 1
        If Len(r(i).Chyba) > 0 Then nErrIn = nErrIn + 1
    Next i
    Pis rep, "Párovanie: razení bez chyby " & (n - nErrIn) & ", s chybou " & nErrIn & "; WORK/OUT medzi príchodmi = " & IIf(bObed, "obed č. " & mod_00_Common.GetNastavenie("TerminalObedCislo", "7"), "odchod")
    mImpZle = nErrIn
    kolko = 0
    For k = 0 To n - 1
        i = ix(k)
        If Len(r(i).Chyba) > 0 Then
            If kolko < 20 Then Pis rep, "  CHYBA punch_id " & r(i).PunchID & ": " & r(i).Chyba
            kolko = kolko + 1
        End If
    Next k
    ' overenie zariadení: razenia z neschválených zariadení a zamestnanci s viac než jedným overeným zariadením (len hlásenie)
    rep = rep & PrehladOvereniaZariadeni(r, n)
    For i = 0 To n - 1
        If Len(r(i).Odchylka) > 0 Then nOdch = nOdch + 1
    Next i
    If nOdch > 0 Then Pis rep, "Rozdiel medzi časom zariadenia a servera nad " & lMaxOdch & " min (alebo hodiny popredu) má v súbore " & nOdch & " razení. Import pokračuje."
    If bNanecisto Then
        Pis rep, "Prehľad (poradie: zamestnanec, deň, čas):"
        For k = 0 To n - 1
            If k >= 120 Then
                Pis rep, "  ... ďalších " & (n - k) & " riadkov sa nevypisuje"
                Exit For
            End If
            i = ix(k)
            Pis rep, "  " & r(i).Osc & " " & Format$(r(i).Lokalny, "yyyy\-mm\-dd hh:nn") & "  " & r(i).Kod & "/" & r(i).Smer & "  ->  č." & r(i).CisloPrer & " " & r(i).SmerAccess & "  kód razenia " & r(i).KodRazenia & IIf(Len(r(i).Chyba) > 0, "  CHYBA", "")
        Next k
        Pis rep, "Nanečisto: do databázy sa nič nezapísalo."
        mImpOk = True
        ImportujSubor = rep: Exit Function
    End If

    ' --- zápis do TerminalInbox + spracovanie ---
    Set oscDic = CreateObject("Scripting.Dictionary")
    ' razenia, ktoré sú v inboxe označené "unverified": ak ich vedúci medzitým potvrdil, pri opakovanom importe sa zmení iba príznak
    Call mod_12_TerminalPriprava.ZabezpecTabulky(db)
    Set unvDic = NacitajNeoverene(db)
    For i = 0 To n - 1
        If Len(r(i).Chyba) = 0 Then
            If Len(r(i).Zdroj) > 0 And r(i).Zdroj = "correction" Then
                strZar = "korekcia"
            ElseIf Len(r(i).DeviceID) > 0 Then
                strZar = Left$(r(i).DeviceID, 8)
            Else
                strZar = "terminal"
            End If
            lID = mod_12_TerminalPriprava.PrijmiRazenie(r(i).ExterneID, NajdiOsobneCislo(r(i).Osc, oscDic), r(i).Lokalny, r(i).KodRazenia, strZar, r(i).Riadok, r(i).Overenie, r(i).DeviceID)
            If lID > 0 Then
                nImp = nImp + 1
                strKontrola = r(i).Odchylka
                If Len(strKontrola) > 0 Then nOdchNove = nOdchNove + 1
                If r(i).Diera Then
                    nDierNove = nDierNove + 1
                    strKontrola = strKontrola & IIf(Len(strKontrola) > 0, "; ", "") & "chýbalo predchádzajúce razenie"
                End If
                If Len(strKontrola) > 0 Then
                    If mod_12_TerminalPriprava.OznacNaKontrolu(lID, strKontrola) Then
                        If r(i).Diera Then nOznac = nOznac + 1
                    End If
                End If
            ElseIf lID = 0 Then
                nDup = nDup + 1
                If Len(r(i).Overenie) > 0 And r(i).Overenie <> "unverified" Then
                    If unvDic.Exists(r(i).ExterneID) Then
                        If mod_12_TerminalPriprava.AktualizujOverenie(r(i).ExterneID, r(i).Overenie) Then nOverZm = nOverZm + 1
                    End If
                End If
            Else
                nErrIn = nErrIn + 1
                nNezap = nNezap + 1
            End If
        End If
    Next i
    mImpNove = nImp: mImpZname = nDup
    If nNezap > 0 Then Pis rep, "CHYBA: do fronty sa nepodarilo zapísať " & nNezap & " razení (dôvod je v protokole). Import zopakujte."
    If Len(strOrgUlozena) = 0 And Len(strOrg) > 0 Then Call mod_00_Common.SetNastavenie("TerminalOrganizationId", strOrg, "Organizácia terminála, z ktorej sa importuje")
    If lMaxId > CLng(Val(mod_00_Common.GetNastavenie("TerminalPoslednePunchId", "0"))) Then
        Call mod_00_Common.SetNastavenie("TerminalPoslednePunchId", CStr(lMaxId), "Najvyššie punch_id z posledného importu z terminála")
    End If
    Call mod_00_Common.SetNastavenie("TerminalPoslednyImport", Format$(Now, "yyyy\-mm\-dd hh\:nn\:ss"), "Čas posledného importu razení z terminála")
    If nNezap = 0 Then Call ZapisCasSuboru(strCesta, rep, strVznikol)
    Pis rep, "Do fronty TerminalInbox: nových " & nImp & ", už existujúcich (external_id) " & nDup
    If nDierNove > 0 Then Pis rep, "Na kontrolu označených " & nOznac & " z " & nDierNove & " nových razení s chýbajúcim predchodcom (vypíše ich kontrola pred uzávierkou)."
    If nOdchNove > 0 Then Pis rep, "SKONTROLUJTE: " & nOdchNove & " nových razení má veľký rozdiel medzi časom zariadenia a servera (vypíše ich kontrola pred uzávierkou)."
    If nOverZm > 0 Then Pis rep, "Overenie zariadenia sa zmenilo pri " & nOverZm & " už importovaných razeniach (vedúci ich potvrdil v termináli). Razenie ani výpočet sa nemenia."
    Pis rep, mod_12_TerminalPriprava.SpracujInbox()
    ' zneplatnenia, ktoré čakali na toto razenie (súbor voids_*.csv sa mohol importovať skôr)
    strZn = SpracujZneplatnenia(False)
    If Len(strZn) > 0 Then Pis rep, strZn
    Pis rep, "Posledné punch_id v súbore: " & lMaxId & " (ďalší export žiadajte od " & IIf(lMaxId > 500, lMaxId - 500, 0) & ")"
    If nNezap = 0 Then Call DokonciPocty(rep)
    ImportujSubor = rep
    Exit Function
Chyba:
    ImportujSubor = rep & "CHYBA importu: " & Err.Number & " " & Err.Description
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.ImportujSubor", "ERROR", Err.Description)
End Function

'===============================================================================
' Zneplatnené razenia z terminála (kontrakt v1.1: voids_RRRRMM.csv)
'
' Razenie sa v Accesse NEMAŽE: riadok DochadzkaImport dostane Platnost = False a DovodNeplatnosti = 'ZNEPLATNENE_V_TERMINALI'.
' Zoznam sa uloží do TerminalZneplatnenia (idempotentne podľa ExterneID) a spracúva sa opakovane, kým sa nepoužije.
' Stav riadku v TerminalZneplatnenia:
'   CAKA        razenie ešte nie je v dochádzke (importuje sa neskôr) alebo čaká vo fronte TerminalInbox
'   UZAVRETY    mesiac je uzavretý; zneplatnenie sa použije pri ďalšom spracovaní po otvorení mesiaca
'   APLIKOVANE  zneplatnenie sa použilo (alebo bolo razenie už predtým neplatné)
'   UPRAVENY    razenie z klienta v dni, ktorý HR ručne upravila; nepoužije sa, HR ho posúdi v editore
'   NEZHODA     hash alebo osobné číslo nesedí s importovaným razením; nezneplatní sa, treba skontrolovať
'===============================================================================
Private Sub ZabezpecTabulkuZneplatneni(ByRef db As DAO.Database)
    If Not mod_00_Common.TabulkaExistujeDB(db, "TerminalZneplatnenia") Then
        db.Execute "CREATE TABLE TerminalZneplatnenia (ID AUTOINCREMENT PRIMARY KEY, PrijateKedy DATETIME, ExterneID TEXT(50), PunchID LONG, OsobneCislo TEXT(20), " & _
                   "RecordHash TEXT(64), ZneplatneneUtc TEXT(20), Stav TEXT(12), Chyba TEXT(255), DatumSpracovania DATETIME)", dbFailOnError
        db.Execute "CREATE INDEX idxTZ_ExterneID ON TerminalZneplatnenia (ExterneID)", dbFailOnError
        db.Execute "CREATE INDEX idxTZ_Stav ON TerminalZneplatnenia (Stav)", dbFailOnError
    End If
End Sub

' True, ak prvý riadok súboru je hlavička zoznamu zneplatnených razení (obsahuje stĺpec voided_at_utc).
Public Function JeSuborZneplatneni(ByVal strCesta As String) As Boolean
    Dim f As Integer, s As String
    On Error GoTo Zle
    If Len(Dir(strCesta)) = 0 Then Exit Function
    f = FreeFile
    Open strCesta For Input As #f
    If Not EOF(f) Then Line Input #f, s
    Close #f
    JeSuborZneplatneni = (InStr(1, s, "voided_at_utc", vbTextCompare) > 0)
    Exit Function
Zle:
    On Error Resume Next
    Close #f
End Function

' Overí súbor kontraktu: pätička #END, počet riadkov a SHA-256 tela. Vráti telo (bez BOM a bez pätičky). False = súbor sa nedá použiť.
Private Function OverSuborKontraktu(ByVal strCesta As String, ByRef rep As String, ByRef strTelo As String, ByRef lRowsP As Long, ByRef nTvrde As Long) As Boolean
    Dim b() As Byte, lN As Long, lStart As Long, p As Long, lHashDlzka As Long, i As Long, vP As Variant
    Dim strCely As String, strPatickaText As String, strShaP As String, strShaVyp As String, strRowsP As String

    If Len(Dir(strCesta)) = 0 Then
        Pis rep, "CHYBA: súbor sa nenašiel."
        Exit Function
    End If
    lN = CitajBajty(strCesta, b)
    If lN < 20 Then
        Pis rep, "CHYBA: súbor je prázdny alebo príliš krátky."
        Exit Function
    End If
    If lN > 3 Then
        If b(0) = &HEF And b(1) = &HBB And b(2) = &HBF Then lStart = 3
    End If
    p = -1
    For i = lN - 5 To lStart Step -1
        If b(i) = 35 And b(i + 1) = 69 And b(i + 2) = 78 And b(i + 3) = 68 And b(i + 4) = 59 Then
            If i = lStart Then
                p = i: Exit For
            ElseIf b(i - 1) = 10 Then
                p = i: Exit For
            End If
        End If
    Next i
    If p < 0 Then
        Pis rep, "CHYBA: chýba pätička #END (súbor je neúplný)."
        Exit Function
    End If
    lHashDlzka = p - lStart
    strCely = StrConv(b, vbUnicode)
    strPatickaText = Trim$(Replace(Replace(Mid$(strCely, p + 1), vbCr, ""), vbLf, ""))
    For Each vP In Split(strPatickaText, ";")
        If LCase$(Left$(CStr(vP), 5)) = "rows=" Then strRowsP = Mid$(CStr(vP), 6)
        If LCase$(Left$(CStr(vP), 7)) = "sha256=" Then strShaP = LCase$(Mid$(CStr(vP), 8))
    Next vP
    lRowsP = CLng(Val(strRowsP))
    strShaVyp = Sha256Hex(b, lStart, lHashDlzka)
    If strShaVyp = strShaP Then
        Pis rep, "SHA-256 pätičky: OK (" & strShaVyp & ")"
    Else
        Pis rep, "SHA-256 pätičky: NESEDÍ  v súbore " & strShaP & "  vypočítané " & strShaVyp
        nTvrde = nTvrde + 1
    End If
    strTelo = Mid$(strCely, lStart + 1, lHashDlzka)
    OverSuborKontraktu = True
End Function

' record_hash z pôvodného riadku razenia uloženého v TerminalInbox.Payload (posledný stĺpec kontraktu v1). Prázdny reťazec = nedá sa zistiť.
Private Function HashZPayloadu(ByVal strPayload As String) As String
    Dim pole() As String, n As Long, s As String, i As Long
    If Len(strPayload) = 0 Then Exit Function
    n = RozdelRiadok(strPayload, pole)
    If n < 1 Then Exit Function
    s = LCase$(Trim$(pole(n - 1)))
    If Len(s) <> 64 Then Exit Function
    For i = 1 To 64
        If InStr("0123456789abcdef", Mid$(s, i, 1)) = 0 Then Exit Function
    Next i
    HashZPayloadu = s
End Function

' Posúdi jedno zneplatnenie (nič nezapisuje). Vráti: APLIKOVAT, UZ (razenie je už neplatné), CAKA, UZAVRETY alebo NEZHODA.
' strInfo = vysvetlenie, strOC a dDen = osobné číslo a deň nájdeného razenia v DochadzkaImport.
Private Function PosudZneplatnenie(ByRef db As DAO.Database, ByVal strExterneID As String, ByVal strOcOcak As String, ByVal strHashOcak As String, _
                                   ByRef strInfo As String, ByRef strOC As String, ByRef dDen As Date) As String
    Dim rs As DAO.Recordset, rsI As DAO.Recordset, strHashInbox As String, bPlatne As Boolean, strDovod As String

    strInfo = "": strOC = ""
    Set rs = db.OpenRecordset("SELECT OsobneCislo, Datum, Platnost, DovodNeplatnosti FROM DochadzkaImport WHERE ExterneID = " & mod_00_Common.SqlText(strExterneID) & ";", dbOpenSnapshot)
    If rs.EOF Then
        rs.Close
        Set rsI = db.OpenRecordset("SELECT Stav FROM TerminalInbox WHERE ExterneID = " & mod_00_Common.SqlText(strExterneID) & ";", dbOpenSnapshot)
        If rsI.EOF Then
            strInfo = "razenie ešte nebolo importované (najprv importujte punches_*.csv)"
        Else
            strInfo = "razenie čaká vo fronte TerminalInbox (stav " & Nz(rsI!Stav, "?") & ")"
        End If
        rsI.Close
        PosudZneplatnenie = "CAKA"
        Exit Function
    End If

    strOC = Trim$(CStr(Nz(rs!OsobneCislo, "")))
    If IsNull(rs!Datum) Then dDen = Date Else dDen = DateValue(CDate(rs!Datum))
    Do While Not rs.EOF
        If CBool(Nz(rs!Platnost, True)) Then bPlatne = True Else strDovod = CStr(Nz(rs!DovodNeplatnosti, ""))
        rs.MoveNext
    Loop
    rs.Close

    ' kontrola, že ide o to isté razenie: hash z pôvodného riadku a osobné číslo
    Set rsI = db.OpenRecordset("SELECT Payload FROM TerminalInbox WHERE ExterneID = " & mod_00_Common.SqlText(strExterneID) & ";", dbOpenSnapshot)
    If Not rsI.EOF Then strHashInbox = HashZPayloadu(CStr(Nz(rsI!Payload, "")))
    rsI.Close
    If Len(strHashInbox) > 0 And Len(strHashOcak) > 0 Then
        If LCase$(strHashInbox) <> LCase$(strHashOcak) Then
            strInfo = "record_hash zneplatnenia sa líši od importovaného razenia"
            PosudZneplatnenie = "NEZHODA"
            Exit Function
        End If
    End If
    If Len(strOcOcak) > 0 And strOC <> strOcOcak Then
        strInfo = "osobné číslo v zozname (" & strOcOcak & ") sa líši od razenia v dochádzke (" & strOC & ")"
        PosudZneplatnenie = "NEZHODA"
        Exit Function
    End If

    If mod_18_Uzavierka.JeUzavretyDen(strOC, dDen) Then
        strInfo = "mesiac " & Month(dDen) & "/" & Year(dDen) & " je uzavretý"
        PosudZneplatnenie = "UZAVRETY"
        Exit Function
    End If
    If Not bPlatne Then
        strInfo = "razenie je už neplatné" & IIf(Len(strDovod) > 0, " (dôvod " & strDovod & ")", "")
        PosudZneplatnenie = "UZ"
        Exit Function
    End If
    If Left$(strExterneID, 3) = "KL-" Then
        ' razenie z klienta sa zneplatní len v dni, na ktorý HR nesiahla; upravený deň posúdi človek
        If mod_00_Common.TabulkaExistujeDB(db, "DochadzkaUpraveneDni") Then
            If DCount("*", "DochadzkaUpraveneDni", "OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Datum = " & mod_00_Common.SqlDatum(dDen)) > 0 Then
                strInfo = "deň ručne upravila HR"
                PosudZneplatnenie = "UPRAVENY"
                Exit Function
            End If
        End If
        PosudZneplatnenie = "APLIKOVAT"
        Exit Function
    End If
    If Len(strHashInbox) = 0 Then strInfo = "hash razenia sa nedal overiť (chýba pôvodný riadok v TerminalInbox)"
    PosudZneplatnenie = "APLIKOVAT"
End Function

'-------------------------------------------------------------------------------
' Použije čakajúce zneplatnenia (CAKA, UZAVRETY) na razenia v DochadzkaImport. Vráti textový report ("" ak nie je čo spracovať).
' bPrepocitat = prepočíta aj dotknuté mesiace zamestnancov (inak ich treba prepočítať v kartách výpočtu).
'-------------------------------------------------------------------------------
Public Function SpracujZneplatnenia(Optional ByVal bPrepocitat As Boolean = False) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, st As String, strInfo As String, strOC As String, dDen As Date
    Dim nOK As Long, nUz As Long, nCaka As Long, nUzav As Long, nZle As Long, nVsetko As Long, dicMes As Object, k As Variant, part As Variant
    Dim rep As String, dicDni As Object

    Set db = CurrentDb
    If Not mod_00_Common.TabulkaExistujeDB(db, "TerminalZneplatnenia") Then Exit Function
    If DCount("*", "TerminalZneplatnenia", "Stav IN ('CAKA','UZAVRETY')") = 0 Then Exit Function
    Call mod_01_SystemInit.MigrujDatovyModel(db)
    Set dicMes = CreateObject("Scripting.Dictionary")
    Set dicDni = CreateObject("Scripting.Dictionary")

    Set rs = db.OpenRecordset("SELECT * FROM TerminalZneplatnenia WHERE Stav IN ('CAKA','UZAVRETY') ORDER BY ID;", dbOpenDynaset)
    Do While Not rs.EOF
        nVsetko = nVsetko + 1
        st = PosudZneplatnenie(db, CStr(rs!ExterneID), CStr(Nz(rs!OsobneCislo, "")), CStr(Nz(rs!RecordHash, "")), strInfo, strOC, dDen)
        Select Case st
            Case "APLIKOVAT"
                db.Execute "UPDATE DochadzkaImport SET Platnost = False, DovodNeplatnosti = 'ZNEPLATNENE_V_TERMINALI', UzivatelZmeny = 'TERMINAL', DatumZmeny = Now() " & _
                           "WHERE ExterneID = " & mod_00_Common.SqlText(CStr(rs!ExterneID)) & " AND (Platnost = True OR Platnost IS NULL)", dbFailOnError
                rs.Edit
                rs!Stav = "APLIKOVANE": rs!Chyba = IIf(Len(strInfo) > 0, Left$(strInfo, 255), Null): rs!DatumSpracovania = Now
                rs.Update
                dicMes(strOC & "|" & Year(dDen) & "|" & Month(dDen)) = 1
                dicDni(strOC & "|" & Format$(dDen, "yyyy\-mm\-dd")) = 1
                nOK = nOK + 1
            Case "UZ"
                rs.Edit
                rs!Stav = "APLIKOVANE": rs!Chyba = Left$(strInfo, 255): rs!DatumSpracovania = Now
                rs.Update
                nUz = nUz + 1
            Case "NEZHODA"
                rs.Edit
                rs!Stav = "NEZHODA": rs!Chyba = Left$(strInfo, 255): rs!DatumSpracovania = Now
                rs.Update
                nZle = nZle + 1
                If nZle <= 20 Then Pis rep, "  NEZHODA punch_id " & Nz(rs!PunchID, 0) & ": " & strInfo
            Case "UPRAVENY"
                rs.Edit
                rs!Stav = "UPRAVENY": rs!Chyba = Left$(strInfo, 255): rs!DatumSpracovania = Now
                rs.Update
                Pis rep, "  SKONTROLUJTE v editore dňa " & strOC & " " & Format$(dDen, "yyyy\-mm\-dd") & ": vedúci schválil zneplatnenie razenia z klienta, ale deň je ručne upravený. Nič sa nezmenilo."
            Case "UZAVRETY"
                rs.Edit
                rs!Stav = "UZAVRETY": rs!Chyba = Left$(strInfo, 255): rs!DatumSpracovania = Now
                rs.Update
                nUzav = nUzav + 1
            Case Else
                rs.Edit
                rs!Stav = "CAKA": rs!Chyba = Left$(strInfo, 255): rs!DatumSpracovania = Now
                rs.Update
                nCaka = nCaka + 1
        End Select
        rs.MoveNext
    Loop
    rs.Close

    ' zneplatnené razenie už deň neovplyvňuje: ostatné razenia dňa sa spárujú bez neho (napr. omylom zarazený príchod po odchode)
    rep = rep & PreparujDni(db, dicDni)

    If bPrepocitat Then
        For Each k In dicMes.Keys
            part = Split(CStr(k), "|")
            Call modMesaatnaDochadzka.PrepocitajMesiac(db, CStr(part(0)), CInt(part(1)), CInt(part(2)), False)
        Next k
    End If
    SpracujZneplatnenia = "Zneplatnené razenia: použité " & nOK & ", už boli neplatné " & nUz & ", čakajú na razenie " & nCaka & ", uzavretý mesiac " & nUzav & ", nezhoda " & nZle & _
                          IIf(nOK > 0, IIf(bPrepocitat, "; dotknuté mesiace sú prepočítané.", "; prepočítajte dotknuté mesiace (karty výpočtu)."), "") & vbCrLf & rep
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.SpracujZneplatnenia", "INFO", "použité " & nOK & ", už neplatné " & nUz & ", čaká " & nCaka & ", uzavretý " & nUzav & ", nezhoda " & nZle)
    Exit Function
Chyba:
    SpracujZneplatnenia = "CHYBA spracovania zneplatnení: " & Err.Number & " " & Err.Description
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.SpracujZneplatnenia", "ERROR", Err.Description)
End Function

'-------------------------------------------------------------------------------
' Import súboru client_voids.csv z dávky (kontrakt 1.12.0): zneplatnenia razení z klienta v Accesse, ktoré schválil vedúci v aplikácii.
' Razenie určuje osobné číslo, čas na sekundu, kód a smer. Každé sa použije raz; ten istý riadok v ďalšej dávke sa len spočíta ako známy.
'-------------------------------------------------------------------------------
Public Function ImportujZneplatneniaKlienta(ByVal strCesta As String, Optional ByVal bNanecisto As Boolean = False) As String
    On Error GoTo Chyba
    Dim rep As String, strTelo As String, lRowsP As Long, nTvrde As Long, riadky() As String, pole() As String, i As Long, n As Long, nNenas As Long, bKlient As Boolean
    Dim db As DAO.Database, rs As DAO.Recordset, oscDic As Object, strOrg As String, strOC As String, strExt As String, dCas As Date, strZn As String

    Call ZacniPocty
    Pis rep, "Zneplatnenia razení z klienta: " & strCesta & IIf(bNanecisto, "   [NANEČISTO - nič sa nezapíše]", "")
    If Not OverSuborKontraktu(strCesta, rep, strTelo, lRowsP, nTvrde) Then ImportujZneplatneniaKlienta = rep: Exit Function
    riadky = Split(strTelo, vbCrLf)
    If StrComp(riadky(0), "contract_version;organization_id;personnel_number;client_time_local;code;direction;voided_at_utc", vbBinaryCompare) <> 0 Then
        Pis rep, "CHYBA: neznáma hlavička súboru"
        ImportujZneplatneniaKlienta = rep: Exit Function
    End If
    ' najprv tvar všetkých riadkov, zapisuje sa až potom
    For i = 1 To UBound(riadky)
        If Len(riadky(i)) > 0 Then
            n = n + 1
            If Not RiadokZneplatneniaKlienta(riadky(i), pole, dCas) Then
                Pis rep, "  Riadok " & (i + 1) & ": neplatné údaje"
                nTvrde = nTvrde + 1
            ElseIf Len(strOrg) = 0 Then
                strOrg = LCase$(pole(1))
            ElseIf LCase$(pole(1)) <> strOrg Then
                Pis rep, "  Riadok " & (i + 1) & ": iná organizácia než predchádzajúce riadky"
                nTvrde = nTvrde + 1
            End If
        End If
    Next i
    If n <> lRowsP Then Pis rep, "Počet riadkov nesedí s pätičkou.": nTvrde = nTvrde + 1
    If nTvrde > 0 Then
        Pis rep, "IMPORT ZASTAVENÝ: súbor nespĺňa kontrakt. Nič sa nezapísalo."
        ImportujZneplatneniaKlienta = rep: Exit Function
    End If
    mImpOrg = strOrg
    If bNanecisto Then mImpOk = True: ImportujZneplatneniaKlienta = rep: Exit Function

    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    Call ZabezpecTabulkuZneplatneni(db)
    bKlient = mod_00_Common.TabulkaExistujeDB(db, "KlientRazenia")
    Set oscDic = CreateObject("Scripting.Dictionary")
    For i = 1 To UBound(riadky)
        If Len(riadky(i)) > 0 Then
            If Not RiadokZneplatneniaKlienta(riadky(i), pole, dCas) Then Exit For
            strOC = NajdiOsobneCislo(pole(2), oscDic)
            strExt = ""
            If bKlient Then
                Set rs = db.OpenRecordset("SELECT ExterneID, CasRazenia FROM KlientRazenia WHERE Stav = 'PRIJATE' AND OsobneCislo = " & mod_00_Common.SqlText(strOC) & _
                    " AND Kod = " & mod_00_Common.SqlText(pole(4)) & " AND Smer = " & mod_00_Common.SqlText(pole(5)) & " AND CasRazenia >= " & mod_00_Common.SqlDatum(DateValue(dCas)) & _
                    " AND CasRazenia < " & mod_00_Common.SqlDatum(DateValue(dCas) + 1) & " ORDER BY ID;", dbOpenSnapshot)
                Do While Not rs.EOF
                    If DateDiff("s", CDate(rs!CasRazenia), dCas) = 0 Then strExt = "KL-" & CStr(rs!ExterneID): Exit Do
                    rs.MoveNext
                Loop
                rs.Close
            End If
            If Len(strExt) = 0 Then
                nNenas = nNenas + 1
                If nNenas <= 20 Then Pis rep, "  Nenašlo sa razenie z klienta: " & strOC & " " & pole(3) & " " & pole(4) & " " & pole(5)
            ElseIf DCount("*", "TerminalZneplatnenia", "ExterneID = " & mod_00_Common.SqlText(strExt)) > 0 Then
                mImpZname = mImpZname + 1
            Else
                Set rs = db.OpenRecordset("TerminalZneplatnenia", dbOpenDynaset)
                rs.AddNew
                rs!PrijateKedy = Now: rs!ExterneID = Left$(strExt, 50): rs!PunchID = 0: rs!OsobneCislo = Left$(strOC, 20)
                rs!ZneplatneneUtc = pole(6): rs!Stav = "CAKA"
                rs.Update
                rs.Close
                mImpNove = mImpNove + 1
            End If
        End If
    Next i
    mImpZle = nNenas
    Pis rep, "Zneplatnenia razení z klienta: nové " & mImpNove & ", už známe " & mImpZname & ", nenájdené " & nNenas
    strZn = SpracujZneplatnenia(False)
    If Len(strZn) > 0 Then Pis rep, strZn
    Call DokonciPocty(rep)
    ImportujZneplatneniaKlienta = rep
    Exit Function
Chyba:
    mImpOk = False
    ImportujZneplatneniaKlienta = rep & "CHYBA importu zneplatnení razení z klienta: " & Err.Number & " " & Err.Description
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.ImportujZneplatneniaKlienta", "ERROR", Err.Description)
End Function

' Rozloží a overí jeden riadok client_voids.csv. pole: 0 verzia, 1 organizácia, 2 osobné číslo, 3 čas, 4 kód, 5 smer, 6 čas schválenia (UTC).
Private Function RiadokZneplatneniaKlienta(ByVal strRiadok As String, ByRef pole() As String, ByRef dCas As Date) As Boolean
    Dim t As String
    If RozdelRiadok(strRiadok, pole) <> 7 Then Exit Function
    If pole(0) <> "1" Or Len(pole(2)) = 0 Or Len(pole(2)) > 20 Or (pole(5) <> "IN" And pole(5) <> "OUT") Then Exit Function
    If Not JeTvarKodu(pole(4)) Then Exit Function
    t = pole(6)
    If Len(t) <> 20 Or Mid$(t, 11, 1) <> "T" Or Right$(t, 1) <> "Z" Then Exit Function
    RiadokZneplatneniaKlienta = ParsujLokalny(pole(3), dCas)
End Function

'-------------------------------------------------------------------------------
' Import súboru voids_RRRRMM.csv (kontrakt v1.1). Najprv sa overí súbor (pätička, SHA-256, hlavička, verzia, jedna organizácia),
' potom sa zneplatnenia uložia a použijú. bNanecisto = iba ukáže, čo by sa stalo.
'-------------------------------------------------------------------------------
Public Function ImportujZneplatnenia(ByVal strCesta As String, Optional ByVal bNanecisto As Boolean = False, Optional ByVal bPrepocitat As Boolean = False) As String
    On Error GoTo Chyba
    Dim rep As String, strTelo As String, lRowsP As Long, nTvrde As Long
    Dim riadky() As String, pole() As String, nPol As Long, hlav() As String, nH As Long, hdr As Object
    Dim i As Long, n As Long, nRiadkov As Long, c As Variant, db As DAO.Database, oscDic As Object, rs As DAO.Recordset
    Dim aExt() As String, aOsc() As String, aHash() As String, aPunch() As Long, aUtc() As String
    Dim strOrg As String, strOrgRiadok As String, strOrgUlozena As String
    Dim nNovych As Long, nStarych As Long, nObnovenych As Long, st As String, strInfo As String, strOC As String, dDen As Date, strZn As String

    Call ZacniPocty
    Pis rep, "Import zneplatnených razení z terminála: " & strCesta & IIf(bNanecisto, "   [NANEČISTO - nič sa nezapíše]", "")
    If Not OverSuborKontraktu(strCesta, rep, strTelo, lRowsP, nTvrde) Then
        ImportujZneplatnenia = rep: Exit Function
    End If

    riadky = Split(strTelo, vbCrLf)
    nH = RozdelRiadok(riadky(0), hlav)
    Set hdr = CreateObject("Scripting.Dictionary")
    For i = 0 To nH - 1
        hdr(Trim$(hlav(i))) = i
    Next i
    For Each c In Array("contract_version", "organization_id", "punch_id", "external_id", "personnel_number", "voided_at_utc", "record_hash")
        If Not hdr.Exists(CStr(c)) Then
            Pis rep, "CHYBA: v hlavičke chýba stĺpec " & CStr(c)
            ImportujZneplatnenia = rep: Exit Function
        End If
    Next c

    ReDim aExt(0 To UBound(riadky)): ReDim aOsc(0 To UBound(riadky)): ReDim aHash(0 To UBound(riadky))
    ReDim aPunch(0 To UBound(riadky)): ReDim aUtc(0 To UBound(riadky))
    For i = 1 To UBound(riadky)
        If Len(Trim$(riadky(i))) > 0 Then
            nRiadkov = nRiadkov + 1
            nPol = RozdelRiadok(riadky(i), pole)
            If nPol < nH Then
                Pis rep, "  Riadok " & (i + 1) & ": menej polí než hlavička"
                nTvrde = nTvrde + 1
            ElseIf CStr(pole(hdr("contract_version"))) <> "1" Then
                Pis rep, "  Riadok " & (i + 1) & ": nepodporovaná verzia kontraktu " & pole(hdr("contract_version"))
                nTvrde = nTvrde + 1
            Else
                aExt(n) = Trim$(pole(hdr("external_id")))
                aOsc(n) = Trim$(pole(hdr("personnel_number")))
                aHash(n) = LCase$(Trim$(pole(hdr("record_hash"))))
                aPunch(n) = CLng(Val(pole(hdr("punch_id"))))
                aUtc(n) = Left$(Trim$(pole(hdr("voided_at_utc"))), 20)
                strOrgRiadok = Trim$(pole(hdr("organization_id")))
                If Len(aExt(n)) = 0 Or Len(aOsc(n)) = 0 Then
                    Pis rep, "  Riadok " & (i + 1) & ": chýba osobné číslo alebo external_id"
                    nTvrde = nTvrde + 1
                End If
                If Len(strOrg) = 0 Then
                    strOrg = strOrgRiadok
                ElseIf strOrgRiadok <> strOrg Then
                    Pis rep, "  Riadok " & (i + 1) & ": iná organizácia než predchádzajúce riadky"
                    nTvrde = nTvrde + 1
                End If
                n = n + 1
            End If
        End If
    Next i
    Pis rep, "Riadkov v súbore: " & nRiadkov & "  (pätička uvádza " & lRowsP & ")" & IIf(nRiadkov = lRowsP, "  OK", "  NESEDÍ")
    If nRiadkov <> lRowsP Then nTvrde = nTvrde + 1
    If nTvrde > 0 Then
        Pis rep, "IMPORT ZASTAVENÝ: súbor nespĺňa kontrakt (pozri vyššie). Nič sa nezapísalo."
        ImportujZneplatnenia = rep: Exit Function
    End If
    If n = 0 Then
        Pis rep, "Súbor neobsahuje žiadne zneplatnenia."
        mImpOk = True
        ImportujZneplatnenia = rep: Exit Function
    End If

    mImpOrg = strOrg
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strOrgUlozena = mod_00_Common.GetNastavenie("TerminalOrganizationId", "")
    If Len(strOrgUlozena) > 0 And Len(strOrg) > 0 And strOrg <> strOrgUlozena Then
        Pis rep, "IMPORT ZASTAVENÝ: súbor je z inej organizácie terminála (" & strOrg & ") než importované razenia (" & strOrgUlozena & ")."
        ImportujZneplatnenia = rep: Exit Function
    End If
    Set oscDic = CreateObject("Scripting.Dictionary")

    If bNanecisto Then
        Pis rep, "Prehľad (čo by sa stalo):"
        For i = 0 To n - 1
            st = PosudZneplatnenie(db, aExt(i), NajdiOsobneCislo(aOsc(i), oscDic), aHash(i), strInfo, strOC, dDen)
            If i < 120 Then Pis rep, "  " & aOsc(i) & " punch_id " & aPunch(i) & " (" & Left$(aExt(i), 8) & ")  ->  " & st & IIf(Len(strInfo) > 0, "  " & strInfo, "") & IIf(Len(strOC) > 0, "  [" & Format$(dDen, "yyyy\-mm\-dd") & "]", "")
        Next i
        Pis rep, "Nanečisto: do databázy sa nič nezapísalo."
        mImpOk = True
        ImportujZneplatnenia = rep: Exit Function
    End If

    ' uloženie (idempotentne podľa ExterneID)
    Set rs = db.OpenRecordset("TerminalZneplatnenia", dbOpenDynaset)
    For i = 0 To n - 1
        If DCount("*", "TerminalZneplatnenia", "ExterneID = " & mod_00_Common.SqlText(aExt(i))) > 0 Then
            If DCount("*", "TerminalZneplatnenia", "ExterneID = " & mod_00_Common.SqlText(aExt(i)) & " AND Stav = 'NEZHODA'") > 0 Then
                ' predtým nesedel hash alebo osobné číslo: nový súbor môže mať správne údaje, skúsi sa znova
                db.Execute "UPDATE TerminalZneplatnenia SET PunchID = " & aPunch(i) & ", OsobneCislo = " & mod_00_Common.SqlText(Left$(NajdiOsobneCislo(aOsc(i), oscDic), 20)) & _
                           ", RecordHash = " & mod_00_Common.SqlText(Left$(aHash(i), 64)) & ", ZneplatneneUtc = " & mod_00_Common.SqlText(aUtc(i)) & _
                           ", Stav = 'CAKA', Chyba = Null WHERE ExterneID = " & mod_00_Common.SqlText(aExt(i)) & " AND Stav = 'NEZHODA'", dbFailOnError
                nObnovenych = nObnovenych + 1
            Else
                nStarych = nStarych + 1
            End If
        Else
            rs.AddNew
            rs!PrijateKedy = Now
            rs!ExterneID = Left$(aExt(i), 50)
            rs!PunchID = aPunch(i)
            rs!OsobneCislo = Left$(NajdiOsobneCislo(aOsc(i), oscDic), 20)
            rs!RecordHash = Left$(aHash(i), 64)
            rs!ZneplatneneUtc = aUtc(i)
            rs!Stav = "CAKA"
            rs.Update
            nNovych = nNovych + 1
        End If
    Next i
    rs.Close
    Pis rep, "Do zoznamu zneplatnení: nových " & nNovych & ", už existujúcich (external_id) " & nStarych & IIf(nObnovenych > 0, ", znova skúšaných po nezhode " & nObnovenych, "")
    strZn = SpracujZneplatnenia(bPrepocitat)
    If Len(strZn) > 0 Then Pis rep, strZn
    mImpNove = nNovych: mImpZname = nStarych + nObnovenych
    Call DokonciPocty(rep)
    ImportujZneplatnenia = rep
    Exit Function
Chyba:
    ImportujZneplatnenia = rep & "CHYBA importu zneplatnení: " & Err.Number & " " & Err.Description
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.ImportujZneplatnenia", "ERROR", Err.Description)
End Function

'-------------------------------------------------------------------------------
' Samočinný test zneplatnení nad testovacími údajmi 90000xx (po teste razení): dry-run, ostrý import, prepočet a uloženie výsledkov.
' Výsledky pred zneplatnením sa uložia do terminal_test_access_vysledky_pred_zneplatnenim.csv, výsledky po zneplatnení do
' terminal_test_access_vysledky.csv (na porovnanie s terminálom po zneplatnení tých istých razení).
'-------------------------------------------------------------------------------
Public Function SamoTestZneplatneni(Optional ByVal strCSV As String = "") As String
    On Error GoTo Chyba
    Dim rep As String, db As DAO.Database, rs As DAO.Recordset, strZoznam As String, dMin As Date, dMax As Date
    Dim strRes As String, strPred As String, odp As VbMsgBoxResult, strCestaRep As String

    Set db = CurrentDb
    Pis rep, "SAMOČINNÝ TEST ZNEPLATNENÍ  (mod_19_TerminalImport 1.2.0)"
    Pis rep, "Databáza: " & CurrentProject.FullName
    Pis rep, "Čas testu: " & Format$(Now, "yyyy\-mm\-dd hh:nn:ss")
    Pis rep, ""
    If Len(strCSV) = 0 Then strCSV = CurrentProject.Path & "\voids_test_2026-10.csv"
    If Len(Dir(strCSV)) = 0 Then
        With Application.FileDialog(3)
            .Title = "Vyberte súbor so zneplatnenými razeniami (voids_*.csv)"
            .AllowMultiSelect = False
            .Filters.Clear
            .Filters.Add "CSV", "*.csv"
            If .Show = -1 Then strCSV = .SelectedItems(1) Else strCSV = ""
        End With
    End If
    If Len(strCSV) = 0 Then
        Pis rep, "Súbor nevybraný - test sa končí."
    ElseIf DCount("*", "DochadzkaImport", "OsobneCislo LIKE '90000??'") = 0 Then
        Pis rep, "V databáze nie sú testovacie razenia 90000xx. Najprv spustite samočinný test terminála s razeniami (punches / terminal_test_2026-10.csv)."
    Else
        Pis rep, "1. Nanečisto"
        Pis rep, ImportujZneplatnenia(strCSV, True, False)
        odp = MsgBox("Nanečisto je hotové. Spustiť OSTRÝ import zneplatnení nad testovacími údajmi (osobné čísla 90000xx), prepočítať mesiac a uložiť výsledky?" & vbCrLf & vbCrLf & _
                     "Výsledky pred zneplatnením sa zachovajú v terminal_test_access_vysledky_pred_zneplatnenim.csv.", vbQuestion + vbYesNo, "Samočinný test zneplatnení")
        If odp = vbYes Then
            Set rs = db.OpenRecordset("SELECT OsobneCislo, Min(CasRazenia) AS MinCas, Max(CasRazenia) AS MaxCas FROM TerminalInbox WHERE OsobneCislo LIKE '90000??' GROUP BY OsobneCislo;", dbOpenSnapshot)
            dMin = DateSerial(2100, 1, 1): dMax = DateSerial(1990, 1, 1)
            Do While Not rs.EOF
                strZoznam = strZoznam & CStr(rs!OsobneCislo) & vbCrLf
                If Not IsNull(rs!MinCas) Then If DateValue(CDate(rs!MinCas)) < dMin Then dMin = DateValue(CDate(rs!MinCas))
                If Not IsNull(rs!MaxCas) Then If DateValue(CDate(rs!MaxCas)) > dMax Then dMax = DateValue(CDate(rs!MaxCas))
                rs.MoveNext
            Loop
            rs.Close
            If Len(strZoznam) = 0 Then
                Pis rep, "Vo fronte terminála nie sú testovacie razenia 90000xx - test sa končí."
                GoTo Koniec
            End If
            strRes = CurrentProject.Path & "\terminal_test_access_vysledky.csv"
            strPred = CurrentProject.Path & "\terminal_test_access_vysledky_pred_zneplatnenim.csv"
            ' stav PRED zneplatnením sa prepočíta znova, aby bol určite zhodný s tým, čo sa potom zneplatňuje
            Call PrepocitajAExportuj(rep, db, strZoznam, dMin, dMax)
            If Len(Dir(strPred)) > 0 Then Kill strPred
            FileCopy strRes, strPred
            Pis rep, "Výsledky pred zneplatnením uložené: " & strPred
            Pis rep, ""
            Pis rep, "2. Ostrý import a prepočet"
            Pis rep, ImportujZneplatnenia(strCSV, False, False)
            Call PrepocitajAExportuj(rep, db, strZoznam, dMin, dMax)
            Pis rep, "Porovnanie: terminal_test_access_vysledky_pred_zneplatnenim.csv (pred) a terminal_test_access_vysledky.csv (po zneplatnení)."
        Else
            Pis rep, "Ostrý import preskočený."
        End If
    End If
Koniec:
    strCestaRep = CurrentProject.Path & "\terminal_test_zneplatnenia_report.txt"
    Call mod_00_Common.UlozUTF8Sustor(strCestaRep, rep)
    SamoTestZneplatneni = rep & vbCrLf & "Report uložený: " & strCestaRep
    Exit Function
Chyba:
    rep = rep & "CHYBA testu zneplatnení: " & Err.Number & " " & Err.Description
    On Error Resume Next
    Call mod_00_Common.UlozUTF8Sustor(CurrentProject.Path & "\terminal_test_zneplatnenia_report.txt", rep)
    SamoTestZneplatneni = rep
End Function

'===============================================================================
' Samočinný test + export výsledkov na porovnanie
'===============================================================================
Private Function VektorSha(ByRef rep As String, ByVal strVstup As String, ByVal strOcak As String) As Boolean
    Dim strV As String
    strV = Sha256Text(strVstup)
    If strV = strOcak Then
        Pis rep, "  SHA-256 vektor OK: '" & Left$(strVstup, 20) & IIf(Len(strVstup) > 20, "...", "") & "'"
        VektorSha = True
    Else
        Pis rep, "  SHA-256 vektor CHYBA: '" & Left$(strVstup, 20) & "'  očakávané " & strOcak & "  vypočítané " & strV
    End If
End Function

Private Function ZoznamOsobnychCiselCSV(ByVal strCesta As String, ByRef dMin As Date, ByRef dMax As Date) As String
    ' osobné čísla a rozsah dní zo súboru (stĺpce podľa hlavičky); používa sa na vytvorenie testovacích zamestnancov
    Dim b() As Byte, lN As Long, s As String, riadky() As String, pole() As String, hl() As String, i As Long, nP As Long
    Dim ic As Long, il As Long, j As Long, nH As Long, dic As Object, d As Date, res As String, lStart As Long
    lN = CitajBajty(strCesta, b)
    If lN < 20 Then Exit Function
    If b(0) = &HEF And b(1) = &HBB And b(2) = &HBF Then lStart = 3
    s = Mid$(StrConv(b, vbUnicode), lStart + 1)
    riadky = Split(s, vbCrLf)
    nH = RozdelRiadok(riadky(0), hl)
    ic = -1: il = -1
    For j = 0 To nH - 1
        If Trim$(hl(j)) = "personnel_number" Then ic = j
        If Trim$(hl(j)) = "client_time_local" Then il = j
    Next j
    If ic < 0 Or il < 0 Then Exit Function
    Set dic = CreateObject("Scripting.Dictionary")
    dMin = DateSerial(2100, 1, 1): dMax = DateSerial(1990, 1, 1)
    For i = 1 To UBound(riadky)
        If Left$(riadky(i), 1) <> "#" And Len(Trim$(riadky(i))) > 0 Then
            nP = RozdelRiadok(riadky(i), pole)
            If nP > ic And nP > il Then
                If Not dic.Exists(Trim$(pole(ic))) Then
                    dic(Trim$(pole(ic))) = 1
                    res = res & Trim$(pole(ic)) & vbCrLf
                End If
                If ParsujLokalny(Trim$(pole(il)), d) Then
                    If DateValue(d) < dMin Then dMin = DateValue(d)
                    If DateValue(d) > dMax Then dMax = DateValue(d)
                End If
            End If
        End If
    Next i
    ZoznamOsobnychCiselCSV = res
End Function

Public Function SamoTestTerminalu(Optional ByVal strCSV As String = "") As String
    On Error GoTo Chyba
    Dim rep As String, db As DAO.Database, okVsetko As Boolean, mapa As Object
    Dim v As Variant, dMin As Date, dMax As Date, strZoznam As String, sz As String
    Dim kodDic As Object, strCestaRep As String, odp As VbMsgBoxResult
    Dim lZ As Long, lKK As Long

    Set db = CurrentDb
    okVsetko = True
    Pis rep, "SAMOČINNÝ TEST TERMINÁLU  (mod_19_TerminalImport 1.1.0)"
    Pis rep, "Databáza: " & CurrentProject.FullName
    Pis rep, "Čas testu: " & Format$(Now, "yyyy\-mm\-dd hh:nn:ss")
    Pis rep, ""
    Pis rep, "1. SHA-256 na známych vektoroch"
    If Not VektorSha(rep, "abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad") Then okVsetko = False
    If Not VektorSha(rep, "", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855") Then okVsetko = False
    If Not VektorSha(rep, "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq", "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1") Then okVsetko = False
    If Not VektorSha(rep, String$(200, "a"), "c2a908d98f5df987ade41b5fce213067efbcc21ef2240212a41e54b5e7c28ae5") Then okVsetko = False

    Pis rep, ""
    Pis rep, "2. Mapovanie kódov terminála na prerušenia Accessu"
    Call ZabezpecTabulky(db)
    Set mapa = NacitajMapuKodov(db)
    Set kodDic = CreateObject("Scripting.Dictionary")
    For Each v In Array("WORK", "DOCTOR", "TRIP", "FAMILY", "LEAVE", "SICK", "PRIV")
        If Not mapa.Exists(CStr(v)) Then
            Pis rep, "  " & CStr(v) & ": CHÝBA v TerminalMapaKodov"
            okVsetko = False
        Else
            lZ = KodRazeniaPre(CLng(mapa(CStr(v))), "Z", kodDic)
            lKK = KodRazeniaPre(CLng(mapa(CStr(v))), "K", kodDic)
            Pis rep, "  " & CStr(v) & " -> prerušenie č. " & mapa(CStr(v)) & "  kód Z " & lZ & "  kód K " & lKK & IIf(lZ = 0 Or lKK = 0, "   CHYBA: v KodyRazeni chýba kód", "")
            If lZ = 0 Or lKK = 0 Then okVsetko = False
        End If
    Next v
    Pis rep, "  WORK/OUT medzi príchodmi = " & mod_00_Common.GetNastavenie("TerminalOdchodBezDovodu", "OBED") & ", číslo obeda " & mod_00_Common.GetNastavenie("TerminalObedCislo", "7")
    If DCount("*", "KodyRazeni") = 0 Then
        Pis rep, "  CHYBA: číselník kódov razenia (KodyRazeni) je prázdny - najprv spustite predvolenú konfiguráciu prerušení (karta Prerušenia)."
        okVsetko = False
    Else
        Pis rep, "  Kódov razenia v číselníku: " & DCount("*", "KodyRazeni")
    End If

    Pis rep, ""
    Pis rep, "3. Testovací súbor z terminála"
    If Len(strCSV) = 0 Then strCSV = CurrentProject.Path & "\terminal_test_scenare.csv"
    If Len(Dir(strCSV)) = 0 Then
        With Application.FileDialog(3)
            .Title = "Vyberte testovací súbor z terminála (terminal_test_scenare.csv)"
            .AllowMultiSelect = False
            .Filters.Clear
            .Filters.Add "CSV", "*.csv"
            If .Show = -1 Then strCSV = .SelectedItems(1) Else strCSV = ""
        End With
    End If
    If Len(strCSV) = 0 Then
        Pis rep, "  Testovací súbor nevybraný - test sa končí po bode 2."
    Else
        Pis rep, ImportujSubor(strCSV, True, True)
        strZoznam = ZoznamOsobnychCiselCSV(strCSV, dMin, dMax)
        Pis rep, ""
        Pis rep, "4. Ostrý import a výpočet (len testovacie osobné čísla 90000xx)"
        If InStr(strZoznam, "90000") = 0 Then
            Pis rep, "  Súbor neobsahuje testovacie osobné čísla 90000xx - ostrý import sa nerobí."
        Else
            odp = MsgBox("Dry-run je hotový. Spustiť OSTRÝ import testovacích razení (osobné čísla 90000xx), prepočítať mesiac a uložiť výsledky?" & vbCrLf & vbCrLf & _
                         "Odporúčame testovaciu KÓPIU databázy. Údaje sa dajú odstrániť funkciou OdstranTestoveData.", vbQuestion + vbYesNo, "Samočinný test terminála")
            If odp = vbYes Then
                If TestoveDataExistuju(db) Then
                    If MsgBox("V databáze sú už testovacie údaje 90000xx z predošlého testu. Odstrániť ich pred novým importom?" & vbCrLf & vbCrLf & _
                              "Odporúčame Áno: inak by sa razenia z iného súboru (iné ID razení) pridali k starým a saldá by sa zdvojili.", _
                              vbQuestion + vbYesNo, "Samočinný test terminála") = vbYes Then
                        Pis rep, "  Odstránenie starých testovacích údajov:" & vbCrLf & Replace(OdstranBezOtazky(db), vbCrLf, " | ")
                    Else
                        Pis rep, "  Staré testovacie údaje ostali - výsledky môžu byť zdvojené."
                    End If
                End If
                ' testovací zamestnanci
                For Each v In Split(strZoznam, vbCrLf)
                    If Len(CStr(v)) > 0 Then
                        If Left$(CStr(v), 5) = "90000" Then sz = sz & CStr(v) & vbCrLf
                    End If
                Next v
                Pis rep, "  Zamestnanci: " & Replace(mod_11_ImportZamestnancov.ImportZamestnancovZTextu(sz, True, "TEST"), vbCrLf, " | ")
                Pis rep, ImportujSubor(strCSV, False, True)
                Call PrepocitajAExportuj(rep, db, strZoznam, dMin, dMax)
            Else
                Pis rep, "  Ostrý import preskočený."
            End If
        End If
    End If

    Pis rep, ""
    Pis rep, "VÝSLEDOK: " & IIf(okVsetko, "kontroly 1 a 2 prešli", "ASPOŇ JEDNA KONTROLA ZLYHALA - pozri vyššie")
    strCestaRep = CurrentProject.Path & "\terminal_test_report.txt"
    Call mod_00_Common.UlozUTF8Sustor(strCestaRep, rep)
    SamoTestTerminalu = rep & vbCrLf & "Report uložený: " & strCestaRep
    Exit Function
Chyba:
    rep = rep & "CHYBA testu: " & Err.Number & " " & Err.Description
    On Error Resume Next
    Call mod_00_Common.UlozUTF8Sustor(CurrentProject.Path & "\terminal_test_report.txt", rep)
    SamoTestTerminalu = rep
End Function

' Prepočíta mesiace zamestnancov zo zoznamu a uloží denné výsledky do terminal_test_access_vysledky.csv
Private Sub PrepocitajAExportuj(ByRef rep As String, ByRef db As DAO.Database, ByVal strZoznam As String, ByVal dMin As Date, ByVal dMax As Date)
    Dim v As Variant, strOc As String, y As Long, m As Long, ym As Long, ymOd As Long, ymDo As Long
    Dim rs As DAO.Recordset, out As String, dicAn As Object, dicIv As Object, k As String
    Dim dOd As Date, dDo As Date, nR As Long, oscDic As Object

    Set oscDic = CreateObject("Scripting.Dictionary")
    out = "osobne_cislo;datum;typ_dna;fond_min;odpracovane_min;saldo_min;intervaly;anomalie" & vbCrLf
    ymOd = Year(dMin) * 12 + Month(dMin) - 1
    ymDo = Year(dMax) * 12 + Month(dMax) - 1
    For Each v In Split(strZoznam, vbCrLf)
        If Len(CStr(v)) > 0 Then
            strOc = NajdiOsobneCislo(CStr(v), oscDic)
            For ym = ymOd To ymDo
                y = ym \ 12: m = (ym Mod 12) + 1
                Call modMesaatnaDochadzka.PrepocitajMesiac(db, strOc, CInt(y), CInt(m), False)
                dOd = DateSerial(y, m, 1): dDo = DateSerial(y, m + 1, 1)
                Set dicAn = CreateObject("Scripting.Dictionary")
                Set dicIv = CreateObject("Scripting.Dictionary")
                If mod_00_Common.TabulkaExistujeDB(db, "DochadzkaAnomalie") Then
                    Set rs = db.OpenRecordset("SELECT Datum, TypAnomalie FROM DochadzkaAnomalie WHERE OsobneCislo = " & mod_00_Common.SqlText(strOc) & _
                                              " AND Rok = " & y & " AND Mesiac = " & m & " ORDER BY Datum;", dbOpenSnapshot)
                    Do While Not rs.EOF
                        k = Format$(DateValue(CDate(rs!Datum)), "yyyy\-mm\-dd")
                        dicAn(k) = dicAn(k) & IIf(Len(dicAn(k)) > 0, ",", "") & Nz(rs!TypAnomalie, "")
                        rs.MoveNext
                    Loop
                    rs.Close
                End If
                Set rs = db.OpenRecordset("SELECT Datum, CisloPreruseni, TrvanieMin FROM DochadzkaIntervaly WHERE OsobneCislo = " & mod_00_Common.SqlText(strOc) & _
                                          " AND Datum >= " & mod_00_Common.SqlDatum(dOd) & " AND Datum < " & mod_00_Common.SqlDatum(dDo) & " ORDER BY Datum, Poradie;", dbOpenSnapshot)
                Do While Not rs.EOF
                    k = Format$(DateValue(CDate(rs!Datum)), "yyyy\-mm\-dd")
                    dicIv(k) = dicIv(k) & IIf(Len(dicIv(k)) > 0, ",", "") & Nz(rs!CisloPreruseni, 0) & ":" & Nz(rs!TrvanieMin, 0)
                    rs.MoveNext
                Loop
                rs.Close
                Set rs = db.OpenRecordset("SELECT Datum, TypDna, DennyFondMin, OdpracovaneMin, SaldoMin FROM DochadzkaDni WHERE OsobneCislo = " & mod_00_Common.SqlText(strOc) & _
                                          " AND Datum >= " & mod_00_Common.SqlDatum(dOd) & " AND Datum < " & mod_00_Common.SqlDatum(dDo) & " ORDER BY Datum;", dbOpenSnapshot)
                Do While Not rs.EOF
                    k = Format$(DateValue(CDate(rs!Datum)), "yyyy\-mm\-dd")
                    out = out & strOc & ";" & k & ";" & Nz(rs!TypDna, "") & ";" & Nz(rs!DennyFondMin, 0) & ";" & Nz(rs!OdpracovaneMin, 0) & ";" & Nz(rs!SaldoMin, 0) & ";" & _
                          IIf(dicIv.Exists(k), dicIv(k), "") & ";" & IIf(dicAn.Exists(k), dicAn(k), "") & vbCrLf
                    nR = nR + 1
                    rs.MoveNext
                Loop
                rs.Close
            Next ym
        End If
    Next v
    Call mod_00_Common.UlozUTF8Sustor(CurrentProject.Path & "\terminal_test_access_vysledky.csv", out)
    Pis rep, "  Výsledky dní (" & nR & " riadkov) uložené: " & CurrentProject.Path & "\terminal_test_access_vysledky.csv"
End Sub

' Zmaže údaje testovacích zamestnancov 9000001 až 9000099 (iba tento rozsah!). Vráti textový report.
Public Function OdstranTestoveData() As String
    On Error GoTo Chyba
    If MsgBox("Zmazať všetky údaje testovacích zamestnancov 9000001 až 9000099 (razenia, výpočty, zamestnanci, fronta terminála)?" & vbCrLf & _
              "Ďalší zamestnanci sa nedotknú.", vbQuestion + vbYesNo, "Odstrániť testovacie údaje") <> vbYes Then
        OdstranTestoveData = "Zrušené."
        Exit Function
    End If
    OdstranTestoveData = "Odstránené riadky:" & vbCrLf & OdstranBezOtazky(CurrentDb)
    Exit Function
Chyba:
    OdstranTestoveData = "CHYBA: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.OdstranTestoveData", "ERROR", Err.Description)
End Function

' True, ak sú v databáze údaje testovacích zamestnancov 90000xx.
Private Function TestoveDataExistuju(ByRef db As DAO.Database) As Boolean
    Dim v As Variant
    On Error Resume Next
    For Each v In Array("TerminalInbox", "DochadzkaImport", "Zamestnanci")
        If mod_00_Common.TabulkaExistujeDB(db, CStr(v)) Then
            If mod_00_Common.PoleExistujeDB(db, CStr(v), "OsobneCislo") Then
                If DCount("*", CStr(v), "OsobneCislo LIKE '90000??'") > 0 Then
                    TestoveDataExistuju = True
                    Exit Function
                End If
            End If
        End If
        Err.Clear
    Next v
End Function

' Zmaže údaje testovacích zamestnancov 90000xx bez otázky. Ak po zmazaní nezostanú vo fronte terminála žiadne razenia,
' vynuluje sa aj zapamätaná organizácia a posledné punch_id, aby sa dal import z inej organizácie spustiť znova.
Private Function OdstranBezOtazky(ByRef db As DAO.Database) As String
    Dim v As Variant, rep As String, n As Long, bZostali As Boolean
    On Error GoTo Chyba
    For Each v In Array("DochadzkaImport", "DochadzkaDni", "DochadzkaIntervaly", "DochadzkaMesiacSumar", "DochadzkaAnomalie", "DochadzkaAutoOpravy", "TerminalInbox", "TerminalZneplatnenia", "ZamestnanciFondy", "NadcasPrikazy", "NadcasDni", "NadcasMesiac", "NadcasVykaz", "NVVklady", "NVPreplatenia", "NVMesiac", "NVPohyby", "Zamestnanci")
        If mod_00_Common.TabulkaExistujeDB(db, CStr(v)) Then
            If mod_00_Common.PoleExistujeDB(db, CStr(v), "OsobneCislo") Then
                db.Execute "DELETE FROM " & CStr(v) & " WHERE OsobneCislo LIKE '90000??'", dbFailOnError
                n = db.RecordsAffected
                rep = rep & CStr(v) & ": " & n & vbCrLf
            End If
        End If
    Next v
    If mod_00_Common.TabulkaExistujeDB(db, "TerminalInbox") Then bZostali = (DCount("*", "TerminalInbox") > 0)
    If Not bZostali Then
        db.Execute "DELETE FROM NastaveniaSystemu WHERE Kluc IN ('TerminalOrganizationId', 'TerminalPoslednePunchId')", dbFailOnError
        rep = rep & "Zapamätaná organizácia a posledné punch_id terminála vynulované (fronta je prázdna)." & vbCrLf
    End If
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.OdstranTestoveData", "INFO", "Testovacie údaje 90000xx odstránené.")
    OdstranBezOtazky = rep
    Exit Function
Chyba:
    OdstranBezOtazky = rep & "CHYBA: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_19_TerminalImport.OdstranTestoveData", "ERROR", Err.Description)
End Function
