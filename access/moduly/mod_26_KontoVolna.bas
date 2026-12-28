Attribute VB_Name = "mod_26_KontoVolna"
'@Verzia 1.0.0
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_26_KontoVolna
' POPIS: Konto náhradného voľna: počiatočný stav, vznik, čerpanie (prerušenie č. 14), lehota a preplatenie nevyčerpaných hodín.
' PRAVIDLÁ:
'   - Každá minúta konta má mesiac vzniku a druh (1 = nadčas v pracovný deň, 2 = nadčas v sobotu a nedeľu, 3 = sviatok).
'   - Konto sa vedie od mesiaca v nastavení KontoOd (okno Nastavenia nadčasov). Prázdne = konto sa nevedie a nič neblokuje.
'   - Poradie v mesiaci: 1. pripíše sa vznik (voľby HR v okne Nadčasy mesiaca) a ručné záznamy, 2. odpíše sa čerpanie,
'     3. preplatí sa to, čomu uplynula lehota. Voľno sa dá čerpať aj v mesiaci, v ktorom vzniklo.
'   - Čerpá sa z najstaršieho mesiaca, v ňom najprv sviatok, potom druh 1, potom druh 2. Hodiny po lehote sa už čerpať nedajú.
'   - Hodiny z mesiaca M sa dajú čerpať do konca mesiaca M + 2. Zvyšok sa v tom mesiaci preplatí presne na minúty (výkaz nadčasov)
'     a z konta sa odpíše. HR môže preplatiť aj skôr; vyradenému zamestnancovi sa preplatí všetko v jeho poslednom mesiaci.
'   - Mesiac, v ktorom sa čerpalo viac, než je na konte, sa neuzavrie.
'   - Uzavreté mesiace sa nemenia. Zamestnancovi s kontom sa mesiace uzatvárajú v poradí a otvárajú od najnovšieho.
' TABUĽKY:
'   NVVklady      ručné záznamy: počiatočný stav (P) a oprava (O)      NVPreplatenia  pokyny HR preplatiť skôr (Minuty -1 = celý zostatok)
'   NVMesiac      výsledok mesiaca (len ak je čo evidovať)            NVPohyby       čerpanie (1) a preplatenie (2) podľa mesiaca vzniku a druhu
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - ZabezpecTabulky(db)                          : Vytvorí tabuľky konta.
' - ZaciatokKonta() / CitajMesiac(text)          : Prvý mesiac konta (rok * 12 + mesiac, 0 = nevedie sa) a čítanie "M.RRRR".
' - ChybaZaciatku(text) / PoZmeneZaciatku()      : Kontrola a dôsledky zmeny nastavenia KontoOd.
' - PridajVklad(...) / KontoMesiac(...)          : Čistý výpočet jedného mesiaca.
' - PrepocitajKonto(db, oc, rok, mes)            : Prepočíta neuzavreté mesiace konta zamestnanca (aj nasledujúce).
' - ChybaPredUzavretim / ChybaPredOtvorenim      : Prekážky uzavretia a otvorenia mesiaca.
' - UpozornenieKonta(...)                        : Prečerpanie a blížiaca sa lehota (text).
' - UlozVklad / UlozPreplatenie / ZmazZaznam     : Ručné záznamy HR.
' - NvZaciatok / NvKoniec / NvPreplatene         : Hodnoty pre zostavy a editor.
'===============================================================================

Public Const CISLO_VOLNO As Long = 14
Private Const NV_LEHOTA As Long = 2          ' počet mesiacov po mesiaci vzniku, počas ktorých sa dá čerpať
Private Const TBL_VKL As String = "NVVklady"
Private Const TBL_PREP As String = "NVPreplatenia"
Private Const TBL_NVM As String = "NVMesiac"
Private Const TBL_POH As String = "NVPohyby"
Private Const TBL_UZ As String = "DochadzkaUzavierka"

Public Type TVklad
    Vznik As Long            ' rok * 12 + mesiac
    Druh As Long
    Zost As Long             ' zostatok v minútach
    Cerp As Long             ' čerpané v počítanom mesiaci
    Prep As Long             ' preplatené v počítanom mesiaci
End Type

'===============================================================================
' TABUĽKY
'===============================================================================

Public Sub ZabezpecTabulky(ByRef db As DAO.Database)
    On Error GoTo Chyba
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_VKL) Then
        db.Execute "CREATE TABLE " & TBL_VKL & " (ID AUTOINCREMENT PRIMARY KEY, OsobneCislo TEXT(20), Zdroj TEXT(1), ZapisYM LONG, VznikYM LONG, Druh LONG, " & _
                   "Minuty LONG, Sadzba TEXT(10), Poznamka TEXT(150), Vytvoril TEXT(50), VytvoreneDna DATETIME)", dbFailOnError
        db.Execute "CREATE INDEX idxNVV_OC ON " & TBL_VKL & " (OsobneCislo, ZapisYM)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_PREP) Then
        db.Execute "CREATE TABLE " & TBL_PREP & " (ID AUTOINCREMENT PRIMARY KEY, OsobneCislo TEXT(20), ZapisYM LONG, Druh LONG, Minuty LONG, " & _
                   "Poznamka TEXT(150), Vytvoril TEXT(50), VytvoreneDna DATETIME)", dbFailOnError
        db.Execute "CREATE INDEX idxNVR_OC ON " & TBL_PREP & " (OsobneCislo, ZapisYM)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_NVM) Then
        db.Execute "CREATE TABLE " & TBL_NVM & " (ID AUTOINCREMENT PRIMARY KEY, OsobneCislo TEXT(20), Rok LONG, Mesiac LONG, ZaciatokMin LONG, " & _
                   "Vznik1Min LONG, Vznik2Min LONG, Vznik3Min LONG, RucneMin LONG, CerpaneMin LONG, NekryteMin LONG, " & _
                   "Prep1Min LONG, Prep2Min LONG, Prep3Min LONG, Koniec1Min LONG, Koniec2Min LONG, Koniec3Min LONG, KoniecMin LONG, LehotaMin LONG, " & _
                   "Sadzba1 TEXT(10), Sadzba2 TEXT(10), Sadzba3 TEXT(10), Rozpis LONGTEXT)", dbFailOnError
        db.Execute "CREATE UNIQUE INDEX idxNVM_OC_RM ON " & TBL_NVM & " (OsobneCislo, Rok, Mesiac)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_POH) Then
        db.Execute "CREATE TABLE " & TBL_POH & " (ID AUTOINCREMENT PRIMARY KEY, OsobneCislo TEXT(20), Rok LONG, Mesiac LONG, Typ LONG, VznikYM LONG, " & _
                   "Druh LONG, Minuty LONG)", dbFailOnError
        db.Execute "CREATE INDEX idxNVP_OC ON " & TBL_POH & " (OsobneCislo, Rok, Mesiac)", dbFailOnError
    End If
    db.TableDefs.Refresh
    Exit Sub
