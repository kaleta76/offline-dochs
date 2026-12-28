Attribute VB_Name = "mod_24_Nadcas"
'@Verzia 1.1.2
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_24_Nadcas
' POPIS: Nariadený nadčas a príplatky: príkazy (číslo spisu, dôvod, obdobie), výpočet nadčasu dňa, mesačné vyrovnanie fondu,
'        náhradné voľno a riadky mesačného výkazu.
' PRAVIDLÁ:
'   - Zamestnanec označí nadčas razením prerušenia č. 3 (104/105). Bez platného príkazu na daný deň je to bežná práca (aj okno práce).
'   - S príkazom sa označený čas neorezáva oknom. Najprv sa plní denný fond, nadčas je len to, čo ho za deň presiahne:
'       nadčas = min(označený čas, všetok započítaný čas dňa po obede - denný fond).
'     Fond dopĺňa začiatok označeného času, nadčasom je jeho koniec. Uznaný nadčas sa z bežného salda vyníma.
'   - Chýbajúci fond mesiaca (záporné bežné saldo) sa vyrovná z nadčasu: najprv z pracovných dní, potom zo sobôt a nedieľ;
'     HR môže určiť, koľko sa vezme zo sobôt a nedieľ.
'   - Hodiny sa zaokrúhlia až za mesiac, v každom stĺpci zvlášť. HR zadá, koľko hodín bude náhradné voľno (0 = všetko preplatiť);
'     berie sa najprv z nadčasu v pracovný deň. Voľno je vždy hodina za hodinu.
'   - Voľno za prácu vo sviatok volí HR zvlášť: tieto hodiny sa odpočítajú z príplatku za sviatok. Nadčas vo sviatok má teda dve
'     nezávislé voľby. Príplatky za noc, sobotu a nedeľu ostávajú aj pri voľne.
'   - Príplatok za sviatok patrí za celú nariadenú prácu dňa, ktorý má v okne Sviatky príplatok, aj keď deň nie je voľný a nadčas nevznikol.
'   - Nadčas cez polnoc sa rozdelí o 24:00, ak je na deň začiatku platný príkaz a prvé razenie ďalšieho dňa je odchod.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - ZabezpecTabulky(db)                      : Vytvorí tabuľky NadcasPrikazy, NadcasDni, NadcasMesiac, NadcasNastavenia, NadcasVykaz.
' - NcNastavenie / UlozNcNastavenie / ZoznamNastaveni : Nastavenia nadčasov (uložené sú len hodnoty zmenené HR).
' - PrikazyMesiaca(...) / NastavDen(...)     : Príkazy zamestnanca po dňoch a ich odovzdanie jadru výpočtu (mod_08).
' - SpojPolnoc(...)                          : Rozdelí nariadený nadčas cez polnoc na dva dni.
' - RozdelDen(...)                           : Nadčas a príplatky jedného dňa (čistý výpočet).
' - ZapisDen(...)                            : Uloží úseky dňa do NadcasDni.
' - VyrovnajMesiac(...) / CeleHodiny(...)    : Mesačné vyrovnanie (čistý výpočet).
' - PrepocitajMesiacNadcasu(...)             : Vyrovnanie mesiaca zamestnanca z uložených dní do NadcasMesiac.
' - UlozVyrovnanie(...)                      : Voľby HR (odpočet zo sobôt a nedieľ, hodiny náhradného voľna).
' - UlozPrikaz(...) / ZrusPrikaz(...)        : Príkazy na nadčas (nemažú sa, len sa zrušia).
' - Upozornenia(...) / ChybaPredUzavretim(...) : Kontroly pred uzávierkou.
' - NadcasNaFond(...) / NcHM(...) / NcSpolu(...) / NcNaPreplatenie(...) : Hodnoty pre zostavy a editor.
' - NaplnVykaz(...)                          : Pripraví riadky mesačného výkazu.
'===============================================================================

Public Const CISLO_NADCAS As Long = 3
Public Const DRUH_BEZ_NADCASU As Long = 0    ' len príplatok za sviatok v bežnom čase
Public Const DRUH_PRAC_DEN As Long = 1
Public Const DRUH_SOB_NED As Long = 2

Public Type TPrikazDna
    ID As Long               ' 0 = na tento deň nie je platný príkaz
    Obed As Boolean          ' odpočítať prestávku vo voľný deň a vo sviatok
End Type

Public Type TNadcasUsek
    Druh As Long
    Zac As Long
    Kon As Long
    Minuty As Long           ' minúty nadčasu (pri DRUH_BEZ_NADCASU 0)
    Noc As Long
    SobNed As Long
    Sviatok As Long
End Type

Public Type TVyrovnanie
    Chyba As Long            ' chýbajúci fond mesiaca
    Fond1 As Long            ' vzaté z nadčasu v pracovný deň
    Fond2 As Long            ' vzaté z nadčasu v sobotu a nedeľu
    Cele1 As Long            ' celé hodiny po odpočte
    Cele2 As Long
    NV1 As Long              ' z toho náhradné voľno
    NV2 As Long
End Type

Private Const TBL_PRIKAZY As String = "NadcasPrikazy"
Private Const TBL_DNI As String = "NadcasDni"
Private Const TBL_MESIAC As String = "NadcasMesiac"
Private Const TBL_NAST As String = "NadcasNastavenia"
Private Const TBL_VYKAZ As String = "NadcasVykaz"

'===============================================================================
' TABUĽKY A NASTAVENIA
'===============================================================================

Public Sub ZabezpecTabulky(ByRef db As DAO.Database)
    On Error GoTo Chyba
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_PRIKAZY) Then
        db.Execute "CREATE TABLE " & TBL_PRIKAZY & " (ID AUTOINCREMENT PRIMARY KEY, OsobneCislo TEXT(20), DatumOd DATETIME, DatumDo DATETIME, " & _
                   "CisloSpisu TEXT(60), Dovod TEXT(150), Prestavka LONG, Zruseny YESNO, Vytvoril TEXT(50), VytvoreneDna DATETIME, " & _
                   "Zmenil TEXT(50), ZmeneneDna DATETIME)", dbFailOnError
        db.Execute "CREATE INDEX idxNP_OC ON " & TBL_PRIKAZY & " (OsobneCislo, DatumOd)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_DNI) Then
        db.Execute "CREATE TABLE " & TBL_DNI & " (ID AUTOINCREMENT PRIMARY KEY, OsobneCislo TEXT(20), Datum DATETIME, Poradie LONG, Druh LONG, " & _
                   "ZaciatokMin LONG, KoniecMin LONG, Minuty LONG, NocMin LONG, SobNedMin LONG, SviatokMin LONG, NocText TEXT(40), PrikazID LONG)", dbFailOnError
        db.Execute "CREATE INDEX idxND_OC ON " & TBL_DNI & " (OsobneCislo, Datum)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_MESIAC) Then
        db.Execute "CREATE TABLE " & TBL_MESIAC & " (ID AUTOINCREMENT PRIMARY KEY, OsobneCislo TEXT(20), Rok LONG, Mesiac LONG, SaldoMin LONG, " & _
                   "ChybaFondMin LONG, Nadcas1Min LONG, Nadcas2Min LONG, Fond1Min LONG, Fond2Min LONG, RucneFond2 LONG, NVHodiny LONG, " & _
                   "NV1Hod LONG, NV2Hod LONG, Preplatit1Hod LONG, Preplatit2Hod LONG, NocSpolu LONG, SobNedSpolu LONG, SviatokSpolu LONG, " & _
                   "NocMin LONG, SobNedMin LONG, SviatokMin LONG, NocHod LONG, SobNedHod LONG, SviatokHod LONG, NVSviatokHodiny LONG, NVSviatokHod LONG, Zmenil TEXT(50), ZmeneneDna DATETIME)", dbFailOnError
        db.Execute "CREATE UNIQUE INDEX idxNM_OC_RM ON " & TBL_MESIAC & " (OsobneCislo, Rok, Mesiac)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_NAST) Then
        db.Execute "CREATE TABLE " & TBL_NAST & " (Kluc TEXT(40) PRIMARY KEY, Hodnota LONGTEXT, Zmenil TEXT(50), ZmeneneDna DATETIME)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_VYKAZ) Then
        db.Execute "CREATE TABLE " & TBL_VYKAZ & " (ID AUTOINCREMENT PRIMARY KEY, OsobneCislo TEXT(20), Rok LONG, Mesiac LONG, Datum DATETIME, DenText TEXT(20), " & _
                   "Cas1 TEXT(100), Hod1 TEXT(10), Cas2 TEXT(100), Hod2 TEXT(10), CasNoc TEXT(100), HodNoc TEXT(10), CasSobNed TEXT(100), HodSobNed TEXT(10), " & _
                   "CasSviatok TEXT(100), HodSviatok TEXT(10), Dovod TEXT(255))", dbFailOnError
    End If
    db.TableDefs.Refresh
    Exit Sub
