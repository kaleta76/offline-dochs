Attribute VB_Name = "mod_29_Sifrovanie"
'@Verzia 1.1.2
Option Compare Binary
Option Explicit

'===============================================================================
' MODUL: mod_29_Sifrovanie
' POPIS: Šifrovaný a podpísaný obal dávky (súbor prenos_*.dochsx, kontrakt 1.11.0, contract/README.md) cez šifrovanie zabudované vo Windows.
'        Vnútri obalu je celá dávka .dochs bez zmeny; pravidlá dávok sú v mod_28_Davky.
'
'        KĽÚČE: každý človek v HR má vlastné kľúče vo svojom účte Windows na svojom počítači. Súkromná časť sa nedá vyviezť a v databáze ani
'        v jej zálohe nie je. Databáza si pamätá len verejný kľúč aplikácie (DavkyKlucServera) a kto z HR má aký odtlačok (DavkyKluceHR).
'        Chýbajúci kľúč sa nikdy nevytvorí sám: dávky zašifrované pre starý by sa už neotvorili a nový treba pridať v aplikácii.
'
'        PRIJATIE: najprv sa overí tvar, odosielateľ a podpis, až potom sa dešifruje. Pri chybe sa nepoužije nič a potvrdenie nevznikne.
'        Option Compare Binary je zámer: base64 rozlišuje veľké a malé písmená.
' ZOZNAM VEREJNÝCH PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - JeZapnute() / Prepni(bZapnut)              : Zapnuté šifrovanie: nešifrovaná dávka sa odmietne a vlastná odíde zašifrovaná.
' - NacitajKlucServera(cesta, strOdtl)         : Overí súbor s kľúčom aplikácie a vráti odtlačok na porovnanie; nič neuloží.
' - UlozKlucServera(cesta)                     : Uloží kľúč aplikácie po porovnaní odtlačku človekom.
' - StavMojhoKluca(strInfo)                    : MAM, NEMAM (nikdy nebol) alebo CHYBA_KLUC (databáza ho pozná, vo Windows nie je).
' - VytvorMojKluc() / UlozMojKluc(priecinok)   : Nové kľúče tohto človeka; súbor s verejnou časťou pre aplikáciu.
' - JeObal(b) / OtvorObal(b, lN, strChyba)     : Overí a otvorí obal; v b ostane dávka .dochs.
' - ZabalSubor(cesta, priecinok, strChyba)     : Zašifruje a podpíše súbor .dochs; vráti cestu k .dochsx.
' - Prehlad()                                  : Stav šifrovania pre človeka.
' - ChybaObalu(...), ChybaKluca(...), Odtlacok(...) : Pravidlá kontraktu nad textom hlavičky (tools/test_sifrovanie.py).
'===============================================================================

Private Const POSKYTOVATEL As String = "Microsoft Software Key Storage Provider"
Private Const MAGIC_OBAL As String = "#DOCHS-OBAL;1"
Private Const MAGIC_KLUC As String = "#DOCHS-KLUC;1"
Private Const SPKI_ZAC As String = "308201a2300d06092a864886f70d01010105000382018f003082018a0282018100"
Private Const SPKI_KON As String = "0203010001"
Private Const B64 As String = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
Private Const HEXA As String = "0123456789abcdef"
Private Const POSKODENY As String = "Súbor je poškodený alebo neúplný. Stiahnite a preneste ho znova."
Private Const VYPLN_OAEP As Long = 4
Private Const VYPLN_PSS As Long = 8
Private Const NTE_BAD_KEYSET As Long = &H80090016
Private Const MAX_HLAVICKA As Long = 8192
Private Const MAX_SUBOR As Long = 52428800

Private Type TOaep
    pAlg As LongPtr
    pStitok As LongPtr
    cbStitok As Long
End Type
Private Type TPss
    pAlg As LongPtr
    cbSol As Long
End Type

