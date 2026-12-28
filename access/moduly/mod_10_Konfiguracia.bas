Attribute VB_Name = "mod_10_Konfiguracia"
'@Verzia 1.5.1
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_10_Konfiguracia
' POPIS: Minimálna predvolená konfigurácia systému pre inštalácie BEZ importu z Ordata:
'        číselník prerušení + kódy razení (terminál), pravidlá anomálií, parametre výpočtu,
'        štátne sviatky SR (vrátane pohyblivých veľkonočných) a základné nastavenia.
'        Inicializácia je BEZPEČNÁ (idempotentná): dopĺňa len chýbajúce záznamy, nič neprepisuje.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - InicializujPredvolenuKonfiguraciu(bTicho)  : Dopln všetko, čo chýba; vráti počet pridaných záznamov.
' - InicializujPracovneNastavenia(sprava)     : Predvolený pracovný fond, šablóna bez kontroly, kalendár a priradenie zamestnancom (iba z tlačidla, nie z inštalátora).
' - ZabezpecStlpceKonfiguracie(db)             : Doplní nové stĺpce (AutoKoniecDoKoncaSmeny, Sviatky.Rok, VolnyDen, PriplatokSviatok).
' - PridajSviatkyRokov(db, rokOd, rokDo)       : Pohyblivé sviatky (Veľká noc) na zvolené roky.
' - VelkaNoc(rok)                              : Dátum Veľkonočnej nedele.
' - NastavParameterPravidla(kod, kluc, hodn)   : Zmení jeden kľúč v texte Parametre pravidla.
' - UlozParametreVypoctu(...)                  : Uloží okno práce, obed a limit celodennej prekážky.
' - UlozPravidlaVypoctu(...)                  : Uloží razený obed, odchod bez dôvodu, zaokrúhlenie a doplnenie opráv (kontrakt 1.4.0).
' - PredvolbaPravidielVypoctu(nazov)          : Hodnoty hotovej predvoľby (DNES / ODPORUCANE) na vyplnenie polí karty 5.
' - PravidlaVypoctuSucasne()                  : Súčasne uložené pravidlá výpočtu (na vyplnenie polí karty 5).
' - StavKonfiguracie()                        : Textový prehľad stavu konfigurácie.
' - ZoznamPreruseniSQL()                       : SQL pre zoznam prerušení v UI.
' - UlozPrerusenie / ZmazPrerusenie            : Úprava jedného prerušenia a jeho kódov razení.
' - UlozPriznakyPrerusenia(...)               : Tlačidlo terminálu a príznaky prerušenia (kontrakt 1.3.0 a 1.4.0), s kontrolou a kódom terminála.
' - ChybaPriznakov(...) / ChybaTlacidiel(db)   : Kontrola príznakov jedného prerušenia a všetkých tlačidiel naraz (volá ju aj export).
' - PlatnaIkona(ikona) / TextTlacidla(...)     : Zatvorený zoznam ikon a text tlačidla (vlastný text, inak názov prerušenia).
' - UplatniPredvolenyTlacidla(sprava)          : Predvolené tlačidlá a príznaky prerušení (jednorazovo, len prerušenia, ktoré správca nikdy nenastavil).
' - PoslednaSpravaTlacidiel()                  : Text o tom, čo posledné uplatnenie predvolieb nastavilo (pre okno INICIALIZOVAŤ).
'===============================================================================

Public Const MAX_TLACIDIEL As Long = 12
Public Const MAX_TEXT_TLACIDLA As Long = 24

' Kľúč v NastaveniaSystemu: predvolené tlačidlá sa už uplatnili (po prvom uplatnení sa na existujúce prerušenia nevracajú).
Private Const KLUC_PREDVOLBA_TLACIDIEL As String = "PredvolbaTlacidielPouzita"

' Čísla prerušení, ktoré práve vytvorila inicializácia (v tvare |2||16|); nové prerušenie dostane predvoľbu vždy.
Private mNoveCisla As String
Private mSpravaTlacidiel As String

' Predvolené prerušenia: Cislo|Nazov|Skratka|Predvolba|KodZ|TextZ|KodK|TextK|AutoKoniec(1/0)
Private Function PredvolenePreruseniaDef() As Variant
    PredvolenePreruseniaDef = Array( _
        "1|Pracovná doba|Prac.dob||100|Príchod|101|Odchod|0", _
        "2|Návšteva lekára|LEK|lekár|102|Lekár - odchod|103|Lekár - príchod|0", _
        "3|Nadčas|Nadčas|Nadčas|104|Nadčas-odch|105|Nadčas-prích|0", _
        "4|Služobné vzdialenie|SLVZ|Sl.vzdialenie|106|Sl.vzdial-odchod|107|Sl.vzdia-príchod|1", _
        "5|Krátkodobá dovolenka|KDOV|Krátkodobá DOV|114|Krát.DOV-odchod|115|Krát.DOV-príchod|0", _
        "7|Obed|OBED|Obed|110|Obed-odchod|111|Obed-príchod|0", _
        "8|Dovolenka|DOVOL|Dovolenka|116|Dovolenka-odch.|117|Dovolenka-prích.|1", _
        "10|Pošta - Banka|POBA|Pošta-Banka|118|Pošta,ban-odchod|119|Pošta,ban-prích.|0", _
        "11|Nemoc|NEMOC|Nemoc|120|Nemoc-odchod|121|Nemoc-príchod|1", _
        "12|Služobná cesta|SLCE|Služobná cesta|122|Služ.cest-odchod|123|Služ.cest-prích.|1", _
        "13|Ostatné osobné prekážky|OOP|Ost.os.prekážky|124|Ost.os.prek.-od.|125|Ost.os.prek.-pr.|1", _
        "14|Náhradné voľno|NV|Náhradné voľno|126|NV-začiatok|127|NV-koniec|1", _
        "15|Ošetrenie pracovníka|P|Ošetrenie prac.|128|Ošetr.pr.-odchod|129|Ošetr.pr.-prícho|1", _
        "16|Ošetrenie člena rodiny|OČR|Ošetrenie ČR|130|Ošetr. ČR-odchod|131|Ošetr.ČR-príchod|1", _
        "17|Prekážky §142 ods. 3|§142ods3|Prekážky|132|Prekážky-zač.|133|Prekážky-kon.|1")
End Function

' Predvolené tlačidlá a príznaky pre terminál (zatiaľ podľa doterajších tlačidiel terminálu; neskôr podľa dotazníka):
' Cislo|Tlacidlo(1/0)|Text|Poradie|Ikona|Ziadost(1/0)|Schvalenie(1/0)|CelyDen(1/0)|Nezapocitat(1/0)|KodTerminala
' Dovolenka a nemoc nemajú tlačidlo: zadávajú sa na celý deň. Dovolenku schvaľuje vedúci, nemoc platí hneď a vedúci ju berie na vedomie. "Nezapočítať" sa nenastavuje
' (je to rozhodnutie o výpočte, nie predvoľba).
Private Function PredvolenePriznakyDef() As Variant
    PredvolenePriznakyDef = Array( _
        "2|1|Lekár|1|doctor|0|0|0|0|DOCTOR", _
        "16|1|Sprievod|2|family|0|0|0|0|FAMILY", _
        "12|1|Služobná cesta|3|trip|1|0|0|0|TRIP", _
        "13|1|Súkromné|4|private|0|0|0|0|PRIV", _
        "4|1|Služobné vzdialenie|5|errand|0|0|0|0|ERRAND", _
        "8|0||0||1|1|1|0|", _
        "11|0||0||1|0|1|0|")
End Function

' Pevné štátne sviatky SR: Den|Mesiac|Nazov. Či je deň v danom roku voľný a s príplatkom, určuje mod_23_Sviatky.
Private Function PevneSviatkyDef() As Variant
    PevneSviatkyDef = Array( _
        "1|1|Deň vzniku Slovenskej republiky", "6|1|Zjavenie Pána (Traja králi)", "1|5|Sviatok práce", _
        "8|5|Deň víťazstva nad fašizmom", "5|7|Sviatok sv. Cyrila a Metoda", "29|8|Výročie SNP", _
        "1|9|Deň Ústavy Slovenskej republiky", "15|9|Sedembolestná Panna Mária", "1|11|Sviatok všetkých svätých", _
        "17|11|Deň boja za slobodu a demokraciu", "24|12|Štedrý deň", "25|12|Prvý sviatok vianočný", "26|12|Druhý sviatok vianočný")
End Function

