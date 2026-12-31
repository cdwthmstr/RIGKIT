# Modules/Dxvk/Dxvk.ps1 - experimental per-game DXVK wrapper installer
#
# Scope: Direct3D 9, Direct3D 10, and Direct3D 11 only. DX12 is detected and
# reported as unsupported. This module never downloads or uses VKD3D-Proton.
# Config: Config\Dxvk\dxvk-packages.json (official doitsujin/dxvk GitHub
# releases, pinned versions, SHA256 hashes, and Vulkan requirements).
# Cache:  Cache\Dxvk\<version>\ (only after explicit download consent).
# Log:    Logs\dxvk.log
# Manifest: Backups\Dxvk\<game>_<timestamp>.json
#
# Safety: every install is preview-first, requires typed DXVK confirmation,
# refuses existing-file conflicts by default, backs up replaced files, and only
# writes wrapper DLLs into the selected game's own folder. System32 and
# SysWOW64 are always blocked. No telemetry and no external dependencies.

if (-not $script:DxvkRoot) {
    $script:DxvkRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
}
if (-not (Test-Path variable:script:DxvkSelectedGame)) {
    $script:DxvkSelectedGame = $null
}
if (-not (Test-Path variable:script:DxvkLodBias)) {
    $script:DxvkLodBias = [decimal]0
}

# ==============================================================================
# Native read-only helpers (Vulkan probe and bounded PE scanner)
# ==============================================================================
if (-not ('RigKit.DxvkVulkanProbeResult' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace RigKit {
    public class DxvkVulkanDevice {
        public string Name = "";
        public uint VendorId;
        public uint DeviceId;
        public uint ApiVersion;
        public string ApiVersionText = "";
        public uint DriverVersion;
        public string[] Extensions = new string[0];
    }

    public class DxvkVulkanProbeResult {
        public bool Ok;
        public string Error = "";
        public uint LoaderVersion;
        public string LoaderVersionText = "";
        public DxvkVulkanDevice[] Devices = new DxvkVulkanDevice[0];
    }

    public static class DxvkVulkan {
        [StructLayout(LayoutKind.Sequential)]
        private struct VkApplicationInfo {
            public int sType;
            public IntPtr pNext;
            public IntPtr pApplicationName;
            public uint applicationVersion;
            public IntPtr pEngineName;
            public uint engineVersion;
            public uint apiVersion;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct VkInstanceCreateInfo {
            public int sType;
            public IntPtr pNext;
            public uint flags;
            public IntPtr pApplicationInfo;
            public uint enabledLayerCount;
            public IntPtr ppEnabledLayerNames;
            public uint enabledExtensionCount;
            public IntPtr ppEnabledExtensionNames;
        }

        [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.Cdecl)]
        private static extern int vkEnumerateInstanceVersion(out uint pApiVersion);

        [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.Cdecl)]
        private static extern int vkCreateInstance(IntPtr pCreateInfo, IntPtr pAllocator, out IntPtr pInstance);

        [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.Cdecl)]
        private static extern void vkDestroyInstance(IntPtr instance, IntPtr pAllocator);

        [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.Cdecl)]
        private static extern int vkEnumeratePhysicalDevices(IntPtr instance, ref uint pPhysicalDeviceCount, IntPtr pPhysicalDevices);

        [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.Cdecl)]
        private static extern void vkGetPhysicalDeviceProperties(IntPtr physicalDevice, IntPtr pProperties);

        [DllImport("vulkan-1.dll", CallingConvention = CallingConvention.Cdecl)]
        private static extern int vkEnumerateDeviceExtensionProperties(IntPtr physicalDevice, IntPtr pLayerName, ref uint pPropertyCount, IntPtr pProperties);

        private static string FormatVersion(uint version) {
            uint major = (version >> 22) & 0x7F;
            uint minor = (version >> 12) & 0x3FF;
            uint patch = version & 0xFFF;
            return major.ToString() + "." + minor.ToString() + "." + patch.ToString();
        }

        public static DxvkVulkanProbeResult ProbeVulkan() {
            DxvkVulkanProbeResult result = new DxvkVulkanProbeResult();
            IntPtr instance = IntPtr.Zero;
            IntPtr appPtr = IntPtr.Zero;
            IntPtr appNamePtr = IntPtr.Zero;
            IntPtr engineNamePtr = IntPtr.Zero;
            IntPtr createPtr = IntPtr.Zero;
            try {
                uint loader = 1u << 22;
                try {
                    uint reported = 0;
                    int lr = vkEnumerateInstanceVersion(out reported);
                    if (lr == 0 && reported != 0) loader = reported;
                } catch (EntryPointNotFoundException) {
                    loader = 1u << 22;
                }
                result.LoaderVersion = loader;
                result.LoaderVersionText = FormatVersion(loader);

                appNamePtr = Marshal.StringToHGlobalAnsi("RIGKIT DXVK Probe");
                engineNamePtr = Marshal.StringToHGlobalAnsi("RIGKIT");
                VkApplicationInfo app = new VkApplicationInfo();
                app.sType = 0;
                app.pNext = IntPtr.Zero;
                app.pApplicationName = appNamePtr;
                app.applicationVersion = 1;
                app.pEngineName = engineNamePtr;
                app.engineVersion = 1;
                app.apiVersion = 1u << 22;
                appPtr = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(VkApplicationInfo)));
                Marshal.StructureToPtr(app, appPtr, false);

                VkInstanceCreateInfo create = new VkInstanceCreateInfo();
                create.sType = 1;
                create.pNext = IntPtr.Zero;
                create.flags = 0;
                create.pApplicationInfo = appPtr;
                create.enabledLayerCount = 0;
                create.ppEnabledLayerNames = IntPtr.Zero;
                create.enabledExtensionCount = 0;
                create.ppEnabledExtensionNames = IntPtr.Zero;
                createPtr = Marshal.AllocHGlobal(Marshal.SizeOf(typeof(VkInstanceCreateInfo)));
                Marshal.StructureToPtr(create, createPtr, false);

                int r = vkCreateInstance(createPtr, IntPtr.Zero, out instance);
                if (r != 0) {
                    result.Ok = false;
                    result.Error = "vkCreateInstance failed with VkResult " + r.ToString();
                    return result;
                }

                uint count = 0;
                r = vkEnumeratePhysicalDevices(instance, ref count, IntPtr.Zero);
                if ((r != 0 && r != 5) || count == 0) {
                    result.Ok = true;
                    result.Error = "No Vulkan physical devices found.";
                    return result;
                }
                if (count > 32) count = 32;
                IntPtr deviceArr = Marshal.AllocHGlobal((int)(count * (uint)IntPtr.Size));
                try {
                    r = vkEnumeratePhysicalDevices(instance, ref count, deviceArr);
                    if (r != 0 && r != 5) {
                        result.Ok = false;
                        result.Error = "vkEnumeratePhysicalDevices failed with VkResult " + r.ToString();
                        return result;
                    }
                    List<DxvkVulkanDevice> devices = new List<DxvkVulkanDevice>();
                    for (int i = 0; i < (int)count; i++) {
                        IntPtr handle = Marshal.ReadIntPtr(deviceArr, i * IntPtr.Size);
                        IntPtr props = Marshal.AllocHGlobal(4096);
                        try {
                            for (int z = 0; z < 4096; z++) Marshal.WriteByte(props, z, 0);
                            vkGetPhysicalDeviceProperties(handle, props);
                            DxvkVulkanDevice dev = new DxvkVulkanDevice();
                            uint api = (uint)Marshal.ReadInt32(props, 0);
                            dev.ApiVersion = api;
                            dev.ApiVersionText = FormatVersion(api);
                            dev.DriverVersion = (uint)Marshal.ReadInt32(props, 4);
                            dev.VendorId = (uint)Marshal.ReadInt32(props, 8);
                            dev.DeviceId = (uint)Marshal.ReadInt32(props, 12);
                            dev.Name = Marshal.PtrToStringAnsi(IntPtr.Add(props, 20));
                            if (dev.Name == null) dev.Name = "";
                            List<string> extensions = new List<string>();
                            uint extCount = 0;
                            int er = vkEnumerateDeviceExtensionProperties(handle, IntPtr.Zero, ref extCount, IntPtr.Zero);
                            if ((er == 0 || er == 5) && extCount > 0) {
                                if (extCount > 4096) extCount = 4096;
                                int extSize = 260;
                                IntPtr extBuf = Marshal.AllocHGlobal((int)(extCount * (uint)extSize));
                                try {
                                    uint extCap = extCount;
                                    er = vkEnumerateDeviceExtensionProperties(handle, IntPtr.Zero, ref extCap, extBuf);
                                    if (er == 0 || er == 5) {
                                        for (int j = 0; j < (int)extCap; j++) {
                                            string en = Marshal.PtrToStringAnsi(IntPtr.Add(extBuf, j * extSize));
                                            if (!string.IsNullOrEmpty(en)) extensions.Add(en);
                                        }
                                    }
                                } finally {
                                    Marshal.FreeHGlobal(extBuf);
                                }
                            }
                            dev.Extensions = extensions.ToArray();
                            devices.Add(dev);
                        } finally {
                            Marshal.FreeHGlobal(props);
                        }
                    }
                    result.Devices = devices.ToArray();
                    result.Ok = true;
                } finally {
                    Marshal.FreeHGlobal(deviceArr);
                }
            } catch (Exception ex) {
                result.Ok = false;
                result.Error = ex.GetType().Name + ": " + ex.Message;
            } finally {
                if (instance != IntPtr.Zero) {
                    try { vkDestroyInstance(instance, IntPtr.Zero); } catch { }
                }
                if (createPtr != IntPtr.Zero) Marshal.FreeHGlobal(createPtr);
                if (appPtr != IntPtr.Zero) Marshal.FreeHGlobal(appPtr);
                if (appNamePtr != IntPtr.Zero) Marshal.FreeHGlobal(appNamePtr);
                if (engineNamePtr != IntPtr.Zero) Marshal.FreeHGlobal(engineNamePtr);
            }
            return result;
        }
    }
}
'@ -ErrorAction Stop
}