Private Declare PtrSafe Sub sifMove Lib "kernel32" Alias "RtlMoveMemory" (ByVal pCiel As LongPtr, ByVal pZdroj As LongPtr, ByVal cb As LongPtr)
Private Declare PtrSafe Function NCryptOpenStorageProvider Lib "ncrypt" (ByRef hProv As LongPtr, ByVal pMeno As LongPtr, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptOpenKey Lib "ncrypt" (ByVal hProv As LongPtr, ByRef hKluc As LongPtr, ByVal pMeno As LongPtr, ByVal lSpec As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptCreatePersistedKey Lib "ncrypt" (ByVal hProv As LongPtr, ByRef hKluc As LongPtr, ByVal pAlg As LongPtr, ByVal pMeno As LongPtr, ByVal lSpec As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptSetProperty Lib "ncrypt" (ByVal hObj As LongPtr, ByVal pVlast As LongPtr, ByVal pHodn As LongPtr, ByVal cbHodn As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptFinalizeKey Lib "ncrypt" (ByVal hKluc As LongPtr, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptExportKey Lib "ncrypt" (ByVal hKluc As LongPtr, ByVal hExp As LongPtr, ByVal pTyp As LongPtr, ByVal pPar As LongPtr, ByVal pVyst As LongPtr, ByVal cbVyst As Long, ByRef cbVysl As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptSignHash Lib "ncrypt" (ByVal hKluc As LongPtr, ByVal pVypln As LongPtr, ByVal pHash As LongPtr, ByVal cbHash As Long, ByVal pPodpis As LongPtr, ByVal cbPodpis As Long, ByRef cbVysl As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptDecrypt Lib "ncrypt" (ByVal hKluc As LongPtr, ByVal pVst As LongPtr, ByVal cbVst As Long, ByVal pVypln As LongPtr, ByVal pVyst As LongPtr, ByVal cbVyst As Long, ByRef cbVysl As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptDeleteKey Lib "ncrypt" (ByVal hKluc As LongPtr, ByVal lFl As Long) As Long
Private Declare PtrSafe Function NCryptFreeObject Lib "ncrypt" (ByVal hObj As LongPtr) As Long
Private Declare PtrSafe Function BCryptOpenAlgorithmProvider Lib "bcrypt" (ByRef hAlg As LongPtr, ByVal pAlg As LongPtr, ByVal pImpl As LongPtr, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptCloseAlgorithmProvider Lib "bcrypt" (ByVal hAlg As LongPtr, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptSetProperty Lib "bcrypt" (ByVal hObj As LongPtr, ByVal pVlast As LongPtr, ByVal pHodn As LongPtr, ByVal cbHodn As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptImportKeyPair Lib "bcrypt" (ByVal hAlg As LongPtr, ByVal hImp As LongPtr, ByVal pTyp As LongPtr, ByRef hKluc As LongPtr, ByVal pVst As LongPtr, ByVal cbVst As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptGenerateSymmetricKey Lib "bcrypt" (ByVal hAlg As LongPtr, ByRef hKluc As LongPtr, ByVal pObj As LongPtr, ByVal cbObj As Long, ByVal pTajne As LongPtr, ByVal cbTajne As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptEncrypt Lib "bcrypt" (ByVal hKluc As LongPtr, ByVal pVst As LongPtr, ByVal cbVst As Long, ByVal pVypln As LongPtr, ByVal pIV As LongPtr, ByVal cbIV As Long, ByVal pVyst As LongPtr, ByVal cbVyst As Long, ByRef cbVysl As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptDecrypt Lib "bcrypt" (ByVal hKluc As LongPtr, ByVal pVst As LongPtr, ByVal cbVst As Long, ByVal pVypln As LongPtr, ByVal pIV As LongPtr, ByVal cbIV As Long, ByVal pVyst As LongPtr, ByVal cbVyst As Long, ByRef cbVysl As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptVerifySignature Lib "bcrypt" (ByVal hKluc As LongPtr, ByVal pVypln As LongPtr, ByVal pHash As LongPtr, ByVal cbHash As Long, ByVal pPodpis As LongPtr, ByVal cbPodpis As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptDestroyKey Lib "bcrypt" (ByVal hKluc As LongPtr) As Long
Private Declare PtrSafe Function BCryptGenRandom Lib "bcrypt" (ByVal hAlg As LongPtr, ByVal pVyst As LongPtr, ByVal cbVyst As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptCreateHash Lib "bcrypt" (ByVal hAlg As LongPtr, ByRef hHash As LongPtr, ByVal pObj As LongPtr, ByVal cbObj As Long, ByVal pTajne As LongPtr, ByVal cbTajne As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptHashData Lib "bcrypt" (ByVal hHash As LongPtr, ByVal pVst As LongPtr, ByVal cbVst As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptFinishHash Lib "bcrypt" (ByVal hHash As LongPtr, ByVal pVyst As LongPtr, ByVal cbVyst As Long, ByVal lFl As Long) As Long
Private Declare PtrSafe Function BCryptDestroyHash Lib "bcrypt" (ByVal hHash As LongPtr) As Long

Private mSprava As String
Private mVadny As Boolean
Private mInyKluc As Boolean

Public Function SpravaSifry() As String
    SpravaSifry = mSprava
End Function

'===============================================================================
' Pomocné
'===============================================================================
Private Sub Over(ByVal lStav As Long, ByVal strKrok As String)
    If lStav <> 0 Then Err.Raise vbObjectError + 2900, "mod_29_Sifrovanie", "Šifrovanie Windows zlyhalo: " & strKrok & " (kód &H" & Hex$(lStav) & ")"
End Sub

Private Function VBajty(ByVal s As String) As Byte()
    VBajty = StrConv(s, vbFromUnicode)
End Function

Private Function NaHex(ByRef b() As Byte) As String
    Dim i As Long, s As String
    s = Space$(2 * (UBound(b) + 1))
    For i = 0 To UBound(b)
        Mid$(s, 2 * i + 1, 2) = LCase$(Right$("0" & Hex$(b(i)), 2))
    Next i
    NaHex = s
End Function

Private Function ZHex(ByVal s As String) As Byte()
    Dim b() As Byte, i As Long
    ReDim b(0 To Len(s) \ 2 - 1)
    For i = 0 To UBound(b)
        b(i) = CByte("&H" & Mid$(s, 2 * i + 1, 2))
    Next i
    ZHex = b
End Function

Private Function NaB64(ByRef b() As Byte) As String
    Dim i As Long, n As Long, l As Long, s As String, p As Long
    n = UBound(b) + 1
    s = String$(((n + 2) \ 3) * 4, "=")
    p = 1
    For i = 0 To n - 1 Step 3
        l = CLng(b(i)) * 65536
        If i + 1 < n Then l = l + CLng(b(i + 1)) * 256
        If i + 2 < n Then l = l + b(i + 2)
        Mid$(s, p, 1) = Mid$(B64, l \ 262144 + 1, 1)
        Mid$(s, p + 1, 1) = Mid$(B64, (l \ 4096) Mod 64 + 1, 1)
        If i + 1 < n Then Mid$(s, p + 2, 1) = Mid$(B64, (l \ 64) Mod 64 + 1, 1)
        If i + 2 < n Then Mid$(s, p + 3, 1) = Mid$(B64, l Mod 64 + 1, 1)
        p = p + 4
    Next i
    NaB64 = s
End Function

Private Function ZB64(ByVal s As String) As Byte()
    Dim b() As Byte, i As Long, j As Long, l As Long, v As Long, n As Long, o As Long, c As String
    n = (Len(s) \ 4) * 3
    If Right$(s, 1) = "=" Then n = n - 1
    If Right$(s, 2) = "==" Then n = n - 1
    ReDim b(0 To n - 1)
    For i = 1 To Len(s) Step 4
        l = 0
        For j = 0 To 3
            c = Mid$(s, i + j, 1)
            v = InStr(1, B64, c, vbBinaryCompare) - 1
            If c = "=" Then v = 0
            If v < 0 Then Err.Raise vbObjectError + 2901, "mod_29_Sifrovanie", POSKODENY
            l = l * 64 + v
        Next j
        If o < n Then b(o) = l \ 65536
        If o + 1 < n Then b(o + 1) = (l \ 256) Mod 256
        If o + 2 < n Then b(o + 2) = l Mod 256
        o = o + 3
    Next i
    If NaB64(b) <> s Then Err.Raise vbObjectError + 2901, "mod_29_Sifrovanie", POSKODENY
    ZB64 = b
End Function

Private Function Spoj(ByRef a() As Byte, ByRef b() As Byte) As Byte()
    Dim c() As Byte, n As Long, m As Long
    n = UBound(a) + 1: m = UBound(b) + 1
    ReDim c(0 To n + m - 1)
    sifMove VarPtr(c(0)), VarPtr(a(0)), n
    sifMove VarPtr(c(n)), VarPtr(b(0)), m
    Spoj = c
End Function

Private Function Sha(ByVal pA As LongPtr, ByVal cbA As Long, ByVal pB As LongPtr, ByVal cbB As Long) As Byte()
    Dim hAlg As LongPtr, hH As LongPtr, b() As Byte
    ReDim b(0 To 31)
    Over BCryptOpenAlgorithmProvider(hAlg, StrPtr("SHA256"), 0, 0), "SHA256"
    Over BCryptCreateHash(hAlg, hH, 0, 0, 0, 0, 0), "CreateHash"
    Over BCryptHashData(hH, pA, cbA, 0), "HashData"
    If cbB > 0 Then Over BCryptHashData(hH, pB, cbB, 0), "HashData 2"
    Over BCryptFinishHash(hH, VarPtr(b(0)), 32, 0), "FinishHash"
    Call BCryptDestroyHash(hH)
    Call BCryptCloseAlgorithmProvider(hAlg, 0)
    Sha = b
End Function

Private Sub UlozBajty(ByVal strC As String, ByRef b() As Byte)
    Dim f As Integer
    If Len(Dir$(strC)) > 0 Then Kill strC
    f = FreeFile
    Open strC For Binary Access Write As #f
    Put #f, 1, b
    Close #f
End Sub

Private Function LenZnaky(ByVal s As String, ByVal strZnaky As String) As Boolean
    Dim i As Long
    For i = 1 To Len(s)
        If InStr(1, strZnaky, Mid$(s, i, 1), vbBinaryCompare) = 0 Then Exit Function
    Next i
    LenZnaky = (Len(s) > 0)
End Function

Private Function JeHex(ByVal s As String, ByVal lDlzka As Long) As Boolean
    If Len(s) = lDlzka Then JeHex = LenZnaky(s, HEXA)
End Function

Private Function JeUuid(ByVal s As String) As Boolean
    If Len(s) <> 36 Then Exit Function
    If Mid$(s, 9, 1) <> "-" Or Mid$(s, 14, 1) <> "-" Or Mid$(s, 19, 1) <> "-" Or Mid$(s, 24, 1) <> "-" Then Exit Function
    JeUuid = JeHex(Replace(s, "-", ""), 32)
End Function

Private Function JeInst(ByVal s As String) As Boolean
    If Len(s) <= 12 Then JeInst = LenZnaky(s, "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
End Function

Private Function JeB64z384(ByVal s As String) As Boolean
    If Len(s) = 512 Then JeB64z384 = LenZnaky(s, B64)
End Function

Private Function Prvy(ByVal strHlava As String) As String
    Prvy = Left$(strHlava, InStr(1, strHlava & vbLf, vbLf, vbBinaryCompare) - 1)
End Function

' Hodnota kľúča v hlavičke ("" = nie je)
Private Function Pole(ByVal strHlava As String, ByVal strKluc As String) As String
    Dim p As Long, q As Long
    p = InStr(1, strHlava, vbLf & strKluc & "=", vbBinaryCompare)
    If p = 0 Then Exit Function
    p = p + Len(strKluc) + 2
    q = InStr(p, strHlava, vbLf, vbBinaryCompare)
    If q > 0 Then Pole = Mid$(strHlava, p, q - p)
End Function

'===============================================================================
' Pravidlá kontraktu nad textom hlavičky (riadky pred signature, každý ukončený LF). "" = v poriadku
'===============================================================================
Public Function ChybaObalu(ByVal strHlava As String) As String
    Dim a() As String, k() As String, p() As String, i As Long, n As Long, nR As Long, strPred As String, s As String
    ChybaObalu = POSKODENY
    If Prvy(strHlava) <> MAGIC_OBAL Then ChybaObalu = "Obal má novšiu verziu, než tento Access pozná. Aktualizujte ho.": Exit Function
    If Right$(strHlava, 1) <> vbLf Then Exit Function
    a = Split(strHlava, vbLf)
    nR = UBound(a) - 8                          ' prvý riadok, 7 pevných kľúčov a prázdny koniec
    If nR < 1 Or nR > 5 Then Exit Function
    k = Split("envelope_id,organization_id,stream,direction,signer", ",")
    For i = 0 To 4
        If Left$(a(i + 1), Len(k(i)) + 1) <> k(i) & "=" Then Exit Function
    Next i
    For i = 6 To 5 + nR
        If Left$(a(i), 10) <> "recipient=" Then Exit Function
        p = Split(Mid$(a(i), 11), ";")
        If UBound(p) <> 1 Then Exit Function
        If Not JeHex(p(0), 64) Or Not JeB64z384(p(1)) Then Exit Function
        If p(0) <= strPred Then Exit Function
        strPred = p(0)
    Next i
    n = 6 + nR
    If Left$(a(n), 6) <> "nonce=" Or Left$(a(n + 1), 5) <> "size=" Then Exit Function
    If Not JeHex(Mid$(a(n), 7), 24) Then Exit Function
    s = Mid$(a(n + 1), 6)
    If Len(s) > 9 Or Not LenZnaky(s, "0123456789") Then Exit Function
    If Left$(s, 1) = "0" Then Exit Function
    If CLng(s) > MAX_SUBOR Then Exit Function
    If Not JeUuid(Mid$(a(1), 13)) Or Not JeUuid(Mid$(a(2), 17)) Or Not JeInst(Mid$(a(3), 8)) Or Not JeHex(Mid$(a(5), 8), 64) Then Exit Function
    s = Mid$(a(4), 11)
    If s <> "SRV_HR" And s <> "HR_SRV" Then Exit Function
    ChybaObalu = ""
End Function

Public Function ChybaKluca(ByVal strHlava As String) As String
    Dim a() As String, k() As String, i As Long, s As String
    ChybaKluca = "Súbor s kľúčom je poškodený. Preneste ho znova."
    If Prvy(strHlava) <> MAGIC_KLUC Then ChybaKluca = "Toto nie je súbor s kľúčom (.dochsk), alebo má novšiu verziu, než tento Access pozná.": Exit Function
    a = Split(strHlava, vbLf)
    If UBound(a) <> 7 Then Exit Function
    If Len(a(7)) > 0 Then Exit Function
    k = Split("organization_id,side,stream,created_at,sign_key,enc_key", ",")
    For i = 0 To 5
        If Left$(a(i + 1), Len(k(i)) + 1) <> k(i) & "=" Then Exit Function
    Next i
    If Not JeUuid(Mid$(a(1), 17)) Or Not JeInst(Mid$(a(3), 8)) Then Exit Function
    s = Mid$(a(2), 6)
    If s <> "SRV" And s <> "HR" Then Exit Function
    s = Mid$(a(4), 12)
    If Not (s Like "####-##-##T##:##:##Z") Then Exit Function
    If Len(Mid$(a(5), 10)) <> 564 Or Len(Mid$(a(6), 9)) <> 564 Or Mid$(a(5), 10) = Mid$(a(6), 9) Then Exit Function
    ChybaKluca = ""
End Function

' Odtlačok na porovnanie človekom, rovnaký ako v aplikácii
Public Function Odtlacok(ByVal strOrg As String, ByVal strStrana As String, ByVal strInst As String, ByVal strPodpis As String, ByVal strSifra As String) As String
    Dim b() As Byte, h() As Byte
    b = VBajty("DOCHS-KLUC|1|" & strOrg & "|" & strStrana & "|" & strInst & "|" & strPodpis & "|" & strSifra)
    h = Sha(VarPtr(b(0)), UBound(b) + 1, 0, 0)
    Odtlacok = OdtlacokZHash(NaHex(h))
End Function

Public Function OdtlacokZHash(ByVal strHash As String) As String
    Dim i As Long, s As String
    For i = 0 To 15
        If i > 0 And i Mod 4 = 0 Then s = s & "-"
        s = s & Mid$("0123456789ABCDEFGHJKMNPQRSTVWXYZ", (CLng("&H" & Mid$(strHash, 2 * i + 1, 2)) Mod 32) + 1, 1)
    Next i
    OdtlacokZHash = s
End Function

' Rozdelí súbor na riadky pred podpisom, podpis a index prvého bajtu za hlavičkou
Private Sub Rozdel(ByRef r() As Byte, ByVal lN As Long, ByRef strH As String, ByRef podp() As Byte, ByRef lTelo As Long)
    Dim n As Long, s As String, p As Long, b() As Byte, i As Long, strP As String
    n = lN: If n > MAX_HLAVICKA Then n = MAX_HLAVICKA
    If n < 600 Then Err.Raise vbObjectError + 2905, "mod_29_Sifrovanie", POSKODENY
    ReDim b(0 To n - 1)
    sifMove VarPtr(b(0)), VarPtr(r(0)), n
    s = StrConv(b, vbUnicode)
    p = InStr(1, s, vbLf & "signature=", vbBinaryCompare)
    If p = 0 Then Err.Raise vbObjectError + 2905, "mod_29_Sifrovanie", POSKODENY
    For i = 0 To p - 1
        If b(i) <> 10 And (b(i) < 32 Or b(i) > 126) Then Err.Raise vbObjectError + 2905, "mod_29_Sifrovanie", POSKODENY
    Next i
    strH = Left$(s, p)
    lTelo = p + 11 + 512
    strP = Mid$(s, p + 11, 512)
    If Mid$(s, lTelo, 1) <> vbLf Or Not JeB64z384(strP) Then Err.Raise vbObjectError + 2905, "mod_29_Sifrovanie", POSKODENY
    podp = ZB64(strP)
End Sub

Private Function IdKluca(ByVal strB64 As String) As String
    Dim b() As Byte, h() As Byte
    b = ZB64(strB64)
    h = Sha(VarPtr(b(0)), UBound(b) + 1, 0, 0)
    IdKluca = NaHex(h)
End Function

'===============================================================================
' Volania Windows
'===============================================================================

' Kľúč z účtu Windows; 0 = nie je
Private Function OtvorKluc(ByVal strMeno As String) As LongPtr
    Dim hP As LongPtr, hK As LongPtr, s As Long
    Over NCryptOpenStorageProvider(hP, StrPtr(POSKYTOVATEL), 0), "OpenStorageProvider"
    s = NCryptOpenKey(hP, hK, StrPtr(strMeno), 0, 0)
    Call NCryptFreeObject(hP)
    If s = NTE_BAD_KEYSET Then Exit Function
    Over s, "OpenKey"
    OtvorKluc = hK
End Function

' lPouzitie: 1 = dešifrovanie, 2 = podpis. Súkromná časť sa nedá vyviezť.
Private Function VytvorKluc(ByVal strMeno As String, ByVal lPouzitie As Long) As LongPtr
    Dim hP As LongPtr, hK As LongPtr, l As Long
    Over NCryptOpenStorageProvider(hP, StrPtr(POSKYTOVATEL), 0), "OpenStorageProvider"
    Over NCryptCreatePersistedKey(hP, hK, StrPtr("RSA"), StrPtr(strMeno), 0, 0), "CreatePersistedKey"
    l = 3072
    Over NCryptSetProperty(hK, StrPtr("Length"), VarPtr(l), 4, 0), "Length"
    l = 0
    Over NCryptSetProperty(hK, StrPtr("Export Policy"), VarPtr(l), 4, 0), "Export Policy"
    l = lPouzitie
    Over NCryptSetProperty(hK, StrPtr("Key Usage"), VarPtr(l), 4, 0), "Key Usage"
    Over NCryptFinalizeKey(hK, 0), "FinalizeKey"
    Call NCryptFreeObject(hP)
    VytvorKluc = hK
End Function

Private Sub ZmazKluc(ByVal strMeno As String)
    Dim h As LongPtr
    h = OtvorKluc(strMeno)
    If h <> 0 Then Over NCryptDeleteKey(h, 0), "DeleteKey"
End Sub

Private Function VerejnySpki(ByVal hK As LongPtr) As Byte()
    Dim b() As Byte, n As Long, m() As Byte, z() As Byte, k() As Byte, t() As Byte
    ReDim m(0 To 383)
    Over NCryptExportKey(hK, 0, StrPtr("RSAPUBLICBLOB"), 0, 0, 0, n, 0), "ExportKey dĺžka"
    ReDim b(0 To n - 1)
    Over NCryptExportKey(hK, 0, StrPtr("RSAPUBLICBLOB"), 0, VarPtr(b(0)), n, n, 0), "ExportKey"
    If n <> 24 + 3 + 384 Then Err.Raise vbObjectError + 2903, "mod_29_Sifrovanie", "nečakaný tvar verejného kľúča, " & n & " B"
    If b(24) <> 1 Or b(25) <> 0 Or b(26) <> 1 Then Err.Raise vbObjectError + 2903, "mod_29_Sifrovanie", "exponent nie je 65537"
    sifMove VarPtr(m(0)), VarPtr(b(27)), 384
    z = ZHex(SPKI_ZAC): k = ZHex(SPKI_KON)
    t = Spoj(z, m)
    VerejnySpki = Spoj(t, k)
End Function

Private Function ImportSpki(ByRef s() As Byte) As LongPtr
    Dim b() As Byte, hAlg As LongPtr, hK As LongPtr, l As Long, h As String
    ReDim b(0 To 410)
    h = NaHex(s)
    If UBound(s) <> 421 Or Left$(h, 66) <> SPKI_ZAC Or Right$(h, 10) <> SPKI_KON Then Err.Raise vbObjectError + 2904, "mod_29_Sifrovanie", "kľúč nie je RSA 3072 s exponentom 65537"
    l = &H31415352: sifMove VarPtr(b(0)), VarPtr(l), 4      ' RSA1
    l = 3072: sifMove VarPtr(b(4)), VarPtr(l), 4
    l = 3: sifMove VarPtr(b(8)), VarPtr(l), 4
    l = 384: sifMove VarPtr(b(12)), VarPtr(l), 4
    b(24) = 1: b(26) = 1
    sifMove VarPtr(b(27)), VarPtr(s(33)), 384
    Over BCryptOpenAlgorithmProvider(hAlg, StrPtr("RSA"), 0, 0), "RSA"
    Over BCryptImportKeyPair(hAlg, 0, StrPtr("RSAPUBLICBLOB"), hK, VarPtr(b(0)), 411, 0), "ImportKeyPair"
    ImportSpki = hK                             ' poskytovateľ ostáva otvorený, kým žije kľúč
End Function

Private Function Podpis(ByVal hK As LongPtr, ByRef h() As Byte) As Byte()
    Dim p As TPss, s() As Byte, n As Long, strA As String
    ReDim s(0 To 383)
    strA = "SHA256": p.pAlg = StrPtr(strA): p.cbSol = 32
    Over NCryptSignHash(hK, VarPtr(p), VarPtr(h(0)), 32, VarPtr(s(0)), 384, n, VYPLN_PSS), "SignHash"
    Podpis = s
End Function

Private Function PodpisSedi(ByRef spki() As Byte, ByRef h() As Byte, ByRef s() As Byte) As Boolean
    Dim p As TPss, strA As String, hK As LongPtr
    strA = "SHA256": p.pAlg = StrPtr(strA): p.cbSol = 32
    hK = ImportSpki(spki)
    PodpisSedi = (BCryptVerifySignature(hK, VarPtr(p), VarPtr(h(0)), 32, VarPtr(s(0)), UBound(s) + 1, VYPLN_PSS) = 0)
    Call BCryptDestroyKey(hK)
End Function

Private Sub DajPtr(ByRef a() As Long, ByVal lOfs As Long, ByVal p As LongPtr)
    sifMove VarPtr(a(0)) + lOfs, VarPtr(p), LenB(p)
End Sub

' bSifruj: vstup = otvorený text, výsledok = šifra a značka. Inak naopak; pri nesprávnej značke chyba.
Private Function Gcm(ByVal bSifruj As Boolean, ByRef kluc() As Byte, ByRef nonce() As Byte, ByRef aad() As Byte, ByRef vst() As Byte) As Byte()
    Dim hAlg As LongPtr, hK As LongPtr, i() As Long, zn() As Byte, o() As Byte, strR As String, n As Long, c As Long, s As Long
    ReDim i(0 To 21): ReDim zn(0 To 15)
    strR = "ChainingModeGCM"
    Over BCryptOpenAlgorithmProvider(hAlg, StrPtr("AES"), 0, 0), "AES"
    Over BCryptSetProperty(hAlg, StrPtr("ChainingMode"), StrPtr(strR), 2 * (Len(strR) + 1), 0), "GCM"
    Over BCryptGenerateSymmetricKey(hAlg, hK, 0, 0, VarPtr(kluc(0)), 32, 0), "kľúč AES"
    c = UBound(vst) + 1
    If Not bSifruj Then
        c = c - 16
        sifMove VarPtr(zn(0)), VarPtr(vst(c)), 16
    End If
    ' BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO, verzia 1
    i(1) = 1
#If Win64 Then
    i(0) = 88
    DajPtr i, 8, VarPtr(nonce(0)): i(4) = 12
    DajPtr i, 24, VarPtr(aad(0)): i(8) = UBound(aad) + 1
    DajPtr i, 40, VarPtr(zn(0)): i(12) = 16
#Else
    i(0) = 64
    DajPtr i, 8, VarPtr(nonce(0)): i(3) = 12
    DajPtr i, 16, VarPtr(aad(0)): i(5) = UBound(aad) + 1
    DajPtr i, 24, VarPtr(zn(0)): i(7) = 16
#End If
    If bSifruj Then
        ReDim o(0 To c + 15)
        Over BCryptEncrypt(hK, VarPtr(vst(0)), c, VarPtr(i(0)), 0, 0, VarPtr(o(0)), c, n, 0), "Encrypt"
        sifMove VarPtr(o(c)), VarPtr(zn(0)), 16
    Else
        ReDim o(0 To c - 1)
        s = BCryptDecrypt(hK, VarPtr(vst(0)), c, VarPtr(i(0)), 0, 0, VarPtr(o(0)), c, n, 0)
    End If
    Call BCryptDestroyKey(hK)
    Call BCryptCloseAlgorithmProvider(hAlg, 0)
    Over s, "Decrypt"
    Gcm = o
End Function

'===============================================================================
' Evidencia a kľúče
'===============================================================================
Public Sub ZabezpecTabulky(ByRef db As DAO.Database)
    If Not mod_00_Common.TabulkaExistujeDB(db, "DavkyKlucServera") Then
        db.Execute "CREATE TABLE DavkyKlucServera (ID AUTOINCREMENT PRIMARY KEY, Organizacia TEXT(36), Instancia TEXT(12), PodpisKluc LONGTEXT, SifraKluc LONGTEXT, Odtlacok TEXT(19), " & _
                   "PridanyKedy DATETIME, PridalKto TEXT(50), Platny YESNO)", dbFailOnError
    End If
    If Not mod_00_Common.TabulkaExistujeDB(db, "DavkyKluceHR") Then
        db.Execute "CREATE TABLE DavkyKluceHR (ID AUTOINCREMENT PRIMARY KEY, Uzivatel TEXT(50), Pocitac TEXT(50), Odtlacok TEXT(19), VytvorenyKedy DATETIME)", dbFailOnError
    End If
End Sub

Private Function Org() As String
    Org = LCase$(Trim$(mod_00_Common.GetNastavenie("TerminalOrganizationId", "")))
End Function

Private Function Inst() As String
    Inst = mod_00_Common.GetNastavenie("DavkyInstancia", "")
End Function

Private Function Pocitac() As String
    Pocitac = Left$(Trim$(Environ$("COMPUTERNAME")), 50)
End Function

Private Function MenoKluca(ByVal strDruh As String) As String
    MenoKluca = "DOCHS-HR-" & strDruh & "-" & Org() & "-" & Inst()
End Function

Private Sub Uloz(ByVal strKluc As String, ByVal strHodnota As String, ByVal strPopis As String)
    Call mod_00_Common.SetNastavenie(strKluc, strHodnota, strPopis)
    If mod_00_Common.GetNastavenie(strKluc, "") <> strHodnota Then Err.Raise vbObjectError + 2906, "mod_29_Sifrovanie", "Nastavenie " & strKluc & " sa nepodarilo uložiť."
End Sub

Public Function JeZapnute() As Boolean
    JeZapnute = (mod_00_Common.GetNastavenie("DavkySifrovanie", "") = "A")
End Function

' Platný kľúč aplikácie pre túto organizáciu a inštanciu; False = nie je
Private Function KlucServera(ByRef strPodpis As String, ByRef strSifra As String, ByRef strOdtl As String) As Boolean
    Dim db As DAO.Database, rs As DAO.Recordset
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    Set rs = db.OpenRecordset("SELECT * FROM DavkyKlucServera WHERE Platny = True AND Organizacia = " & mod_00_Common.SqlText(Org()) & " AND Instancia = " & mod_00_Common.SqlText(Inst()) & " ORDER BY ID DESC;", dbOpenSnapshot)
    If Not rs.EOF Then
        strPodpis = CStr(rs!PodpisKluc): strSifra = CStr(rs!SifraKluc): strOdtl = CStr(rs!Odtlacok)
        KlucServera = True
    End If
    rs.Close
End Function

' Overí súbor s kľúčom aplikácie. "" = v poriadku, strH = hlavička, strOdtl = odtlačok
Private Function CitajKlucServera(ByVal strCesta As String, ByRef strH As String, ByRef strOdtl As String) As String
    Dim r() As Byte, lN As Long, p() As Byte, lT As Long, h() As Byte, s() As Byte, e() As Byte
    On Error GoTo Chyba
    CitajKlucServera = "Toto nie je súbor s kľúčom aplikácie (.dochsk)."
    lN = FileLen(strCesta)
    If lN < 600 Or lN > MAX_HLAVICKA Then Exit Function
    lN = mod_19_TerminalImport.CitajBajty(strCesta, r)
    Rozdel r, lN, strH, p, lT
    CitajKlucServera = ChybaKluca(strH)
    If Len(CitajKlucServera) > 0 Then Exit Function
    If lT <> lN Then CitajKlucServera = POSKODENY: Exit Function
    s = ZB64(Pole(strH, "sign_key")): e = ZB64(Pole(strH, "enc_key"))
    h = Sha(VarPtr(r(0)), Len(strH), 0, 0)
    If Not PodpisSedi(s, h, p) Then CitajKlucServera = POSKODENY: Exit Function
    Call BCryptDestroyKey(ImportSpki(e))
    If Pole(strH, "side") <> "SRV" Then CitajKlucServera = "Toto je kľúč z HR, nie kľúč aplikácie. Stiahnite ho v aplikácii (Správa, Prenos s HR, Šifrovanie).": Exit Function
    If Len(Org()) > 0 And Org() <> Pole(strH, "organization_id") Then CitajKlucServera = "Kľúč patrí inej organizácii. Nič sa nezmenilo.": Exit Function
    If Len(Inst()) > 0 And Inst() <> Pole(strH, "stream") Then CitajKlucServera = "Kľúč patrí inej databáze HR (" & Pole(strH, "stream") & "). Nič sa nezmenilo.": Exit Function
    strOdtl = Odtlacok(Pole(strH, "organization_id"), "SRV", Pole(strH, "stream"), Pole(strH, "sign_key"), Pole(strH, "enc_key"))
    Exit Function
Chyba:
    CitajKlucServera = Err.Description
End Function

Public Function NacitajKlucServera(ByVal strCesta As String, ByRef strOdtl As String) As String
    Dim strH As String
    NacitajKlucServera = CitajKlucServera(strCesta, strH, strOdtl)
End Function

' Uloží kľúč aplikácie, ktorého odtlačok človek porovnal (strPotvrdeny). Doterajší prestane platiť. "" = v poriadku
Public Function UlozKlucServera(ByVal strCesta As String, ByVal strPotvrdeny As String) As String
    Dim db As DAO.Database, rs As DAO.Recordset, strH As String, strOdtl As String, strO As String, strI As String
    On Error GoTo Chyba
    UlozKlucServera = CitajKlucServera(strCesta, strH, strOdtl)
    If Len(UlozKlucServera) > 0 Then Exit Function
    If strOdtl <> strPotvrdeny Then UlozKlucServera = "Súbor s kľúčom sa medzitým zmenil. Začnite znova.": Exit Function
    strO = Pole(strH, "organization_id"): strI = Pole(strH, "stream")
    If Len(Org()) = 0 Then Call Uloz("TerminalOrganizationId", strO, "Organizácia terminála, z ktorej sa importuje")
    If Len(Inst()) = 0 Then Call Uloz("DavkyInstancia", strI, "Prenos dávkami: označenie tejto databázy HR na serveri")
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    Set rs = db.OpenRecordset("DavkyKlucServera", dbOpenDynaset, dbAppendOnly)
    rs.AddNew
    rs!Organizacia = strO: rs!Instancia = strI
    rs!PodpisKluc = Pole(strH, "sign_key"): rs!SifraKluc = Pole(strH, "enc_key")
    rs!Odtlacok = strOdtl: rs!PridanyKedy = Now: rs!PridalKto = mod_00_Common.Uzivatel(): rs!Platny = True
    rs.Update
    rs.Close
    db.Execute "UPDATE DavkyKlucServera SET Platny = False WHERE ID < " & CLng(DMax("ID", "DavkyKlucServera")), dbFailOnError
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.UlozKlucServera", "INFO", "Kľúč aplikácie " & strOdtl & ", odtlačok porovnal " & mod_00_Common.Uzivatel())
    Exit Function
Chyba:
    UlozKlucServera = "Kľúč sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.UlozKlucServera", "ERROR", Err.Description)
End Function

' Verejné časti a odtlačok kľúčov prihláseného človeka; False = kľúče (alebo jeden z nich) vo Windows nie sú
Private Function MojeVerejne(ByRef strPodpis As String, ByRef strSifra As String, ByRef strOdtl As String) As Boolean
    Dim hS As LongPtr, hE As LongPtr, s() As Byte, e() As Byte
    If Len(Org()) = 0 Or Len(Inst()) = 0 Then Exit Function
    hS = OtvorKluc(MenoKluca("PODPIS"))
    hE = OtvorKluc(MenoKluca("SIFRA"))
    If hS <> 0 And hE <> 0 Then
        s = VerejnySpki(hS): e = VerejnySpki(hE)
        strPodpis = NaB64(s): strSifra = NaB64(e)
        strOdtl = Odtlacok(Org(), "HR", Inst(), strPodpis, strSifra)
        MojeVerejne = True
    End If
    If hS <> 0 Then Call NCryptFreeObject(hS)
    If hE <> 0 Then Call NCryptFreeObject(hE)
End Function

Public Function StavMojhoKluca(ByRef strInfo As String) As String
    Dim db As DAO.Database, rs As DAO.Recordset, strP As String, strS As String
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    If MojeVerejne(strP, strS, strInfo) Then StavMojhoKluca = "MAM": Exit Function
    StavMojhoKluca = "NEMAM": strInfo = ""
    Set rs = db.OpenRecordset("SELECT TOP 1 * FROM DavkyKluceHR WHERE Uzivatel = " & mod_00_Common.SqlText(mod_00_Common.Uzivatel()) & " ORDER BY ID DESC;", dbOpenSnapshot)
    If Not rs.EOF Then
        StavMojhoKluca = "CHYBA_KLUC"
        strInfo = CStr(rs!Odtlacok) & " (počítač " & CStr(Nz(rs!Pocitac, "?")) & ", " & Format$(CDate(rs!VytvorenyKedy), "dd\.mm\.yyyy") & ")"
    End If
    rs.Close
End Function

' Vytvorí nové kľúče prihláseného človeka; doterajšie zmaže. Volajúci sa najprv opýta. "" = v poriadku
Public Function VytvorMojKluc() As String
    Dim db As DAO.Database, rs As DAO.Recordset, h As LongPtr, strP As String, strS As String, strO As String
    On Error GoTo Chyba
    If Len(Org()) = 0 Or Len(Inst()) = 0 Then VytvorMojKluc = "Najprv načítajte kľúč aplikácie.": Exit Function
    Set db = CurrentDb
    Call ZabezpecTabulky(db)
    Call ZmazKluc(MenoKluca("PODPIS"))
    Call ZmazKluc(MenoKluca("SIFRA"))
    h = VytvorKluc(MenoKluca("PODPIS"), 2): Call NCryptFreeObject(h)
    h = VytvorKluc(MenoKluca("SIFRA"), 1): Call NCryptFreeObject(h)
    If Not MojeVerejne(strP, strS, strO) Then VytvorMojKluc = "Windows kľúče nevytvoril.": Exit Function
    Set rs = db.OpenRecordset("DavkyKluceHR", dbOpenDynaset, dbAppendOnly)
    rs.AddNew
    rs!Uzivatel = mod_00_Common.Uzivatel(): rs!Pocitac = Pocitac(): rs!Odtlacok = strO: rs!VytvorenyKedy = Now
    rs.Update
    rs.Close
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.VytvorMojKluc", "INFO", "Nový kľúč HR " & strO & ", " & mod_00_Common.Uzivatel())
    Exit Function
Chyba:
    VytvorMojKluc = "Kľúč sa nepodarilo vytvoriť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.VytvorMojKluc", "ERROR", Err.Description)
End Function

' Súbor s verejnou časťou pre aplikáciu; "" = nevznikol (dôvod v SpravaSifry)
Public Function UlozMojKluc(ByVal strPriecinok As String) As String
    Dim strP As String, strS As String, strO As String, strH As String, b() As Byte, h() As Byte, p() As Byte, k() As Byte, hS As LongPtr, strC As String
    On Error GoTo Chyba
    mSprava = ""
    If Not MojeVerejne(strP, strS, strO) Then mSprava = "Na tomto počítači nemáte kľúč.": Exit Function
    strH = MAGIC_KLUC & vbLf & "organization_id=" & Org() & vbLf & "side=HR" & vbLf & "stream=" & Inst() & vbLf & "created_at=" & mod_28_Davky.TerazUtc() & vbLf & _
           "sign_key=" & strP & vbLf & "enc_key=" & strS & vbLf
    b = VBajty(strH)
    h = Sha(VarPtr(b(0)), UBound(b) + 1, 0, 0)
    hS = OtvorKluc(MenoKluca("PODPIS"))
    p = Podpis(hS, h)
    Call NCryptFreeObject(hS)
    k = VBajty("signature=" & NaB64(p) & vbLf)
    b = Spoj(b, k)
    strC = strPriecinok & "hr_" & Inst() & "_" & Left$(strO, 4) & ".dochsk"
    Call UlozBajty(strC, b)
    mSprava = strO
    UlozMojKluc = strC
    Exit Function
Chyba:
    mSprava = "Súbor s kľúčom sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.UlozMojKluc", "ERROR", Err.Description)
End Function

' "" = v poriadku
Public Function Prepni(ByVal bZapnut As Boolean) As String
    Dim strP As String, strS As String, strO As String
    On Error GoTo Chyba
    If bZapnut Then
        If mod_00_Common.GetNastavenie("DavkyZapnute", "") <> "A" Then Prepni = "Najprv prijmite prvú dávku z aplikácie, tým sa prenos dávkami zapne.": Exit Function
        If Not KlucServera(strP, strS, strO) Then Prepni = "Najprv načítajte kľúč aplikácie.": Exit Function
        If Not MojeVerejne(strP, strS, strO) Then Prepni = "Najprv vytvorte svoj kľúč.": Exit Function
    End If
    Call Uloz("DavkySifrovanie", IIf(bZapnut, "A", "N"), "Prenos dávkami: A = len šifrované dávky")
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.Prepni", "INFO", "Šifrovanie dávok " & IIf(bZapnut, "zapnuté", "vypnuté") & ", " & mod_00_Common.Uzivatel())
    Exit Function
Chyba:
    Prepni = "Zmena sa nepodarila: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.Prepni", "ERROR", Err.Description)
End Function

Public Function Prehlad() As String
    Dim strP As String, strS As String, strO As String, s As String
    On Error GoTo Chyba
    s = "Šifrovanie dávok je " & IIf(JeZapnute(), "ZAPNUTÉ.", "vypnuté.") & vbCrLf & "Kľúč aplikácie: "
    If KlucServera(strP, strS, strO) Then s = s & strO Else s = s & "nie je načítaný"
    s = s & vbCrLf & "Váš kľúč: "
    Select Case StavMojhoKluca(strO)
        Case "MAM": s = s & strO
        Case "NEMAM": s = s & "zatiaľ nemáte"
        Case Else: s = s & "CHÝBA na tomto počítači. Naposledy ste mali " & strO
    End Select
    Prehlad = s & vbCrLf
    Exit Function
Chyba:
    Prehlad = "Stav šifrovania sa nedá zistiť: " & Err.Description & vbCrLf
End Function

'===============================================================================
' Obal
'===============================================================================
Public Function JeObal(ByRef b() As Byte, ByVal lN As Long) As Boolean
    Dim i As Long, s As String
    If lN < 12 Then Exit Function
    s = "#DOCHS-OBAL;"
    For i = 1 To 12
        If b(i - 1) <> Asc(Mid$(s, i, 1)) Then Exit Function
    Next i
    JeObal = True
End Function

' True = posledný obal je poškodený alebo zmenený, takže sa neotvorí ani neskôr (na rozdiel od chýbajúceho alebo iného kľúča)
Public Function ObalJeVadny() As Boolean
    ObalJeVadny = mVadny
End Function

' True = posledný obal je v poriadku, ale zašifrovaný pre iný kľúč HR
Public Function ObalPreInyKluc() As Boolean
    ObalPreInyKluc = mInyKluc
End Function

' Overí a otvorí obal zo servera. True: v b je dávka .dochs a v lN jej dĺžka. False: dôvod v strChyba, b sa nesmie použiť.
Public Function OtvorObal(ByRef b() As Byte, ByRef lN As Long, ByRef strChyba As String) As Boolean
    Dim strH As String, podp() As Byte, lT As Long, strP As String, strS As String, strO As String, h() As Byte, s() As Byte, hE As LongPtr, e() As Byte
    Dim q As Long, strMoj As String, ck() As Byte, kl() As Byte, cek() As Byte, nonce() As Byte, telo() As Byte, aad() As Byte, ox As TOaep, strA As String, n As Long, st As Long
    On Error GoTo Chyba
    mVadny = True: mInyKluc = False
    Rozdel b, lN, strH, podp, lT
    strChyba = ChybaObalu(strH)
    If Len(strChyba) > 0 Then mVadny = (strChyba = POSKODENY): Exit Function
    If lN - lT <> CLng(Pole(strH, "size")) + 16 Then strChyba = POSKODENY: Exit Function
    mVadny = False
    If Pole(strH, "direction") <> "SRV_HR" Then strChyba = "Toto je dávka z HR Accessu pre aplikáciu. Nahrajte ju v aplikácii (Správa, Prenos s HR).": Exit Function
    If Not KlucServera(strP, strS, strO) Then strChyba = "Dávka je zašifrovaná, ale kľúč aplikácie tu nie je načítaný (Prenos dávkami, 6 = šifrovanie).": Exit Function
    If Pole(strH, "organization_id") <> Org() Or Pole(strH, "stream") <> Inst() Then strChyba = "Dávka patrí inej organizácii alebo inej databáze HR. Nič sa nepoužilo.": Exit Function
    If Pole(strH, "signer") <> IdKluca(strP) Then
        strChyba = "Dávku podpísal iný kľúč, než je tu načítaný. Ak má aplikácia nový kľúč, načítajte ho a porovnajte odtlačok so správcom. Inak súbor nepoužívajte.": Exit Function
    End If
    h = Sha(VarPtr(b(0)), Len(strH), VarPtr(b(lT)), lN - lT)
    s = ZB64(strP)
    If Not PodpisSedi(s, h, podp) Then mVadny = True: strChyba = "Podpis dávky nesedí. Súbor sa cestou poškodil alebo ho niekto zmenil. Nič sa nepoužilo.": Exit Function

    hE = OtvorKluc(MenoKluca("SIFRA"))
    If hE = 0 Then strChyba = "Na tomto počítači nemáte svoj kľúč, dávka sa nedá otvoriť (Prenos dávkami, 6 = šifrovanie).": Exit Function
    e = VerejnySpki(hE)
    h = Sha(VarPtr(e(0)), UBound(e) + 1, 0, 0)
    strMoj = vbLf & "recipient=" & NaHex(h) & ";"
    q = InStr(1, strH, strMoj, vbBinaryCompare)
    If q = 0 Then
        Call NCryptFreeObject(hE)
        mInyKluc = True
        strChyba = "Dávka nie je zašifrovaná pre váš kľúč. Správca ho má v aplikácii pridať a dávku stiahnuť znova.": Exit Function
    End If
    ck = ZB64(Mid$(strH, q + Len(strMoj), 512))
    ReDim kl(0 To 383): ReDim cek(0 To 31)
    strA = "SHA256": ox.pAlg = StrPtr(strA)
    st = NCryptDecrypt(hE, VarPtr(ck(0)), 384, VarPtr(ox), VarPtr(kl(0)), 384, n, VYPLN_OAEP)
    Call NCryptFreeObject(hE)
    If st <> 0 Or n <> 32 Then mVadny = True: strChyba = POSKODENY: Exit Function
    sifMove VarPtr(cek(0)), VarPtr(kl(0)), 32
    ReDim telo(0 To lN - lT - 1)
    sifMove VarPtr(telo(0)), VarPtr(b(lT)), lN - lT
    aad = VBajty(strH): nonce = ZHex(Pole(strH, "nonce"))
    b = Gcm(False, cek, nonce, aad, telo)
    lN = UBound(b) + 1
    OtvorObal = True
    Exit Function
Chyba:
    strChyba = "Dávku sa nepodarilo otvoriť. " & Err.Description
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.OtvorObal", "ERROR", Err.Description)
End Function

' Hlavička dávky vnútri musí patriť k obalu, ktorý bol overený
Public Function PatriKObalu(ByVal strHlavaDavky As String) As Boolean
    PatriKObalu = (mod_28_Davky.PoleHlavicky(strHlavaDavky, "organization_id") = Org() And mod_28_Davky.PoleHlavicky(strHlavaDavky, "stream") = Inst() And _
                   mod_28_Davky.PoleHlavicky(strHlavaDavky, "direction") = "SRV_HR")
End Function

' Zašifruje a podpíše hotový súbor .dochs pre aplikáciu. Vráti cestu k prenos_*.dochsx, "" = chyba v strChyba
' Náhodné bajty zo systému Windows (Rnd sa dá zo známych hodnôt dopočítať)
Public Sub NahodneBajty(ByRef b() As Byte)
    Over BCryptGenRandom(0, VarPtr(b(LBound(b))), UBound(b) - LBound(b) + 1, 2), "GenRandom"
End Sub

Public Function ZabalSubor(ByVal strCesta As String, ByVal strPriecinok As String, ByRef strChyba As String) As String
    Dim o() As Byte, lN As Long, strP As String, strS As String, strO As String, strH As String, strId As String, cek() As Byte, nonce() As Byte, ck() As Byte, sE() As Byte, sS() As Byte
    Dim hK As LongPtr, hS As LongPtr, ox As TOaep, strA As String, n As Long, st As Long, aad() As Byte, telo() As Byte, h() As Byte, p() As Byte, k() As Byte, v() As Byte, z() As Byte, strC As String
    On Error GoTo Chyba
    strChyba = ""
    If Not KlucServera(strP, strS, strO) Then strChyba = "Kľúč aplikácie nie je načítaný (Prenos dávkami, 6 = šifrovanie).": Exit Function
    hS = OtvorKluc(MenoKluca("PODPIS"))
    If hS = 0 Then strChyba = "Na tomto počítači nemáte svoj kľúč, dávka sa nedá podpísať (Prenos dávkami, 6 = šifrovanie).": Exit Function
    lN = mod_19_TerminalImport.CitajBajty(strCesta, o)
    ReDim cek(0 To 31): ReDim nonce(0 To 11): ReDim ck(0 To 383)
    Over BCryptGenRandom(0, VarPtr(cek(0)), 32, 2), "GenRandom"
    Over BCryptGenRandom(0, VarPtr(nonce(0)), 12, 2), "GenRandom"
    sE = ZB64(strS)
    hK = ImportSpki(sE)
    strA = "SHA256": ox.pAlg = StrPtr(strA)
    st = BCryptEncrypt(hK, VarPtr(cek(0)), 32, VarPtr(ox), 0, 0, VarPtr(ck(0)), 384, n, VYPLN_OAEP)
    Call BCryptDestroyKey(hK)
    Over st, "OAEP"
    sS = VerejnySpki(hS)
    h = Sha(VarPtr(sS(0)), UBound(sS) + 1, 0, 0)
    strId = mod_28_Davky.NovyUuid()
    strH = MAGIC_OBAL & vbLf & "envelope_id=" & strId & vbLf & "organization_id=" & Org() & vbLf & "stream=" & Inst() & vbLf & "direction=HR_SRV" & vbLf & "signer=" & NaHex(h) & vbLf & _
           "recipient=" & IdKluca(strS) & ";" & NaB64(ck) & vbLf & "nonce=" & NaHex(nonce) & vbLf & "size=" & lN & vbLf
    If Len(ChybaObalu(strH)) > 0 Then Err.Raise vbObjectError + 2907, "mod_29_Sifrovanie", "hlavička obalu nie je platná"
    aad = VBajty(strH)
    telo = Gcm(True, cek, nonce, aad, o)
    h = Sha(VarPtr(aad(0)), UBound(aad) + 1, VarPtr(telo(0)), UBound(telo) + 1)
    p = Podpis(hS, h)
    Call NCryptFreeObject(hS): hS = 0
    If Not PodpisSedi(sS, h, p) Then Err.Raise vbObjectError + 2907, "mod_29_Sifrovanie", "vlastný podpis nesedí"
    k = VBajty("signature=" & NaB64(p) & vbLf)
    v = Spoj(aad, k)
    v = Spoj(v, telo)
    strC = strPriecinok & "prenos_" & Left$(strId, 8) & ".dochsx"
    Call UlozBajty(strC, v)
    ' kontrola zapísaného súboru
    n = mod_19_TerminalImport.CitajBajty(strC, z)
    h = Sha(VarPtr(v(0)), UBound(v) + 1, 0, 0)
    p = Sha(VarPtr(z(0)), n, 0, 0)
    If NaHex(h) <> NaHex(p) Then Err.Raise vbObjectError + 2907, "mod_29_Sifrovanie", "zapísaný súbor nie je celý, skúste iný priečinok"
    ZabalSubor = strC
    Exit Function
Chyba:
    strChyba = "Dávku sa nepodarilo zašifrovať: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_29_Sifrovanie.ZabalSubor", "ERROR", Err.Description)
    On Error Resume Next
    If hS <> 0 Then Call NCryptFreeObject(hS)
    If Len(strC) > 0 Then Kill strC
End Function