'-------------------------------------------------------------------------------
' Dátum Veľkonočnej nedele (Anonymný gregoriánsky algoritmus).
'-------------------------------------------------------------------------------
Public Function VelkaNoc(ByVal iRok As Integer) As Date
    Dim a As Long, b As Long, c As Long, d As Long, e As Long, f As Long, g As Long
    Dim h As Long, i As Long, k As Long, l As Long, m As Long, mes As Long, den As Long
    a = iRok Mod 19
    b = iRok \ 100
    c = iRok Mod 100
    d = b \ 4
    e = b Mod 4
    f = (b + 8) \ 25
    g = (b - f + 1) \ 3
    h = (19 * a + b - d - g + 15) Mod 30
    i = c \ 4
    k = c Mod 4
    l = (32 + 2 * e + 2 * i - h - k) Mod 7
    m = (a + 11 * h + 22 * l) \ 451
    mes = (h + l - 7 * m + 114) \ 31
    den = ((h + l - 7 * m + 114) Mod 31) + 1
    VelkaNoc = DateSerial(iRok, mes, den)
End Function

Private Sub PridajStlpec(ByRef db As DAO.Database, ByVal strTab As String, ByVal strPole As String, ByVal strTyp As String)
    On Error Resume Next
    If Not mod_00_Common.TabulkaExistujeDB(db, strTab) Then Exit Sub
    If Not mod_00_Common.PoleExistujeDB(db, strTab, strPole) Then db.Execute "ALTER TABLE " & strTab & " ADD COLUMN " & strPole & " " & strTyp, dbFailOnError
End Sub

'-------------------------------------------------------------------------------
' Doplní nové stĺpce do existujúcich tabuliek (staršie databázy).
'-------------------------------------------------------------------------------
Public Sub ZabezpecStlpceKonfiguracie(ByRef db As DAO.Database)
    Call PridajStlpec(db, "CiselnikPreruseni", "AutoKoniecDoKoncaSmeny", "YESNO")
    Call PridajStlpec(db, "CiselnikPreruseni", "ZapocitavatDoPrace", "YESNO")
    ' tlačidlo terminálu a príznaky prerušenia (kontrakt 1.3.0 a 1.4.0); prázdne = doterajšie správanie
    Call PridajStlpec(db, "CiselnikPreruseni", "TerminalTlacidlo", "YESNO")
    Call PridajStlpec(db, "CiselnikPreruseni", "TerminalText", "TEXT(24)")
    Call PridajStlpec(db, "CiselnikPreruseni", "TerminalPoradie", "LONG")
    Call PridajStlpec(db, "CiselnikPreruseni", "TerminalIkona", "TEXT(20)")
    Call PridajStlpec(db, "CiselnikPreruseni", "TerminalZiadost", "YESNO")
    Call PridajStlpec(db, "CiselnikPreruseni", "VyzadujeSchvalenie", "YESNO")
    Call PridajStlpec(db, "CiselnikPreruseni", "LenCelyDen", "YESNO")
    Call PridajStlpec(db, "CiselnikPreruseni", "NezapocitavatInterval", "YESNO")
    ' vlastnosti výpočtu prerušenia (kontrakt 1.5.0); prázdne = spoločná hranica celého dňa z nastavení a bez pripočítania k základu obeda
    Call PridajStlpec(db, "CiselnikPreruseni", "PrahCelyDenMin", "LONG")
    Call PridajStlpec(db, "CiselnikPreruseni", "DoZakladuObeda", "YESNO")
    Call PridajStlpec(db, "Sviatky", "Rok", "LONG")
    ' prázdne = podľa zákona pre daný rok, 0 = nie, 1 = áno (určila HR), pozri mod_23_Sviatky
    Call PridajStlpec(db, "Sviatky", "VolnyDen", "LONG")
    Call PridajStlpec(db, "Sviatky", "PriplatokSviatok", "LONG")
End Sub

Private Function NajdiPrvok(ByVal strZoznam As String, ByVal lPoz As Long) As String
    Dim a() As String
    a = Split(strZoznam, "|")
    If lPoz <= UBound(a) Then NajdiPrvok = a(lPoz)
End Function

'-------------------------------------------------------------------------------
' Dopln chýbajúce prerušenia, kódy razení a typy udalostí.
'-------------------------------------------------------------------------------
Private Function DoplnPreruseniaAKody(ByRef db As DAO.Database) As Long
    Dim v As Variant, a() As String, rs As DAO.Recordset, n As Long, lCislo As Long, bNove As Boolean
    mNoveCisla = ""
    For Each v In PredvolenePreruseniaDef()
        a = Split(CStr(v), "|")
        lCislo = CLng(a(0))

        Set rs = db.OpenRecordset("SELECT * FROM CiselnikPreruseni WHERE Cislo = " & lCislo & ";", dbOpenDynaset)
        If rs.EOF Then
            rs.AddNew
            rs!Cislo = lCislo
            rs!Nazov = a(1)
            rs!NazovSkratka = a(2)
            If Len(a(3)) > 0 Then rs!TextPredvolba = a(3)
            rs!KodZaciatok = CLng(a(4))
            rs!TextZaciatok = a(5)
            rs!FunkciaZaciatok = IIf(lCislo = 1, 2, 1)
            rs!KodKoniec = CLng(a(6))
            rs!TextKoniec = a(7)
            rs!FunkciaKoniec = IIf(lCislo = 1, 3, 1)
            rs!TypVypoctu = "STANDARD"
            rs!ZapocitavatDoFondu = False
            rs!AutoDopocet = False
            rs!AutoKoniecDoKoncaSmeny = (a(8) = "1")
            rs.Update
            n = n + 1
            mNoveCisla = mNoveCisla & "|" & lCislo & "|"
        End If
        rs.Close

        n = n + DoplnKodRazenia(db, CLng(a(4)), lCislo, "Z", a(5), a(1))
        n = n + DoplnKodRazenia(db, CLng(a(6)), lCislo, "K", a(7), a(1))
    Next v
    DoplnPreruseniaAKody = n
End Function

Private Function DoplnKodRazenia(ByRef db As DAO.Database, ByVal lKod As Long, ByVal lCislo As Long, ByVal strSmer As String, _
                                 ByVal strText As String, ByVal strNazov As String) As Long
    Dim rs As DAO.Recordset
    Set rs = db.OpenRecordset("SELECT * FROM KodyRazeni WHERE KodRazenia = " & lKod & ";", dbOpenDynaset)
    If rs.EOF Then
        rs.AddNew
        rs!KodRazenia = lKod
        rs!CisloPreruseni = lCislo
        rs!Smer = strSmer
        rs!TextRazenia = Left$(strText, 50)
        rs.Update
        DoplnKodRazenia = 1
    End If
    rs.Close
    If mod_00_Common.TabulkaExistujeDB(db, "TypyUdalosti") Then
        Set rs = db.OpenRecordset("SELECT * FROM TypyUdalosti WHERE Kod = " & lKod & ";", dbOpenDynaset)
        If rs.EOF Then
            rs.AddNew
            rs!Kod = lKod
            rs!Nazov = Left$(strText, 100)
            rs!Typ = strSmer
            rs!Kategoria = Left$(strNazov, 50)
            rs!ZapocitatDoPrace = (lCislo = 1)
            rs.Update
        End If
        rs.Close
    End If
End Function

'-------------------------------------------------------------------------------
' Predvolené nastavenia systému (iba chýbajúce kľúče).
'-------------------------------------------------------------------------------
Private Function DoplnNastavenia() As Long
    Dim v As Variant, a() As String, n As Long
    For Each v In Array( _
        "OknoPraceOd|06:00|Začiatok okna, v ktorom sa počíta odpracovaný čas (HH:MM)", _
        "OknoPraceDo|17:00|Koniec okna, v ktorom sa počíta odpracovaný čas (HH:MM)", _
        "CelodennaPrekazkaMin|360|Prekážka dlhšia ako tento počet minút sa počíta ako celý denný fond", _
        "AutoOpravaRezim|1|Automatické opravy: 0=vypnuté, 1=isté automaticky + odhady na schválenie, 2=všetko automaticky", _
        "ObedZaznamenanyRezim|0|Razený obed: 0=skutočný čas, 1=najmenej ObedZaznamenanyMin, 2=vždy presne ObedZaznamenanyMin", _
        "ObedZaznamenanyMin|30|Minúty razeného obeda pre režim 1 a 2", _
        "ZaokruhleniePrichodMin|0|Zaokrúhlenie prvého príchodu dňa na násobok týchto minút (0=bez)", _
        "ZaokruhlenieOdchodMin|0|Zaokrúhlenie posledného odchodu dňa na násobok týchto minút (0=bez)", _
        "ZaokruhlenieSmer|0|Smer zaokrúhlenia: 0=príchod nahor a odchod nadol, 1=oba nahor, 2=oba nadol, 3=najbližší", _
        "AutoOpravaCiel|0|Doplnenie zabudnutého razenia: 0=do denného fondu, 1=do konca okna práce", _
        "AutoOpravaPripady|3|Prípady opráv (súčet bitov): 1=zabudnutý odchod, 2=zabudnutý návrat z prerušenia", _
        "PredvolenyFondMin|450|Denný fond (min) pre zamestnancov bez priradeného fondu (7,5 h)", _
        "OsobneCisloDlzka|0|Povinná dĺžka osobného čísla pri importe z CSV/AD (0 = ľubovoľná)")
        a = Split(CStr(v), "|")
        If Len(mod_00_Common.GetNastavenie(a(0), "")) = 0 Then
            Call mod_00_Common.SetNastavenie(a(0), a(1), a(2))
            n = n + 1
        End If
    Next v
    DoplnNastavenia = n
