Attribute VB_Name = "mod_30_MojMesiac"
'@Verzia 1.0.4
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_30_MojMesiac
' POPIS: Prehľad mesiaca pre klienta na razenie v Accesse (kl_09_Mesiac). Pre každého zamestnanca zapíše <KlientPriecinok>\mesiac\<osobné číslo>\mesiac.txt
'        s aktuálnym a predošlým mesiacom. Čísla sú z rovnakého výpočtu ako výkaz (DochadzkaDni, DochadzkaIntervaly), klient nič nepočíta.
'
'        SÚKROMIE: priečinky a práva robí správca servera skriptom tools/fileserver/Nastav-Moj-Mesiac.ps1 podľa zoznamu mesiac\zamestnanci.txt, ktorý píše
'        tento modul. Skript potom zapíše mesiac\prava.txt: komu ktorý priečinok patrí. Bez zhody osobného čísla A prihlasovacieho mena v prava.txt sa
'        súbor nezapíše a starý sa zmaže, takže po zmene účtu ho nečíta pôvodný človek. HR priečinky zamestnancov nikdy nevytvára.
'
'        Tvar mesiac.txt (UTF-8, riadky CRLF, polia oddelené bodkočiarkou, časy v minútach):
'          DOCHSMESIAC;1
'          oc=9000001
'          vytvorene=2027-01-05T07:31:10
'          mesiac=2027-01;OTVORENY;2027-01-04;9450;900;960;60;8490;0;0
'                 mesiac;stav;údaje po deň (- = zatiaľ žiadne);fond mesiaca;fond, odpracované a saldo po tento deň;zostáva;nadčas s príkazom;z neho na chýbajúci fond
'                 (posledné pole od HR 2.38.0 len pri skončenom alebo uzavretom mesiaci; saldo ho už obsahuje, tak ako výkaz)
'          den=2027-01-04;450;480;30;0;HR,ODCHOD;7:00-15:30, Lekár 10:00-11:00
'                 deň;fond;odpracované;saldo;nadčas;príznaky;text      (dni patria k poslednému riadku mesiac)
'          #END
'        Príznaky: ODCHOD, PRICHOD, NAVRAT, ZACIATOK (chýba razenie), DVOJITY, PRAZDNY (pracovný deň bez razenia), HR (deň upravila HR), AUTO (doplnené).
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - JePripraveny()                 : Priečinok mesiac na serveri existuje, prehľady sa majú zverejňovať.
' - ZverejniVsetkych()             : Všetci zamestnanci; vráti riadok do súhrnu ("" = nie je nastavené).
' - ZverejniZoznam(oc())           : Len vybraní (po uzávierke, otvorení mesiaca a po úprave dňa).
' - DennePriStarte()               : Raz denne, keď sa prehľady ešte dnes nezverejnili.
' - StavPriecinka()                : Text pre správcu na karte 7.
' - LoginZPrav(text, oc)           : ČISTÁ: komu patrí priečinok podľa prava.txt ("" = nikomu alebo súbor neplatí).
' - PriznakyDna(...), RiadokDna(...), RiadokMesiaca(...), PridajUsek(...) : ČISTÉ: časti súboru.
'===============================================================================

Private Const HLAVICKA As String = "DOCHSMESIAC;1"
Private Const HLAVICKA_PRAV As String = "DOCHSPRAVA;1"
Private Const HLAVICKA_ZOZNAMU As String = "DOCHSZOZNAM;1"
Private Const KONIEC As String = "#END"
Private Const SUBOR As String = "mesiac.txt"

'===============================================================================
' Čisté funkcie
'===============================================================================
Private Function PlatneMeno(ByVal s As String, ByVal lMax As Long, ByVal strDalsie As String) As Boolean
    Dim i As Long, c As Long
    If Len(s) < 1 Or Len(s) > lMax Then Exit Function
    For i = 1 To Len(s)
        c = AscW(Mid$(s, i, 1))
        If Not ((c >= 48 And c <= 57) Or (c >= 65 And c <= 90) Or (c >= 97 And c <= 122)) Then
            If InStr(1, strDalsie, Mid$(s, i, 1), vbBinaryCompare) = 0 Then Exit Function
        End If
    Next i
    PlatneMeno = True
