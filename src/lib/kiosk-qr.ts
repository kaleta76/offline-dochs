// QR kód na prihlásenie mobilom: nesie ten istý 6-miestny kód, ktorý kiosk ukazuje číslicami (migrácia 0038), nič viac.
// Predpona odlíši náš kód od cudzích QR kódov; nie je to webová adresa, takže bežný fotoaparát s ním nič neurobí.
import qrcode from "qrcode-generator";

const PREFIX = "DOCHADZKA-KIOSK:";

export const kioskQrText = (code: string): string => `${PREFIX}${code}`;

/** Kód z prečítaného QR; `null`, ak to nie je kód z nášho kiosku. */
export function parseKioskQr(text: string): string | null {
  const code = text.startsWith(PREFIX) ? text.slice(PREFIX.length) : "";
  return /^[0-9]{6}$/.test(code) ? code : null;
}

/** Tiché pole okolo QR (norma žiada 4 moduly). */
export const QR_QUIET = 4;

/** Strana v moduloch vrátane tichého poľa a cesta SVG s tmavými modulmi. */
export function qrSvgPath(text: string): { size: number; path: string } {
  const qr = qrcode(0, "M");
  qr.addData(text);
  qr.make();
  const n = qr.getModuleCount();
  let path = "";
  for (let y = 0; y < n; y++)
    for (let x = 0; x < n; x++)
      if (qr.isDark(y, x)) path += `M${x + QR_QUIET} ${y + QR_QUIET}h1v1h-1z`;
  return { size: n + 2 * QR_QUIET, path };
}
