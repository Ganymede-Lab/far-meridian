// Shared pure server domain math: Station stats, System Security, Alien Factions & Outpost Ledgers.
// Single source of truth used across /api/universe, /api/system, stations/transfer, and stations/damage.

export function computeStationStats(station, nowSec, cfg) {
  const { STATION_SPECS, INTERIOR_COMPONENTS, STATION_RESEARCH } = cfg;
  let netPower = 0;
  let security = 0;
  let vaultCap = 0;
  let fuelCap = 0;
  let fuelPerMin = 0;
  let jumpGates = 0;

  for (const m of station?.modules || []) {
    const done = nowSec >= Number(m.build_started_sec || 0) + Number(m.build_duration_sec || 0);
    if (!done) continue;
    const sp = STATION_SPECS[m.type];
    if (!sp) continue;
    netPower += Number(sp.power || 0);
    security += Number(sp.security || 0);
    vaultCap += Number(sp.vault_cap || 0);
    fuelCap += Number(sp.fuel_cap || 0);
    fuelPerMin += Number(sp.fuel_per_min || 0);
    if (sp.is_jump_gate) jumpGates += 1;
  }

  let fuelSynthMult = 1.0;
  let comfortScore = 0;
  for (const comp of Object.values(station?.interior_components || {})) {
    const csp = comp && INTERIOR_COMPONENTS[comp.type];
    if (!csp) continue;
    netPower += Number(csp.power_bonus || 0);
    security += Number(csp.security_bonus || 0);
    vaultCap += Number(csp.vault_bonus || 0);
    fuelSynthMult += Number(csp.fuel_synth_pct || 0);
    comfortScore += Number(csp.comfort_bonus || 0);
  }

  fuelSynthMult += Math.min(0.40, comfortScore * 0.02);
  const prodRank = Number(station?.research?.production_overdrive || 0);
  const prodSpec = STATION_RESEARCH.production_overdrive || {};
  fuelSynthMult += prodRank * Number(prodSpec.fuel_synth_pct_per_rank || 0.25);
  fuelPerMin *= fuelSynthMult;

  const defLv = Number(station?.research?.defense_grid ?? station?.research?.aegis_defense ?? 0);
  const effectiveSecurity = netPower >= 0 ? security + defLv * 2 : 0;

  return {
    netPower,
    security,
    effectiveSecurity,
    vaultCap,
    fuelCap,
    fuelPerMin,
    comfortScore,
    jumpGates: netPower >= 0 ? jumpGates : 0,
  };
}

export function computeSystemFaction(gx, gy, cfg) {
  const { FACTIONS_CFG, FACTIONS_MAP } = cfg;
  const minLy = Number(FACTIONS_CFG.frontier_min_ly ?? 4.0);
  const distLy = Math.hypot(Number(gx || 0), Number(gy || 0));
  if (distLy < minLy) return { present: false };
  let fkey = 'vexari';
  if (gx >= 0 && gy <= 1) fkey = 'vexari';
  else if (gx < 0 && gy <= 0) fkey = 'kethril';
  else fkey = 'aurelian';
  const fd = FACTIONS_MAP[fkey];
  if (!fd) return { present: false };
  return {
    ...fd,
    present: true,
    danger_level: Math.max(1, Math.min(5, 1 + Math.floor((distLy - minLy) * 0.45))),
  };
}

