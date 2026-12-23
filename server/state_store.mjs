import fs from 'node:fs';
import path from 'node:path';

export const SCHEMA_VERSION = 1;

export function migrateState(parsed) {
  parsed.schema_version = Number(parsed.schema_version || 1);
  parsed.universe_seed = Number(parsed.universe_seed || 4209173);
  parsed.created_at_sec = Number(parsed.created_at_sec || Date.now() / 1000);
  parsed.systems ||= {};
  parsed.players ||= {};
  parsed.claimed_wrecks ||= {};
  parsed.capships ||= {};
  for (const sys of Object.values(parsed.systems)) {
    sys.beacons ||= [];
    sys.outposts ||= [];
    sys.outpost_ledgers ||= {};
    sys.carriers ||= [];
    sys.stations ||= [];
    sys.logistics_routes ||= [];
    sys.security_logs ||= [];
    if (sys.custom_name === undefined) sys.custom_name = null;
    sys.body_names ||= {};
  }
  parsed.schema_version = SCHEMA_VERSION;
  return parsed;
}

function createFreshState() {
  return {
    schema_version: SCHEMA_VERSION,
    universe_seed: Number(process.env.UNIVERSE_SEED || 4209173),
    created_at_sec: Date.now() / 1000,
    systems: {},
    players: {},
    claimed_wrecks: {},
    capships: {},
  };
}

function createJsonStore(statePath) {
  fs.mkdirSync(path.dirname(statePath), { recursive: true });
  let writeSeq = 0;

  function save(state) {
    const tmpPath = `${statePath}.${process.pid}.${++writeSeq}.tmp`;
    const payload = JSON.stringify(state, null, 2);
    const fd = fs.openSync(tmpPath, 'w');
    try {
      fs.writeSync(fd, payload, 0, 'utf8');
      fs.fsyncSync(fd);
    } finally {
      fs.closeSync(fd);
    }
    if (fs.existsSync(statePath)) {
      try {
        fs.copyFileSync(statePath, `${statePath}.bak`);
      } catch {}
    }
    fs.renameSync(tmpPath, statePath);
  }

  function load() {
    if (fs.existsSync(statePath)) {
      try {
        const parsed = JSON.parse(fs.readFileSync(statePath, 'utf8').replace(/^\uFEFF/, ''));
        if (parsed && typeof parsed.universe_seed === 'number') {
          return migrateState(parsed);
        }
        throw new Error('Missing numeric universe_seed');
      } catch (err) {
        const bakPath = `${statePath}.bak`;
        if (fs.existsSync(bakPath)) {
          try {
            const recovered = JSON.parse(fs.readFileSync(bakPath, 'utf8').replace(/^\uFEFF/, ''));
            if (recovered && typeof recovered.universe_seed === 'number') {
              console.error(`[store:json] Primary state corrupt (${err.message}); recovered from ${bakPath}`);
              try {
                fs.copyFileSync(statePath, `${statePath}.corrupt.${Date.now()}`);
              } catch {}
              return migrateState(recovered);
            }
          } catch {}
        }
        const corruptCopy = `${statePath}.corrupt.${Date.now()}`;
        try {
          fs.copyFileSync(statePath, corruptCopy);
        } catch {}
        throw new Error(
          `[store:json] Refusing to overwrite corrupt state file ${statePath} (${err.message}). Backup saved to ${corruptCopy}.`
        );
      }
    }
    const fresh = createFreshState();
    save(fresh);
    return fresh;
  }

  const jsonTxCache = new Map();
  return {
    driver: 'json',
    location: statePath,
    load,
    save,
    saveSystem(state, _sectorKey, _sys) {
      save(state);
    },
    savePlayer(state, _playerId, _profile) {
      save(state);
    },
    saveCapship(state, _slug, _capship) {
      save(state);
    },
    saveClaimedWrecks(state) {
      save(state);
    },
    getProcessedTx(txId) {
      return jsonTxCache.get(txId) || null;
    },
    commitStationTransferAtomic(state, _sectorKey, _sys, _playerId, _profile, txId, responseObj) {
      if (txId) {
        if (jsonTxCache.size >= 1000) {
          const oldestKey = jsonTxCache.keys().next().value;
          if (oldestKey !== undefined) jsonTxCache.delete(oldestKey);
        }
        jsonTxCache.set(txId, responseObj);
      }
      save(state);
    },
    close() {},
  };
}

