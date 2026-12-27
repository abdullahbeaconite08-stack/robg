# ROBG — Godot 4.8 tactical TDM

ROBG is an offline RED vs BLUE team deathmatch game with one player and nine bots. The goal is first to 40 kills within the 10 minute match. This project was opened and run with Godot 4.8 using the Compatibility renderer and procedural content, with no downloaded assets.

## Run the game

1. Open `C:/Users/DELL/Documents/new-game-project/robg-main` in the Godot 4.8 Project Manager.
2. Select **ROBG**, then click **Edit**.
3. Press **F5** (Run Project).
4. Click **PLAY** in the start menu. Use the camera button to choose first person or third person before starting.

## Controls

- **W A S D** move; **Shift** sprint; **Space** jump; **C** toggle crouch
- **Mouse** look; **Right mouse** hold to aim; **Left mouse** hold to fire
- **V** switch first/third person; **1** AK (30 round magazine); **2** SMG (25 round magazine)
- **R** reload; **Tab** scoreboard; **Esc** pause/resume

The menu has Low, Medium, and High graphics presets. Medium is selected initially. Low disables dynamic shadows and hides the procedural clouds; High increases shadow distance and antialiasing.

## Project files

- `project.godot` selects the Compatibility renderer and `main.tscn` as the startup scene.
- `main.tscn` sets up the procedural sky, fog, sunlight, shadows, and game root.
- `Main.gd` builds and runs the arena, teams, player, bots, camera, weapons, combat, menus, HUD, and sound.
- `unit.gd` is retained from the original project; the current game creates units in `Main.gd`.

The bots use local grid pathfinding and line-of-sight raycasts. This build does not include LAN or Internet multiplayer. Performance on the target Intel HD 520 hardware has not been measured.

