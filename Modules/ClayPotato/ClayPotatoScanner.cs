// RIGKIT Clay Potato Lab - read-only PE and signature scanner.
// Compiled at runtime with Add-Type. No network, no process memory access.

using System;
using System.Collections.Generic;
using System.IO;
using System.Security.Cryptography;
using System.Text;

namespace RigKit
{
    public class ClayPotatoSectionInfo
    {
        public string Name = "";
        public uint VirtualAddress;
        public uint VirtualSize;
        public uint PointerToRawData;
        public uint SizeOfRawData;
        public string VirtualAddressHex = "";
        public string FileOffsetHex = "";
    }

    public class ClayPotatoImportEntry
    {
        public string Dll = "";
        public string Function = "";
        public bool IsOrdinal;
        public uint IatRva;
        public long IatFileOffset = -1;
        public long NameRva;
        public long NameFileOffset = -1;
        public string IatRvaHex = "";
        public string IatFileOffsetHex = "";
        public string NameRvaHex = "";
        public string NameFileOffsetHex = "";
    }

    public class ClayPotatoPeResult
    {
        public bool IsPe;
        public bool Is64Bit;
        public string Machine = "";
        public string Architecture = "";
        public string Sha256 = "";
        public long FileSize;
        public string Error = "";
        public string[] ImportedDlls = new string[0];
        public string[] DetectedApis = new string[0];
        public string[] D3D9Imports = new string[0];
        public string[] D3D11Imports = new string[0];
        public string[] DxgiImports = new string[0];
        public ClayPotatoImportEntry[] ImportEntries = new ClayPotatoImportEntry[0];
        public ClayPotatoSectionInfo[] Sections = new ClayPotatoSectionInfo[0];
    }

    public class ClayPotatoSigMatch
    {
        public string Id = "";
        public string Pattern = "";
        public string Encoding = "";
        public string Section = "";
        public long FileOffset = -1;
        public long Rva = -1;
        public string FileOffsetHex = "";
        public string RvaHex = "";
    }

    public class ClayPotatoSigResult
    {
        public string Error = "";
        public long ScannedBytes;
        public int PatternsScanned;
        public ClayPotatoSigMatch[] Matches = new ClayPotatoSigMatch[0];
    }

    public static class ClayPotatoScan
    {
        private class SectionSpan
        {
            public string Name = "";
            public uint VA;
            public uint VSize;
            public uint RawPtr;
            public uint RawSize;
        }

        private static byte[] ReadAt(FileStream fs, long offset, int count)
        {
            if (offset < 0 || offset + count > fs.Length) throw new IOException("Unexpected end of file");
            fs.Seek(offset, SeekOrigin.Begin);
            byte[] buffer = new byte[count];
            int total = 0;
            while (total < count)
            {
                int n = fs.Read(buffer, total, count - total);
                if (n <= 0) throw new IOException("Unexpected end of file");
                total += n;
            }
            return buffer;
        }

        private static long MapRva(uint rva, int count, uint[] va, uint[] vSize, uint[] rawSize, uint[] rawPtr)
        {
            for (int i = 0; i < count; i++)
            {
                long start = va[i];
                long span = Math.Max(vSize[i], rawSize[i]);
                if ((long)rva >= start && (long)rva < start + span)
                {
                    long delta = (long)rva - start;
                    if (delta >= rawSize[i]) return -1;
                    return (long)rawPtr[i] + delta;
                }
            }
            return -1;
        }

        private static string ReadCString(FileStream fs, long offset, int maxLen)
        {
            if (offset < 0 || offset >= fs.Length) return "";
            int available = (int)Math.Min((long)maxLen, fs.Length - offset);
            if (available <= 0) return "";
            byte[] b = ReadAt(fs, offset, available);
            int end = 0;
            while (end < b.Length && b[end] != 0) end++;
            if (end == 0) return "";
            return Encoding.ASCII.GetString(b, 0, end).Trim();
        }

