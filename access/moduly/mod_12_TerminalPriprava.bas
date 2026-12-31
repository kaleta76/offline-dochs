Attribute VB_Name = "mod_12_TerminalPriprava"
'@Verzia 1.11.1
Option Compare Database
Option Explicit

' Stĺpce Overenie, ZariadenieID (1.2.0) a Kontrola (1.5.0) v TerminalInbox sa dopĺňajú jednorazovo za reláciu.
Private mInboxPolia As Boolean
Private Const DOVOD_VYRADENY As String = "zamestnanec je ku dňu razenia vyradený"

'===============================================================================
' MODUL: mod_12_TerminalPriprava
' POPIS: PRÍPRAVA vrstvy pre komunikáciu s terminálovou webovou aplikáciou (Lovable).
'        Komunikácia sa ZATIAĽ NEIMPLEMENTUJE - modul pripravuje len dátový model a
'        kontrakt, aby sa neskôr dal doplniť transport (API / súbor / tlač) bez zmeny jadra:
'
'          TERMINÁL -> ACCESS   tabuľka TerminalInbox (príjem razení)
'                               PrijmiRazenie()  zapíše razenie do inboxu (idempotentne podľa ExterneID)
'                               SpracujInbox()   prenesie nové razenia do DochadzkaImport
'          ACCESS -> TERMINÁL   tabuľka KonfiguraciaVerzie (verzie konfigurácie prerušení)
'                               GenerujKonfiguraciuJSON()      zostaví JSON bez osobných údajov (schema_version 1, ponechané pre spätnú kompatibilitu)
'                               VytvorVerziuKonfiguracie()     uloží novú verziu, ak sa konfigurácia zmenila
'                               ExportujKonfiguraciuDoSuboru() zápis do súboru (dočasný prenos)
'        Od 1.3.0 ukladá verzie a súbor konfigurácia s výpočtovým plánom (schema_version 2) z modulu
'        mod_20_KonfiguraciaExport; v1 zostáva len ako záloha, ak by zostavenie v2 zlyhalo.
'
'        Terminál nepozná osobné údaje: posiela len osobné číslo, čas, kód razenia a ID zariadenia.
'        Razenie sa nikdy nevkladá dvakrát (ExterneID), chyby ostanú v inboxe so stavom CHYBA.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - ZabezpecTabulky(db)                        : Vytvorí TerminalInbox a KonfiguraciaVerzie.
' - PrijmiRazenie(...)                         : Príjem jedného razenia do inboxu (aj s príznakom overenia zariadenia a ID zariadenia).
' - AktualizujOverenie(externeID, overenie)    : Zmení príznak overenia už prijatého razenia (vedúci ho potvrdil v termináli).
' - SpracujInbox()                             : Prenos NOVE -> DochadzkaImport; vráti textový report.
'                                                Od 1.4.0 sa dotknuté dni spárujú znova zo všetkých zdrojov (mod_19_TerminalImport.PreparujDni).
'                                                Od 1.8.0 dopáruje aj dni prenesené pred pádom Accessu a razenie vyradeného zamestnanca označí
'                                                na kontrolu (vloží sa ako doteraz).
' - ZdrojeMesiaca / PridajZdroje / PopisZdrojov : Odkiaľ sa od ktorého mesiaca razí (nastavenie ZdrojeRazeni).
' - KontrolaPredUzavierkou(rok, mes, zoznam, n) : Čo má HR skontrolovať pred uzavretím mesiaca (neoverené, front, dni s dvomi zdrojmi).
' - PocetStratenych(db, rok, mes, oc, maxID)   : Prijaté razenia, ktoré už v DochadzkaImport nie sú (zmazané alebo prepísané).
' - GenerujKonfiguraciuJSON(rok)               : JSON konfigurácia (kódy, pravidlá, sviatky) bez osobných údajov.
' - VytvorVerziuKonfiguracie(autor, json)      : Uloží novú verziu konfigurácie (v2; hotový JSON možno odovzdať); vráti jej číslo (0 = bez zmeny).
' - ExportujKonfiguraciuDoSuboru(priecinok)    : Uloží aktuálnu konfiguráciu s plánom do dochs_config.json; "" pri chybe.
'===============================================================================

Public Sub ZabezpecTabulky(ByRef db As DAO.Database)
    On Error GoTo Chyba
    If Not mod_00_Common.TabulkaExistujeDB(db, "TerminalInbox") Then
        db.Execute "CREATE TABLE TerminalInbox (ID AUTOINCREMENT PRIMARY KEY, PrijateKedy DATETIME, ExterneID TEXT(50), OsobneCislo TEXT(20), " & _
                   "CasRazenia DATETIME, KodRazenia LONG, Zariadenie TEXT(30), Payload LONGTEXT, Stav TEXT(10), Chyba TEXT(255), DatumSpracovania DATETIME)", dbFailOnError
        db.Execute "CREATE INDEX idxTI_ExterneID ON TerminalInbox (ExterneID)", dbFailOnError
        db.Execute "CREATE INDEX idxTI_Stav ON TerminalInbox (Stav)", dbFailOnError
        mInboxPolia = False
    End If
    If Not mInboxPolia Then
        ' jeden pokus za reláciu; ak sa pole nepodarí pridať, razenia sa prijímajú aj bez príznaku overenia (pozri PrijmiRazenie)
        mInboxPolia = True
        If Not mod_00_Common.PoleExistujeDB(db, "TerminalInbox", "Overenie") Then db.Execute "ALTER TABLE TerminalInbox ADD COLUMN Overenie TEXT(12)", dbFailOnError
        If Not mod_00_Common.PoleExistujeDB(db, "TerminalInbox", "ZariadenieID") Then db.Execute "ALTER TABLE TerminalInbox ADD COLUMN ZariadenieID TEXT(40)", dbFailOnError
        If Not mod_00_Common.PoleExistujeDB(db, "TerminalInbox", "Kontrola") Then db.Execute "ALTER TABLE TerminalInbox ADD COLUMN Kontrola TEXT(80)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, "KonfiguraciaVerzie") Then
        db.Execute "CREATE TABLE KonfiguraciaVerzie (ID AUTOINCREMENT PRIMARY KEY, Verzia LONG, Vytvorene DATETIME, Autor TEXT(50), Obsah LONGTEXT, " & _
                   "Stav TEXT(12), DatumOdoslania DATETIME, DatumPotvrdenia DATETIME)", dbFailOnError
        db.Execute "CREATE INDEX idxKV_Verzia ON KonfiguraciaVerzie (Verzia)", dbFailOnError
    End If
    Exit Sub
