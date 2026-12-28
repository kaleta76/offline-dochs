Attribute VB_Name = "mod_25_NadcasVykaz"
'@Verzia 1.0.2
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_25_NadcasVykaz
' POPIS: Tlačová zostava "Mesačný výkaz nadčasov a príplatkov" (rptNadcasVykaz): A4 na šírku, jeden výkaz na osobu a mesiac,
'        strana 2 pri každom. Riadky pripraví mod_24_Nadcas.NaplnVykaz, súčty sú z tabuľky NadcasMesiac.
'        Zostava sa pri každom zobrazení vytvorí nanovo podľa nastavení nadčasov (názvy stĺpcov, sadzby, texty, útvar).
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - OtvorVykaz(zoznam, rok, mesiac)  : Naplní riadky, vytvorí zostavu a otvorí náhľad. Vráti chybovú správu, prázdna = OK.
' - NcSucet(a, b)                    : Rozdiel dvoch časov ako text H:MM (pre zostavu).
'===============================================================================

Private Const NAZOV_ZOSTAVY As String = "rptNadcasVykaz"
Private Const SEK_HLAVA As Long = 5            ' záhlavie skupiny (osoba)
Private Const SEK_PATA As Long = 6             ' päta skupiny (osoba)

' stĺpce: x a šírky v twipoch (spolu 15650, A4 na šírku s okrajmi 1 cm)
Private Const S_CAS As Long = 1200
Private Const S_HOD As Long = 600
Private Const S_POH As Long = 650
' výšky: 31 dní, súčty a podpisy sa musia zmestiť na jednu stranu (A4 na šírku má medzi okrajmi 10772 twipov)
Private Const V_STLPCE As Long = 1050          ' kde v hlavičke začínajú záhlavia stĺpcov
Private Const V_HLAVA As Long = 1900
Private Const V_RIADOK As Long = 205
Private Const V_SUCET As Long = 220
Private Const V_STRANA2 As Long = 2370         ' zlom strany v päte osoby

Private mX As Long

Private Sub Popis(ByVal strRpt As String, ByVal lSek As Long, ByVal lX As Long, ByVal lY As Long, ByVal lW As Long, ByVal lH As Long, ByVal strText As String, _
                  Optional ByVal lVelkost As Long = 8, Optional ByVal bTucne As Boolean = False, Optional ByVal bRam As Boolean = False, Optional ByVal lZarov As Long = 1)
    Dim ctl As Control
    Set ctl = CreateReportControl(strRpt, acLabel, lSek, "", "", lX, lY, lW, lH)
    If Len(strText) = 0 Then strText = " "
    ctl.Caption = Replace(strText, "&", "&&")
    ctl.FontSize = lVelkost
    ctl.FontBold = bTucne
    ctl.TextAlign = lZarov                      ' 1 vľavo, 2 na stred, 3 vpravo
    ctl.BorderStyle = IIf(bRam, 1, 0)
End Sub

Private Sub Pole(ByVal strRpt As String, ByVal lSek As Long, ByVal lX As Long, ByVal lY As Long, ByVal lW As Long, ByVal lH As Long, ByVal strZdroj As String, _
                 Optional ByVal lVelkost As Long = 8, Optional ByVal bTucne As Boolean = False, Optional ByVal lZarov As Long = 2)
    Dim ctl As Control
    Set ctl = CreateReportControl(strRpt, acTextBox, lSek, "", "", lX, lY, lW, lH)
    ctl.ControlSource = strZdroj
    ctl.FontSize = lVelkost
    ctl.FontBold = bTucne
    ctl.TextAlign = lZarov
    ctl.BorderStyle = 1
    If lSek = acDetail And lVelkost < 8 Then ctl.CanGrow = True   ' rastú len časy a dôvod
End Sub

