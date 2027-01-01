# Clay Potato Lab native proxy

This folder holds the source and the pinned x64 build of RIGKIT's experimental
local `d3d11.dll` sampler-bias proxy. It is NOT official DXVK and is not made by
the DXVK project.

The proxy forwards `D3D11CreateDevice` and `D3D11CreateDeviceAndSwapChain` to
the real Windows `System32\d3d11.dll`, then patches the created device's
`ID3D11Device` vtable at index 23 (`CreateSamplerState`). When the sibling
`claypotato.ini` has a non-zero `Bias`, the sampler description's `MipLODBias`
is adjusted and clamped to the native Direct3D 11 range `-16.0` to `+15.99`.
Mip-less samplers and comparison samplers are skipped by default.

RIGKIT deploys it only into a selected game folder after preview and typed
`CLAY` confirmation, records every written file in a manifest under
`Backups\ClayPotato\`, and restores those files with typed `RESTORE`.

The pinned `x64\d3d11.dll` SHA256 is recorded in `Config\ClayPotato\claypotato.json`
and checked before every install. Rebuilding with a different toolchain version can
change the binary hash; update the `sha256` pin only after re-running the probe and
reviewing the source.

Build the x64 DLL from this folder with Zig 0.17.x:

```powershell
python -m ziglang c++ -target x86_64-windows-gnu -O2 -shared -s -o x64\d3d11.dll d3d11_proxy.cpp -lkernel32
python -m ziglang c++ -target x86_64-windows-gnu -O2 -o probe.exe probe.cpp -lkernel32
```

Run `probe.exe` from a folder containing `d3d11.dll` and a test `claypotato.ini`
to verify the hook with a WARP device before copying the DLL anywhere else.

Experimental and educational only. Local proxy DLLs can conflict with overlays,
anti-cheat, or online game policies. Use only on games you own and accept the
risk. Sources are MIT licensed with the rest of RIGKIT.
