Attribute VB_Name = "mod_28_Davky"
'@Verzia 1.6.1
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_28_Davky
' POPIS: Prenos dávkami medzi aplikáciou na razenie (serverom) a týmto Accessom: súbor davka_*.dochs a potvrdenie prevzatia
'        (kontrakt 1.10.0, protokol 1, contract/README.md). Dávka je obal, vnútri sú doterajšie súbory bez zmeny, preto ich spracujú
'        doterajšie funkcie (mod_19_TerminalImport, mod_27_UdajePreAplikaciu, mod_12_TerminalPriprava).
'
'        PRÍJEM: najprv sa overí celý obal, organizácia, inštancia, označenie databázy servera (generácia) a poradie, potom všetky
'        vložené súbory nanečisto. Až keď je všetko v poriadku, zapíše sa obsah. Potvrdenie SPRACOVANÁ vznikne po zápise a spárovaní dní.
'        Spracovaná dávka sa druhýkrát nespracuje, staršia než posledná spracovaná sa nepoužije vôbec. Keď Access skončí uprostred,
'        dávku stačí načítať znova: razenia sa nezdvoja.
'
'        ODOSLANIE: dávka nesie dochs_closures.json, prípadne aj dochs_config.json, a potvrdenia, o ktorých server ešte nevie.
'        Obsah odoslanej dávky sa neuchováva (dni PN sú údaj o zdraví). Stratená dávka sa nahradí novou, tá nesie všetko.
'
'        ZÁVEREČNÁ DÁVKA mesiaca vznikla po jeho konci a všetky kiosky v nej majú odoslané razenia. Bez nej si uzávierka vyžiada dôvod.
'        Platí to len od mesiaca, od ktorého sa prenáša dávkami, a len v mesiaci, v ktorom sa razí cez kiosk alebo aplikáciu.
'
'        Šifrovaný obal .dochsx (kontrakt 1.11.0) otvára a vytvára mod_29_Sifrovanie; keď je šifrovanie zapnuté, nešifrovaný súbor sa odmietne. Vybalené súbory sú počas príjmu v dočasnom priečinku používateľa a hneď sa zmažú.
' ZOZNAM VEREJNÝCH PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - PrijmiDavku(cesta, bZapnut, bNovaGen, stav, kod) : Overí a spracuje súbor zo servera; vráti report.
' - TrebaPoslatZnova()                        : True = dávka dlho nemá potvrdenie a novšia náhrada ešte neodišla.
' - DovodPrijmu()                             : Kód dôvodu z posledného príjmu (INTERNAL = zápis sa prerušil, súbor treba načítať znova; UNUSABLE = súbor sa nedá použiť ani neskôr; INY_KLUC = zašifrovaný pre iný kľúč).
' - VytvorDavku(priecinok, rok, mes, bKonfig)  : Dávka pre server od zvoleného mesiaca; vráti cestu ("" = chyba, dôvod v SpravaDavky).
' - VytvorPotvrdenie(priecinok)                : Samostatný súbor len s potvrdeniami.
' - PotvrdKodom(kod)                           : Potvrdenie odoslanej dávky kódom zo servera.
' - ZacniNoveCislovanie()                      : Po obnove tejto databázy zo zálohy.
' - ZmenenyOdMesiaca() / TrebaNastavenia()     : Čo má niesť ďalšia dávka.
' - PlatiaDavky(rok, mes) / ChybaZaverecnejDavky(rok, mes) : Pre kontrolu pred uzávierkou.
' - PocetNepotvrdenych() / Prehlad()           : Stav prenosu.
' - CoPoslat()                                 : Čo sa zmenilo od poslednej dávky a aplikácia to má dostať ("" = nič).
' - ChybaHlavicky(...), KodPotvrdenia(...), DovodNezaverecnej(...) : Pravidlá kontraktu nad textom hlavičky (tools/test_davky.py).
'===============================================================================

Public Const DNI_NA_POTVRDENIE As Long = 3

Private Const MAGIC As String = "#DOCHS-DAVKA;1"
Private Const MAX_HLAVICKA As Long = 262144
Private Const MAX_SUBOR As Long = 52428800
Private Const MAX_POLOZIEK As Long = 200
Private Const MAX_MESIACOV As Long = 24
Private Const ZNEP_KLIENT As String = "client_voids.csv"
Private Const DNI_RAZENIA_KLIENTA As Long = 1
Private Const KLUCE As String = "kind,organization_id,stream,direction,generation,seq,batch_id,created_at,last_processed"
Private Const VYSLEDKY As String = ",RECEIVED,PROCESSED,REJECTED,SUPERSEDED,"
Private Const DOVODY As String = ",DAMAGED,WRONG_ORGANIZATION,WRONG_STREAM,UNKNOWN_PROTOCOL,BAD_SIGNATURE,GENERATION,DUPLICATE_SEQ,CONTENT,INTERNAL,"

Private Type TSysCas
    wRok As Integer
    wMesiac As Integer
    wDenTyzdna As Integer
    wDen As Integer
    wHodina As Integer
    wMinuta As Integer
    wSekunda As Integer
    wMilisekundy As Integer
End Type

Private Type TGuidCast
    Data1 As Long
    Data2 As Integer
    Data3 As Integer
    Data4(0 To 7) As Byte
End Type

#If VBA7 Then
    Private Declare PtrSafe Sub davSystemovyCas Lib "kernel32" Alias "GetSystemTime" (ByRef lpCas As TSysCas)
    Private Declare PtrSafe Function davNovyGuid Lib "ole32" Alias "CoCreateGuid" (ByRef pGuid As TGuidCast) As Long
#Else
    Private Declare Sub davSystemovyCas Lib "kernel32" Alias "GetSystemTime" (ByRef lpCas As TSysCas)
    Private Declare Function davNovyGuid Lib "ole32" Alias "CoCreateGuid" (ByRef pGuid As TGuidCast) As Long
#End If

Private mSprava As String
Private mDovod As String
Private mMesiace As String     ' mesiace, do ktorých prišli nové záznamy

Public Function DovodPrijmu() As String
    DovodPrijmu = mDovod
End Function

Public Function SpravaDavky() As String
    SpravaDavky = mSprava
End Function

'===============================================================================
' Tvar hodnôt v hlavičke
'===============================================================================
Private Function LenZnaky(ByVal s As String, ByVal strZnaky As String) As Boolean
    Dim i As Long
    For i = 1 To Len(s)
        If InStr(1, strZnaky, Mid$(s, i, 1), vbBinaryCompare) = 0 Then Exit Function
    Next i
    LenZnaky = (Len(s) > 0)
End Function

Private Function JeUuidMaly(ByVal s As String) As Boolean
    If Len(s) <> 36 Then Exit Function
    If Mid$(s, 9, 1) <> "-" Or Mid$(s, 14, 1) <> "-" Or Mid$(s, 19, 1) <> "-" Or Mid$(s, 24, 1) <> "-" Then Exit Function
    JeUuidMaly = LenZnaky(Left$(s, 8) & Mid$(s, 10, 4) & Mid$(s, 15, 4) & Mid$(s, 20, 4) & Mid$(s, 25, 12), "0123456789abcdef")
End Function

Private Function JeSha(ByVal s As String) As Boolean
    If Len(s) = 64 Then JeSha = LenZnaky(s, "0123456789abcdef")
End Function

' Celé číslo bez úvodných núl v rozsahu Long; -1 = nie je
Private Function CisloH(ByVal s As String) As Long
    CisloH = -1
    If Len(s) < 1 Or Len(s) > 10 Then Exit Function
    If Not LenZnaky(s, "0123456789") Then Exit Function
    If Len(s) > 1 And Left$(s, 1) = "0" Then Exit Function
    If CDbl(s) > 2147483647# Then Exit Function
    CisloH = CLng(s)
End Function

Private Function DniMesiaca(ByVal lRok As Long, ByVal lMes As Long) As Long
    DniMesiaca = Day(DateSerial(lRok, lMes + 1, 0))
End Function

' RRRR-MM-DDTHH:MM:SSZ, platný čas
Private Function JeUtc(ByVal s As String) As Boolean
    Dim lM As Long, lD As Long
    If Len(s) <> 20 Then Exit Function
    If Mid$(s, 5, 1) <> "-" Or Mid$(s, 8, 1) <> "-" Or Mid$(s, 14, 1) <> ":" Or Mid$(s, 17, 1) <> ":" Then Exit Function
    If StrComp(Mid$(s, 11, 1), "T", vbBinaryCompare) <> 0 Or StrComp(Right$(s, 1), "Z", vbBinaryCompare) <> 0 Then Exit Function
    If Not LenZnaky(Left$(s, 4) & Mid$(s, 6, 2) & Mid$(s, 9, 2) & Mid$(s, 12, 2) & Mid$(s, 15, 2) & Mid$(s, 18, 2), "0123456789") Then Exit Function
    lM = CLng(Mid$(s, 6, 2)): lD = CLng(Mid$(s, 9, 2))
    If CLng(Left$(s, 4)) < 2000 Or lM < 1 Or lM > 12 Or lD < 1 Then Exit Function
    If lD > DniMesiaca(CLng(Left$(s, 4)), lM) Then Exit Function
    JeUtc = (CLng(Mid$(s, 12, 2)) < 24 And CLng(Mid$(s, 15, 2)) < 60 And CLng(Mid$(s, 18, 2)) < 60)
End Function

