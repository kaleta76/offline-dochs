Attribute VB_Name = "mod_UI_Davky"
'@Verzia 1.6.2
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_UI_Davky
' POPIS: Obsluha prenosu dávkami s aplikáciou (karta 7, tlačidlo Prenos dávkami). Pravidlá a zápis sú v mod_28_Davky.
'        Keď je nastavený priečinok na prenos (nastavenie DavkyPriecinok, vnútri prijate a odoslat), Access si dávky nájde a uloží sám a HR len
'        potvrdzuje: pri otvorení databázy, po uzávierke a tlačidlom Prenos dávkami. Bez priečinka ostáva ručný výber súborov.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - DavkyPriStarte()                  : Pri prvom otvorení v daný deň ponúkne denný prenos (razenia z klientov, dávky z aplikácie, dávka pre ňu); inak ohlási prijatú dávku a to, čo treba poslať.
' - DavkyPoUzavierke()                : Po uzávierke a po príjme razení z klientov ponúkne odoslanie.
' - PrenosDavkamiUI()                 : Najprv ponúkne, čo treba vybaviť; po Nie alebo keď nič nečaká, prehľad stavu a ponuka: prijať dávku, vytvoriť dávku, potvrdenie súborom alebo kódom, vypnúť, šifrovanie.
' - DovodBezZaverecnej(rok, mes, dovod) : Uzávierka bez záverečnej dávky si vyžiada dôvod; False = používateľ uzávierku prerušil.
'===============================================================================

Private Const NADPIS As String = "Prenos dávkami"
Private mTicho As Boolean      ' denný prenos: všetko sa zbiera do jedného súhrnu
Private mSuhrn As String
Private mReport As String      ' celé reporty všetkých súborov spracovaných naraz

' Podpriečinok priečinka na prenos s "\" na konci; "" = nie je nastavený alebo na tomto počítači nie je dostupný
Private Function Podpriecinok(ByVal strPod As String) As String
    Dim s As String
    On Error Resume Next
    s = Trim$(mod_00_Common.GetNastavenie("DavkyPriecinok", ""))
    If Len(s) = 0 Then Exit Function
    If Right$(s, 1) <> "\" Then s = s & "\"
    s = s & strPod
    If Len(Dir$(s, vbDirectory)) > 0 Then
        If Err.Number = 0 Then Podpriecinok = s & "\"
    End If
End Function

' Názvy čakajúcich dávok od najstaršej, oddelené vbLf
Private Function CakajuceSubory(ByVal strPriecinok As String) As String
    Dim a() As String, n As Long, i As Long, j As Long, f As String, t As String, s As String
    ReDim a(0 To 0)
    f = Dir$(strPriecinok & "*.dochs*")
    Do While Len(f) > 0
        If LCase$(Right$(f, 7)) = ".dochsx" Or LCase$(Right$(f, 6)) = ".dochs" Then
            ReDim Preserve a(0 To n)
            a(n) = Format$(FileDateTime(strPriecinok & f), "yyyymmddhhnnss") & f
            n = n + 1
        End If
        f = Dir$()
    Loop
    For i = 1 To n - 1
        For j = i To 1 Step -1
            If a(j) >= a(j - 1) Then Exit For
            t = a(j): a(j) = a(j - 1): a(j - 1) = t
        Next j
    Next i
    For i = 0 To n - 1
        s = s & IIf(i > 0, vbLf, "") & Mid$(a(i), 15)
    Next i
    CakajuceSubory = s
End Function

' Spracuje všetky čakajúce dávky a výsledok pridá do súhrnu. Vybavený súbor zmaže (sú v ňom osobné čísla), nepoužiteľný odloží; ani jeden nezdrží ďalšie.
' True = treba poslať potvrdenie.
Private Function PrijmiVsetko(ByVal strPriecinok As String, ByVal strSubory As String) As Boolean
    Dim v As Variant, strC As String, strStav As String, bPotv As Boolean
    mReport = ""
    For Each v In Split(strSubory, vbLf)
        strC = strPriecinok & CStr(v)
        strStav = SpracujSubor(strC, True)
        If strStav = "REJECTED" Then
            ' prerušený zápis: tú istú dávku treba načítať znova
            If mod_28_Davky.DovodPrijmu() = "INTERNAL" Then Exit For
            Call OdlozSubor(strPriecinok, CStr(v))
            bPotv = True
        ElseIf strStav = "PROCESSED" Or strStav = "SUPERSEDED" Or strStav = "UZ_BOLA" Or strStav = "POTVRDENIA" Then
            Call ZmazSubor(strC)
            If strStav <> "POTVRDENIA" Then bPotv = True
        ElseIf strStav = "NEPOUZITA" Then
            ' poškodený súbor sa už nikdy neprijme; pri chýbajúcom kľúči alebo zamknutom súbore ostáva na mieste
            If mod_28_Davky.DovodPrijmu() = "UNUSABLE" Then
                Call OdlozSubor(strPriecinok, CStr(v))
            ElseIf mod_28_Davky.DovodPrijmu() = "INY_KLUC" Then
                If ChceOdlozit(CStr(v)) Then Call OdlozSubor(strPriecinok, CStr(v))
            End If
        Else
            ' človek nechal rozhodnutie na neskôr
            Exit For
        End If
    Next v
    PrijmiVsetko = bPotv
