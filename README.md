# Field Trauma

Unofficial offline visual effects for Defilade. Contains graphic injury effects. Requires [DefiladeSE](https://github.com/P3LAYModding/DefiladeSE). No MCP server required.

## Install

1. Close the game and install DefiladeSE for your platform.
2. Copy the **field_trauma** folder into the same mods directory as DefiladeSE. Check that mods/field_trauma/mod.json exists.
3. Launch offline and open F9 → Mods & Settings → Field Trauma. The controls are in Russian.

To upgrade, replace the previous field_trauma folder. To remove, close the game and move it outside mods.

## 0.13.0

Cuts now split triangles along the edge where the rig supports it. The two sides share intersection points. The mod also follows the head bone and handles separate collar meshes and missing helmets.

Defilade controls uniform coloring, pools, drag trails and splashes. Field Trauma only adds short contact marks as detached limbs hit or slide over the ground. The cloth absorption settings were removed.

The mod checks ground support under the torso and hips. Some craters have a flat collision floor, so bodies can appear above the visible bottom.

## Settings

In 0.14.0, shell explosions within 1.35 m at default radius can split several clothed parts. The game reports proximity, so a close miss can count too. The multiple-limb slider also controls the chance of extra cuts on head and torso outcomes in this zone. Set it to zero to disable combinations. Detached pieces use the soldier’s original uniform.

Head damage is limited to eligible close, heavy explosions. Head, torso and multiple-limb weights compete. When their sum exceeds 100, they are normalized. Fraying and visual radius are adjustable. Settings do not change game damage. Attribution to nearby explosions can be imperfect.

Tested on macOS with DefiladeSE 1.3.0. Appearance depends on the soldier rig. No game assets are bundled.

## 0.15.0

Torn fabric uses the original uniform texture. Fraying controls the short folds around the opening. The visual body can settle up to 48 cm below its starting position on even ground. Collision shapes and game damage are unchanged.

## Optional Free Camera

Copy extras/free_camera into mods as free_camera. It works independently in offline games. Toggle with V (physical key) or F6. Look with the mouse, fly with WASD, move up with E and down with Q. Shift boosts speed and the wheel adjusts it. Esc returns to the game camera. The game keeps running.
