// SPDX-License-Identifier: GPL-3.0-only
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text;
using System.Security.Cryptography;

public sealed class LocalBuild {
    public string Version, Executable, Arguments;
    public sealed class Entry {
        public string Path;
        public byte[] Hash;
        public string[] Tags;
        public long Size;
    }
    public Entry[] Files;

    static int Count(BinaryReader r, int limit) {
        int value = r.ReadInt32();
        if (value < 0 || value > limit) throw new InvalidDataException("Invalid array size");
        return value;
    }
    static string Text(BinaryReader r) {
        int n = r.ReadInt32();
        if (Math.Abs((long)n) > 32768) throw new InvalidDataException("Invalid string size");
        byte[] bytes = r.ReadBytes(n < 0 ? -2*n : n);
        return (n < 0 ? Encoding.Unicode : Encoding.UTF8).GetString(bytes).TrimEnd('\0');
    }
    static long SectionEnd(BinaryReader r) {
        long start = r.BaseStream.Position;
        uint size = r.ReadUInt32();
        if (size < 4 || start + size > r.BaseStream.Length) throw new InvalidDataException("Invalid section");
        return start + size;
    }
    public static LocalBuild Read(string path) {
        using (var stream = File.OpenRead(path))
        using (var header = new BinaryReader(stream)) {
            if (header.ReadUInt32() != 0x44BEC00C) throw new InvalidDataException("Unsupported manifest");
            int offset = header.ReadInt32(), size = header.ReadInt32(), packed = header.ReadInt32();
            byte[] expected = header.ReadBytes(20);
            if (header.ReadByte() != 1 || size <= 0 || size > 128*1024*1024 ||
                offset < 37 || (long)offset + packed != stream.Length) throw new InvalidDataException("Unsupported header");
            stream.Position = offset;
            byte[] data = new byte[size];
            using (var zip = new ZLibStream(stream, CompressionMode.Decompress)) {
                int pos = 0;
                while (pos < size) {
                    int n = zip.Read(data,pos,size-pos);
                    if (n == 0) throw new EndOfStreamException();
                    pos += n;
                }
                if (zip.ReadByte() != -1) throw new InvalidDataException("Payload exceeds declared size");
            }
            if (!SHA1.HashData(data).SequenceEqual(expected)) throw new InvalidDataException("Manifest checksum mismatch");
            using (var r = new BinaryReader(new MemoryStream(data))) {
                var build = new LocalBuild();
                long meta = SectionEnd(r);
                r.BaseStream.Position += 10; // metadata version, feature level, file-data flag and app ID
                if (Text(r) != "FortniteReleaseBuilds") throw new InvalidDataException("Expected Fortnite manifest");
                build.Version = Text(r);
                build.Executable = Text(r);
                build.Arguments = Text(r);
                r.BaseStream.Position = meta;
                long chunks = SectionEnd(r);
                r.BaseStream.Position = chunks;
                long filesEnd = SectionEnd(r);
                r.ReadByte();
                build.Files = new Entry[Count(r,200000)];
                foreach (int i in Enumerable.Range(0,build.Files.Length)) build.Files[i] = new Entry { Path = Text(r) };
                foreach (var f in build.Files) if (Text(r).Length != 0) throw new InvalidDataException("Linked file unsupported");
                foreach (var f in build.Files) f.Hash = r.ReadBytes(20);
                r.BaseStream.Position += build.Files.Length;
                foreach (var f in build.Files) {
                    f.Tags = new string[Count(r,1024)];
                    for (int i=0;i<f.Tags.Length;i++) f.Tags[i] = Text(r);
                }
                foreach (var f in build.Files) {
                    int n = Count(r,2000000);
                    for (int i=0;i<n;i++) {
                        long end = SectionEnd(r);
                        if (end-r.BaseStream.Position < 24 || end > filesEnd) throw new InvalidDataException("Invalid file part");
                        r.BaseStream.Position += 20;
                        f.Size += r.ReadUInt32();
                        r.BaseStream.Position = end;
                    }
                }
                return build;
            }
        }
    }
}