Chyba:
    Call mod_00_Common.ZapisLog("mod_24_Nadcas.ZabezpecTabulky", "ERROR", Err.Description)
End Sub

' Kluc|Názov|Predvolená hodnota. Údaje zamestnávateľa (útvar, texty strany 2) sú predvolene prázdne a zadáva ich HR.
Public Function ZoznamNastaveni() As Variant
    ZoznamNastaveni = Array( _
        "NocOd|Noc od (HH:MM)|22:00", "NocDo|Noc do (HH:MM)|06:00", _
        "Prestavka|Prestávka cez víkend a sviatok sa odpočítava (0 = nie, 1 = áno)|0", "Zaokruhlenie|Celé hodiny za mesiac (0 = začatá sa neráta, 1 = začatá sa ráta, 2 = od polovice)|0", _
        "PriplatkyZaFond|Príplatky aj za nadčas použitý na chýbajúci fond (0 = nie, 1 = áno)|1", "VsetkyDni|Výkaz vypíše každý deň mesiaca (0 = len dni s údajmi, 1 = všetky)|0", _
        "KontoOd|Konto voľna od mesiaca (M.RRRR, prázdne = konto sa nevedie)|", _
        "Utvar|Názov útvaru v hlavičke|", "Nadpis|Nadpis výkazu|Výkaz nadčasov a príplatkov", _
        "Sadzba1|Sadzba: nadčas v pracovný deň (%)|30", "Sadzba2|Sadzba: nadčas sobota, nedeľa (%)|60", _
        "SadzbaNoc|Sadzba: príplatok za noc (%)|25", "SadzbaSobNed|Sadzba: príplatok za sobotu a nedeľu (%)|30", _
        "SadzbaSviatok|Sadzba: príplatok za sviatok (%)|100", "Stlpec1|Názov stĺpca: nadčas v pracovný deň|Nadčas pracovný deň", _
        "Stlpec2|Názov stĺpca: nadčas sobota, nedeľa|Nadčas sobota, nedeľa", "StlpecPoh1|Názov stĺpca: pohotovosť 1|Pohotovosť v mieste", _
        "StlpecPoh2|Názov stĺpca: pohotovosť 2|Pohotovosť mimo miesta", "StlpecPoh3|Názov stĺpca: pohotovosť 3|Pohotovosť s mobilom", _
        "StlpecNoc|Názov stĺpca: noc|Príplatok noc", "StlpecSobNed|Názov stĺpca: sobota, nedeľa|Príplatok sobota, nedeľa", _
        "StlpecSviatok|Názov stĺpca: sviatok|Príplatok sviatok", "Podpis1|Podpis 1|Spracoval", _
        "Podpis2|Podpis 2|Kontroloval", "Podpis3|Podpis 3|Schválil", _
        "Strana2Nadpis|Strana 2: nadpis|Základná finančná kontrola", "Strana2Text|Strana 2: text|", _
        "Strana2Polia|Strana 2: rozpočtové polia a podpisy (každý riadok jedno pole)|")
End Function

Private Function PredvolenaHodnota(ByVal strKluc As String) As String
    Dim v As Variant, a() As String
    For Each v In ZoznamNastaveni()
        a = Split(CStr(v), "|")
        If a(0) = strKluc Then PredvolenaHodnota = a(2): Exit Function
    Next v
End Function

Public Function NcNastavenie(ByVal strKluc As String) As String
    Dim rs As DAO.Recordset
    NcNastavenie = PredvolenaHodnota(strKluc)
    On Error GoTo Koniec
    Set rs = CurrentDb.OpenRecordset("SELECT Hodnota FROM " & TBL_NAST & " WHERE Kluc = " & mod_00_Common.SqlText(strKluc) & ";", dbOpenSnapshot)
    If Not rs.EOF Then NcNastavenie = CStr(Nz(rs!Hodnota, ""))
    rs.Close
Koniec:
End Function

Private Function ChybaNastavenia(ByVal strKluc As String, ByVal strHodnota As String) As String
    Select Case strKluc
        Case "NocOd", "NocDo"
            If CitajHM(strHodnota) < 0 Or CitajHM(strHodnota) >= 1440 Then ChybaNastavenia = "Zadajte čas v tvare HH:MM."
        Case "Prestavka", "PriplatkyZaFond", "VsetkyDni"
            If strHodnota <> "0" And strHodnota <> "1" Then ChybaNastavenia = "Zadajte 0 alebo 1."
        Case "Zaokruhlenie"
            If strHodnota <> "0" And strHodnota <> "1" And strHodnota <> "2" Then ChybaNastavenia = "Zadajte 0, 1 alebo 2."
        Case "Sadzba1", "Sadzba2", "SadzbaNoc", "SadzbaSobNed", "SadzbaSviatok"
            If Not IsNumeric(strHodnota) Then ChybaNastavenia = "Zadajte číslo (percentá)."
        Case "KontoOd"
            ChybaNastavenia = mod_26_KontoVolna.ChybaZaciatku(strHodnota)
        Case "Strana2Text", "Strana2Polia"
            If Len(strHodnota) > 2000 Then ChybaNastavenia = "Text môže mať najviac 2000 znakov."
        Case Else
            If Len(strHodnota) > 150 Then ChybaNastavenia = "Text môže mať najviac 150 znakov."
    End Select
End Function

' Uloží nastavenie; hodnota zhodná s predvolenou sa neukladá. Vráti chybovú správu, prázdna = OK.
Public Function UlozNcNastavenie(ByVal strKluc As String, ByVal strHodnota As String) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, strE As String
    If strKluc = "KontoOd" Then strHodnota = Trim$(strHodnota)
    strE = ChybaNastavenia(strKluc, Trim$(strHodnota))
    If Len(strE) > 0 Then UlozNcNastavenie = strE: Exit Function
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    If strHodnota = PredvolenaHodnota(strKluc) Then
        db.Execute "DELETE FROM " & TBL_NAST & " WHERE Kluc = " & mod_00_Common.SqlText(strKluc) & ";", dbFailOnError
        If strKluc = "KontoOd" Then Call mod_26_KontoVolna.PoZmeneZaciatku
        Exit Function
    End If
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_NAST & " WHERE Kluc = " & mod_00_Common.SqlText(strKluc) & ";", dbOpenDynaset)
    If rs.EOF Then
        rs.AddNew
        rs!Kluc = strKluc
    Else
        rs.Edit
    End If
    If Len(strHodnota) > 0 Then rs!Hodnota = strHodnota Else rs!Hodnota = Null
    rs!Zmenil = mod_00_Common.Uzivatel()
    rs!ZmeneneDna = Now
    rs.Update
    rs.Close
    If strKluc = "KontoOd" Then Call mod_26_KontoVolna.PoZmeneZaciatku
    Exit Function
Chyba:
    UlozNcNastavenie = "Nastavenie sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_24_Nadcas.UlozNcNastavenie", "ERROR", Err.Description)
End Function

'===============================================================================
' ČISTÝ VÝPOČET (bez databázy)
'===============================================================================

' "H:MM" alebo "H" na minúty; -1 = neplatný text.
Public Function CitajHM(ByVal strText As String) As Long
    Dim a() As String
    CitajHM = -1
    strText = Trim$(strText)
    If Len(strText) = 0 Then Exit Function
    a = Split(strText, ":")
    If UBound(a) > 1 Then Exit Function
    If Not IsNumeric(a(0)) Then Exit Function
    If InStr(a(0), ",") > 0 Or InStr(a(0), ".") > 0 Or InStr(a(0), "-") > 0 Then Exit Function
    If UBound(a) = 1 Then
        If Not IsNumeric(a(1)) Or Len(a(1)) <> 2 Then Exit Function
        If CLng(a(1)) < 0 Or CLng(a(1)) > 59 Then Exit Function
        CitajHM = CLng(a(0)) * 60 + CLng(a(1))
    Else
        CitajHM = CLng(a(0)) * 60
    End If
