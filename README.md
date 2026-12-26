# <img src="Branding/Logos/Logo.svg" width="44" alt=""> Double Active

Double Active lives in the menu bar on macOS 26 and later. It has no Dock icon. Its adaptive masker listens for steady sounds, recurring impacts and changing sounds such as speech, then slowly reshapes 16 bands of stereo noise. **Reduce Loud Audio** works independently on playback from apps using your selected output, including while the masker is paused.

<img src="Docs/Player.png" width="328" alt="Double Active playing on AirPods Max in a portrait panel. The turquoise ambient trace and violet masking mix share a fixed frequency scale.">

## Install and play

1. Quit the previous version if you’re upgrading. Open the disk image, drag **Double Active** to **Applications**, eject the disk image and launch the app.
2. Click the Double Active wave in the menu bar and choose **Allow Microphone Access**. Double Active uses the microphone while masking is playing.
3. Choose **Allow System Audio** to enable Reduce Loud Audio. You can also choose **Continue Without Reduction** and set it up later in **Settings → Sound**.
4. Choose an output in macOS. Start at a low system volume. Press **Space** or click **Play** to begin masking.

The Mac’s volume keys and Control Center set playback volume. Click the icon again, click outside the player or press **Escape** to dismiss it. Audio keeps running until you pause masking, disable reduction or quit the app.

### Recurring sounds

Double Active keeps some noise spread across frequencies so there’s already coverage when a sound first appears. As a dryer buckle clanks, similar strikes gradually earn a larger share of the mix alongside the motor. For quick taps such as a dog’s nails on a hard floor, the app learns both the spacing of individual taps and the longer gaps between runs.

Speech changes from one syllable to the next. Double Active looks for groups of frequencies whose levels change together, so the same word or pitch needn’t repeat. It never transcribes speech. Only frequency measurements and timing are kept for pattern matching. Each pattern’s history determines how long its influence lasts. Ending the masking session clears that history.

Masking adds sound to make outside noises less distinct. It cannot cancel sounds that reach your ears directly. Sharp impacts and nearby voices can remain audible, especially when they’re louder than the masking sound or the microphone picks up very little of them.

### Read the waveform

Low frequencies sit on the left and high frequencies on the right, from 62.5 Hz to 11.3 kHz. A prominent sound in the room lifts and brightens the **cyan** ribbon at that frequency. The **violet** ribbon dips where the generated mix is strongest. A steady tone stays in place as its level changes.

Hover to inspect a frequency. **Ambient** and **Mix** show the percentage of each signal’s own measured power in that band. VoiceOver reads the same values. The mix follows sustained changes more slowly than the microphone trace. **Reduce Motion** keeps the readings current without smooth interpolation. Pause folds the last measured shape away and releases the microphone.

### Reduce Loud Audio

<img src="Docs/Sound.png" width="420" alt="Sound settings showing a 75 dBA estimated limit, current reduction and calibration for AirPods Max.">

**Settings → Sound** starts at an estimated **75 dBA**. Adjust the limit from 50 to 100 dBA in 1 dB steps, reset it, or turn the feature off. The limit follows the selected output. Each device has its own optional calibration. A previous opt-out is preserved on upgrade.

