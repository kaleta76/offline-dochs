Attribute VB_Name = "mod_UI_Sviatky"
'@Verzia 1.0.0
Option Compare Database
Option Explicit

' ==============================================================================
' MODUL: mod_UI_Sviatky
' POPIS: Okno "Sviatky" (formulár frmSviatky, otvára sa z karty 5): HR v ňom pre zvolený rok určí, či je sviatok voľným dňom
'        a či zaň patrí príplatok, prípadne pridá ďalší deň. Bez úpravy platí zákon. Logika je v module mod_23_Sviatky.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - Sv_OtvorUI()    : Otvorí okno pre aktuálny rok.
' - Sv_ObnovUI()    : Znova načíta zoznam zvoleného roka.
' - Sv_VyberUI()    : Načíta vybraný sviatok do polí.
' - Sv_NovyUI()     : Vyčistí polia na pridanie dňa.
' - Sv_UlozUI()     : Uloží úpravu pre zvolený rok.
' - Sv_ZakonUI()    : Zruší úpravu (platí zákon; pridaný deň sa zmaže).
' - Sv_ZavriUI()    : Zatvorí okno.
' ==============================================================================

Private Const FRM_SV As String = "frmSviatky"
Private Const VERZIA_SV As String = "1.0"
Private Const KLUC_VER_SV As String = "SviatkyFormVerzia"
Private Const FARBA_NADPIS As Long = 5905935         ' RGB(15, 30, 90)
Private Const NADPIS_MSG As String = "Sviatky"

Private Sub VytvorOkno()
    On Error GoTo Chyba
    Dim frm As Form, strTmp As String, ctl As Control, strDiag As String, strE As String
    Dim vS As Variant, vH As Variant, i As Long, lX As Long

    Call mod_UI_Spolocne.DlgZmazFormular(FRM_SV)
    Set frm = mod_UI_Spolocne.DlgNovyFormular(NADPIS_MSG, 10400, 8000, strTmp)

    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 300, 100, 9800, 400, "Sviatky - voľné dni a príplatok po rokoch", 13, True, FARBA_NADPIS)
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 300, 540, 9800, 700, _
        "Voľný deň má denný fond 0. Príplatok znamená, že za nariadenú prácu v ten deň patrí príplatok za sviatok, aj keď deň voľný nie je. " & _
        "Bez úpravy platí zákon č. 241/1993 Z. z.; úprava platí len pre zvolený rok a doplnenie konfigurácie ani import ju neprepíšu.", 9, False, RGB(60, 60, 60))

    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 300, 1340, 700, 300, "Rok:", 10, True)
    Call mod_UI_Spolocne.DlgVyber(strTmp, "cboSvRok", 1050, 1300, 1300, "", "=Sv_ObnovUI()")

    vH = Array("Dátum", "Deň", "Názov", "Voľný deň", "Príplatok", "Zdroj")
    vS = Array(1300, 1300, 3600, 1100, 1100, 1400)
    lX = 300
    For i = 0 To UBound(vH)
        Set ctl = mod_UI_Spolocne.DlgPopisok(strTmp, "", lX, 1760, CLng(vS(i)), 250, CStr(vH(i)), 8, True)
        ctl.BackStyle = 1
        ctl.BackColor = RGB(215, 222, 238)
        lX = lX + CLng(vS(i))
    Next i

    Set ctl = CreateControl(strTmp, acListBox, acDetail, "", "", 300, 2020, 9800, 3300)
    ctl.Name = "lstSviatky"
    With ctl
        .ColumnCount = 7
        .ColumnWidths = "0;1300;1300;3600;1100;1100;1400"
        .BoundColumn = 1
        .ColumnHeads = False
        .RowSourceType = "Value List"
        .FontName = mod_UI_Spolocne.UI_PISMO
        .FontSize = 9
        .AfterUpdate = "=Sv_VyberUI()"
    End With

    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 300, 5530, 1500, 300, "Dátum (d.m.):")
    Call mod_UI_Spolocne.DlgPole(strTmp, "txtSvDatum", 1850, 5490, 1300)
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 3500, 5530, 800, 300, "Názov:")
    Call mod_UI_Spolocne.DlgPole(strTmp, "txtSvNazov", 4350, 5490, 5750)
    Call mod_UI_Spolocne.DlgZaskrtavatko(strTmp, "chkSvVolny", 300, 5980)
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 650, 5970, 4000, 300, "Voľný deň (denný fond 0)")
    Call mod_UI_Spolocne.DlgZaskrtavatko(strTmp, "chkSvPriplatok", 4900, 5980)
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 5250, 5970, 4850, 300, "Príplatok za sviatok")

    Call mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnSvNovy", 300, 6480, 1700, "&Pridať deň", "=Sv_NovyUI()", False, 450)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnSvUloz", 2150, 6480, 2500, "&Uložiť pre tento rok", "=Sv_UlozUI()", True, 450)
    ctl.Default = True
    Call mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnSvZakon", 4800, 6480, 3000, "&Zrušiť úpravu (podľa zákona)", "=Sv_ZakonUI()", False, 450)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnSvZavri", 8200, 6480, 1900, "Za&vrieť", "=Sv_ZavriUI()", False, 450)
    ctl.Cancel = True
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "lblSvStav", 300, 7080, 9800, 700, "", 9, False, RGB(0, 100, 0))

    strDiag = mod_UI_Spolocne.DlgUlozFormular(frm, strTmp, FRM_SV)
    Call mod_00_Common.SetNastavenie(KLUC_VER_SV, VERZIA_SV, "Verzia okna Sviatky (frmSviatky)")
    Call mod_00_Common.ZapisLog("mod_UI_Sviatky.VytvorOkno", "INFO", "Okno sviatkov vytvorené. " & strDiag)
    Exit Sub
