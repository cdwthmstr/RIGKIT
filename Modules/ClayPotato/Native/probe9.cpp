// RIGKIT Clay Potato Lab - local runtime probe for the d3d9.dll proxy.
// Build and run this from the same folder as the compiled x64 d3d9.dll and
// claypotato.ini to verify vtable hooking, bias application, reset, and
// state block enforcement.
//
// Build (Zig 0.17.x example):
//   python -m ziglang c++ -target x86_64-windows-gnu -O2 -o probe9.exe probe9.cpp -luser32 -lkernel32

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <d3d9.h>
#include <d3d9types.h>
#include <cstdio>
#include <cmath>
#include <cstring>

typedef IDirect3D9* (WINAPI* PFN_Direct3DCreate9)(UINT);

static int failures = 0;

static void check_close(const char* label, float actual, float expected) {
    bool ok = fabsf(actual - expected) < 0.001f;
    if (!ok) failures++;
    wprintf(L"%hs: actual=%.3f expected=%.3f %ls\n", label, actual, expected, ok ? L"PASS" : L"FAIL");
    fflush(stdout);
}

static DWORD bits_of(float value) {
    DWORD d = 0;
    memcpy(&d, &value, sizeof(d));
    return d;
}

static float float_of(DWORD value) {
    float f = 0.0f;
    memcpy(&f, &value, sizeof(f));
    return f;
}

static float get_bias(IDirect3DDevice9* device, DWORD stage) {
    DWORD value = 0;
    HRESULT hr = device->GetSamplerState(stage, D3DSAMP_MIPMAPLODBIAS, &value);
    if (FAILED(hr)) return -999.0f;
    return float_of(value);
}

int main() {
    setvbuf(stdout, nullptr, _IONBF, 0);
    HMODULE h = LoadLibraryW(L"d3d9.dll");
    if (!h) { wprintf(L"LoadLibrary d3d9.dll failed: %lu\n", GetLastError()); return 1; }
    wchar_t path[MAX_PATH] = {};
    GetModuleFileNameW(h, path, MAX_PATH);
    wprintf(L"Loaded: %ls\n", path);

    auto create = (PFN_Direct3DCreate9)GetProcAddress(h, "Direct3DCreate9");
    if (!create) { wprintf(L"Direct3DCreate9 export missing\n"); return 2; }

    HWND hwnd = CreateWindowExW(0, L"STATIC", L"RigKitD3D9Probe", WS_OVERLAPPEDWINDOW,
                                0, 0, 64, 64, nullptr, nullptr, nullptr, nullptr);
    if (!hwnd) { wprintf(L"CreateWindowExW failed: %lu\n", GetLastError()); return 3; }

    IDirect3D9* d3d = create(D3D_SDK_VERSION);
    if (!d3d) { wprintf(L"Direct3DCreate9 returned null\n"); DestroyWindow(hwnd); return 4; }

    D3DPRESENT_PARAMETERS pp = {};
    pp.Windowed = TRUE;
    pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
    pp.BackBufferFormat = D3DFMT_UNKNOWN;
    pp.BackBufferCount = 1;
    pp.hDeviceWindow = hwnd;
    pp.PresentationInterval = D3DPRESENT_INTERVAL_IMMEDIATE;

    IDirect3DDevice9* device = nullptr;
    HRESULT hr = d3d->CreateDevice(D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, hwnd,
                                   D3DCREATE_SOFTWARE_VERTEXPROCESSING | D3DCREATE_FPU_PRESERVE,
                                   &pp, &device);
    wprintf(L"Device create: 0x%08lX\n", (unsigned long)hr);
    if (FAILED(hr) || !device) {
        d3d->Release();
        DestroyWindow(hwnd);
        return 5;
    }

    check_close("initial enforced bias", get_bias(device, 0), 3.0f);

    device->SetSamplerState(0, D3DSAMP_MIPMAPLODBIAS, bits_of(1.25f));
    check_close("add mode old+3", get_bias(device, 0), 4.25f);

    device->SetSamplerState(0, D3DSAMP_ADDRESSU, D3DTADDRESS_CLAMP);
    DWORD address = 0;
    device->GetSamplerState(0, D3DSAMP_ADDRESSU, &address);
    int addrOk = (address == D3DTADDRESS_CLAMP) ? 1 : 0;
    if (!addrOk) failures++;
    wprintf(L"non-bias sampler state untouched: %ls\n", addrOk ? L"PASS" : L"FAIL");

    IDirect3DStateBlock9* stateBlock = nullptr;
    hr = device->CreateStateBlock(D3DSBT_ALL, &stateBlock);
    if (SUCCEEDED(hr) && stateBlock) {
        device->SetSamplerState(0, D3DSAMP_MIPMAPLODBIAS, bits_of(5.0f));
        check_close("bias before state apply", get_bias(device, 0), 8.0f);
        hr = stateBlock->Apply();
        if (FAILED(hr)) { failures++; wprintf(L"StateBlock apply failed: 0x%08lX\n", (unsigned long)hr); }
        check_close("state block re-enforces bias", get_bias(device, 0), 3.0f);
        stateBlock->Release();
    } else {
        failures++;
        wprintf(L"CreateStateBlock failed: 0x%08lX\n", (unsigned long)hr);
    }

    hr = device->Reset(&pp);
    if (SUCCEEDED(hr)) {
        check_close("reset re-enforces bias", get_bias(device, 0), 3.0f);
    } else {
        failures++;
        wprintf(L"Reset failed: 0x%08lX\n", (unsigned long)hr);
    }

    device->Release();
    d3d->Release();
    DestroyWindow(hwnd);
    wprintf(L"Probe9 %ls\n", failures == 0 ? L"PASSED" : L"FAILED");
    return failures == 0 ? 0 : 6;
}

