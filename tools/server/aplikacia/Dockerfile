# Zostavi aplikaciu pre vlastny server a zabali ju s malym serverom (server.mjs).
# Pouzitie: sh tools/server/aplikacia/spusti.sh  (build-args dodava skript, nie rucne).
#
# LOVABLE_SANDBOX=1 + LOVABLE_NITRO_PRESET=lovable-fetch-bundle zapnu v @lovable.dev/vite-tanstack-config
# vystup s funkciou fetch (namiesto Cloudflare). Po zmene verzie tohto balika treba zostavenie znova overit.
FROM node:22-bookworm AS build
RUN npm install -g bun@1.4.4
WORKDIR /src
COPY package.json bun.lock bunfig.toml ./
RUN bun install --frozen-lockfile
COPY . .
# Verejne hodnoty (adresa a verejny kluc) idu do prehliadaca, preto sa dodavaju pri zostaveni.
# Tajny kluc sluzby sem nepatri: server ho dostane az pri spusteni.
ARG VITE_SUPABASE_URL
ARG VITE_SUPABASE_PUBLISHABLE_KEY
RUN set -eu; \
    test -n "$VITE_SUPABASE_URL" && test -n "$VITE_SUPABASE_PUBLISHABLE_KEY"; \
    printf 'VITE_SUPABASE_URL=%s\nVITE_SUPABASE_PUBLISHABLE_KEY=%s\n' "$VITE_SUPABASE_URL" "$VITE_SUPABASE_PUBLISHABLE_KEY" > .env.local; \
    LOVABLE_SANDBOX=1 LOVABLE_NITRO_PRESET=lovable-fetch-bundle bun run build; \
    rm -f .env.local; \
    test -f dist/client/_shell.html && test -f dist/server/index.mjs; \
    node tools/pwa/skus-offline-sw.mjs dist/client; \
    grep -rqF "$VITE_SUPABASE_URL" dist || { echo "CHYBA: adresa servera sa nedostala do zostavenia"; exit 1; }; \
    stary=$(sed -n 's/^VITE_SUPABASE_URL="\{0,1\}https\{0,1\}:\/\/\([^\/"]*\).*/\1/p' .env | head -n 1); \
    if [ -n "$stary" ] && grep -rqF "$stary" dist; then echo "CHYBA: zostavenie obsahuje adresu povodneho servera ($stary)"; exit 1; fi

FROM node:22-bookworm-slim
WORKDIR /app
COPY --from=build /src/dist ./dist
COPY tools/server/aplikacia/server.mjs ./server.mjs
ENV NODE_ENV=production HOST=127.0.0.1 PORT=3000
USER node
HEALTHCHECK --interval=30s --timeout=5s --start-period=15s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:'+(process.env.PORT||3000)+'/_zdravie').then(r=>process.exit(r.ok?0:1)).catch(()=>process.exit(1))"
CMD ["node", "server.mjs"]
