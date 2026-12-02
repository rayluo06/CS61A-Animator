// Dotted diameters on #mirror-guides. Each one is a mirror the kaleidoscope
// actually reflects across: odd copy i is the motif flipped across the vertical
// and then rotated by i/N of a turn, so that fold sits at 90° + i*180°/N.
// 0 degrees points right and the angle grows clockwise, matching the drawings.

let state = { copies: 0, canvas: null, observer: null };

function edge(dx, dy) {
  const span = Math.max(Math.abs(dx), Math.abs(dy));
  return span === 0 ? 0 : 520 / span;
}

function draw() {
  const canvas = state.canvas;
  if (!canvas || state.copies < 2) return;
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
  ctx.lineCap = "round";
  ctx.strokeStyle = "rgba(214, 196, 255, 0.8)";
  ctx.lineWidth = 1.6;
  ctx.setLineDash([2.2, 9]);
  const copies = state.copies;
  for (let i = 1; i < copies; i += 2) {
    const theta = ((90 + (i * 180) / copies) * Math.PI) / 180;
    const dx = Math.cos(theta);
    const dy = Math.sin(theta);
    const scale = edge(dx, dy);
    ctx.beginPath();
    ctx.moveTo(-dx * scale, -dy * scale);
    ctx.lineTo(dx * scale, dy * scale);
    ctx.stroke();
  }
  ctx.setLineDash([]);
  ctx.beginPath();
  ctx.arc(0, 0, 7, 0, Math.PI * 2);
  ctx.stroke();
}

function attach() {
  const el = document.getElementById("mirror-guides");
  if (!el) return false;
  if (el !== state.canvas) {
    if (state.observer) state.observer.disconnect();
    state.canvas = el;
    state.observer = new ResizeObserver(() => draw());
    state.observer.observe(el);
  }
  return true;
}

export function showMirrors(copies) {
  state.copies = copies;
  if (!attach()) {
    requestAnimationFrame(() => {
      if (attach()) draw();
    });
    return;
  }
  draw();
}

export function hideMirrors() {
  state.copies = 0;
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
}