Chyba:
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.ZabezpecTabulky", "ERROR", Err.Description)
End Sub

'-------------------------------------------------------------------------------
' Zapíše razenie do inboxu. Vráti ID záznamu, 0 ak ide o duplicitu (rovnaké ExterneID) alebo -1 pri chybe.
'-------------------------------------------------------------------------------
Public Function PrijmiRazenie(ByVal strExterneID As String, ByVal strOC As String, ByVal dCas As Date, ByVal lKod As Long, _
                              Optional ByVal strZariadenie As String = "", Optional ByVal strPayload As String = "", _
                              Optional ByVal strOverenie As String = "", Optional ByVal strZariadenieID As String = "") As Long
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    If Len(strExterneID) > 0 Then
        If DCount("*", "TerminalInbox", "ExterneID = " & mod_00_Common.SqlText(strExterneID)) > 0 Then Exit Function
    End If
    Set rs = db.OpenRecordset("TerminalInbox", dbOpenDynaset, dbAppendOnly)
    rs.AddNew
    rs!PrijateKedy = Now
    rs!ExterneID = Left$(strExterneID, 50)
    rs!OsobneCislo = Left$(Trim$(strOC), 20)
    rs!CasRazenia = dCas
    rs!KodRazenia = lKod
    rs!Zariadenie = Left$(strZariadenie, 30)
    If Len(strPayload) > 0 Then rs!Payload = strPayload
    If Len(strOverenie) > 0 Or Len(strZariadenieID) > 0 Then
        ' stĺpce pribudli v 1.2.0; ak ich nebolo možné pridať, razenie sa prijme aj bez príznaku
        On Error Resume Next
        rs!Overenie = Left$(strOverenie, 12)
        rs!ZariadenieID = Left$(strZariadenieID, 40)
        If Err.Number <> 0 Then
            Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.PrijmiRazenie", "WARN", "Príznak overenia zariadenia sa neuložil: " & Err.Description)
            Err.Clear
        End If
        On Error GoTo Chyba
    End If
    rs!Stav = "NOVE"
    PrijmiRazenie = rs!ID
    rs.Update
    rs.Close
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.PrijmiRazenie", "ERROR", Err.Description)
    PrijmiRazenie = -1
End Function

'-------------------------------------------------------------------------------
' Označí prijaté razenie na kontrolu (napr. v súbore z terminálu chýbalo predchádzajúce razenie). Vypíše ho kontrola pred
' uzávierkou. Vráti True, ak sa značka uložila.
'-------------------------------------------------------------------------------
Public Function OznacNaKontrolu(ByVal lID As Long, ByVal strDovod As String) As Boolean
    On Error GoTo Chyba
    CurrentDb.Execute "UPDATE TerminalInbox SET Kontrola = " & mod_00_Common.SqlText(Left$(strDovod, 80)) & " WHERE ID = " & lID & ";", dbFailOnError
    OznacNaKontrolu = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.OznacNaKontrolu", "ERROR", Err.Description)
End Function

'-------------------------------------------------------------------------------
' Zmení príznak overenia zariadenia už prijatého razenia (napr. unverified -> confirmed, keď ho vedúci potvrdil v termináli).
' Samotné razenie ani jeho spracovanie sa nemení. Vráti True, ak sa príznak zmenil.
'-------------------------------------------------------------------------------
Public Function AktualizujOverenie(ByVal strExterneID As String, ByVal strOverenie As String) As Boolean
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset
    If Len(strExterneID) = 0 Or Len(strOverenie) = 0 Then Exit Function
    Set db = CurrentDb
    If Not mod_00_Common.PoleExistujeDB(db, "TerminalInbox", "Overenie") Then Exit Function
    Set rs = db.OpenRecordset("SELECT ID, Overenie FROM TerminalInbox WHERE ExterneID = " & mod_00_Common.SqlText(strExterneID) & ";", dbOpenDynaset)
    If Not rs.EOF Then
        If Nz(rs!Overenie, "") <> Left$(strOverenie, 12) Then
            rs.Edit
            rs!Overenie = Left$(strOverenie, 12)
            rs.Update
            AktualizujOverenie = True
        End If
    End If
    rs.Close
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.AktualizujOverenie", "ERROR", Err.Description)
End Function