' Dvojica čas od - do a počet hodín: záhlavie, riadok dňa, súčty. strS = súčet z riadkov, strF = použité na fond, strZ = zostatok, strN = náhradné voľno, strC = celé hodiny.
Private Sub Dvojica(ByVal strRpt As String, ByVal strNazov As String, ByVal strSadzba As String, ByVal strCas As String, ByVal strHod As String, _
                    ByVal strS As String, ByVal strF As String, ByVal strZ As String, ByVal strN As String, ByVal strC As String)
    Dim v As Variant, i As Long
    Call Popis(strRpt, SEK_HLAVA, mX, V_STLPCE, S_CAS + S_HOD, 620, strNazov & vbCrLf & strSadzba & " %", 8, True, True, 2)
    Call Popis(strRpt, SEK_HLAVA, mX, V_STLPCE + 620, S_CAS, 230, "od - do", 7, False, True, 2)
    Call Popis(strRpt, SEK_HLAVA, mX + S_CAS, V_STLPCE + 620, S_HOD, 230, "hod.", 7, False, True, 2)
    Call Pole(strRpt, acDetail, mX, 0, S_CAS, V_RIADOK, strCas, 7)
    Call Pole(strRpt, acDetail, mX + S_CAS, 0, S_HOD, V_RIADOK, strHod)
    i = 0
    For Each v In Array(strS, strF, strZ, strN, strC)
        If Len(CStr(v)) > 0 Then Call Pole(strRpt, SEK_PATA, mX, 50 + i * V_SUCET, S_CAS + S_HOD, V_SUCET, CStr(v), IIf(i = 4, 9, 8), (i = 4), 3)
        i = i + 1
    Next v
    mX = mX + S_CAS + S_HOD
End Sub

' Rozdiel dvoch časov v minútach ako H:MM.
Public Function NcSucet(ByVal vA As Variant, ByVal vB As Variant) As String
    NcSucet = mod_24_Nadcas.NcHM(CLng(Nz(vA, 0)) - CLng(Nz(vB, 0)))
End Function