End Function

Public Function LoginZPrav(ByVal strText As String, ByVal strOC As String) As String
    Dim a() As String, p() As String, i As Long, n As Long, s As String
    strText = Replace(strText, vbCr, "")
    If Len(strText) > 0 Then If (AscW(Left$(strText, 1)) And &HFFFF&) = &HFEFF& Then strText = Mid$(strText, 2)
    Do While Right$(strText, 1) = vbLf
        strText = Left$(strText, Len(strText) - 1)
    Loop
    If Len(strText) = 0 Then Exit Function
    a = Split(strText, vbLf)
    n = UBound(a)
    If n < 1 Then Exit Function
    If a(0) <> HLAVICKA_PRAV Or a(n) <> KONIEC Then Exit Function
    For i = 1 To n - 1
        p = Split(a(i), ";")
        If UBound(p) = 1 Then
            If p(0) = strOC Then
                ' to isté číslo dvakrát: nevie sa, komu priečinok patrí
                If Len(s) > 0 Then Exit Function
                s = LCase$(Trim$(p(1)))
            End If
        End If
    Next i
    LoginZPrav = s
End Function

Private Function CasHM(ByVal l As Long) As String
    CasHM = (l \ 60) & ":" & Right$("0" & (l Mod 60), 2)
End Function

Private Function CistyText(ByVal s As String) As String
    CistyText = Trim$(Replace(Replace(Replace(s, ";", ","), vbCr, " "), vbLf, " "))
End Function

' Pridá úsek dňa: práca len časom, prerušenie názvom a časom, celodenné prerušenie len názvom
Public Function PridajUsek(ByVal strText As String, ByVal lCislo As Long, ByVal strNazov As String, ByVal lZac As Long, ByVal lKon As Long, ByVal bCelyDen As Boolean) As String
    Dim s As String
    If lCislo <> 1 Then s = CistyText(strNazov)
    If lCislo = 1 Or Not bCelyDen Then s = s & IIf(Len(s) > 0, " ", "") & CasHM(lZac) & "-" & CasHM(lKon)
    PridajUsek = strText & IIf(Len(strText) > 0, ", ", "") & s
End Function

' strAn = kódy z DochadzkaDni.Anomalia
Public Function PriznakyDna(ByVal strAn As String, ByVal bHR As Boolean, ByVal bAuto As Boolean, ByVal bPrazdny As Boolean) As String
    Dim v As Variant, p() As String, s As String
    For Each v In Array("NEUKONCENA_PRACA=ODCHOD", "ODCHOD_BEZ_PRICHODU=PRICHOD", "NEUKONCENE_PRERUSENIE=NAVRAT", "OPAKOVANE_PRERUSENIE=NAVRAT", "ODCHOD_Z_OBEDU=NAVRAT", "KONIEC_BEZ_ZACIATKU=ZACIATOK", "DVOJITY_PRICHOD=DVOJITY")
        p = Split(CStr(v), "=")
        If InStr(1, "," & strAn & ",", "," & p(0) & ",", vbBinaryCompare) > 0 And InStr(1, "," & s & ",", "," & p(1) & ",", vbBinaryCompare) = 0 Then s = s & IIf(Len(s) > 0, ",", "") & p(1)
    Next v
    If bPrazdny Then s = s & IIf(Len(s) > 0, ",", "") & "PRAZDNY"
    If bHR Then s = s & IIf(Len(s) > 0, ",", "") & "HR"
    If bAuto Then s = s & IIf(Len(s) > 0, ",", "") & "AUTO"
    PriznakyDna = s
End Function

' Odchod bez návratu z obeda nie je chyba v plnom dni ani v dni, ktorý už HR upravila (rovnako ako na karte 3).
Public Function BezVybavenehoObeda(ByVal strAn As String, ByVal bHR As Boolean, ByVal lFond As Long, ByVal lOdpr As Long) As String
    Dim s As String
    BezVybavenehoObeda = strAn
    If Not (bHR Or (lFond > 0 And lOdpr >= lFond)) Then Exit Function
    s = Replace("," & strAn & ",", ",ODCHOD_Z_OBEDU,", ",")
    If Len(s) > 2 Then BezVybavenehoObeda = Mid$(s, 2, Len(s) - 2) Else BezVybavenehoObeda = ""
