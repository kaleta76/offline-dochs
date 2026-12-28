Attribute VB_Name = "mod_UI_KontoVolna"
'@Verzia 1.0.1
Option Compare Database
Option Explicit

' ==============================================================================
' MODUL: mod_UI_KontoVolna
' POPIS: Okno Konto voľna (frmKontoVolna, karta 6): zostatky zamestnancov v mesiaci, záznamy konta vybraného zamestnanca,
'        počiatočný stav, oprava a skoršie preplatenie. Logika je v module mod_26_KontoVolna.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - Kv_OtvorUI / Kv_ObnovUI / Kv_VyberUI / Kv_UlozUI / Kv_ZmazUI / Kv_PrepocitajUI / Kv_ZavriUI
' ==============================================================================

Private Const FRM_KV As String = "frmKontoVolna"
Private Const VERZIA_KV As String = "1.1"
Private Const KLUC_VER_KV As String = "KontoVolnaFormVerzia"
Private Const FARBA_NADPIS As Long = 5905935         ' RGB(15, 30, 90)
Private Const NADPIS_KV As String = "Konto voľna"

Private Sub HlavickaZoznamu(ByVal strTmp As String, ByVal lY As Long, ByVal vNazvy As Variant, ByVal vSirky As Variant)
    Dim i As Long, lX As Long, ctl As Control
    lX = 300
    For i = 0 To UBound(vNazvy)
        Set ctl = mod_UI_Spolocne.DlgPopisok(strTmp, "", lX, lY, CLng(vSirky(i)), 250, CStr(vNazvy(i)), 8, True)
        ctl.BackStyle = 1
        ctl.BackColor = RGB(215, 222, 238)
        lX = lX + CLng(vSirky(i))
    Next i
End Sub

Private Sub ZoznamKv(ByVal strTmp As String, ByVal strNazov As String, ByVal lY As Long, ByVal lH As Long, ByVal vSirky As Variant, ByVal strAkcia As String)
    Dim ctl As Control, i As Long, s As String
    s = "0"
    For i = 0 To UBound(vSirky)
        s = s & ";" & CLng(vSirky(i))
    Next i
    Set ctl = CreateControl(strTmp, acListBox, acDetail, "", "", 300, lY, 13700, lH)
    ctl.Name = strNazov
    ctl.ColumnCount = UBound(vSirky) + 2
    ctl.ColumnWidths = s
    ctl.BoundColumn = 1
    ctl.ColumnHeads = False
    ctl.RowSourceType = "Value List"
    ctl.FontName = mod_UI_Spolocne.UI_PISMO
    ctl.FontSize = 9
    If Len(strAkcia) > 0 Then ctl.AfterUpdate = strAkcia
End Sub