End Function

Private Function Prekryv(ByVal a1 As Long, ByVal a2 As Long, ByVal b1 As Long, ByVal b2 As Long) As Long
    Dim z As Long, k As Long
    z = IIf(a1 > b1, a1, b1)
    k = IIf(a2 < b2, a2, b2)
    If k > z Then Prekryv = k - z
End Function

Private Function NocneMinuty(ByVal lZ As Long, ByVal lK As Long, ByVal lNocOd As Long, ByVal lNocDo As Long) As Long
    If lNocOd > lNocDo Then
        NocneMinuty = Prekryv(lZ, lK, 0, lNocDo) + Prekryv(lZ, lK, lNocOd, 1440)
    Else
        NocneMinuty = Prekryv(lZ, lK, lNocOd, lNocDo)
    End If
End Function

Private Sub PridajUsek(ByRef us() As TNadcasUsek, ByRef nUs As Long, ByVal lDruh As Long, ByVal lZ As Long, ByVal lK As Long)
    If lK <= lZ Then Exit Sub
    nUs = nUs + 1
    If nUs > UBound(us) Then ReDim Preserve us(1 To nUs + 8)
    us(nUs).Druh = lDruh
    us(nUs).Zac = lZ
    us(nUs).Kon = lK
    us(nUs).Minuty = 0
    us(nUs).Noc = 0
    us(nUs).SobNed = 0
    us(nUs).Sviatok = 0
End Sub

'-------------------------------------------------------------------------------
' Nadčas a príplatky jedného dňa. r = intervaly dňa zoradené podľa času, lSpolu = všetok započítaný čas dňa po obede.
' bPrikaz = príkaz platí v tento deň, bPredosly = príkaz platil deň predtým (nadčas pokračujúci od 0:00).
' bObed = prestávka sa z práce vo sviatok odpočíta (vo voľný deň ju už odpočítal SumarDna).
' Vráti úseky us(1..nUs), lOznacene = čas označený ako nadčas, lNadcas = uznaný nadčas.
'-------------------------------------------------------------------------------
Public Sub RozdelDen(ByRef r As TVysledokDna, ByVal lFond As Long, ByVal lSpolu As Long, ByVal bPrikaz As Boolean, ByVal bPredosly As Boolean, _
                     ByVal bObed As Boolean, ByVal lDenTyzdna As Long, ByVal bSviatok As Boolean, ByVal lNocOd As Long, ByVal lNocDo As Long, _
                     ByVal lOknoOd As Long, ByVal lOknoDo As Long, ByVal lObedMin As Long, ByVal lObedLimit As Long, _
                     ByRef us() As TNadcasUsek, ByRef nUs As Long, ByRef lOznacene As Long, ByRef lNadcas As Long)
    Dim i As Long, lNar As Long, lZvysok As Long, lZ As Long, lK As Long, lDruh As Long, lKrat As Long, iMax As Long
    Dim bRazObed As Boolean, lBezne As Long
    ReDim us(1 To 8)
    nUs = 0: lOznacene = 0: lNadcas = 0
    For i = 1 To r.nIv
        If r.Iv(i).Cislo = 7 Then bRazObed = True
        If r.Iv(i).Cislo = CISLO_NADCAS And r.Iv(i).Kon > r.Iv(i).Zac Then
            lOznacene = lOznacene + r.Iv(i).Kon - r.Iv(i).Zac
            If bPrikaz Or (bPredosly And r.Iv(i).Zac = 0) Then lNar = lNar + r.Iv(i).Kon - r.Iv(i).Zac
        End If
    Next i
    If Not bPrikaz And Not bPredosly Then Exit Sub

    lNadcas = lSpolu - lFond
    If lNadcas < 0 Then lNadcas = 0
    If lNadcas > lNar Then lNadcas = lNar
    lDruh = IIf(lDenTyzdna >= 6, DRUH_SOB_NED, DRUH_PRAC_DEN)
    lKrat = lNar - lNadcas          ' pracovný deň: doplnilo fond; voľný deň: odpočítaná prestávka

    lZvysok = IIf(lFond > 0, lKrat, 0)
    For i = 1 To r.nIv
        lZ = r.Iv(i).Zac: lK = r.Iv(i).Kon
        If r.Iv(i).Cislo = CISLO_NADCAS And lK > lZ And (bPrikaz Or (bPredosly And lZ = 0)) And lNadcas > 0 Then
            If lZvysok >= lK - lZ Then
                lZvysok = lZvysok - (lK - lZ)
                If bSviatok And bPrikaz Then Call PridajUsek(us, nUs, DRUH_BEZ_NADCASU, lZ, lK)
            Else
                If lZvysok > 0 And bSviatok And bPrikaz Then Call PridajUsek(us, nUs, DRUH_BEZ_NADCASU, lZ, lZ + lZvysok)
                Call PridajUsek(us, nUs, lDruh, lZ + lZvysok, lK)
                us(nUs).Minuty = lK - lZ - lZvysok
                lZvysok = 0
            End If
        ElseIf r.Iv(i).Cislo = CISLO_NADCAS And lK > lZ And bPrikaz Then
            If bSviatok And lFond > 0 Then Call PridajUsek(us, nUs, DRUH_BEZ_NADCASU, lZ, lK)      ' celý označený čas doplnil fond
        ElseIf r.Iv(i).Cislo = 1 And bSviatok And bPrikaz And lFond > 0 Then
            If lZ < lOknoOd Then lZ = lOknoOd
            If lK > lOknoDo Then lK = lOknoDo
            Call PridajUsek(us, nUs, DRUH_BEZ_NADCASU, lZ, lK)
        End If
    Next i
    If nUs = 0 Then Exit Sub

    ' vo voľný deň sa odpočítaná prestávka uberie z najdlhšieho úseku (čas od - do ostáva)
    If lFond = 0 And lKrat > 0 Then
        iMax = 1
        For i = 2 To nUs
            If us(i).Minuty > us(iMax).Minuty Then iMax = i
        Next i
        us(iMax).Minuty = us(iMax).Minuty - lKrat
        If us(iMax).Minuty < 0 Then us(iMax).Minuty = 0
    End If
    For i = 1 To nUs
        If us(i).Druh <> DRUH_BEZ_NADCASU Then
            us(i).Noc = NocneMinuty(us(i).Zac, us(i).Kon, lNocOd, lNocDo)
            If us(i).Noc > us(i).Minuty Then us(i).Noc = us(i).Minuty
            If lDenTyzdna >= 6 Then us(i).SobNed = us(i).Minuty
            If bSviatok Then us(i).Sviatok = us(i).Minuty
        Else
            us(i).Sviatok = us(i).Kon - us(i).Zac
            lBezne = lBezne + us(i).Sviatok
        End If
    Next i
    ' práca vo sviatok, ktorý nie je voľný: prestávka sa odpočíta z príplatku len podľa nastavenia alebo príkazu
    If bObed And lFond > 0 And lBezne + lNadcas >= lObedLimit And Not bRazObed Then
        iMax = 0
        For i = 1 To nUs
            If us(i).Druh = DRUH_BEZ_NADCASU Then
                If iMax = 0 Then
                    iMax = i
                ElseIf us(i).Sviatok > us(iMax).Sviatok Then
                    iMax = i
                End If
            End If
        Next i
        If iMax > 0 Then
            us(iMax).Sviatok = us(iMax).Sviatok - lObedMin
            If us(iMax).Sviatok < 0 Then us(iMax).Sviatok = 0
        End If
    End If
End Sub

' lRezim: 0 = začatá hodina sa neráta, 1 = ráta sa, 2 = od polovice.
Public Function CeleHodiny(ByVal lMin As Long, ByVal lRezim As Long) As Long
    If lMin <= 0 Then Exit Function
    Select Case lRezim
        Case 1: CeleHodiny = (lMin + 59) \ 60
        Case 2: CeleHodiny = (lMin + 30) \ 60
        Case Else: CeleHodiny = lMin \ 60
    End Select
End Function

' Hodiny náhradného voľna, ktoré sa dajú použiť: zadané, najviac však celé hodiny mesiaca.
Public Function PouzitelneVolno(ByVal lZadane As Long, ByVal lCele As Long) As Long
    PouzitelneVolno = IIf(lZadane < lCele, lZadane, lCele)
    If PouzitelneVolno < 0 Then PouzitelneVolno = 0
