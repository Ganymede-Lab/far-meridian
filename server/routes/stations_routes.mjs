// Modular route handlers for Lagrange Space Stations, Automated Logistics Fleets, and Sovereign Capital Ships.
import {
  canSalvageStationModule,
  computeStationStats,
  computeSystemSecurity,
  hasStar,
  validateStationModulePlacement,
} from '../domain/world_math.mjs';

export async function handleCapshipRoute(req, res, pathname, ctx) {
  const match = pathname.match(/^\/api\/capship\/([a-zA-Z0-9_-]{2,48})$/);
  if (!match) return false;
  const { universe, store, wsRooms, readJsonBody, sendJson, getClockInfo } = ctx;
  const slug = match[1].toLowerCase();
  universe.capships ||= {};
  if (req.method === 'GET') {
    const cs = universe.capships[slug] || null;
    sendJson(res, 200, { ok: true, found: cs !== null, capship: cs, ...getClockInfo() });
    return true;
  }
  if (req.method === 'POST') {
    const body = await readJsonBody(req);
    if (typeof ctx.verifySessionAuth === 'function') {
      const csAuth = ctx.verifySessionAuth(req, body, body.player_id || '', body.player_name || body.owner || '');
      if (!csAuth.ok) {
        sendJson(res, csAuth.status, { ok: false, error: csAuth.error, ...getClockInfo() });
        return true;
      }
    }
    const prev = universe.capships[slug] || null;
    if (prev && prev.owner) {
      const prevOwner = String(prev.owner).trim().toLowerCase();
      const reqOwner = String(body.player_name || body.owner || '').trim().toLowerCase();
      if (prevOwner && reqOwner !== prevOwner) {
        sendJson(res, 403, { ok: false, error: `Only capital ship owner ${prev.owner} can update this flagship`, ...getClockInfo() });
        return true;
      }
    }
    const prevObj = prev || {};
    const ownerClean = String(body.owner || body.player_name || prevObj.owner || '').trim().slice(0, 32);
    if (!ownerClean) {
      sendJson(res, 400, { ok: false, error: 'Missing capital ship owner', ...getClockInfo() });
      return true;
    }
    const csGx = Number.isFinite(Number(body.gx)) ? Math.trunc(Number(body.gx)) : Number(prevObj.gx || 0);
    const csGy = Number.isFinite(Number(body.gy)) ? Math.trunc(Number(body.gy)) : Number(prevObj.gy || 0);
    if (!hasStar(universe.universe_seed, csGx, csGy)) {
      sendJson(res, 400, { ok: false, error: 'Capital ship coordinates must target a real star system', ...getClockInfo() });
      return true;
    }
    const rawMods = body.modules && typeof body.modules === 'object' && !Array.isArray(body.modules) ? body.modules : (prevObj.modules || {});
    const cleanMods = {};
    for (const [mk, mv] of Object.entries(rawMods).slice(0, 12)) {
      cleanMods[String(mk).slice(0, 32)] = String(mv).slice(0, 48);
    }
    const rawComps = body.interior_components && typeof body.interior_components === 'object' && !Array.isArray(body.interior_components)
      ? body.interior_components
      : (prevObj.interior_components || {});
    const cleanComps = {};
    for (const [ck, cv] of Object.entries(rawComps).slice(0, 32)) {
      if (!cv || typeof cv !== 'object' || Array.isArray(cv)) continue;
      cleanComps[String(ck).slice(0, 48)] = {
        type: String(cv.type || '').slice(0, 32),
        module_id: String(cv.module_id || '').slice(0, 48),
        slot_index: Number.isFinite(Number(cv.slot_index)) ? Math.max(0, Math.min(8, Math.trunc(Number(cv.slot_index)))) : 0,
        installed_by: String(cv.installed_by || ownerClean).slice(0, 32),
        installed_at_sec: Number.isFinite(Number(cv.installed_at_sec)) ? Number(cv.installed_at_sec) : Date.now() / 1000,
      };
    }
    const { STATION_RESEARCH = {} } = ctx.cfg || {};
    const rawRes = body.research && typeof body.research === 'object' && !Array.isArray(body.research) ? body.research : (prevObj.research || {});
    const cleanRes = {};
    for (const [rk, rv] of Object.entries(rawRes).slice(0, 16)) {
      const key = String(rk).slice(0, 32);
      const rSpec = STATION_RESEARCH[key];
      const maxRk = rSpec ? Math.max(1, Number(rSpec.max_rank || 3)) : 3;
      const n = Number(rv);
      cleanRes[key] = Number.isFinite(n) ? Math.max(0, Math.min(maxRk, Math.trunc(n))) : 0;
    }
    const rawVault = body.vault && typeof body.vault === 'object' && !Array.isArray(body.vault) ? body.vault : (prevObj.vault || {});
    const safeNonNegInt = (v) => { const n = Number(v); return Number.isFinite(n) ? Math.max(0, Math.min(1000000, Math.trunc(n))) : 0; };
    const cleanVault = {
      iron: safeNonNegInt(rawVault.iron),
      titanium: safeNonNegInt(rawVault.titanium),
      crystal: safeNonNegInt(rawVault.crystal),
    };
    const capship = {
      slug,
      owner: ownerClean,
      name: String(body.name || prevObj.name || `${ownerClean}'s Sovereign`).slice(0, 48),
      gx: csGx,
      gy: csGy,
      moored_station_id: String(body.moored_station_id ?? prevObj.moored_station_id ?? '').slice(0, 64),
      modules: cleanMods,
      interior_components: cleanComps,
      research: cleanRes,
      vault: cleanVault,
      updated_at_sec: Date.now() / 1000,
    };
    universe.capships[slug] = capship;
    store.saveCapship(universe, slug, capship);
    wsRooms.notifySystemDirty(capship.gx, capship.gy, 'capship');
    sendJson(res, 200, { ok: true, capship, ...getClockInfo() });
    return true;
  }
  return false;
}