End Function

' Dávka pre iný kľúč sa tu neotvorí nikdy, správca musí stiahnuť novú. Bez odloženia by sa na ňu Access pýtal pri každom otvorení.
Private Function ChceOdlozit(ByVal strMeno As String) As Boolean
    ChceOdlozit = (MsgBox("Súbor " & strMeno & " je zašifrovaný pre iný kľúč, tu sa otvoriť nedá." & vbCrLf & vbCrLf & "Správca má v aplikácii pridať váš kľúč a stiahnuť novú dávku. Údaje sa tým nestratia." & vbCrLf & vbCrLf & _
                          "Odložiť tento súbor, aby sa naň Access už nepýtal?", vbQuestion + vbYesNo, NADPIS) = vbYes)
    If ChceOdlozit Then mSuhrn = mSuhrn & "Súbor pre iný kľúč je odložený v priečinku nepouzite." & vbCrLf
End Function

' Potvrdenie nesie aj každá dávka; samostatný súbor treba, len keď žiadna neodíde
Private Sub PosliPotvrdenie()
    If Len(mod_28_Davky.VytvorPotvrdenie(Podpriecinok("odoslat"))) = 0 Then Call mod_00_Common.ZapisLog("mod_UI_Davky", "INFO", "Potvrdenie sa nevytvorilo: " & mod_28_Davky.SpravaDavky())
End Sub

Private Sub ZmazSubor(ByVal strC As String)
    On Error Resume Next
    Kill strC
    If Err.Number <> 0 Then MsgBox "Vybavenú dávku sa nepodarilo zmazať. Zmažte ju ručne:" & vbCrLf & strC, vbExclamation, NADPIS
End Sub