End Function

'-------------------------------------------------------------------------------
' Vyrovnanie mesiaca. lRucne2 = koľko minút na fond vziať zo sobôt a nedieľ (-1 = automaticky: najprv z pracovných dní).
' lNV = hodiny náhradného voľna zadané HR. Hodnoty mimo možností sa orežú; upozorní na ne ChybaPredUzavretim.
'-------------------------------------------------------------------------------
Public Sub VyrovnajMesiac(ByVal lSaldo As Long, ByVal lN1 As Long, ByVal lN2 As Long, ByVal lRucne2 As Long, ByVal lNV As Long, _
                          ByVal lZaokr As Long, ByRef v As TVyrovnanie)
    Dim lPouzit As Long
    v.Chyba = IIf(lSaldo < 0, -lSaldo, 0)
    lPouzit = v.Chyba
    If lPouzit > lN1 + lN2 Then lPouzit = lN1 + lN2
    If lRucne2 >= 0 Then
        v.Fond2 = lRucne2
        If v.Fond2 > lN2 Then v.Fond2 = lN2
        If v.Fond2 > lPouzit Then v.Fond2 = lPouzit
        If lPouzit - v.Fond2 > lN1 Then v.Fond2 = lPouzit - lN1
        v.Fond1 = lPouzit - v.Fond2
    Else
        v.Fond1 = IIf(lPouzit < lN1, lPouzit, lN1)
        v.Fond2 = lPouzit - v.Fond1
    End If
    v.Cele1 = CeleHodiny(lN1 - v.Fond1, lZaokr)
    v.Cele2 = CeleHodiny(lN2 - v.Fond2, lZaokr)
    If lNV < 0 Then lNV = 0
    v.NV1 = IIf(lNV < v.Cele1, lNV, v.Cele1)
    v.NV2 = lNV - v.NV1
    If v.NV2 > v.Cele2 Then v.NV2 = v.Cele2
End Sub

'===============================================================================
' PRÍKAZY PO DŇOCH, POLNOC
'===============================================================================

' p(1..31) = dni mesiaca, p(0) = posledný deň predchádzajúceho mesiaca.
Public Sub PrikazyMesiaca(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long, ByRef p() As TPrikazDna)
    Dim rs As DAO.Recordset, d As Date, dOd As Date, dDo As Date, i As Long, bObed As Boolean
    ReDim p(0 To 31)
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_PRIKAZY) Then Exit Sub
    dOd = DateSerial(iRok, iMes, 0)
    dDo = DateSerial(iRok, iMes + 1, 0)
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_PRIKAZY & " WHERE OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Zruseny = False AND DatumOd <= " & _
                              mod_00_Common.SqlDatum(dDo) & " AND DatumDo >= " & mod_00_Common.SqlDatum(dOd) & " ORDER BY ID;", dbOpenSnapshot)
    If Not rs.EOF Then bObed = (NcNastavenie("Prestavka") = "1")
    Do While Not rs.EOF
        For i = 0 To Day(dDo)
            d = DateAdd("d", i, dOd)
            If p(i).ID = 0 And d >= CDate(rs!DatumOd) And d <= CDate(rs!DatumDo) Then
                p(i).ID = CLng(rs!ID)
                If IsNull(rs!Prestavka) Then p(i).Obed = bObed Else p(i).Obed = (CLng(rs!Prestavka) = 1)
            End If
        Next i
        rs.MoveNext
    Loop
    rs.Close
End Sub

Public Sub NastavDen(ByRef p() As TPrikazDna, ByVal lDen As Long)
    Call mod_08_UdalostiDna.NastavNadcasDna(p(lDen).ID <> 0, p(lDen - 1).ID <> 0, p(lDen).Obed)
End Sub

Private Function MaPrikaz(ByRef db As DAO.Database, ByVal strOC As String, ByVal d As Date) As Boolean
    Dim rs As DAO.Recordset
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_PRIKAZY) Then Exit Function
    Set rs = db.OpenRecordset("SELECT ID FROM " & TBL_PRIKAZY & " WHERE OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Zruseny = False AND DatumOd <= " & _
                              mod_00_Common.SqlDatum(d) & " AND DatumDo >= " & mod_00_Common.SqlDatum(d) & ";", dbOpenSnapshot)
    MaPrikaz = Not rs.EOF
    rs.Close
End Function

' Končí deň u(i0..i1) otvoreným nadčasom? (posledný začiatok č. 3, po ňom najviac príchod v tej istej minúte)
Public Function KonciNadcasom(ByRef u() As TUdalost, ByVal i0 As Long, ByVal i1 As Long) As Boolean
    Dim i As Long, z As Long
    For i = i0 To i1
        If u(i).Cislo = CISLO_NADCAS And u(i).Smer = "Z" Then z = i
    Next i
    If z = 0 Then Exit Function
    For i = z + 1 To i1
        If Not (u(i).Cas = u(z).Cas And u(i).Cislo = 1 And u(i).Smer = "Z") Then Exit Function
    Next i
    KonciNadcasom = True
End Function

' Uzavrie nadčas o 24:00 a otvorí ho ďalší deň od 0:00. f = index prvého razenia ďalšieho dňa, lPrid = počet pridaných udalostí na konci poľa.
Public Sub RozdelPolnoc(ByRef u() As TUdalost, ByVal n As Long, ByVal f As Long, ByVal dDen As Date, ByRef lPrid As Long)
    Dim k As Long
    If u(f).Cislo = 7 Then
        ' odchod v noci a neskorší príchod sa v dennom párovaní spojili do obeda: je to odchod z nadčasu a nový príchod
        u(f).Cislo = 1: u(f).Smer = "K"
        If f < n Then
            If u(f + 1).Datum = u(f).Datum And u(f + 1).Cislo = 7 And u(f + 1).Smer = "K" Then u(f + 1).Cislo = 1: u(f + 1).Smer = "Z"
        End If
    End If
    If u(f).Cas = 0 Then
        u(f).Datum = dDen
        u(f).Cas = 1440
        Exit Sub
    End If
    k = n + lPrid
    If k + 2 > UBound(u) Then ReDim Preserve u(1 To k + 16)
    u(k + 1).Datum = dDen: u(k + 1).Cas = 1440: u(k + 1).Smer = "K": u(k + 1).Cislo = CISLO_NADCAS: u(k + 1).Zdroj = 3: u(k + 1).ID = 0
    u(k + 2).Datum = DateAdd("d", 1, dDen): u(k + 2).Cas = 0: u(k + 2).Smer = "Z": u(k + 2).Cislo = CISLO_NADCAS: u(k + 2).Zdroj = 3: u(k + 2).ID = 0
    lPrid = lPrid + 2
End Sub

' Nariadený nadčas cez polnoc rozdelí na dva dni. Vráti nový počet udalostí (pole treba znova zoradiť).
Public Function SpojPolnoc(ByRef db As DAO.Database, ByVal strOC As String, ByRef u() As TUdalost, ByVal n As Long) As Long
    Dim i As Long, i1 As Long, f As Long, lPrid As Long, bKoniec As Boolean, dDen As Date
    i = 1
    Do While i <= n
        i1 = mod_08_UdalostiDna.HranicaDna(u, n, i)
        dDen = u(i).Datum
        If i1 < n Then
            f = i1 + 1
            If u(f).Datum = DateAdd("d", 1, dDen) Then
                bKoniec = (u(f).Smer = "K" And (u(f).Cislo = 1 Or u(f).Cislo = CISLO_NADCAS)) Or (u(f).Smer = "Z" And u(f).Cislo = 7)
                If bKoniec Then
                    If KonciNadcasom(u, i, i1) Then
                        If MaPrikaz(db, strOC, dDen) Then Call RozdelPolnoc(u, n, f, dDen, lPrid)
                    End If
                End If
            End If
        End If
        i = i1 + 1
    Loop
    SpojPolnoc = n + lPrid
End Function

'===============================================================================
' ZÁPIS DŇA A MESIACA
'===============================================================================

Private Function NocText(ByVal lZ As Long, ByVal lK As Long, ByVal lNocOd As Long, ByVal lNocDo As Long) As String
    Dim s As String
    If lNocOd > lNocDo Then
        If Prekryv(lZ, lK, 0, lNocDo) > 0 Then s = OdDo(lZ, IIf(lK < lNocDo, lK, lNocDo))
        If Prekryv(lZ, lK, lNocOd, 1440) > 0 Then s = s & IIf(Len(s) > 0, ", ", "") & OdDo(IIf(lZ > lNocOd, lZ, lNocOd), lK)
    ElseIf Prekryv(lZ, lK, lNocOd, lNocDo) > 0 Then
        s = OdDo(IIf(lZ > lNocOd, lZ, lNocOd), IIf(lK < lNocDo, lK, lNocDo))
    End If
    NocText = s