End Function

'-------------------------------------------------------------------------------
' Pridá pohyblivé (Veľký piatok, Veľkonočný pondelok) a chýbajúce pevné sviatky. Riadky, ktoré upravila HR, nemení.
'-------------------------------------------------------------------------------
Public Function PridajSviatkyRokov(ByRef db As DAO.Database, ByVal iRokOd As Integer, ByVal iRokDo As Integer) As Long
    Dim v As Variant, a() As String, n As Long, r As Integer, dN As Date
    If Not mod_00_Common.TabulkaExistujeDB(db, "Sviatky") Then Exit Function
    Call ZabezpecStlpceKonfiguracie(db)

    ' existujúce riadky Veľkej noci bez roka: priraď rok podľa dátumu, ktorý zodpovedá výpočtu
    For r = iRokOd - 5 To iRokDo
        dN = VelkaNoc(r)
        Call PriradRokVelkejNoci(db, r, dN - 2)
        Call PriradRokVelkejNoci(db, r, dN + 1)
    Next r

    For Each v In PevneSviatkyDef()
        a = Split(CStr(v), "|")
        If DCount("*", "Sviatky", "Den = " & a(0) & " AND Mesiac = " & a(1) & " AND Rok IS NULL") = 0 Then
            db.Execute "INSERT INTO Sviatky (Den, Mesiac, Nazov) VALUES (" & a(0) & ", " & a(1) & ", " & mod_00_Common.SqlText(a(2)) & ");", dbFailOnError
            n = n + 1
        End If
    Next v

    For r = iRokOd To iRokDo
        dN = VelkaNoc(r)
        If DCount("*", "Sviatky", "Rok = " & r & " AND Den = " & Day(dN - 2) & " AND Mesiac = " & Month(dN - 2)) = 0 Then
            db.Execute "INSERT INTO Sviatky (Den, Mesiac, Nazov, Rok) VALUES (" & Day(dN - 2) & ", " & Month(dN - 2) & ", 'Veľký piatok', " & r & ");", dbFailOnError
            n = n + 1
        End If
        If DCount("*", "Sviatky", "Rok = " & r & " AND Den = " & Day(dN + 1) & " AND Mesiac = " & Month(dN + 1)) = 0 Then
            db.Execute "INSERT INTO Sviatky (Den, Mesiac, Nazov, Rok) VALUES (" & Day(dN + 1) & ", " & Month(dN + 1) & ", 'Veľkonočný pondelok', " & r & ");", dbFailOnError
            n = n + 1
        End If
    Next r
    PridajSviatkyRokov = n
End Function

' Riadok Veľkej noci bez roka (z importu) dostane rok; ak už riadok toho roka existuje (napr. s úpravou HR), prebytočný sa zmaže.
Private Sub PriradRokVelkejNoci(ByRef db As DAO.Database, ByVal iRok As Integer, ByVal d As Date)
    Dim strDen As String
    strDen = " AND Den = " & Day(d) & " AND Mesiac = " & Month(d)
    If DCount("*", "Sviatky", "Rok = " & iRok & strDen) > 0 Then
        db.Execute "DELETE FROM Sviatky WHERE Rok IS NULL AND VolnyDen IS NULL AND PriplatokSviatok IS NULL" & strDen & ";", dbFailOnError
    Else
        db.Execute "UPDATE Sviatky SET Rok = " & iRok & " WHERE Rok IS NULL AND VolnyDen IS NULL AND PriplatokSviatok IS NULL" & strDen & ";", dbFailOnError
    End If
End Sub

'-------------------------------------------------------------------------------
' Nastaví pre doteraz neoznačené prerušenia predvolené "ukončiť do konca smeny" (jednorazovo).
'-------------------------------------------------------------------------------
Private Sub InicializujAutoKoniec(ByRef db As DAO.Database)
    Dim v As Variant, a() As String
    If Not mod_00_Common.PoleExistujeDB(db, "CiselnikPreruseni", "AutoKoniecDoKoncaSmeny") Then Exit Sub
    If Len(mod_00_Common.GetNastavenie("AutoKoniecInicializovane", "")) > 0 Then Exit Sub
    If DCount("*", "CiselnikPreruseni", "AutoKoniecDoKoncaSmeny = True") = 0 Then
        For Each v In PredvolenePreruseniaDef()
            a = Split(CStr(v), "|")
            If a(8) = "1" Then db.Execute "UPDATE CiselnikPreruseni SET AutoKoniecDoKoncaSmeny = True WHERE Cislo = " & a(0) & ";", dbFailOnError
        Next v
    End If
    Call mod_00_Common.SetNastavenie("AutoKoniecInicializovane", "1", "Predvolené príznaky 'ukončiť prerušenie do konca smeny' už boli nastavené")
End Sub

'-------------------------------------------------------------------------------
' Hlavná inicializácia. Vráti počet pridaných záznamov (-1 pri chybe).
'-------------------------------------------------------------------------------
Public Function InicializujPredvolenuKonfiguraciu(Optional ByVal bTicho As Boolean = False) As Long
    On Error GoTo Chyba
    Dim db As DAO.Database, n As Long
    Set db = CurrentDb

    Call mod_01_SystemInit.VytvorTabulkyImportu(db)
    Call mod_01_SystemInit.InicializujPravidlaAnomalii
    Call ZabezpecStlpceKonfiguracie(db)
    Call mod_09_AutoOprava.ZabezpecTabulky(db)

    n = n + DoplnPreruseniaAKody(db)
    Call InicializujAutoKoniec(db)
    Call UplatniPredvolenyTlacidla(mSpravaTlacidiel)
    n = n + DoplnNastavenia()
    n = n + PridajSviatkyRokov(db, Year(Date) - 1, Year(Date) + 2)

    Call mod_09_AutoOprava.ObnovCache
    Call mod_08_UdalostiDna.ObnovParametre
    Call modMesaatnaDochadzka.ObnovCacheNazvov
    Call mod_00_Common.ZapisLog("InicializujPredvolenuKonfiguraciu", "INFO", "Pridaných záznamov: " & n)
    If Not bTicho Then MsgBox "Predvolená konfigurácia je pripravená." & vbCrLf & "Pridaných záznamov: " & n & vbCrLf & vbCrLf & _
                              IIf(Len(mSpravaTlacidiel) > 0, mSpravaTlacidiel & vbCrLf & vbCrLf, "") & _
                              "Existujúce nastavenia sa nemenili.", vbInformation, "Konfigurácia"
    InicializujPredvolenuKonfiguraciu = n
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_10_Konfiguracia.InicializujPredvolenuKonfiguraciu", "ERROR", Err.Description)
    If Not bTicho Then MsgBox "Chyba pri inicializácii konfigurácie: " & Err.Description, vbCritical
    InicializujPredvolenuKonfiguraciu = -1
End Function

'-------------------------------------------------------------------------------
' Pracovné nastavenia pre prázdnu databázu: pracovný fond (denný fond z PredvolenyFondMin), šablóna pravidiel bez kontroly,
' kalendár Po-Pi so štátnymi sviatkami a ich priradenie zamestnancom bez priradenia. Nič existujúce sa nemení.
' Zámerne sa nevolá z InicializujPredvolenuKonfiguraciu, ktorú používa inštalátor PRED importom zo staršej databázy:
' fond č. 1 by sa zmiešal s fondom č. 1 zo starej databázy a prekryl jej priradenia. Vráti počet pridaných záznamov (-1 pri chybe).
'-------------------------------------------------------------------------------
Public Function InicializujPracovneNastavenia(ByRef strSprava As String) As Long
    InicializujPracovneNastavenia = mod_17_FondyPravidla.DoplnPredvolenyFondASablonu(strSprava)