'-------------------------------------------------------------------------------
' Prenesie razenia so stavom NOVE do DochadzkaImport. Neznáme osobné číslo / kód -> stav CHYBA (ostáva v inboxe na riešenie).
' Rovnaké ExterneID už prenesené skôr sa nevloží druhýkrát.
'-------------------------------------------------------------------------------
Public Function SpracujInbox() As String
    Const KLUC_PAROVANIE As String = "TerminalParovanieOd"
    On Error GoTo Chyba
    Dim db As DAO.Database, rsIn As DAO.Recordset, rsOut As DAO.Recordset, rsK As DAO.Recordset
    Dim nOK As Long, nDup As Long, nChyb As Long, nUz As Long, strOC As String, strErr As String, dCas As Date, lCislo As Long, strSmer As String
    Dim dicDni As Object, strPar As String, strOd As String, nVyr As Long, bVyr As Boolean, bKontrola As Boolean, rsD As DAO.Recordset

    Set db = CurrentDb
    Set dicDni = CreateObject("Scripting.Dictionary")
    Call ZabezpecTabulky(db)
    Call mod_01_SystemInit.MigrujDatovyModel(db)

    bKontrola = mod_00_Common.PoleExistujeDB(db, "TerminalInbox", "Kontrola")
    ' značka začiatku prenosu: ostane v nastaveniach, ak Access skončí medzi vložením razení a párovaním dní; ďalší beh tie dni dopáruje
    strOd = mod_00_Common.GetNastavenie(KLUC_PAROVANIE, "0")
    If Len(strOd) = 19 Then
        Set rsD = db.OpenRecordset("SELECT DISTINCT OsobneCislo, Int(CasRazenia) AS Den FROM TerminalInbox WHERE Stav IN ('SPRACOVANE','DUPLICITA') " & _
                                   "AND CasRazenia Is Not Null AND Format(DatumSpracovania, 'yyyy\-mm\-dd hh\:nn\:ss') >= " & mod_00_Common.SqlText(strOd) & ";", dbOpenSnapshot)
        Do While Not rsD.EOF
            dicDni(CStr(Nz(rsD!OsobneCislo, "")) & "|" & Format$(CDate(rsD!Den), "yyyy\-mm\-dd")) = 1
            rsD.MoveNext
        Loop
        rsD.Close
        Call mod_00_Common.ZapisLog("SpracujInbox", "WARN", "Predošlý prenos sa nedokončil, dopárujú sa dni prenesené od " & strOd & ": " & dicDni.Count)
    ElseIf DCount("*", "TerminalInbox", "Stav = 'NOVE'") > 0 Then
        Call mod_00_Common.SetNastavenie(KLUC_PAROVANIE, Format$(Now, "yyyy\-mm\-dd hh\:nn\:ss"), "Začiatok nedokončeného prenosu razení (0 = prenos sa dokončil)")
    End If

    Set rsIn = db.OpenRecordset("SELECT * FROM TerminalInbox WHERE Stav = 'NOVE' ORDER BY CasRazenia, ID;", dbOpenDynaset)
    Set rsOut = db.OpenRecordset("DochadzkaImport", dbOpenDynaset)
    Do While Not rsIn.EOF
        strErr = ""
        strOC = Trim$(Nz(rsIn!OsobneCislo, ""))
        If IsNull(rsIn!CasRazenia) Then
            strErr = "Chýba čas razenia"
        ElseIf DCount("*", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOC)) = 0 Then
            strErr = "Neznáme osobné číslo " & strOC
        ElseIf mod_18_Uzavierka.JeUzavretyDen(strOC, rsIn!CasRazenia) Then
            ' mesiac je uzavretý (podpísaný): razenie sa nevloží, počká v inboxe; po otvorení mesiaca sa vráti na spracovanie
            rsIn.Edit: rsIn!Stav = "UZAVRETY": rsIn!Chyba = Left$("Mesiac " & Month(CDate(rsIn!CasRazenia)) & "/" & Year(CDate(rsIn!CasRazenia)) & " je uzavretý", 255)
            rsIn!DatumSpracovania = Now: rsIn.Update
            nUz = nUz + 1
            GoTo Dalsi
        Else
            Set rsK = db.OpenRecordset("SELECT CisloPreruseni, Smer FROM KodyRazeni WHERE KodRazenia = " & CLng(Nz(rsIn!KodRazenia, 0)) & ";", dbOpenSnapshot)
            If rsK.EOF Then
                strErr = "Neznámy kód razenia " & Nz(rsIn!KodRazenia, 0)
            Else
                lCislo = CLng(rsK!CisloPreruseni)
                strSmer = CStr(rsK!Smer)
            End If
            rsK.Close
        End If

        If Len(strErr) = 0 Then
            If Len(Nz(rsIn!ExterneID, "")) > 0 Then
                If DCount("*", "DochadzkaImport", "ExterneID = " & mod_00_Common.SqlText(CStr(rsIn!ExterneID))) > 0 Then
                    rsIn.Edit: rsIn!Stav = "DUPLICITA": rsIn!DatumSpracovania = Now: rsIn.Update
                    nDup = nDup + 1
                    ' razenie sa mohlo vložiť tesne pred pádom Accessu a deň ostal nespárovaný
                    dicDni(strOC & "|" & Format$(CDate(rsIn!CasRazenia), "yyyy\-mm\-dd")) = 1
                    GoTo Dalsi
                End If
            End If
            dCas = CDate(rsIn!CasRazenia)
            rsOut.AddNew
            rsOut!Datum = DateValue(dCas)
            rsOut!Cas = Hour(dCas) * 60 + Minute(dCas)
            rsOut!OsobneCislo = strOC
            rsOut!KodPrerusenia = CLng(rsIn!KodRazenia)
            rsOut!CisloPreruseni = lCislo
            rsOut!Smer = strSmer
            rsOut!Platnost = True
            rsOut!Zdroj = 0
            rsOut!ZdrojZapisu = "TERMINAL"
            rsOut!ExterneID = Nz(rsIn!ExterneID, Null)
            rsOut!Zariadenie = Nz(rsIn!Zariadenie, Null)
            rsOut!DatumZmeny = Now
            rsOut.Update
            bVyr = JeVyradenyKuDnu(strOC, dCas)
            rsIn.Edit: rsIn!Stav = "SPRACOVANE": rsIn!DatumSpracovania = Now: rsIn!Chyba = Null
            If bVyr And bKontrola Then rsIn!Kontrola = Left$(DOVOD_VYRADENY & IIf(Len(Nz(rsIn!Kontrola, "")) > 0, "; " & Nz(rsIn!Kontrola, ""), ""), 80)
            rsIn.Update
            If bVyr Then nVyr = nVyr + 1
            nOK = nOK + 1
            dicDni(strOC & "|" & Format$(dCas, "yyyy\-mm\-dd")) = 1
        Else
            rsIn.Edit: rsIn!Stav = "CHYBA": rsIn!Chyba = Left$(strErr, 255): rsIn!DatumSpracovania = Now: rsIn.Update
            nChyb = nChyb + 1
        End If
Dalsi:
        rsIn.MoveNext
    Loop
    rsIn.Close: rsOut.Close
    SpracujInbox = "Prenesené razenia: " & nOK & IIf(nVyr > 0, " (z toho vyradených zamestnancov, na kontrolu: " & nVyr & ")", "") & ", duplicity: " & nDup & ", chyby: " & nChyb & IIf(nUz > 0, ", do uzavretých mesiacov (nevložené): " & nUz, "")
    Call mod_00_Common.ZapisLog("SpracujInbox", "INFO", SpracujInbox)
    ' razenia jedného dňa mohli prísť v rôznych dávkach (kiosk, klient v Accesse, neskorá oprava): spárujú sa spolu
    strPar = mod_19_TerminalImport.PreparujDni(db, dicDni)
    If InStr(strPar, "CHYBA párovania") = 0 Then Call mod_00_Common.SetNastavenie(KLUC_PAROVANIE, "0")
    If Len(strPar) > 0 Then SpracujInbox = SpracujInbox & vbCrLf & strPar
    Exit Function
Chyba:
    SpracujInbox = "Chyba spracovania inboxu: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.SpracujInbox", "ERROR", Err.Description)
End Function

