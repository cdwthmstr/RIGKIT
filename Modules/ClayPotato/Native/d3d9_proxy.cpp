// RIGKIT Clay Potato Lab - experimental local d3d9.dll sampler-bias proxy.
//
// This is NOT official DXVK. It is a small educational proxy for Direct3D 9
// (x64) that forwards to the real Windows System32\d3d9.dll, patches the
// IDirect3D9 CreateDevice vtable entry and the created IDirect3DDevice9
// vtable entries for Reset / state blocks / SetSamplerState, and applies
// D3DSAMP_MIPMAPLODBIAS from a sibling claypotato.ini file.
//
// Safety notes:
//   * Only works for x64 processes importing or dynamically loading d3d9.dll.
//   * Never touches system folders. It is meant to be copied only into a
//     game's own folder and restored through the RIGKIT manifest.
//   * Local proxy DLLs may conflict with overlays or anti-cheat policies.
//   * Experimental and educational only. Use at your own risk.
//
// Build (Zig 0.17.x example):
//   python -m ziglang c++ -target x86_64-windows-gnu -O2 -shared \
//     -o x64\d3d9.dll d3d9_proxy.cpp -lkernel32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d9.h>
#include <d3d9types.h>
#include <cstdio>
#include <cstdarg>
#include <cwchar>

typedef IDirect3D9* (WINAPI* PFN_Direct3DCreate9)(UINT);
typedef HRESULT (WINAPI* PFN_Direct3DCreate9Ex)(UINT, IDirect3D9Ex**);
typedef IDirect3D9* (WINAPI* PFN_Direct3DCreate9On12)(UINT, void*, UINT);
typedef HRESULT (WINAPI* PFN_Direct3DCreate9On12Ex)(UINT, void*, UINT, IDirect3D9Ex**);
typedef int (WINAPI* PFN_D3DPERF_BeginEvent)(D3DCOLOR, const WCHAR*);
typedef int (WINAPI* PFN_D3DPERF_EndEvent)(void);
typedef DWORD (WINAPI* PFN_D3DPERF_GetStatus)(void);
typedef WINBOOL (WINAPI* PFN_D3DPERF_QueryRepeatFrame)(void);
typedef void (WINAPI* PFN_D3DPERF_SetMarker)(D3DCOLOR, const WCHAR*);
typedef void (WINAPI* PFN_D3DPERF_SetOptions)(DWORD);
typedef void (WINAPI* PFN_D3DPERF_SetRegion)(D3DCOLOR, const WCHAR*);
typedef void (WINAPI* PFN_DebugSetLevel)(DWORD);
typedef void (WINAPI* PFN_DebugSetMute)(DWORD);
typedef void (WINAPI* PFN_Direct3D9EnableMaximizedWindowedModeShim)(BOOL);
typedef void* (WINAPI* PFN_Direct3DShaderValidatorCreate9)(void);
typedef void (WINAPI* PFN_PSGPError)(void*);
typedef void (WINAPI* PFN_PSGPSampleTexture)(void*, void*);

typedef HRESULT (STDMETHODCALLTYPE* PFN_CreateDevice9)(
    IDirect3D9*, UINT, D3DDEVTYPE, HWND, DWORD, D3DPRESENT_PARAMETERS*, IDirect3DDevice9**);
typedef HRESULT (STDMETHODCALLTYPE* PFN_CreateDevice9Ex)(
    IDirect3D9Ex*, UINT, D3DDEVTYPE, HWND, DWORD, D3DPRESENT_PARAMETERS*, D3DDISPLAYMODEEX*, IDirect3DDevice9Ex**);
