// A fixed six-pixel native rail prevents layout shifts. Transparent borders
// leave two pixels painted at rest; the hover composable reduces those borders.
// Firefox owns the width of its native thin scrollbar.
export const SIDEBAR_SCROLLBAR =
  'md:[scrollbar-gutter:stable] md:[scrollbar-width:auto] md:[&::-webkit-scrollbar]:block md:[&::-webkit-scrollbar]:w-1.5 md:[&::-webkit-scrollbar-track]:bg-n-slate-3 md:[&::-webkit-scrollbar-track]:rounded-full md:[&::-webkit-scrollbar-track]:border-solid md:[&::-webkit-scrollbar-track]:border-transparent md:[&::-webkit-scrollbar-track]:bg-clip-padding md:[&::-webkit-scrollbar-thumb]:bg-n-slate-10 md:[&::-webkit-scrollbar-thumb]:border-solid md:[&::-webkit-scrollbar-thumb]:border-transparent md:[&::-webkit-scrollbar-thumb]:bg-clip-padding md:[&::-webkit-scrollbar-thumb]:rounded-full md:[&::-webkit-scrollbar-thumb]:border-y md:[&::-webkit-scrollbar-thumb:hover]:bg-n-slate-11 md:[&::-webkit-scrollbar-thumb:active]:!border-x-0 md:[@supports_not_selector(::-webkit-scrollbar)]:[scrollbar-width:thin] md:[@supports_not_selector(::-webkit-scrollbar)]:[scrollbar-color:rgb(var(--slate-10))_rgb(var(--slate-3))] md:forced-colors:[scrollbar-color:auto]';

export const SIDEBAR_SCROLLBAR_BORDERS = [
  'md:[&::-webkit-scrollbar-track]:border-x-2 md:[&::-webkit-scrollbar-thumb]:border-x-2',
  'md:[&::-webkit-scrollbar-track]:border-x md:[&::-webkit-scrollbar-thumb]:border-x',
  'md:[&::-webkit-scrollbar-track]:border-x-0 md:[&::-webkit-scrollbar-thumb]:border-x-0',
];

export const SIDEBAR_FOCUS =
  'focus-visible:transition-none focus-visible:!outline focus-visible:!outline-2 focus-visible:!outline-n-blue-9 focus-visible:!outline-offset-2';