Private Function JeInstancia(ByVal s As String) As Boolean
    If Len(s) <= 12 Then JeInstancia = LenZnaky(s, "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
End Function

Private Function VZozname(ByVal s As String, ByVal strZoznam As String) As Boolean
    If Len(s) > 0 And InStr(s, ",") = 0 Then VZozname = (InStr(1, strZoznam, "," & s & ",", vbBinaryCompare) > 0)
End Function

'===============================================================================
' Hlavička ako text: riadky ukončené LF, od #DOCHS-DAVKA po posledný riadok pred header_sha256
'===============================================================================

' Hodnota jedného kľúča ("" = nie je)
Public Function PoleHlavicky(ByVal strHlava As String, ByVal strKluc As String) As String
    Dim p As Long, q As Long
    p = InStr(1, strHlava, vbLf & strKluc & "=", vbBinaryCompare)
    If p = 0 Then Exit Function
    p = p + Len(strKluc) + 2
    q = InStr(p, strHlava, vbLf, vbBinaryCompare)
    If q = 0 Then q = Len(strHlava) + 1
    PoleHlavicky = Mid$(strHlava, p, q - p)
End Function

' Hodnoty opakovaného kľúča (source, receipt, file) oddelené LF
Public Function RiadkyHlavicky(ByVal strHlava As String, ByVal strKluc As String) As String
    Dim a() As String, i As Long, n As Long, s As String
    a = Split(strHlava, vbLf)
    n = Len(strKluc) + 1
    For i = 0 To UBound(a)
        If StrComp(Left$(a(i), n), strKluc & "=", vbBinaryCompare) = 0 Then s = s & IIf(Len(s) > 0, vbLf, "") & Mid$(a(i), n + 1)
    Next i
    RiadkyHlavicky = s
End Function

Private Function PocetR(ByVal strRiadky As String) As Long
    Dim a() As String
    If Len(strRiadky) = 0 Then Exit Function
    a = Split(strRiadky, vbLf)
    PocetR = UBound(a) + 1
End Function

' Overí hlavičku podľa kontraktu. "" = v poriadku, inak čo je zle. Neoveruje SHA-256 ani obsah súborov.
Public Function ChybaHlavicky(ByVal strHlava As String) As String
    Dim a() As String, k() As String, p() As String, i As Long, n As Long, lPor As Long, lTyp As Long, strK As String, strH As String, strVid As String
    Dim lSeq As Long, bDavka As Boolean, bServer As Boolean, nS As Long, nR As Long, nF As Long, strE As String, strP As String, strV As String
    For i = 1 To Len(strHlava)
        n = Asc(Mid$(strHlava, i, 1))
        If n <> 10 And (n < 32 Or n > 126) Then ChybaHlavicky = "hlavička smie mať len znaky ASCII a riadky ukončené LF": Exit Function
    Next i
    a = Split(strHlava, vbLf)
    k = Split(KLUCE, ",")
    If UBound(a) < UBound(k) + 2 Then ChybaHlavicky = "hlavička je neúplná": Exit Function
    If StrComp(a(0), MAGIC, vbBinaryCompare) <> 0 Then ChybaHlavicky = "neznáma verzia protokolu": Exit Function
    If Len(a(UBound(a))) > 0 Then ChybaHlavicky = "posledný riadok hlavičky nie je ukončený": Exit Function
    For i = 0 To UBound(k)
        If StrComp(Left$(a(i + 1), Len(k(i)) + 1), k(i) & "=", vbBinaryCompare) <> 0 Then ChybaHlavicky = "kľúče hlavičky nie sú v určenom poradí": Exit Function
    Next i

    strH = PoleHlavicky(strHlava, "kind")
    bDavka = (StrComp(strH, "BATCH", vbBinaryCompare) = 0)
    If Not bDavka And StrComp(strH, "RECEIPT", vbBinaryCompare) <> 0 Then ChybaHlavicky = "kind musí byť BATCH alebo RECEIPT": Exit Function
    strH = PoleHlavicky(strHlava, "direction")
    bServer = (StrComp(strH, "SRV_HR", vbBinaryCompare) = 0)
    If Not bServer And StrComp(strH, "HR_SRV", vbBinaryCompare) <> 0 Then ChybaHlavicky = "direction musí byť SRV_HR alebo HR_SRV": Exit Function
    If Not JeInstancia(PoleHlavicky(strHlava, "stream")) Then ChybaHlavicky = "neplatná inštancia": Exit Function
    If Not JeUuidMaly(PoleHlavicky(strHlava, "organization_id")) Or Not JeUuidMaly(PoleHlavicky(strHlava, "generation")) Or _
       Not JeUuidMaly(PoleHlavicky(strHlava, "batch_id")) Then ChybaHlavicky = "neplatné označenie organizácie, databázy alebo dávky": Exit Function
    lSeq = CisloH(PoleHlavicky(strHlava, "seq"))
    If lSeq < 0 Then ChybaHlavicky = "neplatné poradie": Exit Function
    If Not JeUtc(PoleHlavicky(strHlava, "created_at")) Then ChybaHlavicky = "neplatný čas vzniku": Exit Function
    strH = PoleHlavicky(strHlava, "last_processed")
    If strH <> "-" Then
        p = Split(strH, ";")
        If UBound(p) <> 2 Then ChybaHlavicky = "neplatné last_processed": Exit Function
        If Not JeUuidMaly(p(0)) Or CisloH(p(1)) < 1 Or Not JeUuidMaly(p(2)) Then ChybaHlavicky = "neplatné last_processed": Exit Function
    End If

    strVid = "|"
    For i = UBound(k) + 2 To UBound(a) - 1
        n = InStr(a(i), "=")
        If n < 2 Then ChybaHlavicky = "neznámy riadok hlavičky": Exit Function
        strK = Left$(a(i), n - 1)
        strV = Mid$(a(i), n + 1)
        If Len(strV) = 0 Then ChybaHlavicky = "prázdny riadok " & strK: Exit Function
        p = Split(strV, ";")
        strE = "neplatný riadok " & strK
        Select Case strK
            Case "source"
                lTyp = 1: nS = nS + 1
                If UBound(p) <> 2 Then ChybaHlavicky = strE: Exit Function
                If Not JeUuidMaly(p(0)) Or (p(1) <> "-" And Not JeUtc(p(1))) Or (p(2) <> "?" And CisloH(p(2)) < 0) Then ChybaHlavicky = strE: Exit Function
            Case "receipt"
                lTyp = 2: nR = nR + 1
                If UBound(p) <> 8 Then ChybaHlavicky = strE: Exit Function
                If Not JeUuidMaly(p(0)) Or Not JeSha(p(1)) Or Not VZozname(p(2), VYSLEDKY) Or Not JeUtc(p(3)) Then ChybaHlavicky = strE: Exit Function
                If CisloH(p(4)) < 0 Or CisloH(p(5)) < 0 Or CisloH(p(6)) < 0 Or CisloH(p(7)) < 0 Then ChybaHlavicky = strE: Exit Function
                If p(2) = "REJECTED" Then
                    If Not VZozname(p(8), DOVODY) Then ChybaHlavicky = strE: Exit Function
                ElseIf p(8) <> "-" Then
                    ChybaHlavicky = strE: Exit Function
                End If
                If p(2) <> "PROCESSED" And p(4) & p(5) & p(6) & p(7) <> "0000" Then ChybaHlavicky = strE: Exit Function
            Case "file"
                lTyp = 3: nF = nF + 1
                If UBound(p) <> 2 Then ChybaHlavicky = strE: Exit Function
                If CisloH(p(1)) < 0 Or Not JeSha(p(2)) Then ChybaHlavicky = strE: Exit Function
                If bServer And StrComp(p(0), ZNEP_KLIENT, vbBinaryCompare) = 0 Then
                    ' schválené zneplatnenia razení z klienta (kontrakt 1.12.0) nepatria k mesiacu
                ElseIf bServer Then
                    If MesiacSuboru(p(0)) = 0 Then ChybaHlavicky = "súbor, ktorý v dávke zo servera nemá byť": Exit Function
                    strP = IIf(Left$(p(0), 1) = "p", "voids_", "punches_") & Right$(p(0), 10)
                    If InStr(1, strHlava, vbLf & "file=" & strP & ";", vbBinaryCompare) = 0 Then ChybaHlavicky = "mesiac nemá obidva súbory (punches_ a voids_)": Exit Function
                ElseIf p(0) <> "dochs_closures.json" And p(0) <> "dochs_config.json" Then
                    ChybaHlavicky = "súbor, ktorý v dávke z HR nemá byť": Exit Function
                End If
            Case Else
                ChybaHlavicky = "neznámy kľúč hlavičky": Exit Function
        End Select
        If lTyp < lPor Then ChybaHlavicky = "riadky hlavičky nie sú v určenom poradí": Exit Function
        lPor = lTyp
        If InStr(1, strVid, "|" & lTyp & p(0) & "|", vbBinaryCompare) > 0 Then ChybaHlavicky = "rovnaká položka je v hlavičke dvakrát": Exit Function
        strVid = strVid & lTyp & p(0) & "|"
    Next i
    If nS > MAX_POLOZIEK Or nR > MAX_POLOZIEK Or nF > MAX_POLOZIEK Then ChybaHlavicky = "priveľa položiek v hlavičke": Exit Function
    If bDavka And (lSeq = 0 Or nF = 0) Then ChybaHlavicky = "dávka nemá poradie alebo súbory": Exit Function
    If Not bDavka And (lSeq <> 0 Or nF > 0 Or nS > 0 Or nR = 0) Then ChybaHlavicky = "potvrdenie má mať len riadky receipt": Exit Function
    If Not bServer And nS > 0 Then ChybaHlavicky = "zdroje smie posielať len server"
End Function

' RRRRMM z názvu punches_RRRRMM.csv alebo voids_RRRRMM.csv, 0 = iný názov
Private Function MesiacSuboru(ByVal strNazov As String) As Long
    Dim s As String, lM As Long
    If StrComp(Left$(strNazov, 8), "punches_", vbBinaryCompare) = 0 Then
        s = Mid$(strNazov, 9)
    ElseIf StrComp(Left$(strNazov, 6), "voids_", vbBinaryCompare) = 0 Then
        s = Mid$(strNazov, 7)
    End If
    If Len(s) <> 10 Then Exit Function
    If StrComp(Right$(s, 4), ".csv", vbBinaryCompare) <> 0 Or Not LenZnaky(Left$(s, 6), "0123456789") Then Exit Function
    lM = CLng(Mid$(s, 5, 2))
    If lM < 1 Or lM > 12 Or CLng(Left$(s, 4)) < 2000 Then Exit Function
    MesiacSuboru = CLng(Left$(s, 6))
End Function

' Zloží hlavičku bez posledného riadka header_sha256. Riadky potvrdení a súborov sú oddelené LF.
Public Function ZlozHlavicku(ByVal bDavka As Boolean, ByVal strOrg As String, ByVal strInst As String, ByVal strGen As String, ByVal lSeq As Long, ByVal strId As String, _
                             ByVal strCas As String, ByVal strPosl As String, ByVal strPotvrdenia As String, ByVal strSubory As String) As String
    Dim s As String
    s = MAGIC & vbLf & "kind=" & IIf(bDavka, "BATCH", "RECEIPT") & vbLf & "organization_id=" & strOrg & vbLf & "stream=" & strInst & vbLf & "direction=HR_SRV" & vbLf & _
        "generation=" & strGen & vbLf & "seq=" & lSeq & vbLf & "batch_id=" & strId & vbLf & "created_at=" & strCas & vbLf & _
        "last_processed=" & IIf(Len(strPosl) > 0, strPosl, "-") & vbLf
    If Len(strPotvrdenia) > 0 Then s = s & "receipt=" & Replace(strPotvrdenia, vbLf, vbLf & "receipt=") & vbLf
    If Len(strSubory) > 0 Then s = s & "file=" & Replace(strSubory, vbLf, vbLf & "file=") & vbLf
    ZlozHlavicku = s
End Function

' Kód na ručné potvrdenie (10 znakov z SHA-256, rovnaký na oboch stranách)
Public Function KodPotvrdenia(ByVal strId As String, ByVal strSha As String, ByVal strVysledok As String) As String
    Dim h As String, i As Long, s As String
    h = mod_19_TerminalImport.Sha256Text("DOCHS-POTVRDENIE|1|" & strId & "|" & strSha & "|" & strVysledok)
    For i = 0 To 9
        s = s & Mid$("0123456789ABCDEFGHJKMNPQRSTVWXYZ", (CLng("&H" & Mid$(h, i * 2 + 1, 2)) Mod 32) + 1, 1)
    Next i
    KodPotvrdenia = Left$(s, 5) & "-" & Mid$(s, 6)
End Function

Public Function UpravKod(ByVal strKod As String) As String
    Dim s As String
    s = UCase$(Replace(Replace(Replace(strKod, " ", ""), "-", ""), vbTab, ""))
    s = Replace(Replace(Replace(s, "O", "0"), "I", "1"), "L", "1")
    UpravKod = Left$(s, 5) & "-" & Mid$(s, 6)
End Function

'===============================================================================
' Čas: hlavička má UTC, Access miestny čas (Europe/Bratislava)
'===============================================================================
Private Function PoslednaNedela(ByVal lRok As Long, ByVal lMes As Long) As Date
    Dim d As Date
    d = DateSerial(lRok, lMes + 1, 0)
    PoslednaNedela = d - (Weekday(d, vbMonday) Mod 7)
End Function

Private Function Dve(ByVal l As Long) As String
    Dve = Right$("0" & l, 2)
End Function

Private Function CasUtc(ByVal d As Date) As String
    CasUtc = Year(d) & "-" & Dve(Month(d)) & "-" & Dve(Day(d)) & "T" & Dve(Hour(d)) & ":" & Dve(Minute(d)) & ":" & Dve(Second(d)) & "Z"
End Function

' Prvý okamih po konci mesiaca v UTC
Public Function KoniecMesiacaUtc(ByVal lRok As Long, ByVal lMes As Long) As String
    Dim d As Date
    d = DateSerial(lRok, lMes + 1, 1)
    KoniecMesiacaUtc = CasUtc(DateAdd("h", IIf(Month(d) >= 4 And Month(d) <= 10, -2, -1), d))
End Function

' UTC z hlavičky ako miestny čas RRRR-MM-DD HH:MM:SS (letný čas od poslednej nedele marca do poslednej nedele októbra, vždy 01:00 UTC)
Public Function UtcNaMiestny(ByVal strUtc As String) As String
    Dim d As Date, lRok As Long, bLeto As Boolean
    lRok = CLng(Left$(strUtc, 4))
    d = DateSerial(lRok, CLng(Mid$(strUtc, 6, 2)), CLng(Mid$(strUtc, 9, 2))) + TimeSerial(CLng(Mid$(strUtc, 12, 2)), CLng(Mid$(strUtc, 15, 2)), CLng(Mid$(strUtc, 18, 2)))
    bLeto = (strUtc >= CasUtc(PoslednaNedela(lRok, 3) + TimeSerial(1, 0, 0)) And strUtc < CasUtc(PoslednaNedela(lRok, 10) + TimeSerial(1, 0, 0)))
    UtcNaMiestny = Replace(Left$(CasUtc(DateAdd("h", IIf(bLeto, 2, 1), d)), 19), "T", " ")
End Function

Private Function TerazUtcD() As Date
    Dim t As TSysCas
    Call davSystemovyCas(t)
    TerazUtcD = DateSerial(t.wRok, t.wMesiac, t.wDen) + TimeSerial(t.wHodina, t.wMinuta, t.wSekunda)
End Function

Public Function TerazUtc() As String
    TerazUtc = CasUtc(TerazUtcD())
End Function

Public Function NovyUuid() As String
    Dim g As TGuidCast, i As Long, s As String
    If davNovyGuid(g) <> 0 Then Err.Raise vbObjectError + 2801, "mod_28_Davky.NovyUuid", "Windows nevytvoril jedinečné označenie."
    s = Right$("0000000" & Hex$(g.Data1), 8) & "-" & Right$("000" & Hex$(g.Data2), 4) & "-" & Right$("000" & Hex$(g.Data3), 4) & "-" & _
        Right$("0" & Hex$(g.Data4(0)), 2) & Right$("0" & Hex$(g.Data4(1)), 2) & "-"
    For i = 2 To 7
        s = s & Right$("0" & Hex$(g.Data4(i)), 2)
    Next i
    NovyUuid = LCase$(s)
End Function

'===============================================================================
' Záverečná dávka
'===============================================================================

' Prečo dávka s touto hlavičkou nie je záverečná za mesiac; "" = je
Public Function DovodNezaverecnej(ByVal strHlava As String, ByVal lRok As Long, ByVal lMes As Long) As String
    Dim strKoniec As String, a() As String, p() As String, i As Long, strZ As String, s As String
    If InStr(1, strHlava, vbLf & "file=punches_" & Format$(lRok, "0000") & Format$(lMes, "00") & ".csv;", vbBinaryCompare) = 0 Then
        DovodNezaverecnej = "dávka tento mesiac nenesie"
        Exit Function
    End If
    strKoniec = KoniecMesiacaUtc(lRok, lMes)
    If PoleHlavicky(strHlava, "created_at") < strKoniec Then s = "vznikla pred koncom mesiaca"
    strZ = RiadkyHlavicky(strHlava, "source")
    If Len(strZ) > 0 Then
        a = Split(strZ, vbLf)
        For i = 0 To UBound(a)
            p = Split(a(i), ";")
            If p(1) = "-" Or p(1) < strKoniec Then
                s = s & IIf(Len(s) > 0, "; ", "") & "kiosk " & Left$(p(0), 8) & " sa po konci mesiaca nespojil"
            ElseIf p(2) = "?" Then
                s = s & IIf(Len(s) > 0, "; ", "") & "kiosk " & Left$(p(0), 8) & " nehlási neodoslané razenia"
            ElseIf p(2) <> "0" Then
                s = s & IIf(Len(s) > 0, "; ", "") & "kiosk " & Left$(p(0), 8) & " má neodoslané razenia: " & p(2)
            End If
        Next i
    End If
    DovodNezaverecnej = s
End Function

' Prenáša sa v tomto mesiaci dávkami?
Public Function PlatiaDavky(ByVal lRok As Long, ByVal lMes As Long) As Boolean
    Dim strOd As String, strZ As String
    If mod_00_Common.GetNastavenie("DavkyZapnute", "") <> "A" Then Exit Function
    strOd = mod_00_Common.GetNastavenie("DavkyOdMesiaca", "")
    If Len(strOd) = 7 And Format$(lRok, "0000") & "-" & Format$(lMes, "00") < strOd Then Exit Function
    strZ = mod_12_TerminalPriprava.ZdrojeMesiaca(mod_00_Common.GetNastavenie("ZdrojeRazeni", ""), lRok, lMes)
    PlatiaDavky = (Len(strZ) = 0 Or InStr(strZ, "T") > 0)
End Function

' "" = záverečná dávka mesiaca je spracovaná, alebo sa v ňom dávkami neprenáša
Public Function ChybaZaverecnejDavky(ByVal lRok As Long, ByVal lMes As Long) As String
    Dim db As DAO.Database, rs As DAO.Recordset, s As String, strPrvy As String, strKedy As String, strH As String
    On Error GoTo Chyba
    If Not PlatiaDavky(lRok, lMes) Then Exit Function
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    Set rs = db.OpenRecordset("SELECT Vznikla, Hlavicka FROM DavkyPrijate WHERE Vysledok = 'PROCESSED' AND Vznikla >= '" & Format$(lRok, "0000") & "-" & Format$(lMes, "00") & "' ORDER BY Vznikla DESC;", dbOpenSnapshot)
    Do While Not rs.EOF
        strH = CStr(Nz(rs!Hlavicka, ""))
        s = DovodNezaverecnej(strH, lRok, lMes)
        If Len(s) = 0 Then rs.Close: Exit Function
        If Len(strPrvy) = 0 And Left$(s, 11) <> "dávka tento" Then
            strPrvy = s
            strKedy = Left$(UtcNaMiestny(CStr(rs!Vznikla)), 16)
        End If
        rs.MoveNext
    Loop
    rs.Close
    ChybaZaverecnejDavky = "Záverečná dávka z aplikácie za " & lMes & "/" & lRok & " chýba" & _
        IIf(Len(strPrvy) > 0, " (posledná z " & strKedy & ": " & strPrvy & ")", " (za tento mesiac neprišla žiadna)") & ". Posledné razenia môžu chýbať."
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_28_Davky.ChybaZaverecnejDavky", "ERROR", Err.Description)
    ChybaZaverecnejDavky = "Záverečná dávka za " & lMes & "/" & lRok & " sa nedala overiť: " & Err.Description
End Function

'===============================================================================
' Evidencia
'===============================================================================
Public Sub ZabezpecTabulky(ByRef db As DAO.Database)
    If Not mod_00_Common.TabulkaExistujeDB(db, "DavkyPrijate") Then
        db.Execute "CREATE TABLE DavkyPrijate (ID AUTOINCREMENT PRIMARY KEY, DavkaID TEXT(36), Sucet TEXT(64), Generacia TEXT(36), Poradie LONG, Vznikla TEXT(20), PrijataKedy DATETIME, " & _
                   "Vysledok TEXT(12), Dovod TEXT(20), CasVysledku TEXT(20), Nove LONG, Zname LONG, Cakajuce LONG, Chybne LONG, Hlavicka LONGTEXT, VDavke LONG, Potvrdena YESNO)", dbFailOnError
        db.Execute "CREATE UNIQUE INDEX idxDP_Davka ON DavkyPrijate (DavkaID)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, "DavkyOdoslane") Then
        db.Execute "CREATE TABLE DavkyOdoslane (ID AUTOINCREMENT PRIMARY KEY, DavkaID TEXT(36), Sucet TEXT(64), Generacia TEXT(36), Poradie LONG, Vznikla TEXT(20), VytvorenaKedy DATETIME, " & _
                   "OdMesiaca TEXT(7), VerziaNastaveni LONG, Vysledok TEXT(12), Dovod TEXT(20), CasVysledku TEXT(20), Nove LONG, Zname LONG, Cakajuce LONG, Chybne LONG)", dbFailOnError
        db.Execute "CREATE UNIQUE INDEX idxDO_Davka ON DavkyOdoslane (DavkaID)", dbFailOnError
    End If
End Sub

' Uloží nastavenie a overí, že sa naozaj uložilo (na ňom závisí poradie dávok)
Private Sub Uloz(ByVal strKluc As String, ByVal strHodnota As String, ByVal strPopis As String)
    Call mod_00_Common.SetNastavenie(strKluc, strHodnota, strPopis)
    If mod_00_Common.GetNastavenie(strKluc, "") <> strHodnota Then Err.Raise vbObjectError + 2802, "mod_28_Davky.Uloz", "Nastavenie " & strKluc & " sa nepodarilo uložiť."
End Sub

Private Function MojaGeneracia() As String
    Dim s As String
    s = mod_00_Common.GetNastavenie("DavkyGeneracia", "")
    If Not JeUuidMaly(s) Then
        s = NovyUuid()
        Call Uloz("DavkyGeneracia", s, "Prenos dávkami: označenie tejto databázy")
        Call Uloz("DavkyPoradie", "0", "Prenos dávkami: číslo poslednej vytvorenej dávky")
    End If
    MojaGeneracia = s
End Function

Private Sub ZapisPrijatu(ByRef db As DAO.Database, ByVal strHlava As String, ByVal strSha As String, ByVal strVysledok As String, ByVal strDovod As String, _
                         ByVal lNove As Long, ByVal lZname As Long, ByVal lCaka As Long, ByVal lChyb As Long)
    Dim rs As DAO.Recordset, strId As String
    strId = PoleHlavicky(strHlava, "batch_id")
    Set rs = db.OpenRecordset("SELECT * FROM DavkyPrijate WHERE DavkaID = " & mod_00_Common.SqlText(strId) & ";", dbOpenDynaset)
    If rs.EOF Then
        rs.AddNew
        rs!DavkaID = strId
    ElseIf rs!Vysledok = "PROCESSED" Or rs!Vysledok = "SUPERSEDED" Then
        rs.Close          ' konečný výsledok sa neprepisuje (napr. poškodenou kópiou tej istej dávky)
        Exit Sub
    Else
        rs.Edit
    End If
    rs!Sucet = strSha
    rs!Generacia = PoleHlavicky(strHlava, "generation")
    rs!Poradie = CLng(PoleHlavicky(strHlava, "seq"))
    rs!Vznikla = PoleHlavicky(strHlava, "created_at")
    rs!PrijataKedy = Now
    rs!Vysledok = strVysledok
    rs!Dovod = strDovod
    rs!CasVysledku = CasUtc(TerazUtcD())
    rs!Nove = lNove: rs!Zname = lZname: rs!Cakajuce = lCaka: rs!Chybne = lChyb
    rs!Hlavicka = strHlava
    rs!VDavke = 0
    rs!Potvrdena = False
    rs.Update
    rs.Close
End Sub

' Potvrdenia, o ktorých server ešte nevie (riadky receipt oddelené LF)
Private Function CakajucePotvrdenia(ByRef db As DAO.Database) As String
    Dim rs As DAO.Recordset, s As String, n As Long
    Set rs = db.OpenRecordset("SELECT * FROM DavkyPrijate WHERE Potvrdena = False AND (Generacia = " & mod_00_Common.SqlText(mod_00_Common.GetNastavenie("DavkyServerGeneracia", "")) & _
                              " OR Vysledok = 'REJECTED') ORDER BY ID DESC;", dbOpenSnapshot)
    Do While Not rs.EOF And n < MAX_POLOZIEK
        s = rs!DavkaID & ";" & rs!Sucet & ";" & rs!Vysledok & ";" & rs!CasVysledku & ";" & rs!Nove & ";" & rs!Zname & ";" & rs!Cakajuce & ";" & rs!Chybne & ";" & rs!Dovod & IIf(n > 0, vbLf, "") & s
        n = n + 1
        rs.MoveNext
    Loop
    rs.Close
    CakajucePotvrdenia = s
End Function

' Posledná spracovaná dávka servera v tvare generácia;poradie;id, "" = žiadna
Private Function PoslednaSpracovana(ByRef db As DAO.Database) As String
    Dim rs As DAO.Recordset
    Set rs = db.OpenRecordset("SELECT TOP 1 Generacia, Poradie, DavkaID FROM DavkyPrijate WHERE Vysledok = 'PROCESSED' AND Generacia = " & _
                              mod_00_Common.SqlText(mod_00_Common.GetNastavenie("DavkyServerGeneracia", "")) & " ORDER BY Poradie DESC;", dbOpenSnapshot)
    If Not rs.EOF Then PoslednaSpracovana = rs!Generacia & ";" & rs!Poradie & ";" & rs!DavkaID
    rs.Close
End Function

' Konečný výsledok odoslanej dávky. Po spracovaní sú staršie nevybavené prekonané a server pozná aj potvrdenia, ktoré dávka niesla.
Private Sub DokonciOdoslanu(ByRef db As DAO.Database, ByVal strId As String, ByVal strVysledok As String, ByVal strCas As String)
    Dim rs As DAO.Recordset, lPor As Long, strGen As String, bVsetko As Boolean, strOd As String
    Set rs = db.OpenRecordset("SELECT * FROM DavkyOdoslane WHERE DavkaID = " & mod_00_Common.SqlText(strId) & ";", dbOpenDynaset)
    If rs.EOF Then rs.Close: Exit Sub
    rs.Edit
    rs!Vysledok = strVysledok
    rs!CasVysledku = strCas
    If strVysledok <> "REJECTED" Then rs!Dovod = "-"
    lPor = CLng(rs!Poradie)
    strGen = CStr(rs!Generacia)
    strOd = MesiacText(NajskorsiMesiac())
    bVsetko = (CStr(Nz(rs!OdMesiaca, "9999-12")) <= strOd)
    rs.Update
    rs.Close
    If strVysledok <> "PROCESSED" Then Exit Sub
    db.Execute "UPDATE DavkyOdoslane SET Vysledok = 'SUPERSEDED', CasVysledku = " & mod_00_Common.SqlText(strCas) & " WHERE Generacia = " & mod_00_Common.SqlText(strGen) & " AND Poradie < " & lPor & _
               " AND (Vysledok Is Null OR Vysledok NOT IN ('PROCESSED','SUPERSEDED'))", dbFailOnError
    If strGen = mod_00_Common.GetNastavenie("DavkyGeneracia", "") Then
        db.Execute "UPDATE DavkyPrijate SET Potvrdena = True WHERE VDavke > 0 AND VDavke <= " & lPor, dbFailOnError
    End If
    If bVsetko Then Call Uloz("DavkyPoslatVsetko", "0", "Prenos dávkami: 1 = server bol obnovený zo zálohy, ďalšia dávka má niesť všetko")
End Sub

' Potvrdenia a posledná spracovaná dávka z hlavičky servera. Zapíše, čo sa zmenilo, do reportu.
Private Sub PouziPotvrdenia(ByRef db As DAO.Database, ByVal strHlava As String, ByRef rep As String)
    Dim a() As String, p() As String, i As Long, strR As String, rs As DAO.Recordset, strCas As String, strLP As String, strGen As String
    Dim lTop As Long, lHotova As Long, v As Variant, strStav As String, strStare As String
    strCas = PoleHlavicky(strHlava, "created_at")
    strGen = MojaGeneracia()
    strR = RiadkyHlavicky(strHlava, "receipt")
    If Len(strR) > 0 Then
        a = Split(strR, vbLf)
        For i = 0 To UBound(a)
            p = Split(a(i), ";")
            Set rs = db.OpenRecordset("SELECT * FROM DavkyOdoslane WHERE DavkaID = " & mod_00_Common.SqlText(p(0)) & ";", dbOpenDynaset)
            If Not rs.EOF Then
                strStav = CStr(Nz(rs!Vysledok, ""))
                ' konečný výsledok sa nemení; iný súčet uzná len odmietnutie (súbor sa mohol poškodiť cestou); staršia správa neprepíše novšiu
                If strStav <> "PROCESSED" And strStav <> "SUPERSEDED" And (p(2) = "REJECTED" Or p(1) = CStr(rs!Sucet)) And _
                   (p(2) = "PROCESSED" Or p(2) = "SUPERSEDED" Or CStr(Nz(rs!CasVysledku, "")) < p(3)) Then
                    rs.Edit
                    rs!Vysledok = p(2): rs!CasVysledku = p(3): rs!Dovod = p(8)
                    rs!Nove = CLng(p(4)): rs!Zname = CLng(p(5)): rs!Cakajuce = CLng(p(6)): rs!Chybne = CLng(p(7))
                    rep = rep & "Server potvrdil našu dávku č. " & rs!Poradie & ": " & PopisVysledku(p(2), p(8)) & IIf(p(2) = "PROCESSED", " (zmien " & p(4) & ", bez zmeny " & p(5) & ", neznáme čísla " & p(7) & ")", "") & vbCrLf
                    rs.Update
                    rs.Close
                    If p(2) = "PROCESSED" Or p(2) = "SUPERSEDED" Then Call DokonciOdoslanu(db, p(0), p(2), p(3))
                Else
                    rs.Close
                End If
            Else
                rs.Close
            End If
        Next i
    End If

    ' stará hlavička o stave servera nič nehovorí
    If strCas <= mod_00_Common.GetNastavenie("DavkyServerNaposledy", "") Then Exit Sub
    Call Uloz("DavkyServerNaposledy", strCas, "Prenos dávkami: čas vzniku najnovšieho súboru zo servera (UTC)")
    lTop = CLng(Val(mod_00_Common.GetNastavenie("DavkyPoradie", "0")))
    v = DMax("Poradie", "DavkyOdoslane", "Vysledok = 'PROCESSED' AND Generacia = " & mod_00_Common.SqlText(strGen) & " AND CasVysledku < " & mod_00_Common.SqlText(strCas))
    lHotova = CLng(Nz(v, 0))
    strLP = PoleHlavicky(strHlava, "last_processed")
    strStare = mod_00_Common.GetNastavenie("DavkyStareGeneracie", "")
    If strLP = "-" Then
        If lHotova > 0 Then Call ServerObnoveny(db, rep)
        Exit Sub
    End If
    p = Split(strLP, ";")
    If p(0) = strGen Then
        If CLng(p(1)) > lTop Or DCount("*", "DavkyOdoslane", "DavkaID = " & mod_00_Common.SqlText(p(2))) = 0 Then
            Call TatoObnovena(rep)
            Exit Sub
        End If
        strStav = CStr(Nz(DLookup("Vysledok", "DavkyOdoslane", "DavkaID = " & mod_00_Common.SqlText(p(2))), ""))
        If strStav <> "PROCESSED" And strStav <> "SUPERSEDED" Then
            Call DokonciOdoslanu(db, p(2), "PROCESSED", strCas)
            rep = rep & "Server spracoval našu dávku č. " & p(1) & "." & vbCrLf
        End If
        If CLng(p(1)) < lHotova Then Call ServerObnoveny(db, rep)
    ElseIf InStr(strStare, p(0)) = 0 Then
        If lTop = 0 Then
            ' z tejto databázy ešte nič neodišlo, poradie sa nemá čo zraziť; server si nové označenie vypýta potvrdiť sám
            rep = rep & "Server doteraz poznal inú databázu HR. Po nahratí prvej dávky v aplikácii potvrďte jej nové označenie." & vbCrLf
        Else
            Call TatoObnovena(rep)
        End If
    ElseIf lHotova > 0 Then
        Call ServerObnoveny(db, rep)
    End If
End Sub

Private Sub ServerObnoveny(ByRef db As DAO.Database, ByRef rep As String)
    Call Uloz("DavkyPoslatVsetko", "1", "Prenos dávkami: 1 = server bol obnovený zo zálohy, ďalšia dávka má niesť všetko")
    db.Execute "UPDATE DavkyPrijate SET Potvrdena = False, VDavke = 0", dbFailOnError
    rep = rep & "SKONTROLUJTE: server nepozná dávku, ktorú už spracoval (bol obnovený zo zálohy). Vytvorte preň novú dávku, bude niesť všetko." & vbCrLf
End Sub

Private Sub TatoObnovena(ByRef rep As String)
    Call Uloz("DavkyObnovena", "1", "Prenos dávkami: 1 = táto databáza bola obnovená zo zálohy, treba nové číslovanie")
    rep = rep & "SKONTROLUJTE: server pozná novšiu dávku z tohto Accessu, než je v databáze (databáza bola obnovená zo zálohy). Pred ďalšou dávkou potvrďte nové číslovanie." & vbCrLf
End Sub

Public Function TrebaNoveCislovanie() As Boolean
    TrebaNoveCislovanie = (mod_00_Common.GetNastavenie("DavkyObnovena", "0") = "1")
End Function

' Nové označenie databázy po obnove zo zálohy: poradie ide od 1, server si nové označenie vypýta potvrdiť. "" = v poriadku
Public Function ZacniNoveCislovanie() As String
    Dim db As DAO.Database, strStara As String, strStare As String
    On Error GoTo Chyba
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strStara = MojaGeneracia()
    strStare = Left$(strStara & IIf(Len(mod_00_Common.GetNastavenie("DavkyStareGeneracie", "")) > 0, ";" & mod_00_Common.GetNastavenie("DavkyStareGeneracie", ""), ""), 221)
    Call Uloz("DavkyStareGeneracie", strStare, "Prenos dávkami: staršie označenia tejto databázy")
    Call Uloz("DavkyGeneracia", NovyUuid(), "Prenos dávkami: označenie tejto databázy")
    Call Uloz("DavkyPoradie", "0", "Prenos dávkami: číslo poslednej vytvorenej dávky")
    db.Execute "UPDATE DavkyOdoslane SET Vysledok = 'SUPERSEDED', CasVysledku = '" & CasUtc(TerazUtcD()) & "' WHERE Vysledok Is Null OR Vysledok NOT IN ('PROCESSED','SUPERSEDED')", dbFailOnError
    db.Execute "UPDATE DavkyPrijate SET VDavke = 0 WHERE Potvrdena = False", dbFailOnError
    Call Uloz("DavkyPoslatVsetko", "1", "Prenos dávkami: 1 = server bol obnovený zo zálohy, ďalšia dávka má niesť všetko")
    Call Uloz("DavkyObnovena", "0", "Prenos dávkami: 1 = táto databáza bola obnovená zo zálohy, treba nové číslovanie")
    Call mod_00_Common.ZapisLog("mod_28_Davky.ZacniNoveCislovanie", "WARN", "Nové číslovanie dávok, potvrdil " & mod_00_Common.Uzivatel())
    Exit Function
Chyba:
    ZacniNoveCislovanie = "Nové číslovanie sa nepodarilo: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_28_Davky.ZacniNoveCislovanie", "ERROR", Err.Description)
