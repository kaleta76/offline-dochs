Attribute VB_Name = "kl_09_Mesiac"
'@Verzia 1.0.1
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: kl_09_Mesiac
' POPIS: Okno Môj mesiac (frmMesiac): prehľad aktuálneho a predošlého mesiaca, ktorý pre zamestnanca pripravila HR (mod_30_MojMesiac) do
'        <zaklad>\mesiac\<osobné číslo>\mesiac.txt. Tvar súboru je opísaný v mod_30_MojMesiac. Klient NIČ NEPOČÍTA, len ukazuje čísla z HR.
'        Každý smie otvoriť len svoj priečinok (práva na serveri); klient navyše overí osobné číslo v súbore.
'        Zdroj: server -> posledná kópia na tomto počítači (keď je server nedostupný). Okno vždy ukáže, po ktorý deň údaje sú.
' ZOZNAM VEREJNÝCH PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - VytvorFormularMesiaca()                  : Pre zostavovač: vytvorí formulár frmMesiac; vráti "" alebo text chyby.
' - MesiacOtvor(), MesiacPrepni(), MesiacObnov(), MesiacZavri() : Udalosti tlačidiel.
' - PocetMesiacov(text, oc)                  : ČISTÁ: počet mesiacov v súbore; -1 = súbor sa nedá použiť alebo patrí inému.
' - MesiacPreOkno(text, i, nadpis, sucet, dni) : ČISTÁ: texty okna pre i-ty mesiac (od 0); False = taký mesiac v súbore nie je.
' - ZalomText(text, šírka, odsadenie)       : ČISTÁ: dlhý deň na viac riadkov.
' - TextPriznakov(priznaky), HM(min), HMZ(min), DenText(datum) : ČISTÉ texty.
'===============================================================================

Public Const FRM_MESIAC As String = "frmMesiac"
Private Const HLAVICKA_MESIACA As String = "DOCHSMESIAC;1"
Private Const MAX_BAJTOV_MESIACA As Long = 131072
Private Const PISMO As String = "Segoe UI"

Private mText As String
Private mPocet As Long
Private mIdx As Long
Private mZdroj As String        ' SERVER, KOPIA, "" = nič

'===============================================================================
' Čisté funkcie
'===============================================================================
Public Function HM(ByVal l As Long) As String
    HM = IIf(l < 0, "-", "") & (Abs(l) \ 60) & ":" & Right$("0" & (Abs(l) Mod 60), 2)
End Function

Public Function HMZ(ByVal l As Long) As String
    HMZ = IIf(l > 0, "+", "") & HM(l)
End Function

Private Function JeCislica(ByVal c As String) As Boolean
    JeCislica = (AscW(c) >= 48 And AscW(c) <= 57)
End Function

Private Function JeDatum(ByVal s As String) As Boolean
    Dim i As Long
    If Len(s) <> 10 Then Exit Function
    For i = 1 To 10
        If i = 5 Or i = 8 Then
            If Mid$(s, i, 1) <> "-" Then Exit Function
        ElseIf Not JeCislica(Mid$(s, i, 1)) Then
            Exit Function
        End If
    Next i
    If CLng(Mid$(s, 6, 2)) < 1 Or CLng(Mid$(s, 6, 2)) > 12 Or CLng(Mid$(s, 9, 2)) < 1 Or CLng(Mid$(s, 9, 2)) > 31 Then Exit Function
    JeDatum = True
End Function

Private Function JeCeleCislo(ByVal s As String) As Boolean
    Dim i As Long
    If Left$(s, 1) = "-" Then s = Mid$(s, 2)
    If Len(s) < 1 Or Len(s) > 7 Then Exit Function
    For i = 1 To Len(s)
        If Not JeCislica(Mid$(s, i, 1)) Then Exit Function
    Next i
    JeCeleCislo = True
End Function

