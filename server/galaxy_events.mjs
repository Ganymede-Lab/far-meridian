import { loadSharedJson } from './data_loader.mjs';

const EVENTS_CFG = loadSharedJson('galaxy_events.json');

const BLOOM_WINDOW_SEC = Number(process.env.BLOOM_WINDOW_SECONDS || EVENTS_CFG.bloom_window_sec || 1200);
const BLOOM_MOD = Number(EVENTS_CFG.bloom_mod || 5);
const BLOOM_YIELD_MULT = Number(EVENTS_CFG.bloom_yield_mult || 2);
const BLOOM_BONUS_CRYSTALS = Number(EVENTS_CFG.bloom_bonus_crystals || 4);
const FLARE_PERIOD_SEC = Number(process.env.FLARE_PERIOD_SECONDS || EVENTS_CFG.flare_period_sec || 210);
const FLARE_WARNING_SEC = Number(EVENTS_CFG.flare_warning_sec || 20);
const FLARE_ACTIVE_SEC = Number(EVENTS_CFG.flare_active_sec || 18);
const WRECK_WINDOW_SEC = Number(process.env.WRECK_WINDOW_SECONDS || EVENTS_CFG.wreck_window_sec || 1200);
const WRECKS_PER_SECTOR = Number(EVENTS_CFG.wrecks_per_sector || 2);

const WRECK_PREFIXES = EVENTS_CFG.wreck_prefixes || ['ISV', 'CSV', 'ARC'];
const WRECK_NAMES = EVENTS_CFG.wreck_names || ['Vanguard', 'Icarus', 'Meridian'];
const WRECK_CLASSES = EVENTS_CFG.wreck_classes || [];

export function hashInt(seed, a = 0, b = 0, c = 0, d = 0) {
  let h = (Number(seed) | 0) ^ 0x9e3779b9;
  const mix = (v) => {
    h = Math.imul(h ^ (Number(v) | 0), 0x85ebca6b);
    h = (h ^ (h >>> 13)) | 0;
  };
  mix(a);
  mix(b);
  mix(c);
  mix(d);
  h = Math.imul(h, 0xc2b2ae35);
  return ((h ^ (h >>> 16)) >>> 0);
}

function hashRangeInt(h, minVal, maxVal) {
  return minVal + (h % (maxVal - minVal + 1));
}

function hashUnit(h) {
  return (h % 100000) / 100000;
}

export function getBloomSchedule(universeSeed, nowSec) {
  const windowId = Math.floor(nowSec / BLOOM_WINDOW_SEC);
  const endsAtSec = (windowId + 1) * BLOOM_WINDOW_SEC;
  const remainingSec = Math.max(0, Math.floor(endsAtSec - nowSec));
  return {
    window_id: windowId,
    window_sec: BLOOM_WINDOW_SEC,
    ends_at_sec: endsAtSec,
    remaining_sec: remainingSec,
    mod: BLOOM_MOD,
    salt: hashInt(universeSeed, windowId, 7711, 0, 0),
  };
}

export function isSectorBlooming(universeSeed, gx, gy, nowSec) {
  const sched = getBloomSchedule(universeSeed, nowSec);
  if (gx === 0 && gy === 0 && sched.window_id % 2 === 0) {
    return true;
  }
  const h = hashInt(universeSeed, gx, gy, sched.window_id, 4242);
  return (h % sched.mod) === 0;
}

export function getSectorBloomInfo(universeSeed, gx, gy, nowSec) {
  const sched = getBloomSchedule(universeSeed, nowSec);
  const active = isSectorBlooming(universeSeed, gx, gy, nowSec);
  return {
    active,
    window_id: sched.window_id,
    remaining_sec: sched.remaining_sec,
    ends_at_sec: sched.ends_at_sec,
    yield_mult: active ? BLOOM_YIELD_MULT : 1,
    bonus_crystals: active ? BLOOM_BONUS_CRYSTALS : 0,
  };
}

