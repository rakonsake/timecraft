using System.Runtime.InteropServices;
using TimeCraft.Core;

namespace TimeCraft.Windows.Native;

/// <summary>Keeps each team's device key encrypted for this Windows user (DPAPI, CurrentUser scope).</summary>
internal sealed class DpapiKeyProtector : IKeyProtector
{
    [StructLayout(LayoutKind.Sequential)]
    struct Blob { public int Size; public IntPtr Data; }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CryptProtectData(ref Blob input, string? description, IntPtr entropy, IntPtr reserved, IntPtr prompt, int flags, out Blob output);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    static extern bool CryptUnprotectData(ref Blob input, IntPtr description, IntPtr entropy, IntPtr reserved, IntPtr prompt, int flags, out Blob output);

    [DllImport("kernel32.dll")] static extern IntPtr LocalFree(IntPtr mem);

    const int UiForbidden = 0x1;
    static readonly byte[] Magic = "TCK1"u8.ToArray();

    public byte[] Protect(byte[] data) => [.. Magic, .. Run(data, protect: true)];

    public byte[] Unprotect(byte[] data)
    {
        if (data.Length < 4 || !data.AsSpan(0, 4).SequenceEqual(Magic))
            throw new System.Security.Cryptography.CryptographicException("This team key was not saved by TimeCraft for Windows.");
        return Run(data[4..], protect: false);
    }

    static byte[] Run(byte[] data, bool protect)
    {
        var handle = GCHandle.Alloc(data, GCHandleType.Pinned);
        try
        {
            var input = new Blob { Size = data.Length, Data = handle.AddrOfPinnedObject() };
            var ok = protect
                ? CryptProtectData(ref input, "TimeCraft team key", IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, UiForbidden, out var output)
                : CryptUnprotectData(ref input, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, UiForbidden, out output);
            if (!ok) throw new System.Security.Cryptography.CryptographicException(Marshal.GetLastWin32Error());
            try
            {
                var result = new byte[output.Size];
                Marshal.Copy(output.Data, result, 0, output.Size);
                return result;
            }
            finally { LocalFree(output.Data); }
        }
        finally { handle.Free(); }
    }
}
