# Field Trauma

Unofficial offline visual effects for Defilade. Contains graphic injury effects. Requires [DefiladeSE](https://github.com/P3LAYModding/DefiladeSE). No MCP server required.

## Install

1. Close the game and install DefiladeSE for your platform.
2. Copy the **field_trauma** folder into the same mods directory as DefiladeSE. Check that mods/field_trauma/mod.json exists.
3. Launch offline and open F9 → Mods & Settings → Field Trauma. The controls are in Russian.

To upgrade, replace the previous field_trauma folder. To remove, close the game and move it outside mods.

## 0.17.0

Sleeves and collars can show a forked tear that follows the soldier’s pose. Vest tears now have split edges and visible threads. These are shader effects on existing clothing. They do not change damage, helmets, or equipment drops.

Detached pieces gradually align with the ground. Sliding and spin use elapsed time. When support disappears, a piece can fall again without restarting the body settling timer.

## Settings

New cuts can stain the uniform and detached pieces. Close explosions can also leave a tear or a cluster of punctures on the vest or flank if the torso stays intact. The shader follows the pose. These effects apply to dead soldiers only. Defilade still handles pools, splashes and drag trails.

- **Кровь на ткани** sets the strength of the new layer (default 85%). Set it to zero to keep cuts without the extra stains or tears.
- **Жилет и бок** sets the chance of extra torso damage on eligible casualties (default 55%). Set it to zero to keep stains around cuts only.
- **Надрывы рукавов и воротника** sets the chance of an extra tear on an intact upper arm or collar (default 50%). Set it to zero to disable these tears independently of vest damage.
- **Потрёпанность ткани** adjusts the loose edges.

Changes apply to new effects. The mod also adds short contact marks as detached limbs slide over the ground.

The mod checks ground support under the torso and hips. Some craters have a flat collision floor, so bodies can appear above the visible bottom.

## Explosion settings

Shell explosions within 1.35 m at default radius can split several clothed parts. The game reports proximity, so a close miss can count too. The multiple-limb slider also controls the chance of extra cuts on head and torso outcomes in this zone. Set it to zero to disable combinations. Detached pieces use the soldier’s original uniform.

Head damage is limited to eligible close, heavy explosions. Head, torso and multiple-limb weights compete. When their sum exceeds 100, they are normalized. Fraying and visual radius are adjustable. Settings do not change game damage. Attribution to nearby explosions can be imperfect.

Tested on macOS with DefiladeSE 1.3.0. Appearance depends on the soldier rig. No game assets are bundled.

## Ground contact and clothing

Torn fabric uses the original uniform texture. Fraying controls the short folds around the opening. The visual body can settle up to 48 cm below its starting position on even ground. Collision shapes and game damage are unchanged.

## Optional Free Camera

Copy extras/free_camera into mods as free_camera. It works independently in offline games. Toggle with V (physical key) or F6. Look with the mouse, fly with WASD, move up with E and down with Q. Shift boosts speed and the wheel adjusts it. Esc returns to the game camera. The game keeps running.