Chyba:
    Call mod_00_Common.ZapisLog("mod_26_KontoVolna.ZabezpecTabulky", "ERROR", Err.Description)
End Sub

'===============================================================================
' MESIACE A ZAČIATOK KONTA
'===============================================================================

' "5.2026", "05/2026" alebo "5 2026" na rok * 12 + mesiac; -1 = neplatný text.
Public Function CitajMesiac(ByVal strText As String) As Long
    Dim a() As String, i As Long
    CitajMesiac = -1
    strText = Trim$(Replace(Replace(strText, "/", "."), " ", "."))
    Do While InStr(strText, "..") > 0
        strText = Replace(strText, "..", ".")
    Loop
    a = Split(strText, ".")
    If UBound(a) <> 1 Then Exit Function
    If Len(a(0)) < 1 Or Len(a(0)) > 2 Or Len(a(1)) <> 4 Then Exit Function
    For i = 1 To Len(a(0) & a(1))
        If InStr("0123456789", Mid$(a(0) & a(1), i, 1)) = 0 Then Exit Function
    Next i
    If CLng(a(0)) < 1 Or CLng(a(0)) > 12 Or CLng(a(1)) < 2000 Or CLng(a(1)) > 2100 Then Exit Function
    CitajMesiac = CLng(a(1)) * 12 + CLng(a(0))
End Function

Public Function RokYM(ByVal lYM As Long) As Long
    RokYM = (lYM - 1) \ 12
End Function

Public Function MesYM(ByVal lYM As Long) As Long
    MesYM = (lYM - 1) Mod 12 + 1
End Function

Public Function TextYM(ByVal lYM As Long) As String
    TextYM = MesYM(lYM) & "/" & RokYM(lYM)
End Function

Public Function ZaciatokKonta() As Long
    Dim l As Long
    l = CitajMesiac(mod_24_Nadcas.NcNastavenie("KontoOd"))
    If l > 0 Then ZaciatokKonta = l
End Function

Private Function UzavretyOd(ByVal strOC As String, ByVal lYM As Long) As Long
    ' najbližší uzavretý mesiac od lYM (0 = žiadny); prázdne strOC = ktorýkoľvek zamestnanec
    If Not mod_00_Common.TabulkaExistuje(TBL_UZ) Then Exit Function
    UzavretyOd = CLng(Nz(DMin("Rok*12+Mesiac", TBL_UZ, "Stav = '" & mod_18_Uzavierka.UZ_UZAVRETY & "' AND Rok*12+Mesiac >= " & lYM & _
                      IIf(Len(strOC) > 0, " AND OsobneCislo = " & mod_00_Common.SqlText(strOC), "")), 0))
End Function

' Smie sa nastavenie KontoOd zmeniť na strText? Prázdny výsledok = áno.
Public Function ChybaZaciatku(ByVal strText As String) As String
    Dim lNovy As Long, lStary As Long, lUz As Long
    If Len(strText) > 0 Then
        lNovy = CitajMesiac(strText)
        If lNovy < 0 Then ChybaZaciatku = "Zadajte mesiac v tvare M.RRRR, napríklad 1.2027, alebo nechajte prázdne.": Exit Function
    End If
    lStary = ZaciatokKonta()
    If lNovy = lStary Then Exit Function
    If lStary > 0 Then
        lUz = UzavretyOd("", lStary)
        If lUz > 0 Then ChybaZaciatku = "Konto sa už použilo v uzavretom mesiaci " & TextYM(lUz) & ", jeho začiatok sa nedá zmeniť.": Exit Function
    End If
    If lNovy > 0 Then
        lUz = UzavretyOd("", lNovy)
        If lUz > 0 Then ChybaZaciatku = "Mesiac " & TextYM(lUz) & " je už niekomu uzavretý. Konto môže začať až po poslednom uzavretom mesiaci.": Exit Function
        If mod_00_Common.TabulkaExistuje(TBL_VKL) Then
            If DCount("*", TBL_VKL, "Zdroj = 'P' AND VznikYM >= " & lNovy) > 0 Then
                ChybaZaciatku = "Počiatočný stav obsahuje hodiny, ktoré vznikli v mesiaci " & TextYM(lNovy) & " alebo neskôr. Najprv ho upravte v okne Konto voľna."
            ElseIf DCount("*", TBL_VKL, "Zdroj = 'O' AND ZapisYM < " & lNovy) + DCount("*", TBL_PREP, "ZapisYM < " & lNovy) > 0 Then
                ChybaZaciatku = "V okne Konto voľna sú opravy alebo preplatenia z mesiacov pred " & TextYM(lNovy) & ". Najprv ich zmažte."
            End If
        End If
    End If
End Function