End Function

Public Function RiadokDna(ByVal strDen As String, ByVal lFond As Long, ByVal lOdpr As Long, ByVal lSaldo As Long, ByVal lNadcas As Long, ByVal strPriznaky As String, ByVal strText As String) As String
    RiadokDna = "den=" & strDen & ";" & lFond & ";" & lOdpr & ";" & lSaldo & ";" & lNadcas & ";" & strPriznaky & ";" & CistyText(strText)
End Function

Public Function RiadokMesiaca(ByVal strMes As String, ByVal bUzavrety As Boolean, ByVal strDo As String, ByVal lFond As Long, ByVal lFondDo As Long, ByVal lOdprDo As Long, _
                              ByVal lSaldoDo As Long, ByVal lZostava As Long, ByVal lNadcas As Long, ByVal lNaFond As Long) As String
    RiadokMesiaca = "mesiac=" & strMes & ";" & IIf(bUzavrety, "UZAVRETY", "OTVORENY") & ";" & strDo & ";" & lFond & ";" & lFondDo & ";" & lOdprDo & ";" & lSaldoDo & ";" & _
                    IIf(lZostava > 0, lZostava, 0) & ";" & lNadcas & ";" & lNaFond
End Function

'===============================================================================
' Priečinky
'===============================================================================
Private Function Zaklad() As String
    Dim s As String
    s = Trim$(mod_00_Common.GetNastavenie("KlientPriecinok", ""))
    Do While Len(s) > 3 And Right$(s, 1) = "\"
        s = Left$(s, Len(s) - 1)
    Loop
    If Len(s) > 0 Then Zaklad = s & "\mesiac"
End Function

Private Function JePriecinok(ByVal strP As String) As Boolean
    On Error GoTo Chyba
    If Len(strP) = 0 Then Exit Function
    JePriecinok = ((GetAttr(strP) And vbDirectory) = vbDirectory)
    Exit Function
Chyba:
    JePriecinok = False
End Function

Private Function JeSubor(ByVal strC As String) As Boolean
    On Error GoTo Chyba
    JeSubor = ((GetAttr(strC) And vbDirectory) = 0)
    Exit Function
Chyba:
    JeSubor = False
End Function

Public Function JePripraveny() As Boolean
    JePripraveny = JePriecinok(Zaklad())
End Function

Private Function CitajText(ByVal strC As String) As String
    Dim st As Object
    On Error GoTo Chyba
    If Not JeSubor(strC) Then Exit Function
    Set st = CreateObject("ADODB.Stream")
    st.Type = 2: st.Charset = "utf-8": st.Open
    st.LoadFromFile strC
    CitajText = st.ReadText
    st.Close
    Exit Function
Chyba:
    CitajText = ""
End Function

' Zapíše súbor pod dočasným názvom a vymení ho; False = nepodarilo sa (starý ostáva, ak sa nedal nahradiť)
Private Function ZapisSubor(ByVal strC As String, ByVal strText As String) As Boolean
    On Error GoTo Chyba
    Call mod_00_Common.UlozUTF8Sustor(strC & ".tmp", strText)
    If JeSubor(strC) Then Kill strC
    Name strC & ".tmp" As strC
    ZapisSubor = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_30_MojMesiac.ZapisSubor", "WARN", "Súbor " & strC & " sa nepodarilo zapísať: " & Err.Description)
End Function

Private Sub ZmazSubor(ByVal strC As String)
    On Error Resume Next
    If JeSubor(strC) Then
        Kill strC
        If Err.Number <> 0 Then Call mod_00_Common.ZapisLog("mod_30_MojMesiac.ZmazSubor", "WARN", "Súbor " & strC & " sa nepodarilo zmazať: " & Err.Description)
    End If
End Sub

