param(
    [string]$Zig = "$env:TEMP/swaggro-toolchain/zig-x86_64-windows-0.15.2/zig.exe",
    [string]$Build = "$env:TEMP/swaggro-standalone-build"
)
$ErrorActionPreference='Stop'
if ((Get-FileHash "$PSScriptRoot/vendor/moonjit-2.2.0.zip" -Algorithm SHA256).Hash -ne 'CA0AF15184866F23BAF454301739DC0B534220C777D647FA848506172528AFBA') { throw 'Pinned MoonJIT source archive checksum differs' }
New-Item -ItemType Directory -Force $Build | Out-Null
$src=Join-Path $Build 'moonjit/src'
if (!(Test-Path "$src/ljamalg.c")) { Expand-Archive "$PSScriptRoot/vendor/moonjit-2.2.0.zip" "$Build/moonjit" -Force }
function Run-Zig { & $Zig @args; if ($LASTEXITCODE -ne 0) { throw "Runtime build failed: $args" } }
Push-Location $src
try {
    $flags=@('-target','x86-windows-gnu','-O2','-fno-strict-aliasing','-msse2','-DLUAJIT_ENABLE_LUA52COMPAT')
    Run-Zig cc @flags host/minilua.c -o minilua.exe
    & ./minilua.exe ../dynasm/dynasm.lua -LN -D WIN -D JIT -D FFI -o host/buildvm_arch.h vm_x86.dasc
    if ($LASTEXITCODE -ne 0) { throw 'DynASM failed' }
    $vm=@(Get-ChildItem host/buildvm*.c | ForEach-Object FullName)
    Run-Zig cc @flags -I . -I ../dynasm @vm -o buildvm.exe
    $libs=@('lib_base.c','lib_math.c','lib_bit.c','lib_string.c','lib_table.c','lib_io.c','lib_os.c','lib_package.c','lib_debug.c','lib_jit.c','lib_ffi.c','lib_utf8.c')
    & ./buildvm.exe -m peobj -o lj_vm.obj
    if ($LASTEXITCODE -ne 0) { throw 'VM assembly failed' }
    foreach ($mode in @('bcdef','ffdef','libdef','recdef')) {
        & ./buildvm.exe -m $mode -o "lj_$mode.h" @libs
        if ($LASTEXITCODE -ne 0) { throw "VM $mode failed" }
    }
    & ./buildvm.exe -m vmdef -o jit/vmdef.lua @libs
    if ($LASTEXITCODE -ne 0) { throw 'VM definitions failed' }
    & ./buildvm.exe -m folddef -o lj_folddef.h lj_opt_fold.c
    if ($LASTEXITCODE -ne 0) { throw 'VM folding failed' }
    Run-Zig cc @flags -c ljamalg.c -o "$Build/moonjit.obj"
    Run-Zig cc @flags -c lj_str_hash.c -o "$Build/moonjit_hash.obj"
    Copy-Item lj_vm.obj "$Build/moonjit_vm.obj" -Force
    Run-Zig cc @flags luajit.c "$Build/moonjit.obj" "$Build/moonjit_hash.obj" "$Build/moonjit_vm.obj" -o "$Build/moonjit.exe"
    & "$Build/moonjit.exe" -e 'print(jit.version, jit.arch, jit.status()); assert(require("ffi")); assert(require("bit")); print("Private runtime ready")'
    if ($LASTEXITCODE -ne 0) { throw 'Private runtime smoke test failed' }
} finally { Pop-Location }