' Po zmene začiatku sa výsledky zahodia (žiadny z mesiacov konta nie je uzavretý) a počiatočný stav sa presunie do nového prvého mesiaca.
Public Sub PoZmeneZaciatku()
    Dim db As DAO.Database, l As Long
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    l = ZaciatokKonta()
    db.Execute "DELETE FROM " & TBL_NVM & ";", dbFailOnError
    db.Execute "DELETE FROM " & TBL_POH & ";", dbFailOnError
    If l > 0 Then db.Execute "UPDATE " & TBL_VKL & " SET ZapisYM = " & l & " WHERE Zdroj = 'P';", dbFailOnError
End Sub

'===============================================================================
' ČISTÝ VÝPOČET (bez databázy)
'===============================================================================

' Poradie čerpania v rámci mesiaca vzniku: sviatok, nadčas v pracovný deň, nadčas v sobotu a nedeľu.
Private Function PoradieDruhu(ByVal lDruh As Long) As Long
    If lDruh = 3 Then PoradieDruhu = 0 Else PoradieDruhu = lDruh
End Function

' Pripočíta minúty k vkladu (mesiac vzniku, druh). Pole v(1..n) ostáva zoradené v poradí čerpania.
Public Sub PridajVklad(ByRef v() As TVklad, ByRef n As Long, ByVal lVznik As Long, ByVal lDruh As Long, ByVal lMin As Long)
    Dim i As Long, k As Long
    If lMin = 0 Then Exit Sub
    k = n + 1
    For i = 1 To n
        If v(i).Vznik = lVznik And v(i).Druh = lDruh Then
            v(i).Zost = v(i).Zost + lMin
            Exit Sub
        End If
        If v(i).Vznik > lVznik Or (v(i).Vznik = lVznik And PoradieDruhu(v(i).Druh) > PoradieDruhu(lDruh)) Then
            k = i
            Exit For
        End If
    Next i
    n = n + 1
    If n > UBound(v) Then
        ReDim Preserve v(1 To n + 20)
    End If
    For i = n To k + 1 Step -1
        v(i).Vznik = v(i - 1).Vznik
        v(i).Druh = v(i - 1).Druh
        v(i).Zost = v(i - 1).Zost
        v(i).Cerp = v(i - 1).Cerp
        v(i).Prep = v(i - 1).Prep
    Next i
    v(k).Vznik = lVznik
    v(k).Druh = lDruh
    v(k).Zost = lMin
    v(k).Cerp = 0
    v(k).Prep = 0
End Sub

'-------------------------------------------------------------------------------
' Jeden mesiac konta. Vznik mesiaca a ručné záznamy už musia byť pripísané (PridajVklad).
' lP1..lP3 = pokyn HR preplatiť skôr podľa druhu v minútach (-1 = celý zostatok druhu), bVsetko = preplatiť celé konto (vyradenie).
' lNekryte = čerpanie, na ktoré na konte nie sú hodiny.
'-------------------------------------------------------------------------------
Public Sub KontoMesiac(ByRef v() As TVklad, ByVal n As Long, ByVal lYM As Long, ByVal lCerpanie As Long, ByVal lP1 As Long, ByVal lP2 As Long, _
                       ByVal lP3 As Long, ByVal bVsetko As Boolean, ByRef lNekryte As Long)
    Dim i As Long, x As Long, lP As Long
    lNekryte = 0
    For i = 1 To n
        v(i).Cerp = 0
        v(i).Prep = 0
        If v(i).Zost < 0 Then
            lNekryte = lNekryte - v(i).Zost      ' oprava väčšia než zostatok
            v(i).Zost = 0
        End If
    Next i
    For i = 1 To n
        If lCerpanie > 0 And v(i).Vznik + NV_LEHOTA >= lYM Then
            x = v(i).Zost
            If x > lCerpanie Then x = lCerpanie
            v(i).Cerp = x
            v(i).Zost = v(i).Zost - x
            lCerpanie = lCerpanie - x
        End If
    Next i
    lNekryte = lNekryte + lCerpanie
    For i = 1 To n
        lP = lP1
        If v(i).Druh = 2 Then lP = lP2
        If v(i).Druh = 3 Then lP = lP3
        x = v(i).Zost
        If Not bVsetko And v(i).Vznik + NV_LEHOTA > lYM And lP >= 0 Then
            ' lehota ešte neuplynula: preplatí sa len to, čo určilo HR
            If x > lP Then x = lP
            If v(i).Druh = 1 Then lP1 = lP - x
            If v(i).Druh = 2 Then lP2 = lP - x
            If v(i).Druh = 3 Then lP3 = lP - x
        End If
        v(i).Prep = x
        v(i).Zost = v(i).Zost - x
    Next i
End Sub

'===============================================================================
' PREPOČET KONTA ZAMESTNANCA
'===============================================================================

Private Function KritOC(ByVal strOC As String) As String
    KritOC = "OsobneCislo = " & mod_00_Common.SqlText(strOC)
End Function

Private Function KritOCRM(ByVal strOC As String, ByVal lYM As Long) As String
    KritOCRM = KritOC(strOC) & " AND Rok = " & RokYM(lYM) & " AND Mesiac = " & MesYM(lYM)
End Function

' Posledný mesiac vyradeného zamestnanca (0 = nie je vyradený).
Private Function PoslednyMesiac(ByRef db As DAO.Database, ByVal strOC As String) As Long
    Dim rs As DAO.Recordset, d As Date
    If Not mod_00_Common.PoleExistujeDB(db, "Zamestnanci", "VyradenyOd") Then Exit Function
    Set rs = db.OpenRecordset("SELECT Vyradeny, VyradenyOd FROM Zamestnanci WHERE " & KritOC(strOC) & ";", dbOpenSnapshot)
    If Not rs.EOF Then
        If CBool(Nz(rs!Vyradeny, False)) And Not IsNull(rs!VyradenyOd) Then
            d = DateAdd("d", -1, CDate(rs!VyradenyOd))
            PoslednyMesiac = Year(d) * 12 + Month(d)
        End If
    End If
    rs.Close
End Function

