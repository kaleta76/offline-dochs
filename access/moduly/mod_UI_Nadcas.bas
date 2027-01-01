Attribute VB_Name = "mod_UI_Nadcas"
'@Verzia 1.1.4
Option Compare Database
Option Explicit

' ==============================================================================
' MODUL: mod_UI_Nadcas
' POPIS: Okná nariadeného nadčasu: Príkazy na nadčas (frmNadcasPrikazy), Nadčasy mesiaca (frmNadcasMesiac) a Nastavenia
'        nadčasov (frmNadcasNastavenia). Logika je v module mod_24_Nadcas, tlačová zostava v mod_25_NadcasVykaz.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - Np_OtvorUI / Np_ObnovUI / Np_VyberUI / Np_NovyUI / Np_UlozUI / Np_ZrusUI / Np_ZavriUI          : Príkazy na nadčas.
' - Nm_OtvorUI / Nm_ObnovUI / Nm_VyberUI / Nm_UlozUI / Nm_PrepocitajUI / Nm_TlacUI / Nm_TlacVsetkoUI / Nm_ZavriUI : Nadčasy mesiaca.
' - Nn_OtvorUI / Nn_ObnovUI / Nn_VyberUI / Nn_UlozUI / Nn_PredvoleneUI / Nn_ZavriUI                : Nastavenia nadčasov.
' ==============================================================================

Private Const FRM_NP As String = "frmNadcasPrikazy"
Private Const FRM_NM As String = "frmNadcasMesiac"
Private Const FRM_NN As String = "frmNadcasNastavenia"
Private Const VERZIA_NC As String = "1.4"
Private Const KLUC_VER_NC As String = "NadcasFormVerzia"
Private Const FARBA_NADPIS As Long = 5905935         ' RGB(15, 30, 90)
Private Const NADPIS_MSG As String = "Nariadený nadčas"

'===============================================================================
' SPOLOČNÉ
'===============================================================================

Private Sub Hlavicka(ByVal strTmp As String, ByVal lY As Long, ByVal vNazvy As Variant, ByVal vSirky As Variant)
    Dim i As Long, lX As Long, ctl As Control
    lX = 300
    For i = 0 To UBound(vNazvy)
        Set ctl = mod_UI_Spolocne.DlgPopisok(strTmp, "", lX, lY, CLng(vSirky(i)), 250, CStr(vNazvy(i)), 8, True)
        ctl.BackStyle = 1
        ctl.BackColor = RGB(215, 222, 238)
        lX = lX + CLng(vSirky(i))
    Next i
End Sub

Private Sub Zoznam(ByVal strTmp As String, ByVal strNazov As String, ByVal lY As Long, ByVal lW As Long, ByVal lH As Long, ByVal vSirky As Variant, _
                   ByVal lVyber As Long, ByVal strAkcia As String)
    Dim ctl As Control, i As Long, s As String
    s = "0"
    For i = 0 To UBound(vSirky)
        s = s & ";" & CLng(vSirky(i))
    Next i
    Set ctl = CreateControl(strTmp, acListBox, acDetail, "", "", 300, lY, lW, lH)
    ctl.Name = strNazov
    ctl.MultiSelect = lVyber
    ctl.ColumnCount = UBound(vSirky) + 2
    ctl.ColumnWidths = s
    ctl.BoundColumn = 1
    ctl.ColumnHeads = False
    ctl.RowSourceType = "Value List"
    ctl.FontName = mod_UI_Spolocne.UI_PISMO
    ctl.FontSize = 9
    ctl.AfterUpdate = strAkcia
End Sub

Private Function Bunka(ByVal s As String) As String
    Bunka = Chr$(34) & Replace(Replace(Replace(s, Chr$(34), "'"), ";", ","), vbCrLf, " ") & Chr$(34) & ";"
End Function

' ČISTÁ: krátky text do stĺpca Upozornenie: prvá položka bez vysvetlenia, najviac 42 znakov, a počet ďalších (+n).
Private Function SkratkaUpozornenia(ByVal strText As String) As String
    Dim s As String, v As Variant, lDalsie As Long, lPos As Long, strPlus As String
    For Each v In Split(strText, vbCrLf)
        If Len(Trim$(CStr(v))) > 0 Then
            If Len(s) = 0 Then s = Trim$(CStr(v)) Else lDalsie = lDalsie + 1
        End If
    Next v
    lPos = InStr(s, " - ")
    If lPos > 0 Then s = Left$(s, lPos - 1)
    s = Replace(s, "označený nadčas bez príkazu", "bez príkazu")
    If lDalsie > 0 Then strPlus = " (+" & lDalsie & ")"
    If Len(s) + Len(strPlus) > 42 Then s = RTrim$(Left$(s, 39 - Len(strPlus))) & "..."
    SkratkaUpozornenia = s & strPlus
End Function

