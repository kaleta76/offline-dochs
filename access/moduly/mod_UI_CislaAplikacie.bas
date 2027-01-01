Attribute VB_Name = "mod_UI_CislaAplikacie"
'@Verzia 1.0.1
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_UI_CislaAplikacie
' POPIS: Okno "Čísla pre aplikáciu" (karta 7) a otázka pred prvým odoslaním údajov do aplikácie. Logika je v mod_32_CislaAplikacie.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - PredOdoslanim()      : False = teraz neodosielať (HR ešte nerozhodla, aké čísla idú do aplikácie).
' - CislaAplikacieUI()   : Otvorí okno.
' - Ca_VyberUI / Ca_PridelUI / Ca_UlozUI / Ca_TlacUI / Ca_CislaUI / Ca_PrepniUI / Ca_ZavriUI : Udalosti okna.
'===============================================================================

Private Const FRM_CA As String = "frmCislaAplikacie"
Private Const VERZIA_CA As String = "1.0"
Private Const KLUC_VER_CA As String = "CislaAplikacieFormVerzia"
Private Const FARBA_NADPIS As Long = 5905935         ' RGB(15, 30, 90)
Private Const NADPIS As String = "Čísla pre aplikáciu"

Public Function PredOdoslanim() As Boolean
    Dim odp As VbMsgBoxResult
    PredOdoslanim = True
    If Len(mod_32_CislaAplikacie.Rezim()) > 0 Then Exit Function
    If CLng(mod_UI_Spolocne.TVGet("DochTest", 0)) = 1 Then Exit Function
    If Not Application.UserControl Then Exit Function
    odp = MsgBox("Do aplikácie by teraz odišli skutočné osobné čísla. Bezpečnejšie je posielať náhradné, prevod ostane len v tejto databáze." & vbCrLf & vbCrLf & _
                 "Áno = prideliť náhradné čísla (teraz sa nič neodošle)" & vbCrLf & "Nie = posielať skutočné osobné čísla, napríklad pri skúške" & vbCrLf & "Zrušiť = rozhodnem neskôr, nič neodoslať" & _
                 IIf(mod_32_CislaAplikacie.MaRazeniaZAplikacie(), vbCrLf & vbCrLf & "Aplikácia už skutočné čísla používa. Po pridelení náhradných ich treba zmeniť aj v nej.", ""), vbQuestion + vbYesNoCancel, NADPIS)
    If odp = vbNo Then Call mod_32_CislaAplikacie.NastavRezim("S"): Exit Function
    PredOdoslanim = False
    If odp = vbYes Then Call CislaAplikacieUI
End Function

Private Sub VytvorOkno()
    On Error GoTo Chyba
    Dim frm As Form, strTmp As String, ctl As Control, strDiag As String, strE As String
    Call mod_UI_Spolocne.DlgZmazFormular(FRM_CA)
    Set frm = mod_UI_Spolocne.DlgNovyFormular(NADPIS, 10400, 8300, strTmp)
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 300, 100, 9800, 400, "Čísla zamestnancov pre aplikáciu na razenie", 13, True, FARBA_NADPIS)
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 300, 540, 9800, 760, _
        "Zamestnanec sa v aplikácii prihlasuje náhradným číslom. Skutočné osobné číslo z tejto databázy neodíde. Zoznam dajte len tým, ktorí ho potrebujú: vedúci podľa neho vie, koho žiadosť schvaľuje.", 9, False, RGB(60, 60, 60))
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "lblCaRezim", 300, 1340, 6900, 300, "", 10, True)
    Call mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnCaPrepni", 7300, 1290, 2800, "Zmeniť...", "=Ca_PrepniUI()")

    Set ctl = CreateControl(strTmp, acListBox, acDetail, "", "", 300, 1800, 9800, 3900)
    ctl.Name = "lstCisla"
    With ctl
        .ColumnCount = 4
        .ColumnHeads = True
        .ColumnWidths = "1500;3800;2400;1800"
        .BoundColumn = 1
        .RowSourceType = "Table/Query"
        .FontName = mod_UI_Spolocne.UI_PISMO
        .FontSize = 9
        .AfterUpdate = "=Ca_VyberUI()"
    End With

    Call mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnCaPridel", 300, 5880, 3400, "&Prideliť čísla, komu chýbajú", "=Ca_PridelUI()", True, 450)
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "", 4100, 5960, 2400, 300, "Ručne pre označeného:")
    Call mod_UI_Spolocne.DlgPole(strTmp, "txtCaCislo", 6550, 5930, 1700)
    Call mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnCaUloz", 8400, 5880, 1700, "&Uložiť", "=Ca_UlozUI()", False, 450)
    Call mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnCaTlac", 300, 6480, 3400, "&Zoznam s menami na tlač", "=Ca_TlacUI()", False, 450)
    Call mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnCaCisla", 3850, 6480, 4400, "Len čí&sla na založenie účtov", "=Ca_CislaUI()", False, 450)
    Set ctl = mod_UI_Spolocne.DlgTlacidlo(strTmp, "btnCaZavri", 8400, 6480, 1700, "Za&vrieť", "=Ca_ZavriUI()", False, 450)
    ctl.Cancel = True
    Call mod_UI_Spolocne.DlgPopisok(strTmp, "lblCaStav", 300, 7080, 9800, 1000, "", 9, False, RGB(0, 100, 0))

    strDiag = mod_UI_Spolocne.DlgUlozFormular(frm, strTmp, FRM_CA)
    Call mod_00_Common.SetNastavenie(KLUC_VER_CA, VERZIA_CA, "Verzia okna Čísla pre aplikáciu (frmCislaAplikacie)")
    Call mod_00_Common.ZapisLog("mod_UI_CislaAplikacie.VytvorOkno", "INFO", "Okno čísel pre aplikáciu vytvorené. " & strDiag)
    Exit Sub