End Function

Public Function PopisVysledku(ByVal strVysledok As String, ByVal strDovod As String) As String
    Select Case strVysledok
        Case "PROCESSED": PopisVysledku = "spracovaná"
        Case "SUPERSEDED": PopisVysledku = "prekonaná novšou"
        Case "RECEIVED": PopisVysledku = "prevzatá, čaká na spracovanie"
        Case "REJECTED"
            PopisVysledku = "odmietnutá"
            Select Case strDovod
                Case "DAMAGED": PopisVysledku = PopisVysledku & " (súbor je poškodený)"
                Case "GENERATION": PopisVysledku = PopisVysledku & " (nepotvrdené označenie databázy)"
                Case "DUPLICATE_SEQ": PopisVysledku = PopisVysledku & " (číslo dávky sa už použilo)"
                Case "CONTENT": PopisVysledku = PopisVysledku & " (chyba v obsahu)"
                Case "INTERNAL": PopisVysledku = PopisVysledku & " (chyba pri zápise)"
                Case Else: PopisVysledku = PopisVysledku & IIf(Len(strDovod) > 1, " (" & strDovod & ")", "")
            End Select
        Case Else: PopisVysledku = "bez potvrdenia"
    End Select
End Function

'===============================================================================
' Súbor
'===============================================================================
Private Function DocasnyPriecinok() As String
    Dim s As String
    s = Environ$("TEMP")
    If Len(s) = 0 Then s = CurrentProject.Path
    DocasnyPriecinok = s & "\dochs_davka\"