' "Po  4. 1." zarovnané na rovnakú šírku
Public Function DenText(ByVal strDatum As String) As String
    Dim d As Date
    d = DateSerial(CInt(Mid$(strDatum, 1, 4)), CInt(Mid$(strDatum, 6, 2)), CInt(Mid$(strDatum, 9, 2)))
    DenText = Mid$("PoUtStŠtPiSoNe", Weekday(d, vbMonday) * 2 - 1, 2) & " " & Right$(" " & Day(d), 2) & ". " & Left$(Month(d) & ".  ", 3)
End Function

Private Function NazovMesiaca(ByVal lMes As Long) As String
    NazovMesiaca = Choose(lMes, "Január", "Február", "Marec", "Apríl", "Máj", "Jún", "Júl", "August", "September", "Október", "November", "December")
End Function

Public Function TextPriznakov(ByVal strP As String) As String
    Dim v As Variant, s As String, t As String
    For Each v In Split(strP, ",")
        Select Case CStr(v)
            Case "ODCHOD": t = "CHÝBA ODCHOD"
            Case "PRICHOD": t = "CHÝBA PRÍCHOD"
            Case "NAVRAT": t = "CHÝBA NÁVRAT"
            Case "ZACIATOK": t = "CHÝBA ZAČIATOK PRERUŠENIA"
            Case "DVOJITY": t = "DVA PRÍCHODY ZA SEBOU"
            Case "PRAZDNY": t = "ŽIADNE RAZENIE"
            Case "HR": t = "opravila HR"
            Case "AUTO": t = "časť doplnená automaticky"
            Case Else: t = ""
        End Select
        If Len(t) > 0 Then s = s & IIf(Len(s) > 0, ", ", "") & t
    Next v
    TextPriznakov = s
End Function

' Má deň problém, ktorý treba riešiť s HR?
Private Function JeProblem(ByVal strP As String) As Boolean
    Dim v As Variant
    For Each v In Split(strP, ",")
        If CStr(v) <> "HR" And CStr(v) <> "AUTO" And Len(CStr(v)) > 0 Then JeProblem = True
    Next v
End Function

' Hodnota riadka kluc=hodnota ("" = riadok je iný)
Private Function Hodnota(ByVal strRiadok As String, ByVal strKluc As String) As String
    If StrComp(Left$(strRiadok, Len(strKluc) + 1), strKluc & "=", vbBinaryCompare) = 0 Then Hodnota = Mid$(strRiadok, Len(strKluc) + 2)
End Function

Public Function PocetMesiacov(ByVal strText As String, ByVal strOc As String) As Long
    Dim a() As String, n As Long, i As Long, k As Long
    PocetMesiacov = -1
    If Len(strText) = 0 Or Len(strOc) = 0 Then Exit Function
    a = kl_00_Spolocne.RozdelRiadky(strText)
    n = UBound(a)
    Do While n > 0
        If Len(Trim$(a(n))) > 0 Then Exit Do
        n = n - 1
    Loop
    If n < 3 Then Exit Function
    If StrComp(a(0), HLAVICKA_MESIACA, vbBinaryCompare) <> 0 Or StrComp(a(n), "#END", vbBinaryCompare) <> 0 Then Exit Function
    If StrComp(Hodnota(a(1), "oc"), strOc, vbBinaryCompare) <> 0 Then Exit Function
    For i = 2 To n - 1
        If Len(Hodnota(a(i), "mesiac")) > 0 Then k = k + 1
    Next i
    PocetMesiacov = k
End Function

Private Function Cislo(ByVal s As String) As Long
    If JeCeleCislo(s) Then Cislo = CLng(s)
End Function

' Dlhý deň rozdelí na riadky a pokračovanie odsadí pod stĺpec Priebeh dňa
Public Function ZalomText(ByVal s As String, ByVal lSirka As Long, ByVal lOdsad As Long) As String
    Dim l As Long
    Do While Len(s) > lSirka
        l = InStrRev(Left$(s, lSirka + 1), " ")
        If l < 2 Then l = lSirka + 1
        ZalomText = ZalomText & RTrim$(Left$(s, l - 1)) & vbCrLf & Space$(lOdsad)
        s = LTrim$(Mid$(s, l))
    Loop
    ZalomText = ZalomText & s