export function computeSystemSecurity(gx, gy, sys, nowSec, cfg) {
  const { SECURITY_CFG, SECURITY_ZONES } = cfg;
  const distLy = Math.hypot(Number(gx || 0), Number(gy || 0));
  const coreMax = Number(SECURITY_CFG.zone_radii?.core_max_ly ?? 2.5);
  const lowMax = Number(SECURITY_CFG.zone_radii?.low_sec_max_ly ?? 5.5);
  let baseRating = 0.0;
  if (distLy <= coreMax) {
    baseRating = 1.0 - (distLy / Math.max(0.1, coreMax)) * 0.2;
  } else if (distLy <= lowMax) {
    baseRating = 0.7 - ((distLy - coreMax) / Math.max(0.1, lowMax - coreMax)) * 0.3;
  } else {
    baseRating = Math.max(0.0, 0.3 - ((distLy - lowMax) / 6.0) * 0.3);
  }
  let stationSecurity = 0;
  for (const st of sys?.stations || []) {
    stationSecurity += computeStationStats(st, nowSec, cfg).effectiveSecurity;
  }
  const perPt = Number(SECURITY_CFG.station_security_boost_per_point ?? 0.045);
  const maxBoost = Number(SECURITY_CFG.station_security_max_boost ?? 0.45);
  const stationBoost = Math.min(maxBoost, stationSecurity * perPt);
  const rating = Number(Math.min(1.0, Math.max(0.0, baseRating + stationBoost)).toFixed(2));
  const playerMonThreshold = Number(SECURITY_CFG.player_monitored_threshold ?? 6);
  let zoneId = 'frontier_lawless';
  let playerMonitored = false;
  if (distLy <= coreMax) {
    zoneId = 'core_monitored';
  } else if (distLy <= lowMax || stationSecurity >= playerMonThreshold) {
    zoneId = 'low_sec';
    playerMonitored = stationSecurity >= playerMonThreshold;
  }
  const zDef = SECURITY_ZONES[zoneId] || SECURITY_ZONES.frontier_lawless || {};
  return {
    rating,
    base_rating: Number(baseRating.toFixed(2)),
    station_security: stationSecurity,
    station_boost: Number(stationBoost.toFixed(2)),
    zone_id: zoneId,
    label: playerMonitored && distLy > lowMax ? 'PLAYER-MONITORED' : String(zDef.label || 'LAWLESS FRONTIER'),
    pvp_allowed: Boolean(zDef.pvp_allowed ?? true),
    patrol_enforced: Boolean(zDef.patrol_enforced ?? false) || stationSecurity > 0,
    monitored: zoneId !== 'frontier_lawless' || stationSecurity > 0,
    player_monitored: playerMonitored,
  };
}

const POWER_GRID_RADIUS_TILES = 12;

export function getBodyRates(sys, bodyIndex, cfg) {
  const { BUILDING_SPECS, BASE_ORE_CAP, BASE_FUEL_CAP } = cfg;
  const bodyOps = (sys.outposts || []).filter((o) => Number(o.body_index) === Number(bodyIndex));
  const r2 = POWER_GRID_RADIUS_TILES * POWER_GRID_RADIUS_TILES;
  const solars = [];
  for (let i = 0; i < bodyOps.length; i++) {
    if (bodyOps[i].type === 'solar_array') {
      solars.push({ x: Number(bodyOps[i].tile_x || 0), y: Number(bodyOps[i].tile_y || 0) });
    }
  }
  const solarComp = new Array(solars.length).fill(-1);
  const clusters = [];
  const perSolarPwr = Number((BUILDING_SPECS.solar_array || {}).power || 3);
  for (let si = 0; si < solars.length; si++) {
    if (solarComp[si] >= 0) continue;
    const cid = clusters.length;
    const q = [si];
    solarComp[si] = cid;
    let cnt = 0;
    while (q.length > 0) {
      const cur = q.shift();
      cnt++;
      for (let sj = 0; sj < solars.length; sj++) {
        if (solarComp[sj] >= 0) continue;
        const dx = solars[sj].x - solars[cur].x;
        const dy = solars[sj].y - solars[cur].y;
        if (dx * dx + dy * dy <= r2) {
          solarComp[sj] = cid;
          q.push(sj);
        }
      }
    }
    clusters.push({ netPower: cnt * perSolarPwr });
  }
  const bldgCluster = new Array(bodyOps.length).fill(-1);
  for (let i = 0; i < bodyOps.length; i++) {
    const o = bodyOps[i];
    const spec = BUILDING_SPECS[o.type] || BUILDING_SPECS.solar_array;
    if (o.type === 'solar_array' || Number(spec.power || 0) >= 0) continue;
    let bestCid = -1;
    let bestD2 = r2 + 0.001;
    for (let si = 0; si < solars.length; si++) {
      const dx = Number(o.tile_x || 0) - solars[si].x;
      const dy = Number(o.tile_y || 0) - solars[si].y;
      const d2 = dx * dx + dy * dy;
      if (d2 <= r2 && d2 < bestD2) {
        bestD2 = d2;
        bestCid = solarComp[si];
      }
    }
    bldgCluster[i] = bestCid;
    if (bestCid >= 0) clusters[bestCid].netPower += Number(spec.power || 0);
  }

  let netPower = 0;
  let orePerMin = 0;
  let fuelPerMin = 0;
  let oreCap = BASE_ORE_CAP;
  let fuelCap = BASE_FUEL_CAP;
  let moduleCount = 0;
  let hasPoweredWarpRelay = false;
  for (let i = 0; i < bodyOps.length; i++) {
    const o = bodyOps[i];
    const spec = BUILDING_SPECS[o.type] || BUILDING_SPECS.solar_array;
    const pVal = Number(spec.power || 0);
    netPower += pVal;
    oreCap += Number(spec.ore_cap || 0);
    fuelCap += Number(spec.fuel_cap || 0);
    moduleCount += 1;
    const isPowered = pVal >= 0 || (bldgCluster[i] >= 0 && clusters[bldgCluster[i]].netPower >= 0);
    if (isPowered) {
      orePerMin += Number(spec.ore_per_min || 0);
      fuelPerMin += Number(spec.fuel_per_min || 0);
      if (o.type === 'warp_relay') hasPoweredWarpRelay = true;
    }
  }
  return { netPower, orePerMin, fuelPerMin, oreCap, fuelCap, moduleCount, hasPoweredWarpRelay };
}

