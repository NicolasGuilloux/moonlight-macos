# Moonlight macOS

Moonlight macOS is a native macOS client for NVIDIA's GameStream. It allows you to stream games from your desktop computer to your Mac.

![](readme-assets/images/app-list-and-game.jpg)

## Features

- Apple Silicon support
- Up to 4K streaming at 144fps
- Native AppKit app
- Hardware decoding
- HEVC and H.264
- HDR
- Keyboard and mouse support
- Custom HID driver to support popular controllers on older macOS versions that offer limited or no native gamepad (MFi) support.
- Local network host PC detection
- Adding hosts manually
- Wake-on-LAN support
- Dark Mode
- Support for older macOS versions, back to 10.14 (Mojave)

## Sunlight and Sunshine

Moonshine finds the Sunlight companion of a host it paired with Sunshine by itself: it asks `https://<address>:47900/v1/info` on the addresses it already knows for the host (active, local, external, IPv6 and the one typed by hand), in the background, and accepts the answer only if Sunlight serves the very Sunshine certificate Moonlight pinned (and, when it says, the same Sunshine id). With `sunshine_pairing`, it then connects through Sunshine's pairing with no PIN. It asks again when the host comes online or changes address, at launch and back in the foreground, with a few retries when nothing answers. Bonjour (`_moonshine._tcp`) still helps when it reaches the Mac, and an address typed in Settings overrides both.

Each host's library comes from one source, never a merge of both:

- **Sunlight**: when the host's Sunlight companion is connected and authenticated (through Sunshine's pairing or a PIN pairing's token) and its library is loaded, the library, Home and every game list show only the games Sunlight returns. Nothing from Sunshine's app list is shown for that host: no Desktop, no Steam Big Picture, no "Sunlight" launcher app. Play asks Sunlight to queue the game, then streams the Sunshine app Sunlight names; Sunshine's app list is still fetched for that.
- **Sunshine**: when the companion is absent, not paired, unreachable, or no longer accepts this Mac (401), the launcher shows Sunshine's app list as before Sunlight existed.
- The top bar's **Desktop** and **Big Picture** buttons follow the same rule. A Sunlight that lists the `shortcuts` feature provides both entries (GET /v1/shortcuts): the buttons launch them through Sunlight, then stream the Sunshine app it names, like its games. A button is hidden when Sunlight doesn't list its shortcut (no Steam, no Big Picture). Shortcuts never appear in the library or any game list. Without Sunlight, or with an older one, the buttons open Sunshine's own Desktop and Big Picture apps.
- Downloads show Sunlight's live progress (bytes, speed, time left) and its hint (what the store waits on). Runtimes Steam installs for a game first (Steam Linux Runtime, `dependency` in Sunlight's downloads) are never shown as games or download cards: they appear under that game's download as a prerequisite.
- While a known companion connects, the launcher shows a short loading state rather than Sunshine's apps. If it isn't connected within a few seconds, Sunshine's list is shown, and replaced by Sunlight's games once it connects. A companion that drops keeps its games on screen for the same few seconds before Sunshine's list comes back.