typedef HRESULT (STDMETHODCALLTYPE* PFN_Reset9)(IDirect3DDevice9*, D3DPRESENT_PARAMETERS*);
typedef HRESULT (STDMETHODCALLTYPE* PFN_CreateStateBlock9)(IDirect3DDevice9*, D3DSTATEBLOCKTYPE, IDirect3DStateBlock9**);
typedef HRESULT (STDMETHODCALLTYPE* PFN_EndStateBlock9)(IDirect3DDevice9*, IDirect3DStateBlock9**);
typedef HRESULT (STDMETHODCALLTYPE* PFN_SetSamplerState9)(IDirect3DDevice9*, DWORD, D3DSAMPLERSTATETYPE, DWORD);
typedef HRESULT (STDMETHODCALLTYPE* PFN_GetSamplerState9)(IDirect3DDevice9*, DWORD, D3DSAMPLERSTATETYPE, DWORD*);
typedef HRESULT (STDMETHODCALLTYPE* PFN_ApplyStateBlock9)(IDirect3DStateBlock9*);
typedef HRESULT (STDMETHODCALLTYPE* PFN_GetDeviceStateBlock9)(IDirect3DStateBlock9*, IDirect3DDevice9**);

struct ClayConfig {
    float bias;
    int replaceMode;
    int log;
};

static HMODULE g_selfModule = nullptr;
static HMODULE g_realD3D9 = nullptr;
static INIT_ONCE g_configOnce = INIT_ONCE_STATIC_INIT;
static INIT_ONCE g_realOnce = INIT_ONCE_STATIC_INIT;
static ClayConfig g_cfg = { 0.0f, 0, 0 };
static LONG g_logEvents = 0;

static PFN_Direct3DCreate9 g_realDirect3DCreate9 = nullptr;
static PFN_Direct3DCreate9Ex g_realDirect3DCreate9Ex = nullptr;
static PFN_Direct3DCreate9On12 g_realDirect3DCreate9On12 = nullptr;
static PFN_Direct3DCreate9On12Ex g_realDirect3DCreate9On12Ex = nullptr;
static PFN_D3DPERF_BeginEvent g_realD3DPERF_BeginEvent = nullptr;
static PFN_D3DPERF_EndEvent g_realD3DPERF_EndEvent = nullptr;
static PFN_D3DPERF_GetStatus g_realD3DPERF_GetStatus = nullptr;
static PFN_D3DPERF_QueryRepeatFrame g_realD3DPERF_QueryRepeatFrame = nullptr;
static PFN_D3DPERF_SetMarker g_realD3DPERF_SetMarker = nullptr;
static PFN_D3DPERF_SetOptions g_realD3DPERF_SetOptions = nullptr;
static PFN_D3DPERF_SetRegion g_realD3DPERF_SetRegion = nullptr;
static PFN_DebugSetLevel g_realDebugSetLevel = nullptr;
static PFN_DebugSetMute g_realDebugSetMute = nullptr;
static PFN_Direct3D9EnableMaximizedWindowedModeShim g_realEnableMaximizedWindowedModeShim = nullptr;
static PFN_Direct3DShaderValidatorCreate9 g_realDirect3DShaderValidatorCreate9 = nullptr;
static PFN_PSGPError g_realPSGPError = nullptr;
static PFN_PSGPSampleTexture g_realPSGPSampleTexture = nullptr;

static PFN_CreateDevice9 g_origCreateDevice = nullptr;
static PFN_CreateDevice9Ex g_origCreateDeviceEx = nullptr;
static PFN_Reset9 g_origReset = nullptr;
static PFN_CreateStateBlock9 g_origCreateStateBlock = nullptr;
static PFN_EndStateBlock9 g_origEndStateBlock = nullptr;
static PFN_SetSamplerState9 g_origSetSamplerState = nullptr;
static PFN_GetSamplerState9 g_origGetSamplerState = nullptr;
static PFN_ApplyStateBlock9 g_origApplyStateBlock = nullptr;
static PFN_GetDeviceStateBlock9 g_origGetDeviceStateBlock = nullptr;

static HRESULT STDMETHODCALLTYPE hkCreateDevice(
    IDirect3D9*, UINT, D3DDEVTYPE, HWND, DWORD, D3DPRESENT_PARAMETERS*, IDirect3DDevice9**);
static HRESULT STDMETHODCALLTYPE hkCreateDeviceEx(
    IDirect3D9Ex*, UINT, D3DDEVTYPE, HWND, DWORD, D3DPRESENT_PARAMETERS*, D3DDISPLAYMODEEX*, IDirect3DDevice9Ex**);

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