' ČISTÁ: text pod zoznamom, najviac 4 riadky po 170 znakov; ak sa nezmestí, povie, kde je celý.
Private Function TextPodZoznam(ByVal strText As String) As String
    Const ZNAKOV As Long = 170
    Const DALSIE As String = " ... (celý text: Kontrola pred uzávierkou)"
    Dim s As String, v As Variant, lVolne As Long, lR As Long, strR As String
    lVolne = 4
    For Each v In Split(strText, vbCrLf)
        strR = RTrim$(CStr(v))
        If Len(strR) > 0 Then
            lR = (Len(strR) - 1) \ ZNAKOV + 1
            If lR > lVolne Then
                If lVolne > 0 Then
                    s = s & IIf(Len(s) > 0, vbCrLf, "") & Left$(strR, lVolne * ZNAKOV - Len(DALSIE)) & DALSIE
                Else
                    s = Left$(s, Len(s) - IIf(Len(s) > Len(DALSIE), Len(DALSIE), 0)) & DALSIE
                End If
                Exit For
            End If
            s = s & IIf(Len(s) > 0, vbCrLf, "") & strR
            lVolne = lVolne - lR
        End If
    Next v
    TextPodZoznam = s
End Function

Private Function BezKonca(ByVal s As String) As String
    If Len(s) > 0 Then BezKonca = Left$(s, Len(s) - 1)
End Function

Private Function DatumText(ByVal d As Date) As String
    DatumText = Day(d) & "." & Month(d) & "." & Year(d)
End Function

' "d.m.rrrr" na dátum, nezávisle od regionálnych nastavení Windows.
Private Function CitajDatum(ByVal vText As Variant, ByRef d As Date) As Boolean
    Dim a() As String, lD As Long, lM As Long, lR As Long
    a = Split(Replace(Trim$(CStr(Nz(vText, ""))), " ", ""), ".")
    If UBound(a) <> 2 Then Exit Function
    lD = CLng(Val(a(0))): lM = CLng(Val(a(1))): lR = CLng(Val(a(2)))
    If lR < 2000 Or lR > 2100 Or lM < 1 Or lM > 12 Or lD < 1 Or lD > 31 Then Exit Function
    d = DateSerial(lR, lM, lD)
    CitajDatum = (Day(d) = lD)
End Function

Private Function MenoZam(ByVal strOC As String) As String
    MenoZam = Trim$(CStr(Nz(DLookup("Nz(Priezvisko,'') & ' ' & Nz(Meno,'')", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOC)), "")))
End Function

Private Sub MesiacKarty(ByRef lRok As Long, ByRef lMes As Long)
    Dim d As Date
    On Error Resume Next
    If mod_00_Common.FormIsOpen("frmHlavnaKonzola") Then Call mod_UI_Spolocne.ObdobieZVyberu(Forms!frmHlavnaKonzola!cboVypocetObdobie, lRok, lMes)
    If lRok = 0 Or lMes = 0 Then
        d = DateAdd("m", -1, Date)
        lRok = Year(d): lMes = Month(d)
    End If
End Sub

Private Function OtvorOkno(ByVal strFrm As String) As Form
    Call mod_24_Nadcas.ZabezpecTabulky(CurrentDb)
    Call mod_26_KontoVolna.ZabezpecTabulky(CurrentDb)
    If mod_00_Common.GetNastavenie(KLUC_VER_NC, "") <> VERZIA_NC Or Not mod_00_Common.FormularExistujeDB(strFrm) Then
        Call VytvorPrikazy
        Call VytvorMesiac
        Call VytvorNastavenia
        Call mod_00_Common.SetNastavenie(KLUC_VER_NC, VERZIA_NC, "Verzia okien nariadeného nadčasu")
    End If
    If mod_00_Common.FormIsOpen(strFrm) Then DoCmd.Close acForm, strFrm, acSaveNo
    DoCmd.OpenForm strFrm, acNormal
    Set OtvorOkno = Forms(strFrm)
End Function

Private Sub Hlas(ByVal strKde As String)
    Call mod_00_Common.ZapisLog("mod_UI_Nadcas." & strKde, "ERROR", Err.Description)
    MsgBox "Akcia sa nepodarila: " & Err.Description, vbExclamation, NADPIS_MSG
End Sub

'===============================================================================
' PRÍKAZY NA NADČAS
'===============================================================================