End Function

'-------------------------------------------------------------------------------
' Zmení jeden kľúč v texte Parametre pravidla ("A=1; B=2"); ak kľúč chýba, pridá ho.
'-------------------------------------------------------------------------------
Public Function NastavParameterPravidla(ByVal strKod As String, ByVal strKluc As String, ByVal strHodnota As String) As Boolean
    On Error GoTo Chyba
    Dim rs As DAO.Recordset, a() As String, i As Long, strNovy As String, strP As String, bNasiel As Boolean, p As Long
    Set rs = CurrentDb.OpenRecordset("SELECT Parametre FROM CiselnikPravidielAnomalii WHERE KodAnomalie = " & mod_00_Common.SqlText(strKod) & ";", dbOpenDynaset)
    If rs.EOF Then rs.Close: Exit Function
    strP = CStr(Nz(rs!Parametre, ""))
    a = Split(Replace(strP, vbCrLf, ";"), ";")
    For i = 0 To UBound(a)
        If Len(Trim$(a(i))) > 0 Then
            p = InStr(a(i), "=")
            If p > 0 And StrComp(Trim$(Left$(a(i), p - 1)), strKluc, vbTextCompare) = 0 Then
                strNovy = strNovy & IIf(Len(strNovy) > 0, "; ", "") & strKluc & "=" & strHodnota
                bNasiel = True
            Else
                strNovy = strNovy & IIf(Len(strNovy) > 0, "; ", "") & Trim$(a(i))
            End If
        End If
    Next i
    If Not bNasiel Then strNovy = strNovy & IIf(Len(strNovy) > 0, "; ", "") & strKluc & "=" & strHodnota
    rs.Edit
    rs!Parametre = Left$(strNovy, 255)
    rs.Update
    rs.Close
    NastavParameterPravidla = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_10_Konfiguracia.NastavParameterPravidla", "ERROR", Err.Description)
End Function

'-------------------------------------------------------------------------------
' Uloží parametre výpočtu. Vráti chybovú správu (prázdna = OK).
'-------------------------------------------------------------------------------
Public Function UlozParametreVypoctu(ByVal strOd As String, ByVal strDo As String, ByVal lObedMin As Long, _
                                     ByVal lObedLimit As Long, ByVal lCelodenna As Long) As String
    On Error GoTo Chyba
    Dim lOdMin As Long, lDoMin As Long
    lOdMin = mod_00_Common.CasNaMinuty(strOd)
    lDoMin = mod_00_Common.CasNaMinuty(strDo)
    If lOdMin < 0 Or lDoMin <= lOdMin Then UlozParametreVypoctu = "Okno práce musí byť v tvare HH:MM a koniec musí byť po začiatku.": Exit Function
    If lObedMin < 0 Or lObedMin > 120 Then UlozParametreVypoctu = "Trvanie obeda musí byť 0 až 120 minút.": Exit Function
    If lObedLimit < 60 Then UlozParametreVypoctu = "Limit pre odpočet obeda musí byť aspoň 60 minút.": Exit Function
    If lCelodenna < 60 Then UlozParametreVypoctu = "Limit celodennej prekážky musí byť aspoň 60 minút.": Exit Function

    Call mod_00_Common.SetNastavenie("OknoPraceOd", Format$(lOdMin \ 60, "00") & ":" & Format$(lOdMin Mod 60, "00"))
    Call mod_00_Common.SetNastavenie("OknoPraceDo", Format$(lDoMin \ 60, "00") & ":" & Format$(lDoMin Mod 60, "00"))
    Call mod_00_Common.SetNastavenie("CelodennaPrekazkaMin", CStr(lCelodenna))
    Call NastavParameterPravidla("AUTO_OBED_NAD_6H", "TrvanieObedaMin", CStr(lObedMin))
    CurrentDb.Execute "UPDATE CiselnikPravidielAnomalii SET CasovyLimitMin = " & lObedLimit & " WHERE KodAnomalie = 'AUTO_OBED_NAD_6H';", dbFailOnError
    Call mod_08_UdalostiDna.ObnovParametre
    Exit Function
Chyba:
    UlozParametreVypoctu = Err.Description
End Function

'-------------------------------------------------------------------------------
' Pravidlá výpočtu (kontrakt 1.4.0): razený obed, odchod bez dôvodu, zaokrúhlenie, doplnenie opráv.
' Uloží ich do nastavení systému. Predvolené hodnoty dávajú rovnaký výpočet ako pred touto voľbou.
' Vráti chybovú správu (prázdna = OK).
'-------------------------------------------------------------------------------
Public Function UlozPravidlaVypoctu(ByVal lObedRezim As Long, ByVal lObedMin As Long, ByVal strOdchodBezDovodu As String, _
                                    ByVal lZaokrPrichod As Long, ByVal lZaokrOdchod As Long, ByVal lZaokrSmer As Long, _
                                    ByVal lCiel As Long, ByVal lPripady As Long) As String
    On Error GoTo Chyba
    strOdchodBezDovodu = UCase$(Trim$(strOdchodBezDovodu))
    If lObedRezim < 0 Or lObedRezim > 2 Then UlozPravidlaVypoctu = "Razený obed: zvoľte skutočný čas, najmenej alebo vždy presne.": Exit Function
    If lObedMin < 0 Or lObedMin > 600 Then UlozPravidlaVypoctu = "Minúty obeda musia byť 0 až 600.": Exit Function
    If strOdchodBezDovodu <> "OBED" And strOdchodBezDovodu <> "ODCHOD" Then UlozPravidlaVypoctu = "Odchod bez dôvodu je obed alebo odchod.": Exit Function
    If lZaokrPrichod < 0 Or lZaokrPrichod > 60 Then UlozPravidlaVypoctu = "Zaokrúhlenie príchodu musí byť 0 až 60 minút (0 = bez zaokrúhlenia).": Exit Function
    If lZaokrOdchod < 0 Or lZaokrOdchod > 60 Then UlozPravidlaVypoctu = "Zaokrúhlenie odchodu musí byť 0 až 60 minút (0 = bez zaokrúhlenia).": Exit Function
    If lZaokrSmer < 0 Or lZaokrSmer > 3 Then UlozPravidlaVypoctu = "Smer zaokrúhlenia je neplatný.": Exit Function
    If lCiel < 0 Or lCiel > 1 Then UlozPravidlaVypoctu = "Cieľ doplnenia opráv je neplatný.": Exit Function
    If lPripady < 1 Or lPripady > 3 Then UlozPravidlaVypoctu = "Prípady doplnenia opráv sú neplatné.": Exit Function

    Call mod_00_Common.SetNastavenie("ObedZaznamenanyRezim", CStr(lObedRezim), "Razený obed: 0=skutočný čas, 1=najmenej ObedZaznamenanyMin, 2=vždy presne ObedZaznamenanyMin")
    Call mod_00_Common.SetNastavenie("ObedZaznamenanyMin", CStr(lObedMin), "Minúty razeného obeda pre režim 1 a 2")
    Call mod_00_Common.SetNastavenie("TerminalOdchodBezDovodu", strOdchodBezDovodu, "Odchod bez dôvodu z terminálu a neskorší príchod v ten istý deň: OBED=obed, ODCHOD=odchod a nový príchod")
    Call mod_00_Common.SetNastavenie("ZaokruhleniePrichodMin", CStr(lZaokrPrichod), "Zaokrúhlenie prvého príchodu dňa na násobok týchto minút (0=bez)")
    Call mod_00_Common.SetNastavenie("ZaokruhlenieOdchodMin", CStr(lZaokrOdchod), "Zaokrúhlenie posledného odchodu dňa na násobok týchto minút (0=bez)")
    Call mod_00_Common.SetNastavenie("ZaokruhlenieSmer", CStr(lZaokrSmer), "Smer zaokrúhlenia: 0=príchod nahor a odchod nadol, 1=oba nahor, 2=oba nadol, 3=najbližší")
    Call mod_00_Common.SetNastavenie("AutoOpravaCiel", CStr(lCiel), "Doplnenie zabudnutého razenia: 0=do denného fondu, 1=do konca okna práce")
    Call mod_00_Common.SetNastavenie("AutoOpravaPripady", CStr(lPripady), "Prípady opráv (súčet bitov): 1=zabudnutý odchod, 2=zabudnutý návrat z prerušenia")
    Call mod_08_UdalostiDna.ObnovParametre
    Call mod_00_Common.ZapisLog("Konfigurácia", "INFO", "Uložené pravidlá výpočtu: " & PredvolbaPravidielText(lObedRezim, lObedMin, strOdchodBezDovodu, lZaokrPrichod, lZaokrOdchod, lZaokrSmer, lCiel, lPripady))
    Exit Function