End Function

' Zmaže vybalené súbory (aj po predošlom páde). Obsahujú osobné čísla a časy.
Private Sub VycistiDocasne()
    Dim strP As String, s As String, n As Long
    On Error Resume Next
    strP = DocasnyPriecinok()
    s = Dir(strP & "*.*")
    Do While Len(s) > 0 And n < 500
        Kill strP & s
        If Err.Number <> 0 Then
            Call mod_00_Common.ZapisLog("mod_28_Davky.VycistiDocasne", "WARN", "Dočasný súbor sa nezmazal: " & Err.Description)
            Exit Do
        End If
        n = n + 1
        s = Dir(strP & "*.*")
    Loop
    Err.Clear
    RmDir Left$(strP, Len(strP) - 1)
    Err.Clear
End Sub

Private Sub PripravDocasny()
    Dim strP As String
    Call VycistiDocasne
    strP = DocasnyPriecinok()
    If Len(Dir(Left$(strP, Len(strP) - 1), vbDirectory)) = 0 Then MkDir Left$(strP, Len(strP) - 1)
End Sub

Private Sub ZapisBajty(ByVal strCesta As String, ByRef b() As Byte, ByVal lOd As Long, ByVal lDlzka As Long)
    Dim c() As Byte, i As Long, f As Integer
    If Len(Dir(strCesta)) > 0 Then Kill strCesta
    f = FreeFile
    Open strCesta For Binary Access Write As #f
    If lDlzka > 0 Then
        ReDim c(0 To lDlzka - 1)
        For i = 0 To lDlzka - 1
            c(i) = b(lOd + i)
        Next i
        Put #f, 1, c
    End If
    Close #f
End Sub

' Nájde a overí hlavičku v bajtoch súboru. Vráti hlavičku ("" = nedá sa použiť, dôvod v strChyba) a pozíciu prvého vloženého súboru.
Private Function CitajHlavicku(ByRef b() As Byte, ByVal lN As Long, ByRef lObsah As Long, ByRef strChyba As String) As String
    Dim c() As Byte, i As Long, n As Long, s As String, p As Long, strH As String
    n = IIf(lN < MAX_HLAVICKA, lN, MAX_HLAVICKA)
    ReDim c(0 To n - 1)
    For i = 0 To n - 1
        c(i) = b(i)
    Next i
    s = StrConv(c, vbUnicode)
    If StrComp(Left$(s, 13), "#DOCHS-DAVKA;", vbBinaryCompare) <> 0 Then strChyba = "Súbor nie je dávka z aplikácie (davka_*.dochs).": Exit Function
    If StrComp(Left$(s, Len(MAGIC) + 1), MAGIC & vbLf, vbBinaryCompare) <> 0 Then strChyba = "Dávka má novšiu verziu protokolu. Aktualizujte tento Access.": Exit Function
    p = InStr(1, s, vbLf & "header_sha256=", vbBinaryCompare)
    If p = 0 Or p + 15 + 64 > n Then strChyba = "Súbor je neúplný alebo poškodený. Stiahnite ho znova.": Exit Function
    strH = Left$(s, p)
    If StrComp(Mid$(s, p + 15, 65), mod_19_TerminalImport.Sha256Hex(b, 0, p) & vbLf, vbBinaryCompare) <> 0 Then strChyba = "Hlavička dávky je poškodená. Stiahnite súbor znova.": Exit Function
    strChyba = ChybaHlavicky(strH)
    If Len(strChyba) > 0 Then strChyba = "Neplatná hlavička dávky: " & strChyba & ".": Exit Function
    lObsah = p + 15 + 64        ' index prvého bajtu za riadkom header_sha256
    CitajHlavicku = strH
