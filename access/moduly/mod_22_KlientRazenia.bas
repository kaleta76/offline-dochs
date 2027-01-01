Attribute VB_Name = "mod_22_KlientRazenia"
'@Verzia 1.5.1
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_22_KlientRazenia
' POPIS: STRANA HR klienta na razenie v Accesse (docs/KLIENT-ACCESS.md). Zamestnanci razia z Accessu na svojom počítači; klient zapíše
'        každé razenie ako malý súbor .rzn do zdieľaného priečinka prijem (zamestnanec ho smie len vytvoriť). Tento modul súbory
'        skontroluje, prevedie na razenia Accessu a vloží ich do fronty TerminalInbox rovnako ako razenia z terminála, takže ďalej
'        ich spracuje SpracujInbox, výpočet dňa, editor, výkazy a uzávierka bez zmeny.
'
'        Zdieľaný priečinok (nastavenie KlientPriecinok), jeho podpriečinky:
'          prijem        zamestnanci len vytvárajú súbory; HR ich číta a po spracovaní presúva
'          konfiguracia  klient_konfig.txt (tlačidlá a texty klienta), zamestnanci len čítajú
'          spracovane    prijaté súbory podľa mesiaca (RRRR-MM), duplicity
'          chybne        odmietnuté súbory + súbor .dovod.txt s dôvodom
'
'        Kontrola súboru (rovnaké pravidlá ako referencia tools/klient_protokol.py):
'          tvar (hlavička DOCHSRZN;1, riadok #END, povinné kľúče, platné hodnoty, názov = čas + id), potom
'          zamestnanec nie je ku dňu razenia vyradený (Zamestnanci.Vyradeny, VyradenyOd); platí vždy
'          účet: login v súbore patrí zamestnancovi s osobným číslom oc (Zamestnanci.LoginAD)      KlientKontrolaUctu
'          vlastník súboru v sieti je ten istý účet ako login v súbore                              KlientKontrolaVlastnika
'          čas razenia zodpovedá času vytvorenia súboru na serveri a nie je v budúcnosti            KlientMaxOdchylkaMin
'          razenia dnešného dňa čakajú (párovanie potrebuje celý deň)                               KlientAjDnesne
'        Razenie, ktoré neprejde "mäkkou" kontrolou, sa vloží ako NEOVERENÉ (TerminalInbox.Overenie = unverified, dôvod v
'        KlientRazenia.Poznamka a v reporte). Počíta sa ako ostatné. Odmietnutý súbor ide do chybne s dôvodom a dá sa po oprave
'        (napr. doplnení LoginAD) vrátiť do prijem.
'
'        ODLOŽENÉ RAZENIE (1.1.0): odlozene=1 hovorí len klient, čas razenia sa pri ňom nedá overiť časom súboru. Ak súbor vznikol neskôr
'        než dovoľuje KlientMaxOdchylkaMin, razenie sa započíta, ale ako NEOVERENÉ, a HR ho potvrdí pred uzávierkou mesiaca.
'        SÚBOR Z MINULOSTI (1.3.0): čas vytvorenia súboru môže zmeniť jeho vlastník, sám teda nestačí. Dnešné súbory, ktoré pri príjme čakajú,
'        sa preto zapíšu do KlientRazenia (Stav CAKA) a čas príjmu do KlientPoslednyPrijem. Súbor s razením starším než posledný príjem,
'        ktorý vtedy v priečinku nebol, sa započíta ako NEOVERENÝ.
'        KÓDY (1.1.0): prijme sa každý kód, ktorý je v TerminalMapaKodov (aj vlastné tlačidlá HR), nie len pevný zoznam.
'
'        Prevod na prerušenia a smer Z/K robí mod_19_TerminalImport.PrevedRazeniaKlienta (to isté párovanie ako pri termináli).
'        Po zápise sa celý deň spáruje znova aj s razeniami z terminálu a kiosku (PreparujDni), takže na poradí príjmu nezáleží.
'        Súbor prijatý skôr (rovnaké id) sa nevloží druhýkrát.
' ZOZNAM VEREJNÝCH PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - ZabezpecTabulky(db)                      : Vytvorí tabuľku KlientRazenia.
' - NastavPredvolby()                        : Doplní chýbajúce nastavenia klienta (predvolené hodnoty).
' - PripravPriecinky()                       : Vytvorí podpriečinky v KlientPriecinok; vráti text s odporúčanými právami.
' - PrijmiKlientskeRazenia(nanecisto)        : Skontroluje a prevezme súbory z prijem; vráti textový report.
' - OverMiestoDatabazy()                     : Otázka pri podozrení na kópiu databázy; kópiu odpojí od priečinkov. False = kópia.
' - JeInaDatabaza(zapis, miesto, vznik, disk, stary) : ČISTÁ: je to iná databáza než v zápise?
' - PrevezmiMiestoPoAktualizacii(zdroj)      : Volá inštalátor po vytvorení databázy pod novým menom.
' - GenerujKonfiguraciuKlienta()             : Zapíše konfiguracia\klient_konfig.txt (tlačidlá podľa číselníka prerušení).
' - PocetCakajucichSuborov(rok, mesiac)       : Koľko súborov z daného mesiaca čaká v prijem (kontrola pred uzávierkou).
' - PocetOdmietnutych(db, rok, mesiac, oc)   : Odmietnuté súbory mesiaca, ktoré sa neprijali ani neskôr (kontrola pred uzávierkou).
' - UkazVlastnika(cesta)                     : Pomôcka: ako Windows ukazuje vlastníka súboru (na zistenie, či sedí s prihlasovacím menom).
'===============================================================================

Private Const CAKA_NA_HR As String = "ČAKÁ NA HR: "
Private Const CISLO_NADCASU As Long = 3          ' prerušenie Nadčas v číselníku
Private Const MAX_BAJTOV As Long = 2048
Private Const NEDOKONCENY_SEK As Long = 300
Private Const HLAVICKA_RZN As String = "DOCHSRZN;1"
Private Const KONIEC_RZN As String = "#END"

Private Type TKlient
    Subor As String           ' názov súboru
    Cesta As String           ' úplná cesta v priečinku prijem
    ExterneID As String       ' id razenia (GUID)
    Osc As String             ' osobné číslo
    LoginWin As String        ' prihlasovacie meno
    Pocitac As String
    Kod As String             ' WORK, DOCTOR, ...
    Smer As String            ' IN / OUT
    Lokalny As Date           ' miestny čas razenia
    CasUtc As String          ' RRRR-MM-DDTHH:MM:SS
    Odlozene As Boolean
    Obsah As String           ' text súboru (do Payload)
    Vlastnik As String        ' vlastník súboru podľa Windows
    VlastnikZistovany As Boolean ' súbor prešiel skoršími kontrolami a vlastník sa zisťoval (inak sa neráta do upozornenia)
    Overenie As String        ' verified / unverified
    Poznamka As String
    Stav As String            ' PRIJATE / ODMIETNUTE / CAKA / NEDOKONCENE / DUPLICITA / CHYBA
    KodRazenia As Long
End Type

Private mUcty As String
Private mVlastnik As String
Private mMaxOdchylkaMin As Long
Private mMaxOdlozenieDni As Long
Private mAjDnesne As Boolean
Private mTeraz As Date
Private mPosledny As Date         ' čas predošlého príjmu (0 = ešte nebol)
Private mDicUcet As Object
Private mFso As Object
Private mFolderObj As Object

Private Sub Pis(ByRef rep As String, ByVal s As String)
    rep = rep & s & vbCrLf
End Sub

'===============================================================================
' Tabuľka a nastavenia
'===============================================================================
Public Sub ZabezpecTabulky(ByRef db As DAO.Database)
    If Not mod_00_Common.TabulkaExistujeDB(db, "KlientRazenia") Then
        db.Execute "CREATE TABLE KlientRazenia (ID AUTOINCREMENT PRIMARY KEY, PrijateKedy DATETIME, Subor TEXT(120), ExterneID TEXT(40), " & _
                   "OsobneCislo TEXT(20), LoginWindows TEXT(64), Pocitac TEXT(63), Kod TEXT(20), Smer TEXT(3), CasRazenia DATETIME, " & _
                   "CasUtc TEXT(20), Odlozene YESNO, Overenie TEXT(12), Stav TEXT(12), Poznamka TEXT(255), Vlastnik TEXT(100))", dbFailOnError
        db.Execute "CREATE INDEX idxKR_ExterneID ON KlientRazenia (ExterneID)", dbFailOnError
        db.Execute "CREATE INDEX idxKR_Stav ON KlientRazenia (Stav)", dbFailOnError
    ElseIf db.TableDefs("KlientRazenia").Fields("Kod").Size < 20 Then
        ' vlastné kódy tlačidiel majú až 20 znakov (1.1.0); ak sa pole nedá rozšíriť, kód sa v zázname skráti a príjem pokračuje
        On Error Resume Next
        db.Execute "ALTER TABLE KlientRazenia ALTER COLUMN Kod TEXT(20)", dbFailOnError
        If Err.Number <> 0 Then Call mod_00_Common.ZapisLog("mod_22_KlientRazenia.ZabezpecTabulky", "WARN", "Pole Kod sa nepodarilo rozšíriť: " & Err.Description)
        db.TableDefs.Refresh
        On Error GoTo 0
    End If
End Sub

Private Sub PredvolbaNastavenia(ByVal strKluc As String, ByVal strHodnota As String, ByVal strPopis As String)
    If Len(mod_00_Common.GetNastavenie(strKluc, "")) = 0 Then Call mod_00_Common.SetNastavenie(strKluc, strHodnota, strPopis)
End Sub

