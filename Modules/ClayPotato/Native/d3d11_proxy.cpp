// RIGKIT Clay Potato Lab - experimental local d3d11.dll sampler-bias proxy.
//
// This is NOT official DXVK. It is a small educational proxy for Direct3D 11
// that forwards to the real Windows System32\d3d11.dll, patches the
// ID3D11Device vtable CreateSamplerState entry (index 23), and applies
// MipLODBias from a sibling claypotato.ini file.
//
// Safety notes:
//   * Only works for x64 processes importing D3D11CreateDevice or
//     D3D11CreateDeviceAndSwapChain from d3d11.dll.
//   * Never touches system folders. It is meant to be copied only into a
//     game's own folder and restored through the RIGKIT manifest.
//   * Local proxy DLLs may conflict with overlays or anti-cheat policies.
//   * Experimental and educational only. Use at your own risk.
//
// Build (Zig 0.17.x example):
//   python -m ziglang c++ -target x86_64-windows-gnu -O2 -shared \
//     -o x64\d3d11.dll d3d11_proxy.cpp -lkernel32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d11.h>
#include <dxgi.h>
#include <cstdio>
#include <cstdarg>
#include <cwchar>

#ifndef D3D11_SDK_VERSION
#define D3D11_SDK_VERSION 7
#endif

typedef HRESULT (WINAPI* PFN_D3D11CreateDevice)(
    IDXGIAdapter*, D3D_DRIVER_TYPE, HMODULE, UINT,
    const D3D_FEATURE_LEVEL*, UINT, UINT,
    ID3D11Device**, D3D_FEATURE_LEVEL*, ID3D11DeviceContext**);

typedef HRESULT (WINAPI* PFN_D3D11CreateDeviceAndSwapChain)(
    IDXGIAdapter*, D3D_DRIVER_TYPE, HMODULE, UINT,
    const D3D_FEATURE_LEVEL*, UINT, UINT,
    const DXGI_SWAP_CHAIN_DESC*, IDXGISwapChain**,
    ID3D11Device**, D3D_FEATURE_LEVEL*, ID3D11DeviceContext**);

typedef HRESULT (STDMETHODCALLTYPE* PFN_CreateSamplerState)(
    ID3D11Device*, const D3D11_SAMPLER_DESC*, ID3D11SamplerState**);

struct ClayConfig {
    float bias;
    int replaceMode;
    int requireMips;
    int skipComparison;
    int log;
};

static HMODULE g_selfModule = nullptr;
static HMODULE g_realD3D11 = nullptr;
static PFN_D3D11CreateDevice g_realCreateDevice = nullptr;
static PFN_D3D11CreateDeviceAndSwapChain g_realCreateDeviceAndSwapChain = nullptr;
static PFN_CreateSamplerState g_origCreateSamplerState = nullptr;
static LONG g_vtablePatched = 0;
static INIT_ONCE g_configOnce = INIT_ONCE_STATIC_INIT;
static INIT_ONCE g_realOnce = INIT_ONCE_STATIC_INIT;
static ClayConfig g_cfg = { 0.0f, 0, 1, 1, 0 };

static void BuildSiblingPath(wchar_t* out, DWORD outChars, const wchar_t* fileName) {
    wchar_t modulePath[MAX_PATH] = {};
    DWORD len = GetModuleFileNameW(g_selfModule, modulePath, MAX_PATH);
    if (len == 0 || len >= MAX_PATH) {
        if (outChars > 0) out[0] = L'\0';
        return;
    }
    wchar_t* slash = wcsrchr(modulePath, L'\\');
    if (slash) {
        slash[1] = L'\0';
    } else {
        modulePath[0] = L'\0';
    }
    if (wcslen(modulePath) + wcslen(fileName) + 1 > outChars) {
        if (outChars > 0) out[0] = L'\0';
        return;
    }
    wcscpy(out, modulePath);
    wcscat(out, fileName);
}

static bool EqualsNoCase(const wchar_t* a, const wchar_t* b) {
    return lstrcmpiW(a, b) == 0;
}

