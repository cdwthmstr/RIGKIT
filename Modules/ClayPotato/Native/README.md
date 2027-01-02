# Clay Potato Lab native proxies

This folder holds the sources and pinned x64 builds of RIGKIT's experimental
local `d3d9.dll` and `d3d11.dll` sampler-bias proxies. They are NOT official
DXVK and are not made by the DXVK project.

## D3D11 proxy (`d3d11.dll`)

The proxy forwards `D3D11CreateDevice` and `D3D11CreateDeviceAndSwapChain` to
the real Windows `System32\d3d11.dll`, then patches the created device's
`ID3D11Device` vtable at index 23 (`CreateSamplerState`). When the sibling
`claypotato.ini` has a non-zero `Bias`, the sampler description's `MipLODBias`
is adjusted and clamped to the native Direct3D 11 range `-16.0` to `+15.99`.
Mip-less samplers and comparison samplers are skipped by default.

## D3D9 proxy (`d3d9.dll`)

The proxy exports all 17 standard `System32\d3d9.dll` exports
(`Direct3DCreate9`, `Direct3DCreate9Ex`, `Direct3DCreate9On12`,
`Direct3DCreate9On12Ex`, the `D3DPERF_*` helpers, `DebugSetLevel`,
`DebugSetMute`, `Direct3D9EnableMaximizedWindowedModeShim`,
`Direct3DShaderValidatorCreate9`, `PSGPError`, and `PSGPSampleTexture`) and
forwards them to the real Windows `System32\d3d9.dll`.

When `Bias` is non-zero it patches `IDirect3D9` vtable index 16
(`CreateDevice`) and `IDirect3D9Ex` vtable index 20 (`CreateDeviceEx`). The
created `IDirect3DDevice9` vtable is patched at index 16 (`Reset`), 59
(`CreateStateBlock`), 61 (`EndStateBlock`), 68 (`GetSamplerState`), and 69
(`SetSamplerState`). `IDirect3DStateBlock9` is patched at index 3
(`GetDevice`) and 5 (`Apply`) so applying a state block re-enforces the bias.
Only `D3DSAMP_MIPMAPLODBIAS` on stages 0 through 15 is changed; the value is
clamped to the native Direct3D 9 range `-16.0` to `+15.99`. `Mode=Add` is the
default and adds the configured bias to the requested value; `Mode=Replace`
overwrites it. A `Bias` of `0` leaves the device unpatched (passthrough).

Both proxies read the shared sibling `claypotato.ini` section `ClayPotato`.
The D3D9 proxy uses the `Bias`, `Mode`, and `Log` keys. The D3D11 proxy also
uses `RequireMips` and `SkipComparison`.

## Deployment and restore

RIGKIT selects proxies per target from static PE imports. An x64 target with
supported static `d3d9.dll` imports receives `d3d9.dll`; a target with
supported static `d3d11.dll` imports receives `d3d11.dll`; a target with both
receives both DLLs and one shared `claypotato.ini`. Targets with unsupported
imports in one API still install the other API when it is supported, with a
preview warning.

For x64 targets with no static `d3d11.dll` imports, RIGKIT may also report a
heuristic dynamic D3D11 load hint when the executable imports
`LoadLibrary*`/`GetProcAddress` from kernel32/kernelbase/library-loader API-set
DLLs and contains `d3d11.dll` plus `D3D11CreateDevice` or
`D3D11CreateDeviceAndSwapChain` strings (bounded ASCII/UTF-16LE scan). This
hint is experimental, never adds `d3d11.dll` automatically, and requires
explicit typed `D3D11` opt-in in the interactive preview/install flow (or
`-AllowDynamicD3D11` on the planner). Opt-in installs record
`dynamicOptIn`/`detection` proxy metadata and
`dynamicD3D11Hint`/`dynamicD3D11OptInUsed` manifest fields; restore still only
removes or restores manifest-recorded files. Dynamic loading may still fail at
runtime, and the unsigned local proxy may be rejected by anti-cheat or online
game policies.

The Clay Potato menu's `[T] Tested Games (Experimental)` card reads the
informational `testedGames` list in `Config/ClayPotato/claypotato.json`. It
currently records Paladins and FL84 Reborn as user-tested setups; it does not
change proxy selection or bypass the preview, detection, or typed
confirmation flows. Treat every entry as experimental and version-dependent.

RIGKIT deploys only into a selected game folder after preview and typed `CLAY`
confirmation, records every written file in a manifest under
`Backups\ClayPotato\`, and restores those files with typed `RESTORE`. Restore
only allows `d3d9.dll`, `d3d11.dll`, `claypotato.ini`, and the recorded
plaintext `Engine.ini` edit.

The pinned SHA256 values of `x64\d3d11.dll` and `x64\d3d9.dll` are recorded in
`Config\ClayPotato\claypotato.json` (`proxy.sha256` and `proxy9.sha256`) and
checked before every install. Rebuilding with a different toolchain version
can change a binary hash; update the matching `sha256` pin only after
re-running its probe and reviewing the source.

## Build and probe

Build the x64 DLLs and probes from this folder with Zig 0.17.x:

```powershell
python -m ziglang c++ -target x86_64-windows-gnu -O2 -shared -s -o x64\d3d11.dll d3d11_proxy.cpp -lkernel32
python -m ziglang c++ -target x86_64-windows-gnu -O2 -o probe.exe probe.cpp -lkernel32
python -m ziglang c++ -target x86_64-windows-gnu -O2 -shared -s -Wno-dll-attribute-on-redeclaration -o x64\d3d9.dll d3d9_proxy.cpp -lkernel32
python -m ziglang c++ -target x86_64-windows-gnu -O2 -o probe9.exe probe9.cpp -luser32 -lkernel32
```

Run `probe.exe` from a folder containing `d3d11.dll` and a test
`claypotato.ini` to verify the hook with a WARP device. Run `probe9.exe` from
a folder containing `d3d9.dll` and a test `claypotato.ini` with `Bias=3.0` and
`Mode=Add`; it checks the initial enforced bias, Add mode (`1.25 + 3 = 4.25`),
that non-bias sampler state is untouched, that state block apply re-enforces
the bias, and that Reset re-enforces the bias. Remove `.lib`, `.exp`, `.pdb`,
and probe executables before committing.

Experimental and educational only. Local proxy DLLs can conflict with overlays,
anti-cheat, or online game policies. Use only on games you own and accept the
risk. Sources are MIT licensed with the rest of RIGKIT.