' Je zamestnanec ku dňu razenia vyradený? (rovnaké pravidlo ako pri príjme od klientov)
Private Function JeVyradenyKuDnu(ByVal strOC As String, ByVal dCas As Date) As Boolean
    If Not mod_00_Common.PoleExistujeDB(CurrentDb, "Zamestnanci", "Vyradeny") Then Exit Function
    JeVyradenyKuDnu = (DCount("*", "Zamestnanci", "OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND " & mod_15_Zamestnanci.SqlNeaktivny("", DateValue(dCas))) > 0)
End Function

Private Function PocetSql(ByRef db As DAO.Database, ByVal strSQL As String) As Long
    Dim rs As DAO.Recordset
    Set rs = db.OpenRecordset(strSQL, dbOpenSnapshot)
    If Not rs.EOF Then PocetSql = CLng(Nz(rs.Fields(0).Value, 0))
    rs.Close
End Function

' Razenia mesiaca, ktoré sa preniesli do dochádzky (stav SPRACOVANE), ale ich riadok tam už nie je. Neplatný riadok sa ráta ako prítomný.
' strOC = "" všetci zamestnanci; lMaxID > 0 = len záznamy po toto ID.
Public Function PocetStratenych(ByRef db As DAO.Database, ByVal lRok As Long, ByVal lMes As Long, ByVal strOC As String, Optional ByVal lMaxID As Long = 0) As Long
    PocetStratenych = PocetSql(db, "SELECT COUNT(*) FROM TerminalInbox AS T LEFT JOIN DochadzkaImport AS D ON T.ExterneID = D.ExterneID WHERE D.ID Is Null AND T.Stav = 'SPRACOVANE' " & _
        "AND Len(T.ExterneID) > 0 AND T.CasRazenia >= " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes, 1)) & " AND T.CasRazenia < " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes + 1, 1)) & _
        IIf(Len(strOC) > 0, " AND T.OsobneCislo = " & mod_00_Common.SqlText(strOC), "") & IIf(lMaxID > 0, " AND T.ID <= " & lMaxID & " AND Left(T.ExterneID, 3) <> 'KL-'", "") & ";")
End Function

