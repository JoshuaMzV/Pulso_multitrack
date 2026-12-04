// Generador QR SVG offline (ISO/IEC 18004, byte mode, ECC L, versiones 1-2) y escáner por cámara.

const GF_EXP = new Uint8Array(512);
const GF_LOG = new Uint8Array(256);
(() => {
  let x = 1;
  for (let i = 0; i < 255; i++) {
    GF_EXP[i] = x;
    GF_LOG[x] = i;
    x <<= 1;
    if (x & 0x100) x ^= 0x11d;
  }
  for (let i = 255; i < 512; i++) GF_EXP[i] = GF_EXP[i - 255];
})();

const gfMul = (a, b) => (a && b ? GF_EXP[GF_LOG[a] + GF_LOG[b]] : 0);

function rsGenerator(degree) {
  let poly = [1];
  for (let i = 0; i < degree; i++) {
    const next = new Array(poly.length + 1).fill(0);
    const factor = GF_EXP[i];
    for (let j = 0; j < poly.length; j++) {
      next[j] ^= poly[j];
      next[j + 1] ^= gfMul(poly[j], factor);
    }
    poly = next;
  }
  return poly;
}

function rsRemainder(data, eccLen) {
  const gen = rsGenerator(eccLen);
  const res = new Uint8Array(data.length + eccLen);
  res.set(data);
  for (let i = 0; i < data.length; i++) {
    const coef = res[i];
    if (!coef) continue;
    for (let j = 0; j < gen.length; j++) res[i + j] ^= gfMul(gen[j], coef);
  }
  return res.slice(data.length);
}

const VERSIONS = [
  { ver: 1, size: 21, dataBytes: 19, eccBytes: 7, align: [] },
  { ver: 2, size: 25, dataBytes: 34, eccBytes: 10, align: [6, 18] },
];

function encodeBytes(text) {
  const bytes = new TextEncoder().encode(text);
  const spec = VERSIONS.find(v => bytes.length + 2 <= v.dataBytes);
  if (!spec) throw new Error('Texto demasiado largo para QR');
  const bits = [];
  const pushBits = (val, len) => {
    for (let i = len - 1; i >= 0; i--) bits.push((val >> i) & 1);
  };
  pushBits(0b0100, 4); // Byte mode
  pushBits(bytes.length, 8);
  for (const b of bytes) pushBits(b, 8);
  const totalBits = spec.dataBytes * 8;
  pushBits(0, Math.min(4, totalBits - bits.length));
  while (bits.length % 8) bits.push(0);
  const data = [];
  for (let i = 0; i < bits.length; i += 8) {
    let byte = 0;
    for (let b = 0; b < 8; b++) byte = (byte << 1) | bits[i + b];
    data.push(byte);
  }
  for (let i = 0; data.length < spec.dataBytes; i++) data.push(i % 2 ? 0x11 : 0xec);
  const ecc = rsRemainder(data, spec.eccBytes);
  return { spec, codewords: [...data, ...ecc] };
}

