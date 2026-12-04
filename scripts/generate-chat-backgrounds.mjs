import { mkdir, writeFile } from 'node:fs/promises';
import { join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const width = 384;
const height = 320;
const strokeWidth = 1.4;

// Original curves with a shared stroke in a 40 × 40 coordinate space.
const motifs = {
  general: {
    dialogo:
      'M8 11h18q5 0 5 5v7q0 5-5 5h-8l-6 5v-5H8q-5 0-5-5v-7q0-5 5-5Z M11 19h1m5 0h1m5 0h1',
    sobre:
      'M7 12h25q3 0 3 3v13q0 3-3 3H7q-3 0-3-3V15q0-3 3-3Z M5 14l13 9q2 1 4 0l12-9',
    papel: 'M5 19 35 7 27 34l-8-11-14-4Z M19 23 32 10',
    faro: 'M14 32h12m-11-1 2-15h6l2 15M14 16h12m-11 0v-5l5-4 5 4v5M6 13l5 1m18 0 5-1M9 8l3 2m16 0 3-2',
    pin: 'M31 17c0 8-11 17-11 17S9 25 9 17a11 11 0 0 1 22 0Z M24 17a4 4 0 1 1-8 0 4 4 0 0 1 8 0Z',
    sol: 'M27 20a7 7 0 1 1-14 0 7 7 0 0 1 14 0Z M20 7v3m0 20v3M7 20h3m20 0h3M11 11l2 2m14 14 2 2m0-18-2 2M13 27l-2 2',
  },
  'salud-dental': {
    diente:
      'M20 10c-6-5-15-2-14 6 .5 4 3 7 4 12 1 4 2 6 4 5 2-1 1-9 6-9s4 8 6 9c2 1 3-1 4-5 1-5 3-8 4-12 1-8-8-11-14-6Z M16 9q4 4 8 3',
    cepillo:
      'M10 16h14q3 0 3 3t-3 3h-6l-7 5H6q-3 0-3-2t3-2h4l5-3h-5q-3 0-3-2t3-2Z M10 16v-4m4 4v-4m4 4v-4m4 4v-4M31 15v7m-3-3h6',
    espejo:
      'M30 14a7 7 0 1 1-14 0 7 7 0 0 1 14 0Z M18 19 8 31q-1 2 1 3 1 1 2-1l10-12m1-11 3 2',
    cita: 'M10 10h20q3 0 3 3v17q0 3-3 3H10q-3 0-3-3V13q0-3 3-3Z M7 17h26m-19-9v5m12-5v5m-6 8v8m-4-4h8',
    hilo: 'M12 15h16l3 6v9q0 2-2 2H11q-2 0-2-2v-9l3-6Z M13 15v-3q0-2 2-2h10q2 0 2 2v3m-8-5V7q0-3 3-3m-6 20q4-4 8 0-4 5-8 0Z',
    sonrisa:
      'M31 20a11 11 0 1 1-22 0 11 11 0 0 1 22 0Z M14 22q6 8 12 0m-10-5v.5m8-.5v.5',
  },
  restaurante: {
    taza: 'M8 16h21v5q0 8-9 8h-3q-9 0-9-8v-5Z m21 2h3q4 0 3 4-1 3-7 3M6 32h26m-17-19q3-2 1-4m7 4q3-2 1-4',
    cubiertos: 'M7 7v9q0 4 5 4t5-4V7m-5 0v25m16 0V8q-6 3-6 12h6',
    campana: 'M7 27a13 13 0 0 1 26 0m-28 0h30v3H5Z M20 14v-3m-2-1h4',
    hoja: 'M8 29C4 13 24 12 31 8c1 13-6 24-20 22m-4 5c4-8 10-13 17-17m-9 9-1-7',
    batidor:
      'M18 22c-5-4-5-11 0-13 5-3 13 3 11 8-2 6-7 7-11 5Zm0 0c-1-4 2-9 5-12m-5 12c4-1 8-4 9-8m-9 8-8 10q-1 2-3 0-1-1 0-2l8-10',
    panes:
      'M5 24c2-8 11-14 23-13 4 0 8 3 7 7-1 6-12 12-23 12-5 0-8-2-7-6Z M13 16l5 4m1-7 6 4m1-6 5 3',
  },
  'tienda-ropa': {
    percha: 'M17 11a3 3 0 1 1 5 2l-2 2v2L6 26q-3 3 1 3h26q4 0 1-3l-14-9',
    camisa: 'M14 10 6 13l-4 8 7 3 3-4v13h16V20l3 4 7-3-4-8-8-3q0 6-6 6t-6-6Z',
    bolso: 'M10 15h20l3 16H7l3-16Z m5 4v-7a5 5 0 0 1 10 0v7',
    etiqueta:
      'M8 12 19 7l15 14-12 12L7 19l1-7Z m8 1a2 2 0 1 1-4 0 2 2 0 0 1 4 0Z m-4 1Q5 17 4 9',
    boton:
      'M31 20a11 11 0 1 1-22 0 11 11 0 0 1 22 0Z M17 17h.4m5.6 0h.4m-6.4 6h.4m5.6 0h.4',
    carrete:
      'M12 11h16v3H12v-3Zm0 15h16v3H12v-3Zm3-12v12m10-12v12m-9-8 8-2m-8 6 8-2m3 2q7 0 7 5t-3 5',
  },
  'servicios-oficina': {
    libreta:
      'M11 10h18q2 0 2 2v18q0 2-2 2H11q-2 0-2-2V12q0-2 2-2Z M7 16h5m-5 5h5m-5 5h5m5-8h8m-8 5h6',
    maletin:
      'M8 14h24q2 0 2 2v13q0 2-2 2H8q-2 0-2-2V16q0-2 2-2Z M16 14v-3q0-2 2-2h4q2 0 2 2v3M6 21q14 5 28 0m-15 1h2v4h-2Z',
    bombilla:
      'M16 29c0-3-6-6-6-12a10 10 0 0 1 20 0c0 6-6 9-6 12H16Zm1 4h6m-3-6v-7m-3-3 3 3 3-3',
    grafica: 'M8 10v21h25m-20-6 6-6 5 3 8-11m-5 0h5v5',
    clip: 'M25 12 12 25q-3 3 0 6t6 0l14-14q4-4 0-8t-8 0L12 21m13-5-11 11q-1 1 0 2t2 0l12-12',
    carpeta: 'M7 11h9l4 4h12q2 0 2 2v12q0 2-2 2H7q-2 0-2-2V13q0-2 2-2Zm3 11h19',
  },
  belleza: {
    ramo: 'M17 34c3-8 6-15 12-23m-8 12c-7 2-11-2-12-8 6-1 11 2 12 8Zm5-7c-4-6-1-10 3-13 4 5 2 9-3 13Zm-6 12c5 3 11 2 14-3-6-3-11 0-14 3Z',
    esmalte: 'M16 8h8v9h-8Z m-1 9h10l5 7v7q0 2-2 2H12q-2 0-2-2v-7l5-7Z m1 9h8',
    peine:
      'M8 11h24q2 0 2 2v3q0 2-2 2H8q-2 0-2-2v-3q0-2 2-2Z m1 7v10m4-10v8m4-8v10m4-10v8m4-8v10m4-10v8m4-8v10',
    gota: 'M20 7c3 6 10 12 10 18a10 10 0 0 1-20 0c0-6 7-12 10-18Zm-5 19q1 4 5 4',
    espejo:
      'M28 15a8 8 0 1 1-16 0 8 8 0 0 1 16 0Zm-6 8v9q0 2-2 2t-2-2v-9m5-13-6 6m8-2-3 3',
    lazo: 'M18 19c-6-7-12-8-12-2v6c0 6 6 5 12-2m4-2c6-7 12-8 12-2v6c0 6-6 5-12-2m-4-3h4v4h-4Zm1 4-5 10m7-10 5 10',
  },
  educacion: {
    libro:
      'M20 13q-6-5-15-3v19q9-2 15 3 6-5 15-3V10q-9-2-15 3Zm0 0v19M9 16q4-1 8 2m6 0q4-3 8-2',
    lapiz: 'M8 25 24 9q2-2 4 0l3 3q2 2 0 4L15 32l-8 1 1-8ZM20 13l7 7M8 25l7 7',
    globo:
      'M28 16a9 9 0 1 1-18 0 9 9 0 0 1 18 0ZM19 7q-7 9 0 18 7-9 0-18m-9 9h18m2-7a12 12 0 0 1-11 19v5m-6 0h12',
    birrete: 'M4 16 20 9l16 7-16 7-16-7Zm7 4v6q9 7 18 0v-6m5-3v10',
    regla: 'M7 27 27 7l6 6-20 20-6-6Zm6-6 3 3m2-8 3 3m2-8 3 3',
    avion: 'M7 19 33 9 27 31l-7-8-13-4Zm13 4L32 10m-8 17-5 5v-9',
  },
  comunicacion: {
    globos:
      'M12 11h16a5 5 0 0 1 5 5v6a5 5 0 0 1-5 5h-6l-5 5v-5h-5a5 5 0 0 1-5-5v-6a5 5 0 0 1 5-5Z M13 18h1m5 0h1m5 0h1M4 19v6a5 5 0 0 0 5 5h2',
    telefono:
      'M15 6h11q4 0 4 4v20q0 4-4 4H15q-4 0-4-4V10q0-4 4-4Z M12 11h17m-17 16h17m-10 4h3M16 18l3 3 5-5',
    avion: 'M5 17 34 8 28 31 20 24l-5 5v-8L5 17Zm10 4 18-12M20 24l-5-3',
    microfono:
      'M20 6a5 5 0 0 1 5 5v9a5 5 0 0 1-10 0v-9a5 5 0 0 1 5-5Zm-10 12v2a10 10 0 0 0 20 0v-2M20 30v4m-5 0h10M16 14h3m-3 4h3',
    auriculares:
      'M8 21v-3a12 12 0 0 1 24 0v3M8 20h3q3 0 3 3v4q0 3-3 3H9q-3 0-3-3v-4q0-3 2-3Zm24 0h-3q-3 0-3 3v4q0 3 3 3h2q3 0 3-3v-4q0-3-2-3Zm0 10q-2 5-8 5h-3',
    enviado: 'M7 18l7 8 16-17M14 31l4 3 16-18M8 11h8',
    notificacion:
      'M9 28h22l-3-5v-5a8 8 0 0 0-16 0v5l-3 5Zm7 3q4 5 8 0M20 7v3M9 11 7 8m24 3 2-3',
    onda: 'M6 20h2m4-5v10m5-14v18m6-21v24m6-17v10m4-5h2 M13 7h.5m13 26h.5',
  },
  corazones: {
    corazon:
      'M20 31 8 20a7 7 0 0 1 10-10l2 3 2-3a7 7 0 0 1 10 10L20 31Zm-8-15q0-3 3-3',
    carta:
      'M8 13h24q2 0 2 2v13q0 2-2 2H8q-2 0-2-2V15q0-2 2-2Zm0 3 8 6m16-6-8 6M17 21q2-2 3 1 2-3 4-1 2 2-4 6-5-4-3-6Z',
    estrella:
      'M20 6l4 9 10 1-7 7 2 10-9-5-9 5 2-10-7-7 10-1 4-9Zm-12 1v5m-2-2h4m22 17v6m-3-3h6',
    nota: 'M17 27V12l15-4v15m-15-7 15-4M17 27c0 3-4 6-7 5-4-1-2-5 2-6 2-1 5-1 5 1Zm15-4c0 3-4 6-7 5-4-1-2-5 2-6 2-1 5-1 5 1Z',
    destello:
      'M20 7q1 11 12 13-11 2-12 13-2-11-13-13 11-2 13-13Zm9 1v5m-2-3h5M9 28v6m-3-3h6',
    regalo:
      'M9 16h22v5H9Zm2 5h18v12H11Zm9-5v17M20 16c-10 0-12-8-7-8 3 0 5 3 7 8Zm0 0c10 0 12-8 7-8-3 0-5 3-7 8Z',
    pulso:
      'M5 21h9l3-6 4 10 3-4h11M20 32l-5-4m10 0-5 4M9 18a6 6 0 0 1 11-5 6 6 0 0 1 11 5',
    flor: 'M20 10c-4-7-10-2-8 4-7 0-8 7-2 9-4 5 1 11 7 6 3 6 10 5 10-2 7 1 9-6 3-9 5-6-2-10-7-7-1-2-2-2-3-1Zm4 10a4 4 0 1 1-8 0 4 4 0 0 1 8 0Z',
  },
  estudio: {
    libro:
      'M8 9h24v23H8q-4-1-3-5V13q0-4 3-4Zm0 0v18m-3 2q0-3 4-3h23m-18-12h12m-12 5h8',
    lapiz:
      'M7 28 25 8q2-2 4 0l3 3q2 2 0 4L14 34l-7 1 0-7Zm0 0 7 6m7-21 7 7M12 28l12-13',
    lampara:
      'M11 11 24 8l6 10-18 5-1-12Zm13-3 5-4m-2 17 5 8v3H11m4-7-3 4m9-4v4',
    lista:
      'M14 9H9q-2 0-2 2v21q0 2 2 2h22q2 0 2-2V11q0-2-2-2h-5M14 8h3q0-3 3-3t3 3h3v5H14Zm-2 12 2 2 3-4m4 3h7m-16 7 2 2 3-4m4 3h7',
    marcador: 'M14 7h12q2 0 2 2v24l-8-5-8 5V9q0-2 2-2Zm3 5h6m-6 5h6m-3 5v3',
    goma: 'M17 10q2-2 4 0l11 11q2 2 0 4l-6 6H15L6 22Zm-2 21-4-5 13-13m-7 21h16',
    reloj:
      'M32 21a12 12 0 1 1-24 0 12 12 0 0 1 24 0Zm-12-7v8l5 2M11 8l-4-3m22 3 4-3m-23 25-3 4m23-4 3 4',
    hojas: 'M8 8h17l5 5v18H8V8Zm17 0v6h5M13 17h12m-12 5h10m-10 5h8m-9 7h22V16',
  },
  doodles: {
    nube: 'M11 27a6 6 0 0 1-2-11 8 8 0 0 1 15-3 7 7 0 1 1 4 14H11Zm4 3-2 4m7-4-2 4m7-4-2 4',
    luna: 'M28 28A12 12 0 1 1 17 8a12 12 0 0 0 11 20Zm2-18v7m-4-4h8m-8 5v4m-2-2h4',
    rayo: 'm22 5-12 17h9l-2 13 13-18h-9l1-12ZM8 9v4m-2-2h4m22 17v5m-2-2h4',
    cafe: 'M9 17h19v5a8 8 0 0 1-8 8h-3a8 8 0 0 1-8-8Zm19 2h3a3 3 0 0 1 0 6h-3M7 33h24M15 14q4-2 1-6m7 6q4-2 1-6',
    cohete:
      'M15 24c1-9 7-15 17-16-1 10-6 17-15 18m-2-2-5 1-3-3c4-5 5-5 11-5m-1 9-1 7 4 0c4-3 4-4 5-8m-12 3-6 6m3-5-4 4m22-16a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z',
    paraguas:
      'M6 20a14 14 0 0 1 28 0q-4-3-7 0-3-3-7 0-4-3-7 0-3-3-7 0Zm14-14v2m0 12v11a3 3 0 0 0 6 0M11 24l-2 4m22-4-2 4',
    montana: 'm6 30 11-18 7 12 4-7 7 13H6Zm7-11 4 3 4-3m9-13v6m-3-3h6',
    cactus:
      'M14 27v-5h-3q-4 0-4-4v-3a2 2 0 0 1 4 0v2q0 1 1 1h2v-7a4 4 0 0 1 8 0v11h3v-4a2 2 0 0 1 4 0v5q0 4-4 4h-3M10 28h20l-3 6H13l-3-6Z',
  },
};

const families = [
  ['plain', 'Sin fondo', ['#EAE3D8'], ['#0B141A']],
  [
    'comunicacion',
    'Comunicación',
    ['#EAE3D8', '#63564c', 0.17],
    ['#0B141A', '#9aa9b5', 0.16],
  ],
  [
    'general',
    'General',
    ['#edf3f6', '#47687a', 0.17],
    ['#1b242d', '#9ab9d0', 0.16],
  ],
  [
    'salud-dental',
    'Salud dental',
    ['#edf5f3', '#3b746d', 0.17],
    ['#1a2929', '#89c4b8', 0.16],
  ],
  [
    'restaurante',
    'Restaurante',
    ['#f8f0e7', '#906449', 0.17],
    ['#2a231f', '#d2a98e', 0.16],
  ],
  [
    'tienda-ropa',
    'Tienda de ropa',
    ['#f4eff8', '#7d5d98', 0.17],
    ['#282231', '#c9aedc', 0.16],
  ],
  [
    'servicios-oficina',
    'Servicios de oficina',
    ['#edf1f7', '#576d8e', 0.17],
    ['#1d2633', '#a6bbdb', 0.16],
  ],
  [
    'belleza',
    'Belleza',
    ['#f8eef1', '#956277', 0.17],
    ['#2c222a', '#d3a5ba', 0.16],
  ],
  [
    'educacion',
    'Educación',
    ['#f1f4e9', '#677b4a', 0.17],
    ['#252921', '#b5c68f', 0.16],
  ],
  ['liso', 'Liso', ['#edf1f4'], ['#222831']],
  ['degradado', 'Degradado', ['#eff4f7', '#e9f0eb'], ['#202a34', '#212b29']],
  [
    'corazones',
    'Corazones',
    ['#EAE3D8', '#815a66', 0.17],
    ['#0B141A', '#c8a5af', 0.16],
  ],
  [
    'estudio',
    'Estudio',
    ['#EAE3D8', '#5b625f', 0.17],
    ['#0B141A', '#a9bcb5', 0.16],
  ],
  [
    'doodles',
    'Doodles',
    ['#EAE3D8', '#6a675a', 0.17],
    ['#0B141A', '#b9b4a3', 0.16],
  ],
];

const motifCount = 40;
const markCount = 14;
const candidateCount = 56;

const marks = {
  'mark-plus': 'M20 12v16m-8-8h16',
  'mark-arc': 'M12 25q6-9 16-9',
  'mark-ring': 'M27 20a7 7 0 1 1-14 0 7 7 0 0 1 14 0Z',
};

function seededRandom(id) {
  let state = Array.from(id).reduce(
    // eslint-disable-next-line no-bitwise -- Fold each byte into the 32-bit seed.
    (hash, char) => Math.imul(hash ^ char.charCodeAt(0), 16777619),
    2166136261
  );
  return limit => {
    // eslint-disable-next-line no-bitwise -- Convert the generator state to unsigned 32-bit.
    state = (Math.imul(state, 1664525) + 1013904223) >>> 0;
    return Math.floor((state / 4294967296) * limit);
  };
}

function wrapDistance(x, y, placement) {
  const dx = Math.abs(x - placement.x);
  const dy = Math.abs(y - placement.y);
  return Math.hypot(Math.min(dx, width - dx), Math.min(dy, height - dy));
}

function createLayout(id, motifNames) {
  const random = seededRandom(id);
  const occupied = [];
  // Sample on a torus so no edge gets a special gap when the tile repeats.
  const place = (name, size) => {
    const best = Array.from({ length: candidateCount }, () => {
      const x = random(width);
      const y = random(height);
      const gap = Math.min(
        ...occupied.map(item => wrapDistance(x, y, item) - item.size / 2)
      );
      return { x, y, gap };
    }).reduce((first, second) => (second.gap > first.gap ? second : first));

    const placement = {
      x: best.x,
      y: best.y,
      size,
      angle: random(35) - 17,
      name,
    };
    occupied.push(placement);
    return placement;
  };

  // Give every motif a turn before starting a new, independently shuffled round.
  const motifOrder = Array.from(
    { length: Math.ceil(motifCount / motifNames.length) },
    () =>
      motifNames
        .map(name => ({ name, order: random(1000000) }))
        .sort((first, second) => first.order - second.order)
        .map(({ name }) => name)
  )
    .flat()
    .slice(0, motifCount);
  const main = motifOrder.map((name, index) => {
    if (index < 10) return place(name, 40 + random(5));
    if (index < 30) return place(name, 32 + random(7));
    return place(name, 25 + random(7));
  });
  const markNames = Object.keys(marks);
  const secondary = Array.from({ length: markCount }, (_, index) =>
    place(markNames[index % markNames.length], 6 + random(4))
  );
  return [...main, ...secondary];
}

function wrapMotif({ x, y, size, angle, name }) {
  // All artwork fits the 40 × 40 space. This bound covers rotated strokes.
  const reach = size * 0.72 + strokeWidth;
  const horizontal = [x];
  const vertical = [y];
  if (x < reach) horizontal.push(x + width);
  if (x > width - reach) horizontal.push(x - width);
  if (y < reach) vertical.push(y + height);
  if (y > height - reach) vertical.push(y - height);

  return horizontal.flatMap(left =>
    vertical.map(top => {
      const transform = `translate(${left} ${top}) rotate(${angle}) scale(${size / 40}) translate(-20 -20)`;
      return `    <use href="#${name}" transform="${transform}"/>`;
    })
  );
}

function renderSvg({ id, name, mode, palette }, placements) {
  const [, accent, opacity] = palette;
  const symbols = Object.entries({ ...motifs[id], ...marks }).map(
    ([key, path]) =>
      `    <path id="${key}" d="${path}" vector-effect="non-scaling-stroke"/>`
  );
  const parts = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    `<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}" viewBox="0 0 ${width} ${height}" overflow="hidden" role="img" aria-labelledby="titulo" data-motifs="${motifCount}" data-marks="${markCount}">`,
    `  <title id="titulo">${name} · ${mode}</title>`,
    '  <metadata>Diseño vectorial original. CC0-1.0. Tesela repetible.</metadata>',
    '  <defs>',
    ...symbols,
    '  </defs>',
    `  <g fill="none" stroke="${accent}" opacity="${opacity}" stroke-width="${strokeWidth}" stroke-linecap="round" stroke-linejoin="round">`,
    ...placements.flatMap(wrapMotif),
    '  </g>',
    '</svg>',
    '',
  ];
  return parts.join('\n');
}