Private Sub OdlozSubor(ByVal strPriecinok As String, ByVal strMeno As String)
    Dim strD As String
    On Error Resume Next
    strD = strPriecinok & "nepouzite"
    If Len(Dir$(strD, vbDirectory)) = 0 Then MkDir strD
    If Len(Dir$(strD & "\" & strMeno)) > 0 Then Kill strD & "\" & strMeno
    Err.Clear
    Name strPriecinok & strMeno As strD & "\" & strMeno
    If Err.Number <> 0 Then Call mod_00_Common.ZapisLog("mod_UI_Davky.OdlozSubor", "WARN", Err.Description)
End Sub

' Vytvorí dávku so všetkým, čo sa zmenilo, a uloží ju na odoslanie; na nič sa nepýta okrem čísla po obnove zo zálohy
Private Function PosliZmeny() As Boolean
    Dim l As Long, strCesta As String
    If Not mod_UI_CislaAplikacie.PredOdoslanim() Then Exit Function
    If Not NoveCislovanieUI() Then Exit Function
    DoCmd.Hourglass True
    l = mod_28_Davky.ZmenenyOdMesiaca()
    strCesta = mod_28_Davky.VytvorDavku(Podpriecinok("odoslat"), mod_26_KontoVolna.RokYM(l), mod_26_KontoVolna.MesYM(l), mod_28_Davky.TrebaNastavenia())
    DoCmd.Hourglass False
    If Len(strCesta) = 0 Then MsgBox Left$(mod_28_Davky.SpravaDavky(), 900), vbExclamation, NADPIS: Exit Function
    PosliZmeny = True
    If mTicho Then mSuhrn = mSuhrn & "Pre aplikáciu: dávka je pripravená na odoslanie." & vbCrLf: Exit Function
    MsgBox "Dávka pre aplikáciu je pripravená na odoslanie. Viac netreba robiť." & vbCrLf & vbCrLf & Left$(mod_28_Davky.SpravaDavky(), 500) & _
           IIf(mod_29_Sifrovanie.JeZapnute(), "", vbCrLf & "Šifrovanie je vypnuté, preto cez OneDrive neodíde."), vbInformation, NADPIS
    Call mod_UI_Pomocnik.OznacCinnost("EXPORT")
End Function

' Ponúkne, čo treba vybaviť. Vráti True, ak človek aspoň raz súhlasil; bCaka = bolo čo ponúknuť.
Private Function PonukniUI(ByVal bAjNepotvrdene As Boolean, Optional ByRef bCaka As Boolean) As Boolean
    Dim strP As String, strS As String, strT As String, n As Long, bPotv As Boolean, bDavka As Boolean
    strP = Podpriecinok("prijate")
    If Len(strP) = 0 Or Len(Podpriecinok("odoslat")) = 0 Then Exit Function
    strS = CakajuceSubory(strP)
    If Len(strS) > 0 Then
        bCaka = True
        n = UBound(Split(strS, vbLf)) + 1
        If MsgBox("Z aplikácie prišli nové údaje (súborov: " & n & ")." & vbCrLf & vbCrLf & "Spracovať ich teraz?", vbQuestion + vbYesNo, NADPIS) = vbYes Then
            PonukniUI = True
            mSuhrn = ""
            bPotv = PrijmiVsetko(strP, strS)
            Call UkazSuhrn("Údaje z aplikácie:")
            If bPotv Then Call mod_30_MojMesiac.ZverejniVsetkych
        End If
    End If
    strT = mod_28_Davky.CoPoslat()
    If Len(strT) > 0 Then
        bCaka = True
        If MsgBox("Aplikácia ešte nemá: " & strT & "." & vbCrLf & vbCrLf & "Poslať to teraz? Ak ešte budete uzatvárať ďalších zamestnancov, zvoľte Nie. Access sa opýta znova.", vbQuestion + vbYesNo, NADPIS) = vbYes Then PonukniUI = True: bDavka = PosliZmeny()
    ElseIf bAjNepotvrdene And mod_28_Davky.TrebaPoslatZnova() Then
        bCaka = True
        If MsgBox("Aplikácia už viac než " & mod_28_Davky.DNI_NA_POTVRDENIE & " dni nepotvrdila dávku. Mohla sa stratiť, alebo ju správca ešte neprijal." & vbCrLf & vbCrLf & "Poslať údaje znova?", vbQuestion + vbYesNo, NADPIS) = vbYes Then PonukniUI = True: bDavka = PosliZmeny()
    End If
    If bPotv And Not bDavka Then Call PosliPotvrdenie
End Function

Private Sub UkazSuhrn(ByVal strUvod As String)
    Dim strCely As String
    If Len(mSuhrn) = 0 Then Exit Sub
    mSuhrn = ZoradSuhrn(mSuhrn)
    ' celý súhrn je aj v súbore, okno ho pri dlhom texte skráti
    strCely = strUvod & vbCrLf & mSuhrn & IIf(Len(mReport) > 0, vbCrLf & String$(60, "=") & vbCrLf & mReport, "")
    Call mod_00_Common.UlozUTF8Sustor(CurrentProject.Path & "\davka_report.txt", strCely)
    mReport = ""
    MsgBox strUvod & vbCrLf & vbCrLf & SkratSuhrn(mSuhrn, 850), _
           IIf(InStr(1, mSuhrn, "SKONTROLUJTE", vbBinaryCompare) > 0 Or InStr(1, mSuhrn, "POZOR", vbBinaryCompare) > 0, vbExclamation, vbInformation), NADPIS
    mSuhrn = ""
End Sub

' Najprv to, čo má HR urobiť, potom upozornenia a nakoniec ostatné. Riadky odsadené medzerou patria k riadku nad nimi.
Private Function ZoradSuhrn(ByVal strS As String) As String
    Dim v As Variant, r As String, lK As Long, s(1 To 4) As String
    lK = 4
    For Each v In Split(strS, vbCrLf)
        r = CStr(v)
        If Len(r) > 0 Then
            If Left$(r, 1) <> " " Then
                If Left$(r, 12) = "Prepočítajte" Or Left$(r, 14) = "Pre aplikáciu:" Then
                    lK = 1
                ElseIf Left$(r, 6) = "POZOR:" Or Left$(r, 10) = "ČAKAJÚ NA " Then
                    lK = 2
                ElseIf Left$(r, 12) = "SKONTROLUJTE" Then
                    lK = 3
                Else
                    lK = 4
                End If
            End If
            ' rovnaký pokyn z viacerých dávok stačí raz
            If lK > 1 Or InStr(1, s(1), r & vbCrLf, vbBinaryCompare) = 0 Then s(lK) = s(lK) & r & vbCrLf
        End If
    Next v
    ZoradSuhrn = s(1) & s(2) & s(3) & s(4)
End Function

' Skráti text na celé riadky
Private Function SkratSuhrn(ByVal strS As String, ByVal lMax As Long) As String
    Dim l As Long
    SkratSuhrn = strS
    If Len(strS) <= lMax Then Exit Function
    l = InStrRev(Left$(strS, lMax), vbCrLf)
    If l < 2 Then l = lMax
    SkratSuhrn = Left$(strS, l - 1) & vbCrLf & "Pokračovanie je v súbore davka_report.txt vedľa databázy."
End Function

Private Function KlientVeta(ByVal strR As String) As String
    KlientVeta = Replace(BezNul(strR), "Výsledok: ", "")
    If Len(KlientVeta) = 0 Then KlientVeta = "nič nové"
End Function

' Z "a 2, b 0, c 1" vynechá nulové časti
Private Function BezNul(ByVal strR As String) As String
    Dim v As Variant, s As String
    For Each v In Split(Replace(strR, " (z toho neoverených 0)", ""), ", ")
        If Right$(CStr(v), 2) <> " 0" Then s = s & IIf(Len(s) > 0, ", ", "") & CStr(v)
    Next v
    BezNul = s
End Function

' Záznamy na kontrolu, ktoré HR videla už pri minulej dávke, v okne neopakuje; ukáže len prírastok. Celý stav je v reporte a v kontrole pred uzávierkou.
' strStare = počty z minula "a;b;c", strNove = počty z tejto dávky (dopĺňa sa). Vráti riadok na zobrazenie alebo "".
Private Function LenPrirastok(ByVal strR As String, ByVal strStare As String, ByRef strNove As String) As String
    Dim a() As String, b() As String, i As Long, n As Long, strKto As String
    LenPrirastok = strR
    a = Split(strStare & ";;;", ";")
    b = Split(strNove & ";;;", ";")
    If InStr(1, strR, " prijatých záznamov, ktoré sa nedostali", vbBinaryCompare) > 0 Then
        i = 0: strKto = "prijatých záznamov sa nedostalo do dochádzky, najčastejšie pre neznáme osobné číslo."
    ElseIf InStr(1, strR, " záznamov, ktoré sa neprijali vôbec", vbBinaryCompare) > 0 Then
        i = 1: strKto = "záznamov sa neprijalo, napríklad pre neznáme tlačidlo. Zoznam je v súbore davka_report.txt."
    ElseIf InStr(1, strR, " razení, ktoré už boli prijaté", vbBinaryCompare) > 0 Then
        i = 2: strKto = "prijatých razení v dochádzke chýba. Vypíše ich kontrola pred uzávierkou."
    Else
        Exit Function
    End If
    n = CLng(Val(Mid$(strR, 14)))
    If n > CLng(Val(a(i))) Then LenPrirastok = "SKONTROLUJTE nové (" & (n - CLng(Val(a(i)))) & ", spolu " & n & "): " & strKto Else LenPrirastok = ""
    b(i) = CStr(n)
    strNove = b(0) & ";" & b(1) & ";" & b(2)
End Function

' Z reportu jednej dávky to, čo má HR vidieť: výsledok, počty a všetko, čo treba skontrolovať (aj s dňami pod ním)
Private Function VyberZReportu(ByVal strRep As String, ByVal strStav As String) As String
    Dim v As Variant, s As String, r As String, bDni As Boolean, n As Long, strK As String, strPoc As String, strNove As String, x As String, bStare As Boolean
    If strStav = "NEPOUZITA" Then
        s = "POZOR: " & Trim$(Replace(strRep, vbCrLf, " ")) & vbCrLf
        If mod_28_Davky.DovodPrijmu() = "UNUSABLE" Then
            s = s & "Súbor je odložený v priečinku nepouzite. Údaje prídu s ďalšou dávkou, vytvorte ju v aplikácii." & vbCrLf
        Else
            s = s & "Súbor ostáva v priečinku prijate." & vbCrLf
        End If
        VyberZReportu = s
        Exit Function
    End If
    strPoc = mod_00_Common.GetNastavenie("DavkyStareChyby", "")
    For Each v In Split(strRep, vbCrLf)
        r = CStr(v)
        If InStr(1, r, "SKONTROLUJTE", vbBinaryCompare) > 0 Then
            x = LenPrirastok(Trim$(r), strPoc, strNove)
            If Len(x) > 0 Then strK = strK & x & vbCrLf Else bStare = True
            bDni = (Right$(r, 1) = ":")
            n = 0
        ElseIf bDni And Left$(r, 2) = "  " Then
            n = n + 1
            If n <= 5 Then strK = strK & r & vbCrLf
            If n = 6 Then strK = strK & "  ďalšie sú v davka_report.txt" & vbCrLf
        Else
            bDni = False
            If Left$(r, 13) = "Nové záznamy:" Then
                ' už známe a staré chybné HR riešiť nemusí
                x = Mid$(r, 15, InStr(1, r & ",", ",", vbBinaryCompare) - 15)
                If x <> "0" Then s = s & "Nové záznamy z aplikácie: " & x & vbCrLf
            ElseIf Left$(r, 26) = "Server potvrdil našu dávku" And InStr(1, r, ": spracovaná", vbBinaryCompare) > 0 Then
                s = s & "Aplikácia prijala našu dávku" & Mid$(r, 27, InStr(1, r, ":", vbBinaryCompare) - 27) & "." & vbCrLf
            ElseIf Left$(r, 12) = "Prepočítajte" Or Left$(r, 7) = "Server " Then
                s = s & r & vbCrLf
            End If
        End If
    Next v
    If strStav = "PROCESSED" Then Call mod_00_Common.SetNastavenie("DavkyStareChyby", strNove, "Prenos dávkami: počty záznamov na kontrolu, ktoré HR už videla")
    If strStav = "REJECTED" Then
        s = "POZOR: " & RiadokReportu(strRep, "Dávka zo servera") & " sa nedala použiť. " & RiadokReportu(strRep, "Výsledok:") & vbCrLf & _
            IIf(mod_28_Davky.DovodPrijmu() = "INTERNAL", "Zápis sa nedokončil. Súbor ostáva, spustite prenos znova.", "Súbor je odložený v priečinku nepouzite. Vytvorte v aplikácii novú dávku.") & vbCrLf
    ElseIf strStav = "SUPERSEDED" Then
        s = "Staršia dávka, netreba ju. Novšia je už spracovaná." & vbCrLf
    ElseIf Len(s) = 0 Then
        s = "Nič nové." & vbCrLf
    End If
    If bStare Then s = s & "Staršie záznamy na kontrolu sú bez zmeny, vypíše ich kontrola pred uzávierkou." & vbCrLf
    ' čo treba skontrolovať, je pred počtami, aby sa pri dlhom texte nestratilo
    VyberZReportu = strK & s
End Function

Private Function JeSuborKlienta() As Boolean
    Dim s As String
    On Error Resume Next
    s = Trim$(mod_00_Common.GetNastavenie("KlientPriecinok", ""))
    If Len(s) = 0 Then Exit Function
    If Right$(s, 1) <> "\" Then s = s & "\"
    s = Dir$(s & "prijem\*.rzn")
    If Err.Number = 0 Then JeSuborKlienta = (Len(s) > 0)
End Function

' Noví zamestnanci, ktorých razenia čakajú na doplnenie karty (najviac päť)
Private Function CakajuNaHR(ByVal strRep As String) As String
    Dim v As Variant, b As Boolean, n As Long
    For Each v In Split(strRep, vbCrLf)
        If Left$(CStr(v), 13) = "ČAKAJÚ NA HR " Then
            b = True
            CakajuNaHR = "ČAKAJÚ NA VÁS razenia nových zamestnancov. Doplňte kartu a overte, že účet patrí im:" & vbCrLf
        ElseIf b Then
            If Left$(CStr(v), 2) <> "  " Then Exit Function
            n = n + 1
            If n <= 5 Then CakajuNaHR = CakajuNaHR & CStr(v) & vbCrLf
        End If
    Next v
End Function

' Riadok reportu, ktorý sa začína daným textom
Private Function RiadokReportu(ByVal strRep As String, ByVal strZac As String) As String
    Dim v As Variant
    For Each v In Split(strRep, vbCrLf)
        If Left$(CStr(v), Len(strZac)) = strZac Then RiadokReportu = CStr(v): Exit Function
    Next v
End Function

' Prvé otvorenie v daný deň: jedna otázka a jeden súhrn. False = nebolo čo ponúknuť alebo už dnes bežal.
Private Function DennyPrenos() As Boolean
    Dim strDnes As String, strP As String, strS As String, strR As String, bKlient As Boolean, bPotv As Boolean, bDavka As Boolean, bApka As Boolean
    strDnes = Format$(Date, "yyyy\-mm\-dd")
    If mod_00_Common.GetNastavenie("DavkyDennyBeh", "") = strDnes Then Exit Function
    bKlient = JeSuborKlienta()
    ' bez aplikácie (len klient v Accesse) sa denne prevezmú aspoň razenia z klientov
    strP = Podpriecinok("prijate")
    bApka = (mod_00_Common.GetNastavenie("DavkyZapnute", "") = "A" And Len(strP) > 0 And Len(Podpriecinok("odoslat")) > 0)
    If bApka Then
        strS = CakajuceSubory(strP)
        If Not bKlient And Len(strS) = 0 And Len(mod_28_Davky.CoPoslat()) = 0 Then
            ' nič na prenos: raz za deň aspoň upozorní na dávku, ktorú aplikácia dlho nepotvrdila
            If mod_28_Davky.TrebaPoslatZnova() Then
                DennyPrenos = True
                Call mod_00_Common.SetNastavenie("DavkyDennyBeh", strDnes, "Prenos dávkami: deň posledného denného prenosu")
                Call PonukniUI(True)
            End If
            Exit Function
        End If
    ElseIf Not bKlient Then
        Exit Function
    End If
    DennyPrenos = True
    ' aj po Nie sa dnes už nepýta, ostáva tlačidlo na karte 7
    Call mod_00_Common.SetNastavenie("DavkyDennyBeh", strDnes, "Prenos dávkami: deň posledného denného prenosu")
    If MsgBox("Dnešný prenos: " & IIf(bApka, "prevziať razenia z klientov a vymeniť údaje s aplikáciou?", "prevziať razenia z klientov?"), vbQuestion + vbYesNo, NADPIS) <> vbYes Then Exit Function
    If Not mod_22_KlientRazenia.PotvrdMiestoPrijmu() Then Exit Function
    mTicho = True: mSuhrn = "": mReport = ""
    If bKlient Then
        DoCmd.Hourglass True
        strR = mod_22_KlientRazenia.PrijmiKlientskeRazenia(False)
        DoCmd.Hourglass False
        Call mod_00_Common.UlozUTF8Sustor(CurrentProject.Path & "\klient_prijem_report.txt", strR)
        mSuhrn = mSuhrn & "Razenia z klientov: " & KlientVeta(RiadokReportu(strR, "Výsledok:")) & vbCrLf & CakajuNaHR(strR)
        If InStr(1, strR, "CHYBA", vbBinaryCompare) > 0 Or InStr(1, strR, "ODMIETNUTÉ", vbBinaryCompare) > 0 Or InStr(1, strR, "UPOZORNENIE", vbBinaryCompare) > 0 Or InStr(1, strR, "NEOVERENÉ", vbBinaryCompare) > 0 Then mSuhrn = mSuhrn & "SKONTROLUJTE razenia z klientov v súbore klient_prijem_report.txt vedľa databázy." & vbCrLf
    End If
    If Len(strS) > 0 Then bPotv = PrijmiVsetko(strP, strS)
    If bApka Then
        If Len(mod_28_Davky.CoPoslat()) > 0 Then bDavka = PosliZmeny()
        If bPotv And Not bDavka Then Call PosliPotvrdenie
    End If
    mSuhrn = mSuhrn & mod_30_MojMesiac.ZverejniVsetkych()
    mTicho = False
    If mod_28_Davky.PocetNepotvrdenych() > 0 Then mSuhrn = "POZOR: aplikácia už viac než " & mod_28_Davky.DNI_NA_POTVRDENIE & " dni nepotvrdila dávku. Overte u správcu, či ich prijíma." & vbCrLf & mSuhrn
    Call UkazSuhrn("Dnešný prenos je hotový.")
End Function

Public Sub DavkyPriStarte()
    On Error GoTo Chyba
    If CLng(mod_UI_Spolocne.TVGet("DochTest", 0)) = 1 Then Exit Sub
    ' databázu otvoril program (inštalátor, skúška), nie človek: okno by ho zastavilo
    If Not Application.UserControl Then Exit Sub
    If Not DennyPrenos() Then Call PonukniUI(False)
    Exit Sub
Chyba:
    mTicho = False
    DoCmd.Hourglass False
    Call mod_00_Common.ZapisLog("mod_UI_Davky.DavkyPriStarte", "ERROR", Err.Description)
    MsgBox "Prenos sa nedokončil: " & Err.Description & vbCrLf & vbCrLf & "Skúste ho znova: karta 7, Prenos dávkami.", vbExclamation, NADPIS
End Sub

Public Sub DavkyPoUzavierke()
    On Error GoTo Chyba
    If Len(Podpriecinok("odoslat")) = 0 Then Exit Sub
    Call PonukniUI(False)
    Exit Sub
Chyba:
    DoCmd.Hourglass False
    Call mod_00_Common.ZapisLog("mod_UI_Davky.DavkyPoUzavierke", "ERROR", Err.Description)
End Sub

Public Function PrenosDavkamiUI() As Boolean
    On Error GoTo Chyba
    Dim strV As String, bZap As Boolean, bCaka As Boolean
    If Len(Podpriecinok("prijate")) > 0 And Len(Podpriecinok("odoslat")) > 0 Then
        If PonukniUI(True, bCaka) Then PrenosDavkamiUI = True: Exit Function
        ' po Nie na všetko sa otvorí ponuka: kód potvrdenia, šifrovanie a priečinok musia byť dostupné, aj keď niečo čaká
        If Not bCaka Then
            If MsgBox("Všetko je vybavené, nič nečaká." & vbCrLf & vbCrLf & Left$(mod_28_Davky.Prehlad(), 700) & vbCrLf & "Otvoriť ďalšie možnosti?", vbInformation + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then
                PrenosDavkamiUI = True
                Exit Function
            End If
        End If
    End If
    bZap = (mod_00_Common.GetNastavenie("DavkyZapnute", "") = "A")
    strV = Trim$(InputBox(Left$(mod_28_Davky.Prehlad(), 600) & vbCrLf & "1 = prijať súbor z aplikácie" & vbCrLf & _
                          IIf(bZap, "2 = vytvoriť dávku pre aplikáciu" & vbCrLf & "3 = vytvoriť súbor len s potvrdeniami" & vbCrLf & "4 = zadať kód potvrdenia z aplikácie" & vbCrLf & "5 = vypnúť prenos dávkami" & vbCrLf, "") & "6 = šifrovanie (" & IIf(mod_29_Sifrovanie.JeZapnute(), "zapnuté", "vypnuté") & ")" & vbCrLf & _
                          "7 = priečinok na prenos (" & IIf(Len(Podpriecinok("odoslat")) > 0, "nastavený", "nenastavený") & ")", NADPIS, "1"))
    If Len(strV) = 0 Then Exit Function
    If strV <> "1" And strV <> "6" And strV <> "7" And Not bZap Then strV = "?"
    Select Case strV
        Case "1": PrenosDavkamiUI = PrijmiUI()
        Case "2": PrenosDavkamiUI = VytvorUI()
        Case "3": PrenosDavkamiUI = PotvrdenieUI()
        Case "4": PrenosDavkamiUI = KodUI()
        Case "5": PrenosDavkamiUI = VypniUI()
        Case "6": PrenosDavkamiUI = SifrovanieUI()
        Case "7": PrenosDavkamiUI = PriecinokUI()
        Case Else: MsgBox "Napíšte jedno z čísel v ponuke.", vbExclamation, NADPIS
    End Select
    Exit Function
Chyba:
    DoCmd.Hourglass False
    MsgBox "Chyba pri prenose dávkami: " & Err.Description, vbCritical, NADPIS
End Function

Private Function PrijmiUI() As Boolean
    Dim strCesta As String, strStav As String
    strCesta = VyberSubor("Vyberte súbor z aplikácie (.dochsx alebo .dochs)", "Dávka z aplikácie", "*.dochsx;*.dochs")
    If Len(strCesta) = 0 Then Exit Function
    strStav = SpracujSubor(strCesta, False)
    PrijmiUI = (Len(strStav) > 0 And strStav <> "NEPOUZITA")
End Function

' Spracuje jeden súbor a ukáže výsledok (pri bSam ho len pridá do súhrnu). Vráti stav; "" = človek nechal rozhodnutie na neskôr. bSam = súbor z priečinka na prenos, o zmazanie a potvrdenie sa postará Access.
Private Function SpracujSubor(ByVal strCesta As String, ByVal bSam As Boolean) As String
    Dim strRep As String, strStav As String, strKod As String, strSub As String, bZapnut As Boolean, bGen As Boolean, bNie As Boolean, odp As VbMsgBoxResult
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
    If bSam Then
        mReport = mReport & IIf(Len(mReport) > 0, vbCrLf & String$(60, "=") & vbCrLf, "") & strRep
        Call mod_00_Common.UlozUTF8Sustor(strSub, mReport)
        strRep = VyberZReportu(strRep, strStav)
        ' tá istá prekážka pri viacerých súboroch stačí raz
        If InStr(1, mSuhrn, strRep, vbBinaryCompare) = 0 Then mSuhrn = mSuhrn & strRep
        Call mod_UI_Pomocnik.OznacCinnost("EXPORT")
        SpracujSubor = strStav
        Exit Function
    End If
    Call mod_00_Common.UlozUTF8Sustor(strSub, strRep)
    ' najdôležitejšie je na začiatku (hlavička) a na konci (počty a výsledok)
    If Len(strRep) > 900 Then strRep = Left$(strRep, 150) & vbCrLf & "..." & vbCrLf & Mid$(strRep, Len(strRep) - 699)
    MsgBox strRep & vbCrLf & "Celý report: " & strSub & IIf(strStav = "PROCESSED" Or strStav = "UZ_BOLA", vbCrLf & vbCrLf & "Súbor dávky už netreba. Zmažte ho, sú v ňom osobné čísla a časy.", ""), _
           IIf(strStav = "PROCESSED" Or strStav = "POTVRDENIA" Or strStav = "UZ_BOLA" Or strStav = "SUPERSEDED", vbInformation, vbExclamation), NADPIS
    If Len(strKod) > 0 Then Call InputBox("Kód potvrdenia pre aplikáciu. Netreba ho, ak vytvoríte dávku alebo súbor s potvrdeniami. Inak ho skopírujte a zadajte v aplikácii (Správa, Prenos s HR).", NADPIS, strKod)
    Call mod_UI_Pomocnik.OznacCinnost("EXPORT")
    SpracujSubor = strStav
End Function

' Priečinok, v ktorom má prenos svoje prijate a odoslat (pre Kanal.ps1 je to podpriečinok HR)
Private Function PriecinokUI() As Boolean
    Dim s As String, v As Variant
    s = mod_00_Common.GetNastavenie("DavkyPriecinok", "")
    If Len(s) > 0 Then
        If MsgBox("Priečinok na prenos:" & vbCrLf & s & vbCrLf & vbCrLf & "Áno = vybrať iný" & vbCrLf & "Nie = prestať ho používať, súbory budete vyberať ručne", vbQuestion + vbYesNo, NADPIS) <> vbYes Then
            If MsgBox("Naozaj prestať používať priečinok na prenos?", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS) = vbYes Then Call mod_00_Common.SetNastavenie("DavkyPriecinok", "", "Prenos dávkami: priečinok s podpriečinkami prijate a odoslat")
            Exit Function
        End If
    End If
    With Application.FileDialog(4)
        .Title = "Priečinok na prenos (ten, v ktorom je prijate a odoslat, napríklad ...\HR)"
        If .Show <> -1 Then Exit Function
        s = .SelectedItems(1)
    End With
    If Right$(s, 1) = "\" Then s = Left$(s, Len(s) - 1)
    If Len(Dir$(s & "\prijate", vbDirectory)) = 0 Or Len(Dir$(s & "\odoslat", vbDirectory)) = 0 Then
        If MsgBox("V priečinku " & s & " chýba prijate alebo odoslat. Ak má prenášať plánovaná úloha, vyberte jej priečinok HR." & vbCrLf & vbCrLf & "Vytvoriť ich tu?", vbQuestion + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
        For Each v In Array("prijate", "odoslat")
            If Len(Dir$(s & "\" & CStr(v), vbDirectory)) = 0 Then MkDir s & "\" & CStr(v)
        Next v
    End If
    Call mod_00_Common.SetNastavenie("DavkyPriecinok", s, "Prenos dávkami: priečinok s podpriečinkami prijate a odoslat")
    PriecinokUI = True
    MsgBox "Priečinok na prenos je nastavený. Access odteraz sám ohlási, čo prišlo, a hotové dávky uloží na odoslanie.", vbInformation, NADPIS
End Function

' Kam uložiť dávku: priečinok na prenos, inak priečinok exportu
Private Function CielDavky() As String
    CielDavky = Podpriecinok("odoslat")
    If Len(CielDavky) = 0 Then CielDavky = Priecinok()
End Function

Private Function Priecinok() As String
    Dim s As String
    s = Trim$(CStr(Nz(Forms!frmHlavnaKonzola!txtCestaExportFolder, "")))
    If Len(s) = 0 Then s = CurrentProject.Path
    If Right$(s, 1) <> "\" Then s = s & "\"
    Priecinok = s
End Function

' Po obnove databázy zo zálohy treba nové číslovanie; True = dá sa pokračovať
Private Function NoveCislovanieUI() As Boolean
    Dim strV As String
    If Not mod_28_Davky.TrebaNoveCislovanie() Then NoveCislovanieUI = True: Exit Function
    If MsgBox("Server pozná novšiu dávku, než je v tejto databáze. Stane sa to, keď sa databáza obnoví zo zálohy." & vbCrLf & vbCrLf & _
              "Bola táto databáza obnovená zo zálohy? Áno = začne sa nové číslovanie a dávka bude niesť všetko. V aplikácii potom potvrďte nové označenie HR." & vbCrLf & vbCrLf & _
              "Ak neviete, zvoľte Nie. Možno pracujete so starou kópiou databázy.", vbExclamation + vbYesNo + vbDefaultButton2, NADPIS) <> vbYes Then Exit Function
    strV = mod_28_Davky.ZacniNoveCislovanie()
    If Len(strV) > 0 Then MsgBox strV, vbExclamation, NADPIS: Exit Function
    NoveCislovanieUI = True
End Function

Private Function VytvorUI() As Boolean
    Dim strV As String, l As Long, bNast As Boolean, strCesta As String, odp As VbMsgBoxResult
    If Not mod_UI_CislaAplikacie.PredOdoslanim() Then Exit Function
    If Not NoveCislovanieUI() Then Exit Function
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
    strCesta = mod_28_Davky.VytvorDavku(CielDavky(), mod_26_KontoVolna.RokYM(l), mod_26_KontoVolna.MesYM(l), (odp = vbYes))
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
    strCesta = mod_28_Davky.VytvorPotvrdenie(CielDavky())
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
