# WalkMaps AI Asset Generation Pipeline

This document defines a strict, repeatable pipeline for generating future WalkMaps assets using generative AI (Midjourney, DALL-E 3, etc.). Adherence to this pipeline ensures long-term visual coherence across the application.

## 1. Standard Operating Procedure (SOP)

### Pipeline Steps
1. **Prompt Generation:** Use the approved templates below. Do not deviate from the core stylistic keywords.
2. **AI Generation:** Generate iterations until the composition aligns with the grid and constraints.
3. **Export:** Download the raw asset (preferably 4K PNG).
4. **Vectorization (Icons/Line-art):**
   - For line-art/icons, pass the raster image through a vectorizer (e.g., Illustrator Image Trace or Vectorizer.ai).
   - Ensure paths are traced as strokes (not fills) wherever possible.
5. **Optimization:**
   - Run the SVG through SVGO to strip unnecessary nodes, metadata, and `<g>` tags.
   - Force all `stroke-width` attributes to `2`.
   - Force all `stroke-linecap` and `stroke-linejoin` attributes to `round`.
6. **Token Mapping:**
   - Manually or programmatically replace hex colors with CSS variables from `theme.colors` (e.g., `stroke="var(--wm-color-primary)"`).

### Quality Control Checklist
- [ ] Asset contains absolutely no JPEG artifacts (must be native SVG or lossless PNG).
- [ ] Icon strictly adheres to the 24x24 grid (with a 2px safe zone).
- [ ] No background elements or extraneous text are present in the final SVG.
- [ ] Colors have been replaced with WalkMaps CSS variables post-generation.

## 2. Prompt Templates

### A. Core Navigation Icons
Use this prompt to generate new system icons (e.g., settings, new transit modes, UI actions).

> **Prompt:** "A strict line-art SVG icon for [CONCEPT, e.g., 'a subway train']. Must be drawn on a 24x24 grid, uniformly 2px stroke width, round caps, round joins. No fill. Minimalist, modern UI style suitable for a navigation application. Do not include any background, shading, or text. Pure black lines on a pure white background."

### B. Map POI (Point of Interest) Markers
Use this prompt for places on the map (e.g., coffee shops, parks, water fountains).

> **Prompt:** "Minimalist 2D icon of a [SUBJECT, e.g., 'Coffee Cup'], flat vector graphic, solid white silhouette with very simple geometric cutout details. Centered perfectly, no background, high contrast UI asset style. No gradients."

### C. Empty State / Onboarding Illustrations
Use this prompt for larger instructional graphics.

> **Prompt:** "Flat vector illustration of [SCENE, e.g., 'a pedestrian walking a dog in a shaded city park']. Minimalist geometric shapes. Dominant colors: royal blue (#2563EB), emerald green (#10B981), and slate gray. Clean white background, no gradients, UI asset style, highly legible, welcoming and safe mood."

## 3. Versioning System
- **Naming Convention:** `[category]-[descriptor]-[version].ext` (e.g., `icon-train-v2.svg`, `illus-onboarding-shade-v1.svg`).
- Store raw generations in `design-system/assets/raw`.
- Store final, optimized SVGs in `design-system/assets/optimized`.
- Only optimized assets may be imported into the frontend application bundle.