Chyba:
    UlozPravidlaVypoctu = Err.Description
End Function

'-------------------------------------------------------------------------------
' Hodnoty pravidiel výpočtu ako jeden riadok s oddeľovačom "|":
' razený obed | minúty | odchod bez dôvodu | zaokrúhlenie príchodu | odchodu | smer | cieľ opráv | prípady opráv.
'-------------------------------------------------------------------------------
Private Function PredvolbaPravidielText(ByVal lObedRezim As Long, ByVal lObedMin As Long, ByVal strOdchod As String, _
                                        ByVal lZP As Long, ByVal lZO As Long, ByVal lSmer As Long, ByVal lCiel As Long, ByVal lPripady As Long) As String
    PredvolbaPravidielText = lObedRezim & "|" & lObedMin & "|" & strOdchod & "|" & lZP & "|" & lZO & "|" & lSmer & "|" & lCiel & "|" & lPripady
End Function

'-------------------------------------------------------------------------------
' Súčasne uložené pravidlá výpočtu v tvare, ktorý používa PredvolbaPravidielVypoctu (na vyplnenie polí karty 5).
'-------------------------------------------------------------------------------
Public Function PravidlaVypoctuSucasne() As String
    Dim strOdchod As String
    strOdchod = IIf(UCase$(Trim$(mod_00_Common.GetNastavenie("TerminalOdchodBezDovodu", "OBED"))) = "ODCHOD", "ODCHOD", "OBED")
    PravidlaVypoctuSucasne = PredvolbaPravidielText(mod_08_UdalostiDna.PrmObedRezim(), mod_08_UdalostiDna.PrmObedMinZaznamenany(), strOdchod, _
                                                    mod_08_UdalostiDna.PrmZaokruhleniePrichod(), mod_08_UdalostiDna.PrmZaokruhlenieOdchod(), _
                                                    mod_08_UdalostiDna.PrmZaokruhlenieSmer(), mod_09_AutoOprava.CielAutoOpravy(), mod_09_AutoOprava.PripadyAutoOpravy())
End Function

'-------------------------------------------------------------------------------
' Hotové súbory hodnôt pravidiel výpočtu pre kartu 5 (len ich vyplnia do polí, uloží ich správca):
'   DNES       = doterajší výpočet Accessu (razený obed v skutočnom čase, bez zaokrúhlenia, opravy do denného fondu),
'   ODPORUCANE = ako DNES, ale razený obed najmenej 30 minút.
' Neznámy názov vráti prázdny reťazec.
'-------------------------------------------------------------------------------
Public Function PredvolbaPravidielVypoctu(ByVal strNazov As String) As String
    Select Case UCase$(Trim$(strNazov))
        Case "DNES"
            PredvolbaPravidielVypoctu = PredvolbaPravidielText(0, 30, "OBED", 0, 0, 0, 0, 3)
        Case "ODPORUCANE"
            PredvolbaPravidielVypoctu = PredvolbaPravidielText(1, 30, "OBED", 0, 0, 0, 0, 3)
    End Select
End Function

'-------------------------------------------------------------------------------
' SQL pre zoznam prerušení v UI (prvý stĺpec = Cislo).
'-------------------------------------------------------------------------------
Public Function ZoznamPreruseniSQL() As String
    ' Hlavičky stĺpcov zoznamu sú názvy v zátvorkách (čitateľné, krátke); riadok sa vyberá podľa prvého stĺpca (číslo).
    ZoznamPreruseniSQL = "SELECT Cislo AS [Číslo], Nazov AS [Názov], NazovSkratka AS [Skratka], KodZaciatok AS [Kód Z], KodKoniec AS [Kód K], " & _
                         "IIf(AutoKoniecDoKoncaSmeny, 'áno', '') AS [Auto], " & _
                         "IIf(TerminalTlacidlo, 'áno', '') AS [Tlačidlo] " & _
                         "FROM CiselnikPreruseni ORDER BY Cislo;"
End Function

'-------------------------------------------------------------------------------
' Uloží (vloží / zmení) jedno prerušenie spolu s jeho kódmi razení. Vráti chybovú správu (prázdna = OK).
'-------------------------------------------------------------------------------
Public Function UlozPrerusenie(ByVal lCislo As Long, ByVal strNazov As String, ByVal strSkratka As String, _
                               ByVal lKodZ As Long, ByVal lKodK As Long, ByVal bAutoKoniec As Boolean) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset
    Set db = CurrentDb

    If lCislo <= 0 Then UlozPrerusenie = "Číslo prerušenia musí byť kladné.": Exit Function
    If Len(Trim$(strNazov)) = 0 Then UlozPrerusenie = "Zadajte názov prerušenia.": Exit Function
    If lCislo = 1 Then bAutoKoniec = False
    If lKodZ <= 0 Or lKodK <= 0 Or lKodZ = lKodK Then UlozPrerusenie = "Kódy razenia (začiatok / koniec) musia byť rôzne kladné čísla.": Exit Function
    If DCount("*", "KodyRazeni", "KodRazenia = " & lKodZ & " AND CisloPreruseni <> " & lCislo) > 0 Then UlozPrerusenie = "Kód " & lKodZ & " už používa iné prerušenie.": Exit Function
    If DCount("*", "KodyRazeni", "KodRazenia = " & lKodK & " AND CisloPreruseni <> " & lCislo) > 0 Then UlozPrerusenie = "Kód " & lKodK & " už používa iné prerušenie.": Exit Function

    Call ZabezpecStlpceKonfiguracie(db)
    Set rs = db.OpenRecordset("SELECT * FROM CiselnikPreruseni WHERE Cislo = " & lCislo & ";", dbOpenDynaset)
    If rs.EOF Then
        rs.AddNew
        rs!Cislo = lCislo
        rs!FunkciaZaciatok = IIf(lCislo = 1, 2, 1)
        rs!FunkciaKoniec = IIf(lCislo = 1, 3, 1)
        rs!TypVypoctu = "STANDARD"
        rs!ZapocitavatDoFondu = False
        rs!AutoDopocet = False
    Else
        ' pôvodné kódy odpoj od tohto prerušenia (ak sa menili)
        db.Execute "DELETE FROM KodyRazeni WHERE CisloPreruseni = " & lCislo & " AND KodRazenia NOT IN (" & lKodZ & ", " & lKodK & ") " & _
                   "AND KodRazenia NOT IN (SELECT KodPrerusenia FROM DochadzkaImport WHERE KodPrerusenia IS NOT NULL);", dbFailOnError
        rs.Edit
    End If
    rs!Nazov = Left$(Trim$(strNazov), 100)
    rs!NazovSkratka = Left$(Trim$(strSkratka), 20)
    rs!KodZaciatok = lKodZ
    rs!KodKoniec = lKodK
    rs!TextZaciatok = Left$(Trim$(strNazov) & " - odchod", 50)
    rs!TextKoniec = Left$(Trim$(strNazov) & " - príchod", 50)
    rs!AutoKoniecDoKoncaSmeny = bAutoKoniec
    rs.Update
    rs.Close

    Call ZapisKodRazenia(db, lKodZ, lCislo, "Z", Left$(Trim$(strNazov) & " - odchod", 50), strNazov)
    Call ZapisKodRazenia(db, lKodK, lCislo, "K", Left$(Trim$(strNazov) & " - príchod", 50), strNazov)
    Call mod_09_AutoOprava.ObnovCache
    Call modMesaatnaDochadzka.ObnovCacheNazvov
    Call mod_00_Common.ZapisLog("Konfigurácia", "INFO", "Uložené prerušenie " & lCislo & " (" & strNazov & ")")
    Exit Function
Chyba:
    UlozPrerusenie = Err.Description
End Function

