// Laser overlay. One beam leaves the laser and bounces where the angle of
// incidence equals the angle of reflection, including off the edges of the
// canvas. It keeps traveling until Pause. Replay starts again from the laser.
// 0 degrees points right and the angle grows clockwise, matching the drawing world.

let state = {
  onEvent: null,
  scene: null,
  canvas: null,
  observer: null,
  gesture: null,
  playing: true,
  play: 0,
  speed: 620,
  fade: 0,
  color: "red",
};

const BOX = 500;

function world(event) {
  const el = document.getElementById("light-canvas");
  if (!el) return [0, 0];
  const rect = el.getBoundingClientRect();
  if (rect.width <= 0 || rect.height <= 0) return [0, 0];
  const x = ((event.clientX - rect.left) / rect.width - 0.5) * 1000;
  const y = ((event.clientY - rect.top) / rect.height - 0.5) * 1000;
  return [x, y];
}

function emit(kind, shape, x, y) {
  if (state.onEvent) state.onEvent(kind, shape, x, y);
}

function onDown(event) {
  if (!state.scene || event.button !== 0) return;
  const canvas = document.getElementById("light-canvas");
  if (!canvas || event.target !== canvas) return;
  event.preventDefault();
  state.gesture = "canvas";
  const [x, y] = world(event);
  emit("down", laserTarget(x, y), x, y);
}

export function aimDegrees(dx, dy) {
  let deg = (Math.atan2(dy, dx) * 180) / Math.PI;
  if (deg < 0) deg += 360;
  return deg;
}

function laserTarget(wx, wy) {
  const scene = state.scene;
  if (!scene) return "";
  const a = ((scene.aim || 0) * Math.PI) / 180;
  const dx = Math.cos(a);
  const dy = Math.sin(a);
  const hx = scene.lx + dx * 36;
  const hy = scene.ly + dy * 36;
  if ((wx - hx) ** 2 + (wy - hy) ** 2 <= 14 * 14) return "aim";
  const x1 = scene.lx - dx * 28;
  const y1 = scene.ly - dy * 28;
  if (pointSeg(wx, wy, x1, y1, scene.lx, scene.ly) <= 14) return "laser";
  if ((wx - scene.lx) ** 2 + (wy - scene.ly) ** 2 <= 16 * 16) return "laser";
  return "";
}

function pointSeg(px, py, x1, y1, x2, y2) {
  const vx = x2 - x1;
  const vy = y2 - y1;
  const len2 = vx * vx + vy * vy;
  const t = len2 < 1e-6 ? 0 : Math.min(1, Math.max(0, ((px - x1) * vx + (py - y1) * vy) / len2));
  return Math.hypot(px - (x1 + t * vx), py - (y1 + t * vy));
}

function onMove(event) {
  if (!state.gesture) return;
  const [x, y] = world(event);
  emit("move", "", x, y);
}

function onUp(event) {
  if (!state.gesture) return;
  state.gesture = null;
  const [x, y] = world(event);
  emit("up", "", x, y);
}

function listen() {
  window.addEventListener("pointerdown", onDown);
  window.addEventListener("pointermove", onMove);
  window.addEventListener("pointerup", onUp);
  window.addEventListener("pointercancel", onUp);
}

function unlisten() {
  window.removeEventListener("pointerdown", onDown);
  window.removeEventListener("pointermove", onMove);
  window.removeEventListener("pointerup", onUp);
  window.removeEventListener("pointercancel", onUp);
  state.gesture = null;
}

function attach() {
  const el = document.getElementById("light-canvas");
  if (!el) return false;
  if (el !== state.canvas) {
    if (state.observer) state.observer.disconnect();
    state.canvas = el;
    state.observer = new ResizeObserver(() => draw());
    state.observer.observe(el);
  }
  return true;
}

function listOf(value) {
  const out = [];
  if (!value) return out;
  for (const item of value) out.push(item);
  return out;
}

function asMirror(m) {
  if (m && typeof m.r === "number") return { kind: "ring", ...m };
  if (m && typeof m.w === "number") return { kind: "box", ...m };
  return { kind: "seg", ...m };
}

