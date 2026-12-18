# Ikigai — Roadmap

Each phase ends with something usable. Later phases may be reordered; earlier ones may not be skipped.

## Phase 0 — Foundation ✅

- Xcode project (XcodeGen), SwiftUI app shell, `IkigaiKit` package
- Wallpaper manifest v1 + safe package paths, with tests
- CI: package tests + app build on every push
- Vision, roadmap and architecture docs

## Phase 1 — Player MVP: *"I use it every day"* ✅

- [x] Desktop host: one window per display, joins all Spaces, handles displays being plugged in or removed
- [x] Pause policy: covered, full screen, battery, Low Power Mode, screen locked or asleep
- [ ] FPS cap (matters once scenes render; moves to Phase 2)
- [x] Video and web wallpapers (web: own package only, network blocked)
- [x] Library window: display strip, thumbnail grid, search, type filter, import by drag and drop
- [x] `.ikigai` import/export, including opening files from Finder
- [x] Tags and renaming
- [x] Menu bar: Now Showing panel, pause and resume, switch wallpaper, open Library
- [x] Different wallpaper per display, launch at login
- [x] Previews for web wallpapers
- [x] Welcome (first run) and a generative starter pack (placeholders until real art)
- [x] Decide on distribution: Developer ID + notarization + Sparkle, direct download (see `docs/ARCHITECTURE.md`)

## Phase 2 — Scene engine

- [x] First week: the renderer spike against the budgets in `docs/ARCHITECTURE.md` (passed; results there)
- [x] Scene files (`scene.json`) and scene wallpapers on the desktop, with Dusk Lake in the starter pack
- Metal renderer: layer stack, transforms, opacity (done); blend modes
- [x] Mouse parallax, GPU particles with presets (snow, rain, dust, petals, embers)
- [x] Effects: wave, sway, shake, scroll, water ripple, glow, color grading, blur
- Effect masks (painted greyscale images)
- Performance budget and an on-screen stats overlay

## Phase 3 — Studio: *"a minute from picture to wallpaper"*

- [x] Studio: layer list, live canvas, inspector, autosave, Live on Desktop (first slice)
- [x] Undo and redo, with slider drags as single steps
- [x] Canvas with direct manipulation: drag to move, corner handle or pinch to resize, click to pick a layer
- [x] Mask brush: paint or erase where a layer's motion happens, each stroke undoable
- [x] Effect browser: a tile per effect with a drawing of its motion; hover plays it on the canvas, click applies
- [x] One-image wizard: subject lifting (Vision), background fill, four looks, automatic parallax layers
- Depth estimation (Core ML) for more than two planes, if the two-layer result needs it
- [x] Templates: three layered scenes to fill with your own pictures (Replace Picture), from New Scene from Template…
- [x] Live preview on the desktop while editing (Live on Desktop)

## Phase 4 — Reactive wallpapers

- [x] Audio-reactive effects: system audio tap (Core Audio) → FFT (Accelerate) → shader inputs
- [x] Time of day: day and night layers that cross-fade at dawn and dusk, and a night mood for the whole scene
- [x] Cursor effects: a light that follows the pointer, ripples where the desktop is clicked

## Phase 5 — Personalization

- Creator-exposed properties (colors, toggles, sliders) that players can change
- Playlists, shuffle, schedules

## Phase 6 — Sharing

- Public `.ikigai` format documentation
- Community gallery: accounts, uploads, tags, ratings, mature-content filter, moderation, DMCA flow
- Creator profiles

## Phase 7 — Advanced creation

- Keyframe timeline
- Scripting (JavaScriptCore, sandboxed)
- 2D mesh / puppet warp for characters (breathing, blinking, hair)
- Custom shader editor

## Phase 8 — 3D layers

- First one to two weeks: the 3D spike against the budgets in `docs/ARCHITECTURE.md`
- Model layer: import `.usdz`, loop a built-in animation, composite between 2D layers through RealityKit's off-screen renderer
- Camera presets (Still, Slow orbit, Follows the mouse, Gentle drift) and lighting presets (Studio, Sunset, Night city, Overcast)
- Import limits and validation for untrusted models
- Studio: drop in a model, pick presets, with advanced camera and lighting settings tucked away
- `.ikigai` format version bump with a migration
