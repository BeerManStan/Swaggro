# Third-party notices

## Swaggro v1.0.0 by Milkmandan

Swaggro is licensed under GPL-3.0-or-later. See the [full license](../LICENSE).
This repository includes the source, pinned dependencies and build scripts. The single DLL links the mesh
engine and private MoonJIT runtime statically and embeds readable Lua source.

TargetLines inspired the look of the optional link lines. Swaggro generates
its own geometry and includes no code or image assets from TargetLines.

MoonJIT 2.2.0 is from https://github.com/moonjit/moonjit at commit
`f409987a39f7552dcf426ca60cca97c30df7dc62`, under its MIT notices in
`plugin/vendor/MoonJIT-COPYRIGHT`. The complete unmodified upstream source is
`plugin/vendor/moonjit-2.2.0.zip`; its hash is pinned in `plugin/vendor/SOURCE.json`.

The 19 unmodified Ashita Direct3D/Win32 Lua definition files in
`plugin/vendor/ashita-lua/` are copyright (c) 2025 Ashita Development Team,
GPL-3.0-or-later. Their Git blob hashes match the same pinned Ashita commit used
by the SDK below. `plugin/vendor/SOURCE.json` records every file and upstream hash.
These are embedded interface definitions, not an Addons plugin dependency.

The Ashita SDK, ZoneLines attribution and bundled C++ toolchain/runtime notices
below also apply. No XIUI+ source is included. Rebuild/relink using the supplied
source and scripts, including modified compatible dependencies if desired.

## Phoenix public detection definitions

The offline detection and linking facts in `swaggro_phoenix_detection.lua` are generated from
the Phoenix/LandSandBoat public server repository, distributed under GNU GPL v3:
https://github.com/phoenixffxi/Phoenix/tree/91af9ef005e56a360ecb27ec4a0adcc15223c967

The reproducible extractor is `tools/build_detection.py`. Its audit, including
source paths and SHA-256 hashes, enabled data components, and unresolved-script
cautions, is `swaggro_phoenix_detection_audit.json`. The generator reads source
data and safely recognized literal setters; it never executes upstream scripts.
The existing numeric range snapshot has its own pinned revision and audit, as
documented in `README.md`.

## Ashita SDK and rendering

The standalone plugin is built
against the Ashita SDK (interface 4.30),
copyright (c) 2025 Ashita Development Team, under LGPL-3.0-or-later.
The unmodified SDK headers are from commit
`a8074265f9be39474d9a5a65c4994a3170b830cb`:
https://github.com/AshitaXI/Ashita-v4beta/tree/a8074265f9be39474d9a5a65c4994a3170b830cb/plugins/sdk

The GPLv3 and LGPLv3 texts are included in `native/licenses/`. The renderer lives in
`native/draw.cpp` and `native/draw.h`. The SDK headers and pinned source
manifest are included in `native/sdk/`. The Ashita host translation unit uses
the Microsoft C++ ABI. See [the build instructions](plugin/README.md).

## Native mesh runtime

The mesh engine in the plugin is compiled with Zig 0.15.2's C++ toolchain and links its
runtime support. License notices shipped with that toolchain are reproduced in
`native/licenses/`: Zig (MIT), libc++, libc++abi and libunwind (Apache 2.0 with
LLVM exceptions and their included notices), and MinGW-w64 (its COPYING notices).
The Swaggro mesh algorithm is a port of Swaggro's existing Lua implementation;
no XIUI+ source code is included in the DLL.

## ZoneLines

The texture-only state preservation approach in `swaggro_state.lua` (ported to
`native/draw.cpp`) and the
guarded floor query in `swaggro_ground.lua` are adapted from ZoneLines v1.4.2
(`textures.hold` / `textures.restore` and `ground.lua`):
https://github.com/SQLCommit/ZoneLines

MIT License

Copyright (c) 2026 SQLCommit

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
