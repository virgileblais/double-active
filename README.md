# Double Active

Double Active is a native macOS sound masker. It measures the balance of low, midrange and high sounds around you, then blends 16 bands of stereo noise to help cover them. A louder room can change the blend without turning up the volume.

<img src="Docs/Player.png" width="390" alt="Double Active player in Adaptive mode with a spectrum, peak limit, playback, timer and volume controls">

## Install

Requires macOS 26 or later. The release build supports Apple silicon and Intel.

1. Open **Double Active.dmg** and drag **Double Active** onto **Applications**.
2. Eject the disk image and open the app from Applications.
3. Choose **Allow Microphone Access** for Adaptive mode, or **Use Steady Without a Microphone** for a fixed blend.
4. Start with a low system volume. Press **Space** or the play button to start masking.

If you are building from this repository, run `make dmg` first. The disk image appears in `build/`. Local builds are ad hoc signed. For distribution to other Macs, sign both targets with your Apple Developer team and notarize the release.

### Microphone access

Double Active requests access through the [macOS microphone prompt](https://developer.apple.com/documentation/bundleresources/requesting-authorization-for-media-capture-on-macos). If you decline, **Open Microphone Settings** opens the relevant pane and displays a floating guide with the app icon. Turn on **Double Active** in [System Settings → Privacy & Security → Microphone](https://support.apple.com/guide/mac-help/mchla1b1e1fe/mac). macOS registers microphone apps after their first request. Dragging an icon into this pane cannot grant access.

The app uses shared input, leaves the system defaults alone and prefers the built-in microphone. Pick a different input under **Settings → Sound**. Bluetooth devices may switch profiles if you choose their microphone. For dictation or a call, try the built-in mic or switch to Steady to release the input completely.

Audio is analyzed on this Mac. The app saves preferences locally, has no network entitlement and writes no microphone audio to disk. Pausing releases the microphone. Muting the output leaves Adaptive analysis running.

## Controls

| Control | What it does |
| --- | --- |
| Adaptive / Steady | Switch between a live mix and a constant blend. Adjust matching strength in Sound settings. |
| Waveform or chart | Inspect the mix during playback. Hover over a band to see its center frequency and relative share. |
| Shield | Set a peak limit from −42 to −3 dBFS, restore the default or confirm turning the limit off. |
| Timer | Play for 15, 30, 45, 60, 90 or 120 minutes. The menu also cancels an active timer. |
| Speaker | Mute or restore the previous level. |
| ⌘, | Open settings for sound devices, login, the menu bar and a global play/pause shortcut. |

To add the [Control Center button](https://support.apple.com/guide/mac-help/quickly-change-settings-with-control-center-mchlc9d0e1f2/mac), choose **Edit Controls** in Control Center and drag **Double Active** into place. The same action is available in Shortcuts as **Play or Pause Masking**. The custom keyboard shortcut works while the app is running and requires no Accessibility or Input Monitoring grant.

**Open at login** launches the app paused. The app pauses on system sleep and when the current output changes. If a device stops responding, choose another output under **Settings → Sound → Play through**, check the device volume and press Play again.

### What the limit means

The default **−18 dBFS** limit caps digital sample peaks in the masking signal. [Decibels relative to full scale](https://developer.apple.com/documentation/avfaudio/avaudioplayer/peakpower%28forchannel%3A%29) describe the app’s signal level. Headphone or speaker sensitivity, hardware gain and system volume determine what reaches your ears. This control cannot measure or guarantee a physical sound pressure level, limit other apps or provide hearing protection.

Disabling the limit recalculates the slider position to preserve the current nominal level. Increasing the limit can make playback louder. Check volume before changing devices.

## Build and test

Use full Xcode 26 or newer with its macOS SDK selected. No third-party packages are required. This is a SHA-256 repository, so clone it with [Git 2.30 or newer](https://blog.github.com/changelog/2026-12-03-sha-256-git-repositories-are-now-in-public-preview/).

```sh
git clone https://github.com/virgileblais/double-active.git
cd double-active
make test
make dmg
```

Open `Double Active.xcodeproj` in Xcode to edit or debug the shared **Double Active** scheme.

| Command | Scope |
| --- | --- |
| `make build` | Build the universal app and embedded WidgetKit extension under `.build/Xcode/Build/Products/Release/`. |
| `make debug` | Build for the current Mac with debugging enabled. |
| `make test` | Run DSP, offline AVFoundation, playback state and temporary shortcut registration tests. No mic or speakers needed. |
| `make test-output` | Exercise simultaneous silent output streams and the system default on an awake Mac. No microphone access. |
| `make smoke` | Launch a fresh release instance, check its window and quit it. Close any existing instance first. |
| `make gallery` | Render isolated SwiftUI previews into `.build/` using simulated playback. |
| `make dmg` | Build, verify signatures and intent metadata, create a disk image, mount it read-only and verify the packaged copy. |

### Audio design

A serial capture delegate converts incoming PCM to mono float at the source rate. The C++ analyzer uses two cascaded bandpass filters per band, centered from 62.5 Hz to 11.3 kHz. Every 50 ms it smooths the measured energy, spreads a portion to neighboring bands and blends in a tilted broadband floor. Quiet input returns the sound toward that floor.

An independent AVAudioEngine source generates fresh random samples for each band, smooths gain changes and feeds a stereo mid/side mix through a soft peak limiter. Only numeric controls and band levels cross between the input and render callbacks. The render loop takes no locks and allocates no memory. Speaker sound can reach the microphone and influence the blend. Headphones reduce that interaction.