Public Sub NastavPredvolby()
    Call PredvolbaNastavenia("KlientKontrolaUctu", "PRISNE", "Klient: účet v súbore musí patriť zamestnancovi (PRISNE = odmietnuť, UPOZORNIT = neoverené, VYPNUTE)")
    Call PredvolbaNastavenia("KlientKontrolaVlastnika", "UPOZORNIT", "Klient: vlastník súboru v sieti musí byť ten istý účet (UPOZORNIT = neoverené, PRISNE = odmietnuť, VYPNUTE)")
    Call PredvolbaNastavenia("KlientMaxOdchylkaMin", "10", "Klient: najväčší rozdiel medzi časom razenia a časom vytvorenia súboru na serveri (minúty, 0 = nekontrolovať)")
    Call PredvolbaNastavenia("KlientMaxOdlozenieDni", "3", "Klient: najstaršie odložené razenie (dni), staršie je neoverené")
    Call PredvolbaNastavenia("KlientAjDnesne", "0", "Klient: 1 = prevziať aj razenia dnešného dňa (párovanie obeda a odchodu potrebuje celý deň)")
End Sub

' Čas uložený v nastavení ako RRRR-MM-DD HH:MM:SS; 0 = nie je.
Private Function CasZNastavenia(ByVal s As String) As Date
    If Len(s) <> 19 Then Exit Function
    CasZNastavenia = DateSerial(CInt(Val(Mid$(s, 1, 4))), CInt(Val(Mid$(s, 6, 2))), CInt(Val(Mid$(s, 9, 2)))) + _
                     TimeSerial(CInt(Val(Mid$(s, 12, 2))), CInt(Val(Mid$(s, 15, 2))), CInt(Val(Mid$(s, 18, 2))))
End Function

' Mal súbor s razením v čase dCas ležať v priečinku už pri predošlom príjme? lTol = tolerancia v minútach.
Private Function MalUzByt(ByVal dCas As Date, ByVal dPosledny As Date, ByVal lTol As Long) As Boolean
    If CDbl(dPosledny) = 0 Then Exit Function
    MalUzByt = ((CDbl(dPosledny) - CDbl(dCas)) * 1440 > lTol)
End Function

Private Sub ZapisCasPrijmu()
    Call mod_00_Common.SetNastavenie("KlientPoslednyPrijem", Format$(mTeraz, "yyyy\-mm\-dd hh\:nn\:ss"), "Klient: čas posledného príjmu razení (súbor so starším razením, ktorý vtedy chýbal, je neoverený)")
End Sub

' Kde je súbor databázy: celá cesta. Miestny disk má vpredu meno počítača, pripojený sieťový disk sa prevedie na \\server\zdieľanie (každý ho môže
' mať pod iným písmenom).
Private Function MiestoSuboru(ByVal strCesta As String) As String
    Dim fso As Object, dr As Object
    MiestoSuboru = strCesta
    If Left$(strCesta, 2) = "\\" Then Exit Function
    On Error GoTo Koniec
    Set fso = CreateObject("Scripting.FileSystemObject")
    Set dr = fso.GetDrive(Left$(strCesta, 2))
    If dr.DriveType = 3 Then
        MiestoSuboru = dr.ShareName & Mid$(strCesta, 3)
        Exit Function
    End If
Koniec:
    MiestoSuboru = Environ$("COMPUTERNAME") & " " & strCesta
End Function