export function getBodyProductionSnapshot(sys, bodyIndex, nowSec, cfg) {
  sys.outpost_ledgers ||= {};
  const bKey = String(bodyIndex);
  const rates = getBodyRates(sys, bodyIndex, cfg);
  const ledger = sys.outpost_ledgers[bKey] || {
    body_index: Number(bodyIndex),
    last_collected_at_sec: nowSec,
    stored_ore: 0,
    stored_fuel: 0,
  };
  let pendingOre = Number(ledger.stored_ore || 0);
  let pendingFuel = Number(ledger.stored_fuel || 0);
  if (rates.moduleCount > 0 && (rates.orePerMin > 0 || rates.fuelPerMin > 0)) {
    const elapsedMin = Math.max(0, (nowSec - Number(ledger.last_collected_at_sec || nowSec)) / 60);
    pendingOre += elapsedMin * rates.orePerMin;
    pendingFuel += elapsedMin * rates.fuelPerMin;
  }
  pendingOre = Math.max(0, Math.min(rates.oreCap, pendingOre));
  pendingFuel = Math.max(0, Math.min(rates.fuelCap, pendingFuel));
  return {
    body_index: Number(bodyIndex),
    last_collected_at_sec: Number(ledger.last_collected_at_sec || nowSec),
    stored_ore: Number(ledger.stored_ore || 0),
    stored_fuel: Number(ledger.stored_fuel || 0),
    pending_ore: pendingOre,
    pending_fuel: pendingFuel,
    ore_cap: rates.oreCap,
    fuel_cap: rates.fuelCap,
    net_power: rates.netPower,
    ore_per_min: rates.orePerMin,
    fuel_per_min: rates.fuelPerMin,
    module_count: rates.moduleCount,
    has_powered_warp_relay: rates.hasPoweredWarpRelay,
  };
}

export function bankBodyLedger(sys, bodyIndex, nowSec, cfg) {
  const snap = getBodyProductionSnapshot(sys, bodyIndex, nowSec, cfg);
  sys.outpost_ledgers ||= {};
  sys.outpost_ledgers[String(bodyIndex)] = {
    body_index: Number(bodyIndex),
    last_collected_at_sec: Math.max(Number(snap.last_collected_at_sec || 0), nowSec),
    stored_ore: snap.pending_ore,
    stored_fuel: snap.pending_fuel,
  };
  return sys.outpost_ledgers[String(bodyIndex)];
}

