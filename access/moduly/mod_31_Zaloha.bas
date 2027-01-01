Attribute VB_Name = "mod_31_Zaloha"
'@Verzia 1.0.2
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_31_Zaloha
' POPIS: Automatická záloha databázy HR. Kópia celého súboru vzniká pri prvom otvorení v daný deň a pred uzávierkou, do priečinka z nastavenia
'        ZalohaPriecinok. Kópia sa najprv zapíše pod dočasným názvom, otvorí na čítanie, porovná sa počet razení a uzávierok a až potom dostane
'        konečný názov dochadzka_RRRRMMDD-HHMMSS_den.accdb (alebo _uzavierka). Čo sa nepodarí, Access povie.
'        Staré kópie sa mažú: ostávajú všetky za ZalohaDni dní (30), z každého staršieho mesiaca posledná za ZalohaMesiacov mesiacov (13)
'        a vždy aspoň tri najnovšie. Súbory s iným názvom sa nikdy nemažú.
'        Kópia NIE JE zašifrovaná a sú v nej údaje všetkých zamestnancov: priečinok smie čítať len HR a správca. OneDrive sa odmietne.
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - ZalohaPriStarte()                 : Denná záloha, alebo raz za týždeň pripomienka, že záloha nie je nastavená.
' - JeKopia()                         : Otvorený súbor je sám zálohou; upozorní a denné prenosy sa v ňom nespustia.
' - ZalohaPredUzavierkou()            : Kópia pred uzávierkou (najviac raz za hodinu); False = človek po chybe nechce pokračovať.
' - NastavZalohuUI()                  : Výber priečinka, prvá záloha a stav.
' - Zalohuj(druh)                     : Urobí jednu kópiu; vráti "" alebo dôvod, prečo nevznikla.
' - ChybaPriecinkaZalohy(p, db, kl)   : ČISTÁ: prečo sa priečinok nedá použiť ("" = dá).
' - NaZmazanie(zoznam, dnes, dni, mes): ČISTÁ: ktoré kópie sú staré.
'===============================================================================

Private Const NADPIS As String = "Záloha databázy"
Private Const PREDPONA As String = "dochadzka_"
Private Const NECHAT_VZDY As Long = 3
Private Const PRIPOMENUT_DNI As Long = 7

Private Function BezLomky(ByVal s As String) As String
    s = Trim$(s)
    Do While Len(s) > 3 And Right$(s, 1) = "\"
        s = Left$(s, Len(s) - 1)
    Loop
    BezLomky = s
End Function

Private Function Priecinok() As String
    Priecinok = BezLomky(mod_00_Common.GetNastavenie("ZalohaPriecinok", ""))
End Function

