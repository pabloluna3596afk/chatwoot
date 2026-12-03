// Keep scrollbar styling local to the sidebar. Firefox owns its native thin
// width; WebKit supports the approved two-pixel rail directly.
export const SIDEBAR_SCROLLBAR =
  'md:[scrollbar-gutter:stable] md:[scrollbar-width:auto] md:[&::-webkit-scrollbar]:block md:[&::-webkit-scrollbar]:w-[0.125rem] md:[&::-webkit-scrollbar-track]:bg-n-slate-3 md:[&::-webkit-scrollbar-thumb]:bg-n-slate-10 md:[&::-webkit-scrollbar-thumb]:rounded-full md:[&::-webkit-scrollbar-thumb:hover]:bg-n-slate-11 md:[@supports_not_selector(::-webkit-scrollbar)]:[scrollbar-width:thin] md:[@supports_not_selector(::-webkit-scrollbar)]:[scrollbar-color:rgb(var(--slate-10))_rgb(var(--slate-3))] md:forced-colors:[scrollbar-color:auto]';

export const SIDEBAR_FOCUS =
  'focus-visible:transition-none focus-visible:!outline focus-visible:!outline-2 focus-visible:!outline-n-blue-9 focus-visible:!outline-offset-2';
