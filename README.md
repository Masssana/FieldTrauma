# Field Trauma

Unofficial offline visual effects for Defilade. Contains graphic injury effects. Requires [DefiladeSE](https://github.com/P3LAYModding/DefiladeSE). No MCP server required.

## Install

1. Close the game and install DefiladeSE for your platform.
2. Copy the **field_trauma** folder into the same mods directory as DefiladeSE. Check that mods/field_trauma/mod.json exists.
3. Launch offline and open F9 → Mods & Settings → Field Trauma. The controls are in Russian.

To upgrade, replace the previous field_trauma folder. To remove, close the game and move it outside mods.

## 0.12.0

Upper-leg and upper-arm cuts now follow bone weights through bent knees and elbows. The mod filters distant edges before closing a limb cut, adds shorter folds and keeps the rim aligned with the rotating bone. Results depend on the uniform mesh and pose.

## Settings

Defilade handles blood pools, drag trails and splashes. Field Trauma no longer adds dust or ground stains. It adds a local stain to compatible uniforms near new cuts. The color spreads over five seconds and follows the original fabric texture.

Light fabric now takes a deeper red tint. Dark camouflage keeps more of its original shading.

Turn **Пропитывание ткани** off for vanilla uniform coloring while keeping dismemberment. The switch also affects existing stains from this mod. **Интенсивность пропитывания (%)** sets the strength (default 70%). Turning the effect back on restores your chosen percentage. Frayed edges remain adjustable separately.

The mod still checks ground support under the torso and hips. Fragments can slide towards crater centers. Some craters have a flat collision floor, so bodies can appear above the visible bottom.

## Settings

Existing controls set the overall chance multiplier, torso, head and multiple limb weights, and visual radius. They do not change game damage. The mod associates deaths with nearby recent explosions, so attribution can be imperfect.

Tested on macOS with DefiladeSE 1.3.0. Appearance depends on the soldier rig. No game assets are bundled.
