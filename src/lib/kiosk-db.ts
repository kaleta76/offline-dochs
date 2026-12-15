// Úložisko kiosku v prehliadači (IndexedDB `dochadzka-kiosk`): fronta razení (`queue`) a údaje zariadenia (`meta`:
// kľúč zariadenia a lokálna kópia zoznamu kariet). Samostatná databáza od terminálu (`dochadzka`), aby sa schémy
// nemiešali. Obe časti sú v jednej databáze zámerne: ak prehliadač údaje zmaže, zmizne fronta aj kľúč naraz,
// takže vo fronte nikdy neostanú razenia, ktoré by sa už nedali odoslať.

export const KIOSK_DB = "dochadzka-kiosk";
export const QUEUE_STORE = "queue";
export const META_STORE = "meta";

function openDb(): Promise<IDBDatabase> {
  return new Promise((resolve, reject) => {
    const request = indexedDB.open(KIOSK_DB, 1);
    request.onupgradeneeded = () => {
      const db = request.result;
      if (!db.objectStoreNames.contains(QUEUE_STORE))
        db.createObjectStore(QUEUE_STORE, { keyPath: "client_uuid" });
      if (!db.objectStoreNames.contains(META_STORE))
        db.createObjectStore(META_STORE, { keyPath: "k" });
    };
    request.onsuccess = () => resolve(request.result);
    request.onerror = () =>
      reject(request.error ?? new Error("Úložisko kiosku sa nepodarilo otvoriť."));
  });
}

/** Jedna operácia v jednej transakcii. Výsledok sa vráti až po úspešnom dokončení (commit) transakcie. */
export async function withStore<T>(
  store: string,
  mode: IDBTransactionMode,
  fn: (s: IDBObjectStore) => IDBRequest<T>,
): Promise<T> {
  const db = await openDb();
  return new Promise<T>((resolve, reject) => {
    const transaction = db.transaction(store, mode);
    const request = fn(transaction.objectStore(store));
    transaction.oncomplete = () => {
      db.close();
      resolve(request.result);
    };
    transaction.onerror = () => {
      db.close();
      reject(transaction.error ?? request.error ?? new Error("Zápis do úložiska kiosku zlyhal."));
    };
    transaction.onabort = () => {
      db.close();
      reject(transaction.error ?? new Error("Zápis do úložiska kiosku bol zrušený."));
    };
  });
}

export const metaGet = async <T>(k: string): Promise<T | null> => {
  const row = await withStore<{ k: string; v: T } | undefined>(META_STORE, "readonly", (s) =>
    s.get(k),
  );
  return row ? row.v : null;
};

export const metaPut = (k: string, v: unknown) =>
  withStore(META_STORE, "readwrite", (s) => s.put({ k, v }));

export const metaDelete = (k: string) => withStore(META_STORE, "readwrite", (s) => s.delete(k));
