# SpaceMouse for Roblox Studio

Fly the Roblox Studio editor camera with a 3Dconnexion SpaceMouse, in the style of Fusion or Blender.

- **Auto mode (the default):** orbits when something in the 3D view is selected and flies when nothing is.
- **Orbit mode:** circles your selection, or whatever is in the middle of the view.
- **Fly mode:** moves and turns you freely, without circling anything.
- Speed settings, a level horizon, one axis at a time, and a reverse switch for every direction.
- Orbit and Fly each remember their own speeds and reverse switches.
- Runs alongside the official 3Dconnexion driver. No admin rights needed.

## What you need

- Windows
- Roblox Studio
- Python 3.10 or later from [python.org](https://www.python.org/downloads/windows/). No extra packages.
- A 3Dconnexion SpaceMouse. Tested with the SpaceMouse Enterprise on USB. Other models and wireless connections are untested and may need changes.

## Install

1. Download this repository (Code, then Download ZIP) and unzip it somewhere you will keep it.
2. Copy `SpaceMouse.lua` into `%LOCALAPPDATA%\Roblox\Plugins`. Paste that path into File Explorer to open it, or create the `Plugins` folder if it is missing.
3. Double-click `Start SpaceMouse.bat`. It runs in the background with no window.
4. Restart Studio. If it asks, allow the plugin to connect to `127.0.0.1`, which is your own PC.
5. Open **Settings** on the SpaceMouse toolbar. It should say **Status: Connected**.

The helper does not start with Windows. To make it, press Win+R, enter `shell:startup`, and put a shortcut to `Start SpaceMouse.bat` in that folder.

## Toolbar and settings

- **On / Off** turns the SpaceMouse on or off in Studio. A short note at the top of the view says which.
- **Settings** opens the panel. The first group of settings belongs to the current mode and changes when you switch modes. The last group applies to both.
- In Auto, the panel shows whichever mode the selection picked. If you select or deselect something while pushing the puck, the mode changes after you let go.
- Out of the box, the scene follows the puck in every mode, so a push looks the same when Auto switches. If you would rather steer the camera in Fly, turn off the six reverse switches under **Fly settings**.

## Buttons

| Button | Tap | Hold |
|---|---|---|
| Fit | Frame the selection | |
| Top | Top view | Bottom view |
| Right | Right view | Left view |
| Front | Front view | Back view |
| Iso | Corner view | |
| Lock rotation | Rotation on or off | |
| V1 | Next mode: Orbit, Fly, Auto | |
| V2 | One axis at a time | |
| V3 | Level horizon on or off | |

Fit, Top, Right, Front and V1 have been checked on a SpaceMouse Enterprise. The others, and the hold actions, follow 3Dconnexion's standard button numbers but are not confirmed yet.

To change a button, press it and read its number at the bottom of the Settings panel, then edit the `BUTTONS` table in `SpaceMouse.lua`.

## If something is wrong

- **"Waiting for the SpaceMouse bridge":** run `Start SpaceMouse.bat`. If that doesn't help, read `%TEMP%\spacemouse_bridge.log`.
- **"No SpaceMouse found":** reconnect it and wait a few seconds.
- **A direction is backwards:** use its Reverse switch in Settings.
- **A button does two things:** the 3Dconnexion driver still sends its own shortcuts. Clear that button for Roblox Studio in 3Dconnexion Settings.
- **Buttons such as Delete still act on your selection:** that is also the 3Dconnexion driver, not this plugin.

To stop the helper, end `pythonw.exe` in Task Manager. To uninstall, stop it and delete the files you copied.

## How it works

Studio plugins can't read USB devices, so `spacemouse_bridge.py` reads the SpaceMouse and streams it to the plugin through a WebSocket on `127.0.0.1:38460`. It accepts connections only from your PC, refuses web pages, and sends motion only while Studio is the active window.

Run the helper's tests from this folder with `python tests/run_tests.py`.

## Disclaimer

An independent project, not affiliated with or endorsed by 3Dconnexion or Roblox. SpaceMouse and 3Dconnexion are trademarks of 3Dconnexion. Roblox is a trademark of Roblox Corporation.

## License

[MIT](LICENSE)