Private Sub ZapisKodRazenia(ByRef db As DAO.Database, ByVal lKod As Long, ByVal lCislo As Long, ByVal strSmer As String, ByVal strText As String, ByVal strNazov As String)
    Dim rs As DAO.Recordset
    Set rs = db.OpenRecordset("SELECT * FROM KodyRazeni WHERE KodRazenia = " & lKod & ";", dbOpenDynaset)
    If rs.EOF Then rs.AddNew: rs!KodRazenia = lKod Else rs.Edit
    rs!CisloPreruseni = lCislo
    rs!Smer = strSmer
    rs!TextRazenia = strText
    rs.Update
    rs.Close
    If mod_00_Common.TabulkaExistujeDB(db, "TypyUdalosti") Then
        Set rs = db.OpenRecordset("SELECT * FROM TypyUdalosti WHERE Kod = " & lKod & ";", dbOpenDynaset)
        If rs.EOF Then rs.AddNew: rs!Kod = lKod Else rs.Edit
        rs!Nazov = Left$(strText, 100)
        rs!Typ = strSmer
        rs!Kategoria = Left$(strNazov, 50)
        rs!ZapocitatDoPrace = (lCislo = 1)
        rs.Update
        rs.Close
    End If
End Sub

'-------------------------------------------------------------------------------
' Zmaže prerušenie, ak sa nepoužíva v žiadnom razení. Vráti chybovú správu (prázdna = OK).
'-------------------------------------------------------------------------------
Public Function ZmazPrerusenie(ByVal lCislo As Long) As String
    On Error GoTo Chyba
    Dim db As DAO.Database
    Set db = CurrentDb
    If lCislo = 1 Or lCislo = 7 Then ZmazPrerusenie = "Prerušenie " & lCislo & " (práca / obed) je systémové a nedá sa zmazať.": Exit Function
    Dim lPouzite As Long
    lPouzite = DCount("*", "DochadzkaImport", "CisloPreruseni = " & lCislo)
    If lPouzite = 0 Then lPouzite = DCount("*", "DochadzkaImport", "KodPrerusenia IN (SELECT KodRazenia FROM KodyRazeni WHERE CisloPreruseni = " & lCislo & ")")
    If lPouzite > 0 Then
        ZmazPrerusenie = "Prerušenie sa už používa v " & lPouzite & " razeniach - mazanie by poškodilo históriu."
        Exit Function
    End If
    db.Execute "DELETE FROM KodyRazeni WHERE CisloPreruseni = " & lCislo & ";", dbFailOnError
    db.Execute "DELETE FROM CiselnikPreruseni WHERE Cislo = " & lCislo & ";", dbFailOnError
    Call mod_09_AutoOprava.ObnovCache
    Call modMesaatnaDochadzka.ObnovCacheNazvov
    Call mod_00_Common.ZapisLog("Konfigurácia", "INFO", "Zmazané prerušenie " & lCislo)
    Exit Function
Chyba:
    ZmazPrerusenie = Err.Description
End Function

'===============================================================================
' TLAČIDLO TERMINÁLU A PRÍZNAKY PRERUŠENIA (kontrakt 1.3.0 a 1.4.0)
' Všetko je voliteľné: prerušenie bez príznakov sa správa ako doteraz a export o ňom neuvedie nič navyše.
'   TerminalTlacidlo      : prerušenie má v termináli vlastné tlačidlo (Príchod a Odchod sú vždy, č. 1 tlačidlo nemá),
'   TerminalText/Poradie/Ikona : text (najviac 24 znakov, inak názov prerušenia), poradie 1 až 99, ikona zo zatvoreného zoznamu,
'   TerminalZiadost       : zamestnanec smie o prerušenie požiadať vopred (napr. plánovaná služobná cesta),
'   VyzadujeSchvalenie    : deň s týmto dôvodom je nepotvrdený, kým ho vedúci neschváli,
'   LenCelyDen            : zadáva sa len na celý deň (dovolenka, PN), preto nemôže mať tlačidlo,
'   NezapocitavatInterval : interval sa nezapočíta ani do práce, ani do prekážok dňa (kontrakt calc UNPAID).
'===============================================================================

' Ikona tlačidla: zatvorený zoznam, ktorý pozná terminál (kontrakt 1.4.0).
Public Function PlatnaIkona(ByVal strIkona As String) As Boolean
    Select Case LCase$(Trim$(strIkona))
        Case "doctor", "family", "trip", "errand", "private", "lunch", "home", "other"
            PlatnaIkona = True
    End Select
End Function

' Text tlačidla, ako ho uvidí zamestnanec: vlastný text, inak názov prerušenia.
Public Function TextTlacidla(ByVal strText As String, ByVal strNazov As String) As String
    strText = Trim$(strText)
    If Len(strText) = 0 Then strText = Trim$(strNazov)
    TextTlacidla = strText
End Function

'-------------------------------------------------------------------------------
' Kontrola príznakov jedného prerušenia. Vráti chybovú správu (prázdna = v poriadku). Pravidlá sú rovnaké ako v kontrakte 1.4.0.
'-------------------------------------------------------------------------------
Public Function ChybaPriznakov(ByVal lCislo As Long, ByVal bTlac As Boolean, ByVal strText As String, ByVal lPoradie As Long, _
                               ByVal strIkona As String, ByVal bZiadost As Boolean, ByVal bSchval As Boolean, _
                               ByVal bCelyDen As Boolean, ByVal bNezapocitat As Boolean) As String
    Dim i As Long, lZnak As Long
    strText = Trim$(strText)
    strIkona = LCase$(Trim$(strIkona))
    If lCislo = 1 Then
        If bTlac Or bZiadost Or bSchval Or bCelyDen Or bNezapocitat Then
            ChybaPriznakov = "Prerušenie 1 (práca) nemá tlačidlo ani príznaky: terminál má pevné tlačidlá Príchod a Odchod."
        End If
        Exit Function
    End If
    If bNezapocitat And lCislo = 7 Then
        ChybaPriznakov = "Obed (č. 7) sa nedá označiť ako nezapočítaný: jeho trvanie sa odčíta od práce a vypína automatický obed."
        Exit Function
    End If
    If bTlac And bCelyDen Then
        ChybaPriznakov = "Tlačidlo zapisuje odchod a návrat, preto sa nedá spojiť s príznakom „Len na celý deň“ (dovolenka, PN)."
        Exit Function
    End If
    If bTlac Then
        If Len(strText) > MAX_TEXT_TLACIDLA Then
            ChybaPriznakov = "Text tlačidla môže mať najviac " & MAX_TEXT_TLACIDLA & " znakov (zadaných je " & Len(strText) & ")."
            Exit Function
        End If
        For i = 1 To Len(strText)
            lZnak = AscW(Mid$(strText, i, 1))
            If lZnak >= 0 And lZnak < 32 Then
                ChybaPriznakov = "Text tlačidla nesmie obsahovať riadiace znaky (napr. tabulátor)."
                Exit Function
            End If
        Next i
        If lPoradie < 0 Or lPoradie > 99 Then
            ChybaPriznakov = "Poradie tlačidla musí byť 1 až 99 (alebo prázdne)."
            Exit Function
        End If
        If Len(strIkona) > 0 And Not PlatnaIkona(strIkona) Then
            ChybaPriznakov = "Ikona '" & strIkona & "' nie je v zozname (doctor, family, trip, errand, private, lunch, home, other)."
            Exit Function
        End If
    End If
End Function