Public Function ChybaPriecinkaZalohy(ByVal strP As String, ByVal strDb As String, ByVal strKlient As String) As String
    Dim p As String
    p = LCase$(BezLomky(strP))
    strDb = LCase$(BezLomky(strDb))
    strKlient = LCase$(BezLomky(strKlient))
    If Len(p) = 0 Then
        ChybaPriecinkaZalohy = "Priečinok nie je zadaný."
    ElseIf InStr(1, p, "onedrive", vbBinaryCompare) > 0 Or InStr(1, p, "sharepoint", vbBinaryCompare) > 0 Then
        ChybaPriecinkaZalohy = "Záloha nie je zašifrovaná a obsahuje údaje všetkých zamestnancov, preto nepatrí do OneDrive. Zvoľte priečinok, ktorý číta len HR."
    ElseIf p = strDb Then
        ChybaPriecinkaZalohy = "Záloha má byť inde než databáza, inak o ne prídete naraz."
    ElseIf Len(strKlient) > 0 And Left$(p & "\", Len(strKlient) + 1) = strKlient & "\" Then
        ChybaPriecinkaZalohy = "Toto je priečinok klientov, kam majú prístup zamestnanci. Zvoľte priečinok, ktorý číta len HR."
    End If
End Function

' Deň z názvu kópie v tvare RRRRMMDD; 0 = nie je to naša kópia
Private Function DenKopie(ByVal strMeno As String) As Long
    Dim s As String, i As Long
    If LCase$(Left$(strMeno, Len(PREDPONA))) <> PREDPONA Or LCase$(Right$(strMeno, 6)) <> ".accdb" Then Exit Function
    s = Mid$(strMeno, Len(PREDPONA) + 1, 16)
    If Len(s) < 16 Then Exit Function
    For i = 1 To 16
        If i = 9 Then
            If Mid$(s, i, 1) <> "-" Then Exit Function
        ElseIf i = 16 Then
            If Mid$(s, i, 1) <> "_" Then Exit Function
        ElseIf InStr(1, "0123456789", Mid$(s, i, 1), vbBinaryCompare) = 0 Then
            Exit Function
        End If
    Next i
    If CLng(Mid$(s, 5, 2)) < 1 Or CLng(Mid$(s, 5, 2)) > 12 Then Exit Function
    DenKopie = CLng(Left$(s, 8))
End Function

' strZoznam = názvy oddelené vbLf; vráti názvy na zmazanie oddelené vbLf
Public Function NaZmazanie(ByVal strZoznam As String, ByVal dDnes As Date, ByVal lDni As Long, ByVal lMesiacov As Long) As String
    Dim v As Variant, a() As String, n As Long, i As Long, j As Long, t As String, lD As Long, lMes As Long, lVek As Long, bNechat As Boolean
    ReDim a(0 To 0)
    For Each v In Split(strZoznam, vbLf)
        If DenKopie(CStr(v)) > 0 Then
            ReDim Preserve a(0 To n)
            a(n) = CStr(v)
            n = n + 1
        End If
    Next v
    For i = 1 To n - 1
        For j = i To 1 Step -1
            If LCase$(a(j)) >= LCase$(a(j - 1)) Then Exit For
            t = a(j): a(j) = a(j - 1): a(j - 1) = t
        Next j
    Next i
    For i = 0 To n - 1 - NECHAT_VZDY
        lD = DenKopie(a(i))
        lVek = DateDiff("d", DateSerial(lD \ 10000, (lD \ 100) Mod 100, lD Mod 100), dDnes)
        bNechat = (lVek <= lDni)
        If Not bNechat Then
            ' posledná kópia mesiaca: nasledujúca je už z iného mesiaca
            lMes = lD \ 100
            If DenKopie(a(i + 1)) \ 100 <> lMes Then bNechat = ((Year(dDnes) * 12 + Month(dDnes)) - ((lMes \ 100) * 12 + (lMes Mod 100)) <= lMesiacov)
        End If
        If Not bNechat Then NaZmazanie = NaZmazanie & IIf(Len(NaZmazanie) > 0, vbLf, "") & a(i)
    Next i
End Function

Private Sub Uprac(ByVal strP As String)
    Dim s As String, strZ As String, v As Variant, lDni As Long, lMes As Long
    On Error Resume Next
    lDni = CLng(Val(mod_00_Common.GetNastavenie("ZalohaDni", "30")))
    If lDni < 7 Then lDni = 7
    lMes = CLng(Val(mod_00_Common.GetNastavenie("ZalohaMesiacov", "13")))
    If lMes < 1 Then lMes = 1
    s = Dir$(strP & "\" & PREDPONA & "*.accdb")
    Do While Len(s) > 0
        strZ = strZ & IIf(Len(strZ) > 0, vbLf, "") & s
        s = Dir$()
    Loop
    strZ = NaZmazanie(strZ, Date, lDni, lMes)
    If Len(strZ) = 0 Then Exit Sub
    For Each v In Split(strZ, vbLf)
        Err.Clear
        Kill strP & "\" & CStr(v)
        If Err.Number <> 0 Then Call mod_00_Common.ZapisLog("mod_31_Zaloha.Uprac", "WARN", "Starú zálohu " & CStr(v) & " sa nepodarilo zmazať: " & Err.Description)
    Next v
End Sub

' Otvorí kópiu na čítanie a porovná počty so živou databázou. "" = v poriadku
Private Function OverKopiu(ByVal strC As String) As String
    Dim dbK As DAO.Database, db As DAO.Database, rs As DAO.Recordset, v As Variant, l1 As Long, l2 As Long
    On Error GoTo Chyba
    Set db = CurrentDb
    Set dbK = DBEngine.Workspaces(0).OpenDatabase(strC, False, True)
    For Each v In Array("DochadzkaImport", "DochadzkaUzavierka", "Zamestnanci")
        If mod_00_Common.TabulkaExistujeDB(db, CStr(v)) Then
            Set rs = db.OpenRecordset("SELECT Count(*) AS N FROM " & CStr(v) & ";", dbOpenSnapshot)
            l1 = CLng(rs!N)
            rs.Close
            Set rs = dbK.OpenRecordset("SELECT Count(*) AS N FROM " & CStr(v) & ";", dbOpenSnapshot)
            l2 = CLng(rs!N)
            rs.Close
            If l1 <> l2 Then OverKopiu = "kópia nie je úplná (" & CStr(v) & ")": Exit For
        End If
    Next v
    dbK.Close
    Exit Function
Chyba:
    OverKopiu = "kópia sa nedá otvoriť: " & Err.Description
    On Error Resume Next
    If Not dbK Is Nothing Then dbK.Close
End Function

Public Function Zalohuj(ByVal strDruh As String) As String
    Dim fso As Object, strP As String, strC As String, strT As String, strE As String, dVolne As Double, dMa As Double
    On Error GoTo Chyba
    strP = Priecinok()
    strE = ChybaPriecinkaZalohy(strP, CurrentProject.Path, mod_00_Common.GetNastavenie("KlientPriecinok", ""))
    If Len(strE) > 0 Then Zalohuj = strE: Exit Function
    Set fso = CreateObject("Scripting.FileSystemObject")
    If Not fso.FolderExists(strP) Then Zalohuj = "Priečinok " & strP & " nie je dostupný.": Exit Function
    dMa = fso.GetFile(CurrentDb.Name).Size
    On Error Resume Next
    dVolne = -1
    dVolne = fso.GetDrive(fso.GetDriveName(strP)).AvailableSpace
    Err.Clear
    On Error GoTo Chyba
    If dVolne >= 0 And dVolne < dMa * 1.2 Then Zalohuj = "V priečinku " & strP & " je málo voľného miesta.": Exit Function
    DoCmd.Hourglass True
    SysCmd acSysCmdSetStatus, "Záloha databázy..."
    DBEngine.Idle dbRefreshCache
    strC = strP & "\" & PREDPONA & Format$(Now, "yyyymmdd\-hhnnss") & "_" & strDruh & ".accdb"
    strT = strC & ".tmp"
    fso.CopyFile CurrentDb.Name, strT, True
    strE = OverKopiu(strT)
    If Len(strE) = 0 Then
        Name strT As strC
        Call mod_00_Common.SetNastavenie("ZalohaPosledna", Format$(Now, "yyyy\-mm\-dd hh\:nn\:ss"), "Záloha databázy: čas poslednej podarenej kópie")
        Call Uprac(strP)
        Call mod_00_Common.ZapisLog("mod_31_Zaloha.Zalohuj", "INFO", "Záloha " & Mid$(strC, Len(strP) + 2) & ", " & Format$(dMa / 1048576, "0.0") & " MB")
    Else
        Zalohuj = "Záloha sa nedá použiť, " & strE & "."
        fso.DeleteFile strT, True
    End If
    SysCmd acSysCmdClearStatus
    DoCmd.Hourglass False
    Exit Function
Chyba:
    Select Case Err.Number
        Case 70, 75: Zalohuj = "Záloha sa nepodarila: databázu má niekto otvorenú výhradne, alebo do priečinka " & strP & " nemáte právo zapisovať."
        Case 76: Zalohuj = "Záloha sa nepodarila: priečinok " & strP & " nie je dostupný."
        Case 61: Zalohuj = "Záloha sa nepodarila: v priečinku " & strP & " nie je miesto."
        Case Else: Zalohuj = "Záloha sa nepodarila: " & Err.Description
    End Select
    On Error Resume Next
    SysCmd acSysCmdClearStatus
    DoCmd.Hourglass False
    If Len(strT) > 0 Then If fso.FileExists(strT) Then fso.DeleteFile strT, True
    Call mod_00_Common.ZapisLog("mod_31_Zaloha.Zalohuj", "ERROR", Zalohuj)
End Function

' Otvorená záloha by inak prevzala razenia a ostrá databáza by o nich nevedela
Public Function JeKopia() As Boolean
    If DenKopie(CurrentProject.Name) = 0 Then Exit Function
    JeKopia = True
    If Not Application.UserControl Then Exit Function
    MsgBox "Otvorili ste zálohu databázy (" & CurrentProject.Name & "), nie databázu, s ktorou sa pracuje. Nič v nej nemeňte." & vbCrLf & vbCrLf & _
           "Ak má nahradiť poškodenú databázu, zatvorte ju, skopírujte na pôvodné miesto a dajte jej pôvodný názov.", vbExclamation, NADPIS
End Function

Public Sub ZalohaPriStarte()
    Dim strE As String, strDnes As String, strPos As String
    On Error GoTo Chyba
    If CLng(mod_UI_Spolocne.TVGet("DochTest", 0)) = 1 Then Exit Sub
    ' databázu otvoril program (inštalátor, skúška), nie človek: okno by ho zastavilo
    If Not Application.UserControl Then Exit Sub
    strDnes = Format$(Date, "yyyy\-mm\-dd")
    If Len(Priecinok()) = 0 Then
        strPos = mod_00_Common.GetNastavenie("ZalohaPripomenuta", "")
        If strPos > Format$(DateAdd("d", -PRIPOMENUT_DNI, Date), "yyyy\-mm\-dd") Then Exit Sub
        Call mod_00_Common.SetNastavenie("ZalohaPripomenuta", strDnes, "Záloha databázy: deň poslednej pripomienky, že nie je nastavená")
        If MsgBox("Databáza sa nezálohuje. Ak sa poškodí, prídete o uzávierky, opravy a príkazy na nadčas." & vbCrLf & vbCrLf & "Nastaviť zálohu teraz? Potom sa robí sama raz denne.", vbExclamation + vbYesNo, NADPIS) = vbYes Then Call NastavZalohuUI
        Exit Sub
    End If
    If Left$(mod_00_Common.GetNastavenie("ZalohaPosledna", ""), 10) = strDnes Then Exit Sub
    strE = Zalohuj("den")
    If Len(strE) > 0 Then
        strPos = mod_00_Common.GetNastavenie("ZalohaPosledna", "")
        MsgBox strE & vbCrLf & vbCrLf & "Posledná podarená záloha: " & IIf(Len(strPos) > 0, Left$(strPos, 16), "zatiaľ žiadna") & "." & vbCrLf & "Pracovať môžete ďalej, skúsi sa to pri ďalšom otvorení. Ak sa to opakuje, zavolajte správcu.", vbExclamation, NADPIS
    Else
        Call UpozorniNaVelkost(strDnes)
    End If
    Exit Sub
Chyba:
    Call mod_00_Common.ZapisLog("mod_31_Zaloha.ZalohaPriStarte", "ERROR", Err.Description)
End Sub

' Access miesto po zmazaných údajoch sám neuvoľní. Otvorenú databázu sa z programu bezpečne zhutniť nedá, preto len návod raz za mesiac.
Private Sub UpozorniNaVelkost(ByVal strDnes As String)
    Dim lMB As Long, lLimit As Long
    lLimit = CLng(Val(mod_00_Common.GetNastavenie("VelkostUpozornitMB", "200")))
    If lLimit < 1 Then Exit Sub
    lMB = CLng(CreateObject("Scripting.FileSystemObject").GetFile(CurrentDb.Name).Size / 1048576)
    If lMB < lLimit Then Exit Sub
    If Left$(mod_00_Common.GetNastavenie("VelkostUpozornena", ""), 7) = Left$(strDnes, 7) Then Exit Sub
    Call mod_00_Common.SetNastavenie("VelkostUpozornena", strDnes, "Veľkosť databázy: deň posledného upozornenia")
    MsgBox "Databáza má " & lMB & " MB. Access zvládne najviac 2000 MB a veľká databáza pracuje pomalšie." & vbCrLf & vbCrLf & _
           "Zmenšíte ju takto: ostatní databázu zatvoria, potom kartou Nástroje databázy spustite Zhutniť a opraviť databázu. Dnešná záloha je hotová." & vbCrLf & vbCrLf & _
           "Pracovať môžete ďalej. Ak kartu nevidíte, povedzte to správcovi.", vbInformation, NADPIS
End Sub

Public Function ZalohaPredUzavierkou() As Boolean
    Dim strE As String
    On Error GoTo Chyba
    ZalohaPredUzavierkou = True
    If Len(Priecinok()) = 0 Then Exit Function
    ' HR často uzatvára po jednom, stačí jedna kópia za hodinu
    If mod_00_Common.GetNastavenie("ZalohaPredUz", "") > Format$(DateAdd("h", -1, Now), "yyyy\-mm\-dd hh\:nn\:ss") Then Exit Function
    strE = Zalohuj("uzavierka")
    If Len(strE) = 0 Then
        Call mod_00_Common.SetNastavenie("ZalohaPredUz", Format$(Now, "yyyy\-mm\-dd hh\:nn\:ss"), "Záloha databázy: čas poslednej kópie pred uzávierkou")
    Else
        ZalohaPredUzavierkou = (MsgBox(strE & vbCrLf & vbCrLf & "Pokračovať v uzávierke bez zálohy?", vbExclamation + vbYesNo + vbDefaultButton2, NADPIS) = vbYes)
    End If
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_31_Zaloha.ZalohaPredUzavierkou", "ERROR", Err.Description)
End Function

Public Function NastavZalohuUI() As Boolean
    Dim strP As String, strE As String, strPos As String
    On Error GoTo Chyba
    strP = Priecinok()
    If Len(strP) > 0 Then
        strPos = mod_00_Common.GetNastavenie("ZalohaPosledna", "")
        If MsgBox("Záloha sa robí raz denne a pred uzávierkou do priečinka:" & vbCrLf & strP & vbCrLf & vbCrLf & "Posledná: " & IIf(Len(strPos) > 0, Left$(strPos, 16), "zatiaľ žiadna") & vbCrLf & vbCrLf & _
                  "Áno = zálohovať teraz" & vbCrLf & "Nie = vybrať iný priečinok", vbQuestion + vbYesNo, NADPIS) = vbYes Then GoTo Teraz
    End If
    With Application.FileDialog(4)
        .Title = "Priečinok na zálohy (číta ho len HR a správca, nie zamestnanci)"
        If .Show <> -1 Then Exit Function
        strP = BezLomky(.SelectedItems(1))
    End With
    strE = ChybaPriecinkaZalohy(strP, CurrentProject.Path, mod_00_Common.GetNastavenie("KlientPriecinok", ""))
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS: Exit Function
    Call mod_00_Common.SetNastavenie("ZalohaPriecinok", strP, "Záloha databázy: priečinok na kópie (len HR a správca)")
Teraz:
    strE = Zalohuj("den")
    If Len(strE) > 0 Then MsgBox strE, vbExclamation, NADPIS: Exit Function
    MsgBox "Záloha je hotová a dá sa otvoriť. Ďalšie sa budú robiť samy." & vbCrLf & vbCrLf & "Priečinok: " & strP & vbCrLf & "Skontrolujte so správcom, že ho okrem HR nikto nečíta.", vbInformation, NADPIS
    NastavZalohuUI = True
    Exit Function
Chyba:
    MsgBox "Zálohu sa nepodarilo nastaviť: " & Err.Description, vbExclamation, NADPIS
End Function
