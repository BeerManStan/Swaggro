-- Preserve only the state Swaggro changes. Use explicit setters so restoration
-- passes through Ashita/proxy APIs rather than relying on a blanket state block.
-- The texture-only recorded block follows ZoneLines' proxy-compatible method.
-- See THIRD_PARTY_NOTICES.md.
local ffi = require('ffi')
local bit = require('bit')
local C = ffi.C
local M = {}

local render_states = {
    { C.D3DRS_LIGHTING, 0 }, { C.D3DRS_FOGENABLE, 0 },
    { C.D3DRS_CULLMODE, C.D3DCULL_NONE }, { C.D3DRS_FILLMODE, C.D3DFILL_SOLID },
    { C.D3DRS_SHADEMODE, C.D3DSHADE_GOURAUD }, { C.D3DRS_ALPHATESTENABLE, 0 },
    { C.D3DRS_ALPHABLENDENABLE, 1 }, { C.D3DRS_BLENDOP, C.D3DBLENDOP_ADD },
    { C.D3DRS_SRCBLEND, C.D3DBLEND_SRCALPHA }, { C.D3DRS_DESTBLEND, C.D3DBLEND_INVSRCALPHA },
    { C.D3DRS_ZENABLE, C.D3DZB_TRUE }, { C.D3DRS_ZWRITEENABLE, 0 },
    { C.D3DRS_ZFUNC, C.D3DCMP_LESSEQUAL }, { C.D3DRS_ZBIAS, 0 },
    { C.D3DRS_STENCILENABLE, 0 }, { C.D3DRS_CLIPPLANEENABLE, 0 },
    { C.D3DRS_CLIPPING, 1 }, { C.D3DRS_VERTEXBLEND, 0 },
    { C.D3DRS_INDEXEDVERTEXBLENDENABLE, 0 },
    { C.D3DRS_COLORWRITEENABLE, 7 }, -- RGB only: preserve the world's existing alpha.
}
local texture_states = {
    { 0, C.D3DTSS_COLOROP, C.D3DTOP_SELECTARG1 },
    { 0, C.D3DTSS_COLORARG1, C.D3DTA_DIFFUSE },
    { 0, C.D3DTSS_ALPHAOP, C.D3DTOP_SELECTARG1 },
    { 0, C.D3DTSS_ALPHAARG1, C.D3DTA_DIFFUSE },
    { 1, C.D3DTSS_COLOROP, C.D3DTOP_DISABLE },
    { 1, C.D3DTSS_ALPHAOP, C.D3DTOP_DISABLE },
}
local function check(hr, operation)
    if hr ~= 0 then error(operation .. ' failed (' .. tostring(hr) .. ')', 0) end
end

function M.capture(device)
    local saved = { render = {}, texture = {} }
    local recording = false
    local ok, err = pcall(function()
        for i, state in ipairs(render_states) do
            local hr, value = device:GetRenderState(state[1])
            check(hr, 'Save render state')
            if value == nil then error('Missing render state.', 0) end
            saved.render[i] = value
        end
        for i, state in ipairs(texture_states) do
            local hr, value = device:GetTextureStageState(state[1], state[2])
            check(hr, 'Save texture stage state')
            if value == nil then error('Missing texture stage state.', 0) end
            saved.texture[i] = value
        end
        local hr
        hr, saved.vertex_shader = device:GetVertexShader()
        check(hr, 'Save vertex shader')
        hr, saved.pixel_shader = device:GetPixelShader()
        check(hr, 'Save pixel shader')
        hr, saved.stream, saved.stride = device:GetStreamSource(0)
        check(hr, 'Save vertex stream')
        if saved.vertex_shader == nil or saved.pixel_shader == nil or saved.stride == nil then
            error('Missing shader or vertex stream state.', 0)
        end
        -- Record membership, then capture the CURRENT texture internally. Avoid
        -- retrieving/rebinding wrapped texture pointers across proxy layers.
        check(device:BeginStateBlock(), 'Begin texture state block')
        recording = true
        local texture_hr = device:SetTexture(0, nil) -- Recorded, not applied.
        hr, saved.token = device:EndStateBlock()
        recording = false
        check(hr, 'End texture state block')
        check(texture_hr, 'Record texture state')
        if saved.token == nil then error('Missing texture state token.', 0) end
        check(device:CaptureStateBlock(saved.token), 'Capture texture state')
    end)
    if not ok then
        if recording then
            local ended, hr, token = pcall(device.EndStateBlock, device)
            if ended and hr == 0 and token ~= nil then device:DeleteStateBlock(token) end
        end
        if saved.token ~= nil then device:DeleteStateBlock(saved.token) end
        if saved.stream ~= nil then saved.stream:Release() end
        return nil, tostring(err)
    end
    return saved
end

function M.prepare(device)
    check(device:SetVertexShader(bit.bor(C.D3DFVF_XYZ, C.D3DFVF_DIFFUSE)), 'Set vertex format')
    check(device:SetPixelShader(0), 'Set pixel shader')
    for _, state in ipairs(render_states) do
        check(device:SetRenderState(state[1], state[2]), 'Set render state')
    end
    for _, state in ipairs(texture_states) do
        check(device:SetTextureStageState(state[1], state[2], state[3]), 'Set texture stage state')
    end
end

function M.restore(device, saved)
    local restored = true
    local function restore(fn, ...)
        local ok, hr = pcall(fn, device, ...)
        restored = restored and ok and hr == 0
    end
    for i, state in ipairs(render_states) do
        restore(device.SetRenderState, state[1], saved.render[i])
    end
    for i, state in ipairs(texture_states) do
        restore(device.SetTextureStageState, state[1], state[2], saved.texture[i])
    end
    restore(device.SetVertexShader, saved.vertex_shader)
    restore(device.SetPixelShader, saved.pixel_shader)
    restore(device.SetStreamSource, 0, saved.stream, saved.stride)
    restore(device.ApplyStateBlock, saved.token) -- Only stage-0 texture membership.
    restore(device.DeleteStateBlock, saved.token)
    if saved.stream ~= nil then saved.stream:Release() end
    return restored
end

return M
