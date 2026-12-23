import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));

// Canonical sorted list of gameplay-critical client/data/*.json catalogs (excludes purely cosmetic names.json & sprites.json).
// Identical order & LF-normalized SHA-256 computation runs in Godot (GameCatalog.CATALOG_DIGEST) for bit-exact cross-OS parity!
export const GAMEPLAY_CATALOG_FILES = [
  'biomes.json',
  'buildings.json',
  'economy.json',
  'factions.json',
  'fauna.json',
  'flight_tuning.json',
  'galaxy_events.json',
  'items.json',
  'logistics.json',
  'npc_factions.json',
  'ores.json',
  'progression.json',
  'security.json',
  'ship_weapons.json',
  'ships.json',
  'stars.json',
  'station_interiors.json',
  'station_modules.json',
  'upgrades.json',
];

function resolveDataFile(filename) {
  const candidates = [
    process.env.DATA_DIR ? path.join(process.env.DATA_DIR, filename) : '',
    path.join(__dirname, '..', 'client', 'data', filename),
    path.join(__dirname, '..', 'data', filename),
  ].filter(Boolean);

  for (const p of candidates) {
    if (fs.existsSync(p)) return p;
  }
  throw new Error(`Shared data file not found: ${filename} (checked: ${candidates.join(', ')})`);
}

export function loadSharedJson(filename) {
  const p = resolveDataFile(filename);
  return JSON.parse(fs.readFileSync(p, 'utf8').replace(/^\uFEFF/, ''));
}

export function computeCatalogDigest() {
  const h = crypto.createHash('sha256');
  for (const filename of GAMEPLAY_CATALOG_FILES) {
    const p = resolveDataFile(filename);
    const raw = fs.readFileSync(p, 'utf8').replace(/^\uFEFF/, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    h.update(`${filename}:${raw}\n`, 'utf8');
  }
  return h.digest('hex');
}