Private Sub VytvorZostavu(ByVal iRok As Long, ByVal iMes As Long)
    On Error GoTo Chyba
    Dim rpt As Report, strR As String, obj As AccessObject, ctl As Control, i As Long, lY As Long, strE As String, v As Variant, a() As String
    For Each obj In CurrentProject.AllReports
        If obj.Name = NAZOV_ZOSTAVY Then DoCmd.DeleteObject acReport, NAZOV_ZOSTAVY: Exit For
    Next obj

    Set rpt = CreateReport
    strR = rpt.Name
    rpt.RecordSource = "SELECT V.*, M.ChybaFondMin, M.Nadcas1Min, M.Nadcas2Min, M.Fond1Min, M.Fond2Min, M.NV1Hod, M.NV2Hod, M.Preplatit1Hod, M.Preplatit2Hod, " & _
        "M.NocSpolu, M.SobNedSpolu, M.SviatokSpolu, M.NocMin, M.SobNedMin, M.SviatokMin, M.NocHod, M.SobNedHod, M.SviatokHod, M.NVSviatokHod, " & _
        "IIf(Nz(Z.CeleMeno,'')<>'', Z.CeleMeno, Trim(Nz(Z.Titul,'') & ' ' & Nz(Z.Meno,'') & ' ' & Nz(Z.Priezvisko,''))) AS MenoZam " & _
        "FROM (NadcasVykaz AS V INNER JOIN NadcasMesiac AS M ON (V.OsobneCislo = M.OsobneCislo) AND (V.Rok = M.Rok) AND (V.Mesiac = M.Mesiac)) " & _
        "LEFT JOIN Zamestnanci AS Z ON V.OsobneCislo = Z.OsobneCislo;"
    rpt.Caption = mod_24_Nadcas.NcNastavenie("Nadpis")
    rpt.Width = 15650
    On Error Resume Next                        ' bez nainštalovanej tlačiarne sa orientácia nedá nastaviť, zostava sa aj tak vytvorí
    rpt.Printer.Orientation = 2                 ' na šírku
    rpt.Printer.PaperSize = 9                   ' A4
    rpt.Printer.LeftMargin = 567: rpt.Printer.RightMargin = 567
    rpt.Printer.TopMargin = 567: rpt.Printer.BottomMargin = 567
    If Err.Number <> 0 Then Call mod_00_Common.ZapisLog("mod_25_NadcasVykaz", "WARN", "Orientáciu strany nastavte ručne v náhľade: " & Err.Description)
    Err.Clear
    On Error GoTo Chyba

    Call CreateGroupLevel(strR, "OsobneCislo", True, True)
    Call CreateGroupLevel(strR, "Datum", False, False)
    rpt.Section(acPageHeader).Height = 0
    rpt.Section(acPageFooter).Height = 0
    rpt.Section(SEK_HLAVA).Height = V_HLAVA
    rpt.Section(acDetail).Height = V_RIADOK
    rpt.Section(acDetail).CanGrow = True
    For Each v In Array(acDetail, SEK_HLAVA, SEK_PATA)      ' bez striedania sivej: každá druhá hlavička a päta by bola sivá
        rpt.Section(v).BackColor = RGB(255, 255, 255)
        rpt.Section(v).AlternateBackColor = RGB(255, 255, 255)
    Next v
    rpt.Section(SEK_PATA).Height = 9120
    rpt.Section(SEK_PATA).KeepTogether = False
    rpt.Section(SEK_PATA).ForceNewPage = 2      ' ďalšia osoba na novom liste

    ' --- hlavička ---
    Call Popis(strR, SEK_HLAVA, 0, 0, 9000, 320, mod_24_Nadcas.NcNastavenie("Utvar"), 10, True)
    Call Popis(strR, SEK_HLAVA, 0, 340, 9000, 380, mod_24_Nadcas.NcNastavenie("Nadpis"), 14, True)
    Call Popis(strR, SEK_HLAVA, 9200, 0, 2100, 300, "Za mesiac / rok:", 9)
    Call Popis(strR, SEK_HLAVA, 11300, 0, 4300, 300, mod_00_Common.NazovMesiacaSlovensky(iMes) & " " & iRok, 10, True)
    Call Popis(strR, SEK_HLAVA, 9200, 330, 2100, 300, "Evidenčné číslo:", 9)
    Call Popis(strR, SEK_HLAVA, 9200, 660, 2100, 300, "Meno a priezvisko:", 9)
    Call Pole(strR, SEK_HLAVA, 11300, 330, 4300, 300, "OsobneCislo", 10, True, 1)
    Call Pole(strR, SEK_HLAVA, 11300, 660, 4300, 300, "MenoZam", 10, True, 1)

    ' --- stĺpce ---
    Call Popis(strR, SEK_HLAVA, 0, V_STLPCE, 900, 850, "Deň", 8, True, True, 2)
    Call Pole(strR, acDetail, 0, 0, 900, V_RIADOK, "DenText", 8, False, 1)
    mX = 900
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("Stlpec1"), mod_24_Nadcas.NcNastavenie("Sadzba1"), "Cas1", "Hod1", _
                 "=NcHM([Nadcas1Min])", "=NcHM([Fond1Min])", "=NcSucet([Nadcas1Min],[Fond1Min])", "=[NV1Hod]", "=[Preplatit1Hod]")
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("Stlpec2"), mod_24_Nadcas.NcNastavenie("Sadzba2"), "Cas2", "Hod2", _
                 "=NcHM([Nadcas2Min])", "=NcHM([Fond2Min])", "=NcSucet([Nadcas2Min],[Fond2Min])", "=[NV2Hod]", "=[Preplatit2Hod]")
    For i = 1 To 3                               ' pohotovosť: prázdne stĺpce na ručné doplnenie
        Call Popis(strR, SEK_HLAVA, mX, V_STLPCE, 2 * S_POH, 620, mod_24_Nadcas.NcNastavenie("StlpecPoh" & i), 7, True, True, 2)
        Call Popis(strR, SEK_HLAVA, mX, V_STLPCE + 620, S_POH, 230, "PD", 7, False, True, 2)
        Call Popis(strR, SEK_HLAVA, mX + S_POH, V_STLPCE + 620, S_POH, 230, "S, N", 7, False, True, 2)
        Call Pole(strR, acDetail, mX, 0, S_POH, V_RIADOK, "")
        Call Pole(strR, acDetail, mX + S_POH, 0, S_POH, V_RIADOK, "")
        Call Pole(strR, SEK_PATA, mX, 50 + 4 * V_SUCET, S_POH, V_SUCET, "")
        Call Pole(strR, SEK_PATA, mX + S_POH, 50 + 4 * V_SUCET, S_POH, V_SUCET, "")
        mX = mX + 2 * S_POH
    Next i
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("StlpecNoc"), mod_24_Nadcas.NcNastavenie("SadzbaNoc"), "CasNoc", "HodNoc", _
                 "=NcHM([NocSpolu])", "=NcSucet([NocSpolu],[NocMin])", "=NcHM([NocMin])", "", "=[NocHod]")
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("StlpecSobNed"), mod_24_Nadcas.NcNastavenie("SadzbaSobNed"), "CasSobNed", "HodSobNed", _
                 "=NcHM([SobNedSpolu])", "=NcSucet([SobNedSpolu],[SobNedMin])", "=NcHM([SobNedMin])", "", "=[SobNedHod]")
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("StlpecSviatok"), mod_24_Nadcas.NcNastavenie("SadzbaSviatok"), "CasSviatok", "HodSviatok", _
                 "=NcHM([SviatokSpolu])", "=NcSucet([SviatokSpolu],[SviatokMin])", "=NcHM([SviatokMin])", "=[NVSviatokHod]", "=[SviatokHod]")
    Call Popis(strR, SEK_HLAVA, mX, V_STLPCE, 1850, 850, "Dôvod", 8, True, True, 2)
    Call Pole(strR, acDetail, mX, 0, 1850, V_RIADOK, "Dovod", 7, False, 1)

    ' --- súčty ---
    i = 0
    For Each v In Array("Spolu", "Na fond", "Zostáva", "Náhr. v.", "Hodiny")
        Call Popis(strR, SEK_PATA, 0, 50 + i * V_SUCET, 900, V_SUCET, CStr(v), 8, (i = 4), True)
        i = i + 1
    Next v
    Call Popis(strR, SEK_PATA, 0, 1200, 7000, 240, "Na fond = nadčas použitý na vyrovnanie chýbajúceho mesačného fondu. Chýbajúci fond mesiaca:", 8)
    Call Pole(strR, SEK_PATA, 7050, 1190, 900, 240, "=NcHM([ChybaFondMin])", 8, True)
    Call Popis(strR, SEK_PATA, 0, 1450, 15600, 220, "Hodiny = celé hodiny na preplatenie po odpočte fondu a náhradného voľna; v stĺpcoch príplatkov celé hodiny príplatku (za sviatok po odpočte voľna).", 7)
    For i = 1 To 3
        Call Popis(strR, SEK_PATA, (i - 1) * 5200, 1780, 4900, 270, mod_24_Nadcas.NcNastavenie("Podpis" & i) & ": ______________________________", 9)
        Call Popis(strR, SEK_PATA, (i - 1) * 5200, 2070, 4900, 270, "Dátum: ____________", 9)
    Next i

    ' --- strana 2 ---
    Set ctl = CreateReportControl(strR, acPageBreak, SEK_PATA, "", "", 0, V_STRANA2)
    Call Popis(strR, SEK_PATA, 0, V_STRANA2 + 150, 15600, 400, mod_24_Nadcas.NcNastavenie("Strana2Nadpis"), 13, True)
    Call Pole(strR, SEK_PATA, 0, 2970, 15600, 320, "=[OsobneCislo] & ""  "" & [MenoZam] & ""  " & Format$(iMes, "00") & "/" & iRok & """", 10, False, 1)
    Call Popis(strR, SEK_PATA, 0, 3420, 15600, 2400, mod_24_Nadcas.NcNastavenie("Strana2Text"), 10)
    lY = 5920
    a = Split(Replace(mod_24_Nadcas.NcNastavenie("Strana2Polia"), vbCrLf, vbLf), vbLf)
    For i = 0 To UBound(a)
        If Len(Trim$(a(i))) > 0 And lY <= 8770 Then
            Call Popis(strR, SEK_PATA, 0, lY, 6000, 300, Trim$(a(i)), 10)
            Call Popis(strR, SEK_PATA, 6100, lY, 6000, 300, "________________________________", 10)
            lY = lY + 360
        End If
    Next i

    DoCmd.Close acReport, strR, acSaveYes
    DoCmd.Rename NAZOV_ZOSTAVY, acReport, strR
    Exit Sub
Chyba:
    strE = Err.Description
    Call mod_00_Common.ZapisLog("mod_25_NadcasVykaz.VytvorZostavu", "ERROR", strE)
    On Error Resume Next
    If Len(strR) > 0 Then DoCmd.Close acReport, strR, acSaveNo
    On Error GoTo 0
    Err.Raise vbObjectError + 725, "VytvorZostavu", "Výkaz sa nepodarilo vytvoriť: " & strE
End Sub

Public Function OtvorVykaz(ByVal vZoznam As Variant, ByVal iRok As Long, ByVal iMes As Long) As String
    On Error GoTo Chyba
    Dim n As Long
    If mod_00_Common.TabulkaExistuje("NadcasVykaz") Then DoCmd.Close acReport, NAZOV_ZOSTAVY, acSaveNo
    n = mod_24_Nadcas.NaplnVykaz(vZoznam, iRok, iMes)
    If n = 0 Then OtvorVykaz = "Vybraní zamestnanci nemajú v tomto mesiaci nariadený nadčas ani príplatok. Najprv mesiac prepočítajte.": Exit Function
    Call VytvorZostavu(iRok, iMes)
    Call mod_UI_Core.UI_ZobrazPasKariet
    DoCmd.OpenReport ReportName:=NAZOV_ZOSTAVY, View:=acViewPreview
    Exit Function
Chyba:
    OtvorVykaz = Err.Description
    Call mod_00_Common.ZapisLog("mod_25_NadcasVykaz.OtvorVykaz", "ERROR", Err.Description)
End Function