if (-not ('RigKit.DxvkPeResult' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

namespace RigKit {
    public class DxvkPeResult {
        public bool IsPe;
        public bool Is64Bit;
        public string Machine = "";
        public string[] ImportedDlls = new string[0];
        public string[] DetectedApis = new string[0];
        public string DetectionSource = "";
        public string Error = "";
    }

    public static class DxvkPe {
        private static byte[] ReadAt(FileStream fs, long offset, int count) {
            if (offset < 0 || offset + count > fs.Length) throw new IOException("Unexpected end of file");
            fs.Seek(offset, SeekOrigin.Begin);
            byte[] buffer = new byte[count];
            int total = 0;
            while (total < count) {
                int n = fs.Read(buffer, total, count - total);
                if (n <= 0) throw new IOException("Unexpected end of file");
                total += n;
            }
            return buffer;
        }

        private static long MapRva(uint rva, int count, uint[] va, uint[] vSize, uint[] rawSize, uint[] rawPtr) {
            for (int i = 0; i < count; i++) {
                long start = va[i];
                long span = Math.Max(vSize[i], rawSize[i]);
                if ((long)rva >= start && (long)rva < start + span) {
                    long delta = (long)rva - start;
                    if (delta >= rawSize[i]) return -1;
                    return (long)rawPtr[i] + delta;
                }
            }
            return -1;
        }

        private static string ReadCString(FileStream fs, long offset, int maxLen) {
            if (offset < 0 || offset >= fs.Length) return "";
            int available = (int)Math.Min((long)maxLen, fs.Length - offset);
            if (available <= 0) return "";
            byte[] b = ReadAt(fs, offset, available);
            int end = 0;
            while (end < b.Length && b[end] != 0) end++;
            if (end == 0) return "";
            return Encoding.ASCII.GetString(b, 0, end).Trim();
        }

        private static void DetectName(string name, HashSet<string> apis) {
            if (string.IsNullOrEmpty(name)) return;
            string n = name.ToLowerInvariant();
            if (n == "d3d10core.dll" || n == "d3d10.dll") apis.Add("DX10");
            if (n == "d3d11.dll") apis.Add("DX11");
            if (n == "d3d12.dll") apis.Add("DX12");
        }

        private static bool HasRealD3d9Import(FileStream fs, uint oft, uint ft, bool is64, int count, uint[] va, uint[] vSize, uint[] rawSize, uint[] rawPtr) {
            uint thunkRva = oft != 0 ? oft : ft;
            if (thunkRva == 0) return true;
            long thunkOff = MapRva(thunkRva, count, va, vSize, rawSize, rawPtr);
            if (thunkOff < 0) return true;
            int step = is64 ? 8 : 4;
            bool foundName = false;
            for (int idx = 0; idx < 256; idx++) {
                long off = thunkOff + (long)idx * step;
                if (off + step > fs.Length) break;
                byte[] tb = ReadAt(fs, off, step);
                ulong val = is64 ? BitConverter.ToUInt64(tb, 0) : (ulong)BitConverter.ToUInt32(tb, 0);
                if (val == 0) break;
                bool ordinal = is64 ? ((val & 0x8000000000000000UL) != 0) : ((val & 0x80000000UL) != 0);
                if (ordinal) return true;
                uint nameRva = (uint)(val & 0x7FFFFFFFUL);
                long nameOff = MapRva(nameRva, count, va, vSize, rawSize, rawPtr);
                if (nameOff < 0) continue;
                string fn = ReadCString(fs, nameOff + 2, 256);
                if (fn.Length == 0) continue;
                foundName = true;
                if (!fn.StartsWith("D3DPERF_", StringComparison.OrdinalIgnoreCase)) return true;
            }
            return !foundName;
        }

        private static string[] SortedApis(HashSet<string> apis) {
            List<string> list = new List<string>();
            string[] order = new string[] { "DX9", "DX10", "DX11", "DX12" };
            for (int i = 0; i < order.Length; i++) if (apis.Contains(order[i])) list.Add(order[i]);
            return list.ToArray();
        }

        public static DxvkPeResult Probe(string path) {
            DxvkPeResult res = new DxvkPeResult();
            try {
                if (string.IsNullOrEmpty(path) || !File.Exists(path)) {
                    res.Error = "File not found";
                    return res;
                }
                HashSet<string> apis = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                HashSet<string> imported = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                List<string> importedList = new List<string>();
                bool sawD3d9Import = false;
                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
                    if (fs.Length < 64) {
                        res.Error = "File too small for a PE header";
                        return res;
                    }
                    byte[] dos = ReadAt(fs, 0, 64);
                    if (dos[0] != 0x4D || dos[1] != 0x5A) {
                        res.Error = "Not a PE executable (missing MZ)";
                        return res;
                    }
                    res.IsPe = true;
                    int peOff = BitConverter.ToInt32(dos, 0x3C);
                    if (peOff < 0 || (long)peOff + 24 > fs.Length) {
                        res.Error = "Invalid PE header offset";
                        return res;
                    }
                    byte[] pe = ReadAt(fs, peOff, 24);
                    if (pe[0] != 0x50 || pe[1] != 0x45 || pe[2] != 0 || pe[3] != 0) {
                        res.IsPe = false;
                        res.Error = "Invalid PE signature";
                        return res;
                    }
                    ushort machine = BitConverter.ToUInt16(pe, 4);
                    res.Machine = string.Format("0x{0:X4}", machine);
                    res.Is64Bit = (machine == 0x8664 || machine == 0xAA64);
                    int numSections = BitConverter.ToUInt16(pe, 6);
                    int optSize = BitConverter.ToUInt16(pe, 20);
                    if (numSections <= 0 || numSections > 96) {
                        res.Error = "Invalid PE section count";
                        numSections = 0;
                    }
                    long optOff = (long)peOff + 24;
                    if (numSections > 0 && optSize >= 2 && optOff + optSize <= fs.Length && optSize <= 4096) {
                        byte[] opt = ReadAt(fs, optOff, optSize);
                        ushort magic = BitConverter.ToUInt16(opt, 0);
                        bool plus = magic == 0x20B;
                        bool validMagic = plus || magic == 0x10B;
                        if (validMagic) {
                            int ddOff = plus ? 112 : 96;
                            uint importRva = 0;
                            if (opt.Length >= ddOff + 16) {
                                uint numDirs = BitConverter.ToUInt32(opt, ddOff - 4);
                                if (numDirs > 1) importRva = BitConverter.ToUInt32(opt, ddOff + 8);
                            }
                            long secOff = optOff + optSize;
                            if (importRva > 0 && secOff + (long)numSections * 40 <= fs.Length) {
                                byte[] secs = ReadAt(fs, secOff, numSections * 40);
                                uint[] va = new uint[numSections];
                                uint[] vs = new uint[numSections];
                                uint[] rs = new uint[numSections];
                                uint[] rp = new uint[numSections];
                                for (int i = 0; i < numSections; i++) {
                                    int b = i * 40;
                                    vs[i] = BitConverter.ToUInt32(secs, b + 8);
                                    va[i] = BitConverter.ToUInt32(secs, b + 12);
                                    rs[i] = BitConverter.ToUInt32(secs, b + 16);
                                    rp[i] = BitConverter.ToUInt32(secs, b + 20);
                                }
                                long descOff = MapRva(importRva, numSections, va, vs, rs, rp);
                                if (descOff >= 0) {
                                    for (int i = 0; i < 512; i++) {
                                        long off = descOff + (long)i * 20;
                                        if (off + 20 > fs.Length) break;
                                        byte[] d = ReadAt(fs, off, 20);
                                        uint oft = BitConverter.ToUInt32(d, 0);
                                        uint ts = BitConverter.ToUInt32(d, 4);
                                        uint fwd = BitConverter.ToUInt32(d, 8);
                                        uint nameRva = BitConverter.ToUInt32(d, 12);
                                        uint ft = BitConverter.ToUInt32(d, 16);
                                        if (oft == 0 && ts == 0 && fwd == 0 && nameRva == 0 && ft == 0) break;
                                        if (nameRva == 0) continue;
                                        long nameOff = MapRva(nameRva, numSections, va, vs, rs, rp);
                                        if (nameOff < 0) continue;
                                        string dll = ReadCString(fs, nameOff, 256);
                                        if (dll.Length > 0) {
                                            string lower = dll.ToLowerInvariant();
                                            if (!imported.Contains(lower)) {
                                                imported.Add(lower);
                                                importedList.Add(lower);
                                            }
                                            if (lower == "d3d9.dll") {
                                                sawD3d9Import = true;
                                                if (HasRealD3d9Import(fs, oft, ft, plus, numSections, va, vs, rs, rp)) apis.Add("DX9");
                                            } else {
                                                DetectName(lower, apis);
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if (apis.Count == 0) {
                        int scanLen = (int)Math.Min((long)524288, fs.Length);
                        if (scanLen > 0) {
                            byte[] head = ReadAt(fs, 0, scanLen);
                            string ascii = Encoding.GetEncoding(28591).GetString(head);
                            string uni = Encoding.Unicode.GetString(head);
                            string[] needles = new string[] { "d3d9.dll", "d3d10core.dll", "d3d10.dll", "d3d11.dll", "d3d12.dll" };
                            string[] labels = new string[] { "DX9", "DX10", "DX10", "DX11", "DX12" };
                            for (int i = 0; i < needles.Length; i++) {
                                if (i == 0 && sawD3d9Import) continue;
                                if (ascii.IndexOf(needles[i], StringComparison.OrdinalIgnoreCase) >= 0 ||
                                    uni.IndexOf(needles[i], StringComparison.OrdinalIgnoreCase) >= 0) {
                                    apis.Add(labels[i]);
                                    res.DetectionSource = "strings";
                                }
                            }
                        }
                    } else {
                        res.DetectionSource = "imports";
                    }
                }
                res.ImportedDlls = importedList.ToArray();
                res.DetectedApis = SortedApis(apis);
            } catch (Exception ex) {
                res.Error = ex.Message;
            }
            return res;
        }
    }
}
'@ -ErrorAction Stop
}

# ==============================================================================
# Paths, logging, and config validation
# ==============================================================================
function Get-DxvkRoot {
    return [string]$script:DxvkRoot
}

function Get-DxvkConfigPath {
    return (Join-Path (Get-DxvkRoot) 'Config\Dxvk\dxvk-packages.json')
}

function Get-DxvkConfigDir {
    return (Join-Path (Get-DxvkRoot) 'Config\Dxvk')
}

function Get-DxvkLogPath {
    return (Join-Path (Get-DxvkRoot) 'Logs\dxvk.log')
}

function Get-DxvkCacheRoot {
    return (Join-Path (Get-DxvkRoot) 'Cache\Dxvk')
}

function Get-DxvkBackupDir {
    return (Join-Path (Get-DxvkRoot) 'Backups\Dxvk')
}

function Get-DxvkNormalizedPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.Length -gt 3) { $full = $full.TrimEnd('\') }
    return $full
}

function Test-DxvkPathWithin {
    param([string]$Path, [string]$Parent)
    if ([string]::IsNullOrWhiteSpace($Path) -or [string]::IsNullOrWhiteSpace($Parent)) { return $false }
    try {
        $p = Get-DxvkNormalizedPath -Path $Path
        $root = Get-DxvkNormalizedPath -Path $Parent
    } catch {
        return $false
    }
    if ($p -ieq $root) { return $true }
    $prefix = if ($root.EndsWith('\')) { $root } else { $root + '\' }
    return $p.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)
}

function Write-DxvkLog {
    param([string]$Message)
    $clean = ([string]$Message -replace '[\r\n]+', ' ').Trim()
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $line = "[$ts] $clean"
    try {
        $logPath = Get-DxvkLogPath
        $dir = Split-Path -Parent $logPath
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8
    } catch { }
    if (Get-Command Write-Log -ErrorAction SilentlyContinue) {
        try { Write-Log "Dxvk: $clean" } catch { }
    }
}

function ConvertTo-DxvkVersionParts {
    param([string]$Version)
    $v = ([string]$Version).Trim()
    if ($v -notmatch '^\d+\.\d+\.\d+$') { return $null }
    return @($v.Split('.') | ForEach-Object { [int]$_ })
}

function Get-DxvkFileSha256 {
    param([string]$Path)
    try {
        return (Get-FileHash -LiteralPath $Path -Algorithm SHA256 -ErrorAction Stop).Hash.ToLowerInvariant()
    } catch {
        return ''
    }
}

function Test-DxvkOfficialPackageUrl {
    param($Package)
    if (-not $Package) { return $false }
    $version = [string]$Package.version
    $asset = [string]$Package.assetName
    $url = [string]$Package.downloadUrl
    $expected = "https://github.com/doitsujin/dxvk/releases/download/v$version/$asset"
    return ($url -ceq $expected)
}

function Get-DxvkConfig {
    $path = Get-DxvkConfigPath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "DXVK config not found: $path"
    }
    try {
        $raw = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "Could not parse DXVK config: $($_.Exception.Message)"
    }
    if (-not $raw) { throw 'DXVK config is empty.' }
    if (-not $raw.PSObject.Properties['packages'] -or -not $raw.packages) {
        throw 'DXVK config has no packages.'
    }

    $packages = New-Object System.Collections.Generic.List[object]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($p in @($raw.packages)) {
        if (-not $p) { throw 'A DXVK package entry is empty.' }
        $version = ([string]$p.version).Trim()
        if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid DXVK package version '$version'." }
        if (-not $seen.Add($version)) { throw "Duplicate DXVK package version '$version'." }

        $asset = "dxvk-$version.tar.gz"
        $tag = "v$version"
        if ([string]$p.assetName -cne $asset) { throw "DXVK $version assetName must be '$asset'." }
        if ($p.PSObject.Properties['releaseTag'] -and [string]$p.releaseTag -cne $tag) {
            throw "DXVK $version releaseTag must be '$tag'."
        }
        $url = "https://github.com/doitsujin/dxvk/releases/download/$tag/$asset"
        if ([string]$p.downloadUrl -cne $url) {
            throw "DXVK $version downloadUrl must be the official GitHub URL '$url'."
        }
        $sha = ([string]$p.sha256).Trim().ToLowerInvariant()
        if ($sha -notmatch '^[0-9a-f]{64}$') { throw "DXVK $version sha256 is not a 64-character hex digest." }
        $minVulkan = ([string]$p.minVulkan).Trim()
        if (-not (ConvertTo-DxvkVersionParts -Version $minVulkan)) {
            throw "DXVK $version minVulkan must use major.minor.patch form."
        }
        $requiredExtensions = New-Object System.Collections.Generic.List[string]
        if ($p.PSObject.Properties['requiredExtensions'] -and $null -ne $p.requiredExtensions) {
            foreach ($ext in @($p.requiredExtensions)) {
                $s = ([string]$ext).Trim()
                if ($s) { $requiredExtensions.Add($s) }
            }
        }
        $sizeBytes = 0
        if ($p.PSObject.Properties['sizeBytes'] -and $null -ne $p.sizeBytes) {
            try { $sizeBytes = [int64]$p.sizeBytes } catch { $sizeBytes = 0 }
        }
        $published = if ($p.PSObject.Properties['published'] -and $p.published) { [string]$p.published } else { '' }
        $notes = if ($p.PSObject.Properties['notes'] -and $p.notes) { [string]$p.notes } else { '' }
        $packages.Add([pscustomobject][ordered]@{
            version = $version
            releaseTag = $tag
            assetName = $asset
            downloadUrl = $url
            sha256 = $sha
            sizeBytes = $sizeBytes
            published = $published
            minVulkan = $minVulkan
            requiredExtensions = @($requiredExtensions.ToArray())
            notes = $notes
        })
    }
    if ($packages.Count -eq 0) { throw 'DXVK config has no usable packages.' }

    $licenseName = 'DXVK'
    $licenseSpdx = 'Zlib'
    $licenseUrl = 'https://github.com/doitsujin/dxvk/blob/master/LICENSE'
    $licenseFile = 'DXVK-LICENSE.txt'
    if ($raw.PSObject.Properties['license'] -and $raw.license) {
        if ($raw.license.PSObject.Properties['name'] -and $raw.license.name) { $licenseName = [string]$raw.license.name }
        if ($raw.license.PSObject.Properties['spdx'] -and $raw.license.spdx) { $licenseSpdx = [string]$raw.license.spdx }
        if ($raw.license.PSObject.Properties['url'] -and $raw.license.url) { $licenseUrl = [string]$raw.license.url }
        if ($raw.license.PSObject.Properties['file'] -and $raw.license.file) { $licenseFile = [string]$raw.license.file }
    }
    if ($licenseFile -match '[\\/:*?"<>|]' -or $licenseFile -eq '.' -or $licenseFile -eq '..') {
        throw 'DXVK license file name is invalid.'
    }
    $licensePath = Join-Path (Get-DxvkConfigDir) $licenseFile
    if (-not (Test-Path -LiteralPath $licensePath -PathType Leaf)) {
        throw "DXVK license notice not found: $licensePath"
    }
    return [pscustomobject][ordered]@{
        version = if ($raw.PSObject.Properties['version']) { $raw.version } else { 1 }
        description = if ($raw.PSObject.Properties['description']) { [string]$raw.description } else { '' }
        license = [pscustomobject][ordered]@{ name = $licenseName; spdx = $licenseSpdx; url = $licenseUrl; file = $licenseFile; path = $licensePath }
        packages = @($packages.ToArray())
        configPath = $path
    }
}

# ==============================================================================
# Read-only Vulkan probe and package compatibility selection
# ==============================================================================
function Get-DxvkVulkanProbe {
    param([switch]$Refresh)
    if (-not $Refresh -and $script:DxvkProbeCache) {
        return $script:DxvkProbeCache
    }
    $result = [pscustomobject][ordered]@{
        ok = $false
        loaderVersion = [uint32]0
        loaderVersionText = ''
        error = ''
        devices = @()
    }
    try {
        $raw = [RigKit.DxvkVulkan]::ProbeVulkan()
        $devices = New-Object System.Collections.Generic.List[object]
        foreach ($d in @($raw.Devices)) {
            if (-not $d) { continue }
            $devices.Add([pscustomobject][ordered]@{
                name = [string]$d.Name
                vendorId = ('0x{0:X4}' -f [uint32]$d.VendorId)
                deviceId = ('0x{0:X4}' -f [uint32]$d.DeviceId)
                apiVersion = [uint32]$d.ApiVersion
                apiVersionText = [string]$d.ApiVersionText
                driverVersion = [uint32]$d.DriverVersion
                extensions = @($d.Extensions)
            })
        }
        $result = [pscustomobject][ordered]@{
            ok = [bool]$raw.Ok
            loaderVersion = [uint32]$raw.LoaderVersion
            loaderVersionText = [string]$raw.LoaderVersionText
            error = [string]$raw.Error
            devices = @($devices.ToArray())
        }
    } catch {
        $result.error = $_.Exception.Message
    }
    $script:DxvkProbeCache = $result
    return $result
}

function Get-DxvkPackageCompatibility {
    param($Probe, $Packages)
    $results = New-Object System.Collections.Generic.List[object]
    if (-not $Probe -or -not $Packages) { return @() }
    $sorted = @($Packages | Sort-Object @{ Expression = { [version][string]$_.version }; Descending = $true })
    $devices = @($Probe.devices | Where-Object { $_ })
    foreach ($pkg in $sorted) {
        if (-not $pkg) { continue }
        $compatible = $false
        $deviceName = ''
        $reason = ''
        $minVulkan = [version]([string]$pkg.minVulkan)
        $required = @($pkg.requiredExtensions | Where-Object { $_ })
        if ($devices.Count -eq 0) {
            $reason = if ($Probe.error) { [string]$Probe.error } else { 'No Vulkan devices detected.' }
        } else {
            foreach ($dev in $devices) {
                $apiText = if ($dev.apiVersionText) { [string]$dev.apiVersionText } else { '0.0.0' }
                $apiVersion = $null
                try { $apiVersion = [version]$apiText } catch { $apiVersion = [version]'0.0.0' }
                if ($apiVersion -lt $minVulkan) {
                    $reason = "Vulkan $apiText is below required $($pkg.minVulkan)"
                    continue
                }
                $extSet = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
                foreach ($e in @($dev.extensions)) {
                    if ($null -ne $e) { [void]$extSet.Add([string]$e) }
                }
                $missing = New-Object System.Collections.Generic.List[string]
                foreach ($req in $required) {
                    if (-not $extSet.Contains([string]$req)) { $missing.Add([string]$req) }
                }
                if ($missing.Count -gt 0) {
                    $reason = 'Missing ' + ($missing.ToArray() -join ', ')
                    continue
                }
                $compatible = $true
                $deviceName = [string]$dev.name
                $reason = "Compatible with $deviceName (Vulkan $apiText)"
                break
            }
        }
        $results.Add([pscustomobject][ordered]@{
            version = [string]$pkg.version
            minVulkan = [string]$pkg.minVulkan
            requiredExtensions = @($required)
            compatible = [bool]$compatible
            deviceName = $deviceName
            reason = $reason
            package = $pkg
        })
    }
    return @($results.ToArray())
}

function Select-DxvkCompatiblePackage {
    param($Probe, $Packages)
    if (-not $Probe) { $Probe = Get-DxvkVulkanProbe }
    if (-not $Packages) {
        try { $Packages = @((Get-DxvkConfig).packages) } catch { $Packages = @() }
    }
    $compat = @(Get-DxvkPackageCompatibility -Probe $Probe -Packages $Packages)
    $match = @($compat | Where-Object { $_.compatible } | Select-Object -First 1)
    if ($match.Count -gt 0) {
        return [pscustomobject][ordered]@{
            package = $match[0].package
            deviceName = [string]$match[0].deviceName
            reason = [string]$match[0].reason
            compatibility = @($compat)
        }
    }
    $reason = 'No pinned DXVK package is compatible with this Vulkan device.'
    if (@($Probe.devices).Count -eq 0) {
        $reason = if ($Probe.error) { [string]$Probe.error } else { 'No Vulkan devices detected.' }
    }
    return [pscustomobject][ordered]@{
        package = $null
        deviceName = ''
        reason = $reason
        compatibility = @($compat)
    }
}

# ==============================================================================
# Package cache, verification, and explicit-consent download
# ==============================================================================
function Get-DxvkCacheRelativeFiles {
    $files = New-Object System.Collections.Generic.List[string]
    foreach ($arch in @('x64', 'x32')) {
        foreach ($name in @('d3d9.dll', 'd3d10core.dll', 'd3d11.dll', 'dxgi.dll')) {
            $files.Add("$arch\$name")
        }
    }
    return @($files.ToArray())
}

function Get-DxvkVersionCacheDir {
    param([string]$Version)
    return (Join-Path (Get-DxvkCacheRoot) $Version)
}

function Test-DxvkPackageCache {
    param($Package)
    $result = [ordered]@{
        ready = $false
        path = ''
        missing = @()
        hashMismatches = @()
        licensePresent = $false
        metadataPresent = $false
        reason = ''
    }
    if (-not $Package -or -not $Package.PSObject.Properties['version']) {
        $result.reason = 'No DXVK package selected.'
        return [pscustomobject]$result
    }
    $version = [string]$Package.version
    $versionDir = Get-DxvkVersionCacheDir -Version $version
    $result.path = $versionDir
    if (-not (Test-Path -LiteralPath $versionDir -PathType Container)) {
        $result.missing = @(Get-DxvkCacheRelativeFiles)
        $result.reason = 'Package is not cached yet.'
        return [pscustomobject]$result
    }
    $missing = New-Object System.Collections.Generic.List[string]
    foreach ($rel in @(Get-DxvkCacheRelativeFiles)) {
        $file = Join-Path $versionDir $rel
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
            $missing.Add($rel)
        } else {
            try {
                if ((Get-Item -LiteralPath $file -ErrorAction Stop).Length -le 0) { $missing.Add($rel) }
            } catch {
                $missing.Add($rel)
            }
        }
    }
    $result.missing = @($missing.ToArray())
    $licensePath = Join-Path $versionDir 'DXVK-LICENSE.txt'
    $result.licensePresent = Test-Path -LiteralPath $licensePath -PathType Leaf
    $metadataPath = Join-Path $versionDir 'package.json'
    $result.metadataPresent = Test-Path -LiteralPath $metadataPath -PathType Leaf
    $metadataOk = $false
    $hashMismatches = New-Object System.Collections.Generic.List[string]
    if ($result.metadataPresent) {
        try {
            $meta = Get-Content -LiteralPath $metadataPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if (-not $meta) {
                $result.reason = 'Cached package metadata is empty.'
            } else {
                $metadataOk = $true
                if ($meta.PSObject.Properties['sha256'] -and $Package.PSObject.Properties['sha256']) {
                    if ([string]$meta.sha256 -ine [string]$Package.sha256) {
                        $metadataOk = $false
                        $result.reason = 'Cached package metadata SHA256 does not match the pinned package.'
                    }
                } else {
                    $metadataOk = $false
                    $result.reason = 'Cached package metadata has no SHA256 digest.'
                }
                if ($metadataOk -and $meta.PSObject.Properties['version'] -and ([string]$meta.version -ne $version)) {
                    $metadataOk = $false
                    $result.reason = 'Cached package metadata version does not match the selected version.'
                }
                if ($metadataOk) {
                    $hashProp = $meta.PSObject.Properties['fileHashes']
                    if (-not $hashProp -or -not $hashProp.Value) {
                        $metadataOk = $false
                        $result.reason = 'Cached package metadata has no per-file hashes.'
                    } else {
                        $verifyFiles = @(Get-DxvkCacheRelativeFiles) + @('DXVK-LICENSE.txt')
                        foreach ($rel in $verifyFiles) {
                            $file = Join-Path $versionDir $rel
                            if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
                            $expectedProp = $hashProp.Value.PSObject.Properties[$rel]
                            $actual = Get-DxvkFileSha256 -Path $file
                            if (-not $expectedProp -or -not $expectedProp.Value) {
                                $hashMismatches.Add($rel)
                            } elseif ($actual -ine [string]$expectedProp.Value) {
                                $hashMismatches.Add($rel)
                            }
                        }
                        if ($hashMismatches.Count -gt 0) {
                            $metadataOk = $false
                            $result.reason = 'Cached file hash mismatch: ' + ($hashMismatches.ToArray() -join ', ')
                        }
                    }
                }
            }
        } catch {
            $metadataOk = $false
            $result.reason = 'Cached package metadata could not be parsed.'
        }
    } else {
        $result.reason = 'Cached package metadata is missing.'
    }
    $result.hashMismatches = @($hashMismatches.ToArray())
    $result.ready = [bool]($result.missing.Count -eq 0 -and $metadataOk -and $result.licensePresent)
    if ($result.ready) {
        $result.reason = 'Package is cached and verified.'
    } elseif (-not $result.reason) {
        if (-not $result.licensePresent) {
            $result.reason = 'Cached DXVK license notice is missing.'
        } else {
            $result.reason = 'Cached package is incomplete.'
        }
    }
    return [pscustomobject]$result
}

function Expand-DxvkPackageArchive {
    param(
        $Package,
        [string]$ArchivePath,
        [string]$CacheRoot = ''
    )
    if (-not $Package -or -not $Package.PSObject.Properties['version']) { throw 'A pinned DXVK package is required.' }
    $version = [string]$Package.version
    if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "Invalid DXVK package version '$version'." }
    if (-not (Test-DxvkOfficialPackageUrl -Package $Package)) {
        throw 'Archive refused: package URL is not the pinned official doitsujin/dxvk GitHub release URL.'
    }
    $archiveFull = Get-DxvkNormalizedPath -Path $ArchivePath
    if (-not (Test-Path -LiteralPath $archiveFull -PathType Leaf)) {
        throw "DXVK archive not found: $archiveFull"
    }
    $actualHash = Get-DxvkFileSha256 -Path $archiveFull
    if (-not ($actualHash -ieq [string]$Package.sha256)) {
        throw "SHA256 verification failed for $($Package.assetName): expected $($Package.sha256), got $actualHash"
    }
    $tar = Get-Command tar.exe -ErrorAction SilentlyContinue
    if (-not $tar) {
        throw 'Windows tar.exe was not found. It is included with Windows 10 and Windows 11.'
    }
    if (-not $CacheRoot) { $CacheRoot = Get-DxvkCacheRoot }
    $cacheFull = Get-DxvkNormalizedPath -Path $CacheRoot
    if (-not (Test-Path -LiteralPath $cacheFull -PathType Container)) {
        New-Item -ItemType Directory -Path $cacheFull -Force | Out-Null
    }
    $versionDir = Join-Path $cacheFull $version
    if (-not (Test-DxvkPathWithin -Path $versionDir -Parent $cacheFull)) {
        throw 'Cache destination escaped the DXVK cache directory.'
    }
    $workDir = Join-Path $cacheFull ('.work-' + [guid]::NewGuid().ToString('N'))
    $extractDir = Join-Path $workDir 'extract'
    $packageDir = Join-Path $workDir 'package'
    try {
        New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
        New-Item -ItemType Directory -Path $packageDir -Force | Out-Null

        $rawEntries = @(& $tar.Source -tzf $archiveFull 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "Could not list DXVK archive: $($rawEntries -join ' ')" }
        $entries = New-Object System.Collections.Generic.List[string]
        foreach ($line in @($rawEntries)) {
            $item = ([string]$line).Trim().TrimEnd('/')
            if (-not $item) { continue }
            $normalized = $item.Replace('\', '/')
            if ($normalized.StartsWith('/') -or $normalized -match '^[A-Za-z]:') {
                throw "Archive contains an unsafe path: $item"
            }
            foreach ($seg in @($normalized.Split('/'))) {
                if ($seg -eq '..') { throw "Archive contains an unsafe path: $item" }
            }
            $entries.Add($normalized)
        }
        $expectedMembers = New-Object System.Collections.Generic.List[string]
        foreach ($arch in @('x64', 'x32')) {
            foreach ($name in @('d3d9.dll', 'd3d10core.dll', 'd3d11.dll', 'dxgi.dll')) {
                $expectedMembers.Add("dxvk-$version/$arch/$name")
            }
        }
        $missingMembers = New-Object System.Collections.Generic.List[string]
        foreach ($member in $expectedMembers) {
            if (@($entries) -notcontains $member) { $missingMembers.Add($member) }
        }
        if ($missingMembers.Count -gt 0) {
            throw "DXVK archive is missing expected file(s): $($missingMembers.ToArray() -join ', ')"
        }
        $tarArgs = @('-xzf', $archiveFull, '-C', $extractDir) + @($expectedMembers.ToArray())
        $extractOut = @(& $tar.Source @tarArgs 2>&1)
        if ($LASTEXITCODE -ne 0) { throw "DXVK archive extraction failed: $($extractOut -join ' ')" }

        foreach ($arch in @('x64', 'x32')) {
            $destArch = Join-Path $packageDir $arch
            New-Item -ItemType Directory -Path $destArch -Force | Out-Null
            foreach ($name in @('d3d9.dll', 'd3d10core.dll', 'd3d11.dll', 'dxgi.dll')) {
                $src = Join-Path $extractDir ("dxvk-$version\$arch\$name")
                if (-not (Test-Path -LiteralPath $src -PathType Leaf)) {
                    throw "Extracted DXVK file is missing: $arch\$name"
                }
                if ((Get-Item -LiteralPath $src -ErrorAction Stop).Length -le 0) {
                    throw "Extracted DXVK file is empty: $arch\$name"
                }
                Copy-Item -LiteralPath $src -Destination (Join-Path $destArch $name) -Force -ErrorAction Stop
            }
        }
        $cfg = Get-DxvkConfig
        $licenseSrc = [string]$cfg.license.path
        if (-not (Test-Path -LiteralPath $licenseSrc -PathType Leaf)) {
            throw "DXVK license notice not found: $licenseSrc"
        }
        Copy-Item -LiteralPath $licenseSrc -Destination (Join-Path $packageDir 'DXVK-LICENSE.txt') -Force -ErrorAction Stop

        $allFiles = @(Get-DxvkCacheRelativeFiles) + @('DXVK-LICENSE.txt')
        $fileHashes = [ordered]@{}
        foreach ($rel in $allFiles) {
            $fileHashes[$rel] = Get-DxvkFileSha256 -Path (Join-Path $packageDir $rel)
        }
        $metadata = [pscustomobject][ordered]@{
            version = $version
            assetName = [string]$Package.assetName
            downloadUrl = [string]$Package.downloadUrl
            sha256 = [string]$Package.sha256
            verifiedAt = (Get-Date).ToString('o')
            files = @($allFiles)
            fileHashes = [pscustomobject]$fileHashes
        }
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText((Join-Path $packageDir 'package.json'), ($metadata | ConvertTo-Json -Depth 6), $utf8)

        if (Test-Path -LiteralPath $versionDir) {
            Remove-Item -LiteralPath $versionDir -Recurse -Force -ErrorAction Stop
        }
        Move-Item -LiteralPath $packageDir -Destination $versionDir -ErrorAction Stop
        return (Test-DxvkPackageCache -Package $Package)
    } finally {
        if (Test-Path -LiteralPath $workDir) {
            Remove-Item -LiteralPath $workDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

function Invoke-DxvkDownloadPackage {
    param(
        $Package,
        [switch]$AllowDownload
    )
    if (-not $AllowDownload) {
        throw 'Download refused: explicit consent (-AllowDownload) is required.'
    }
    if (-not $Package) { throw 'A DXVK package is required.' }
    $cfg = Get-DxvkConfig
    $pinned = @($cfg.packages | Where-Object { $_.version -eq [string]$Package.version } | Select-Object -First 1)
    if ($pinned.Count -eq 0) { throw "Download refused: package '$($Package.version)' is not in the pinned config." }
    $Package = $pinned[0]
    if (-not (Test-DxvkOfficialPackageUrl -Package $Package)) {
        throw 'Download refused: package URL is not the pinned official doitsujin/dxvk GitHub release URL.'
    }
    $existing = Test-DxvkPackageCache -Package $Package
    if ($existing.ready) {
        Write-DxvkLog "DXVK $($Package.version) already in cache; reusing verified files"
        return [pscustomobject][ordered]@{
            ok = $true
            downloaded = $false
            reused = $true
            cached = $true
            cachePath = $existing.path
            packageVersion = [string]$Package.version
            sha256 = [string]$Package.sha256
        }
    }
    $cacheRoot = Get-DxvkCacheRoot
    if (-not (Test-Path -LiteralPath $cacheRoot -PathType Container)) {
        New-Item -ItemType Directory -Path $cacheRoot -Force | Out-Null
    }
    $downloadDir = Join-Path $cacheRoot ('.download-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $downloadDir -Force | Out-Null
    $archivePath = Join-Path $downloadDir ([string]$Package.assetName)
    try {
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        } catch { }
        Write-DxvkLog "Downloading $($Package.assetName) from pinned official GitHub release URL"
        Invoke-WebRequest -Uri ([string]$Package.downloadUrl) -OutFile $archivePath -UseBasicParsing -UserAgent 'RIGKIT-DXVK/4.0' -TimeoutSec 180 -ErrorAction Stop
        $actualHash = Get-DxvkFileSha256 -Path $archivePath
        if (-not ($actualHash -ieq [string]$Package.sha256)) {
            throw "SHA256 verification failed for $($Package.assetName): expected $($Package.sha256), got $actualHash"
        }
        Write-DxvkLog "Verified SHA256 for $($Package.assetName)"
        $cacheResult = Expand-DxvkPackageArchive -Package $Package -ArchivePath $archivePath -CacheRoot $cacheRoot
        if (-not $cacheResult.ready) {
            throw "Cache verification failed after extraction: $($cacheResult.missing -join ', ')"
        }
        Write-DxvkLog "Cached DXVK $($Package.version) at $($cacheResult.path)"
        return [pscustomobject][ordered]@{
            ok = $true
            downloaded = $true
            reused = $false
            cached = $true
            cachePath = $cacheResult.path
            packageVersion = [string]$Package.version
            sha256 = [string]$Package.sha256
        }
    } catch {
        Write-DxvkLog "DXVK download failed: $($_.Exception.Message)"
        throw
    } finally {
        if (Test-Path -LiteralPath $downloadDir) {
            Remove-Item -LiteralPath $downloadDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

# ==============================================================================
# Bounded read-only game discovery and PE classification
# ==============================================================================
function Get-DxvkPeInfo {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) {
        return [pscustomobject][ordered]@{ isPe = $false; is64Bit = $false; machine = ''; importedDlls = @(); apis = @(); detectionSource = ''; error = 'No path supplied.' }
    }
    $full = Get-DxvkNormalizedPath -Path $Path
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) {
        return [pscustomobject][ordered]@{ isPe = $false; is64Bit = $false; machine = ''; importedDlls = @(); apis = @(); detectionSource = ''; error = 'File not found.' }
    }
    if (-not $script:DxvkPeCache) { $script:DxvkPeCache = @{} }
    $fi = Get-Item -LiteralPath $full -ErrorAction SilentlyContinue
    $cacheKey = $full.ToLowerInvariant()
    $stamp = if ($fi) { "$($fi.Length):$($fi.LastWriteTimeUtc.Ticks)" } else { '0:0' }
    if ($script:DxvkPeCache.ContainsKey($cacheKey)) {
        $cached = $script:DxvkPeCache[$cacheKey]
        if ($cached.Stamp -eq $stamp) { return $cached.Info }
    }
    $raw = [RigKit.DxvkPe]::Probe($full)
    $info = [pscustomobject][ordered]@{
        isPe = [bool]$raw.IsPe
        is64Bit = [bool]$raw.Is64Bit
        machine = [string]$raw.Machine
        importedDlls = @($raw.ImportedDlls)
        apis = @($raw.DetectedApis)
        detectionSource = [string]$raw.DetectionSource
        error = [string]$raw.Error
    }
    $script:DxvkPeCache[$cacheKey] = [pscustomobject]@{ Stamp = $stamp; Info = $info }
    return $info
}

function New-DxvkGameCandidate {
    param(
        [string]$ExePath,
        [string]$Source = 'Manual',
        [string]$ContainerName = '',
        [string]$BootstrapNote = '',
        $PeInfo = $null
    )
    if ([string]::IsNullOrWhiteSpace($ExePath)) { return $null }
    $full = Get-DxvkNormalizedPath -Path $ExePath
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { return $null }
    if (-not $PeInfo) { $PeInfo = Get-DxvkPeInfo -Path $full }
    $apis = @($PeInfo.apis | Where-Object { $_ })
    $supported = @($apis | Where-Object { $_ -in @('DX9', 'DX10', 'DX11') })
    $unsupported = @($apis | Where-Object { $_ -eq 'DX12' })

    $warning = ''
    if ($unsupported.Count -gt 0) {
        $warning = 'DX12 detected. DXVK supports DX9, DX10, and DX11 only. RIGKIT does not use VKD3D-Proton and will not install this DX12 target.'
    } elseif ($supported.Count -eq 0) {
        if ($PeInfo.error) { $warning = "Direct3D detection failed: $($PeInfo.error)" }
        else { $warning = 'No DX9, DX10, or DX11 usage detected in this executable.' }
    } elseif ($PeInfo.detectionSource -eq 'strings') {
        $warning = 'Direct3D usage was detected by bounded string fallback, not PE import scan. Verify this target before installing.'
    }

    $arch = if ($PeInfo.is64Bit) { 'x64' } elseif ($PeInfo.isPe) { 'x86' } else { '' }
    $bitness = if ($PeInfo.is64Bit) { 64 } elseif ($PeInfo.isPe) { 32 } else { 0 }
    $exeName = [System.IO.Path]::GetFileName($full)
    $name = if ($ContainerName) { $ContainerName } else { [System.IO.Path]::GetFileNameWithoutExtension($full) }
    $fi = Get-Item -LiteralPath $full -ErrorAction SilentlyContinue
    $size = if ($fi) { [int64]$fi.Length } else { [int64]0 }

    return [pscustomobject][ordered]@{
        name = $name
        exeName = $exeName
        exePath = $full
        directory = Split-Path -Parent $full
        architecture = $arch
        bitness = $bitness
        machine = [string]$PeInfo.machine
        apis = @($apis)
        supportedApis = @($supported)
        unsupportedApis = @($unsupported)
        dxvkSupported = [bool]($supported.Count -gt 0)
        dx12Warning = [bool]($unsupported.Count -gt 0)
        warning = $warning
        detectionSource = [string]$PeInfo.detectionSource
        fileSize = $size
        sources = @($Source)
        containerName = $ContainerName
        requestedPath = ''
        bootstrapNote = $BootstrapNote
        isPe = [bool]$PeInfo.isPe
        peError = [string]$PeInfo.error
        metadata = @{}
    }
}

function Select-DxvkBestCandidate {
    param([object[]]$Candidates)
    $list = @($Candidates | Where-Object { $_ })
    if ($list.Count -eq 0) { return $null }
    $ranked = foreach ($c in $list) {
        $supportedRank = if ($c.dxvkSupported) { 0 } else { 1 }
        $sourceRank = if ($c.detectionSource -eq 'imports') { 0 } elseif ($c.detectionSource -eq 'strings') { 1 } else { 2 }
        $launcherPenalty = if ([string]$c.exeName -match '(launcher|bootstrap|updater|patcher|setup|install|crash|report|helper|eac|battleye|easyanticheat)') { 1 } else { 0 }
        [pscustomobject]@{
            Candidate = $c
            SupportedRank = $supportedRank
            LauncherPenalty = $launcherPenalty
            SourceRank = $sourceRank
            Size = [int64]$c.fileSize
            NameLen = ([string]$c.exePath).Length
            ExeName = [string]$c.exeName
        }
    }
    $best = @($ranked | Sort-Object `
        @{ Expression = 'SupportedRank'; Ascending = $true }, `
        @{ Expression = 'LauncherPenalty'; Ascending = $true }, `
        @{ Expression = 'SourceRank'; Ascending = $true }, `
        @{ Expression = 'Size'; Descending = $true }, `
        @{ Expression = 'NameLen'; Ascending = $true }, `
        @{ Expression = 'ExeName'; Ascending = $true } | Select-Object -First 1)
    if ($best.Count -eq 0) { return $null }
    return $best[0].Candidate
}

function Get-DxvkExePaths {
    param(
        [string]$Root,
        [int]$MaxDepth = 6,
        [int]$MaxFiles = 200,
        [int]$MaxDirectories = 1500,
        [hashtable]$Budget = $null
    )
    $result = [ordered]@{ files = @(); truncated = $false; warnings = @() }
    $warnings = New-Object System.Collections.Generic.List[string]
    if ([string]::IsNullOrWhiteSpace($Root) -or -not (Test-Path -LiteralPath $Root -PathType Container)) {
        return [pscustomobject]$result
    }
    $rootFull = Get-DxvkNormalizedPath -Path $Root
    if ($env:SystemRoot -and (Test-DxvkPathWithin -Path $rootFull -Parent $env:SystemRoot)) {
        $warnings.Add('Scan skipped: the Windows system directory is never scanned for game targets.')
        $result.warnings = @($warnings.ToArray())
        return [pscustomobject]$result
    }
    $files = New-Object System.Collections.Generic.List[string]
    $stack = New-Object System.Collections.Stack
    $stack.Push(@{ Path = $rootFull; Depth = 0 })
    $dirCount = 0
    $truncated = $false
    $skipDirPattern = '^(\$RECYCLE\.BIN|System Volume Information|node_modules|\.git|WinSxS|redist|_CommonRedist|DirectX|DirectXRedist|Support|Docs|Documentation|Manual)$'

    while ($stack.Count -gt 0) {
        if ($Budget -and $Budget.Exhausted) { $truncated = $true; break }
        $item = $stack.Pop()
        $dirCount++
        if ($dirCount -gt $MaxDirectories) {
            $truncated = $true
            $warnings.Add("Folder scan stopped after $MaxDirectories directories (bounded read-only scan).")
            break
        }
        try {
            $entries = [System.IO.Directory]::GetFileSystemEntries($item.Path)
        } catch {
            continue
        }
        foreach ($entry in $entries) {
            try {
                $attr = [System.IO.File]::GetAttributes($entry)
                if (($attr -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) { continue }
                if (($attr -band [System.IO.FileAttributes]::Directory) -ne 0) {
                    if ($item.Depth -lt $MaxDepth) {
                        $dirName = [System.IO.Path]::GetFileName($entry)
                        if ($dirName -match $skipDirPattern) { continue }
                        $stack.Push(@{ Path = $entry; Depth = [int]$item.Depth + 1 })
                    }
                } elseif ($entry -match '\.exe$') {
                    if ($files.Count -ge $MaxFiles) {
                        $truncated = $true
                        $warnings.Add("Executable scan stopped after $MaxFiles files in a folder (bounded read-only scan).")
                        break
                    }
                    $files.Add($entry)
                }
            } catch {
                continue
            }
        }
        if ($truncated) { break }
    }
    $result.files = @($files.ToArray())
    $result.truncated = $truncated
    $result.warnings = @($warnings.ToArray())
    return [pscustomobject]$result
}

function Find-DxvkGamesInFolder {
    param(
        [string]$Root,
        [string]$Source = 'Manual',
        [string]$ContainerName = '',
        [int]$MaxDepth = 5,
        [int]$MaxFiles = 140,
        [hashtable]$Budget = $null,
        $Warnings = $null
    )
    $out = New-Object System.Collections.Generic.List[object]
    $enum = Get-DxvkExePaths -Root $Root -MaxDepth $MaxDepth -MaxFiles $MaxFiles -Budget $Budget
    foreach ($w in @($enum.warnings)) {
        if ($Warnings -and $w) { $Warnings.Add([string]$w) }
    }
    foreach ($file in @($enum.files)) {
        if ($Budget) {
            if ($Budget.Inspected -ge $Budget.Max) {
                $Budget.Exhausted = $true
                break
            }
            $Budget.Inspected = [int]$Budget.Inspected + 1
        }
        $pe = Get-DxvkPeInfo -Path $file
        if (-not $pe.isPe) { continue }
        if (@($pe.apis).Count -eq 0) { continue }
        $cand = New-DxvkGameCandidate -ExePath $file -Source $Source -ContainerName $ContainerName -PeInfo $pe
        if ($cand) { $out.Add($cand) }
    }
    return @($out.ToArray())
}

function New-DxvkScanReport {
    param(
        [object[]]$Games = @(),
        [string[]]$Warnings = @(),
        [string[]]$SourcesUsed = @(),
        [string]$RequestedPath = ''
    )
    $gameList = @($Games | Where-Object { $_ })
    $warnList = @($Warnings | Where-Object { $_ })
    $sourceList = @($SourcesUsed | Where-Object { $_ })
    return [pscustomobject][ordered]@{
        kind = 'RigKitDxvkGameScan'
        version = 1
        readOnly = $true
        scannedAt = (Get-Date).ToString('o')
        requestedPath = $RequestedPath
        sourcesUsed = @($sourceList)
        count = $gameList.Count
        games = @($gameList)
        warnings = @($warnList)
    }
}

function Get-DxvkManualScan {
    param([string]$Path)
    $clean = ([string]$Path).Trim().Trim('"')
    if ([string]::IsNullOrWhiteSpace($clean)) { throw 'No manual path was supplied.' }
    $expanded = [Environment]::ExpandEnvironmentVariables($clean)
    try { $full = Get-DxvkNormalizedPath -Path $expanded } catch { throw "Invalid manual path: $clean" }
    if (-not (Test-Path -LiteralPath $full)) { throw "Path not found: $full" }

    $warnings = New-Object System.Collections.Generic.List[string]
    $budget = @{ Inspected = 0; Max = 800; Exhausted = $false }
    if (Test-Path -LiteralPath $full -PathType Leaf) {
        if ($full -notmatch '\.exe$') { throw 'Manual target must be an .exe file or a folder.' }
        $pe = Get-DxvkPeInfo -Path $full
        $cand = New-DxvkGameCandidate -ExePath $full -Source 'Manual' -PeInfo $pe
        if (-not $cand) { throw "Could not inspect executable: $full" }
        if (@($cand.apis).Count -gt 0) {
            $cand.requestedPath = $full
            return (New-DxvkScanReport -Games @($cand) -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full)
        }
        $parent = Split-Path -Parent $full
        $found = @(Find-DxvkGamesInFolder -Root $parent -Source 'Manual' -MaxDepth 6 -MaxFiles 500 -Budget $budget -Warnings $warnings)
        $best = Select-DxvkBestCandidate -Candidates $found
        if ($best) {
            $best.requestedPath = $full
            $best.bootstrapNote = "Selected renderer '$($best.exeName)' instead of bootstrap '$($cand.exeName)'."
            $warnings.Add($best.bootstrapNote)
            return (New-DxvkScanReport -Games @($best) -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full)
        }
        $cand.requestedPath = $full
        $warnings.Add('Selected executable did not show Direct3D usage and no renderer executable was found in its folder.')
        return (New-DxvkScanReport -Games @($cand) -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full)
    }

    if (Test-Path -LiteralPath $full -PathType Container) {
        $found = @(Find-DxvkGamesInFolder -Root $full -Source 'Manual' -MaxDepth 6 -MaxFiles 600 -Budget $budget -Warnings $warnings)
        $best = Select-DxvkBestCandidate -Candidates $found
        if (-not $best) {
            $warnings.Add("No DX9, DX10, DX11, or DX12 game executable was found under '$full'.")
            return (New-DxvkScanReport -Games @() -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full)
        }
        $best.requestedPath = $full
        if ($budget.Exhausted) { $warnings.Add("Executable probe budget of $($budget.Max) files was reached; scan is bounded.") }
        return (New-DxvkScanReport -Games @($best) -Warnings @($warnings.ToArray()) -SourcesUsed @('Manual') -RequestedPath $full)
    }

    throw "Path is neither a file nor a folder: $full"
}

function Get-DxvkSteamCandidates {
    param([hashtable]$Budget = $null, $Warnings = $null)
    $out = New-Object System.Collections.Generic.List[object]
    $steamRoots = New-Object System.Collections.Generic.List[string]
    $rootSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $registryPaths = @('HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam')
    foreach ($reg in $registryPaths) {
        try {
            $props = Get-ItemProperty -LiteralPath $reg -ErrorAction Stop
            $p = ''
            if ($props.PSObject.Properties['SteamPath'] -and $props.SteamPath) { $p = [string]$props.SteamPath }
            elseif ($props.PSObject.Properties['InstallPath'] -and $props.InstallPath) { $p = [string]$props.InstallPath }
            if ($p) {
                $p = $p.Replace('/', '\')
                if (Test-Path -LiteralPath $p -PathType Container) {
                    $norm = Get-DxvkNormalizedPath -Path $p
                    if ($rootSeen.Add($norm)) { $steamRoots.Add($norm) }
                }
            }
        } catch { }
    }
    if ($steamRoots.Count -eq 0) { return @() }

    $libs = New-Object System.Collections.Generic.List[string]
    $libSeen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($root in $steamRoots) {
        if ($libSeen.Add($root)) { $libs.Add($root) }
        foreach ($vdfRel in @('steamapps\libraryfolders.vdf', 'config\libraryfolders.vdf', 'libraryfolders.vdf')) {
            $vdf = Join-Path $root $vdfRel
            if (-not (Test-Path -LiteralPath $vdf -PathType Leaf)) { continue }
            try {
                $fi = Get-Item -LiteralPath $vdf -ErrorAction Stop
                if ($fi.Length -gt 2097152) { continue }
                $content = Get-Content -LiteralPath $vdf -Raw -ErrorAction Stop
            } catch { continue }
            foreach ($m in [regex]::Matches($content, '"path"\s+"([^"]+)"')) {
                $vp = $m.Groups[1].Value.Replace('\\', '\')
                if ($vp -and (Test-Path -LiteralPath $vp -PathType Container)) {
                    $vn = Get-DxvkNormalizedPath -Path $vp
                    if ($libSeen.Add($vn)) { $libs.Add($vn) }
                }
            }
            foreach ($m in [regex]::Matches($content, '(?m)^\s*"\d+"\s+"([^"]+)"')) {
                $vp = $m.Groups[1].Value.Replace('\\', '\')
                if ($vp -and (Test-Path -LiteralPath $vp -PathType Container)) {
                    $vn = Get-DxvkNormalizedPath -Path $vp
                    if ($libSeen.Add($vn)) { $libs.Add($vn) }
                }
            }
        }
    }

    $manifestCount = 0
    $capWarned = $false
    foreach ($lib in $libs) {
        if ($Budget -and $Budget.Exhausted) { break }
        $appsDir = Join-Path $lib 'steamapps'
        if (-not (Test-Path -LiteralPath $appsDir -PathType Container)) { continue }
        $manifests = @()
        try {
            $manifests = @([System.IO.Directory]::GetFiles($appsDir, 'appmanifest_*.acf') | Sort-Object)
        } catch { continue }
        foreach ($mf in $manifests) {
            if ($manifestCount -ge 80) {
                if (-not $capWarned) {
                    if ($Warnings) { $Warnings.Add('Steam scan stopped after 80 app manifests (bounded read-only scan).') }
                    $capWarned = $true
                }
                break
            }
            if ($Budget -and $Budget.Exhausted) { break }
            $manifestCount++
            try {
                $fi = Get-Item -LiteralPath $mf -ErrorAction Stop
                if ($fi.Length -gt 2097152) { continue }
                $content = Get-Content -LiteralPath $mf -Raw -ErrorAction Stop
            } catch { continue }
            $appId = ''; $gameName = ''; $installDir = ''
            if ($content -match '"appid"\s+"(\d+)"') { $appId = [string]$Matches[1] }
            if ($content -match '"name"\s+"([^"]+)"') { $gameName = [string]$Matches[1] }
            if ($content -match '"installdir"\s+"([^"]+)"') { $installDir = [string]$Matches[1] }
            if (-not $installDir) { continue }
            if ($installDir -match '[\\/]' -or $installDir -eq '.' -or $installDir -eq '..') { continue }
            $commonDir = Join-Path $appsDir 'common'
            $gameDir = Join-Path $commonDir $installDir
            if (-not (Test-Path -LiteralPath $gameDir -PathType Container)) { continue }
            $cands = @(Find-DxvkGamesInFolder -Root $gameDir -Source 'Steam' -ContainerName $gameName -MaxDepth 5 -MaxFiles 100 -Budget $Budget -Warnings $Warnings)
            $best = Select-DxvkBestCandidate -Candidates $cands
            if ($best) {
                $best.metadata = @{ source = 'Steam'; appId = $appId; gameName = $gameName; installDir = $installDir }
                $out.Add($best)
            }
        }
        if ($capWarned) { break }
    }
    return @($out.ToArray())
}

function Get-DxvkEpicCandidates {
    param([hashtable]$Budget = $null, $Warnings = $null)
    $out = New-Object System.Collections.Generic.List[object]
    if ([string]::IsNullOrWhiteSpace($env:ProgramData)) { return @() }
    $dir = Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return @() }
    $files = @()
    try {
        $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.item' -File -ErrorAction Stop | Sort-Object Name)
    } catch { return @() }
    if ($files.Count -gt 100) {
        if ($Warnings) { $Warnings.Add('Epic scan stopped after 100 manifests (bounded read-only scan).') }
        $files = @($files | Select-Object -First 100)
    }
    foreach ($f in $files) {
        if ($Budget -and $Budget.Exhausted) { break }
        try {
            $fi = Get-Item -LiteralPath $f.FullName -ErrorAction Stop
            if ($fi.Length -gt 2097152) { continue }
            $item = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
            if (-not $item) { continue }
            $install = ''
            if ($item.PSObject.Properties['InstallLocation']) { $install = [string]$item.InstallLocation }
            $display = ''
            if ($item.PSObject.Properties['DisplayName']) { $display = [string]$item.DisplayName }
            if ([string]::IsNullOrWhiteSpace($install)) { continue }
            $install = $install.Replace('/', '\')
            if (-not (Test-Path -LiteralPath $install -PathType Container)) { continue }
            $cands = @(Find-DxvkGamesInFolder -Root $install -Source 'Epic' -ContainerName $display -MaxDepth 5 -MaxFiles 100 -Budget $Budget -Warnings $Warnings)
            $best = Select-DxvkBestCandidate -Candidates $cands
            if ($best) {
                $best.metadata = @{ source = 'Epic'; gameName = $display }
                $out.Add($best)
            }
        } catch { continue }
    }
    return @($out.ToArray())
}

function Get-DxvkGogCandidates {
    param([hashtable]$Budget = $null, $Warnings = $null)
    $out = New-Object System.Collections.Generic.List[object]
    $count = 0
    $capWarned = $false
    foreach ($root in @('HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games', 'HKLM:\SOFTWARE\GOG.com\Games')) {
        if (-not (Test-Path -LiteralPath $root)) { continue }
        $keys = @()
        try { $keys = @(Get-ChildItem -LiteralPath $root -ErrorAction Stop | Sort-Object PSChildName) } catch { continue }
        if ($keys.Count -gt 100) {
            if ($Warnings) { $Warnings.Add('GOG scan stopped at 100 registry entries (bounded read-only scan).') }
            $keys = @($keys | Select-Object -First 100)
        }
        foreach ($key in $keys) {
            if ($Budget -and $Budget.Exhausted) { break }
            if ($count -ge 100) {
                if (-not $capWarned -and $Warnings) {
                    $Warnings.Add('GOG scan stopped after 100 entries (bounded read-only scan).')
                    $capWarned = $true
                }
                break
            }
            $count++
            try {
                $props = Get-ItemProperty -LiteralPath $key.PSPath -ErrorAction Stop
                $gamePath = ''
                $gameName = ''
                $gameId = [string]$key.PSChildName
                if ($props.PSObject.Properties['path'] -and $props.path) { $gamePath = [string]$props.path }
                if ($props.PSObject.Properties['gameName'] -and $props.gameName) { $gameName = [string]$props.gameName }
                if ([string]::IsNullOrWhiteSpace($gamePath)) { continue }
                $gamePath = $gamePath.Replace('/', '\')
                if (-not (Test-Path -LiteralPath $gamePath -PathType Container)) { continue }
                $cands = @(Find-DxvkGamesInFolder -Root $gamePath -Source 'GOG' -ContainerName $gameName -MaxDepth 5 -MaxFiles 100 -Budget $Budget -Warnings $Warnings)
                $best = Select-DxvkBestCandidate -Candidates $cands
                if ($best) {
                    $best.metadata = @{ source = 'GOG'; gameId = $gameId; gameName = $gameName }
                    $out.Add($best)
                }
            } catch { continue }
        }
    }
    return @($out.ToArray())
}

function Get-DxvkRunningGameCandidates {
    param([hashtable]$Budget = $null, $Warnings = $null)
    $out = New-Object System.Collections.Generic.List[object]
    $seen = New-Object 'System.Collections.Generic.HashSet[string]' ([System.StringComparer]::OrdinalIgnoreCase)
    $procs = @()
    try { $procs = @(Get-Process -ErrorAction SilentlyContinue) } catch { return @() }
    $checked = 0
    foreach ($p in $procs) {
        if ($checked -ge 120) { break }
        if ($Budget -and $Budget.Exhausted) { break }
        $path = ''
        try {
            if ($p.PSObject.Properties['Path'] -and $p.Path) { $path = [string]$p.Path }
        } catch { $path = '' }
        if ([string]::IsNullOrWhiteSpace($path)) {
            try { $path = [string]$p.MainModule.FileName } catch { $path = '' }
        }
        if ([string]::IsNullOrWhiteSpace($path) -or $path -notmatch '\.exe$') { continue }
        try { $full = Get-DxvkNormalizedPath -Path $path } catch { continue }
        if (-not $seen.Add($full)) { continue }
        if ($env:SystemRoot -and (Test-DxvkPathWithin -Path $full -Parent $env:SystemRoot)) { continue }
        if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { continue }
        $checked++
        if ($Budget) {
            if ($Budget.Inspected -ge $Budget.Max) { $Budget.Exhausted = $true; break }
            $Budget.Inspected = [int]$Budget.Inspected + 1
        }
        $pe = Get-DxvkPeInfo -Path $full
        if (-not $pe.isPe -or @($pe.apis).Count -eq 0) { continue }
        $cand = New-DxvkGameCandidate -ExePath $full -Source 'RunningProcess' -PeInfo $pe
        if ($cand) {
            $cand.metadata = @{ source = 'RunningProcess'; processName = [string]$p.ProcessName }
            $out.Add($cand)
        }
    }
    return @($out.ToArray())
}

function Add-DxvkCandidateToMap {
    param([hashtable]$Map, $Candidate)
    if (-not $Map -or -not $Candidate) { return }
    $key = ([string]$Candidate.exePath).ToLowerInvariant()
    if (-not $Map.ContainsKey($key)) {
        $Map[$key] = $Candidate
        return
    }
    $existing = $Map[$key]
    $combined = New-Object System.Collections.Generic.List[string]
    foreach ($s in @($existing.sources)) {
        if ($s -and -not $combined.Contains([string]$s)) { $combined.Add([string]$s) }
    }
    foreach ($s in @($Candidate.sources)) {
        if ($s -and -not $combined.Contains([string]$s)) { $combined.Add([string]$s) }
    }
    $existing.sources = @($combined.ToArray())
}

function Get-DxvkGameScan {
    param(
        [string]$Path = '',
        [int]$MaxExeProbe = 1000
    )
    if (-not [string]::IsNullOrWhiteSpace($Path)) {
        return (Get-DxvkManualScan -Path $Path)
    }
    $warnings = New-Object System.Collections.Generic.List[string]
    $sources = New-Object System.Collections.Generic.List[string]
    $map = @{}
    $budget = @{ Inspected = 0; Max = [Math]::Max(50, $MaxExeProbe); Exhausted = $false }
    foreach ($srcName in @('Steam', 'Epic', 'GOG', 'RunningProcess')) {
        $sources.Add($srcName)
        try {
            $found = @()
            switch ($srcName) {
                'Steam' { $found = @(Get-DxvkSteamCandidates -Budget $budget -Warnings $warnings) }
                'Epic' { $found = @(Get-DxvkEpicCandidates -Budget $budget -Warnings $warnings) }
                'GOG' { $found = @(Get-DxvkGogCandidates -Budget $budget -Warnings $warnings) }
                'RunningProcess' { $found = @(Get-DxvkRunningGameCandidates -Budget $budget -Warnings $warnings) }
            }
            foreach ($cand in $found) { Add-DxvkCandidateToMap -Map $map -Candidate $cand }
        } catch {
            $warnings.Add("$srcName scan skipped: $($_.Exception.Message)")
        }
    }
    if ($budget.Exhausted) {
        $warnings.Add("Executable probe budget of $($budget.Max) files was reached; remaining folders were skipped.")
    }
    $games = @($map.Values | Sort-Object `
        @{ Expression = { [string]$_.name }; Ascending = $true }, `
        @{ Expression = { [string]$_.exePath }; Ascending = $true })
    return (New-DxvkScanReport -Games $games -Warnings @($warnings.ToArray()) -SourcesUsed @($sources.ToArray()))
}

function Format-DxvkGameScanReport {
    param($Report)
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Report) { return @('No DXVK game scan report available.') }
    $lines.Add('RIGKIT DXVK Game Scan (read-only)')
    $sourcesText = if (@($Report.sourcesUsed).Count -gt 0) { @($Report.sourcesUsed) -join ', ' } else { 'none' }
    $lines.Add("Sources: $sourcesText")
    if ($Report.requestedPath) { $lines.Add("Requested path: $($Report.requestedPath)") }
    $lines.Add("Games found: $($Report.count)")
    $idx = 1
    foreach ($g in @($Report.games)) {
        if (-not $g) { continue }
        $apiText = if (@($g.apis).Count -gt 0) { @($g.apis) -join ', ' } else { 'none detected' }
        $archText = if ($g.architecture) { [string]$g.architecture } else { 'unknown' }
        $supportText = if ($g.dxvkSupported) { 'DXVK scope OK (DX9/DX10/DX11)' } elseif ($g.dx12Warning) { 'UNSUPPORTED: DX12 detected' } else { 'unsupported / no Direct3D detected' }
        $lines.Add('')
        $lines.Add("[$idx] $($g.name)")
        $lines.Add("    EXE: $($g.exePath)")
        $lines.Add("    Architecture: $archText | APIs: $apiText | $supportText")
        $srcText = if (@($g.sources).Count -gt 0) { @($g.sources) -join ', ' } else { 'unknown' }
        $lines.Add("    Source: $srcText | Detection: $($g.detectionSource)")
        if ($g.bootstrapNote) { $lines.Add("    Bootstrap handling: $($g.bootstrapNote)") }
        if ($g.warning) { $lines.Add("    Warning: $($g.warning)") }
        $idx++
    }
    if (@($Report.warnings).Count -gt 0) {
        $lines.Add('')
        $lines.Add('Scan notes:')
        foreach ($w in @($Report.warnings)) { if ($w) { $lines.Add("  - $w") } }
    }
    return @($lines.ToArray())
}

# ==============================================================================
# Install plan, preview, conflict checks, and transactional install
# ==============================================================================
function Test-DxvkAllowedWrapperName {
    param([string]$Name)
    $n = ([string]$Name).Trim().ToLowerInvariant()
    return ($n -in @('d3d9.dll', 'd3d10core.dll', 'd3d11.dll', 'dxgi.dll', 'dxvk.conf'))
}

function Test-DxvkSafeGameDir {
    param([string]$Directory)
    if ([string]::IsNullOrWhiteSpace($Directory)) { return $false }
    try { $full = Get-DxvkNormalizedPath -Path $Directory } catch { return $false }
    if (-not $full -or $full.Length -le 3) { return $false }
    if (-not [string]::IsNullOrWhiteSpace($env:SystemRoot)) {
        if (Test-DxvkPathWithin -Path $full -Parent $env:SystemRoot) { return $false }
        foreach ($sysDir in @((Join-Path $env:SystemRoot 'System32'), (Join-Path $env:SystemRoot 'SysWOW64'))) {
            if (Test-DxvkPathWithin -Path $full -Parent $sysDir) { return $false }
        }
    }
    return $true
}

function Get-DxvkDeployFileNames {
    param([string[]]$Apis = @(), [string]$Architecture = '')
    if ($Architecture -notin @('x64', 'x86')) { return @() }
    $list = New-Object System.Collections.Generic.List[string]
    $apiSet = @($Apis | Where-Object { $_ })
    if ($apiSet -contains 'DX9') { $list.Add('d3d9.dll') }
    if ($apiSet -contains 'DX10') {
        $list.Add('d3d10core.dll')
        $list.Add('dxgi.dll')
    }
    if ($apiSet -contains 'DX11') {
        $list.Add('d3d11.dll')
        $list.Add('dxgi.dll')
    }
    $unique = New-Object System.Collections.Generic.List[string]
    foreach ($name in $list) {
        if (-not $unique.Contains($name)) { $unique.Add($name) }
    }
    return @($unique.ToArray())
}

function ConvertTo-DxvkLodBiasValue {
    param([string]$Value = '0.0')
    $text = ([string]$Value).Trim()
    if ($text.StartsWith('+')) { $text = $text.Substring(1).Trim() }
    if ($text -notmatch '^(?:\d+(?:\.\d+)?|\.\d+)$') {
        throw 'DXVK texture LOD bias must be a decimal number between 0.0 and 1.0.'
    }
    $parsed = [decimal]0
    if (-not [decimal]::TryParse($text, [System.Globalization.NumberStyles]::AllowDecimalPoint, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsed)) {
        throw 'DXVK texture LOD bias could not be parsed.'
    }
    if ($parsed -lt 0 -or $parsed -gt 1) {
        throw 'DXVK texture LOD bias must be between 0.0 and 1.0. DXVK supports -2.0 to 1.0, but RIGKIT limits this control to positive softening from 0.0 to 1.0.'
    }
    return [decimal]::Round($parsed, 2)
}

function Format-DxvkLodBiasValue {
    param([decimal]$Value = 0)
    $rounded = [decimal]::Round($Value, 2)
    if ($rounded -lt 0 -or $rounded -gt 1) {
        throw 'DXVK texture LOD bias must be between 0.0 and 1.0.'
    }
    return [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '{0:0.00}', $rounded)
}

function Get-DxvkLodBiasDisplay {
    param([decimal]$Value = 0)
    $text = Format-DxvkLodBiasValue -Value $Value
    if ($Value -gt 0) { return "+$text" }
    return "$text (default)"
}

function Get-DxvkConfigFileContent {
    param(
        [string]$LodBias = '0.0',
        [string[]]$Apis = @()
    )
    $lod = ConvertTo-DxvkLodBiasValue -Value $LodBias
    $lodText = Format-DxvkLodBiasValue -Value $lod
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('# RIGKIT Color LOD Lab (Experimental) - generated per game')
    if ($lod -gt 0) {
        $lines.Add("# Optional DXVK texture LOD bias: +$lodText. Positive values reduce texture detail.")
        $lines.Add('# DXVK supported range is -2.0 to 1.0. RIGKIT limits this setting to 0.0 to +1.0.')
        $apiList = @($Apis | Where-Object { $_ })
        if ($apiList -contains 'DX9') {
            $lines.Add("d3d9.samplerLodBias = $lodText")
        }
        if (($apiList -contains 'DX10') -or ($apiList -contains 'DX11') -or (@($apiList).Count -eq 0)) {
            $lines.Add("d3d11.samplerLodBias = $lodText")
        }
    } else {
        $lines.Add('# Default DXVK texture LOD bias remains 0.0.')
        $lines.Add('# No samplerLodBias override is written at 0.0.')
    }
    $lines.Add('# Optional DXVK settings reference: https://github.com/doitsujin/dxvk/wiki')
    return (($lines.ToArray() -join "`r`n") + "`r`n")
}

function Test-DxvkGameRunning {
    param([string]$TargetExe)
    if ([string]::IsNullOrWhiteSpace($TargetExe)) { return $false }
    try { $full = Get-DxvkNormalizedPath -Path $TargetExe } catch { return $false }
    $baseName = [System.IO.Path]::GetFileNameWithoutExtension($full)
    if ([string]::IsNullOrWhiteSpace($baseName)) { return $false }
    $procs = @()
    try { $procs = @(Get-Process -Name $baseName -ErrorAction SilentlyContinue) } catch { return $false }
    foreach ($p in $procs) {
        if (-not $p) { continue }
        $path = ''
        try {
            if ($p.PSObject.Properties['Path'] -and $p.Path) { $path = [string]$p.Path }
        } catch { $path = '' }
        if ([string]::IsNullOrWhiteSpace($path)) {
            try { $path = [string]$p.MainModule.FileName } catch { $path = '' }
        }
        if ([string]::IsNullOrWhiteSpace($path)) {
            return $true
        }
        try {
            if ((Get-DxvkNormalizedPath -Path $path) -ieq $full) { return $true }
        } catch { }
    }
    return $false
}

function New-DxvkInstallPlan {
    param(
        $Game,
        $Package = $null,
        $Probe = $null,
        [string]$LodBias = '0.0'
    )
    if (-not $Game -or -not $Game.PSObject.Properties['exePath'] -or [string]::IsNullOrWhiteSpace([string]$Game.exePath)) {
        throw 'A game target is required.'
    }
    try { $exe = Get-DxvkNormalizedPath -Path ([string]$Game.exePath) } catch { throw 'Invalid game executable path.' }
    if (-not (Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Game executable not found: $exe" }
    $targetDir = Split-Path -Parent $exe
    $gameName = if ($Game.PSObject.Properties['name'] -and $Game.name) { [string]$Game.name } else { [System.IO.Path]::GetFileNameWithoutExtension($exe) }
    $lodValue = ConvertTo-DxvkLodBiasValue -Value $LodBias
    $lodText = Format-DxvkLodBiasValue -Value $lodValue
    $pe = Get-DxvkPeInfo -Path $exe
    $apis = @($pe.apis | Where-Object { $_ })
    $supported = @($apis | Where-Object { $_ -in @('DX9', 'DX10', 'DX11') })
    $unsupported = @($apis | Where-Object { $_ -eq 'DX12' })
    $arch = if ($pe.is64Bit) { 'x64' } elseif ($pe.isPe) { 'x86' } else { '' }
    $cacheArch = if ($pe.is64Bit) { 'x64' } elseif ($pe.isPe) { 'x32' } else { '' }

    $blockers = New-Object System.Collections.Generic.List[string]
    $warnings = New-Object System.Collections.Generic.List[string]

    if (-not $pe.isPe) {
        $blockers.Add("Target is not a valid PE executable: $($pe.error)")
    } else {
        if ($unsupported.Count -gt 0) {
            $warnings.Add('DX12 detected: DXVK supports DX9, DX10, and DX11 only. DX12 mode is unsupported and RIGKIT does not use VKD3D-Proton.')
        }
        if ($supported.Count -eq 0) {
            if ($unsupported.Count -gt 0) {
                $blockers.Add('DX12 target is not supported. DXVK handles DX9, DX10, and DX11 only; VKD3D-Proton is not used.')
            } else {
                $blockers.Add('No DX9, DX10, or DX11 usage was detected in the target executable.')
            }
        }
        if (-not $arch) { $blockers.Add('Could not determine target executable architecture.') }
        if ($pe.detectionSource -eq 'strings') {
            $warnings.Add('Direct3D usage was detected by bounded string fallback, not PE import scan. Verify this target before installing.')
        }
    }
    if (-not (Test-DxvkSafeGameDir -Directory $targetDir)) {
        $blockers.Add('Refusing to write into a system directory. System32, SysWOW64, and the Windows folder are always blocked.')
    }
    if (Test-DxvkGameRunning -TargetExe $exe) {
        $blockers.Add('The game executable is currently running. Close the game before installing.')
    }
    $activeManifest = Get-DxvkActiveManifestForDir -Directory $targetDir
    if ($activeManifest) {
        $blockers.Add('A RIGKIT DXVK wrapper manifest is already active for this folder. Restore it before installing again.')
    }

    $cfg = Get-DxvkConfig
    if (-not $Probe) { $Probe = Get-DxvkVulkanProbe }
    $compat = @()
    $compatReason = ''
    $selectedDevice = ''
    if ($Package) {
        $matchPkg = @($cfg.packages | Where-Object { $_.version -eq [string]$Package.version } | Select-Object -First 1)
        if ($matchPkg.Count -eq 0) {
            $blockers.Add("Selected DXVK package '$($Package.version)' is not in the pinned config.")
            $Package = $null
        } else {
            $Package = $matchPkg[0]
        }
    } else {
        $sel = Select-DxvkCompatiblePackage -Probe $Probe -Packages $cfg.packages
        $compat = @($sel.compatibility)
        $Package = $sel.package
        $compatReason = [string]$sel.reason
        $selectedDevice = [string]$sel.deviceName
        if (-not $Package) {
            $blockers.Add("No compatible pinned DXVK package found. $compatReason")
        }
    }
    if ($compat.Count -eq 0) {
        $compat = @(Get-DxvkPackageCompatibility -Probe $Probe -Packages $cfg.packages)
    }
    if ($Package) {
        $compatMatch = @($compat | Where-Object { $_.version -eq [string]$Package.version } | Select-Object -First 1)
        if ($compatMatch.Count -gt 0) {
            $compatReason = [string]$compatMatch[0].reason
            $selectedDevice = [string]$compatMatch[0].deviceName
            if (-not $compatMatch[0].compatible) {
                $blockers.Add("DXVK $($Package.version) is not compatible with this Vulkan device: $($compatMatch[0].reason)")
            }
        }
    }

    if ($Package) {
        $cache = Test-DxvkPackageCache -Package $Package
    } else {
        $cache = [pscustomobject][ordered]@{
            ready = $false; path = ''; missing = @(); hashMismatches = @(); licensePresent = $false; metadataPresent = $false; reason = 'No DXVK package selected.'
        }
    }

    $fileNames = New-Object System.Collections.Generic.List[string]
    if ($arch -and $supported.Count -gt 0) {
        foreach ($n in @(Get-DxvkDeployFileNames -Apis $supported -Architecture $arch)) { $fileNames.Add($n) }
        $fileNames.Add('dxvk.conf')
    }
    $required = New-Object System.Collections.Generic.List[object]
    $conflicts = New-Object System.Collections.Generic.List[object]
    $cacheFileMissing = $false
    foreach ($name in $fileNames) {
        $dest = Join-Path $targetDir $name
        if ($name -eq 'dxvk.conf') {
            $sourceType = 'generated'
            $sourcePath = ''
            $sourceReady = $true
        } else {
            $sourceType = 'cache'
            $sourcePath = ''
            if ($Package -and $cache.path -and $cacheArch) {
                $sourcePath = Join-Path (Join-Path $cache.path $cacheArch) $name
            }
            $sourceReady = [bool]($sourcePath -and (Test-Path -LiteralPath $sourcePath -PathType Leaf))
            if (-not $sourceReady) { $cacheFileMissing = $true }
        }
        $required.Add([pscustomobject][ordered]@{
            name = $name
            sourceType = $sourceType
            sourcePath = $sourcePath
            destinationPath = $dest
            isCacheReady = [bool]$sourceReady
        })
        if (Test-Path -LiteralPath $dest) {
            $isDir = Test-Path -LiteralPath $dest -PathType Container
            $isReparse = $false
            $size = 0
            $hash = ''
            if (-not $isDir) {
                $fi = Get-Item -LiteralPath $dest -ErrorAction SilentlyContinue
                if ($fi) {
                    $size = [int64]$fi.Length
                    $isReparse = (($fi.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0)
                }
                $hash = Get-DxvkFileSha256 -Path $dest
            }
            if ($isReparse) {
                $blockers.Add("Existing $name is a reparse point. RIGKIT refuses to overwrite it.")
            } elseif ($isDir) {
                $blockers.Add("Existing $name is a directory, not a file. RIGKIT refuses to replace it.")
            }
            $conflicts.Add([pscustomobject][ordered]@{
                name = $name
                path = $dest
                isDirectory = [bool]$isDir
                isReparsePoint = [bool]$isReparse
                sizeBytes = $size
                sha256 = $hash
            })
        }
    }
    if ($Package -and $cache.ready) {
        foreach ($rf in $required) {
            if ($rf.sourceType -eq 'cache' -and -not $rf.isCacheReady) {
                $blockers.Add("Cached DXVK file is missing for $($rf.name). Re-download the package after explicit consent.")
            }
        }
    }
    foreach ($other in @('d3d9.dll', 'd3d10core.dll', 'd3d11.dll', 'dxgi.dll')) {
        if (-not $fileNames.Contains($other) -and (Test-Path -LiteralPath (Join-Path $targetDir $other) -PathType Leaf)) {
            $warnings.Add("Existing $other is present and will be left untouched.")
        }
    }

    $warnings.Add('DXVK on Windows is experimental and not officially supported by the DXVK project.')
    $warnings.Add('Overlays (Steam, Discord, RTSS, MSI Afterburner, Game Bar) can conflict with DXVK.')
    $warnings.Add('Borderless or windowed fullscreen mode is preferred; exclusive fullscreen can behave badly.')
    $warnings.Add('Anti-cheat and online game policies may be affected. Check the game policy before use.')
    $warnings.Add('Fan launchers or game updates may replace or wipe wrapper files.')
    if ($lodValue -gt 0) {
        $warnings.Add("DXVK texture LOD bias will be +$lodText in generated dxvk.conf (positive reduces texture detail). DXVK supported range is -2.0 to 1.0; RIGKIT offers 0.0 to +1.0. Results vary by game and no FPS gain is promised.")
        $warnings.Add('DXVK texture LOD bias is applied only through DXVK. It is not AMD LodAdj and does not change system folders.')
    } else {
        $warnings.Add('Texture LOD bias stays at the DXVK default 0.0. No FPS gain is promised.')
    }
    $warnings.Add('Files are placed only in the selected game folder. RIGKIT never writes DXVK files to System32 or SysWOW64.')

    $needsDownload = [bool]($Package -and ((-not $cache.ready) -or $cacheFileMissing))
    $canInstall = [bool]($blockers.Count -eq 0)
    return [pscustomobject][ordered]@{
        kind = 'RigKitDxvkInstallPlan'
        game = $Game
        gameName = $gameName
        targetExe = $exe
        targetDir = $targetDir
        architecture = $arch
        apis = @($apis)
        supportedApis = @($supported)
        unsupportedApis = @($unsupported)
        package = $Package
        selectedDevice = $selectedDevice
        compatibility = @($compat)
        compatibilityReason = $compatReason
        probe = $Probe
        lodBias = $lodText
        lodBiasEnabled = [bool]($lodValue -gt 0)
        cache = $cache
        requiredFiles = @($required.ToArray())
        conflicts = @($conflicts.ToArray())
        warnings = @($warnings.ToArray())
        blockers = @($blockers.ToArray())
        canInstall = $canInstall
        needsDownload = $needsDownload
        requiresOverwrite = [bool]($conflicts.Count -gt 0)
        readyToInstall = [bool]($canInstall -and -not $needsDownload)
        activeManifest = $activeManifest
    }
}

function Format-DxvkInstallPlan {
    param($Plan)
    $lines = New-Object System.Collections.Generic.List[string]
    if (-not $Plan) { return @('No DXVK install plan available.') }
    $lines.Add('RIGKIT DXVK Wrapper Preview (read-only)')
    $lines.Add("Target: $($Plan.gameName)")
    $lines.Add("EXE: $($Plan.targetExe)")
    $lines.Add("Folder: $($Plan.targetDir)")
    $apiText = if (@($Plan.apis).Count -gt 0) { @($Plan.apis) -join ', ' } else { 'none detected' }
    $archText = if ($Plan.architecture) { [string]$Plan.architecture } else { 'unknown' }
    $lines.Add("Architecture: $archText | Detected APIs: $apiText")
    $planLod = if ($Plan.PSObject.Properties['lodBias'] -and $Plan.lodBias -ne $null) { [string]$Plan.lodBias } else { '0.0' }
    $planLodValue = [decimal]0
    try { $planLodValue = ConvertTo-DxvkLodBiasValue -Value $planLod } catch { $planLodValue = [decimal]0 }
    $planLodText = Format-DxvkLodBiasValue -Value $planLodValue
    $lodSummary = if ($planLodValue -gt 0) { "+$planLodText (DXVK samplerLodBias)" } else { '0.00 (DXVK default)' }
    $lines.Add("Texture LOD bias: $lodSummary")
    if ($Plan.package) {
        $deviceSuffix = if ($Plan.selectedDevice) { " | Device: $($Plan.selectedDevice)" } else { '' }
        $lines.Add("Package: DXVK $($Plan.package.version)$deviceSuffix")
        $lines.Add("Source: $($Plan.package.downloadUrl)")
        $lines.Add("SHA256: $($Plan.package.sha256)")
    } else {
        $lines.Add('Package: none selected')
        if ($Plan.compatibilityReason) { $lines.Add("Reason: $($Plan.compatibilityReason)") }
    }
    if ($Plan.package) {
        if ($Plan.cache.ready) {
            $lines.Add("Cache: READY at $($Plan.cache.path)")
        } else {
            $lines.Add("Cache: MISSING at $($Plan.cache.path) - download required after explicit consent")
            if ($Plan.cache.reason) { $lines.Add("Cache note: $($Plan.cache.reason)") }
        }
    }
    if (@($Plan.requiredFiles).Count -gt 0) {
        $lines.Add('Files to place in the game folder:')
        foreach ($rf in @($Plan.requiredFiles)) {
            $targetName = [System.IO.Path]::GetFileName([string]$rf.destinationPath)
            $conflict = @($Plan.conflicts | Where-Object { $_.name -ieq $rf.name }).Count -gt 0
            $conflictTag = if ($conflict) { ' [CONFLICT - needs OVERWRITE approval]' } else { '' }
            if ($rf.sourceType -eq 'generated') {
                $genNote = if ($planLodValue -gt 0) { "generated config (DXVK texture LOD bias +$planLodText)" } else { 'generated config (default LOD 0.0)' }
                $lines.Add("  $targetName <- $genNote$conflictTag")
            } else {
                $srcText = if ($rf.sourcePath) { [string]$rf.sourcePath } else { '<cache missing>' }
                $lines.Add("  $targetName <- $srcText$conflictTag")
            }
        }
    } else {
        $lines.Add('Files to place: none (target is not supported yet)')
    }
    if (@($Plan.conflicts).Count -gt 0) {
        $lines.Add('Existing-file conflicts (refused by default):')
        foreach ($c in @($Plan.conflicts)) {
            $kind = if ($c.isDirectory) { 'directory' } else { 'file' }
            $sizeText = if ($c.isDirectory) { '' } else { " ($($c.sizeBytes) bytes)" }
            $lines.Add("  $($c.name) already exists as $kind$sizeText at $($c.path)")
        }
    } else {
        $lines.Add('Existing-file conflicts: none')
    }
    if (@($Plan.blockers).Count -gt 0) {
        $lines.Add('Blocked:')
        foreach ($b in @($Plan.blockers)) { $lines.Add("  - $b") }
    }
    if (@($Plan.warnings).Count -gt 0) {
        $lines.Add('Warnings:')
        foreach ($w in @($Plan.warnings)) { $lines.Add("  - $w") }
    }
    $lines.Add('Preview only: nothing was downloaded and no game files were changed.')
    return @($lines.ToArray())
}

function Get-DxvkSafeSlug {
    param([string]$Text, [string]$Fallback = 'game')
    $s = ([string]$Text -replace '[^A-Za-z0-9._-]+', '_').Trim('_', '.', '-')
    if (-not $s) { $s = $Fallback }
    if ($s.Length -gt 40) { $s = $s.Substring(0, 40).TrimEnd('_', '.', '-') }
    if (-not $s) { $s = 'game' }
    return $s
}

function Invoke-DxvkInstall {
    param(
        $Plan,
        [switch]$Approved,
        [string]$ConfirmToken = '',
        [switch]$AllowOverwrite
    )
    $report = [ordered]@{
        ok = $false
        error = ''
        manifestPath = ''
        targetExe = ''
        targetDir = ''
        packageVersion = ''
        lodBias = ''
        filesWritten = 0
        backedUp = 0
        results = @()
    }
    $written = New-Object System.Collections.Generic.List[object]
    $backupDir = ''
    try {
        if (-not $Approved) { throw 'Install refused: the explicit -Approved switch is required.' }
        if (([string]$ConfirmToken).Trim().ToUpperInvariant() -ne 'DXVK') {
            throw 'Install refused: typed DXVK confirmation is required.'
        }
        if (-not $Plan -or -not $Plan.PSObject.Properties['kind'] -or [string]$Plan.kind -ne 'RigKitDxvkInstallPlan') {
            throw 'Install refused: a valid preview plan is required.'
        }
        if (-not $Plan.package) { throw 'Install refused: the preview plan has no compatible DXVK package.' }
        $cfg = Get-DxvkConfig
        $pkgMatch = @($cfg.packages | Where-Object { $_.version -eq [string]$Plan.package.version } | Select-Object -First 1)
        if ($pkgMatch.Count -eq 0) {
            throw "Install refused: package '$($Plan.package.version)' is not in the pinned catalog."
        }
        $probe = if ($Plan.PSObject.Properties['probe'] -and $Plan.probe) { $Plan.probe } else { Get-DxvkVulkanProbe }
        $planLod = if ($Plan.PSObject.Properties['lodBias'] -and $Plan.lodBias -ne $null) { [string]$Plan.lodBias } else { '0.0' }
        $fresh = New-DxvkInstallPlan -Game $Plan.game -Package $pkgMatch[0] -Probe $probe -LodBias $planLod
        $report.targetExe = [string]$fresh.targetExe
        $report.targetDir = [string]$fresh.targetDir
        if ($fresh.package) { $report.packageVersion = [string]$fresh.package.version }
        $report.lodBias = [string]$fresh.lodBias
        if (-not $fresh.canInstall) {
            throw "Install refused: $(@($fresh.blockers) -join '; ')"
        }
        if ($fresh.needsDownload) {
            throw 'Install refused: the DXVK package is not cached. Explicit download consent is required before installing.'
        }
        if (@($fresh.conflicts).Count -gt 0 -and -not $AllowOverwrite) {
            throw 'Install refused: existing wrapper file(s) would be overwritten. Explicit overwrite approval is required.'
        }
        foreach ($rf in @($fresh.requiredFiles)) {
            if (-not (Test-DxvkAllowedWrapperName -Name ([System.IO.Path]::GetFileName([string]$rf.destinationPath)))) {
                throw "Install refused: unexpected wrapper file name '$($rf.destinationPath)'."
            }
            if (-not (Test-DxvkPathWithin -Path ([string]$rf.destinationPath) -Parent ([string]$fresh.targetDir))) {
                throw 'Install refused: a destination path escaped the selected game folder.'
            }
        }

        $root = Get-DxvkRoot
        $backupRoot = Get-DxvkBackupDir
        if (-not (Test-Path -LiteralPath $backupRoot -PathType Container)) {
            New-Item -ItemType Directory -Path $backupRoot -Force | Out-Null
        }
        $slug = Get-DxvkSafeSlug -Text ([string]$fresh.gameName) -Fallback ([System.IO.Path]::GetFileNameWithoutExtension([string]$fresh.targetExe))
        $ts = Get-Date -Format 'yyyyMMdd_HHmmss'
        $manifestPath = Join-Path $backupRoot "${slug}_${ts}.json"
        $suffix = 2
        while (Test-Path -LiteralPath $manifestPath) {
            $manifestPath = Join-Path $backupRoot "${slug}_${ts}_${suffix}.json"
            $suffix++
        }
        $backupMap = @{}
        $backupLeaf = [System.IO.Path]::GetFileNameWithoutExtension($manifestPath) + '_files'
        if (@($fresh.conflicts).Count -gt 0) {
            $backupDir = Join-Path $backupRoot $backupLeaf
            New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
            foreach ($c in @($fresh.conflicts)) {
                if (-not (Test-DxvkAllowedWrapperName -Name ([string]$c.name))) {
                    throw "Install refused: unexpected conflict file '$($c.name)'."
                }
                if ($c.isDirectory) { throw "Install refused: '$($c.name)' is a directory, not a file." }
                if ($c.isReparsePoint) { throw "Install refused: '$($c.name)' is a reparse point." }
                $backupDest = Join-Path $backupDir ([string]$c.name)
                Copy-Item -LiteralPath ([string]$c.path) -Destination $backupDest -Force -ErrorAction Stop
                if (-not (Test-Path -LiteralPath $backupDest -PathType Leaf)) {
                    throw "Could not back up existing '$($c.name)'."
                }
                $backupMap[[string]$c.name] = $backupDest
                $report.backedUp = [int]$report.backedUp + 1
            }
        }

        $fileEntries = New-Object System.Collections.Generic.List[object]
        $resultList = New-Object System.Collections.Generic.List[object]
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        foreach ($rf in @($fresh.requiredFiles)) {
            $name = [string]$rf.name
            $destPath = [string]$rf.destinationPath
            $isConflict = @($fresh.conflicts | Where-Object { $_.name -ieq $name }).Count -gt 0
            $action = if ($isConflict) { 'replaced' } else { 'added' }
            $backupPath = ''
            $backupRel = ''
            $origHash = ''
            $origSize = [int64]0
            if ($isConflict) {
                $backupPath = [string]$backupMap[$name]
                $origHash = Get-DxvkFileSha256 -Path $backupPath
                $origSize = [int64](Get-Item -LiteralPath $backupPath -ErrorAction Stop).Length
                $backupRel = "Backups\Dxvk\$backupLeaf\$name"
            }
            if ($rf.sourceType -eq 'cache') {
                $srcPath = [string]$rf.sourcePath
                if (-not (Test-Path -LiteralPath $srcPath -PathType Leaf)) {
                    throw "Cached wrapper file is missing: $srcPath"
                }
                Copy-Item -LiteralPath $srcPath -Destination $destPath -Force -ErrorAction Stop
            } else {
                [System.IO.File]::WriteAllText($destPath, (Get-DxvkConfigFileContent -LodBias ([string]$fresh.lodBias) -Apis @($fresh.supportedApis)), $utf8)
            }
            $newHash = Get-DxvkFileSha256 -Path $destPath
            $newSize = [int64](Get-Item -LiteralPath $destPath -ErrorAction Stop).Length
            $written.Add([pscustomobject]@{ name = $name; destinationPath = $destPath; action = $action; backupPath = $backupPath })
            $fileEntries.Add([pscustomobject][ordered]@{
                name = $name
                action = $action
                installedSha256 = $newHash
                installedSizeBytes = $newSize
                originalSha256 = $origHash
                originalSizeBytes = $origSize
                backupFile = $backupRel
            })
            $resultList.Add([pscustomobject][ordered]@{ name = $name; action = $action; ok = $true; sizeBytes = $newSize })
            $report.filesWritten = [int]$report.filesWritten + 1
        }

        $manifest = [pscustomobject][ordered]@{
            kind = 'RigKitDxvkManifest'
            schemaVersion = 1
            gameName = [string]$fresh.gameName
            targetExe = [string]$fresh.targetExe
            targetDir = [string]$fresh.targetDir
            architecture = [string]$fresh.architecture
            apis = @($fresh.supportedApis)
            packageVersion = [string]$fresh.package.version
            packageSha256 = [string]$fresh.package.sha256
            lodBias = [string]$fresh.lodBias
            installedAt = (Get-Date).ToString('o')
            installedBy = 'RIGKIT v4.0.0'
            uninstalled = $false
            uninstalledAt = ''
            files = @($fileEntries.ToArray())
        }
        [System.IO.File]::WriteAllText($manifestPath, ($manifest | ConvertTo-Json -Depth 8), $utf8)
        $report.ok = $true
        $report.manifestPath = $manifestPath
        $report.results = @($resultList.ToArray())
        Write-DxvkLog "Installed DXVK $($fresh.package.version) into $($fresh.targetDir) for $($fresh.gameName); lodBias=$($fresh.lodBias); manifest $manifestPath; files=$($fileEntries.Count); backedUp=$($report.backedUp)"
        return [pscustomobject]$report
    } catch {
        $err = $_.Exception.Message
        $rollbackOk = $true
        for ($i = $written.Count - 1; $i -ge 0; $i--) {
            $w = $written[$i]
            try {
                if ($w.action -eq 'replaced' -and $w.backupPath -and (Test-Path -LiteralPath $w.backupPath -PathType Leaf)) {
                    Copy-Item -LiteralPath $w.backupPath -Destination $w.destinationPath -Force -ErrorAction Stop
                } elseif ($w.action -eq 'added') {
                    if (Test-Path -LiteralPath $w.destinationPath) {
                        Remove-Item -LiteralPath $w.destinationPath -Force -ErrorAction Stop
                    }
                }
            } catch {
                $rollbackOk = $false
                Write-DxvkLog "Rollback warning for $($w.name): $($_.Exception.Message)"
            }
        }
        if ($backupDir -and (Test-Path -LiteralPath $backupDir)) {
            if ($rollbackOk) {
                Remove-Item -LiteralPath $backupDir -Recurse -Force -ErrorAction SilentlyContinue
            } else {
                Write-DxvkLog "Rollback incomplete; original backup files kept at $backupDir"
            }
        }
        $report.ok = $false
        $report.error = $err
        Write-DxvkLog "Install failed: $err"
        return [pscustomobject]$report
    }
}

# ==============================================================================
# Manifests, restore/uninstall, and read-only status reports
# ==============================================================================
function Get-DxvkManifestList {
    param([switch]$IncludeUninstalled)
    $dir = Get-DxvkBackupDir
    $out = New-Object System.Collections.Generic.List[object]
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) { return @() }
    $files = @()
    try {
        $files = @(Get-ChildItem -LiteralPath $dir -Filter '*.json' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    } catch { return @() }
    foreach ($f in $files) {
        try {
            $m = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch { continue }
        if (-not $m -or -not $m.PSObject.Properties['kind'] -or [string]$m.kind -ne 'RigKitDxvkManifest') { continue }
        $uninstalled = $false
        if ($m.PSObject.Properties['uninstalled']) { $uninstalled = [bool]$m.uninstalled }
        if (-not $IncludeUninstalled -and $uninstalled) { continue }
        $out.Add([pscustomobject][ordered]@{
            manifestPath = $f.FullName
            manifest = $m
            active = (-not $uninstalled)
            gameName = if ($m.PSObject.Properties['gameName']) { [string]$m.gameName } else { '' }
            targetExe = if ($m.PSObject.Properties['targetExe']) { [string]$m.targetExe } else { '' }
            targetDir = if ($m.PSObject.Properties['targetDir']) { [string]$m.targetDir } else { '' }
            packageVersion = if ($m.PSObject.Properties['packageVersion']) { [string]$m.packageVersion } else { '' }
            installedAt = if ($m.PSObject.Properties['installedAt']) { [string]$m.installedAt } else { '' }
            uninstalled = $uninstalled
        })
    }
    return @($out.ToArray())
}

function Get-DxvkActiveManifestForDir {
    param([string]$Directory)
    if ([string]::IsNullOrWhiteSpace($Directory)) { return $null }
    try { $full = Get-DxvkNormalizedPath -Path $Directory } catch { return $null }
    foreach ($entry in @(Get-DxvkManifestList)) {
        try {
            $md = Get-DxvkNormalizedPath -Path ([string]$entry.manifest.targetDir)
            if ($md -ieq $full) { return $entry }
        } catch { continue }
    }
    return $null
}

function Get-DxvkUninstallActions {
    param($Manifest)
    $actions = New-Object System.Collections.Generic.List[object]
    if (-not $Manifest) { return @() }
    $root = Get-DxvkRoot
    $backupRoot = Get-DxvkBackupDir
    $targetDir = [string]$Manifest.targetDir
    $targetOk = Test-DxvkSafeGameDir -Directory $targetDir
    foreach ($f in @($Manifest.files)) {
        if (-not $f) { continue }
        $name = [string]$f.name
        $action = ([string]$f.action).ToLowerInvariant()
        $destPath = ''
        if (-not (Test-DxvkAllowedWrapperName -Name $name)) {
            $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = ''; backupPath = ''; reason = 'Unexpected file name in manifest; skipped.'; installedSha256 = '' })
            continue
        }
        if (-not $targetOk) {
            $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = ''; backupPath = ''; reason = 'Target folder is not a safe game folder.'; installedSha256 = '' })
            continue
        }
        $destPath = Join-Path $targetDir $name
        if (-not (Test-DxvkPathWithin -Path $destPath -Parent $targetDir)) {
            $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = ''; backupPath = ''; reason = 'Destination escaped the game folder.'; installedSha256 = '' })
            continue
        }
        $installedSha = if ($f.PSObject.Properties['installedSha256']) { [string]$f.installedSha256 } else { '' }
        if ($action -eq 'added') {
            if (-not (Test-Path -LiteralPath $destPath)) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'missing'; destinationPath = $destPath; backupPath = ''; reason = 'File is already absent.'; installedSha256 = $installedSha })
            } else {
                $currentHash = Get-DxvkFileSha256 -Path $destPath
                if ($installedSha -and ($currentHash -ine $installedSha)) {
                    $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'File changed after install; left in place.'; installedSha256 = $installedSha })
                } else {
                    $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'remove'; destinationPath = $destPath; backupPath = ''; reason = 'Remove RIGKIT-added file.'; installedSha256 = $installedSha })
                }
            }
        } elseif ($action -eq 'replaced') {
            $backupRel = if ($f.PSObject.Properties['backupFile']) { [string]$f.backupFile } else { '' }
            $backupPath = ''
            if (-not $backupRel -or [System.IO.Path]::IsPathRooted($backupRel)) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'Backup path in manifest is invalid.'; installedSha256 = $installedSha })
                continue
            }
            try { $backupPath = Get-DxvkNormalizedPath -Path (Join-Path $root $backupRel) } catch { $backupPath = '' }
            if (-not $backupPath -or -not (Test-DxvkPathWithin -Path $backupPath -Parent $backupRoot)) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'Backup path escaped the DXVK backup folder.'; installedSha256 = $installedSha })
                continue
            }
            if (-not (Test-Path -LiteralPath $backupPath -PathType Leaf)) {
                $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Original backup file is missing.'; installedSha256 = $installedSha })
                continue
            }
            $origSha = if ($f.PSObject.Properties['originalSha256']) { [string]$f.originalSha256 } else { '' }
            if ($origSha) {
                $backupHash = Get-DxvkFileSha256 -Path $backupPath
                if ($backupHash -ine $origSha) {
                    $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Backup file hash does not match the manifest.'; installedSha256 = $installedSha })
                    continue
                }
            }
            if (Test-Path -LiteralPath $destPath -PathType Leaf) {
                $currentHash = Get-DxvkFileSha256 -Path $destPath
                if ($installedSha -and ($currentHash -ine $installedSha)) {
                    $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Wrapper file changed after install; original backup not restored over it.'; installedSha256 = $installedSha })
                    continue
                }
            }
            $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'restore'; destinationPath = $destPath; backupPath = $backupPath; reason = 'Restore original file from RIGKIT backup.'; installedSha256 = $installedSha })
        } else {
            $actions.Add([pscustomobject][ordered]@{ name = $name; action = $action; status = 'blocked'; destinationPath = $destPath; backupPath = ''; reason = 'Unknown manifest action; skipped.'; installedSha256 = $installedSha })
        }
    }
    return @($actions.ToArray())
}

