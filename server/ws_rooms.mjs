import crypto from 'node:crypto';

const WS_MAGIC_GUID = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
const MAX_FRAME_BYTES = 64 * 1024;
const MAX_ROOM_MINED_CACHE = 256;
const PING_INTERVAL_MS = 20_000;
const STALE_TIMEOUT_MS = 45_000;

function encodeFrame(opcode, payloadBuf) {
  const payload = Buffer.isBuffer(payloadBuf) ? payloadBuf : Buffer.from(payloadBuf || '');
  const len = payload.length;
  let header;
  if (len < 126) {
    header = Buffer.allocUnsafe(2);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = len;
  } else if (len < 65536) {
    header = Buffer.allocUnsafe(4);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = 126;
    header.writeUInt16BE(len, 2);
  } else {
    header = Buffer.allocUnsafe(10);
    header[0] = 0x80 | (opcode & 0x0f);
    header[1] = 127;
    header.writeBigUInt64BE(BigInt(len), 2);
  }
  return Buffer.concat([header, payload]);
}

function sendRaw(socket, opcode, payloadBuf) {
  if (!socket || socket.destroyed || !socket.writable) return false;
  try {
    socket.write(encodeFrame(opcode, payloadBuf));
    return true;
  } catch {
    return false;
  }
}

function sendJson(socket, obj) {
  return sendRaw(socket, 0x1, Buffer.from(JSON.stringify(obj), 'utf8'));
}

function sanitizeNumber(v, fallback = 0) {
  const n = Number(v);
  return Number.isFinite(n) ? n : fallback;
}

function sanitizeRoomId(raw) {
  const s = String(raw || '').trim().slice(0, 80);
  if (/^(sector|surface|cave):-?\d+,-?\d+(?::-?\d+){0,3}$/.test(s)) {
    return s;
  }
  if (/^station:-?\d+,-?\d+:[a-zA-Z0-9_-]{1,64}$/.test(s)) {
    return s;
  }
  return '';
}

/**
 * Zero-dependency RFC 6455 WebSocket on-demand room manager.
 * Rooms exist only while at least one pilot is connected — empty sectors use 0 CPU.
 */
