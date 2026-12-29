// SPDX-License-Identifier: LGPL-3.0-or-later
#pragma once
#include "hook_sdk.h"
// Vertices and batch descriptors are borrowed from Lua-owned FFI arrays until
// sd_cancel, Present, Release, or completion. Lua retains every owner until
// sd_cancel returns. Camera surfaces have independent COM references.
struct SDBatch { uint32_t type, count; const void* vertices; uint32_t stride; };
struct SDFrame {
    IDirect3DDevice8* device;
    IDirect3DSurface8 *target, *depth, *screen;
    D3DMATRIX view, projection;
    D3DVIEWPORT8 viewport;
    const SDBatch* batches;
    uint32_t count, token, flags;
};
// status: 0 idle, 1 pending, 2 drawn, 3 graphics error, 4 dropped.
struct SDResult { uint32_t token, status, checks, draws, error; int32_t hr; };