function reflect(dx, dy, nx, ny) {
  const dot = dx * nx + dy * ny;
  const rx = dx - 2 * dot * nx;
  const ry = dy - 2 * dot * ny;
  const len = Math.hypot(rx, ry) || 1;
  return [rx / len, ry / len];
}

function face(nx, ny, dx, dy) {
  if (nx * dx + ny * dy > 0) return [-nx, -ny];
  return [nx, ny];
}

function segHit(ox, oy, dx, dy, x1, y1, x2, y2) {
  const sx = x2 - x1;
  const sy = y2 - y1;
  const denom = dx * sy - dy * sx;
  if (Math.abs(denom) < 1e-8) return null;
  const t = ((x1 - ox) * sy - (y1 - oy) * sx) / denom;
  const u = ((x1 - ox) * dy - (y1 - oy) * dx) / denom;
  if (t <= 0.4 || u < 0 || u > 1) return null;
  const len = Math.hypot(sx, sy) || 1;
  const [nx, ny] = face(-sy / len, sx / len, dx, dy);
  return { t, nx, ny };
}

function ringHit(ox, oy, dx, dy, m) {
  const fx = ox - m.cx;
  const fy = oy - m.cy;
  const b = 2 * (fx * dx + fy * dy);
  const c = fx * fx + fy * fy - m.r * m.r;
  const disc = b * b - 4 * c;
  if (disc < 0) return null;
  const root = Math.sqrt(disc);
  const t1 = (-b - root) / 2;
  const t2 = (-b + root) / 2;
  const t = t1 > 0.4 ? t1 : t2 > 0.4 ? t2 : null;
  if (t === null) return null;
  const hx = ox + dx * t;
  const hy = oy + dy * t;
  const len = m.r || 1;
  const [nx, ny] = face((hx - m.cx) / len, (hy - m.cy) / len, dx, dy);
  return { t, nx, ny };
}

function boxHit(ox, oy, dx, dy, m) {
  const x2 = m.x + m.w;
  const y2 = m.y + m.h;
  const edges = [
    [m.x, m.y, x2, m.y],
    [x2, m.y, x2, y2],
    [x2, y2, m.x, y2],
    [m.x, y2, m.x, m.y],
  ];
  let best = null;
  for (const edge of edges) {
    const hit = segHit(ox, oy, dx, dy, edge[0], edge[1], edge[2], edge[3]);
    if (hit && (!best || hit.t < best.t)) best = hit;
  }
  return best;
}

function hitMirror(ox, oy, dx, dy, m) {
  if (m.kind === "ring") return ringHit(ox, oy, dx, dy, m);
  if (m.kind === "box") return boxHit(ox, oy, dx, dy, m);
  return segHit(ox, oy, dx, dy, m.x1, m.y1, m.x2, m.y2);
}

function firstHit(ox, oy, dx, dy, mirrors, skip) {
  let best = null;
  mirrors.forEach((m, i) => {
    if (i === skip) return;
    const hit = hitMirror(ox, oy, dx, dy, m);
    if (hit && (!best || hit.t < best.t)) best = { ...hit, i };
  });
  return best;
}

function wallHit(ox, oy, dx, dy) {
  let best = null;
  const consider = (t, nx, ny) => {
    if (!(t > 0.05)) return;
    if (!best || t < best.t) best = { t, nx, ny };
  };
  if (Math.abs(dx) > 1e-8) {
    const right = dx > 0;
    const t = ((right ? BOX : -BOX) - ox) / dx;
    const [nx, ny] = face(right ? -1 : 1, 0, dx, dy);
    consider(t, nx, ny);
  }
  if (Math.abs(dy) > 1e-8) {
    const down = dy > 0;
    const t = ((down ? BOX : -BOX) - oy) / dy;
    const [nx, ny] = face(0, down ? -1 : 1, dx, dy);
    consider(t, nx, ny);
  }
  return best;
}