Chyba:
    strE = Err.Description
    Call mod_00_Common.ZapisLog("mod_UI_CislaAplikacie.VytvorOkno", "ERROR", strE)
    On Error Resume Next
    If Len(strTmp) > 0 Then DoCmd.Close acForm, strTmp, acSaveNo
    On Error GoTo 0
    Err.Raise vbObjectError + 732, "VytvorOkno", "Okno sa nepodarilo vytvoriť: " & strE
End Sub

Public Function CislaAplikacieUI() As Boolean
    On Error GoTo Chyba
    Call mod_15_Zamestnanci.ZabezpecModel(CurrentDb)
    Call mod_19_TerminalImport.ZabezpecTabulky(CurrentDb)
    If mod_00_Common.GetNastavenie(KLUC_VER_CA, "") <> VERZIA_CA Or Not mod_00_Common.FormularExistujeDB(FRM_CA) Then Call VytvorOkno
    If mod_00_Common.FormIsOpen(FRM_CA) Then DoCmd.Close acForm, FRM_CA, acSaveNo
    DoCmd.OpenForm FRM_CA, acNormal
    Call Obnov("")
    CislaAplikacieUI = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_CislaAplikacie.CislaAplikacieUI", "ERROR", Err.Description)
    MsgBox "Okno sa nepodarilo otvoriť: " & Err.Description, vbExclamation, NADPIS
End Function

Private Sub Obnov(ByVal strStav As String)
    Dim frm As Form
    Set frm = Forms(FRM_CA)
    frm!lstCisla.RowSource = mod_32_CislaAplikacie.SqlZoznam()
    frm!lstCisla.Value = Null
    frm!txtCaCislo = Null
    Select Case mod_32_CislaAplikacie.Rezim()
        Case "N": frm!lblCaRezim.Caption = "Do aplikácie idú náhradné čísla."
        Case "S": frm!lblCaRezim.Caption = "Do aplikácie idú SKUTOČNÉ osobné čísla."
        Case Else: frm!lblCaRezim.Caption = "Zatiaľ nerozhodnuté, Access sa opýta pred prvým odoslaním."
    End Select
    frm!lblCaStav.Caption = strStav
End Sub

Private Function VybranyOC() As String
    VybranyOC = Trim$(CStr(Nz(Forms(FRM_CA)!lstCisla.Value, "")))
End Function

Public Function Ca_VyberUI() As Boolean
    On Error Resume Next
    Forms(FRM_CA)!txtCaCislo = Forms(FRM_CA)!lstCisla.Column(3)
    Ca_VyberUI = True
End Function