function Get-DxvkUninstallPreview {
    param([string]$ManifestPath)
    $lines = New-Object System.Collections.Generic.List[string]
    $preview = [ordered]@{ ok = $false; error = ''; manifest = $null; manifestPath = $ManifestPath; actions = @(); lines = @() }
    if ([string]::IsNullOrWhiteSpace($ManifestPath) -or -not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
        $preview.error = "Manifest not found: $ManifestPath"
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    try {
        $m = Get-Content -LiteralPath $ManifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    } catch {
        $preview.error = "Could not parse manifest: $($_.Exception.Message)"
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    if (-not $m -or -not $m.PSObject.Properties['kind'] -or [string]$m.kind -ne 'RigKitDxvkManifest') {
        $preview.error = 'Not a RIGKIT DXVK manifest.'
        $preview.lines = @($preview.error)
        return [pscustomobject]$preview
    }
    $preview.manifest = $m
    $lines.Add('RIGKIT DXVK Wrapper Restore Preview (read-only)')
    $lines.Add("Game: $($m.gameName)")
    $lines.Add("Target: $($m.targetExe)")
    $lines.Add("Package: DXVK $($m.packageVersion)")
    if ($m.PSObject.Properties['lodBias'] -and -not [string]::IsNullOrWhiteSpace([string]$m.lodBias)) {
        try {
            $mLodValue = ConvertTo-DxvkLodBiasValue -Value ([string]$m.lodBias)
            if ($mLodValue -gt 0) {
                $lines.Add("Texture LOD bias: +$(Format-DxvkLodBiasValue -Value $mLodValue) (DXVK samplerLodBias)")
            }
        } catch { }
    }
    if ($m.PSObject.Properties['uninstalled'] -and [bool]$m.uninstalled) {
        $lines.Add('Status: this manifest is already marked as uninstalled.')
    }
    $actions = @(Get-DxvkUninstallActions -Manifest $m)
    $preview.actions = @($actions)
    foreach ($a in $actions) {
        switch ($a.status) {
            'remove' { $lines.Add("  [REMOVE]  $($a.name) - RIGKIT-added file") }
            'restore' { $lines.Add("  [RESTORE] $($a.name) - restore original from backup") }
            'missing' { $lines.Add("  [SKIP]    $($a.name) - already absent") }
            'blocked' { $lines.Add("  [BLOCKED] $($a.name) - $($a.reason)") }
            default { $lines.Add("  [SKIP]    $($a.name) - $($a.reason)") }
        }
    }
    $lines.Add('Only files recorded in this RIGKIT manifest are touched. Other DLLs, including mod or revival files, are left alone.')
    $lines.Add('Preview only: nothing has been removed or restored yet.')
    $preview.ok = $true
    $preview.lines = @($lines.ToArray())
    return [pscustomobject]$preview
}

function Invoke-DxvkUninstall {
    param(
        [string]$ManifestPath,
        [switch]$Approved,
        [string]$ConfirmToken = ''
    )
    $report = [ordered]@{
        ok = $false
        error = ''
        manifestPath = $ManifestPath
        targetExe = ''
        targetDir = ''
        removed = 0
        restored = 0
        missing = 0
        blocked = 0
        failed = 0
        results = @()
    }
    try {
        if (-not $Approved) { throw 'Restore refused: the explicit -Approved switch is required.' }
        if (([string]$ConfirmToken).Trim().ToUpperInvariant() -ne 'RESTORE') {
            throw 'Restore refused: typed RESTORE confirmation is required.'
        }
        if ([string]::IsNullOrWhiteSpace($ManifestPath) -or -not (Test-Path -LiteralPath $ManifestPath -PathType Leaf)) {
            throw "Manifest not found: $ManifestPath"
        }
        try {
            $m = Get-Content -LiteralPath $ManifestPath -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
        } catch {
            throw "Could not parse manifest: $($_.Exception.Message)"
        }
        if (-not $m -or -not $m.PSObject.Properties['kind'] -or [string]$m.kind -ne 'RigKitDxvkManifest') {
            throw 'Restore refused: not a RIGKIT DXVK manifest.'
        }
        $targetDir = [string]$m.targetDir
        $targetExe = if ($m.PSObject.Properties['targetExe']) { [string]$m.targetExe } else { '' }
        $report.targetDir = $targetDir
        $report.targetExe = $targetExe
        if (-not (Test-DxvkSafeGameDir -Directory $targetDir)) {
            throw 'Restore refused: target folder is not a safe game folder.'
        }
        if (-not (Test-Path -LiteralPath $targetDir -PathType Container)) {
            throw "Restore refused: game folder no longer exists: $targetDir"
        }
        if ($targetExe -and (Test-DxvkGameRunning -TargetExe $targetExe)) {
            throw 'Restore refused: the game is currently running. Close it first.'
        }
        $actions = @(Get-DxvkUninstallActions -Manifest $m)
        $results = New-Object System.Collections.Generic.List[object]
        foreach ($a in $actions) {
            $res = [ordered]@{ name = $a.name; action = $a.action; status = ''; ok = $false; message = '' }
            try {
                if ($a.status -eq 'remove') {
                    if (-not (Test-DxvkPathWithin -Path ([string]$a.destinationPath) -Parent $targetDir)) {
                        throw 'Destination escaped the game folder.'
                    }
                    Remove-Item -LiteralPath ([string]$a.destinationPath) -Force -ErrorAction Stop
                    if (Test-Path -LiteralPath ([string]$a.destinationPath)) { throw 'File was not removed.' }
                    $res.status = 'removed'; $res.ok = $true; $res.message = 'RIGKIT-added file removed.'
                    $report.removed = [int]$report.removed + 1
                } elseif ($a.status -eq 'restore') {
                    if (-not (Test-DxvkPathWithin -Path ([string]$a.destinationPath) -Parent $targetDir)) {
                        throw 'Destination escaped the game folder.'
                    }
                    if (-not (Test-Path -LiteralPath ([string]$a.backupPath) -PathType Leaf)) {
                        throw 'Backup file is missing.'
                    }
                    Copy-Item -LiteralPath ([string]$a.backupPath) -Destination ([string]$a.destinationPath) -Force -ErrorAction Stop
                    if (-not (Test-Path -LiteralPath ([string]$a.destinationPath) -PathType Leaf)) {
                        throw 'Restored file is missing.'
                    }
                    $res.status = 'restored'; $res.ok = $true; $res.message = 'Original file restored from backup.'
                    $report.restored = [int]$report.restored + 1
                } elseif ($a.status -eq 'missing') {
                    $res.status = 'missing'; $res.ok = $true; $res.message = 'File was already absent.'
                    $report.missing = [int]$report.missing + 1
                } else {
                    $res.status = 'blocked'; $res.ok = $false; $res.message = [string]$a.reason
                    $report.blocked = [int]$report.blocked + 1
                }
            } catch {
                $res.status = 'failed'; $res.ok = $false; $res.message = $_.Exception.Message
                $report.failed = [int]$report.failed + 1
            }
            $results.Add([pscustomobject]$res)
        }
        $report.results = @($results.ToArray())
        if ($report.failed -eq 0 -and $report.blocked -eq 0) {
            $m | Add-Member -NotePropertyName uninstalled -NotePropertyValue $true -Force
            $m | Add-Member -NotePropertyName uninstalledAt -NotePropertyValue (Get-Date).ToString('o') -Force
            $m | Add-Member -NotePropertyName uninstallResults -NotePropertyValue @($results.ToArray()) -Force
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText($ManifestPath, ($m | ConvertTo-Json -Depth 8), $utf8)
            $report.ok = $true
            Write-DxvkLog "Restored DXVK wrapper for $($m.gameName): removed=$($report.removed), restored=$($report.restored), missing=$($report.missing), manifest $ManifestPath"
        } else {
            $report.error = "Restore incomplete: blocked=$($report.blocked), failed=$($report.failed). Manifest was left active."
            Write-DxvkLog "Restore incomplete for $($m.gameName): blocked=$($report.blocked), failed=$($report.failed); manifest $ManifestPath"
        }
        return [pscustomobject]$report
    } catch {
        $report.ok = $false
        $report.error = $_.Exception.Message
        Write-DxvkLog "Restore failed: $($_.Exception.Message)"
        return [pscustomobject]$report
    }
}

function Format-DxvkProbeReport {
    param($Probe = $null)
    if (-not $Probe) { $Probe = Get-DxvkVulkanProbe }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add('RIGKIT DXVK Vulkan Probe (read-only)')
    $statusText = if ($Probe.ok) { 'OK' } else { 'UNAVAILABLE' }
    $lines.Add("Loader: $($Probe.loaderVersionText) | Status: $statusText")
    if ($Probe.error) { $lines.Add("Probe note: $($Probe.error)") }
    if (@($Probe.devices).Count -eq 0) {
        $lines.Add('Devices: none detected')
    } else {
        foreach ($d in @($Probe.devices)) {
            $extCount = @($d.extensions).Count
            $lines.Add("Device: $($d.name) [$($d.vendorId):$($d.deviceId)] | Vulkan $($d.apiVersionText) | $extCount extension(s)")
        }
    }
    try {
        $cfg = Get-DxvkConfig
        $compat = @(Get-DxvkPackageCompatibility -Probe $Probe -Packages $cfg.packages)
        $lines.Add('Pinned DXVK package compatibility:')
        foreach ($c in $compat) {
            $tag = if ($c.compatible) { '[OK]' } else { '[NO]' }
            $cacheState = Test-DxvkPackageCache -Package $c.package
            $cacheTag = if ($cacheState.ready) { 'cached' } else { 'not cached' }
            $lines.Add("  $tag DXVK $($c.version) (requires Vulkan >= $($c.minVulkan), cache: $cacheTag) - $($c.reason)")
        }
        $selected = @($compat | Where-Object { $_.compatible } | Select-Object -First 1)
        if ($selected.Count -gt 0) {
            $lines.Add("Selected package: DXVK $($selected[0].version) on $($selected[0].deviceName)")
        } else {
            $lines.Add('Selected package: none compatible with this Vulkan device')
        }
    } catch {
        $lines.Add("Config or compatibility error: $($_.Exception.Message)")
    }
    return @($lines.ToArray())
}

function Get-DxvkInfoLines {
    return @(
        'RIGKIT Color LOD Lab (Experimental) - DXVK Wrapper',
        '',
        'Scope: Direct3D 9, Direct3D 10, and Direct3D 11 only.',
        'DX12 is detected and shown with a clear unsupported warning. RIGKIT never uses VKD3D-Proton.',
        'Packages come only from pinned official doitsujin/dxvk GitHub releases and are SHA256 verified.',
        'Download requires explicit consent. Extracted packages are cached once under Cache\Dxvk\<version>.',
        'Offline installs work when the selected version is already cached.',
        'Every install shows a read-only preview first, then asks you to type DXVK.',
        'Existing wrapper files are refused by default. Explicit OVERWRITE approval backs them up first.',
        'Manifests are stored in Backups\Dxvk\<game>_<timestamp>.json and are restored with typed RESTORE.',
        'Restore removes or restores only files recorded in the RIGKIT manifest and only inside the game folder.',
        'RIGKIT never writes DXVK files to System32, SysWOW64, or the Windows folder.',
        'Color LOD Lab [L]: DXVK samplerLodBias default 0.0, optional 0.0 to +1.0 in dxvk.conf.',
        'Known issue: high LOD bias can cause color artifacts, observed in FL84 Reborn at +1.00.',
        'DXVK LOD bias is not AMD LodAdj, results vary by game, and no FPS gain is promised.',
        'DXVK on Windows is experimental and not officially supported by DXVK.',
        'Overlays can conflict, borderless fullscreen is preferred, anti-cheat or online policies may be affected,',
        'and fan launchers or game updates may replace or wipe wrapper files.',
        'DXVK is licensed under the zlib/libpng license. See Config\Dxvk\DXVK-LICENSE.txt.'
    )
}

# ==============================================================================
# Interactive menu helpers and module [2] DXVK page
# ==============================================================================
function Show-DxvkBanner {
    $lc = @('140;225;255','110;205;250','82;185;245','58;164;236','36;142;222','22;118;198','12;94;166')
    $rc = @('255;205;120','250;185;96','242;164;74','230;142;56','212;120;42','188;98;30','160;78;22')
    if (Get-Command Show-BlockBanner -ErrorAction SilentlyContinue) {
        Show-BlockBanner -Left (Get-BlockArt 'DXVK') -Right (Get-BlockArt 'WRAP') -LeftColors $lc -RightColors $rc
    } else {
        Write-Host '  DXVK WRAP'
    }
}

function Get-DxvkShortText {
    param([string]$Text, [int]$MaxLength = 70)
    $s = ([string]$Text -replace '\s+', ' ').Trim()
    if ($s.Length -gt $MaxLength) { $s = $s.Substring(0, [Math]::Max(0, $MaxLength - 3)) + '...' }
    return $s
}

function Write-DxvkLines {
    param([string[]]$Lines)
    foreach ($line in @($Lines)) {
        Write-Host "  $line"
    }
}

function Read-DxvkManualPathInteractive {
    Clear-Host
    Show-DxvkBanner
    Write-Host "  ${cyn}:: MANUAL GAME TARGET ::$rst"
    Write-Host "  ${gry}Enter a game .exe path or a game folder path. Drag and drop works in many consoles.$rst"
    Write-Host "  ${gry}Type B to browse for an .exe, D to browse for a folder, or C to cancel.$rst"
    Write-Host ''
    $val = (Read-Host "  Path / B / D / C").Trim()
    if (-not $val -or $val -match '^(?i)c$') { return '' }
    if ($val -match '^(?i)b$') {
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            $dlg = New-Object System.Windows.Forms.OpenFileDialog
            $dlg.Title = 'Select game executable'
            $dlg.Filter = 'Game executable (*.exe)|*.exe|All files (*.*)|*.*'
            $dlg.CheckFileExists = $true
            if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return [string]$dlg.FileName }
            return ''
        } catch {
            Write-Host "  ${yel}[WARN]$rst File dialog unavailable: $($_.Exception.Message)"
            Read-Host "  Press Enter to go back and type the path manually"
            return ''
        }
    }
    if ($val -match '^(?i)d$') {
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
            $dlg.Description = 'Select a game folder'
            $dlg.SelectedPath = [string]$env:USERPROFILE
            if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return [string]$dlg.SelectedPath }
            return ''
        } catch {
            Write-Host "  ${yel}[WARN]$rst Folder dialog unavailable: $($_.Exception.Message)"
            Read-Host "  Press Enter to go back and type the path manually"
            return ''
        }
    }
    return $val.Trim().Trim('"').Trim("'")
}