End Function

' Dĺžky a SHA-256 vložených súborov. "" = v poriadku
Private Function ChybaObsahu(ByRef b() As Byte, ByVal lN As Long, ByVal lObsah As Long, ByVal strHlava As String) As String
    Dim a() As String, p() As String, i As Long, lPoz As Long, strF As String
    lPoz = lObsah
    strF = RiadkyHlavicky(strHlava, "file")
    If Len(strF) > 0 Then
        a = Split(strF, vbLf)
        For i = 0 To UBound(a)
            p = Split(a(i), ";")
            If CDbl(lPoz) + CDbl(p(1)) > lN Then ChybaObsahu = p(0) & " je neúplný": Exit Function
            If mod_19_TerminalImport.Sha256Hex(b, lPoz, CLng(p(1))) <> p(2) Then ChybaObsahu = p(0) & " je poškodený": Exit Function
            lPoz = lPoz + CLng(p(1))
        Next i
    End If
    If lPoz <> lN Then ChybaObsahu = "za posledným súborom sú údaje navyše"
End Function

'===============================================================================
' PRÍJEM
'===============================================================================

'-------------------------------------------------------------------------------
' Overí a spracuje súbor zo servera. strStav: NEPOUZITA (nič sa nestalo, potvrdenie nevzniklo), ZAPNUT a GENERACIA (treba potvrdenie človeka, zavolajte
' znova s bZapnut alebo bNovaGen), UZ_BOLA, POTVRDENIA, PROCESSED, SUPERSEDED, REJECTED. strKod = kód na ručné potvrdenie.
' bOdmietniGen = človek nové označenie servera nepotvrdil.
'-------------------------------------------------------------------------------
Public Function PrijmiDavku(ByVal strCesta As String, ByVal bZapnut As Boolean, ByVal bNovaGen As Boolean, ByVal bOdmietniGen As Boolean, ByRef strStav As String, ByRef strKod As String) As String
    Dim db As DAO.Database, rs As DAO.Recordset, b() As Byte, lN As Long, lObsah As Long, strH As String, strChyba As String, strSha As String, rep As String
    Dim strId As String, strGen As String, lSeq As Long, strOrg As String, strSrvGen As String, strVys As String, strDov As String, v As Variant, lTop As Long, bZapis As Boolean
    Dim lNove As Long, lZname As Long, lCaka As Long, lChyb As Long, strInst As String, lOd As Long, bObal As Boolean
    On Error GoTo Chyba
    strStav = "NEPOUZITA": strKod = "": mDovod = ""
    lN = FileLen(strCesta)
    If lN < 200 Then mDovod = "UNUSABLE": PrijmiDavku = "Súbor nie je dávka z aplikácie (davka_*.dochs).": Exit Function
    If lN > MAX_SUBOR Then PrijmiDavku = "Súbor je väčší než 50 MB.": Exit Function
    lN = mod_19_TerminalImport.CitajBajty(strCesta, b)
    ' súbor z iných ciest než priamo z aplikácie je zašifrovaný; podpis sa overí skôr, než sa z neho čokoľvek použije
    bObal = mod_29_Sifrovanie.JeObal(b, lN)
    If bObal Then
        If Not mod_29_Sifrovanie.OtvorObal(b, lN, strChyba) Then
            If mod_29_Sifrovanie.ObalJeVadny() Then mDovod = "UNUSABLE"
            If mod_29_Sifrovanie.ObalPreInyKluc() Then mDovod = "INY_KLUC"
            PrijmiDavku = strChyba
            Exit Function
        End If
    ElseIf mod_29_Sifrovanie.JeZapnute() Then
        PrijmiDavku = "Šifrovanie je zapnuté, nešifrovaná dávka sa neprijíma. Nič sa nepoužilo. V aplikácii zapnite šifrovanie a dávku stiahnite znova."
        Exit Function
    End If
    strH = CitajHlavicku(b, lN, lObsah, strChyba)
    If Len(strH) = 0 Then
        ' novšia verzia protokolu sa po aktualizácii Accessu použiť dá
        If InStr(1, strChyba, "novšiu verziu", vbBinaryCompare) = 0 Then mDovod = "UNUSABLE"
        PrijmiDavku = strChyba
        Exit Function
    End If
    If bObal Then
        If Not mod_29_Sifrovanie.PatriKObalu(strH) Then mDovod = "UNUSABLE": PrijmiDavku = "Obsah nepatrí k obalu. Nič sa nepoužilo.": Exit Function
    End If
    If PoleHlavicky(strH, "direction") <> "SRV_HR" Then PrijmiDavku = "Toto je dávka z HR Accessu pre aplikáciu. Nahrajte ju v aplikácii (Správa, Prenos s HR).": Exit Function

    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strId = PoleHlavicky(strH, "batch_id"): strGen = PoleHlavicky(strH, "generation"): lSeq = CLng(PoleHlavicky(strH, "seq"))
    strInst = PoleHlavicky(strH, "stream")
    strOrg = LCase$(Trim$(mod_00_Common.GetNastavenie("TerminalOrganizationId", "")))
    If Len(strOrg) > 0 And strOrg <> PoleHlavicky(strH, "organization_id") Then PrijmiDavku = "Dávka je z inej organizácie. Nič sa nepoužilo.": Exit Function
    If Len(mod_00_Common.GetNastavenie("DavkyInstancia", "")) > 0 And mod_00_Common.GetNastavenie("DavkyInstancia", "") <> strInst Then
        PrijmiDavku = "Dávka je pre inú databázu HR (" & strInst & "). Nič sa nepoužilo.": Exit Function
    End If
    If PoleHlavicky(strH, "created_at") > CasUtc(DateAdd("d", 1, TerazUtcD())) Then PrijmiDavku = "Dávka má čas v budúcnosti. Skontrolujte dátum a čas tohto počítača. Nič sa nepoužilo.": Exit Function
    rep = IIf(PoleHlavicky(strH, "kind") = "BATCH", "Dávka zo servera č. " & lSeq, "Súbor s potvrdeniami zo servera") & " z " & Left$(UtcNaMiestny(PoleHlavicky(strH, "created_at")), 16) & vbCrLf

    If mod_00_Common.GetNastavenie("DavkyZapnute", "") <> "A" Then
        If Not bZapnut Then strStav = "ZAPNUT": PrijmiDavku = rep: Exit Function
        If Len(strOrg) = 0 Then Call Uloz("TerminalOrganizationId", PoleHlavicky(strH, "organization_id"), "Organizácia terminála, z ktorej sa importuje")
        Call Uloz("DavkyInstancia", strInst, "Prenos dávkami: označenie tejto databázy HR na serveri")
        If Len(mod_00_Common.GetNastavenie("DavkyOdMesiaca", "")) = 0 Then
            lOd = PrvyMesiac(strH)
            Call Uloz("DavkyOdMesiaca", IIf(lOd > 0, Format$(lOd \ 100, "0000") & "-" & Format$(lOd Mod 100, "00"), Format$(Date, "yyyy\-mm")), "Prenos dávkami: od ktorého mesiaca sa čaká záverečná dávka")
        End If
        Call Uloz("DavkyZapnute", "A", "Prenos dávkami s aplikáciou: A = zapnutý, N = vypnutý")
        Call mod_00_Common.ZapisLog("mod_28_Davky", "INFO", "Prenos dávkami zapnutý, " & mod_00_Common.Uzivatel())
    End If

    strSha = mod_19_TerminalImport.Sha256Hex(b, 0, lN)
    ' poškodený obsah: hlavička je v poriadku, preto sa dá povedať, ktorú dávku treba poslať znova
    strChyba = ChybaObsahu(b, lN, lObsah, strH)
    If Len(strChyba) > 0 Then
        strVys = "REJECTED": strDov = "DAMAGED"
        rep = rep & "Súbor sa cestou poškodil. Nič sa nepoužilo, preneste ho z aplikácie znova." & vbCrLf
        Call mod_00_Common.ZapisLog("mod_28_Davky.PrijmiDavku", "WARN", "Poškodená dávka č. " & lSeq & ": " & strChyba)
        GoTo Vysledok
    End If

    ' označenie databázy servera
    strSrvGen = mod_00_Common.GetNastavenie("DavkyServerGeneracia", "")
    If InStr(mod_00_Common.GetNastavenie("DavkyServerStare", ""), strGen) > 0 Then
        strVys = "REJECTED": strDov = "GENERATION"
        rep = rep & "Dávka je zo servera spred obnovy zo zálohy. Vytvorte v aplikácii novú." & vbCrLf
        GoTo Vysledok
    ElseIf Len(strSrvGen) = 0 Then
        Call Uloz("DavkyServerGeneracia", strGen, "Prenos dávkami: označenie databázy servera")
    ElseIf strSrvGen <> strGen Then
        If bOdmietniGen Then
            strVys = "REJECTED": strDov = "GENERATION"
            rep = rep & "Nové označenie servera nebolo potvrdené." & vbCrLf
            GoTo Vysledok
        ElseIf Not bNovaGen Then
            strStav = "GENERACIA": PrijmiDavku = rep: Exit Function
        End If
        Call Uloz("DavkyServerStare", Left$(strSrvGen & IIf(Len(mod_00_Common.GetNastavenie("DavkyServerStare", "")) > 0, ";" & mod_00_Common.GetNastavenie("DavkyServerStare", ""), ""), 221), "Prenos dávkami: staršie označenia servera")
        Call Uloz("DavkyServerGeneracia", strGen, "Prenos dávkami: označenie databázy servera")
        Call Uloz("DavkyServerNaposledy", "0", "Prenos dávkami: čas vzniku najnovšieho súboru zo servera (UTC)")
        Call mod_00_Common.ZapisLog("mod_28_Davky", "WARN", "Potvrdené nové označenie servera, " & mod_00_Common.Uzivatel())
    End If

    Call PouziPotvrdenia(db, strH, rep)
    If PoleHlavicky(strH, "kind") = "RECEIPT" Then strStav = "POTVRDENIA": PrijmiDavku = rep: Exit Function

    ' poradie
    Set rs = db.OpenRecordset("SELECT Sucet, Vysledok FROM DavkyPrijate WHERE DavkaID = " & mod_00_Common.SqlText(strId) & " AND Vysledok IN ('PROCESSED','SUPERSEDED');", dbOpenSnapshot)
    If Not rs.EOF Then
        strVys = CStr(rs!Vysledok)
        If CStr(rs!Sucet) = strSha Then
            strStav = "UZ_BOLA"
            strKod = KodPotvrdenia(strId, strSha, strVys)
            rep = rep & "Táto dávka je už vybavená: " & PopisVysledku(strVys, "-") & ". Nič sa nezmenilo." & vbCrLf
        Else
            mDovod = "UNUSABLE"
            rep = rep & "Dávka s týmto označením je už vybavená, ale mala iný obsah. Nič sa nepoužilo. Vytvorte v aplikácii novú dávku." & vbCrLf
        End If
        rs.Close
        PrijmiDavku = rep
        Exit Function
    End If
    rs.Close
    strVys = ""
    v = DMax("Poradie", "DavkyPrijate", "Vysledok = 'PROCESSED' AND Generacia = " & mod_00_Common.SqlText(strGen))
    lTop = CLng(Nz(v, 0))
    If lSeq = lTop Then
        strVys = "REJECTED": strDov = "DUPLICATE_SEQ"
        rep = rep & "Dávka č. " & lSeq & " už raz prišla s iným obsahom. Vytvorte v aplikácii novú." & vbCrLf
        GoTo Vysledok
    ElseIf lSeq < lTop Then
        strVys = "SUPERSEDED": strDov = "-"
        rep = rep & "Novšia dávka č. " & lTop & " je už spracovaná. Táto sa nepoužije, nič nechýba." & vbCrLf
        GoTo Vysledok
    End If

    ' obsah: najprv všetko nanečisto, potom zápis
    Call PripravDocasny
    strChyba = VybalAOver(b, lObsah, strH, rep)
    If Len(strChyba) > 0 Then
        strVys = "REJECTED": strDov = "CONTENT"
        rep = rep & "Obsah dávky sa nedá použiť: " & strChyba & vbCrLf & "Nič sa nezapísalo." & vbCrLf
        GoTo Vysledok
    End If
    bZapis = True
    If SpracujObsah(db, strH, rep, lNove, lZname, lCaka, lChyb) Then
        strVys = "PROCESSED": strDov = "-"
        If lNove > 0 Then rep = rep & "Prepočítajte " & IIf(Len(mMesiace) > 0, "mesiace " & mMesiace, "dotknuté mesiace") & " (karta 6)." & vbCrLf
    Else
        strVys = "REJECTED": strDov = "INTERNAL"
        rep = rep & "Zápis sa nedokončil. Načítajte tú istú dávku znova, razenia sa nezdvoja." & vbCrLf
    End If

