// Canvas drawings, ported from the widget's BatteryRing, CarTopView and HistoryGraph. Colours come from
// the CSS variables in style.css, so they follow the light/dark theme.
window.Draw = (() => {
  const css = (name) => getComputedStyle(document.documentElement).getPropertyValue(name).trim();
  function rgba(color, a) {
    const c = document.createElement("canvas").getContext("2d");
    c.fillStyle = color;
    const hex = c.fillStyle; // normalised to #rrggbb
    const n = parseInt(hex.slice(1), 16);
    return `rgba(${(n >> 16) & 255},${(n >> 8) & 255},${n & 255},${a})`;
  }
  // Qt.lighter / Qt.darker for a #rrggbb colour.
  function shade(hex, f) {
    const n = parseInt(hex.slice(1), 16);
    const ch = (v) => Math.max(0, Math.min(255, Math.round(v * f)));
    return `rgb(${ch((n >> 16) & 255)},${ch((n >> 8) & 255)},${ch(n & 255)})`;
  }
  // Size the backing store for the screen's pixel ratio; returns a context in CSS pixels, or null for a
  // canvas a newer render already replaced (drawing happens a frame later).
  function setup(canvas) {
    const r = window.devicePixelRatio || 1;
    const w = canvas.clientWidth, h = canvas.clientHeight;
    if (!canvas.isConnected || !w || !h) return null;
    canvas.width = Math.round(w * r);
    canvas.height = Math.round(h * r);
    const ctx = canvas.getContext("2d");
    ctx.setTransform(r, 0, 0, r, 0, 0);
    return { ctx, w, h };
  }
  function rr(ctx, x, y, w, h, r) {
    ctx.beginPath();
    ctx.roundRect(x, y, w, h, r);
  }

  // Ring showing battery level, with a tick at the charge limit. Starts at 135°, sweeps 270°.
  function batteryRing(canvas, level, limit, charging) {
    const sz = setup(canvas);
    if (!sz) return;
    const { ctx, w, h } = sz;
    const thickness = Math.max(6, w * 0.075);
    const a0 = Math.PI * 0.75, sweep = Math.PI * 1.5;
    const r = Math.min(w, h) / 2 - thickness / 2 - 1, cx = w / 2, cy = h / 2;
    ctx.lineCap = "round";
    ctx.lineWidth = thickness;
    ctx.strokeStyle = rgba(css("--text"), 0.12);
    ctx.beginPath(); ctx.arc(cx, cy, r, a0, a0 + sweep); ctx.stroke();
    if (level > 0) {
      ctx.strokeStyle = charging ? css("--pos") : level <= 10 ? css("--neg") : level <= 20 ? css("--neutral") : css("--accent");
      ctx.beginPath(); ctx.arc(cx, cy, r, a0, a0 + (sweep * Math.min(100, level)) / 100); ctx.stroke();
    }
    if (!isNaN(limit)) {
      const a = a0 + (sweep * limit) / 100;
      ctx.lineCap = "butt";
      ctx.lineWidth = 2;
      ctx.strokeStyle = css("--text");
      ctx.beginPath();
      ctx.moveTo(cx + Math.cos(a) * (r - thickness * 0.85), cy + Math.sin(a) * (r - thickness * 0.85));
      ctx.lineTo(cx + Math.cos(a) * (r + thickness * 0.85), cy + Math.sin(a) * (r + thickness * 0.85));
      ctx.stroke();
    }
  }

  // Simple top-down outline of the car (front at top). Open parts glow in the warning colour; tire
  // pressures are drawn beside each wheel. o: {color, open: {key: true}, tires: {fl: "41"}, plugged, charging}
  function carTop(canvas, o) {
    const sz = setup(canvas);
    if (!sz) return;
    const { ctx, w, h } = sz;
    const line = rgba(css("--text"), 0.55), trim = shade(o.color, 1.7), glass = "rgba(13,18,23,0.75)";
    const warn = css("--neutral"), good = css("--pos");
    const H = h * 0.92, W = Math.min(w * 0.46, H * 0.45);
    const x = (w - W) / 2, y = (h - H) / 2;
    const open = o.open;

    const ww = W * 0.13, wh = H * 0.16;
    const wheels = { fl: [x - ww * 0.55, y + H * 0.16], fr: [x + W - ww * 0.45, y + H * 0.16],
      rl: [x - ww * 0.55, y + H * 0.7], rr: [x + W - ww * 0.45, y + H * 0.7] };
    ctx.fillStyle = line;
    for (const k in wheels) { rr(ctx, wheels[k][0], wheels[k][1], ww, wh, ww * 0.35); ctx.fill(); }

    rr(ctx, x, y, W, H, W * 0.32);
    const g = ctx.createLinearGradient(x, 0, x + W, 0);
    g.addColorStop(0, shade(o.color, 0.8)); g.addColorStop(0.5, shade(o.color, 1.15)); g.addColorStop(1, shade(o.color, 0.8));
    ctx.fillStyle = g; ctx.fill();
    ctx.lineWidth = 1.5; ctx.strokeStyle = trim; ctx.stroke();

    const fH = H * 0.17, tH = H * 0.13;
    const lid = (isOpen, ly, lh, rad) => {
      ctx.lineWidth = isOpen ? 2.5 : 1;
      ctx.strokeStyle = isOpen ? warn : trim;
      ctx.fillStyle = isOpen ? rgba(warn, 0.25) : "transparent";
      rr(ctx, x + W * 0.12, ly, W * 0.76, lh, rad); ctx.fill(); ctx.stroke();
    };
    lid(open.frunk, y + H * 0.03, fH, W * 0.22);
    lid(open.trunk, y + H - tH - H * 0.03, tH, W * 0.2);

    ctx.fillStyle = glass;
    rr(ctx, x + W * 0.2, y + H * 0.27, W * 0.6, H * 0.5, W * 0.16); ctx.fill();

    // doors (thick side strokes) and windows (inner strokes)
    const doors = [["front_driver_door", 0, 0.3, 0.48], ["rear_driver_door", 0, 0.49, 0.67],
      ["front_passenger_door", 1, 0.3, 0.48], ["rear_passenger_door", 1, 0.49, 0.67]];
    for (const [key, side, a, b] of doors) {
      const isOpen = !!open[key];
      const xs = side === 0 ? x + 1 : x + W - 1;
      ctx.lineWidth = isOpen ? 4 : 1.5;
      ctx.strokeStyle = isOpen ? warn : trim;
      ctx.beginPath();
      if (isOpen) {
        const dx = side === 0 ? -W * 0.22 : W * 0.22; // swing the door out a bit
        ctx.moveTo(xs, y + H * a); ctx.lineTo(xs + dx, y + H * (a + 0.08));
      } else {
        ctx.moveTo(xs, y + H * a); ctx.lineTo(xs, y + H * b);
      }
      ctx.stroke();
      if (open[key.replace("door", "window")]) {
        const xi = side === 0 ? x + W * 0.2 : x + W * 0.8;
        ctx.lineWidth = 3; ctx.strokeStyle = warn;
        ctx.beginPath(); ctx.moveTo(xi, y + H * (a + 0.01)); ctx.lineTo(xi, y + H * (b - 0.01)); ctx.stroke();
      }
    }

    // charge port (rear left on Model 3/Y)
    if (o.plugged || open.charge_port) {
      ctx.fillStyle = o.charging ? good : open.charge_port ? warn : line;
      ctx.beginPath(); ctx.arc(x + 2, y + H * 0.8, Math.max(3, W * 0.05), 0, Math.PI * 2); ctx.fill();
    }

    ctx.font = "11px 'Segoe UI', sans-serif";
    ctx.fillStyle = o.tireWarn ? warn : css("--text");
    ctx.textBaseline = "middle";
    for (const k in wheels) {
      const p = o.tires[k];
      if (!p) continue;
      const left = k.endsWith("l");
      ctx.textAlign = left ? "right" : "left";
      ctx.fillText(p, left ? wheels[k][0] - 4 : wheels[k][0] + ww + 4, wheels[k][1] + wh / 2);
    }
  }

  // Battery level over time (step-after) with charging sessions shaded and a hover readout.
  function historyGraph(canvas, series, hours, limit) {
    let hoverX = -1;
    const padL = 30, padR = 4, padT = 4, padB = 20;
    const fmtT = (d, withMin) => d.toLocaleTimeString([], { hour: "numeric", minute: withMin ? "2-digit" : undefined });
    const paint = () => {
      const sz = setup(canvas);
      if (!sz || !series.to) return;
      const { ctx, w, h } = sz;
      const text = css("--text"), lineColor = css("--accent");
      const px = (t) => padL + ((t - series.from) / (series.to - series.from)) * (w - padL - padR);
      const py = (v) => padT + (1 - v / 100) * (h - padT - padB);
      ctx.font = "11px 'Segoe UI', sans-serif";
      ctx.textBaseline = "middle";

      ctx.fillStyle = rgba(css("--pos"), 0.16);
      for (const [a, b] of series.charging) ctx.fillRect(px(a), padT, Math.max(1, px(b) - px(a)), h - padT - padB);

      ctx.strokeStyle = rgba(text, 0.12);
      ctx.lineWidth = 1;
      ctx.fillStyle = rgba(text, 0.6);
      ctx.textAlign = "right";
      for (const v of [0, 50, 100]) {
        const yy = Math.round(py(v)) + 0.5;
        ctx.beginPath(); ctx.moveTo(padL, yy); ctx.lineTo(w - padR, yy); ctx.stroke();
        ctx.fillText(v + "%", padL - 4, yy);
      }
      if (!isNaN(limit)) {
        const yy = Math.round(py(limit)) + 0.5;
        ctx.setLineDash([3, 3]);
        ctx.strokeStyle = rgba(text, 0.35);
        ctx.beginPath(); ctx.moveTo(padL, yy); ctx.lineTo(w - padR, yy); ctx.stroke();
        ctx.setLineDash([]);
      }

      const ticks = hours <= 24 ? 4 : 7;
      for (let i = 0; i <= ticks; i++) {
        const t = series.from + ((series.to - series.from) * i) / ticks;
        const d = new Date(t * 1000);
        ctx.textAlign = i === 0 ? "left" : i === ticks ? "right" : "center";
        ctx.fillText(hours <= 24 ? fmtT(d, false) : d.toLocaleDateString([], { weekday: "short" }), px(t), h - padB / 2);
      }

      const pts = series.battery;
      if (pts.length) {
        const path = () => {
          ctx.beginPath();
          ctx.moveTo(px(pts[0].t), py(pts[0].v));
          for (let i = 1; i < pts.length; i++) {
            ctx.lineTo(px(pts[i].t), py(pts[i - 1].v));
            ctx.lineTo(px(pts[i].t), py(pts[i].v));
          }
          ctx.lineTo(px(series.to), py(pts[pts.length - 1].v));
        };
        path();
        ctx.lineTo(px(series.to), py(0)); ctx.lineTo(px(pts[0].t), py(0)); ctx.closePath();
        const grad = ctx.createLinearGradient(0, padT, 0, h - padB);
        grad.addColorStop(0, rgba(lineColor, 0.3));
        grad.addColorStop(1, rgba(lineColor, 0.02));
        ctx.fillStyle = grad;
        ctx.fill();
        path();
        ctx.strokeStyle = lineColor;
        ctx.lineWidth = 2;
        ctx.stroke();
      }

      if (hoverX >= padL && pts.length) {
        const t = series.from + ((hoverX - padL) / (w - padL - padR)) * (series.to - series.from);
        let best = null;
        for (const p of pts) { if (p.t <= t) best = p; else break; }
        if (best) {
          const xx = px(t), yy = py(best.v);
          ctx.strokeStyle = rgba(text, 0.4);
          ctx.lineWidth = 1;
          ctx.beginPath(); ctx.moveTo(xx, padT); ctx.lineTo(xx, h - padB); ctx.stroke();
          ctx.fillStyle = lineColor;
          ctx.beginPath(); ctx.arc(xx, yy, 3.5, 0, Math.PI * 2); ctx.fill();
          const d = new Date(t * 1000);
          const when = hours <= 24 ? fmtT(d, true) : d.toLocaleDateString([], { weekday: "short" }) + " " + fmtT(d, false);
          ctx.fillStyle = text;
          ctx.textAlign = xx > w / 2 ? "right" : "left";
          ctx.fillText(Math.round(best.v) + "% · " + when, xx > w / 2 ? xx - 6 : xx + 6, padT + 11);
        }
      }
    };
    canvas.onmousemove = (e) => { hoverX = e.offsetX; paint(); };
    canvas.onmouseleave = () => { hoverX = -1; paint(); };
    paint();
  }

  return { batteryRing, carTop, historyGraph };
})();
