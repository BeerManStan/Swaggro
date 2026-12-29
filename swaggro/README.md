# Swaggro v1.0.0 · Phoenix review notes

[Overview](../README.md) · [Build and test](plugin/README.md) · [Notices](THIRD_PARTY_NOTICES.md)

## What the player sees

The default view considers up to 32 monsters within 50 horizontal yalms and 12 vertical yalms, with the main target first. A target-only mode and per-sense filters narrow that view. Areas can remain visible when a player outlevels the monster. Hiding a shape does not change the monster.

The link panel and optional lines use the selected monster, independently of the aggro-area filters. Link lines, hold-to-show, dimming and nearby outlines default off. The link panel defaults on. Staff should evaluate the nearby display, helper list and lines separately because they convey different information.

## How the estimates work

1. [The Ashita host](plugin/plugin.cpp) reads zone, selected target, loaded monster IDs, names, position, facing, flags, HP, status, claim and pet relationships. [The frame loop](swaggro.lua) shares nearby discovery between display and link checks. It does not request additional entities from the server.
2. [Selection](swaggro_core.lua) checks the exact server ID and a known name against the [current-zone catalog](swaggro_catalog.lua). [Ranges](swaggro_ranges.lua) are estimated separately. Players can override them. True detection modifies an existing sense. It does not add another one.
3. [Direct link estimates](swaggro_links.lua) refresh approximately every 100 ms and on target changes. They use the potential helper's group, three-dimensional range, detection senses and facing. Dead, hidden, claimed and busy helpers are excluded. Unknown groups and scripted encounters can leave gaps. The panel cannot check the server's line of sight, and can list candidates behind terrain. It does not simulate chain pulls.
4. [The renderer](swaggro_renderer.lua) and [native draw path](native/draw.cpp) submit depth-tested geometry to the world scene before the screen copy. [Link lines](swaggro_link_lines.lua) follow current positions and share the triangle batch. Normal world geometry can obscure them. The renderer restores graphics state afterward.
5. [Terrain following](swaggro_ground.lua) locates and calls the client's floor query. That call changes collision scratch data. Swaggro writes back the previous hit pointer and 36 bytes of hit metadata after each query. If the expected routine cannot be validated, areas fall back to a flat surface. This behavior warrants explicit staff review.

## Input, packets and files

- The optional hold key reads the configured key and modifiers while the game has focus. It changes display mode temporarily. It neither sends nor consumes keystrokes. Optional dimming reads HP and status icons. See [controls](swaggro_controls.lua) and [host functions](plugin/plugin.cpp).
- Swaggro handles local configuration commands. It never targets, moves, attacks, casts or queues game commands. It makes no network requests. The [incoming handler](plugin/plugin.cpp) uses only zone notification IDs `0x00A` and `0x00B` to clear cached state. There is no outgoing handler.
- The [private runtime](plugin/runtime.cpp) embeds all Lua modules and monster definitions in one DLL. The [zone loader](swaggro_data.lua) decodes the current zone from that snapshot. It reads no external monster database or zone scripts. An unknown zone, server ID or name produces no estimate for that monster.
- [Settings](plugin/runtime/plugin_settings.lua) use a restricted environment and are stored under `config/plugins/swaggro/`. On first use an older Swaggro profile may be read from `config/addons/swaggro/`. The [optional profiler](swaggro_profile.lua) saves local reports under `logs/swaggro/`. The program does not upload them.

## Data sources and known limitations

| Data | Pinned source | Local audit |
| --- | --- | --- |
| Detection and linking | [Phoenix 91af9ef](https://github.com/phoenixffxi/Phoenix/tree/91af9ef005e56a360ecb27ec4a0adcc15223c967) | [Definition audit](swaggro_phoenix_detection_audit.json) |
| Sight, hearing and magic ranges | [Phoenix 014069e](https://github.com/phoenixffxi/Phoenix/tree/014069e4edaa6c2e03fdc794bcae6606a0da25fd) | [Range audit](swaggro_phoenix_audit.json) |
| Blood and ability triggers | [Phoenix f92bda6](https://github.com/phoenixffxi/Phoenix/tree/f92bda6e362aa0601243b1a0e5ddd86dc42672f7) | [Trigger rules](swaggro_detection.lua) |

The [detection generator](tools/build_detection.py) and [range generator](tools/build_ranges.js) are offline build tools. The detection snapshot covers 70,623 spawns across 233 zones. Rebuilding the plugin with its included snapshots does not require server access.

Promyvion illustrates the limits of static data. The public definitions indicate true hearing for ordinary aggressive Empty. Scripted Strays can join a Memory Receptacle fight through [a separate server rule](https://github.com/phoenixffxi/Phoenix/blob/49ec85dd9203bc52f9be57c0c14a364f91598e23/scripts/globals/promyvion.lua#L323-L342). A reported difference from live behavior remains unconfirmed.
