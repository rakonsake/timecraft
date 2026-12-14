using System.Buffers.Binary;
using System.Text;

namespace TimeCraft.Core;

/// <summary>
/// Minimal Apple binary property list ("bplist00") reader and writer, enough for what the Mac's
/// PropertyListEncoder produces inside .tcf attachments: dictionaries, arrays, strings, data,
/// booleans, integers and reals. Values: Dictionary&lt;string, object&gt;, List&lt;object&gt;, string,
/// byte[], bool, long, double.
/// </summary>
public static class BinaryPlist
{
    static readonly byte[] Magic = "bplist00"u8.ToArray();

    // MARK: Read

    public static object Read(ReadOnlySpan<byte> data)
    {
        if (data.Length < Magic.Length + 32 || !data[..8].SequenceEqual(Magic))
            throw new InvalidDataException("Not a binary property list.");
        var trailer = data[^32..];
        int offsetSize = trailer[6], refSize = trailer[7];
        var count = checked((int)BinaryPrimitives.ReadUInt64BigEndian(trailer[8..]));
        var top = checked((int)BinaryPrimitives.ReadUInt64BigEndian(trailer[16..]));
        var tableAt = checked((int)BinaryPrimitives.ReadUInt64BigEndian(trailer[24..]));
        if (offsetSize is < 1 or > 8 || refSize is < 1 or > 8 || count <= 0 || top >= count ||
            tableAt < 8 || (long)tableAt + (long)count * offsetSize > data.Length - 32)
            throw new InvalidDataException("Corrupt property list trailer.");
        var offsets = new int[count];
        for (var i = 0; i < count; i++)
            offsets[i] = checked((int)ReadUInt(data.Slice(tableAt + i * offsetSize, offsetSize)));
        var reader = new Reader(data.ToArray(), offsets, refSize);
        return reader.Object(top, 0);
    }

    sealed class Reader(byte[] data, int[] offsets, int refSize)
    {
        public object Object(int index, int depth)
        {
            if (depth > 64) throw new InvalidDataException("Property list nested too deeply.");
            if ((uint)index >= offsets.Length) throw new InvalidDataException("Bad object reference.");
            var at = offsets[index];
            if ((uint)at >= data.Length - 32) throw new InvalidDataException("Bad object offset.");
            var marker = data[at];
            int type = marker >> 4, info = marker & 0x0F;
            switch (type)
            {
                case 0x0:
                    return info switch
                    {
                        0x8 => false,
                        0x9 => true,
                        _ => throw new InvalidDataException($"Unsupported plist marker 0x{marker:X2}."),
                    };
                case 0x1:
                    {
                        var n = 1 << info;
                        var span = data.AsSpan(at + 1, n);
                        return n switch
                        {
                            1 => (long)span[0],
                            2 => (long)BinaryPrimitives.ReadUInt16BigEndian(span),
                            4 => (long)BinaryPrimitives.ReadUInt32BigEndian(span),
                            8 => BinaryPrimitives.ReadInt64BigEndian(span),
                            16 => BinaryPrimitives.ReadInt64BigEndian(span[8..]),
                            _ => throw new InvalidDataException("Bad integer size."),
                        };
                    }
                case 0x2:
                    return info switch
                    {
                        2 => (double)BinaryPrimitives.ReadSingleBigEndian(data.AsSpan(at + 1, 4)),
                        3 => BinaryPrimitives.ReadDoubleBigEndian(data.AsSpan(at + 1, 8)),
                        _ => throw new InvalidDataException("Bad real size."),
                    };
                case 0x3:
                    return BinaryPrimitives.ReadDoubleBigEndian(data.AsSpan(at + 1, 8)); // date: seconds since 2001
                case 0x4:
                    {
                        var (len, start) = Length(at, info);
                        return data.AsSpan(start, len).ToArray();
                    }
                case 0x5:
                    {
                        var (len, start) = Length(at, info);
                        return Encoding.ASCII.GetString(data, start, len);
                    }
                case 0x6:
                    {
                        var (len, start) = Length(at, info);
                        return Encoding.BigEndianUnicode.GetString(data, start, checked(len * 2));
                    }
                case 0x7:
                    {
                        var (len, start) = Length(at, info);
                        return Encoding.UTF8.GetString(data, start, len);
                    }
                case 0xA:
                    {
                        var (len, start) = Length(at, info);
                        var list = new List<object>(len);
                        for (var i = 0; i < len; i++) list.Add(Object(Ref(start + i * refSize), depth + 1));
                        return list;
                    }
                case 0xD:
                    {
                        var (len, start) = Length(at, info);
                        var dict = new Dictionary<string, object>(len, StringComparer.Ordinal);
                        for (var i = 0; i < len; i++)
                        {
                            var key = Object(Ref(start + i * refSize), depth + 1) as string
                                      ?? throw new InvalidDataException("Dictionary key is not a string.");
                            dict[key] = Object(Ref(start + (len + i) * refSize), depth + 1);
                        }
                        return dict;
                    }
                default:
                    throw new InvalidDataException($"Unsupported plist marker 0x{marker:X2}.");
            }
        }

        int Ref(int at) => checked((int)ReadUInt(data.AsSpan(at, refSize)));