Private Sub VytvorPrikazy()
    Dim frm As Form, t As String, ctl As Control, vS As Variant
    Call mod_UI_Spolocne.DlgZmazFormular(FRM_NP)
    Set frm = mod_UI_Spolocne.DlgNovyFormular("Príkazy na nadčas", 11900, 8300, t)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 100, 11300, 400, "Príkazy na nadčas", 13, True, FARBA_NADPIS)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 540, 11300, 700, _
        "Nadčas a príplatky sa počítajú len v dňoch s platným príkazom. Zamestnanec v ten deň označí nadčas tlačidlom Nadčas; bez príkazu je to bežná práca. " & _
        "Číslo spisu možno doplniť neskôr, bez neho sa mesiac neuzavrie. Po zmene príkazu mesiac prepočítajte.", 9, False, RGB(60, 60, 60))
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 1340, 900, 300, "Mesiac:", 10, True)
    Call mod_UI_Spolocne.DlgVyber(t, "cboNpMesiac", 1250, 1300, 2400, mod_UI_Spolocne.ZoznamMesiacovRowSource(), "=Np_ObnovUI()")
    vS = Array(1000, 2500, 1200, 1200, 1700, 2300, 1300)
    Call Hlavicka(t, 1760, Array("Os. číslo", "Zamestnanec", "Od", "Do", "Číslo spisu", "Dôvod", "Stav"), vS)
    Call Zoznam(t, "lstNpZoznam", 2020, 11300, 2900, vS, 0, "=Np_VyberUI()")

    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 5130, 1700, 300, "Osobné čísla:")
    Set ctl = mod_UI_Spolocne.DlgPole(t, "txtNpOC", 2050, 5090, 5000)
    ctl.ControlTipText = "Jedno alebo viac čísel (čiarka, medzera, rozsah 1001-1010). Pri viacerých sa vytvorí príkaz pre každého."
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 5530, 1700, 300, "Od (d.m.rrrr):")
    Call mod_UI_Spolocne.DlgPole(t, "txtNpOd", 2050, 5490, 1500)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 3800, 5530, 500, 300, "do:")
    Call mod_UI_Spolocne.DlgPole(t, "txtNpDo", 4350, 5490, 1500)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 6200, 5530, 1500, 300, "Číslo spisu:")
    Call mod_UI_Spolocne.DlgPole(t, "txtNpSpis", 7750, 5490, 3850)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 5930, 1700, 300, "Dôvod:")
    Call mod_UI_Spolocne.DlgPole(t, "txtNpDovod", 2050, 5890, 9550)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 6330, 5000, 300, "Prestávku vo voľný deň a vo sviatok odpočítať:")
    Call mod_UI_Spolocne.DlgVyber(t, "cboNpPrest", 5400, 6290, 2400, "x;podľa nastavenia;1;áno;0;nie")

    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNpNovy", 300, 6850, 1700, "&Nový", "=Np_NovyUI()", False, 450)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(t, "btnNpUloz", 2150, 6850, 2200, "&Uložiť príkaz", "=Np_UlozUI()", True, 450)
    ctl.Default = True
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNpZrus", 4500, 6850, 2200, "&Zrušiť príkaz", "=Np_ZrusUI()", False, 450)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(t, "btnNpZavri", 9700, 6850, 1900, "Za&vrieť", "=Np_ZavriUI()", False, 450)
    ctl.Cancel = True
    Call mod_UI_Spolocne.DlgPopisok(t, "lblNpStav", 300, 7450, 11300, 600, "", 9, False, RGB(0, 100, 0))
    Set ctl = mod_UI_Spolocne.DlgPole(t, "txtNpID", 10800, 1300, 800)
    ctl.Visible = False
    Call mod_UI_Spolocne.DlgUlozFormular(frm, t, FRM_NP)
End Sub

Public Function Np_OtvorUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, lRok As Long, lMes As Long
    Call MesiacKarty(lRok, lMes)
    Set frm = OtvorOkno(FRM_NP)
    Call mod_UI_Spolocne.NastavVyberMesiaca(frm!cboNpMesiac, lRok, lMes)
    frm!lblNpStav.Caption = ""
    Np_OtvorUI = Np_ObnovUI()
    Exit Function
Chyba:
    Call Hlas("Np_OtvorUI")
End Function

Public Function Np_ObnovUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, rs As DAO.Recordset, s As String, lRok As Long, lMes As Long, strOC As String
    Set frm = Forms(FRM_NP)
    If Not mod_UI_Spolocne.ObdobieZVyberu(frm!cboNpMesiac, lRok, lMes) Then Exit Function
    Set rs = CurrentDb.OpenRecordset("SELECT * FROM NadcasPrikazy WHERE DatumOd < " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes + 1, 1)) & " AND DatumDo >= " & _
                                     mod_00_Common.SqlDatum(DateSerial(lRok, lMes, 1)) & " ORDER BY OsobneCislo, DatumOd, ID;", dbOpenSnapshot)
    Do While Not rs.EOF
        strOC = CStr(Nz(rs!OsobneCislo, ""))
        s = s & Bunka(CStr(rs!ID)) & Bunka(strOC) & Bunka(MenoZam(strOC)) & Bunka(DatumText(CDate(rs!DatumOd))) & Bunka(DatumText(CDate(rs!DatumDo))) & _
            Bunka(CStr(Nz(rs!CisloSpisu, "chýba"))) & Bunka(CStr(Nz(rs!Dovod, ""))) & Bunka(IIf(CBool(rs!Zruseny), "zrušený", "platný"))
        rs.MoveNext
    Loop
    rs.Close
    frm!lstNpZoznam.RowSource = BezKonca(s)
    frm!lstNpZoznam.Value = Null
    Np_ObnovUI = Np_NovyUI()
    Exit Function
Chyba:
    Call Hlas("Np_ObnovUI")
End Function

Public Function Np_VyberUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, rs As DAO.Recordset
    Set frm = Forms(FRM_NP)
    Set rs = CurrentDb.OpenRecordset("SELECT * FROM NadcasPrikazy WHERE ID = " & CLng(Val(CStr(Nz(frm!lstNpZoznam.Value, "0")))) & ";", dbOpenSnapshot)
    If Not rs.EOF Then
        frm!txtNpID = CLng(rs!ID)
        frm!txtNpOC = CStr(rs!OsobneCislo)
        frm!txtNpOd = DatumText(CDate(rs!DatumOd))
        frm!txtNpDo = DatumText(CDate(rs!DatumDo))
        frm!txtNpSpis = rs!CisloSpisu.Value
        frm!txtNpDovod = rs!Dovod.Value
        If IsNull(rs!Prestavka) Then frm!cboNpPrest = "x" Else frm!cboNpPrest = CStr(rs!Prestavka)
        frm!lblNpStav.Caption = ""
        Np_VyberUI = True
    End If
    rs.Close
    Exit Function
Chyba:
    Call Hlas("Np_VyberUI")
End Function