End Function

Private Function JePoslednyDen(ByVal strDatum As String) As Boolean
    JePoslednyDen = (Month(DateSerial(CInt(Mid$(strDatum, 1, 4)), CInt(Mid$(strDatum, 6, 2)), CInt(Mid$(strDatum, 9, 2)) + 1)) <> CInt(Mid$(strDatum, 6, 2)))
End Function

Public Function MesiacPreOkno(ByVal strText As String, ByVal lIdx As Long, ByRef strNadpis As String, ByRef strSucet As String, ByRef strDni As String) As Boolean
    Dim a() As String, p() As String, i As Long, k As Long, s As String, z As String, bUz As Boolean, nProb As Long, strT As String, strP As String
    strNadpis = "": strSucet = "": strDni = ""
    k = -1
    a = kl_00_Spolocne.RozdelRiadky(strText)
    For i = 0 To UBound(a)
        s = Hodnota(a(i), "mesiac")
        If Len(s) > 0 Then
            k = k + 1
            If k > lIdx Then Exit For
            If k = lIdx Then
                p = Split(s, ";")
                If UBound(p) < 8 Then Exit Function
                If Not JeDatum(p(0) & "-01") Then Exit Function
                MesiacPreOkno = True
                bUz = (p(1) = "UZAVRETY")
                strNadpis = NazovMesiaca(CLng(Mid$(p(0), 6, 2))) & " " & Left$(p(0), 4) & IIf(bUz, " (uzavretý)", "")
                If bUz Then
                    strSucet = "Fond " & HM(Cislo(p(3))) & ", odpracované " & HM(Cislo(p(5))) & ", saldo " & HMZ(Cislo(p(6))) & "."
                ElseIf JeDatum(p(2)) Then
                    strSucet = "Po deň " & CLng(Mid$(p(2), 9, 2)) & ". " & CLng(Mid$(p(2), 6, 2)) & ".: odpracované " & HM(Cislo(p(5))) & " z " & HM(Cislo(p(4))) & ", saldo " & HMZ(Cislo(p(6))) & "." & vbCrLf & "Fond mesiaca " & HM(Cislo(p(3)))
                    If Not JePoslednyDen(p(2)) Then
                        strSucet = strSucet & ", do konca mesiaca zostáva odpracovať " & HM(Cislo(p(7))) & "."
                    ElseIf Cislo(p(7)) > 0 Then
                        strSucet = strSucet & ", chýba " & HM(Cislo(p(7))) & "."
                    Else
                        strSucet = strSucet & "."
                    End If
                Else
                    strSucet = "Za tento mesiac ešte nie sú údaje." & vbCrLf & "Fond mesiaca " & HM(Cislo(p(3))) & ", zostáva odpracovať " & HM(Cislo(p(7))) & "."
                End If
                If Cislo(p(8)) > 0 Then strSucet = strSucet & " Nadčas s príkazom " & HM(Cislo(p(8))) & "."
                If UBound(p) >= 9 Then If Cislo(p(9)) > 0 Then strSucet = strSucet & " Z neho na chýbajúci fond " & HM(Cislo(p(9))) & "."
            End If
        ElseIf k = lIdx Then
            s = Hodnota(a(i), "den")
            If Len(s) > 0 Then
                p = Split(s, ";")
                If UBound(p) >= 6 Then
                    If JeDatum(p(0)) Then
                        strP = TextPriznakov(p(5))
                        strT = p(6)
                        If Cislo(p(4)) > 0 Then strT = strT & IIf(Len(strT) > 0, ", ", "") & "nadčas " & HM(Cislo(p(4)))
                        If Len(strP) > 0 Then strT = strP & IIf(Len(strT) > 0, " | ", "") & strT
                        If JeProblem(p(5)) Then nProb = nProb + 1
                        z = IIf(JeProblem(p(5)), "!", " ") & " " & DenText(p(0)) & Right$("       " & HM(Cislo(p(2))), 7) & Right$("        " & HMZ(Cislo(p(3))), 8) & "   " & ZalomText(strT, 68, 30)
                        strDni = strDni & IIf(Len(strDni) > 0, vbCrLf, "") & z
                    End If
                End If
            End If
        End If
    Next i
    If nProb > 0 And Not bUz Then strSucet = strSucet & vbCrLf & "Dni označené ! treba doriešiť s HR (" & nProb & ")."
