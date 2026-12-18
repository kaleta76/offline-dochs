// Tím, ktorého zamestnancov vidí prihlásený človek: vlastní podriadení vedúceho, tím vedúceho, ktorého zastupuje (migrácia 0032), alebo
// celá organizácia správcu. O tom, koho vidí, rozhoduje len databáza (RLS politika čítania `profiles` stojí na `can_see`), klient
// žiadny vzťah „vedúci / zástupca“ nepočíta. Preto sa pre nesprávcu číta všetko, čo mu databáza ukáže, okrem jeho vlastného riadku:
// vedúci dostane ako doteraz len svojich podriadených a zástupca navyše tím vedúceho, ktorého zastupuje.
import { useQuery } from "@tanstack/react-query";
import type { supabase } from "@/integrations/supabase/client";

type Client = Pick<typeof supabase, "from">;

export interface TeamProfile {
  id: string;
  sap_id: string | null;
  department: string | null;
  manager_id: string | null;
}

/** Zoznam zamestnancov tímu zoradený podľa osobného čísla. Správca dostane celú organizáciu, ostatní bez seba. */
export async function loadTeamProfiles(
  client: Client,
  uid: string,
  isAdmin: boolean,
): Promise<TeamProfile[]> {
  let q = client.from("profiles").select("id, sap_id, department, manager_id").order("sap_id");
  if (!isAdmin) q = q.neq("id", uid);
  const { data, error } = await q;
  if (error) throw error;
  return data ?? [];
}

/** Patrí člen tímu pod iného vedúceho, než je prihlásený človek? (Ide o tím, ktorý zastupuje.) */
export const isCoveredMember = (member: Pick<TeamProfile, "manager_id">, uid: string): boolean =>
  member.manager_id !== uid;

/** Má prihlásený človek niekoho vo svojom tíme (vlastných podriadených alebo tím zastupovaného vedúceho)? */
export async function loadHasTeam(client: Client, uid: string): Promise<boolean> {
  const { data, error } = await client.from("profiles").select("id").neq("id", uid).limit(1);
  if (error) throw error;
  return (data ?? []).length > 0;
}

export const HAS_TEAM_QUERY_KEY = "has-team";

/**
 * Zástupca vedúceho nemusí mať rolu manažér, a predsa má vidieť „Môj tím“. Preto sa ľuďom bez roly manažér a správca položí jeden malý
 * dopyt: či im databáza ukáže aspoň jedného ďalšieho zamestnanca (obyčajný zamestnanec vidí len seba, takže dostane prázdnu odpoveď).
 * Ide o jediné čítanie so `select=` po prihlásení mimo zálohy v `me-profile.ts`; neúspech (offline, blokovaný dopyt) ponuku len nezobrazí,
 * nič iné sa nepokazí. Vedúci a správca ho nevolajú (už majú ponuku podľa roly). Odpoveď je dlho platná a delí sa medzi stránkami.
 */
export function useHasTeam(client: Client, uid: string | undefined, enabled: boolean) {
  return useQuery({
    queryKey: [HAS_TEAM_QUERY_KEY, uid],
    enabled: !!uid && enabled,
    queryFn: () => {
      if (!uid) throw new Error("Prihlásenie je potrebné.");
      return loadHasTeam(client, uid);
    },
    retry: false,
    staleTime: 10 * 60 * 1000,
    refetchOnWindowFocus: false,
  });
}
