<img src="assets/icon.svg" width="64" height="64" alt="">

# OruBar

Hide every **menu bar icon** on macOS, and open any of them with **one shortcut**. Tiny, free and open source.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/menubar-dark.svg">
  <img src="assets/menubar-light.svg" width="760" alt="A menu bar crowded with ten icons becomes a menu bar with one icon and OruBar's chevron">
</picture>

OruBar hides everything in your menu bar except the icons you choose to keep. When you need a
hidden one, press `⌥⇧Space`, type a few letters and press Return: that app's own menu opens, as if
you had clicked its icon. The hidden icons show while the search panel is open and tuck away again
when you're done. "Oru" is Tamil for "one": one icon and one shortcut for the whole bar.

## Install

```sh
brew install --cask AshikNesin/tap/orubar
```

Or download the zip from [Releases](https://github.com/AshikNesin/orubar/releases/latest) and move
`OruBar.app` to Applications. Requires macOS 15 or later.

## Set up

1. Open **OruBar** from Applications. A `⌄` appears in the menu bar and every icon is shown once.
2. Hold `⌘` and drag the icons you want to keep to the right of the thin line beside `⌄`.
   Click anywhere else when you're done; the rest are hidden.
3. Press `⌥⇧Space`. When macOS asks, turn on OruBar under System Settings → Privacy & Security →
   Accessibility. OruBar needs it to find and click other apps' icons.

## Use

| Do this | To |
| --- | --- |
| Press `⌥⇧Space`, or click `⌄` | Search your menu bar icons |
| Type, then `Return` | Open the selected icon's menu |
| `⌘Return` | Right-click the selected icon |
| `⌥`-click `⌄` | Show every icon, to rearrange what stays visible |
| Right-click `⌄` | Settings and Quit |

In Settings you can change the shortcut and have OruBar start at login. Quitting OruBar puts your
menu bar back exactly as it was.

## Why OruBar

- **Does nothing while idle.** No timers, no polling, no screen recording: 0% CPU until you press
  the shortcut.
- **About half a megabyte**, for Apple Silicon and Intel, with no dependencies.
- **Hidden by default.** A newly installed app's icon starts hidden; you never have to tidy up.
- **Opens the real menu.** OruBar clicks the icon for you, so every menu works as its app intended.
- **Nothing to undo.** It changes no system settings. Quit it, or let it crash, and the bar is back.

## Troubleshooting

- **The search panel is empty or asks for access:** turn on OruBar under System Settings → Privacy &
  Security → Accessibility. If it is already on, open OruBar's Settings and click **Relaunch OruBar**.
- **An icon I want is hidden:** `⌥`-click `⌄`, then `⌘`-drag that icon to the right of the thin line.
- **The clock disappeared:** on recent macOS the clock is an ordinary icon. Drag it to the right of
  the line like any other.
- **Uninstall:** run `brew uninstall --cask orubar`, or quit OruBar from its right-click menu and
  delete the app.

## More

- [How it works](docs/how-it-works.md)
- [Building, signing and releasing](docs/development.md)
- [Design notes](PRD.md)

## License

[MIT](LICENSE)
