Attribute VB_Name = "mod_32_CislaAplikacie"
'@Verzia 1.0.1
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_32_CislaAplikacie
' POPIS: Čísla zamestnancov pre aplikáciu na razenie. Aplikácia beží mimo organizácie, preto do nej nemusí ísť skutočné osobné číslo:
'        HR pridelí každému náhodné 8-miestne číslo a prevodná tabuľka TerminalMapaOsob ostane len v tejto databáze.
'        Formát čísla sa nemení (7 alebo 8 číslic), aplikácia ani kiosk o náhrade nevedia.
'        Nastavenie AplikaciaCisla: N = náhradné, S = skutočné, prázdne = HR sa ešte nerozhodla (opýta sa pred prvým odoslaním).
'        Pri náhradných číslach sa zamestnanec bez čísla do aplikácie NEODOŠLE a neznáme číslo z aplikácie sa k nikomu nepriradí (značka NEZNAME).
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - Rezim() / JeNahradne() / NastavRezim(r)  : Nastavenie.
' - CisloPreAplikaciu(mapa, oc)              : Číslo, ktoré smie ísť von; "" = neposielať.
' - ChybaCisla(cislo)                        : ČISTÁ: prečo sa číslo nedá použiť ("" = dá).
' - CisloZBajtov(b0, b1, b2, b3)             : ČISTÁ: číslo 10000000 až 99999999 alebo "" (skúsiť znova).
' - HoleCislo(cislo)                         : ČISTÁ: bez úvodných núl, na porovnanie.
' - UlozCislo(oc, cislo)                     : Ručné zadanie, aj čísla, ktoré už aplikácia používa. Vráti "" alebo chybu.
' - PrideliChybajucim(chyba)                 : Náhodné čísla všetkým aktívnym bez čísla; vráti počet.
' - SqlZoznam()                              : Zoznam pre okno.
' - ZapisZoznamNaTlac() / ZapisCisla()       : Súbory vedľa databázy; vrátia cestu.
'===============================================================================

Public Const NEZNAME As String = "?"
Private Const NASTAVENIE As String = "AplikaciaCisla"

Public Function Rezim() As String
    Rezim = mod_00_Common.GetNastavenie(NASTAVENIE, "")
End Function

Public Function JeNahradne() As Boolean
    JeNahradne = (Rezim() = "N")
End Function

Public Sub NastavRezim(ByVal strRezim As String)
    Call mod_00_Common.SetNastavenie(NASTAVENIE, strRezim, "Aplikácia na razenie: N = náhradné čísla zamestnancov, S = skutočné osobné čísla")
    Call mod_00_Common.ZapisLog("mod_32_CislaAplikacie", "INFO", "Čísla pre aplikáciu: " & IIf(strRezim = "N", "náhradné", "skutočné") & ", nastavil " & mod_00_Common.Uzivatel())
End Sub

Public Function CisloPreAplikaciu(ByVal dicMapa As Object, ByVal strOC As String) As String
    If dicMapa.Exists(strOC) Then
        CisloPreAplikaciu = CStr(dicMapa(strOC))
    ElseIf Not JeNahradne() Then
        CisloPreAplikaciu = strOC
    End If
End Function

Public Function HoleCislo(ByVal s As String) As String
    s = Trim$(s)
    Do While Len(s) > 1 And Left$(s, 1) = "0"
        s = Mid$(s, 2)
    Loop
    HoleCislo = s
End Function

Public Function ChybaCisla(ByVal s As String) As String
    Dim i As Long
    If Len(s) < 7 Or Len(s) > 8 Then ChybaCisla = "Číslo pre aplikáciu má 7 alebo 8 číslic.": Exit Function
    For i = 1 To Len(s)
        If InStr(1, "0123456789", Mid$(s, i, 1), vbBinaryCompare) = 0 Then ChybaCisla = "Číslo pre aplikáciu má 7 alebo 8 číslic.": Exit Function
    Next i
End Function

Public Function CisloZBajtov(ByVal b0 As Long, ByVal b1 As Long, ByVal b2 As Long, ByVal b3 As Long) As String
    Dim l As Long
    ' 27 bitov = 0 až 134217727; mimo rozsahu sa skúša znova, aby boli všetky čísla rovnako pravdepodobné
    l = (b0 Mod 8) * 16777216 + b1 * 65536 + b2 * 256 + b3
    If l < 90000000 Then CisloZBajtov = CStr(10000000 + l)
End Function

Private Function NahodneCislo() As String
    Dim b(0 To 3) As Byte
    Do While Len(NahodneCislo) = 0
        Call mod_29_Sifrovanie.NahodneBajty(b)
        NahodneCislo = CisloZBajtov(b(0), b(1), b(2), b(3))
    Loop
End Function

