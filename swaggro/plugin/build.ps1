param(
    [string]$Zig = "$env:TEMP/swaggro-toolchain/zig-x86_64-windows-0.15.2/zig.exe",
    [string]$Build = "$env:TEMP/swaggro-standalone-build",
    [string]$Scope = 'C:/Program Files/Microsoft Visual Studio/18/Community/SDK/ScopeCppSDK/vc15',
    [switch]$RebuildRuntime
)
$ErrorActionPreference='Stop'
if ($RebuildRuntime -or !(Test-Path "$Build/moonjit.obj")) { & "$PSScriptRoot/build_runtime.ps1" -Zig $Zig -Build $Build }
python "$PSScriptRoot/embed.py" $Build
if ($LASTEXITCODE -ne 0) { throw 'Embedding modules failed' }
$sdk=Join-Path $PSScriptRoot '../native/sdk'
& $Zig c++ -target x86-windows-msvc -std=c++17 -O2 -c -fno-autolink -fno-exceptions -fno-rtti -fno-stack-protector -nostdlib -nostdinc -Wno-ignored-pragmas -Wno-unused-command-line-argument -isystem "$Scope/VC/include" -isystem "$Scope/SDK/include/ucrt" -isystem "$Scope/SDK/include/shared" -isystem "$Scope/SDK/include/um" -I $sdk -I $Build "$PSScriptRoot/plugin.cpp" -o "$Build/plugin.obj"
if ($LASTEXITCODE -ne 0) { throw 'SDK host compilation failed' }
# Only plain C structs/functions cross between Microsoft SDK ABI and GNU code.
& $Zig c++ -target x86-windows-gnu -std=c++17 -O2 -fno-fast-math -shared -s -I "$Build/moonjit/src" -I $Build "$PSScriptRoot/runtime.cpp" "$PSScriptRoot/../native/mesh.cpp" "$Build/plugin.obj" "$Build/moonjit.obj" "$Build/moonjit_hash.obj" "$Build/moonjit_vm.obj" "$PSScriptRoot/swaggro.def" -luser32 -o "$Build/swaggro.dll"
if ($LASTEXITCODE -ne 0) { throw 'Standalone plugin linking failed' }
Copy-Item "$Build/swaggro.dll" "$PSScriptRoot/swaggro.dll" -Force
Get-FileHash "$Build/swaggro.dll"
