Attribute VB_Name = "mod_25_NadcasVykaz"
'@Verzia 1.1.2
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
Private Const SEK_STR2 As Long = 6             ' päta skupiny (osoba): strana 2, vždy na novom liste
Private Const SEK_PATA As Long = 8             ' päta vnútornej skupiny (mesiac osoby): súčty a podpisy

' stĺpce: x a šírky v twipoch (spolu 15650, A4 na šírku s okrajmi 1 cm)
Private Const S_CAS As Long = 1200
Private Const S_HOD As Long = 600
Private Const S_POH As Long = 650
' výšky: 31 dní, súčty a podpisy sa musia zmestiť na jednu stranu (A4 na šírku má medzi okrajmi 10772 twipov)
Private Const V_STLPCE As Long = 1000          ' kde v hlavičke začínajú záhlavia stĺpcov
Private Const V_HLAVA As Long = 1850
Private Const V_RIADOK As Long = 195
Private Const V_SUCET As Long = 210
Private Const V_PODPISY As Long = 1660                ' kde v súčtoch začínajú podpisy

Private mX As Long
Private mKonto As Boolean                     ' riadok „Nevyčerpané voľno“ a jeho rozpis (len ak sa vedie konto voľna)
Private mRast As Boolean                      ' riadky dní môžu rásť (dlhý dôvod alebo viac časov v jednom dni)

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
    If lSek = acDetail Then ctl.CanGrow = mRast
End Sub

' Dvojica čas od - do a počet hodín: záhlavie, riadok dňa, súčty. strS = súčet z riadkov, strF = použité na fond, strZ = zostatok, strN = náhradné voľno, strC = celé hodiny, strPrep = pole nevyčerpaného voľna.
Private Sub Dvojica(ByVal strRpt As String, ByVal strNazov As String, ByVal strSadzba As String, ByVal strCas As String, ByVal strHod As String, _
                    ByVal strS As String, ByVal strF As String, ByVal strZ As String, ByVal strN As String, ByVal strC As String, Optional ByVal strPrep As String = "")
    Dim v As Variant, i As Long
    Call Popis(strRpt, SEK_HLAVA, mX, V_STLPCE, S_CAS + S_HOD, 620, strNazov & vbCrLf & strSadzba & " %", 8, True, True, 2)
    Call Popis(strRpt, SEK_HLAVA, mX, V_STLPCE + 620, S_CAS, 230, "od - do", 7, False, True, 2)
    Call Popis(strRpt, SEK_HLAVA, mX + S_CAS, V_STLPCE + 620, S_HOD, 230, "hod.", 7, False, True, 2)
    Call Pole(strRpt, acDetail, mX, 0, S_CAS, V_RIADOK, strCas, 7)
    Call Pole(strRpt, acDetail, mX + S_CAS, 0, S_HOD, V_RIADOK, strHod, 7)
    i = 0
    For Each v In Array(strS, strF, strZ, strN)
        If Len(CStr(v)) > 0 Then Call Pole(strRpt, SEK_PATA, mX, 50 + i * V_SUCET, S_CAS + S_HOD, V_SUCET, CStr(v), 8, False, 3)
        i = i + 1
    Next v
    If mKonto And Len(strPrep) > 0 Then
        Call Pole(strRpt, SEK_PATA, mX, 50 + 4 * V_SUCET, S_CAS + S_HOD, V_SUCET, "=NcHM([" & strPrep & "])", 8, False, 3)
        strC = "=NcSpolu([" & strC & "],[" & strPrep & "])"
    Else
        strC = "=Nz([" & strC & "],0)"
    End If
    Call Pole(strRpt, SEK_PATA, mX, 50 + RiadokHodin() * V_SUCET, S_CAS + S_HOD, V_SUCET, strC, 9, True, 3)
    mX = mX + S_CAS + S_HOD
End Sub