Double Active verifies access with a short, muted signal from its bundled helper. After verification, [Core Audio taps](https://developer.apple.com/documentation/coreaudio/capturing-system-audio-with-core-audio-taps) deliver app playback on the selected output. Double Active combines that audio with any active masker and turns down loud passages across all channels together. Quiet audio passes at unity gain. The app makes no changes to system volume or the default devices.

The meter shows the estimated level after processing and any gain reduction. **Only audio reaching the active tap is covered.** Playback on other outputs, or while access is unavailable or the device is reconnecting, can pass through unchanged. Turning off reduction or quitting may make ongoing playback louder.

#### How the estimate works

[Apple’s headphone level guide](https://support.apple.com/en-ca/guide/iphone/iph0596a9152/ios) describes device-dependent accuracy on iPhone. Double Active uses the Mac’s reported output gain and an acoustic reference. It has no access to Apple’s iPhone headphone calibration. The estimate can differ from the sound at your ears, particularly with Bluetooth volume processing, external amplifiers, headphone fit and speaker distance. Do not rely on this app for hearing protection.

If you have a calibrated headphone coupler or a sound level meter for speakers, choose **Calibrate**. With a steady source playing at your usual volume, enter the measured A-weighted level at the listening position. The saved correction applies to this output only. Choose **Use Default** to remove it.

The initial reference assumes 116 dBA for a unity-RMS signal at maximum gain. This engineering estimate combines an assumed 1 V RMS output with the 12.55 Pa/V passive-headphone model in [ITU-T H.870, Appendix II.10](https://www.itu.int/rec/dologin_pub.asp?id=T-REC-H.870-202203-I%21%21PDF-E&lang=e&type=items). It is an uncalibrated starting value on wireless devices and speakers. The app reads the device’s dB curve, using the louder channel where appropriate. With no usable gain data it assumes maximum gain.

### Devices and privacy

Double Active follows the Mac’s active output. It chooses the microphone on the same device when available, including AirPods that expose separate input and output IDs. An output without a matching microphone uses the system input. You can check both names in **Settings → Sound**. The app uses shared capture and leaves the default devices alone. [Bluetooth playback quality can change](https://support.apple.com/en-us/102217) when the headset microphone is active.

Switching devices can briefly interrupt sound while the new route opens. Playback resumes automatically when a usable input and output are available. If the output reports mute or zero volume, Double Active releases the microphone and waits for sound to return. Press **Pause** to cancel a pending restart. System sleep pauses playback.

Microphone and playback audio stay in memory on this Mac. The app has no network entitlement and saves no audio. [macOS shows a privacy indicator](https://support.apple.com/en-us/118449) on the main display while the microphone is in use. Pausing or quitting releases the microphone.

If access was denied, click **Open Microphone Settings** and turn on Double Active in [Privacy & Security → Microphone](https://support.apple.com/guide/mac-help/mchla1b1e1fe/mac). macOS adds the app to the list after the first access request. Only the system prompt or the switch in Settings can grant access.

If system audio verification fails, choose **Open Privacy Settings**, allow Double Active under [Screen & System Audio Recording → System Audio Recording Only](https://support.apple.com/guide/mac-help/control-access-screen-system-audio-recording-mchld6aa7d23/mac), then choose **Retry**. Use the draggable icon in the guide or the **+** button if you need to add the app. Screen capture is unnecessary.

### Quick access

- Click the wave to open the player beneath it. The upper wave dims when masking is paused.
- You can open the player while Double Active finds your devices. Press Play once to start when the selected output and microphone are ready, or Pause to cancel.
- Right-click or Control-click the wave to turn **Masking** on or off, open the player, open Settings or choose **Quit** (⌘Q). The switch appears after setup.
- Click the gear in the player or press **⌘,** for Settings. In **General**, choose a global play/pause shortcut or open the app at login. The shortcut works across apps without Accessibility or Input Monitoring permission.
- In [Control Center](https://support.apple.com/guide/mac-help/quickly-change-settings-with-control-center-mchlc9d0e1f2/mac), click **Edit Controls** and drag **Double Active** into place. The same action appears in Shortcuts as **Play or Pause Masking**.

## Build and test

Use Xcode 26 or newer with the macOS SDK. The project has no third-party dependencies. Clone this SHA-256 repository with [Git 2.30 or newer](https://blog.github.com/changelog/2026-12-03-sha-256-git-repositories-are-now-in-public-preview/).

```sh
git clone https://github.com/virgileblais/double-active.git
cd double-active
make test-isolated test-waveform
make dmg
```

Every changed app gets a new version and a new build number. `make build` and `make dmg` advance the patch version and build together when the app sources, resources or project settings change. To select a larger version jump, set it in `Config/Shared.xcconfig` before building. A minor release such as `1.2` keeps that exact name and advances to `1.2.1` on the next change. Commit the configuration and [Releases.tsv](Releases.tsv) together. The [release history](Docs/Releases.md) identifies the source of each corrected installer.

`make dmg` writes a universal disk image and updates `build/Double Active.dmg`. Repeating the command with unchanged inputs reuses the verified versioned installer. Local builds use ad hoc signatures. For distribution, sign the app, WidgetKit extension and helper with your Apple Developer team and notarize the release.

| Command | Scope |
| --- | --- |
| `make build` | Build the app, WidgetKit extension and muted output probe for Apple silicon and Intel. |
| `make debug` | Build for the current Mac with debugging enabled. |
| `make test-release` | Check version and build increments, retries, duplicate detection and extension metadata in a temporary project. |
| `make test-startup` | Exercise the player offscreen during slow device discovery and simulate Bluetooth format changes using in-memory audio buffers. |
| `make test-masking` | Test steady tones, recurring impacts, syllable changes, gaps and smoothness. Measure the final mono headset mix with an independent FFT at 16 and 24 kHz and check stereo playback at 48 kHz. |
| `make test-branding` | Compare the app and Control Center resources with the [original artwork](Branding), including both menu bar states at 1× and 2×. |
| `make test-isolated` | Test signal processing, PCM conversion, metering, waveform motion, sound limits, routing, playback, the menu switch and versioning without showing windows or registering shortcuts. |
| `make test` | Run the isolated suite plus a temporary system shortcut registration test. |
| `make test-menu-bar-ui` | In a dedicated desktop session, exercise the real status button, player and Settings using simulated audio. This test takes keyboard focus. |
| `make test-waveform` | Check the rendered peaks at 1× and 2×, fades, silence, accessibility marks and simulated tones at all 16 frequencies plus a simultaneous 125 Hz and 4 kHz pair. |
| `make test-output` | Check device pairing, prepare an unstarted tap and exercise two silent output streams without capturing audio. |
| `make test-access` | Optional. Prompts for system audio access for Double Active Check. Tests only the muted helper and checks cleanup. |
| `make smoke` | Launch the release app, verify it has no Dock icon or standalone player window and quit it. Close any existing instance first. |
| `make gallery` | Render SwiftUI previews with synthetic audio into `.build/`. |
| `make dmg` | Verify versions, both architectures, signatures, permissions, shortcut metadata and the read-only mounted copy. |

### Signal processing

A serial AVFoundation capture delegate converts incoming PCM to floating-point mono at the source rate. Two cascaded bandpass filters measure each supported band from 62.5 Hz to 11.3 kHz. The steady sound estimate uses the median of five 50 ms measurements per band.

The impact detector reads 10 ms slices before steady averaging. Above 500 Hz it checks both short and longer gaps around each peak, which lets it separate close taps and capture ringing strikes. Lower bands use longer averages to avoid interpreting normal bass fluctuations as impacts. The detector groups adjacent peaks, keeps the strongest slice per band and compares the relative distribution against up to 16 profiles. Repeated peaks across several bands can qualify at lower levels.

Each profile tracks similarity, repetition rate, gaps between runs and supported duration. A confident burst keeps contributing while the slow mix catches up. Its influence fades as expected returns are missed. There’s no fixed expiration time. The share available to recurring impacts ranges from a maximum of 36% for a single dominant steady band to 72% in quiet. A separate estimate compares each band’s median with its recent low point and gives extra weight to groups of changing bands.

All estimates pass through neighboring-band interpolation and a four-second smoothing stage before synthesis. When one band dominates, the renderer retains a larger broadband reserve. Changes redistribute power at the same target RMS.

The output runs at the current device rate. Each voice approaches its target with a five-second time constant and a maximum change of 1 dB per second before common power normalization. The audio renderer uses no locks or heap allocations. The waveform uses the 1.0.0 drawing, with 33 strands per ribbon and 140 steps across the player. Each measured band has a fixed position. A raised cosine spreads its influence smoothly to either side of that position. Identical measurements produce identical frames. When the player is hidden, the second filter bank stops metering the generated mix.

The loudness detector follows the loudest channel’s 10 ms A-weighted RMS. The gain is linked across channels with 13 ms of lookahead, a 3 ms attack ramp and a 220 ms release time constant. A broadband RMS guard limits excess sub-bass energy to 20 dB above the weighted budget to reduce modulation during fast gain changes. A separate A-weighted measurement of the processed samples drives the meter.

Speaker playback can reach the microphone and influence the blend. Headphones reduce that interaction.
