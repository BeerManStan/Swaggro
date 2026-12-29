param(
    [string]$Zig = "$env:TEMP/swaggro-toolchain/zig-x86_64-windows-0.15.2/zig.exe",
    [string]$Build = "$env:TEMP/swaggro-standalone-build",
    [string]$Scope = 'C:/Program Files/Microsoft Visual Studio/18/Community/SDK/ScopeCppSDK/vc15',
    [switch]$Profiles
)
$ErrorActionPreference='Stop'
$sdk="$PSScriptRoot/../swaggro/native/sdk"
python "$PSScriptRoot/swaggro_plugin_fixture.py" "$Build/plugin_sdk_stubs.h"
if ($LASTEXITCODE -ne 0) { throw 'Test SDK stubs failed' }
@'
LIBRARY KERNEL32.dll
EXPORTS
ExitProcess@4
LoadLibraryA@4
FreeLibrary@4
GetProcAddress@8
GetStdHandle@4
WriteFile@20
GetTickCount@0
GetFullPathNameA@16
Sleep@4
'@ | Set-Content "$Build/test-kernel32.def" -Encoding ascii
& $Zig dlltool -m i386 -k -d "$Build/test-kernel32.def" -l "$Build/test-kernel32.lib"
if ($LASTEXITCODE -ne 0) { throw 'Test import library failed' }
$extra=@(); if ($Profiles) { $extra+= '-DSWAGGRO_PROFILE_TEST' }
& $Zig c++ -target x86-windows-msvc -std=c++17 -O2 -c @extra -fno-exceptions -fno-rtti -fno-stack-protector -fno-builtin -nostdlib -nostdinc -Wno-ignored-pragmas -Wno-unused-command-line-argument -isystem "$Scope/VC/include" -isystem "$Scope/SDK/include/ucrt" -isystem "$Scope/SDK/include/shared" -isystem "$Scope/SDK/include/um" -I $sdk -I $Build "$PSScriptRoot/../tests/swaggro_draw_smoke.cpp" -o "$Build/plugin-test.obj"
if ($LASTEXITCODE -ne 0) { throw 'Test compilation failed' }
& "$Scope/VC/bin/link.exe" /nodefaultlib /machine:x86 /entry:mainCRTStartup /subsystem:console "/out:$Build/plugin-test.exe" "$Build/plugin-test.obj" "$Build/test-kernel32.lib"
if ($LASTEXITCODE -ne 0) { throw 'Test link failed' }
$run=Join-Path $Build ('test-run-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force "$run/fixture/config/addons/swaggro/Fixture_204" | Out-Null
Copy-Item "$Build/swaggro.dll" "$run/swaggro.dll"
@'
return {schema=3,terrain={false},lift={0.08},sound_color={0.2,0.5,0.8},sound_fill={0.27}}
'@ | Set-Content "$run/fixture/config/addons/swaggro/Fixture_204/settings.lua" -Encoding ascii
$before=(Get-FileHash "$run/fixture/config/addons/swaggro/Fixture_204/settings.lua").Hash
Push-Location $run
try { & "$Build/plugin-test.exe"; if ($LASTEXITCODE -ne 0) { throw "Standalone plugin test failed: $LASTEXITCODE" } }
finally { Pop-Location }
if ((Get-FileHash "$run/fixture/config/addons/swaggro/Fixture_204/settings.lua").Hash -ne $before) { throw 'Legacy settings were modified' }
& "$Build/moonjit.exe" -e 'local s=assert(loadfile(arg[0]))(); assert(s.lift[1]==.08 and s.sound_fill[1]==.27); assert(s.sound_color[1]==.2 and s.sound_color[2]==.5 and s.sound_color[3]==.8); assert(s.mode[1]=="all" and s.schema==4 and s.blood[1] and s.ability[1]); assert(s.link_lines[1] and s.link_line_opacity[1]==.95 and not s.lock_panel[1]); print("Exact character settings survived native UI and repeated reloads")' -- "$run/fixture/config/plugins/swaggro/Fixture_204/settings.lua"
if ($LASTEXITCODE -ne 0) { throw 'Settings persistence verification failed' }