        (int Length, int Start) Length(int at, int info)
        {
            if (info != 0xF) return (info, at + 1);
            var m = data[at + 1];
            if (m >> 4 != 0x1) throw new InvalidDataException("Bad length marker.");
            var n = 1 << (m & 0x0F);
            var len = checked((int)ReadUInt(data.AsSpan(at + 2, n)));
            return (len, at + 2 + n);
        }
    }

    static ulong ReadUInt(ReadOnlySpan<byte> s)
    {
        ulong v = 0;
        foreach (var b in s) v = (v << 8) | b;
        return v;
    }

    // MARK: Write

    public static byte[] Write(object root)
    {
        var objects = new List<object>();
        var refs = new List<int[]>();
        Flatten(root, objects, refs);
        var refSize = objects.Count < 256 ? 1 : objects.Count < 65536 ? 2 : 4;

        using var ms = new MemoryStream();
        ms.Write(Magic);
        var offsets = new long[objects.Count];
        for (var i = 0; i < objects.Count; i++)
        {
            offsets[i] = ms.Position;
            WriteObject(ms, objects[i], refs[i], refSize);
        }
        var tableAt = ms.Position;
        var offsetSize = tableAt < 256 ? 1 : tableAt < 65536 ? 2 : tableAt <= uint.MaxValue ? 4 : 8;
        foreach (var o in offsets) WriteUInt(ms, (ulong)o, offsetSize);
        Span<byte> trailer = stackalloc byte[32];
        trailer.Clear();
        trailer[6] = (byte)offsetSize;
        trailer[7] = (byte)refSize;
        BinaryPrimitives.WriteUInt64BigEndian(trailer[8..], (ulong)objects.Count);
        BinaryPrimitives.WriteUInt64BigEndian(trailer[16..], 0);
        BinaryPrimitives.WriteUInt64BigEndian(trailer[24..], (ulong)tableAt);
        ms.Write(trailer);
        return ms.ToArray();
    }

    static int Flatten(object value, List<object> objects, List<int[]> refs)
    {
        var index = objects.Count;
        objects.Add(value);
        refs.Add([]);
        switch (value)
        {
            case IDictionary<string, object> dict:
                {
                    var keys = dict.Keys.OrderBy(k => k, StringComparer.Ordinal).ToList();
                    var r = new int[keys.Count * 2];
                    for (var i = 0; i < keys.Count; i++) r[i] = Flatten(keys[i], objects, refs);
                    for (var i = 0; i < keys.Count; i++) r[keys.Count + i] = Flatten(dict[keys[i]], objects, refs);
                    refs[index] = r;
                    break;
                }
            case IList<object> list:
                {
                    var r = new int[list.Count];
                    for (var i = 0; i < list.Count; i++) r[i] = Flatten(list[i], objects, refs);
                    refs[index] = r;
                    break;
                }
            case string or byte[] or bool or long or int or double:
                break;
            default:
                throw new ArgumentException($"Cannot write {value.GetType().Name} to a property list.");
        }
        return index;
    }

    static void WriteObject(Stream s, object value, int[] refs, int refSize)
    {
        switch (value)
        {
            case bool b:
                s.WriteByte(b ? (byte)0x09 : (byte)0x08);
                break;
            case int i:
                WriteInt(s, i);
                break;
            case long l:
                WriteInt(s, l);
                break;
            case double d:
                s.WriteByte(0x23);
                Span<byte> buf = stackalloc byte[8];
                BinaryPrimitives.WriteDoubleBigEndian(buf, d);
                s.Write(buf);
                break;
            case byte[] bytes:
                WriteHeader(s, 0x4, bytes.Length);
                s.Write(bytes);
                break;
            case string str when str.All(c => c < 0x80):
                WriteHeader(s, 0x5, str.Length);
                s.Write(Encoding.ASCII.GetBytes(str));
                break;
            case string str:
                WriteHeader(s, 0x6, str.Length); // UTF-16 code units
                s.Write(Encoding.BigEndianUnicode.GetBytes(str));
                break;
            case IDictionary<string, object>:
                WriteHeader(s, 0xD, refs.Length / 2);
                foreach (var r in refs) WriteUInt(s, (ulong)r, refSize);
                break;
            case IList<object>:
                WriteHeader(s, 0xA, refs.Length);
                foreach (var r in refs) WriteUInt(s, (ulong)r, refSize);
                break;
        }
    }

    static void WriteHeader(Stream s, int type, int length)
    {
        if (length < 15)
        {
            s.WriteByte((byte)((type << 4) | length));
            return;
        }
        s.WriteByte((byte)((type << 4) | 0xF));
        WriteInt(s, length);
    }

    static void WriteInt(Stream s, long v)
    {
        if (v >= 0 && v <= byte.MaxValue) { s.WriteByte(0x10); s.WriteByte((byte)v); }
        else if (v >= 0 && v <= ushort.MaxValue) { s.WriteByte(0x11); WriteUInt(s, (ulong)v, 2); }
        else if (v >= 0 && v <= uint.MaxValue) { s.WriteByte(0x12); WriteUInt(s, (ulong)v, 4); }
        else { s.WriteByte(0x13); WriteUInt(s, unchecked((ulong)v), 8); }
    }

    static void WriteUInt(Stream s, ulong v, int size)
    {
        for (var i = size - 1; i >= 0; i--) s.WriteByte((byte)(v >> (8 * i)));
    }
}
