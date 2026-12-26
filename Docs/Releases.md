# Double Active release history

Each row identifies one release. The version and build apply to both the app and the Control Center extension.

| Version | Build | Source revision | Change |
| --- | ---: | --- | --- |
| 2.0.1 | 18 | `4a7a9d049c1e` | Stronger coverage for short clicks, ringing clanks and changes across syllables, with separate timing for gaps between runs |
| 2.0 | 17 | `ef90953ca00b` | Adaptive masking for recurring impacts, with coverage between strikes and through gaps |
| 1.3 | 16 | `d103769576f3` | Faster menu bar launch and first playback on Bluetooth headsets |
| 1.2 | 15 | `e3cae5ce6d37` | Corrected release number for the Masking switch and Quit update. Supersedes 1.1.11 (14). |
| 1.1.11 | 14 | `e3cae5ce6d37` | Masking switch and shorter Quit command in the menu bar |
| 1.1.10 | 13 | `fc2b2ecf6981` | 328 × 492 pt portrait panel for setup and playback |
| 1.1.9 | 12 | `da6227149848` | Menu bar player, right-click commands and Dock-free launch |
| 1.1.8 | 11 | `1467d7f1d545` | Light and dark app icons, color and high-contrast logos, menu bar icons and Control Center symbol |
| 1.1.7 | 10 | `157e76aff08c` | Original waveform driven by measured frequency bands |
| 1.1.6 | 9 | `5026103739b3` | Menu bar icon |
| 1.1.5 | 8 | `93ad3735992d` | App icon |
| 1.1.4 | 7 | `2ba1d6c1ba9b` | Reduce Loud Audio and player transitions |
| 1.1.3 | 6 | `e5fd2c23abd7` | Live waveform |
| 1.1.0 | 2 | `c598c7f14d87` | Adaptive playback and device routing |
| 1.0.0 | 1 | `2ef4dd7ed4e1` | Initial release |

## Numbering correction

The original live waveform shared 1.1.0 (2) with the preceding release. Reduce Loud Audio then shipped as 1.1.0 (3). The icon and waveform updates also shared 1.1.1 (4). An interim waveform installer used 1.1.2 (5).

The corrected series keeps the first two assignments. It retires builds 3–5 and versions 1.1.1 and 1.1.2 to avoid assigning those numbers to different software. The subsequent revisions were rebuilt in source order starting at 1.1.3 (6). Existing installations retain their original metadata until updated.

Each local Git tag, such as `v1.1.3`, includes the corrected build settings. The source revisions above identify the app code before renumbering. [Releases.tsv](../Releases.tsv) records a SHA-256 digest of each revision’s app inputs, excluding the two release numbers. The release check compares those inputs before and after compilation.
