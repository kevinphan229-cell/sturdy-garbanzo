# Second Dock

A second, fully separate dock for macOS, in the spirit of dock.cool. It's a small native app
(Swift, AppKit + SwiftUI) that lives in your menu bar and puts its own dock on any screen edge.

## Features

- Pin apps, folders and files, separate from your normal Dock
- Put it on the **left, right, top or bottom** edge of any display
- Dock-style **magnification** and hover labels
- **Running-app dots**; right-click an icon for Open / Quit / Show in Finder / Remove
- **Drag and drop**: drag apps from Finder onto it to add them; drag icons to reorder
- **Auto-hide**: slides away and reappears when you push the mouse to that edge
- Clicking never steals focus from the app you're in; it shows up on every Space and over full-screen apps
- Optional launch at login
- Settings are remembered between launches

## Requirements

- macOS 13 Ventura or later
- Swift. Either Xcode, or just the Command Line Tools: `xcode-select --install`

## Build and install

```bash
git clone <this repo> second-dock
cd second-dock
./build.sh --install
```

This builds `build/Second Dock.app`, copies it to `/Applications` and launches it.
Run `./build.sh` without `--install` to only build it.

## Using it

- Click the **dock icon in the menu bar** to add items, change position, display, icon size,
  magnification and auto-hide, turn on launch at login, or quit.
- Click the dashed **+** tile (shown when the dock is empty) to add items.
- Drag anything from Finder onto the dock to pin it. A blue line shows where it will go.
- Right-click an icon to remove it.

Note: on the bottom edge, Second Dock sits just above the macOS Dock if that's at the bottom too.
For the cleanest setup, put one of them on the side.