export function getSystemPendingTotals(sys, nowSec, cfg) {
  const bodyIndices = new Set((sys.outposts || []).map((o) => Number(o.body_index)));
  let totalOre = 0;
  let totalFuel = 0;
  let warpRelayBody = -1;
  for (const bi of bodyIndices) {
    const snap = getBodyProductionSnapshot(sys, bi, nowSec, cfg);
    totalOre += Math.floor(snap.pending_ore);
    totalFuel += Math.floor(snap.pending_fuel);
    if (snap.has_powered_warp_relay && warpRelayBody < 0) {
      warpRelayBody = bi;
    }
  }
  return { pending_ore_total: totalOre, pending_fuel_total: totalFuel, warp_relay_body: warpRelayBody };
}

const STATION_DIR_VECS = [
  [1, 0],
  [0, 1],
  [-1, 0],
  [0, -1],
];

export function getStationModuleClearanceCells(modType, cellX, cellY, rot, stationSpecs) {
  const sp = stationSpecs?.[modType] || {};
  const cFwd = Number(sp.clearance_fwd || 0);
  const cSide = Number(sp.clearance_side || 0);
  if (cFwd <= 0 && cSide <= 0) return [];
  const wdir = ((Number(rot || 0) % 4) + 4) % 4;
  const fwd = STATION_DIR_VECS[wdir];
  const perp = STATION_DIR_VECS[(wdir + 1) % 4];
  const out = [];
  if (cFwd > 0) {
    for (let f = 1; f <= cFwd; f++) {
      for (let s = -cSide; s <= cSide; s++) {
        out.push([cellX + fwd[0] * f + perp[0] * s, cellY + fwd[1] * f + perp[1] * s]);
      }
    }
  } else if (cSide > 0) {
    const px = cellX + perp[0];
    const py = cellY + perp[1];
    const nx = cellX - perp[0];
    const ny = cellY - perp[1];
    const sideSign = nx * nx + ny * ny > px * px + py * py ? -1 : 1;
    for (let s = 1; s <= cSide; s++) {
      out.push([cellX + perp[0] * (sideSign * s), cellY + perp[1] * (sideSign * s)]);
    }
  }
  return out;
}

