using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace ArvelaRevitExporter
{
    /// <summary>
    /// Arvela Binary Format (TBEB) v1 Specification:
    /// Magic: 'T','B','E','B' (0x42454254)
    /// High-performance zero-copy capable binary format for architectural BIM elements.
    /// Replaces 200+ MB verbose JSON with 15-25 MB compact binary stream.
    /// </summary>
    public static class ArvelaBinaryConstants
    {
        public const uint Magic = 0x42454254; // 'T','B','E','B'
        public const uint Version = 1;
        public const uint Version2 = 2;
        public const ushort ChunkVersion1 = 1;

        public const ushort KindLevel = 0;
        public const ushort KindWall = 1;
        public const ushort KindDoor = 2;
        public const ushort KindWindow = 3;
        public const ushort KindFloor = 4;
        public const ushort KindRoof = 5;
        public const ushort KindColumn = 6;
        public const ushort KindBeam = 7;
        public const ushort KindStair = 8;
        public const ushort KindRoom = 9;
        public const ushort KindProxy = 10;
        public const ushort KindCeiling = 11;

        public static ushort StringToKind(string kind)
        {
            if (string.IsNullOrWhiteSpace(kind)) return KindProxy;
            string k = kind.Trim().ToLowerInvariant();
            if (k == "level" || k == "levels") return KindLevel;
            if (k.Contains("mullion") || k.Contains("panel")) return KindProxy;
            if (k.Contains("railing") || k.Contains("baluster")) return KindProxy;
            if (k.Contains("wall") || k == "walls") return KindWall;
            if (k.Contains("door") || k == "doors") return KindDoor;
            if (k.Contains("window") || k == "windows") return KindWindow;
            if (k.Contains("floor") || k == "floors" || k.Contains("slab")) return KindFloor;
            if (k.Contains("roof") || k == "roofs" || k.Contains("fascia") || k.Contains("gutter") || k.Contains("soffit")) return KindRoof;
            if (k.Contains("column") || k == "columns") return KindColumn;
            if (k.Contains("beam") || k.Contains("framing")) return KindBeam;
            if (k.Contains("stair") || k == "stairs") return KindStair;
            if (k.Contains("railing") || k.Contains("baluster")) return KindProxy;
            if (k.Contains("ceiling") || k == "ceilings") return KindCeiling;
            if (k.Contains("room") || k == "rooms") return KindRoom;
            return KindProxy;
        }

        public static string KindToString(ushort kind) => kind switch
        {
            KindLevel => "Level",
            KindWall => "Wall",
            KindDoor => "Door",
            KindWindow => "Window",
            KindFloor => "Floor",
            KindRoof => "Roof",
            KindColumn => "Column",
            KindBeam => "Beam",
            KindStair => "Stair",
            KindRoom => "Room",
            KindCeiling => "Ceiling",
            _ => "Proxy"
        };
    }

    public class BinaryElementRecord
    {
        public long Id { get; set; }
        public ushort Kind { get; set; }
        public string Name { get; set; } = string.Empty;
        public uint Revision { get; set; }
        public long LevelId { get; set; }
        public double PosX { get; set; }
        public double PosY { get; set; }
        public double PosZ { get; set; }
        public double Width { get; set; }
        public double Depth { get; set; }
        public double Height { get; set; }

        public float[]? Vertices { get; set; } // [x, y, z, x, y, z, ...]
        public int[]? Indices { get; set; }

        public Dictionary<string, string> Metadata { get; set; } = new Dictionary<string, string>();
    }

    public class BinarySymbolMeshRecord
    {
        public uint SymbolId { get; set; }
        public float[] Vertices { get; set; } = Array.Empty<float>(); // local [x, y, z, ...] in meters
        public int[] Indices { get; set; } = Array.Empty<int>();
    }

    public class BinarySymbolInstanceRecord
    {
        public long Id { get; set; }
        public ushort Kind { get; set; }
        public string Name { get; set; } = string.Empty;
        public uint Revision { get; set; }
        public long LevelId { get; set; }
        public double PosX { get; set; }
        public double PosY { get; set; }
        public double PosZ { get; set; }
        public double Width { get; set; }
        public double Depth { get; set; }
        public double Height { get; set; }
        public uint SymbolId { get; set; }
        public float[] Transform3x4 { get; set; } = new float[12]; // row-major 3x4 affine matrix in meters
        public Dictionary<string, string> Metadata { get; set; } = new Dictionary<string, string>();
    }

    public class BinaryProjectDocument
    {
        public string ProjectName { get; set; } = "Arvela Project";
        public List<(long Id, string Name, double Elevation)> Levels { get; set; } = new List<(long, string, double)>();
        public List<BinaryElementRecord> Elements { get; set; } = new List<BinaryElementRecord>();
        public List<BinarySymbolMeshRecord> Symbols { get; set; } = new List<BinarySymbolMeshRecord>();
        public List<BinarySymbolInstanceRecord> SymbolInstances { get; set; } = new List<BinarySymbolInstanceRecord>();
    }

    public static class ArvelaBinaryWriter
    {
        public static void Write(Stream stream, BinaryProjectDocument project)
        {
            using var writer = new BinaryWriter(stream, Encoding.UTF8, leaveOpen: true);

            // 1. 16-byte TBEB v2 Header
            writer.Write(ArvelaBinaryConstants.Magic);
            writer.Write(ArvelaBinaryConstants.Version2);
            writer.Write((uint)0); // Flags
            writer.Write((uint)0); // Reserved

            long nextId = 1;
            foreach (var lvl in project.Levels)
                if (lvl.Id >= nextId) nextId = lvl.Id + 1;
            foreach (var elem in project.Elements)
                if (elem.Id >= nextId) nextId = elem.Id + 1;
            foreach (var inst in project.SymbolInstances)
                if (inst.Id >= nextId) nextId = inst.Id + 1;

            using var chunkStream = new MemoryStream(65536);
            using var cw = new BinaryWriter(chunkStream, Encoding.UTF8, leaveOpen: true);

            // 2. META chunk
            WriteChunk(writer, chunkStream, cw, "META", ArvelaBinaryConstants.ChunkVersion1, () =>
            {
                WriteString(cw, project.ProjectName);
                cw.Write(nextId);
            });

            // 3. LEVL chunk
            if (project.Levels.Count > 0)
            {
                WriteChunk(writer, chunkStream, cw, "LEVL", ArvelaBinaryConstants.ChunkVersion1, () =>
                {
                    cw.Write((uint)project.Levels.Count);
                    foreach (var lvl in project.Levels)
                    {
                        cw.Write(lvl.Id);
                        WriteString(cw, lvl.Name);
                        cw.Write(lvl.Elevation);
                        cw.Write(3.0); // default_wall_height_meters
                        cw.Write((byte)1); // is_story
                    }
                });
            }

            // 4. SYMB chunk (shared symbol geometry table)
            if (project.Symbols.Count > 0)
            {
                WriteChunk(writer, chunkStream, cw, "SYMB", ArvelaBinaryConstants.ChunkVersion1, () =>
                {
                    cw.Write((uint)project.Symbols.Count);
                    foreach (var sym in project.Symbols)
                    {
                        cw.Write(sym.SymbolId);
                        WriteFloatArray(cw, sym.Vertices);
                        WriteIntArray(cw, sym.Indices);
                    }
                });
            }

            // 5. INST chunk (full-mesh elements)
            if (project.Elements.Count > 0)
            {
                WriteChunk(writer, chunkStream, cw, "INST", ArvelaBinaryConstants.ChunkVersion1, () =>
                {
                    cw.Write((uint)project.Elements.Count);
                    foreach (var elem in project.Elements)
                    {
                        WriteElementHeader(cw, elem.Id, elem.Kind, elem.Name, elem.Revision, elem.LevelId,
                            elem.PosX, elem.PosY, elem.PosZ, elem.Width, elem.Depth, elem.Height);
                        WriteFloatArray(cw, elem.Vertices);
                        WriteIntArray(cw, elem.Indices);
                        WriteMetadata(cw, elem.Metadata);
                    }
                });
            }

            // 6. SINS chunk (symbol instances referencing SYMB by SymbolId + 3x4 transform)
            if (project.SymbolInstances.Count > 0)
            {
                WriteChunk(writer, chunkStream, cw, "SINS", ArvelaBinaryConstants.ChunkVersion1, () =>
                {
                    cw.Write((uint)project.SymbolInstances.Count);
                    foreach (var inst in project.SymbolInstances)
                    {
                        WriteElementHeader(cw, inst.Id, inst.Kind, inst.Name, inst.Revision, inst.LevelId,
                            inst.PosX, inst.PosY, inst.PosZ, inst.Width, inst.Depth, inst.Height);
                        cw.Write(inst.SymbolId);
                        for (int i = 0; i < 12; i++)
                        {
                            cw.Write(i < inst.Transform3x4.Length ? inst.Transform3x4[i] : 0f);
                        }
                        WriteMetadata(cw, inst.Metadata);
                    }
                });
            }

            // 7. END! chunk
            WriteChunk(writer, chunkStream, cw, "END!", ArvelaBinaryConstants.ChunkVersion1, () => { });

            writer.Flush();
        }

        private static void WriteChunk(
            BinaryWriter rootWriter,
            MemoryStream chunkStream,
            BinaryWriter chunkWriter,
            string tag,
            ushort chunkVersion,
            Action writePayload)
        {
            chunkStream.Position = 0;
            chunkStream.SetLength(0);
            writePayload();
            chunkWriter.Flush();

            for (int i = 0; i < 4; i++)
                rootWriter.Write((byte)tag[i]);
            rootWriter.Write((ushort)0); // chunk_flags
            rootWriter.Write(chunkVersion);
            ulong payloadSize = (ulong)chunkStream.Length;
            rootWriter.Write(payloadSize);
            if (payloadSize > 0)
            {
                rootWriter.Write(chunkStream.GetBuffer(), 0, (int)payloadSize);
            }
        }

        private static void WriteElementHeader(
            BinaryWriter writer,
            long id, ushort kind, string name, uint revision, long levelId,
            double posX, double posY, double posZ, double width, double depth, double height)
        {
            writer.Write(id);
            writer.Write(kind);
            WriteString(writer, name);
            writer.Write(revision);
            writer.Write(levelId);
            writer.Write(posX);
            writer.Write(posY);
            writer.Write(posZ);
            writer.Write(width);
            writer.Write(depth);
            writer.Write(height);
        }

        private static void WriteFloatArray(BinaryWriter writer, float[]? data)
        {
            int count = data != null ? data.Length : 0;
            writer.Write((uint)count);
            if (count > 0 && data != null)
            {
#if NET8_0_OR_GREATER || NETCOREAPP
                writer.Write(MemoryMarshal.AsBytes(data.AsSpan()));
#else
                var bytes = new byte[count * sizeof(float)];
                Buffer.BlockCopy(data, 0, bytes, 0, bytes.Length);
                writer.Write(bytes);
#endif
            }
        }

        private static void WriteIntArray(BinaryWriter writer, int[]? data)
        {
            int count = data != null ? data.Length : 0;
            writer.Write((uint)count);
            if (count > 0 && data != null)
            {
#if NET8_0_OR_GREATER || NETCOREAPP
                writer.Write(MemoryMarshal.AsBytes(data.AsSpan()));
#else
                var bytes = new byte[count * sizeof(int)];
                Buffer.BlockCopy(data, 0, bytes, 0, bytes.Length);
                writer.Write(bytes);
#endif
            }
        }

        private static void WriteMetadata(BinaryWriter writer, Dictionary<string, string> metadata)
        {
            int count = Math.Min(metadata.Count, ushort.MaxValue);
            writer.Write((ushort)count);
            int written = 0;
            foreach (var kv in metadata)
            {
                if (written++ >= count) break;
                WriteString(writer, kv.Key);
                WriteString(writer, kv.Value ?? string.Empty);
            }
        }

        private static void WriteString(BinaryWriter writer, string str)
        {
            if (string.IsNullOrEmpty(str))
            {
                writer.Write((ushort)0);
                return;
            }
#if NET8_0_OR_GREATER || NETCOREAPP
            if (str.Length <= 256)
            {
                Span<byte> buf = stackalloc byte[1024];
                int len = Encoding.UTF8.GetBytes(str.AsSpan(), buf);
                writer.Write((ushort)len);
                writer.Write(buf.Slice(0, len));
                return;
            }
#endif
            byte[] bytes = Encoding.UTF8.GetBytes(str);
            if (bytes.Length > ushort.MaxValue)
            {
                bytes = Encoding.UTF8.GetBytes(str.Substring(0, 1000));
            }
            writer.Write((ushort)bytes.Length);
            writer.Write(bytes);
        }
    }

    public static class ArvelaBinaryReader
    {
        private const int MaxImportBytes = 512 * 1024 * 1024;
        private const uint MaxArrayItems = 5_000_000;

        public static BinaryProjectDocument Read(Stream stream)
        {
            // GZipStream and ZIP entry streams cannot seek. The v2 chunk reader needs
            // Position/Length, so materialize these streams before parsing.
            if (!stream.CanSeek)
            {
                using var seekable = new MemoryStream();
                byte[] block = new byte[65536];
                int read;
                while ((read = stream.Read(block, 0, block.Length)) != 0)
                {
                    if (seekable.Length + read > MaxImportBytes)
                        throw new InvalidDataException("Import file exceeds 512 MB.");
                    seekable.Write(block, 0, read);
                }
                seekable.Position = 0;
                return Read(seekable);
            }
            if (stream.Length - stream.Position > MaxImportBytes)
                throw new InvalidDataException("Import file exceeds 512 MB.");
            using var reader = new BinaryReader(stream, Encoding.UTF8, leaveOpen: true);

            uint magic = reader.ReadUInt32();
            if (magic != ArvelaBinaryConstants.Magic)
            {
                throw new InvalidDataException($"Invalid Arvela binary magic: 0x{magic:X8}");
            }

            uint version = reader.ReadUInt32();
            if (version == 0 || version > ArvelaBinaryConstants.Version2)
            {
                throw new InvalidDataException($"Unsupported Arvela binary version: {version}");
            }

            uint flags = reader.ReadUInt32();

            if (version == ArvelaBinaryConstants.Version)
            {
                var project = new BinaryProjectDocument
                {
                    ProjectName = ReadString(reader)
                };

                // Levels
                uint levelCount = reader.ReadUInt32();
                if (levelCount > MaxArrayItems) throw new InvalidDataException("Too many levels.");
                for (uint i = 0; i < levelCount; i++)
                {
                    long id = reader.ReadInt64();
                    string name = ReadString(reader);
                    double elevation = reader.ReadDouble();
                    project.Levels.Add((id, name, elevation));
                }

                // Elements
                uint elementCount = reader.ReadUInt32();
                if (elementCount > MaxArrayItems) throw new InvalidDataException("Too many elements.");
                for (uint i = 0; i < elementCount; i++)
                {
                    project.Elements.Add(ReadElementRecord(reader));
                }

                return project;
            }

            // TBEB v2 chunked format
            uint reserved = reader.ReadUInt32();
            var projectV2 = new BinaryProjectDocument();
            var baseStream = reader.BaseStream;
            while (baseStream.Position + 16 <= baseStream.Length)
            {
                byte[] tagBytes = reader.ReadBytes(4);
                string tag = Encoding.ASCII.GetString(tagBytes);
                ushort chunkFlags = reader.ReadUInt16();
                ushort chunkVersion = reader.ReadUInt16();
                ulong payloadSize = reader.ReadUInt64();
                if (payloadSize > (ulong)(baseStream.Length - baseStream.Position))
                    throw new InvalidDataException($"Invalid {tag} chunk length: {payloadSize}");

                if (tag == "END!")
                {
                    if (payloadSize > 0) baseStream.Position += (long)payloadSize;
                    break;
                }

                long endPos = baseStream.Position + (long)payloadSize;
                if (tag == "META")
                {
                    projectV2.ProjectName = ReadString(reader);
                    if (baseStream.Position + 8 <= endPos) _ = reader.ReadInt64();
                }
                else if (tag == "LEVL")
                {
                    uint lvlCount = reader.ReadUInt32();
                    if (lvlCount > MaxArrayItems) throw new InvalidDataException("Too many levels.");
                    for (uint i = 0; i < lvlCount; i++)
                    {
                        long id = reader.ReadInt64();
                        string name = ReadString(reader);
                        double elevation = reader.ReadDouble();
                        _ = reader.ReadDouble(); // default wall height
                        _ = reader.ReadByte(); // is_story
                        projectV2.Levels.Add((id, name, elevation));
                    }
                }
                else if (tag == "SYMB")
                {
                    uint symCount = reader.ReadUInt32();
                    if (symCount > MaxArrayItems) throw new InvalidDataException("Too many symbols.");
                    for (uint i = 0; i < symCount; i++)
                    {
                        uint symId = reader.ReadUInt32();
                        var verts = ReadFloatArray(reader);
                        var inds = ReadIntArray(reader);
                        projectV2.Symbols.Add(new BinarySymbolMeshRecord
                        {
                            SymbolId = symId,
                            Vertices = verts ?? Array.Empty<float>(),
                            Indices = inds ?? Array.Empty<int>(),
                        });
                    }
                }
                else if (tag == "INST")
                {
                    uint elemCount = reader.ReadUInt32();
                    if (elemCount > MaxArrayItems) throw new InvalidDataException("Too many elements.");
                    for (uint i = 0; i < elemCount; i++)
                    {
                        projectV2.Elements.Add(ReadElementRecord(reader));
                    }
                }
                else if (tag == "SINS")
                {
                    uint instCount = reader.ReadUInt32();
                    if (instCount > MaxArrayItems) throw new InvalidDataException("Too many instances.");
                    for (uint i = 0; i < instCount; i++)
                    {
                        var inst = new BinarySymbolInstanceRecord
                        {
                            Id = reader.ReadInt64(),
                            Kind = reader.ReadUInt16(),
                            Name = ReadString(reader),
                            Revision = reader.ReadUInt32(),
                            LevelId = reader.ReadInt64(),
                            PosX = reader.ReadDouble(),
                            PosY = reader.ReadDouble(),
                            PosZ = reader.ReadDouble(),
                            Width = reader.ReadDouble(),
                            Depth = reader.ReadDouble(),
                            Height = reader.ReadDouble(),
                            SymbolId = reader.ReadUInt32(),
                        };
                        for (int k = 0; k < 12; k++)
                        {
                            inst.Transform3x4[k] = reader.ReadSingle();
                        }
                        ReadMetadataInto(reader, inst.Metadata);
                        projectV2.SymbolInstances.Add(inst);
                    }
                }
                baseStream.Position = endPos;
            }

            return projectV2;
        }

        private static BinaryElementRecord ReadElementRecord(BinaryReader reader)
        {
            var elem = new BinaryElementRecord
            {
                Id = reader.ReadInt64(),
                Kind = reader.ReadUInt16(),
                Name = ReadString(reader),
                Revision = reader.ReadUInt32(),
                LevelId = reader.ReadInt64(),
                PosX = reader.ReadDouble(),
                PosY = reader.ReadDouble(),
                PosZ = reader.ReadDouble(),
                Width = reader.ReadDouble(),
                Depth = reader.ReadDouble(),
                Height = reader.ReadDouble(),
                Vertices = ReadFloatArray(reader),
                Indices = ReadIntArray(reader),
            };
            ReadMetadataInto(reader, elem.Metadata);
            return elem;
        }

        private static float[]? ReadFloatArray(BinaryReader reader)
        {
            uint count = reader.ReadUInt32();
            if (count > MaxArrayItems) throw new InvalidDataException("Too many vertices.");
            if (count == 0) return null;
            var arr = new float[count];
            for (uint i = 0; i < count; i++) arr[i] = reader.ReadSingle();
            return arr;
        }

        private static int[]? ReadIntArray(BinaryReader reader)
        {
            uint count = reader.ReadUInt32();
            if (count > MaxArrayItems) throw new InvalidDataException("Too many indices.");
            if (count == 0) return null;
            var arr = new int[count];
            for (uint i = 0; i < count; i++) arr[i] = reader.ReadInt32();
            return arr;
        }

        private static void ReadMetadataInto(BinaryReader reader, Dictionary<string, string> metadata)
        {
            ushort metaCount = reader.ReadUInt16();
            for (ushort m = 0; m < metaCount; m++)
            {
                string key = ReadString(reader);
                string val = ReadString(reader);
                metadata[key] = val;
            }
        }

        private static string ReadString(BinaryReader reader)
        {
            ushort len = reader.ReadUInt16();
            if (len == 0) return string.Empty;
            byte[] bytes = reader.ReadBytes(len);
            if (bytes.Length != len) throw new EndOfStreamException("Truncated TBEB string.");
            return Encoding.UTF8.GetString(bytes);
        }
    }
}