'===============================================================================
' Obsah
'===============================================================================
' Posledný deň, za ktorý sú údaje úplné: deň pred posledným príjmom razení z klientov (dnešok sa preberá až zajtra)
Private Function PoslednyDen() As Date
    Dim s As String, d As Date
    PoslednyDen = DateAdd("d", -1, Date)
    s = mod_00_Common.GetNastavenie("KlientPoslednyPrijem", "")
    If Len(s) < 10 Then Exit Function
    d = DateSerial(CInt(Val(Mid$(s, 1, 4))), CInt(Val(Mid$(s, 6, 2))), CInt(Val(Mid$(s, 9, 2))))
    If mod_00_Common.GetNastavenie("KlientAjDnesne", "0") <> "1" Then d = DateAdd("d", -1, d)
    If d < PoslednyDen Then PoslednyDen = d
End Function

' Čísla celodenných prerušení (dovolenka, PN) v tvare ",8,11,"
Private Function Celodenne(ByRef db As DAO.Database) As String
    Dim rs As DAO.Recordset, s As String
    s = ","
    If mod_00_Common.PoleExistujeDB(db, "CiselnikPreruseni", "LenCelyDen") Then
        Set rs = db.OpenRecordset("SELECT Cislo FROM CiselnikPreruseni WHERE LenCelyDen = True;", dbOpenSnapshot)
        Do While Not rs.EOF
            s = s & CLng(rs!Cislo) & ","
            rs.MoveNext
        Loop
        rs.Close
    End If
    Celodenne = s
End Function