Private Sub VytvorOkno()
    Dim frm As Form, t As String, ctl As Control, vS As Variant
    Call mod_UI_Spolocne.DlgZmazFormular(FRM_KV)
    Set frm = mod_UI_Spolocne.DlgNovyFormular("Konto voľna", 14300, 8900, t)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 80, 13700, 380, "Konto náhradného voľna", 13, True, FARBA_NADPIS)
    Call mod_UI_Spolocne.DlgPopisok(t, "lblKvInfo", 300, 480, 13700, 700, "", 9, False, RGB(60, 60, 60))
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 1260, 900, 300, "Mesiac:", 10, True)
    Call mod_UI_Spolocne.DlgVyber(t, "cboKvMesiac", 1250, 1220, 2400, mod_UI_Spolocne.ZoznamMesiacovRowSource(), "=Kv_ObnovUI()")
    vS = Array(1000, 2700, 1100, 1100, 1100, 1100, 1100, 1100, 1100, 1100, 1200)
    Call HlavickaZoznamu(t, 1650, Array("Os. číslo", "Zamestnanec", "Začiatok", "Vznik", "Ručne", "Čerpané", "Preplatené", "Zost. PD", "Zost. SO, NE", "Zost. sviatok", "Do lehoty"), vS)
    Call ZoznamKv(t, "lstKvZoznam", 1900, 2350, vS, "=Kv_VyberUI()")

    Call mod_UI_Spolocne.DlgPopisok(t, "lblKvKto", 300, 4350, 13700, 300, "Záznamy konta: vyberte zamestnanca", 10, True, FARBA_NADPIS)
    vS = Array(2600, 1300, 1300, 1800, 1200, 5500)
    Call HlavickaZoznamu(t, 4680, Array("Záznam", "V mesiaci", "Vznik", "Druh", "Hodiny", "Poznámka"), vS)
    Call ZoznamKv(t, "lstKvZaznamy", 4930, 1900, vS, "")

    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 6990, 900, 300, "Os. číslo:", 9)
    Call mod_UI_Spolocne.DlgPole(t, "txtKvOC", 1200, 6950, 1200)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 2550, 6990, 800, 300, "Záznam:", 9)
    Call mod_UI_Spolocne.DlgVyber(t, "cboKvTyp", 3350, 6950, 2300, "P;počiatočný stav;O;oprava;R;preplatiť skôr")
    Call mod_UI_Spolocne.DlgPopisok(t, "", 5800, 6990, 1600, 300, "Vznik (M.RRRR):", 9)
    Set ctl = mod_UI_Spolocne.DlgPole(t, "txtKvVznik", 7450, 6950, 1100)
    ctl.ControlTipText = "Mesiac, v ktorom sa nadčas odpracoval. Pri preplatení sa nezadáva."
    Call mod_UI_Spolocne.DlgPopisok(t, "", 8700, 6990, 600, 300, "Druh:", 9)
    Call mod_UI_Spolocne.DlgVyber(t, "cboKvDruh", 9300, 6950, 2300, "1;nadčas pracovný deň;2;nadčas sobota, nedeľa;3;sviatok;0;všetky (preplatiť)")
    Call mod_UI_Spolocne.DlgPopisok(t, "", 11750, 6990, 1300, 300, "Hodiny (H:MM):", 9)
    Set ctl = mod_UI_Spolocne.DlgPole(t, "txtKvHodiny", 13050, 6950, 950)
    ctl.ControlTipText = "Oprava môže byť záporná (-1:30). Pri preplatení prázdne = celý zostatok."
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 7410, 1500, 300, "Poznámka, dôvod:", 9)
    Call mod_UI_Spolocne.DlgPole(t, "txtKvPozn", 1900, 7370, 12100)

    Set ctl = mod_UI_Spolocne.DlgTlacidlo(t, "btnKvUloz", 300, 7830, 2300, "&Uložiť záznam", "=Kv_UlozUI()", True, 430)
    ctl.Default = True
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnKvZmaz", 2750, 7830, 2800, "&Zmazať vybraný záznam", "=Kv_ZmazUI()", False, 430)
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnKvPrepocet", 5700, 7830, 2500, "&Prepočítať konto", "=Kv_PrepocitajUI()", False, 430)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(t, "btnKvZavri", 12100, 7830, 1900, "Za&vrieť", "=Kv_ZavriUI()", False, 430)
    ctl.Cancel = True
    Call mod_UI_Spolocne.DlgPopisok(t, "lblKvStav", 300, 8350, 13700, 450, "", 9, False, RGB(0, 100, 0))
    Call mod_UI_Spolocne.DlgUlozFormular(frm, t, FRM_KV)
End Sub

Private Function Bunka(ByVal s As String) As String
    Bunka = Chr$(34) & Replace(Replace(Replace(s, Chr$(34), "'"), ";", ","), vbCrLf, " ") & Chr$(34) & ";"
End Function

Private Function BezKonca(ByVal s As String) As String
    If Len(s) > 0 Then BezKonca = Left$(s, Len(s) - 1)
End Function

Private Sub HlasKv(ByVal strKde As String)
    Call mod_00_Common.ZapisLog("mod_UI_KontoVolna." & strKde, "ERROR", Err.Description)
    MsgBox "Akcia sa nepodarila: " & Err.Description, vbExclamation, NADPIS_KV
End Sub

Private Function MenoKv(ByVal strOC As String) As String
    MenoKv = Trim$(CStr(Nz(DLookup("Nz(Priezvisko,'') & ' ' & Nz(Meno,'')", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOC)), "")))
End Function

Private Function VybranyMesiac() As Long
    Dim lRok As Long, lMes As Long
    If mod_UI_Spolocne.ObdobieZVyberu(Forms(FRM_KV)!cboKvMesiac, lRok, lMes) Then VybranyMesiac = lRok * 12 + lMes
End Function