        private static string Hex8(long value)
        {
            return value >= 0 ? string.Format("0x{0:X8}", value) : "";
        }

        public static ClayPotatoPeResult ProbePe(string path)
        {
            ClayPotatoPeResult res = new ClayPotatoPeResult();
            try
            {
                if (string.IsNullOrEmpty(path) || !File.Exists(path))
                {
                    res.Error = "File not found";
                    return res;
                }
                List<ClayPotatoSectionInfo> sections = new List<ClayPotatoSectionInfo>();
                List<ClayPotatoImportEntry> entries = new List<ClayPotatoImportEntry>();
                List<string> d3d9Imports = new List<string>();
                List<string> d3d11Imports = new List<string>();
                List<string> dxgiImports = new List<string>();
                HashSet<string> apis = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                HashSet<string> importedSeen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                List<string> importedList = new List<string>();

                using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                {
                    res.FileSize = fs.Length;
                    if (fs.Length < 64)
                    {
                        res.Error = "File too small for a PE header";
                        return res;
                    }
                    byte[] dos = ReadAt(fs, 0, 64);
                    if (dos[0] != 0x4D || dos[1] != 0x5A)
                    {
                        res.Error = "Not a PE executable (missing MZ)";
                        return res;
                    }
                    res.IsPe = true;
                    int peOff = BitConverter.ToInt32(dos, 0x3C);
                    if (peOff < 0 || (long)peOff + 24 > fs.Length)
                    {
                        res.Error = "Invalid PE header offset";
                        return res;
                    }
                    byte[] pe = ReadAt(fs, peOff, 24);
                    if (pe[0] != 0x50 || pe[1] != 0x45 || pe[2] != 0 || pe[3] != 0)
                    {
                        res.IsPe = false;
                        res.Error = "Invalid PE signature";
                        return res;
                    }
                    ushort machine = BitConverter.ToUInt16(pe, 4);
                    res.Machine = string.Format("0x{0:X4}", machine);
                    int numSections = BitConverter.ToUInt16(pe, 6);
                    int optSize = BitConverter.ToUInt16(pe, 20);
                    if (numSections <= 0 || numSections > 96)
                    {
                        res.Error = "Invalid PE section count";
                        numSections = 0;
                    }
                    long optOff = (long)peOff + 24;
                    bool plus = false;
                    bool validMagic = false;
                    uint importRva = 0;
                    uint[] va = null;
                    uint[] vs = null;
                    uint[] rs = null;
                    uint[] rp = null;
                    if (numSections > 0 && optSize >= 2 && optOff + optSize <= fs.Length && optSize <= 4096)
                    {
                        byte[] opt = ReadAt(fs, optOff, optSize);
                        ushort magic = BitConverter.ToUInt16(opt, 0);
                        plus = magic == 0x20B;
                        validMagic = plus || magic == 0x10B;
                        if (validMagic)
                        {
                            res.Is64Bit = plus;
                            int ddOff = plus ? 112 : 96;
                            if (opt.Length >= ddOff + 8)
                            {
                                uint numDirs = BitConverter.ToUInt32(opt, ddOff - 4);
                                if (numDirs > 1) importRva = BitConverter.ToUInt32(opt, ddOff + 8);
                            }
                        }
                        long secOff = optOff + optSize;
                        if (secOff + (long)numSections * 40 <= fs.Length)
                        {
                            byte[] secs = ReadAt(fs, secOff, numSections * 40);
                            va = new uint[numSections];
                            vs = new uint[numSections];
                            rs = new uint[numSections];
                            rp = new uint[numSections];
                            for (int i = 0; i < numSections; i++)
                            {
                                int b = i * 40;
                                string name = Encoding.ASCII.GetString(secs, b, 8).TrimEnd('\0');
                                vs[i] = BitConverter.ToUInt32(secs, b + 8);
                                va[i] = BitConverter.ToUInt32(secs, b + 12);
                                rs[i] = BitConverter.ToUInt32(secs, b + 16);
                                rp[i] = BitConverter.ToUInt32(secs, b + 20);
                                ClayPotatoSectionInfo info = new ClayPotatoSectionInfo();
                                info.Name = name;
                                info.VirtualAddress = va[i];
                                info.VirtualSize = vs[i];
                                info.PointerToRawData = rp[i];
                                info.SizeOfRawData = rs[i];
                                info.VirtualAddressHex = string.Format("0x{0:X8}", va[i]);
                                info.FileOffsetHex = string.Format("0x{0:X8}", rp[i]);
                                sections.Add(info);
                            }
                        }
                    }

                    if (machine == 0x8664) res.Architecture = "x64";
                    else if (machine == 0x14C) res.Architecture = "x86";
                    else if (machine == 0xAA64) res.Architecture = "arm64";
                    else res.Architecture = "unknown";

                    if (validMagic && importRva > 0 && va != null)
                    {
                        long descOff = MapRva(importRva, numSections, va, vs, rs, rp);
                        if (descOff >= 0)
                        {
                            for (int i = 0; i < 1024; i++)
                            {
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
                                if (dll.Length == 0) continue;
                                string lower = dll.ToLowerInvariant();
                                if (importedSeen.Add(lower)) importedList.Add(lower);
                                if (lower == "d3d9.dll") apis.Add("DX9");
                                else if (lower == "d3d10.dll" || lower == "d3d10core.dll" || lower == "d3d10_1.dll") apis.Add("DX10");
                                else if (lower == "d3d11.dll") apis.Add("DX11");
                                else if (lower == "d3d12.dll") apis.Add("DX12");

                                bool relevant = lower == "d3d11.dll" || lower == "dxgi.dll" || lower == "d3d9.dll" ||
                                                lower == "d3d10.dll" || lower == "d3d10core.dll" || lower == "d3d12.dll";
                                if (relevant && entries.Count < 1024)
                                {
                                    uint thunkRva = oft != 0 ? oft : ft;
                                    long thunkOff = MapRva(thunkRva, numSections, va, vs, rs, rp);
                                    if (thunkOff >= 0)
                                    {
                                        int step = plus ? 8 : 4;
                                        for (int idx = 0; idx < 2048; idx++)
                                        {
                                            long toff = thunkOff + (long)idx * step;
                                            if (toff + step > fs.Length) break;
                                            byte[] tb = ReadAt(fs, toff, step);
                                            ulong val = plus ? BitConverter.ToUInt64(tb, 0) : (ulong)BitConverter.ToUInt32(tb, 0);
                                            if (val == 0) break;
                                            bool ordinal = plus ? ((val & 0x8000000000000000UL) != 0) : ((val & 0x80000000UL) != 0);
                                            string fn = "";
                                            uint nrva = 0;
                                            if (ordinal)
                                            {
                                                fn = "#" + (val & 0xFFFFUL).ToString();
                                            }
                                            else
                                            {
                                                nrva = (uint)(val & 0x7FFFFFFFUL);
                                                long noff = MapRva(nrva, numSections, va, vs, rs, rp);
                                                if (noff < 0) continue;
                                                fn = ReadCString(fs, noff + 2, 512);
                                                if (fn.Length == 0) continue;
                                            }
                                            long iatLong = (long)ft + (long)idx * step;
                                            if (iatLong > 0xFFFFFFFFL) break;
                                            uint iatRva = (uint)iatLong;
                                            long iatFile = MapRva(iatRva, numSections, va, vs, rs, rp);
                                            ClayPotatoImportEntry e = new ClayPotatoImportEntry();
                                            e.Dll = lower;
                                            e.Function = fn;
                                            e.IsOrdinal = ordinal;
                                            e.IatRva = iatRva;
                                            e.IatRvaHex = string.Format("0x{0:X8}", iatRva);
                                            e.IatFileOffset = iatFile;
                                            e.IatFileOffsetHex = Hex8(iatFile);
                                            e.NameRva = nrva;
                                            e.NameRvaHex = nrva > 0 ? string.Format("0x{0:X8}", nrva) : "";
                                            long nameFile = nrva > 0 ? MapRva(nrva, numSections, va, vs, rs, rp) : -1;
                                            e.NameFileOffset = nameFile;
                                            e.NameFileOffsetHex = Hex8(nameFile);
                                            entries.Add(e);
                                            if (entries.Count >= 1024) break;
                                            if (lower == "d3d9.dll") d3d9Imports.Add(fn);
                                            else if (lower == "d3d11.dll") d3d11Imports.Add(fn);
                                            else if (lower == "dxgi.dll") dxgiImports.Add(fn);
                                        }
                                    }
                                }
                            }
                        }
                    }

                    try
                    {
                        fs.Position = 0;
                        using (SHA256 sha = SHA256.Create())
                        {
                            byte[] hash = sha.ComputeHash(fs);
                            StringBuilder sb = new StringBuilder(hash.Length * 2);
                            for (int i = 0; i < hash.Length; i++) sb.Append(hash[i].ToString("x2"));
                            res.Sha256 = sb.ToString();
                        }
                    }
                    catch { }
                }

                List<string> apiList = new List<string>();
                string[] apiOrder = new string[] { "DX9", "DX10", "DX11", "DX12" };
                for (int i = 0; i < apiOrder.Length; i++) if (apis.Contains(apiOrder[i])) apiList.Add(apiOrder[i]);
                res.ImportedDlls = importedList.ToArray();
                res.DetectedApis = apiList.ToArray();
                res.D3D9Imports = d3d9Imports.ToArray();
                res.D3D11Imports = d3d11Imports.ToArray();
                res.DxgiImports = dxgiImports.ToArray();
                res.ImportEntries = entries.ToArray();
                res.Sections = sections.ToArray();
            }
            catch (Exception ex)
            {
                res.Error = ex.Message;
            }
            return res;
        }