Vysledok:
    Call VycistiDocasne
    Call ZapisPrijatu(db, strH, strSha, strVys, strDov, lNove, lZname, lCaka, lChyb)
    strStav = strVys: mDovod = strDov
    ' poškodený súbor stačí preniesť znova, kód by správcu len zmiatol
    If strDov <> "DAMAGED" Then strKod = KodPotvrdenia(strId, strSha, strVys)
    Call mod_00_Common.ZapisLog("mod_28_Davky.PrijmiDavku", "INFO", "Dávka č. " & lSeq & " " & Left$(strId, 8) & ": " & strVys & " " & strDov & ", nové " & lNove & ", známe " & lZname & ", čakajú " & lCaka & ", chybné " & lChyb)
    PrijmiDavku = rep & "Výsledok: " & PopisVysledku(strVys, strDov) & vbCrLf
    Exit Function
Chyba:
    strChyba = Err.Description
    On Error Resume Next
    Call VycistiDocasne
    Call mod_00_Common.ZapisLog("mod_28_Davky.PrijmiDavku", "ERROR", strChyba)
    strStav = "NEPOUZITA": strKod = ""
    PrijmiDavku = rep & "Chyba: " & strChyba & vbCrLf & IIf(bZapis, "Časť razení sa mohla zapísať. Načítajte tú istú dávku znova, razenia sa nezdvoja.", "Z dávky sa nezapísali žiadne razenia.")
End Function

Private Function PrvyMesiac(ByVal strHlava As String) As Long
    Dim v As Variant, l As Long
    For Each v In Split(RiadkyHlavicky(strHlava, "file"), vbLf)
        l = MesiacSuboru(Left$(CStr(v), InStr(CStr(v), ";") - 1))
        If l > 0 And (PrvyMesiac = 0 Or l < PrvyMesiac) Then PrvyMesiac = l
    Next v
End Function

' Vybalí súbory do dočasného priečinka a každý skontroluje nanečisto. "" = všetky sa dajú použiť
Private Function VybalAOver(ByRef b() As Byte, ByVal lObsah As Long, ByVal strHlava As String, ByRef rep As String) As String
    Dim v As Variant, p() As String, lPoz As Long, strC As String, strR As String, bOk As Boolean, n1 As Long, n2 As Long, n3 As Long, n As Long
    lPoz = lObsah
    For Each v In Split(RiadkyHlavicky(strHlava, "file"), vbLf)
        p = Split(CStr(v), ";")
        n = n + 1
        SysCmd acSysCmdSetStatus, "Kontrola dávky: " & p(0)
        strC = DocasnyPriecinok() & p(0)
        Call ZapisBajty(strC, b, lPoz, CLng(p(1)))
        lPoz = lPoz + CLng(p(1))
        If Left$(p(0), 1) = "p" Then
            strR = mod_19_TerminalImport.ImportujSubor(strC, True, True)
        ElseIf p(0) = ZNEP_KLIENT Then
            strR = mod_19_TerminalImport.ImportujZneplatneniaKlienta(strC, True)
        Else
            strR = mod_19_TerminalImport.ImportujZneplatnenia(strC, True, False)
        End If
        bOk = mod_19_TerminalImport.PocetyImportu(n1, n2, n3)
        If Not bOk Then
            VybalAOver = p(0) & vbCrLf & Left$(Replace(strR, DocasnyPriecinok(), ""), 1500)
        ElseIf Len(mod_19_TerminalImport.OrganizaciaSuboru()) > 0 And LCase$(mod_19_TerminalImport.OrganizaciaSuboru()) <> PoleHlavicky(strHlava, "organization_id") Then
            VybalAOver = p(0) & " je z inej organizácie než dávka."
        End If
        If Len(VybalAOver) > 0 Then Exit For
    Next v
    SysCmd acSysCmdClearStatus
End Function

' Zapíše obsah: najprv všetky razenia, potom zneplatnenia. False = niečo sa nezapísalo alebo nespárovalo.
' Počty hovoria o stave po dávke: čakajúce a chybné sú aj tie, čo prišli skôr a stále nie sú v dochádzke.
Private Function SpracujObsah(ByRef db As DAO.Database, ByVal strHlava As String, ByRef rep As String, ByRef lNove As Long, ByRef lZname As Long, ByRef lCaka As Long, ByRef lChyb As Long) As Boolean
    Dim v As Variant, strN As String, strR As String, i As Long, strVzn As String, n1 As Long, n2 As Long, n3 As Long, lMaxI As Long, lMaxZ As Long
    Dim lM As Long, strObd As String, lCakaN As Long, lChybN As Long, lStare As Long, lVSubore As Long, lFronta As Long, lStrat As Long
    Call mod_12_TerminalPriprava.ZabezpecTabulky(db)
    lMaxI = CLng(Nz(DMax("ID", "TerminalInbox"), 0))
    If mod_00_Common.TabulkaExistujeDB(db, "TerminalZneplatnenia") Then lMaxZ = CLng(Nz(DMax("ID", "TerminalZneplatnenia"), 0))
    strVzn = UtcNaMiestny(PoleHlavicky(strHlava, "created_at"))
    mMesiace = ""
    For i = 1 To 2
        For Each v In Split(RiadkyHlavicky(strHlava, "file"), vbLf)
            strN = Left$(CStr(v), InStr(CStr(v), ";") - 1)
            If (Left$(strN, 1) = "p") = (i = 1) Then
                SysCmd acSysCmdSetStatus, "Spracovanie dávky: " & strN
                If i = 1 Then
                    strR = mod_19_TerminalImport.ImportujSubor(DocasnyPriecinok() & strN, False, True, strVzn)
                ElseIf strN = ZNEP_KLIENT Then
                    strR = mod_19_TerminalImport.ImportujZneplatneniaKlienta(DocasnyPriecinok() & strN, False)
                Else
                    strR = mod_19_TerminalImport.ImportujZneplatnenia(DocasnyPriecinok() & strN, False, False)
                End If
                rep = rep & vbCrLf & "--- " & strN & " ---" & vbCrLf & Mid$(strR, InStr(strR, vbCrLf) + 2)
                If Not mod_19_TerminalImport.PocetyImportu(n1, n2, n3) Then
                    SysCmd acSysCmdClearStatus
                    Exit Function
                End If
                lNove = lNove + n1: lZname = lZname + n2: lVSubore = lVSubore + n3
                If n1 > 0 And i = 1 Then
                    mMesiace = mMesiace & IIf(Len(mMesiace) > 0, ", ", "") & (MesiacSuboru(strN) Mod 100) & "/" & (MesiacSuboru(strN) \ 100)
                ElseIf n1 > 0 And InStr(1, mMesiace, "zneplatnen", vbBinaryCompare) = 0 Then
                    mMesiace = mMesiace & IIf(Len(mMesiace) > 0, " a mesiace ", "") & "zneplatnených razení"
                End If
                If i = 1 Then
                    ' razenia mesiaca prijaté skôr, ktoré v dochádzke stále nie sú
                    lM = MesiacSuboru(strN)
                    strObd = " AND ID <= " & lMaxI & " AND Left(ExterneID, 3) <> 'KL-' AND CasRazenia >= " & mod_00_Common.SqlDatum(DateSerial(lM \ 100, lM Mod 100, 1)) & _
                             " AND CasRazenia < " & mod_00_Common.SqlDatum(DateSerial(lM \ 100, lM Mod 100 + 1, 1))
                    lStare = DCount("*", "TerminalInbox", "Stav = 'UZAVRETY'" & strObd)
                    lCaka = lCaka + lStare: lZname = lZname - lStare
                    lStare = DCount("*", "TerminalInbox", "Stav = 'CHYBA'" & strObd)
                    lFronta = lFronta + lStare: lZname = lZname - lStare
                    ' prijaté a prenesené, ale z dochádzky zmizli (niekto ich zmazal alebo prepísal)
                    lStare = mod_12_TerminalPriprava.PocetStratenych(db, lM \ 100, lM Mod 100, "", lMaxI)
                    lStrat = lStrat + lStare: lZname = lZname - lStare
                End If
            End If
        Next v
    Next i
    SysCmd acSysCmdClearStatus
    lCakaN = DCount("*", "TerminalInbox", "Stav = 'UZAVRETY' AND ID > " & lMaxI)
    lChybN = DCount("*", "TerminalInbox", "Stav IN ('CHYBA','NOVE') AND ID > " & lMaxI)
    If mod_00_Common.TabulkaExistujeDB(db, "TerminalZneplatnenia") Then
        lCakaN = lCakaN + DCount("*", "TerminalZneplatnenia", "Stav IN ('CAKA','UZAVRETY') AND ID > " & lMaxZ)
        lChybN = lChybN + DCount("*", "TerminalZneplatnenia", "Stav = 'NEZHODA' AND ID > " & lMaxZ)
        ' aj staršie zneplatnenia, ktoré sa stále nepoužili
        lStare = DCount("*", "TerminalZneplatnenia", "Stav IN ('CAKA','UZAVRETY') AND ID <= " & lMaxZ)
        lCaka = lCaka + lStare: lZname = lZname - lStare
        lStare = DCount("*", "TerminalZneplatnenia", "Stav = 'NEZHODA' AND ID <= " & lMaxZ)
        lFronta = lFronta + lStare: lZname = lZname - lStare
    End If
    lNove = lNove - lCakaN - lChybN
    lCaka = lCaka + lCakaN: lFronta = lFronta + lChybN
    lChyb = lVSubore + lFronta + lStrat
    If lNove < 0 Then lNove = 0
    If lZname < 0 Then lZname = 0
    rep = rep & vbCrLf & "Nové záznamy: " & lNove & ", už známe: " & lZname & ", čakajú: " & lCaka & ", s chybou: " & lChyb & vbCrLf
    If lCaka > 0 Then rep = rep & "Čakajú záznamy z uzavretého mesiaca alebo zneplatnenia, ktoré ešte nemajú svoje razenie. Vypíše ich kontrola pred uzávierkou." & vbCrLf
    If lFronta > 0 Then rep = rep & "SKONTROLUJTE " & lFronta & " prijatých záznamov, ktoré sa nedostali do dochádzky, napríklad pre neznáme osobné číslo. Počty podľa zamestnanca sú v kontrole pred uzávierkou." & vbCrLf
    If lVSubore > 0 Then rep = rep & "SKONTROLUJTE " & lVSubore & " záznamov, ktoré sa neprijali vôbec, napríklad pre neznámy kód alebo nenájdené razenie z klienta (riadky s chybou v celom reporte)." & vbCrLf
    If lStrat > 0 Then rep = rep & "SKONTROLUJTE " & lStrat & " razení, ktoré už boli prijaté, ale v dochádzke chýbajú. Počty podľa zamestnanca sú v kontrole pred uzávierkou, tá ráta aj razenia z klienta." & vbCrLf
    SpracujObsah = True
End Function

'===============================================================================
' ODOSLANIE
'===============================================================================

Private Function MesiacText(ByVal lYM As Long) As String
    MesiacText = Format$((lYM - 1) \ 12, "0000") & "-" & Format$((lYM - 1) Mod 12 + 1, "00")
End Function

' Najstarší mesiac, ktorý sa ešte posiela (Rok * 12 + Mesiac): začiatok prenosu, najviac MAX_MESIACOV dozadu
Private Function NajskorsiMesiac() As Long
    Dim strOd As String, l As Long
    NajskorsiMesiac = Year(Date) * 12 + Month(Date) - (MAX_MESIACOV - 1)
    strOd = mod_00_Common.GetNastavenie("DavkyOdMesiaca", "")
    If Len(strOd) = 7 Then
        l = CLng(Left$(strOd, 4)) * 12 + CLng(Mid$(strOd, 6, 2))
        If l > NajskorsiMesiac Then NajskorsiMesiac = l
    End If