Public Function Kv_OtvorUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, lRok As Long, lMes As Long, d As Date
    Call mod_24_Nadcas.ZabezpecTabulky(CurrentDb)
    Call mod_26_KontoVolna.ZabezpecTabulky(CurrentDb)
    If mod_00_Common.GetNastavenie(KLUC_VER_KV, "") <> VERZIA_KV Or Not mod_00_Common.FormularExistujeDB(FRM_KV) Then
        Call VytvorOkno
        Call mod_00_Common.SetNastavenie(KLUC_VER_KV, VERZIA_KV, "Verzia okna Konto voľna")
    End If
    If mod_00_Common.FormIsOpen("frmHlavnaKonzola") Then Call mod_UI_Spolocne.ObdobieZVyberu(Forms!frmHlavnaKonzola!cboVypocetObdobie, lRok, lMes)
    If lRok = 0 Or lMes = 0 Then
        d = DateAdd("m", -1, Date)
        lRok = Year(d): lMes = Month(d)
    End If
    If mod_00_Common.FormIsOpen(FRM_KV) Then DoCmd.Close acForm, FRM_KV, acSaveNo
    DoCmd.OpenForm FRM_KV, acNormal
    Set frm = Forms(FRM_KV)
    Call mod_UI_Spolocne.NastavVyberMesiaca(frm!cboKvMesiac, lRok, lMes)
    frm!cboKvTyp = "P"
    frm!lblKvStav.Caption = ""
    Kv_OtvorUI = Kv_ObnovUI()
    Exit Function
Chyba:
    Call HlasKv("Kv_OtvorUI")
End Function

Public Function Kv_ObnovUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, rs As DAO.Recordset, s As String, lYM As Long, strOC As String, strHlava As String, lZac As Long
    Set frm = Forms(FRM_KV)
    lYM = VybranyMesiac()
    If lYM = 0 Then Exit Function
    lZac = mod_26_KontoVolna.ZaciatokKonta()
    If lZac = 0 Then
        strHlava = "Konto sa zatiaľ nevedie. Zadajte „Konto voľna od mesiaca“ na karte 5, Nastavenia nadčasov. Potom sem zadajte voľno nazbierané skôr ako počiatočný stav."
    Else
        strHlava = "Konto sa vedie od " & mod_26_KontoVolna.TextYM(lZac) & ". Vznik sa preberá z okna Nadčasy mesiaca, čerpanie z prerušenia č. " & mod_26_KontoVolna.CISLO_VOLNO & _
                   ". Hodiny sa dajú čerpať do konca druhého mesiaca po vzniku, zvyšok sa preplatí vo výkaze toho mesiaca. „Do lehoty“ = hodiny, ktoré treba vyčerpať do konca nasledujúceho mesiaca."
    End If
    frm!lblKvInfo.Caption = strHlava
    Set rs = CurrentDb.OpenRecordset("SELECT * FROM NVMesiac WHERE Rok = " & mod_26_KontoVolna.RokYM(lYM) & " AND Mesiac = " & mod_26_KontoVolna.MesYM(lYM) & " ORDER BY OsobneCislo;", dbOpenSnapshot)
    Do While Not rs.EOF
        strOC = CStr(Nz(rs!OsobneCislo, ""))
        s = s & Bunka(strOC) & Bunka(strOC) & Bunka(MenoKv(strOC)) & Bunka(NcHM(rs!ZaciatokMin)) & _
            Bunka(NcHM(CLng(Nz(rs!Vznik1Min, 0)) + CLng(Nz(rs!Vznik2Min, 0)) + CLng(Nz(rs!Vznik3Min, 0)))) & Bunka(NcHM(rs!RucneMin)) & _
            Bunka(NcHM(rs!CerpaneMin) & IIf(CLng(Nz(rs!NekryteMin, 0)) > 0, " (chýba " & NcHM(rs!NekryteMin) & ")", "")) & _
            Bunka(NcHM(CLng(Nz(rs!Prep1Min, 0)) + CLng(Nz(rs!Prep2Min, 0)) + CLng(Nz(rs!Prep3Min, 0)))) & _
            Bunka(NcHM(rs!Koniec1Min)) & Bunka(NcHM(rs!Koniec2Min)) & Bunka(NcHM(rs!Koniec3Min)) & Bunka(NcHM(rs!LehotaMin))
        rs.MoveNext
    Loop
    rs.Close
    frm!lstKvZoznam.RowSource = BezKonca(s)
    frm!lstKvZoznam.Value = Null
    frm!lstKvZaznamy.RowSource = ""
    frm!lblKvKto.Caption = "Záznamy konta: vyberte zamestnanca"
    Kv_ObnovUI = True
    Exit Function
Chyba:
    Call HlasKv("Kv_ObnovUI")
End Function

Private Function NazovDruhuKv(ByVal lDruh As Long) As String
    NazovDruhuKv = Choose(lDruh + 1, "všetky", "nadčas PD", "nadčas SO, NE", "sviatok")
End Function