' Zapnutie náhradných čísel. Ak už aplikácia pozná skutočné, človek musí vedieť, čo ho čaká.
Private Function Zapni() As Boolean
    If mod_32_CislaAplikacie.JeNahradne() Then Zapni = True: Exit Function
    If mod_32_CislaAplikacie.MaRazeniaZAplikacie() Then
        If MsgBox("Aplikácia už používa skutočné osobné čísla. Po zmene:" & vbCrLf & vbCrLf & "1. správca zmení číslo každého zamestnanca aj v aplikácii (Správa, Zamestnanci)," & vbCrLf & _
                  "2. zamestnanci sa budú prihlasovať novým číslom," & vbCrLf & "3. staré čísla môžu ostať v zálohách servera." & vbCrLf & vbCrLf & "Ak má niekto v aplikácii už náhradné číslo, zadajte ho tu ručne. Používať náhradné čísla?", _
                  vbExclamation + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
    End If
    Call mod_32_CislaAplikacie.NastavRezim("N")
    Zapni = True
End Function

Public Function Ca_PridelUI() As Boolean
    On Error GoTo Chyba
    Dim n As Long, strE As String
    If Not Zapni() Then Exit Function
    n = mod_32_CislaAplikacie.PrideliChybajucim(strE)
    Call Obnov(IIf(Len(strE) > 0, "Pridelenie sa nedokončilo: " & strE, "Pridelené: " & n & ". Vytlačte zoznam, každému odovzdajte jeho číslo a čísla vložte v aplikácii pri zakladaní účtov."))
    Ca_PridelUI = (Len(strE) = 0)
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_CislaAplikacie.Ca_PridelUI", "ERROR", Err.Description)
    MsgBox "Čísla sa nepodarilo prideliť: " & Err.Description, vbExclamation, NADPIS
End Function

Public Function Ca_UlozUI() As Boolean
    On Error GoTo Chyba
    Dim strOC As String, strC As String, strStare As String, strE As String
    strOC = VybranyOC()
    If Len(strOC) = 0 Then MsgBox "Označte zamestnanca v zozname.", vbInformation, NADPIS: Exit Function
    strC = Trim$(CStr(Nz(Forms(FRM_CA)!txtCaCislo.Value, "")))
    strStare = CStr(Nz(Forms(FRM_CA)!lstCisla.Column(3), ""))
    If strC = strStare And Len(strC) > 0 Then Exit Function
    If mod_32_CislaAplikacie.HoleCislo(strC) = mod_32_CislaAplikacie.HoleCislo(strOC) Then MsgBox "Toto je skutočné osobné číslo zamestnanca. Zadajte iné.", vbExclamation, NADPIS: Exit Function
    strE = mod_32_CislaAplikacie.OverCislo(strOC, strC)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS: Exit Function
    If Len(strStare) > 0 Then
        If MsgBox("Zmeniť číslo " & strStare & " na " & strC & "?" & vbCrLf & vbCrLf & "Zmeňte ho aj v aplikácii. Čo ešte príde pod starým číslom, sa zamestnancovi nepriradí.", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
    End If
    If Not Zapni() Then Exit Function
    strE = mod_32_CislaAplikacie.UlozCislo(strOC, strC)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS: Exit Function
    Call Obnov("Uložené.")
    Ca_UlozUI = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_CislaAplikacie.Ca_UlozUI", "ERROR", Err.Description)
    MsgBox "Číslo sa nepodarilo uložiť: " & Err.Description, vbExclamation, NADPIS
End Function

Public Function Ca_TlacUI() As Boolean
    On Error GoTo Chyba
    Dim strC As String
    strC = mod_32_CislaAplikacie.ZapisZoznamNaTlac()
    Application.FollowHyperlink strC
    Forms(FRM_CA)!lblCaStav.Caption = "Zoznam sa otvoril v prehliadači, vytlačte ho a potom súbor zmažte: " & strC
    Ca_TlacUI = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_CislaAplikacie.Ca_TlacUI", "ERROR", Err.Description)
    MsgBox "Zoznam sa nepodarilo otvoriť: " & Err.Description & IIf(Len(strC) > 0, vbCrLf & vbCrLf & "Súbor: " & strC, ""), vbExclamation, NADPIS
End Function

Public Function Ca_CislaUI() As Boolean
    On Error GoTo Chyba
    Dim strC As String
    strC = mod_32_CislaAplikacie.ZapisCisla()
    Forms(FRM_CA)!lblCaStav.Caption = "Čísla bez mien sú v súbore " & strC & ". Správca ich vloží v aplikácii (Správa, Prístup zamestnancov)."
    Ca_CislaUI = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_CislaAplikacie.Ca_CislaUI", "ERROR", Err.Description)
    MsgBox "Súbor sa nepodarilo zapísať: " & Err.Description, vbExclamation, NADPIS
End Function

Public Function Ca_PrepniUI() As Boolean
    On Error GoTo Chyba
    If mod_32_CislaAplikacie.JeNahradne() Then
        If MsgBox("Naozaj posielať do aplikácie skutočné osobné čísla?" & vbCrLf & vbCrLf & "Kto má pridelené náhradné číslo, bude ho používať ďalej. Ostatní pôjdu pod skutočným osobným číslom.", vbExclamation + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
        Call mod_32_CislaAplikacie.NastavRezim("S")
    ElseIf Not Zapni() Then
        Exit Function
    End If
    Call Obnov(IIf(mod_32_CislaAplikacie.JeNahradne(), "Kto číslo nemá, toho údaje sa do aplikácie neodošlú.", ""))
    Ca_PrepniUI = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_UI_CislaAplikacie.Ca_PrepniUI", "ERROR", Err.Description)
    MsgBox "Nastavenie sa nepodarilo zmeniť: " & Err.Description, vbExclamation, NADPIS
End Function

Public Function Ca_ZavriUI() As Boolean
    On Error Resume Next
    DoCmd.Close acForm, FRM_CA, acSaveNo
    Ca_ZavriUI = True
End Function