' Je to iná databáza než tá v zápise "miesto|čas vzniku súboru|disk"? Na tom istom mieste pod tým istým menom (obnova, zhutnenie, aktualizácia)
' je to vždy tá istá; pod iným menom je to kópia. Na inom mieste rozhodne strStary: "TU" = pôvodný priečinok je tento istý, len otvorený inou
' cestou, "INDE" = pôvodný priečinok existuje a je iný. Keď sa naň odtiaľto nedá pozrieť (prázdne), porovná sa disk a čas vzniku súboru.
Public Function JeInaDatabaza(ByVal strZapis As String, ByVal strMiesto As String, ByVal strVznik As String, ByVal strDisk As String, ByVal strStary As String) As Boolean
    Dim a() As String, d1 As Date, d2 As Date, l As Long
    a = Split(strZapis & "||", "|")
    If InStrRev(LCase$(a(0)), ".acc") = 0 Then Exit Function
    If LCase$(a(0)) = LCase$(strMiesto) Then Exit Function
    JeInaDatabaza = True
    If LCase$(Mid$(a(0), InStrRev(a(0), "\") + 1)) <> LCase$(Mid$(strMiesto, InStrRev(strMiesto, "\") + 1)) Then Exit Function
    If strStary = "INDE" Then Exit Function
    If strStary = "TU" Then
        JeInaDatabaza = False
        Exit Function
    End If
    If Len(a(2)) > 0 And Len(strDisk) > 0 And a(2) <> strDisk Then Exit Function
    d1 = CasZNastavenia(a(1))
    d2 = CasZNastavenia(strVznik)
    If CDbl(d1) = 0 Or CDbl(d2) = 0 Then Exit Function
    ' Windows ukazuje čas súboru v lete a v zime posunutý o hodinu
    l = Abs(CLng((CDbl(d1) - CDbl(d2)) * 86400))
    If l <= 2 Or Abs(l - 3600) <= 2 Then JeInaDatabaza = False
End Function

Private Function VznikDatabazy() As String
    On Error Resume Next
    VznikDatabazy = Format$(CreateObject("Scripting.FileSystemObject").GetFile(CurrentProject.FullName).DateCreated, "yyyy\-mm\-dd hh\:nn\:ss")
End Function

Private Function DiskDatabazy() As String
    Dim fso As Object
    On Error Resume Next
    Set fso = CreateObject("Scripting.FileSystemObject")
    DiskDatabazy = CStr(fso.GetDrive(fso.GetDriveName(CurrentProject.FullName)).SerialNumber)
End Function

' Pôvodný priečinok zo zápisu: "TU", "INDE" alebo "" (nedá sa zistiť). Či je to tento istý priečinok otvorený inou cestou, ukáže značka: súbor
' vytvorený tu musí byť vidieť aj tam.
Private Function PovodnyPriecinok(ByVal strMiestoZapisu As String) As String
    Dim fso As Object, s As String, strPc As String, strZnacka As String, iSub As Integer
    On Error GoTo Koniec
    s = strMiestoZapisu
    If Left$(s, 2) <> "\\" Then
        strPc = Environ$("COMPUTERNAME") & " "
        If LCase$(Left$(s, Len(strPc))) <> LCase$(strPc) Then Exit Function
        s = Mid$(s, Len(strPc) + 1)
    End If
    s = Left$(s, InStrRev(s, "\") - 1)
    Set fso = CreateObject("Scripting.FileSystemObject")
    If Not fso.FolderExists(s & "\") Then Exit Function
    strZnacka = "~miesto_" & Environ$("COMPUTERNAME") & "_" & Format$(Now, "yyyymmddhhnnss") & ".tmp"
    iSub = FreeFile
    Open CurrentProject.Path & "\" & strZnacka For Output As #iSub
    Close #iSub
    If fso.FileExists(s & "\" & strZnacka) Then PovodnyPriecinok = "TU" Else PovodnyPriecinok = "INDE"
Koniec:
    On Error Resume Next
    If Len(strZnacka) > 0 Then Kill CurrentProject.Path & "\" & strZnacka
End Function

Private Sub ZapisMiesto()
    Dim s As String
    s = MiestoSuboru(CurrentProject.FullName) & "|" & VznikDatabazy() & "|" & DiskDatabazy()
    If s <> mod_00_Common.GetNastavenie("DatabazaMiesto", "") Then Call mod_00_Common.SetNastavenie("DatabazaMiesto", s, "Kde je databáza, kedy vznikol jej súbor a na ktorom disku (podľa toho program spozná kópiu)")
End Sub

' Volá inštalátor, keď z doterajšej databázy urobil novú pod iným menom. Nová prevezme miesto, len ak bola zdrojom pravá databáza; z kópie ostane kópia.
Public Function PrevezmiMiestoPoAktualizacii(ByVal strZdroj As Variant) As String
    Dim a() As String
    a = Split(mod_00_Common.GetNastavenie("DatabazaMiesto", "") & "||", "|")
    If Len(a(0)) = 0 Then Exit Function
    If LCase$(a(0)) <> LCase$(MiestoSuboru(CStr(strZdroj))) Then Exit Function
    Call ZapisMiesto
    PrevezmiMiestoPoAktualizacii = "OK"
End Function

' Zabráni, aby kópia databázy (skúška obnovy, test) brala razenia, zálohovala medzi ostré zálohy alebo prepisovala Môj mesiac. Volá sa pri štarte
' pred prvým zápisom mimo databázy a pred príjmom. Keď človek povie, že je to kópia, priečinky sa v nej odpoja.
' True = pravá databáza, pokračovať. False = kópia (odpojená).
Public Function OverMiestoDatabazy() As Boolean
    Dim strZapis As String, strTeraz As String, strPovodne As String, strStary As String, v As Variant
    strZapis = mod_00_Common.GetNastavenie("DatabazaMiesto", "")
    strTeraz = MiestoSuboru(CurrentProject.FullName)
    strPovodne = Split(strZapis & "|", "|")(0)
    If Len(strPovodne) > 0 And LCase$(strPovodne) <> LCase$(strTeraz) Then strStary = PovodnyPriecinok(strPovodne)
    OverMiestoDatabazy = True
    If JeInaDatabaza(strZapis, strTeraz, VznikDatabazy(), DiskDatabazy(), strStary) Then
        If MsgBox("POZOR, toto môže byť KÓPIA databázy." & vbCrLf & vbCrLf & "Naposledy sa pracovalo s databázou v:" & vbCrLf & strPovodne & vbCrLf & _
                  "Teraz je v:" & vbCrLf & strTeraz & vbCrLf & vbCrLf & "Je toto pravá databáza, ktorú ste presunuli alebo premenovali?" & vbCrLf & vbCrLf & _
                  "Áno = pravá, pracuje sa s ňou odteraz tu." & vbCrLf & _
                  "Nie = kópia. Odpojí sa od priečinka razení, záloh a prenosu, aby neublížila pravej databáze. Na skúšku jej na kartách 7 a 8 nastavte iné priečinky.", _
                  vbExclamation + vbYesNo + vbDefaultButton2, "Kópia databázy") <> vbYes Then
            OverMiestoDatabazy = False
            For Each v In Array("KlientPriecinok", "ZalohaPriecinok", "DavkyPriecinok")
                Call mod_00_Common.SetNastavenie(CStr(v), "")
                If Len(mod_00_Common.GetNastavenie(CStr(v), "")) > 0 Then
                    MsgBox "Kópiu sa nepodarilo odpojiť, databáza sa zatvorí. Zavolajte správcu.", vbCritical, "Kópia databázy"
                    Application.Quit acQuitSaveNone
                    Exit Function
                End If
            Next v
            Call mod_00_Common.SetNastavenie("ZalohaPripomenuta", Format$(Date, "yyyy\-mm\-dd"))
            Call mod_00_Common.ZapisLog("mod_22_KlientRazenia.OverMiestoDatabazy", "INFO", "Kópia databázy odpojená od priečinkov.")
        End If
    End If
    Call ZapisMiesto
End Function

' Základný priečinok bez záverečného lomítka; prázdny reťazec, ak nie je nastavený.
Private Function ZakladPriecinok() As String
    Dim s As String
    s = Trim$(mod_00_Common.GetNastavenie("KlientPriecinok", ""))
    Do While Len(s) > 3 And Right$(s, 1) = "\"
        s = Left$(s, Len(s) - 1)
    Loop
    ZakladPriecinok = s
End Function

Private Sub NacitajNastavenia()
    mUcty = UCase$(Trim$(mod_00_Common.GetNastavenie("KlientKontrolaUctu", "PRISNE")))
    If mUcty <> "UPOZORNIT" And mUcty <> "VYPNUTE" Then mUcty = "PRISNE"
    mVlastnik = UCase$(Trim$(mod_00_Common.GetNastavenie("KlientKontrolaVlastnika", "UPOZORNIT")))
    If mVlastnik <> "PRISNE" And mVlastnik <> "VYPNUTE" Then mVlastnik = "UPOZORNIT"
    mMaxOdchylkaMin = CLng(Val(mod_00_Common.GetNastavenie("KlientMaxOdchylkaMin", "10")))
    If mMaxOdchylkaMin < 0 Then mMaxOdchylkaMin = 0
    mMaxOdlozenieDni = CLng(Val(mod_00_Common.GetNastavenie("KlientMaxOdlozenieDni", "3")))
    If mMaxOdlozenieDni < 0 Then mMaxOdlozenieDni = 0
    mAjDnesne = (Val(mod_00_Common.GetNastavenie("KlientAjDnesne", "0")) = 1)
    mTeraz = Now
    mPosledny = CasZNastavenia(mod_00_Common.GetNastavenie("KlientPoslednyPrijem", ""))
    Set mDicUcet = CreateObject("Scripting.Dictionary")
    Set mFso = CreateObject("Scripting.FileSystemObject")
End Sub

'===============================================================================
' Priečinky
'===============================================================================
Private Function VytvorPriecinok(ByVal strCesta As String) As Boolean
    Dim strRodic As String
    On Error GoTo Chyba
    If mFso Is Nothing Then Set mFso = CreateObject("Scripting.FileSystemObject")
    If Right$(strCesta, 1) = "\" Then strCesta = Left$(strCesta, Len(strCesta) - 1)
    If mFso.FolderExists(strCesta) Then
        VytvorPriecinok = True
        Exit Function
    End If
    strRodic = mFso.GetParentFolderName(strCesta)
    If Len(strRodic) > 0 Then
        If Not mFso.FolderExists(strRodic) Then
            If Not VytvorPriecinok(strRodic) Then Exit Function
        End If
    End If
    mFso.CreateFolder strCesta
    VytvorPriecinok = True
    Exit Function
Chyba:
    VytvorPriecinok = False
End Function

Public Function PripravPriecinky() As String
    Dim rep As String, strZaklad As String, v As Variant, strP As String
    On Error GoTo Chyba
    strZaklad = ZakladPriecinok()
    If Len(strZaklad) = 0 Then
        PripravPriecinky = "Nie je nastavený priečinok klienta (nastavenie KlientPriecinok)."
        Exit Function
    End If
    Set mFso = CreateObject("Scripting.FileSystemObject")
    If Not mFso.FolderExists(strZaklad) Then
        PripravPriecinky = "Priečinok " & strZaklad & " neexistuje. Vytvorí ho správca siete spolu s právami (pozri docs/KLIENT-ACCESS.md)."
        Exit Function
    End If
    Pis rep, "Priečinok klienta: " & strZaklad
    For Each v In Array("prijem", "konfiguracia", "spracovane", "chybne")
        strP = strZaklad & "\" & CStr(v)
        If mFso.FolderExists(strP) Then
            Pis rep, "  " & CStr(v) & ": existuje"
        ElseIf VytvorPriecinok(strP) Then
            Pis rep, "  " & CStr(v) & ": vytvorený"
        Else
            Pis rep, "  " & CStr(v) & ": NEPODARILO SA vytvoriť"
        End If
    Next v
    Pis rep, ""
    Pis rep, "Práva nastaví správca siete:"
    Pis rep, "  prijem        zamestnanci (skupina): vytvárať súbory a zapisovať údaje len pre tento priečinok, bez čítania, zmeny a mazania; HR: plný prístup"
    Pis rep, "  konfiguracia  zamestnanci: len čítanie; HR: zápis"
    Pis rep, "  spracovane, chybne  zamestnanci: bez prístupu; HR: plný prístup"
    PripravPriecinky = rep
    Exit Function
Chyba:
    PripravPriecinky = rep & "CHYBA: " & Err.Description
End Function

' Presunie súbor do priečinka (vytvorí ho); pri rovnakom názve pridá poradové číslo. Voliteľný dôvod sa uloží vedľa súboru.
Private Function PresunSubor(ByVal strZ As String, ByVal strDoPriecinka As String, ByVal strDovod As String) As Boolean
    Dim strNazov As String, strCiel As String, n As Long
    On Error GoTo Chyba
    If Right$(strDoPriecinka, 1) <> "\" Then strDoPriecinka = strDoPriecinka & "\"
    If Not VytvorPriecinok(strDoPriecinka) Then Exit Function
    strNazov = Mid$(strZ, InStrRev(strZ, "\") + 1)
    strCiel = strDoPriecinka & strNazov
    Do While mFso.FileExists(strCiel)
        n = n + 1
        strCiel = strDoPriecinka & Left$(strNazov, Len(strNazov) - 4) & "_" & n & ".rzn"
    Loop
    mFso.MoveFile strZ, strCiel
    If Len(strDovod) > 0 Then Call mod_00_Common.UlozUTF8Sustor(strCiel & ".dovod.txt", strDovod)
    PresunSubor = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_22_KlientRazenia.PresunSubor", "WARN", "Súbor " & strZ & " sa nepodarilo presunúť: " & Err.Description)
    PresunSubor = False
End Function

'===============================================================================
' Pomocné kontroly tvaru (zrkadlia tools/klient_protokol.py)
'===============================================================================
Private Function JeCislo(ByVal s As String) As Boolean
    Dim i As Long, c As Long
    If Len(s) = 0 Then Exit Function
    For i = 1 To Len(s)
        c = AscW(Mid$(s, i, 1))
        If c < 48 Or c > 57 Then Exit Function
    Next i
    JeCislo = True
End Function

' Písmená a číslice (ASCII) plus povolené znaky z strDalsie; dĺžka lMin až lMax.
Private Function PlatnyText(ByVal s As String, ByVal lMin As Long, ByVal lMax As Long, ByVal strDalsie As String) As Boolean
    Dim i As Long, c As Long
    If Len(s) < lMin Or Len(s) > lMax Then Exit Function
    For i = 1 To Len(s)
        c = AscW(Mid$(s, i, 1))
        If Not ((c >= 48 And c <= 57) Or (c >= 65 And c <= 90) Or (c >= 97 And c <= 122)) Then
            If InStr(1, strDalsie, Mid$(s, i, 1), vbBinaryCompare) = 0 Then Exit Function
        End If
    Next i
    PlatnyText = True
End Function

' GUID zapísaný veľkými písmenami: 8-4-4-4-12.
Private Function JeGuid(ByVal s As String) As Boolean
    Dim i As Long, c As Long
    If Len(s) <> 36 Then Exit Function
    For i = 1 To 36
        c = AscW(Mid$(s, i, 1))
        Select Case i
            Case 9, 14, 19, 24
                If c <> 45 Then Exit Function
            Case Else
                If Not ((c >= 48 And c <= 57) Or (c >= 65 And c <= 70)) Then Exit Function
        End Select
    Next i
    JeGuid = True
End Function

' Názov kľúča: malé písmená a podčiarkovník, 1 až 20 znakov.
Private Function JeKluc(ByVal s As String) As Boolean
    Dim i As Long, c As Long
    If Len(s) < 1 Or Len(s) > 20 Then Exit Function
    For i = 1 To Len(s)
        c = AscW(Mid$(s, i, 1))
        If Not ((c >= 97 And c <= 122) Or c = 95) Then Exit Function
    Next i
    JeKluc = True
End Function

' Verzia klienta: 1 až 4 skupiny po 1 až 3 číslice oddelené bodkou.
Private Function JeVerzia(ByVal s As String) As Boolean
    Dim p() As String, i As Long
    p = Split(s, ".")
    If UBound(p) < 0 Or UBound(p) > 3 Then Exit Function
    For i = 0 To UBound(p)
        If Len(p(i)) > 3 Then Exit Function
        If Not JeCislo(p(i)) Then Exit Function
    Next i
    JeVerzia = True
End Function

' RRRR-MM-DDTHH:MM:SS -> Date; platný kalendárny a časový údaj.
Private Function ParsujCasRzn(ByVal s As String, ByRef d As Date) As Boolean
    Dim y As Long, mo As Long, dd As Long, h As Long, mi As Long, se As Long, t As Date
    If Len(s) <> 19 Then Exit Function
    If Mid$(s, 5, 1) <> "-" Or Mid$(s, 8, 1) <> "-" Or Mid$(s, 14, 1) <> ":" Or Mid$(s, 17, 1) <> ":" Then Exit Function
    If StrComp(Mid$(s, 11, 1), "T", vbBinaryCompare) <> 0 Then Exit Function
    If Not (JeCislo(Mid$(s, 1, 4)) And JeCislo(Mid$(s, 6, 2)) And JeCislo(Mid$(s, 9, 2)) And JeCislo(Mid$(s, 12, 2)) And JeCislo(Mid$(s, 15, 2)) And JeCislo(Mid$(s, 18, 2))) Then Exit Function
    y = CLng(Mid$(s, 1, 4))
    mo = CLng(Mid$(s, 6, 2))
    dd = CLng(Mid$(s, 9, 2))
    h = CLng(Mid$(s, 12, 2))
    mi = CLng(Mid$(s, 15, 2))
    se = CLng(Mid$(s, 18, 2))
    If y < 1900 Or mo < 1 Or mo > 12 Or dd < 1 Or dd > 31 Or h > 23 Or mi > 59 Or se > 59 Then Exit Function
    t = DateSerial(y, mo, dd)
    If Year(t) <> y Or Month(t) <> mo Or Day(t) <> dd Then Exit Function
    d = t + TimeSerial(h, mi, se)
    ParsujCasRzn = True
End Function

'===============================================================================
' Rozbor súboru .rzn. Vráti dôvod odmietnutia ("" = v poriadku); strKod je stabilný kód chyby (VELKOST, ZNAKY, HLAVICKA, KONIEC,
' KLUC, HODNOTA, CAS, NAZOV). Pravidlá sú rovnaké ako v tools/klient_protokol.py (rozober).
'===============================================================================
Private Function RozoberObsah(ByRef b() As Byte, ByVal lN As Long, ByVal strNazov As String, ByRef r As TKlient, ByRef strKod As String) As String
    Dim lStart As Long, i As Long, strText As String, riadky() As String, nR As Long, dic As Object
    Dim strKluc As String, strHodn As String, p As Long, v As Variant, dCas As Date, dUtc As Date, lRozdiel As Long

    strKod = ""
    If lN > MAX_BAJTOV Then
        strKod = "VELKOST"
        RozoberObsah = "súbor má " & lN & " bajtov (najviac " & MAX_BAJTOV & ")"
        Exit Function
    End If
    If lN >= 3 Then
        If b(0) = &HEF And b(1) = &HBB And b(2) = &HBF Then lStart = 3
    End If
    If lN - lStart <= 0 Then
        strKod = "HLAVICKA"
        RozoberObsah = "prvý riadok musí byť " & HLAVICKA_RZN
        Exit Function
    End If
    For i = lStart To lN - 1
        If b(i) > 127 Then
            strKod = "ZNAKY"
            RozoberObsah = "súbor obsahuje znaky mimo ASCII"
            Exit Function
        End If
        If b(i) < 32 And b(i) <> 10 And b(i) <> 13 Then
            strKod = "ZNAKY"
            RozoberObsah = "súbor obsahuje riadiace znaky"
            Exit Function
        End If
    Next i
    strText = StrConv(b, vbUnicode)
    If lStart > 0 Then strText = Mid$(strText, lStart + 1)
    strText = Replace(strText, vbCr & vbLf, vbLf)
    strText = Replace(strText, vbLf & vbCr, vbLf)
    If InStr(1, strText, vbCr, vbBinaryCompare) > 0 Then
        strKod = "ZNAKY"
        RozoberObsah = "samotný znak CR v súbore"
        Exit Function
    End If
    riadky = Split(strText, vbLf)
    nR = UBound(riadky) + 1
    Do While nR > 0
        If Len(riadky(nR - 1)) > 0 Then Exit Do
        nR = nR - 1
    Loop
    If nR = 0 Then
        strKod = "HLAVICKA"
        RozoberObsah = "prvý riadok musí byť " & HLAVICKA_RZN
        Exit Function
    End If
    If StrComp(riadky(0), HLAVICKA_RZN, vbBinaryCompare) <> 0 Then
        strKod = "HLAVICKA"
        RozoberObsah = "prvý riadok musí byť " & HLAVICKA_RZN
        Exit Function
    End If
    If StrComp(riadky(nR - 1), KONIEC_RZN, vbBinaryCompare) <> 0 Then
        strKod = "KONIEC"
        RozoberObsah = "súbor nekončí riadkom " & KONIEC_RZN & " (nedopísaný alebo poškodený)"
        Exit Function
    End If
    For i = 1 To nR - 2
        If StrComp(riadky(i), KONIEC_RZN, vbBinaryCompare) = 0 Then
            strKod = "KONIEC"
            RozoberObsah = "riadok " & KONIEC_RZN & " sa nachádza pred koncom súboru"
            Exit Function
        End If
    Next i

    Set dic = CreateObject("Scripting.Dictionary")
    For i = 1 To nR - 2
        p = InStr(1, riadky(i), "=", vbBinaryCompare)
        If p = 0 Then
            strKod = "KLUC"
            RozoberObsah = "riadok " & (i + 1) & " nemá tvar kluc=hodnota"
            Exit Function
        End If
        strKluc = Left$(riadky(i), p - 1)
        strHodn = Mid$(riadky(i), p + 1)
        If Not JeKluc(strKluc) Then
            strKod = "KLUC"
            RozoberObsah = "riadok " & (i + 1) & ": neplatný názov kľúča"
            Exit Function
        End If
        If dic.Exists(strKluc) Then
            strKod = "KLUC"
            RozoberObsah = "kľúč " & strKluc & " je v súbore viackrát"
            Exit Function
        End If
        dic.Add strKluc, strHodn
    Next i
    For Each v In Array("id", "oc", "login", "pc", "kod", "smer", "cas", "utc", "odlozene", "klient")
        If Not dic.Exists(CStr(v)) Then
            strKod = "KLUC"
            RozoberObsah = "chýba povinný kľúč " & CStr(v)
            Exit Function
        End If
    Next v

    strKod = "HODNOTA"
    If Not JeGuid(CStr(dic("id"))) Then RozoberObsah = "id nie je GUID zapísaný veľkými písmenami": Exit Function
    If Not PlatnyText(CStr(dic("oc")), 1, 20, "") Then RozoberObsah = "oc má byť 1 až 20 písmen alebo číslic": Exit Function
    If Not PlatnyText(CStr(dic("login")), 1, 64, "._-") Then RozoberObsah = "login má neplatné znaky alebo dĺžku": Exit Function
    If Not PlatnyText(CStr(dic("pc")), 1, 63, "._-") Then RozoberObsah = "pc má neplatné znaky alebo dĺžku": Exit Function
    If Not mod_19_TerminalImport.JeTvarKodu(CStr(dic("kod"))) Then RozoberObsah = "kód má byť 1 až 20 veľkých písmen, číslic alebo podčiarkovníkov a začínať písmenom": Exit Function
    If StrComp(CStr(dic("smer")), "IN", vbBinaryCompare) <> 0 And StrComp(CStr(dic("smer")), "OUT", vbBinaryCompare) <> 0 Then RozoberObsah = "smer musí byť IN alebo OUT": Exit Function
    If StrComp(CStr(dic("odlozene")), "0", vbBinaryCompare) <> 0 And StrComp(CStr(dic("odlozene")), "1", vbBinaryCompare) <> 0 Then RozoberObsah = "odlozene musí byť 0 alebo 1": Exit Function
    If Not JeVerzia(CStr(dic("klient"))) Then RozoberObsah = "klient má neplatnú verziu": Exit Function
    strKod = "CAS"
    If Not ParsujCasRzn(CStr(dic("cas")), dCas) Then RozoberObsah = "cas nemá platný tvar RRRR-MM-DDTHH:MM:SS: '" & CStr(dic("cas")) & "'": Exit Function
    If Not ParsujCasRzn(CStr(dic("utc")), dUtc) Then RozoberObsah = "utc nemá platný tvar RRRR-MM-DDTHH:MM:SS: '" & CStr(dic("utc")) & "'": Exit Function
    lRozdiel = CLng(DateDiff("s", dUtc, dCas))
    If lRozdiel <> 3600 And lRozdiel <> 7200 Then RozoberObsah = "rozdiel cas - utc je " & lRozdiel & " s (v Bratislave je 3600 alebo 7200)": Exit Function

    ' názov súboru: RRRRMMDD-HHMMSS_<ID>.rzn
    strKod = "NAZOV"
    If Len(strNazov) <> 56 Then RozoberObsah = "názov súboru nemá tvar RRRRMMDD-HHMMSS_<ID>.rzn": Exit Function
    If Not (JeCislo(Left$(strNazov, 8)) And Mid$(strNazov, 9, 1) = "-" And JeCislo(Mid$(strNazov, 10, 6)) And Mid$(strNazov, 16, 1) = "_" And StrComp(Right$(strNazov, 4), ".rzn", vbBinaryCompare) = 0) Then
        RozoberObsah = "názov súboru nemá tvar RRRRMMDD-HHMMSS_<ID>.rzn"
        Exit Function
    End If
    If StrComp(Mid$(strNazov, 17, 36), CStr(dic("id")), vbBinaryCompare) <> 0 Then RozoberObsah = "ID v názve súboru sa nezhoduje s id v súbore": Exit Function
    If Left$(strNazov, 8) & Mid$(strNazov, 10, 6) <> Format$(dCas, "yyyymmddhhnnss") Then RozoberObsah = "čas v názve súboru sa nezhoduje s cas v súbore": Exit Function

    strKod = ""
    r.ExterneID = CStr(dic("id"))
    r.Osc = CStr(dic("oc"))
    r.LoginWin = CStr(dic("login"))
    r.Pocitac = CStr(dic("pc"))
    r.Kod = CStr(dic("kod"))
    r.Smer = CStr(dic("smer"))
    r.Lokalny = dCas
    r.CasUtc = CStr(dic("utc"))
    r.Odlozene = (CStr(dic("odlozene")) = "1")
    r.Obsah = Join(riadky, vbLf)
End Function

'===============================================================================
' Súbor, vlastník, čas
'===============================================================================
' Počet bajtov súboru; väčší než MAX_BAJTOV sa nečíta. -1 = súbor sa nepodarilo prečítať (používa ho iný proces).
Private Function CitajSubor(ByVal strCesta As String, ByRef b() As Byte) As Long
    Dim f As Integer, n As Long
    On Error GoTo Chyba
    n = FileLen(strCesta)
    If n > MAX_BAJTOV Then
        CitajSubor = n
        Exit Function
    End If
    If n > 0 Then
        f = FreeFile
        Open strCesta For Binary Access Read Shared As #f
        ReDim b(0 To n - 1)
        Get #f, 1, b
        Close #f
    End If
    CitajSubor = n
    Exit Function
Chyba:
    On Error Resume Next
    If f > 0 Then Close #f
    CitajSubor = -1
End Function

Private Function VekSuboruSek(ByVal strCesta As String) As Long
    On Error GoTo Chyba
    VekSuboruSek = CLng(DateDiff("s", FileDateTime(strCesta), mTeraz))
    Exit Function
Chyba:
    VekSuboruSek = 999999
End Function

' Čas vytvorenia súboru na serveri (0 = nezistený).
Private Function DatumVytvorenia(ByVal strCesta As String) As Date
    On Error GoTo Chyba
    DatumVytvorenia = mFso.GetFile(strCesta).DateCreated
    Exit Function
Chyba:
    DatumVytvorenia = 0
End Function

Private Sub OtvorPriecinokShell(ByVal strPriecinok As String)
    Dim sh As Object
    Set mFolderObj = Nothing
    If Right$(strPriecinok, 1) = "\" Then strPriecinok = Left$(strPriecinok, Len(strPriecinok) - 1)
    On Error Resume Next
    Set sh = CreateObject("Shell.Application")
    Set mFolderObj = sh.Namespace(CVar(strPriecinok))
    Err.Clear
End Sub

' Vlastník súboru ako ho ukazuje Windows (stĺpec "Vlastník" v Prieskumníkovi, funguje aj pre sieťové cesty). "" = nezistený.
Private Function VlastnikSuboru(ByVal strNazov As String) As String
    Dim it As Object
    On Error GoTo Chyba
    If mFolderObj Is Nothing Then Exit Function
    Set it = mFolderObj.ParseName(strNazov)
    If it Is Nothing Then Exit Function
    VlastnikSuboru = Trim$(CStr(mFolderObj.GetDetailsOf(it, 10)))
    Exit Function
Chyba:
    VlastnikSuboru = ""
End Function

Public Function UkazVlastnika(ByVal strCesta As String) As String
    Dim p As Long, strAdr As String
    p = InStrRev(strCesta, "\")
    If p = 0 Then
        UkazVlastnika = "Zadajte úplnú cestu k súboru."
        Exit Function
    End If
    strAdr = Left$(strCesta, p - 1)
    Call OtvorPriecinokShell(strAdr)
    UkazVlastnika = "Vlastník: '" & VlastnikSuboru(Mid$(strCesta, p + 1)) & "'  (prihlásený účet: " & Environ$("USERNAME") & ")"
End Function

Private Function KontrolaVlastnika(ByVal strVlastnik As String, ByVal strLogin As String) As String
    Dim s As String, p As Long
    If Len(strVlastnik) = 0 Then
        KontrolaVlastnika = "vlastníka súboru sa nepodarilo zistiť"
        Exit Function
    End If
    s = strVlastnik
    If Right$(s, 1) = ")" Then s = Left$(s, Len(s) - 1)
    p = InStrRev(s, "\")
    If p > 0 Then s = Mid$(s, p + 1)
    If StrComp(s, strLogin, vbTextCompare) <> 0 Then
        KontrolaVlastnika = "súbor vytvoril iný účet (" & strVlastnik & ") než je v súbore (" & strLogin & ")"
    End If
End Function

Private Function KontrolaUctu(ByVal strLogin As String, ByVal strOsc As String) As String
    Dim k As String, strVysl As String
    k = LCase$(strLogin) & "|" & strOsc
    If mDicUcet.Exists(k) Then
        KontrolaUctu = CStr(mDicUcet(k))
        Exit Function
    End If
    If DCount("*", "Zamestnanci", "LoginAD = " & mod_00_Common.SqlText(strLogin) & " AND OsobneCislo = " & mod_00_Common.SqlText(strOsc)) > 0 Then
        strVysl = ""
    ElseIf DCount("*", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOsc)) = 0 Then
        strVysl = "osobné číslo " & strOsc & " nie je v zozname zamestnancov"
    ElseIf DCount("*", "Zamestnanci", "LoginAD = " & mod_00_Common.SqlText(strLogin)) = 0 Then
        strVysl = "účet " & strLogin & " nie je priradený žiadnemu zamestnancovi (Zamestnanci.LoginAD)"
    Else
        strVysl = "účet " & strLogin & " patrí inému osobnému číslu než " & strOsc
    End If
    mDicUcet(k) = strVysl
    KontrolaUctu = strVysl
End Function

' Čo treba doplniť, aby sa razenie dalo prevziať, alebo "". Účet, ktorý patrí niekomu inému, sa neposudzuje tu (KontrolaUctu ho odmietne).
Private Function CakaNaEvidenciu(ByVal strLogin As String, ByVal strOsc As String) As String
    Dim v As Variant
    If DCount("*", "Zamestnanci", "LoginAD = " & mod_00_Common.SqlText(strLogin)) > 0 Then Exit Function
    If DCount("*", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOsc)) = 0 Then
        CakaNaEvidenciu = strOsc & " nie je v zozname zamestnancov (karta 2, Nový zamestnanec), účet " & strLogin
        Exit Function
    End If
    v = DLookup("LoginAD", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOsc))
    If Len(Trim$(CStr(Nz(v, "")))) = 0 Then CakaNaEvidenciu = strOsc & " nemá prihlasovacie meno (karta 2, Karta zamestnanca), razil účet " & strLogin
End Function

' Zamestnanec vyradený ku dňu razenia (VyradenyOd = prvý deň, keď už nepracuje; prázdne = vyradený vždy). Vráti dôvod alebo "".
Private Function KontrolaVyradenia(ByVal strOsc As String, ByVal dCas As Date) As String
    If Not mod_00_Common.PoleExistujeDB(CurrentDb, "Zamestnanci", "Vyradeny") Then Exit Function
    If DCount("*", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOsc) & " AND " & _
              mod_15_Zamestnanci.SqlNeaktivny("", DateValue(dCas))) > 0 Then
        KontrolaVyradenia = "zamestnanec " & strOsc & " je ku dňu razenia vyradený"
    End If
End Function

' Prerušenie a smer, ktoré zodpovedajú kódu razenia Accessu (pre prehľad nanečisto), napríklad "č. 7 Z".
Private Function PopisKoduRazenia(ByVal lKod As Long) As String
    Dim rs As DAO.Recordset
    On Error GoTo Chyba
    Set rs = CurrentDb.OpenRecordset("SELECT CisloPreruseni, Smer FROM KodyRazeni WHERE KodRazenia = " & lKod & ";", dbOpenSnapshot)
    If Not rs.EOF Then PopisKoduRazenia = "č. " & CLng(Nz(rs!CisloPreruseni, 0)) & " " & CStr(Nz(rs!Smer, ""))
    rs.Close
    Exit Function
Chyba:
    PopisKoduRazenia = ""
End Function

Private Sub Neoverene(ByRef r As TKlient, ByVal strDovod As String)
    r.Overenie = "unverified"
    If Len(r.Poznamka) > 0 Then r.Poznamka = r.Poznamka & "; "
    r.Poznamka = Left$(r.Poznamka & strDovod, 255)
End Sub

'===============================================================================
' Príprava jedného súboru: rozbor a kontroly. Nastaví r.Stav (PRIJATE = kandidát na prevod, ODMIETNUTE, CAKA, NEDOKONCENE, DUPLICITA).
'===============================================================================
Private Sub PripravSubor(ByRef r As TKlient, ByVal strPrijem As String, ByVal strNazov As String)
    Dim b() As Byte, lN As Long, strKod As String, strChyba As String, dtVytv As Date, lRozdiel As Long
    r.Subor = strNazov
    r.Cesta = strPrijem & strNazov
    r.Overenie = "verified"
    r.Stav = ""

    lN = CitajSubor(r.Cesta, b)
    If lN < 0 Then
        r.Stav = "NEDOKONCENE"
        r.Poznamka = "súbor sa nepodarilo prečítať (používa ho iný proces), skúsi sa znova"
        Exit Sub
    End If
    strChyba = RozoberObsah(b, lN, strNazov, r, strKod)
    If Len(strChyba) > 0 Then
        If strKod = "KONIEC" Then
            ' nedopísaný súbor chvíľu počká (klient ho práve zapisuje)
            If VekSuboruSek(r.Cesta) < NEDOKONCENY_SEK Then
                r.Stav = "NEDOKONCENE"
                r.Poznamka = "súbor ešte nie je dopísaný, skúsi sa znova"
                Exit Sub
            End If
        End If
        r.Stav = "ODMIETNUTE"
        r.Poznamka = Left$(strKod & ": " & strChyba, 255)
        Exit Sub
    End If

    If DCount("*", "TerminalInbox", "ExterneID = " & mod_00_Common.SqlText("KL-" & r.ExterneID)) > 0 Then
        r.Stav = "DUPLICITA"
        r.Poznamka = "razenie s týmto id je už prijaté"
        Exit Sub
    End If

    strChyba = KontrolaVyradenia(r.Osc, r.Lokalny)
    If Len(strChyba) > 0 Then
        r.Stav = "ODMIETNUTE"
        r.Poznamka = Left$("VYRADENÝ: " & strChyba, 255)
        Exit Sub
    End If

    ' HR ešte nedokončila evidenciu nového zamestnanca: razenie počká v priečinku prijem, neodmietne sa
    If mUcty = "PRISNE" Then
        strChyba = CakaNaEvidenciu(r.LoginWin, r.Osc)
        If Len(strChyba) > 0 Then
            r.Stav = "CAKA"
            r.Poznamka = Left$(CAKA_NA_HR & strChyba, 255)
            Exit Sub
        End If
    End If

    If mUcty <> "VYPNUTE" Then
        strChyba = KontrolaUctu(r.LoginWin, r.Osc)
        If Len(strChyba) > 0 Then
            If mUcty = "PRISNE" Then
                r.Stav = "ODMIETNUTE"
                r.Poznamka = Left$("ÚČET: " & strChyba, 255)
                Exit Sub
            End If
            Call Neoverene(r, strChyba)
        End If
    End If

    If mVlastnik <> "VYPNUTE" Then
        r.Vlastnik = VlastnikSuboru(strNazov)
        r.VlastnikZistovany = True
        strChyba = KontrolaVlastnika(r.Vlastnik, r.LoginWin)
        If Len(strChyba) > 0 Then
            If mVlastnik = "PRISNE" Then
                r.Stav = "ODMIETNUTE"
                r.Poznamka = Left$("VLASTNÍK: " & strChyba, 255)
                Exit Sub
            End If
            Call Neoverene(r, strChyba)
        End If
    End If

    ' razenie v budúcnosti (hodiny počítača) sa neprijme
    If r.Lokalny > DateAdd("n", IIf(mMaxOdchylkaMin < 5, 5, mMaxOdchylkaMin), mTeraz) Then
        r.Stav = "ODMIETNUTE"
        r.Poznamka = "ČAS: čas razenia je v budúcnosti (hodiny počítača zamestnanca)"
        Exit Sub
    End If
    If mMaxOdchylkaMin > 0 Then
        dtVytv = DatumVytvorenia(r.Cesta)
        If dtVytv = 0 Then
            Call Neoverene(r, "čas vytvorenia súboru na serveri sa nezistil")
        Else
            lRozdiel = CLng(DateDiff("n", r.Lokalny, dtVytv))
            If Not r.Odlozene Then
                If Abs(lRozdiel) > mMaxOdchylkaMin Then Call Neoverene(r, "čas razenia sa líši od času vytvorenia súboru o " & Abs(lRozdiel) & " min")
            Else
                If lRozdiel < -mMaxOdchylkaMin Then Call Neoverene(r, "odložené razenie je novšie než súbor o " & Abs(lRozdiel) & " min")
                If lRozdiel > mMaxOdlozenieDni * 1440 Then
                    Call Neoverene(r, "odložené razenie je staré " & (lRozdiel \ 1440) & " dní")
                ElseIf lRozdiel > mMaxOdchylkaMin Then
                    ' "odložené" tvrdí len klient; skutočný čas razenia potvrdí HR pred uzávierkou
                    Call Neoverene(r, "odložené razenie, na server prišlo o " & lRozdiel & " min neskôr")
                End If
            End If
        End If
    ElseIf r.Odlozene Then
        Call Neoverene(r, "odložené razenie (kontrola času je vypnutá)")
    End If

    ' odložené razenie je neoverené už vyššie; tu ide o súbor, ktorý sa tvári ako odoslaný hneď
    If Not r.Odlozene Then
        If MalUzByt(r.Lokalny, mPosledny, IIf(mMaxOdchylkaMin < 10, 10, mMaxOdchylkaMin)) Then
            If DCount("*", "KlientRazenia", "Subor = " & mod_00_Common.SqlText(Left$(strNazov, 120))) = 0 Then
                Call Neoverene(r, "pri príjme " & Format$(mPosledny, "yyyy\-mm\-dd hh\:nn") & " súbor v priečinku nebol, hoci razenie je staršie")
            End If
        End If
    End If

    ' razenia dnešného dňa čakajú: párovanie príchodu, obeda a odchodu potrebuje celý deň
    If Not mAjDnesne Then
        If Int(r.Lokalny) >= Int(mTeraz) Then
            r.Stav = "CAKA"
            Exit Sub
        End If
    End If

    ' razenie za deň, ktorý sa už prevzal, nie je problém: celý deň sa po zápise spáruje znova (mod_19_TerminalImport.PreparujDni)
    r.Stav = "PRIJATE"
End Sub

Private Sub ZapisKlientRazenia(ByRef db As DAO.Database, ByRef r As TKlient, ByVal strStav As String)
    Dim rs As DAO.Recordset
    On Error GoTo Chyba
    Set rs = db.OpenRecordset("KlientRazenia", dbOpenDynaset, dbAppendOnly)
    rs.AddNew
    rs!PrijateKedy = Now
    rs!Subor = Left$(r.Subor, 120)
    If Len(r.ExterneID) > 0 Then rs!ExterneID = Left$(r.ExterneID, 40)
    If Len(r.Osc) > 0 Then rs!OsobneCislo = Left$(r.Osc, 20)
    If Len(r.LoginWin) > 0 Then rs!LoginWindows = Left$(r.LoginWin, 64)
    If Len(r.Pocitac) > 0 Then rs!Pocitac = Left$(r.Pocitac, 63)
    If Len(r.Kod) > 0 Then rs!Kod = Left$(r.Kod, CLng(rs.Fields("Kod").Size))
    If Len(r.Smer) > 0 Then rs!Smer = Left$(r.Smer, 3)
    If r.Lokalny > 0 Then rs!CasRazenia = r.Lokalny
    If Len(r.CasUtc) > 0 Then rs!CasUtc = Left$(r.CasUtc, 20)
    rs!Odlozene = r.Odlozene
    ' odmietnuté razenie sa do dochádzky nedostalo, overenie preň nemá zmysel (N7)
    If strStav = "PRIJATE" Then rs!Overenie = Left$(r.Overenie, 12)
    rs!Stav = Left$(strStav, 12)
    If Len(r.Poznamka) > 0 Then rs!Poznamka = Left$(r.Poznamka, 255)
    If Len(r.Vlastnik) > 0 Then rs!Vlastnik = Left$(r.Vlastnik, 100)
    rs.Update
    rs.Close
    Exit Sub
Chyba:
    Call mod_00_Common.ZapisLog("mod_22_KlientRazenia.ZapisKlientRazenia", "ERROR", Err.Description)
End Sub

'===============================================================================
' Príjem razení z klientov
'===============================================================================
Public Function PrijmiKlientskeRazenia(Optional ByVal bNanecisto As Boolean = False) As String
    On Error GoTo Chyba
    Dim rep As String, db As DAO.Database, strZaklad As String, strPrijem As String
    Dim nazvy() As String, nSub As Long, strNazov As String, i As Long, j As Long
    Dim r() As TKlient
    Dim cOs() As String, cKod() As String, cSmer() As String, cLok() As Date, cUtc() As String, cIx() As Long, kodR() As Long, chyb() As String
    Dim nC As Long, nNeov As Long, nOdm As Long, nCaka As Long, nNedok As Long, nDup As Long, nPrijato As Long, nSpracChyb As Long
    Dim lID As Long, nBezPresunu As Long, nVlastnikNezist As Long, kolko As Long, nCakaHR As Long, strCakaHR As String

    Pis rep, "Príjem razení z klientov: " & Format$(Now, "yyyy\-mm\-dd hh:nn:ss") & IIf(bNanecisto, "   [NANEČISTO - nič sa nezapíše ani nepresunie]", "")
    strZaklad = ZakladPriecinok()
    If Len(strZaklad) = 0 Then
        Pis rep, "CHYBA: nie je nastavený priečinok klienta (nastavenie KlientPriecinok)."
        PrijmiKlientskeRazenia = rep
        Exit Function
    End If
    Call NastavPredvolby
    Call NacitajNastavenia
    strPrijem = strZaklad & "\prijem\"
    If Not mFso.FolderExists(strPrijem) Then
        Pis rep, "CHYBA: priečinok " & strPrijem & " neexistuje alebo k nemu nie je prístup (PripravPriecinky ho vytvorí)."
        PrijmiKlientskeRazenia = rep
        Exit Function
    End If
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    Call mod_19_TerminalImport.ZabezpecTabulky(db)
    Call mod_12_TerminalPriprava.ZabezpecTabulky(db)

    ReDim nazvy(0 To 255)
    strNazov = Dir(strPrijem & "*.rzn")
    Do While Len(strNazov) > 0
        If nSub > UBound(nazvy) Then ReDim Preserve nazvy(0 To UBound(nazvy) + 256)
        nazvy(nSub) = strNazov
        nSub = nSub + 1
        strNazov = Dir
    Loop
    Pis rep, "Súborov .rzn v priečinku prijem: " & nSub
    Pis rep, "Nastavenia: kontrola účtu " & mUcty & ", vlastník súboru " & mVlastnik & ", odchýlka času " & IIf(mMaxOdchylkaMin = 0, "nekontroluje sa", mMaxOdchylkaMin & " min") & ", dnešné razenia " & IIf(mAjDnesne, "sa preberú", "čakajú")
    If nSub = 0 Then
        If Not bNanecisto Then Call ZapisCasPrijmu
        PrijmiKlientskeRazenia = rep
        Exit Function
    End If

    If mVlastnik <> "VYPNUTE" Then Call OtvorPriecinokShell(strPrijem)
    ReDim r(0 To nSub - 1)
    For i = 0 To nSub - 1
        Call PripravSubor(r(i), strPrijem, nazvy(i))
        If i Mod 100 = 99 Then DoEvents
    Next i

    ' prevod na prerušenia a kódy razenia (párovanie za deň, ako pri termináli)
    ReDim cOs(0 To nSub - 1)
    ReDim cKod(0 To nSub - 1)
    ReDim cSmer(0 To nSub - 1)
    ReDim cLok(0 To nSub - 1)
    ReDim cUtc(0 To nSub - 1)
    ReDim cIx(0 To nSub - 1)
    For i = 0 To nSub - 1
        If r(i).Stav = "PRIJATE" Then
            cOs(nC) = r(i).Osc
            cKod(nC) = r(i).Kod
            cSmer(nC) = r(i).Smer
            cLok(nC) = r(i).Lokalny
            cUtc(nC) = r(i).CasUtc
            cIx(nC) = i
            nC = nC + 1
        End If
    Next i
    If nC > 0 Then
        ReDim kodR(0 To nC - 1)
        ReDim chyb(0 To nC - 1)
        Call mod_19_TerminalImport.PrevedRazeniaKlienta(cOs, cKod, cSmer, cLok, cUtc, nC, kodR, chyb)
        For j = 0 To nC - 1
            If Len(chyb(j)) > 0 Then
                r(cIx(j)).Stav = "ODMIETNUTE"
                r(cIx(j)).Poznamka = Left$("PÁROVANIE: " & chyb(j), 255)
            Else
                r(cIx(j)).KodRazenia = kodR(j)
            End If
        Next j
    End If

    ' zápis (alebo len prehľad nanečisto)
    For i = 0 To nSub - 1
        Select Case r(i).Stav
            Case "PRIJATE"
                If bNanecisto Then
                    nPrijato = nPrijato + 1
                    If r(i).Overenie = "unverified" Then nNeov = nNeov + 1
                Else
                    lID = mod_12_TerminalPriprava.PrijmiRazenie("KL-" & r(i).ExterneID, r(i).Osc, r(i).Lokalny, r(i).KodRazenia, _
                                                               Left$("klient " & r(i).Pocitac, 30), r(i).Obsah, r(i).Overenie, r(i).Pocitac)
                    If lID < 0 Then
                        r(i).Stav = "CHYBA"
                        r(i).Poznamka = "razenie sa nepodarilo uložiť do fronty (pozri protokol), súbor ostal v priečinku prijem"
                        nSpracChyb = nSpracChyb + 1
                    Else
                        nPrijato = nPrijato + 1
                        If r(i).Overenie = "unverified" Then nNeov = nNeov + 1
                        Call ZapisKlientRazenia(db, r(i), "PRIJATE")
                        db.Execute "DELETE FROM KlientRazenia WHERE Stav = 'CAKA' AND Subor = " & mod_00_Common.SqlText(Left$(r(i).Subor, 120)) & ";"
                        If Not PresunSubor(r(i).Cesta, strZaklad & "\spracovane\" & Format$(r(i).Lokalny, "yyyy\-mm"), "") Then nBezPresunu = nBezPresunu + 1
                    End If
                End If
            Case "ODMIETNUTE"
                nOdm = nOdm + 1
                If Not bNanecisto Then
                    Call ZapisKlientRazenia(db, r(i), "ODMIETNUTE")
                    If Not PresunSubor(r(i).Cesta, strZaklad & "\chybne", r(i).Poznamka) Then nBezPresunu = nBezPresunu + 1
                End If
            Case "DUPLICITA"
                nDup = nDup + 1
                If Not bNanecisto Then
                    If Not PresunSubor(r(i).Cesta, strZaklad & "\spracovane\duplicity", "") Then nBezPresunu = nBezPresunu + 1
                End If
            Case "CAKA"
                If Left$(r(i).Poznamka, Len(CAKA_NA_HR)) = CAKA_NA_HR Then nCakaHR = nCakaHR + 1 Else nCaka = nCaka + 1
                If Not bNanecisto Then
                    If DCount("*", "KlientRazenia", "Subor = " & mod_00_Common.SqlText(Left$(r(i).Subor, 120))) = 0 Then Call ZapisKlientRazenia(db, r(i), "CAKA")
                End If
            Case "NEDOKONCENE"
                nNedok = nNedok + 1
        End Select
        If r(i).VlastnikZistovany And Len(r(i).Vlastnik) = 0 And mVlastnik <> "VYPNUTE" And (r(i).Stav = "PRIJATE" Or r(i).Stav = "ODMIETNUTE") Then nVlastnikNezist = nVlastnikNezist + 1
    Next i

    If Not bNanecisto Then Call ZapisCasPrijmu

    Pis rep, "Výsledok: prijatých " & nPrijato & " (z toho neoverených " & nNeov & "), odmietnutých " & nOdm & ", čakajú na ďalší deň " & nCaka & _
             IIf(nCakaHR > 0, ", čakajú na HR " & nCakaHR, "") & ", nedopísaných " & nNedok & ", duplicít " & nDup & IIf(nSpracChyb > 0, ", chýb zápisu " & nSpracChyb, "")
    If nCakaHR > 0 Then
        Pis rep, "ČAKAJÚ NA HR (súbory ostali v priečinku prijem, po doplnení sa prevezmú samy; overte, že účet patrí tomuto zamestnancovi):"
        For i = 0 To nSub - 1
            If r(i).Stav = "CAKA" And Left$(r(i).Poznamka, Len(CAKA_NA_HR)) = CAKA_NA_HR Then
                If InStr(1, strCakaHR, r(i).Poznamka & vbLf, vbBinaryCompare) = 0 Then
                    strCakaHR = strCakaHR & r(i).Poznamka & vbLf
                    Pis rep, "  " & Mid$(r(i).Poznamka, Len(CAKA_NA_HR) + 1)
                End If
            End If
        Next i
    End If
    If nBezPresunu > 0 Then Pis rep, "UPOZORNENIE: " & nBezPresunu & " súborov sa nepodarilo presunúť (práva na priečinky spracovane a chybne?). Pri ďalšom behu sa rozpoznajú ako duplicity."
    If nVlastnikNezist > 0 Then Pis rep, "UPOZORNENIE: vlastníka sa nepodarilo zistiť pri " & nVlastnikNezist & " súboroch (pozri UkazVlastnika). Ak sa to opakuje, nastavte KlientKontrolaVlastnika = VYPNUTE."
    If nNeov > 0 Then
        Pis rep, "NEOVERENÉ razenia (počítajú sa, HR ich potvrdí pred uzávierkou mesiaca):"
        kolko = 0
        For i = 0 To nSub - 1
            If r(i).Stav = "PRIJATE" And r(i).Overenie = "unverified" Then
                kolko = kolko + 1
                If kolko <= 20 Then Pis rep, "  " & r(i).Osc & " " & Format$(r(i).Lokalny, "yyyy\-mm\-dd hh:nn:ss") & " " & r(i).Kod & "/" & r(i).Smer & ": " & r(i).Poznamka
            End If
        Next i
        If kolko > 20 Then Pis rep, "  ... ďalších " & (kolko - 20) & " (všetky sú v tabuľke KlientRazenia, Overenie = unverified)"
    End If
    If nOdm > 0 Then
        If bNanecisto Then
            Pis rep, "ODMIETNUTÉ súbory (nanečisto ostali v priečinku prijem; naostro pôjdu do priečinka chybne s dôvodom, po oprave ich vráťte do prijem):"
        Else
            Pis rep, "ODMIETNUTÉ súbory (ostali v priečinku chybne s dôvodom; po oprave ich vráťte do prijem):"
        End If
        kolko = 0
        For i = 0 To nSub - 1
            If r(i).Stav = "ODMIETNUTE" Then
                kolko = kolko + 1
                If kolko <= 20 Then Pis rep, "  " & r(i).Subor & ": " & r(i).Poznamka
            End If
        Next i
        If kolko > 20 Then Pis rep, "  ... ďalších " & (kolko - 20)
    End If
    If bNanecisto Then
        Pis rep, "Prehľad prevodu (poradie: súbor; len zo súborov klientov, naostro sa deň spáruje aj s razeniami z terminálu a kiosku):"
        kolko = 0
        For i = 0 To nSub - 1
            If r(i).Stav = "PRIJATE" Then
                kolko = kolko + 1
                If kolko <= 60 Then
                    Pis rep, "  " & r(i).Osc & " " & Format$(r(i).Lokalny, "yyyy\-mm\-dd hh:nn:ss") & "  " & r(i).Kod & "/" & r(i).Smer & "  ->  " & PopisKoduRazenia(r(i).KodRazenia) & _
                             "  kód razenia " & r(i).KodRazenia & IIf(r(i).Overenie = "unverified", "  NEOVERENÉ", "")
                End If
            End If
        Next i
        If kolko > 60 Then Pis rep, "  ... ďalších " & (kolko - 60) & " sa nevypisuje"
        Pis rep, "Nanečisto: do databázy sa nič nezapísalo a žiadny súbor sa nepresunul."
    ElseIf nPrijato > 0 Then
        Pis rep, mod_12_TerminalPriprava.SpracujInbox()
    End If
    PrijmiKlientskeRazenia = rep
    Exit Function
Chyba:
    PrijmiKlientskeRazenia = rep & "CHYBA príjmu: " & Err.Number & " " & Err.Description
    Call mod_00_Common.ZapisLog("mod_22_KlientRazenia.PrijmiKlientskeRazenia", "ERROR", Err.Description)
End Function

' Odmietnuté súbory s razením z daného mesiaca (podľa názvu súboru), ktoré sa neprijali ani neskôr. strOC = "" vráti len súbory, pri ktorých
' sa zamestnanec nedá určiť (nečitateľný súbor alebo neznáme osobné číslo).
Public Function PocetOdmietnutych(ByRef db As DAO.Database, ByVal lRok As Long, ByVal lMes As Long, ByVal strOC As String) As Long
    Dim rs As DAO.Recordset, strKto As String
    If Not mod_00_Common.TabulkaExistujeDB(db, "KlientRazenia") Then Exit Function
    If Len(strOC) > 0 Then
        strKto = "K.OsobneCislo = " & mod_00_Common.SqlText(strOC)
    Else
        strKto = "(K.OsobneCislo Is Null OR K.OsobneCislo NOT IN (SELECT Z.OsobneCislo FROM Zamestnanci AS Z WHERE Z.OsobneCislo Is Not Null))"
    End If
    Set rs = db.OpenRecordset("SELECT COUNT(*) FROM (SELECT DISTINCT K.Subor FROM KlientRazenia AS K WHERE K.Stav = 'ODMIETNUTE' AND Left(K.Subor, 6) = '" & _
                              Format$(lRok, "0000") & Format$(lMes, "00") & "' AND " & strKto & _
                              " AND NOT EXISTS (SELECT P.ID FROM KlientRazenia AS P WHERE P.Subor = K.Subor AND P.Stav = 'PRIJATE')) AS X;", dbOpenSnapshot)
    If Not rs.EOF Then PocetOdmietnutych = CLng(Nz(rs.Fields(0).Value, 0))
    rs.Close
End Function

' Počet súborov .rzn v priečinku prijem s razením z daného mesiaca (podľa názvu súboru). 0 aj vtedy, keď klient nie je nastavený.
Public Function PocetCakajucichSuborov(ByVal lRok As Long, ByVal lMes As Long) As Long
    Dim strZaklad As String, strNazov As String
    On Error GoTo Chyba
    strZaklad = ZakladPriecinok()
    If Len(strZaklad) = 0 Then Exit Function
    strNazov = Dir(strZaklad & "\prijem\" & Format$(lRok, "0000") & Format$(lMes, "00") & "*.rzn")
    Do While Len(strNazov) > 0
        PocetCakajucichSuborov = PocetCakajucichSuborov + 1
        strNazov = Dir
    Loop
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_22_KlientRazenia.PocetCakajucichSuborov", "WARN", "Priečinok prijem nie je dostupný: " & Err.Description)
End Function

'===============================================================================
' Konfigurácia pre klienta: tlačidlá podľa číselníka prerušení (rovnaké ako v termináli) a kódy z TerminalMapaKodov.
' Súbor konfiguracia\klient_konfig.txt je text UTF-8 bez osobných údajov:
'   DOCHSKLIENT;1 / vytvorene=RRRR-MM-DDTHH:MM:SS / odchod_bez_dovodu=OBED|ODCHOD / tlacidlo=poradie;KOD;text;ikona / #END
' a riadok nadcas=KOD (kód prerušenia č. 3): po ňom klient píše "Nadčas od", nie "Prerušenie". Klient do 1.0.6 ho ignoruje.
' Príchod a odchod má klient vždy; tlačidlo prerušenia zapíše razenie KOD/OUT, jeho koniec je Príchod.
'===============================================================================
Public Function GenerujKonfiguraciuKlienta() As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, strZaklad As String, s As String, strCesta As String
    Dim dicKod As Object, c As Long, strKod As String, strText As String, strIkona As String, n As Long, nBezKodu As Long, strBezKodu As String

    strZaklad = ZakladPriecinok()
    If Len(strZaklad) = 0 Then
        GenerujKonfiguraciuKlienta = "CHYBA: nie je nastavený priečinok klienta (nastavenie KlientPriecinok)."
        Exit Function
    End If
    Set mFso = CreateObject("Scripting.FileSystemObject")
    If Not mFso.FolderExists(strZaklad) Then
        GenerujKonfiguraciuKlienta = "CHYBA: priečinok " & strZaklad & " neexistuje."
        Exit Function
    End If
    Set db = CurrentDb
    Call mod_19_TerminalImport.ZabezpecTabulky(db)
    If Not mod_00_Common.PoleExistujeDB(db, "CiselnikPreruseni", "TerminalTlacidlo") Then
        GenerujKonfiguraciuKlienta = "CHYBA: číselník prerušení nemá stĺpce tlačidiel (spustite aktualizáciu dátového modelu)."
        Exit Function
    End If

    Set dicKod = CreateObject("Scripting.Dictionary")
    Set rs = db.OpenRecordset("SELECT Kod, CisloPreruseni FROM TerminalMapaKodov ORDER BY Kod;", dbOpenSnapshot)
    Do While Not rs.EOF
        c = CLng(Nz(rs!CisloPreruseni, 0))
        If Not dicKod.Exists(c) Then dicKod.Add c, UCase$(Trim$(CStr(Nz(rs!Kod, ""))))
        rs.MoveNext
    Loop
    rs.Close

    s = "DOCHSKLIENT;1" & vbCrLf
    s = s & "vytvorene=" & Format$(Now, "yyyy\-mm\-dd\Thh:nn:ss") & vbCrLf
    s = s & "odchod_bez_dovodu=" & IIf(UCase$(mod_00_Common.GetNastavenie("TerminalOdchodBezDovodu", "OBED")) = "ODCHOD", "ODCHOD", "OBED") & vbCrLf
    If dicKod.Exists(CISLO_NADCASU) Then
        strKod = CStr(dicKod(CISLO_NADCASU))
        If mod_19_TerminalImport.JeTvarKodu(strKod) And strKod <> "WORK" Then s = s & "nadcas=" & strKod & vbCrLf
    End If
    Set rs = db.OpenRecordset("SELECT Cislo, Nazov, TerminalText, TerminalPoradie, TerminalIkona FROM CiselnikPreruseni WHERE TerminalTlacidlo = True AND Cislo <> 1 " & _
                              "ORDER BY TerminalPoradie, Cislo;", dbOpenSnapshot)
    Do While Not rs.EOF
        c = CLng(Nz(rs!Cislo, 0))
        strKod = ""
        If dicKod.Exists(c) Then strKod = CStr(dicKod(c))
        If mod_19_TerminalImport.JeTvarKodu(strKod) And strKod <> "WORK" Then
            strText = Replace(mod_10_Konfiguracia.TextTlacidla(CStr(Nz(rs!TerminalText, "")), CStr(Nz(rs!Nazov, ""))), ";", ",")
            strText = Left$(strText, 24)
            strIkona = LCase$(Trim$(CStr(Nz(rs!TerminalIkona, ""))))
            n = n + 1
            s = s & "tlacidlo=" & n & ";" & strKod & ";" & strText & ";" & strIkona & vbCrLf
        Else
            nBezKodu = nBezKodu + 1
            strBezKodu = strBezKodu & c & " "
        End If
        rs.MoveNext
    Loop
    rs.Close
    s = s & KONIEC_RZN & vbCrLf

    strCesta = strZaklad & "\konfiguracia"
    If Not VytvorPriecinok(strCesta) Then
        GenerujKonfiguraciuKlienta = "CHYBA: priečinok " & strCesta & " sa nepodarilo vytvoriť."
        Exit Function
    End If
    Call mod_00_Common.UlozUTF8Sustor(strCesta & "\klient_konfig.txt", s)
    GenerujKonfiguraciuKlienta = "Konfigurácia klienta uložená: " & strCesta & "\klient_konfig.txt (tlačidiel prerušení: " & n & ")." & _
        IIf(nBezKodu > 0, vbCrLf & "UPOZORNENIE: prerušenia " & Trim$(strBezKodu) & " majú tlačidlo, ale nemajú platný kód v TerminalMapaKodov, v klientovi nebudú.", "")
    Exit Function
Chyba:
    GenerujKonfiguraciuKlienta = "CHYBA konfigurácie klienta: " & Err.Number & " " & Err.Description
    Call mod_00_Common.ZapisLog("mod_22_KlientRazenia.GenerujKonfiguraciuKlienta", "ERROR", Err.Description)
End Function
