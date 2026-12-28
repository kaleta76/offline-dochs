Attribute VB_Name = "mod_23_Sviatky"
'@Verzia 1.0.0
Option Compare Database
Option Explicit

'===============================================================================
' MODUL: mod_23_Sviatky
' POPIS: Sviatky po rokoch. Každý deň v tabuľke Sviatky má dve oddelené vlastnosti:
'          - voľný deň (VolnyDen): deň pracovného pokoja, denný fond je 0 a typ dňa začína písmenom S,
'          - príplatok (PriplatokSviatok): za nariadenú prácu v ten deň patrí príplatok za sviatok.
'        Hodnoty stĺpcov: prázdne = podľa zákona pre daný rok (VynimkyZakona), 0 = nie, 1 = áno (rozhodnutie HR).
'        Riadok s vyplneným Rok platí len pre ten rok a má prednosť pred riadkom bez roka (každý rok).
'        HR upravuje vždy jeden rok; jej úpravy neprepíše doplnenie predvolenej konfigurácie ani import z DBF.
'        Jediné miesto, ktoré rozhoduje o sviatkoch: používa ho výpočet (mod_08) aj export pre terminál (mod_12, mod_20).
' ZOZNAM PROCEDÚR A FUNKCIÍ:
' ------------------------------------------------------------------------------
' - ZakonVolny / ZakonPriplatok(rok, mesiac, den) : Vlastnosti dňa podľa zákona č. 241/1993 Z. z.
' - NacitajSviatky(db, rok, mesiac)               : Slovník mesiac*100+den -> pole (SV_NAZOV, SV_VOLNY, SV_PRIPLATOK ...).
' - UlozSviatokRoka(...)                          : Úprava HR pre jeden rok; vráti chybovú správu, prázdna = OK.
' - ZrusUpravuRoka(...)                           : Vráti deň na hodnoty podľa zákona; deň pridaný HR zmaže.
' - PrenesUpravy(db, tabulkaZdroja)               : Prenesie úpravy HR z inej databázy (import modelu).
' - ZachovajUzavreteMesiace()                     : Dni, ktoré boli v uzavretom mesiaci voľné, ostanú voľné.
'===============================================================================

' indexy poľa, ktoré vracia NacitajSviatky
Public Const SV_NAZOV As Long = 0
Public Const SV_VOLNY As Long = 1
Public Const SV_PRIPLATOK As Long = 2
Public Const SV_UPRAVENE As Long = 3      ' True = aspoň jednu vlastnosť určila HR
Public Const SV_PORADIE As Long = 4       ' prednosť riadka, z ktorého hodnoty sú

Private Const TBL_SV As String = "Sviatky"

'-------------------------------------------------------------------------------
' Dni zo zákona č. 241/1993 Z. z., ktoré nie sú voľné alebo nemajú príplatok: Den|Mesiac|RokOd|RokDo|Volny|Priplatok.
'   § 4b: 8. 5. a 15. 9. nie sú v roku 2026 dňami pracovného pokoja (sviatkami ostávajú, preto príplatok patrí).
'   § 2 ods. 3: 1. 9. (od 2024), 28. 10. a 17. 11. (od 1. 11. 2025) nie sú dňom pracovného pokoja ani sviatkom podľa Zákonníka práce.
' Ostatné dni v tabuľke Sviatky sú voľné a s príplatkom. Pri zmene zákona sa dopĺňa tu; dovtedy ju HR zadá v okne Sviatky.
'-------------------------------------------------------------------------------
Private Function VynimkyZakona() As Variant
    VynimkyZakona = Array( _
        "8|5|2026|2026|0|1", _
        "15|9|2026|2026|0|1", _
        "1|9|2024|9999|0|0", _
        "28|10|0|9999|0|0", _
        "17|11|2025|9999|0|0")
End Function

Private Function VlastnostZakona(ByVal lRok As Long, ByVal lMes As Long, ByVal lDen As Long, ByVal lStlpec As Long) As Boolean
    Dim v As Variant, a() As String
    VlastnostZakona = True
    For Each v In VynimkyZakona()
        a = Split(CStr(v), "|")
        If CLng(a(0)) = lDen And CLng(a(1)) = lMes And lRok >= CLng(a(2)) And lRok <= CLng(a(3)) Then
            VlastnostZakona = (a(lStlpec) = "1")
            Exit Function
        End If
    Next v
End Function

Public Function ZakonVolny(ByVal lRok As Long, ByVal lMes As Long, ByVal lDen As Long) As Boolean
    ZakonVolny = VlastnostZakona(lRok, lMes, lDen, 4)
End Function

Public Function ZakonPriplatok(ByVal lRok As Long, ByVal lMes As Long, ByVal lDen As Long) As Boolean
    ZakonPriplatok = VlastnostZakona(lRok, lMes, lDen, 5)