'-------------------------------------------------------------------------------
' Uloží tlačidlo a príznaky jedného (už uloženého) prerušenia. Pri zapnutom tlačidle zabezpečí práve jeden kód terminála
' (ak žiadny nie je, vznikne PRER<číslo>), dá najviac 12 tlačidiel a rôzne texty. Vráti chybovú správu (prázdna = OK).
'-------------------------------------------------------------------------------
Public Function UlozPriznakyPrerusenia(ByVal lCislo As Long, ByVal bTlac As Boolean, ByVal strText As String, ByVal lPoradie As Long, _
                                       ByVal strIkona As String, ByVal bZiadost As Boolean, ByVal bSchval As Boolean, _
                                       ByVal bCelyDen As Boolean, ByVal bNezapocitat As Boolean) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, rsO As DAO.Recordset, strErr As String
    Dim strMoj As String, lPocetKodov As Long, strKod As String

    strText = Trim$(strText)
    strIkona = LCase$(Trim$(strIkona))
    strErr = ChybaPriznakov(lCislo, bTlac, strText, lPoradie, strIkona, bZiadost, bSchval, bCelyDen, bNezapocitat)
    If Len(strErr) > 0 Then UlozPriznakyPrerusenia = strErr: Exit Function

    Set db = CurrentDb
    Call ZabezpecStlpceKonfiguracie(db)
    Set rs = db.OpenRecordset("SELECT * FROM CiselnikPreruseni WHERE Cislo = " & lCislo & ";", dbOpenDynaset)
    If rs.EOF Then
        rs.Close
        UlozPriznakyPrerusenia = "Prerušenie " & lCislo & " ešte neexistuje, najprv ho uložte."
        Exit Function
    End If

    If bTlac Then
        strMoj = LCase$(TextTlacidla(strText, CStr(Nz(rs!Nazov, ""))))
        If DCount("*", "CiselnikPreruseni", "TerminalTlacidlo = True AND Cislo <> " & lCislo) >= MAX_TLACIDIEL Then
            rs.Close
            UlozPriznakyPrerusenia = "Tlačidiel pre terminál môže byť najviac " & MAX_TLACIDIEL & ". Najprv jedno vypnite."
            Exit Function
        End If
        Set rsO = db.OpenRecordset("SELECT Cislo, Nazov, TerminalText FROM CiselnikPreruseni WHERE TerminalTlacidlo = True AND Cislo <> " & lCislo & ";", dbOpenSnapshot)
        Do While Not rsO.EOF
            If LCase$(TextTlacidla(CStr(Nz(rsO!TerminalText, "")), CStr(Nz(rsO!Nazov, "")))) = strMoj Then
                strErr = "Tlačidlo s textom '" & strMoj & "' už má prerušenie " & CLng(rsO!Cislo) & ". Zadajte iný text."
            End If
            rsO.MoveNext
        Loop
        rsO.Close
        If Len(strErr) > 0 Then
            rs.Close
            UlozPriznakyPrerusenia = strErr
            Exit Function
        End If

        ' práve jeden kód terminála pre prerušenie (kontrakt: tlačidlo potrebuje práve jeden kód v terminal_code_map)
        Call mod_19_TerminalImport.ZabezpecTabulky(db)
        lPocetKodov = DCount("*", "TerminalMapaKodov", "CisloPreruseni = " & lCislo)
        If lPocetKodov > 1 Then
            rs.Close
            UlozPriznakyPrerusenia = "Prerušenie " & lCislo & " má v tabuľke TerminalMapaKodov " & lPocetKodov & " kódov terminála, tlačidlo potrebuje práve jeden. Ponechajte jeden."
            Exit Function
        End If
        If lPocetKodov = 0 Then
            strKod = "PRER" & lCislo
            If DCount("*", "TerminalMapaKodov", "Kod = " & mod_00_Common.SqlText(strKod)) > 0 Then
                rs.Close
                UlozPriznakyPrerusenia = "Kód terminála " & strKod & " už patrí inému prerušeniu. Upravte tabuľku TerminalMapaKodov."
                Exit Function
            End If
            db.Execute "INSERT INTO TerminalMapaKodov (Kod, CisloPreruseni, Poznamka) VALUES (" & mod_00_Common.SqlText(strKod) & ", " & lCislo & ", " & _
                       mod_00_Common.SqlText("tlačidlo terminálu (vytvorené z príznakov prerušenia)") & ")", dbFailOnError
        End If
    End If

    rs.Edit
    rs!TerminalTlacidlo = bTlac
    If bTlac And Len(strText) > 0 Then rs!TerminalText = strText Else rs!TerminalText = Null
    If bTlac And lPoradie > 0 Then rs!TerminalPoradie = lPoradie Else rs!TerminalPoradie = Null
    If bTlac And Len(strIkona) > 0 Then rs!TerminalIkona = strIkona Else rs!TerminalIkona = Null
    rs!TerminalZiadost = bZiadost
    rs!VyzadujeSchvalenie = bSchval
    rs!LenCelyDen = bCelyDen
    rs!NezapocitavatInterval = bNezapocitat
    rs.Update
    rs.Close

    Call mod_08_UdalostiDna.ObnovParametre
    Call mod_00_Common.ZapisLog("Konfigurácia", "INFO", "Uložené príznaky prerušenia " & lCislo & IIf(bTlac, " (tlačidlo)", "") & IIf(bNezapocitat, " (nezapočítať)", ""))
    Exit Function
Chyba:
    UlozPriznakyPrerusenia = Err.Description
End Function

'-------------------------------------------------------------------------------
' Kontrola všetkých prerušení pred exportom konfigurácie: príznaky každého prerušenia, najviac 12 tlačidiel,
' práve jeden kód terminála pre každé tlačidlo a rôzne texty tlačidiel. Vráti zoznam chýb po riadkoch (prázdny = v poriadku).
'-------------------------------------------------------------------------------
Public Function ChybaTlacidiel(ByRef db As DAO.Database) As String
    On Error GoTo Chyba
    Dim rs As DAO.Recordset, dic As Object, s As String, strErr As String, strText As String
    Dim lC As Long, lPocet As Long, lKodov As Long
    Dim bTlac As Boolean, bZia As Boolean, bSch As Boolean, bCely As Boolean, bNez As Boolean, bMapa As Boolean

    If Not mod_00_Common.TabulkaExistujeDB(db, "CiselnikPreruseni") Then Exit Function
    If Not mod_00_Common.PoleExistujeDB(db, "CiselnikPreruseni", "TerminalTlacidlo") Then Exit Function
    bMapa = mod_00_Common.TabulkaExistujeDB(db, "TerminalMapaKodov")
    Set dic = CreateObject("Scripting.Dictionary")
    Set rs = db.OpenRecordset("SELECT * FROM CiselnikPreruseni ORDER BY Cislo;", dbOpenSnapshot)
    Do While Not rs.EOF
        lC = CLng(rs!Cislo)
        bTlac = CBool(Nz(rs!TerminalTlacidlo, False))
        bZia = CBool(Nz(rs!TerminalZiadost, False))
        bSch = CBool(Nz(rs!VyzadujeSchvalenie, False))
        bCely = CBool(Nz(rs!LenCelyDen, False))
        bNez = CBool(Nz(rs!NezapocitavatInterval, False))
        strErr = ChybaPriznakov(lC, bTlac, CStr(Nz(rs!TerminalText, "")), CLng(Nz(rs!TerminalPoradie, 0)), CStr(Nz(rs!TerminalIkona, "")), bZia, bSch, bCely, bNez)
        If Len(strErr) > 0 Then s = s & "Prerušenie " & lC & ": " & strErr & vbCrLf
        If bTlac And lC <> 1 Then
            lPocet = lPocet + 1
            lKodov = 0
            If bMapa Then lKodov = DCount("*", "TerminalMapaKodov", "CisloPreruseni = " & lC)
            If lKodov <> 1 Then s = s & "Prerušenie " & lC & ": tlačidlo potrebuje práve jeden kód v tabuľke TerminalMapaKodov (je ich " & lKodov & ")." & vbCrLf
            strText = LCase$(TextTlacidla(CStr(Nz(rs!TerminalText, "")), CStr(Nz(rs!Nazov, ""))))
            If dic.Exists(strText) Then
                s = s & "Prerušenia " & CLng(dic(strText)) & " a " & lC & " majú tlačidlo s rovnakým textom '" & strText & "'." & vbCrLf
            Else
                dic(strText) = lC
            End If
        End If
        rs.MoveNext
    Loop
    rs.Close
    If lPocet > MAX_TLACIDIEL Then s = s & "Tlačidiel pre terminál je " & lPocet & ", najviac " & MAX_TLACIDIEL & "." & vbCrLf
    ChybaTlacidiel = s
    Exit Function
Chyba:
    ChybaTlacidiel = "Kontrola tlačidiel zlyhala: " & Err.Description & vbCrLf
End Function

'-------------------------------------------------------------------------------
' Prerušenie, ktoré správca nikdy nenastavil: žiadne tlačidlo ani príznak, text, poradie a ikona prázdne.
'-------------------------------------------------------------------------------
Private Function PrerusenieBezPriznakov(ByRef rs As DAO.Recordset) As Boolean
    Dim bPrazdne As Boolean
    bPrazdne = Not CBool(Nz(rs!TerminalTlacidlo, False))
    If CBool(Nz(rs!TerminalZiadost, False)) Then bPrazdne = False
    If CBool(Nz(rs!VyzadujeSchvalenie, False)) Then bPrazdne = False
    If CBool(Nz(rs!LenCelyDen, False)) Then bPrazdne = False
    If CBool(Nz(rs!NezapocitavatInterval, False)) Then bPrazdne = False
    If Len(Trim$(CStr(Nz(rs!TerminalText, "")))) > 0 Then bPrazdne = False
    If Len(Trim$(CStr(Nz(rs!TerminalIkona, "")))) > 0 Then bPrazdne = False
    If CLng(Nz(rs!TerminalPoradie, 0)) > 0 Then bPrazdne = False
    PrerusenieBezPriznakov = bPrazdne
