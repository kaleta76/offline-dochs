Attribute VB_Name = "mod_UI_Davky"
'@Verzia 1.1.0
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_UI_Davky
' POPIS: Obsluha prenosu dávkami s aplikáciou (karta 7, tlačidlo Prenos dávkami). Pravidlá a zápis sú v mod_28_Davky.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - PrenosDavkamiUI()                 : Prehľad stavu a ponuka: prijať dávku, vytvoriť dávku, potvrdenie súborom alebo kódom, vypnúť, šifrovanie.
' - DovodBezZaverecnej(rok, mes, dovod) : Uzávierka bez záverečnej dávky si vyžiada dôvod; False = používateľ uzávierku prerušil.
'===============================================================================

Private Const NADPIS As String = "Prenos dávkami"

Public Function PrenosDavkamiUI() As Boolean
    On Error GoTo Chyba
    Dim strV As String, bZap As Boolean
    bZap = (mod_00_Common.GetNastavenie("DavkyZapnute", "") = "A")
    strV = Trim$(InputBox(Left$(mod_28_Davky.Prehlad(), 700) & vbCrLf & "1 = prijať súbor z aplikácie" & vbCrLf & _
                          IIf(bZap, "2 = vytvoriť dávku pre aplikáciu" & vbCrLf & "3 = vytvoriť súbor len s potvrdeniami" & vbCrLf & "4 = zadať kód potvrdenia z aplikácie" & vbCrLf & "5 = vypnúť prenos dávkami" & vbCrLf, "") & "6 = šifrovanie (" & IIf(mod_29_Sifrovanie.JeZapnute(), "zapnuté", "vypnuté") & ")", NADPIS, "1"))
    If Len(strV) = 0 Then Exit Function
    If strV <> "1" And strV <> "6" And Not bZap Then strV = "?"
    Select Case strV
        Case "1": PrenosDavkamiUI = PrijmiUI()
        Case "2": PrenosDavkamiUI = VytvorUI()
        Case "3": PrenosDavkamiUI = PotvrdenieUI()
        Case "4": PrenosDavkamiUI = KodUI()
        Case "5": PrenosDavkamiUI = VypniUI()
        Case "6": PrenosDavkamiUI = SifrovanieUI()
        Case Else: MsgBox "Napíšte jedno z čísel v ponuke.", vbExclamation, NADPIS
    End Select
    Exit Function
Chyba:
    DoCmd.Hourglass False
    MsgBox "Chyba pri prenose dávkami: " & Err.Description, vbCritical, NADPIS
End Function

Private Function PrijmiUI() As Boolean
    Dim strCesta As String, strRep As String, strStav As String, strKod As String, strSub As String, bZapnut As Boolean, bGen As Boolean, bNie As Boolean, odp As VbMsgBoxResult
    With Application.FileDialog(3)
        .Title = "Vyberte súbor z aplikácie (.dochsx alebo .dochs)"
        .AllowMultiSelect = False
        .Filters.Clear
        .Filters.Add "Dávka z aplikácie", "*.dochsx;*.dochs"
        If .Show = -1 Then strCesta = .SelectedItems(1)
    End With
    If Len(strCesta) = 0 Then Exit Function