Public Function Np_NovyUI() As Boolean
    On Error Resume Next
    Dim frm As Form
    Set frm = Forms(FRM_NP)
    frm!lstNpZoznam.Value = Null
    frm!txtNpID = 0
    frm!txtNpOC = Null: frm!txtNpOd = Null: frm!txtNpDo = Null: frm!txtNpSpis = Null: frm!txtNpDovod = Null
    frm!cboNpPrest = "x"
    Np_NovyUI = True
End Function

Public Function Np_UlozUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, dOd As Date, dDo As Date, vOC As Variant, v As Variant, strNez As String, vPrest As Variant, lID As Long, strE As String, strChyby As String, n As Long
    Set frm = Forms(FRM_NP)
    If Not CitajDatum(frm!txtNpOd.Value, dOd) Then MsgBox "Zadajte dátum od v tvare d.m.rrrr.", vbExclamation, NADPIS_MSG: Exit Function
    If Len(Trim$(CStr(Nz(frm!txtNpDo.Value, "")))) = 0 Then
        dDo = dOd
    ElseIf Not CitajDatum(frm!txtNpDo.Value, dDo) Then
        MsgBox "Zadajte dátum do v tvare d.m.rrrr.", vbExclamation, NADPIS_MSG: Exit Function
    End If
    vOC = mod_UI_Spolocne.OsobneCislaZTextu(CStr(Nz(frm!txtNpOC.Value, "")), strNez)
    If UBound(vOC) < LBound(vOC) Then MsgBox "Zadajte osobné číslo.", vbExclamation, NADPIS_MSG: Exit Function
    lID = CLng(Val(CStr(Nz(frm!txtNpID.Value, "0"))))
    If lID <> 0 And UBound(vOC) > LBound(vOC) Then MsgBox "Upravujete existujúci príkaz, ponechajte jedno osobné číslo. Na pridanie ďalších stlačte Nový.", vbExclamation, NADPIS_MSG: Exit Function
    Select Case CStr(Nz(frm!cboNpPrest.Value, "x"))
        Case "1": vPrest = 1
        Case "0": vPrest = 0
        Case Else: vPrest = Null
    End Select
    For Each v In vOC
        strE = mod_24_Nadcas.UlozPrikaz(lID, CStr(v), dOd, dDo, CStr(Nz(frm!txtNpSpis.Value, "")), CStr(Nz(frm!txtNpDovod.Value, "")), vPrest)
        If Len(strE) = 0 Then n = n + 1 Else strChyby = strChyby & strE & vbCrLf
    Next v
    If n > 0 Then
        Call Np_ObnovUI
        frm!lblNpStav.Caption = "Uložených príkazov: " & n & ". Prepočítajte mesiac (okno Nadčasy mesiaca alebo karta 6)."
    End If
    If Len(strChyby) > 0 Then MsgBox Left$(strChyby, 900), vbExclamation, NADPIS_MSG
    Np_UlozUI = (n > 0)
    Exit Function
Chyba:
    Call Hlas("Np_UlozUI")
End Function

Public Function Np_ZrusUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, lID As Long, strE As String
    Set frm = Forms(FRM_NP)
    lID = CLng(Val(CStr(Nz(frm!txtNpID.Value, "0"))))
    If lID = 0 Then MsgBox "Vyberte príkaz zo zoznamu.", vbExclamation, NADPIS_MSG: Exit Function
    If MsgBox("Zrušiť vybraný príkaz? Označený čas sa bude počítať ako bežná práca. Príkaz ostane v zozname ako zrušený.", _
              vbQuestion + vbYesNo + vbDefaultButton2, NADPIS_MSG) <> vbYes Then Exit Function
    strE = mod_24_Nadcas.ZrusPrikaz(lID)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS_MSG: Exit Function
    Call Np_ObnovUI
    frm!lblNpStav.Caption = "Príkaz je zrušený. Prepočítajte mesiac."
    Np_ZrusUI = True
    Exit Function
Chyba:
    Call Hlas("Np_ZrusUI")
End Function

Public Function Np_ZavriUI() As Boolean
    On Error Resume Next
    DoCmd.Close acForm, FRM_NP, acSaveNo
    Np_ZavriUI = True
End Function

'===============================================================================
' NADČASY MESIACA
'===============================================================================