' Poradie riadka Hodiny v súčtoch (s kontom voľna je pred ním riadok navyše).
Private Function RiadokHodin() As Long
    RiadokHodin = IIf(mKonto, 5, 4)
End Function

' Rozdiel dvoch časov v minútach ako H:MM.
Public Function NcSucet(ByVal vA As Variant, ByVal vB As Variant) As String
    NcSucet = mod_24_Nadcas.NcHM(CLng(Nz(vA, 0)) - CLng(Nz(vB, 0)))
End Function

Private Sub VytvorZostavu(ByVal iRok As Long, ByVal iMes As Long)
    On Error GoTo Chyba
    Dim rpt As Report, strR As String, obj As AccessObject, i As Long, lPodpisy As Long, ctl As Control, lY As Long, strE As String, v As Variant, a() As String
    For Each obj In CurrentProject.AllReports
        If obj.Name = NAZOV_ZOSTAVY Then DoCmd.DeleteObject acReport, NAZOV_ZOSTAVY: Exit For
    Next obj

    mRast = DCount("*", "NadcasVykaz", "Len(Nz(Dovod,''))>24 Or Len(Nz(Cas1,''))>13 Or Len(Nz(Cas2,''))>13 Or Len(Nz(CasNoc,''))>13 Or Len(Nz(CasSobNed,''))>13 Or Len(Nz(CasSviatok,''))>13") > 0
    Set rpt = CreateReport
    strR = rpt.Name
    mKonto = mod_26_KontoVolna.ZaciatokKonta() > 0 And iRok * 12 + iMes >= mod_26_KontoVolna.ZaciatokKonta()
    If mKonto Then Call mod_26_KontoVolna.ZabezpecTabulky(CurrentDb)
    lPodpisy = V_PODPISY + IIf(mKonto, V_SUCET + 220, 0)
    rpt.RecordSource = "SELECT V.*, M.ChybaFondMin, M.Nadcas1Min, M.Nadcas2Min, M.Fond1Min, M.Fond2Min, M.NV1Hod, M.NV2Hod, M.Preplatit1Hod, M.Preplatit2Hod, " & _
        "M.NocSpolu, M.SobNedSpolu, M.SviatokSpolu, M.NocMin, M.SobNedMin, M.SviatokMin, M.NocHod, M.SobNedHod, M.SviatokHod, M.NVSviatokHod, " & _
        IIf(mKonto, "K.Prep1Min, K.Prep2Min, K.Prep3Min, K.Rozpis, ", "") & _
        "IIf(Nz(Z.CeleMeno,'')<>'', Z.CeleMeno, Trim(Nz(Z.Titul,'') & ' ' & Nz(Z.Meno,'') & ' ' & Nz(Z.Priezvisko,''))) AS MenoZam " & _
        "FROM (" & IIf(mKonto, "(", "") & "NadcasVykaz AS V LEFT JOIN NadcasMesiac AS M ON (V.OsobneCislo = M.OsobneCislo) AND (V.Rok = M.Rok) AND (V.Mesiac = M.Mesiac)) " & _
        IIf(mKonto, "LEFT JOIN NVMesiac AS K ON (V.OsobneCislo = K.OsobneCislo) AND (V.Rok = K.Rok) AND (V.Mesiac = K.Mesiac)) ", "") & _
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

    ' Strana 2 má vlastnú pätu so zlomom pred sekciou. Zlom strany vnútri päty robil prázdny list, keď padol tesne pod okraj strany (skúška 2.21.1).
    Call CreateGroupLevel(strR, "OsobneCislo", True, True)
    Call CreateGroupLevel(strR, "Mesiac", False, True)
    Call CreateGroupLevel(strR, "Datum", False, False)
    rpt.Section(acPageHeader).Height = 0
    rpt.Section(acPageFooter).Height = 0
    rpt.Section(SEK_HLAVA).Height = V_HLAVA
    rpt.Section(acDetail).Height = V_RIADOK
    rpt.Section(acDetail).CanGrow = mRast
    For Each v In Array(acDetail, SEK_HLAVA, SEK_PATA, SEK_STR2)      ' bez striedania sivej: každá druhá hlavička a päta by bola sivá
        rpt.Section(v).BackColor = RGB(255, 255, 255)
        rpt.Section(v).AlternateBackColor = RGB(255, 255, 255)
    Next v
    rpt.Section(SEK_PATA).Height = lPodpisy + 540
    rpt.Section(SEK_PATA).CanGrow = mKonto      ' dlhý rozpis nevyčerpaného voľna
    rpt.Section(SEK_PATA).KeepTogether = True   ' keď sa nezmestí, prejde na ďalší list celá
    rpt.Section(SEK_STR2).Height = 6600
    rpt.Section(SEK_STR2).KeepTogether = True
    rpt.Section(SEK_STR2).ForceNewPage = 3      ' pred stranou 2 aj za ňou (ďalšia osoba na novom liste)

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
    Call Pole(strR, acDetail, 0, 0, 900, V_RIADOK, "DenText", 7, False, 1)
    mX = 900
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("Stlpec1"), mod_24_Nadcas.NcNastavenie("Sadzba1"), "Cas1", "Hod1", _
                 "=NcHM([Nadcas1Min])", "=NcHM([Fond1Min])", "=NcSucet([Nadcas1Min],[Fond1Min])", "=Nz([NV1Hod],0)", "Preplatit1Hod", "Prep1Min")
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("Stlpec2"), mod_24_Nadcas.NcNastavenie("Sadzba2"), "Cas2", "Hod2", _
                 "=NcHM([Nadcas2Min])", "=NcHM([Fond2Min])", "=NcSucet([Nadcas2Min],[Fond2Min])", "=Nz([NV2Hod],0)", "Preplatit2Hod", "Prep2Min")
    For i = 1 To 3                               ' pohotovosť: prázdne stĺpce na ručné doplnenie
        Call Popis(strR, SEK_HLAVA, mX, V_STLPCE, 2 * S_POH, 620, mod_24_Nadcas.NcNastavenie("StlpecPoh" & i), 7, True, True, 2)
        Call Popis(strR, SEK_HLAVA, mX, V_STLPCE + 620, S_POH, 230, "PD", 7, False, True, 2)
        Call Popis(strR, SEK_HLAVA, mX + S_POH, V_STLPCE + 620, S_POH, 230, "S, N", 7, False, True, 2)
        Call Pole(strR, acDetail, mX, 0, S_POH, V_RIADOK, "")
        Call Pole(strR, acDetail, mX + S_POH, 0, S_POH, V_RIADOK, "")
        Call Pole(strR, SEK_PATA, mX, 50 + RiadokHodin() * V_SUCET, S_POH, V_SUCET, "")
        Call Pole(strR, SEK_PATA, mX + S_POH, 50 + RiadokHodin() * V_SUCET, S_POH, V_SUCET, "")
        mX = mX + 2 * S_POH
    Next i
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("StlpecNoc"), mod_24_Nadcas.NcNastavenie("SadzbaNoc"), "CasNoc", "HodNoc", _
                 "=NcHM([NocSpolu])", "=NcSucet([NocSpolu],[NocMin])", "=NcHM([NocMin])", "", "NocHod")
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("StlpecSobNed"), mod_24_Nadcas.NcNastavenie("SadzbaSobNed"), "CasSobNed", "HodSobNed", _
                 "=NcHM([SobNedSpolu])", "=NcSucet([SobNedSpolu],[SobNedMin])", "=NcHM([SobNedMin])", "", "SobNedHod")
    Call Dvojica(strR, mod_24_Nadcas.NcNastavenie("StlpecSviatok"), mod_24_Nadcas.NcNastavenie("SadzbaSviatok"), "CasSviatok", "HodSviatok", _
                 "=NcHM([SviatokSpolu])", "=NcSucet([SviatokSpolu],[SviatokMin])", "=NcHM([SviatokMin])", "=Nz([NVSviatokHod],0)", "SviatokHod", "Prep3Min")
    Call Popis(strR, SEK_HLAVA, mX, V_STLPCE, 1850, 850, "Dôvod", 8, True, True, 2)
    Call Pole(strR, acDetail, mX, 0, 1850, V_RIADOK, "Dovod", 7, False, 1)

    ' --- súčty ---
    i = 0
    For Each v In Split("Spolu|Na fond|Zostáva|Náhr. v." & IIf(mKonto, "|Nevyč. v.", "") & "|Hodiny", "|")
        Call Popis(strR, SEK_PATA, 0, 50 + i * V_SUCET, 900, V_SUCET, CStr(v), 8, (i = RiadokHodin()), True)
        i = i + 1
    Next v
    lY = IIf(mKonto, V_SUCET, 0)
    Call Popis(strR, SEK_PATA, 0, 1140 + lY, 7000, 230, "Na fond = nadčas použitý na vyrovnanie chýbajúceho mesačného fondu. Chýbajúci fond mesiaca:", 8)
    Call Pole(strR, SEK_PATA, 7050, 1130 + lY, 900, 230, "=NcHM([ChybaFondMin])", 8, True)
    Call Popis(strR, SEK_PATA, 0, 1380 + lY, 15600, 210, "Hodiny = celé hodiny na preplatenie po odpočte fondu a náhradného voľna; v stĺpcoch príplatkov celé hodiny príplatku (za sviatok po odpočte voľna)." & _
        IIf(mKonto, " Nevyčerpané voľno sa prepláca na minúty.", ""), 7)
    If mKonto Then
        Set ctl = CreateReportControl(strR, acTextBox, SEK_PATA, "", "", 0, 1600 + lY, 15600, 210)
        ctl.ControlSource = "=IIf(Len(Nz([Rozpis],''))>0,'Nevyčerpané voľno (Nevyč. v.) ' & [Rozpis],'')"
        ctl.FontSize = 7
        ctl.BorderStyle = 0
        ctl.CanGrow = True
    End If
    For i = 1 To 3
        Call Popis(strR, SEK_PATA, (i - 1) * 5200, lPodpisy, 4900, 260, mod_24_Nadcas.NcNastavenie("Podpis" & i) & ": ______________________________", 9)
        Call Popis(strR, SEK_PATA, (i - 1) * 5200, lPodpisy + 270, 4900, 260, "Dátum: ____________", 9)
    Next i

    ' --- strana 2 ---
    Call Popis(strR, SEK_STR2, 0, 0, 15600, 400, mod_24_Nadcas.NcNastavenie("Strana2Nadpis"), 13, True)
    Call Pole(strR, SEK_STR2, 0, 450, 15600, 320, "=[OsobneCislo] & ""  "" & [MenoZam] & ""  " & Format$(iMes, "00") & "/" & iRok & """", 10, False, 1)
    Call Popis(strR, SEK_STR2, 0, 900, 15600, 2400, mod_24_Nadcas.NcNastavenie("Strana2Text"), 10)
    lY = 3400
    a = Split(Replace(mod_24_Nadcas.NcNastavenie("Strana2Polia"), vbCrLf, vbLf), vbLf)
    For i = 0 To UBound(a)
        If Len(Trim$(a(i))) > 0 And lY <= 6250 Then
            Call Popis(strR, SEK_STR2, 0, lY, 6000, 300, Trim$(a(i)), 10)
            Call Popis(strR, SEK_STR2, 6100, lY, 6000, 300, "________________________________", 10)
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

' Otvorený náhľad výkazu dá dopredu.
Public Sub UkazVykaz()
    On Error Resume Next
    DoCmd.SelectObject acReport, NAZOV_ZOSTAVY, False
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