Znova:
    DoCmd.Hourglass True
    strRep = mod_28_Davky.PrijmiDavku(strCesta, bZapnut, bGen, bNie, strStav, strKod)
    DoCmd.Hourglass False
    If strStav = "ZAPNUT" And Not bZapnut Then
        If MsgBox(strRep & vbCrLf & "Prenos dávkami je tu vypnutý. Zapnúť ho a dávku spracovať?" & vbCrLf & vbCrLf & _
                  "Uzávierka si potom pri mesiacoch z kiosku alebo aplikácie vyžiada dôvod, ak neprišla záverečná dávka.", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
        bZapnut = True
        GoTo Znova
    End If
    If strStav = "GENERACIA" And Not bGen And Not bNie Then
        odp = MsgBox(strRep & vbCrLf & "Server sa hlási pod novým označením. Je to správne, len ak bol obnovený zo zálohy alebo presťahovaný. Overte to u správcu aplikácie." & vbCrLf & vbCrLf & _
                     "Áno = označenie je správne, dávku spracovať" & vbCrLf & "Nie = dávku odmietnuť" & vbCrLf & "Zrušiť = zatiaľ nič", vbExclamation + vbYesNoCancel + vbDefaultButton3, NADPIS)
        If odp = vbCancel Then Exit Function
        bGen = (odp = vbYes)
        bNie = (odp = vbNo)
        GoTo Znova
    End If
    strSub = CurrentProject.Path & "\davka_report.txt"
    Call mod_00_Common.UlozUTF8Sustor(strSub, strRep)
    ' najdôležitejšie je na začiatku (hlavička) a na konci (počty a výsledok)
    If Len(strRep) > 900 Then strRep = Left$(strRep, 150) & vbCrLf & "..." & vbCrLf & Mid$(strRep, Len(strRep) - 699)
    MsgBox strRep & vbCrLf & "Celý report: " & strSub & IIf(strStav = "PROCESSED" Or strStav = "UZ_BOLA", vbCrLf & vbCrLf & "Súbor dávky už netreba. Zmažte ho, sú v ňom osobné čísla a časy.", ""), _
           IIf(strStav = "PROCESSED" Or strStav = "POTVRDENIA" Or strStav = "UZ_BOLA" Or strStav = "SUPERSEDED", vbInformation, vbExclamation), NADPIS
    If Len(strKod) > 0 Then Call InputBox("Kód potvrdenia pre aplikáciu. Netreba ho, ak vytvoríte dávku alebo súbor s potvrdeniami. Inak ho skopírujte a zadajte v aplikácii (Správa, Prenos s HR).", NADPIS, strKod)
    Call mod_UI_Pomocnik.OznacCinnost("EXPORT")
    PrijmiUI = (strStav <> "NEPOUZITA")
End Function

Private Function Priecinok() As String
    Dim s As String
    s = Trim$(CStr(Nz(Forms!frmHlavnaKonzola!txtCestaExportFolder, "")))
    If Len(s) = 0 Then s = CurrentProject.Path
    If Right$(s, 1) <> "\" Then s = s & "\"
    Priecinok = s
End Function

Private Function VytvorUI() As Boolean
    Dim strV As String, l As Long, bNast As Boolean, strCesta As String, odp As VbMsgBoxResult
    If mod_28_Davky.TrebaNoveCislovanie() Then
        If MsgBox("Server pozná novšiu dávku, než je v tejto databáze. Stane sa to, keď sa databáza obnoví zo zálohy." & vbCrLf & vbCrLf & _
                  "Bola táto databáza obnovená zo zálohy? Áno = začne sa nové číslovanie a dávka bude niesť všetko. V aplikácii potom potvrďte nové označenie HR." & vbCrLf & vbCrLf & _
                  "Ak neviete, zvoľte Nie. Možno pracujete so starou kópiou databázy.", vbExclamation + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
        strV = mod_28_Davky.ZacniNoveCislovanie()
        If Len(strV) > 0 Then MsgBox strV, vbExclamation, NADPIS: Exit Function
    End If
    l = mod_28_Davky.ZmenenyOdMesiaca()
    strV = Trim$(InputBox("Od ktorého mesiaca má dávka niesť údaje?" & vbCrLf & vbCrLf & "Predvyplnený je najstarší mesiac, ktorý sa od poslednej spracovanej dávky zmenil. Skorší mesiac neškodí.", NADPIS, _
                          ((l - 1) Mod 12 + 1) & "/" & ((l - 1) \ 12)))
    If Len(strV) = 0 Then Exit Function
    l = mod_26_KontoVolna.CitajMesiac(strV)
    If l < 0 Then MsgBox "Mesiac napíšte v tvare 1/2027.", vbExclamation, NADPIS: Exit Function
    DoCmd.Hourglass True
    bNast = mod_28_Davky.TrebaNastavenia()
    DoCmd.Hourglass False
    odp = MsgBox(IIf(bNast, "Nastavenia (pravidlá, prerušenia, plány zmien) sa od poslednej spracovanej dávky zmenili, alebo sa nevie, či ich server má.", "Nastavenia sa od poslednej spracovanej dávky nezmenili.") & _
                 vbCrLf & vbCrLf & "Pridať ich do dávky?", vbQuestion + vbYesNoCancel + IIf(bNast, vbDefaultButton1, vbDefaultButton2), NADPIS)
    If odp = vbCancel Then Exit Function
    DoCmd.Hourglass True
    strCesta = mod_28_Davky.VytvorDavku(Priecinok(), mod_26_KontoVolna.RokYM(l), mod_26_KontoVolna.MesYM(l), (odp = vbYes))
    DoCmd.Hourglass False
    If Len(strCesta) = 0 Then MsgBox Left$(mod_28_Davky.SpravaDavky(), 900), vbExclamation, NADPIS: Exit Function
    MsgBox Left$(mod_28_Davky.SpravaDavky(), 600) & vbCrLf & "Súbor: " & strCesta & vbCrLf & vbCrLf & _
           IIf(mod_29_Sifrovanie.JeZapnute(), "Je zašifrovaný, otvorí ho len aplikácia. Nahrajte ho v aplikácii (Správa, Prenos s HR) alebo ho dajte na dohodnuté miesto.", _
               "Nahrajte ho v aplikácii (Správa, Prenos s HR). Nie je zašifrovaný a obsahuje dni PN, čo je údaj o zdraví: po nahratí ho zmažte a neposielajte ho e-mailom ani cez OneDrive."), vbInformation, NADPIS
    Call mod_UI_Pomocnik.OznacCinnost("EXPORT")
    VytvorUI = True
End Function

Private Function PotvrdenieUI() As Boolean
    Dim strCesta As String
    strCesta = mod_28_Davky.VytvorPotvrdenie(Priecinok())
    If Len(strCesta) = 0 Then MsgBox mod_28_Davky.SpravaDavky(), vbInformation, NADPIS: Exit Function
    MsgBox mod_28_Davky.SpravaDavky() & "Súbor: " & strCesta & vbCrLf & vbCrLf & "Nahrajte ho v aplikácii (Správa, Prenos s HR).", vbInformation, NADPIS
    PotvrdenieUI = True
End Function

Private Function KodUI() As Boolean
    Dim strV As String
    strV = Trim$(InputBox("Kód, ktorý ukázala aplikácia po prijatí dávky z HR (10 znakov):", NADPIS))
    If Len(strV) = 0 Then Exit Function
    MsgBox mod_28_Davky.PotvrdKodom(strV), vbInformation, NADPIS
    KodUI = True
End Function

Private Function VypniUI() As Boolean
    If MsgBox("Vypnúť prenos dávkami? Uzávierka prestane čakať na záverečnú dávku a bude sa riadiť časom súboru z terminála." & vbCrLf & vbCrLf & _
              "Evidencia dávok ostane. Znova sa zapne pri prijatí ďalšej dávky. Vypnite ho aj v aplikácii.", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
    VypniUI = mod_28_Davky.PrepniPrenos(False)
    MsgBox IIf(VypniUI, "Prenos dávkami je vypnutý.", "Prenos sa nepodarilo vypnúť."), IIf(VypniUI, vbInformation, vbExclamation), NADPIS
End Function

Private Function VyberSubor(ByVal strTitul As String, ByVal strPopis As String, ByVal strFilter As String) As String
    With Application.FileDialog(3)
        .Title = strTitul
        .AllowMultiSelect = False
        .Filters.Clear
        .Filters.Add strPopis, strFilter
        If .Show = -1 Then VyberSubor = .SelectedItems(1)
    End With
End Function

Private Function SifrovanieUI() As Boolean
    Dim strV As String
    strV = Trim$(InputBox(mod_29_Sifrovanie.Prehlad() & vbCrLf & "1 = načítať kľúč aplikácie (.dochsk)" & vbCrLf & "2 = môj kľúč: uložiť súbor pre aplikáciu" & vbCrLf & _
                          "3 = " & IIf(mod_29_Sifrovanie.JeZapnute(), "vypnúť", "zapnúť") & " šifrovanie" & vbCrLf & "4 = vytvoriť si nový kľúč (starý prestane platiť)", NADPIS))
    Select Case strV
        Case "": Exit Function
        Case "1": SifrovanieUI = KlucAplikacieUI()
        Case "2": SifrovanieUI = MojKlucUI(False)
        Case "3": SifrovanieUI = PrepniSifrovanieUI()
        Case "4": SifrovanieUI = MojKlucUI(True)
        Case Else: MsgBox "Napíšte jedno z čísel v ponuke.", vbExclamation, NADPIS
    End Select
End Function

Private Function KlucAplikacieUI() As Boolean
    Dim strC As String, strO As String, strE As String
    strC = VyberSubor("Vyberte kľúč aplikácie (v aplikácii: Správa, Prenos s HR, Šifrovanie)", "Kľúč aplikácie", "*.dochsk")
    If Len(strC) = 0 Then Exit Function
    strE = mod_29_Sifrovanie.NacitajKlucServera(strC, strO)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS: Exit Function
    If MsgBox("Odtlačok kľúča aplikácie:" & vbCrLf & vbCrLf & strO & vbCrLf & vbCrLf & "Zavolajte správcovi aplikácie alebo za ním zájdite. Má na obrazovke rovnaký odtlačok?" & vbCrLf & vbCrLf & _
              "Áno len vtedy, ak sedia všetky znaky. Odtlačok neporovnávajte cez e-mail, ktorým prišiel súbor.", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
    strE = mod_29_Sifrovanie.UlozKlucServera(strC, strO)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS: Exit Function
    KlucAplikacieUI = True
    MsgBox "Kľúč aplikácie je uložený." & vbCrLf & vbCrLf & "Teraz uložte svoj kľúč pre aplikáciu (šifrovanie, voľba 2).", vbInformation, NADPIS
End Function

Private Function MojKlucUI(ByVal bNovy As Boolean) As Boolean
    Dim strS As String, strO As String, strE As String, strC As String
    strS = mod_29_Sifrovanie.StavMojhoKluca(strO)
    If bNovy And strS = "MAM" Then
        If MsgBox("Kľúč " & strO & " už máte a funguje. Naozaj vytvoriť nový?" & vbCrLf & vbCrLf & "Dávky zašifrované pre starý kľúč sa už neotvoria a nový musí správca pridať v aplikácii.", vbExclamation + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
    ElseIf strS = "CHYBA_KLUC" Then
        If MsgBox("Váš kľúč na tomto počítači chýba. Naposledy ste mali " & strO & "." & vbCrLf & vbCrLf & "Ak ste len na inom počítači alebo v inom účte Windows, zvoľte Nie a použite pôvodný." & vbCrLf & vbCrLf & _
                  "Vytvoriť nový? Dávky zašifrované pre starý sa ním neotvoria. Správca musí nový kľúč pridať, starý zrušiť a dávku stiahnuť znova.", vbExclamation + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
        bNovy = True
    ElseIf strS = "NEMAM" Then
        If MsgBox("Zatiaľ nemáte kľúč. Vytvoriť ho? Ostane vo vašom účte Windows na tomto počítači.", vbQuestion + vbYesNo, NADPIS) <> vbYes Then Exit Function
        bNovy = True
    End If
    If bNovy Then
        DoCmd.Hourglass True
        strE = mod_29_Sifrovanie.VytvorMojKluc()
        DoCmd.Hourglass False
        If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS: Exit Function
    End If
    strC = mod_29_Sifrovanie.UlozMojKluc(Priecinok())
    If Len(strC) = 0 Then MsgBox mod_29_Sifrovanie.SpravaSifry(), vbExclamation, NADPIS: Exit Function
    MojKlucUI = True
    MsgBox "Súbor pre správcu aplikácie: " & strC & vbCrLf & vbCrLf & "Váš odtlačok:" & vbCrLf & mod_29_Sifrovanie.SpravaSifry() & vbCrLf & vbCrLf & _
           "Súbor nie je tajný, môžete ho poslať. Odtlačok potom správcovi prečítajte osobne alebo telefónom.", vbInformation, NADPIS
End Function

Private Function PrepniSifrovanieUI() As Boolean
    Dim bZap As Boolean, strE As String
    bZap = Not mod_29_Sifrovanie.JeZapnute()
    If bZap Then
        If MsgBox("Zapnúť šifrovanie? Nešifrované dávky sa potom neprijmú a dávky pre aplikáciu odídu zašifrované." & vbCrLf & vbCrLf & _
                  "Pridal už správca váš kľúč v aplikácii? Zapnite ho naraz na oboch stranách.", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
    Else
        If MsgBox("Vypnúť šifrovanie? Dávky sa potom smú prenášať len priamo cez aplikáciu, nie cez OneDrive ani e-mail." & vbCrLf & vbCrLf & "Vypnite ho aj v aplikácii.", vbExclamation + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
    End If
    strE = mod_29_Sifrovanie.Prepni(bZap)
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS: Exit Function
    PrepniSifrovanieUI = True
    MsgBox "Šifrovanie je " & IIf(bZap, "zapnuté.", "vypnuté."), vbInformation, NADPIS
End Function

Public Function DovodBezZaverecnej(ByVal lRok As Long, ByVal lMes As Long, ByRef strDovod As String) As Boolean
    Dim strT As String
    strDovod = ""
    strT = mod_28_Davky.ChybaZaverecnejDavky(lRok, lMes)
    If Len(strT) = 0 Then DovodBezZaverecnej = True: Exit Function
    strDovod = Trim$(InputBox(strT & vbCrLf & vbCrLf & "Najlepšie je vytvoriť v aplikácii novú dávku a prijať ju (karta 7, Prenos dávkami)." & vbCrLf & vbCrLf & _
                              "Ak chcete mesiac uzavrieť aj tak, napíšte dôvod (aspoň 5 znakov). Uloží sa k uzávierke.", "Uzávierka bez záverečnej dávky"))
    If Len(strDovod) = 0 Then Exit Function
    If Len(strDovod) < 5 Then MsgBox "Dôvod musí mať aspoň 5 znakov. Uzávierka sa nevykonala.", vbExclamation, "Uzávierka bez záverečnej dávky": Exit Function
    DovodBezZaverecnej = True
End Function