End Function

' Zabezpečí, aby prerušenie malo kód terminála (predvolený názov), ak ešte žiadny nemá a názov nepatrí inému prerušeniu.
Private Sub ZabezpecKodTerminalu(ByRef db As DAO.Database, ByVal lCislo As Long, ByVal strKod As String)
    If DCount("*", "TerminalMapaKodov", "CisloPreruseni = " & lCislo) > 0 Then Exit Sub
    If DCount("*", "TerminalMapaKodov", "Kod = " & mod_00_Common.SqlText(strKod)) > 0 Then Exit Sub
    db.Execute "INSERT INTO TerminalMapaKodov (Kod, CisloPreruseni, Poznamka) VALUES (" & mod_00_Common.SqlText(strKod) & ", " & lCislo & ", " & _
               mod_00_Common.SqlText("predvolený kód tlačidla terminálu") & ")", dbFailOnError
End Sub

'-------------------------------------------------------------------------------
' Predvolené tlačidlá a príznaky prerušení pre terminál (PredvolenePriznakyDef). Uplatnia sa len na prerušenia, ktoré správca
' nikdy nenastavil (PrerusenieBezPriznakov), a to
'   - jednorazovo pri prvom spustení (kľúč PredvolbaTlacidielPouzita v NastaveniaSystemu; potom sa na existujúce prerušenia nevracajú,
'     takže vypnuté tlačidlo sa pri ďalšej inicializácii samo nezapne), alebo
'   - vždy pri prerušení, ktoré práve vytvorila inicializácia (nové, ešte nič nenastavené).
' Nastavené prerušenia (aj č. 13 s vlastným tlačidlom) sa nemenia. Vráti počet nastavených prerušení (-1 pri chybe);
' strSprava je prehľad pre správcu (prázdny, ak sa nič neuplatňovalo).
'-------------------------------------------------------------------------------
Public Function UplatniPredvolenyTlacidla(ByRef strSprava As String) As Long
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, v As Variant, a() As String
    Dim lCislo As Long, bPrvy As Boolean, bUplatnit As Boolean, strErr As String
    Dim n As Long, strOk As String, strChyby As String

    strSprava = ""
    Set db = CurrentDb
    Call ZabezpecStlpceKonfiguracie(db)
    Call mod_19_TerminalImport.ZabezpecTabulky(db)
    bPrvy = (Len(mod_00_Common.GetNastavenie(KLUC_PREDVOLBA_TLACIDIEL, "")) = 0)

    For Each v In PredvolenePriznakyDef()
        a = Split(CStr(v), "|")
        lCislo = CLng(a(0))
        bUplatnit = False
        Set rs = db.OpenRecordset("SELECT * FROM CiselnikPreruseni WHERE Cislo = " & lCislo & ";", dbOpenSnapshot)
        If Not rs.EOF Then
            If bPrvy Or InStr(1, mNoveCisla, "|" & lCislo & "|") > 0 Then bUplatnit = PrerusenieBezPriznakov(rs)
        End If
        rs.Close

        If bUplatnit Then
            If Len(a(9)) > 0 Then Call ZabezpecKodTerminalu(db, lCislo, a(9))
            strErr = UlozPriznakyPrerusenia(lCislo, (a(1) = "1"), a(2), CLng(a(3)), a(4), (a(5) = "1"), (a(6) = "1"), (a(7) = "1"), (a(8) = "1"))
            If Len(strErr) = 0 Then
                n = n + 1
                strOk = strOk & IIf(Len(strOk) > 0, ", ", "") & lCislo
            Else
                strChyby = strChyby & "č. " & lCislo & ": " & strErr & vbCrLf
            End If
        End If
    Next v

    If bPrvy Then Call mod_00_Common.SetNastavenie(KLUC_PREDVOLBA_TLACIDIEL, "2.14.1", "Predvolené tlačidlá a príznaky prerušení pre terminál už boli uplatnené (jednorazovo)")
    mNoveCisla = ""

    If n > 0 Then
        strSprava = "Predvolené tlačidlá a príznaky pre terminál: nastavené prerušenia č. " & strOk & "."
    ElseIf bPrvy Then
        strSprava = "Predvolené tlačidlá a príznaky pre terminál: nič sa nezmenilo (prerušenia už majú vlastné nastavenie)."
    End If
    If Len(strChyby) > 0 Then strSprava = strSprava & vbCrLf & "Nepodarilo sa nastaviť:" & vbCrLf & strChyby
    If Len(strSprava) > 0 Then Call mod_00_Common.ZapisLog("Konfigurácia", IIf(Len(strChyby) > 0, "WARN", "INFO"), Replace(strSprava, vbCrLf, " "))
    UplatniPredvolenyTlacidla = n
    Exit Function
Chyba:
    strErr = Err.Description
    mNoveCisla = ""
    Call mod_00_Common.ZapisLog("mod_10_Konfiguracia.UplatniPredvolenyTlacidla", "ERROR", strErr)
    strSprava = "Predvolené tlačidlá pre terminál sa nepodarilo nastaviť: " & strErr
    UplatniPredvolenyTlacidla = -1
End Function

' Text o tom, čo nastavilo posledné uplatnenie predvolieb (prázdny, ak sa nič neuplatňovalo).
Public Function PoslednaSpravaTlacidiel() As String
    PoslednaSpravaTlacidiel = mSpravaTlacidiel
End Function

'-------------------------------------------------------------------------------
' Textový prehľad stavu konfigurácie (na kontrolu v UI).
'-------------------------------------------------------------------------------
Public Function StavKonfiguracie() As String
    On Error Resume Next
    Dim s As String
    s = "Prerušenia: " & DCount("*", "CiselnikPreruseni") & vbCrLf & _
        "Kódy razení: " & DCount("*", "KodyRazeni") & vbCrLf & _
        "Pravidlá anomálií: " & DCount("*", "CiselnikPravidielAnomalii") & vbCrLf & _
        "Sviatky (riadkov): " & DCount("*", "Sviatky") & vbCrLf & _
        "Zamestnanci: " & DCount("*", "Zamestnanci") & vbCrLf & _
        "Pracovné fondy: " & PocetRozdielnych("PracovneFondy", "Cislo") & " (bez fondu sa používa " & mod_00_Common.GetNastavenie("PredvolenyFondMin", "450") & " min/deň)" & vbCrLf & _
        "Šablóny pravidiel prerušení: " & PocetRozdielnych("ParametrePreruseni", "Sablona") & vbCrLf & _
        "Kalendáre: " & PocetRozdielnych("Kalendare", "Cislo") & vbCrLf & _
        "Zamestnanci s priradením fondu: " & PocetRozdielnych("ZamestnanciFondy", "OsobneCislo") & " z " & DCount("*", "Zamestnanci") & vbCrLf & _
        "Okno práce: " & mod_17_FondyPravidla.MinutyNaText(mod_08_UdalostiDna.PrmOknoOd()) & " - " & mod_17_FondyPravidla.MinutyNaText(mod_08_UdalostiDna.PrmOknoDo()) & _
        ", obed " & mod_08_UdalostiDna.PrmObedMin() & " min od " & mod_08_UdalostiDna.PrmObedLimit() & " min práce (vrátane) bez pípnutého obeda"
    ' samostatný príkaz: pri chýbajúcom stĺpci sa preskočí len tento riadok, nie celý prehľad
    s = s & vbCrLf & "Tlačidlá pre terminál: " & DCount("*", "CiselnikPreruseni", "TerminalTlacidlo = True") & " (najviac " & MAX_TLACIDIEL & ")"
    StavKonfiguracie = s
End Function

'-------------------------------------------------------------------------------
' Počet rôznych hodnôt stĺpca v tabuľke (pri chybe alebo chýbajúcej tabuľke 0).
'-------------------------------------------------------------------------------
Private Function PocetRozdielnych(ByVal strTab As String, ByVal strPole As String) As Long
    Dim rs As DAO.Recordset
    On Error GoTo Chyba
    If Not mod_00_Common.TabulkaExistuje(strTab) Then Exit Function
    Set rs = CurrentDb.OpenRecordset("SELECT Count(*) AS N FROM (SELECT DISTINCT [" & strPole & "] FROM [" & strTab & "] WHERE [" & strPole & "] Is Not Null) AS T;", dbOpenSnapshot)
    If Not rs.EOF Then PocetRozdielnych = CLng(Nz(rs!N, 0))
    rs.Close
    Exit Function
Chyba:
    PocetRozdielnych = 0
End Function
