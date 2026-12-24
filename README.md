# OruBar

*One icon. One shortcut. A quiet menu bar.*

OruBar is a small macOS menu bar manager. It does two things:

1. **Hides every menu bar icon by default.** Only the ones you choose stay visible.
2. **Opens any hidden icon from a search panel.** Press a shortcut, type a few letters, press Return, and that app's own menu opens.

It is a single ~550 KB native binary with no dependencies. While the bar is hidden it does nothing at all: no timers, no polling, no screen recording.

Requires macOS 15 or later.

## Build and run

```sh
make          # builds build/OruBar.app (universal: Apple Silicon + Intel)
make run      # builds and launches it
make install  # copies it to /Applications and launches it
make test     # unit tests for the fuzzy matcher
```

Only the Xcode command line tools are needed. To sign with your own certificate, put `SIGN_ID := <identity>` in `local.mk`. With ad-hoc signing macOS forgets the Accessibility permission on every rebuild.

## Using it

| Action | What it does |
|---|---|
| Click `⌄` in the menu bar, or press `⌥⇧Space` | Open the search panel |
| `↑` `↓`, then `Return` | Open the selected item's menu |
| `⌘Return` | Right-click the selected item |
| `⌥`-click `⌄` | Show everything so you can arrange it |
| Right-click `⌄` | Settings and Quit |

**Choosing what stays visible.** A thin line sits just left of OruBar's `⌄`. Everything left of that line is hidden. `⌥`-click `⌄` to show all icons, then hold `⌘` and drag the ones you want to keep to the right of the line. Click anywhere else when you are done.

**Permissions.** Hiding needs no permission. The search panel needs Accessibility (System Settings → Privacy & Security → Accessibility) to find the other apps' icons and click them.

Quitting OruBar puts the menu bar back exactly as it was.

## How it works

- **Hiding.** OruBar owns a divider item. To hide, it widens the divider and adds a few more wide spacers to its left, together wider than the screen. Older systems push everything further left off-screen; macOS 27 instead drops the leftmost items that no longer fit. Either way the icons left of the divider disappear, and the system does the work.
- **Finding items.** When the panel opens, OruBar asks each running app for its menu bar extras through the Accessibility API. Nothing is scanned in the background.
- **Opening an item.** A hidden item's menu would open off-screen, so OruBar briefly shows the bar, clicks the item, and hides the bar again when that menu closes.

See [PRD.md](PRD.md) for the full design and what has been verified on which macOS version.

## Troubleshooting

Run it from a terminal with diagnostics:

```sh
ORUBAR_DEBUG=1 build/OruBar.app/Contents/MacOS/OruBar
```

This logs item positions, what the scan found, and each click. In this mode `kill -USR1 <pid>` toggles the search panel and `kill -USR2 <pid>` toggles arrange mode.

To start over as a new user: `defaults delete io.nesin.orubar`.

## License

MIT. Built by [Nesin Technologies LLP](https://nesin.io/orubar/).