End Function

Private Function PlatnyDatum(ByVal lRok As Long, ByVal lMes As Long, ByVal lDen As Long) As Boolean
    If lRok < 1990 Or lRok > 2100 Or lMes < 1 Or lMes > 12 Or lDen < 1 Or lDen > 31 Then Exit Function
    PlatnyDatum = (Day(DateSerial(lRok, lMes, lDen)) = lDen)
End Function

'-------------------------------------------------------------------------------
' Sviatky jedného roka (lMes = 0) alebo mesiaca. Vracia aj dni, ktoré voľné nie sú: volajúci sa rozhoduje podľa SV_VOLNY.
' Zámerne bez obsluhy chyby: pri nečitateľnej tabuľke sa výpočet nesmie tváriť, že sviatky nie sú.
'-------------------------------------------------------------------------------
Public Function NacitajSviatky(ByRef db As DAO.Database, ByVal lRok As Long, Optional ByVal lMes As Long = 0) As Object
    Dim dic As Object, rs As DAO.Recordset, bRok As Boolean, bVlast As Boolean, strKde As String
    Dim lKluc As Long, lPor As Long, m As Long, d As Long, vV As Variant, vP As Variant, bV As Boolean, bP As Boolean, bPouzi As Boolean
    Set dic = CreateObject("Scripting.Dictionary")
    Set NacitajSviatky = dic
    If Not mod_00_Common.TabulkaExistujeDB(db, TBL_SV) Then Exit Function
    bRok = mod_00_Common.PoleExistujeDB(db, TBL_SV, "Rok")
    bVlast = mod_00_Common.PoleExistujeDB(db, TBL_SV, "VolnyDen") And mod_00_Common.PoleExistujeDB(db, TBL_SV, "PriplatokSviatok")
    If bRok Then strKde = " WHERE (Rok IS NULL OR Rok = " & lRok & ")"
    If lMes > 0 Then strKde = strKde & IIf(Len(strKde) > 0, " AND ", " WHERE ") & "Mesiac = " & lMes
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_SV & strKde & " ORDER BY Mesiac, Den, ID;", dbOpenSnapshot)
    Do While Not rs.EOF
        m = CLng(Nz(rs!Mesiac, 0))
        d = CLng(Nz(rs!Den, 0))
        If PlatnyDatum(lRok, m, d) Then
            vV = Null: vP = Null
            If bVlast Then
                vV = rs!VolnyDen
                vP = rs!PriplatokSviatok
            End If
            lPor = 1
            If bRok Then
                If Not IsNull(rs!Rok) Then lPor = 3
            End If
            If Not (IsNull(vV) And IsNull(vP)) Then lPor = lPor + 1
            lKluc = m * 100 + d
            bPouzi = True
            If dic.Exists(lKluc) Then bPouzi = (lPor > CLng(dic(lKluc)(SV_PORADIE)))
            If bPouzi Then
                If IsNull(vV) Then bV = ZakonVolny(lRok, m, d) Else bV = (CLng(vV) <> 0)
                If IsNull(vP) Then bP = ZakonPriplatok(lRok, m, d) Else bP = (CLng(vP) <> 0)
                dic(lKluc) = Array(CStr(Nz(rs!Nazov, "")), bV, bP, Not (IsNull(vV) And IsNull(vP)), lPor)
            End If
        End If
        rs.MoveNext
    Loop
    rs.Close
End Function

'-------------------------------------------------------------------------------
' Zapíše riadok dňa platný pre jeden rok (vlastnosť Null = podľa zákona). Riadok pre každý rok sa nemení.
'-------------------------------------------------------------------------------
Private Sub ZapisRiadokRoka(ByRef db As DAO.Database, ByVal lRok As Long, ByVal lMes As Long, ByVal lDen As Long, ByVal strNazov As String, _
                            ByVal vVolny As Variant, ByVal vPriplatok As Variant)
    Dim rs As DAO.Recordset
    Set rs = db.OpenRecordset("SELECT * FROM " & TBL_SV & " WHERE Rok = " & lRok & " AND Mesiac = " & lMes & " AND Den = " & lDen & " ORDER BY ID;", dbOpenDynaset)
    If rs.EOF Then
        rs.AddNew
        rs!Rok = lRok
        rs!Mesiac = lMes
        rs!Den = lDen
    Else
        rs.Edit
    End If
    rs!Nazov = Left$(strNazov, 50)
    rs!VolnyDen = vVolny
    rs!PriplatokSviatok = vPriplatok
    rs.Update
    rs.Close
End Sub