static BOOL CALLBACK InitConfig(PINIT_ONCE, PVOID, PVOID*) {
    wchar_t iniPath[MAX_PATH] = {};
    BuildSiblingPath(iniPath, MAX_PATH, L"claypotato.ini");
    wchar_t buf[64] = {};

    GetPrivateProfileStringW(L"ClayPotato", L"Bias", L"0.0", buf, 64, iniPath);
    g_cfg.bias = (float)_wtof(buf);

    GetPrivateProfileStringW(L"ClayPotato", L"Mode", L"Add", buf, 64, iniPath);
    g_cfg.replaceMode = EqualsNoCase(buf, L"Replace") ? 1 : 0;

    GetPrivateProfileStringW(L"ClayPotato", L"RequireMips", L"1", buf, 64, iniPath);
    g_cfg.requireMips = (_wtoi(buf) != 0) ? 1 : 0;

    GetPrivateProfileStringW(L"ClayPotato", L"SkipComparison", L"1", buf, 64, iniPath);
    g_cfg.skipComparison = (_wtoi(buf) != 0) ? 1 : 0;

    GetPrivateProfileStringW(L"ClayPotato", L"Log", L"0", buf, 64, iniPath);
    g_cfg.log = (_wtoi(buf) != 0) ? 1 : 0;

    if (g_cfg.bias > 15.99f) g_cfg.bias = 15.99f;
    if (g_cfg.bias < -16.0f) g_cfg.bias = -16.0f;
    return TRUE;
}

static void LogLine(const char* fmt, ...) {
    if (!g_cfg.log) return;
    wchar_t logPath[MAX_PATH] = {};
    BuildSiblingPath(logPath, MAX_PATH, L"claypotato.log");
    FILE* f = nullptr;
    if (_wfopen_s(&f, logPath, L"a") != 0 || !f) return;
    va_list args;
    va_start(args, fmt);
    vfprintf(f, fmt, args);
    va_end(args);
    fclose(f);
}

static HRESULT STDMETHODCALLTYPE hkCreateSamplerState(
    ID3D11Device* This,
    const D3D11_SAMPLER_DESC* pSamplerDesc,
    ID3D11SamplerState** ppSamplerState) {
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (!g_origCreateSamplerState) return E_FAIL;
    if (!pSamplerDesc || g_cfg.bias == 0.0f) {
        return g_origCreateSamplerState(This, pSamplerDesc, ppSamplerState);
    }

    D3D11_SAMPLER_DESC desc = *pSamplerDesc;
    bool hasMips = (desc.MinLOD != desc.MaxLOD);
    bool isComparison = (desc.ComparisonFunc != D3D11_COMPARISON_NEVER);
    if ((g_cfg.requireMips && !hasMips) || (g_cfg.skipComparison && isComparison)) {
        return g_origCreateSamplerState(This, pSamplerDesc, ppSamplerState);
    }

    float oldBias = desc.MipLODBias;
    float newBias = g_cfg.replaceMode ? g_cfg.bias : (oldBias + g_cfg.bias);
    if (newBias > 15.99f) newBias = 15.99f;
    if (newBias < -16.0f) newBias = -16.0f;
    desc.MipLODBias = newBias;

    LogLine("CreateSamplerState: old=%.3f new=%.3f bias=%.3f mode=%s mips=%d comparison=%d\n",
            oldBias, newBias, g_cfg.bias, g_cfg.replaceMode ? "replace" : "add",
            hasMips ? 1 : 0, isComparison ? 1 : 0);

    return g_origCreateSamplerState(This, &desc, ppSamplerState);
}

