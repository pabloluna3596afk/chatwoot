# Chat background canvas

Hand-drawn stroke tiles composed in-repo from drafts under `docs/chat-canvas-drafts/`.

- Output tiles: `tiles/{theme}-light.svg`, `tiles/{theme}-dark.svg`
- Previews: `previews/{theme}-light.svg`, `previews/{theme}-dark.svg`
- Regenerate: `node scripts/apply-canvas-drafts.mjs`

## Original catalog

Seven themed tiles cover General, Dental care, Restaurant, Clothing store, Office services, Beauty, and Education. The catalog also includes a solid color and a gradient. Each themed tile has a light and dark transparent SVG under `catalog/`. The generated catalog metadata provides each original base color and the original gradient stops.

The artwork was drawn for this project and is dedicated to the public domain under CC0-1.0. Dental care uses 26 motifs per tile. The other themed tiles use 18. All catalog tiles repeat at 384 × 320 px. The selected background color appears beneath the tiles. [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)

Run `node scripts/generate-chat-backgrounds.mjs` to regenerate the catalog. Pass an output directory as the first argument to generate a separate copy.