Private Function ChybaMesiaca(ByVal lRok As Long, ByVal lMes As Long, ByVal lDen As Long) As String
    If Not PlatnyDatum(lRok, lMes, lDen) Then
        ChybaMesiaca = "Dátum " & lDen & ". " & lMes & ". " & lRok & " neexistuje."
        Exit Function
    End If
    Call mod_18_Uzavierka.ResetCache
    If mod_18_Uzavierka.PocetUzavretych(lRok, lMes) > 0 Then
        ChybaMesiaca = "Mesiac " & lMes & "/" & lRok & " má uzavretú dochádzku aspoň jedného zamestnanca, sviatok sa v ňom nedá zmeniť." & vbCrLf & _
                       "Ak je zmena nevyhnutná, najprv otvorte uzavreté mesiace (karta 6, Uzávierka mesiaca)."
    End If
End Function

Public Function UlozSviatokRoka(ByVal lRok As Long, ByVal lMes As Long, ByVal lDen As Long, ByVal strNazov As String, _
                                ByVal bVolny As Boolean, ByVal bPriplatok As Boolean) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, strE As String
    strE = ChybaMesiaca(lRok, lMes, lDen)
    If Len(strE) > 0 Then UlozSviatokRoka = strE: Exit Function
    strNazov = Trim$(strNazov)
    If Len(strNazov) = 0 Then UlozSviatokRoka = "Zadajte názov sviatku.": Exit Function
    If Len(strNazov) > 50 Then UlozSviatokRoka = "Názov môže mať najviac 50 znakov.": Exit Function
    Set db = CurrentDb
    Call mod_10_Konfiguracia.ZabezpecStlpceKonfiguracie(db)
    Call ZapisRiadokRoka(db, lRok, lMes, lDen, strNazov, IIf(bVolny, 1, 0), IIf(bPriplatok, 1, 0))
    Call mod_00_Common.ZapisLog("Sviatky", "INFO", "Úprava " & lDen & ". " & lMes & ". " & lRok & ": voľný deň " & IIf(bVolny, "áno", "nie") & _
                                ", príplatok " & IIf(bPriplatok, "áno", "nie") & " (" & mod_00_Common.Uzivatel() & ")")
    Exit Function
Chyba:
    UlozSviatokRoka = "Sviatok sa nepodarilo uložiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_23_Sviatky.UlozSviatokRoka", "ERROR", Err.Description)
End Function

'-------------------------------------------------------------------------------
' Zruší úpravu HR pre jeden rok. Ak deň existuje aj ako sviatok každého roka, riadok roka sa zmaže; Veľký piatok a Veľkonočný
' pondelok ostanú s hodnotami podľa zákona; iný deň pridala HR, preto sa zmaže celý.
'-------------------------------------------------------------------------------
Public Function ZrusUpravuRoka(ByVal lRok As Long, ByVal lMes As Long, ByVal lDen As Long) As String
    On Error GoTo Chyba
    Dim db As DAO.Database, strE As String, strKde As String, d As Date, dNedela As Date
    strE = ChybaMesiaca(lRok, lMes, lDen)
    If Len(strE) > 0 Then ZrusUpravuRoka = strE: Exit Function
    Set db = CurrentDb
    strKde = " WHERE Rok = " & lRok & " AND Mesiac = " & lMes & " AND Den = " & lDen
    If DCount("*", TBL_SV, Mid$(strKde, 8)) = 0 Then ZrusUpravuRoka = "Tento deň nemá pre rok " & lRok & " žiadnu úpravu.": Exit Function
    d = DateSerial(lRok, lMes, lDen)
    dNedela = mod_10_Konfiguracia.VelkaNoc(CInt(lRok))
    If d = dNedela - 2 Or d = dNedela + 1 Then
        db.Execute "UPDATE " & TBL_SV & " SET VolnyDen = Null, PriplatokSviatok = Null" & strKde & ";", dbFailOnError
    Else
        db.Execute "DELETE FROM " & TBL_SV & strKde & ";", dbFailOnError
    End If
    Call mod_00_Common.ZapisLog("Sviatky", "INFO", "Zrušená úprava " & lDen & ". " & lMes & ". " & lRok & " (" & mod_00_Common.Uzivatel() & ")")
    Exit Function
Chyba:
    ZrusUpravuRoka = "Úpravu sa nepodarilo zrušiť: " & Err.Description
    Call mod_00_Common.ZapisLog("mod_23_Sviatky.ZrusUpravuRoka", "ERROR", Err.Description)
End Function

