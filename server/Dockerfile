FROM node:24-alpine

WORKDIR /app

COPY server/server.mjs server/ws_rooms.mjs server/galaxy_events.mjs server/state_store.mjs server/data_loader.mjs ./server/
COPY server/domain/ ./server/domain/
COPY server/routes/ ./server/routes/
COPY client/data/buildings.json client/data/galaxy_events.json client/data/station_modules.json client/data/station_interiors.json client/data/logistics.json client/data/security.json client/data/ship_weapons.json client/data/factions.json client/data/npc_factions.json ./data/

RUN mkdir -p /data && chown -R node:node /app /data

USER node

ENV HOST=0.0.0.0 \
    PORT=8787 \
    STORAGE_DRIVER=sqlite \
    STATE_PATH=/data/universe.sqlite \
    SEISMIC_CYCLE_SECONDS=3600

EXPOSE 8787

VOLUME ["/data"]

HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
  CMD node -e "fetch('http://127.0.0.1:' + (process.env.PORT || 8787) + '/health').then(r => process.exit(r.ok ? 0 : 1)).catch(() => process.exit(1))"

CMD ["node", "server/server.mjs"]