End Function

' Kedy HR prehľad pripravila: "5. 1. 2027 7:31"
Private Function CasPripravy(ByVal strText As String) As String
    Dim a() As String, i As Long, s As String
    a = kl_00_Spolocne.RozdelRiadky(strText)
    For i = 0 To UBound(a)
        s = Hodnota(a(i), "vytvorene")
        If Len(s) >= 16 Then
            If JeDatum(Left$(s, 10)) Then CasPripravy = CLng(Mid$(s, 9, 2)) & ". " & CLng(Mid$(s, 6, 2)) & ". " & Left$(s, 4) & " " & Mid$(s, 12, 5)
            Exit Function
        End If
    Next i
End Function

'===============================================================================
' Načítanie
'===============================================================================
' Osobné číslo ide do cesty, preto smie mať len písmená a číslice
Private Function PlatneOc(ByVal s As String) As Boolean
    Dim i As Long, c As Long
    If Len(s) < 1 Or Len(s) > 20 Then Exit Function
    For i = 1 To Len(s)
        c = AscW(Mid$(s, i, 1))
        If Not ((c >= 48 And c <= 57) Or (c >= 65 And c <= 90) Or (c >= 97 And c <= 122)) Then Exit Function
    Next i
    PlatneOc = True
End Function

Private Function KopiaCesta() As String
    KopiaCesta = kl_00_Spolocne.LokalnyPriecinok() & "\" & kl_00_Spolocne.PRIECINOK_KONFIG & "\" & kl_00_Spolocne.SUBOR_MESIAC
End Function

