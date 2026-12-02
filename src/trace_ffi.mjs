// Pointer strokes on the animation canvas. Samples are integers in the same
// 1000-wide world the drawings use, plus milliseconds since the pen went down.
// The last argument is 1 when the pen lifts and 0 while it is still down.

let handlers = null;

function world(event) {
  const el = document.getElementById("animation-canvas");
  if (!el) return null;
  const rect = el.getBoundingClientRect();
  if (rect.width <= 0 || rect.height <= 0) return null;
  const x = Math.round(((event.clientX - rect.left) / rect.width - 0.5) * 1000);
  const y = Math.round(((event.clientY - rect.top) / rect.height - 0.5) * 1000);
  return [clamp(x, -500, 500), clamp(y, -500, 500)];
}

function clamp(n, lo, hi) {
  return n < lo ? lo : n > hi ? hi : n;
}

export function setTracing(on, onSample) {
  if (handlers) {
    window.removeEventListener("pointerdown", handlers.down);
    window.removeEventListener("pointermove", handlers.move);
    window.removeEventListener("pointerup", handlers.up);
    window.removeEventListener("pointercancel", handlers.up);
    handlers = null;
  }
  if (!on) return;

  let drawing = false;
  let origin = 0;

  const sample = (event, done) => {
    const xy = world(event);
    if (!xy) return;
    onSample(xy[0], xy[1], Math.round(performance.now() - origin), done);
  };

  const down = (event) => {
    const el = document.getElementById("animation-canvas");
    if (!el || event.button !== 0 || event.target !== el) return;
    event.preventDefault();
    drawing = true;
    origin = performance.now();
    el.setPointerCapture(event.pointerId);
    sample(event, 0);
  };

  const move = (event) => {
    if (!drawing) return;
    sample(event, 0);
  };

  const up = (event) => {
    if (!drawing) return;
    drawing = false;
    sample(event, 1);
  };

  handlers = { down, move, up };
  window.addEventListener("pointerdown", down);
  window.addEventListener("pointermove", move);
  window.addEventListener("pointerup", up);
  window.addEventListener("pointercancel", up);
}