static void PatchDevice(ID3D11Device* device) {
    if (!device) return;
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (g_cfg.bias == 0.0f) {
        LogLine("Passthrough: bias is 0.0, vtable not patched\n");
        return;
    }
    if (InterlockedCompareExchange(&g_vtablePatched, 1, 0) != 0) return;

    void** vtable = *reinterpret_cast<void***>(device);
    if (!vtable) {
        InterlockedExchange(&g_vtablePatched, 0);
        return;
    }

    DWORD oldProtect = 0;
    if (!VirtualProtect(&vtable[23], sizeof(void*), PAGE_READWRITE, &oldProtect)) {
        InterlockedExchange(&g_vtablePatched, 0);
        return;
    }
    g_origCreateSamplerState = reinterpret_cast<PFN_CreateSamplerState>(vtable[23]);
    vtable[23] = reinterpret_cast<void*>(&hkCreateSamplerState);
    DWORD ignored = 0;
    VirtualProtect(&vtable[23], sizeof(void*), oldProtect, &ignored);

    LogLine("Patched ID3D11Device vtable[23]; bias=%.3f mode=%s\n",
            g_cfg.bias, g_cfg.replaceMode ? "replace" : "add");
}

static BOOL CALLBACK InitRealD3D11(PINIT_ONCE, PVOID, PVOID*) {
    wchar_t systemDir[MAX_PATH] = {};
    UINT len = GetSystemDirectoryW(systemDir, MAX_PATH);
    if (len == 0 || len >= MAX_PATH) return FALSE;

    wchar_t path[MAX_PATH] = {};
    if (wcslen(systemDir) + wcslen(L"\\d3d11.dll") + 1 > MAX_PATH) return FALSE;
    wcscpy(path, systemDir);
    wcscat(path, L"\\d3d11.dll");

    g_realD3D11 = LoadLibraryW(path);
    if (!g_realD3D11) return FALSE;

    g_realCreateDevice = reinterpret_cast<PFN_D3D11CreateDevice>(
        GetProcAddress(g_realD3D11, "D3D11CreateDevice"));
    g_realCreateDeviceAndSwapChain = reinterpret_cast<PFN_D3D11CreateDeviceAndSwapChain>(
        GetProcAddress(g_realD3D11, "D3D11CreateDeviceAndSwapChain"));
    return (g_realCreateDevice != nullptr);
}

extern "C" __declspec(dllexport) HRESULT WINAPI D3D11CreateDevice(
    IDXGIAdapter* pAdapter,
    D3D_DRIVER_TYPE DriverType,
    HMODULE Software,
    UINT Flags,
    const D3D_FEATURE_LEVEL* pFeatureLevels,
    UINT FeatureLevels,
    UINT SDKVersion,
    ID3D11Device** ppDevice,
    D3D_FEATURE_LEVEL* pFeatureLevel,
    ID3D11DeviceContext** ppImmediateContext) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D11, nullptr, nullptr);
    if (!g_realCreateDevice) return E_FAIL;

    HRESULT hr = g_realCreateDevice(
        pAdapter, DriverType, Software, Flags, pFeatureLevels,
        FeatureLevels, SDKVersion, ppDevice, pFeatureLevel, ppImmediateContext);
    if (SUCCEEDED(hr) && ppDevice && *ppDevice) {
        PatchDevice(*ppDevice);
    }
    return hr;
}

extern "C" __declspec(dllexport) HRESULT WINAPI D3D11CreateDeviceAndSwapChain(
    IDXGIAdapter* pAdapter,
    D3D_DRIVER_TYPE DriverType,
    HMODULE Software,
    UINT Flags,
    const D3D_FEATURE_LEVEL* pFeatureLevels,
    UINT FeatureLevels,
    UINT SDKVersion,
    const DXGI_SWAP_CHAIN_DESC* pSwapChainDesc,
    IDXGISwapChain** ppSwapChain,
    ID3D11Device** ppDevice,
    D3D_FEATURE_LEVEL* pFeatureLevel,
    ID3D11DeviceContext** ppImmediateContext) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D11, nullptr, nullptr);
    if (!g_realCreateDeviceAndSwapChain) return E_FAIL;

    HRESULT hr = g_realCreateDeviceAndSwapChain(
        pAdapter, DriverType, Software, Flags, pFeatureLevels,
        FeatureLevels, SDKVersion, pSwapChainDesc, ppSwapChain,
        ppDevice, pFeatureLevel, ppImmediateContext);
    if (SUCCEEDED(hr) && ppDevice && *ppDevice) {
        PatchDevice(*ppDevice);
    }
    return hr;
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_selfModule = instance;
        DisableThreadLibraryCalls(instance);
    }
    return TRUE;
}