'-------------------------------------------------------------------------------
' Prenesie úpravy HR (vyplnené vlastnosti) z prepojenej tabuľky inej databázy na zhodné riadky, ktoré tu HR ešte neupravila.
' Chýbajúce riadky dopĺňa samotný import modelu, tu ide o riadky, ktoré už existujú z predvolenej konfigurácie. Vráti ich počet.
'-------------------------------------------------------------------------------
Public Function PrenesUpravy(ByRef db As DAO.Database, ByVal strZdroj As String) As Long
    Dim rsZ As DAO.Recordset, rs As DAO.Recordset, n As Long
    If Not mod_00_Common.PoleExistujeDB(db, strZdroj, "VolnyDen") Or Not mod_00_Common.PoleExistujeDB(db, strZdroj, "PriplatokSviatok") Then Exit Function
    If Not mod_00_Common.PoleExistujeDB(db, TBL_SV, "VolnyDen") Then Exit Function
    Set rsZ = db.OpenRecordset("SELECT * FROM [" & strZdroj & "] WHERE VolnyDen IS NOT NULL OR PriplatokSviatok IS NOT NULL;", dbOpenSnapshot)
    Do While Not rsZ.EOF
        Set rs = db.OpenRecordset("SELECT * FROM " & TBL_SV & " WHERE Mesiac = " & CLng(Nz(rsZ!Mesiac, 0)) & " AND Den = " & CLng(Nz(rsZ!Den, 0)) & _
                                  " AND " & IIf(IsNull(rsZ!Rok), "Rok IS NULL", "Rok = " & CLng(Nz(rsZ!Rok, 0))) & _
                                  " AND VolnyDen IS NULL AND PriplatokSviatok IS NULL;", dbOpenDynaset)
        Do While Not rs.EOF
            rs.Edit
            rs!Nazov = rsZ!Nazov
            rs!VolnyDen = rsZ!VolnyDen
            rs!PriplatokSviatok = rsZ!PriplatokSviatok
            rs.Update
            n = n + 1
            rs.MoveNext
        Loop
        rs.Close
        rsZ.MoveNext
    Loop
    rsZ.Close
    PrenesUpravy = n
End Function

'-------------------------------------------------------------------------------
' Uzavreté (podpísané) mesiace sa nemenia: ak bol deň pri uzavretí voľným sviatkom (uložený snímok parametrov, typ dňa S)
' a podľa zákona by už voľný nebol, zapíše sa preň výnimka roka "voľný deň = áno". Inak by kontrola integrity hlásila zmenu.
' Opakovateľné: mesiace uzavreté podľa nových pravidiel majú v snímke pracovný deň, takže sa ich netýka. Vráti počet dní.
'-------------------------------------------------------------------------------
Public Function ZachovajUzavreteMesiace() As Long
    On Error GoTo Chyba
    Dim db As DAO.Database, rs As DAO.Recordset, dic As Object, k As Variant, vRiadok As Variant, a() As String, n As Long
    Dim lRok As Long, lMes As Long, lDen As Long, lYM As Long, vS As Variant
    Set db = CurrentDb          ' nový objekt vidí aj stĺpce pridané tesne predtým
    If Not mod_00_Common.TabulkaExistujeDB(db, "DochadzkaUzavierka") Then Exit Function
    If Not mod_00_Common.PoleExistujeDB(db, TBL_SV, "VolnyDen") Then Exit Function
    Set rs = db.OpenRecordset("SELECT Rok, Mesiac, SnimkaParametrov FROM DochadzkaUzavierka WHERE Stav = 'UZAVRETY' AND Mesiac IN (5, 9, 10, 11) " & _
                              "ORDER BY Rok, Mesiac;", dbOpenSnapshot)
    Do While Not rs.EOF
        lRok = CLng(Nz(rs!Rok, 0))
        lMes = CLng(Nz(rs!Mesiac, 0))
        If lRok * 100 + lMes <> lYM Then
            lYM = lRok * 100 + lMes
            Set dic = NacitajSviatky(db, lRok, lMes)
        End If
        For Each vRiadok In Split(CStr(Nz(rs!SnimkaParametrov, "")), vbLf)
            If Left$(CStr(vRiadok), 4) = "DNI " Then
                a = Split(CStr(vRiadok), " ")
                For Each k In dic.Keys
                    vS = dic(k)
                    lDen = CLng(k) Mod 100
                    If Not CBool(vS(SV_VOLNY)) And Not CBool(vS(SV_UPRAVENE)) And lDen <= UBound(a) Then
                        If Left$(a(lDen), 1) = "S" Then
                            Call ZapisRiadokRoka(db, lRok, lMes, lDen, CStr(vS(SV_NAZOV)), 1, Null)
                            Call mod_00_Common.ZapisLog("Sviatky", "INFO", lDen & ". " & lMes & ". " & lRok & " ostáva voľným dňom: mesiac bol tak uzavretý.")
                            vS(SV_VOLNY) = True
                            vS(SV_UPRAVENE) = True
                            dic(k) = vS
                            n = n + 1
                        End If
                    End If
                Next k
            End If
        Next vRiadok
        rs.MoveNext
    Loop
    rs.Close
    ZachovajUzavreteMesiace = n
    Exit Function
Chyba:
    Call mod_00_Common.ZapisLog("mod_23_Sviatky.ZachovajUzavreteMesiace", "ERROR", Err.Description)
End Function