static float DwordToFloat(DWORD value) {
    float f = 0.0f;
    memcpy(&f, &value, sizeof(f));
    return f;
}

static DWORD FloatToDword(float value) {
    DWORD d = 0;
    memcpy(&d, &value, sizeof(d));
    return d;
}

static float ClampBias(float value) {
    if (value > 15.99f) return 15.99f;
    if (value < -16.0f) return -16.0f;
    return value;
}

static bool PatchPointer(void** slot, void* replacement) {
    if (!slot || *slot == replacement) return false;
    DWORD oldProtect = 0;
    if (!VirtualProtect(slot, sizeof(void*), PAGE_READWRITE, &oldProtect)) return false;
    *slot = replacement;
    DWORD ignored = 0;
    VirtualProtect(slot, sizeof(void*), oldProtect, &ignored);
    return true;
}

static void EnforceBias(IDirect3DDevice9* device) {
    if (!device || !g_origSetSamplerState || !g_origGetSamplerState) return;
    const float target = ClampBias(g_cfg.bias);
    const DWORD dwordTarget = FloatToDword(target);
    const DWORD stages[16] = {
        0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
    };
    for (int i = 0; i < 16; i++) {
        DWORD currentBits = 0;
        HRESULT hr = g_origGetSamplerState(device, stages[i], D3DSAMP_MIPMAPLODBIAS, &currentBits);
        if (FAILED(hr)) continue;
        g_origSetSamplerState(device, stages[i], D3DSAMP_MIPMAPLODBIAS, dwordTarget);
    }
}

static HRESULT STDMETHODCALLTYPE hkSetSamplerState(
    IDirect3DDevice9* This,
    DWORD Sampler,
    D3DSAMPLERSTATETYPE Type,
    DWORD Value) {
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (!g_origSetSamplerState) return D3DERR_INVALIDCALL;
    if (Type == D3DSAMP_MIPMAPLODBIAS && g_cfg.bias != 0.0f) {
        float oldBias = DwordToFloat(Value);
        float newBias = g_cfg.replaceMode ? g_cfg.bias : (oldBias + g_cfg.bias);
        newBias = ClampBias(newBias);
        if (InterlockedIncrement(&g_logEvents) <= 32) {
            LogLine("SetSamplerState: stage=%lu old=%.3f new=%.3f bias=%.3f mode=%s\n",
                    (unsigned long)Sampler, oldBias, newBias, g_cfg.bias,
                    g_cfg.replaceMode ? "replace" : "add");
        }
        return g_origSetSamplerState(This, Sampler, Type, FloatToDword(newBias));
    }
    return g_origSetSamplerState(This, Sampler, Type, Value);
}

static HRESULT STDMETHODCALLTYPE hkReset(IDirect3DDevice9* This, D3DPRESENT_PARAMETERS* pPresentationParameters) {
    if (!g_origReset) return D3DERR_INVALIDCALL;
    HRESULT hr = g_origReset(This, pPresentationParameters);
    if (SUCCEEDED(hr)) EnforceBias(This);
    return hr;
}

static void PatchStateBlock9(IDirect3DStateBlock9* stateBlock);

static HRESULT STDMETHODCALLTYPE hkCreateStateBlock(
    IDirect3DDevice9* This,
    D3DSTATEBLOCKTYPE Type,
    IDirect3DStateBlock9** ppSB) {
    if (!g_origCreateStateBlock) return D3DERR_INVALIDCALL;
    HRESULT hr = g_origCreateStateBlock(This, Type, ppSB);
    if (SUCCEEDED(hr) && ppSB && *ppSB) PatchStateBlock9(*ppSB);
    return hr;
}

static HRESULT STDMETHODCALLTYPE hkEndStateBlock(IDirect3DDevice9* This, IDirect3DStateBlock9** ppSB) {
    if (!g_origEndStateBlock) return D3DERR_INVALIDCALL;
    HRESULT hr = g_origEndStateBlock(This, ppSB);
    if (SUCCEEDED(hr) && ppSB && *ppSB) PatchStateBlock9(*ppSB);
    return hr;
}

