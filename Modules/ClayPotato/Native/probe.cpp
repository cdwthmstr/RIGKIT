// RIGKIT Clay Potato Lab - local runtime probe for the d3d11.dll proxy.
// Build and run this from the same folder as the compiled x64 d3d11.dll and
// claypotato.ini to verify vtable hooking, bias application, and skip rules.
//
// Build (Zig 0.17.x example):
//   python -m ziglang c++ -target x86_64-windows-gnu -O2 -o probe.exe probe.cpp -lkernel32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <cstdio>
#include <cmath>

typedef HRESULT (WINAPI* PFN_D3D11CreateDevice)(
    IDXGIAdapter*, D3D_DRIVER_TYPE, HMODULE, UINT,
    const D3D_FEATURE_LEVEL*, UINT, UINT,
    ID3D11Device**, D3D_FEATURE_LEVEL*, ID3D11DeviceContext**);

static int failures = 0;

static void check_close(const char* label, float actual, float expected) {
    bool ok = fabsf(actual - expected) < 0.001f;
    if (!ok) failures++;
    wprintf(L"%hs: actual=%.3f expected=%.3f %ls\n", label, actual, expected, ok ? L"PASS" : L"FAIL");
}

int main() {
    HMODULE h = LoadLibraryW(L"d3d11.dll");
    if (!h) { wprintf(L"LoadLibrary d3d11.dll failed: %lu\n", GetLastError()); return 1; }
    wchar_t path[MAX_PATH] = {};
    GetModuleFileNameW(h, path, MAX_PATH);
    wprintf(L"Loaded: %ls\n", path);

    auto create = (PFN_D3D11CreateDevice)GetProcAddress(h, "D3D11CreateDevice");
    if (!create) { wprintf(L"D3D11CreateDevice export missing\n"); return 2; }

    ID3D11Device* device = nullptr;
    ID3D11DeviceContext* context = nullptr;
    D3D_FEATURE_LEVEL level = D3D_FEATURE_LEVEL_11_0;
    HRESULT hr = create(nullptr, D3D_DRIVER_TYPE_WARP, nullptr, 0, nullptr, 0,
                        D3D11_SDK_VERSION, &device, &level, &context);
    wprintf(L"WARP create: 0x%08lX level=0x%X\n", (unsigned long)hr, (unsigned)level);
    if (FAILED(hr) || !device) return 3;

    D3D11_SAMPLER_DESC sd = {};
    sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR;
    sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_WRAP;
    sd.MipLODBias = 0.0f;
    sd.MaxAnisotropy = 1;
    sd.ComparisonFunc = D3D11_COMPARISON_NEVER;
    sd.MinLOD = 0.0f;
    sd.MaxLOD = D3D11_FLOAT32_MAX;

    ID3D11SamplerState* sampler = nullptr;
    hr = device->CreateSamplerState(&sd, &sampler);
    if (FAILED(hr) || !sampler) { wprintf(L"sampler mip create fail 0x%08lX\n", (unsigned long)hr); return 4; }
    D3D11_SAMPLER_DESC out = {};
    sampler->GetDesc(&out);
    check_close("mip sampler bias", out.MipLODBias, 3.0f);
    sampler->Release();

    sd.MipLODBias = 1.25f;
    sampler = nullptr;
    hr = device->CreateSamplerState(&sd, &sampler);
    if (FAILED(hr) || !sampler) { wprintf(L"sampler add create fail 0x%08lX\n", (unsigned long)hr); return 4; }
    sampler->GetDesc(&out);
    check_close("add mode old+3", out.MipLODBias, 4.25f);
    sampler->Release();

    sd.MinLOD = 1.0f; sd.MaxLOD = 1.0f; sd.MipLODBias = 0.0f;
    sampler = nullptr;
    device->CreateSamplerState(&sd, &sampler);
    sampler->GetDesc(&out);
    check_close("no-mip skipped", out.MipLODBias, 0.0f);
    sampler->Release();

    sd.MinLOD = 0.0f; sd.MaxLOD = D3D11_FLOAT32_MAX; sd.ComparisonFunc = D3D11_COMPARISON_LESS_EQUAL;
    sampler = nullptr;
    device->CreateSamplerState(&sd, &sampler);
    sampler->GetDesc(&out);
    check_close("comparison skipped", out.MipLODBias, 0.0f);
    sampler->Release();

    context->Release();
    device->Release();
    wprintf(L"Probe %ls\n", failures == 0 ? L"PASSED" : L"FAILED");
    return failures == 0 ? 0 : 5;
}