End Function

Private Function OdDo(ByVal lZ As Long, ByVal lK As Long) As String
    OdDo = mod_00_Common.MinutyNaCasText(lZ) & "-" & mod_00_Common.MinutyNaCasText(lK)
End Function

Public Sub ZapisDen(ByRef db As DAO.Database, ByVal strOC As String, ByVal dDen As Date, ByRef us() As TNadcasUsek, ByVal nUs As Long, _
                    ByVal lPrikaz As Long, ByVal lPredosly As Long, ByVal lNocOd As Long, ByVal lNocDo As Long)
    Dim rs As DAO.Recordset, i As Long
    If nUs = 0 Then Exit Sub
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_DNI & " WHERE ID = 0;", dbOpenDynaset, dbAppendOnly)
    For i = 1 To nUs
        rs.AddNew
        rs!OsobneCislo = strOC
        rs!Datum = dDen
        rs!Poradie = i
        rs!Druh = us(i).Druh
        rs!ZaciatokMin = us(i).Zac
        rs!KoniecMin = us(i).Kon
        rs!Minuty = us(i).Minuty
        rs!NocMin = us(i).Noc
        rs!SobNedMin = us(i).SobNed
        rs!SviatokMin = us(i).Sviatok
        If us(i).Noc > 0 Then rs!NocText = Left$(NocText(us(i).Zac, us(i).Kon, lNocOd, lNocDo), 40)
        If lPrikaz <> 0 Then rs!PrikazID = lPrikaz Else rs!PrikazID = lPredosly
        rs.Update
    Next i
    rs.Close
End Sub

Private Function KritMesiaca(ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long) As String
    KritMesiaca = "OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Datum >= " & mod_00_Common.SqlDatum(DateSerial(iRok, iMes, 1)) & _
                  " AND Datum < " & mod_00_Common.SqlDatum(DateSerial(iRok, iMes + 1, 1))
End Function

Public Sub VymazDni(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long)
    If mod_00_Common.TabulkaExistujeDB(db, TBL_DNI) Then db.Execute "DELETE FROM " & TBL_DNI & " WHERE " & KritMesiaca(strOC, iRok, iMes) & ";", dbFailOnError
End Sub

Private Function SucetDni(ByRef db As DAO.Database, ByVal strPole As String, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long) As Long
    Dim rs As DAO.Recordset
    Set rs = db.OpenRecordset("SELECT Sum(" & strPole & ") AS Spolu FROM DochadzkaDni WHERE " & KritMesiaca(strOC, iRok, iMes) & ";", dbOpenSnapshot)
    If Not rs.EOF Then SucetDni = CLng(Nz(rs!Spolu, 0))
    rs.Close
End Function

'-------------------------------------------------------------------------------
' Vyrovnanie mesiaca z uložených dní (DochadzkaDni, NadcasDni). Voľby HR v NadcasMesiac ostávajú. Volá sa po výpočte mesiaca a po zmene volieb.
' Uzavretý mesiac sa nemení (okrem dopočítania chýbajúcich výpočtov, ktoré riadi modMesaatnaDochadzka). Chybu odovzdá volajúcemu.
'-------------------------------------------------------------------------------
Public Sub PrepocitajMesiacNadcasu(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long)
    Dim rs As DAO.Recordset, rsM As DAO.Recordset, lN1 As Long, lN2 As Long, lSaldo As Long, lOzn As Long, v As TVyrovnanie
    Dim lNoc As Long, lSN As Long, lSv As Long, lNoc0 As Long, lSN0 As Long, lSv0 As Long, lR As Long, lNV As Long, lZaokr As Long, nRiad As Long
    Dim lZ1 As Long, lZ2 As Long, lUber As Long, lMin As Long, lZost As Long, lPom As Long, strKde As String, lNO As Long, lND As Long, lNVSv As Long, lCeleSv As Long
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_MESIAC) Then Exit Sub
    strKde = "OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Rok = " & iRok & " AND Mesiac = " & iMes
    lSaldo = SucetDni(db, "SaldoMin", strOC, iRok, iMes)
    lOzn = SucetDni(db, "NadcasMin", strOC, iRok, iMes)

    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_DNI & " WHERE " & KritMesiaca(strOC, iRok, iMes) & " ORDER BY Datum, Poradie;", dbOpenSnapshot)
    Do While Not rs.EOF
        nRiad = nRiad + 1
        If CLng(rs!Druh) = DRUH_PRAC_DEN Then lN1 = lN1 + CLng(rs!Minuty)
        If CLng(rs!Druh) = DRUH_SOB_NED Then lN2 = lN2 + CLng(rs!Minuty)
        lNoc = lNoc + CLng(rs!NocMin): lSN = lSN + CLng(rs!SobNedMin): lSv = lSv + CLng(rs!SviatokMin)
        rs.MoveNext
    Loop
    lNoc0 = lNoc: lSN0 = lSN: lSv0 = lSv

    Set rsM = db.OpenRecordset("SELECT * FROM " & TBL_MESIAC & " WHERE " & strKde & ";", dbOpenDynaset)
    lR = -1
    If Not rsM.EOF Then
        If Not IsNull(rsM!RucneFond2) Then lR = CLng(rsM!RucneFond2)
        lNV = CLng(Nz(rsM!NVHodiny, 0))
        lNVSv = CLng(Nz(rsM!NVSviatokHodiny, 0))
    End If
    If nRiad = 0 And (rsM.EOF Or (lR < 0 And lNV = 0 And lNVSv = 0)) Then
        ' bez nadčasu a bez volieb HR riadok netreba
        If Not rsM.EOF Then rsM.Delete
        rsM.Close: rs.Close
        db.Execute "UPDATE DochadzkaMesiacSumar SET NadcasMin = " & lOzn & ", UznanyNadcasMin = 0, StavMesiacaMin = " & lSaldo & " WHERE " & strKde & ";", dbFailOnError
        Exit Sub
    End If

    lZaokr = CLng(Val(NcNastavenie("Zaokruhlenie")))
    Call VyrovnajMesiac(lSaldo, lN1, lN2, lR, lNV, lZaokr, v)

    ' voliteľne: za čas použitý na chýbajúci fond príplatky nepatria (fond sa berie od najstaršieho nadčasu a od začiatku úseku)
    If NcNastavenie("PriplatkyZaFond") = "0" And v.Fond1 + v.Fond2 > 0 Then
        lNO = CitajHM(NcNastavenie("NocOd")): lND = CitajHM(NcNastavenie("NocDo"))
        lZ1 = v.Fond1: lZ2 = v.Fond2
        rs.MoveFirst
        Do While Not rs.EOF
            lMin = CLng(rs!Minuty)
            lUber = 0
            If CLng(rs!Druh) = DRUH_PRAC_DEN Then
                lUber = IIf(lZ1 < lMin, lZ1, lMin): lZ1 = lZ1 - lUber
            ElseIf CLng(rs!Druh) = DRUH_SOB_NED Then
                lUber = IIf(lZ2 < lMin, lZ2, lMin): lZ2 = lZ2 - lUber
            End If
            If lUber > 0 Then
                lZost = lMin - lUber
                If CLng(rs!SobNedMin) > lZost Then lSN = lSN - (CLng(rs!SobNedMin) - lZost)
                If CLng(rs!SviatokMin) > lZost Then lSv = lSv - (CLng(rs!SviatokMin) - lZost)
                lPom = NocneMinuty(CLng(rs!ZaciatokMin) + lUber, CLng(rs!KoniecMin), lNO, lND)
                If lPom > lZost Then lPom = lZost
                If CLng(rs!NocMin) > lPom Then lNoc = lNoc - (CLng(rs!NocMin) - lPom)
            End If
            rs.MoveNext
        Loop
    End If
    rs.Close

    If rsM.EOF Then
        rsM.AddNew
        rsM!OsobneCislo = strOC
        rsM!Rok = iRok
        rsM!Mesiac = iMes
        rsM!NVHodiny = 0
        rsM!NVSviatokHodiny = 0
    Else
        rsM.Edit
    End If
    rsM!SaldoMin = lSaldo
    rsM!ChybaFondMin = v.Chyba
    rsM!Nadcas1Min = lN1
    rsM!Nadcas2Min = lN2
    rsM!Fond1Min = v.Fond1
    rsM!Fond2Min = v.Fond2
    rsM!NV1Hod = v.NV1
    rsM!NV2Hod = v.NV2
    rsM!Preplatit1Hod = v.Cele1 - v.NV1
    rsM!Preplatit2Hod = v.Cele2 - v.NV2
    rsM!NocSpolu = lNoc0
    rsM!SobNedSpolu = lSN0
    rsM!SviatokSpolu = lSv0
    rsM!NocMin = lNoc
    rsM!SobNedMin = lSN
    rsM!SviatokMin = lSv
    rsM!NocHod = CeleHodiny(lNoc, lZaokr)
    rsM!SobNedHod = CeleHodiny(lSN, lZaokr)
    lCeleSv = CeleHodiny(lSv, lZaokr)
    rsM!NVSviatokHod = PouzitelneVolno(lNVSv, lCeleSv)
    rsM!SviatokHod = lCeleSv - PouzitelneVolno(lNVSv, lCeleSv)
    rsM.Update
    rsM.Close
    db.Execute "UPDATE DochadzkaMesiacSumar SET NadcasMin = " & lOzn & ", UznanyNadcasMin = " & (lN1 + lN2) & ", StavMesiacaMin = " & (lSaldo + v.Fond1 + v.Fond2) & _
               " WHERE " & strKde & ";", dbFailOnError