Private Sub VytvorMesiac()
    Dim frm As Form, t As String, ctl As Control, vS As Variant
    Call mod_UI_Spolocne.DlgZmazFormular(FRM_NM)
    Set frm = mod_UI_Spolocne.DlgNovyFormular("Nadčasy mesiaca", 16800, 8650, t)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 100, 16200, 400, "Nadčasy mesiaca, náhradné voľno a výkaz", 13, True, FARBA_NADPIS)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 540, 16200, 700, _
        "Postup: 1. zadajte príkazy, 2. prepočítajte mesiac, 3. pri zamestnancovi určte odpočet na chýbajúci fond a hodiny voľna (zvlášť za nadčas a za sviatok), 4. vytlačte Záznam o dochádzke a výkaz, 5. mesiac uzavrite. " & _
        "Chýbajúci fond sa berie najprv z nadčasu v pracovný deň; ak má byť zo soboty a nedele, zadajte koľko.", 9, False, RGB(60, 60, 60))
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 1340, 900, 300, "Mesiac:", 10, True)
    Call mod_UI_Spolocne.DlgVyber(t, "cboNmMesiac", 1250, 1300, 2400, mod_UI_Spolocne.ZoznamMesiacovRowSource(), "=Nm_ObnovUI()")
    vS = Array(950, 1900, 800, 800, 1000, 900, 900, 1150, 1000, 1200, 1000, 1100, 3500)
    Call Hlavicka(t, 1760, Array("Os. číslo", "Zamestnanec", "PD", "SO, NE", "Chýba fond", "Fond z PD", "z SO, NE", "Voľno N+sv.", "Preplatiť", "Noc/SN/sv.", "Konto zost.", "Konto prepl.", "Upozornenie"), vS)
    Call Zoznam(t, "lstNmZoznam", 2020, 16200, 3700, vS, 0, "=Nm_VyberUI()")

    Call mod_UI_Spolocne.DlgPopisok(t, "lblNmKto", 300, 5850, 16200, 300, "", 10, True, FARBA_NADPIS)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 6280, 4500, 300, "Na fond zo SO, NE (H:MM, prázdne = auto):")
    Call mod_UI_Spolocne.DlgPole(t, "txtNmFond2", 4850, 6240, 900)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 5950, 6280, 3900, 300, "Voľno v hodinách (0 = preplatiť): za nadčas")
    Call mod_UI_Spolocne.DlgPole(t, "txtNmNV", 9900, 6240, 700)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 10750, 6280, 1050, 300, "za sviatok")
    Call mod_UI_Spolocne.DlgPole(t, "txtNmNVSv", 11850, 6240, 700)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(t, "btnNmUloz", 12700, 6200, 2300, "&Uložiť voľby", "=Nm_UlozUI()", True, 420)
    ctl.Default = True

    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNmPrikazy", 300, 6850, 2000, "P&ríkazy...", "=Np_OtvorUI()", False, 450)
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNmPrepocet", 2450, 6850, 2500, "&Prepočítať mesiac", "=Nm_PrepocitajUI()", False, 450)
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNmTlac", 5100, 6850, 2500, "&Tlačiť výkaz", "=Nm_TlacUI()", False, 450)
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNmKonto", 10400, 6850, 2500, "&Konto voľna...", "=Kv_OtvorUI()", False, 450)
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNmTlacVsetko", 7750, 6850, 2500, "Tlačiť v&šetky", "=Nm_TlacVsetkoUI()", False, 450)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(t, "btnNmZavri", 14600, 6850, 1900, "Za&vrieť", "=Nm_ZavriUI()", False, 450)
    ctl.Cancel = True
    Call mod_UI_Spolocne.DlgPopisok(t, "lblNmStav", 300, 7450, 16200, 1100, "", 9, False, RGB(0, 100, 0))
    Call mod_UI_Spolocne.DlgUlozFormular(frm, t, FRM_NM)
End Sub

' Osobné čísla, ktorých sa nadčas v mesiaci týka (príkaz, výsledok, označený čas alebo konto voľna).
Private Function ZamestnanciMesiaca(ByVal lRok As Long, ByVal lMes As Long) As Object
    Dim dic As Object, rs As DAO.Recordset, dOd As String, dDo As String
    Set dic = CreateObject("Scripting.Dictionary")
    dOd = mod_00_Common.SqlDatum(DateSerial(lRok, lMes, 1))
    dDo = mod_00_Common.SqlDatum(DateSerial(lRok, lMes + 1, 1))
    Set rs = CurrentDb.OpenRecordset("SELECT OsobneCislo FROM NadcasPrikazy WHERE Zruseny = False AND DatumOd < " & dDo & " AND DatumDo >= " & dOd & _
                                     " UNION SELECT OsobneCislo FROM NadcasMesiac WHERE Rok = " & lRok & " AND Mesiac = " & lMes & _
                                     " UNION SELECT OsobneCislo FROM NVMesiac WHERE (Rok = " & lRok & " AND Mesiac = " & lMes & ") OR (KoniecMin > 0 AND Rok*12+Mesiac BETWEEN " & _
                                     (lRok * 12 + lMes - 3) & " AND " & (lRok * 12 + lMes - 1) & ")" & _
                                     " UNION SELECT OsobneCislo FROM DochadzkaDni WHERE NadcasMin > 0 AND Datum >= " & dOd & " AND Datum < " & dDo & _
                                     " ORDER BY OsobneCislo;", dbOpenSnapshot)
    Do While Not rs.EOF
        If Not dic.Exists(CStr(Nz(rs!OsobneCislo, ""))) Then dic.Add CStr(Nz(rs!OsobneCislo, "")), True
        rs.MoveNext
    Loop
    rs.Close
    Set ZamestnanciMesiaca = dic
End Function

Public Function Nm_OtvorUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, lRok As Long, lMes As Long
    Call MesiacKarty(lRok, lMes)
    Set frm = OtvorOkno(FRM_NM)
    Call mod_UI_Spolocne.NastavVyberMesiaca(frm!cboNmMesiac, lRok, lMes)
    Nm_OtvorUI = Nm_ObnovUI()
    Exit Function
Chyba:
    Call Hlas("Nm_OtvorUI")
End Function