static HRESULT STDMETHODCALLTYPE hkApplyStateBlock(IDirect3DStateBlock9* This) {
    if (!g_origApplyStateBlock) return D3DERR_INVALIDCALL;
    HRESULT hr = g_origApplyStateBlock(This);
    if (SUCCEEDED(hr) && g_origGetDeviceStateBlock) {
        IDirect3DDevice9* device = nullptr;
        if (SUCCEEDED(g_origGetDeviceStateBlock(This, &device)) && device) {
            EnforceBias(device);
        }
    }
    return hr;
}

static void PatchStateBlock9(IDirect3DStateBlock9* stateBlock) {
    if (!stateBlock) return;
    void** vtable = *reinterpret_cast<void***>(stateBlock);
    if (!vtable) return;
    if (!g_origGetDeviceStateBlock) {
        g_origGetDeviceStateBlock = reinterpret_cast<PFN_GetDeviceStateBlock9>(vtable[3]);
    }
    if (vtable[5] == reinterpret_cast<void*>(&hkApplyStateBlock)) return;
    if (!g_origApplyStateBlock) {
        g_origApplyStateBlock = reinterpret_cast<PFN_ApplyStateBlock9>(vtable[5]);
    }
    if (PatchPointer(&vtable[5], reinterpret_cast<void*>(&hkApplyStateBlock))) {
        LogLine("Patched IDirect3DStateBlock9 vtable[5]\n");
    }
}

static void PatchDevice9(IDirect3DDevice9* device) {
    if (!device) return;
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (g_cfg.bias == 0.0f) {
        LogLine("Passthrough: bias is 0.0, IDirect3DDevice9 vtable not patched\n");
        return;
    }
    void** vtable = *reinterpret_cast<void***>(device);
    if (!vtable) return;

    bool firstSetSamplerPatch = false;
    if (!g_origGetSamplerState) {
        g_origGetSamplerState = reinterpret_cast<PFN_GetSamplerState9>(vtable[68]);
    }
    if (vtable[69] != reinterpret_cast<void*>(&hkSetSamplerState)) {
        if (!g_origSetSamplerState) {
            g_origSetSamplerState = reinterpret_cast<PFN_SetSamplerState9>(vtable[69]);
            firstSetSamplerPatch = true;
        }
        PatchPointer(&vtable[69], reinterpret_cast<void*>(&hkSetSamplerState));
    }
    if (!g_origReset) g_origReset = reinterpret_cast<PFN_Reset9>(vtable[16]);
    if (vtable[16] != reinterpret_cast<void*>(&hkReset)) {
        PatchPointer(&vtable[16], reinterpret_cast<void*>(&hkReset));
    }
    if (!g_origCreateStateBlock) g_origCreateStateBlock = reinterpret_cast<PFN_CreateStateBlock9>(vtable[59]);
    if (vtable[59] != reinterpret_cast<void*>(&hkCreateStateBlock)) {
        PatchPointer(&vtable[59], reinterpret_cast<void*>(&hkCreateStateBlock));
    }
    if (!g_origEndStateBlock) g_origEndStateBlock = reinterpret_cast<PFN_EndStateBlock9>(vtable[61]);
    if (vtable[61] != reinterpret_cast<void*>(&hkEndStateBlock)) {
        PatchPointer(&vtable[61], reinterpret_cast<void*>(&hkEndStateBlock));
    }

    if (firstSetSamplerPatch) {
        LogLine("Patched IDirect3DDevice9 vtable[69] SetSamplerState and state hooks; bias=%.3f mode=%s\n",
                g_cfg.bias, g_cfg.replaceMode ? "replace" : "add");
    }
    EnforceBias(device);
}