End Sub

'-------------------------------------------------------------------------------
' Voľby HR pre mesiac zamestnanca. vRucne2 = Null (automaticky) alebo minúty zo sobôt a nedieľ na chýbajúci fond.
' lNV = hodiny náhradného voľna za nadčas, lNVSv = hodiny náhradného voľna za prácu vo sviatok. Vráti chybovú správu, prázdna = OK.
'-------------------------------------------------------------------------------
Public Function UlozVyrovnanie(ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long, ByVal vRucne2 As Variant, ByVal lNV As Long, ByVal lNVSv As Long) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, v As TVyrovnanie, lR As Long, lZaokr As Long
    Call mod_18_Uzavierka.ResetCache
    If mod_18_Uzavierka.JeUzavrety(strOC, iRok, iMes) Then UlozVyrovnanie = "Mesiac zamestnanca je uzavretý, najprv ho otvorte.": Exit Function
    Set db = CurrentDb
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_MESIAC & " WHERE OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Rok = " & iRok & " AND Mesiac = " & iMes & ";", dbOpenDynaset)
    If rs.EOF Then rs.Close: UlozVyrovnanie = "Zamestnanec nemá v tomto mesiaci nariadený nadčas ani príplatok.": Exit Function
    lZaokr = CLng(Val(NcNastavenie("Zaokruhlenie")))
    lR = -1
    If Not IsNull(vRucne2) Then lR = CLng(vRucne2)
    Call VyrovnajMesiac(CLng(rs!SaldoMin), CLng(rs!Nadcas1Min), CLng(rs!Nadcas2Min), lR, lNV, lZaokr, v)
    If lR >= 0 And lR <> v.Fond2 Then
        UlozVyrovnanie = "Zo sobôt a nedieľ sa na chýbajúci fond nedá vziať " & NcHM(lR) & " (najbližšia možná hodnota je " & NcHM(v.Fond2) & ")."
    ElseIf lNV < 0 Or lNV > v.Cele1 + v.Cele2 Then
        UlozVyrovnanie = "Náhradné voľno za nadčas môže mať 0 až " & (v.Cele1 + v.Cele2) & " hodín."
    ElseIf lNVSv < 0 Or lNVSv > CeleHodiny(CLng(Nz(rs!SviatokMin, 0)), lZaokr) Then
        UlozVyrovnanie = "Náhradné voľno za sviatok môže mať 0 až " & CeleHodiny(CLng(Nz(rs!SviatokMin, 0)), lZaokr) & " hodín."
    End If
    If Len(UlozVyrovnanie) > 0 Then rs.Close: Exit Function
    rs.Edit
    If lR >= 0 Then rs!RucneFond2 = lR Else rs!RucneFond2 = Null
    rs!NVHodiny = lNV
    rs!NVSviatokHodiny = lNVSv
    rs!Zmenil = mod_00_Common.Uzivatel()
    rs!ZmeneneDna = Now
    rs.Update
    rs.Close
    Call PrepocitajMesiacNadcasu(db, strOC, iRok, iMes)
    Call mod_26_KontoVolna.PrepocitajKonto(db, strOC, iRok, iMes)
    Exit Function
Chyba:
    UlozVyrovnanie = "Vyrovnanie sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_24_Nadcas.UlozVyrovnanie", "ERROR", Err.Description, "OC=" & strOC)
End Function

'===============================================================================
' PRÍKAZY
'===============================================================================

Private Function UzavretyVObdobi(ByVal strOC As String, ByVal dOd As Date, ByVal dDo As Date) As String
    Dim d As Date
    Call mod_18_Uzavierka.ResetCache
    d = DateSerial(Year(dOd), Month(dOd), 1)
    Do While d <= DateAdd("d", 1, dDo)          ' nadčas z posledného dňa môže pokračovať po polnoci
        If mod_18_Uzavierka.JeUzavrety(strOC, Year(d), Month(d)) Then
            UzavretyVObdobi = "Zamestnanec " & strOC & " má uzavretý mesiac " & Month(d) & "/" & Year(d) & ", príkaz sa v ňom nedá meniť."
            Exit Function
        End If
        d = DateAdd("m", 1, d)
    Loop
End Function

'-------------------------------------------------------------------------------
' Pridá (lID = 0) alebo zmení príkaz. vPrestavka: Null = podľa nastavenia, 0 = neodpočítať, 1 = odpočítať. Vráti chybovú správu, prázdna = OK.
' Číslo spisu môže chýbať (doplní sa neskôr), bez neho sa však mesiac s nadčasom neuzavrie.
'-------------------------------------------------------------------------------
Public Function UlozPrikaz(ByVal lID As Long, ByVal strOC As String, ByVal dOd As Date, ByVal dDo As Date, ByVal strSpis As String, _
                           ByVal strDovod As String, ByVal vPrestavka As Variant) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, strE As String
    strOC = Trim$(strOC): strSpis = Trim$(strSpis): strDovod = Trim$(strDovod)
    If dDo < dOd Then UlozPrikaz = "Dátum do je pred dátumom od.": Exit Function
    If DateDiff("d", dOd, dDo) > 366 Then UlozPrikaz = "Príkaz môže platiť najviac rok.": Exit Function
    If Len(strDovod) = 0 Then UlozPrikaz = "Zadajte dôvod nadčasu.": Exit Function
    If Len(strSpis) > 60 Or Len(strDovod) > 150 Then UlozPrikaz = "Číslo spisu môže mať najviac 60 a dôvod 150 znakov.": Exit Function
    If DCount("*", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOC)) = 0 Then UlozPrikaz = "Osobné číslo " & strOC & " nie je v zozname zamestnancov.": Exit Function
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strE = UzavretyVObdobi(strOC, dOd, dDo)
    If Len(strE) > 0 Then UlozPrikaz = strE: Exit Function
    If DCount("*", TBL_PRIKAZY, "OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Zruseny = False AND ID <> " & lID & " AND DatumOd <= " & _
              mod_00_Common.SqlDatum(dDo) & " AND DatumDo >= " & mod_00_Common.SqlDatum(dOd)) > 0 Then
        UlozPrikaz = "Zamestnanec " & strOC & " už má v tomto období iný platný príkaz. Upravte ho alebo ho najprv zrušte."
        Exit Function
    End If
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_PRIKAZY & " WHERE ID = " & lID & ";", dbOpenDynaset)
    If lID = 0 Then
        rs.AddNew
        rs!OsobneCislo = strOC
        rs!Zruseny = False
        rs!Vytvoril = mod_00_Common.Uzivatel()
        rs!VytvoreneDna = Now
    Else
        If rs.EOF Then rs.Close: UlozPrikaz = "Príkaz sa nenašiel.": Exit Function
        If CBool(rs!Zruseny) Then rs.Close: UlozPrikaz = "Zrušený príkaz sa nedá meniť, pridajte nový.": Exit Function
        If CStr(rs!OsobneCislo) <> strOC Then rs.Close: UlozPrikaz = "Zamestnanec sa pri existujúcom príkaze nedá zmeniť.": Exit Function
        strE = UzavretyVObdobi(strOC, CDate(rs!DatumOd), CDate(rs!DatumDo))
        If Len(strE) > 0 Then rs.Close: UlozPrikaz = strE: Exit Function
        rs.Edit
        rs!Zmenil = mod_00_Common.Uzivatel()
        rs!ZmeneneDna = Now
    End If
    rs!DatumOd = dOd
    rs!DatumDo = dDo
    If Len(strSpis) > 0 Then rs!CisloSpisu = strSpis Else rs!CisloSpisu = Null
    rs!Dovod = strDovod
    rs!Prestavka = vPrestavka
    rs.Update
    rs.Close
    Exit Function
