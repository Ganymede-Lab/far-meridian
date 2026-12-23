import crypto from 'node:crypto';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { attachWebSocketRooms } from './ws_rooms.mjs';
import { createStateStore } from './state_store.mjs';
import { computeCatalogDigest, loadSharedJson } from './data_loader.mjs';
import {
  getBloomSchedule,
  getSectorEvents,
  getSectorSalvageWrecks,
  pruneClaimedWrecks,
} from './galaxy_events.mjs';
import {
  bankBodyLedger as _bankBodyLedger,
  computeStationStats as _computeStationStats,
  computeSystemFaction as _computeSystemFaction,
  computeSystemSecurity as _computeSystemSecurity,
  getSystemPendingTotals as _getSystemPendingTotals,
  hasStar,
} from './domain/world_math.mjs';
import {
  handleCapshipRoute,
  handleSystemStationOrLogisticsAction,
} from './routes/stations_routes.mjs';
import {
  advanceNpcFactionSystem,
  evaluateNpcFactionPresence,
} from './domain/npc_factions.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const PORT = Number(process.env.PORT || 8787);
const HOST = process.env.HOST || '0.0.0.0';
const SEISMIC_CYCLE_SECONDS = Number(process.env.SEISMIC_CYCLE_SECONDS || 3600); // 1 hour default
const PRESENCE_TTL_MS = 30_000;
const CARRIER_INACTIVE_TTL_SEC = Number(process.env.CARRIER_INACTIVE_TTL_SEC || 5 * 24 * 3600); // 5 days inactive stow
const STRICT_AUTH = process.env.STRICT_AUTH === '1';
const STRICT_CATALOG = process.env.STRICT_CATALOG === '1';
const CATALOG_DIGEST = computeCatalogDigest();

function hashSessionToken(tok) {
  return crypto.createHash('sha256').update(String(tok || ''), 'utf8').digest('hex');
}

function timingSafeHexEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length || a.length === 0) return false;
  try {
    return crypto.timingSafeEqual(Buffer.from(a, 'utf8'), Buffer.from(b, 'utf8'));
  } catch {
    return false;
  }
}

function extractBearerToken(req, body = null) {
  const authHdr = String(req?.headers?.authorization || '');
  if (authHdr.toLowerCase().startsWith('bearer ')) {
    return authHdr.slice(7).trim().slice(0, 128);
  }
  if (body && typeof body === 'object' && typeof body.session_token === 'string') {
    return body.session_token.trim().slice(0, 128);
  }
  return '';
}

function sanitizePublicProfile(prof) {
  if (!prof || typeof prof !== 'object') return prof;
  const copy = { ...prof };
  delete copy.auth_token_hash;
  delete copy.auth_token_hashes;
  delete copy.session_token;
  return copy;
}

// Ephemeral 5-minute one-time device pairing codes (in-memory only): code -> { pid, player_name, expiresAtMs }
const pendingDeviceLinkCodes = new Map();

function getProfileTokenHashes(prof) {
  if (!prof || typeof prof !== 'object') return [];
  const list = [];
  if (Array.isArray(prof.auth_token_hashes)) {
    for (const h of prof.auth_token_hashes) {
      if (typeof h === 'string' && h.length === 64 && !list.includes(h)) list.push(h);
    }
  }
  if (typeof prof.auth_token_hash === 'string' && prof.auth_token_hash.length === 64 && !list.includes(prof.auth_token_hash)) {
    list.push(prof.auth_token_hash);
  }
  return list;
}

function tokenMatchesProfile(token, prof) {
  if (!token || !prof) return false;
  const hashes = getProfileTokenHashes(prof);
  if (hashes.length === 0) return false;
  const providedHash = hashSessionToken(token);
  for (const h of hashes) {
    if (timingSafeHexEqual(providedHash, h)) return true;
  }
  return false;
}

function verifyTokenForIdentity(token, targetPid = '', targetName = '') {
  const cleanPid = String(targetPid || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48);
  const cleanNameLc = String(targetName || '').trim().toLowerCase();
  const players = universe.players || {};
  let matchedProf = null;
  if (cleanPid && players[cleanPid] && getProfileTokenHashes(players[cleanPid]).length > 0) {
    matchedProf = players[cleanPid];
  } else if (cleanNameLc && cleanNameLc !== 'pilot') {
    for (const p of Object.values(players)) {
      if (p && getProfileTokenHashes(p).length > 0 && String(p.player_name || '').trim().toLowerCase() === cleanNameLc) {
        matchedProf = p;
        break;
      }
    }
  }
  if (matchedProf) {
    if (!token) {
      return { ok: false, status: 401, error: 'Authentication required — missing session_token for this pilot' };
    }
    if (!tokenMatchesProfile(token, matchedProf)) {
      return { ok: false, status: 401, error: 'Invalid session_token for this pilot account' };
    }
    return { ok: true, profile: matchedProf };
  }
  if (STRICT_AUTH) {
    if (!token) {
      return { ok: false, status: 401, error: 'STRICT_AUTH enabled — valid session_token required' };
    }
    const anyMatch = Object.values(players).find((p) => tokenMatchesProfile(token, p));
    if (!anyMatch) {
      return { ok: false, status: 401, error: 'STRICT_AUTH enabled — unrecognized session_token' };
    }
    return { ok: true, profile: anyMatch };
  }
  return { ok: true, profile: null };
}

function verifySessionAuth(req, body, targetPid = '', targetName = '') {
  return verifyTokenForIdentity(extractBearerToken(req, body), targetPid, targetName);
}

const BUILDINGS_CFG = loadSharedJson('buildings.json');
const BASE_ORE_CAP = Number(BUILDINGS_CFG.base_ore_cap || 80);
const BASE_FUEL_CAP = Number(BUILDINGS_CFG.base_fuel_cap || 200);
const BUILDING_SPECS = BUILDINGS_CFG.buildings || {};

const STATIONS_CFG = loadSharedJson('station_modules.json');
const STATION_SPECS = STATIONS_CFG.modules || {};

const INTERIORS_CFG = loadSharedJson('station_interiors.json');
const ROOM_THEMES = INTERIORS_CFG.room_themes || {};
const INTERIOR_COMPONENTS = INTERIORS_CFG.components || {};
const STATION_RESEARCH = INTERIORS_CFG.research || {};

const LOGISTICS_CFG = loadSharedJson('logistics.json');
const LOGISTICS_SPECS = LOGISTICS_CFG.ships || {};
const MAX_LOGISTICS_PER_SYSTEM = Number(LOGISTICS_CFG.max_routes_per_system || 6);

const SECURITY_CFG = loadSharedJson('security.json');
const SECURITY_ZONES = SECURITY_CFG.zones || {};
const INCIDENT_RULES = SECURITY_CFG.incident_rules || {};
const MAX_SECURITY_LOGS = 30;
const SHIP_WEAPONS_CFG = loadSharedJson('ship_weapons.json');
const STATION_REINFORCE_DUR_SEC = Number(SHIP_WEAPONS_CFG.reinforcement?.duration_sec || 28800);
const STATION_BASE_SHIELD = Number(SHIP_WEAPONS_CFG.reinforcement?.station_base_shield || 500);
const STATION_REINFORCE_RATIO = Number(SHIP_WEAPONS_CFG.reinforcement?.trigger_ratio || 0.5);
const FACTIONS_CFG = loadSharedJson('factions.json');
const FACTIONS_MAP = FACTIONS_CFG.factions || {};
const NPC_FACTIONS_CFG = loadSharedJson('npc_factions.json');

const WORLD_CFG = {
  BASE_ORE_CAP,
  BASE_FUEL_CAP,
  BUILDING_SPECS,
  STATION_SPECS,
  ROOM_THEMES,
  INTERIOR_COMPONENTS,
  STATION_RESEARCH,
  LOGISTICS_SPECS,
  MAX_LOGISTICS_PER_SYSTEM,
  SECURITY_CFG,
  SECURITY_ZONES,
  INCIDENT_RULES,
  MAX_SECURITY_LOGS,
  STATION_REINFORCE_DUR_SEC,
  STATION_BASE_SHIELD,
  STATION_REINFORCE_RATIO,
  FACTIONS_CFG,
  FACTIONS_MAP,
  NPC_FACTIONS_CFG,
};