// Follow the beam for `maxDist` world units. It reflects off mirrors and off
// the edges of the canvas, and it does not stop early.
function traceRay(ox, oy, dx, dy, mirrors, maxDist) {
  const points = [[ox, oy]];
  let x = ox;
  let y = oy;
  let skip = -1;
  let left = Math.max(0, maxDist);
  for (let step = 0; step < 8000 && left > 0.5; step++) {
    const mirror = firstHit(x, y, dx, dy, mirrors, skip);
    const wall = wallHit(x, y, dx, dy);
    const useWall = wall && (!mirror || wall.t < mirror.t);
    const hit = useWall ? wall : mirror;
    if (!hit || hit.t >= left) {
      const outside = Math.abs(x) > BOX || Math.abs(y) > BOX;
      if (!hit && outside) {
        if (Math.abs(x) > BOX && Math.sign(dx) === Math.sign(x)) dx = -dx;
        if (Math.abs(y) > BOX && Math.sign(dy) === Math.sign(y)) dy = -dy;
        continue;
      }
      points.push([x + dx * left, y + dy * left]);
      break;
    }
    x += dx * hit.t;
    y += dy * hit.t;
    if (useWall) points.push([x, y]);
    else points.push([x, y, hit.nx, hit.ny]);
    left -= hit.t;
    [dx, dy] = reflect(dx, dy, hit.nx, hit.ny);
    const nudge = Math.min(0.8, left);
    x += dx * nudge;
    y += dy * nudge;
    left -= nudge;
    skip = useWall ? -1 : hit.i;
  }
  return points;
}

function strokePolyline(ctx, points) {
  if (points.length < 2) return;
  ctx.beginPath();
  ctx.moveTo(points[0][0], points[0][1]);
  for (let i = 1; i < points.length; i++) ctx.lineTo(points[i][0], points[i][1]);
  ctx.stroke();
}

function drawMirror(ctx, m, dashed) {
  ctx.save();
  ctx.strokeStyle = dashed ? "rgba(214, 222, 238, 0.55)" : "#e7eef8";
  ctx.lineWidth = dashed ? 2.4 : 3.4;
  ctx.setLineDash(dashed ? [8, 7] : []);
  ctx.beginPath();
  if (m.kind === "ring") {
    ctx.arc(m.cx, m.cy, Math.max(1, m.r), 0, Math.PI * 2);
  } else if (m.kind === "box") {
    ctx.strokeRect(m.x, m.y, m.w, m.h);
  } else {
    ctx.moveTo(m.x1, m.y1);
    ctx.lineTo(m.x2, m.y2);
  }
  ctx.stroke();
  ctx.restore();
}

function drawLaser(ctx, x, y, aim) {
  const ink = laserColor();
  const a = (aim * Math.PI) / 180;
  const dx = Math.cos(a);
  const dy = Math.sin(a);
  ctx.save();
  ctx.translate(x, y);
  ctx.rotate(a);
  ctx.fillStyle = "#241018";
  ctx.strokeStyle = ink.body;
  ctx.lineWidth = 1.6;
  ctx.beginPath();
  ctx.roundRect(-30, -7, 28, 14, 3);
  ctx.fill();
  ctx.stroke();
  ctx.fillStyle = ink.head;
  ctx.beginPath();
  ctx.arc(0, 0, 3.2, 0, Math.PI * 2);
  ctx.fill();
  ctx.restore();
  ctx.strokeStyle = ink.body;
  ctx.lineWidth = 1.5;
  ctx.setLineDash([]);
  ctx.beginPath();
  ctx.arc(x + dx * 36, y + dy * 36, 7, 0, Math.PI * 2);
  ctx.stroke();
}

const LASER_COLORS = {
  red: { glow: "255, 48, 48", core: "255, 42, 42", body: "#ff6a72", head: "#fff5f5" },
  orange: { glow: "255, 150, 40", core: "255, 120, 20", body: "#ff9a3c", head: "#fff4e8" },
  gold: { glow: "255, 214, 80", core: "255, 196, 40", body: "#ffd056", head: "#fff8e0" },
  green: { glow: "70, 230, 120", core: "40, 210, 90", body: "#5ee08a", head: "#f0fff4" },
  cyan: { glow: "70, 220, 235", core: "30, 196, 220", body: "#5ad4e6", head: "#f0fcff" },
  blue: { glow: "90, 150, 255", core: "60, 120, 255", body: "#7aa6ff", head: "#f2f6ff" },
  violet: { glow: "196, 120, 255", core: "170, 80, 255", body: "#c48bff", head: "#f8f2ff" },
  white: { glow: "255, 255, 255", core: "245, 245, 255", body: "#f4f4f8", head: "#ffffff" },
};