' Sadzba platná pri vzniku hodín; dic: "ym|druh" -> text.
Private Function SadzbaVzniku(ByRef dic As Object, ByVal lVznik As Long, ByVal lDruh As Long) As String
    If dic.Exists(lVznik & "|" & lDruh) Then
        SadzbaVzniku = CStr(dic(lVznik & "|" & lDruh))
    Else
        SadzbaVzniku = SadzbaTeraz(lDruh)
    End If
End Function

Public Function SadzbaTeraz(ByVal lDruh As Long) As String
    SadzbaTeraz = Left$(mod_24_Nadcas.NcNastavenie(Choose(lDruh, "Sadzba1", "Sadzba2", "SadzbaSviatok")), 10)
End Function

Public Function NazovDruhu(ByVal lDruh As Long, ByVal strSadzba As String) As String
    If lDruh = 3 Then NazovDruhu = "sviatok " & strSadzba & " %" Else NazovDruhu = "nadčas " & strSadzba & " %"
End Function

' Čísla spisov nadčasov mesiaca vzniku, prípadne poznámka ručného záznamu.
Private Function SpisyVzniku(ByRef db As DAO.Database, ByVal strOC As String, ByVal lVznik As Long) As String
    Dim rs As DAO.Recordset, s As String
    If mod_00_Common.TabulkaExistujeDB(db, "NadcasDni") Then
        Set rs = db.OpenRecordset("SELECT DISTINCT P.CisloSpisu FROM NadcasDni AS D INNER JOIN NadcasPrikazy AS P ON D.PrikazID = P.ID WHERE D." & KritOC(strOC) & _
                                  " AND D.Datum >= " & mod_00_Common.SqlDatum(DateSerial(RokYM(lVznik), MesYM(lVznik), 1)) & " AND D.Datum < " & _
                                  mod_00_Common.SqlDatum(DateSerial(RokYM(lVznik), MesYM(lVznik) + 1, 1)) & " AND P.CisloSpisu IS NOT NULL ORDER BY P.CisloSpisu;", dbOpenSnapshot)
        Do While Not rs.EOF
            s = s & IIf(Len(s) > 0, ", ", "") & CStr(rs!CisloSpisu)
            rs.MoveNext
        Loop
        rs.Close
    End If
    If Len(s) > 0 Then s = "spis " & s
    Set rs = db.OpenRecordset("SELECT DISTINCT Poznamka FROM " & TBL_VKL & " WHERE " & KritOC(strOC) & " AND VznikYM = " & lVznik & " AND Minuty > 0 AND Poznamka IS NOT NULL ORDER BY Poznamka;", dbOpenSnapshot)
    Do While Not rs.EOF
        s = s & IIf(Len(s) > 0, ", ", "") & CStr(rs!Poznamka)
        rs.MoveNext
    Loop
    rs.Close
    SpisyVzniku = s
End Function

' "z 5/2026: nadčas 30 % 0:30, nadčas 60 % 3:00 (spis 12/2026); z 6/2026: ..."
Private Function TextRozpisu(ByRef db As DAO.Database, ByVal strOC As String, ByRef v() As TVklad, ByVal n As Long, ByRef dicSadzby As Object) As String
    Dim i As Long, lVz As Long, s As String, strSpis As String
    For i = 1 To n
        If v(i).Prep > 0 Then
            If v(i).Vznik <> lVz Then
                If Len(s) > 0 Then s = s & strSpis & "; "
                lVz = v(i).Vznik
                strSpis = SpisyVzniku(db, strOC, lVz)
                If Len(strSpis) > 0 Then strSpis = " (" & strSpis & ")"
                s = s & "z " & TextYM(lVz) & ": "
            Else
                s = s & ", "
            End If
            s = s & NazovDruhu(v(i).Druh, SadzbaVzniku(dicSadzby, lVz, v(i).Druh)) & " " & mod_24_Nadcas.NcHM(v(i).Prep)
        End If
    Next i
    If Len(s) > 0 Then TextRozpisu = s & strSpis
End Function

Private Sub ZapisPohyb(ByRef rs As DAO.Recordset, ByVal strOC As String, ByVal lYM As Long, ByVal lTyp As Long, ByVal lVznik As Long, ByVal lDruh As Long, ByVal lMin As Long)
    If lMin = 0 Then Exit Sub
    rs.AddNew
    rs!OsobneCislo = strOC
    rs!Rok = RokYM(lYM)
    rs!Mesiac = MesYM(lYM)
    rs!Typ = lTyp
    rs!VznikYM = lVznik
    rs!Druh = lDruh
    rs!Minuty = lMin
    rs.Update
End Sub