        private static List<SectionSpan> ParseSectionsFromBytes(byte[] data)
        {
            List<SectionSpan> list = new List<SectionSpan>();
            try
            {
                if (data == null || data.Length < 64 || data[0] != 0x4D || data[1] != 0x5A) return list;
                int peOff = BitConverter.ToInt32(data, 0x3C);
                if (peOff < 0 || peOff + 24 > data.Length) return list;
                if (data[peOff] != 0x50 || data[peOff + 1] != 0x45) return list;
                int numSections = BitConverter.ToUInt16(data, peOff + 6);
                int optSize = BitConverter.ToUInt16(data, peOff + 20);
                if (numSections <= 0 || numSections > 96) return list;
                long secOff = (long)peOff + 24 + optSize;
                if (secOff + (long)numSections * 40 > data.Length) return list;
                for (int i = 0; i < numSections; i++)
                {
                    int b = (int)secOff + i * 40;
                    SectionSpan s = new SectionSpan();
                    s.Name = Encoding.ASCII.GetString(data, b, 8).TrimEnd('\0');
                    s.VSize = BitConverter.ToUInt32(data, b + 8);
                    s.VA = BitConverter.ToUInt32(data, b + 12);
                    s.RawSize = BitConverter.ToUInt32(data, b + 16);
                    s.RawPtr = BitConverter.ToUInt32(data, b + 20);
                    list.Add(s);
                }
            }
            catch { }
            return list;
        }