' Riadky jedného mesiaca. Otvorený mesiac sa najprv prepočíta rovnako ako výkaz.
Private Function CastMesiaca(ByRef db As DAO.Database, ByVal strOC As String, ByVal lRok As Long, ByVal lMes As Long, ByVal dPosl As Date, ByVal strCele As String) As String
    Dim rs As DAO.Recordset, strKrit As String, strDni As String, usek(1 To 31) As String, raz(1 To 31) As String, cely(1 To 31) As Boolean, bC As Boolean, bUz As Boolean, d As Date, dDo As Date, i As Long
    Dim lFond As Long, lFondDo As Long, lOdprDo As Long, lSaldoDo As Long, lSaldo As Long, lNad As Long, f As Long, o As Long, b As Long, nd As Long, strP As String, strT As String
    Dim bPrazdny As Boolean, bAuto As Boolean, bHR As Boolean, bPoleA As Boolean, bPoleO As Boolean, strAn As String, dZac As Date, dKon As Date, lNaFond As Long

    bUz = mod_18_Uzavierka.JeUzavrety(strOC, lRok, lMes)
    If Not bUz Then Call modMesaatnaDochadzka.PrepocitajMesiac(db, strOC, CInt(lRok), CInt(lMes))
    dZac = DateSerial(lRok, lMes, 1)
    dKon = DateSerial(lRok, lMes + 1, 0)
    dDo = IIf(bUz Or dPosl > dKon, dKon, dPosl)
    strKrit = "OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Datum >= " & mod_00_Common.SqlDatum(dZac) & " AND Datum < " & mod_00_Common.SqlDatum(DateSerial(lRok, lMes + 1, 1))

    Set rs = db.OpenRecordset("SELECT Datum, CisloPreruseni, NazovPreruseni, ZaciatokMin, KoniecMin FROM DochadzkaIntervaly WHERE " & strKrit & " ORDER BY Datum, Poradie;", dbOpenSnapshot)
    Do While Not rs.EOF
        i = Day(CDate(rs!Datum))
        bC = (InStr(1, strCele, "," & CLng(Nz(rs!CisloPreruseni, 1)) & ",", vbBinaryCompare) > 0)
        If bC Then cely(i) = True
        usek(i) = PridajUsek(usek(i), CLng(Nz(rs!CisloPreruseni, 1)), CStr(Nz(rs!NazovPreruseni, "")), CLng(Nz(rs!ZaciatokMin, 0)), CLng(Nz(rs!KoniecMin, 0)), bC)
        rs.MoveNext
    Loop
    rs.Close
    ' samotné razenia sú potrebné len v dňoch, kde sa z nich nedal zostaviť celý deň
    Set rs = db.OpenRecordset("SELECT D.Datum, D.Cas, K.TextRazenia FROM DochadzkaImport AS D LEFT JOIN KodyRazeni AS K ON D.KodPrerusenia = K.KodRazenia WHERE " & _
                              Replace(strKrit, "OsobneCislo", "D.OsobneCislo", 1, 1) & " AND " & mod_00_Common.SqlPlatne("D") & " ORDER BY D.Datum, D.Cas, D.ID;", dbOpenSnapshot)
    Do While Not rs.EOF
        i = Day(CDate(rs!Datum))
        raz(i) = raz(i) & IIf(Len(raz(i)) > 0, ", ", "") & CasHM(CLng(Nz(rs!Cas, 0))) & " " & CistyText(CStr(Nz(rs!TextRazenia, "razenie")))
        rs.MoveNext
    Loop
    rs.Close

    bPoleA = mod_00_Common.PoleExistujeDB(db, "DochadzkaDni", "Anomalia")
    bPoleO = mod_00_Common.PoleExistujeDB(db, "DochadzkaDni", "AutoOprava")
    Set rs = db.OpenRecordset("SELECT * FROM DochadzkaDni WHERE " & strKrit & " ORDER BY Datum;", dbOpenSnapshot)
    Do While Not rs.EOF
        d = CDate(rs!Datum)
        i = Day(d)
        f = CLng(Nz(rs!DennyFondMin, 0)): o = CLng(Nz(rs!OdpracovaneMin, 0)): b = CLng(Nz(rs!SaldoMin, 0)): nd = CLng(Nz(rs!UznanyNadcasMin, 0))
        lFond = lFond + f: lSaldo = lSaldo + b: lNad = lNad + nd
        If d <= dDo Then lFondDo = lFondDo + f: lOdprDo = lOdprDo + o: lSaldoDo = lSaldoDo + b
        ' budúce dni len vtedy, keď na nich už niečo je (dovolenka); dni po poslednom príjme ešte nie sú úplné
        If (d <= dDo And (f > 0 Or Len(raz(i)) > 0)) Or (d > dDo And cely(i)) Then
            strAn = "": bAuto = False
            If bPoleA Then strAn = CStr(Nz(rs!Anomalia, ""))
            If bPoleO Then bAuto = CBool(Nz(rs!AutoOprava, False))
            bPrazdny = (f > 0 And o = 0 And Len(raz(i)) = 0 And Len(usek(i)) = 0)
            bHR = mod_05_UI_AttendanceEditor.Ed_JeDenRucneUpraveny(strOC, d)
            strP = PriznakyDna(BezVybavenehoObeda(strAn, bHR, f, o), bHR, bAuto, bPrazdny)
            strT = usek(i)
            If Len(raz(i)) > 0 And (Len(strT) = 0 Or InStr(1, strP, "ODCHOD", vbBinaryCompare) > 0 Or InStr(1, strP, "PRICHOD", vbBinaryCompare) > 0 Or InStr(1, strP, "NAVRAT", vbBinaryCompare) > 0 Or _
               InStr(1, strP, "ZACIATOK", vbBinaryCompare) > 0 Or InStr(1, strP, "DVOJITY", vbBinaryCompare) > 0) Then strT = strT & IIf(Len(strT) > 0, " | ", "") & "razenia: " & raz(i)
            strDni = strDni & RiadokDna(Format$(d, "yyyy\-mm\-dd"), f, o, b, nd, strP, strT) & vbCrLf
        End If
        rs.MoveNext
    Loop
    rs.Close
    ' nariadený nadčas, ktorým sa po konci mesiaca kryje chýbajúci fond: bez neho by saldo nesedelo s výkazom
    If dDo = dKon Then lNaFond = mod_24_Nadcas.NadcasNaFond(strOC, lRok, lMes)
    CastMesiaca = RiadokMesiaca(Format$(dZac, "yyyy\-mm"), bUz, IIf(dDo < dZac, "-", Format$(dDo, "yyyy\-mm\-dd")), lFond, lFondDo, lOdprDo, lSaldoDo + lNaFond, -(lSaldo + lNaFond), lNad, lNaFond) & vbCrLf & strDni