export function attachWebSocketRooms(httpServer, { getClockInfo, onPresenceTouch, catalogDigest = '', strictCatalog = false, verifyWsJoinAuth = null }) {
  // roomId -> { id, clients: Set<Client>, minedAsteroids: Set<string>, minedCaveNodes: Set<string> }
  const rooms = new Map();
  const allClients = new Set();
  let totalBackpressureDrops = 0;

  function getOrCreateRoom(roomId) {
    let room = rooms.get(roomId);
    if (!room) {
      room = {
        id: roomId,
        clients: new Set(),
        nextJoinSeq: 0,
        minedAsteroids: new Set(),
        minedCaveNodes: new Set(),
        drilledTiles: new Set(),
      };
      rooms.set(roomId, room);
    }
    return room;
  }

  function broadcastToRoom(room, payload, excludeClient = null) {
    if (!room || room.clients.size === 0) return;
    const frame = encodeFrame(0x1, Buffer.from(JSON.stringify(payload), 'utf8'));
    for (const c of Array.from(room.clients)) {
      if (c === excludeClient) continue;
      if (!c.socket || c.socket.destroyed || !c.socket.writable) continue;
      if (c.socket.writableLength > 262144) {
        totalBackpressureDrops++;
        c.consecutiveDrops = (c.consecutiveDrops || 0) + 1;
        if (c.consecutiveDrops >= 400) {
          cleanupClient(c);
        }
        continue; // Backpressure guard for lagging peers during 50-player fleet battles
      }
      c.consecutiveDrops = 0;
      try {
        c.socket.write(frame);
      } catch {
        // Ignore broken pipe; close handler cleans up
      }
    }
  }

  function leaveCurrentRoom(client) {
    if (!client.roomId) return;
    const room = rooms.get(client.roomId);
    const oldRoomId = client.roomId;
    client.roomId = '';
    if (!room) return;

    room.clients.delete(client);
    if (room.clients.size === 0) {
      // On-demand cleanup: empty rooms are deleted immediately (0 idle CPU/memory)
      rooms.delete(oldRoomId);
    } else if (client.peer.player_id) {
      broadcastToRoom(room, {
        type: 'peer_left',
        room: oldRoomId,
        player_id: client.peer.player_id,
        player_name: client.peer.player_name,
      });
    }
  }

  function cleanupClient(client) {
    if (client.closed) return;
    client.closed = true;
    leaveCurrentRoom(client);
    allClients.delete(client);
    try {
      if (!client.socket.destroyed) client.socket.destroy();
    } catch {
      // ignore
    }
  }

  function handleClientMessage(client, text) {
    let msg;
    try {
      msg = JSON.parse(text);
    } catch {
      return;
    }
    if (!msg || typeof msg !== 'object') return;
    client.lastActivityMs = Date.now();

    const type = String(msg.type || '');
    if (type === 'ping') {
      sendJson(client.socket, { type: 'pong', ...getClockInfo() });
      return;
    }

    if (type === 'leave') {
      leaveCurrentRoom(client);
      return;
    }

    if (type === 'join') {
      const roomId = sanitizeRoomId(msg.room);
      if (!roomId) {
        sendJson(client.socket, { type: 'error', message: 'Invalid room id' });
        return;
      }

      // Quick Win #2: Catalog Digest check on WS room join
      if (catalogDigest) {
        const incDigest = String(msg.catalog_digest || '').trim().toLowerCase();
        if ((incDigest && incDigest !== catalogDigest) || (!incDigest && strictCatalog)) {
          sendJson(client.socket, {
            type: 'error',
            code: 426,
            message: 'Catalog digest mismatch — modified or outdated game data',
            expected_digest: catalogDigest,
          });
          return;
        }
      }

      const playerId = String(msg.player_id || client.peer.player_id || `pilot_${client.id}`).slice(0, 48);
      const playerName = String(msg.player_name || client.peer.player_name || 'Pilot').slice(0, 32);

      // Quick Win #1: Verify opaque session_token for token-bound accounts (or when STRICT_AUTH=1)
      if (typeof verifyWsJoinAuth === 'function') {
        const authRes = verifyWsJoinAuth(playerId, playerName, String(msg.token || ''));
        if (!authRes?.ok) {
          sendJson(client.socket, {
            type: 'error',
            code: authRes?.status || 401,
            message: authRes?.error || 'Unauthorized WebSocket join',
          });
          return;
        }
      }
      const gx = Number.parseInt(msg.gx ?? 0, 10) || 0;
      const gy = Number.parseInt(msg.gy ?? 0, 10) || 0;
      const sceneState = String(msg.state || roomId.split(':')[0] || 'space').slice(0, 24);

      if (client.roomId && client.roomId !== roomId) {
        leaveCurrentRoom(client);
      }

      client.peer = {
        player_id: playerId,
        player_name: playerName,
        gx,
        gy,
        state: sceneState,
        ship_class: String(msg.ship_class || 'explorer').slice(0, 24),
        x: sanitizeNumber(msg.x, 0),
        y: sanitizeNumber(msg.y, 0),
        vx: sanitizeNumber(msg.vx, 0),
        vy: sanitizeNumber(msg.vy, 0),
        angle: sanitizeNumber(msg.angle, 0),
        thrusting: Boolean(msg.thrusting),
        reversing: Boolean(msg.reversing),
        mining: Boolean(msg.mining),
        mining_tx: sanitizeNumber(msg.mining_tx, 0),
        mining_ty: sanitizeNumber(msg.mining_ty, 0),
        mining_blocked: Boolean(msg.mining_blocked),
        scooping: Boolean(msg.scooping),
        scoop_body: Number.isFinite(Number.parseInt(msg.scoop_body ?? -1, 10)) ? Number.parseInt(msg.scoop_body ?? -1, 10) : -1,
        supercruise: Boolean(msg.supercruise),
        in_skiff: Boolean(msg.in_skiff),
        on_skiff_deck: Boolean(msg.on_skiff_deck),
        skiff_x: sanitizeNumber(msg.skiff_x, sanitizeNumber(msg.x, 0)),
        skiff_y: sanitizeNumber(msg.skiff_y, sanitizeNumber(msg.y, 0)),
        lightbar: Boolean(msg.lightbar),
        descent_mode: ['reentry', 'ascent', 'pdi'].includes(String(msg.descent_mode || '')) ? String(msg.descent_mode) : '',
        reentry_hot: Boolean(msg.reentry_hot),
        standing: Math.max(-100, Math.min(100, Math.round(sanitizeNumber(msg.standing, 0)))),
        bounty_cr: Math.max(0, Math.round(sanitizeNumber(msg.bounty_cr, 0))),
        criminal: Boolean(msg.criminal),
        updated_at_sec: Date.now() / 1000,
      };

      const room = getOrCreateRoom(roomId);
      const wasInRoom = room.clients.has(client);
      if (!wasInRoom) {
        room.nextJoinSeq = (room.nextJoinSeq || 0) + 1;
        client.peer.host_seq = room.nextJoinSeq;
      }

      // Evict any duplicate stale socket with same player_id in the same room only if player_name matches (prevents session kick!)
      for (const other of Array.from(room.clients)) {
        if (other !== client && other.peer.player_id === playerId) {
          const otherName = String(other.peer.player_name || '').trim().toLowerCase();
          const newName = playerName.trim().toLowerCase();
          if (otherName && newName && otherName !== newName && otherName !== 'pilot') {
            sendJson(client.socket, { type: 'error', message: 'player_id already active under a different callsign' });
            return;
          }
          room.clients.delete(other);
          other.roomId = '';
          cleanupClient(other);
        }
      }

      room.clients.add(client);
      client.roomId = roomId;

      if (typeof onPresenceTouch === 'function') {
        onPresenceTouch({
          player_id: playerId,
          player_name: playerName,
          gx,
          gy,
          state: sceneState === 'sector' ? 'space' : sceneState,
        });
      }

      const peers = [];
      for (const other of room.clients) {
        if (other !== client) {
          peers.push(other.peer);
        }
      }

      sendJson(client.socket, {
        type: 'room_snapshot',
        room: roomId,
        self_host_seq: client.peer.host_seq || 0,
        peers,
        mined_asteroids: Array.from(room.minedAsteroids),
        mined_cave_nodes: Array.from(room.minedCaveNodes),
        drilled_tiles: Array.from(room.drilledTiles || []),
        ...getClockInfo(),
      });

      if (!wasInRoom) {
        broadcastToRoom(
          room,
          {
            type: 'peer_joined',
            room: roomId,
            peer: client.peer,
          },
          client
        );
      }
      return;
    }

    if (type === 'state') {
      if (!client.roomId) return;
      const room = rooms.get(client.roomId);
      if (!room) return;

      if (msg.player_name) {
        client.peer.player_name = String(msg.player_name).slice(0, 32);
      }
      if (msg.ship_class) {
        client.peer.ship_class = String(msg.ship_class).slice(0, 24);
      }
      client.peer.x = sanitizeNumber(msg.x, client.peer.x);
      client.peer.y = sanitizeNumber(msg.y, client.peer.y);
      client.peer.vx = sanitizeNumber(msg.vx, 0);
      client.peer.vy = sanitizeNumber(msg.vy, 0);
      client.peer.angle = sanitizeNumber(msg.angle, client.peer.angle);
      client.peer.thrusting = Boolean(msg.thrusting);
      client.peer.reversing = Boolean(msg.reversing);
      client.peer.mining = Boolean(msg.mining);
      client.peer.mining_tx = sanitizeNumber(msg.mining_tx, 0);
      client.peer.mining_ty = sanitizeNumber(msg.mining_ty, 0);
      client.peer.mining_blocked = Boolean(msg.mining_blocked);
      client.peer.scooping = Boolean(msg.scooping);
      const parsedScoop = Number.parseInt(msg.scoop_body ?? -1, 10);
      client.peer.scoop_body = Number.isFinite(parsedScoop) ? parsedScoop : -1;
      client.peer.supercruise = Boolean(msg.supercruise);
      if (msg.in_skiff !== undefined) client.peer.in_skiff = Boolean(msg.in_skiff);
      if (msg.on_skiff_deck !== undefined) client.peer.on_skiff_deck = Boolean(msg.on_skiff_deck);
      if (msg.skiff_x !== undefined) client.peer.skiff_x = sanitizeNumber(msg.skiff_x, client.peer.x);
      if (msg.skiff_y !== undefined) client.peer.skiff_y = sanitizeNumber(msg.skiff_y, client.peer.y);
      if (msg.lightbar !== undefined) client.peer.lightbar = Boolean(msg.lightbar);
      if (msg.descent_mode !== undefined) {
        const dm = String(msg.descent_mode || '');
        client.peer.descent_mode = ['reentry', 'ascent', 'pdi'].includes(dm) ? dm : '';
      }
      if (msg.reentry_hot !== undefined) client.peer.reentry_hot = Boolean(msg.reentry_hot);
      if (msg.standing !== undefined) client.peer.standing = Math.max(-100, Math.min(100, Math.round(sanitizeNumber(msg.standing, 0))));
      if (msg.bounty_cr !== undefined) client.peer.bounty_cr = Math.max(0, Math.round(sanitizeNumber(msg.bounty_cr, 0)));
      if (msg.criminal !== undefined) client.peer.criminal = Boolean(msg.criminal);
      client.peer.updated_at_sec = Date.now() / 1000;

      if (typeof onPresenceTouch === 'function' && client.peer.player_id) {
        onPresenceTouch({
          player_id: client.peer.player_id,
          player_name: client.peer.player_name,
          gx: client.peer.gx,
          gy: client.peer.gy,
          state: client.peer.state === 'sector' ? 'space' : client.peer.state,
        });
      }

      broadcastToRoom(
        room,
        {
          type: 'peer_state',
          room: client.roomId,
          peer: client.peer,
        },
        client
      );
      return;
    }

    if (type === 'event') {
      if (!client.roomId) return;
      const room = rooms.get(client.roomId);
      if (!room) return;

      const eventType = String(msg.event_type || '').slice(0, 32);
      if (!eventType) return;

      // Per-client event rate guard (400 events/sec ceiling stops malicious WS floods without impacting rapid drills or 50-player dogfights)
      const nowMs = Date.now();
      if (!client.evWinStart || nowMs - client.evWinStart >= 1000) {
        client.evWinStart = nowMs;
        client.evCount = 0;
      }
      client.evCount++;
      if (client.evCount > 400) return;

      const myHostSeq = Number(client.peer.host_seq || 0);
      const isRoomHost = () => {
        for (const other of room.clients) {
          if (other === client) continue;
          const oseq = Number(other.peer.host_seq || 0);
          if (oseq > 0 && oseq < myHostSeq) return false;
        }
        return true;
      };

      const isRegionalHost = (rangePx = 3200) => {
        const mx = Number(client.peer.x) || 0;
        const my = Number(client.peer.y) || 0;
        const r2 = rangePx * rangePx;
        for (const other of room.clients) {
          if (other === client) continue;
          const oseq = Number(other.peer.host_seq || 0);
          if (oseq <= 0 || oseq >= myHostSeq) continue;
          const ox = Number(other.peer.x) || 0;
          const oy = Number(other.peer.y) || 0;
          const nearOrigin = (ox * ox + oy * oy) <= 1.0;
          const d2 = (ox - mx) * (ox - mx) + (oy - my) * (oy - my);
          if (nearOrigin || d2 <= r2) return false;
        }
        return true;
      };

      // Per-client combat damage burst ceiling (prevents 400/s ship_damage instakill floods!)
      if (!client.combatWinStart || nowMs - client.combatWinStart >= 1000) {
        client.combatWinStart = nowMs;
        client.shipDmgCount = 0;
        client.enemyHitCount = 0;
      }

      const clampVec = (vx, vy, maxSpeed) => {
        const mag = Math.hypot(vx, vy);
        if (!Number.isFinite(mag) || mag <= maxSpeed || mag === 0) return [vx, vy];
        const s = maxSpeed / mag;
        return [vx * s, vy * s];
      };

      const out = {
        type: 'room_event',
        room: client.roomId,
        player_id: client.peer.player_id,
        player_name: client.peer.player_name,
        event_type: eventType,
      };

      if (eventType === 'blink') {
        if (!client.roomId.startsWith('sector:')) return;
        out.from_x = sanitizeNumber(msg.from_x, 0);
        out.from_y = sanitizeNumber(msg.from_y, 0);
        out.to_x = sanitizeNumber(msg.to_x, 0);
        out.to_y = sanitizeNumber(msg.to_y, 0);
      } else if (eventType === 'mine_asteroid') {
        if (!client.roomId.startsWith('sector:')) return;
        const asteroidId = String(msg.asteroid_id || '').slice(0, 64);
        if (!asteroidId) return;
        out.asteroid_id = asteroidId;
        if (room.minedAsteroids.size < MAX_ROOM_MINED_CACHE) {
          room.minedAsteroids.add(asteroidId);
        }
      } else if (eventType === 'mine_cave_node') {
        if (!client.roomId.startsWith('cave:') && !client.roomId.startsWith('surface:')) return;
        const nodeId = String(msg.node_id || '').slice(0, 64);
        if (!nodeId) return;
        out.node_id = nodeId;
        if (room.minedCaveNodes.size < MAX_ROOM_MINED_CACHE) {
          room.minedCaveNodes.add(nodeId);
        }
      } else if (eventType === 'station_emote') {
        if (!client.roomId.startsWith('station:')) return;
        out.x = sanitizeNumber(msg.x, 0);
        out.y = sanitizeNumber(msg.y, 0);
        out.text = String(msg.text || '👋 HELLO!').slice(0, 40);
      } else if (eventType === 'blaster_shot') {
        if (!client.roomId.startsWith('surface:') && !client.roomId.startsWith('cave:')) return;
        out.ox = sanitizeNumber(msg.ox, 0);
        out.oy = sanitizeNumber(msg.oy, 0);
        const rdx = sanitizeNumber(msg.dx, 1);
        const rdy = sanitizeNumber(msg.dy, 0);
        const dmag = Math.hypot(rdx, rdy);
        out.dx = dmag > 1e-6 ? Number((rdx / dmag).toFixed(4)) : 1;
        out.dy = dmag > 1e-6 ? Number((rdy / dmag).toFixed(4)) : 0;
        out.weapon = String(msg.weapon || 'pulse_blaster').slice(0, 24);
      } else if (eventType === 'fauna_hit') {
        if (!client.roomId.startsWith('surface:') && !client.roomId.startsWith('cave:')) return;
        client.enemyHitCount = (client.enemyHitCount || 0) + 1;
        if (client.enemyHitCount > 24) return;
        out.id = String(msg.id || '').slice(0, 32);
        out.dmg = Math.min(500, sanitizeNumber(msg.dmg, 0));
        if (!out.id || out.dmg <= 0) return;
      } else if (eventType === 'fauna_kill') {
        if ((!client.roomId.startsWith('surface:') && !client.roomId.startsWith('cave:')) || !isRegionalHost(3200)) return;
        out.id = String(msg.id || '').slice(0, 32);
        out.name = String(msg.name || 'Fauna').slice(0, 32);
        if (!out.id) return;
      } else if (eventType === 'fauna_shot') {
        if ((!client.roomId.startsWith('surface:') && !client.roomId.startsWith('cave:')) || !isRegionalHost(3200)) return;
        out.ox = sanitizeNumber(msg.ox, 0);
        out.oy = sanitizeNumber(msg.oy, 0);
        const [fvx, fvy] = clampVec(sanitizeNumber(msg.vx, 0), sanitizeNumber(msg.vy, 0), 2000);
        out.vx = Number(fvx.toFixed(2));
        out.vy = Number(fvy.toFixed(2));
        out.dmg = Math.max(1, Math.min(65, sanitizeNumber(msg.dmg, 15)));
        out.color = String(msg.color || '#ff8844').slice(0, 16);
      } else if (eventType === 'turret_shot') {
        if (!client.roomId.startsWith('surface:')) return;
        out.ox = sanitizeNumber(msg.ox, 0);
        out.oy = sanitizeNumber(msg.oy, 0);
        const [tvx, tvy] = clampVec(sanitizeNumber(msg.vx, 0), sanitizeNumber(msg.vy, 0), 2000);
        out.vx = Number(tvx.toFixed(2));
        out.vy = Number(tvy.toFixed(2));
        out.tx = Math.trunc(sanitizeNumber(msg.tx, -999));
        out.ty = Math.trunc(sanitizeNumber(msg.ty, -999));
        out.ang = sanitizeNumber(msg.ang, 0);
      } else if (eventType === 'fauna_sync') {
        if ((!client.roomId.startsWith('surface:') && !client.roomId.startsWith('cave:')) || !isRegionalHost(3200)) return;
        const rawList = Array.isArray(msg.list) ? msg.list.slice(0, 48) : [];
        out.list = rawList
          .filter((item) => item && typeof item === 'object' && String(item.id || '').trim().length > 0)
          .map((item) => {
            const entry = {
              id: String(item.id).slice(0, 32),
              x: Math.round(sanitizeNumber(item.x, 0)),
              y: Math.round(sanitizeNumber(item.y, 0)),
              hp: Math.max(0, Math.round(sanitizeNumber(item.hp, 0))),
              a: item.a ? 1 : 0,
            };
            if (item.st !== undefined) entry.st = String(item.st).slice(0, 20);
            if (item.pf !== undefined) entry.pf = Number(sanitizeNumber(item.pf, 0).toFixed(3));
            if (item.tw !== undefined) entry.tw = Number(sanitizeNumber(item.tw, 0).toFixed(3));
            if (item.fx !== undefined) entry.fx = sanitizeNumber(item.fx, 1) < 0 ? -1 : 1;
            return entry;
          });
        if (out.list.length === 0) return;
      } else if (eventType === 'drill_tile') {
        if (!client.roomId.startsWith('surface:') && !client.roomId.startsWith('cave:')) return;
        const tx = Number.parseInt(msg.tx ?? -9999, 10);
        const ty = Number.parseInt(msg.ty ?? -9999, 10);
        if (!Number.isFinite(tx) || !Number.isFinite(ty) || tx < -500 || ty < -500 || tx > 4096 || ty > 4096) return;
        out.tx = tx;
        out.ty = ty;
        if (room.drilledTiles && room.drilledTiles.size < MAX_ROOM_MINED_CACHE) {
          room.drilledTiles.add(`${tx},${ty}`);
        }
      } else if (eventType === 'ship_weapon_fire') {
        if (!client.roomId.startsWith('sector:')) return;
        out.ox = sanitizeNumber(msg.ox, 0);
        out.oy = sanitizeNumber(msg.oy, 0);
        out.vx = sanitizeNumber(msg.vx, 0);
        out.vy = sanitizeNumber(msg.vy, 0);
        out.weapon = String(msg.weapon || 'pulse_laser').slice(0, 24);
        out.target_id = String(msg.target_id || '').slice(0, 48);
      } else if (eventType === 'ship_damage') {
        if (!client.roomId.startsWith('sector:')) return;
        client.shipDmgCount = (client.shipDmgCount || 0) + 1;
        if (client.shipDmgCount > 8) return;
        out.target_id = String(msg.target_id || '').slice(0, 48);
        out.dmg = Math.min(500, sanitizeNumber(msg.dmg, 0));
        out.weapon = String(msg.weapon || 'pulse_laser').slice(0, 24);
        if (!out.target_id || out.dmg <= 0) return;
      } else if (eventType === 'space_enemy_sync') {
        if (!client.roomId.startsWith('sector:') || !isRoomHost()) return;
        const rawEnemies = Array.isArray(msg.list) ? msg.list.slice(0, 24) : [];
        out.list = rawEnemies
          .filter((item) => item && typeof item === 'object' && String(item.id || '').trim().length > 0)
          .map((item) => ({
            id: String(item.id).slice(0, 48),
            x: Math.round(sanitizeNumber(item.x, 0)),
            y: Math.round(sanitizeNumber(item.y, 0)),
            vx: Math.round(sanitizeNumber(item.vx, 0)),
            vy: Math.round(sanitizeNumber(item.vy, 0)),
            ang: Number(sanitizeNumber(item.ang, 0).toFixed(3)),
            hp: Math.max(0, Math.round(sanitizeNumber(item.hp, 0))),
            sh: Math.max(0, Math.round(sanitizeNumber(item.sh, 0))),
            a: item.a ? 1 : 0,
            ag: item.ag ? 1 : 0,
          }));
        if (out.list.length === 0) return;
      } else if (eventType === 'space_enemy_hit') {
        if (!client.roomId.startsWith('sector:')) return;
        client.enemyHitCount = (client.enemyHitCount || 0) + 1;
        if (client.enemyHitCount > 24) return;
        out.id = String(msg.id || '').slice(0, 48);
        out.dmg = Math.min(600, sanitizeNumber(msg.dmg, 0));
        out.shield_mult = Math.max(0.1, Math.min(3.0, sanitizeNumber(msg.shield_mult, 1.0)));
        out.hull_mult = Math.max(0.1, Math.min(3.0, sanitizeNumber(msg.hull_mult, 1.0)));
        out.kx = Math.max(-300, Math.min(300, sanitizeNumber(msg.kx, 0)));
        out.ky = Math.max(-300, Math.min(300, sanitizeNumber(msg.ky, 0)));
        if (!out.id || out.dmg <= 0) return;
      } else if (eventType === 'space_enemy_kill') {
        if (!client.roomId.startsWith('sector:') || !isRoomHost()) return;
        out.id = String(msg.id || '').slice(0, 48);
        out.x = sanitizeNumber(msg.x, 0);
        out.y = sanitizeNumber(msg.y, 0);
        out.is_boss = Boolean(msg.is_boss);
        out.name = String(msg.name || 'Enemy').slice(0, 48);
        if (!out.id) return;
      } else if (eventType === 'space_enemy_shot') {
        if (!client.roomId.startsWith('sector:') || !isRoomHost()) return;
        out.ox = sanitizeNumber(msg.ox, 0);
        out.oy = sanitizeNumber(msg.oy, 0);
        out.vx = sanitizeNumber(msg.vx, 0);
        out.vy = sanitizeNumber(msg.vy, 0);
        out.dmg = Math.max(1, Math.min(60, sanitizeNumber(msg.dmg, 12)));
        out.guided = Boolean(msg.guided);
        out.weapon = String(msg.weapon || 'pulse_laser').slice(0, 24);
        out.target_pid = String(msg.target_pid || '').slice(0, 48);
      } else {
        return;
      }

      broadcastToRoom(room, out, client);
    }
  }

  function processIncomingBuffer(client) {
    while (client.buffer.length >= 2) {
      const b0 = client.buffer[0];
      const b1 = client.buffer[1];
      const fin = (b0 & 0x80) !== 0;
      const opcode = b0 & 0x0f;
      const masked = (b1 & 0x80) !== 0;
      let payloadLen = b1 & 0x7f;
      let offset = 2;

      if (payloadLen === 126) {
        if (client.buffer.length < 4) return;
        payloadLen = client.buffer.readUInt16BE(2);
        offset = 4;
      } else if (payloadLen === 127) {
        if (client.buffer.length < 10) return;
        const bigLen = client.buffer.readBigUInt64BE(2);
        if (bigLen > BigInt(MAX_FRAME_BYTES)) {
          sendRaw(client.socket, 0x8, Buffer.from([0x03, 0xf1])); // 1009 Message Too Big
          cleanupClient(client);
          return;
        }
        payloadLen = Number(bigLen);
        offset = 10;
      }

      if (payloadLen > MAX_FRAME_BYTES) {
        sendRaw(client.socket, 0x8, Buffer.from([0x03, 0xf1]));
        cleanupClient(client);
        return;
      }

      const maskLen = masked ? 4 : 0;
      const totalLen = offset + maskLen + payloadLen;
      if (client.buffer.length < totalLen) return;

      const payload = Buffer.allocUnsafe(payloadLen);
      if (masked) {
        const maskKey = client.buffer.subarray(offset, offset + 4);
        const dataStart = offset + 4;
        for (let i = 0; i < payloadLen; i++) {
          payload[i] = client.buffer[dataStart + i] ^ maskKey[i & 3];
        }
      } else {
        client.buffer.copy(payload, 0, offset, offset + payloadLen);
      }

      client.buffer = client.buffer.subarray(totalLen);

      if (opcode === 0x8) {
        // Close frame
        sendRaw(client.socket, 0x8, payload.subarray(0, 2));
        cleanupClient(client);
        return;
      }
      if (opcode === 0x9) {
        // Ping -> Pong
        client.lastActivityMs = Date.now();
        sendRaw(client.socket, 0xa, payload);
        continue;
      }
      if (opcode === 0xa) {
        // Pong
        client.lastActivityMs = Date.now();
        continue;
      }

      if (opcode === 0x1 || opcode === 0x2) {
        client.fragOpcode = opcode;
        client.fragChunks = [payload];
        client.fragSize = payload.length;
      } else if (opcode === 0x0 && client.fragOpcode) {
        client.fragSize += payload.length;
        if (client.fragSize > MAX_FRAME_BYTES || client.fragChunks.length >= 32) {
          sendRaw(client.socket, 0x8, Buffer.from([0x03, 0xf1]));
          cleanupClient(client);
          return;
        }
        client.fragChunks.push(payload);
      } else {
        continue;
      }

      if (fin && client.fragOpcode) {
        const full = client.fragChunks.length === 1 ? client.fragChunks[0] : Buffer.concat(client.fragChunks);
        const op = client.fragOpcode;
        client.fragOpcode = 0;
        client.fragChunks = [];
        client.fragSize = 0;
        if (op === 0x1) {
          handleClientMessage(client, full.toString('utf8'));
        }
      }
    }
  }

  let nextClientId = 1;

  httpServer.on('upgrade', (req, socket, head) => {
    // Attach error handler IMMEDIATELY before any socket.write() so mid-upgrade RST/EPIPE can never crash Node!
    let boundClient = null;
    socket.on('error', () => {
      if (boundClient) cleanupClient(boundClient);
      else {
        try { if (!socket.destroyed) socket.destroy(); } catch {}
      }
    });
    let url;
    try {
      url = new URL(req.url || '/', `http://${req.headers.host || 'localhost'}`);
    } catch {
      socket.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n');
      socket.destroy();
      return;
    }
    if (url.pathname !== '/ws') {
      socket.write('HTTP/1.1 404 Not Found\r\nConnection: close\r\n\r\n');
      socket.destroy();
      return;
    }

    const wsKey = req.headers['sec-websocket-key'];
    const upgradeHdr = String(req.headers.upgrade || '').toLowerCase();
    if (!wsKey || upgradeHdr !== 'websocket') {
      socket.write('HTTP/1.1 400 Bad Request\r\nConnection: close\r\n\r\n');
      socket.destroy();
      return;
    }

    const acceptKey = crypto
      .createHash('sha1')
      .update(`${wsKey}${WS_MAGIC_GUID}`)
      .digest('base64');

    socket.write(
      'HTTP/1.1 101 Switching Protocols\r\n' +
        'Upgrade: websocket\r\n' +
        'Connection: Upgrade\r\n' +
        `Sec-WebSocket-Accept: ${acceptKey}\r\n` +
        '\r\n'
    );
    socket.setNoDelay(true);

    const client = {
      id: nextClientId++,
      socket,
      roomId: '',
      peer: {
        player_id: '',
        player_name: 'Pilot',
        gx: 0,
        gy: 0,
        state: 'space',
      },
      buffer: head && head.length > 0 ? Buffer.from(head) : Buffer.alloc(0),
      fragOpcode: 0,
      fragChunks: [],
      fragSize: 0,
      lastActivityMs: Date.now(),
      closed: false,
    };
    boundClient = client;

    allClients.add(client);
    sendJson(socket, { type: 'welcome', catalog_digest: catalogDigest || undefined, ...getClockInfo() });

    if (client.buffer.length > 0) {
      processIncomingBuffer(client);
    }

    socket.on('data', (chunk) => {
      if (client.closed) return;
      if (client.buffer.length + chunk.length > MAX_FRAME_BYTES * 2) {
        sendRaw(client.socket, 0x8, Buffer.from([0x03, 0xf1])); // 1009 Message Too Big
        cleanupClient(client);
        return;
      }
      client.buffer = client.buffer.length === 0 ? chunk : Buffer.concat([client.buffer, chunk]);
      processIncomingBuffer(client);
    });

    socket.on('close', () => cleanupClient(client));
    socket.on('end', () => cleanupClient(client));
    socket.on('error', () => cleanupClient(client));
  });

  // Lightweight keepalive only touches connected sockets (0 work when idle)
  const keepalive = setInterval(() => {
    if (allClients.size === 0) return;
    const now = Date.now();
    for (const c of Array.from(allClients)) {
      if (now - c.lastActivityMs > STALE_TIMEOUT_MS) {
        cleanupClient(c);
      } else {
        sendRaw(c.socket, 0x9, Buffer.alloc(0));
      }
    }
  }, PING_INTERVAL_MS);
  keepalive.unref?.();

  return {
    broadcastSectorEvent(gx, gy, eventType, extra = {}) {
      const roomId = `sector:${gx},${gy}`;
      const sectorRoom = rooms.get(roomId);
      if (sectorRoom) {
        broadcastToRoom(sectorRoom, {
          type: 'room_event',
          room: roomId,
          event_type: eventType,
          ...extra,
        });
      }
      if (eventType === 'security_alert') {
        const surfPrefix = `surface:${gx},${gy}:`;
        const cavePrefix = `cave:${gx},${gy}:`;
        for (const [rid, r] of rooms.entries()) {
          if (rid.startsWith(surfPrefix) || rid.startsWith(cavePrefix)) {
            broadcastToRoom(r, {
              type: 'room_event',
              room: rid,
              event_type: eventType,
              ...extra,
            });
          }
        }
      }
    },

    notifySystemDirty(gx, gy, reason = 'update', bodyIndex = -1) {
      const sectorRoom = rooms.get(`sector:${gx},${gy}`);
      if (sectorRoom) {
        broadcastToRoom(sectorRoom, {
          type: 'system_dirty',
          gx,
          gy,
          body_index: bodyIndex,
          reason,
        });
      }
      if (bodyIndex >= 0) {
        const surfaceRoom = rooms.get(`surface:${gx},${gy}:${bodyIndex}`);
        if (surfaceRoom) {
          broadcastToRoom(surfaceRoom, {
            type: 'system_dirty',
            gx,
            gy,
            body_index: bodyIndex,
            reason,
          });
        }
      }
      // Also notify any live co-op Station Interior rooms in this sector!
      const stnPrefix = `station:${gx},${gy}:`;
      for (const [rid, stnRoom] of rooms.entries()) {
        if (rid.startsWith(stnPrefix)) {
          broadcastToRoom(stnRoom, {
            type: 'system_dirty',
            gx,
            gy,
            body_index: -1,
            reason,
          });
        }
      }
    },

    getStats() {
      const roomCounts = {};
      for (const [roomId, r] of rooms.entries()) {
        roomCounts[roomId] = r.clients.size;
      }
      return {
        ws_clients: allClients.size,
        active_rooms: rooms.size,
        backpressure_drops: totalBackpressureDrops,
        rooms: roomCounts,
      };
    },

    closeAll() {
      clearInterval(keepalive);
      for (const c of Array.from(allClients)) {
        cleanupClient(c);
      }
    },
  };
}
