# WalkMaps Engineering Integration Plan

This plan establishes the standard practices for integrating and evolving the visual design language within the WalkMaps codebase.

## Token Single Source of Truth

The central master file `design-system/tokens.json` acts as the single source of truth for the entire application across all platforms.

### Building Platform Tokens
We implement **Style Dictionary** to transform our global JSON tokens into platform-specific outputs.

```bash
# Style dictionary command to ingest and transform.
style-dictionary build
```
This output ensures that:
- **Web/React:** Will receive direct CSS Custom Properties equivalent variables (`--wm-color-primary`).
- **iOS:** Receives Swift color and styling enumerations for SwiftUI maps overlays.
- **Android:** Receives XML resource files defining dimensions and material colors.

## Maintaining Consistency

### Linters & Hooks
1. **CSS Linting (`stylelint`):** We enforce `@stylelint/stylelint-color-format` configurations banning hardcoded hex codes outside the `style.css` definitions. Developers must strictly use `var(--wm-color-something)`.
2. **ESLint (`eslint-plugin-tailwind` or equivalent config):** Enforce strict mappings to our spacing grid. Margins and paddings should operate entirely on halves (`4px`) and wholes (`8px`).

### Component Structures
- Any floating UI components Must rely entirely on the `--gp-bg`, `--gp-border`, and `--gp-backdrop` CSS variables defined in `:root` and `[data-theme="dark"]` to ensure glassmorphic consistency.

## Cartographic Synchronization
1. Map Layers are isolated in `frontend/js/layers.js` to avoid cluttering core routing logic.
2. Hardcoded mapping engine colors inside `layers.js` must mirror the precise semantic specs defined in the `<root>.theme.colors.light.semantic` tokens block.
3. The renderer triggers real-time updates based on dark/light mode toggles to flip the layer styles immediately rather than wait for reloading the tiles.