End Function

' Od ktorého mesiaca má ísť ďalšia dávka (Rok * 12 + Mesiac): najstaršia zmena od poslednej spracovanej, najneskôr minulý mesiac.
Public Function ZmenenyOdMesiaca() As Long
    Dim db As DAO.Database, l As Long, lMin As Long, v As Variant, strT As String
    On Error GoTo Chyba
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    lMin = NajskorsiMesiac()
    ZmenenyOdMesiaca = lMin
    If mod_00_Common.GetNastavenie("DavkyPoslatVsetko", "0") = "1" Then Exit Function
    v = DMax("VytvorenaKedy", "DavkyOdoslane", "Vysledok = 'PROCESSED' AND Generacia = " & mod_00_Common.SqlText(mod_00_Common.GetNastavenie("DavkyGeneracia", "")))
    If IsNull(v) Then Exit Function
    strT = "#" & Format$(CDate(v), "mm\/dd\/yyyy hh\:nn\:ss") & "#"
    l = Year(Date) * 12 + Month(Date) - 1
    If mod_00_Common.TabulkaExistujeDB(db, "DochadzkaUzavierka") Then Call Zniz(l, DMin("Rok * 12 + Mesiac", "DochadzkaUzavierka", "UzavrelDna >= " & strT & " OR OtvorenyDna >= " & strT))
    Call ZnizD(l, DMin("Datum", "DochadzkaImport", "DatumZmeny >= " & strT))
    ' vrátenie pôvodného dňa vracia aj pôvodný DatumZmeny, zmenu preto spoľahlivo drží len záznam editora
    If mod_00_Common.TabulkaExistujeDB(db, "DochadzkaAudit") Then Call ZnizD(l, DMin("Datum", "DochadzkaAudit", "DatumCas >= " & strT))
    If mod_00_Common.TabulkaExistujeDB(db, "NadcasPrikazy") Then Call ZnizD(l, DMin("DatumOd", "NadcasPrikazy", "VytvoreneDna >= " & strT & " OR ZmeneneDna >= " & strT))
    If l > lMin Then ZmenenyOdMesiaca = l
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_28_Davky.ZmenenyOdMesiaca", "ERROR", Err.Description)
    ZmenenyOdMesiaca = lMin
End Function

Private Sub Zniz(ByRef l As Long, ByVal v As Variant)
    If IsNull(v) Then Exit Sub
    If CLng(v) > 0 And CLng(v) < l Then l = CLng(v)
End Sub

Private Sub ZnizD(ByRef l As Long, ByVal v As Variant)
    If Not IsNull(v) Then Call Zniz(l, Year(CDate(v)) * 12 + Month(CDate(v)))
End Sub

' Číslo poslednej verzie nastavení, ktorú server spracoval; 0 = žiadna, alebo sa to po obnove niektorej databázy nedá vedieť
Private Function VerziaNaServeri() As Long
    If mod_00_Common.GetNastavenie("DavkyPoslatVsetko", "0") = "1" Then Exit Function
    VerziaNaServeri = CLng(Nz(DMax("VerziaNastaveni", "DavkyOdoslane", "Vysledok = 'PROCESSED' AND Generacia = " & _
                      mod_00_Common.SqlText(mod_00_Common.GetNastavenie("DavkyGeneracia", ""))), 0))
End Function

' Zmenili sa nastavenia (pravidlá, prerušenia, plán) od poslednej dávky, ktorú server spracoval?
Public Function TrebaNastavenia() As Boolean
    Dim db As DAO.Database, strJson As String
    On Error GoTo Chyba
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strJson = mod_20_KonfiguraciaExport.GenerujKonfiguraciuV2JSON()
    If Len(strJson) = 0 Then Exit Function
    Call mod_12_TerminalPriprava.VytvorVerziuKonfiguracie("", strJson)
    TrebaNastavenia = (CLng(Nz(DMax("Verzia", "KonfiguraciaVerzie"), 0)) > VerziaNaServeri())
    Exit Function
Chyba:
    TrebaNastavenia = True
End Function

' Dávka pre server. Vráti cestu k súboru, "" = nevznikla (dôvod v SpravaDavky).
Public Function VytvorDavku(ByVal strPriecinok As String, ByVal lRok As Long, ByVal lMes As Long, ByVal bNastavenia As Boolean) As String
    Dim db As DAO.Database, rs As DAO.Recordset, strC As String, strOrg As String, strInst As String, strInfo As String, lVerzia As Long, lSeq As Long
    Dim strCiel As String, strId As String, strGen As String, strCas As String, strSha As String, strSub As String, bSifra As Boolean
    On Error GoTo Chyba
    mSprava = ""
    Set db = CurrentDb
    If Not Pripravene(db, strOrg, strInst) Then Exit Function
    If TrebaNoveCislovanie() Then mSprava = "Databáza bola obnovená zo zálohy. Najprv potvrďte nové číslovanie dávok.": Exit Function
    Call PripravDocasny
    ' čas pred čítaním údajov: čo sa zmení počas zostavovania, patrí do ďalšej dávky
    strCas = CasUtc(TerazUtcD())
    strC = mod_27_UdajePreAplikaciu.ExportujUdaje(DocasnyPriecinok(), lRok, lMes)
    If Len(strC) = 0 Then
        mSprava = mod_27_UdajePreAplikaciu.SpravaUdajov()
        Call VycistiDocasne
        Exit Function
    End If
    strInfo = mod_27_UdajePreAplikaciu.SpravaUdajov()
    strSub = "dochs_closures.json"
    If bNastavenia Then
        If Len(mod_12_TerminalPriprava.ExportujKonfiguraciuDoSuboru(DocasnyPriecinok())) = 0 Then
            mSprava = "Nastavenia sa nepodarilo zostaviť: " & mod_20_KonfiguraciaExport.SpravaExportu()
            Call VycistiDocasne
            Exit Function
        End If
        lVerzia = CLng(Nz(DMax("Verzia", "KonfiguraciaVerzie"), 0))
        strSub = strSub & vbLf & "dochs_config.json"
    End If

    strGen = MojaGeneracia()
    lSeq = CLng(Val(mod_00_Common.GetNastavenie("DavkyPoradie", "0"))) + 1
    Call Uloz("DavkyPoradie", CStr(lSeq), "Prenos dávkami: číslo poslednej vytvorenej dávky")
    strId = NovyUuid()
    bSifra = mod_29_Sifrovanie.JeZapnute()
    strCiel = IIf(bSifra, DocasnyPriecinok(), strPriecinok) & "davka_" & strInst & "_HR_SRV_" & Format$(lSeq, "000000") & "_" & Left$(strId, 8) & ".dochs"
    If Not ZapisDavku(strCiel, True, strOrg, strInst, strGen, lSeq, strId, strCas, PoslednaSpracovana(db), CakajucePotvrdenia(db), strSub, strSha) Then
        Call VycistiDocasne
        Exit Function
    End If
    If bSifra Then
        strCiel = mod_29_Sifrovanie.ZabalSubor(strCiel, strPriecinok, mSprava)
        If Len(strCiel) = 0 Then
            Call VycistiDocasne
            Exit Function
        End If
    End If
    Call VycistiDocasne

    Set rs = db.OpenRecordset("DavkyOdoslane", dbOpenDynaset, dbAppendOnly)
    rs.AddNew
    rs!DavkaID = strId: rs!Sucet = strSha: rs!Generacia = strGen: rs!Poradie = lSeq: rs!Vznikla = strCas: rs!VytvorenaKedy = Now
    rs!OdMesiaca = Format$(lRok, "0000") & "-" & Format$(lMes, "00")
    rs!VerziaNastaveni = lVerzia
    rs.Update
    rs.Close
    ' len potvrdenia, ktoré ešte neniesla žiadna dávka: server ich pozná, keď spracuje prvú z nich
    db.Execute "UPDATE DavkyPrijate SET VDavke = " & lSeq & " WHERE Potvrdena = False AND (VDavke Is Null OR VDavke = 0)", dbFailOnError
    mSprava = "Dávka č. " & lSeq & vbCrLf & strInfo & IIf(bNastavenia, "Nastavenia: áno (verzia " & lVerzia & ")" & vbCrLf, "")
    Call mod_00_Common.ZapisLog("mod_28_Davky.VytvorDavku", "INFO", "Dávka č. " & lSeq & " " & Left$(strId, 8) & " od " & lMes & "/" & lRok & IIf(bNastavenia, " s nastaveniami", ""))
    VytvorDavku = strCiel
    Exit Function
Chyba:
    mSprava = "Dávku sa nepodarilo vytvoriť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_28_Davky.VytvorDavku", "ERROR", Err.Description)
    On Error Resume Next
    Call VycistiDocasne
    If Len(strCiel) > 0 Then Kill strCiel
End Function

' Samostatný súbor len s potvrdeniami (nemá poradie a server naň neodpovedá)
Public Function VytvorPotvrdenie(ByVal strPriecinok As String) As String
    Dim db As DAO.Database, strOrg As String, strInst As String, strId As String, strCiel As String, strP As String, strSha As String, bSifra As Boolean
    On Error GoTo Chyba
    mSprava = ""
    Set db = CurrentDb
    If Not Pripravene(db, strOrg, strInst) Then Exit Function
    strP = CakajucePotvrdenia(db)
    If Len(strP) = 0 Then mSprava = "Server už všetky potvrdenia pozná.": Exit Function
    strId = NovyUuid()
    bSifra = mod_29_Sifrovanie.JeZapnute()
    If bSifra Then Call PripravDocasny
    strCiel = IIf(bSifra, DocasnyPriecinok(), strPriecinok) & "potvrdenie_" & strInst & "_HR_SRV_" & Left$(strId, 8) & ".dochs"
    If Not ZapisDavku(strCiel, False, strOrg, strInst, MojaGeneracia(), 0, strId, CasUtc(TerazUtcD()), PoslednaSpracovana(db), strP, "", strSha) Then
        If bSifra Then Call VycistiDocasne
        Exit Function
    End If
    If bSifra Then
        strCiel = mod_29_Sifrovanie.ZabalSubor(strCiel, strPriecinok, mSprava)
        Call VycistiDocasne
        If Len(strCiel) = 0 Then Exit Function
    End If
    mSprava = "Potvrdenia: " & PocetR(strP) & vbCrLf
    VytvorPotvrdenie = strCiel
    Exit Function
Chyba:
    mSprava = "Súbor s potvrdeniami sa nepodarilo vytvoriť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_28_Davky.VytvorPotvrdenie", "ERROR", Err.Description)
End Function

Private Function Pripravene(ByRef db As DAO.Database, ByRef strOrg As String, ByRef strInst As String) As Boolean
    Call ZabezpecTabulky(db)
    strOrg = LCase$(Trim$(mod_00_Common.GetNastavenie("TerminalOrganizationId", "")))
    strInst = mod_00_Common.GetNastavenie("DavkyInstancia", "")
    If mod_00_Common.GetNastavenie("DavkyZapnute", "") <> "A" Or Not JeInstancia(strInst) Or Not JeUuidMaly(strOrg) Then
        mSprava = "Prenos dávkami ešte nie je zapnutý. Zapne sa prijatím prvej dávky z aplikácie."
        Exit Function
    End If
    Pripravene = True
End Function

