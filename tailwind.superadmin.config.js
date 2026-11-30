// The super admin stylesheet is built from its own files only; the shared theme comes from the root config.
const base = require('./tailwind.config');

module.exports = {
  ...base,
  theme: {
    ...base.theme,
    extend: {
      ...base.theme.extend,
      backgroundImage: {
        ...base.theme.extend.backgroundImage,
        'pixel-band': [
          'linear-gradient(to right, rgb(var(--solid-1)) 0.0625rem, transparent 0.0625rem)',
          'linear-gradient(to bottom, rgb(var(--solid-1)) 0.0625rem, transparent 0.0625rem)',
          'radial-gradient(circle at 88% 10%, rgb(var(--blue-9) / 0.6), transparent 38%)',
          'radial-gradient(circle at 62% 110%, rgb(var(--blue-8) / 0.55), transparent 42%)',
          'radial-gradient(circle at 30% -20%, rgb(var(--blue-7) / 0.4), transparent 45%)',
          'linear-gradient(to right, rgb(var(--blue-2)), rgb(var(--blue-4)))',
        ].join(', '),
      },
      backgroundSize: {
        ...base.theme.extend.backgroundSize,
        'pixel-grid':
          '0.5rem 0.5rem, 0.5rem 0.5rem, 100% 100%, 100% 100%, 100% 100%, 100% 100%',
      },
      screens: {
        touch: { raw: '(pointer: coarse)' },
      },
    },
  },
  content: [
    './app/views/layouts/super_admin/**/*.erb',
    './app/views/super_admin/**/*.erb',
    './app/views/fields/**/*.erb',
    './app/views/installation/**/*.erb',
    './enterprise/app/views/super_admin/**/*.erb',
    './enterprise/app/views/fields/**/*.erb',
    './app/helpers/super_admin/*.{rb,yml}',
    './app/javascript/entrypoints/superadmin.js',
    './app/javascript/superadmin_pages/**/*.{vue,js}',
    './app/javascript/superadmin/**/*.js',
    './app/javascript/shared/components/charts/BarChart.vue',
  ],
};
