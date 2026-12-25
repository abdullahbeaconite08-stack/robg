# ROBG — standalone Godot 4 Team Deathmatch

This is the local Godot project. It runs on your PC and does not need Roblox Studio, Roblox, addons, or downloaded assets. The map, characters, interface, effects, and sound tones are made by the project code.

## Open and play

1. Open **Godot 4.5 or newer**.
2. In the Project Manager, click **Import**.
3. Select this folder and choose `project.godot`.
4. Open the project, then press **F6** to run `main.tscn` (or **F5** to run the configured main scene).
5. Click **PLAY**. The mouse is captured for aiming; press **Esc** to release or capture it again.

## Controls

- **W A S D** move; **Shift** sprint; **Space** jump; **C** crouch
- **Mouse** aim; **left click** fire; **R** reload
- **1**, **2**, **3** select rifle, SMG, or marksman rifle
- **Tab** show scoreboard; **Esc** release/capture mouse

## Match

RED vs BLUE, five players per team including you, with bots filling both teams. First to 40 kills wins; the match ends after 10 minutes if neither team reaches 40. Players respawn after three seconds.

## Project files

- `project.godot` sets `main.tscn` as the main scene.
- `main.tscn` contains the environment, warm shadowed sun, and the `Main.gd` script node.
- `Main.gd` contains the player, bots, combat, procedural map, effects, sound, and interface code.
