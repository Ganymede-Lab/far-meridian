// Lazy universal-clock Living NPC Faction growth engine (0 LLM tokens, ~0 idle CPU).
// Sparse frontier sectors grow at 10-15% of normal player pace, strictly capped at
// 1 Lagrange Space Station (<= 8 modules) + <= 4 Planetary Outposts + <= 2 Logistics Couriers.

import { hasStar, validateStationModulePlacement } from './world_math.mjs';

function hash32(seed, gx, gy, salt) {
  let h = (Math.imul(seed ^ salt, 0x9e3779b1) ^ Math.imul(gx, 0x85ebca6b) ^ Math.imul(gy, 0xc2b2ae35)) >>> 0;
  h ^= h >>> 16;
  h = Math.imul(h, 0x7feb352d) >>> 0;
  h ^= h >>> 15;
  h = Math.imul(h, 0x846ca68b) >>> 0;
  h ^= h >>> 16;
  return h >>> 0;
}

export function evaluateNpcFactionPresence(universeSeed, gx, gy, npcCfg) {
  if (!npcCfg || !npcCfg.factions) return { present: false };
  const igx = Number.parseInt(gx, 10) || 0;
  const igy = Number.parseInt(gy, 10) || 0;
  // Never spawn an NPC faction inside Origin Sector (0,0) or on empty non-star deep-space grid cells!
  if (igx === 0 && igy === 0) return { present: false };
  if (!hasStar(universeSeed, igx, igy)) return { present: false };

  const key = `${igx},${igy}`;
  const anchored = npcCfg.anchored_sectors && npcCfg.anchored_sectors[key];
  if (anchored && npcCfg.factions[anchored.faction_id]) {
    const def = npcCfg.factions[anchored.faction_id];
    return {
      present: true,
      anchored: true,
      faction_id: anchored.faction_id,
      def,
      body_index: Number(anchored.body_index || 1),
      lagrange_id: String(anchored.lagrange_id || `lp_${Number(anchored.body_index || 1)}_L2`),
      initial_age_hours: Number(anchored.initial_age_hours ?? 64.0),
      station_name: String(anchored.station_name || `${def.short_name} ${def.station_suffix}`),
    };
  }

  // Keep player-chosen neighbor (-1, 0) Hyrean free unless anchored; sparse deterministic roll elsewhere
  const roll = (hash32(universeSeed, igx, igy, 0x4e504331) % 10000) / 10000.0;
  const spawnChance = Number(npcCfg.spawn_chance ?? 0.18);
  if (roll >= spawnChance) return { present: false };

  const ids = Object.keys(npcCfg.factions);
  if (ids.length === 0) return { present: false };
  const fIdx = hash32(universeSeed, igx, igy, 0x4e504332) % ids.length;
  const fid = ids[fIdx];
  const def = npcCfg.factions[fid];
  const ageRoll = hash32(universeSeed, igx, igy, 0x4e504333) % 72;
  return {
    present: true,
    anchored: false,
    faction_id: fid,
    def,
    body_index: 1,
    lagrange_id: 'lp_1_L2',
    initial_age_hours: 10.0 + ageRoll, // Organic staggered maturity (Stage 1..3)
    station_name: `${def.short_name} ${def.station_suffix}`,
  };
}

/**
 * Lazily advances an NPC faction's planetary outposts, capped Lagrange Station (<=8 modules),
 * local economy stock, and up to 2 automated logistics couriers at 10-15% of player pace.
 * Returns true if `sys` was modified and should be persisted.
 */