const outputRoot = resolve(
  process.argv[2] ??
    fileURLToPath(
      new URL(
        '../app/javascript/dashboard/assets/images/chat/catalog',
        import.meta.url
      )
    )
);

await mkdir(outputRoot, { recursive: true });
const themes = await Promise.all(
  families.map(async ([id, name, light, dark]) => {
    const bg = { light: light[0], dark: dark[0] };
    if (!motifs[id]) {
      const gradientEnd =
        id === 'degradado' ? { light: light[1], dark: dark[1] } : undefined;
      return { id, bg, ...(gradientEnd && { gradientEnd }) };
    }

    const layout = createLayout(id, Object.keys(motifs[id]));
    await Promise.all(
      [
        ['claro', light],
        ['oscuro', dark],
      ].map(([mode, palette]) => {
        const svg = renderSvg({ id, name, mode, palette }, layout);
        return writeFile(join(outputRoot, id + '-' + mode + '.svg'), svg);
      })
    );

    return { id, kind: 'tile', bg };
  })
);

await writeFile(
  join(outputRoot, 'themes.json'),
  JSON.stringify({ tile: { width, height }, themes }, null, 2) + '\n'
);
const tileCount = themes.filter(theme => theme.kind === 'tile').length;
process.stdout.write(`Generated ${tileCount * 2} chat background SVGs.\n`);