Chyba:
    UlozPrikaz = "Príkaz sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_24_Nadcas.UlozPrikaz", "ERROR", Err.Description)
End Function

Public Function ZrusPrikaz(ByVal lID As Long) As String
    On Error GoTo Chyba
    Dim rs As DAO.Recordset, strE As String
    Set rs = CurrentDb.OpenRecordset("SELECT * FROM " & TBL_PRIKAZY & " WHERE ID = " & lID & ";", dbOpenDynaset)
    If rs.EOF Then rs.Close: ZrusPrikaz = "Vyberte príkaz zo zoznamu.": Exit Function
    strE = UzavretyVObdobi(CStr(rs!OsobneCislo), CDate(rs!DatumOd), CDate(rs!DatumDo))
    If Len(strE) > 0 Then rs.Close: ZrusPrikaz = strE: Exit Function
    rs.Edit
    rs!Zruseny = True
    rs!Zmenil = mod_00_Common.Uzivatel()
    rs!ZmeneneDna = Now
    rs.Update
    rs.Close
    Exit Function
Chyba:
    ZrusPrikaz = "Príkaz sa nepodarilo zrušiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_24_Nadcas.ZrusPrikaz", "ERROR", Err.Description)
End Function

'===============================================================================
' KONTROLY
'===============================================================================

' Čo má HR skontrolovať (označený nadčas bez príkazu, príkaz bez nadčasu a príplatku). Text bez mien, n = počet položiek.
Public Function Upozornenia(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long, ByRef n As Long) As String
    Dim p() As TPrikazDna, rs As DAO.Recordset, s As String, strDni As String, strPrikazy As String, dOd As Date, dDo As Date, lDen As Long
    n = 0
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_PRIKAZY) Or Not mod_00_Common.TabulkaExistujeDB(db, "DochadzkaDni") Then Exit Function
    Call PrikazyMesiaca(db, strOC, iRok, iMes, p)
    Set rs = db.OpenRecordset("SELECT Datum, NadcasMin FROM DochadzkaDni WHERE " & KritMesiaca(strOC, iRok, iMes) & " AND NadcasMin > 0 ORDER BY Datum;", dbOpenSnapshot)
    Do While Not rs.EOF
        lDen = Day(CDate(rs!Datum))
        If p(lDen).ID = 0 And p(lDen - 1).ID = 0 Then
            n = n + 1
            strDni = strDni & IIf(Len(strDni) > 0, ", ", "") & lDen & ". " & iMes & ". (" & NcHM(rs!NadcasMin) & ")"
        End If
        rs.MoveNext
    Loop
    rs.Close
    dOd = DateSerial(iRok, iMes, 1)
    dDo = DateSerial(iRok, iMes + 1, 0)
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_PRIKAZY & " WHERE OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Zruseny = False AND DatumOd <= " & _
                              mod_00_Common.SqlDatum(dDo) & " AND DatumDo >= " & mod_00_Common.SqlDatum(dOd) & " ORDER BY DatumOd;", dbOpenSnapshot)
    Do While Not rs.EOF
        If DCount("*", TBL_DNI, KritMesiaca(strOC, iRok, iMes) & " AND PrikazID = " & CLng(rs!ID)) = 0 Then
            n = n + 1
            strPrikazy = strPrikazy & IIf(Len(strPrikazy) > 0, ", ", "") & "od " & Format$(CDate(rs!DatumOd), "d\. m\. yyyy")
        End If
        rs.MoveNext
    Loop
    rs.Close
    ' vysvetlenie je pri každom druhu len raz, aby sa zoznam dní zmestil do okna Nadčasy mesiaca
    If Len(strDni) > 0 Then s = "  označený nadčas bez príkazu: " & strDni & " - platia bežné pravidlá, čas mimo okna práce sa nepočíta" & vbCrLf
    If Len(strPrikazy) > 0 Then s = s & "  príkaz bez nadčasu a príplatku: " & strPrikazy & " - zamestnanec ho neoznačil, alebo čas doplnil fond" & vbCrLf
    Upozornenia = s
End Function

' Prekážka uzavretia mesiaca: chýbajúce číslo spisu alebo voľby HR, ktoré po prepočte nesedia. Prázdny text = v poriadku.
Public Function ChybaPredUzavretim(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long) As String
    Dim rs As DAO.Recordset
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_DNI) Or Not mod_00_Common.TabulkaExistujeDB(db, TBL_MESIAC) Then Exit Function
    Set rs = db.OpenRecordset("SELECT P.DatumOd FROM " & TBL_DNI & " AS D INNER JOIN " & TBL_PRIKAZY & " AS P ON D.PrikazID = P.ID WHERE D.OsobneCislo = " & _
                              mod_00_Common.SqlText(strOC) & " AND D.Datum >= " & mod_00_Common.SqlDatum(DateSerial(iRok, iMes, 1)) & " AND D.Datum < " & _
                              mod_00_Common.SqlDatum(DateSerial(iRok, iMes + 1, 1)) & " AND P.CisloSpisu IS NULL;", dbOpenSnapshot)
    If Not rs.EOF Then ChybaPredUzavretim = "Príkaz na nadčas od " & Format$(CDate(rs!DatumOd), "d\. m\. yyyy") & " nemá číslo spisu (karta 6, Príkazy na nadčas)."
    rs.Close
    If Len(ChybaPredUzavretim) > 0 Then Exit Function
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_MESIAC & " WHERE OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Rok = " & iRok & " AND Mesiac = " & iMes & ";", dbOpenSnapshot)
    If Not rs.EOF Then
        If CLng(Nz(rs!NVHodiny, 0)) <> CLng(Nz(rs!NV1Hod, 0)) + CLng(Nz(rs!NV2Hod, 0)) Then
            ChybaPredUzavretim = "Zadané náhradné voľno (" & CLng(Nz(rs!NVHodiny, 0)) & " h) je viac než nadčas mesiaca (karta 6, Nadčasy mesiaca)."
        ElseIf CLng(Nz(rs!NVSviatokHodiny, 0)) <> CLng(Nz(rs!NVSviatokHod, 0)) Then
            ChybaPredUzavretim = "Zadané náhradné voľno za sviatok (" & CLng(Nz(rs!NVSviatokHodiny, 0)) & " h) je viac než práca vo sviatok (karta 6, Nadčasy mesiaca)."
        ElseIf Not IsNull(rs!RucneFond2) Then
            If CLng(rs!RucneFond2) <> CLng(Nz(rs!Fond2Min, 0)) Then ChybaPredUzavretim = "Ručný odpočet zo sobôt a nedieľ na chýbajúci fond už nesedí (karta 6, Nadčasy mesiaca)."
        End If
    End If
    rs.Close
End Function

'===============================================================================
' HODNOTY PRE ZOSTAVY A EDITOR
'===============================================================================

Public Function NcHM(ByVal vMin As Variant) As String
    Dim l As Long
    l = CLng(Nz(vMin, 0))
    NcHM = IIf(l < 0, "-", "") & (Abs(l) \ 60) & ":" & Format$(Abs(l) Mod 60, "00")
End Function

Private Function PoleMesiaca(ByVal strVyraz As String, ByVal vOC As Variant, ByVal iRok As Long, ByVal iMes As Long) As Long
    On Error Resume Next
    PoleMesiaca = CLng(Nz(DLookup(strVyraz, TBL_MESIAC, "OsobneCislo = " & mod_00_Common.SqlText(CStr(Nz(vOC, ""))) & " AND Rok = " & iRok & " AND Mesiac = " & iMes), 0))
End Function