' Ručné záznamy a pohyby zamestnanca od najnovších. Kľúč: V = vklad, R = pokyn na preplatenie, X = vypočítaný pohyb (nedá sa zmazať).
Private Sub NaplnZaznamy(ByVal strOC As String)
    Dim rs As DAO.Recordset, s As String, strKrit As String
    strKrit = " WHERE OsobneCislo = " & mod_00_Common.SqlText(strOC)
    Set rs = CurrentDb.OpenRecordset("SELECT 'V' & ID AS K, IIf(Zdroj='P','počiatočný stav','oprava') AS T, ZapisYM AS YM, VznikYM AS VZ, Druh AS D, Minuty AS MI, Poznamka AS PZ, 1 AS P FROM NVVklady" & strKrit & _
        " UNION ALL SELECT 'R' & ID, 'pokyn: preplatiť skôr', ZapisYM, 0, Druh, Minuty, Poznamka, 2 FROM NVPreplatenia" & strKrit & _
        " UNION ALL SELECT 'X' & ID, IIf(Typ=1,'čerpanie','preplatené'), Rok*12+Mesiac, VznikYM, Druh, -Minuty, '', 3 FROM NVPohyby" & strKrit & _
        " ORDER BY 3 DESC, 8, 4;", dbOpenSnapshot)
    Do While Not rs.EOF And Len(s) < 28000        ' zoznam hodnôt má obmedzenú dĺžku
        s = s & Bunka(CStr(rs!K)) & Bunka(CStr(rs!T)) & Bunka(mod_26_KontoVolna.TextYM(CLng(rs!YM))) & Bunka(IIf(CLng(rs!VZ) > 0, mod_26_KontoVolna.TextYM(IIf(CLng(rs!VZ) > 0, CLng(rs!VZ), 1)), "")) & _
            Bunka(NazovDruhuKv(CLng(rs!D))) & Bunka(IIf(Left$(CStr(rs!K), 1) = "R" And CLng(rs!MI) < 0, "všetko", NcHM(rs!MI))) & Bunka(CStr(Nz(rs!PZ, "")))
        rs.MoveNext
    Loop
    rs.Close
    Forms(FRM_KV)!lstKvZaznamy.RowSource = BezKonca(s)
    Forms(FRM_KV)!lblKvKto.Caption = "Záznamy konta: " & strOC & "  " & MenoKv(strOC)
End Sub

Public Function Kv_VyberUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, strOC As String, lYM As Long, n As Long
    Set frm = Forms(FRM_KV)
    strOC = CStr(Nz(frm!lstKvZoznam.Value, ""))
    lYM = VybranyMesiac()
    If Len(strOC) = 0 Or lYM = 0 Then Exit Function
    Call NaplnZaznamy(strOC)
    frm!txtKvOC = strOC
    frm!lblKvStav.Caption = Trim$(mod_26_KontoVolna.UpozornenieKonta(CurrentDb, strOC, mod_26_KontoVolna.RokYM(lYM), mod_26_KontoVolna.MesYM(lYM), n))
    Kv_VyberUI = True
    Exit Function
Chyba:
    Call HlasKv("Kv_VyberUI")
End Function

Public Function Kv_UlozUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, strOC As String, strTyp As String, strH As String, lMin As Long, lVznik As Long, lDruh As Long, lYM As Long, bZaporne As Boolean, strE As String, strPozn As String
    Set frm = Forms(FRM_KV)
    strOC = Trim$(CStr(Nz(frm!txtKvOC.Value, "")))
    strTyp = CStr(Nz(frm!cboKvTyp.Value, ""))
    strH = Replace(Trim$(CStr(Nz(frm!txtKvHodiny.Value, ""))), " ", "")
    strPozn = CStr(Nz(frm!txtKvPozn.Value, ""))
    lYM = VybranyMesiac()
    If Len(strOC) = 0 Or Len(strTyp) = 0 Then MsgBox "Zadajte osobné číslo a druh záznamu.", vbExclamation, NADPIS_KV: Exit Function
    If IsNull(frm!cboKvDruh.Value) Then MsgBox "Vyberte druh hodín.", vbExclamation, NADPIS_KV: Exit Function
    lDruh = CLng(frm!cboKvDruh.Value)
    If strTyp = "R" And Len(strH) = 0 Then
        lMin = -1
    Else
        bZaporne = (Left$(strH, 1) = "-")
        If bZaporne Then strH = Mid$(strH, 2)
        lMin = mod_24_Nadcas.CitajHM(strH)
        If lMin <= 0 Or (bZaporne And strTyp <> "O") Then MsgBox "Zadajte hodiny v tvare H:MM, napríklad 2:00. Záporná môže byť len oprava.", vbExclamation, NADPIS_KV: Exit Function
        If bZaporne Then lMin = -lMin
    End If
    If strTyp = "R" Then
        strE = mod_26_KontoVolna.UlozPreplatenie(strOC, lYM, lDruh, lMin, strPozn)
    Else
        lVznik = mod_26_KontoVolna.CitajMesiac(CStr(Nz(frm!txtKvVznik.Value, "")))
        If lVznik < 0 Then MsgBox "Zadajte mesiac vzniku v tvare M.RRRR, napríklad 11.2026.", vbExclamation, NADPIS_KV: Exit Function
        strE = mod_26_KontoVolna.UlozVklad(strOC, strTyp, lYM, lVznik, lDruh, lMin, strPozn)
    End If
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS_KV: Exit Function
    If strTyp = "P" Then
        lYM = mod_26_KontoVolna.ZaciatokKonta()   ' počiatočný stav patrí do prvého mesiaca konta
        Call mod_UI_Spolocne.NastavVyberMesiaca(frm!cboKvMesiac, mod_26_KontoVolna.RokYM(lYM), mod_26_KontoVolna.MesYM(lYM))
    End If
    Call Kv_ObnovUI
    frm!lstKvZoznam.Value = strOC
    Call NaplnZaznamy(strOC)
    frm!txtKvHodiny = Null
    frm!lblKvStav.Caption = "Záznam je uložený. Záznam o dochádzke a výkaz neuzavretých mesiacov vytlačte znova."
    Kv_UlozUI = True
    Exit Function