' Zloží súbor z hlavičky a súborov v dočasnom priečinku, zapíše ho a overí tak, ako ho overí server
Private Function ZapisDavku(ByVal strCiel As String, ByVal bDavka As Boolean, ByVal strOrg As String, ByVal strInst As String, ByVal strGen As String, ByVal lSeq As Long, ByVal strId As String, _
                            ByVal strCas As String, ByVal strPosl As String, ByVal strPotv As String, ByVal strSubory As String, ByRef strSha As String) As Boolean
    Dim v As Variant, b() As Byte, c() As Byte, d() As Byte, n As Long, strF As String, strH As String, strE As String, lPoz As Long, i As Long, lCelkom As Long, lObsah As Long
    If Len(strSubory) > 0 Then
        For Each v In Split(strSubory, vbLf)
            n = mod_19_TerminalImport.CitajBajty(DocasnyPriecinok() & CStr(v), b)
            strF = strF & IIf(Len(strF) > 0, vbLf, "") & CStr(v) & ";" & n & ";" & mod_19_TerminalImport.Sha256Hex(b, 0, n)
            lCelkom = lCelkom + n
        Next v
    End If
    strH = ZlozHlavicku(bDavka, strOrg, strInst, strGen, lSeq, strId, strCas, strPosl, strPotv, strF)
    strE = ChybaHlavicky(strH)
    If Len(strE) > 0 Then mSprava = "Dávka nevznikla, hlavička nie je platná: " & strE & ".": Exit Function
    strH = strH & "header_sha256=" & mod_19_TerminalImport.Sha256Text(strH) & vbLf
    lCelkom = lCelkom + Len(strH)
    If lCelkom > MAX_SUBOR Then mSprava = "Dávka by bola väčšia než 50 MB. Zvoľte neskorší mesiac.": Exit Function
    ReDim d(0 To lCelkom - 1)
    c = StrConv(strH, vbFromUnicode)
    For i = 0 To Len(strH) - 1
        d(i) = c(i)
    Next i
    lPoz = Len(strH)
    If Len(strSubory) > 0 Then
        For Each v In Split(strSubory, vbLf)
            n = mod_19_TerminalImport.CitajBajty(DocasnyPriecinok() & CStr(v), b)
            For i = 0 To n - 1
                d(lPoz + i) = b(i)
            Next i
            lPoz = lPoz + n
        Next v
    End If
    Call ZapisBajty(strCiel, d, 0, lCelkom)
    ' kontrola zapísaného súboru
    n = mod_19_TerminalImport.CitajBajty(strCiel, b)
    strH = CitajHlavicku(b, n, lObsah, strE)
    If Len(strH) > 0 Then strE = ChybaObsahu(b, n, lObsah, strH)
    If Len(strE) > 0 Or n <> lCelkom Then
        mSprava = "Zapísaný súbor neprešiel kontrolou: " & strE & ". Skúste iný priečinok."
        Kill strCiel
        Exit Function
    End If
    strSha = mod_19_TerminalImport.Sha256Hex(b, 0, n)
    ZapisDavku = True
End Function

' Potvrdenie odoslanej dávky kódom, ktorý ukázala aplikácia. Vráti text pre používateľa.
Public Function PotvrdKodom(ByVal strKod As String) As String
    Dim db As DAO.Database, rs As DAO.Recordset, v As Variant, strId As String, lPor As Long, strV As String
    On Error GoTo Chyba
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    strKod = UpravKod(strKod)
    Set rs = db.OpenRecordset("SELECT TOP 100 DavkaID, Sucet, Poradie FROM DavkyOdoslane WHERE Vysledok Is Null OR Vysledok NOT IN ('PROCESSED','SUPERSEDED') ORDER BY ID DESC;", dbOpenSnapshot)
    Do While Not rs.EOF And Len(strV) = 0
        For Each v In Array("PROCESSED", "SUPERSEDED", "REJECTED", "RECEIVED")
            If KodPotvrdenia(CStr(rs!DavkaID), CStr(rs!Sucet), CStr(v)) = strKod Then strV = CStr(v): strId = CStr(rs!DavkaID): lPor = CLng(rs!Poradie)
        Next v
        rs.MoveNext
    Loop
    rs.Close
    If Len(strV) = 0 Then PotvrdKodom = "Kód nepatrí žiadnej dávke, ktorá čaká na potvrdenie. Skontrolujte, či ste ho opísali správne.": Exit Function
    Call DokonciOdoslanu(db, strId, strV, CasUtc(TerazUtcD()))
    Call mod_00_Common.ZapisLog("mod_28_Davky.PotvrdKodom", "INFO", "Dávka č. " & lPor & ": " & strV & ", " & mod_00_Common.Uzivatel())
    PotvrdKodom = "Dávka č. " & lPor & ": " & PopisVysledku(strV, "") & "."
    Exit Function
Chyba:
    PotvrdKodom = "Potvrdenie sa nepodarilo: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_28_Davky.PotvrdKodom", "ERROR", Err.Description)
End Function

'===============================================================================
' STAV
'===============================================================================

' Treba sa spýtať, či poslať údaje znova? Nie, kým je poslednou vytvorenou dávkou čerstvá náhrada: nesie všetko aj za staršie.
Public Function TrebaPoslatZnova() As Boolean
    If PocetNepotvrdenych() = 0 Then Exit Function
    TrebaPoslatZnova = (DCount("*", "DavkyOdoslane", "VytvorenaKedy >= Now() - " & DNI_NA_POTVRDENIE & " AND (Vysledok Is Null OR Vysledok <> 'REJECTED')") = 0)
End Function

' Odoslané dávky bez konečného výsledku dlhšie než DNI_NA_POTVRDENIE
Public Function PocetNepotvrdenych() As Long
    On Error GoTo Chyba
    If mod_00_Common.GetNastavenie("DavkyZapnute", "") <> "A" Then Exit Function
    If Not mod_00_Common.TabulkaExistuje("DavkyOdoslane") Then Exit Function
    PocetNepotvrdenych = DCount("*", "DavkyOdoslane", "(Vysledok Is Null OR Vysledok NOT IN ('PROCESSED','SUPERSEDED')) AND VytvorenaKedy < Now() - " & DNI_NA_POTVRDENIE)
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_28_Davky.PocetNepotvrdenych", "ERROR", Err.Description)
End Function

' Razenia z klienta samotné sa ponúknu najviac raz za deň. V aplikácii stačí prijať poslednú dávku, nesie všetko od poslednej spracovanej.
' Uzávierky a príkazy na nadčas novšie než posledná vytvorená dávka. Odmietnutá dávka sa neráta, treba ju nahradiť.
Public Function CoPoslat() As String
    Dim db As DAO.Database, v As Variant, strU As String, strP As String, strK As String, strE As String, lOd As Long, lDo As Long, strOd As String, s As String
    On Error GoTo Chyba
    If mod_00_Common.GetNastavenie("DavkyZapnute", "") <> "A" Then Exit Function
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    v = DMax("VytvorenaKedy", "DavkyOdoslane", "Vysledok Is Null OR Vysledok <> 'REJECTED'")
    If IsNull(v) Then
        strOd = mod_00_Common.GetNastavenie("DavkyOdMesiaca", "")
        If Len(strOd) <> 7 Then Exit Function
        strU = "Rok * 12 + Mesiac >= " & (CLng(Left$(strOd, 4)) * 12 + CLng(Right$(strOd, 2)))
        strP = "DatumOd >= " & mod_00_Common.SqlDatum(DateSerial(CLng(Left$(strOd, 4)), CLng(Right$(strOd, 2)), 1))
        strK = Replace(strP, "DatumOd", "CasRazenia")
        strE = Replace(strP, "DatumOd", "Datum")
    Else
        strOd = "#" & Format$(CDate(v), "mm\/dd\/yyyy hh\:nn\:ss") & "#"
        strU = "UzavrelDna > " & strOd & " OR OtvorenyDna > " & strOd
        strP = "VytvoreneDna > " & strOd & " OR ZmeneneDna > " & strOd
        If DateDiff("d", CDate(v), Now) >= DNI_RAZENIA_KLIENTA Then
            strK = "PrijateKedy > " & strOd
            strE = "DatumCas > " & strOd & " AND Datum >= " & mod_00_Common.SqlDatum(DateSerial((NajskorsiMesiac() - 1) \ 12, (NajskorsiMesiac() - 1) Mod 12 + 1, 1))
        End If
    End If
    If mod_00_Common.TabulkaExistujeDB(db, "DochadzkaUzavierka") Then
        lOd = CLng(Nz(DMin("Rok * 12 + Mesiac", "DochadzkaUzavierka", strU), 0))
        lDo = CLng(Nz(DMax("Rok * 12 + Mesiac", "DochadzkaUzavierka", strU), 0))
        If lOd > 0 Then s = "uzávierka alebo otvorenie mesiaca " & ((lOd - 1) Mod 12 + 1) & "/" & ((lOd - 1) \ 12) & IIf(lDo > lOd, " až " & ((lDo - 1) Mod 12 + 1) & "/" & ((lDo - 1) \ 12), "")
    End If
    If mod_00_Common.TabulkaExistujeDB(db, "NadcasPrikazy") Then
        If DCount("*", "NadcasPrikazy", strP) > 0 Then s = s & IIf(Len(s) > 0, ", ", "") & "príkazy na nadčas"
    End If
    ' opravy dní aj dovolenka a PN zapísané v editore dochádzky
    If Len(s) = 0 And Len(strE) > 0 And mod_00_Common.TabulkaExistujeDB(db, "DochadzkaAudit") Then
        If DCount("*", "DochadzkaAudit", strE) > 0 Then s = "zmeny v editore dochádzky"
    End If
    ' schválené zneplatnenie razenia z klienta: aplikácia má vedieť, že ho HR urobila
    If Len(s) = 0 And Len(strE) > 0 And Not IsNull(v) And mod_00_Common.TabulkaExistujeDB(db, "TerminalZneplatnenia") Then
        If DCount("*", "TerminalZneplatnenia", "Left(ExterneID, 3) = 'KL-' AND Stav = 'APLIKOVANE' AND DatumSpracovania > " & strOd) > 0 Then s = "zneplatnené razenia z klienta v Accesse"
    End If
    If Len(s) = 0 And Len(strK) > 0 And mod_00_Common.TabulkaExistujeDB(db, "TerminalInbox") Then
        If DCount("*", "TerminalInbox", "Left(ExterneID, 3) = 'KL-' AND Stav = 'SPRACOVANE' AND " & strK) > 0 Then s = "nové razenia z klienta v Accesse"
    End If
    CoPoslat = s
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_28_Davky.CoPoslat", "ERROR", Err.Description)
End Function

Public Function Prehlad() As String
    Dim db As DAO.Database, rs As DAO.Recordset, s As String, n As Long
    On Error GoTo Chyba
    If mod_00_Common.GetNastavenie("DavkyZapnute", "") <> "A" Then
        Prehlad = "Prenos dávkami je vypnutý. Zapne sa prijatím dávky z aplikácie."
        Exit Function
    End If
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    s = "Zapnutý od mesiaca " & mod_00_Common.GetNastavenie("DavkyOdMesiaca", "?") & " (" & mod_00_Common.GetNastavenie("DavkyInstancia", "?") & ")." & vbCrLf & "Z aplikácie:" & vbCrLf
    Set rs = db.OpenRecordset("SELECT TOP 3 * FROM DavkyPrijate ORDER BY ID DESC;", dbOpenSnapshot)
    If rs.EOF Then s = s & "  zatiaľ nič" & vbCrLf
    Do While Not rs.EOF
        s = s & "  č. " & rs!Poradie & " z " & Left$(UtcNaMiestny(CStr(rs!Vznikla)), 16) & ": " & PopisVysledku(CStr(rs!Vysledok), CStr(rs!Dovod)) & vbCrLf
        rs.MoveNext
    Loop
    rs.Close
    s = s & "Pre aplikáciu:" & vbCrLf
    Set rs = db.OpenRecordset("SELECT TOP 3 * FROM DavkyOdoslane ORDER BY ID DESC;", dbOpenSnapshot)
    If rs.EOF Then s = s & "  zatiaľ nič" & vbCrLf
    Do While Not rs.EOF
        s = s & "  č. " & rs!Poradie & " z " & Format$(CDate(rs!VytvorenaKedy), "yyyy\-mm\-dd hh\:nn") & ": " & PopisVysledku(CStr(Nz(rs!Vysledok, "")), CStr(Nz(rs!Dovod, ""))) & vbCrLf
        rs.MoveNext
    Loop
    rs.Close
    n = PocetNepotvrdenych()
    If n > 0 Then s = s & "POZOR: bez potvrdenia dlhšie než " & DNI_NA_POTVRDENIE & " dni: " & n & vbCrLf
    n = PocetR(CakajucePotvrdenia(db))
    If n > 0 Then s = s & "Potvrdenia, o ktorých server ešte nevie: " & n & vbCrLf
    If TrebaNoveCislovanie() Then s = s & "POZOR: databáza bola obnovená zo zálohy, treba nové číslovanie." & vbCrLf
    If mod_00_Common.GetNastavenie("DavkyPoslatVsetko", "0") = "1" Then s = s & "Ďalšia dávka pre aplikáciu má niesť všetko." & vbCrLf
    Prehlad = s
    Exit Function
Chyba:
    Prehlad = "Stav prenosu sa nedá zistiť: " & Err.Description
End Function

Public Function PrepniPrenos(ByVal bZapnuty As Boolean) As Boolean
    On Error GoTo Chyba
    Call Uloz("DavkyZapnute", IIf(bZapnuty, "A", "N"), "Prenos dávkami s aplikáciou: A = zapnutý, N = vypnutý")
    Call mod_00_Common.ZapisLog("mod_28_Davky.PrepniPrenos", "INFO", "Prenos dávkami " & IIf(bZapnuty, "zapnutý", "vypnutý") & ", " & mod_00_Common.Uzivatel())
    PrepniPrenos = True
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_28_Davky.PrepniPrenos", "ERROR", Err.Description)
End Function