static void PatchDirect3D9(IDirect3D9* d3d9, bool isEx) {
    if (!d3d9) return;
    void** vtable = *reinterpret_cast<void***>(d3d9);
    if (!vtable) return;

    if (vtable[16] != reinterpret_cast<void*>(&hkCreateDevice)) {
        if (!g_origCreateDevice) {
            g_origCreateDevice = reinterpret_cast<PFN_CreateDevice9>(vtable[16]);
        }
        if (PatchPointer(&vtable[16], reinterpret_cast<void*>(&hkCreateDevice))) {
            LogLine("Patched IDirect3D9 vtable[16] CreateDevice\n");
        }
    }
    if (isEx && vtable[20] != reinterpret_cast<void*>(&hkCreateDeviceEx)) {
        if (!g_origCreateDeviceEx) {
            g_origCreateDeviceEx = reinterpret_cast<PFN_CreateDevice9Ex>(vtable[20]);
        }
        if (PatchPointer(&vtable[20], reinterpret_cast<void*>(&hkCreateDeviceEx))) {
            LogLine("Patched IDirect3D9Ex vtable[20] CreateDeviceEx\n");
        }
    }
}

static HRESULT STDMETHODCALLTYPE hkCreateDevice(
    IDirect3D9* This,
    UINT Adapter,
    D3DDEVTYPE DeviceType,
    HWND hFocusWindow,
    DWORD BehaviorFlags,
    D3DPRESENT_PARAMETERS* pPresentationParameters,
    IDirect3DDevice9** ppReturnedDeviceInterface) {
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (!g_origCreateDevice) return E_FAIL;
    HRESULT hr = g_origCreateDevice(
        This, Adapter, DeviceType, hFocusWindow, BehaviorFlags,
        pPresentationParameters, ppReturnedDeviceInterface);
    if (SUCCEEDED(hr) && ppReturnedDeviceInterface && *ppReturnedDeviceInterface) {
        PatchDevice9(*ppReturnedDeviceInterface);
    }
    return hr;
}

static HRESULT STDMETHODCALLTYPE hkCreateDeviceEx(
    IDirect3D9Ex* This,
    UINT Adapter,
    D3DDEVTYPE DeviceType,
    HWND hFocusWindow,
    DWORD BehaviorFlags,
    D3DPRESENT_PARAMETERS* pPresentationParameters,
    D3DDISPLAYMODEEX* pFullscreenDisplayMode,
    IDirect3DDevice9Ex** ppReturnedDeviceInterface) {
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (!g_origCreateDeviceEx) return E_FAIL;
    HRESULT hr = g_origCreateDeviceEx(
        This, Adapter, DeviceType, hFocusWindow, BehaviorFlags,
        pPresentationParameters, pFullscreenDisplayMode, ppReturnedDeviceInterface);
    if (SUCCEEDED(hr) && ppReturnedDeviceInterface && *ppReturnedDeviceInterface) {
        PatchDevice9(static_cast<IDirect3DDevice9*>(*ppReturnedDeviceInterface));
    }
    return hr;
}