function buildMatrix(text) {
  const { spec, codewords } = encodeBytes(text);
  const n = spec.size;
  const grid = Array.from({ length: n }, () => new Array(n).fill(-1));
  const reserved = Array.from({ length: n }, () => new Array(n).fill(0));

  const set = (r, c, v, lock = true) => {
    if (r < 0 || c < 0 || r >= n || c >= n) return;
    grid[r][c] = v ? 1 : 0;
    if (lock) reserved[r][c] = 1;
  };

  const drawFinder = (r0, c0) => {
    for (let dr = -1; dr <= 7; dr++) {
      for (let dc = -1; dc <= 7; dc++) {
        const r = r0 + dr, c = c0 + dc;
        if (r < 0 || c < 0 || r >= n || c >= n) continue;
        const inOuter = dr >= 0 && dr <= 6 && dc >= 0 && dc <= 6;
        const onBorder = dr === 0 || dr === 6 || dc === 0 || dc === 6;
        const inCore = dr >= 2 && dr <= 4 && dc >= 2 && dc <= 4;
        set(r, c, inOuter && (onBorder || inCore) ? 1 : 0);
      }
    }
  };

  drawFinder(0, 0);
  drawFinder(0, n - 7);
  drawFinder(n - 7, 0);

  if (spec.align.length) {
    const p = spec.align[1];
    for (let dr = -2; dr <= 2; dr++) {
      for (let dc = -2; dc <= 2; dc++) {
        set(p + dr, p + dc, Math.abs(dr) === 2 || Math.abs(dc) === 2 || (dr === 0 && dc === 0) ? 1 : 0);
      }
    }
  }

  for (let i = 8; i < n - 8; i++) {
    set(6, i, i % 2 === 0 ? 1 : 0);
    set(i, 6, i % 2 === 0 ? 1 : 0);
  }
  set(n - 8, 8, 1);

  for (let i = 0; i < 9; i++) {
    if (i !== 6) { reserved[8][i] = 1; reserved[i][8] = 1; }
  }
  for (let i = 0; i < 8; i++) {
    reserved[8][n - 1 - i] = 1;
    reserved[n - 1 - i][8] = 1;
  }

  let bitIdx = 0;
  let dir = -1;
  for (let col = n - 1; col > 0; col -= 2) {
    if (col === 6) col--;
    for (let i = 0; i < n; i++) {
      const r = dir === -1 ? n - 1 - i : i;
      for (let dc = 0; dc < 2; dc++) {
        const c = col - dc;
        if (reserved[r][c]) continue;
        const byteIdx = bitIdx >> 3;
        const bit = byteIdx < codewords.length ? (codewords[byteIdx] >> (7 - (bitIdx & 7))) & 1 : 0;
        // Máscara 0: (r + c) % 2 === 0
        grid[r][c] = bit ^ ((r + c) % 2 === 0 ? 1 : 0);
        bitIdx++;
      }
    }
    dir *= -1;
  }

  // Formato: ECC L (01) + Mask 0 (000) -> 01000 -> BCH + XOR 101010000010010 = 111011111000100 (0x77c4)
  const fmt = 0x77c4;
  for (let i = 0; i < 15; i++) {
    const bit = (fmt >> (14 - i)) & 1;
    if (i < 6) grid[8][i] = bit;
    else if (i < 8) grid[8][i + 1] = bit;
    else grid[n - 15 + i][8] = bit;

    if (i < 8) grid[8][n - 1 - i] = bit;
    else if (i < 9) grid[7][8] = bit;
    else grid[14 - i][8] = bit;
  }
  return grid;
}

export function renderQrSvg(text, sizePx = 156) {
  const matrix = buildMatrix(text);
  const n = matrix.length;
  const rects = [];
  for (let r = 0; r < n; r++) {
    for (let c = 0; c < n; c++) {
      if (matrix[r][c] === 1) rects.push(`<rect x="${c + 2}" y="${r + 2}" width="1" height="1"/>`);
    }
  }
  const view = n + 4;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${sizePx}" height="${sizePx}" viewBox="0 0 ${view} ${view}" shape-rendering="crispEdges"><rect width="${view}" height="${view}" fill="#fff"/><g fill="#000">${rects.join('')}</g></svg>`;
}

export function isQrScannerSupported() {
  return typeof window !== 'undefined' && 'BarcodeDetector' in window && !!navigator.mediaDevices?.getUserMedia;
}

export async function scanQrCode(videoEl, onCode, onError) {
  if (!isQrScannerSupported()) {
    onError?.('Tu navegador no soporta escáner QR por cámara. Escribe el código manualmente.');
    return () => {};
  }
  const detector = new window.BarcodeDetector({ formats: ['qr_code'] });
  let active = true;
  let stream = null;
  let raf = 0;
  try {
    stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: 'environment' } });
    videoEl.srcObject = stream;
    await videoEl.play();
    const tick = async () => {
      if (!active) return;
      try {
        const codes = await detector.detect(videoEl);
        if (codes.length && codes[0].rawValue) {
          active = false;
          stop();
          onCode(codes[0].rawValue);
          return;
        }
      } catch (_) {}
      raf = window.requestAnimationFrame(tick);
    };
    raf = window.requestAnimationFrame(tick);
  } catch (err) {
    onError?.(err?.message || 'No se pudo abrir la cámara.');
  }
  function stop() {
    active = false;
    if (raf) window.cancelAnimationFrame(raf);
    if (stream) stream.getTracks().forEach(t => t.stop());
    videoEl.srcObject = null;
  }
  return stop;
}