Public Function Nm_ObnovUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, db As DAO.Database, rs As DAO.Recordset, s As String, lRok As Long, lMes As Long, v As Variant, strU As String, n As Long
    Set frm = Forms(FRM_NM)
    If Not mod_UI_Spolocne.ObdobieZVyberu(frm!cboNmMesiac, lRok, lMes) Then Exit Function
    Set db = CurrentDb
    For Each v In ZamestnanciMesiaca(lRok, lMes).Keys
        strU = mod_24_Nadcas.ChybaPredUzavretim(db, CStr(v), lRok, lMes)
        If Len(strU) = 0 Then strU = Trim$(mod_26_KontoVolna.UpozornenieKonta(db, CStr(v), lRok, lMes, n) & mod_24_Nadcas.Upozornenia(db, CStr(v), lRok, lMes, n))
        If mod_18_Uzavierka.JeUzavrety(CStr(v), lRok, lMes) Then strU = "uzavretý mesiac"
        s = s & Bunka(CStr(v)) & Bunka(CStr(v)) & Bunka(MenoZam(CStr(v)))
        Set rs = db.OpenRecordset("SELECT * FROM NadcasMesiac WHERE OsobneCislo = " & mod_00_Common.SqlText(CStr(v)) & " AND Rok = " & lRok & " AND Mesiac = " & lMes & ";", dbOpenSnapshot)
        If rs.EOF Then
            s = s & Bunka("") & Bunka("") & Bunka("") & Bunka("") & Bunka("") & Bunka("") & Bunka("") & Bunka("")
        Else
            s = s & Bunka(NcHM(rs!Nadcas1Min)) & Bunka(NcHM(rs!Nadcas2Min)) & Bunka(NcHM(rs!ChybaFondMin)) & Bunka(NcHM(rs!Fond1Min)) & Bunka(NcHM(rs!Fond2Min)) & _
                Bunka(CLng(Nz(rs!NV1Hod, 0)) + CLng(Nz(rs!NV2Hod, 0)) & " + " & CLng(Nz(rs!NVSviatokHod, 0)) & " h") & Bunka(rs!Preplatit1Hod & " + " & rs!Preplatit2Hod & " h") & _
                Bunka(rs!NocHod & " / " & rs!SobNedHod & " / " & rs!SviatokHod)
        End If
        rs.Close
        Set rs = db.OpenRecordset("SELECT KoniecMin, Prep1Min, Prep2Min, Prep3Min FROM NVMesiac WHERE OsobneCislo = " & mod_00_Common.SqlText(CStr(v)) & " AND Rok = " & lRok & " AND Mesiac = " & lMes & ";", dbOpenSnapshot)
        If rs.EOF Then
            s = s & Bunka("") & Bunka("")
        Else
            s = s & Bunka(NcHM(rs!KoniecMin)) & Bunka(NcHM(CLng(Nz(rs!Prep1Min, 0)) + CLng(Nz(rs!Prep2Min, 0)) + CLng(Nz(rs!Prep3Min, 0))))
        End If
        rs.Close
        s = s & Bunka(SkratkaUpozornenia(strU))        ' zoznam hodnôt má obmedzenú dĺžku, celý text je pod zoznamom
    Next v
    frm!lstNmZoznam.RowSource = BezKonca(s)
    frm!lstNmZoznam.Value = Null
    frm!lblNmKto.Caption = ""
    frm!txtNmFond2 = Null
    frm!txtNmNV = Null
    frm!txtNmNVSv = Null
    frm!lblNmStav.Caption = IIf(Date <= DateSerial(lRok, lMes + 1, 0), "Mesiac sa ešte neskončil: chýbajúci fond zahŕňa aj zostávajúce dni.", "")
    Nm_ObnovUI = True
    Exit Function
Chyba:
    Call Hlas("Nm_ObnovUI")
End Function

Public Function Nm_VyberUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, rs As DAO.Recordset, lRok As Long, lMes As Long, strOC As String, n As Long
    Set frm = Forms(FRM_NM)
    strOC = CStr(Nz(frm!lstNmZoznam.Value, ""))
    If Len(strOC) = 0 Or Not mod_UI_Spolocne.ObdobieZVyberu(frm!cboNmMesiac, lRok, lMes) Then Exit Function
    frm!lblNmKto.Caption = strOC & "  " & MenoZam(strOC)
    frm!txtNmFond2 = Null
    frm!txtNmNV = 0
    frm!txtNmNVSv = 0
    Set rs = CurrentDb.OpenRecordset("SELECT * FROM NadcasMesiac WHERE OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Rok = " & lRok & " AND Mesiac = " & lMes & ";", dbOpenSnapshot)
    If Not rs.EOF Then
        If Not IsNull(rs!RucneFond2) Then frm!txtNmFond2 = NcHM(rs!RucneFond2)
        frm!txtNmNV = CLng(Nz(rs!NVHodiny, 0))
        frm!txtNmNVSv = CLng(Nz(rs!NVSviatokHodiny, 0))
    End If
    rs.Close
    frm!lblNmStav.Caption = TextPodZoznam(mod_26_KontoVolna.UpozornenieKonta(CurrentDb, strOC, lRok, lMes, n) & mod_24_Nadcas.Upozornenia(CurrentDb, strOC, lRok, lMes, n))
    Nm_VyberUI = True
    Exit Function
Chyba:
    Call Hlas("Nm_VyberUI")
End Function

' Celé hodiny z poľa; prázdne = 0.
Private Function CitajHodiny(ByVal vText As Variant, ByRef lHod As Long) As Boolean
    Dim s As String, i As Long
    s = Trim$(CStr(Nz(vText, "")))
    lHod = 0
    If Len(s) > 4 Then Exit Function
    For i = 1 To Len(s)
        If InStr("0123456789", Mid$(s, i, 1)) = 0 Then Exit Function
    Next i
    If Len(s) > 0 Then lHod = CLng(s)
    CitajHodiny = True