function laserColor() {
  return LASER_COLORS[state.color] || LASER_COLORS.red;
}

// Distance traveled since this play started. Pause freezes it, and changing
// the speed continues from the distance already covered. Drawing a mirror does
// not start the trail over.
function flightDistance(now) {
  const speed = state.speed;
  let flight = state.flight;
  if (!flight || flight.play !== state.play) {
    flight = { play: state.play, t0: now, carried: 0, speed, held: !state.playing };
    state.flight = flight;
    return 0;
  }
  if (!state.playing) {
    if (!flight.held) {
      flight.carried += ((now - flight.t0) / 1000) * flight.speed;
      flight.held = true;
    }
    flight.speed = speed;
    return flight.carried;
  }
  if (flight.held) {
    flight.t0 = now;
    flight.held = false;
    flight.speed = speed;
    return flight.carried;
  }
  if (flight.speed !== speed) {
    flight.carried += ((now - flight.t0) / 1000) * flight.speed;
    flight.t0 = now;
    flight.speed = speed;
  }
  return flight.carried + ((now - flight.t0) / 1000) * flight.speed;
}

// The trail grows with the distance the beam has actually traveled. A pointer
// drag does not replace it with a preview, which is what made the trace jump.
function beamFrame(scene, mirrors, now) {
  const a = ((scene.aim || 0) * Math.PI) / 180;
  const dx = Math.cos(a);
  const dy = Math.sin(a);
  const ox = scene.lx + dx * 4;
  const oy = scene.ly + dy * 4;
  const dist = Math.max(0, flightDistance(now));
  const trace = traceRay(ox, oy, dx, dy, mirrors, dist);
  return { trace, head: trace[trace.length - 1] || [ox, oy] };
}

function fadeAlpha(age, trail) {
  if (!Number.isFinite(trail)) return 1;
  return Math.max(0, 1 - age / trail);
}

function strokeSegment(ctx, ax, ay, bx, by, a0, a1, width, color) {
  if (Math.hypot(bx - ax, by - ay) < 0.05) return;
  ctx.lineWidth = width;
  if (Math.abs(a0 - a1) < 0.02) {
    ctx.strokeStyle = `rgba(${color}, ${a0})`;
  } else {
    const grad = ctx.createLinearGradient(ax, ay, bx, by);
    grad.addColorStop(0, `rgba(${color}, ${Math.max(0, a0)})`);
    grad.addColorStop(1, `rgba(${color}, ${Math.max(0, a1)})`);
    ctx.strokeStyle = grad;
  }
  ctx.beginPath();
  ctx.moveTo(ax, ay);
  ctx.lineTo(bx, by);
  ctx.stroke();
}

// Keep the glow on the near side of a mirror. The normal points toward the
// side the beam arrived from, so the far side of that plane is clipped away.
function clipHalfPlane(ctx, hx, hy, nx, ny) {
  const tx = -ny;
  const ty = nx;
  const s = 5000;
  ctx.beginPath();
  ctx.moveTo(hx + tx * s, hy + ty * s);
  ctx.lineTo(hx + tx * s + nx * s, hy + ty * s + ny * s);
  ctx.lineTo(hx - tx * s + nx * s, hy - ty * s + ny * s);
  ctx.lineTo(hx - tx * s, hy - ty * s);
  ctx.closePath();
  ctx.clip();
}

function paintSegment(ctx, a, b, a0, a1, ink) {
  const draw = () => {
    strokeSegment(ctx, a[0], a[1], b[0], b[1], 0.28 * a0, 0.28 * a1, 8, ink.glow);
    strokeSegment(ctx, a[0], a[1], b[0], b[1], a0, a1, 2.2, ink.core);
  };
  const planes = [];
  if (a.length >= 4) planes.push(a);
  if (b.length >= 4) planes.push(b);
  if (planes.length === 0) {
    draw();
    return;
  }
  ctx.save();
  for (const p of planes) clipHalfPlane(ctx, p[0], p[1], p[2], p[3]);
  draw();
  ctx.restore();
}