export function advanceNpcFactionSystem(sys, universeSeed, gx, gy, nowSec, cfg) {
  const npcCfg = cfg.NPC_FACTIONS_CFG;
  const pres = evaluateNpcFactionPresence(universeSeed, gx, gy, npcCfg);
  if (!pres.present) return false;

  const def = pres.def;
  const growthRate = Number(npcCfg.growth_rate_mult ?? 0.12);
  const maxOutposts = Number(npcCfg.max_outposts ?? 4);
  const maxMods = Number(npcCfg.max_station_modules ?? 8);
  const maxLogistics = Number(npcCfg.max_logistics_routes ?? 2);
  const th = npcCfg.stage_thresholds_eff_hours || {};
  const tStage1 = Number(th.stage_1_outpost ?? 6.0);
  const tStage2 = Number(th.stage_2_station ?? 24.0);
  const tStage3 = Number(th.stage_3_economy ?? 60.0);

  let changed = false;
  if (!sys.npc_faction || sys.npc_faction.faction_id !== pres.faction_id) {
    sys.npc_faction = {
      faction_id: pres.faction_id,
      name: def.name,
      short_name: def.short_name,
      owner_tag: def.owner_tag,
      color: def.color,
      disposition: def.disposition,
      specialty: def.specialty,
      trade_buy_mults: def.trade_buy_mults || {},
      started_at_sec: nowSec,
      initial_age_hours: pres.initial_age_hours,
      body_index: pres.body_index,
      lagrange_id: pres.lagrange_id,
      stage: 0,
      last_tick_sec: nowSec,
    };
    changed = true;
  }

  const nf = sys.npc_faction;
  const elapsedRealHrs = Math.max(0, (nowSec - Number(nf.started_at_sec || nowSec)) / 3600.0);
  const effHrs = Number(nf.initial_age_hours || 0) + elapsedRealHrs * growthRate;

  const targetStage = effHrs >= tStage3 ? 3 : effHrs >= tStage2 ? 2 : effHrs >= tStage1 ? 1 : 0;
  if (nf.stage !== targetStage) {
    nf.stage = targetStage;
    changed = true;
  }

  const ownerTag = def.owner_tag;
  const bodyIdx = Number(nf.body_index || pres.body_index || 1);

  // Stage 1+: Build up to 5 Planetary Outpost modules on the guaranteed 100%-clear colony apron (y=7, x=9..13)
  // — NEVER overlaps cave_tile (dist >= 5 from (11,9)), rocks, walls, terminal (10,9), or pads (y=9..11)!
  // Includes 2x Solar Arrays so net power stays strictly positive even on -20% Sulfur Smog planets!
  sys.outposts ||= [];
  if (targetStage >= 1) {
    const outpostPlan = [
      { type: 'solar_array', tx: 9, ty: 7 },
      { type: 'solar_array', tx: 10, ty: 7 },
      { type: 'ore_extractor', tx: 11, ty: 7 },
      { type: 'fuel_refinery', tx: 12, ty: 7 },
      { type: 'storage_silo', tx: 13, ty: 7 },
    ];
    const desiredOutposts = Math.min(maxOutposts, 2 + Math.floor((effHrs - tStage1) / 4.0));
    let npcCount = sys.outposts.filter((o) => o.owner === ownerTag && Number(o.body_index) === bodyIdx).length;
    for (let i = 0; i < outpostPlan.length && npcCount < desiredOutposts; i++) {
      const p = outpostPlan[i];
      const occupied = sys.outposts.some(
        (o) => Number(o.body_index) === bodyIdx && Number(o.tile_x) === p.tx && Number(o.tile_y) === p.ty
      );
      if (occupied) continue;
      sys.outposts.push({
        id: `npc_out_${pres.faction_id}_${gx}_${gy}_${i}`,
        body_index: bodyIdx,
        tile_x: p.tx,
        tile_y: p.ty,
        type: p.type,
        owner: ownerTag,
        is_npc: true,
        built_at_sec: nowSec - 120,
      });
      npcCount++;
      changed = true;
    }
  }

  // Stage 2+: Found 1 capped Lagrange Space Station (<= 8 modules) if no player owns that Lagrange point!
  sys.stations ||= [];
  let npcStation = sys.stations.find((st) => st.is_npc && st.npc_faction_id === pres.faction_id);
  if (targetStage >= 2 && !npcStation) {
    const lpId = String(nf.lagrange_id || pres.lagrange_id || `lp_${bodyIdx}_L2`);
    const lpTaken = sys.stations.some((st) => st.lagrange_id === lpId);
    if (!lpTaken) {
      const coreSpec = cfg.STATION_SPECS?.core_hub || { build_duration_sec: 15 };
      npcStation = {
        id: `npc_stn_${pres.faction_id}_${gx}_${gy}`,
        name: pres.station_name,
        owner: ownerTag,
        is_npc: true,
        npc_faction_id: pres.faction_id,
        npc_disposition: def.disposition,
        lagrange_id: lpId,
        created_at_sec: nowSec - 300,
        last_fuel_tick_sec: nowSec,
        vault: { iron: 180, titanium: 75, crystal: 30 },
        fuel: 420.0,
        modules: [
          {
            id: `npc_mod_core_${pres.faction_id}_${gx}_${gy}`,
            type: 'core_hub',
            cell_x: 0,
            cell_y: 0,
            rot: 0,
            owner: ownerTag,
            build_started_sec: nowSec - 300,
            build_duration_sec: Number(coreSpec.build_duration_sec || 15),
          },
        ],
        interior_components: {},
        research: {},
      };
      sys.stations.push(npcStation);
      changed = true;
    }
  }

  if (npcStation && targetStage >= 2) {
    const plan = Array.isArray(def.module_plan) ? def.module_plan : [];
    // Grow ~1 wing every ~5 effective hours (0.12x player pace), strictly capped at maxMods (8 including core)
    const targetModCount = Math.min(maxMods, 1 + Math.min(plan.length, 1 + Math.floor((effHrs - tStage2) / 5.0)));
    npcStation.modules ||= [];
    for (let i = 0; i < plan.length && npcStation.modules.length < targetModCount; i++) {
      const step = plan[i];
      if (!cfg.STATION_SPECS?.[step.type]) continue;
      const exists = npcStation.modules.some(
        (m) => Number(m.cell_x) === Number(step.cell_x) && Number(m.cell_y) === Number(step.cell_y)
      );
      if (exists) continue;
      const placement = validateStationModulePlacement(
        npcStation,
        step.type,
        Number(step.cell_x),
        Number(step.cell_y),
        Number(step.rot || 0),
        cfg.STATION_SPECS
      );
      if (!placement.ok) continue;
      const sp = cfg.STATION_SPECS[step.type];
      npcStation.modules.push({
        id: `npc_mod_${pres.faction_id}_${gx}_${gy}_${i}`,
        type: step.type,
        cell_x: Number(step.cell_x),
        cell_y: Number(step.cell_y),
        rot: placement.rot,
        owner: ownerTag,
        build_started_sec: nowSec - 120,
        build_duration_sec: Number(sp.build_duration_sec || 15),
      });
      changed = true;
    }
  }

  // Stage 3: Mature local economy — up to 2 live Automated Logistics Couriers hauling planet <-> NPC station!
  sys.logistics_routes ||= [];
  if (targetStage >= 3 && npcStation) {
    const npcRoutes = sys.logistics_routes.filter((r) => r.owner === ownerTag);
    const routeSpecs = [
      { ship_type: 'fuel_tanker', phase: 4.0 },
      { ship_type: 'ore_courier', phase: 22.0 },
    ];
    for (let i = 0; i < Math.min(maxLogistics, routeSpecs.length); i++) {
      const rs = routeSpecs[i];
      if (npcRoutes.some((r) => r.ship_type === rs.ship_type)) continue;
      const spec = cfg.LOGISTICS_SPECS?.[rs.ship_type];
      if (!spec) continue;
      sys.logistics_routes.push({
        id: `npc_log_${pres.faction_id}_${gx}_${gy}_${rs.ship_type}`,
        owner: ownerTag,
        is_npc: true,
        ship_type: rs.ship_type,
        source_body_index: bodyIdx,
        dest_type: 'station',
        dest_station_id: npcStation.id,
        cycle_sec: Number(spec.cycle_sec || 42.0),
        phase_offset_sec: rs.phase,
        created_at_sec: nowSec - 120,
      });
      changed = true;
    }
    // Gently stock local economy vault (strictly capped, fractional accumulator avoids rounding starvation & idle DB writes!)
    const dtMin = Math.max(0, (nowSec - Number(nf.last_tick_sec || nowSec)) / 60.0);
    if (dtMin >= 1.0 && npcStation.vault) {
      const curFe = Number(npcStation.vault.iron || 0);
      const curTi = Number(npcStation.vault.titanium || 0);
      const curCry = Number(npcStation.vault.crystal || 0);
      const needStock = curFe < 600 || curTi < 280 || curCry < 120;
      if (needStock) {
        nf._frac ||= { fe: 0, ti: 0, cry: 0 };
        nf._frac.fe += dtMin * 0.6;
        nf._frac.ti += dtMin * 0.25;
        nf._frac.cry += dtMin * 0.1;
        // Advance last_tick_sec in memory whenever _frac accumulates so rapid 60s-100s polls never double-count dtMin!
        nf.last_tick_sec = nowSec;
        const addFe = Math.floor(nf._frac.fe);
        const addTi = Math.floor(nf._frac.ti);
        const addCry = Math.floor(nf._frac.cry);
        if (addFe > 0 || addTi > 0 || addCry > 0) {
          nf._frac.fe -= addFe;
          nf._frac.ti -= addTi;
          nf._frac.cry -= addCry;
          const nextFe = Math.min(600, curFe + addFe);
          const nextTi = Math.min(280, curTi + addTi);
          const nextCry = Math.min(120, curCry + addCry);
          if (nextFe !== curFe || nextTi !== curTi || nextCry !== curCry) {
            npcStation.vault.iron = nextFe;
            npcStation.vault.titanium = nextTi;
            npcStation.vault.crystal = nextCry;
            changed = true;
          }
        }
      }
    }
  }

  if (changed) {
    nf.last_tick_sec = nowSec;
    nf.effective_age_hours = Number(effHrs.toFixed(1));
  }
  return changed;
}