'-------------------------------------------------------------------------------
' Prepočíta konto zamestnanca od začiatku konta po mesiac iRok/iMes a všetky neskoršie mesiace, ktoré už konto majú.
' Uzavreté mesiace sa len prečítajú (z uložených pohybov). Mesiac bez začiatku, vzniku, záznamov a čerpania riadok nedostane,
' preto sa kontrolný kód uzávierky mení len zamestnancom s kontom. Chybu odovzdá volajúcemu.
'-------------------------------------------------------------------------------
Public Sub PrepocitajKonto(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long)
    Dim lOd As Long, lDo As Long, m As Long, i As Long, n As Long, v() As TVklad, rs As DAO.Recordset, rsM As DAO.Recordset, rsP As DAO.Recordset
    Dim dicVz As Object, dicCerp As Object, dicSadzby As Object, dicStare As Object, a As Variant, lKoniecZam As Long, lZac As Long, lRucne As Long, lNekryte As Long
    Dim lVz(1 To 3) As Long, lP(1 To 3) As Long, lPr(1 To 3) As Long, lK(1 To 3) As Long, lCerp As Long, lBlizka As Long, lX As Long, bUz As Boolean

    lOd = ZaciatokKonta()
    If lOd = 0 Or iRok * 12 + iMes < lOd Then Exit Sub
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_NVM) Or Not mod_00_Common.TabulkaExistujeDB(db, TBL_POH) Then Call ZabezpecTabulky(db)
    Set dicVz = CreateObject("Scripting.Dictionary")
    Set dicCerp = CreateObject("Scripting.Dictionary")
    Set dicSadzby = CreateObject("Scripting.Dictionary")
    Set dicStare = CreateObject("Scripting.Dictionary")
    lDo = iRok * 12 + iMes

    ' sadzby zapísané pri vzniku (uzavreté mesiace si ich držia) a mesiace, ktoré už konto majú
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_NVM & " WHERE " & KritOC(strOC) & ";", dbOpenSnapshot)
    Do While Not rs.EOF
        m = CLng(rs!Rok) * 12 + CLng(rs!Mesiac)
        dicStare(m) = True
        If m > lDo Then lDo = m
        If mod_18_Uzavierka.JeUzavrety(strOC, CLng(rs!Rok), CLng(rs!Mesiac)) Then
            For i = 1 To 3
                dicSadzby(m & "|" & i) = CStr(Nz(rs.Fields("Sadzba" & i).Value, ""))
            Next i
        End If
        rs.MoveNext
    Loop
    rs.Close
    Set rs = db.OpenRecordset("SELECT Rok, Mesiac, NV1Hod, NV2Hod, NVSviatokHod FROM NadcasMesiac WHERE " & KritOC(strOC) & " AND Rok*12+Mesiac >= " & lOd & _
                              " AND Nz(NV1Hod,0) + Nz(NV2Hod,0) + Nz(NVSviatokHod,0) > 0;", dbOpenSnapshot)
    Do While Not rs.EOF
        dicVz(CLng(rs!Rok) * 12 + CLng(rs!Mesiac)) = Array(0, CLng(Nz(rs!NV1Hod, 0)) * 60, CLng(Nz(rs!NV2Hod, 0)) * 60, CLng(Nz(rs!NVSviatokHod, 0)) * 60)
        rs.MoveNext
    Loop
    rs.Close
    If mod_00_Common.TabulkaExistujeDB(db, "DochadzkaIntervaly") Then
        Set rs = db.OpenRecordset("SELECT Year(Datum) AS R, Month(Datum) AS M, Sum(TrvanieMin) AS Spolu FROM DochadzkaIntervaly WHERE " & KritOC(strOC) & _
                                  " AND CisloPreruseni = " & CISLO_VOLNO & " AND Datum >= " & mod_00_Common.SqlDatum(DateSerial(RokYM(lOd), MesYM(lOd), 1)) & _
                                  " GROUP BY Year(Datum), Month(Datum);", dbOpenSnapshot)
        Do While Not rs.EOF
            dicCerp(CLng(rs!R) * 12 + CLng(rs!M)) = CLng(Nz(rs!Spolu, 0))
            rs.MoveNext
        Loop
        rs.Close
    End If
    If dicStare.Count = 0 And dicVz.Count = 0 And dicCerp.Count = 0 Then
        If DCount("*", TBL_VKL, KritOC(strOC)) = 0 Then Exit Sub      ' zamestnanec bez konta
    End If
    lKoniecZam = PoslednyMesiac(db, strOC)
    ReDim v(1 To 20)

    For m = lOd To lDo
        bUz = mod_18_Uzavierka.JeUzavrety(strOC, RokYM(m), MesYM(m))
        lZac = 0
        For i = 1 To n
            lZac = lZac + v(i).Zost
        Next i
        ' 1. vznik mesiaca a ručné záznamy
        lVz(1) = 0: lVz(2) = 0: lVz(3) = 0
        If dicVz.Exists(m) Then
            a = dicVz(m)
            For i = 1 To 3
                lVz(i) = CLng(a(i))
                Call PridajVklad(v, n, m, i, lVz(i))
            Next i
        End If
        lRucne = 0
        Set rs = db.OpenRecordset("SELECT * FROM " & TBL_VKL & " WHERE " & KritOC(strOC) & " AND ZapisYM = " & m & " ORDER BY ID;", dbOpenSnapshot)
        Do While Not rs.EOF
            lRucne = lRucne + CLng(rs!Minuty)
            Call PridajVklad(v, n, CLng(rs!VznikYM), CLng(rs!Druh), CLng(rs!Minuty))
            If CStr(rs!Zdroj) = "P" And Len(Nz(rs!Sadzba, "")) > 0 Then dicSadzby(CLng(rs!VznikYM) & "|" & CLng(rs!Druh)) = CStr(rs!Sadzba)
            rs.MoveNext
        Loop
        rs.Close

        If bUz Then
            ' uzavretý mesiac: platí to, čo je uložené
            Set rs = db.OpenRecordset("SELECT VznikYM, Druh, Minuty FROM " & TBL_POH & " WHERE " & KritOCRM(strOC, m) & ";", dbOpenSnapshot)
            Do While Not rs.EOF
                Call PridajVklad(v, n, CLng(rs!VznikYM), CLng(rs!Druh), -CLng(rs!Minuty))
                rs.MoveNext
            Loop
            rs.Close
        Else
            ' 2. čerpanie, 3. preplatenie
            lCerp = 0
            If dicCerp.Exists(m) Then lCerp = CLng(dicCerp(m))
            lP(1) = 0: lP(2) = 0: lP(3) = 0
            Set rs = db.OpenRecordset("SELECT Druh, Minuty FROM " & TBL_PREP & " WHERE " & KritOC(strOC) & " AND ZapisYM = " & m & ";", dbOpenSnapshot)
            Do While Not rs.EOF
                For i = 1 To 3
                    If CLng(rs!Druh) = 0 Or CLng(rs!Druh) = i Then
                        If CLng(rs!Minuty) < 0 Then
                            lP(i) = -1
                        ElseIf lP(i) >= 0 Then
                            lP(i) = lP(i) + CLng(rs!Minuty)
                        End If
                    End If
                Next i
                rs.MoveNext
            Loop
            rs.Close
            Call KontoMesiac(v, n, m, lCerp, lP(1), lP(2), lP(3), (lKoniecZam > 0 And m >= lKoniecZam), lNekryte)

            If dicStare.Exists(m) Then
                db.Execute "DELETE FROM " & TBL_POH & " WHERE " & KritOCRM(strOC, m) & ";", dbFailOnError
                db.Execute "DELETE FROM " & TBL_NVM & " WHERE " & KritOCRM(strOC, m) & ";", dbFailOnError
            End If
            If lZac <> 0 Or lVz(1) + lVz(2) + lVz(3) <> 0 Or lRucne <> 0 Or lCerp <> 0 Or lNekryte <> 0 Then
                For i = 1 To 3
                    lPr(i) = 0: lK(i) = 0
                    If Not dicSadzby.Exists(m & "|" & i) Then dicSadzby(m & "|" & i) = SadzbaTeraz(i)
                Next i
                lBlizka = 0: lX = 0
                Set rsP = db.OpenRecordset("SELECT * FROM " & TBL_POH & " WHERE ID = 0;", dbOpenDynaset, dbAppendOnly)
                For i = 1 To n
                    Call ZapisPohyb(rsP, strOC, m, 1, v(i).Vznik, v(i).Druh, v(i).Cerp)
                    Call ZapisPohyb(rsP, strOC, m, 2, v(i).Vznik, v(i).Druh, v(i).Prep)
                    lX = lX + v(i).Cerp
                    lPr(v(i).Druh) = lPr(v(i).Druh) + v(i).Prep
                    lK(v(i).Druh) = lK(v(i).Druh) + v(i).Zost
                    If v(i).Vznik + NV_LEHOTA = m + 1 Then lBlizka = lBlizka + v(i).Zost
                Next i
                rsP.Close
                Set rsM = db.OpenRecordset("SELECT * FROM " & TBL_NVM & " WHERE ID = 0;", dbOpenDynaset, dbAppendOnly)
                rsM.AddNew
                rsM!OsobneCislo = strOC
                rsM!Rok = RokYM(m)
                rsM!Mesiac = MesYM(m)
                rsM!ZaciatokMin = lZac
                rsM!RucneMin = lRucne
                rsM!CerpaneMin = lX
                rsM!NekryteMin = lNekryte
                For i = 1 To 3
                    rsM.Fields("Vznik" & i & "Min").Value = lVz(i)
                    rsM.Fields("Prep" & i & "Min").Value = lPr(i)
                    rsM.Fields("Koniec" & i & "Min").Value = lK(i)
                    rsM.Fields("Sadzba" & i).Value = CStr(dicSadzby(m & "|" & i))
                Next i
                rsM!KoniecMin = lK(1) + lK(2) + lK(3)
                rsM!LehotaMin = lBlizka
                If lPr(1) + lPr(2) + lPr(3) > 0 Then rsM!Rozpis = TextRozpisu(db, strOC, v, n, dicSadzby)
                rsM.Update
                rsM.Close
            End If
        End If
    Next m