async function createSqliteStore(dbPath, legacyJsonPath) {
  const { DatabaseSync } = await import('node:sqlite');
  fs.mkdirSync(path.dirname(dbPath), { recursive: true });

  const db = new DatabaseSync(dbPath);
  db.exec(`
    PRAGMA journal_mode = WAL;
    PRAGMA synchronous = NORMAL;
    PRAGMA busy_timeout = 5000;
    CREATE TABLE IF NOT EXISTS meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS systems (
      sector_key TEXT PRIMARY KEY,
      json TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS players (
      player_id TEXT PRIMARY KEY,
      json TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS claimed_wrecks (
      wreck_id TEXT PRIMARY KEY,
      json TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS capships (
      owner_slug TEXT PRIMARY KEY,
      json TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS processed_txs (
      tx_id TEXT PRIMARY KEY,
      response_json TEXT NOT NULL,
      created_at_sec REAL NOT NULL
    );
  `);

  const stmtGetMeta = db.prepare('SELECT key, value FROM meta');
  const stmtGetSystems = db.prepare('SELECT sector_key, json FROM systems');
  const stmtGetPlayers = db.prepare('SELECT player_id, json FROM players');
  const stmtGetWrecks = db.prepare('SELECT wreck_id, json FROM claimed_wrecks');
  const stmtGetCapships = db.prepare('SELECT owner_slug, json FROM capships');
  const stmtGetTx = db.prepare('SELECT response_json FROM processed_txs WHERE tx_id = ?');

  const stmtPutMeta = db.prepare('INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)');
  const stmtPutSystem = db.prepare('INSERT OR REPLACE INTO systems (sector_key, json) VALUES (?, ?)');
  const stmtPutPlayer = db.prepare('INSERT OR REPLACE INTO players (player_id, json) VALUES (?, ?)');
  const stmtPutWreck = db.prepare('INSERT OR REPLACE INTO claimed_wrecks (wreck_id, json) VALUES (?, ?)');
  const stmtPutCapship = db.prepare('INSERT OR REPLACE INTO capships (owner_slug, json) VALUES (?, ?)');
  const stmtPutTx = db.prepare('INSERT OR REPLACE INTO processed_txs (tx_id, response_json, created_at_sec) VALUES (?, ?, ?)');
  const stmtPruneTx = db.prepare('DELETE FROM processed_txs WHERE created_at_sec < ?');
  const stmtClearWrecks = db.prepare('DELETE FROM claimed_wrecks');

  function save(state) {
    db.exec('BEGIN IMMEDIATE');
    try {
      stmtPutMeta.run('schema_version', String(state.schema_version ?? SCHEMA_VERSION));
      stmtPutMeta.run('universe_seed', String(state.universe_seed));
      stmtPutMeta.run('created_at_sec', String(state.created_at_sec));

      for (const [k, sys] of Object.entries(state.systems || {})) {
        stmtPutSystem.run(k, JSON.stringify(sys));
      }
      for (const [pid, prof] of Object.entries(state.players || {})) {
        stmtPutPlayer.run(pid, JSON.stringify(prof));
      }
      for (const [slug, cs] of Object.entries(state.capships || {})) {
        stmtPutCapship.run(slug, JSON.stringify(cs));
      }
      stmtClearWrecks.run();
      for (const [wid, rec] of Object.entries(state.claimed_wrecks || {})) {
        stmtPutWreck.run(wid, JSON.stringify(rec));
      }
      db.exec('COMMIT');
    } catch (err) {
      db.exec('ROLLBACK');
      throw err;
    }
  }

  function load() {
    const metaRows = stmtGetMeta.all();
    if (metaRows.length > 0) {
      const meta = Object.fromEntries(metaRows.map((r) => [r.key, r.value]));
      const systems = {};
      for (const row of stmtGetSystems.all()) {
        try {
          systems[row.sector_key] = JSON.parse(row.json);
        } catch {}
      }
      const players = {};
      for (const row of stmtGetPlayers.all()) {
        try {
          players[row.player_id] = JSON.parse(row.json);
        } catch {}
      }
      const claimed_wrecks = {};
      for (const row of stmtGetWrecks.all()) {
        try {
          claimed_wrecks[row.wreck_id] = JSON.parse(row.json);
        } catch {}
      }
      const capships = {};
      for (const row of stmtGetCapships.all()) {
        try {
          capships[row.owner_slug] = JSON.parse(row.json);
        } catch {}
      }
      return migrateState({
        schema_version: Number(meta.schema_version || SCHEMA_VERSION),
        universe_seed: Number(meta.universe_seed || 4209173),
        created_at_sec: Number(meta.created_at_sec || Date.now() / 1000),
        systems,
        players,
        claimed_wrecks,
        capships,
      });
    }

    // One-time seamless migration if a legacy universe_state.json exists beside the DB
    if (legacyJsonPath && fs.existsSync(legacyJsonPath)) {
      try {
        const parsed = JSON.parse(fs.readFileSync(legacyJsonPath, 'utf8').replace(/^\uFEFF/, ''));
        if (parsed && typeof parsed.universe_seed === 'number') {
          const migrated = migrateState(parsed);
          save(migrated);
          console.log(`[store:sqlite] Migrated existing JSON state from ${legacyJsonPath} -> ${dbPath}`);
          return migrated;
        }
      } catch (err) {
        console.error('[store:sqlite] Legacy JSON migration skipped:', err.message);
      }
    }

    const fresh = createFreshState();
    save(fresh);
    return fresh;
  }

  return {
    driver: 'sqlite',
    location: dbPath,
    load,
    save,
    saveSystem(_state, sectorKey, sys) {
      stmtPutSystem.run(sectorKey, JSON.stringify(sys));
    },
    savePlayer(_state, playerId, profile) {
      stmtPutPlayer.run(playerId, JSON.stringify(profile));
    },
    saveCapship(_state, slug, capship) {
      stmtPutCapship.run(slug, JSON.stringify(capship));
    },
    getProcessedTx(txId) {
      if (!txId) return null;
      const row = stmtGetTx.get(txId);
      if (!row) return null;
      try {
        return JSON.parse(row.response_json);
      } catch {
        return null;
      }
    },
    commitStationTransferAtomic(_state, sectorKey, sys, playerId, profile, txId, responseObj) {
      const nowSec = Date.now() / 1000;
      db.exec('BEGIN IMMEDIATE');
      try {
        stmtPutSystem.run(sectorKey, JSON.stringify(sys));
        if (playerId && profile) {
          stmtPutPlayer.run(playerId, JSON.stringify(profile));
        }
        if (txId) {
          // Store compact tx receipt (strip bulky system/station snapshots to prevent multi-MB WAL bloat!)
          const compactReceipt = (responseObj && typeof responseObj === 'object') ? { ...responseObj } : responseObj;
          if (compactReceipt && typeof compactReceipt === 'object') {
            delete compactReceipt.system;
            delete compactReceipt.station;
          }
          stmtPutTx.run(txId, JSON.stringify(compactReceipt), nowSec);
          stmtPruneTx.run(nowSec - 86400);
        }
        db.exec('COMMIT');
      } catch (err) {
        db.exec('ROLLBACK');
        throw err;
      }
    },
    saveClaimedWrecks(state) {
      db.exec('BEGIN IMMEDIATE');
      try {
        stmtClearWrecks.run();
        for (const [wid, rec] of Object.entries(state.claimed_wrecks || {})) {
          stmtPutWreck.run(wid, JSON.stringify(rec));
        }
        db.exec('COMMIT');
      } catch (err) {
        db.exec('ROLLBACK');
        throw err;
      }
    },
    close() {
      try {
        db.close();
      } catch {}
    },
  };
}

