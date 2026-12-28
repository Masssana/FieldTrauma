# Field Trauma

Unofficial offline visual effects for Defilade. Contains graphic injury effects. Requires [DefiladeSE](https://github.com/P3LAYModding/DefiladeSE). No MCP server required.

## Install

1. Close the game and install DefiladeSE for your platform.
2. Copy the **field_trauma** folder into the same mods directory as DefiladeSE. Check that mods/field_trauma/mod.json exists.
3. Launch offline and open F9 → Mods & Settings → Field Trauma. The controls are in Russian.

To upgrade, replace the previous field_trauma folder. To remove, close the game and move it outside mods.

## 0.9.0

A small pool forms near the wound after the body settles. Its feathered edges follow sampled ground surfaces. The game still draws its own blood effects.

The mod checks support under the torso and hips and adjusts the visible rig vertically. On maps with a crater field, pools and sliding fragments also follow the direction towards the crater center. Some craters have a flat collision floor, so bodies can still appear above the visible bottom. The mod leaves unit positions, damage and collisions alone.

## Settings

Clothing dust and frayed edges controls apply to future effects. Dust defaults to 55% and fraying to 65%. The shader varies surface roughness. Multiple cuts retain earlier vertex colors.

Existing controls set the overall chance multiplier, torso, head and multiple limb weights, and visual radius. They do not change game damage. The mod associates deaths with nearby recent explosions, so attribution can be imperfect.

Tested on macOS with DefiladeSE 1.3.0. Appearance depends on the soldier rig. No game assets are bundled.