Chyba:
    Call HlasKv("Kv_UlozUI")
End Function

Public Function Kv_ZmazUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, strK As String, strOC As String, strE As String
    Set frm = Forms(FRM_KV)
    strK = CStr(Nz(frm!lstKvZaznamy.Value, ""))
    strOC = CStr(Nz(frm!txtKvOC.Value, ""))
    If Len(strK) = 0 Then MsgBox "Vyberte záznam v dolnom zozname.", vbExclamation, NADPIS_KV: Exit Function
    If Left$(strK, 1) <> "X" Then
        If MsgBox("Zmazať vybraný záznam konta?", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS_KV) <> vbYes Then Exit Function
    End If
    strE = mod_26_KontoVolna.ZmazZaznam(strK)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS_KV: Exit Function
    Call Kv_ObnovUI
    If Len(strOC) > 0 Then Call NaplnZaznamy(strOC)
    frm!lblKvStav.Caption = "Záznam je zmazaný."
    Kv_ZmazUI = True
    Exit Function
Chyba:
    Call HlasKv("Kv_ZmazUI")
End Function

' Prepočíta konto všetkých zamestnancov, ktorí niečo na konte majú alebo mali. Dochádzku neprepočítava.
Public Function Kv_PrepocitajUI() As Boolean
    On Error GoTo Chyba
    Dim rs As DAO.Recordset, db As DAO.Database, lYM As Long, n As Long
    lYM = VybranyMesiac()
    If lYM = 0 Then Exit Function
    Set db = CurrentDb
    DoCmd.Hourglass True
    Call mod_18_Uzavierka.ResetCache
    Set rs = db.OpenRecordset("SELECT OsobneCislo FROM NVVklady UNION SELECT OsobneCislo FROM NVMesiac UNION SELECT OsobneCislo FROM NadcasMesiac WHERE Nz(NV1Hod,0) + Nz(NV2Hod,0) + Nz(NVSviatokHod,0) > 0" & _
                              " UNION SELECT OsobneCislo FROM DochadzkaIntervaly WHERE CisloPreruseni = " & mod_26_KontoVolna.CISLO_VOLNO & ";", dbOpenSnapshot)
    Do While Not rs.EOF
        Call mod_26_KontoVolna.PrepocitajKonto(db, CStr(rs!OsobneCislo), mod_26_KontoVolna.RokYM(lYM), mod_26_KontoVolna.MesYM(lYM))
        n = n + 1
        rs.MoveNext
    Loop
    rs.Close
    DoCmd.Hourglass False
    Call Kv_ObnovUI
    Forms(FRM_KV)!lblKvStav.Caption = "Prepočítané kontá: " & n & ". Uzavreté mesiace sa nemenia."
    Kv_PrepocitajUI = True
    Exit Function
Chyba:
    DoCmd.Hourglass False
    Call HlasKv("Kv_PrepocitajUI")
End Function

Public Function Kv_ZavriUI() As Boolean
    On Error Resume Next
    DoCmd.Close acForm, FRM_KV, acSaveNo
    Kv_ZavriUI = True
End Function