'-------------------------------------------------------------------------------
' Čo treba skontrolovať pred uzavretím mesiaca. vZoznam = pole osobných čísel. nPoloziek = počet vecí na kontrolu (0 = nič).
' Neuzavretie nevynucuje; potvrdenie vyžaduje okno uzávierky (mod_UI_Uzavierka). Text neobsahuje mená.
'-------------------------------------------------------------------------------
Public Function KontrolaPredUzavierkou(ByVal lRok As Long, ByVal lMes As Long, ByVal vZoznam As Variant, ByRef nPoloziek As Long) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, v As Variant, strOC As String, strObd As String, strObdT As String, strOs As String, strT As String
    Dim n As Long, strPred As String, bZnep As Boolean, bUprav As Boolean, dicZoz As Object, strPrve As String, strSpol As String, strZdroje As String
    nPoloziek = 0
    Set db = CurrentDb
    If Not mod_00_Common.TabulkaExistujeDB(db, "TerminalInbox") Then Exit Function
    Call ZabezpecTabulky(db)
    strObd = "CasRazenia >= " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes, 1)) & " AND CasRazenia < " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes + 1, 1))
    strObdT = Replace(strObd, "CasRazenia", "T.CasRazenia")
    strPred = "T.CasRazenia >= " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes - 1, 1)) & " AND T.CasRazenia < " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes, 1))
    bZnep = mod_00_Common.TabulkaExistujeDB(db, "TerminalZneplatnenia")
    bUprav = mod_00_Common.TabulkaExistujeDB(db, "DochadzkaUpraveneDni")
    Set dicZoz = CreateObject("Scripting.Dictionary")

    For Each v In vZoznam
        strOC = CStr(v)
        dicZoz(strOC) = 1
        strOs = ""
        Set rs = db.OpenRecordset("SELECT T.CasRazenia, T.ExterneID FROM TerminalInbox AS T INNER JOIN DochadzkaImport AS D ON T.ExterneID = D.ExterneID " & _
                                  "WHERE T.Overenie = 'unverified' AND T.OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND " & strObdT & " AND " & _
                                  mod_00_Common.SqlPlatne("D") & " ORDER BY T.CasRazenia;", dbOpenSnapshot)
        Do While Not rs.EOF
            nPoloziek = nPoloziek + 1
            strT = ""
            If Left$(CStr(Nz(rs!ExterneID, "")), 3) = "KL-" Then
                strT = "klient"
                If mod_00_Common.TabulkaExistujeDB(db, "KlientRazenia") Then
                    strT = strT & ", " & CStr(Nz(DLookup("Poznamka", "KlientRazenia", "Stav = 'PRIJATE' AND ExterneID = " & _
                           mod_00_Common.SqlText(Mid$(CStr(rs!ExterneID), 4))), ""))
                End If
            Else
                strT = "terminál, neschválené zariadenie"
            End If
            strOs = strOs & "  neoverené razenie " & Format$(CDate(rs!CasRazenia), "yyyy\-mm\-dd hh:nn") & " (" & strT & ")" & vbCrLf
            rs.MoveNext
        Loop
        rs.Close
        If mod_00_Common.PoleExistujeDB(db, "TerminalInbox", "Kontrola") Then
            Set rs = db.OpenRecordset("SELECT T.CasRazenia, T.Kontrola FROM TerminalInbox AS T INNER JOIN DochadzkaImport AS D ON T.ExterneID = D.ExterneID " & _
                                      "WHERE T.Kontrola Is Not Null AND T.OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND " & strObdT & " AND " & _
                                      mod_00_Common.SqlPlatne("D") & " ORDER BY T.CasRazenia;", dbOpenSnapshot)
            Do While Not rs.EOF
                nPoloziek = nPoloziek + 1
                strOs = strOs & "  na kontrolu: razenie " & Format$(CDate(rs!CasRazenia), "yyyy\-mm\-dd hh:nn") & " (" & CStr(rs!Kontrola) & ")" & vbCrLf
                rs.MoveNext
            Loop
            rs.Close
        End If
        n = DCount("*", "TerminalInbox", "Stav IN ('NOVE','CHYBA') AND OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND " & strObd)
        If n > 0 Then
            nPoloziek = nPoloziek + n
            strOs = strOs & "  razenia, ktoré sa nedostali do dochádzky: " & n & " (tabuľka TerminalInbox, stav CHYBA alebo NOVE)" & vbCrLf
        End If
        n = PocetStratenych(db, lRok, lMes, strOC)
        If n > 0 Then
            nPoloziek = nPoloziek + n
            strOs = strOs & "  prijaté razenia, ktoré v dochádzke chýbajú (zmazané alebo prepísané): " & n & " (tabuľka TerminalInbox, stav SPRACOVANE)" & vbCrLf
        End If
        n = mod_22_KlientRazenia.PocetOdmietnutych(db, lRok, lMes, strOC)
        If n > 0 Then
            nPoloziek = nPoloziek + n
            strOs = strOs & "  odmietnuté razenia z klienta, ktoré sa neprijali ani neskôr: " & n & " (tabuľka KlientRazenia, priečinok chybne)" & vbCrLf
        End If
        If bZnep Then
            n = PocetSql(db, "SELECT COUNT(*) FROM TerminalZneplatnenia AS N LEFT JOIN TerminalInbox AS T ON N.ExterneID = T.ExterneID WHERE N.Stav IN ('CAKA','NEZHODA') " & _
                             "AND N.OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND ((" & strObdT & ") OR (T.ID Is Null AND Left(N.ZneplatneneUtc, 7) = '" & _
                             Format$(lRok, "0000") & "-" & Format$(lMes, "00") & "'));")
            If n > 0 Then
                nPoloziek = nPoloziek + n
                strOs = strOs & "  zneplatnenia z terminálu, ktoré sa nepoužili: " & n & " (tabuľka TerminalZneplatnenia, stav CAKA alebo NEZHODA)" & vbCrLf
            End If
        End If
        n = DCount("*", "TerminalInbox", "Stav = 'UZAVRETY' AND OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND " & Replace(strPred, "T.", ""))
        If bZnep Then
            n = n + PocetSql(db, "SELECT COUNT(*) FROM TerminalZneplatnenia AS N INNER JOIN TerminalInbox AS T ON N.ExterneID = T.ExterneID " & _
                                 "WHERE N.Stav = 'UZAVRETY' AND N.OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND " & strPred & ";")
        End If
        If n > 0 Then
            nPoloziek = nPoloziek + n
            strOs = strOs & "  razenia alebo zneplatnenia, ktoré prišli až po uzavretí predošlého mesiaca: " & n & " (stav UZAVRETY, započítajú sa až po jeho otvorení)" & vbCrLf
        End If
        If bUprav Then
            n = PocetSql(db, "SELECT COUNT(*) FROM TerminalInbox AS T, DochadzkaUpraveneDni AS U WHERE T.OsobneCislo = U.OsobneCislo AND Int(T.CasRazenia) = U.Datum " & _
                             "AND T.Stav = 'SPRACOVANE' AND T.DatumSpracovania > U.PoslednaUprava AND T.OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND " & strObdT & ";")
            If n > 0 Then
                nPoloziek = nPoloziek + n
                strOs = strOs & "  razenia, ktoré pribudli do dňa po jeho ručnej úprave: " & n & " (skontrolujte deň v editore)" & vbCrLf
            End If
        End If
        n = PocetSql(db, "SELECT COUNT(*) FROM (SELECT DISTINCT DateValue(CasRazenia) AS Den FROM TerminalInbox WHERE Left(ExterneID, 3) = 'KL-' AND Stav = 'SPRACOVANE' AND OsobneCislo = " & _
                         mod_00_Common.SqlText(strOC) & " AND " & strObd & ") AS A INNER JOIN (SELECT DISTINCT DateValue(CasRazenia) AS Den FROM TerminalInbox WHERE Left(ExterneID, 3) <> 'KL-' " & _
                         "AND Stav = 'SPRACOVANE' AND OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND " & strObd & ") AS B ON A.Den = B.Den;")
        If n > 0 Then
            ' len informácia: celý deň sa páruje spolu, preto sa nepočíta medzi položky na potvrdenie
            strOs = strOs & "  dni s razeniami z kiosku/terminálu aj z klienta: " & n & vbCrLf
        End If
        strT = mod_24_Nadcas.Upozornenia(db, strOC, lRok, lMes, n)
        nPoloziek = nPoloziek + n
        strOs = strOs & strT
        strT = mod_26_KontoVolna.UpozornenieKonta(db, strOC, lRok, lMes, n)
        nPoloziek = nPoloziek + n
        strOs = strOs & strT
        If Len(strOs) > 0 Then KontrolaPredUzavierkou = KontrolaPredUzavierkou & strOC & vbCrLf & strOs
    Next v

    n = PocetSql(db, "SELECT COUNT(*) FROM TerminalInbox AS T LEFT JOIN Zamestnanci AS Z ON T.OsobneCislo = Z.OsobneCislo WHERE T.Stav = 'CHYBA' AND Z.OsobneCislo IS NULL AND " & strObdT & ";")
    If n > 0 Then
        nPoloziek = nPoloziek + n
        strSpol = strSpol & "Razenia s neznámym osobným číslom: " & n & vbCrLf
    End If
    ' vyradený zamestnanec nemusí byť medzi uzatváranými, jeho razenia by inak nikto nevidel
    Set rs = db.OpenRecordset("SELECT T.OsobneCislo, COUNT(*) AS Pocet FROM TerminalInbox AS T INNER JOIN DochadzkaImport AS D ON T.ExterneID = D.ExterneID WHERE Left(T.Kontrola, " & _
                              Len(DOVOD_VYRADENY) & ") = " & mod_00_Common.SqlText(DOVOD_VYRADENY) & " AND " & strObdT & " AND " & mod_00_Common.SqlPlatne("D") & " GROUP BY T.OsobneCislo;", dbOpenSnapshot)
    Do While Not rs.EOF
        If Not dicZoz.Exists(CStr(Nz(rs!OsobneCislo, ""))) Then
            nPoloziek = nPoloziek + CLng(rs!Pocet)
            strSpol = strSpol & "Razenia vyradeného zamestnanca " & Nz(rs!OsobneCislo, "") & " (nie je medzi uzatváranými): " & CLng(rs!Pocet) & vbCrLf
        End If
        rs.MoveNext
    Loop
    rs.Close
    n = mod_22_KlientRazenia.PocetOdmietnutych(db, lRok, lMes, "")
    If n > 0 Then
        nPoloziek = nPoloziek + n
        strSpol = strSpol & "Odmietnuté súbory klientov bez známeho zamestnanca: " & n & " (priečinok chybne)" & vbCrLf
    End If
    strZdroje = ZdrojeMesiaca(mod_00_Common.GetNastavenie("ZdrojeRazeni", ""), lRok, lMes)
    strT = VypnutyZdrojText(db, strZdroje, strObd)
    If Len(strT) > 0 Then
        nPoloziek = nPoloziek + 1
        strPrve = strPrve & strT
    End If
    strT = ""
    If Len(strZdroje) = 0 Or InStr(strZdroje, "T") > 0 Then
        ' pri prenose dávkami rozhoduje záverečná dávka, inak čas súboru
        strT = mod_28_Davky.ChybaZaverecnejDavky(lRok, lMes)
        If Len(strT) = 0 And Not mod_28_Davky.PlatiaDavky(lRok, lMes) Then strT = PoslednyImportText(lRok, lMes)
    End If
    If Len(strT) > 0 Then
        nPoloziek = nPoloziek + 1
        strPrve = strPrve & strT & vbCrLf
    End If
    n = mod_28_Davky.PocetNepotvrdenych()
    If n > 0 Then
        nPoloziek = nPoloziek + 1
        strPrve = strPrve & "Dávky pre aplikáciu, ktoré server nepotvrdil do " & mod_28_Davky.DNI_NA_POTVRDENIE & " dní: " & n & " (karta 7, Prenos dávkami)" & vbCrLf
    End If
    n = mod_22_KlientRazenia.PocetCakajucichSuborov(lRok, lMes)
    If n > 0 Then
        nPoloziek = nPoloziek + n
        strPrve = strPrve & "Neprevzaté súbory klientov z tohto mesiaca v priečinku prijem: " & n & " (karta 7, Prijať razenia z klientov)" & vbCrLf
    End If
    ' okno uzávierky ukáže len začiatok textu: najprv to, čo platí pre celý mesiac, potom zamestnanci
    KontrolaPredUzavierkou = strPrve & strSpol & KontrolaPredUzavierkou
    Exit Function