Chyba:
    strE = Err.Description
    Call mod_00_Common.ZapisLog("mod_UI_Sviatky.VytvorOkno", "ERROR", strE)
    On Error Resume Next
    If Len(strTmp) > 0 Then DoCmd.Close acForm, strTmp, acSaveNo
    On Error GoTo 0
    Err.Raise vbObjectError + 723, "VytvorOkno", "Okno sviatkov sa nepodarilo vytvoriť: " & strE
End Sub

Public Function Sv_OtvorUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, i As Long, strRoky As String
    Call mod_10_Konfiguracia.ZabezpecStlpceKonfiguracie(CurrentDb)
    If (mod_00_Common.GetNastavenie(KLUC_VER_SV, "") <> VERZIA_SV) Or Not mod_00_Common.FormularExistujeDB(FRM_SV) Then Call VytvorOkno
    If mod_00_Common.FormIsOpen(FRM_SV) Then DoCmd.Close acForm, FRM_SV, acSaveNo
    DoCmd.OpenForm FRM_SV, acNormal
    Set frm = Forms(FRM_SV)
    For i = Year(Date) - 3 To Year(Date) + 3
        strRoky = strRoky & IIf(Len(strRoky) > 0, ";", "") & i & ";" & i
    Next i
    frm!cboSvRok.RowSource = strRoky
    frm!cboSvRok = CStr(Year(Date))
    frm!lblSvStav.Caption = ""
    Call Sv_ObnovUI
    Sv_OtvorUI = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_Sviatky.Sv_OtvorUI", "ERROR", Err.Description)
    MsgBox "Okno sviatkov sa nepodarilo otvoriť: " & Err.Description, vbExclamation, NADPIS_MSG
End Function

Private Function Bunka(ByVal s As String) As String
    Bunka = Chr$(34) & Replace(Replace(s, Chr$(34), "'"), ";", ",") & Chr$(34)
End Function

Private Function ZvolenyRok(ByVal frm As Form) As Long
    ZvolenyRok = CLng(Val(CStr(Nz(frm!cboSvRok.Value, ""))))
End Function

Public Function Sv_ObnovUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, dic As Object, k As Variant, v As Variant, s As String, d As Date, lRok As Long
    Set frm = Forms(FRM_SV)
    lRok = ZvolenyRok(frm)
    If lRok = 0 Then Exit Function
    Set dic = mod_23_Sviatky.NacitajSviatky(CurrentDb, lRok)
    For Each k In dic.Keys
        v = dic(k)
        d = DateSerial(lRok, CLng(k) \ 100, CLng(k) Mod 100)
        s = s & IIf(Len(s) > 0, ";", "") & Bunka(CStr(k)) & ";" & Bunka(Day(d) & ". " & Month(d) & ". " & lRok) & ";" & Bunka(Format$(d, "dddd")) & ";" & _
            Bunka(CStr(v(SV_NAZOV))) & ";" & Bunka(IIf(CBool(v(SV_VOLNY)), "áno", "nie")) & ";" & Bunka(IIf(CBool(v(SV_PRIPLATOK)), "áno", "nie")) & ";" & _
            Bunka(IIf(CBool(v(SV_UPRAVENE)), "úprava HR", "zákon"))
    Next k
    frm!lstSviatky.RowSource = s
    frm!lstSviatky.Value = Null
    Call Sv_NovyUI
    Sv_ObnovUI = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_Sviatky.Sv_ObnovUI", "ERROR", Err.Description)
    MsgBox "Sviatky sa nepodarilo načítať: " & Err.Description, vbExclamation, NADPIS_MSG
End Function

