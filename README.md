# Swaggro

**Ashita v4 plugin · v1.0.0 · by Milkmandan**

Swaggro draws estimated monster detection areas on the ground in Final Fantasy XI. Target a monster to see what might attract it and which nearby monsters might join the fight.

> **Swaggro v1.0.0 is not approved on Phoenix.** The files are provided for review. Keep the plugin unloaded on Phoenix until staff approve this version. See the [official allowlist](https://phoenix-xi.com/approved-addons) and [server rules](https://phoenix-xi.com/rules).

## Preview

The orange arc connects the targeted Tonberry Trailer to a Tonberry Imprecator that might join the fight. The panel shows the Imprecator 7.8 yalms south of the target.

![A curved line connects two Tonberries. The target panel lists one possible link by sight.](docs/preview/possible-links.png)

[View all five in-game screenshots](docs/screenshots.md) taken on a local development server with the v1.0.0 plugin.

## Downloads

The [v1.0.0 release](https://github.com/BeerManStan/Swaggro/releases/tag/v1.0.0) includes a [player ZIP](https://github.com/BeerManStan/Swaggro/releases/download/v1.0.0/Swaggro-v1.0.0.zip), the [standalone DLL](https://github.com/BeerManStan/Swaggro/releases/download/v1.0.0/swaggro.dll), and [SHA-256 checksums](https://github.com/BeerManStan/Swaggro/releases/download/v1.0.0/SHA256SUMS.txt). The ZIP contains the same DLL, instructions, and license notices. Reviewers can inspect the [exact source used for the build](https://github.com/BeerManStan/Swaggro/tree/5729821770531773a135e71114d4efa8632c13c2).

Where use is permitted, close the client and copy `plugins/swaggro.dll` from the player ZIP into Ashita's `plugins` folder. Launch Ashita and enter `/load swaggro`, then `/swaggro` to open settings. Use `/unload swaggro` to unload the plugin.

## Reading the overlay

| Area | Trigger |
| --- | --- |
| Amber or purple cone | Sight or true sight in the direction the monster faces |
| Blue circle | Hearing or true hearing from any direction |
| Green circle | Casting a spell that costs MP |
| Red circle | HP below 75% |
| Lavender circle | Using a job ability or weapon skill |

The target panel distinguishes normal and true detection. True sight can bypass Invisible. True hearing can bypass Sneak. A monster can have several triggers, and circles of the same size can overlap.

**Possible links** are monsters that might assist your target. The panel shows up to four names with distance and direction measured from the target. Optional curved lines connect the target to every predicted helper. Even a passive monster can have helpers.

**An empty area does not guarantee a safe pull.** Swaggro uses the Phoenix data bundled with the plugin. It skips monsters whose server ID and name cannot be matched in the current zone. Walls, level differences, scripted encounters, other groups and live server changes can all affect the outcome.

## Controls

| Command | Effect |
| --- | --- |
| `/swaggro` | Open or close settings |
| `/swaggro target` | Show areas for your target |
| `/swaggro all` | Show nearby areas, prioritizing your target |
| `/swaggro off` or `/swaggro on` | Pause or resume the overlay |
| `/swaggro status` | Check the exact version, data source and renderer status |

In **Display**, choose filled or outlined areas, toggle link lines, and lock the target panel to let clicks pass through. Drag the title bar to reposition it. **Appearance** controls colors and opacity. **Ranges** selects public estimates or manual values. **Controls** offers a hold key for nearby areas and optional dimming when known conditions are inactive.

## For reviewers

Swaggro runs as one plugin with no separate addon or monster database. It reads client state and public monster definitions, estimates detection and possible direct links, and draws the result. It performs no game actions. The zone notification handler never changes or blocks a packet.

- [How it works, what it reads and what it writes](swaggro/README.md)
- [Build from source and run the offline tests](swaggro/plugin/README.md)
- [License](LICENSE) and [third-party notices](swaggro/THIRD_PARTY_NOTICES.md)