export function getSectorSolarFlare(universeSeed, gx, gy, nowSec) {
  const period = Math.max(60, FLARE_PERIOD_SEC);
  const offset = hashInt(universeSeed, gx, gy, 9103, 0) % period;
  const cyclePos = ((nowSec + offset) % period + period) % period;
  const warnStart = period - FLARE_WARNING_SEC - FLARE_ACTIVE_SEC;
  const activeStart = period - FLARE_ACTIVE_SEC;

  let phase = 'calm';
  let phaseRemaining = warnStart - cyclePos;
  let nextFlareIn = activeStart - cyclePos;

  if (cyclePos >= activeStart) {
    phase = 'active';
    phaseRemaining = period - cyclePos;
    nextFlareIn = 0;
  } else if (cyclePos >= warnStart) {
    phase = 'warning';
    phaseRemaining = activeStart - cyclePos;
    nextFlareIn = activeStart - cyclePos;
  }

  return {
    phase,
    phase_remaining_sec: Math.max(0, Math.ceil(phaseRemaining)),
    next_flare_in_sec: Math.max(0, Math.ceil(nextFlareIn)),
    period_sec: period,
    phase_offset_sec: offset,
    warning_sec: FLARE_WARNING_SEC,
    active_sec: FLARE_ACTIVE_SEC,
  };
}

export function getSectorSalvageWrecks(universeSeed, gx, gy, nowSec, claimedMap = {}) {
  const windowId = Math.floor(nowSec / WRECK_WINDOW_SEC);
  const expiresAtSec = (windowId + 1) * WRECK_WINDOW_SEC;
  const wrecks = [];

  for (let slot = 0; slot < WRECKS_PER_SECTOR; slot++) {
    const h0 = hashInt(universeSeed, gx, gy, windowId, 5500 + slot * 37);
    const h1 = hashInt(universeSeed, gx, gy, windowId, 6600 + slot * 53);
    const h2 = hashInt(universeSeed, gx, gy, windowId, 7700 + slot * 71);
    const cls = WRECK_CLASSES[h0 % WRECK_CLASSES.length];
    const pref = WRECK_PREFIXES[(h0 >>> 4) % WRECK_PREFIXES.length];
    const nm = WRECK_NAMES[(h0 >>> 9) % WRECK_NAMES.length];
    const id = `wrk_${gx}_${gy}_${windowId}_${slot}`;
    const orbitRadius = 1280 + slot * 1150 + hashRangeInt(h1, 0, 720);
    const orbitPhase = hashUnit(h2) * Math.PI * 2;
    const angularSpeed = (slot % 2 === 0 ? 1 : -1) * (0.008 + hashUnit(h1 >>> 3) * 0.012);
    const claimed = claimedMap[id] || null;

    wrecks.push({
      id,
      name: `${pref} ${nm}`,
      hull_class: cls.key,
      label: cls.label,
      orbit_radius: orbitRadius,
      orbit_phase: orbitPhase,
      angular_speed: angularSpeed,
      reward_iron: hashRangeInt(h1 >>> 5, cls.iron[0], cls.iron[1]),
      reward_titanium: hashRangeInt(h1 >>> 9, cls.titanium[0], cls.titanium[1]),
      reward_crystal: hashRangeInt(h2 >>> 4, cls.crystal[0], cls.crystal[1]),
      reward_fuel: hashRangeInt(h2 >>> 8, cls.fuel[0], cls.fuel[1]),
      reward_credits: hashRangeInt(h2 >>> 12, cls.credits[0], cls.credits[1]),
      expires_at_sec: expiresAtSec,
      claimed: Boolean(claimed),
      claimed_by: claimed ? claimed.player_name : null,
    });
  }

  return wrecks;
}

export function getSectorEvents(universeSeed, gx, gy, nowSec, claimedMap = {}) {
  return {
    gx,
    gy,
    server_time_sec: nowSec,
    bloom: getSectorBloomInfo(universeSeed, gx, gy, nowSec),
    solar_flare: getSectorSolarFlare(universeSeed, gx, gy, nowSec),
    wrecks: getSectorSalvageWrecks(universeSeed, gx, gy, nowSec, claimedMap),
  };
}

export function pruneClaimedWrecks(claimedMap, nowSec) {
  if (!claimedMap || typeof claimedMap !== 'object') return {};
  for (const [id, rec] of Object.entries(claimedMap)) {
    if (!rec || Number(rec.expires_at_sec || 0) < nowSec - 60) {
      delete claimedMap[id];
    }
  }
  return claimedMap;
}