End Function

Private Function TextZamestnanca(ByRef db As DAO.Database, ByVal strOC As String, ByVal dPosl As Date, ByVal strCele As String) As String
    Dim dM As Date
    dM = DateSerial(Year(Date), Month(Date) - 1, 1)
    TextZamestnanca = HLAVICKA & vbCrLf & "oc=" & strOC & vbCrLf & "vytvorene=" & Format$(Now, "yyyy\-mm\-dd") & "T" & Format$(Now, "hh\:nn\:ss") & vbCrLf & _
                      CastMesiaca(db, strOC, Year(Date), Month(Date), dPosl, strCele) & CastMesiaca(db, strOC, Year(dM), Month(dM), dPosl, strCele) & KONIEC & vbCrLf
End Function

'===============================================================================
' Zverejnenie
'===============================================================================
' Zoznam pre skript správcu servera: komu treba urobiť priečinok. Prepíše sa, len keď sa zmenil.
Private Sub ZapisZoznam(ByVal strZ As String, ByVal strText As String)
    Dim strNovy As String
    strNovy = HLAVICKA_ZOZNAMU & vbCrLf & strText & KONIEC & vbCrLf
    ' UlozUTF8Sustor pridá na koniec ešte jeden riadok
    If CitajText(strZ & "\zamestnanci.txt") <> strNovy & vbCrLf Then Call ZapisSubor(strZ & "\zamestnanci.txt", strNovy)
End Sub

