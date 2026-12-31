Attribute VB_Name = "mod_27_UdajePreAplikaciu"
'@Verzia 1.3.1
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_27_UdajePreAplikaciu
' POPIS: Súbor dochs_closures.json pre aplikáciu na razenie (kontrakt 1.12.0, smer Access -> terminál):
'          - uzávierky mesiacov: stav, súčty, čísla po dňoch a zoznam razení z terminála, ktoré Access zarátal,
'          - neprítomnosti na celé dni (prerušenia s príznakom Len celý deň, napr. dovolenka a nemoc), ktoré vznikli alebo sa
'            zmenili v Accesse. Čo prišlo z aplikácie a HR to nezmenila, sa neposiela, aby sa nič nezapočítalo dvakrát.
'          - platné razenia z klienta v Accesse (1.1.0), aby ich zamestnanec videl v aplikácii a na kiosku. Časť sa pridá, len keď
'            HR z klienta aspoň jedno razenie prijala.
'          - dni s platným príkazom na nadčas (1.2.0): len osobné číslo a deň, nikdy číslo spisu ani dôvod. Časť sa pridá, len keď HR
'            niekedy príkaz zadala; zrušený príkaz v nej nie je, takže v aplikácii zmizne.
'          - dni ručne upravené v editore dochádzky (1.3.0) celé tak, ako platia: všetky razenia, čísla dňa a zrušené razenia z aplikácie.
'            Kto a prečo deň zmenil, sa neposiela. Časť sa pridá, len keď HR aspoň raz deň upravila; vrátený pôvodný deň v nej nie je.
'        Súbor obsahuje všetko od zvoleného mesiaca a len zamestnancov, ktorí už razili cez aplikáciu, kiosk alebo klienta. Zamestnanec
'        je len osobné číslo (číslo SAP). Druh neprítomnosti je údaj o zdraví: súbor sa po nahratí má zmazať.
'        Čísla uzavretého mesiaca sa neprepočítavajú, berú sa z tabuliek výpočtu; mesiac, ktorý sa od uzavretia zmenil
'        (mod_18_Uzavierka.OverIntegritu), sa do súboru nedá a vypíše sa v správe.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - ExportujUdaje(priecinok, rok, mes) : Zapíše dochs_closures.json; vráti cestu alebo "" (dôvod je v SpravaUdajov).
' - GenerujUdajeJSON(rok, mes)         : Zostaví text súboru; pri chybe "" (nikdy čiastočný).
' - SpravaUdajov()                     : Čo súbor obsahuje a čo sa vynechalo.
' - MinutyCelodennych(...)             : Započítané minúty celodenných druhov dňa z intervalov (najviac denný fond).
'===============================================================================

Private Const MAX_MESIACOV As Long = 24
Private Const NAST_UPRAVENE As String = "UdajeUpraveneDni"     ' 1 = súbor už raz niesol dni upravené v HR, prázdny zoznam ich v aplikácii zruší

Private mSprava As String

Public Function SpravaUdajov() As String
    SpravaUdajov = mSprava
End Function

Private Sub Vynechane(ByVal strText As String)
    mSprava = mSprava & "Vynechané: " & strText & vbCrLf
End Sub

Private Function MesText(ByVal lYM As Long) As String
    MesText = Format$((lYM - 1) \ 12, "0000") & "-" & Format$((lYM - 1) Mod 12 + 1, "00")
End Function

Private Function CasText(ByVal d As Date) As String
    CasText = Format$(d, "yyyy\-mm\-dd") & "T" & Format$(d, "hh\:nn\:ss")
End Function

' Tvar uuid (razenia z klienta v Accesse majú predponu KL- a terminál ich nepozná).
Private Function JeUuid(ByVal s As String) As Boolean
    Dim i As Long, c As String
    If Len(s) <> 36 Then Exit Function
    For i = 1 To 36
        c = LCase$(Mid$(s, i, 1))
        If i = 9 Or i = 14 Or i = 19 Or i = 24 Then
            If c <> "-" Then Exit Function
        ElseIf InStr("0123456789abcdef", c) = 0 Then
            Exit Function
        End If
    Next i
    JeUuid = True
End Function

'-------------------------------------------------------------------------------
' Započítané minúty jedného celodenného druhu z intervalov dňa. bJe = interval tohto druhu v dni je (aj keď sa nezapočítava).
' Spolu s už započítanými minútami (lUz) nikdy viac než denný fond.
'-------------------------------------------------------------------------------
Public Function MinutyCelodennych(ByRef r As TVysledokDna, ByVal lCislo As Long, ByVal lFond As Long, ByVal lUz As Long, ByRef bJe As Boolean) As Long
    Dim i As Long, t As Long
    bJe = False
    For i = 1 To r.nIv
        If r.Iv(i).Cislo = lCislo Then
            bJe = True
            t = t + mod_08_UdalostiDna.TrvanieIntervalu(lCislo, r.Iv(i).Zac, r.Iv(i).Kon, lFond)
        End If
    Next i
    If t > lFond - lUz Then t = lFond - lUz
    If t < 0 Then t = 0
    MinutyCelodennych = t
End Function