Chyba:
    nPoloziek = nPoloziek + 1
    KontrolaPredUzavierkou = "Kontrola pred uzávierkou sa nedokončila: " & Err.Description & vbCrLf & strPrve & strSpol & KontrolaPredUzavierkou
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.KontrolaPredUzavierkou", "ERROR", Err.Description)
End Function

'-------------------------------------------------------------------------------
' ZDROJE RAZENÍ (1.10.0): odkiaľ sa od ktorého mesiaca razí. Nastavenie ZdrojeRazeni = "RRRR-MM=zdroje;RRRR-MM=zdroje", zdroje sú písmená
' T (kiosk alebo aplikácia, súbor z terminála) a K (klient v Accesse). Bez nastavenia alebo pred prvým mesiacom = "" (správa sa ako pred 1.10.0).
' Riadi len upozornenia. Razenie, ktoré príde z vypnutého zdroja, sa prijme a započíta ako vždy, kontrola pred uzávierkou naň upozorní.
'-------------------------------------------------------------------------------
Public Function ZdrojeMesiaca(ByVal strHistoria As String, ByVal lRok As Long, ByVal lMes As Long) As String
    Dim a() As String, i As Long, strYM As String, strNaj As String
    strYM = Format$(lRok, "0000") & "-" & Format$(lMes, "00")
    a = Split(strHistoria, ";")
    For i = 0 To UBound(a)
        If Mid$(a(i), 8, 1) = "=" Then
            If Left$(a(i), 7) <= strYM And Left$(a(i), 7) >= strNaj Then
                strNaj = Left$(a(i), 7)
                ZdrojeMesiaca = Mid$(a(i), 9)
            End If
        End If
    Next i
End Function

' Pridá alebo nahradí zdroje platné od mesiaca. Neskoršie naplánované zmeny ostávajú; najstaršie záznamy sa vynechajú, keď by sa text nezmestil.
Public Function PridajZdroje(ByVal strHistoria As String, ByVal lRok As Long, ByVal lMes As Long, ByVal strZdroje As String) As String
    Dim a() As String, i As Long, strYM As String, s As String, b As Boolean
    strYM = Format$(lRok, "0000") & "-" & Format$(lMes, "00")
    a = Split(strHistoria, ";")
    For i = 0 To UBound(a)
        If Mid$(a(i), 8, 1) = "=" And Left$(a(i), 7) <> strYM Then
            If Not b And Left$(a(i), 7) > strYM Then
                s = s & ";" & strYM & "=" & strZdroje
                b = True
            End If
            s = s & ";" & a(i)
        End If
    Next i
    If Not b Then s = s & ";" & strYM & "=" & strZdroje
    s = Mid$(s, 2)
    Do While Len(s) > 240
        s = Mid$(s, InStr(s, ";") + 1)
    Loop
    PridajZdroje = s
End Function

Public Function PopisZdrojov(ByVal strZdroje As String) As String
    Select Case strZdroje
        Case "TK": PopisZdrojov = "kiosk alebo aplikácia aj klient v Accesse"
        Case "T": PopisZdrojov = "len kiosk alebo aplikácia"
        Case "K": PopisZdrojov = "len klient v Accesse"
        Case Else: PopisZdrojov = "nenastavené (kontroluje sa všetko, čo sa už použilo)"
    End Select
End Function

' Razenia zo zdroja, ktorý je v mesiaci vypnutý: buď nesedí nastavenie, alebo niekde beží starý kiosk či klient.
Private Function VypnutyZdrojText(ByRef db As DAO.Database, ByVal strZdroje As String, ByVal strObd As String) As String
    Dim n As Long
    If Len(strZdroje) = 0 Then Exit Function
    If InStr(strZdroje, "T") = 0 Then
        n = PocetSql(db, "SELECT COUNT(*) FROM TerminalInbox WHERE (ExterneID Is Null OR Left(ExterneID, 3) <> 'KL-') AND " & strObd & ";")
        If n > 0 Then VypnutyZdrojText = "Razenia z kiosku alebo aplikácie: " & n & ", hoci sa z nich podľa nastavenia Zdroje razení v tomto mesiaci nerazí." & vbCrLf
    End If
    If InStr(strZdroje, "K") = 0 Then
        n = PocetSql(db, "SELECT COUNT(*) FROM TerminalInbox WHERE Left(ExterneID, 3) = 'KL-' AND " & strObd & ";")
        If n > 0 Then VypnutyZdrojText = VypnutyZdrojText & "Razenia z klienta v Accesse: " & n & ", hoci sa z neho podľa nastavenia Zdroje razení v tomto mesiaci nerazí." & vbCrLf
    End If
