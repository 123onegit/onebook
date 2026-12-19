'use strict';
/** 生成应用图标 build/icon.png + build/icon.ico（纯 Node：无外部依赖的 PNG / ICO 编码） */
const fs = require('fs');
const path = require('path');
const zlib = require('zlib');

const SIZE = 256; const SS = 3; const W = SIZE * SS;

function crc32(buf) {
  let c; const table = crc32.table || (crc32.table = (() => {
    const t = new Uint32Array(256);
    for (let n = 0; n < 256; n++) { c = n; for (let k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1); t[n] = c >>> 0; }
    return t;
  })());
  let crc = 0xFFFFFFFF;
  for (let i = 0; i < buf.length; i++) crc = table[(crc ^ buf[i]) & 0xFF] ^ (crc >>> 8);
  return (crc ^ 0xFFFFFFFF) >>> 0;
}
function pngChunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length, 0);
  const td = Buffer.concat([Buffer.from(type, 'ascii'), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(td), 0);
  return Buffer.concat([len, td, crc]);
}
function encodePng(rgba, w, h) {
  const raw = Buffer.alloc((w * 4 + 1) * h);
  for (let y = 0; y < h; y++) {
    raw[y * (w * 4 + 1)] = 0;
    rgba.copy(raw, y * (w * 4 + 1) + 1, y * w * 4, (y + 1) * w * 4);
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(w, 0); ihdr.writeUInt32BE(h, 4); ihdr[8] = 8; ihdr[9] = 6; ihdr[10] = 0; ihdr[11] = 0; ihdr[12] = 0;
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
    pngChunk('IHDR', ihdr), pngChunk('IDAT', zlib.deflateSync(raw, { level: 9 })), pngChunk('IEND', Buffer.alloc(0)),
  ]);
}

function inRoundRect(px, py, x, y, w, h, r) {
  const rr = Math.min(r, w / 2, h / 2);
  const cx = Math.max(x + rr, Math.min(px, x + w - rr));
  const cy = Math.max(y + rr, Math.min(py, y + h - rr));
  const dx = px - cx, dy = py - cy;
  return dx * dx + dy * dy <= rr * rr;
}

// 设计（256 画布坐标）：品牌蓝圆角方块 + 白色翻开的书
function sample(x, y) { // 返回 [r,g,b,a] 0..255（按 256 画布）
  const insideTile = inRoundRect(x, y, 8, 8, 240, 240, 56);
  if (!insideTile) return [0, 0, 0, 0];
  // 蓝色渐变背景
  const t = Math.max(0, Math.min(1, (y - 8) / 240));
  let r = Math.round(18 - 8 * t), g = Math.round(140 - 20 * t), b = Math.round(230 - 30 * t);
  // 书本：左右两页
  const pages = [
    [44, 70, 78, 120, 14],
    [134, 70, 78, 120, 14],
  ];
  let isPage = false;
  for (const [px, py, pw, ph, pr] of pages) if (inRoundRect(x, y, px, py, pw, ph, pr)) isPage = true;
  if (isPage) { r = 255; g = 255; b = 255; }
  // 书页上的文字线条（品牌蓝）
  const lines = [
    [58, 94, 46, 8, 4], [58, 114, 46, 8, 4], [58, 134, 30, 8, 4],
    [152, 94, 46, 8, 4], [152, 114, 46, 8, 4], [152, 134, 30, 8, 4],
  ];
  for (const [lx, ly, lw, lh, lr] of lines) if (inRoundRect(x, y, lx, ly, lw, lh, lr)) { r = 12; g = 127; b = 217; }
  // 书脊中缝缺口（底部小三角）
  if (x > 122 && x < 134 && y > 178) {
    const d = Math.min(x - 122, 134 - x);
    if (y - 178 > 18 - d * 1.6) { r = 18; g = 140; b = 230; }
  }
  return [r, g, b, 255];
}

function render() {
  const out = Buffer.alloc(SIZE * SIZE * 4);
  for (let y = 0; y < SIZE; y++) {
    for (let x = 0; x < SIZE; x++) {
      let r = 0, g = 0, b = 0, a = 0;
      for (let sy = 0; sy < SS; sy++) {
        for (let sx = 0; sx < SS; sx++) {
          const px = x + (sx + 0.5) / SS, py = y + (sy + 0.5) / SS;
          // 将 256 像素坐标映射到 8..248 的图标区域（留 8px 透明边距）
          const c = sample((px / SIZE) * 256, (py / SIZE) * 256);
          const al = c[3] / 255;
          r += c[0] * al; g += c[1] * al; b += c[2] * al; a += al;
        }
      }
      const n = SS * SS; const idx = (y * SIZE + x) * 4;
      if (a > 0) { out[idx] = Math.round(r / a); out[idx + 1] = Math.round(g / a); out[idx + 2] = Math.round(b / a); out[idx + 3] = Math.round((a / n) * 255); }
    }
  }
  return out;
}

function makeIco(pngBuf, size) {
  const dir = Buffer.alloc(6); dir.writeUInt16LE(0, 0); dir.writeUInt16LE(1, 2); dir.writeUInt16LE(1, 4);
  const entry = Buffer.alloc(16);
  entry[0] = size >= 256 ? 0 : size; entry[1] = size >= 256 ? 0 : size; entry[2] = 0; entry[3] = 0;
  entry.writeUInt16LE(1, 4); entry.writeUInt16LE(32, 6); entry.writeUInt32LE(pngBuf.length, 8); entry.writeUInt32LE(6 + 16, 12);
  return Buffer.concat([dir, entry, pngBuf]);
}

const rgba = render();
const png = encodePng(rgba, SIZE, SIZE);
const outDir = path.join(__dirname, '..', 'build');
fs.mkdirSync(outDir, { recursive: true });
fs.writeFileSync(path.join(outDir, 'icon.png'), png);
fs.writeFileSync(path.join(outDir, 'icon.ico'), makeIco(png, SIZE));
console.log('icon.png', png.length, 'bytes; icon.ico', makeIco(png, SIZE).length, 'bytes');