End Function

Public Function Nm_UlozUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, lRok As Long, lMes As Long, strOC As String, vFond As Variant, lNV As Long, lNVSv As Long, strE As String
    Set frm = Forms(FRM_NM)
    strOC = CStr(Nz(frm!lstNmZoznam.Value, ""))
    If Len(strOC) = 0 Or Not mod_UI_Spolocne.ObdobieZVyberu(frm!cboNmMesiac, lRok, lMes) Then MsgBox "Vyberte zamestnanca zo zoznamu.", vbExclamation, NADPIS_MSG: Exit Function
    vFond = Null
    If Len(Trim$(CStr(Nz(frm!txtNmFond2.Value, "")))) > 0 Then
        vFond = CitajHM(CStr(frm!txtNmFond2.Value))
        If vFond < 0 Then MsgBox "Zadajte čas v tvare H:MM, napríklad 1:30.", vbExclamation, NADPIS_MSG: Exit Function
    End If
    If Not CitajHodiny(frm!txtNmNV.Value, lNV) Or Not CitajHodiny(frm!txtNmNVSv.Value, lNVSv) Then MsgBox "Náhradné voľno zadajte v celých hodinách.", vbExclamation, NADPIS_MSG: Exit Function
    strE = mod_24_Nadcas.UlozVyrovnanie(strOC, lRok, lMes, vFond, lNV, lNVSv)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS_MSG: Exit Function
    Call Nm_ObnovUI
    frm!lstNmZoznam.Value = strOC
    Call Nm_VyberUI
    frm!lblNmStav.Caption = "Voľby sú uložené. Záznam o dochádzke a výkaz vytlačte znova."
    Nm_UlozUI = True
    Exit Function
Chyba:
    Call Hlas("Nm_UlozUI")
End Function

Public Function Nm_PrepocitajUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, lRok As Long, lMes As Long, v As Variant, n As Long
    Set frm = Forms(FRM_NM)
    If Not mod_UI_Spolocne.ObdobieZVyberu(frm!cboNmMesiac, lRok, lMes) Then Exit Function
    DoCmd.Hourglass True
    For Each v In ZamestnanciMesiaca(lRok, lMes).Keys
        Call modMesaatnaDochadzka.PrecalculujDochadzkuBezZostavy(CStr(v), CInt(lRok), CInt(lMes))
        n = n + 1
    Next v
    DoCmd.Hourglass False
    Call Nm_ObnovUI
    frm!lblNmStav.Caption = "Prepočítaní zamestnanci: " & n & ". Uzavreté mesiace sa neprepočítavajú."
    Nm_PrepocitajUI = True
    Exit Function
Chyba:
    DoCmd.Hourglass False
    Call Hlas("Nm_PrepocitajUI")
End Function

Private Function Tlac(ByVal vZoznam As Variant) As Boolean
    Dim frm As Form, lRok As Long, lMes As Long, strE As String
    Set frm = Forms(FRM_NM)
    If Not mod_UI_Spolocne.ObdobieZVyberu(frm!cboNmMesiac, lRok, lMes) Then Exit Function
    strE = mod_25_NadcasVykaz.OtvorVykaz(vZoznam, lRok, lMes)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS_MSG: Exit Function
    DoCmd.Close acForm, FRM_NM, acSaveNo          ' modálne okno by prekrylo náhľad
    Call mod_25_NadcasVykaz.UkazVykaz             ' po zatvorení okna sa dopredu dostala konzola a náhľad ostal za ňou
    Tlac = True
End Function

Public Function Nm_TlacUI() As Boolean
    On Error GoTo Chyba
    Dim strOC As String
    strOC = CStr(Nz(Forms(FRM_NM)!lstNmZoznam.Value, ""))
    If Len(strOC) = 0 Then MsgBox "Vyberte zamestnanca zo zoznamu alebo použite Tlačiť všetky.", vbExclamation, NADPIS_MSG: Exit Function
    Nm_TlacUI = Tlac(Array(strOC))
    Exit Function
Chyba:
    Call Hlas("Nm_TlacUI")
End Function

Public Function Nm_TlacVsetkoUI() As Boolean
    On Error GoTo Chyba
    Dim lRok As Long, lMes As Long
    If Not mod_UI_Spolocne.ObdobieZVyberu(Forms(FRM_NM)!cboNmMesiac, lRok, lMes) Then Exit Function
    Nm_TlacVsetkoUI = Tlac(ZamestnanciMesiaca(lRok, lMes).Keys)
    Exit Function
Chyba:
    Call Hlas("Nm_TlacVsetkoUI")
End Function

Public Function Nm_ZavriUI() As Boolean
    On Error Resume Next
    DoCmd.Close acForm, FRM_NM, acSaveNo
    Nm_ZavriUI = True
End Function

'===============================================================================
' NASTAVENIA NADČASOV
'===============================================================================

