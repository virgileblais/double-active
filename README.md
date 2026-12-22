# Double Active

Double Active is a native sound masker for macOS 26 and later. It listens for sustained sounds and slowly reshapes 16 bands of stereo noise to help cover them. A louder room can change the blend without turning up the volume.

<img src="Docs/Player.png" width="390" alt="Double Active playing through AirPods Max. A cyan ribbon for ambient sound crosses a violet ribbon for the masking mix.">

## Install and play

1. Open **Double Active.dmg** and drag **Double Active** to **Applications**. If upgrading, quit the previous version first.
2. Eject the image, launch Double Active from Applications and click **Allow Microphone Access**.
3. Choose your sound output in macOS. Start with a low system volume and press **Space** or click **Play**.

Double Active starts paused. Use your Mac’s volume keys or Control Center to change the volume. Press **⌘,** for Settings.

### Reading the waveform

The cyan ribbon follows **ambient sound** at the microphone. The violet ribbon follows the **masking mix** before output calibration. Low frequencies are on the left and high frequencies are on the right. Stronger bands make wider, brighter folds. A new sound can move the cyan ribbon immediately, while the masking mix adapts to sustained changes over several seconds.

Hover over a fold to see its frequency and how much of each signal’s measured power falls in that band. The percentages are relative to each signal’s own total. VoiceOver reads the same values across all 16 bands.

The ribbons move as the app renders audio. **Reduce Motion** keeps the frequency display up to date without continuous movement. Pausing leaves a still illustration and releases the microphone. In a quiet room, the mix gradually returns to a gentle broadband balance. If microphone samples stop arriving, the app stops generating sound.

### Sound limit

<img src="Docs/Sound.png" width="390" alt="Sound settings with a 55 dB SPL target and AirPods Max selected for both output and microphone.">

**Settings → Sound → Limit masking level** is on by default. The initial target is **55 dB SPL**. Use the stepper to choose 35–75 dB SPL in 1 dB increments, click **Reset** to return to 55, or turn the switch off and confirm. The setting applies to Double Active across output changes.

Double Active uses [Apple’s PHASE sound pressure calibration](https://developer.apple.com/documentation/phase/phasecalibrationmode/absolutespl) and [stream normalization](https://developer.apple.com/documentation/phase/phasenormalizationmode). It requests a 75 dB SPL reference and attenuates the calibrated signal by the difference from your target. For example, the default applies 20 dB of attenuation. The app never changes system volume. On upgrade, the new limit starts at 55 dB SPL because the previous digital peak values have no direct acoustic equivalent.

**The target is an estimate.** Device calibration, downstream amplification, headphone fit and listening distance affect actual sound pressure. Double Active cannot measure the sound at your ears, guarantee a physical ceiling on every device, or limit other apps. Do not rely on it for hearing protection.

### Devices and privacy

Double Active follows the Mac’s active output. It chooses the microphone on the same device when available, including AirPods that expose separate input and output IDs. An output without a matching microphone uses the system input. You can check both names in **Settings → Sound**. The app uses shared capture and leaves the default devices alone. [Bluetooth playback quality can change](https://support.apple.com/en-us/102217) when the headset microphone is active.

Switching devices can briefly interrupt sound while the new route opens. Playback resumes automatically when a usable input and output are available. If the output reports mute or zero volume, Double Active releases the microphone and waits for sound to return. Press **Pause** to cancel a pending restart. System sleep pauses playback.

Microphone audio is processed locally in memory. The app has no network entitlement and saves no microphone audio. [macOS shows a privacy indicator](https://support.apple.com/en-us/118449) on the main display while the microphone is in use. Pausing or quitting releases the microphone.

If access was denied, click **Open Microphone Settings** and turn on Double Active in [Privacy & Security → Microphone](https://support.apple.com/guide/mac-help/mchla1b1e1fe/mac). macOS adds the app to the list after the first access request. Only the system prompt or the switch in Settings can grant access.

### Quick access

- In **Settings → General**, set a global play/pause shortcut, show the menu bar control or open the app at login. The shortcut works while Double Active is running and needs no Accessibility or Input Monitoring permission.
- In [Control Center](https://support.apple.com/guide/mac-help/quickly-change-settings-with-control-center-mchlc9d0e1f2/mac), click **Edit Controls** and drag **Double Active** into place. The same action appears in Shortcuts as **Play or Pause Masking**.

## Build and test

Use Xcode 26 or newer with the macOS SDK. The project has no third-party dependencies. Clone this SHA-256 repository with [Git 2.30 or newer](https://blog.github.com/changelog/2026-12-03-sha-256-git-repositories-are-now-in-public-preview/).

```sh
git clone https://github.com/virgileblais/double-active.git
cd double-active
make test
make dmg
```

The universal disk image is written to `build/Double Active.dmg`. Local builds are ad hoc signed. Sign both targets with your Apple Developer team and notarize the release for distribution to other Macs.

| Command | Scope |
| --- | --- |
| `make build` | Build the app and WidgetKit extension for Apple silicon and Intel. |
| `make debug` | Build for the current Mac with debugging enabled. |
| `make test` | Test signal processing, PCM conversion, metering, waveform motion, sound limits, routing, playback transitions and shortcut registration using simulated inputs. |
| `make test-waveform` | On a Mac with Metal, check the rendered bands at 1× and 2×, accessibility styling and live playback with simulated input. |
| `make test-output` | Check the current device pairing and exercise two silent PHASE streams on an awake Mac. No microphone capture. |
| `make smoke` | Launch a fresh release instance, check its window and quit it. Close any existing instance first. |
| `make gallery` | Render SwiftUI previews with synthetic audio into `.build/`. |
| `make dmg` | Verify signatures, shortcut metadata and the packaged copy in a read-only mounted disk image. |

### Signal processing

A serial AVFoundation capture delegate converts incoming PCM to floating-point mono at the source rate. Two cascaded bandpass filters measure each supported band from 62.5 Hz to 11.3 kHz. The analyzer uses a median of five 50 ms windows to reject isolated transients, spreads a portion of each band’s energy to its neighbors and smooths the relative shares over four seconds.

A 48 kHz PHASE pull stream generates independent noise per band. Each voice approaches its target with a five-second time constant and a maximum change of 1 dB per second before common power normalization. The audio renderer uses no locks or heap allocations. When the waveform is visible, a second filter bank measures the left and right channels of the actual mix. Speaker playback can reach the microphone and influence the blend. Headphones reduce that interaction.