' Minúty nadčasu použité na chýbajúci fond mesiaca (pripočítajú sa k stavu salda).
Public Function NadcasNaFond(ByVal vOC As Variant, ByVal iRok As Long, ByVal iMes As Long) As Long
    NadcasNaFond = PoleMesiaca("Fond1Min + Fond2Min", vOC, iRok, iMes)
End Function

' Celé hodiny mesiaca a k nim nevyčerpané voľno v minútach ako text: 4 alebo 4:30.
Public Function NcSpolu(ByVal vHod As Variant, ByVal vMin As Variant) As String
    If CLng(Nz(vMin, 0)) Mod 60 = 0 Then
        NcSpolu = CStr(CLng(Nz(vHod, 0)) + CLng(Nz(vMin, 0)) \ 60)
    Else
        NcSpolu = NcHM(CLng(Nz(vHod, 0)) * 60 + CLng(Nz(vMin, 0)))
    End If
End Function

' Hodiny na preplatenie: nadčas mesiaca a nevyčerpané voľno za nadčas z konta.
Public Function NcNaPreplatenie(ByVal vOC As Variant, ByVal iRok As Long, ByVal iMes As Long) As String
    Dim l As Long
    l = PoleMesiaca("Preplatit1Hod + Preplatit2Hod", vOC, iRok, iMes) * 60 + mod_26_KontoVolna.NvPreplatene(vOC, iRok, iMes)
    NcNaPreplatenie = Format$(l \ 60, "00") & ":" & Format$(l Mod 60, "00")
End Function

'===============================================================================
' RIADKY VÝKAZU
'===============================================================================

Private Sub PridajText(ByRef s As String, ByVal strCast As String)
    If Len(strCast) = 0 Then Exit Sub
    s = s & IIf(Len(s) > 0, ", ", "") & strCast
End Sub

Private Function DenSkratka(ByVal d As Date) As String
    DenSkratka = Split("po,ut,st,št,pi,so,ne", ",")(Weekday(d, vbMonday) - 1)
End Function

' Naplní NadcasVykaz pre zoznam osobných čísel. Vráti počet zamestnancov, ktorí majú čo vykázať.
Public Function NaplnVykaz(ByVal vZoznam As Variant, ByVal iRok As Long, ByVal iMes As Long) As Long
    Dim db As DAO.Database, rs As DAO.Recordset, rsV As DAO.Recordset, vOC As Variant, d As Date, i As Long, nDni As Long, bVsetky As Boolean, bData As Boolean
    Dim s1 As String, s2 As String, sN As String, sS As String, sV As String, l1 As Long, l2 As Long, lN As Long, lS As Long, lV As Long, sD As String
    Dim lVz As Long, lVk As Long, strDov As String, bKonto As Boolean, lPrep As Long, n As Long
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    db.Execute "DELETE FROM " & TBL_VYKAZ & ";", dbFailOnError
    bVsetky = (NcNastavenie("VsetkyDni") = "1")
    bKonto = mod_00_Common.TabulkaExistujeDB(db, "NVMesiac")
    nDni = Day(DateSerial(iRok, iMes + 1, 0))
    Set rsV = db.OpenRecordset(TBL_VYKAZ, dbOpenDynaset, dbAppendOnly)
    For Each vOC In vZoznam
        ' nevyčerpané voľno po lehote sa vykáže aj zamestnancovi, ktorý v tomto mesiaci nadčas nemal
        lPrep = 0
        If bKonto Then lPrep = CLng(Nz(DLookup("Prep1Min + Prep2Min + Prep3Min", "NVMesiac", "OsobneCislo = " & mod_00_Common.SqlText(CStr(vOC)) & " AND Rok = " & iRok & " AND Mesiac = " & iMes), 0))
        n = 0
        If lPrep > 0 Or (DCount("*", TBL_MESIAC, "OsobneCislo = " & mod_00_Common.SqlText(CStr(vOC)) & " AND Rok = " & iRok & " AND Mesiac = " & iMes) > 0 And _
           DCount("*", TBL_DNI, KritMesiaca(CStr(vOC), iRok, iMes)) > 0) Then
            NaplnVykaz = NaplnVykaz + 1
            Set rs = db.OpenRecordset("SELECT D.*, P.Dovod FROM " & TBL_DNI & " AS D LEFT JOIN " & TBL_PRIKAZY & " AS P ON D.PrikazID = P.ID WHERE D.OsobneCislo = " & _
                                      mod_00_Common.SqlText(CStr(vOC)) & " AND D.Datum >= " & mod_00_Common.SqlDatum(DateSerial(iRok, iMes, 1)) & " AND D.Datum < " & _
                                      mod_00_Common.SqlDatum(DateSerial(iRok, iMes + 1, 1)) & " ORDER BY D.Datum, D.ZaciatokMin;", dbOpenSnapshot)
            For i = 1 To nDni
                d = DateSerial(iRok, iMes, i)
                s1 = "": s2 = "": sN = "": sS = "": sV = "": sD = "": l1 = 0: l2 = 0: lN = 0: lS = 0: lV = 0: lVz = -1: lVk = -1: bData = False
                Do While Not rs.EOF
                    If CDate(rs!Datum) <> d Then Exit Do
                    bData = True
                    If CLng(rs!Druh) = DRUH_PRAC_DEN Then Call PridajText(s1, OdDo(CLng(rs!ZaciatokMin), CLng(rs!KoniecMin))): l1 = l1 + CLng(rs!Minuty)
                    If CLng(rs!Druh) = DRUH_SOB_NED Then Call PridajText(s2, OdDo(CLng(rs!ZaciatokMin), CLng(rs!KoniecMin))): l2 = l2 + CLng(rs!Minuty)
                    If CLng(rs!NocMin) > 0 Then Call PridajText(sN, CStr(Nz(rs!NocText, ""))): lN = lN + CLng(rs!NocMin)
                    If CLng(rs!SobNedMin) > 0 Then Call PridajText(sS, OdDo(CLng(rs!ZaciatokMin), CLng(rs!KoniecMin))): lS = lS + CLng(rs!SobNedMin)
                    If CLng(rs!SviatokMin) > 0 Then
                        lV = lV + CLng(rs!SviatokMin)
                        If lVk = CLng(rs!ZaciatokMin) Then
                            lVk = CLng(rs!KoniecMin)          ' nadväzujúci úsek
                        Else
                            If lVk >= 0 Then Call PridajText(sV, OdDo(lVz, lVk))
                            lVz = CLng(rs!ZaciatokMin): lVk = CLng(rs!KoniecMin)
                        End If
                    End If
                    strDov = CStr(Nz(rs!Dovod, ""))
                    If InStr(sD, strDov) = 0 Then Call PridajText(sD, strDov)
                    rs.MoveNext
                Loop
                If lVk >= 0 Then Call PridajText(sV, OdDo(lVz, lVk))
                If bData Or bVsetky Then
                    rsV.AddNew
                    rsV!OsobneCislo = CStr(vOC)
                    rsV!Rok = iRok
                    rsV!Mesiac = iMes
                    rsV!Datum = d
                    n = n + 1
                    rsV!DenText = i & ". " & DenSkratka(d)
                    If l1 > 0 Then rsV!Cas1 = Left$(s1, 100): rsV!Hod1 = NcHM(l1)
                    If l2 > 0 Then rsV!Cas2 = Left$(s2, 100): rsV!Hod2 = NcHM(l2)
                    If lN > 0 Then rsV!CasNoc = Left$(sN, 100): rsV!HodNoc = NcHM(lN)
                    If lS > 0 Then rsV!CasSobNed = Left$(sS, 100): rsV!HodSobNed = NcHM(lS)
                    If lV > 0 Then rsV!CasSviatok = Left$(sV, 100): rsV!HodSviatok = NcHM(lV)
                    If Len(sD) > 0 Then rsV!Dovod = Left$(sD, 255)
                    rsV.Update
                End If
            Next i
            rs.Close
            If n = 0 Then                   ' zostava potrebuje aspoň jeden riadok
                rsV.AddNew
                rsV!OsobneCislo = CStr(vOC)
                rsV!Rok = iRok
                rsV!Mesiac = iMes
                rsV!Datum = DateSerial(iRok, iMes, 1)
                rsV!DenText = "-"
                rsV!Dovod = "nevyčerpané voľno"
                rsV.Update
            End If
        End If
    Next vOC
    rsV.Close
End Function