' Všetky obsadené čísla (skutočné aj pridelené) bez úvodných núl -> osobné číslo
Private Function Obsadene(ByRef db As DAO.Database) As Object
    Dim dic As Object, rs As DAO.Recordset
    Set dic = CreateObject("Scripting.Dictionary")
    Set rs = db.OpenRecordset("SELECT OsobneCislo FROM Zamestnanci WHERE OsobneCislo Is Not Null;", dbOpenSnapshot)
    Do While Not rs.EOF
        dic(HoleCislo(CStr(rs!OsobneCislo))) = CStr(rs!OsobneCislo)
        rs.MoveNext
    Loop
    rs.Close
    Set rs = db.OpenRecordset("SELECT SapCislo, OsobneCislo FROM TerminalMapaOsob;", dbOpenSnapshot)
    Do While Not rs.EOF
        dic(HoleCislo(CStr(rs!SapCislo))) = CStr(Nz(rs!OsobneCislo, ""))
        rs.MoveNext
    Loop
    rs.Close
    Set Obsadene = dic
End Function

' Razenia, ktoré prišli pod číslom ešte neznámym v tabuľke, sa po pridelení čísla znova spracujú
Private Sub UvolniCakajuce(ByRef db As DAO.Database, ByVal strCislo As String, ByVal strOC As String)
    If Not mod_00_Common.TabulkaExistujeDB(db, "TerminalInbox") Then Exit Sub
    db.Execute "UPDATE TerminalInbox SET OsobneCislo = " & mod_00_Common.SqlText(strOC) & ", Stav = 'NOVE', Chyba = Null WHERE Stav = 'CHYBA' AND OsobneCislo = " & _
               mod_00_Common.SqlText(NEZNAME & strCislo) & ";", dbFailOnError
End Sub

' Dá sa číslo zamestnancovi zapísať? "" = áno, inak dôvod. Nič nezapisuje.
Public Function OverCislo(ByVal strOC As String, ByVal strCislo As String) As String
    Dim dic As Object, strKl As String
    On Error GoTo Chyba
    OverCislo = ChybaCisla(Trim$(strCislo))
    If Len(OverCislo) > 0 Then Exit Function
    Set dic = Obsadene(CurrentDb)
    strKl = HoleCislo(Trim$(strCislo))
    If dic.Exists(strKl) Then
        If CStr(dic(strKl)) <> Trim$(strOC) Then OverCislo = "Číslo " & Trim$(strCislo) & " už patrí inému zamestnancovi, buď ako osobné číslo, alebo ako číslo pre aplikáciu."
    End If
    Exit Function
Chyba:
    OverCislo = "Číslo sa nepodarilo overiť: " & Err.Description
End Function

Public Function UlozCislo(ByVal strOC As String, ByVal strCislo As String) As String
    Dim db As DAO.Database
    On Error GoTo Chyba
    strOC = Trim$(strOC)
    strCislo = Trim$(strCislo)
    Set db = CurrentDb
    Call mod_19_TerminalImport.ZabezpecTabulky(db)
    UlozCislo = OverCislo(strOC, strCislo)
    If Len(UlozCislo) > 0 Then Exit Function
    db.Execute "DELETE FROM TerminalMapaOsob WHERE OsobneCislo = " & mod_00_Common.SqlText(strOC) & " OR SapCislo = " & mod_00_Common.SqlText(strCislo) & ";", dbFailOnError
    db.Execute "INSERT INTO TerminalMapaOsob (SapCislo, OsobneCislo) VALUES (" & mod_00_Common.SqlText(strCislo) & ", " & mod_00_Common.SqlText(strOC) & ");", dbFailOnError
    Call UvolniCakajuce(db, strCislo, strOC)
    Call mod_00_Common.ZapisLog("mod_32_CislaAplikacie.UlozCislo", "INFO", "Číslo pre aplikáciu zmenené, " & mod_00_Common.Uzivatel(), "OC=" & strOC)
    Exit Function
Chyba:
    UlozCislo = "Číslo sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_32_CislaAplikacie.UlozCislo", "ERROR", Err.Description, "OC=" & strOC)
End Function

Private Function SqlAktivni() As String
    SqlAktivni = "Z.OsobneCislo Is Not Null AND (" & mod_15_Zamestnanci.SqlAktivny("Z", Date) & " OR Nz(Z.PracujeOd, 0) > Date())"
End Function

Public Function PrideliChybajucim(ByRef strChyba As String) As Long
    Dim db As DAO.Database, rs As DAO.Recordset, dic As Object, s As String
    On Error GoTo Chyba
    strChyba = ""
    Set db = CurrentDb
    Call mod_15_Zamestnanci.ZabezpecModel(db)
    Call mod_19_TerminalImport.ZabezpecTabulky(db)
    Set dic = Obsadene(db)
    Set rs = db.OpenRecordset("SELECT Z.OsobneCislo FROM Zamestnanci AS Z WHERE " & SqlAktivni() & " AND Z.OsobneCislo NOT IN (SELECT M.OsobneCislo FROM TerminalMapaOsob AS M WHERE M.OsobneCislo Is Not Null);", dbOpenSnapshot)
    Do While Not rs.EOF
        Do
            s = NahodneCislo()
        Loop While dic.Exists(s)
        dic(s) = CStr(rs!OsobneCislo)
        db.Execute "INSERT INTO TerminalMapaOsob (SapCislo, OsobneCislo) VALUES (" & mod_00_Common.SqlText(s) & ", " & mod_00_Common.SqlText(CStr(rs!OsobneCislo)) & ");", dbFailOnError
        PrideliChybajucim = PrideliChybajucim + 1
        rs.MoveNext
    Loop
    rs.Close
    Call mod_00_Common.ZapisLog("mod_32_CislaAplikacie.PrideliChybajucim", "INFO", "Pridelené čísla pre aplikáciu: " & PrideliChybajucim)
    Exit Function