static BOOL CALLBACK InitRealD3D9(PINIT_ONCE, PVOID, PVOID*) {
    wchar_t systemDir[MAX_PATH] = {};
    UINT len = GetSystemDirectoryW(systemDir, MAX_PATH);
    if (len == 0 || len >= MAX_PATH) return FALSE;

    wchar_t path[MAX_PATH] = {};
    if (wcslen(systemDir) + wcslen(L"\\d3d9.dll") + 1 > MAX_PATH) return FALSE;
    wcscpy(path, systemDir);
    wcscat(path, L"\\d3d9.dll");

    g_realD3D9 = LoadLibraryW(path);
    if (!g_realD3D9) return FALSE;

    g_realDirect3DCreate9 = reinterpret_cast<PFN_Direct3DCreate9>(
        GetProcAddress(g_realD3D9, "Direct3DCreate9"));
    g_realDirect3DCreate9Ex = reinterpret_cast<PFN_Direct3DCreate9Ex>(
        GetProcAddress(g_realD3D9, "Direct3DCreate9Ex"));
    g_realDirect3DCreate9On12 = reinterpret_cast<PFN_Direct3DCreate9On12>(
        GetProcAddress(g_realD3D9, "Direct3DCreate9On12"));
    g_realDirect3DCreate9On12Ex = reinterpret_cast<PFN_Direct3DCreate9On12Ex>(
        GetProcAddress(g_realD3D9, "Direct3DCreate9On12Ex"));
    g_realD3DPERF_BeginEvent = reinterpret_cast<PFN_D3DPERF_BeginEvent>(
        GetProcAddress(g_realD3D9, "D3DPERF_BeginEvent"));
    g_realD3DPERF_EndEvent = reinterpret_cast<PFN_D3DPERF_EndEvent>(
        GetProcAddress(g_realD3D9, "D3DPERF_EndEvent"));
    g_realD3DPERF_GetStatus = reinterpret_cast<PFN_D3DPERF_GetStatus>(
        GetProcAddress(g_realD3D9, "D3DPERF_GetStatus"));
    g_realD3DPERF_QueryRepeatFrame = reinterpret_cast<PFN_D3DPERF_QueryRepeatFrame>(
        GetProcAddress(g_realD3D9, "D3DPERF_QueryRepeatFrame"));
    g_realD3DPERF_SetMarker = reinterpret_cast<PFN_D3DPERF_SetMarker>(
        GetProcAddress(g_realD3D9, "D3DPERF_SetMarker"));
    g_realD3DPERF_SetOptions = reinterpret_cast<PFN_D3DPERF_SetOptions>(
        GetProcAddress(g_realD3D9, "D3DPERF_SetOptions"));
    g_realD3DPERF_SetRegion = reinterpret_cast<PFN_D3DPERF_SetRegion>(
        GetProcAddress(g_realD3D9, "D3DPERF_SetRegion"));
    g_realDebugSetLevel = reinterpret_cast<PFN_DebugSetLevel>(
        GetProcAddress(g_realD3D9, "DebugSetLevel"));
    g_realDebugSetMute = reinterpret_cast<PFN_DebugSetMute>(
        GetProcAddress(g_realD3D9, "DebugSetMute"));
    g_realEnableMaximizedWindowedModeShim = reinterpret_cast<PFN_Direct3D9EnableMaximizedWindowedModeShim>(
        GetProcAddress(g_realD3D9, "Direct3D9EnableMaximizedWindowedModeShim"));
    g_realDirect3DShaderValidatorCreate9 = reinterpret_cast<PFN_Direct3DShaderValidatorCreate9>(
        GetProcAddress(g_realD3D9, "Direct3DShaderValidatorCreate9"));
    g_realPSGPError = reinterpret_cast<PFN_PSGPError>(
        GetProcAddress(g_realD3D9, "PSGPError"));
    g_realPSGPSampleTexture = reinterpret_cast<PFN_PSGPSampleTexture>(
        GetProcAddress(g_realD3D9, "PSGPSampleTexture"));
    return (g_realDirect3DCreate9 != nullptr);
}

extern "C" __declspec(dllexport) IDirect3D9* WINAPI Direct3DCreate9(UINT SDKVersion) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (!g_realDirect3DCreate9) return nullptr;
    IDirect3D9* d3d9 = g_realDirect3DCreate9(SDKVersion);
    if (d3d9 && g_cfg.bias != 0.0f) PatchDirect3D9(d3d9, false);
    return d3d9;
}

extern "C" __declspec(dllexport) HRESULT WINAPI Direct3DCreate9Ex(UINT SDKVersion, IDirect3D9Ex** ppD3D9Ex) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (!g_realDirect3DCreate9Ex) return E_FAIL;
    HRESULT hr = g_realDirect3DCreate9Ex(SDKVersion, ppD3D9Ex);
    if (SUCCEEDED(hr) && ppD3D9Ex && *ppD3D9Ex && g_cfg.bias != 0.0f) {
        PatchDirect3D9(static_cast<IDirect3D9*>(*ppD3D9Ex), true);
    }
    return hr;
}

extern "C" __declspec(dllexport) IDirect3D9* WINAPI Direct3DCreate9On12(
    UINT SDKVersion, void* pOverrideList, UINT NumOverrideEntries) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (!g_realDirect3DCreate9On12) return nullptr;
    IDirect3D9* d3d9 = g_realDirect3DCreate9On12(SDKVersion, pOverrideList, NumOverrideEntries);
    if (d3d9 && g_cfg.bias != 0.0f) PatchDirect3D9(d3d9, false);
    return d3d9;
}