End Sub

'===============================================================================
' UZÁVIERKA
'===============================================================================

Private Function MaKonto(ByRef db As DAO.Database, ByVal strOC As String) As Boolean
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_NVM) Then Exit Function
    MaKonto = (DCount("*", TBL_NVM, KritOC(strOC)) > 0)
End Function

' Prekážka uzavretia mesiaca. Konto má byť pred volaním prepočítané. Prázdny text = v poriadku.
Public Function ChybaPredUzavretim(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long) As String
    Dim lOd As Long, m As Long, lUz As Long, lNek As Long
    lOd = ZaciatokKonta()
    If lOd = 0 Or iRok * 12 + iMes < lOd Then Exit Function
    If Not MaKonto(db, strOC) Then Exit Function
    lNek = CLng(Nz(DLookup("NekryteMin", TBL_NVM, KritOCRM(strOC, iRok * 12 + iMes)), 0))
    If lNek > 0 Then
        ChybaPredUzavretim = "Čerpané náhradné voľno je o " & mod_24_Nadcas.NcHM(lNek) & " viac, než je na konte. Zvýšte hodiny voľna (karta 6, Nadčasy mesiaca), " & _
                             "opravte prerušenie č. " & CISLO_VOLNO & " alebo doplňte konto (karta 6, Konto voľna)."
        Exit Function
    End If
    For m = lOd To iRok * 12 + iMes - 1
        If Not mod_18_Uzavierka.JeUzavrety(strOC, RokYM(m), MesYM(m)) Then
            If DCount("*", "DochadzkaDni", KritOC(strOC) & " AND Datum >= " & mod_00_Common.SqlDatum(DateSerial(RokYM(m), MesYM(m), 1)) & " AND Datum < " & _
                      mod_00_Common.SqlDatum(DateSerial(RokYM(m), MesYM(m) + 1, 1))) > 0 Or DCount("*", TBL_NVM, KritOCRM(strOC, m)) > 0 Then
                ChybaPredUzavretim = "Najprv uzavrite mesiac " & TextYM(m) & ". Zamestnanec má konto voľna, jeho zostatok sa prenáša z mesiaca na mesiac."
                Exit Function
            End If
        End If
    Next m
    lUz = UzavretyOd(strOC, iRok * 12 + iMes + 1)
    If lUz > 0 Then ChybaPredUzavretim = "Neskorší mesiac " & TextYM(lUz) & " je už uzavretý a konto voľna by mu zmenilo zostatok. Najprv ho otvorte."
End Function

Public Function ChybaPredOtvorenim(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long) As String
    Dim lOd As Long, lUz As Long
    lOd = ZaciatokKonta()
    If lOd = 0 Or iRok * 12 + iMes < lOd Then Exit Function
    If Not MaKonto(db, strOC) Then Exit Function
    lUz = UzavretyOd(strOC, iRok * 12 + iMes + 1)
    If lUz > 0 Then ChybaPredOtvorenim = "Zamestnanec má konto voľna, mesiace sa otvárajú od najnovšieho. Najprv otvorte " & TextYM(CLng(Nz(DMax("Rok*12+Mesiac", TBL_UZ, _
        "Stav = '" & mod_18_Uzavierka.UZ_UZAVRETY & "' AND " & KritOC(strOC)), lUz))) & "."