function drawBeam(ctx, frame) {
  const points = frame.trace;
  if (points.length >= 2) {
    const lengths = [];
    let total = 0;
    for (let i = 1; i < points.length; i++) {
      const len = Math.hypot(
        points[i][0] - points[i - 1][0],
        points[i][1] - points[i - 1][1],
      );
      lengths.push(len);
      total += len;
    }
    const trail = state.fade <= 0 ? Infinity : 2400 / state.fade;
    const ink = laserColor();
    ctx.save();
    ctx.lineCap = "butt";
    let traveled = 0;
    for (let i = 1; i < points.length; i++) {
      const len = lengths[i - 1];
      const age0 = total - traveled;
      const age1 = total - (traveled + len);
      traveled += len;
      const a0 = fadeAlpha(age0, trail);
      const a1 = fadeAlpha(age1, trail);
      if (a0 <= 0 && a1 <= 0) continue;
      paintSegment(ctx, points[i - 1], points[i], a0, a1, ink);
    }
    ctx.restore();
  }
  const head = frame.head;
  if (!head) return;
  const ink = laserColor();
  const dot = () => {
    ctx.fillStyle = ink.head;
    ctx.beginPath();
    ctx.arc(head[0], head[1], 4.2, 0, Math.PI * 2);
    ctx.fill();
  };
  if (head.length >= 4) {
    ctx.save();
    clipHalfPlane(ctx, head[0], head[1], head[2], head[3]);
    dot();
    ctx.restore();
  } else dot();
}

function draw(now) {
  const canvas = state.canvas;
  const scene = state.scene;
  if (!canvas || !scene) return;
  if (now === undefined) now = performance.now();
  const dpr = window.devicePixelRatio || 1;
  const w = Math.round(canvas.clientWidth * dpr);
  const h = Math.round(canvas.clientHeight * dpr);
  if (w <= 0 || h <= 0) return;
  if (canvas.width !== w || canvas.height !== h) {
    canvas.width = w;
    canvas.height = h;
  }
  const ctx = canvas.getContext("2d");
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, w, h);
  ctx.setTransform(w / 1000, 0, 0, h / 1000, w / 2, h / 2);
  ctx.fillStyle = "#07060f";
  ctx.fillRect(-500, -500, 1000, 1000);
  ctx.lineCap = "round";
  ctx.lineJoin = "round";

  const mirrors = listOf(scene.mirrors).map(asMirror);

  drawBeam(ctx, beamFrame(scene, mirrors, now));

  for (const mirror of mirrors) drawMirror(ctx, mirror, false);
  ctx.strokeStyle = "#f4f7ff";
  ctx.lineWidth = 3;
  ctx.setLineDash([]);
  strokePolyline(ctx, listOf(scene.draft));

  drawLaser(ctx, scene.lx, scene.ly, scene.aim || 0);
}

function ensureLoop() {
  if (state.looping) return;
  state.looping = true;
  const tick = (now) => {
    if (!state.scene) {
      state.looping = false;
      return;
    }
    draw(now);
    state.raf = requestAnimationFrame(tick);
  };
  state.raf = requestAnimationFrame(tick);
}

export function setLight(active, tool, lx, ly, aim, mirrors, draft, playing, play, beam, fade, color, onEvent) {
  if (!active) {
    state.scene = null;
    state.onEvent = null;
    state.bound = false;
    state.looping = false;
    if (state.raf) cancelAnimationFrame(state.raf);
    unlisten();
    if (state.observer) {
      state.observer.disconnect();
      state.observer = null;
    }
    if (state.canvas) {
      const ctx = state.canvas.getContext("2d");
      ctx.setTransform(1, 0, 0, 1, 0, 0);
      ctx.clearRect(0, 0, state.canvas.width, state.canvas.height);
    }
    state.canvas = null;
    state.flight = null;
    state.playing = false;
    return;
  }
  state.onEvent = onEvent;
  state.playing = playing;
  state.play = play;
  state.speed = Math.max(1, beam || 1) * 155;
  state.fade = fade || 0;
  state.color = color || "red";
  state.scene = { tool, lx, ly, aim, mirrors, draft };
  if (!state.bound) {
    state.bound = true;
    listen();
  }
  if (!attach()) {
    requestAnimationFrame(() => {
      if (attach()) {
        draw();
        ensureLoop();
      }
    });
    return;
  }
  draw();
  ensureLoop();
}