Public Function Sv_VyberUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, dic As Object, v As Variant, lKluc As Long
    Set frm = Forms(FRM_SV)
    lKluc = CLng(Val(CStr(Nz(frm!lstSviatky.Value, ""))))
    If lKluc = 0 Then Exit Function
    Set dic = mod_23_Sviatky.NacitajSviatky(CurrentDb, ZvolenyRok(frm), lKluc \ 100)
    If Not dic.Exists(lKluc) Then Exit Function
    v = dic(lKluc)
    frm!txtSvDatum = (lKluc Mod 100) & "." & (lKluc \ 100) & "."
    frm!txtSvNazov = CStr(v(SV_NAZOV))
    frm!chkSvVolny = CBool(v(SV_VOLNY))
    frm!chkSvPriplatok = CBool(v(SV_PRIPLATOK))
    frm!lblSvStav.Caption = ""
    Sv_VyberUI = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_Sviatky.Sv_VyberUI", "ERROR", Err.Description)
End Function

Public Function Sv_NovyUI() As Boolean
    On Error Resume Next
    Dim frm As Form
    Set frm = Forms(FRM_SV)
    frm!txtSvDatum = Null
    frm!txtSvNazov = Null
    frm!chkSvVolny = True
    frm!chkSvPriplatok = True
    Sv_NovyUI = True
End Function

' Prečíta "d.m." (nepovinne aj s rokom, ktorý musí byť zvolený rok) nezávisle od regionálnych nastavení Windows.
Private Function CitajDatum(ByVal frm As Form, ByRef lMes As Long, ByRef lDen As Long) As Boolean
    Dim a() As String
    a = Split(Replace(Trim$(CStr(Nz(frm!txtSvDatum.Value, ""))), " ", ""), ".")
    If UBound(a) < 1 Then Exit Function
    lDen = CLng(Val(a(0)))
    lMes = CLng(Val(a(1)))
    If UBound(a) >= 2 Then
        If Len(a(2)) > 0 And CLng(Val(a(2))) <> ZvolenyRok(frm) Then Exit Function
    End If
    CitajDatum = (lDen > 0 And lMes > 0)
End Function

Private Function PoZmene(ByVal frm As Form, ByVal lMes As Long, ByVal lDen As Long, ByVal strCo As String) As Boolean
    Dim lRok As Long
    lRok = ZvolenyRok(frm)
    Call Sv_ObnovUI
    frm!lblSvStav.Caption = lDen & ". " & lMes & ". " & lRok & ": " & strCo & " Ak je mesiac " & lMes & "/" & lRok & _
                            " už vypočítaný, prepočítajte ho (karta 6) a pre terminál vytvorte novú konfiguráciu (karta 7)."
    PoZmene = True
End Function

Public Function Sv_UlozUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, lMes As Long, lDen As Long, strE As String
    Set frm = Forms(FRM_SV)
    If Not CitajDatum(frm, lMes, lDen) Then
        MsgBox "Vyberte sviatok zo zoznamu alebo zadajte dátum v tvare deň.mesiac. (rok sa vyberá hore).", vbExclamation, NADPIS_MSG
        Exit Function
    End If
    strE = mod_23_Sviatky.UlozSviatokRoka(ZvolenyRok(frm), lMes, lDen, CStr(Nz(frm!txtSvNazov.Value, "")), _
                                          CBool(Nz(frm!chkSvVolny.Value, False)), CBool(Nz(frm!chkSvPriplatok.Value, False)))
    If Len(strE) > 0 Then
        MsgBox strE, vbExclamation, NADPIS_MSG
        Exit Function
    End If
    Sv_UlozUI = PoZmene(frm, lMes, lDen, "uložené.")
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_Sviatky.Sv_UlozUI", "ERROR", Err.Description)
    MsgBox "Sviatok sa nepodarilo uložiť: " & Err.Description, vbExclamation, NADPIS_MSG
End Function

Public Function Sv_ZakonUI() As Boolean
    On Error GoTo Chyba
    Dim frm As Form, lMes As Long, lDen As Long, strE As String
    Set frm = Forms(FRM_SV)
    If Not CitajDatum(frm, lMes, lDen) Then
        MsgBox "Vyberte sviatok zo zoznamu.", vbExclamation, NADPIS_MSG
        Exit Function
    End If
    If MsgBox("Zrušiť úpravu dňa " & lDen & ". " & lMes & ". " & ZvolenyRok(frm) & "?" & vbCrLf & vbCrLf & _
              "Bude platiť zákon; deň, ktorý ste sami pridali, sa zo zoznamu odstráni.", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS_MSG) <> vbYes Then Exit Function
    strE = mod_23_Sviatky.ZrusUpravuRoka(ZvolenyRok(frm), lMes, lDen)
    If Len(strE) > 0 Then
        MsgBox strE, vbExclamation, NADPIS_MSG
        Exit Function
    End If
    Sv_ZakonUI = PoZmene(frm, lMes, lDen, "úprava zrušená.")
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_Sviatky.Sv_ZakonUI", "ERROR", Err.Description)
    MsgBox "Úpravu sa nepodarilo zrušiť: " & Err.Description, vbExclamation, NADPIS_MSG
End Function

Public Function Sv_ZavriUI() As Boolean
    On Error Resume Next
    DoCmd.Close acForm, FRM_SV, acSaveNo
    Sv_ZavriUI = True
End Function