'-------------------------------------------------------------------------------
' Zoznam čísel prerušení s príznakom Len celý deň ("8,11"); prázdny, ak žiadne nie je.
'-------------------------------------------------------------------------------
Private Function CelodenneCisla(ByRef db As DAO.Database) As String
    Dim rs As DAO.Recordset, s As String
    If Not mod_00_Common.PoleExistujeDB(db, "CiselnikPreruseni", "LenCelyDen") Then Exit Function
    Set rs = db.OpenRecordset("SELECT Cislo FROM CiselnikPreruseni WHERE LenCelyDen = True AND Cislo >= 2 AND Cislo <> 7 ORDER BY Cislo;", dbOpenSnapshot)
    Do While Not rs.EOF
        s = s & IIf(Len(s) > 0, ",", "") & CLng(rs!Cislo)
        rs.MoveNext
    Loop
    rs.Close
    CelodenneCisla = s
End Function

'-------------------------------------------------------------------------------
' Zamestnanci s aspoň jedným prijatým razením z terminála alebo z klienta: osobné číslo Accessu -> číslo v aplikácii.
' Kto nerazil, toho údaje sa do súboru nedostanú. Číslo bez účtu aplikácia preskočí a pri nahratí vypíše. Dve osoby s rovnakým číslom v aplikácii sa vynechajú obe.
'-------------------------------------------------------------------------------
Private Function OsobyAplikacie(ByRef db As DAO.Database) As Object
    Dim rs As DAO.Recordset, dic As Object, dicMapa As Object, dicPN As Object, strOC As String, strPN As String
    Set dic = CreateObject("Scripting.Dictionary")
    Set dicPN = CreateObject("Scripting.Dictionary")
    Set dicMapa = mod_20_KonfiguraciaExport.MapaOsobDoTerminalu(db)
    Set rs = db.OpenRecordset("SELECT DISTINCT OsobneCislo FROM TerminalInbox WHERE OsobneCislo Is Not Null;", dbOpenSnapshot)
    Do While Not rs.EOF
        strOC = Trim$(CStr(rs!OsobneCislo))
        strPN = mod_32_CislaAplikacie.CisloPreAplikaciu(dicMapa, strOC)
        If Len(strPN) = 0 And Len(strOC) > 0 Then
            Call Vynechane("zamestnanec " & strOC & " nemá číslo pre aplikáciu (karta 7, Čísla pre aplikáciu)")
        ElseIf Not mod_20_KonfiguraciaExport.PlatneOC(strPN) Then
            If Len(strOC) > 0 Then Call Vynechane("zamestnanec " & strOC & " (osobné číslo smie mať len písmená a číslice, najviac 20 znakov)")
        ElseIf dicPN.Exists(strPN) Then
            Call Vynechane("zamestnanci " & CStr(dicPN(strPN)) & " a " & strOC & " majú v aplikácii rovnaké číslo")
            If dic.Exists(CStr(dicPN(strPN))) Then dic.Remove CStr(dicPN(strPN))
        ElseIf Not dic.Exists(strOC) Then
            dicPN(strPN) = strOC
            dic(strOC) = strPN
        End If
        rs.MoveNext
    Loop
    rs.Close
    Set OsobyAplikacie = dic
End Function

Private Function KritMesiaca(ByVal strOC As String, ByVal iRok As Long, ByVal iMes As Long) As String
    KritMesiaca = "OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND Datum >= " & mod_00_Common.SqlDatum(DateSerial(iRok, iMes, 1)) & _
                  " AND Datum < " & mod_00_Common.SqlDatum(DateSerial(iRok, iMes + 1, 1))
End Function