extern "C" __declspec(dllexport) HRESULT WINAPI Direct3DCreate9On12Ex(
    UINT SDKVersion, void* pOverrideList, UINT NumOverrideEntries, IDirect3D9Ex** ppD3D9Ex) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    InitOnceExecuteOnce(&g_configOnce, InitConfig, nullptr, nullptr);
    if (!g_realDirect3DCreate9On12Ex) return E_FAIL;
    HRESULT hr = g_realDirect3DCreate9On12Ex(SDKVersion, pOverrideList, NumOverrideEntries, ppD3D9Ex);
    if (SUCCEEDED(hr) && ppD3D9Ex && *ppD3D9Ex && g_cfg.bias != 0.0f) {
        PatchDirect3D9(static_cast<IDirect3D9*>(*ppD3D9Ex), true);
    }
    return hr;
}

extern "C" __declspec(dllexport) int WINAPI D3DPERF_BeginEvent(D3DCOLOR color, const WCHAR* name) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    return g_realD3DPERF_BeginEvent ? g_realD3DPERF_BeginEvent(color, name) : 0;
}

extern "C" __declspec(dllexport) int WINAPI D3DPERF_EndEvent(void) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    return g_realD3DPERF_EndEvent ? g_realD3DPERF_EndEvent() : 0;
}

extern "C" __declspec(dllexport) DWORD WINAPI D3DPERF_GetStatus(void) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    return g_realD3DPERF_GetStatus ? g_realD3DPERF_GetStatus() : 0;
}

extern "C" __declspec(dllexport) WINBOOL WINAPI D3DPERF_QueryRepeatFrame(void) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    return g_realD3DPERF_QueryRepeatFrame ? g_realD3DPERF_QueryRepeatFrame() : FALSE;
}

extern "C" __declspec(dllexport) void WINAPI D3DPERF_SetMarker(D3DCOLOR color, const WCHAR* name) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    if (g_realD3DPERF_SetMarker) g_realD3DPERF_SetMarker(color, name);
}

extern "C" __declspec(dllexport) void WINAPI D3DPERF_SetOptions(DWORD options) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    if (g_realD3DPERF_SetOptions) g_realD3DPERF_SetOptions(options);
}

extern "C" __declspec(dllexport) void WINAPI D3DPERF_SetRegion(D3DCOLOR color, const WCHAR* name) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    if (g_realD3DPERF_SetRegion) g_realD3DPERF_SetRegion(color, name);
}

extern "C" __declspec(dllexport) void WINAPI DebugSetLevel(DWORD level) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    if (g_realDebugSetLevel) g_realDebugSetLevel(level);
}

extern "C" __declspec(dllexport) void WINAPI DebugSetMute(DWORD mute) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    if (g_realDebugSetMute) g_realDebugSetMute(mute);
}

extern "C" __declspec(dllexport) void WINAPI Direct3D9EnableMaximizedWindowedModeShim(BOOL enable) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    if (g_realEnableMaximizedWindowedModeShim) g_realEnableMaximizedWindowedModeShim(enable);
}

extern "C" __declspec(dllexport) void* WINAPI Direct3DShaderValidatorCreate9(void) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    return g_realDirect3DShaderValidatorCreate9 ? g_realDirect3DShaderValidatorCreate9() : nullptr;
}

extern "C" __declspec(dllexport) void WINAPI PSGPError(void* arg) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    if (g_realPSGPError) g_realPSGPError(arg);
}

extern "C" __declspec(dllexport) void WINAPI PSGPSampleTexture(void* arg1, void* arg2) {
    InitOnceExecuteOnce(&g_realOnce, InitRealD3D9, nullptr, nullptr);
    if (g_realPSGPSampleTexture) g_realPSGPSampleTexture(arg1, arg2);
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_selfModule = instance;
        DisableThreadLibraryCalls(instance);
    }
    return TRUE;
}