' Naplní mText a mPocet. Vráti správu do okna ("" = údaje zo servera sú v poriadku).
Private Function Nacitaj() As String
    Dim strZ As String, strOc As String, strB As String, strC As String, n As Long, bServer As Boolean
    mText = "": mPocet = 0: mZdroj = ""
    strOc = kl_05_Razenie.OsobneCislo()
    If Not PlatneOc(strOc) Then Nacitaj = "Osobné číslo sa nepodarilo zistiť. Zatvorte Dochádzku a otvorte ju znova.": Exit Function
    strZ = kl_00_Spolocne.ZakladPriecinok()
    If Len(strZ) > 0 Then
        strC = strZ & "\" & kl_00_Spolocne.PRIECINOK_MESIAC & "\" & strOc & "\" & kl_00_Spolocne.SUBOR_MESIAC
        If kl_00_Spolocne.CitajBajty(strC, strB, MAX_BAJTOV_MESIACA) Then
            n = PocetMesiacov(kl_00_Spolocne.Utf8NaText(strB), strOc)
            If n > 0 Then
                mText = kl_00_Spolocne.Utf8NaText(strB): mPocet = n: mZdroj = "SERVER"
                If kl_00_Spolocne.ZapisAsciiNovy(KopiaCesta(), strB) <> 0 Then Call kl_00_Spolocne.ZapisLog("WARN", "Kópiu prehľadu mesiaca sa nepodarilo uložiť.")
                Exit Function
            End If
            Call kl_00_Spolocne.ZapisLog("WARN", "Prehľad mesiaca na serveri sa nedá použiť (neúplný alebo iné osobné číslo).")
        End If
        bServer = kl_00_Spolocne.PriecinokExistuje(strZ & "\" & kl_00_Spolocne.PRIECINOK_KONFIG)
    End If
    If kl_00_Spolocne.CitajBajty(KopiaCesta(), strB, MAX_BAJTOV_MESIACA) Then
        n = PocetMesiacov(kl_00_Spolocne.Utf8NaText(strB), strOc)
        If n > 0 Then mText = kl_00_Spolocne.Utf8NaText(strB): mPocet = n: mZdroj = "KOPIA"
    End If
    If mPocet > 0 Then
        Nacitaj = IIf(bServer, "Novší prehľad na serveri nie je, toto je posledný uložený.", "Server je nedostupný, toto je posledný uložený prehľad.")
    ElseIf bServer Then
        Nacitaj = "HR pre vás ešte prehľad nepripravila. Skúste to zajtra, potom sa obráťte na HR."
    Else
        Nacitaj = "Server je nedostupný. Skúste to neskôr."
    End If
End Function

'===============================================================================
' Okno
'===============================================================================
Private Function Popiska(ByVal strFrm As String, ByVal strMeno As String, ByVal strText As String, ByVal x As Long, ByVal y As Long, ByVal w As Long, ByVal h As Long, _
                         ByVal lVelkost As Long, ByVal bTucne As Boolean, ByVal lFarba As Long) As Control
    Dim ctl As Control
    Set ctl = CreateControl(strFrm, acLabel, acDetail, "", "", x, y, w, h)
    ctl.Name = strMeno
    ctl.Caption = strText
    ctl.FontName = PISMO
    ctl.FontSize = lVelkost
    ctl.FontBold = bTucne
    ctl.ForeColor = lFarba
    ctl.BackStyle = 0
    Set Popiska = ctl
End Function

Private Sub Tlacidlo(ByVal strFrm As String, ByVal strMeno As String, ByVal strText As String, ByVal x As Long, ByVal y As Long, ByVal w As Long, ByVal strUdalost As String)
    Dim ctl As Control
    Set ctl = CreateControl(strFrm, acCommandButton, acDetail, "", "", x, y, w, 420)
    ctl.Name = strMeno
    ctl.Caption = strText
    ctl.FontName = PISMO
    ctl.FontSize = 11
    ctl.OnClick = strUdalost
End Sub

Public Function VytvorFormularMesiaca() As String
    Dim frm As Form, strTmp As String, ctl As Control
    On Error Resume Next
    DoCmd.Close acForm, FRM_MESIAC, acSaveNo
    DoCmd.DeleteObject acForm, FRM_MESIAC
    Err.Clear
    On Error GoTo Chyba

    Set frm = CreateForm
    strTmp = frm.Name
    With frm
        .Caption = "Dochádzka – môj mesiac"
        .RecordSelectors = False
        .NavigationButtons = False
        .DividingLines = False
        .ScrollBars = 0
        .AutoCenter = True
        .PopUp = True
        .Modal = False
        .BorderStyle = 3
        .Width = 13400
        .Section(acDetail).Height = 9000
        .Section(acDetail).BackColor = RGB(246, 248, 252)
    End With

    Call Popiska(strTmp, "lblNadpis", "Môj mesiac", 300, 120, 7000, 460, 18, True, RGB(15, 30, 90))
    Call Popiska(strTmp, "lblSucet", "", 300, 680, 12800, 1000, 12, True, RGB(15, 30, 90))
    Call Popiska(strTmp, "lblSprava", "", 300, 1720, 12800, 300, 10, True, RGB(190, 100, 0))
    Set ctl = Popiska(strTmp, "lblStlpce", "  Deň       Odprac.  Saldo   Priebeh dňa", 330, 2060, 12700, 280, 10, True, RGB(60, 70, 95))
    ctl.FontName = "Courier New"
    Set ctl = CreateControl(strTmp, acTextBox, acDetail, "", "", 300, 2350, 12800, 5500)
    ctl.Name = "txtDni"
    ctl.Locked = True
    ctl.EnterKeyBehavior = True
    ctl.ScrollBars = 2
    ctl.FontName = "Courier New"
    ctl.FontSize = 10
    ctl.ForeColor = RGB(15, 30, 90)
    ctl.BackColor = RGB(255, 255, 255)
    ctl.BorderColor = RGB(180, 190, 215)
    Call Popiska(strTmp, "lblPoznamka", "", 300, 7930, 8200, 800, 9, False, RGB(80, 90, 110))
    Call Tlacidlo(strTmp, "btnPrepni", "Predošlý mesiac", 8600, 160, 2300, "=MesiacPrepni()")
    Call Tlacidlo(strTmp, "btnObnov", "Načítať znova", 11000, 160, 2100, "=MesiacObnov()")
    Call Tlacidlo(strTmp, "btnZavri", "Zavrieť", 11600, 8250, 1500, "=MesiacZavri()")
    On Error Resume Next
    ' pripojenú popisku textového poľa nepotrebujeme
    If frm.Controls("txtDni").Controls.Count > 0 Then DeleteControl strTmp, frm.Controls("txtDni").Controls(0).Name
    Err.Clear
    On Error GoTo Chyba

    DoCmd.Save acForm, strTmp
    DoCmd.Close acForm, strTmp, acSaveYes
    DoCmd.Rename FRM_MESIAC, acForm, strTmp
    Exit Function
Chyba:
    VytvorFormularMesiaca = "Formulár " & FRM_MESIAC & " sa nepodarilo vytvoriť (chyba " & Err.Number & ": " & Err.Description & ")."
    On Error Resume Next
    If Len(strTmp) > 0 Then DoCmd.Close acForm, strTmp, acSaveNo
End Function

Private Sub Ukaz()
    Dim frm As Form, strN As String, strS As String, strD As String
    Set frm = Forms(FRM_MESIAC)
    If mPocet > 0 Then
        If Not MesiacPreOkno(mText, mIdx, strN, strS, strD) Then strN = "Môj mesiac": strS = "Prehľad sa nedá prečítať."
    Else
        strN = "Môj mesiac"
    End If
    frm.Controls("lblNadpis").Caption = strN
    frm.Controls("lblSucet").Caption = strS
    frm.Controls("txtDni").Value = strD
    frm.Controls("btnPrepni").Caption = IIf(mIdx = 0, "Predošlý mesiac", "Tento mesiac")
    frm.Controls("lblPoznamka").Caption = IIf(mPocet > 0, "Pripravila HR " & CasPripravy(mText) & ". Dnešné razenia tu ešte nie sú, uvidíte ich v hlavnom okne." & vbCrLf & "Ak niečo nesedí, obráťte sa na HR.", "")
End Sub

Public Function MesiacOtvor() As Boolean
    On Error GoTo Chyba
    mIdx = 0
    DoCmd.OpenForm FRM_MESIAC
    ' kurzor v zozname by celý text označil a zle by sa čítal
    Forms(FRM_MESIAC).Controls("btnZavri").SetFocus
    MesiacOtvor = MesiacObnov()
    Exit Function
Chyba:
    Call kl_00_Spolocne.ZapisLog("ERROR", "Okno Môj mesiac sa nepodarilo otvoriť (chyba " & Err.Number & ": " & Err.Description & ").")
    MsgBox "Prehľad sa nepodarilo otvoriť (chyba " & Err.Number & "). Razenie funguje ďalej.", vbExclamation, "Dochádzka"
End Function

Public Function MesiacObnov() As Boolean
    Dim strSprava As String
    On Error GoTo Chyba
    strSprava = Nacitaj()
    If mIdx > mPocet - 1 Then mIdx = 0
    Forms(FRM_MESIAC).Controls("lblSprava").Caption = strSprava
    Call Ukaz
    MesiacObnov = True
    Exit Function
Chyba:
    Call kl_00_Spolocne.ZapisLog("ERROR", "Prehľad mesiaca skončil chybou " & Err.Number & ": " & Err.Description)
End Function

Public Function MesiacPrepni() As Boolean
    On Error GoTo Chyba
    If mPocet > 1 Then mIdx = IIf(mIdx = 0, 1, 0)
    Call Ukaz
    MesiacPrepni = True
    Exit Function
Chyba:
    Call kl_00_Spolocne.ZapisLog("ERROR", "Prepnutie mesiaca skončilo chybou " & Err.Number & ": " & Err.Description)
End Function

Public Function MesiacZavri() As Boolean
    On Error Resume Next
    DoCmd.Close acForm, FRM_MESIAC, acSaveNo
    MesiacZavri = True
End Function