const computeSystemFaction = (gx, gy) => _computeSystemFaction(gx, gy, WORLD_CFG);
const computeSystemSecurity = (gx, gy, sys, nowSec) => _computeSystemSecurity(gx, gy, sys, nowSec, WORLD_CFG);
const bankBodyLedger = (sys, bodyIndex, nowSec) => _bankBodyLedger(sys, bodyIndex, nowSec, WORLD_CFG);
const getSystemPendingTotals = (sys, nowSec) => _getSystemPendingTotals(sys, nowSec, WORLD_CFG);

const store = await createStateStore({ defaultDir: __dirname });
const universe = store.load();
const saveSystem = (gx, gy, sys) => store.saveSystem(universe, systemKey(gx, gy), sys);
const savePlayer = (pid, profile) => store.savePlayer(universe, pid, profile);
const saveClaimedWrecks = () => store.saveClaimedWrecks(universe);
const activePlayers = new Map(); // player_id -> { player_id, player_name, gx, gy, state, last_seen }

// Materialize anchored Living NPC Faction showcase sectors lazily on boot (never touches (0,0) or player stations!)
function ensureAnchoredNpcSectors() {
  if (process.env.DISABLE_ANCHORED_NPCS === '1') return;
  const anchored = NPC_FACTIONS_CFG?.anchored_sectors || {};
  const nowSec = Date.now() / 1000;
  for (const key of Object.keys(anchored)) {
    const parts = key.split(',');
    if (parts.length !== 2) continue;
    const agx = Number.parseInt(parts[0], 10);
    const agy = Number.parseInt(parts[1], 10);
    if (!Number.isFinite(agx) || !Number.isFinite(agy) || (agx === 0 && agy === 0)) continue;
    if (!hasStar(universe.universe_seed, agx, agy)) continue;
    const sys = getOrCreateSystem(agx, agy);
    if (advanceNpcFactionSystem(sys, universe.universe_seed, agx, agy, nowSec, WORLD_CFG)) {
      saveSystem(agx, agy, sys);
    }
  }
}

function systemKey(gx, gy) {
  return `${gx},${gy}`;
}

function pruneInactiveCarriers(sys) {
  if (!sys || !Array.isArray(sys.carriers) || sys.carriers.length === 0) return false;
  const cutoff = Date.now() / 1000 - CARRIER_INACTIVE_TTL_SEC;
  const before = sys.carriers.length;
  sys.carriers = sys.carriers.filter((c) => Number(c.parked_at_sec || 0) >= cutoff);
  return sys.carriers.length !== before;
}

function getOrCreateSystem(gx, gy) {
  const key = systemKey(gx, gy);
  if (!universe.systems[key]) {
    universe.systems[key] = {
      gx,
      gy,
      discovered_by: null,
      discovered_at_sec: null,
      custom_name: null,
      body_names: {},
      beacons: [],
      outposts: [],
      outpost_ledgers: {},
      carriers: [],
      stations: [],
      logistics_routes: [],
      security_logs: [],
    };
  }
  universe.systems[key].carriers ||= [];
  universe.systems[key].stations ||= [];
  universe.systems[key].logistics_routes ||= [];
  universe.systems[key].security_logs ||= [];
  universe.systems[key].outpost_ledgers ||= {};
  universe.systems[key].body_names ||= {};
  if (universe.systems[key].custom_name === undefined) universe.systems[key].custom_name = null;
  return universe.systems[key];
}

function getOrInitPlayerRecord(pid, fallbackName = 'Pilot') {
  universe.players ||= {};
  if (!universe.players[pid]) {
    universe.players[pid] = {
      player_id: pid,
      player_name: String(fallbackName || 'Pilot').slice(0, 32),
      standing: 0,
      bounty_cr: 0,
      criminal_until_sec: 0,
      sec_offenses: 0,
      saved_at_sec: Date.now() / 1000,
    };
  }
  const p = universe.players[pid];
  if (typeof p.standing !== 'number' || !Number.isFinite(p.standing)) p.standing = 0;
  if (typeof p.bounty_cr !== 'number' || !Number.isFinite(p.bounty_cr)) p.bounty_cr = 0;
  if (typeof p.criminal_until_sec !== 'number' || !Number.isFinite(p.criminal_until_sec)) p.criminal_until_sec = 0;
  if (typeof p.sec_offenses !== 'number' || !Number.isFinite(p.sec_offenses)) p.sec_offenses = 0;
  return p;
}

function touchPlayerPresence({ player_id, player_name, gx, gy, state }) {
  const playerId = String(player_id || 'pilot-local').slice(0, 48);
  const playerName = String(player_name || 'Pilot').slice(0, 32);
  activePlayers.set(playerId, {
    player_id: playerId,
    player_name: playerName,
    gx: Number.parseInt(gx ?? 0, 10) || 0,
    gy: Number.parseInt(gy ?? 0, 10) || 0,
    state: String(state || 'space').slice(0, 24),
    last_seen: Date.now(),
  });
}

function prunePlayers() {
  const now = Date.now();
  for (const [id, info] of activePlayers.entries()) {
    if (now - info.last_seen > PRESENCE_TTL_MS) {
      activePlayers.delete(id);
    }
  }
}

setInterval(prunePlayers, 30_000).unref?.();

function getClockInfo() {
  const nowSec = Date.now() / 1000;
  const seismicCycleId = Math.floor(nowSec / SEISMIC_CYCLE_SECONDS);
  const nextShiftSec = (seismicCycleId + 1) * SEISMIC_CYCLE_SECONDS;
  return {
    server_time_sec: nowSec,
    universe_seed: universe.universe_seed,
    seismic_cycle_seconds: SEISMIC_CYCLE_SECONDS,
    seismic_cycle_id: seismicCycleId,
    seismic_cycle_remaining_sec: Math.max(0, Math.floor(nextShiftSec - nowSec)),
  };
}

function sendJson(res, status, payload) {
  const body = JSON.stringify(payload);
  const headers = {
    'Content-Type': 'application/json; charset=utf-8',
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type',
    'Content-Length': Buffer.byteLength(body),
  };
  if (status === 413) {
    headers['Connection'] = 'close';
  }
  res.writeHead(status, headers);
  res.end(body);
}

function readJsonBody(req) {
  return new Promise((resolve, reject) => {
    const chunks = [];
    let totalBytes = 0;
    let settled = false;
    const fail = (msg, statusCode = 400) => {
      if (settled) return;
      settled = true;
      const e = new Error(msg);
      e.statusCode = statusCode;
      reject(e);
    };
    req.on('data', (chunk) => {
      if (settled) return;
      totalBytes += chunk.length;
      if (totalBytes > 1_000_000) {
        req.pause();
        fail('Body too large', 413);
        return;
      }
      chunks.push(chunk);
    });
    req.on('end', () => {
      if (settled) return;
      const raw = Buffer.concat(chunks).toString('utf8');
      if (!raw.trim()) {
        settled = true;
        return resolve({});
      }
      let parsed;
      try {
        parsed = JSON.parse(raw);
      } catch {
        fail('Invalid JSON', 400);
        return;
      }
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
        fail('JSON body must be an object', 400);
        return;
      }
      settled = true;
      resolve(parsed);
    });
    req.on('error', (err) => fail(err?.message || 'Request stream error', 400));
  });
}

function getPlayersInSector(gx, gy) {
  prunePlayers();
  const list = [];
  for (const p of activePlayers.values()) {
    if (p.gx === gx && p.gy === gy) {
      list.push({
        player_id: p.player_id,
        player_name: p.player_name,
        state: p.state,
      });
    }
  }
  return list;
}

