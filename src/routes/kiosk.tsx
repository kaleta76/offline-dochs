import { createFileRoute } from "@tanstack/react-router";
import { KioskScreen } from "@/components/KioskScreen";

// Stránka kiosku: bez prihlásenia zamestnanca, zariadenie sa páruje kódom a schváli ho správca.
// Mimo `_authenticated`: kiosk nemá reláciu ani účet, razenia posiela cez funkcie kiosk_* s kľúčom zariadenia.
export const Route = createFileRoute("/kiosk")({
  head: () => ({
    meta: [{ title: "Kiosk – Dochádzka" }, { name: "robots", content: "noindex" }],
  }),
  component: () => <KioskScreen />,
});
