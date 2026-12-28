/**
 * Vysvetlenie odmietnutého rozhodnutia. Databáza pri chýbajúcom oprávnení vráti len „Nemáte oprávnenie“ (rozhoduje ona, nie klient:
 * pravidlá závisia od vedúceho, zástupcu a prepínača prísneho schvaľovania, migrácia 0032). Klient tlačidlá preto neskrýva, aby
 * nezamkol oprávnenú osobu; po odmietnutí ale povie, kto smie rozhodnúť.
 */
const DENIED = /Nemáte oprávnenie/i;

const DECISION_REASON =
  "Žiadosť rozhoduje priamy vedúci zamestnanca alebo jeho zástupca. Pri zapnutom prísnom schvaľovaní smie správca rozhodnúť len ako záloha, ak vedúci ani zástupca nemajú ako, a nikto nerozhoduje o vlastnej žiadosti.";
const DEVICE_REASON =
  "Zariadenia spravuje vedúci jeho majiteľa alebo správca (zástupca vedúceho zariadenia nespravuje).";

export function explainDenied(message: string, kind: "decision" | "device"): string {
  if (!DENIED.test(message)) return message;
  return `${message.replace(/[.\s]+$/, "")}. ${kind === "device" ? DEVICE_REASON : DECISION_REASON}`;
}