Private Sub VytvorNastavenia()
    Dim frm As Form, t As String, ctl As Control, vS As Variant
    Call mod_UI_Spolocne.DlgZmazFormular(FRM_NN)
    Set frm = mod_UI_Spolocne.DlgNovyFormular("Nastavenia nadčasov", 11900, 8300, t)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 100, 11300, 400, "Nastavenia nadčasov a výkazu", 13, True, FARBA_NADPIS)
    Call mod_UI_Spolocne.DlgPopisok(t, "", 300, 540, 11300, 500, _
        "Vyberte riadok, zmeňte hodnotu a uložte. Zmena výpočtu platí po novom prepočte mesiaca; uzavreté mesiace sa nemenia. Sadzby sú len text vo výkaze.", 9, False, RGB(60, 60, 60))
    vS = Array(6400, 4900)
    Call Hlavicka(t, 1160, Array("Nastavenie", "Hodnota"), vS)
    Call Zoznam(t, "lstNnZoznam", 1420, 11300, 3900, vS, 0, "=Nn_VyberUI()")
    Call mod_UI_Spolocne.DlgPopisok(t, "lblNnNazov", 300, 5450, 11300, 300, "", 10, True, FARBA_NADPIS)
    Set ctl = mod_UI_Spolocne.DlgPole(t, "txtNnHodnota", 300, 5780, 11300)
    ctl.Height = 1100
    ctl.EnterKeyBehavior = True                  ' Enter = nový riadok (texty strany 2)
    ctl.ScrollBars = 2
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNnUloz", 300, 7000, 2200, "&Uložiť", "=Nn_UlozUI()", True, 450)
    Call mod_UI_Spolocne.DlgTlacidlo(t, "btnNnPredvolene", 2650, 7000, 2600, "&Predvolená hodnota", "=Nn_PredvoleneUI()", False, 450)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(t, "btnNnZavri", 9700, 7000, 1900, "Za&vrieť", "=Nn_ZavriUI()", False, 450)
    ctl.Cancel = True
    Call mod_UI_Spolocne.DlgPopisok(t, "lblNnStav", 300, 7600, 11300, 400, "", 9, False, RGB(0, 100, 0))
    Call mod_UI_Spolocne.DlgUlozFormular(frm, t, FRM_NN)
End Sub

Public Function Nn_OtvorUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form
    Set frm = OtvorOkno(FRM_NN)
    frm!lblNnStav.Caption = ""
    Nn_OtvorUI = Nn_ObnovUI()
    Exit Function
Chyba:
    Call Hlas("Nn_OtvorUI")
End Function

Public Function Nn_ObnovUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, v As Variant, a() As String, s As String
    Set frm = Forms(FRM_NN)
    For Each v In mod_24_Nadcas.ZoznamNastaveni()
        a = Split(CStr(v), "|")
        s = s & Bunka(a(0)) & Bunka(a(1)) & Bunka(Left$(mod_24_Nadcas.NcNastavenie(a(0)), 120))
    Next v
    frm!lstNnZoznam.RowSource = BezKonca(s)
    frm!lstNnZoznam.Value = Null
    frm!lblNnNazov.Caption = ""
    frm!txtNnHodnota = Null
    Nn_ObnovUI = True
    Exit Function
Chyba:
    Call Hlas("Nn_ObnovUI")
End Function

Public Function Nn_VyberUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, v As Variant, a() As String, strKluc As String
    Set frm = Forms(FRM_NN)
    strKluc = CStr(Nz(frm!lstNnZoznam.Value, ""))
    For Each v In mod_24_Nadcas.ZoznamNastaveni()
        a = Split(CStr(v), "|")
        If a(0) = strKluc Then
            frm!lblNnNazov.Caption = a(1)
            frm!txtNnHodnota = mod_24_Nadcas.NcNastavenie(strKluc)
            Nn_VyberUI = True
        End If
    Next v
    Exit Function
Chyba:
    Call Hlas("Nn_VyberUI")
End Function

Private Function UlozHodnotu(ByVal strHodnota As String) As Boolean
    Dim frm As Form, strKluc As String, strE As String
    Set frm = Forms(FRM_NN)
    strKluc = CStr(Nz(frm!lstNnZoznam.Value, ""))
    If Len(strKluc) = 0 Then MsgBox "Vyberte nastavenie zo zoznamu.", vbExclamation, NADPIS_MSG: Exit Function
    strE = mod_24_Nadcas.UlozNcNastavenie(strKluc, strHodnota)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS_MSG: Exit Function
    Call Nn_ObnovUI
    frm!lblNnStav.Caption = "Uložené."
    UlozHodnotu = True
End Function

Public Function Nn_UlozUI() As Boolean
    On Error GoTo Chyba
    Nn_UlozUI = UlozHodnotu(CStr(Nz(Forms(FRM_NN)!txtNnHodnota.Value, "")))
    Exit Function
Chyba:
    Call Hlas("Nn_UlozUI")
End Function

Public Function Nn_PredvoleneUI() As Boolean
    On Error GoTo Chyba
    Dim v As Variant, a() As String, strKluc As String
    strKluc = CStr(Nz(Forms(FRM_NN)!lstNnZoznam.Value, ""))
    For Each v In mod_24_Nadcas.ZoznamNastaveni()
        a = Split(CStr(v), "|")
        If a(0) = strKluc Then Nn_PredvoleneUI = UlozHodnotu(a(2))
    Next v
    Exit Function
Chyba:
    Call Hlas("Nn_PredvoleneUI")
End Function

Public Function Nn_ZavriUI() As Boolean
    On Error Resume Next
    DoCmd.Close acForm, FRM_NN, acSaveNo
    Nn_ZavriUI = True
End Function
