# Blockfront TDM (Godot standalone prototype)

This is a native Godot 4 project. It does not use Roblox, Roblox Studio, or Rojo. The prototype builds its 3D warehouse arena and blocky team characters from built-in meshes, so it needs no downloaded art assets.

## Run it on Windows

1. Download the **standard Windows** edition of Godot 4 from the [official Godot download page](https://godotengine.org/download/windows/). This project uses GDScript, so the standard edition is the right one; the .NET edition is not needed.
2. Unzip the download and run the Godot executable.
3. In the Project Manager, choose **Import**, select this folder's `project.godot` file, and open the project.
4. Press **F6** (run current scene) or **F5** (run project). The main scene is already selected in the project settings.

Godot's Windows download is a portable executable; you can keep it in a folder and run it without an installer.

## Controls

- Mouse: aim
- **W A S D**: move
- **Shift**: sprint
- **Space**: jump
- **Left mouse button**: fire
- **1**, **2**, **3**: rifle, SMG, sniper
- **R**: reload
- **Tab**: show scoreboard
- **Esc**: release or recapture the mouse
- **Enter**: restart after a round ends

## Included in this prototype

- One generated warehouse style arena with walls and cover
- Blocky Red and Blue characters, five per team
- Local 5v5 match simulation against AI bots
- Three weapons with different damage, range, magazine size, and reload time
- Health, kill feed, team scores, timer, respawns, and per-player kills/deaths/assists
- Win at 40 eliminations or lead when the 10-minute timer ends

This is currently an offline prototype against bots, not LAN or internet multiplayer. It has not been launched in Godot in this environment because Godot is not installed here. The source is ready to open with Godot; audio, detailed animations, character customization, alternate maps, and LAN multiplayer remain future additions.