        private static void AddSigMatch(List<ClayPotatoSigMatch> matches, List<SectionSpan> sections, string id, string pattern, string enc, long fileOffset)
        {
            ClayPotatoSigMatch m = new ClayPotatoSigMatch();
            m.Id = id;
            m.Pattern = pattern;
            m.Encoding = enc;
            m.FileOffset = fileOffset;
            bool found = false;
            for (int i = 0; i < sections.Count; i++)
            {
                SectionSpan s = sections[i];
                long start = s.RawPtr;
                long end = start + s.RawSize;
                if (fileOffset >= start && fileOffset < end)
                {
                    m.Section = s.Name;
                    m.Rva = (long)s.VA + (fileOffset - start);
                    found = true;
                    break;
                }
            }
            if (!found)
            {
                m.Section = "(headers)";
                m.Rva = fileOffset;
            }
            m.FileOffsetHex = string.Format("0x{0:X8}", fileOffset);
            m.RvaHex = string.Format("0x{0:X8}", m.Rva);
            matches.Add(m);
        }

        public static ClayPotatoSigResult ScanSignatures(string path, string[] ids, string[] patterns, int maxPerPattern)
        {
            ClayPotatoSigResult result = new ClayPotatoSigResult();
            try
            {
                if (string.IsNullOrEmpty(path) || !File.Exists(path))
                {
                    result.Error = "File not found";
                    return result;
                }
                FileInfo fi = new FileInfo(path);
                if (fi.Length > 512L * 1024L * 1024L)
                {
                    result.Error = "File is larger than the 512 MB bounded signature scan limit.";
                    return result;
                }
                if (ids == null || patterns == null || ids.Length != patterns.Length)
                {
                    result.Error = "Signature id and pattern arrays must match.";
                    return result;
                }
                if (maxPerPattern < 1) maxPerPattern = 8;
                if (maxPerPattern > 32) maxPerPattern = 32;
                byte[] data = File.ReadAllBytes(path);
                result.ScannedBytes = data.Length;
                result.PatternsScanned = ids.Length;
                List<SectionSpan> sections = ParseSectionsFromBytes(data);
                List<ClayPotatoSigMatch> matches = new List<ClayPotatoSigMatch>();
                int count = ids.Length;
                int[] added = new int[count];
                int chunkSize = 4 * 1024 * 1024;
                int overlap = 1024;
                for (int chunkStart = 0; chunkStart < data.Length; chunkStart += chunkSize)
                {
                    int validEnd = Math.Min(chunkStart + chunkSize, data.Length);
                    int chunkLen = Math.Min(chunkSize + overlap, data.Length - chunkStart);
                    char[] chars = new char[chunkLen];
                    for (int i = 0; i < chunkLen; i++) chars[i] = (char)data[chunkStart + i];
                    string ascii = new string(chars);
                    int uniLen = chunkLen & ~1;
                    string uni = uniLen >= 2 ? Encoding.Unicode.GetString(data, chunkStart, uniLen) : "";
                    for (int p = 0; p < count; p++)
                    {
                        if (added[p] >= maxPerPattern) continue;
                        string pat = patterns[p];
                        if (string.IsNullOrEmpty(pat)) continue;
                        int pos = 0;
                        while (added[p] < maxPerPattern)
                        {
                            int idx = ascii.IndexOf(pat, pos, StringComparison.Ordinal);
                            if (idx < 0) break;
                            long off = (long)chunkStart + idx;
                            pos = idx + 1;
                            if (off >= validEnd) break;
                            AddSigMatch(matches, sections, ids[p], pat, "ascii", off);
                            added[p]++;
                        }
                        pos = 0;
                        while (added[p] < maxPerPattern)
                        {
                            int idx = uni.IndexOf(pat, pos, StringComparison.Ordinal);
                            if (idx < 0) break;
                            long off = (long)chunkStart + (long)idx * 2;
                            pos = idx + 1;
                            if (off >= validEnd) break;
                            AddSigMatch(matches, sections, ids[p], pat, "utf16le", off);
                            added[p]++;
                        }
                    }
                }
                result.Matches = matches.ToArray();
            }
            catch (Exception ex)
            {
                result.Error = ex.Message;
            }
            return result;
        }
    }
}