export function validateStationModulePlacement(station, modType, cellX, cellY, reqRot, stationSpecs) {
  const sp = stationSpecs?.[modType];
  if (!sp || modType === 'core_hub') {
    return { ok: false, status: 400, error: `Invalid station module type: ${modType}` };
  }
  if (!Number.isInteger(cellX) || !Number.isInteger(cellY) || Math.abs(cellX) > 16 || Math.abs(cellY) > 16) {
    return { ok: false, status: 400, error: 'Invalid or out-of-bounds station cell coordinates' };
  }
  const mods = Array.isArray(station?.modules) ? station.modules : [];
  if (mods.length >= 96) {
    return { ok: false, status: 409, error: 'Station has reached maximum 96-module structural cap' };
  }
  const occ = new Map();
  for (const m of mods) {
    occ.set(`${Number(m.cell_x)},${Number(m.cell_y)}`, m);
  }
  const targetKey = `${cellX},${cellY}`;
  if (occ.has(targetKey)) {
    return { ok: false, status: 409, error: 'Socket cell is already occupied' };
  }

  // Build reserved exterior clearance map from all existing bays/berths/gates/drydocks
  const reserved = new Map();
  for (const m of mods) {
    const cells = getStationModuleClearanceCells(m.type, Number(m.cell_x), Number(m.cell_y), Number(m.rot || 0), stationSpecs);
    const lbl = String(stationSpecs?.[m.type]?.name || m.type);
    for (const [rx, ry] of cells) {
      reserved.set(`${rx},${ry}`, lbl);
    }
  }
  if (reserved.has(targetKey)) {
    return { ok: false, status: 409, error: `Blocked by ${reserved.get(targetKey)} exterior clearance zone` };
  }

  // Collect ALL adjacent candidate parents exposing a socket into (cellX, cellY), preferring reqRot!
  const allowedParents = Array.isArray(sp.allowed_parents) ? sp.allowed_parents : [];
  const normReqRot = ((Number(reqRot || 0) % 4) + 4) % 4;
  const candidates = [];
  let rejectedParentName = '';
  for (const m of mods) {
    const pSp = stationSpecs?.[m.type] || {};
    const mRot = ((Number(m.rot || 0) % 4) + 4) % 4;
    for (const sdirRaw of pSp.sockets || []) {
      const wdir = (mRot + Number(sdirRaw)) % 4;
      const [dx, dy] = STATION_DIR_VECS[wdir];
      if (Number(m.cell_x) + dx === cellX && Number(m.cell_y) + dy === cellY) {
        if (allowedParents.length === 0 || allowedParents.includes(m.type)) {
          candidates.push({ parent: m, rot: wdir });
        } else {
          rejectedParentName = String(pSp.name || m.type);
        }
      }
    }
  }
  if (candidates.length === 0) {
    if (rejectedParentName) {
      return { ok: false, status: 400, error: `Cannot snap ${sp.name || modType} onto ${rejectedParentName}` };
    }
    return { ok: false, status: 400, error: 'Target cell is not an open build socket' };
  }
  // Prefer candidate whose outward direction matches reqRot first
  candidates.sort((a, b) => (a.rot === normReqRot ? -1 : (b.rot === normReqRot ? 1 : 0)));

  let lastBlockErr = '';
  for (const cand of candidates) {
    const matchedRot = cand.rot;
    let blocked = false;
    const newClr = getStationModuleClearanceCells(modType, cellX, cellY, matchedRot, stationSpecs);
    for (const [cx, cy] of newClr) {
      const ck = `${cx},${cy}`;
      if (occ.has(ck)) {
        lastBlockErr = `${sp.name || modType} requires clear exterior docking/exit space ahead`;
        blocked = true;
        break;
      }
      if (reserved.has(ck)) {
        lastBlockErr = `${sp.name || modType} exterior clearance overlaps ${reserved.get(ck)} docking pocket`;
        blocked = true;
        break;
      }
    }
    if (!blocked && sp.role === 'terminal_bay') {
      const perp = STATION_DIR_VECS[(matchedRot + 1) % 4];
      const sa = occ.get(`${cellX + perp[0]},${cellY + perp[1]}`);
      const sb = occ.get(`${cellX - perp[0]},${cellY - perp[1]}`);
      if (
        (sa && stationSpecs?.[sa.type]?.role === 'terminal_bay') ||
        (sb && stationSpecs?.[sb.type]?.role === 'terminal_bay')
      ) {
        lastBlockErr = `${sp.name || modType} cannot be placed directly beside another exterior bay`;
        blocked = true;
      }
    }
    if (!blocked) {
      return { ok: true, rot: matchedRot };
    }
  }
  return { ok: false, status: 409, error: lastBlockErr || 'Blocked by exterior clearance zone' };
}

