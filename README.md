# Swaggro

**Ashita v4 plugin · v1.0.0 · by Milkmandan**

Swaggro draws estimated monster detection areas on the ground in Final Fantasy XI. Target a monster to see what might attract it and which nearby monsters might join the fight.

> **Swaggro v1.0.0 is not approved on Phoenix.** This source-only release is for staff review. Keep the plugin unloaded on Phoenix until staff approve this version. See the [official allowlist](https://phoenix-xi.com/approved-addons) and [server rules](https://phoenix-xi.com/rules).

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