function Select-DxvkGameFromReport {
    param($Report)
    $games = @($Report.games | Where-Object { $_ })
    if ($games.Count -eq 0) { return $null }
    $shown = @($games | Select-Object -First 24)
    $items = @()
    for ($i = 0; $i -lt $shown.Count; $i++) {
        $g = $shown[$i]
        $status = if ($g.dxvkSupported) { (@($g.supportedApis) -join '+') } elseif ($g.dx12Warning) { 'DX12 NO' } else { 'NO D3D' }
        $color = if ($g.dxvkSupported) { $grn } else { $yel }
        $srcText = if (@($g.sources).Count -gt 0) { @($g.sources) -join ',' } else { 'unknown' }
        $arch = if ($g.architecture) { [string]$g.architecture } else { '?' }
        $desc = Get-DxvkShortText -Text "$arch | $status | $($g.exeName) | $srcText" -MaxLength 62
        $items += @{ Key = [string]($i + 1); Label = $g.name; Color = $color; Desc = $desc }
    }
    $items += @{ Key = 'B'; Label = 'Cancel'; Color = $gry; Desc = 'Return without changing the selected target' }
    $warnCount = @($Report.warnings).Count
    $gameCount = $games.Count
    $sourcesText = @($Report.sourcesUsed) -join ', '
    $firstWarning = if ($warnCount -gt 0) { [string]@($Report.warnings)[0] } else { '' }
    $header = {
        Show-DxvkBanner
        Write-Host "  ${cyn}:: SELECT GAME TARGET ::$rst   ${gry}Read-only scan results$rst"
        Write-Host "  ${slv}Games:$rst ${wht}$gameCount$rst   ${slv}Sources:$rst ${gry}$sourcesText$rst"
        if ($warnCount -gt 0) {
            Write-Host "  ${yel}Scan notes: $warnCount$rst ${gry}$(Get-DxvkShortText -Text $firstWarning -MaxLength 82)$rst"
        }
        if ($games.Count -gt $shown.Count) {
            Write-Host "  ${gry}Showing the first $($shown.Count) of $($games.Count) games. Use Manual Target for another path.$rst"
        }
        Write-Host ''
    }
    $pick = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'dxvkscanpick'
    if (-not $pick -or $pick -eq 'BACK' -or $pick -eq 'B') { return $null }
    $idx = 0
    if ([int]::TryParse([string]$pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $shown.Count) {
        return $shown[$idx - 1]
    }
    return $null
}

function Show-DxvkLodBiasMenu {
    while ($true) {
        $current = Format-DxvkLodBiasValue -Value ([decimal]$script:DxvkLodBias)
        $currentDisplay = Get-DxvkLodBiasDisplay -Value ([decimal]$script:DxvkLodBias)
        $items = @(
            @{ Key = '0'; Label = '0.00 - DXVK default'; Color = $grn; Desc = 'No samplerLodBias override is written' },
            @{ Key = '1'; Label = '+0.25 - mild texture softening'; Color = $cyn; Desc = 'd3d11/d3d9.samplerLodBias = 0.25' },
            @{ Key = '2'; Label = '+0.50 - medium texture softening'; Color = $cyn; Desc = 'd3d11/d3d9.samplerLodBias = 0.50' },
            @{ Key = '3'; Label = '+0.75 - strong texture softening'; Color = $yel; Desc = 'd3d11/d3d9.samplerLodBias = 0.75' },
            @{ Key = '4'; Label = '+1.00 - maximum DXVK offset'; Color = $yel; Desc = 'DXVK official upper limit; results vary by game' },
            @{ Key = 'C'; Label = 'Custom value (0.0 to 1.0)'; Color = $cyn; Desc = 'Enter a decimal value manually' },
            @{ Key = 'B'; Label = 'Back to DXVK Wrapper'; Color = $gry; Desc = (Get-DxvkShortText -Text "Current: $currentDisplay" -MaxLength 60) }
        )
        $header = {
            Show-DxvkBanner
            Write-Host "  ${cyn}:: COLOR LOD LAB (EXPERIMENTAL) ::$rst   ${gry}Applied through generated dxvk.conf$rst"
            Write-Host "  ${slv}Current:$rst ${wht}$currentDisplay$rst   ${slv}Next install:$rst ${wht}$current$rst"
            Write-Host "  ${gry}Positive values reduce texture detail. DXVK range -2.0 to 1.0; RIGKIT offers 0.0 to +1.0.$rst"
            Write-Host "  ${gry}DX9 uses d3d9.samplerLodBias; DX10/11 use d3d11.samplerLodBias. Not AMD LodAdj.$rst"
            Write-Host "  ${yel}Known issue:$rst ${gry}high LOD bias caused color artifacts in FL84 Reborn testing.$rst"
            Write-Host "  ${gry}Changes apply to the next preview/install. Restore an active wrapper before changing its bias.$rst"
            Write-Host ''
        }
        $pick = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'dxvklod'
        if (-not $pick -or $pick -eq 'BACK' -or $pick -eq 'B') { return }
        switch ($pick) {
            '0' { $script:DxvkLodBias = [decimal]0.00 }
            '1' { $script:DxvkLodBias = [decimal]0.25 }
            '2' { $script:DxvkLodBias = [decimal]0.50 }
            '3' { $script:DxvkLodBias = [decimal]0.75 }
            '4' { $script:DxvkLodBias = [decimal]1.00 }
            'C' {
                $raw = Read-Host "  Enter texture LOD bias from 0.0 to 1.0, or Enter to cancel"
                if (-not [string]::IsNullOrWhiteSpace($raw)) {
                    try {
                        $script:DxvkLodBias = ConvertTo-DxvkLodBiasValue -Value $raw
                    } catch {
                        Write-Host "  ${red}[ERROR]$rst $($_.Exception.Message)"
                        Read-Host "  Press Enter to continue"
                    }
                }
            }
        }
    }
}

function Show-DxvkMenu {
    while ($true) {
        Clear-Host
        $activeManifests = @(Get-DxvkManifestList)
        $activeCount = $activeManifests.Count
        $targetText = if ($script:DxvkSelectedGame) { "$($script:DxvkSelectedGame.name) [$($script:DxvkSelectedGame.exeName)]" } else { 'none selected' }
        $lodValueText = Format-DxvkLodBiasValue -Value ([decimal]$script:DxvkLodBias)
        $lodDisplayText = Get-DxvkLodBiasDisplay -Value ([decimal]$script:DxvkLodBias)
        $header = {
            Show-DxvkBanner
            Write-Host "  ${cyn}:: DXVK COLOR LOD LAB (EXPERIMENTAL) ::$rst   ${gry}DX9-DX11 | Per-game DLLs | Preview first$rst"
            Write-Host "  ${slv}Target:$rst ${wht}$targetText$rst   ${slv}Active wrappers:$rst ${yel}$activeCount$rst"
            Write-Host "  ${slv}Color LOD bias:$rst ${wht}$lodDisplayText$rst ${gry}(DXVK config only; [L] changes)$rst"
            Write-Host "  ${gry}Windows support is experimental. Pinned official GitHub packages, SHA256 verified, cached on consent.$rst"
            Write-Host ''
        }
        $items = @(
            @{ Key = '1'; Label = 'Scan Games (Automatic)'; Color = $cyn; Desc = 'Read-only Steam, Epic, GOG, and running process discovery' },
            @{ Key = '2'; Label = 'Manual Target (.exe or folder)'; Color = $cyn; Desc = 'Type or browse for a game executable or folder' },
            @{ Key = 'L'; Label = "Color LOD Lab ($lodDisplayText)"; Color = $cyn; Desc = 'Experimental DXVK samplerLodBias 0.0 to +1.0; color risk' },
            @{ Key = '3'; Label = 'Preview Install (Selected Game)'; Color = $grn; Desc = 'Read-only: files, cache, conflicts, blockers, warnings' },
            @{ Key = '4'; Label = 'Install Selected Game...'; Color = $yel; Desc = 'Preview, YES download consent, typed DXVK, then install' },
            @{ Key = '5'; Label = 'Installed Wrappers & Restore...'; Color = $yel; Desc = 'List manifests, preview, type RESTORE to uninstall' },
            @{ Key = '6'; Label = 'Vulkan Probe & Package Status'; Color = $cyn; Desc = 'Read-only device capabilities and pinned DXVK matching' },
            @{ Key = '7'; Label = 'Scope, Safety & Risks'; Color = $cyn; Desc = 'DX9-DX11 only, no VKD3D, Color LOD Lab experimental notes' },
            @{ Key = '8'; Label = 'View DXVK Log'; Color = $gry; Desc = 'Last 30 lines from Logs\dxvk.log' },
            @{ Key = 'B'; Label = 'Back to GPU Tweaks'; Color = $gry; Desc = 'Return to the GPU Tweaks hub' }
        )
        $opt = Invoke-ArrowMenu -Items $items -DrawHeader $header -MenuKey 'dxvk'

        if ($opt -eq 'BACK' -or $opt -eq 'B') { return }

        if ($opt -eq '1') {
            Clear-Host
            Show-DxvkBanner
            Write-Host "  ${gry}Scanning game libraries and running processes read-only...$rst"
            try {
                $report = Get-DxvkGameScan
            } catch {
                Clear-Host
                Show-DxvkBanner
                Write-Host "  ${red}[ERROR]$rst Scan failed: $($_.Exception.Message)"
                Read-Host "  Press Enter to continue"
                continue
            }
            if (@($report.games).Count -eq 0) {
                Clear-Host
                Show-DxvkBanner
                Write-DxvkLines (Format-DxvkGameScanReport -Report $report)
                Read-Host "  Press Enter to continue"
                continue
            }
            $pick = Select-DxvkGameFromReport -Report $report
            if ($pick) {
                $script:DxvkSelectedGame = $pick
                Write-DxvkLog "Selected game target $($pick.exePath) from scan ($(@($pick.sources) -join ', '))"
            }
            continue
        }

        if ($opt -eq '2') {
            $manualPath = Read-DxvkManualPathInteractive
            if (-not $manualPath) { continue }
            Clear-Host
            Show-DxvkBanner
            Write-Host "  ${gry}Inspecting manual target read-only...$rst"
            try {
                $report = Get-DxvkManualScan -Path $manualPath
            } catch {
                Clear-Host
                Show-DxvkBanner
                Write-Host "  ${red}[ERROR]$rst $($_.Exception.Message)"
                Read-Host "  Press Enter to continue"
                continue
            }
            if (@($report.games).Count -eq 0) {
                Clear-Host
                Show-DxvkBanner
                Write-DxvkLines (Format-DxvkGameScanReport -Report $report)
                Read-Host "  Press Enter to continue"
                continue
            }
            $script:DxvkSelectedGame = @($report.games)[0]
            Clear-Host
            Show-DxvkBanner
            Write-Host "  ${grn}:: MANUAL TARGET SELECTED ::$rst"
            Write-DxvkLines (Format-DxvkGameScanReport -Report $report)
            Write-Host ''
            Write-Host "  ${gry}Next: press Enter, then [4] Install Selected Game. Download asks for YES; install asks for DXVK.$rst"
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq 'L') {
            Show-DxvkLodBiasMenu
            continue
        }

        if ($opt -eq '3') {
            if (-not $script:DxvkSelectedGame) {
                Clear-Host
                Show-DxvkBanner
                Write-Host "  ${yel}[NO TARGET]$rst Select a game with [1] Scan Games or [2] Manual Target first."
                Read-Host "  Press Enter to continue"
                continue
            }
            try {
                $probe = Get-DxvkVulkanProbe
                $plan = New-DxvkInstallPlan -Game $script:DxvkSelectedGame -Probe $probe -LodBias $lodValueText
            } catch {
                Clear-Host
                Show-DxvkBanner
                Write-Host "  ${red}[ERROR]$rst Could not build preview: $($_.Exception.Message)"
                Read-Host "  Press Enter to continue"
                continue
            }
            Clear-Host
            Show-DxvkBanner
            Write-DxvkLines (Format-DxvkInstallPlan -Plan $plan)
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq '4') {
            if (-not $script:DxvkSelectedGame) {
                Clear-Host
                Show-DxvkBanner
                Write-Host "  ${yel}[NO TARGET]$rst Select a game with [1] Scan Games or [2] Manual Target first."
                Read-Host "  Press Enter to continue"
                continue
            }
            try {
                $probe = Get-DxvkVulkanProbe
                $plan = New-DxvkInstallPlan -Game $script:DxvkSelectedGame -Probe $probe -LodBias $lodValueText
            } catch {
                Clear-Host
                Show-DxvkBanner
                Write-Host "  ${red}[ERROR]$rst Could not build install preview: $($_.Exception.Message)"
                Read-Host "  Press Enter to continue"
                continue
            }
            Clear-Host
            Show-DxvkBanner
            Write-Host "  ${cyn}:: DXVK INSTALL PREVIEW ::$rst"
            Write-DxvkLines (Format-DxvkInstallPlan -Plan $plan)
            Write-Host ''
            if (-not $plan.canInstall) {
                Write-Host "  ${red}[BLOCKED]$rst This target cannot be installed. Nothing was downloaded or changed."
                Read-Host "  Press Enter to continue"
                continue
            }
            if ($plan.needsDownload) {
                Write-Host "  ${yel}[CACHE MISSING]$rst DXVK $($plan.package.version) needs to be downloaded before install."
                Write-Host "  ${gry}Official URL: $($plan.package.downloadUrl)$rst"
                Write-Host "  ${gry}SHA256: $($plan.package.sha256)$rst"
                $dlAns = (Read-Host "  Download this pinned official package now? Type YES to consent, N to cancel").Trim().ToUpperInvariant()
                if ($dlAns -ne 'YES') {
                    Write-Host "  ${gry}Download cancelled. Nothing was downloaded or changed.$rst"
                    Read-Host "  Press Enter to continue"
                    continue
                }
                try {
                    $dl = Invoke-DxvkDownloadPackage -Package $plan.package -AllowDownload
                    Write-Host "  ${grn}[CACHE READY]$rst DXVK $($dl.packageVersion) at $($dl.cachePath)"
                } catch {
                    Write-Host "  ${red}[DOWNLOAD FAILED]$rst $($_.Exception.Message)"
                    Write-Host "  ${gry}Nothing was installed. See Logs\dxvk.log for details.$rst"
                    Read-Host "  Press Enter to continue"
                    continue
                }
                try {
                    $plan = New-DxvkInstallPlan -Game $script:DxvkSelectedGame -Package $plan.package -Probe $probe -LodBias $lodValueText
                } catch {
                    Write-Host "  ${red}[ERROR]$rst Could not refresh the plan: $($_.Exception.Message)"
                    Read-Host "  Press Enter to continue"
                    continue
                }
                if (-not $plan.canInstall -or $plan.needsDownload) {
                    Write-Host "  ${red}[BLOCKED]$rst Plan is not ready after cache verification."
                    foreach ($b in @($plan.blockers)) { Write-Host "  - $b" }
                    Read-Host "  Press Enter to continue"
                    continue
                }
            }
            $overwriteApproved = $false
            if ($plan.requiresOverwrite) {
                Write-Host "  ${yel}[CONFLICT]$rst Existing wrapper file(s) would be replaced: $(@($plan.conflicts | ForEach-Object { $_.name }) -join ', ')"
                Write-Host "  ${gry}Originals will be copied into Backups\Dxvk before any write and restored on uninstall.$rst"
                $owAns = (Read-Host "  Type OVERWRITE to approve backing up and replacing them, N to cancel").Trim().ToUpperInvariant()
                if ($owAns -ne 'OVERWRITE') {
                    Write-Host "  ${gry}Overwrite not approved. Nothing was changed.$rst"
                    Read-Host "  Press Enter to continue"
                    continue
                }
                $overwriteApproved = $true
            }
            Write-Host "  ${wht}Final confirmation required.$rst"
            $confirm = (Read-Host "  Type DXVK to install DXVK $($plan.package.version) into the game folder, N to cancel").Trim()
            if ($confirm.ToUpperInvariant() -ne 'DXVK') {
                Write-Host "  ${gry}Confirmation did not match. Nothing was changed.$rst"
                Read-Host "  Press Enter to continue"
                continue
            }
            $installResult = Invoke-DxvkInstall -Plan $plan -Approved -ConfirmToken $confirm -AllowOverwrite:$overwriteApproved
            Write-Host ''
            if ($installResult.ok) {
                Write-Host "  ${grn}[INSTALLED]$rst DXVK $($installResult.packageVersion) installed for $($script:DxvkSelectedGame.name)."
                Write-Host "  ${gry}Files written: $($installResult.filesWritten) | Replaced and backed up: $($installResult.backedUp) | Texture LOD bias: $($installResult.lodBias)$rst"
                Write-Host "  ${gry}Manifest: $($installResult.manifestPath)$rst"
                Write-Host "  ${gry}Use [5] Installed Wrappers & Restore to uninstall and restore only RIGKIT-added files.$rst"
            } else {
                Write-Host "  ${red}[INSTALL FAILED]$rst $($installResult.error)"
                Write-Host "  ${gry}Any partial files were rolled back. See Logs\dxvk.log for details.$rst"
            }
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq '5') {
            $manifests = @(Get-DxvkManifestList)
            if ($manifests.Count -eq 0) {
                Clear-Host
                Show-DxvkBanner
                Write-Host "  ${gry}No active RIGKIT DXVK wrapper manifests were found in Backups\Dxvk.$rst"
                Read-Host "  Press Enter to continue"
                continue
            }
            $shownManifests = @($manifests | Select-Object -First 24)
            $mItems = @()
            for ($i = 0; $i -lt $shownManifests.Count; $i++) {
                $m = $shownManifests[$i]
                $desc = Get-DxvkShortText -Text "$($m.targetDir) | installed $($m.installedAt)" -MaxLength 64
                $mItems += @{ Key = [string]($i + 1); Label = "$($m.gameName) [DXVK $($m.packageVersion)]"; Color = $yel; Desc = $desc }
            }
            $mItems += @{ Key = 'B'; Label = 'Back'; Color = $gry; Desc = 'Return to DXVK menu without restoring' }
            $mCount = $shownManifests.Count
            $mHeader = {
                Show-DxvkBanner
                Write-Host "  ${cyn}:: INSTALLED DXVK WRAPPERS ::$rst   ${gry}Active manifests in Backups\Dxvk$rst"
                Write-Host "  ${gry}Select a manifest to preview restore. Only files recorded by RIGKIT are removed or restored.$rst"
                Write-Host "  ${slv}Active shown:$rst ${yel}$mCount$rst"
                Write-Host ''
            }
            $pick = Invoke-ArrowMenu -Items $mItems -DrawHeader $mHeader -MenuKey 'dxvkrestore'
            if (-not $pick -or $pick -eq 'BACK' -or $pick -eq 'B') { continue }
            $idx = 0
            if (-not ([int]::TryParse([string]$pick, [ref]$idx) -and $idx -ge 1 -and $idx -le $shownManifests.Count)) { continue }
            $entry = $shownManifests[$idx - 1]
            $preview = Get-DxvkUninstallPreview -ManifestPath $entry.manifestPath
            Clear-Host
            Show-DxvkBanner
            if ($preview.ok) { Write-DxvkLines ($preview.lines) } else { Write-Host "  ${red}[ERROR]$rst $($preview.error)" }
            Write-Host ''
            $token = (Read-Host "  Type RESTORE to uninstall this RIGKIT wrapper, N to cancel").Trim()
            if ($token.ToUpperInvariant() -ne 'RESTORE') {
                Write-Host "  ${gry}Restore cancelled. Nothing was changed.$rst"
                Read-Host "  Press Enter to continue"
                continue
            }
            $restoreResult = Invoke-DxvkUninstall -ManifestPath $entry.manifestPath -Approved -ConfirmToken $token
            Write-Host ''
            if ($restoreResult.ok) {
                Write-Host "  ${grn}[RESTORED]$rst removed=$($restoreResult.removed), restored=$($restoreResult.restored), already absent=$($restoreResult.missing)."
                Write-Host "  ${gry}Manifest marked uninstalled: $($restoreResult.manifestPath)$rst"
            } else {
                Write-Host "  ${red}[RESTORE INCOMPLETE]$rst $($restoreResult.error)"
                Write-Host "  ${gry}removed=$($restoreResult.removed), restored=$($restoreResult.restored), missing=$($restoreResult.missing), blocked=$($restoreResult.blocked), failed=$($restoreResult.failed)$rst"
            }
            foreach ($r in @($restoreResult.results)) {
                $mark = if ($r.ok) { '[OK]' } else { '[SKIP]' }
                Write-Host "  $mark $($r.name): $($r.message)"
            }
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq '6') {
            Clear-Host
            Show-DxvkBanner
            Write-DxvkLines (Format-DxvkProbeReport -Probe (Get-DxvkVulkanProbe -Refresh))
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq '7') {
            Clear-Host
            Show-DxvkBanner
            Write-DxvkLines (Get-DxvkInfoLines)
            Read-Host "  Press Enter to continue"
            continue
        }

        if ($opt -eq '8') {
            Clear-Host
            Show-DxvkBanner
            Write-Host "  ${cyn}:: DXVK LOG (last 30 lines) ::$rst"
            $logPath = Get-DxvkLogPath
            if (Test-Path -LiteralPath $logPath -PathType Leaf) {
                foreach ($line in @(Get-Content -LiteralPath $logPath -Tail 30 -ErrorAction SilentlyContinue)) {
                    Write-Host "  $line"
                }
            } else {
                Write-Host "  ${gry}No DXVK log yet: $logPath$rst"
            }
            Read-Host "  Press Enter to continue"
            continue
        }
    }
}
