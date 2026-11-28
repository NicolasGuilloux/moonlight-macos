# Moonshine (macOS)

A game-library interface for Moonlight on macOS, made to be used entirely
with a controller (or the keyboard), like Moonshine on iOS.

Moonshine replaces the host and app grids of Moonlight macOS with a SwiftUI
interface and keeps Moonlight's engine as it is: discovery, pairing, the
game list, box art and the stream window. The views are ported from
moonshine-iOS and kept as close to them as possible, so changes can move
between the two apps.

## Layout

- `Core/`: controller and keyboard input (`Gamepad`), the screen stack
  (`Router`), the bridge to Moonlight's engine (`HostStore`), stream settings
  and bitrate presets (`StreamPrefs`), stream launch (`StreamLauncher`),
  SteamGridDB artwork (`ArtworkStore`), the window (`MoonshineRoot`).
- `Views/`: library, game page, PCs, pairing, add a PC (on-screen keyboard),
  settings, bitrate, SteamGridDB key.

`Moonshine/` is a synchronized folder in the Xcode project: new files are
compiled without editing the project.

## Differences with iOS

- Settings belong to the selected PC: Moonlight macOS keeps one profile per
  PC, shared with the Preferences window (Cmd-,), which still holds the
  advanced options (controller and mouse drivers, volume, artwork size).
- Codecs: H.264 or HEVC (the macOS engine has no AV1). HDR needs HEVC.
- No audio channel or statistics settings (not in the macOS engine); a
  "full screen at launch" and a "rumble" setting instead.
- The stream opens in Moonlight's stream window, full screen by default.
  The per-game bitrate is passed to it (`bitrateOverrideKbps`).

## Controls

| Button | Keyboard | Menus |
|---|---|---|
| D-pad, left stick | Arrows | Move |
| A | Return, Space | Open, choose |
| B | Escape, Delete | Back |
| X | X | Library: play right away |
| Y | Y | Library: PCs |
| L1 / R1 | Q / E | Library: previous / next PC; bitrate: -10 / +10 Mb/s |
| Menu | Tab | Settings |
| Options | O | Library: bitrate |

The mouse works too: click a game, a row or a key. In a text field,
the keyboard types; Escape leaves the field.

## Demo mode

Debug builds accept `-MoonshineDemo` (fake PCs and games) and
`-MoonshineRoute game|hosts|addHost|settings|artwork|bitrate`, to work on
the interface without a PC.

## License

GPLv3, like Moonlight.
