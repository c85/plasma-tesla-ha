// Generates the placeholder app icon source and the three tray-state icons (no dependencies).
// The mark is a generic stylised "T", NOT Tesla's trademarked logo. Replace the PNGs to rebrand.
//
//   node scripts/make-icons.mjs && npx tauri icon src-tauri/icons/source.png
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const outDir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../src-tauri/icons");
fs.mkdirSync(outDir, { recursive: true });

const crcTable = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
const crc32 = (buf) => {
  let c = 0xffffffff;
  for (const b of buf) c = crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
};
const chunk = (type, data) => {
  const len = Buffer.alloc(4);
  len.writeUInt32BE(data.length);
  const td = Buffer.concat([Buffer.from(type), data]);
  const crc = Buffer.alloc(4);
  crc.writeUInt32BE(crc32(td));
  return Buffer.concat([len, td, crc]);
};
const encodePng = (w, h, rgba) => {
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0);
  ihdr.writeUInt32BE(h, 4);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  const raw = Buffer.alloc((w * 4 + 1) * h);
  for (let y = 0; y < h; y++) {
    raw[y * (w * 4 + 1)] = 0;
    rgba.copy(raw, y * (w * 4 + 1) + 1, y * w * 4, (y + 1) * w * 4);
  }
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk("IHDR", ihdr),
    chunk("IDAT", zlib.deflateSync(raw)),
    chunk("IEND", Buffer.alloc(0)),
  ]);
};

// Shape in unit coordinates: a wide top bar and a slightly tapering stem.
const inT = (u, v) => {
  if (v >= 0.16 && v <= 0.3 && u >= 0.1 && u <= 0.9) return true;
  if (v > 0.3 && v <= 0.88) {
    const half = 0.075 - (v - 0.3) * 0.05;
    return Math.abs(u - 0.5) <= half;
  }
  return false;
};
const inRoundedSquare = (u, v, r) => {
  const dx = Math.max(r - u, 0, u - (1 - r));
  const dy = Math.max(r - v, 0, v - (1 - r));
  return dx * dx + dy * dy <= r * r;
};

const SS = 4; // supersampling per axis
const render = (size, { fg, bg }) => {
  const buf = Buffer.alloc(size * size * 4);
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      let fgCov = 0;
      let bgCov = 0;
      for (let sy = 0; sy < SS; sy++) {
        for (let sx = 0; sx < SS; sx++) {
          const u = (x + (sx + 0.5) / SS) / size;
          const v = (y + (sy + 0.5) / SS) / size;
          if (bg && inRoundedSquare(u, v, 0.22)) bgCov++;
          if (inT(u, v)) fgCov++;
        }
      }
      const n = SS * SS;
      const a = fgCov / n;
      const b = bg ? bgCov / n : 0;
      const i = (y * size + x) * 4;
      // Composite foreground over background.
      const outA = a + b * (1 - a);
      for (let c = 0; c < 3; c++) {
        const f = fg[c] * a;
        const g = bg ? bg[c] * b * (1 - a) : 0;
        buf[i + c] = outA > 0 ? Math.round((f + g) / outA) : 0;
      }
      buf[i + 3] = Math.round(outA * 255);
    }
  }
  return encodePng(size, size, buf);
};

const RED = [227, 25, 55];
const GREEN = [46, 204, 113];
const GREY = [140, 140, 140];

fs.writeFileSync(path.join(outDir, "source.png"), render(1024, { fg: RED, bg: [18, 18, 20] }));
fs.writeFileSync(path.join(outDir, "tray-awake.png"), render(64, { fg: RED }));
fs.writeFileSync(path.join(outDir, "tray-driving.png"), render(64, { fg: GREEN }));
fs.writeFileSync(path.join(outDir, "tray-asleep.png"), render(64, { fg: GREY }));
console.log("icons written to", outDir);
