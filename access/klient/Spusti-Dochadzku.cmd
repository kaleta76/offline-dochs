@echo off
rem ===========================================================================================
rem Spusti-Dochadzku.cmd - spustac klienta na razenie (bezi na pocitaci zamestnanca, bez prav spravcu).
rem   Dva miesta, odkial sa spusta:
rem   a) lokalna kopia %LOCALAPPDATA%\DochadzkaKlient\Spusti-Dochadzku.cmd (robi ju Vytvor-Odkaz.cmd, mieri
rem      na nu odkaz na ploche aj v Po spusteni): zaklad cita zo zaklad.txt, takze klient sa otvori aj
rem      ked je server nedostupny (razenia sa ulozia lokalne a odoslu neskor);
rem   b) priamo zo servera <zaklad>\klient\ (zaklad je rodic priecinka tohto suboru) - na skusku alebo
rem      pri prvom spusteni.
rem   S argumentom (napr. C:\dochadzka-test) sa klient berie z <argument>\klient\ - sluzi na skusku bez servera.
rem   POZOR: argument sa zapise do zaklad.txt TRVALO, takze odkaz (bez argumentu) potom mieri na naposledy pouzity zaklad.
rem   Po skuske vrat zaklad spustenim Vytvor-Odkaz.cmd zo servera (alebo zapisom povodnej cesty do zaklad.txt).
rem   Postup: 1. urci zaklad, 2. zapise cestu zakladu do zaklad.txt (UTF-8), 3. ak je na serveri nova
rem   verzia, skopiruje ju najprv pod docasnym nazvom, overi SHA-256 podla verzia.txt a az potom vymeni, 4. prida lokalny priecinok medzi
rem   doveryhodne umiestnenia Accessu (HKCU), 5. otvori klienta priamo cez MSACCESS.EXE (cestu najde v registri
rem   Office\<verzia>\Access\InstallRoot; ak sa nenajde, otvori ho asociaciou suboru ako predtym). Cesta zakladu
rem   nesmie obsahovat znaky & ^ ! (bezne sa v cestach nevyskytuju); zatvorky v ceste su dovolene.
rem ===========================================================================================
setlocal
chcp 65001 >nul 2>&1
title Dochadzka - spustanie

if not defined LOCALAPPDATA goto :BezLokalneho
set "LOK=%LOCALAPPDATA%\DochadzkaKlient"
set "ACC=DochadzkaKlient.accdb"

rem --- 1. zaklad a priecinok klienta na serveri -----------------------------------------------
set "ZAKLAD="
set "SRC="
set "LOKALNY="
if /i "%~dp0"=="%LOK%\" set "LOKALNY=1"
if not "%~1"=="" goto :ZakladZArgumentu
if defined LOKALNY goto :ZakladZoSuboru
for %%I in ("%~dp0..") do set "ZAKLAD=%%~fI"
for %%I in ("%~dp0.") do set "SRC=%%~fI"
goto :ZakladHotovy

:ZakladZArgumentu
for %%I in ("%~f1") do set "ZAKLAD=%%~fI"
goto :ZakladHotovy

:ZakladZoSuboru
if not exist "%LOK%\zaklad.txt" goto :BezZakladu
set /p ZAKLAD=<"%LOK%\zaklad.txt"
if not defined ZAKLAD goto :BezZakladu

:ZakladHotovy
if "%ZAKLAD:~-1%"=="\" if not "%ZAKLAD:~1%"==":\" set "ZAKLAD=%ZAKLAD:~0,-1%"
if not defined SRC set "SRC=%ZAKLAD%\klient"

pushd "%~dp0" >nul 2>&1

if not exist "%LOK%\" mkdir "%LOK%" >nul 2>&1
if exist "%LOK%\" goto :LokalnyOk
echo Nepodarilo sa vytvorit lokalny priecinok klienta. Obratte sa na IT.
pause
exit /b 1

:LokalnyOk
rem spustac.log sa pri velkosti nad 200 kB odlozi do spustac.old (stary .old sa prepise)
if exist "%LOK%\spustac.log" for %%F in ("%LOK%\spustac.log") do if %%~zF GTR 200000 move /y "%LOK%\spustac.log" "%LOK%\spustac.old" >nul 2>&1
call :Log "spustenie, zaklad %ZAKLAD%"