const server = http.createServer(async (req, res) => {
  if (req.method === 'OPTIONS') {
    res.writeHead(204, {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type, Authorization, X-Catalog-Digest',
    });
    return res.end();
  }

  const url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
  const pathname = url.pathname;

  try {
    // Quick Win #2: Catalog Integrity Digest check on mutating requests (blocks Notepad-edited client/data/*.json & stale builds!)
    if (req.method === 'POST') {
      const clientDigest = String(req.headers['x-catalog-digest'] || '').trim().toLowerCase();
      if ((clientDigest && clientDigest !== CATALOG_DIGEST) || (!clientDigest && STRICT_CATALOG)) {
        return sendJson(res, 426, {
          ok: false,
          error: 'Catalog digest mismatch — modified or outdated game data',
          expected_digest: CATALOG_DIGEST,
          ...getClockInfo(),
        });
      }
    }

    if (req.method === 'GET' && pathname === '/health') {
      prunePlayers();
      const wsStats = wsRooms.getStats();
      return sendJson(res, 200, {
        ok: true,
        storage_driver: store.driver,
        online_players: activePlayers.size,
        ws_clients: wsStats.ws_clients,
        active_rooms: wsStats.active_rooms,
        ws_backpressure_drops: wsStats.backpressure_drops || 0,
        discovered_systems: Object.values(universe.systems).filter((s) => s.discovered_by).length,
        catalog_digest: CATALOG_DIGEST,
        strict_auth: STRICT_AUTH,
        strict_catalog: STRICT_CATALOG,
        ...getClockInfo(),
      });
    }

    // Multi-Device Pairing: Authenticated device mints a 5-minute 6-char one-time link_code so PC / Steam Deck / Retroid can share 1 pilot account safely!
    if (req.method === 'POST' && pathname === '/api/auth/link-code') {
      const body = await readJsonBody(req);
      const pid = String(body.player_id || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48);
      const pname = String(body.player_name || '').trim().slice(0, 32);
      const prof = universe.players?.[pid] || null;
      const tok = extractBearerToken(req, body);
      if (!prof || !tokenMatchesProfile(tok, prof)) {
        return sendJson(res, 401, { ok: false, error: 'Valid existing session_token required to generate a device link code', ...getClockInfo() });
      }
      const nowMs = Date.now();
      for (const [k, v] of pendingDeviceLinkCodes.entries()) {
        if (v.expiresAtMs <= nowMs) pendingDeviceLinkCodes.delete(k);
      }
      const code = crypto.randomBytes(3).toString('hex').toUpperCase();
      pendingDeviceLinkCodes.set(code, { pid, player_name: prof.player_name || pname, expiresAtMs: nowMs + 5 * 60 * 1000 });
      return sendJson(res, 200, { ok: true, link_code: code, expires_in_sec: 300, ...getClockInfo() });
    }

    // Quick Win #1: Opaque Bearer Session Token Registration / Verification / Multi-Device Pairing (up to 8 linked devices per pilot!)
    if (req.method === 'POST' && pathname === '/api/auth/session') {
      const body = await readJsonBody(req);
      const pid = String(body.player_id || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48);
      const pname = String(body.player_name || '').trim().slice(0, 32);
      const linkCode = String(body.link_code || '').trim().toUpperCase().slice(0, 12);
      if (pid.length < 2 || !pname) {
        return sendJson(res, 400, { ok: false, error: 'Valid player_id and player_name required for session auth', ...getClockInfo() });
      }
      universe.players ||= {};
      const suppliedTok = extractBearerToken(req, body);
      const pnameLc = pname.toLowerCase();
      // Multi-device link_code redemption (binds a 2nd/3rd device like Steam Deck or Retroid to the exact same pilot account!)
      if (linkCode) {
        const entry = pendingDeviceLinkCodes.get(linkCode);
        if (!entry || entry.expiresAtMs <= Date.now() || (entry.pid !== pid && String(entry.player_name || '').trim().toLowerCase() !== pnameLc)) {
          return sendJson(res, 401, { ok: false, error: 'Invalid or expired device link_code', ...getClockInfo() });
        }
        pendingDeviceLinkCodes.delete(linkCode);
        const linkedProf = universe.players[entry.pid];
        if (!linkedProf) {
          return sendJson(res, 404, { ok: false, error: 'Linked pilot account not found', ...getClockInfo() });
        }
        const devToken = crypto.randomBytes(32).toString('hex');
        const hashes = getProfileTokenHashes(linkedProf);
        hashes.push(hashSessionToken(devToken));
        linkedProf.auth_token_hashes = hashes.slice(-8);
        linkedProf.auth_token_hash = linkedProf.auth_token_hashes[0];
        linkedProf.saved_at_sec = Date.now() / 1000;
        savePlayer(entry.pid, linkedProf);
        return sendJson(res, 200, {
          ok: true,
          authenticated: true,
          linked_device: true,
          device_count: linkedProf.auth_token_hashes.length,
          player_id: entry.pid,
          player_name: linkedProf.player_name,
          session_token: devToken,
          catalog_digest: CATALOG_DIGEST,
          ...getClockInfo(),
        });
      }
      // Block callsign hijacking: if another player_id already holds a token-protected account with this callsign, reject!
      for (const [otherId, otherProf] of Object.entries(universe.players)) {
        if (otherId !== pid && getProfileTokenHashes(otherProf).length > 0 && String(otherProf.player_name || '').trim().toLowerCase() === pnameLc) {
          return sendJson(res, 401, { ok: false, error: 'Callsign is already bound to a protected pilot account (use a link_code to pair another device)', ...getClockInfo() });
        }
      }
      const existing = universe.players[pid] || null;
      if (existing && getProfileTokenHashes(existing).length > 0) {
        if (!tokenMatchesProfile(suppliedTok, existing)) {
          return sendJson(res, 401, { ok: false, error: 'Invalid session_token for established pilot account (use a link_code to pair another device)', ...getClockInfo() });
        }
        return sendJson(res, 200, {
          ok: true,
          authenticated: true,
          minted: false,
          player_id: pid,
          player_name: existing.player_name || pname,
          session_token: suppliedTok,
          catalog_digest: CATALOG_DIGEST,
          ...getClockInfo(),
        });
      }
      // New pilot or first-time upgrade of legacy unprotected pilot -> mint cryptographic 32-byte token!
      const newToken = crypto.randomBytes(32).toString('hex');
      const newHash = hashSessionToken(newToken);
      const prof = getOrInitPlayerRecord(pid, pname);
      if (!prof.player_name || String(prof.player_name).startsWith('pilot_')) {
        prof.player_name = pname;
      }
      prof.auth_token_hash = newHash;
      prof.auth_token_hashes = [newHash];
      prof.saved_at_sec = Date.now() / 1000;
      savePlayer(pid, prof);
      return sendJson(res, 200, {
        ok: true,
        authenticated: true,
        minted: true,
        player_id: pid,
        player_name: prof.player_name,
        session_token: newToken,
        catalog_digest: CATALOG_DIGEST,
        ...getClockInfo(),
      });
    }

    if (req.method === 'GET' && pathname === '/api/universe') {
      prunePlayers();
      const nowSec = Date.now() / 1000;
      const systemsSummary = {};
      for (const [key, sys] of Object.entries(universe.systems)) {
        if (!hasStar(universe.universe_seed, sys.gx, sys.gy)) continue;
        const totals = getSystemPendingTotals(sys, nowSec);
        let jumpGateCount = 0;
        for (const st of sys.stations || []) {
          jumpGateCount += _computeStationStats(st, nowSec, WORLD_CFG).jumpGates;
        }
        const secInfo = computeSystemSecurity(sys.gx, sys.gy, sys, nowSec);
        systemsSummary[key] = {
          gx: sys.gx,
          gy: sys.gy,
          discovered_by: sys.discovered_by,
          custom_name: sys.custom_name || null,
          beacon_count: (sys.beacons || []).length,
          outpost_count: (sys.outposts || []).length,
          carrier_count: (sys.carriers || []).filter((c) => Number(c.parked_at_sec || 0) >= nowSec - CARRIER_INACTIVE_TTL_SEC).length,
          station_count: (sys.stations || []).length,
          jump_gate_count: jumpGateCount,
          logistics_count: (sys.logistics_routes || []).length,
          station_security: secInfo.station_security,
          security_rating: secInfo.rating,
          security_zone: secInfo.zone_id,
          pending_ore_total: totals.pending_ore_total,
          pending_fuel_total: totals.pending_fuel_total,
          warp_relay_body: totals.warp_relay_body,
          npc_faction: sys.npc_faction ? {
            faction_id: sys.npc_faction.faction_id,
            name: sys.npc_faction.name,
            short_name: sys.npc_faction.short_name,
            color: sys.npc_faction.color,
            disposition: sys.npc_faction.disposition,
            specialty: sys.npc_faction.specialty,
            stage: sys.npc_faction.stage,
            trade_buy_mults: sys.npc_faction.trade_buy_mults || {},
          } : null,
        };
      }
      return sendJson(res, 200, {
        ...getClockInfo(),
        bloom_schedule: getBloomSchedule(universe.universe_seed, nowSec),
        systems: systemsSummary,
        active_players: Array.from(activePlayers.values()).map((p) => ({
          player_id: p.player_id,
          player_name: p.player_name,
          gx: p.gx,
          gy: p.gy,
          state: p.state,
        })),
      });
    }

    if (req.method === 'GET' && pathname === '/api/events') {
      const nowSec = Date.now() / 1000;
      const gx = Number.parseInt(url.searchParams.get('gx') ?? '0', 10) || 0;
      const gy = Number.parseInt(url.searchParams.get('gy') ?? '0', 10) || 0;
      pruneClaimedWrecks(universe.claimed_wrecks, nowSec);
      return sendJson(res, 200, {
        ...getClockInfo(),
        bloom_schedule: getBloomSchedule(universe.universe_seed, nowSec),
        sector_events: getSectorEvents(universe.universe_seed, gx, gy, nowSec, universe.claimed_wrecks),
      });
    }

    if (req.method === 'POST' && pathname === '/api/presence') {
      const body = await readJsonBody(req);
      touchPlayerPresence(body);
      return sendJson(res, 200, { ok: true, ...getClockInfo() });
    }

    if (req.method === 'GET' && pathname === '/api/security/bounties') {
      const nowSec = Date.now() / 1000;
      const list = [];
      for (const [pid, prof] of Object.entries(universe.players || {})) {
        const bCr = Math.max(0, Math.round(Number(prof.bounty_cr || 0)));
        const stVal = Math.max(-100, Math.min(100, Math.round(Number(prof.standing || 0))));
        const crimLeft = Math.max(0, Math.round(Number(prof.criminal_until_sec || 0) - nowSec));
        if (bCr > 0 || stVal <= -20 || crimLeft > 0) {
          list.push({
            player_id: pid,
            player_name: String(prof.player_name || pid),
            standing: stVal,
            bounty_cr: bCr,
            criminal_remaining_sec: crimLeft,
            offenses: Number(prof.sec_offenses || 0),
          });
        }
      }
      list.sort((a, b) => (b.bounty_cr - a.bounty_cr) || (a.standing - b.standing));
      return sendJson(res, 200, { ok: true, bounties: list.slice(0, 40), ...getClockInfo() });
    }

    const playerSecMatch = pathname.match(/^\/api\/player\/([a-zA-Z0-9_-]{2,48})\/security\/(clear-bounty|commend)$/);
    if (playerSecMatch && req.method === 'POST') {
      const pid = playerSecMatch[1];
      const secAction = playerSecMatch[2];
      const body = await readJsonBody(req);
      const secAuth = verifySessionAuth(req, body, pid, body.player_name || '');
      if (!secAuth.ok) {
        return sendJson(res, secAuth.status, { ok: false, error: secAuth.error, ...getClockInfo() });
      }
      const prof = getOrInitPlayerRecord(pid, body.player_name || pid);
      const prevName = String(prof.player_name || '').trim().toLowerCase();
      const incName = String(body.player_name || '').trim().toLowerCase();
      if (prevName && !prevName.startsWith('pilot-') && incName !== prevName) {
        return sendJson(res, 403, { ok: false, error: 'Security action player_name does not match profile owner', ...getClockInfo() });
      }
      const nowSec = Date.now() / 1000;
      if (secAction === 'clear-bounty') {
        const paid = Math.max(0, Math.round(Number(prof.bounty_cr || 0)));
        const isSandbox = Boolean(body.sandbox) && Boolean(prof.sandbox_mode);
        if (!isSandbox && paid > 0 && typeof prof.credits === 'number' && Number.isFinite(prof.credits) && prof.credits < paid) {
          return sendJson(res, 402, {
            ok: false,
            error: `Insufficient credits to clear bounty (need ${paid} Cr, have ${Math.floor(prof.credits)} Cr)`,
            required_credits: paid,
            ...getClockInfo(),
          });
        }
        if (!isSandbox && paid > 0 && typeof prof.credits === 'number' && Number.isFinite(prof.credits)) {
          prof.credits = Math.max(0, Math.round(prof.credits - paid));
        }
        prof.bounty_cr = 0;
        prof.criminal_until_sec = 0;
        prof.standing = Math.max(Number(prof.standing || 0), -10);
        prof.saved_at_sec = nowSec;
        savePlayer(pid, prof);
        return sendJson(res, 200, {
          ok: true,
          cleared_bounty: paid,
          standing: prof.standing,
          bounty_cr: 0,
          criminal_until_sec: 0,
          ...getClockInfo(),
        });
      }
      if (secAction === 'commend') {
        const rawDelta = body.delta === undefined ? 8 : Number(body.delta);
        if (!Number.isFinite(rawDelta) || rawDelta <= 0) {
          return sendJson(res, 400, { ok: false, error: 'Invalid commendation delta', ...getClockInfo() });
        }
        const lastCommend = Number(prof._last_commend_sec || 0);
        if (nowSec - lastCommend < 15.0) {
          return sendJson(res, 429, { ok: false, error: 'Commendation rate-limited — standby (15s cooldown)', ...getClockInfo() });
        }
        const gain = Math.max(1, Math.min(12, Math.round(rawDelta)));
        const reason = String(body.reason || '').toLowerCase();
        if (reason === 'donation' && !prof.sandbox_mode) {
          const donCost = gain * 25;
          const haveCr = Number.isFinite(Number(prof.credits)) ? Number(prof.credits) : 0;
          if (haveCr < donCost) {
            return sendJson(res, 402, { ok: false, error: `Insufficient credits for civic donation (need ${donCost} Cr)`, ...getClockInfo() });
          }
          prof.credits = Math.max(0, Math.round(haveCr - donCost));
        }
        const curSt = Number.isFinite(Number(prof.standing)) ? Number(prof.standing) : 0;
        prof.standing = Math.max(-100, Math.min(100, Math.round(curSt + gain)));
        prof._last_commend_sec = nowSec;
        prof.saved_at_sec = nowSec;
        savePlayer(pid, prof);
        return sendJson(res, 200, {
          ok: true,
          standing: prof.standing,
          credits: Number(prof.credits || 0),
          bounty_cr: Number(prof.bounty_cr || 0),
          criminal_until_sec: Number(prof.criminal_until_sec || 0),
          ...getClockInfo(),
        });
      }
    }

    const routeCtx = {
      cfg: WORLD_CFG,
      universe,
      store,
      getOrCreateSystem,
      getOrInitPlayerRecord,
      saveSystem,
      savePlayer,
      verifySessionAuth,
      wsRooms,
      readJsonBody,
      sendJson,
      getClockInfo,
    };

    if (await handleCapshipRoute(req, res, pathname, routeCtx)) return;

    const playerMatch = pathname.match(/^\/api\/player\/([a-zA-Z0-9_-]{2,48})$/);
    if (playerMatch) {
      const pid = playerMatch[1];
      universe.players ||= {};
      if (req.method === 'GET') {
        const prof = universe.players[pid] || null;
        return sendJson(res, 200, { ok: true, found: prof !== null, profile: sanitizePublicProfile(prof), ...getClockInfo() });
      }
      if (req.method === 'POST') {
        const body = await readJsonBody(req);
        const profAuth = verifySessionAuth(req, body, pid, body.player_name || '');
        if (!profAuth.ok) {
          return sendJson(res, profAuth.status, { ok: false, error: profAuth.error, ...getClockInfo() });
        }
        const prev = universe.players[pid] || {};
        const prevName = String(prev.player_name || '').trim().toLowerCase();
        const incName = String(body.player_name || '').trim().toLowerCase();
        // Prevent a different (or omitted!) pilot callsign from overwriting another pilot's profile record!
        if (prevName && !prevName.startsWith('pilot-') && incName !== prevName) {
          return sendJson(res, 403, { ok: false, error: 'Profile player_id belongs to a different pilot', ...getClockInfo() });
        }
        const hasPrev = Boolean(universe.players[pid]);
        const prevSt = Number.isFinite(Number(prev.standing)) ? Number(prev.standing) : 0;
        const prevBounty = Number.isFinite(Number(prev.bounty_cr)) ? Math.max(0, Number(prev.bounty_cr)) : 0;
        const prevCrim = Number.isFinite(Number(prev.criminal_until_sec)) ? Math.max(0, Number(prev.criminal_until_sec)) : 0;
        // Server-authoritative criminal/bounty/standing protection: clients cannot self-wipe active bounties or criminal timers via profile POST!
        const incSt = (typeof body.standing === 'number' && Number.isFinite(body.standing))
          ? Math.max(-100, Math.min(100, Math.round(body.standing)))
          : prevSt;
        const safeSt = hasPrev ? Math.min(prevSt, incSt) : incSt;
        const incBounty = (typeof body.bounty_cr === 'number' && Number.isFinite(body.bounty_cr))
          ? Math.max(0, Math.round(body.bounty_cr))
          : prevBounty;
        const safeBounty = hasPrev ? Math.max(prevBounty, incBounty) : incBounty;
        const incCrim = (typeof body.criminal_until_sec === 'number' && Number.isFinite(body.criminal_until_sec))
          ? Math.max(0, body.criminal_until_sec)
          : prevCrim;
        const safeCrim = hasPrev ? Math.max(prevCrim, incCrim) : incCrim;
        const safeBody = { ...body };
        delete safeBody._last_commend_sec;
        delete safeBody.sec_offenses;
        delete safeBody.auth_token_hash;
        delete safeBody.auth_token_hashes;
        delete safeBody.session_token;
        delete safeBody.session_tokens;
        // Lock sandbox_mode on established progression profiles so criminals cannot flip sandbox_mode=true to wipe bounties!
        const safeSandbox = hasPrev ? (Boolean(prev.sandbox_mode) && Boolean(safeBody.sandbox_mode ?? prev.sandbox_mode)) : Boolean(safeBody.sandbox_mode);
        safeBody.sandbox_mode = safeSandbox;
        // Never allow client profile reset/POST to wipe already-claimed Frontier Charter tiers!
        if (prev.charter_claimed && typeof prev.charter_claimed === 'object') {
          const incCharter = (safeBody.charter_claimed && typeof safeBody.charter_claimed === 'object' && !Array.isArray(safeBody.charter_claimed))
            ? safeBody.charter_claimed
            : {};
          safeBody.charter_claimed = { ...incCharter, ...prev.charter_claimed };
        }
        if (safeBody.credits !== undefined) {
          const crN = Number(safeBody.credits);
          const prevCr = Math.max(0, Math.trunc(Number(prev.credits || 0)));
          const maxAllowedCr = (hasPrev && !safeSandbox) ? Math.min(1_000_000_000, prevCr + 50_000) : 1_000_000_000;
          safeBody.credits = Number.isFinite(crN) ? Math.max(0, Math.min(maxAllowedCr, Math.trunc(crN))) : prevCr;
        }
        for (const holdKey of ['inventory', 'carrier_vault']) {
          if (safeBody[holdKey] && typeof safeBody[holdKey] === 'object' && !Array.isArray(safeBody[holdKey])) {
            const cleanHold = {};
            for (const oreK of ['iron', 'titanium', 'crystal']) {
              const v = Number(safeBody[holdKey][oreK]);
              cleanHold[oreK] = Number.isFinite(v) ? Math.max(0, Math.min(1_000_000, Math.trunc(v))) : 0;
            }
            safeBody[holdKey] = cleanHold;
          }
        }
        universe.players[pid] = {
          ...prev,
          ...safeBody,
          player_id: pid,
          standing: safeSt,
          bounty_cr: safeBounty,
          criminal_until_sec: safeCrim,
          saved_at_sec: Date.now() / 1000,
        };
        savePlayer(pid, universe.players[pid]);
        return sendJson(res, 200, { ok: true, profile: sanitizePublicProfile(universe.players[pid]), ...getClockInfo() });
      }
    }

    const systemMatch = pathname.match(/^\/api\/system\/(-?\d+)\/(-?\d+)(?:\/(discover|rename|beacons|outposts\/collect|outposts\/remove|outposts|stations\/found|stations\/build|stations\/remove|stations\/transfer|stations\/interior-install|stations\/interior-remove|stations\/research|stations\/damage|stations\/repair|logistics\/assign|logistics\/remove|security\/report|carrier|events\/claim-wreck))?$/);
    if (systemMatch) {
      const gx = Number.parseInt(systemMatch[1], 10);
      const gy = Number.parseInt(systemMatch[2], 10);
      if (!Number.isSafeInteger(gx) || !Number.isSafeInteger(gy) || Math.abs(gx) > 5000 || Math.abs(gy) > 5000) {
        return sendJson(res, 400, { ok: false, error: 'Sector coordinates out of galactic bounds', ...getClockInfo() });
      }
      const action = systemMatch[3] || '';

      if (req.method === 'GET' && !action) {
        const key = systemKey(gx, gy);
        const nowSec = Date.now() / 1000;
        let dirtySys = false;
        if (universe.systems[key] && pruneInactiveCarriers(universe.systems[key])) {
          dirtySys = true;
        }
        // Lazy Living NPC Faction growth (only creates/advances systems where an NPC faction rolls present!)
        const npcPres = evaluateNpcFactionPresence(universe.universe_seed, gx, gy, NPC_FACTIONS_CFG);
        if (npcPres.present) {
          const npcSys = getOrCreateSystem(gx, gy);
          if (advanceNpcFactionSystem(npcSys, universe.universe_seed, gx, gy, nowSec, WORLD_CFG)) {
            dirtySys = true;
          }
        }
        if (dirtySys && universe.systems[key]) {
          saveSystem(gx, gy, universe.systems[key]);
        }
        const sys = universe.systems[key] || {
          gx,
          gy,
          discovered_by: null,
          discovered_at_sec: null,
          custom_name: null,
          body_names: {},
          beacons: [],
          outposts: [],
          outpost_ledgers: {},
          carriers: [],
          stations: [],
          logistics_routes: [],
          security_logs: [],
          npc_faction: null,
        };
        sys.carriers ||= [];
        sys.stations ||= [];
        sys.logistics_routes ||= [];
        sys.security_logs ||= [];
        sys.outpost_ledgers ||= {};
        sys.body_names ||= {};
        if (sys.custom_name === undefined) sys.custom_name = null;
        pruneClaimedWrecks(universe.claimed_wrecks, nowSec);
        return sendJson(res, 200, {
          ...getClockInfo(),
          system: sys,
          npc_faction: sys.npc_faction || null,
          security: computeSystemSecurity(gx, gy, sys, nowSec),
          faction: computeSystemFaction(gx, gy),
          events: getSectorEvents(universe.universe_seed, gx, gy, nowSec, universe.claimed_wrecks),
          active_players: getPlayersInSector(gx, gy),
        });
      }

      if (req.method === 'POST' && action === 'discover') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const playerName = String(body.player_name || 'Pilot').slice(0, 32);
        const sys = getOrCreateSystem(gx, gy);
        let newlyDiscovered = false;
        if (!sys.discovered_by) {
          sys.discovered_by = playerName;
          sys.discovered_at_sec = Date.now() / 1000;
          newlyDiscovered = true;
          saveSystem(gx, gy, sys);
        }
        return sendJson(res, 200, {
          ok: true,
          newly_discovered: newlyDiscovered,
          ...getClockInfo(),
          system: sys,
        });
      }

      if (req.method === 'POST' && action === 'rename') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const renAuth = verifySessionAuth(req, body, body.player_id || '', body.player_name || '');
        if (!renAuth.ok) {
          return sendJson(res, renAuth.status, { ok: false, error: renAuth.error, ...getClockInfo() });
        }
        const playerName = String(body.player_name ?? '').trim().slice(0, 32);
        const bodyIndex = Number.parseInt(body.body_index ?? -1, 10);
        if (!Number.isInteger(bodyIndex) || bodyIndex < -1 || bodyIndex > 15) {
          return sendJson(res, 400, { ok: false, error: 'Invalid body_index for rename (must be -1..15)', ...getClockInfo() });
        }
        const cleanedName = String(body.new_name ?? '')
          .replace(/[\r\n\t]/g, ' ')
          .trim()
          .slice(0, 28);
        const sys = getOrCreateSystem(gx, gy);

        // Claim unclaimed systems automatically; otherwise only the discoverer may rename
        if (!playerName) {
          return sendJson(res, 403, {
            ok: false,
            error: 'Missing player_name for rename authorization',
            ...getClockInfo(),
          });
        }
        if (!sys.discovered_by) {
          sys.discovered_by = playerName;
          sys.discovered_at_sec = Date.now() / 1000;
        } else if (sys.discovered_by.toLowerCase() !== playerName.toLowerCase()) {
          return sendJson(res, 403, {
            ok: false,
            error: `Only discoverer ${sys.discovered_by} can rename discoveries in this system`,
            ...getClockInfo(),
          });
        }

        if (bodyIndex < 0) {
          sys.custom_name = cleanedName || null;
        } else {
          sys.body_names ||= {};
          if (cleanedName) {
            sys.body_names[String(bodyIndex)] = cleanedName;
          } else {
            delete sys.body_names[String(bodyIndex)];
          }
        }
        saveSystem(gx, gy, sys);
        wsRooms.notifySystemDirty(gx, gy, 'rename', bodyIndex >= 0 ? bodyIndex : -1);
        return sendJson(res, 200, {
          ok: true,
          body_index: bodyIndex,
          new_name: cleanedName,
          system: sys,
          ...getClockInfo(),
        });
      }

      if (req.method === 'POST' && action === 'beacons') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const bcnAuth = verifySessionAuth(req, body, body.player_id || '', body.player_name || '');
        if (!bcnAuth.ok) {
          return sendJson(res, bcnAuth.status, { ok: false, error: bcnAuth.error, ...getClockInfo() });
        }
        const owner = String(body.player_name ?? '').trim().slice(0, 32);
        if (!owner) {
          return sendJson(res, 400, { ok: false, error: 'Missing player_name for beacon deployment', ...getClockInfo() });
        }
        const sys = getOrCreateSystem(gx, gy);
        const safeCoord = (v) => { const n = Number(v); return Number.isFinite(n) ? Math.max(-200000, Math.min(200000, n)) : 0; };
        const beacon = {
          id: `bcn_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
          name: String(body.name || `Beacon ${sys.beacons.length + 1}`).replace(/[\r\n\t]/g, ' ').trim().slice(0, 32) || `Beacon ${sys.beacons.length + 1}`,
          owner,
          x: safeCoord(body.x),
          y: safeCoord(body.y),
          vx: safeCoord(body.vx),
          vy: safeCoord(body.vy),
          deployed_at_sec: Date.now() / 1000,
        };
        sys.beacons.push(beacon);
        if (sys.beacons.length > 32) {
          sys.beacons = sys.beacons.slice(-32);
        }
        saveSystem(gx, gy, sys);
        wsRooms.notifySystemDirty(gx, gy, 'beacon');
        return sendJson(res, 201, { ok: true, beacon, ...getClockInfo() });
      }

      if (req.method === 'POST' && action === 'outposts/collect') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const colAuth = verifySessionAuth(req, body, body.player_id || '', body.player_name || '');
        if (!colAuth.ok) {
          return sendJson(res, colAuth.status, { ok: false, error: colAuth.error, ...getClockInfo() });
        }
        const txId = String(body.tx_id || '').trim().slice(0, 80);
        const bodyIndex = Number.parseInt(body.body_index ?? 0, 10) || 0;
        if (bodyIndex < 1 || bodyIndex > 15) {
          return sendJson(res, 400, { ok: false, error: 'Invalid planet body_index (must be 1..15)', ...getClockInfo() });
        }
        const reqCollector = String(body.player_name || '').trim().toLowerCase();
        const existingSys = universe.systems[systemKey(gx, gy)];
        const bodyOutposts = (existingSys?.outposts || []).filter((o) => Number(o.body_index) === bodyIndex);
        if (bodyOutposts.length > 0) {
          const allNpc = bodyOutposts.every((o) => Boolean(o.is_npc));
          if (allNpc) {
            return sendJson(res, 403, { ok: false, error: 'Cannot collect directly from an NPC faction colony', ...getClockInfo() });
          }
          if (!reqCollector) {
            return sendJson(res, 403, { ok: false, error: 'Missing player_name for outpost collection', ...getClockInfo() });
          }
          const ownsAny = bodyOutposts.some((o) => !o.is_npc && String(o.owner || '').trim().toLowerCase() === reqCollector);
          if (!ownsAny) {
            return sendJson(res, 403, { ok: false, error: 'You do not own any outpost structures on this planet', ...getClockInfo() });
          }
        } else if (!existingSys || !existingSys.outpost_ledgers?.[String(bodyIndex)]) {
          return sendJson(res, 200, {
            ok: true,
            body_index: bodyIndex,
            collected_ore: 0,
            collected_fuel: 0,
            ledger: { stored_ore: 0, stored_fuel: 0 },
            ...getClockInfo(),
          });
        }
        const scopedTx = txId ? `outpost_collect:${gx},${gy}:${bodyIndex}:${reqCollector}:${txId}` : '';
        if (scopedTx && typeof store.getProcessedTx === 'function') {
          const cached = store.getProcessedTx(scopedTx);
          if (cached) {
            return sendJson(res, 200, { ...cached, system: existingSys, replayed: true, ...getClockInfo() });
          }
        }
        const sys = getOrCreateSystem(gx, gy);
        const maxOre = Math.max(0, Number.parseInt(body.max_ore ?? 9999, 10) || 0);
        const maxFuel = Math.max(0, Number(body.max_fuel ?? 9999) || 0);
        const nowSec = Date.now() / 1000;

        const ledger = bankBodyLedger(sys, bodyIndex, nowSec);
        const availOre = Math.floor(ledger.stored_ore);
        const collectedOre = Math.min(availOre, maxOre);
        const collectedFuel = Math.min(ledger.stored_fuel, maxFuel);

        ledger.stored_ore = Math.max(0, ledger.stored_ore - collectedOre);
        ledger.stored_fuel = Math.max(0, ledger.stored_fuel - collectedFuel);
        ledger.last_collected_at_sec = nowSec;
        const respPayload = {
          ok: true,
          tx_id: txId || undefined,
          body_index: bodyIndex,
          collected_ore: collectedOre,
          collected_fuel: collectedFuel,
          ledger,
          system: sys,
        };
        if (scopedTx && typeof store.commitStationTransferAtomic === 'function') {
          store.commitStationTransferAtomic(universe, systemKey(gx, gy), sys, '', null, scopedTx, respPayload);
        } else {
          saveSystem(gx, gy, sys);
        }
        wsRooms.notifySystemDirty(gx, gy, 'outpost_collect', bodyIndex);

        return sendJson(res, 200, {
          ...respPayload,
          ...getClockInfo(),
        });
      }

      if (req.method === 'POST' && action === 'outposts/remove') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const remOutAuth = verifySessionAuth(req, body, body.player_id || '', body.player_name || '');
        if (!remOutAuth.ok) {
          return sendJson(res, remOutAuth.status, { ok: false, error: remOutAuth.error, ...getClockInfo() });
        }
        const existingSys = universe.systems[systemKey(gx, gy)];
        if (!existingSys || !Array.isArray(existingSys.outposts) || existingSys.outposts.length === 0) {
          return sendJson(res, 200, { ok: true, removed: false, ...getClockInfo() });
        }
        const sys = existingSys;
        const bodyIndex = Number.parseInt(body.body_index ?? 0, 10) || 0;
        const tileX = Number.parseInt(body.tile_x ?? 0, 10) || 0;
        const tileY = Number.parseInt(body.tile_y ?? 0, 10) || 0;
        const requester = String(body.player_name || '').trim().toLowerCase();
        const nowSec = Date.now() / 1000;

        const targetOutpost = (sys.outposts || []).find(
          (o) => Number(o.body_index) === bodyIndex && Number(o.tile_x) === tileX && Number(o.tile_y) === tileY
        );
        if (!targetOutpost) {
          return sendJson(res, 200, { ok: true, removed: false, system: sys, ...getClockInfo() });
        }
        if (targetOutpost.is_npc) {
          return sendJson(res, 403, {
            ok: false,
            error: 'Cannot salvage an NPC faction outpost structure',
            ...getClockInfo(),
          });
        }
        const outOwner = String(targetOutpost.owner || '').trim().toLowerCase();
        if (outOwner && requester !== outOwner) {
          return sendJson(res, 403, {
            ok: false,
            error: `Only outpost owner ${targetOutpost.owner} can salvage this structure`,
            ...getClockInfo(),
          });
        }

        bankBodyLedger(sys, bodyIndex, nowSec);
        const beforeCount = sys.outposts.length;
        sys.outposts = sys.outposts.filter(
          (o) => !(Number(o.body_index) === bodyIndex && Number(o.tile_x) === tileX && Number(o.tile_y) === tileY)
        );
        const removed = sys.outposts.length < beforeCount;
        saveSystem(gx, gy, sys);
        if (removed) {
          wsRooms.notifySystemDirty(gx, gy, 'outpost_remove', bodyIndex);
        }
        return sendJson(res, 200, {
          ok: true,
          removed,
          system: sys,
          ...getClockInfo(),
        });
      }

      if (req.method === 'POST' && action === 'outposts') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const outAuth = verifySessionAuth(req, body, body.player_id || '', body.player_name || '');
        if (!outAuth.ok) {
          return sendJson(res, outAuth.status, { ok: false, error: outAuth.error, ...getClockInfo() });
        }
        const sys = getOrCreateSystem(gx, gy);
        const rawBodyIdx = Number.parseInt(body.body_index ?? 1, 10);
        if (!Number.isInteger(rawBodyIdx) || rawBodyIdx < 1 || rawBodyIdx > 15) {
          return sendJson(res, 400, { ok: false, error: 'Invalid planet body_index (must be 1..15)', ...getClockInfo() });
        }
        const bodyIndex = rawBodyIdx;
        const rawTx = Number.parseInt(body.tile_x, 10);
        const rawTy = Number.parseInt(body.tile_y, 10);
        const tileX = Math.max(-128, Math.min(2559, Number.isFinite(rawTx) ? rawTx : 1));
        const tileY = Math.max(-128, Math.min(2559, Number.isFinite(rawTy) ? rawTy : 1));
        const buildingType = String(body.type || 'solar_array').slice(0, 32);
        if (!Object.prototype.hasOwnProperty.call(BUILDING_SPECS, buildingType)) {
          return sendJson(res, 400, { ok: false, error: `Unknown building type: ${buildingType}` });
        }
        const owner = String(body.player_name ?? '').trim().slice(0, 32);
        if (!owner) {
          return sendJson(res, 400, { ok: false, error: 'Missing player_name for outpost placement', ...getClockInfo() });
        }
        const nowSec = Date.now() / 1000;

        // Prevent silent tile-overwrite griefing of another pilot's or NPC faction's outpost!
        const existingOut = (sys.outposts || []).find(
          (o) => Number(o.body_index) === bodyIndex && Number(o.tile_x) === tileX && Number(o.tile_y) === tileY
        );
        if (!existingOut) {
          const planetOutCount = (sys.outposts || []).filter((o) => Number(o.body_index) === bodyIndex).length;
          if (planetOutCount >= 64) {
            return sendJson(res, 409, { ok: false, error: 'Planetary outpost structure limit reached (64/planet)', ...getClockInfo() });
          }
        }
        if (existingOut) {
          if (existingOut.is_npc) {
            return sendJson(res, 403, { ok: false, error: 'Cannot overwrite an NPC faction outpost structure', ...getClockInfo() });
          }
          const existOwner = String(existingOut.owner || '').trim().toLowerCase();
          if (existOwner && existOwner !== owner.toLowerCase()) {
            return sendJson(res, 403, { ok: false, error: `Tile is already occupied by ${existingOut.owner}`, ...getClockInfo() });
          }
        }

        // Bank any accrued production under the old rates before adding the new module!
        bankBodyLedger(sys, bodyIndex, nowSec);

        // Replace existing module on same tile if any
        sys.outposts = sys.outposts.filter(
          (o) => !(o.body_index === bodyIndex && o.tile_x === tileX && o.tile_y === tileY)
        );
        const outpost = {
          id: `out_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
          body_index: bodyIndex,
          tile_x: tileX,
          tile_y: tileY,
          type: buildingType,
          owner,
          built_at_sec: nowSec,
        };
        sys.outposts.push(outpost);
        saveSystem(gx, gy, sys);
        wsRooms.notifySystemDirty(gx, gy, 'outpost_place', bodyIndex);
        return sendJson(res, 201, {
          ok: true,
          outpost,
          ledger: sys.outpost_ledgers[String(bodyIndex)],
          system: sys,
          ...getClockInfo(),
        });
      }

      if (req.method === 'POST' && action === 'carrier') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const carAuth = verifySessionAuth(req, body, body.player_id || '', body.player_name || '');
        if (!carAuth.ok) {
          return sendJson(res, carAuth.status, { ok: false, error: carAuth.error, ...getClockInfo() });
        }
        const owner = String(body.player_name ?? '').trim().slice(0, 32);
        if (!owner) {
          return sendJson(res, 400, { ok: false, error: 'Missing player_name for carrier orbit sync', ...getClockInfo() });
        }
        const ownerLower = owner.toLowerCase();
        // Remove previous parked carrier for this owner across all systems (case-insensitive to prevent duplicates!)
        for (const s of Object.values(universe.systems)) {
          const prevLen = (s.carriers || []).length;
          s.carriers = (s.carriers || []).filter((c) => String(c.owner || '').toLowerCase() !== ownerLower);
          if (s.carriers.length !== prevLen) {
            saveSystem(s.gx, s.gy, s);
          }
        }
        const sys = getOrCreateSystem(gx, gy);
        // Always prune 5-day-expired ghost Citadels before evaluating Capital Berth occupancy!
        pruneInactiveCarriers(sys);

        let reqStationId = String(body.berthed_station_id || '').slice(0, 64);
        let reqModuleId = String(body.berthed_module_id || '').slice(0, 64);
        let berthReassigned = false;
        let berthFull = false;

        if (reqStationId && reqModuleId) {
          const nowCarSec = Date.now() / 1000;
          const targetStn = (sys.stations || []).find((st) => st.id === reqStationId);
          const isModBuilt = (m) => {
            if (m.build_started_sec == null) return true;
            const dur = Math.max(0.01, Number(m.build_duration_sec ?? 0));
            return (nowCarSec - Number(m.build_started_sec)) / dur >= 1.0;
          };
          const berthMods = targetStn
            ? (targetStn.modules || []).filter((m) => m.type === 'citadel_berth' && isModBuilt(m))
            : [];
          const occupiedModIds = new Set(
            (sys.carriers || [])
              .filter((c) => c.berthed_station_id === reqStationId && c.berthed_module_id)
              .map((c) => c.berthed_module_id)
          );
          const requestedExists = berthMods.some((m) => m.id === reqModuleId);
          if (!targetStn || !requestedExists || occupiedModIds.has(reqModuleId)) {
            const freeBerth = berthMods.find((m) => !occupiedModIds.has(m.id));
            if (freeBerth) {
              reqModuleId = freeBerth.id;
              berthReassigned = true;
            } else {
              // All Capital Berths occupied -> place cleanly into tandem station-keeping orbit (no double-berth stacking!)
              reqModuleId = '';
              berthFull = true;
            }
          }
        }

        const safeNum = (v) => { const n = Number(v); return Number.isFinite(n) ? n : 0; };
        const carrier = {
          id: `car_${owner.toLowerCase().replace(/[^a-z0-9]/g, '')}`,
          name: String(body.name || `${owner}'s Citadel`).slice(0, 36),
          owner,
          x: safeNum(body.x),
          y: safeNum(body.y),
          vx: safeNum(body.vx),
          vy: safeNum(body.vy),
          angle: safeNum(body.angle),
          berthed_station_id: reqModuleId ? reqStationId : '',
          berthed_module_id: reqModuleId,
          lagrange_id: String(body.lagrange_id || '').slice(0, 64),
          parked_at_sec: Date.now() / 1000,
        };
        sys.carriers.push(carrier);
        saveSystem(gx, gy, sys);
        wsRooms.notifySystemDirty(gx, gy, 'carrier');
        return sendJson(res, 201, {
          ok: true,
          carrier,
          berth_reassigned: berthReassigned,
          berth_full: berthFull,
          ...getClockInfo(),
        });
      }

      if (await handleSystemStationOrLogisticsAction(req, res, gx, gy, action, routeCtx)) return;

      if (req.method === 'POST' && action === 'security/report') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const incidentType = String(body.incident_type || 'unprovoked_attack').slice(0, 32);
        const rule = INCIDENT_RULES[incidentType];
        if (!rule) {
          return sendJson(res, 400, { ok: false, error: `Unknown incident_type: ${incidentType}`, ...getClockInfo() });
        }
        const nowSec = Date.now() / 1000;
        const sys = getOrCreateSystem(gx, gy);
        const secInfo = computeSystemSecurity(gx, gy, sys, nowSec);
        const aggId = String(body.aggressor_id || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48);
        const aggName = String(body.aggressor_name || 'Unknown Pilot').slice(0, 32);
        const victimName = String(body.victim_name || 'Pilot').slice(0, 32);
        const stationName = String(body.station_name || '').slice(0, 48);

        if (!secInfo.monitored) {
          return sendJson(res, 200, {
            ok: true,
            enforced: false,
            reason: 'Unmonitored Lawless Frontier — no Security Spire present',
            security: secInfo,
            ...getClockInfo(),
          });
        }

        // Rate-limit / dedupe duplicate security reports for the same (aggressor, incident) within 3s
        const recentDup = (sys.security_logs || []).find(
          (l) => l.aggressor_id === aggId && l.type === incidentType && (nowSec - Number(l.time_sec || 0)) < 3.0
        );
        if (aggId && recentDup) {
          return sendJson(res, 429, { ok: false, error: 'Duplicate security incident already logged', ...getClockInfo() });
        }

        const scale = secInfo.zone_id === 'core_monitored' ? 1.0 : 0.75;
        const standingDelta = Math.round(Number(rule.standing_delta || -12) * scale);
        const bountyAdd = Math.round(Number(rule.bounty_add || 200) * scale);
        const crimSec = Math.round(Number(rule.criminal_sec || 120) * scale);
        let newStanding = 0;
        let newBounty = bountyAdd;
        let newCrimUntil = nowSec + crimSec;

        if (aggId) {
          const prof = getOrInitPlayerRecord(aggId, aggName);
          // Never overwrite an established pilot's callsign via an incident report!
          if (!prof.player_name || String(prof.player_name).startsWith('pilot_')) {
            prof.player_name = aggName;
          }
          prof.standing = Math.max(-100, Math.min(100, Math.round(Number(prof.standing || 0) + standingDelta)));
          prof.bounty_cr = Math.max(0, Math.round(Number(prof.bounty_cr || 0) + bountyAdd));
          prof.criminal_until_sec = Math.max(Number(prof.criminal_until_sec || 0), nowSec + crimSec);
          prof.sec_offenses = Number(prof.sec_offenses || 0) + 1;
          prof.saved_at_sec = nowSec;
          savePlayer(aggId, prof);
          newStanding = prof.standing;
          newBounty = prof.bounty_cr;
          newCrimUntil = prof.criminal_until_sec;
        }

        const entry = {
          id: `sec_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
          time_sec: nowSec,
          type: incidentType,
          label: String(rule.label || incidentType),
          aggressor_id: aggId,
          aggressor_name: aggName,
          victim_name: victimName,
          station_name: stationName,
          bounty_added: bountyAdd,
          standing_delta: standingDelta,
          sec_rating: secInfo.rating,
        };
        sys.security_logs ||= [];
        sys.security_logs.unshift(entry);
        if (sys.security_logs.length > MAX_SECURITY_LOGS) {
          sys.security_logs.length = MAX_SECURITY_LOGS;
        }
        saveSystem(gx, gy, sys);
        wsRooms.notifySystemDirty(gx, gy, 'security_report');
        wsRooms.broadcastSectorEvent(gx, gy, 'security_alert', {
          incident: entry,
          sec_rating: secInfo.rating,
          zone_id: secInfo.zone_id,
        });
        return sendJson(res, 201, {
          ok: true,
          enforced: true,
          incident: entry,
          aggressor_standing: newStanding,
          aggressor_bounty: newBounty,
          criminal_until_sec: newCrimUntil,
          security: secInfo,
          system: sys,
          ...getClockInfo(),
        });
      }

      if (req.method === 'POST' && action === 'events/claim-wreck') {
        if (!hasStar(universe.universe_seed, gx, gy)) {
          return sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
        }
        const body = await readJsonBody(req);
        const wreckId = String(body.wreck_id || '').slice(0, 64);
        const playerName = String(body.player_name || '').trim().slice(0, 32);
        if (!playerName) {
          return sendJson(res, 400, { ok: false, error: 'Missing player_name', ...getClockInfo() });
        }
        const nowSec = Date.now() / 1000;
        universe.claimed_wrecks ||= {};
        pruneClaimedWrecks(universe.claimed_wrecks, nowSec);

        const wrecks = getSectorSalvageWrecks(universe.universe_seed, gx, gy, nowSec, universe.claimed_wrecks);
        const wreck = wrecks.find((w) => w.id === wreckId);
        if (!wreck) {
          return sendJson(res, 404, { ok: false, error: 'Salvage wreck expired or not found', ...getClockInfo() });
        }
        if (wreck.claimed) {
          return sendJson(res, 200, {
            ok: true,
            claimed: false,
            already_claimed: true,
            claimed_by: wreck.claimed_by,
            events: getSectorEvents(universe.universe_seed, gx, gy, nowSec, universe.claimed_wrecks),
            ...getClockInfo(),
          });
        }

        universe.claimed_wrecks[wreckId] = {
          player_name: playerName,
          claimed_at_sec: nowSec,
          expires_at_sec: wreck.expires_at_sec,
        };
        saveClaimedWrecks();
        wsRooms.broadcastSectorEvent(gx, gy, 'wreck_claimed', {
          wreck_id: wreckId,
          player_name: playerName,
          wreck_name: wreck.name,
        });

        return sendJson(res, 200, {
          ok: true,
          claimed: true,
          already_claimed: false,
          wreck_id: wreckId,
          reward: {
            iron: wreck.reward_iron,
            titanium: wreck.reward_titanium,
            crystal: wreck.reward_crystal,
            fuel: wreck.reward_fuel,
            credits: wreck.reward_credits,
          },
          events: getSectorEvents(universe.universe_seed, gx, gy, nowSec, universe.claimed_wrecks),
          ...getClockInfo(),
        });
      }
    }

    return sendJson(res, 404, { error: 'Not found', path: pathname });
  } catch (err) {
    const status = Number.isInteger(err?.statusCode) ? err.statusCode : 500;
    if (status >= 500) {
      console.error('[server] Unhandled request error:', err);
    }
    return sendJson(res, status, { error: err?.message || (status >= 500 ? 'Internal server error' : 'Bad request') });
  }
});

const wsRooms = attachWebSocketRooms(server, {
  getClockInfo,
  onPresenceTouch: touchPlayerPresence,
  catalogDigest: CATALOG_DIGEST,
  strictCatalog: STRICT_CATALOG,
  verifyWsJoinAuth: (playerId, playerName, token) => verifyTokenForIdentity(token, playerId, playerName),
});

ensureAnchoredNpcSectors();

server.listen(PORT, HOST, () => {
  console.log(`[Far Meridian Live Server] listening on http://${HOST}:${PORT} (WS: ws://${HOST}:${PORT}/ws)`);
  if (HOST === '0.0.0.0') {
    const nets = os.networkInterfaces();
    for (const [iface, addrs] of Object.entries(nets)) {
      for (const a of addrs || []) {
        if (a.family === 'IPv4' && !a.internal) {
          const tag = a.address.startsWith('100.') ? 'Tailscale' : iface;
          console.log(`  -> [${tag}] http://${a.address}:${PORT}`);
        }
      }
    }
  }
  console.log(`[Universe Seed] ${universe.universe_seed} | Seismic cycle: ${SEISMIC_CYCLE_SECONDS}s`);
  console.log(`[Catalog Digest] ${CATALOG_DIGEST.slice(0, 16)}... | strict_auth=${STRICT_AUTH} strict_catalog=${STRICT_CATALOG}`);
  console.log(`[Storage] ${store.driver} -> ${store.location}`);
});

function gracefulShutdown(sig) {
  console.log(`[Far Meridian Live Server] received ${sig}, shutting down cleanly...`);
  wsRooms.closeAll();
  server.close(() => {
    store.close();
    process.exit(0);
  });
  setTimeout(() => {
    store.close();
    process.exit(0);
  }, 2000).unref?.();
}

process.on('SIGINT', () => gracefulShutdown('SIGINT'));
process.on('SIGTERM', () => gracefulShutdown('SIGTERM'));

