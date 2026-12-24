# Building, signing and releasing

## Build from source

Requires the Xcode Command Line Tools (`xcode-select --install`). There is no Xcode project.

```sh
git clone https://github.com/AshikNesin/orubar.git
cd orubar
make install          # builds build/OruBar.app and copies it to /Applications
open /Applications/OruBar.app
```

```sh
make            # build build/OruBar.app
make run        # build and launch
make install    # install to /Applications and launch the new build
make test       # run the unit tests
make release    # Developer ID sign, notarize and zip (see below)
make icon       # redraw Resources/AppIcon.icns after changing scripts/make-icon.swift
make clean
```

## Testing end to end

`make test` covers the search ranking. Everything else needs a real menu bar, so there is a scripted
driver for it:

```sh
make testbuild
open --env ORUBAR_DEBUG=1 --stderr /tmp/orubar.log build/test/OruBar.app
build/obj/dbg hotkey          # press the launcher shortcut
build/obj/dbg "type tail"     # type into the search field
build/obj/dbg enter           # or "enter cmd" for a right-click
build/obj/dbg "key 53"        # any key code; 53 is Esc
build/obj/dbg icon            # click OruBar's icon; "icon opt", "icon right"
build/obj/dbg state           # log what the app thinks is on screen
```

The driver (`Sources/DebugTools.swift`) posts real key and mouse events through OruBar's own
Accessibility grant. It is only compiled into `make testbuild`, never into a normal or release
build, and it refuses to type unless the launcher has the keyboard.

`ORUBAR_DEBUG=1` on its own makes any build log what it is doing to stderr.

## Signing a local build

By default the app is ad-hoc signed, so macOS ties the Accessibility permission to that exact
build and asks again after every rebuild. To avoid this, sign with your own certificate by putting
`SIGN_ID := <identity or SHA-1>` in a `local.mk` file (gitignored). List your identities with
`security find-identity -v -p codesigning`.

## Releasing a notarized build

`make release` signs a copy of the app with your **Developer ID** certificate (hardened runtime
and secure timestamp), sends it to Apple's notary service, staples the ticket, and writes
`build/release/OruBar-<version>.zip`. Your everyday build in `build/` isn't changed.

One-time setup:

1. Create a **Developer ID Application** certificate. Only the team's Account Holder can, unless
   Admins have been given access to cloud-managed Developer ID certificates.
   - In Xcode: Settings → Accounts → your team → Manage Certificates → **+** → Developer ID Application.
   - If Xcode refuses, make a signing request in Keychain Access (Certificate Assistant → Request a
     Certificate From a Certificate Authority) and upload it at
     [developer.apple.com/account/resources/certificates/add](https://developer.apple.com/account/resources/certificates/add).
2. Store notary credentials in the keychain, using an app-specific password from
   [account.apple.com](https://account.apple.com):
   ```sh
   xcrun notarytool store-credentials orubar --apple-id <you@example.com> --team-id <TEAMID>
   ```

The defaults are `RELEASE_ID := Developer ID Application: Nesin Technologies LLP (G6F5XSRP34)` and
`NOTARY_PROFILE := orubar`; override either in `local.mk`. The version comes from
`CFBundleShortVersionString` in `Resources/Info.plist`. If notarization is rejected, the script
prints Apple's log. The first notarization on a new certificate can take about half an hour.

## Publishing

1. Create a GitHub release tagged `v<version>` with `build/release/OruBar-<version>.zip` attached.
2. Update `version` and `sha256` in `Casks/orubar.rb` in
   [AshikNesin/homebrew-tap](https://github.com/AshikNesin/homebrew-tap).
