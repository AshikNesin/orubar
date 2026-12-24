# How OruBar works

OruBar is one small AppKit app with no Dock icon. Everything it does is triggered by you: after
launch it sits blocked until the shortcut fires or its icon is clicked.

## Hiding

OruBar owns two menu bar items: its `⌄` icon and, just left of it, a thin divider. Everything left
of the divider is hidden; everything right of it stays visible. There is no list of allowed apps.
An icon is visible because of where it sits, and macOS already remembers where every icon sits.

To hide, OruBar takes up the room the hidden icons would need (`MenuBarHider.swift`). The divider
widens to 400 points and a few more 400-point spacers are added on its left, together wider than
the screen.

- On older systems the menu bar lays those out by pushing everything further left off-screen.
- macOS 27 instead drops the leftmost items that no longer fit, and ignores any single item wider
  than about half the display. That is why OruBar uses a row of medium spacers and not the classic
  single 10,000-point item, which hides nothing there.

The extra spacers only exist while the bar is hidden, so nothing can be dragged in between them.
New apps add their icon at the far left, which is inside the hidden section.

A new spacer goes where the system decides, based on a number it compares with values it keeps for
every other item. Those values cannot be read and change when items are dragged, so OruBar never
trusts the result: it creates the spacers 1 point wide, checks their real frames, and only widens
them if they sit in one run immediately left of the divider. If they don't, it measures where that
spot is with a row of throwaway items (about a second, and only after OruBar's own items have been
moved) and remembers the answer.

OruBar's icon and divider are interchangeable. If you drag them out of order, they swap roles, so
the icon can never hide itself.

## Finding icons

When the search panel opens, OruBar shows the whole bar and asks each running app for its menu bar
extras through the Accessibility API (`MenuBarScanner.swift`). That gives the owning app, a title
and a position for every icon. The panel appears straight away with the last list it knew and
replaces it when the scan finishes. Nothing is scanned in the background.

The bar has to be shown first because macOS 27 removes hidden items from Accessibility entirely:
scanned while hidden, only the system's pinned items exist. Closing the panel hides the bar again.

## Opening an icon

The bar is already shown while the panel is open. When you choose an icon, OruBar
(`MenuBarInvoker.swift`):

1. Keeps the bar shown.
2. Waits for the icon to report a steady on-screen position.
3. Presses it through Accessibility, or with a synthetic click if the app refuses that.
4. Hides the bar again when whatever the icon opened has gone away.

For step 4, OruBar notes which menus, popovers and panels are on screen just before the click. Any
that appear afterwards belong to the icon, and the bar hides once they are gone, or on a click
somewhere else. If nothing appears within a second and a half, the bar hides anyway. The window
list is checked four times a second, and only between the click and the hide. This replaced
listening for "menu closed" Accessibility notifications, which most apps never send.

Right-click, and left-click for the few apps that refuse an Accessibility press, use a synthetic
mouse click; the pointer is put back afterwards.

## Staying safe

Hiding needs no permission and changes no system setting. If OruBar quits or crashes, its spacers
go with it and the bar is back to normal.

## Checking by hand

Run it from a terminal with diagnostics:

```sh
ORUBAR_DEBUG=1 build/OruBar.app/Contents/MacOS/OruBar
```

This logs item positions, what each scan found, and each click. In this mode `kill -USR1 <pid>`
toggles the search panel and `kill -USR2 <pid>` toggles arrange mode.

To start over as a new user: `defaults delete io.nesin.orubar`.