End Function

' Vznikol súbor s razeniami z terminálu až po skončení mesiaca? "" = áno, alebo sa terminál nepoužíva.
Private Function PoslednyImportText(ByVal lRok As Long, ByVal lMes As Long) As String
    Dim strImport As String, strSubor As String, strPrir As String, v As Variant
    If Len(mod_00_Common.GetNastavenie("TerminalOrganizationId", "")) = 0 Then Exit Function
    strImport = mod_00_Common.GetNastavenie("TerminalPoslednyImport", "")
    If Len(strImport) < 16 Then
        ' databáza spred 1.8.0: posledné razenie prijaté z terminálu
        v = DMax("PrijateKedy", "TerminalInbox", "Left(ExterneID, 3) <> 'KL-'")
        If IsNull(v) Then Exit Function
        strImport = Format$(CDate(v), "yyyy\-mm\-dd hh\:nn\:ss")
    End If
    strSubor = mod_00_Common.GetNastavenie("TerminalSuborCas_" & Format$(lRok, "0000") & Format$(lMes, "00"), "")
    strPrir = mod_00_Common.GetNastavenie("TerminalSuborCas_PRIRASTOK", "")
    If strPrir > strSubor Then strSubor = strPrir
    PoslednyImportText = TextCasuSuboru(lMes & "/" & lRok, strImport, strSubor, Format$(DateSerial(lRok, lMes + 1, 1), "yyyy\-mm\-dd hh\:nn\:ss"))
End Function

' Časy sú text RRRR-MM-DD HH:MM:SS. strSubor = kedy vznikol najnovší súbor, ktorý nesie razenia mesiaca ("" = nevie sa).
Public Function TextCasuSuboru(ByVal strMesiac As String, ByVal strImport As String, ByVal strSubor As String, ByVal strKoniec As String) As String
    If Len(strSubor) > 0 Then
        If strSubor >= strKoniec Then Exit Function
        TextCasuSuboru = "Súbor z terminálu za " & strMesiac & " vznikol " & Left$(strSubor, 16) & ", pred koncom mesiaca. Neskoršie razenia v dochádzke nie sú; importujte súbor stiahnutý po skončení mesiaca."
    ElseIf strImport < strKoniec Then
        TextCasuSuboru = "Posledný súbor z terminálu sa importoval " & Left$(strImport, 16) & ", pred koncom mesiaca. Neskoršie razenia v dochádzke nie sú; po skončení mesiaca importujte nový súbor."
    Else
        TextCasuSuboru = "Nevie sa, kedy vznikol súbor z terminálu za " & strMesiac & ", posledné razenia mesiaca môžu chýbať. Stiahnite nový a importujte ho (už prijaté razenia sa nezdvoja)."
    End If
End Function

Private Function J(ByVal s As String) As String
    J = """" & mod_00_Common.OsetriJSONText(s) & """"
End Function

Private Function JB(ByVal b As Boolean) As String
    JB = IIf(b, "true", "false")
End Function

'-------------------------------------------------------------------------------
' JSON konfigurácia pre terminál. OBSAHUJE: parametre výpočtu, číselník prerušení, kódy razení, sviatky.
' NEOBSAHUJE osobné údaje (mená, e-maily, oddelenia).
'-------------------------------------------------------------------------------
Public Function GenerujKonfiguraciuJSON(Optional ByVal iRok As Integer = 0) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, s As String, b As Boolean, r As Integer, dN As Date
    Dim dicSv As Object, dicRok As Object, k As Variant, vSv As Variant

    If iRok = 0 Then iRok = Year(Date)
    Set db = CurrentDb
    Call mod_08_UdalostiDna.ObnovParametre

    s = "{" & vbCrLf & "  ""schema_version"": 1," & vbCrLf
    s = s & "  ""config_version"": " & J(Format$(Now, "yyyy.mm.dd.hhnn")) & "," & vbCrLf
    s = s & "  ""rok"": " & iRok & "," & vbCrLf
    s = s & "  ""rules"": {" & vbCrLf
    s = s & "    ""work_window_start_min"": " & mod_08_UdalostiDna.PrmOknoOd() & "," & vbCrLf
    s = s & "    ""work_window_end_min"": " & mod_08_UdalostiDna.PrmOknoDo() & "," & vbCrLf
    s = s & "    ""full_day_obstacle_min"": " & mod_08_UdalostiDna.PrmCelodennaPrekazka() & "," & vbCrLf
    s = s & "    ""auto_lunch_trigger_min"": " & mod_08_UdalostiDna.PrmObedLimit() & "," & vbCrLf
    s = s & "    ""auto_lunch_deduct_min"": " & mod_08_UdalostiDna.PrmObedMin() & "," & vbCrLf
    s = s & "    ""auto_lunch_enabled"": " & JB(Not mod_00_Common.PravidloVypnute("AUTO_OBED_NAD_6H")) & "," & vbCrLf
    s = s & "    ""duplicate_punch_window_min"": " & mod_08_UdalostiDna.PrmDuplicitaLimit() & "," & vbCrLf
    s = s & "    ""default_daily_fund_min"": " & CLng(Val(mod_00_Common.GetNastavenie("PredvolenyFondMin", "450"))) & "," & vbCrLf
    s = s & "    ""auto_repair_mode"": " & mod_09_AutoOprava.RezimAutoOpravy() & vbCrLf
    s = s & "  }," & vbCrLf

    s = s & "  ""interruptions"": [" & vbCrLf
    If mod_00_Common.TabulkaExistujeDB(db, "CiselnikPreruseni") Then
        Dim bAuto As Boolean, bAK As Boolean
        bAuto = mod_00_Common.PoleExistujeDB(db, "CiselnikPreruseni", "AutoKoniecDoKoncaSmeny")
        Set rs = db.OpenRecordset("SELECT * FROM CiselnikPreruseni ORDER BY Cislo;", dbOpenSnapshot)
        b = True
        Do While Not rs.EOF
            If Not b Then s = s & "," & vbCrLf
            b = False
            bAK = False
            If bAuto Then bAK = CBool(Nz(rs!AutoKoniecDoKoncaSmeny, False))
            s = s & "    { ""code"": " & rs!Cislo & ", ""name"": " & J(CStr(Nz(rs!Nazov, ""))) & ", ""short_name"": " & J(CStr(Nz(rs!NazovSkratka, ""))) & _
                    ", ""start_punch_code"": " & CLng(Nz(rs!KodZaciatok, 0)) & ", ""end_punch_code"": " & CLng(Nz(rs!KodKoniec, 0)) & _
                    ", ""is_work"": " & JB(CLng(rs!Cislo) = 1) & ", ""is_lunch"": " & JB(CLng(rs!Cislo) = 7) & _
                    ", ""auto_end_of_shift"": " & JB(bAK) & " }"
            rs.MoveNext
        Loop
        rs.Close
    End If
    s = s & vbCrLf & "  ]," & vbCrLf

    s = s & "  ""punch_codes"": [" & vbCrLf
    If mod_00_Common.TabulkaExistujeDB(db, "KodyRazeni") Then
        Set rs = db.OpenRecordset("SELECT KodRazenia, CisloPreruseni, Smer, TextRazenia FROM KodyRazeni ORDER BY KodRazenia;", dbOpenSnapshot)
        b = True
        Do While Not rs.EOF
            If Not b Then s = s & "," & vbCrLf
            b = False
            s = s & "    { ""code"": " & rs!KodRazenia & ", ""interruption"": " & CLng(Nz(rs!CisloPreruseni, 0)) & ", ""direction"": " & J(CStr(Nz(rs!Smer, ""))) & ", ""label"": " & J(CStr(Nz(rs!TextRazenia, ""))) & " }"
            rs.MoveNext
        Loop
        rs.Close
    End If
    s = s & vbCrLf & "  ]," & vbCrLf

    ' voľné dni - sviatky na rok a rok + 1 (sviatok, ktorý v danom roku nie je voľný, sa neexportuje)
    Set dicSv = CreateObject("Scripting.Dictionary")
    For r = iRok To iRok + 1
        Set dicRok = mod_23_Sviatky.NacitajSviatky(db, r)
        For Each k In dicRok.Keys
            vSv = dicRok(k)
            If CBool(vSv(SV_VOLNY)) Then dicSv(Format$(DateSerial(r, CLng(k) \ 100, CLng(k) Mod 100), "yyyy-mm-dd")) = CStr(vSv(SV_NAZOV))
        Next k
    Next r
    s = s & "  ""holidays"": ["
    b = True
    For Each k In dicSv.Keys
        s = s & IIf(b, "", ", ") & "{ ""date"": " & J(CStr(k)) & ", ""name"": " & J(CStr(dicSv(k))) & " }"
        b = False
    Next k
    s = s & "]" & vbCrLf & "}"
    GenerujKonfiguraciuJSON = s
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.GenerujKonfiguraciuJSON", "ERROR", Err.Description)
    GenerujKonfiguraciuJSON = "{}"