A provider can ask a question during an operation, such as which Steam library a game goes into (Sunlight's `prompts` feature). Moonshine reads the open questions when it connects and follows `prompt.created` / `prompt.closed`, then shows each one in a sheet: the options with their details, the recommended one chosen first, the ones that can't be chosen greyed with their reason, and **Cancel**, which drops the operation that asked. **Later** keeps the question open; the game's page (**Choose Location**) opens it again. The first device to answer wins: when another one answers, or the question expires, the sheet closes with a short note. Servers without the feature change nothing.

Artwork follows the source. Sunlight serves the covers and metadata of its games, so the app's own SteamGridDB lookups are off for that host. Settings › **Sunshine** (in the launcher and in the Preferences window) holds the SteamGridDB API key, artwork filters and cache, for hosts that only have Sunshine; it's greyed out while the current host has Sunlight. The key stays stored.

## Screenshots

<img src="readme-assets/images/host-list.png" width="600">

<img src="readme-assets/images/app-list.png" width="600">

<img src="readme-assets/images/preferences.png" width="500">

## Notes

- To release the mouse cursor from the stream, press both `Control` and `Option` at the same time.
- To quit an app and disconnect from stream in one keystroke press `Control-Shift-W`.
- To just disconnect from the stream (leaving the app running) press `Control-Option-W`.
- To quit apps from the apps grid, right-click on the running app and choose *Quit.*
- You can increase/decrease the app grid size with `Command +` and `Command -`.

## Known Issues

- At the moment, the HID driver doesn’t support multiple gamepads at once.
- Only Bluetooth Xbox controllers are supported.
- Xbox controllers don’t support wired mode.
- DualSense (PS5) rumble is different intensity in wired vs wireless modes.
- Switch Pro controllers are only supported in wireless mode.
- There is a bug with some PlayStation controllers where in first-person-shooter games the camera overshoots at times. This doesn’t happen to all my PlayStation controllers. I currently don’t know how to fix this. If this happens to you, change *Controller Driver to* MFi in Moonlight's Preferences.
- Controller rumble sometimes stops working. Rebooting your PC fixes this. This seems to be an NVIDIA issue.
- Side mouse buttons don't work.
- I haven’t added support for higher refresh-rates than 60Hz, yet. However, I don’t think it will be that hard.

## Build instructions

1. Run the following line in your Terminal:

   ```Bash
   git clone --recursive https://github.com/MichaelMKenny/moonlight-macos.git
   ```
1. Install XCFramework dependencies by downloading [the latest built frameworks](https://github.com/coofdy/moonlight-mobile-deps/releases/download/latest/moonlight-apple-xcframeworks.zip). Unzip that file, and place the `.xcframework` files into the `xcframeworks` directory in this project.

2. Open `Moonlight.xcodeproj`  in Xcode.
3. Open the Project file (the first item in the sidebar, labelled “Moonlight”).
4. Go to the *Signing & Capabilities* tab.
5. Change the *Team* to your own team (probably your name).
6. Change the *Bundle Identifier* from `com.coofdylabs.MoonlightMac`  to start with your own name or domain.
7. Select the Moonlight target in Xcode’s toolbar, then “My Mac” and press `Command-R`, to build and run.

## Versions

Moonshine numbers its releases 0.y.z, from 0.1.0, like the iOS app; the 1.1.0 it had came from Moonlight macOS.

- **Version** (`CFBundleShortVersionString`): `MARKETING_VERSION` in `Moonlight.xcodeproj`, the same in Debug and Release. Raise it for each release: z for fixes, y for features.
- **Build** (`CFBundleVersion`): the commit count of `HEAD`, written by `Limelight/build-number.sh`. It only grows, across the move from 1.1.0 to 0.1.0 too, so it orders the builds.
- **Tags**: `v0.y.z`, made by `scripts/tag-release.sh` once the release is committed. It refuses a tag that exists or that is older than the last one.
- The tags inherited from Moonlight macOS (`v-mac-1.1.0`, `v0.2.0` … `v1.5.0`) aren't Moonshine's and would collide with its own. Keep them out of a clone with an `upstream` remote: `git config remote.upstream.tagOpt --no-tags`, then delete the ones already fetched.

## Acknowledgements

- This project is a fork of the main [moonlight-ios project](https://github.com/moonlight-stream/moonlight-ios), by the [Moonlight Stream team](https://github.com/moonlight-stream), made to work on macOS and use a Native AppKit UI. This is not a Mac Catalyst app.
- In addition, this project also uses the following Open-Source projects:
   - [MASPreferences](https://github.com/shpakovski/MASPreferences) to help handle preference-panes in preferences.
   - [Functional](https://github.com/leuchtetgruen/Functional.m) to add Objective-C helpers, to make my life easier.