export async function createStateStore({ defaultDir }) {
  const explicitDriver = String(process.env.STORAGE_DRIVER || '').trim().toLowerCase();
  const rawStatePath = process.env.SQLITE_PATH || process.env.STATE_PATH || '';
  const looksLikeJson = /\.json$/i.test(rawStatePath);
  const looksLikeSqlite = /\.(sqlite|sqlite3|db)$/i.test(rawStatePath);
  // Default to crash-safe SQLite WAL (with automatic one-time migration of legacy universe_state.json)
  // unless the caller explicitly asked for JSON or supplied a .json STATE_PATH.
  const useSqlite =
    explicitDriver === 'sqlite' ||
    (explicitDriver !== 'json' && (Boolean(process.env.SQLITE_PATH) || looksLikeSqlite || !looksLikeJson));

  if (useSqlite) {
    const dbPath = rawStatePath && !looksLikeJson ? rawStatePath : path.join(defaultDir, 'universe_state.sqlite');
    const legacyJson =
      process.env.MIGRATE_FROM_JSON !== undefined
        ? process.env.MIGRATE_FROM_JSON
        : path.join(path.dirname(dbPath), 'universe_state.json');
    return createSqliteStore(dbPath, legacyJson);
  }

  const jsonPath = rawStatePath || path.join(defaultDir, 'universe_state.json');
  return createJsonStore(jsonPath);
}