End Function

'-------------------------------------------------------------------------------
' Porovnateľný obsah bez premenlivých polí (config_version) na zistenie, či sa konfigurácia zmenila.
'-------------------------------------------------------------------------------
Private Function BezVerzie(ByVal strJson As String) As String
    Dim p1 As Long, p2 As Long
    p1 = InStr(strJson, """config_version""")
    If p1 > 0 Then
        p2 = InStr(p1, strJson, vbCrLf)
        If p2 > p1 Then strJson = Left$(strJson, p1 - 1) & Mid$(strJson, p2)
    End If
    BezVerzie = strJson
End Function

'-------------------------------------------------------------------------------
' Uloží novú verziu konfigurácie, ak sa od poslednej uloženej zmenila. Vráti číslo novej verzie (0 = bez zmeny, -1 = chyba).
'-------------------------------------------------------------------------------
Public Function VytvorVerziuKonfiguracie(Optional ByVal strAutor As String = "", Optional ByVal strHotovyJson As String = "") As Long
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, strNovy As String, lPoslednaVerzia As Long, strPosledny As String
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strNovy = strHotovyJson
    If Len(strNovy) = 0 Then strNovy = mod_20_KonfiguraciaExport.GenerujKonfiguraciuV2JSON()
    If Len(strNovy) = 0 Then strNovy = GenerujKonfiguraciuJSON()
    lPoslednaVerzia = CLng(Nz(DMax("Verzia", "KonfiguraciaVerzie"), 0))
    If lPoslednaVerzia > 0 Then
        Set rs = db.OpenRecordset("SELECT Obsah FROM KonfiguraciaVerzie WHERE Verzia = " & lPoslednaVerzia & ";", dbOpenSnapshot)
        If Not rs.EOF Then strPosledny = CStr(Nz(rs!Obsah, ""))
        rs.Close
        If BezVerzie(strPosledny) = BezVerzie(strNovy) Then Exit Function
    End If
    Set rs = db.OpenRecordset("KonfiguraciaVerzie", dbOpenDynaset, dbAppendOnly)
    rs.AddNew
    rs!Verzia = lPoslednaVerzia + 1
    rs!Vytvorene = Now
    rs!Autor = Left$(IIf(Len(strAutor) > 0, strAutor, mod_00_Common.Uzivatel()), 50)
    rs!Obsah = strNovy
    rs!Stav = "PRIPRAVENA"
    rs.Update
    rs.Close
    VytvorVerziuKonfiguracie = lPoslednaVerzia + 1
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.VytvorVerziuKonfiguracie", "ERROR", Err.Description)
    VytvorVerziuKonfiguracie = -1
End Function

'-------------------------------------------------------------------------------
' Uloží aktuálnu konfiguráciu do súboru dochs_config.json v zadanom priečinku (dočasný prenos do terminálu).
'-------------------------------------------------------------------------------
Public Function ExportujKonfiguraciuDoSuboru(Optional ByVal strPriecinok As String = "") As String
    On Error GoTo Chyba
    Dim strCesta As String, strJson As String
    If Len(strPriecinok) = 0 Then strPriecinok = CurrentProject.Path
    If Right$(strPriecinok, 1) <> "\" Then strPriecinok = strPriecinok & "\"
    strCesta = strPriecinok & "dochs_config.json"
    strJson = mod_20_KonfiguraciaExport.GenerujKonfiguraciuV2JSON()
    If Len(strJson) = 0 Then Exit Function      ' súbor sa nezapíše (nikdy čiastočný); dôvod je v protokole a v SpravaExportu
    Call mod_00_Common.UlozUTF8Sustor(strCesta, strJson)
    Call VytvorVerziuKonfiguracie("", strJson)
    ExportujKonfiguraciuDoSuboru = strCesta
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_12_TerminalPriprava.ExportujKonfiguraciuDoSuboru", "ERROR", Err.Description)
End Function