rem --- 2. zaklad.txt (len ak sa lisi) ---------------------------------------------------------
set "AKT="
if exist "%LOK%\zaklad.txt" set /p AKT=<"%LOK%\zaklad.txt"
if /i "%AKT%"=="%ZAKLAD%" goto :Aktualizacia
>"%LOK%\zaklad.txt" echo(%ZAKLAD%
call :Log "zaklad.txt zapisany"

rem --- 3. aktualizacia klienta zo servera -----------------------------------------------------
:Aktualizacia
if exist "%SRC%\%ACC%" goto :ServerMaKlienta
call :Log "server nedostupny alebo bez klienta"
goto :Doveryhodne

:ServerMaKlienta
if not exist "%LOK%\%ACC%" goto :Kopiruj
rem bez verzia.txt na serveri nie je s cim porovnat: lokalny klient sa nechava
if not exist "%SRC%\verzia.txt" goto :Doveryhodne
fc /b "%SRC%\verzia.txt" "%LOK%\verzia.txt" >nul 2>&1
if errorlevel 1 goto :Kopiruj
goto :Doveryhodne

rem verzia.txt sa berie PRED klientom: ak sa klient na serveri medzitym vymeni, odtlacok nesedi a skusi sa to pri dalsom spusteni
:Kopiruj
del /q "%LOK%\%ACC%.new" "%LOK%\verzia.new" >nul 2>&1
copy /y "%SRC%\verzia.txt" "%LOK%\verzia.new" >nul 2>&1
copy /y "%SRC%\%ACC%" "%LOK%\%ACC%.new" >nul 2>&1
if not errorlevel 1 goto :Over
call :Log "kopirovanie klienta zlyhalo, ostava stara verzia"
del /q "%LOK%\%ACC%.new" >nul 2>&1
goto :Doveryhodne

:Over
call :Odtlacok
if not defined SHA call :Log "verzia.txt nema sha256, kopia sa neoverila"
if not defined SHA goto :Vymen
if not defined HASH call :Log "certutil nevratil odtlacok, kopia sa neoverila"
if not defined HASH goto :Vymen
if /i "%HASH%"=="%SHA%" goto :Vymen
call :Log "skopirovany klient ma iny odtlacok nez verzia.txt, ostava stara verzia"
del /q "%LOK%\%ACC%.new" "%LOK%\verzia.new" >nul 2>&1
goto :Doveryhodne

:Vymen
move /y "%LOK%\%ACC%.new" "%LOK%\%ACC%" >nul 2>&1
if not errorlevel 1 goto :Vymenene
call :Log "vymena klienta zlyhala (subor je otvoreny), ostava stara verzia"
del /q "%LOK%\%ACC%.new" "%LOK%\verzia.new" >nul 2>&1
goto :Doveryhodne

:Vymenene
if exist "%LOK%\verzia.new" move /y "%LOK%\verzia.new" "%LOK%\verzia.txt" >nul 2>&1
call :Log "klient aktualizovany"

rem --- 4. doveryhodne umiestnenie pre Access (bez prav spravcu, len HKCU) --------------------
:Doveryhodne
set "NASLO="
for %%V in (14.0 15.0 16.0) do call :Umiestnenie %%V
rem cisty profil bez spusteneho Accessu nema kluc v HKCU: ak sa nenasla ziadna verzia, pouzije sa 16.0
if not defined NASLO call :Pridaj 16.0

rem --- 5. otvorenie klienta -------------------------------------------------------------------
rem Access sa spusta priamo (MSACCESS.EXE /NOSTARTUP <accdb>). Povel "start <accdb>" ide cez asociaciu suboru (DDE) a ak na
rem tej istej ploche uz bezi alebo visi Access ineho konta, klienta neotvori (nalez N4 z testu 26. 11. 2026). Ak sa MSACCESS.EXE
rem nenajde, pouzije sa "start" ako doteraz.
if not exist "%LOK%\%ACC%" goto :BezKlienta
set "MSA="
for %%V in (16.0 15.0 14.0) do if not defined MSA call :NajdiAccess %%V
if not defined MSA goto :SpustiAsociaciou
call :Log "spustam %MSA%"
start "" "%MSA%" /NOSTARTUP "%LOK%\%ACC%"
popd >nul 2>&1
exit /b 0

:SpustiAsociaciou
call :Log "MSACCESS.EXE sa nenasiel, spustam cez asociaciu suboru"
start "" "%LOK%\%ACC%"
popd >nul 2>&1
exit /b 0

:BezKlienta
echo.
echo Klient nie je nainstalovany a server je nedostupny. Obratte sa na IT.
call :Log "klient chyba a server je nedostupny"
pause
popd >nul 2>&1
exit /b 1

:BezLokalneho
echo Nepodarilo sa zistit lokalny priecinok pouzivatela. Obratte sa na IT.
pause
exit /b 1

:BezZakladu
echo.
echo Nie je znama cesta k serveru. Spustite raz subor Vytvor-Odkaz.cmd
echo z priecinka klient na serveri a potom pouzite novy odkaz Dochadzka.
pause
exit /b 1

rem Cesta k MSACCESS.EXE danej verzie Office: hodnota Path v ...\Office\<verzia>\Access\InstallRoot (HKLM, aj 32-bitovy Office
rem na 64-bitovom systeme). Nastavi MSA, len ak MSACCESS.EXE v tom priecinku naozaj je.
:NajdiAccess
call :CitajInstallRoot "HKLM\SOFTWARE\Microsoft\Office\%1\Access\InstallRoot"
if not defined MSA call :CitajInstallRoot "HKLM\SOFTWARE\WOW6432Node\Microsoft\Office\%1\Access\InstallRoot"
exit /b 0

:CitajInstallRoot
set "KOR="
for /f "tokens=2,*" %%A in ('reg query "%~1" /v Path 2^>nul ^| findstr /i "REG_SZ REG_EXPAND_SZ"') do set "KOR=%%B"
if not defined KOR exit /b 0
if not "%KOR:~-1%"=="\" set "KOR=%KOR%\"
if exist "%KOR%MSACCESS.EXE" set "MSA=%KOR%MSACCESS.EXE"
exit /b 0

rem Kluc Accessu danej verzie Office: v HKCU (Access uz bezal) alebo v HKLM (Access je nainstalovany; aj 32-bitovy na 64-bitovom).
:Umiestnenie
set "MA="
reg query "HKCU\Software\Microsoft\Office\%1\Access" >nul 2>&1
if not errorlevel 1 set "MA=1"
reg query "HKLM\SOFTWARE\Microsoft\Office\%1\Access\InstallRoot" >nul 2>&1
if not errorlevel 1 set "MA=1"
reg query "HKLM\SOFTWARE\WOW6432Node\Microsoft\Office\%1\Access\InstallRoot" >nul 2>&1
if not errorlevel 1 set "MA=1"
if not defined MA exit /b 0
set "NASLO=1"
call :Pridaj %1
exit /b 0

:Pridaj
set "KLUC=HKCU\Software\Microsoft\Office\%1\Access\Security\Trusted Locations\DochadzkaKlient"
reg query "%KLUC%" /v Path >nul 2>&1
if not errorlevel 1 exit /b 0
reg add "%KLUC%" /v Path /t REG_SZ /d "%LOK%\\" /f >nul 2>&1
reg add "%KLUC%" /v AllowSubfolders /t REG_DWORD /d 1 /f >nul 2>&1
reg add "%KLUC%" /v Description /t REG_SZ /d "Dochadzka klient" /f >nul 2>&1
call :Log "doveryhodne umiestnenie pridane (Office %1)"
exit /b 0

rem SHA = odtlacok zo zapisu verzia.new, HASH = skutocny odtlacok skopirovaneho klienta (prazdny, ak ho certutil nevie zistit)
:Odtlacok
set "SHA="
set "HASH="
if not exist "%LOK%\verzia.new" exit /b 0
for /f "usebackq tokens=1,2 delims==" %%A in ("%LOK%\verzia.new") do if /i "%%A"=="sha256" set "SHA=%%B"
for /f "skip=1 delims=" %%H in ('certutil -hashfile "%LOK%\%ACC%.new" SHA256 2^>nul') do if not defined HASH set "HASH=%%H"
if not defined HASH exit /b 0
rem starsi Windows pise dvojice oddelene medzerou
set "HASH=%HASH: =%"
echo(%HASH%| findstr /r /i "^[0-9a-f]*$" >nul 2>&1
if errorlevel 1 set "HASH="
if not defined HASH exit /b 0
if "%HASH:~63,1%"=="" set "HASH="
exit /b 0

:Log
>>"%LOK%\spustac.log" echo %date% %time% %~1
exit /b 0