End Function

' Upozornenie na mesiac konta; n = počet položiek, ktoré bránia uzavretiu (blížiaca sa lehota je len informácia).
Public Function UpozornenieKonta(ByRef db As DAO.Database, ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long, ByRef n As Long) As String
    Dim rs As DAO.Recordset, s As String, lYM As Long
    n = 0
    If ZaciatokKonta() = 0 Or Not mod_00_Common.TabulkaExistujeDB(db, TBL_NVM) Then Exit Function
    lYM = iRok * 12 + iMes
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_NVM & " WHERE " & KritOCRM(strOC, lYM) & ";", dbOpenSnapshot)
    If Not rs.EOF Then
        If CLng(Nz(rs!NekryteMin, 0)) > 0 Then
            n = 1
            s = s & "  konto voľna: čerpané o " & mod_24_Nadcas.NcHM(rs!NekryteMin) & " viac, než je na konte" & vbCrLf
        End If
        If CLng(Nz(rs!LehotaMin, 0)) > 0 Then
            s = s & "  konto voľna: do " & Format$(DateSerial(RokYM(lYM + 1), MesYM(lYM + 1) + 1, 0), "d\. m\. yyyy") & " treba vyčerpať " & mod_24_Nadcas.NcHM(rs!LehotaMin) & _
                ", inak sa preplatí" & vbCrLf
        End If
    End If
    rs.Close
    UpozornenieKonta = s
End Function

'===============================================================================
' RUČNÉ ZÁZNAMY HR
'===============================================================================

Private Function ChybaZaznamu(ByVal strOC As String, ByVal lYM As Long) As String
    Dim lOd As Long
    lOd = ZaciatokKonta()
    If lOd = 0 Then ChybaZaznamu = "Konto sa nevedie. Najprv zadajte „Konto voľna od mesiaca“ (karta 5, Nastavenia nadčasov).": Exit Function
    If lYM < lOd Then ChybaZaznamu = "Konto sa vedie až od mesiaca " & TextYM(lOd) & ".": Exit Function
    If DCount("*", "Zamestnanci", KritOC(strOC)) = 0 Then ChybaZaznamu = "Osobné číslo " & strOC & " nie je v zozname zamestnancov.": Exit Function
    Call mod_18_Uzavierka.ResetCache
    If mod_18_Uzavierka.JeUzavrety(strOC, RokYM(lYM), MesYM(lYM)) Then
        ChybaZaznamu = "Mesiac " & TextYM(lYM) & " má zamestnanec uzavretý. " & _
                       IIf(lYM = lOd, "Počiatočný stav sa už meniť nedá, zadajte opravu v neuzavretom mesiaci.", "Zadajte záznam v neuzavretom mesiaci.")
    ElseIf UzavretyOd(strOC, lYM) > 0 Then
        ChybaZaznamu = "Zamestnanec má uzavretý neskorší mesiac " & TextYM(UzavretyOd(strOC, lYM)) & ", záznam by zmenil jeho zostatok."
    End If
End Function

'-------------------------------------------------------------------------------
' Počiatočný stav (strZdroj = "P", zapíše sa do prvého mesiaca konta) alebo oprava ("O", do mesiaca lZapis). lMin pri oprave môže byť záporné.
' Vráti chybovú správu, prázdna = OK.
'-------------------------------------------------------------------------------
Public Function UlozVklad(ByVal strOC As String, ByVal strZdroj As String, ByVal lZapis As Long, ByVal lVznik As Long, ByVal lDruh As Long, _
                          ByVal lMin As Long, ByVal strPozn As String) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, strE As String
    strOC = Trim$(strOC): strPozn = Trim$(strPozn)
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    If strZdroj = "P" Then lZapis = ZaciatokKonta()
    strE = ChybaZaznamu(strOC, lZapis)
    If Len(strE) > 0 Then UlozVklad = strE: Exit Function
    If lDruh < 1 Or lDruh > 3 Then UlozVklad = "Vyberte druh hodín.": Exit Function
    If lMin = 0 Or Abs(lMin) > 60000 Then UlozVklad = "Zadajte hodiny v tvare H:MM.": Exit Function
    If Len(strPozn) > 150 Then UlozVklad = "Poznámka môže mať najviac 150 znakov.": Exit Function
    If strZdroj = "P" Then
        If lMin < 0 Then UlozVklad = "Počiatočný stav nemôže byť záporný.": Exit Function
        If lVznik < 24001 Or lVznik >= lZapis Then UlozVklad = "Mesiac vzniku počiatočného stavu musí byť pred začiatkom konta (" & TextYM(lZapis) & ").": Exit Function
        If DCount("*", TBL_VKL, KritOC(strOC) & " AND Zdroj = 'P' AND VznikYM = " & lVznik & " AND Druh = " & lDruh) > 0 Then
            UlozVklad = "Počiatočný stav z " & TextYM(lVznik) & " tohto druhu už je zadaný. Najprv ho zmažte.": Exit Function
        End If
    Else
        If lVznik < 24001 Or lVznik > lZapis Then UlozVklad = "Mesiac vzniku nemôže byť po mesiaci opravy (" & TextYM(lZapis) & ").": Exit Function
        If Len(strPozn) < 5 Then UlozVklad = "Pri oprave zadajte dôvod (aspoň 5 znakov).": Exit Function
    End If
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_VKL & " WHERE ID = 0;", dbOpenDynaset)
    rs.AddNew
    rs!OsobneCislo = strOC
    rs!Zdroj = strZdroj
    rs!ZapisYM = lZapis
    rs!VznikYM = lVznik
    rs!Druh = lDruh
    rs!Minuty = lMin
    rs!Sadzba = SadzbaTeraz(lDruh)
    If Len(strPozn) > 0 Then rs!Poznamka = strPozn
    rs!Vytvoril = mod_00_Common.Uzivatel()
    rs!VytvoreneDna = Now
    rs.Update
    rs.Close
    Call PrepocitajKonto(db, strOC, RokYM(lZapis), MesYM(lZapis))
    Exit Function
