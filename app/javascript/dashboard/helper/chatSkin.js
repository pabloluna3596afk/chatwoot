import catalog from 'dashboard/assets/images/chat/catalog/themes.json';
import comunicacionLight from 'dashboard/assets/images/chat/tiles/comunicacion-light.svg';
import comunicacionDark from 'dashboard/assets/images/chat/tiles/comunicacion-dark.svg';
import corazonesLight from 'dashboard/assets/images/chat/tiles/corazones-light.svg';
import corazonesDark from 'dashboard/assets/images/chat/tiles/corazones-dark.svg';
import estudioLight from 'dashboard/assets/images/chat/tiles/estudio-light.svg';
import estudioDark from 'dashboard/assets/images/chat/tiles/estudio-dark.svg';
import doodlesLight from 'dashboard/assets/images/chat/tiles/doodles-light.svg';
import doodlesDark from 'dashboard/assets/images/chat/tiles/doodles-dark.svg';

const DEFAULT_CHAT_CANVAS = 'comunicacion';
const DEFAULT_CHAT_CANVAS_COLOR = 'original';

const LEGACY_CHAT_CANVAS = {
  classic: 'comunicacion',
  shapes: 'corazones',
  arrows: 'estudio',
};

const LEGACY_BACKGROUND = { light: '#EAE3D8', dark: '#0B141A' };
const LEGACY_TILE_SIZE = { width: 340, height: 340 };

// Each palette has a base color and a second stop for the gradient canvas.
const CHAT_CANVAS_COLORS = {
  original: null,
  sand: {
    light: ['#f4eee4', '#f0e3ce'],
    dark: ['#29241f', '#33291f'],
  },
  mint: {
    light: ['#e8f3ed', '#dceee4'],
    dark: ['#1a2a26', '#20362e'],
  },
  'soft-blue': {
    light: ['#eaf1f8', '#dfeaf6'],
    dark: ['#1b2837', '#243549'],
  },
  lavender: {
    light: ['#f1edf8', '#e9e0f3'],
    dark: ['#2a2434', '#342940'],
  },
  gray: {
    light: ['#edf0f2', '#e2e7eb'],
    dark: ['#24282d', '#2e353d'],
  },
};

const catalogAssets = import.meta.glob('../assets/images/chat/catalog/*.svg', {
  eager: true,
  query: '?url',
  import: 'default',
});

const catalogThemes = Object.fromEntries(
  catalog.themes.map(({ id, kind, bg, gradientEnd }) => [
    id,
    {
      bg,
      gradientEnd,
      ...(kind === 'tile' && {
        tileSize: catalog.tile,
        tiles: {
          light:
            catalogAssets['../assets/images/chat/catalog/' + id + '-claro.svg'],
          dark: catalogAssets[
            '../assets/images/chat/catalog/' + id + '-oscuro.svg'
          ],
        },
      }),
    },
  ])
);

const CHAT_CANVAS_THEMES = {
  plain: { bg: LEGACY_BACKGROUND },
  comunicacion: {
    bg: LEGACY_BACKGROUND,
    tileSize: LEGACY_TILE_SIZE,
    tiles: { light: comunicacionLight, dark: comunicacionDark },
  },
  ...catalogThemes,
  corazones: {
    bg: LEGACY_BACKGROUND,
    tileSize: LEGACY_TILE_SIZE,
    tiles: { light: corazonesLight, dark: corazonesDark },
  },
  estudio: {
    bg: LEGACY_BACKGROUND,
    tileSize: LEGACY_TILE_SIZE,
    tiles: { light: estudioLight, dark: estudioDark },
  },
  doodles: {
    bg: LEGACY_BACKGROUND,
    tileSize: LEGACY_TILE_SIZE,
    tiles: { light: doodlesLight, dark: doodlesDark },
  },
};

export const CHAT_CANVAS_IDS = Object.keys(CHAT_CANVAS_THEMES);
export const CHAT_CANVAS_COLOR_IDS = Object.keys(CHAT_CANVAS_COLORS);

/** Bubble colors shared across all canvases (WhatsApp-style). */
export const CHAT_SKIN = {
  bubble: {
    incoming: 'bg-white shadow-sm dark:bg-[#1f2c34] text-n-slate-12',
    outgoing: 'bg-[#dcf8c6] dark:bg-[#005c4b] text-n-slate-12',
  },
};

export function resolveChatCanvasId(canvasId) {
  const mapped = LEGACY_CHAT_CANVAS[canvasId] || canvasId;
  if (CHAT_CANVAS_IDS.includes(mapped)) return mapped;
  return DEFAULT_CHAT_CANVAS;
}

export function resolveChatCanvasColorId(colorId) {
  return CHAT_CANVAS_COLOR_IDS.includes(colorId)
    ? colorId
    : DEFAULT_CHAT_CANVAS_COLOR;
}

export function getChatCanvasAppearance(isDark, canvasId, colorId) {
  const theme = CHAT_CANVAS_THEMES[resolveChatCanvasId(canvasId)];
  const mode = isDark ? 'dark' : 'light';
  const colors = CHAT_CANVAS_COLORS[resolveChatCanvasColorId(colorId)]?.[mode];
  return {
    color: colors?.[0] ?? theme.bg[mode],
    tile: theme.tiles?.[mode],
    tileSize: theme.tileSize,
    gradientEnd: theme.gradientEnd && (colors?.[1] ?? theme.gradientEnd[mode]),
  };
}

export function chatPanelStyle(isDark, canvasId, colorId) {
  const { color, tile, tileSize, gradientEnd } = getChatCanvasAppearance(
    isDark,
    canvasId,
    colorId
  );
  const backgroundColor = color;

  if (gradientEnd) {
    return {
      backgroundColor,
      backgroundImage:
        'linear-gradient(to bottom right, ' + color + ', ' + gradientEnd + ')',
      backgroundRepeat: 'no-repeat',
      backgroundSize: '100% 100%',
    };
  }

  if (!tile) return { backgroundColor };
  // Keep CSS URLs valid if a build inlines SVGs as data URLs.
  const safeTile = tile.startsWith('data:') ? tile.replace(/#/g, '%23') : tile;

  return {
    backgroundColor,
    backgroundImage: 'url("' + safeTile + '")',
    backgroundRepeat: 'repeat',
    backgroundSize: tileSize.width + 'px ' + tileSize.height + 'px',
  };
}