'-------------------------------------------------------------------------------
' Súčty a dni uzavretého mesiaca. Vráti "" (a dôvod v strChyba), ak výpočet chýba.
'-------------------------------------------------------------------------------
Private Function DniUzavretehoMesiaca(ByRef db As DAO.Database, ByVal strKrit As String, ByRef strChyba As String) As String
    Dim rs As DAO.Recordset, s As String, w As Long, f As Long, b As Long, lW As Long, lF As Long, lB As Long
    Set rs = db.OpenRecordset("SELECT Datum, DennyFondMin, OdpracovaneMin, SaldoMin FROM DochadzkaDni WHERE " & strKrit & " ORDER BY Datum;", dbOpenSnapshot)
    Do While Not rs.EOF
        w = CLng(Nz(rs!OdpracovaneMin, 0))
        f = CLng(Nz(rs!DennyFondMin, 0))
        b = CLng(Nz(rs!SaldoMin, 0))
        If w < 0 Then strChyba = "deň " & Day(CDate(rs!Datum)) & " má záporný odpracovaný čas"
        If w <> 0 Or f <> 0 Or b <> 0 Then
            lW = lW + w: lF = lF + f: lB = lB + b
            s = s & IIf(Len(s) > 0, ", ", "") & "{ ""day"": " & Day(CDate(rs!Datum)) & ", ""worked_min"": " & w & ", ""expected_min"": " & f & ", ""balance_min"": " & b & " }"
        End If
        rs.MoveNext
    Loop
    rs.Close
    If Len(s) = 0 And Len(strChyba) = 0 Then strChyba = "mesiac nemá vypočítané dni"
    If Len(strChyba) > 0 Then Exit Function
    DniUzavretehoMesiaca = """totals"": { ""worked_min"": " & lW & ", ""expected_min"": " & lF & ", ""balance_min"": " & lB & " }," & vbCrLf & _
                           "      ""days"": [" & s & "]"
End Function

'-------------------------------------------------------------------------------
' external_id razení z terminála, ktoré Access v mesiaci zarátal (platné riadky dochádzky).
'-------------------------------------------------------------------------------
Private Function ZarataneRazenia(ByRef db As DAO.Database, ByVal strKrit As String, ByRef n As Long) As String
    Dim rs As DAO.Recordset, s As String, x As String, dic As Object
    Set dic = CreateObject("Scripting.Dictionary")
    Set rs = db.OpenRecordset("SELECT ExterneID FROM DochadzkaImport WHERE " & strKrit & " AND " & mod_00_Common.SqlPlatne() & _
                              " AND ExterneID Is Not Null ORDER BY Datum, Cas, ID;", dbOpenSnapshot)
    Do While Not rs.EOF
        x = LCase$(Trim$(CStr(rs!ExterneID)))
        If JeUuid(x) And Not dic.Exists(x) Then
            dic(x) = True
            s = s & IIf(Len(s) > 0, ", ", "") & """" & x & """"
            n = n + 1
        End If
        rs.MoveNext
    Loop
    rs.Close
    ZarataneRazenia = s
End Function

'-------------------------------------------------------------------------------
' Pole closures: aktuálny stav uzávierok od mesiaca lOd. Mesiac, ktorý nikdy uzavretý nebol, sa neuvádza.
'-------------------------------------------------------------------------------
Private Function SekciaUzavierky(ByRef db As DAO.Database, ByVal dicOsoby As Object, ByVal lOd As Long, ByRef n As Long, ByRef nRaz As Long, ByRef nOtv As Long) As String
    Dim rs As DAO.Recordset, s As String, strOC As String, iRok As Long, iMes As Long, lPoc As Long, bUz As Boolean
    Dim strKrit As String, strDni As String, strRaz As String, strChyba As String, nR As Long, vKedy As Variant, z As String
    If Not mod_00_Common.TabulkaExistujeDB(db, "DochadzkaUzavierka") Then Exit Function
    Set rs = db.OpenRecordset("SELECT * FROM DochadzkaUzavierka WHERE (Rok * 12 + Mesiac) >= " & lOd & " ORDER BY OsobneCislo, Rok, Mesiac;", dbOpenSnapshot)
    Do While Not rs.EOF
        strOC = Trim$(CStr(Nz(rs!OsobneCislo, "")))
        iRok = CLng(Nz(rs!Rok, 0))
        iMes = CLng(Nz(rs!Mesiac, 0))
        lPoc = CLng(Nz(rs!PocetOtvoreni, 0))
        bUz = (CStr(Nz(rs!Stav, "")) = mod_18_Uzavierka.UZ_UZAVRETY)
        If dicOsoby.Exists(strOC) And (bUz Or lPoc > 0) Then
            strChyba = "": z = ""
            If bUz Then vKedy = rs!UzavrelDna Else vKedy = rs!OtvorenyDna
            If bUz Then
                strChyba = mod_18_Uzavierka.OverIntegritu(strOC, iRok, iMes)
                strKrit = KritMesiaca(strOC, iRok, iMes)
                nR = 0
                If Len(strChyba) = 0 Then strDni = DniUzavretehoMesiaca(db, strKrit, strChyba)
                If Len(strChyba) = 0 Then
                    strRaz = ZarataneRazenia(db, strKrit, nR)
                    ' uzavretie je nepárna zmena stavu (1, 3, ...), otvorenie párna (2, 4, ...)
                    z = """state"": ""CLOSED"", ""state_seq"": " & (2 * lPoc + 1) & ", ""changed_at"": """ & CasText(CDate(Nz(vKedy, Now))) & """," & vbCrLf & _
                        "      ""report_code"": """ & CStr(Nz(rs!Sucet, "-")) & """," & vbCrLf & "      " & strDni & "," & vbCrLf & _
                        "      ""counted_punches"": [" & strRaz & "]"
                End If
            Else
                z = """state"": ""REOPENED"", ""state_seq"": " & (2 * lPoc) & ", ""changed_at"": """ & CasText(CDate(Nz(vKedy, Now))) & """"
            End If
            If Len(strChyba) > 0 Then
                Call Vynechane("uzavretý mesiac " & iMes & "/" & iRok & " zamestnanca " & strOC & ": " & strChyba)
            Else
                s = s & IIf(n > 0, "," & vbCrLf, "") & "    { ""personnel_number"": """ & CStr(dicOsoby(strOC)) & """, ""year"": " & iRok & ", ""month"": " & iMes & "," & vbCrLf & "      " & z & " }"
                n = n + 1
                If bUz Then nRaz = nRaz + nR Else nOtv = nOtv + 1
            End If
        End If
        rs.MoveNext
    Loop
    rs.Close
    SekciaUzavierky = s
End Function

'-------------------------------------------------------------------------------
' Pole absences.days: dni od mesiaca lOd do lDo, v ktorých celodenný druh vznikol v Accesse (editor, import zo starého systému),
' alebo HR celodenné razenie z aplikácie zneplatnila či nahradila. Minúty sú z rovnakého výpočtu ako výkaz.
'-------------------------------------------------------------------------------
Private Function SekciaNepritomnosti(ByRef db As DAO.Database, ByVal dicOsoby As Object, ByVal strCisla As String, ByVal lOd As Long, ByVal lDo As Long, ByRef n As Long) As String
    Dim rs As DAO.Recordset, s As String, strOC As String, dDen As Date, strMes As String, strKl As String, strCel As String
    Dim u() As TUdalost, nU As Long, i As Long, i1 As Long, k As TKontextMesiaca, lRez() As Long, r As TVysledokDna
    Dim v As Variant, lMin As Long, lUz As Long, lFond As Long, bJe As Boolean, bOtv As Boolean, z As String
    strCel = "(CisloPreruseni IN (" & strCisla & ") OR ((CisloPreruseni Is Null OR CisloPreruseni = 0) AND KodPrerusenia IN " & _
             "(SELECT K.KodRazenia FROM KodyRazeni AS K WHERE K.CisloPreruseni IN (" & strCisla & "))))"
    Set rs = db.OpenRecordset("SELECT DISTINCT OsobneCislo, Datum FROM DochadzkaImport WHERE OsobneCislo Is Not Null" & _
        " AND Datum >= " & mod_00_Common.SqlDatum(DateSerial((lOd - 1) \ 12, (lOd - 1) Mod 12 + 1, 1)) & _
        " AND Datum < " & mod_00_Common.SqlDatum(DateSerial((lDo - 1) \ 12, (lDo - 1) Mod 12 + 2, 1)) & " AND " & strCel & _
        " AND ((" & mod_00_Common.SqlPlatne() & " AND (ZdrojZapisu Is Null OR ZdrojZapisu <> 'TERMINAL'))" & _
        " OR (ZdrojZapisu = 'TERMINAL' AND Platnost = False AND (DovodNeplatnosti Is Null OR DovodNeplatnosti <> 'ZNEPLATNENE_V_TERMINALI')))" & _
        " ORDER BY OsobneCislo, Datum;", dbOpenSnapshot)
    Do While Not rs.EOF
        strOC = Trim$(CStr(rs!OsobneCislo))
        dDen = CDate(rs!Datum)
        If dicOsoby.Exists(strOC) Then
            strKl = strOC & "|" & Format$(dDen, "yyyymm")
            If strKl <> strMes Then
                strMes = strKl
                ' opravy (aj započítanie celodenného razenia bez návratu) musia byť aktuálne; uzavretý mesiac sa nemení
                Call mod_09_AutoOprava.AnalyzujMesiacZamestnanca(db, strOC, Year(dDen), Month(dDen))
                nU = mod_08_UdalostiDna.NacitajUdalosti(db, strOC, DateSerial(Year(dDen), Month(dDen), 1), DateSerial(Year(dDen), Month(dDen) + 1, 1), u)
                Call mod_08_UdalostiDna.NacitajKontextMesiaca(db, strOC, Year(dDen), Month(dDen), k)
                Call mod_21_RezimyVypoctu.RezimyMesiaca(db, strOC, Year(dDen), Month(dDen), lRez)
            End If
            lFond = k.Fond(Day(dDen))
            If lFond > 0 Then
                r.nIv = 0: r.nAn = 0: r.PrerOtvorene = False
                For i = 1 To nU
                    If u(i).Datum = dDen Then
                        i1 = mod_08_UdalostiDna.HranicaDna(u, nU, i)
                        Call mod_08_UdalostiDna.SpracujDen(u, i, i1, r)
                        Exit For
                    End If
                Next i
                bOtv = False
                If r.PrerOtvorene Then bOtv = (InStr("," & strCisla & ",", "," & r.PrerCislo & ",") > 0)
                If bOtv Then
                    Call Vynechane("neprítomnosť " & Format$(dDen, "d\.m\.yyyy") & " zamestnanca " & strOC & " nemá koniec (doriešte ju na karte 3 alebo v editore)")
                Else
                    Call mod_08_UdalostiDna.NastavRezimVypoctu(lRez(Day(dDen)))
                    z = "": lUz = 0
                    For Each v In Split(strCisla, ",")
                        lMin = MinutyCelodennych(r, CLng(v), lFond, lUz, bJe)
                        If bJe Then
                            lUz = lUz + lMin
                            z = z & IIf(Len(z) > 0, ", ", "") & "{ ""interruption"": " & CLng(v) & ", ""minutes"": " & lMin & " }"
                        End If
                    Next v
                    Call mod_08_UdalostiDna.NastavRezimVypoctu(0)
                    s = s & IIf(n > 0, "," & vbCrLf, "") & "      { ""personnel_number"": """ & CStr(dicOsoby(strOC)) & """, ""date"": """ & Format$(dDen, "yyyy\-mm\-dd") & """, ""items"": [" & z & "] }"
                    n = n + 1
                End If
            End If
        End If
        rs.MoveNext
    Loop
    rs.Close
    SekciaNepritomnosti = s
End Function

'-------------------------------------------------------------------------------
' Pole client_punches.items: razenia z klienta, ktoré v dochádzke platia (HR ich nezneplatnila), od mesiaca lOd do lDo.
'-------------------------------------------------------------------------------
Private Function SekciaKlient(ByRef db As DAO.Database, ByVal dicOsoby As Object, ByVal lOd As Long, ByVal lDo As Long, ByRef n As Long) As String
    Dim rs As DAO.Recordset, s As String, strOC As String, strR As String, dic As Object
    Set dic = CreateObject("Scripting.Dictionary")
    Set rs = db.OpenRecordset("SELECT K.OsobneCislo, K.CasRazenia, K.Kod, K.Smer FROM KlientRazenia AS K WHERE K.Stav = 'PRIJATE'" & _
        " AND K.CasRazenia >= " & mod_00_Common.SqlDatum(DateSerial((lOd - 1) \ 12, (lOd - 1) Mod 12 + 1, 1)) & _
        " AND K.CasRazenia < " & mod_00_Common.SqlDatum(DateSerial((lDo - 1) \ 12, (lDo - 1) Mod 12 + 2, 1)) & _
        " AND EXISTS (SELECT D.ID FROM DochadzkaImport AS D WHERE D.ExterneID = 'KL-' & K.ExterneID AND " & mod_00_Common.SqlPlatne("D") & ")" & _
        " ORDER BY K.OsobneCislo, K.CasRazenia;", dbOpenSnapshot)
    Do While Not rs.EOF
        strOC = Trim$(CStr(Nz(rs!OsobneCislo, "")))
        If dicOsoby.Exists(strOC) Then
            strR = RiadokRazenia(CStr(dicOsoby(strOC)), CDate(rs!CasRazenia), CStr(Nz(rs!Kod, "")), CStr(Nz(rs!Smer, "")))
            If Len(strR) = 0 Then
                Call Vynechane("razenie z klienta " & Format$(CDate(rs!CasRazenia), "d\.m\.yyyy hh\:nn") & " zamestnanca " & strOC & " má neplatný kód")
            ElseIf Not dic.Exists(strR) Then
                dic(strR) = True
                s = s & IIf(n > 0, "," & vbCrLf, "") & "      " & strR
                n = n + 1
            End If
        End If
        rs.MoveNext
    Loop
    rs.Close
    SekciaKlient = s
End Function

' Jedno razenie v JSON; "" = neplatný kód alebo smer.
Private Function RiadokRazenia(ByVal strPN As String, ByVal dCas As Date, ByVal strKod As String, ByVal strSmer As String) As String
    If Not mod_19_TerminalImport.JeTvarKodu(strKod) Then Exit Function
    If strSmer <> "IN" And strSmer <> "OUT" Then Exit Function
    RiadokRazenia = "{ ""personnel_number"": """ & strPN & """, ""at"": """ & CasText(dCas) & """, ""code"": """ & strKod & """, ""direction"": """ & strSmer & """ }"
End Function

'-------------------------------------------------------------------------------
' Pole overtime_orders.days: dni od mesiaca lOd do lDo, na ktoré má zamestnanec platný príkaz na nadčas.
'-------------------------------------------------------------------------------
Private Function SekciaPrikazy(ByRef db As DAO.Database, ByVal dicOsoby As Object, ByVal lOd As Long, ByVal lDo As Long, ByRef n As Long) As String
    Dim rs As DAO.Recordset, s As String, strOC As String, strR As String, dic As Object, d As Date, dZac As Date, dKon As Date
    Set dic = CreateObject("Scripting.Dictionary")
    dZac = DateSerial((lOd - 1) \ 12, (lOd - 1) Mod 12 + 1, 1)
    dKon = DateSerial((lDo - 1) \ 12, (lDo - 1) Mod 12 + 2, 0)
    Set rs = db.OpenRecordset("SELECT OsobneCislo, DatumOd, DatumDo FROM NadcasPrikazy WHERE Zruseny = False AND DatumOd <= " & mod_00_Common.SqlDatum(dKon) & _
                              " AND DatumDo >= " & mod_00_Common.SqlDatum(dZac) & " ORDER BY OsobneCislo, DatumOd;", dbOpenSnapshot)
    Do While Not rs.EOF
        strOC = Trim$(CStr(Nz(rs!OsobneCislo, "")))
        If dicOsoby.Exists(strOC) Then
            d = CDate(rs!DatumOd)
            If d < dZac Then d = dZac
            Do While d <= CDate(rs!DatumDo) And d <= dKon
                strR = RiadokPrikazu(CStr(dicOsoby(strOC)), d)
                If Not dic.Exists(strR) Then
                    dic(strR) = True
                    s = s & IIf(n > 0, "," & vbCrLf, "") & "      " & strR
                    n = n + 1
                End If
                d = DateAdd("d", 1, d)
            Loop
        End If
        rs.MoveNext
    Loop
    rs.Close
    SekciaPrikazy = s
End Function

' Jedno razenie upraveného dňa v JSON. Razenie z aplikácie má uuid, z klienta v Accesse predponu KL-, ostatné zadala HR. "" = neznáme prerušenie alebo smer.
Private Function RazenieDna(ByVal lCas As Long, ByVal lCislo As Long, ByVal strSmer As String, ByVal strExt As String) As String
    Dim s As String
    If lCislo < 1 Or lCislo > 9999 Or (strSmer <> "Z" And strSmer <> "K") Then Exit Function
    If lCas < 0 Then lCas = 0
    If lCas > 1439 Then lCas = 1439
    s = "{ ""time"": """ & Format$(lCas \ 60, "00") & ":" & Format$(lCas Mod 60, "00") & """, ""interruption"": " & lCislo & ", ""phase"": """ & IIf(strSmer = "Z", "START", "END") & """, ""origin"": """
    If JeUuid(strExt) Then
        s = s & "TERMINAL"", ""external_id"": """ & LCase$(strExt) & """ }"
    ElseIf Left$(strExt, 3) = "KL-" Then
        s = s & "CLIENT"" }"
    Else
        s = s & "HR"" }"
    End If
    RazenieDna = s
End Function

'-------------------------------------------------------------------------------
' Pole hr_days.days: dni od mesiaca lOd do lDo, ktoré HR ručne upravila v editore dochádzky.
' Čísla dňa sú z rovnakého výpočtu ako výkaz; otvorený mesiac sa preto najprv prepočíta (napr. príkaz na nadčas zadaný až po úprave).
'-------------------------------------------------------------------------------
Private Function SekciaUpravene(ByRef db As DAO.Database, ByVal dicOsoby As Object, ByVal lOd As Long, ByVal lDo As Long, ByRef n As Long) As String
    Dim rs As DAO.Recordset, rsR As DAO.Recordset, rsD As DAO.Recordset, dicExt As Object, s As String, strOC As String, d As Date, strMes As String, strKl As String, strKrit As String
    Dim sP As String, sZ As String, r As String, x As String, lCislo As Long, strSmer As String, nR As Long, lNad As Long
    Set dicExt = CreateObject("Scripting.Dictionary")
    Set rs = db.OpenRecordset("SELECT DISTINCT OsobneCislo, Datum FROM DochadzkaUpraveneDni WHERE Datum >= " & mod_00_Common.SqlDatum(DateSerial((lOd - 1) \ 12, (lOd - 1) Mod 12 + 1, 1)) & _
        " AND Datum < " & mod_00_Common.SqlDatum(DateSerial((lDo - 1) \ 12, (lDo - 1) Mod 12 + 2, 1)) & " ORDER BY OsobneCislo, Datum;", dbOpenSnapshot)
    Do While Not rs.EOF
        strOC = Trim$(CStr(Nz(rs!OsobneCislo, "")))
        d = CDate(rs!Datum)
        If dicOsoby.Exists(strOC) Then
            strKl = strOC & "|" & Format$(d, "yyyymm")
            If strKl <> strMes Then
                strMes = strKl
                If Not mod_18_Uzavierka.JeUzavretyDen(strOC, d) Then Call modMesaatnaDochadzka.PrepocitajMesiac(db, strOC, CInt(Year(d)), CInt(Month(d)))
            End If
            strKrit = "D.OsobneCislo = " & mod_00_Common.SqlText(strOC) & " AND D.Datum = " & mod_00_Common.SqlDatum(d)
            Set rsD = db.OpenRecordset("SELECT D.DennyFondMin, D.OdpracovaneMin, D.SaldoMin, D.UznanyNadcasMin FROM DochadzkaDni AS D WHERE " & strKrit & ";", dbOpenSnapshot)
            If rsD.EOF Then
                Call Vynechane("upravený deň " & Format$(d, "d\.m\.yyyy") & " zamestnanca " & strOC & " nie je vypočítaný")
            Else
                sP = "": sZ = "": nR = 0
                Set rsR = db.OpenRecordset("SELECT D.Cas, D.CisloPreruseni, D.Smer, D.KodPrerusenia, D.ExterneID, D.Platnost FROM DochadzkaImport AS D WHERE " & strKrit & " ORDER BY D.Cas, D.ID;", dbOpenSnapshot)
                Do While Not rsR.EOF
                    x = Trim$(CStr(Nz(rsR!ExterneID, "")))
                    If JeUuid(x) Then
                        ' to isté razenie dvakrát (stará obnova dňa): platí prvý riadok
                        If dicExt.Exists(LCase$(x)) Then x = "-" Else dicExt(LCase$(x)) = True
                    End If
                    If x = "-" Then
                        r = ""
                    ElseIf CBool(Nz(rsR!Platnost, True)) Then
                        lCislo = CLng(Nz(rsR!CisloPreruseni, 0))
                        strSmer = UCase$(Trim$(CStr(Nz(rsR!Smer, ""))))
                        If lCislo = 0 Or Len(strSmer) = 0 Then
                            lCislo = CLng(Nz(DLookup("CisloPreruseni", "KodyRazeni", "KodRazenia = " & CLng(Nz(rsR!KodPrerusenia, 0))), 0))
                            strSmer = UCase$(Trim$(CStr(Nz(DLookup("Smer", "KodyRazeni", "KodRazenia = " & CLng(Nz(rsR!KodPrerusenia, 0))), ""))))
                        End If
                        r = RazenieDna(CLng(Nz(rsR!Cas, 0)), lCislo, strSmer, x)
                        If Len(r) = 0 Then
                            Call Vynechane("razenie dňa " & Format$(d, "d\.m\.yyyy") & " zamestnanca " & strOC & " má neznámy kód")
                        ElseIf nR < 200 Then
                            sP = sP & IIf(nR > 0, "," & vbCrLf, "") & "          " & r
                            nR = nR + 1
                        End If
                    ElseIf JeUuid(x) Then
                        sZ = sZ & IIf(Len(sZ) > 0, ", ", "") & """" & LCase$(x) & """"
                    End If
                    rsR.MoveNext
                Loop
                rsR.Close
                lNad = CLng(Nz(rsD!UznanyNadcasMin, 0))
                If lNad < 0 Then lNad = 0
                s = s & IIf(n > 0, "," & vbCrLf, "") & "      { ""personnel_number"": """ & CStr(dicOsoby(strOC)) & """, ""date"": """ & Format$(d, "yyyy\-mm\-dd") & """, ""worked_min"": " & CLng(Nz(rsD!OdpracovaneMin, 0)) & _
                    ", ""expected_min"": " & CLng(Nz(rsD!DennyFondMin, 0)) & ", ""balance_min"": " & CLng(Nz(rsD!SaldoMin, 0)) & ", ""overtime_min"": " & lNad & "," & vbCrLf & _
                    "        ""punches"": [" & IIf(nR > 0, vbCrLf & sP & vbCrLf & "        ", "") & "], ""rejected"": [" & sZ & "] }"
                n = n + 1
            End If
            rsD.Close
        End If
        rs.MoveNext
    Loop
    rs.Close
    SekciaUpravene = s
End Function

Private Function RiadokPrikazu(ByVal strPN As String, ByVal d As Date) As String
    RiadokPrikazu = "{ ""personnel_number"": """ & strPN & """, ""date"": """ & Format$(d, "yyyy\-mm\-dd") & """ }"
End Function

'-------------------------------------------------------------------------------
' Zostaví celý súbor od mesiaca iRok/iMes. Pri chybe vráti "" (dôvod v SpravaUdajov), nikdy čiastočný súbor.
'-------------------------------------------------------------------------------
Public Function GenerujUdajeJSON(ByVal iRok As Long, ByVal iMes As Long) As String
    Dim db As DAO.Database, strOrg As String, dicOsoby As Object, lOd As Long, lDo As Long, vMax As Variant, strCisla As String
    Dim sUz As String, sNep As String, nUz As Long, nRaz As Long, nOtv As Long, nNep As Long, s As String, d As Date
    Dim bKlient As Boolean, sKl As String, nKl As Long, bPrik As Boolean, sPr As String, nPr As Long, lDoPr As Long, bUpr As Boolean, sUp As String, nUp As Long
    On Error GoTo Chyba
    mSprava = ""
    Set db = CurrentDb
    strOrg = LCase$(Trim$(mod_00_Common.GetNastavenie("TerminalOrganizationId", "")))
    If Not JeUuid(strOrg) Then
        mSprava = "Najprv naimportujte aspoň jeden súbor razení z aplikácie (karta 7). Podľa neho sa zistí, pre ktorú organizáciu súbor je."
        Exit Function
    End If
    Call mod_12_TerminalPriprava.ZabezpecTabulky(db)
    Call mod_08_UdalostiDna.ObnovParametre
    Set dicOsoby = OsobyAplikacie(db)
    lOd = iRok * 12 + iMes

    sUz = SekciaUzavierky(db, dicOsoby, lOd, nUz, nRaz, nOtv)

    ' neprítomnosti: od zvoleného mesiaca po posledný mesiac s údajmi (aj budúce dni), najmenej po aktuálny mesiac
    lDo = Year(Date) * 12 + Month(Date)
    vMax = DMax("Datum", "DochadzkaImport", "OsobneCislo Is Not Null")
    If Not IsNull(vMax) Then
        If Year(CDate(vMax)) * 12 + Month(CDate(vMax)) > lDo Then lDo = Year(CDate(vMax)) * 12 + Month(CDate(vMax))
    End If
    If lDo < lOd Then lDo = lOd
    If lDo > lOd + MAX_MESIACOV - 1 Then
        lDo = lOd + MAX_MESIACOV - 1
        mSprava = mSprava & "Neprítomnosti sú len po mesiac " & MesText(lDo) & " (najviac " & MAX_MESIACOV & " mesiacov naraz)." & vbCrLf
    End If
    strCisla = CelodenneCisla(db)
    If Len(strCisla) > 0 Then
        sNep = SekciaNepritomnosti(db, dicOsoby, strCisla, lOd, lDo, nNep)
    Else
        mSprava = mSprava & "Žiadne prerušenie nemá príznak Len celý deň (karta 5), neprítomnosti v súbore nie sú." & vbCrLf
    End If

    ' starší server časť s razeniami z klienta odmietne, preto sa bez klienta do súboru nedáva
    If mod_00_Common.TabulkaExistujeDB(db, "KlientRazenia") Then bKlient = (DCount("*", "KlientRazenia", "Stav = 'PRIJATE'") > 0)
    If bKlient Then sKl = SekciaKlient(db, dicOsoby, lOd, lDo, nKl)

    ' príkazy na nadčas bývajú aj na budúce dni, preto majú vlastný posledný mesiac; aj tu platí, že starší server neznámu časť odmietne
    If mod_00_Common.TabulkaExistujeDB(db, "NadcasPrikazy") Then bPrik = (DCount("*", "NadcasPrikazy") > 0)
    If bPrik Then
        lDoPr = lDo
        vMax = DMax("DatumDo", "NadcasPrikazy", "Zruseny = False")
        If Not IsNull(vMax) Then
            If Year(CDate(vMax)) * 12 + Month(CDate(vMax)) > lDoPr Then lDoPr = Year(CDate(vMax)) * 12 + Month(CDate(vMax))
        End If
        If lDoPr > lOd + MAX_MESIACOV - 1 Then lDoPr = lOd + MAX_MESIACOV - 1
        sPr = SekciaPrikazy(db, dicOsoby, lOd, lDoPr, nPr)
    End If

    ' dni upravené v HR: aj tu platí, že server bez podpory celý súbor odmietne, preto až po prvej úprave
    If mod_00_Common.TabulkaExistujeDB(db, "DochadzkaUpraveneDni") Then bUpr = (DCount("*", "DochadzkaUpraveneDni") > 0 Or mod_00_Common.GetNastavenie(NAST_UPRAVENE, "0") = "1")
    If bUpr Then
        sUp = SekciaUpravene(db, dicOsoby, lOd, lDo, nUp)
        If mod_00_Common.GetNastavenie(NAST_UPRAVENE, "0") <> "1" Then Call mod_00_Common.SetNastavenie(NAST_UPRAVENE, "1", "Údaje pre aplikáciu: súbor už niesol dni upravené v HR")
    End If

    d = Now
    s = "{" & vbCrLf & "  ""schema_version"": 1," & vbCrLf & _
        "  ""closures_version"": """ & Format$(d, "yyyy\.mm\.dd\.hhnn") & """," & vbCrLf & _
        "  ""generated_at"": """ & CasText(d) & """," & vbCrLf & _
        "  ""organization_id"": """ & strOrg & """," & vbCrLf & _
        "  ""closures"": [" & vbCrLf & sUz & vbCrLf & "  ]," & vbCrLf
    If Len(strCisla) > 0 Then
        s = s & "  ""absences"": {" & vbCrLf & "    ""from_month"": """ & MesText(lOd) & """, ""to_month"": """ & MesText(lDo) & """," & vbCrLf & _
            "    ""days"": [" & vbCrLf & sNep & vbCrLf & "    ]" & vbCrLf & "  }," & vbCrLf
    End If
    If bKlient Then
        s = s & "  ""client_punches"": {" & vbCrLf & "    ""from_month"": """ & MesText(lOd) & """, ""to_month"": """ & MesText(lDo) & """," & vbCrLf & _
            "    ""items"": [" & vbCrLf & sKl & vbCrLf & "    ]" & vbCrLf & "  }," & vbCrLf
    End If
    If bPrik Then
        s = s & "  ""overtime_orders"": {" & vbCrLf & "    ""from_month"": """ & MesText(lOd) & """, ""to_month"": """ & MesText(lDoPr) & """," & vbCrLf & _
            "    ""days"": [" & vbCrLf & sPr & vbCrLf & "    ]" & vbCrLf & "  }," & vbCrLf
    End If
    If bUpr Then
        s = s & "  ""hr_days"": {" & vbCrLf & "    ""from_month"": """ & MesText(lOd) & """, ""to_month"": """ & MesText(lDo) & """," & vbCrLf & _
            "    ""days"": [" & vbCrLf & sUp & vbCrLf & "    ]" & vbCrLf & "  }," & vbCrLf
    End If
    s = s & "  ""counts"": { ""closures"": " & nUz & ", ""counted_punches"": " & nRaz & IIf(Len(strCisla) > 0, ", ""absence_days"": " & nNep, "") & IIf(bKlient, ", ""client_punches"": " & nKl, "") & _
        IIf(bPrik, ", ""overtime_order_days"": " & nPr, "") & IIf(bUpr, ", ""hr_days"": " & nUp, "") & " }" & vbCrLf & "}"

    mSprava = "Od mesiaca " & iMes & "/" & iRok & ", zamestnancov s razeniami: " & dicOsoby.Count & vbCrLf & _
              "Uzavreté mesiace: " & (nUz - nOtv) & ", znova otvorené: " & nOtv & vbCrLf & _
              "Dni neprítomností zadaných alebo zmenených v HR: " & nNep & vbCrLf & IIf(bKlient, "Razenia z klienta: " & nKl & vbCrLf, "") & _
              IIf(bPrik, "Dni s príkazom na nadčas: " & nPr & vbCrLf, "") & IIf(bUpr, "Dni upravené v editore dochádzky: " & nUp & vbCrLf, "") & mSprava
    GenerujUdajeJSON = s
    Exit Function
Chyba:
    mSprava = "Údaje pre aplikáciu sa nepodarilo zostaviť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_27_UdajePreAplikaciu.GenerujUdajeJSON", "ERROR", Err.Description)
    On Error Resume Next
    Call mod_08_UdalostiDna.NastavRezimVypoctu(0)
    GenerujUdajeJSON = ""
End Function

'-------------------------------------------------------------------------------
' Zapíše súbor dochs_closures.json do priečinka. Vráti cestu, pri chybe "" (dôvod v SpravaUdajov).
'-------------------------------------------------------------------------------
Public Function ExportujUdaje(ByVal strPriecinok As String, ByVal iRok As Long, ByVal iMes As Long) As String
    Dim strJson As String, strCesta As String
    On Error GoTo Chyba
    If Len(strPriecinok) = 0 Then strPriecinok = CurrentProject.Path
    If Right$(strPriecinok, 1) <> "\" Then strPriecinok = strPriecinok & "\"
    strJson = GenerujUdajeJSON(iRok, iMes)
    If Len(strJson) = 0 Then Exit Function
    strCesta = strPriecinok & "dochs_closures.json"
    Call mod_00_Common.UlozUTF8Sustor(strCesta, strJson)
    Call mod_00_Common.ZapisLog("mod_27_UdajePreAplikaciu", "INFO", "Vytvorený súbor údajov pre aplikáciu od mesiaca " & iMes & "/" & iRok)
    ExportujUdaje = strCesta
    Exit Function
Chyba:
    mSprava = "Súbor sa nepodarilo zapísať: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_27_UdajePreAplikaciu.ExportujUdaje", "ERROR", Err.Description)
End Function