Chyba:
    UlozVklad = "Záznam sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_26_KontoVolna.UlozVklad", "ERROR", Err.Description, "OC=" & strOC)
End Function

' Preplatiť skôr v mesiaci lZapis. lDruh 0 = všetky druhy, lMin -1 = celý zostatok (inak najviac toľko z každého druhu, od najstarších hodín).
Public Function UlozPreplatenie(ByVal strOC As String, ByVal lZapis As Long, ByVal lDruh As Long, ByVal lMin As Long, ByVal strPozn As String) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, strE As String
    strOC = Trim$(strOC): strPozn = Trim$(strPozn)
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strE = ChybaZaznamu(strOC, lZapis)
    If Len(strE) > 0 Then UlozPreplatenie = strE: Exit Function
    If lDruh = 0 And lMin >= 0 Then UlozPreplatenie = "Pri preplatení časti hodín vyberte druh. Pre celé konto nechajte hodiny prázdne.": Exit Function
    If lDruh < 0 Or lDruh > 3 Then UlozPreplatenie = "Vyberte druh hodín.": Exit Function
    If lMin = 0 Or lMin < -1 Or lMin > 60000 Then UlozPreplatenie = "Zadajte hodiny v tvare H:MM alebo nechajte prázdne (celý zostatok).": Exit Function
    If Len(strPozn) > 150 Then UlozPreplatenie = "Poznámka môže mať najviac 150 znakov.": Exit Function
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_PREP & " WHERE ID = 0;", dbOpenDynaset)
    rs.AddNew
    rs!OsobneCislo = strOC
    rs!ZapisYM = lZapis
    rs!Druh = lDruh
    rs!Minuty = lMin
    If Len(strPozn) > 0 Then rs!Poznamka = strPozn
    rs!Vytvoril = mod_00_Common.Uzivatel()
    rs!VytvoreneDna = Now
    rs.Update
    rs.Close
    Call PrepocitajKonto(db, strOC, RokYM(lZapis), MesYM(lZapis))
    Exit Function
Chyba:
    UlozPreplatenie = "Záznam sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_26_KontoVolna.UlozPreplatenie", "ERROR", Err.Description, "OC=" & strOC)
End Function

' strKluc = "V<ID>" (ručný vklad) alebo "R<ID>" (pokyn na preplatenie). Vráti chybovú správu, prázdna = OK.
Public Function ZmazZaznam(ByVal strKluc As String) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, strTab As String, lID As Long, strOC As String, lYM As Long, strE As String, strPopis As String
    strTab = IIf(Left$(strKluc, 1) = "V", TBL_VKL, IIf(Left$(strKluc, 1) = "R", TBL_PREP, ""))
    lID = CLng(Val(Mid$(strKluc, 2)))
    If Len(strTab) = 0 Or lID = 0 Then ZmazZaznam = "Zmazať sa dá len ručný záznam (počiatočný stav, oprava, preplatiť skôr).": Exit Function
    Set db = CurrentDb
    Set rs = db.OpenRecordset("SELECT * FROM " & strTab & " WHERE ID = " & lID & ";", dbOpenDynaset)
    If rs.EOF Then rs.Close: ZmazZaznam = "Záznam sa nenašiel.": Exit Function
    strOC = CStr(rs!OsobneCislo)
    lYM = CLng(rs!ZapisYM)
    strE = ChybaZaznamu(strOC, lYM)
    If Len(strE) > 0 Then rs.Close: ZmazZaznam = strE: Exit Function
    strPopis = strTab & ", mesiac " & TextYM(lYM) & ", druh " & CLng(rs!Druh) & ", minúty " & CLng(rs!Minuty)
    rs.Delete
    rs.Close
    Call mod_00_Common.ZapisLog("mod_26_KontoVolna.ZmazZaznam", "INFO", "Zmazaný ručný záznam konta voľna: " & strPopis, "OC=" & strOC)
    Call PrepocitajKonto(db, strOC, RokYM(lYM), MesYM(lYM))
    Exit Function
Chyba:
    ZmazZaznam = "Záznam sa nepodarilo zmazať: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_26_KontoVolna.ZmazZaznam", "ERROR", Err.Description)
End Function

'===============================================================================
' HODNOTY PRE ZOSTAVY A EDITOR
'===============================================================================

Private Function PoleKonta(ByVal strVyraz As String, ByVal vOC As Variant, ByVal iRok As Long, ByVal iMes As Long) As Long
    On Error Resume Next
    PoleKonta = CLng(Nz(DLookup(strVyraz, TBL_NVM, KritOCRM(CStr(Nz(vOC, "")), iRok * 12 + iMes)), 0))
End Function

Private Function HM2(ByVal lMin As Long) As String
    HM2 = Format$(lMin \ 60, "00") & ":" & Format$(lMin Mod 60, "00")
End Function

' "NV z m.m." a "Prenos NV"
Public Function NvZaciatok(ByVal vOC As Variant, ByVal iRok As Long, ByVal iMes As Long) As String
    NvZaciatok = HM2(PoleKonta("ZaciatokMin", vOC, iRok, iMes))
End Function

Public Function NvKoniec(ByVal vOC As Variant, ByVal iRok As Long, ByVal iMes As Long) As String
    NvKoniec = HM2(PoleKonta("KoniecMin", vOC, iRok, iMes))
End Function

' Minúty voľna za nadčas, ktoré sa v mesiaci preplatia (bez sviatku, ten je príplatok).
Public Function NvPreplatene(ByVal vOC As Variant, ByVal iRok As Long, ByVal iMes As Long) As Long
    NvPreplatene = PoleKonta("Prep1Min + Prep2Min", vOC, iRok, iMes)
End Function
