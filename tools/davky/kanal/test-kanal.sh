#!/usr/bin/env bash
# Skúška náhradného kanála so skutočným sshd na 127.0.0.1 a skutočným Kanal.ps1 (pwsh). Mení účty a /etc/ssh, púšťaj len v jednorazovom prostredí:
#   sudo KANAL_TEST=ano bash tools/davky/kanal/test-kanal.sh
set -euo pipefail
[ "${KANAL_TEST:-}" = ano ] && [ "$(id -u)" = 0 ] || { echo "len v jednorazovom prostredí: sudo KANAL_TEST=ano bash $0"; exit 1; }
cd "$(dirname "$0")"
PORT=22422; T=$(mktemp -d); export HOME=$T/domov KANAL_BEZ_SLUZBY=1 KANAL_ADRESA=127.0.0.1 POWERSHELL_TELEMETRY_OPTOUT=1; mkdir -p "$HOME"
PRIKLADY=../../../contract/examples; K=$T/kanal; zle=0; sshd_pid=
[ ! -e /etc/ssh/sshd_config.d/90-dochs-kanal.conf ] || { echo "kanál tu už je, test nespúšťam"; exit 1; }
koniec() { [ -z "$sshd_pid" ] || kill "$sshd_pid" 2>/dev/null || true; bash priprav-kanal.sh zrus >/dev/null 2>&1 || true; rm -rf "$T"; }
trap koniec EXIT
over() { if eval "$2"; then echo "OK   $1"; else echo "ZLE  $1"; zle=$((zle+1)); cat "$T/vystup" 2>/dev/null || true; fi; }
ps() { set +e; pwsh -NoProfile -File Kanal.ps1 -Koren "$K" -Port $PORT "$@" > "$T/vystup" 2>&1; kod=$?; set -e; }
S=davka_HR1_SRV_HR_000012_ba7c0000.dochs; S2=davka_HR1_SRV_HR_000013_ba7c0099.dochs; H=davka_HR1_HR_SRV_000004_ba7c0001.dochs; P=potvrdenie_HR1_HR_SRV_ba7c0002.dochs
A=$K/APP; R=$K/HR
daj() { cp "$PRIKLADY/batch_srv_hr_example.dochs" "$A/odoslat/$1"; }
cisto() { rm -rf "$K/APP" "$K/HR"; mkdir -p "$A/odoslat" "$R/odoslat"; rm -f /srv/dochs-kanal/*/*; }
srv() { ls /srv/dochs-kanal/SRV_HR | wc -l; }

ps -Pokyn kluc; kluc=$(grep '^ssh-ed25519' "$T/vystup")
over "zlý kľúč odmietnutý" '! bash priprav-kanal.sh zaloz "ssh-rsa AAAA" >/dev/null 2>&1'
ssh-keygen -A >/dev/null
bash priprav-kanal.sh zaloz "$kluc" > "$T/zaloz"
riadok=$(grep '^127.0.0.1 ssh-ed25519' "$T/zaloz")
mkdir -p /run/sshd; /usr/sbin/sshd -D -p $PORT -o ListenAddress=127.0.0.1 -E "$T/sshd.log" & sshd_pid=$!
sleep 1
ps -Pokyn server -Hodnota "$riadok"; over "server zapamätaný" '[ $kod = 0 ]'

SSH="-F none -i $HOME/.ssh/dochs_kanal -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$K/server.txt"
over "príkazový riadok nejde" '! timeout 10 ssh -p $PORT $SSH dochs-kanal@127.0.0.1 id 2>/dev/null | grep -q uid='
over "účet vidí len dva priečinky" '[ "$(echo "ls -1 /" | sftp -q -b - -P $PORT $SSH dochs-kanal@127.0.0.1 | grep -v "^sftp>" | sort | xargs)" = "/HR_SRV /SRV_HR" ]'
over "do koreňa sa nedá zapisovať" '! echo "put /etc/hostname /x" | sftp -q -b - -P $PORT $SSH dochs-kanal@127.0.0.1 >/dev/null 2>&1'
timeout 4 ssh -N -L 22499:127.0.0.1:$PORT -p $PORT $SSH dochs-kanal@127.0.0.1 2>/dev/null & tun=$!; sleep 1.5
over "tunel cez účet nejde" '! timeout 2 bash -c "exec 3<>/dev/tcp/127.0.0.1/22499; head -c 4 <&3" 2>/dev/null | grep -q SSH-'
wait $tun || true

cisto; daj $S; cp $PRIKLADY/batch_hr_srv_example.dochs $R/odoslat/$H; cp $PRIKLADY/batch_receipt_example.dochs $R/odoslat/$P
ps -Pokyn prenes -Strana APP; over "APP odošle" '[ $kod = 0 ] && [ -z "$(ls $A/odoslat)" ]'
ps -Pokyn prenes -Strana HR; over "HR prijme bajtovo rovnaký súbor" '[ $kod = 0 ] && cmp $R/prijate/$S $PRIKLADY/batch_srv_hr_example.dochs && [ $(srv) = 0 ]'
ps -Pokyn prenes -Strana APP; over "APP prijme dávku aj potvrdenie" '[ $kod = 0 ] && cmp $A/prijate/$H $PRIKLADY/batch_hr_srv_example.dochs && cmp $A/prijate/$P $PRIKLADY/batch_receipt_example.dochs'
over "docasne ostalo prázdne od dávok" '! ls $K/docasne | grep -q "odosielany\|prijimany"'

cisto; daj "davka_HR1_SRV_HR_000012_ba7c0000 (1).dochs"; cp $PRIKLADY/batch_hr_srv_example.dochs $A/odoslat/$H
ps -Pokyn prenes -Strana APP; over "premenovaný a cudzí smer sa neodošle" '[ $kod = 1 ] && [ $(ls $A/odoslat | wc -l) = 2 ] && [ $(srv) = 0 ]'

cisto; daj $S; ps -Pokyn prenes -Strana APP -Porucha strata; over "strata" '[ $kod = 0 ] && [ $(srv) = 0 ] && [ -z "$(ls $A/odoslat)" ]'
cisto; daj $S; ps -Pokyn prenes -Strana APP -Porucha zdrzanie; over "zdržanie" '[ $(srv) = 0 ] && [ -f $A/zdrzane/$S ]'
ps -Pokyn uvolni -Strana APP; ps -Pokyn prenes -Strana APP; over "uvoľnené dorazí" '[ $(srv) = 1 ] && [ -z "$(ls $A/zdrzane)" ]'
cisto; daj $S; ps -Pokyn prenes -Strana APP -Porucha dvakrat; ps -Pokyn prenes -Strana HR; rm $R/prijate/$S
ps -Pokyn uvolni -Strana APP; ps -Pokyn prenes -Strana APP; ps -Pokyn prenes -Strana HR; over "dvakrát: príde aj po spracovaní" 'cmp $R/prijate/$S $PRIKLADY/batch_srv_hr_example.dochs'
cisto; daj $S; sleep 1.1; daj $S2; ps -Pokyn prenes -Strana APP -Porucha poradie; over "poradie: najprv novší" '[ "$(ls /srv/dochs-kanal/SRV_HR)" = $S2 ] && [ -f $A/zdrzane/$S ]'
for x in poskodenie skratenie; do
  cisto; daj $S; ps -Pokyn prenes -Strana APP -Porucha $x; ps -Pokyn prenes -Strana HR
  over "$x: dorazí a overovač ho odmietne" '[ -f $R/prijate/$S ] && ! python3 -I ../../../contract/tools/verify_batch.py $R/prijate/$S >/dev/null 2>&1'
  ps -Pokyn uvolni -Strana APP; ps -Pokyn prenes -Strana APP; ps -Pokyn prenes -Strana HR
  over "$x: správny súbor dorazí vedľa chybného" 'cmp $R/prijate/${S%.dochs}_2.dochs $PRIKLADY/batch_srv_hr_example.dochs'
done
cisto; daj $S; ps -Pokyn prenes -Strana APP -Porucha prerusenie; over "prerušenie: súbor ostal na odoslanie" '[ $kod = 1 ] && [ -f $A/odoslat/$S ] && ls /srv/dochs-kanal/SRV_HR | grep -q part$'
ps -Pokyn prenes -Strana HR; over "prerušený súbor sa neprijme" '[ $kod = 0 ] && [ -z "$(ls $R/prijate)" ]'
ps -Pokyn prenes -Strana APP; ps -Pokyn prenes -Strana HR; over "po prerušení dorazí celý" 'cmp $R/prijate/$S $PRIKLADY/batch_srv_hr_example.dochs && [ $(srv) = 0 ]'
for x in pristup siet; do
  cisto; daj $S; ps -Pokyn prenes -Strana APP -Porucha $x; over "$x: nič sa nestratí" '[ $kod = 1 ] && [ -f $A/odoslat/$S ] && grep -q "$([ $x = siet ] && echo neodpovedá || echo "odmietol prístup")" $T/vystup'
done
cisto; daj $S; bash priprav-kanal.sh platnost 202001010000 >/dev/null; ps -Pokyn prenes -Strana APP
over "skutočne skončená platnosť" '[ $kod = 1 ] && [ -f $A/odoslat/$S ] && grep -q "odmietol prístup" $T/vystup'
bash priprav-kanal.sh platnost bez >/dev/null; ps -Pokyn prenes -Strana APP; over "po predĺžení dorazí" '[ $kod = 0 ] && [ $(srv) = 1 ]'
cp $K/server.txt $T/zaloha; ssh-keygen -q -t ed25519 -N "" -f $T/iny; echo "[127.0.0.1]:$PORT $(cut -d" " -f1,2 $T/iny.pub)" > $K/server.txt
cisto; daj $S; ps -Pokyn prenes -Strana APP; over "cudzí server sa odmietne" '[ $kod = 1 ] && [ $(srv) = 0 ] && grep -q "iný kľúč" $T/vystup'; cp $T/zaloha $K/server.txt
( exec 9>>$A/odoslat/$S; sleep 0 ); ps -Pokyn stav; over "stav" '[ $kod = 0 ] && grep -q "APP.odoslat: 1" $T/vystup'
cisto; cp $PRIKLADY/key_srv_example.dochsk $R/odoslat/hr_HR1_ABCD.dochsk; cp $PRIKLADY/batch_hr_srv_example.dochs $R/odoslat/$H; ps -Pokyn prenes -Strana HR
over "kľúč v odoslat nie je chyba, dávka odíde" '[ $kod = 0 ] && [ "$(ls $R/odoslat)" = hr_HR1_ABCD.dochsk ] && [ "$(ls /srv/dochs-kanal/HR_SRV)" = $H ] && grep -q "odovzdajte ho správcovi" $T/vystup'
O=$PRIKLADY/envelope_srv_hr_example.dochsx; E=prenos_e0000000.dochsx
cisto; cp $O $A/odoslat/$E; ps -Pokyn prenes -Strana APP; ps -Pokyn prenes -Strana HR; over "zašifrovaná dávka cez sftp" 'cmp $R/prijate/$E $O && [ $(srv) = 0 ]'
cisto; cp $O $R/odoslat/$E; ps -Pokyn prenes -Strana HR; over "zašifrovaná dávka opačného smeru sa neodošle" '[ $kod = 1 ] && [ -f $R/odoslat/$E ]'
cisto; daj $S; ps -Pokyn porucha -Strana APP -Porucha strata; ps -Pokyn prenes -Strana HR; ps -Pokyn prenes -Strana APP; over "ohlásená porucha sa použije" '[ $(srv) = 0 ] && [ -z "$(ls $A/odoslat)" ]'
daj $S; ps -Pokyn prenes -Strana APP; over "ohlásená porucha platí raz" '[ $(srv) = 1 ]'
mkdir "$T/one drive"; Q="$T/one drive"; cisto
ps -Pokyn prenes -Strana APP -Cez priecinok; over "bez nastaveného priečinka to povie" '[ $kod = 1 ] && grep -q "spoločný priečinok" $T/vystup'
ps -Pokyn priecinok -Hodnota "$Q"; cp $O $A/odoslat/$E; daj $S
ps -Pokyn prenes -Strana APP -Cez priecinok; over "priečinok: zašifrovaná odíde, nešifrovaná nie" '[ $kod = 1 ] && [ "$(ls "$Q/SRV_HR")" = $E ] && [ "$(ls $A/odoslat)" = $S ] && grep -q "len zašifrované" $T/vystup'
ps -Pokyn prenes -Strana HR -Cez priecinok; over "priečinok: HR prijme a uprace" '[ $kod = 0 ] && cmp $R/prijate/$E $O && [ -z "$(ls "$Q/SRV_HR")" ]'
cisto; cp $O $A/odoslat/$E; ps -Pokyn prenes -Strana APP -Cez priecinok -Porucha prerusenie; ps -Pokyn prenes -Strana HR -Cez priecinok; over "priečinok: neúplný súbor sa neprijme" '[ -f $A/odoslat/$E ] && [ -z "$(ls $R/prijate)" ]'
mv "$Q" "$Q.x"; ps -Pokyn prenes -Strana APP -Cez priecinok; over "priečinok zmizol: nič sa nestratí a nevytvorí" '[ $kod = 1 ] && [ -f $A/odoslat/$E ] && [ ! -e "$Q" ] && grep -q "nie je dostupný" $T/vystup'
ps -Pokyn stav; over "stav ukáže chybu a posledný úspech" 'grep -q "APP_priecinok: CHYBA.*v poriadku nikdy" $T/vystup && grep -q "HR_priecinok: naposledy v poriadku 20" $T/vystup'
mv "$Q.x" "$Q"; r0=$(wc -l < $K/kanal.log); ps -Pokyn prenes -Strana HR -Cez priecinok -Ticho; over "tichý beh bez práce nezapisuje" '[ $kod = 0 ] && [ $(wc -l < $K/kanal.log) = $r0 ]'
bash priprav-kanal.sh stav > "$T/vystup"; over "stav servera" 'grep -q "bez konca" $T/vystup'
bash priprav-kanal.sh zrus >/dev/null; over "po zrušení nič neostalo" '! id dochs-kanal >/dev/null 2>&1 && [ ! -e /srv/dochs-kanal ] && [ ! -e /etc/ssh/sshd_config.d/90-dochs-kanal.conf ] && /usr/sbin/sshd -t'
[ $zle = 0 ] && echo "Všetko OK" || { echo "Chýb: $zle"; exit 1; }