Chyba:
    strChyba = Err.Description
    Call mod_00_Common.ZapisLog("mod_32_CislaAplikacie.PrideliChybajucim", "ERROR", Err.Description)
End Function

Public Function SqlZoznam() As String
    SqlZoznam = "SELECT Z.OsobneCislo, Trim(Nz(Z.Priezvisko, '') & ' ' & Nz(Z.Meno, '')) AS Zamestnanec, Z.StrediskoNazov AS Stredisko, M.SapCislo AS CisloVAplikacii " & _
                "FROM Zamestnanci AS Z LEFT JOIN TerminalMapaOsob AS M ON Z.OsobneCislo = M.OsobneCislo WHERE " & SqlAktivni() & " ORDER BY Z.Priezvisko, Z.Meno, Z.OsobneCislo;"
End Function

' Je už v databáze razenie z aplikácie? (vtedy aplikácia pozná skutočné čísla)
Public Function MaRazeniaZAplikacie() As Boolean
    On Error Resume Next
    If mod_00_Common.TabulkaExistuje("TerminalInbox") Then MaRazeniaZAplikacie = (DCount("*", "TerminalInbox", "Left(Nz(ExterneID, ''), 3) <> 'KL-'") > 0)
End Function

Private Function Html(ByVal s As String) As String
    Html = Replace(Replace(Replace(s, "&", "&amp;"), "<", "&lt;"), ">", "&gt;")
End Function

Public Function ZapisZoznamNaTlac() As String
    Dim rs As DAO.Recordset, s As String, strC As String
    s = "<!DOCTYPE html><html lang=""sk""><head><meta charset=""utf-8""><title>Čísla pre aplikáciu</title><style>body{font-family:Segoe UI,Arial,sans-serif;font-size:11pt}" & _
        "table{border-collapse:collapse}td,th{border:1px solid #999;padding:4px 10px;text-align:left}thead{display:table-header-group}tr{page-break-inside:avoid}</style></head><body>" & vbCrLf & _
        "<h2>Čísla zamestnancov pre aplikáciu na razenie</h2><p>Vytvorené " & Format$(Date, "d.m.yyyy") & ". Dôverné: podľa zoznamu sa dajú údaje v aplikácii priradiť ku konkrétnym ľuďom. " & _
        "Nedávajte ho do aplikácie, e-mailu ani OneDrive.</p>" & vbCrLf & "<table><thead><tr><th>Zamestnanec</th><th>Stredisko</th><th>Číslo v aplikácii</th></tr></thead><tbody>" & vbCrLf
    Set rs = CurrentDb.OpenRecordset(SqlZoznam(), dbOpenSnapshot)
    Do While Not rs.EOF
        If Not IsNull(rs!CisloVAplikacii) Then s = s & "<tr><td>" & Html(CStr(Nz(rs!Zamestnanec, ""))) & "</td><td>" & Html(CStr(Nz(rs!Stredisko, ""))) & "</td><td>" & Html(CStr(rs!CisloVAplikacii)) & "</td></tr>" & vbCrLf
        rs.MoveNext
    Loop
    rs.Close
    strC = CurrentProject.Path & "\cisla-pre-aplikaciu-DOVERNE.html"
    Call mod_00_Common.UlozUTF8Sustor(strC, s & "</tbody></table></body></html>")
    ZapisZoznamNaTlac = strC
End Function

' Len čísla, bez mien a bez skutočných osobných čísel: správca ich vloží v aplikácii pri zakladaní účtov
Public Function ZapisCisla() As String
    Dim rs As DAO.Recordset, s As String, strC As String
    Set rs = CurrentDb.OpenRecordset("SELECT M.SapCislo FROM TerminalMapaOsob AS M INNER JOIN Zamestnanci AS Z ON M.OsobneCislo = Z.OsobneCislo WHERE " & SqlAktivni() & " ORDER BY M.SapCislo;", dbOpenSnapshot)
    Do While Not rs.EOF
        s = s & CStr(rs!SapCislo) & vbCrLf
        rs.MoveNext
    Loop
    rs.Close
    strC = CurrentProject.Path & "\cisla-na-zalozenie-uctov.txt"
    Call mod_00_Common.UlozUTF8Sustor(strC, s)
    ZapisCisla = strC
End Function