' strLen = "" všetci, inak osobné čísla v tvare "|9000001|9000002|"
Private Function Zverejni(ByVal strLen As String) As String
    Dim db As DAO.Database, rs As DAO.Recordset, strZ As String, strOC As String, strLogin As String, strPrava As String, strZoznam As String, strPlatni As String, strPr As String
    Dim nOk As Long, nBez As Long, strBez As String, nChyb As Long, dPosl As Date, strCele As String, fso As Object, o As Object, dicLogin As Object
    On Error GoTo Chyba
    strZ = Zaklad()
    If Not JePriecinok(strZ) Then Exit Function
    Set db = CurrentDb
    Set dicLogin = CreateObject("Scripting.Dictionary")
    strPrava = CitajText(strZ & "\prava.txt")
    dPosl = PoslednyDen()
    strCele = Celodenne(db)
    strPlatni = "|"
    Call mod_08_UdalostiDna.ObnovParametre
    DoCmd.Hourglass True
    Set rs = db.OpenRecordset("SELECT OsobneCislo, LoginAD FROM Zamestnanci WHERE LoginAD Is Not Null AND OsobneCislo Is Not Null" & mod_15_Zamestnanci.SqlVynechVyradenych("OsobneCislo", Date) & " ORDER BY OsobneCislo;", dbOpenSnapshot)
    ' účet pri dvoch osobných číslach: nedá sa povedať, koho údaje smie čítať
    Do While Not rs.EOF
        strLogin = LCase$(Trim$(CStr(rs!LoginAD)))
        dicLogin(strLogin) = CLng(Nz(dicLogin(strLogin), 0)) + 1
        rs.MoveNext
    Loop
    If Not (rs.BOF And rs.EOF) Then rs.MoveFirst
    Do While Not rs.EOF
        strOC = Trim$(CStr(rs!OsobneCislo))
        strLogin = LCase$(Trim$(CStr(rs!LoginAD)))
        If PlatneMeno(strOC, 20, "") And PlatneMeno(strLogin, 64, "._-") And CLng(dicLogin(strLogin)) = 1 Then
            strZoznam = strZoznam & strOC & ";" & strLogin & vbCrLf
            strPr = strZ & "\" & strOC
            If LoginZPrav(strPrava, strOC) = strLogin And JePriecinok(strPr) Then
                strPlatni = strPlatni & strOC & "|"
                If Len(strLen) = 0 Or InStr(1, strLen, "|" & strOC & "|", vbBinaryCompare) > 0 Then
                    SysCmd acSysCmdSetStatus, "Prehľady pre zamestnancov: " & strOC
                    If ZapisSubor(strPr & "\" & SUBOR, TextZamestnanca(db, strOC, dPosl, strCele)) Then nOk = nOk + 1 Else nChyb = nChyb + 1
                End If
            Else
                nBez = nBez + 1
                If nBez <= 5 Then strBez = strBez & IIf(nBez > 1, ", ", "") & strOC
            End If
        End If
        rs.MoveNext
    Loop
    rs.Close
    Call ZapisZoznam(strZ, strZoznam)
    ' kto už nemá mať prehľad (vyradený, iný účet, bez práv), tomu sa starý súbor zmaže
    Set fso = CreateObject("Scripting.FileSystemObject")
    For Each o In fso.GetFolder(strZ).SubFolders
        If InStr(1, strPlatni, "|" & o.Name & "|", vbTextCompare) = 0 Then Call ZmazSubor(strZ & "\" & o.Name & "\" & SUBOR)
    Next o
    SysCmd acSysCmdClearStatus
    DoCmd.Hourglass False
    Zverejni = "Môj mesiac v klientovi: zverejnený, zamestnancov: " & nOk & "." & vbCrLf
    If nBez > 0 Then Zverejni = Zverejni & "Zatiaľ bez prehľadu: " & strBez & IIf(nBez > 5, " a ďalší (" & nBez & ")", "") & ". Sprístupní im ho správca servera (skript Nastav-Moj-Mesiac.ps1). Razenia to neovplyvňuje." & vbCrLf
    If nChyb > 0 Then Zverejni = Zverejni & "SKONTROLUJTE: " & nChyb & " prehľadov sa nepodarilo zapísať, skúsi sa to znova nabudúce." & vbCrLf
    Call mod_00_Common.ZapisLog("mod_30_MojMesiac.Zverejni", "INFO", "Prehľady: zapísané " & nOk & ", bez práv " & nBez & ", chyby " & nChyb)
    Exit Function
Chyba:
    Zverejni = "SKONTROLUJTE: prehľady pre zamestnancov sa nezverejnili (" & Err.Description & ")." & vbCrLf
    Call mod_00_Common.ZapisLog("mod_30_MojMesiac.Zverejni", "ERROR", Err.Description)
    On Error Resume Next
    SysCmd acSysCmdClearStatus
    DoCmd.Hourglass False
End Function

Public Function ZverejniVsetkych() As String
    ZverejniVsetkych = Zverejni("")
    If Len(ZverejniVsetkych) > 0 Then Call mod_00_Common.SetNastavenie("MesiacPoslednyDen", Format$(Date, "yyyy\-mm\-dd"), "Môj mesiac v klientovi: deň posledného zverejnenia pre všetkých")
End Function

Public Sub ZverejniZoznam(ByVal vOC As Variant)
    Dim v As Variant, s As String
    If Not JePripraveny() Then Exit Sub
    s = "|"
    For Each v In vOC
        s = s & Trim$(CStr(v)) & "|"
    Next v
    If Len(s) > 1 Then Call Zverejni(s)
End Sub

Public Sub DennePriStarte()
    On Error GoTo Chyba
    If CLng(mod_UI_Spolocne.TVGet("DochTest", 0)) = 1 Then Exit Sub
    If Not Application.UserControl Then Exit Sub
    If mod_00_Common.GetNastavenie("MesiacPoslednyDen", "") = Format$(Date, "yyyy\-mm\-dd") Then Exit Sub
    If JePripraveny() Then Call ZverejniVsetkych
    Exit Sub
Chyba:
    Call mod_00_Common.ZapisLog("mod_30_MojMesiac.DennePriStarte", "ERROR", Err.Description)
End Sub

Public Function StavPriecinka() As String
    If JePripraveny() Then
        StavPriecinka = ZverejniVsetkych()
    Else
        StavPriecinka = "Môj mesiac v klientovi: vypnutý. Zapne ho správca servera (Nastav-Moj-Mesiac.ps1)." & vbCrLf
    End If
End Function