export async function handleSystemStationOrLogisticsAction(req, res, gx, gy, action, ctx) {
  if (req.method !== 'POST') return false;
  const stationActions = new Set([
    'stations/found',
    'stations/build',
    'stations/remove',
    'stations/interior-install',
    'stations/interior-remove',
    'stations/research',
    'stations/transfer',
    'stations/damage',
    'stations/repair',
    'logistics/assign',
    'logistics/remove',
  ]);
  if (!stationActions.has(action)) return false;
  const {
    cfg,
    getOrCreateSystem,
    getOrInitPlayerRecord,
    saveSystem,
    savePlayer,
    wsRooms,
    readJsonBody: rawReadJsonBody,
    sendJson,
    getClockInfo,
  } = ctx;
  let _cachedBody = null;
  const readJsonBody = async (r) => {
    if (_cachedBody !== null) return _cachedBody;
    _cachedBody = await rawReadJsonBody(r);
    return _cachedBody;
  };
  if (typeof ctx.verifySessionAuth === 'function') {
    const peekBody = await readJsonBody(req);
    const targetPid = action === 'stations/damage' ? (peekBody.aggressor_id || '') : (peekBody.player_id || '');
    const targetName = action === 'stations/damage' ? (peekBody.aggressor_name || '') : (peekBody.player_name || '');
    const authRes = ctx.verifySessionAuth(req, peekBody, targetPid, targetName);
    if (!authRes.ok) {
      sendJson(res, authRes.status, { ok: false, error: authRes.error, ...getClockInfo() });
      return true;
    }
  }
  const {
    STATION_SPECS,
    ROOM_THEMES,
    INTERIOR_COMPONENTS,
    STATION_RESEARCH,
    LOGISTICS_SPECS,
    MAX_LOGISTICS_PER_SYSTEM,
    INCIDENT_RULES,
    MAX_SECURITY_LOGS,
    STATION_REINFORCE_DUR_SEC,
    STATION_BASE_SHIELD,
    STATION_REINFORCE_RATIO,
  } = cfg;

  if (action === 'stations/found') {
    const body = await readJsonBody(req);
    if (!hasStar(ctx.universe.universe_seed, gx, gy)) {
      sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
      return true;
    }
    const rawOwner = String(body.player_name ?? '').trim().slice(0, 32);
    if (!rawOwner) {
      sendJson(res, 400, { ok: false, error: 'Missing player_name', ...getClockInfo() });
      return true;
    }
    const owner = rawOwner;
    const lagrangeId = String(body.lagrange_id || '').trim().slice(0, 64);
    const stnName = String(body.name || `${owner}'s Station`).replace(/[\r\n\t]/g, ' ').trim().slice(0, 32);
    const lpMatch = lagrangeId.match(/^lp_([1-9]\d?)_L[1245]$/);
    if (!lpMatch || Number(lpMatch[1]) > 15) {
      sendJson(res, 400, { ok: false, error: `Invalid planet lagrange_id: ${lagrangeId || '(empty)'}`, ...getClockInfo() });
      return true;
    }
    const sys = getOrCreateSystem(gx, gy);
    const existing = sys.stations.find((st) => st.lagrange_id === lagrangeId);
    if (existing) {
      sendJson(res, 409, { ok: false, error: 'A station is already anchored at this Lagrange point', station: existing, ...getClockInfo() });
      return true;
    }
    const coreSpec = STATION_SPECS.core_hub || { build_duration_sec: 15.0 };
    const nowSec = Date.now() / 1000;
    const station = {
      id: `stn_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
      name: stnName || `${owner}'s Station`,
      owner,
      lagrange_id: lagrangeId,
      created_at_sec: nowSec,
      last_fuel_tick_sec: nowSec,
      vault: { iron: 0, titanium: 0, crystal: 0 },
      fuel: 120.0,
      modules: [
        {
          id: `mod_core_${Date.now()}`,
          type: 'core_hub',
          cell_x: 0,
          cell_y: 0,
          rot: 0,
          owner,
          build_started_sec: nowSec,
          build_duration_sec: Number(coreSpec.build_duration_sec || 15.0),
        },
      ],
    };
    sys.stations.push(station);
    saveSystem(gx, gy, sys);
    wsRooms.notifySystemDirty(gx, gy, 'station_found');
    sendJson(res, 201, { ok: true, station, system: sys, ...getClockInfo() });
    return true;
  }

  if (action === 'stations/build') {
    const body = await readJsonBody(req);
    if (!hasStar(ctx.universe.universe_seed, gx, gy)) {
      sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
      return true;
    }
    const owner = String(body.player_name || 'Pilot').slice(0, 32);
    const stationId = String(body.station_id || '');
    const modType = String(body.type || 'corridor');
    const cellX = Number.parseInt(body.cell_x ?? 0, 10);
    const cellY = Number.parseInt(body.cell_y ?? 0, 10);
    const rot = ((Number.parseInt(body.rot ?? 0, 10) % 4) + 4) % 4;
    if (!STATION_SPECS[modType] || modType === 'core_hub') {
      sendJson(res, 400, { ok: false, error: `Invalid station module type: ${modType}`, ...getClockInfo() });
      return true;
    }
    if (!Number.isFinite(cellX) || !Number.isFinite(cellY) || Math.abs(cellX) > 12 || Math.abs(cellY) > 12) {
      sendJson(res, 400, { ok: false, error: 'Module coordinates out of station build bounds', ...getClockInfo() });
      return true;
    }
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    const station = (sys?.stations || []).find((st) => st.id === stationId);
    if (!station) {
      sendJson(res, 404, { ok: false, error: 'Station not found', ...getClockInfo() });
      return true;
    }
    if (station.is_npc) {
      sendJson(res, 403, { ok: false, error: 'Cannot modify an NPC faction station', ...getClockInfo() });
      return true;
    }
    const stOwnerBuild = String(station.owner || '').trim().toLowerCase();
    const reqBuilder = String(body.player_name || '').trim().toLowerCase();
    if (stOwnerBuild && reqBuilder !== stOwnerBuild) {
      sendJson(res, 403, { ok: false, error: `Only station owner ${station.owner} can attach modules`, ...getClockInfo() });
      return true;
    }
    station.modules ||= [];
    if (station.modules.length >= 80) {
      sendJson(res, 409, { ok: false, error: 'Station module structural limit reached (80 modules max)', ...getClockInfo() });
      return true;
    }
    const placement = validateStationModulePlacement(station, modType, cellX, cellY, rot, STATION_SPECS);
    if (!placement.ok) {
      sendJson(res, placement.status || 400, { ok: false, error: placement.error, ...getClockInfo() });
      return true;
    }
    const spec = STATION_SPECS[modType];
    const nowSec = Date.now() / 1000;
    const paidWithKit = Boolean(body.paid_with_kit);
    // Atomic server-side Station Vault deduction if client drew ore from Station Vault!
    const vSpend = body.vault_spend && typeof body.vault_spend === 'object' ? body.vault_spend : null;
    if (vSpend && !paidWithKit) {
      station.vault ||= { iron: 0, titanium: 0, crystal: 0 };
      const spFe = Math.max(0, Math.trunc(Number(vSpend.iron || 0) || 0));
      const spTi = Math.max(0, Math.trunc(Number(vSpend.titanium || 0) || 0));
      const spCry = Math.max(0, Math.trunc(Number(vSpend.crystal || 0) || 0));
      if (
        spFe > Math.floor(Number(station.vault.iron || 0)) ||
        spTi > Math.floor(Number(station.vault.titanium || 0)) ||
        spCry > Math.floor(Number(station.vault.crystal || 0))
      ) {
        sendJson(res, 402, { ok: false, error: 'Insufficient Station Vault ore for module construction', ...getClockInfo() });
        return true;
      }
      station.vault.iron = Math.max(0, Math.floor(Number(station.vault.iron || 0)) - spFe);
      station.vault.titanium = Math.max(0, Math.floor(Number(station.vault.titanium || 0)) - spTi);
      station.vault.crystal = Math.max(0, Math.floor(Number(station.vault.crystal || 0)) - spCry);
    }
    const mod = {
      id: `mod_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
      type: modType,
      cell_x: cellX,
      cell_y: cellY,
      rot: placement.rot,
      owner,
      paid_with_kit: paidWithKit,
      build_started_sec: nowSec,
      build_duration_sec: Number(spec.build_duration_sec || 15.0),
    };
    station.modules.push(mod);
    saveSystem(gx, gy, sys);
    wsRooms.notifySystemDirty(gx, gy, 'station_build');
    sendJson(res, 201, { ok: true, module: mod, station, system: sys, ...getClockInfo() });
    return true;
  }

  if (action === 'stations/remove') {
    const body = await readJsonBody(req);
    const stationId = String(body.station_id || '');
    const moduleId = String(body.module_id || '');
    const requester = String(body.player_name || '').trim().toLowerCase();
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    const station = (sys?.stations || []).find((st) => st.id === stationId);
    if (!station) {
      sendJson(res, 404, { ok: false, error: 'Station not found', ...getClockInfo() });
      return true;
    }
    if (station.is_npc) {
      sendJson(res, 403, { ok: false, error: 'Cannot salvage modules from an NPC faction station', ...getClockInfo() });
      return true;
    }
    const stOwner = String(station.owner || '').trim().toLowerCase();
    if (stOwner && requester !== stOwner) {
      sendJson(res, 403, { ok: false, error: `Only station owner ${station.owner} can salvage modules`, ...getClockInfo() });
      return true;
    }
    const salvCheck = canSalvageStationModule(station, moduleId, STATION_SPECS);
    if (!salvCheck.ok) {
      sendJson(res, salvCheck.status || 400, { ok: false, error: salvCheck.error, ...getClockInfo() });
      return true;
    }
    const idx = (station.modules || []).findIndex((m) => m.id === moduleId);
    const [removed] = station.modules.splice(idx, 1);
    if (station.interior_components && typeof station.interior_components === 'object') {
      const prefix = `${moduleId}:`;
      for (const ck of Object.keys(station.interior_components)) {
        if (ck.startsWith(prefix)) delete station.interior_components[ck];
      }
    }
    // Cleanly unberth any Citadel clamped to a salvaged Capital Berth so it never hangs on a ghost module!
    if (removed && removed.type === 'citadel_berth' && Array.isArray(sys.carriers)) {
      for (const car of sys.carriers) {
        if (car.berthed_station_id === stationId && car.berthed_module_id === moduleId) {
          car.berthed_station_id = '';
          car.berthed_module_id = '';
        }
      }
    }
    saveSystem(gx, gy, sys);
    wsRooms.notifySystemDirty(gx, gy, 'station_remove');
    sendJson(res, 200, { ok: true, removed, station, system: sys, ...getClockInfo() });
    return true;
  }

  if (action === 'stations/interior-install') {
    const body = await readJsonBody(req);
    const txId = String(body.tx_id || '').trim().slice(0, 80);
    const stationId = String(body.station_id || '');
    const moduleId = String(body.module_id || '');
    const slotIndex = Number.parseInt(body.slot_index ?? -1, 10);
    const compType = String(body.component_type || body.type || '');
    const owner = String(body.player_name || '').trim().slice(0, 32);
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    const station = (sys?.stations || []).find((st) => st.id === stationId);
    if (!station) {
      sendJson(res, 404, { ok: false, error: 'Station not found', ...getClockInfo() });
      return true;
    }
    if (station.is_npc) {
      sendJson(res, 403, { ok: false, error: 'Cannot modify an NPC faction station interior', ...getClockInfo() });
      return true;
    }
    const stOwnerInt = String(station.owner || '').trim().toLowerCase();
    if (stOwnerInt && owner.toLowerCase() !== stOwnerInt) {
      sendJson(res, 403, { ok: false, error: `Only station owner ${station.owner} can install interior components`, ...getClockInfo() });
      return true;
    }
    const scopedTxInt = txId ? `station_interior_install:${gx},${gy}:${stationId}:${owner.toLowerCase()}:${txId}` : '';
    if (scopedTxInt && typeof ctx.store?.getProcessedTx === 'function') {
      const cached = ctx.store.getProcessedTx(scopedTxInt);
      if (cached) {
        sendJson(res, 200, { ...cached, station, system: sys, replayed: true, ...getClockInfo() });
        return true;
      }
    }
    const compSpec = INTERIOR_COMPONENTS[compType];
    if (!compSpec) {
      sendJson(res, 400, { ok: false, error: 'Unknown interior component', ...getClockInfo() });
      return true;
    }
    const mod = (station.modules || []).find((m) => m.id === moduleId);
    if (!mod) {
      sendJson(res, 404, { ok: false, error: 'Station module not found', ...getClockInfo() });
      return true;
    }
    const nowSecInt = Date.now() / 1000;
    const modDur = Math.max(0.01, Number(mod.build_duration_sec ?? 0));
    const modProg = mod.build_started_sec == null ? 1.0 : Math.min(1.0, Math.max(0.0, (nowSecInt - Number(mod.build_started_sec)) / modDur));
    if (modProg < 1.0) {
      sendJson(res, 409, { ok: false, error: 'Cannot install interior components while module is still under construction', ...getClockInfo() });
      return true;
    }
    const modSpec = STATION_SPECS[mod.type] || {};
    const intMeta = modSpec.interior || {};
    const maxSlots = Number(intMeta.internal_slots || 0);
    if (!Number.isFinite(slotIndex) || slotIndex < 0 || slotIndex >= maxSlots) {
      sendJson(res, 400, { ok: false, error: 'Invalid interior slot index', ...getClockInfo() });
      return true;
    }
    const roomTheme = ROOM_THEMES[intMeta.room_type || ''] || {};
    const allowed = Array.isArray(roomTheme.allowed_categories) ? roomTheme.allowed_categories : [];
    if (allowed.length > 0 && !allowed.includes(compSpec.category)) {
      sendJson(res, 400, { ok: false, error: 'Component category incompatible with this room', ...getClockInfo() });
      return true;
    }
    station.interior_components ||= {};
    const slotKey = `${moduleId}:${slotIndex}`;
    if (station.interior_components[slotKey]) {
      sendJson(res, 409, { ok: false, error: 'Interior slot is already occupied', ...getClockInfo() });
      return true;
    }
    const vSpendInt = body.vault_spend && typeof body.vault_spend === 'object' ? body.vault_spend : null;
    if (vSpendInt) {
      station.vault ||= { iron: 0, titanium: 0, crystal: 0 };
      const spFe = Math.max(0, Math.trunc(Number(vSpendInt.iron || 0) || 0));
      const spTi = Math.max(0, Math.trunc(Number(vSpendInt.titanium || 0) || 0));
      const spCry = Math.max(0, Math.trunc(Number(vSpendInt.crystal || 0) || 0));
      if (
        spFe > Math.floor(Number(station.vault.iron || 0)) ||
        spTi > Math.floor(Number(station.vault.titanium || 0)) ||
        spCry > Math.floor(Number(station.vault.crystal || 0))
      ) {
        sendJson(res, 402, { ok: false, error: 'Insufficient Station Vault ore for interior installation', ...getClockInfo() });
        return true;
      }
      station.vault.iron = Math.max(0, Math.floor(Number(station.vault.iron || 0)) - spFe);
      station.vault.titanium = Math.max(0, Math.floor(Number(station.vault.titanium || 0)) - spTi);
      station.vault.crystal = Math.max(0, Math.floor(Number(station.vault.crystal || 0)) - spCry);
    }
    const entry = {
      type: compType,
      module_id: moduleId,
      slot_index: slotIndex,
      installed_by: owner || 'Pilot',
      installed_at_sec: Date.now() / 1000,
    };
    station.interior_components[slotKey] = entry;
    const respPayload = { ok: true, tx_id: txId || undefined, slot_key: slotKey, component: entry, station, system: sys };
    if (scopedTxInt && typeof ctx.store?.commitStationTransferAtomic === 'function') {
      ctx.store.commitStationTransferAtomic(ctx.universe, `${gx},${gy}`, sys, '', null, scopedTxInt, respPayload);
    } else {
      saveSystem(gx, gy, sys);
    }
    wsRooms.notifySystemDirty(gx, gy, 'station_interior_install');
    sendJson(res, 200, { ...respPayload, ...getClockInfo() });
    return true;
  }

  if (action === 'stations/interior-remove') {
    const body = await readJsonBody(req);
    const stationId = String(body.station_id || '');
    const moduleId = String(body.module_id || '');
    const slotIndex = Number.parseInt(body.slot_index ?? -1, 10);
    const requester = String(body.player_name || '').trim().toLowerCase();
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    const station = (sys?.stations || []).find((st) => st.id === stationId);
    if (!station) {
      sendJson(res, 404, { ok: false, error: 'Station not found', ...getClockInfo() });
      return true;
    }
    if (station.is_npc) {
      sendJson(res, 403, { ok: false, error: 'Cannot modify an NPC faction station interior', ...getClockInfo() });
      return true;
    }
    const stOwnerIntRem = String(station.owner || '').trim().toLowerCase();
    if (stOwnerIntRem && requester !== stOwnerIntRem) {
      sendJson(res, 403, { ok: false, error: `Only station owner ${station.owner} can remove interior components`, ...getClockInfo() });
      return true;
    }
    station.interior_components ||= {};
    const slotKey = `${moduleId}:${slotIndex}`;
    const removed = station.interior_components[slotKey];
    if (!removed) {
      sendJson(res, 404, { ok: false, error: 'No component installed in slot', ...getClockInfo() });
      return true;
    }
    delete station.interior_components[slotKey];
    saveSystem(gx, gy, sys);
    wsRooms.notifySystemDirty(gx, gy, 'station_interior_remove');
    sendJson(res, 200, { ok: true, removed, station, system: sys, ...getClockInfo() });
    return true;
  }

  if (action === 'stations/research') {
    const body = await readJsonBody(req);
    const txId = String(body.tx_id || '').trim().slice(0, 80);
    const stationId = String(body.station_id || '');
    const researchId = String(body.research_id || '');
    const owner = String(body.player_name || '').trim().slice(0, 32);
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    const station = (sys?.stations || []).find((st) => st.id === stationId);
    if (!station) {
      sendJson(res, 404, { ok: false, error: 'Station not found', ...getClockInfo() });
      return true;
    }
    if (station.is_npc) {
      sendJson(res, 403, { ok: false, error: 'Cannot authorize research on an NPC faction station', ...getClockInfo() });
      return true;
    }
    const stOwnerRes = String(station.owner || '').trim().toLowerCase();
    if (stOwnerRes && owner.toLowerCase() !== stOwnerRes) {
      sendJson(res, 403, { ok: false, error: `Only station owner ${station.owner} can authorize station research`, ...getClockInfo() });
      return true;
    }
    const scopedTxRes = txId ? `station_research:${gx},${gy}:${stationId}:${owner.toLowerCase()}:${txId}` : '';
    if (scopedTxRes && typeof ctx.store?.getProcessedTx === 'function') {
      const cached = ctx.store.getProcessedTx(scopedTxRes);
      if (cached) {
        sendJson(res, 200, { ...cached, station, system: sys, replayed: true, ...getClockInfo() });
        return true;
      }
    }
    const rSpec = STATION_RESEARCH[researchId];
    if (!rSpec) {
      sendJson(res, 400, { ok: false, error: 'Unknown station research id', ...getClockInfo() });
      return true;
    }
    station.research ||= {};
    const curRank = Number(station.research[researchId] || 0);
    const maxRank = Number(rSpec.max_rank || 3);
    if (curRank >= maxRank) {
      sendJson(res, 409, { ok: false, error: 'Research already at maximum rank', ...getClockInfo() });
      return true;
    }
    const nextRank = curRank + 1;
    const vSpendRes = body.vault_spend && typeof body.vault_spend === 'object' ? body.vault_spend : null;
    if (vSpendRes) {
      station.vault ||= { iron: 0, titanium: 0, crystal: 0 };
      const spFe = Math.max(0, Math.trunc(Number(vSpendRes.iron || 0) || 0));
      const spTi = Math.max(0, Math.trunc(Number(vSpendRes.titanium || 0) || 0));
      const spCry = Math.max(0, Math.trunc(Number(vSpendRes.crystal || 0) || 0));
      if (
        spFe > Math.floor(Number(station.vault.iron || 0)) ||
        spTi > Math.floor(Number(station.vault.titanium || 0)) ||
        spCry > Math.floor(Number(station.vault.crystal || 0))
      ) {
        sendJson(res, 402, { ok: false, error: 'Insufficient Station Vault ore for station research', ...getClockInfo() });
        return true;
      }
      station.vault.iron = Math.max(0, Math.floor(Number(station.vault.iron || 0)) - spFe);
      station.vault.titanium = Math.max(0, Math.floor(Number(station.vault.titanium || 0)) - spTi);
      station.vault.crystal = Math.max(0, Math.floor(Number(station.vault.crystal || 0)) - spCry);
    }
    station.research[researchId] = nextRank;
    station.last_research_by = owner || 'Pilot';
    const respPayload = { ok: true, tx_id: txId || undefined, research_id: researchId, rank: nextRank, station, system: sys };
    if (scopedTxRes && typeof ctx.store?.commitStationTransferAtomic === 'function') {
      ctx.store.commitStationTransferAtomic(ctx.universe, `${gx},${gy}`, sys, '', null, scopedTxRes, respPayload);
    } else {
      saveSystem(gx, gy, sys);
    }
    wsRooms.notifySystemDirty(gx, gy, 'station_research');
    sendJson(res, 200, { ...respPayload, ...getClockInfo() });
    return true;
  }

  if (action === 'stations/transfer') {
    const body = await readJsonBody(req);
    const txId = String(body.tx_id || '').trim().slice(0, 80);
    const stationId = String(body.station_id || '');
    const requester = String(body.player_name || '').trim().toLowerCase();
    const playerId = String(body.player_id || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48);
    const sourceHold = String(body.source_hold || '') === 'carrier_vault' ? 'carrier_vault' : 'inventory';
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    const station = (sys?.stations || []).find((st) => st.id === stationId);
    if (!station) {
      sendJson(res, 404, { ok: false, error: 'Station not found', ...getClockInfo() });
      return true;
    }
    if (station.is_npc) {
      sendJson(res, 403, { ok: false, error: 'Cannot access an NPC faction Station Vault directly', ...getClockInfo() });
      return true;
    }
    const stOwnerXfer = String(station.owner || '').trim().toLowerCase();
    if (stOwnerXfer && requester !== stOwnerXfer) {
      sendJson(res, 403, { ok: false, error: `Only station owner ${station.owner} can access this Station Vault`, ...getClockInfo() });
      return true;
    }
    const scopedTxXfer = txId ? `station_transfer:${gx},${gy}:${stationId}:${requester}:${txId}` : '';
    if (scopedTxXfer && typeof ctx.store.getProcessedTx === 'function') {
      const cached = ctx.store.getProcessedTx(scopedTxXfer);
      if (cached) {
        sendJson(res, 200, { ...cached, station, system: sys, replayed: true, ...getClockInfo() });
        return true;
      }
    }
    // Guard against cross-player vault drain via forged player_id!
    const rawProf = (playerId && ctx.universe.players && ctx.universe.players[playerId]) ? ctx.universe.players[playerId] : null;
    if (rawProf) {
      const profName = String(rawProf.player_name || '').trim().toLowerCase();
      if (profName && requester && profName !== requester) {
        sendJson(res, 403, { ok: false, error: 'player_id does not match requesting pilot', ...getClockInfo() });
        return true;
      }
    }
    const nowSec = Date.now() / 1000;
    const stats = computeStationStats(station, nowSec, cfg);
    const elapsedMin = Math.max(0, (nowSec - Number(station.last_fuel_tick_sec || nowSec)) / 60);
    if (stats.netPower >= 0 && stats.fuelPerMin > 0 && elapsedMin > 0) {
      station.fuel = Math.min(stats.fuelCap, Number(station.fuel || 0) + elapsedMin * stats.fuelPerMin);
    }
    station.last_fuel_tick_sec = nowSec;
    station.vault ||= { iron: 0, titanium: 0, crystal: 0 };

    const safeInt = (v) => {
      const n = Number(v);
      return Number.isFinite(n) ? Math.trunc(n) : 0;
    };
    const safeFloat = (v) => {
      const n = Number(v);
      return Number.isFinite(n) ? n : 0;
    };
    const dIron = safeInt(body.delta_iron);
    const dTi = safeInt(body.delta_titanium);
    const dCry = safeInt(body.delta_crystal);
    const dFuel = safeFloat(body.delta_fuel);

    // Atomic player-side ledger sync inside the exact same SQLite transaction!
    // Block ore/fuel minting: positive deposits MUST come from a registered player profile!
    const prof = (playerId && ctx.universe.players && ctx.universe.players[playerId]) ? ctx.universe.players[playerId] : null;
    if ((dIron > 0 || dTi > 0 || dCry > 0 || dFuel > 0) && !prof) {
      sendJson(res, 400, { ok: false, error: 'Registered player_id required to deposit ore or fuel into Station Vault', ...getClockInfo() });
      return true;
    }
    const pHold = prof ? (prof[sourceHold] && typeof prof[sourceHold] === 'object' ? prof[sourceHold] : (prof[sourceHold] = { iron: 0, titanium: 0, crystal: 0 })) : null;

    const curUsed = safeInt(station.vault.iron) + safeInt(station.vault.titanium) + safeInt(station.vault.crystal);
    const applyOre = (key, delta, free) => {
      const cur = Math.max(0, safeInt(station.vault[key]));
      if (delta > 0) {
        const maxFromPlayer = pHold ? Math.max(0, safeInt(pHold[key])) : 0;
        const add = Math.min(delta, maxFromPlayer, Math.max(0, free));
        station.vault[key] = cur + add;
        if (pHold) pHold[key] = Math.max(0, safeInt(pHold[key]) - add);
        return add;
      }
      const take = Math.min(-delta, cur);
      station.vault[key] = cur - take;
      if (pHold) pHold[key] = Math.max(0, safeInt(pHold[key]) + take);
      return -take;
    };
    let freeSpace = Math.max(0, stats.vaultCap - curUsed);
    const aIron = applyOre('iron', dIron, freeSpace);
    freeSpace -= aIron;
    const aTi = applyOre('titanium', dTi, freeSpace);
    freeSpace -= aTi;
    const aCry = applyOre('crystal', dCry, freeSpace);

    const curFuel = Math.max(0, Number.isFinite(Number(station.fuel)) ? Number(station.fuel) : 0);
    let aFuel = 0;
    if (dFuel > 0) {
      const maxShipFuel = (prof && Number.isFinite(Number(prof.fuel))) ? Math.max(0, Number(prof.fuel)) : 600;
      const clampedDepFuel = Math.min(dFuel, maxShipFuel, 600);
      aFuel = Math.min(clampedDepFuel, Math.max(0, stats.fuelCap - curFuel));
      station.fuel = curFuel + aFuel;
      if (prof && Number.isFinite(Number(prof.fuel))) {
        prof.fuel = Math.max(0, Number(prof.fuel) - aFuel);
      }
    } else if (dFuel < 0) {
      aFuel = -Math.min(-dFuel, curFuel);
      station.fuel = curFuel + aFuel;
      if (prof && Number.isFinite(Number(prof.fuel))) {
        prof.fuel = Number(prof.fuel) + (-aFuel);
      }
    }
    if (prof) {
      prof.saved_at_sec = nowSec;
    }
    const respPayload = {
      ok: true,
      tx_id: txId || undefined,
      applied: { iron: aIron, titanium: aTi, crystal: aCry, fuel: aFuel },
      station,
      system: sys,
    };
    if (typeof ctx.store.commitStationTransferAtomic === 'function') {
      ctx.store.commitStationTransferAtomic(ctx.universe, `${gx},${gy}`, sys, prof ? playerId : '', prof, scopedTxXfer, respPayload);
    } else {
      saveSystem(gx, gy, sys);
      if (prof) savePlayer(playerId, prof);
    }
    wsRooms.notifySystemDirty(gx, gy, 'station_transfer');
    sendJson(res, 200, {
      ...respPayload,
      ...getClockInfo(),
    });
    return true;
  }

  if (action === 'logistics/assign') {
    const body = await readJsonBody(req);
    const owner = String(body.player_name || 'Pilot').slice(0, 32);
    const shipType = String(body.ship_type || 'fuel_tanker');
    const sourceBodyIndex = Number.parseInt(body.source_body_index ?? -1, 10);
    const destType = String(body.dest_type || 'station') === 'carrier' ? 'carrier' : 'station';
    const destStationId = String(body.dest_station_id || '').slice(0, 64);
    const spec = LOGISTICS_SPECS[shipType];
    if (!spec) {
      sendJson(res, 400, { ok: false, error: `Invalid logistics ship_type: ${shipType}`, ...getClockInfo() });
      return true;
    }
    if (!Number.isFinite(sourceBodyIndex) || sourceBodyIndex < 1 || sourceBodyIndex > 15) {
      sendJson(res, 400, { ok: false, error: 'Invalid source_body_index', ...getClockInfo() });
      return true;
    }
    if (!hasStar(ctx.universe.universe_seed, gx, gy)) {
      sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
      return true;
    }
    const sys = getOrCreateSystem(gx, gy);
    sys.logistics_routes ||= [];
    const myCount = sys.logistics_routes.filter((r) => String(r.owner || '').toLowerCase() === owner.toLowerCase()).length;
    if (myCount >= MAX_LOGISTICS_PER_SYSTEM) {
      sendJson(res, 409, { ok: false, error: `Max ${MAX_LOGISTICS_PER_SYSTEM} active logistics ships per pilot in this sector`, ...getClockInfo() });
      return true;
    }
    if (destType === 'station' && !sys.stations.some((st) => st.id === destStationId)) {
      sendJson(res, 404, { ok: false, error: 'Destination station not found', ...getClockInfo() });
      return true;
    }
    const cycleSec = Number(spec.cycle_sec || 42.0);
    const nowSec = Date.now() / 1000;
    const route = {
      id: `log_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
      owner,
      ship_type: shipType,
      source_body_index: sourceBodyIndex,
      dest_type: destType,
      dest_station_id: destType === 'station' ? destStationId : '',
      cycle_sec: cycleSec,
      phase_offset_sec: Number(((sys.logistics_routes.length * (cycleSec / 6)) % cycleSec).toFixed(2)),
      created_at_sec: nowSec,
    };
    sys.logistics_routes.push(route);
    saveSystem(gx, gy, sys);
    wsRooms.notifySystemDirty(gx, gy, 'logistics_assign');
    sendJson(res, 201, { ok: true, route, system: sys, ...getClockInfo() });
    return true;
  }

  if (action === 'logistics/remove') {
    const body = await readJsonBody(req);
    const routeId = String(body.route_id || '');
    const requester = String(body.player_name || '').trim().toLowerCase();
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    if (!sys || !Array.isArray(sys.logistics_routes)) {
      sendJson(res, 404, { ok: false, error: 'Logistics route not found', ...getClockInfo() });
      return true;
    }
    const idx = sys.logistics_routes.findIndex((r) => r.id === routeId);
    if (idx < 0) {
      sendJson(res, 404, { ok: false, error: 'Logistics route not found', ...getClockInfo() });
      return true;
    }
    if (sys.logistics_routes[idx].is_npc) {
      sendJson(res, 403, { ok: false, error: 'Cannot recall an NPC faction logistics ship', ...getClockInfo() });
      return true;
    }
    const routeOwner = String(sys.logistics_routes[idx].owner || '').trim().toLowerCase();
    if (routeOwner && requester !== routeOwner) {
      sendJson(res, 403, { ok: false, error: 'Only the route owner can recall this logistics ship', ...getClockInfo() });
      return true;
    }
    const [removed] = sys.logistics_routes.splice(idx, 1);
    saveSystem(gx, gy, sys);
    wsRooms.notifySystemDirty(gx, gy, 'logistics_remove');
    sendJson(res, 200, { ok: true, removed, system: sys, ...getClockInfo() });
    return true;
  }

  if (action === 'stations/damage') {
    if (!hasStar(ctx.universe.universe_seed, gx, gy)) {
      sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
      return true;
    }
    const body = await readJsonBody(req);
    const stationId = String(body.station_id || '');
    const rawDmg = Number(body.damage);
    if (!Number.isFinite(rawDmg) || rawDmg < 0) {
      sendJson(res, 400, { ok: false, error: 'Invalid non-finite or negative damage value', ...getClockInfo() });
      return true;
    }
    const dmg = Math.max(0, Math.min(120, rawDmg));
    const aggId = String(body.aggressor_id || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48);
    const aggName = String(body.aggressor_name || 'Attacker').slice(0, 32);
    if (aggId && ctx.universe.players && ctx.universe.players[aggId]) {
      const regName = String(ctx.universe.players[aggId].player_name || '').trim().toLowerCase();
      if (regName && !regName.startsWith('pilot-') && aggName.trim().toLowerCase() !== regName) {
        sendJson(res, 403, { ok: false, error: 'Aggressor callsign does not match player_id', ...getClockInfo() });
        return true;
      }
    }
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    const st = (sys?.stations || []).find((s) => s.id === stationId);
    if (!st) {
      sendJson(res, 404, { ok: false, error: 'Station not found', ...getClockInfo() });
      return true;
    }
    const nowSec = Date.now() / 1000;
    const maxShield = STATION_BASE_SHIELD + (st.modules || []).length * 45;
    if (typeof st.shield_hp !== 'number' || !Number.isFinite(st.shield_hp)) st.shield_hp = maxShield;
    if (typeof st.reinforcement_until_sec !== 'number') st.reinforcement_until_sec = 0;

    if (dmg <= 0 || st.reinforcement_until_sec > nowSec) {
      sendJson(res, 200, {
        ok: true,
        reinforced: st.reinforcement_until_sec > nowSec,
        reinforcement_remaining_sec: Math.max(0, Math.round(st.reinforcement_until_sec - nowSec)),
        shield_hp: st.shield_hp,
        max_shield: maxShield,
        station: st,
        ...getClockInfo(),
      });
      return true;
    }

    st.shield_hp = Math.max(0, st.shield_hp - dmg);
    let triggeredReinforce = false;
    if (st.reinforcement_armed !== false && st.shield_hp <= maxShield * STATION_REINFORCE_RATIO) {
      st.reinforcement_until_sec = nowSec + STATION_REINFORCE_DUR_SEC;
      st.reinforcement_armed = false;
      st.shield_hp = Math.round(maxShield * STATION_REINFORCE_RATIO);
      triggeredReinforce = true;
    }
    const secInfo = computeSystemSecurity(gx, gy, sys, nowSec, cfg);
    if (secInfo.monitored && dmg > 0 && aggId) {
      sys.security_logs ||= [];
      const dupDmgSec = sys.security_logs.some(
        (l) => l.type === 'station_assault' && l.aggressor_id === aggId && l.station_name === String(st.name || 'Station') && (nowSec - Number(l.time_sec || 0)) < 3.0
      );
      if (!dupDmgSec) {
        const rule = INCIDENT_RULES.station_assault || { label: 'Station Assault', standing_delta: -28, bounty_add: 650, criminal_sec: 300 };
        const prof = getOrInitPlayerRecord(aggId, aggName);
        prof.standing = Math.max(-100, Math.min(100, Math.round(Number(prof.standing || 0) + Number(rule.standing_delta || -28))));
        prof.bounty_cr = Math.max(0, Math.round(Number(prof.bounty_cr || 0) + Number(rule.bounty_add || 650)));
        prof.criminal_until_sec = Math.max(Number(prof.criminal_until_sec || 0), nowSec + Number(rule.criminal_sec || 300));
        prof.sec_offenses = Number(prof.sec_offenses || 0) + 1;
        prof.saved_at_sec = nowSec;
        savePlayer(aggId, prof);
        sys.security_logs.unshift({
          id: `sec_${Date.now()}_${Math.floor(Math.random() * 10000)}`,
          time_sec: nowSec,
          type: 'station_assault',
          label: String(rule.label || 'Station Assault'),
          aggressor_id: aggId,
          aggressor_name: aggName,
          victim_name: String(st.name || 'Station'),
          station_name: String(st.name || 'Station'),
          bounty_added: Number(rule.bounty_add || 650),
          standing_delta: Number(rule.standing_delta || -28),
          sec_rating: secInfo.rating,
        });
        if (sys.security_logs.length > MAX_SECURITY_LOGS) sys.security_logs.length = MAX_SECURITY_LOGS;
      }
    }
    saveSystem(gx, gy, sys);
    wsRooms.notifySystemDirty(gx, gy, 'station_damage');
    sendJson(res, 200, {
      ok: true,
      reinforced: st.reinforcement_until_sec > nowSec,
      triggered_reinforcement: triggeredReinforce,
      reinforcement_remaining_sec: Math.max(0, Math.round(st.reinforcement_until_sec - nowSec)),
      shield_hp: st.shield_hp,
      max_shield: maxShield,
      station: st,
      system: sys,
      ...getClockInfo(),
    });
    return true;
  }

  // Post-Siege Station Shield Repair (open to ANY docked pilot EXCEPT Criminal / Outlaw rated pilots;
  // future rating-based station service restrictions will plug into this same security check).
  if (action === 'stations/repair') {
    if (!hasStar(ctx.universe.universe_seed, gx, gy)) {
      sendJson(res, 400, { ok: false, error: 'No star system exists at these coordinates', ...getClockInfo() });
      return true;
    }
    const body = await readJsonBody(req);
    const stationId = String(body.station_id || '');
    const playerId = String(body.player_id || '').replace(/[^a-zA-Z0-9_-]/g, '').slice(0, 48);
    const playerName = String(body.player_name || '').trim().slice(0, 32);
    const useVault = Boolean(body.use_vault);
    const sandbox = Boolean(body.sandbox);
    if (!playerName) {
      sendJson(res, 400, { ok: false, error: 'Missing pilot identity for station repair', ...getClockInfo() });
      return true;
    }
    const sys = ctx.universe.systems?.[`${gx},${gy}`];
    const st = (sys?.stations || []).find((s) => s.id === stationId);
    if (!st) {
      sendJson(res, 404, { ok: false, error: 'Station not found', ...getClockInfo() });
      return true;
    }
    const nowSec = Date.now() / 1000;
    const isProfCriminal = (p) =>
      Boolean(p) && (
        Number(p.criminal_until_sec || 0) > nowSec ||
        Number(p.bounty_cr || 0) > 0 ||
        Number(p.standing || 0) <= -60
      );
    let crimBlocked = false;
    if (playerId && ctx.universe.players && ctx.universe.players[playerId]) {
      crimBlocked = isProfCriminal(ctx.universe.players[playerId]);
    }
    if (!crimBlocked && ctx.universe.players) {
      const pnameLower = playerName.toLowerCase();
      for (const p of Object.values(ctx.universe.players)) {
        if (String(p?.player_name || '').trim().toLowerCase() === pnameLower && isProfCriminal(p)) {
          crimBlocked = true;
          break;
        }
      }
    }
    if (crimBlocked) {
      sendJson(res, 403, {
        ok: false,
        error: 'Criminal / Outlaw pilots cannot access Station Repair services',
        criminal_blocked: true,
        ...getClockInfo(),
      });
      return true;
    }
    const maxShield = STATION_BASE_SHIELD + (st.modules || []).length * 45;
    if (typeof st.shield_hp !== 'number' || !Number.isFinite(st.shield_hp)) st.shield_hp = maxShield;
    const missingHp = Math.max(0, maxShield - st.shield_hp);
    if (missingHp <= 0.5) {
      sendJson(res, 200, {
        ok: true,
        already_full: true,
        repaired_hp: 0,
        vault_iron_spent: 0,
        vault_ti_spent: 0,
        hold_iron_spent: 0,
        hold_ti_spent: 0,
        shield_hp: maxShield,
        max_shield: maxShield,
        station: st,
        system: sys,
        ...getClockInfo(),
      });
      return true;
    }
    const repProf = (playerId && ctx.universe.players && ctx.universe.players[playerId]) ? ctx.universe.players[playerId] : null;
    if (repProf) {
      const rpName = String(repProf.player_name || '').trim().toLowerCase();
      if (rpName && rpName !== playerName.toLowerCase()) {
        sendJson(res, 403, { ok: false, error: 'Repair player_id does not match requesting pilot', ...getClockInfo() });
        return true;
      }
    }
    const effectiveSandbox = Boolean(sandbox && repProf && repProf.sandbox_mode);
    const needOre = effectiveSandbox ? 0 : Math.max(1, Math.ceil(missingHp / 50));
    const isOwner = !st.is_npc && String(st.owner || '').trim().toLowerCase() === playerName.toLowerCase();
    st.vault ||= { iron: 0, titanium: 0, crystal: 0 };
    let vFeSpent = 0;
    let vTiSpent = 0;
    if (!effectiveSandbox && useVault && isOwner) {
      vFeSpent = Math.min(needOre, Math.max(0, Math.floor(Number(st.vault.iron || 0))));
      vTiSpent = Math.min(needOre, Math.max(0, Math.floor(Number(st.vault.titanium || 0))));
    }
    const hFeNeeded = Math.max(0, needOre - vFeSpent);
    const hTiNeeded = Math.max(0, needOre - vTiSpent);
    if (!effectiveSandbox && (hFeNeeded > 0 || hTiNeeded > 0)) {
      if (!repProf) {
        sendJson(res, 400, { ok: false, error: 'Registered player_id required to fund station repair from ship hold', ...getClockInfo() });
        return true;
      }
      repProf.inventory ||= { iron: 0, titanium: 0, crystal: 0 };
      const pFe = Math.max(0, Math.floor(Number(repProf.inventory.iron || 0)));
      const pTi = Math.max(0, Math.floor(Number(repProf.inventory.titanium || 0)));
      if (pFe < hFeNeeded || pTi < hTiNeeded) {
        sendJson(res, 402, {
          ok: false,
          error: `Insufficient ore in hold for station repair (need Fe:${hFeNeeded} Ti:${hTiNeeded})`,
          ...getClockInfo(),
        });
        return true;
      }
      repProf.inventory.iron = pFe - hFeNeeded;
      repProf.inventory.titanium = pTi - hTiNeeded;
      repProf.saved_at_sec = nowSec;
      savePlayer(playerId, repProf);
    }
    if (vFeSpent > 0 || vTiSpent > 0) {
      st.vault.iron = Math.max(0, Math.floor(Number(st.vault.iron || 0)) - vFeSpent);
      st.vault.titanium = Math.max(0, Math.floor(Number(st.vault.titanium || 0)) - vTiSpent);
    }
    st.shield_hp = maxShield;
    st.reinforcement_armed = true;
    if (isOwner || Number(st.reinforcement_until_sec || 0) <= nowSec) {
      st.reinforcement_until_sec = 0;
    }
    saveSystem(gx, gy, sys);
    wsRooms.notifySystemDirty(gx, gy, 'station_repair');
    sendJson(res, 200, {
      ok: true,
      repaired_hp: Math.round(missingHp),
      repaired_by: playerName,
      vault_iron_spent: vFeSpent,
      vault_ti_spent: vTiSpent,
      hold_iron_spent: hFeNeeded,
      hold_ti_spent: hTiNeeded,
      shield_hp: st.shield_hp,
      max_shield: maxShield,
      reinforced: Number(st.reinforcement_until_sec || 0) > nowSec,
      station: st,
      system: sys,
      ...getClockInfo(),
    });
    return true;
  }

  return false;
}
