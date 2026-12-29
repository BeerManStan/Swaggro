# Building Swaggro from source

[Overview](../../README.md) · [Reviewer notes](../README.md)

The output is one 32-bit Ashita v4 plugin. The tests use a simulated host and do not start Final Fantasy XI or connect to Phoenix.

## Prerequisites

- Windows, PowerShell 7.3 or later, Python 3.10 or later and Zig 0.15.2.
- Microsoft C++ and Windows SDK headers and the x86 linker. The scripts expect the ScopeCppSDK vc15 layout, including `VC/include`, `VC/bin/link.exe` and `SDK/include`. Use `-Scope` for another installation with that layout.
- A clean build directory. The default is `$env:TEMP/swaggro-standalone-build`. Use the same `-Build` and `-Zig` paths for compilation and tests.

The [dependency manifest](vendor/SOURCE.json) records the embedded Ashita definitions and the exact [MoonJIT source revision](https://github.com/moonjit/moonjit/tree/f409987a39f7552dcf426ca60cca97c30df7dc62). The source archive is included locally. The build verifies its SHA-256 before extraction.

## Offline verification

Run from the repository root. The example assumes Zig is on PATH and the default Microsoft SDK layout is available.

```powershell
$build = Join-Path $env:TEMP ('swaggro-' + [guid]::NewGuid())
$zig = (Get-Command zig.exe -ErrorAction Stop).Source
./swaggro/plugin/build.ps1 -Zig $zig -Build $build -RebuildRuntime
./tools/test_swaggro_plugin.ps1 -Zig $zig -Build $build

$env:SWAGGRO_AUDIT_BUILD = $build
$runtime = Join-Path $build 'moonjit.exe'
& $runtime -e 'SWAGGRO_PLUGIN={dll=os.getenv("SWAGGRO_AUDIT_BUILD").."/swaggro.dll"}; dofile("tests/swaggro_native_spec.lua"); dofile("tests/swaggro_prepare_spec.lua")'
if ($LASTEXITCODE) { throw 'Native or terrain checks failed' }
foreach ($test in 'features','plugin_settings','links','link_lines','catalog') {
    & $runtime "tests/swaggro_${test}_spec.lua"
    if ($LASTEXITCODE) { throw "Failed $test" }
}
Get-FileHash "$build/swaggro.dll" -Algorithm SHA256
```

The build also writes `swaggro/plugin/swaggro.dll`. The [offline integration fixture](../../tests/swaggro_plugin_integration.h) loads the compiled DLL, simulates entity movement and zone changes, and checks responses to input, state restoration and unloading. Add `-Profiles` to the test script to exercise longer profiling sequences. The optional detection generator tests require PyYAML and run with `python tests/swaggro_detection_builder_spec.py`.

The simulated host does not validate collision behavior inside the live game, live server decisions or live FPS.
