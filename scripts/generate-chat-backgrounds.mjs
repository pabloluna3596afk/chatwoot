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
};

const families = [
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
];

// Staggered rows and wrapped edge placements keep the pattern continuous.
const placements = [
  [4, 12, 38, -12],
  [88, 45, 31, 11],
  [168, 21, 39, -6],
  [271, 41, 33, 13],
  [343, 86, 40, -11],
  [42, 123, 35, 11],
  [131, 111, 42, -12],
  [223, 95, 36, 8],
  [284, 153, 41, -8],
  [12, 213, 40, 9],
  [89, 188, 36, -12],
  [187, 175, 39, 7],
  [348, 233, 32, -10],
  [47, 278, 37, 10],
  [145, 260, 41, -8],
  [229, 234, 33, 13],
  [300, 284, 39, -9],
  [197, 316, 38, 8],
];
const densePlacements = [
  [286, 94, 28, -10],
  [148, 208, 25, 9],
  [64, 4, 27, 12],
  [184, 124, 28, -13],
  [88, 250, 26, 11],
  [10, 88, 27, -8],
  [340, 316, 24, 10],
  [88, 136, 26, -11],
];
const motifOrder = [0, 1, 3, 5, 4, 2, 0, 4, 3, 1, 5, 2, 1, 0, 4, 5, 2, 3];
const denseMotifOrder = [2, 1, 5, 3, 4, 2, 0, 5];

const spacingMarks = [
  [38, 62, 7],
  [124, 48, 9],
  [219, 50, 7],
  [323, 27, 8],
  [88, 100, 7],
  [179, 78, 8],
  [256, 126, 7],
  [366, 145, 7],
  [51, 165, 9],
  [142, 165, 8],
  [236, 163, 8],
  [322, 186, 7],
  [50, 232, 8],
  [114, 225, 7],
  [185, 224, 8],
  [272, 217, 8],
  [96, 291, 8],
  [249, 287, 7],
  [356, 283, 8],
  [126, 7, 6],
];
const markPaths = [
  'M20 7v26M7 20h26',
  'M12 25q6-9 16-9',
  'M20 12a8 8 0 1 1 0 16 8 8 0 1 1 0-16Z',
];

function wrapPath(path, [x, y, size, angle = 0]) {
  const reach = size * 0.7;
  const horizontal = [x];
  const vertical = [y];
  if (x < reach) horizontal.push(x + width);
  if (x > width - reach) horizontal.push(x - width);
  if (y < reach) vertical.push(y + height);
  if (y > height - reach) vertical.push(y - height);
  return horizontal
    .flatMap(left =>
      vertical.map(top => {
        const transform =
          'translate(' +
          left +
          ' ' +
          top +
          ') rotate(' +
          angle +
          ') scale(' +
          size / 40 +
          ') translate(-20 -20)';
        return (
          '    <path d="' +
          path +
          '" transform="' +
          transform +
          '" vector-effect="non-scaling-stroke"/>'
        );
      })
    )
    .join('\n');
}

function renderSvg({ id, name, mode, palette }, familyIndex, positions, order) {
  const [base, accent, opacity] = palette;
  const aspectRatio = id === 'degradado' ? ' preserveAspectRatio="none"' : '';
  const parts = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<svg xmlns="http://www.w3.org/2000/svg" width="' +
      width +
      '" height="' +
      height +
      '" viewBox="0 0 ' +
      width +
      ' ' +
      height +
      '"' +
      aspectRatio +
      ' overflow="hidden" role="img" aria-labelledby="titulo">',
    '  <title id="titulo">' + name + ' · ' + mode + '</title>',
    '  <metadata>Diseño vectorial original. CC0-1.0. ' +
      (motifs[id] ? 'Tesela repetible.' : 'Superficie sin dibujo.') +
      '</metadata>',
  ];
  if (id === 'degradado') {
    parts.push(
      '  <defs><linearGradient id="color" x1="0%" y1="0%" x2="100%" y2="100%">' +
        '<stop stop-color="' +
        base +
        '"/><stop offset="1" stop-color="' +
        accent +
        '"/></linearGradient></defs>'
    );
  }
  parts.push(
    '  <rect width="' +
      width +
      '" height="' +
      height +
      '" fill="' +
      (id === 'degradado' ? 'url(#color)' : base) +
      '"/>'
  );
  if (motifs[id]) {
    const originalPaths = Object.values(motifs[id]);
    parts.push(
      '  <g fill="none" stroke="' +
        accent +
        '" opacity="' +
        opacity +
        '" stroke-width="' +
        strokeWidth +
        '" stroke-linecap="round" stroke-linejoin="round">'
    );
    positions.forEach((placement, index) => {
      parts.push(
        wrapPath(
          originalPaths[(order[index] + familyIndex) % originalPaths.length],
          placement
        )
      );
    });
    spacingMarks.forEach((placement, index) => {
      parts.push(
        wrapPath(markPaths[(index + familyIndex) % markPaths.length], placement)
      );
    });
    parts.push('  </g>');
  }
  return [...parts, '</svg>', ''].join('\n');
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
  families.map(async ([id, name, light, dark], familyIndex) => {
    const dense = id === 'salud-dental';
    const positions = dense ? [...placements, ...densePlacements] : placements;
    const order = dense ? [...motifOrder, ...denseMotifOrder] : motifOrder;

    await Promise.all(
      [
        ['claro', light],
        ['oscuro', dark],
      ].map(([mode, palette]) => {
        const svg = renderSvg(
          { id, name, mode, palette },
          familyIndex,
          positions,
          order
        );
        return writeFile(join(outputRoot, id + '-' + mode + '.svg'), svg);
      })
    );

    const surface = id === 'degradado' ? 'gradient' : 'solid';
    return {
      id,
      kind: motifs[id] ? 'tile' : surface,
      bg: { light: light[0], dark: dark[0] },
    };
  })
);

await writeFile(
  join(outputRoot, 'themes.json'),
  JSON.stringify({ tile: { width, height }, themes }, null, 2) + '\n'
);
process.stdout.write(`Generated ${themes.length * 2} chat background SVGs.\n`);