export function canSalvageStationModule(station, moduleId, stationSpecs = null) {
  const mods = Array.isArray(station?.modules) ? station.modules : [];
  let coreKey = '';
  const remaining = new Map();
  let foundTarget = false;
  for (const m of mods) {
    if (m.id === moduleId) {
      if (m.type === 'core_hub') return { ok: false, status: 400, error: 'Cannot salvage the Station Core Hub' };
      foundTarget = true;
      continue;
    }
    const k = `${Number(m.cell_x)},${Number(m.cell_y)}`;
    remaining.set(k, m);
    if (m.type === 'core_hub') coreKey = k;
  }
  if (!foundTarget) return { ok: false, status: 404, error: 'Module not found' };
  if (!coreKey || remaining.size <= 1) return { ok: true };

  // Build adjacency strictly from exposed socket connections when stationSpecs is provided (fallback 4-neighbor if omitted)
  const getExposedDirs = (mod) => {
    if (!stationSpecs || !stationSpecs[mod.type]) return [0, 1, 2, 3];
    const sp = stationSpecs[mod.type];
    const mRot = ((Number(mod.rot || 0) % 4) + 4) % 4;
    const dirs = new Set();
    // Every non-core module always connects back toward its parent (-mRot -> (mRot + 2) % 4) plus its own forward sockets
    if (mod.type !== 'core_hub') dirs.add((mRot + 2) % 4);
    for (const sdirRaw of sp.sockets || []) {
      dirs.add((mRot + Number(sdirRaw)) % 4);
    }
    return Array.from(dirs);
  };

  const visited = new Set([coreKey]);
  const q = [coreKey];
  while (q.length > 0) {
    const curKey = q.shift();
    const curMod = remaining.get(curKey);
    const cx = Number(curMod.cell_x);
    const cy = Number(curMod.cell_y);
    const curDirs = getExposedDirs(curMod);
    for (const d of curDirs) {
      const [dx, dy] = STATION_DIR_VECS[d];
      const nk = `${cx + dx},${cy + dy}`;
      if (!remaining.has(nk) || visited.has(nk)) continue;
      const nMod = remaining.get(nk);
      const nDirs = getExposedDirs(nMod);
      if (nDirs.includes((d + 2) % 4)) {
        visited.add(nk);
        q.push(nk);
      }
    }
  }
  if (visited.size < remaining.size) {
    return { ok: false, status: 409, error: 'Cannot salvage load-bearing connector — salvage outer modules first' };
  }
  return { ok: true };
}

// ---------------------------------------------------------------------------
// Bit-exact Godot 4.x UniverseGenerator.hash_coords + has_star parity (PCG32)
// Ensures server-side NPC factions & summaries ONLY target real visible stars!
// ---------------------------------------------------------------------------
const PCG_MASK64 = (1n << 64n) - 1n;
const PCG_MULT64 = 6364136223846793005n;
const GODOT_PCG_INC = ((1442695040888963407n << 1n) | 1n) & PCG_MASK64;

export function hashCoords(baseSeed, a, b = 0, c = 0) {
  const safeI = (v) => {
    const n = Number(v);
    return Number.isFinite(n) && Math.abs(n) <= 2147483647 ? Math.trunc(n) : 0;
  };
  let h = BigInt.asIntN(64, BigInt(safeI(baseSeed)));
  h = BigInt.asIntN(64, (h * 1103515245n + 12345n) ^ (BigInt(safeI(a)) * 73856093n));
  h = BigInt.asIntN(64, (h * 1103515245n + 12345n) ^ (BigInt(safeI(b)) * 19349663n));
  h = BigInt.asIntN(64, (h * 1103515245n + 12345n) ^ (BigInt(safeI(c)) * 83492791n));
  const absH = h < 0n ? -h : h;
  return Number(absH & 0x7fffffffn);
}

function pcg32Next(rng) {
  const old = rng.state;
  rng.state = (old * PCG_MULT64 + rng.inc) & PCG_MASK64;
  const x = Number(((old >> 18n) ^ old) >> 27n) >>> 0;
  const r = Number(old >> 59n) & 31;
  return ((x >>> r) | (x << ((-r) & 31))) >>> 0;
}

export function hasStar(universeSeed, gx, gy) {
  const ngx = Number(gx);
  const ngy = Number(gy);
  if (!Number.isSafeInteger(ngx) || !Number.isSafeInteger(ngy) || Math.abs(ngx) > 5000 || Math.abs(ngy) > 5000) return false;
  const igx = Math.trunc(ngx);
  const igy = Math.trunc(ngy);
  if (igx === 0 && igy === 0) return true;
  const rng = { state: 0n, inc: GODOT_PCG_INC };
  pcg32Next(rng);
  rng.state = (rng.state + BigInt.asUintN(64, BigInt(hashCoords(universeSeed, igx, igy, 101)))) & PCG_MASK64;
  pcg32Next(rng);
  const proto = pcg32Next(rng);
  if (proto === 0) return true;
  const clz = Math.clz32(proto);
  const r2 = (pcg32Next(rng) | 0x80000001) >>> 0;
  return (Math.fround(r2) * Math.pow(2, -32 - clz)) < 0.44;
}
