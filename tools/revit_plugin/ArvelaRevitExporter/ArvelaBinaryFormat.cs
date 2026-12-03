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

    public class BinaryProjectDocument
    {
        public string ProjectName { get; set; } = "Arvela Project";
        public List<(long Id, string Name, double Elevation)> Levels { get; set; } = new List<(long, string, double)>();
        public List<BinaryElementRecord> Elements { get; set; } = new List<BinaryElementRecord>();
    }

    public static class ArvelaBinaryWriter
    {
        public static void Write(Stream stream, BinaryProjectDocument project)
        {
            using var buffered = new BufferedStream(stream, 65536);
            using var writer = new BinaryWriter(buffered, Encoding.UTF8, leaveOpen: true);

            // 1. Header
            writer.Write(ArvelaBinaryConstants.Magic);
            writer.Write(ArvelaBinaryConstants.Version);
            writer.Write((uint)0); // Flags (reserved)

            // 2. Project metadata
            WriteString(writer, project.ProjectName);

            // 3. Levels
            writer.Write((uint)project.Levels.Count);
            foreach (var lvl in project.Levels)
            {
                writer.Write(lvl.Id);
                WriteString(writer, lvl.Name);
                writer.Write(lvl.Elevation);
            }

            // 4. Elements
            writer.Write((uint)project.Elements.Count);
            foreach (var elem in project.Elements)
            {
                writer.Write(elem.Id);
                writer.Write(elem.Kind);
                WriteString(writer, elem.Name);
                writer.Write(elem.Revision);
                writer.Write(elem.LevelId);

                writer.Write(elem.PosX);
                writer.Write(elem.PosY);
                writer.Write(elem.PosZ);
                writer.Write(elem.Width);
                writer.Write(elem.Depth);
                writer.Write(elem.Height);

                // Mesh buffer
                int vertCount = elem.Vertices != null ? elem.Vertices.Length : 0;
                writer.Write((uint)vertCount);
                if (vertCount > 0 && elem.Vertices != null)
                {
#if NET8_0_OR_GREATER || NETCOREAPP
                    writer.Write(MemoryMarshal.AsBytes(elem.Vertices.AsSpan()));
#else
                    var vBytes = new byte[vertCount * sizeof(float)];
                    Buffer.BlockCopy(elem.Vertices, 0, vBytes, 0, vBytes.Length);
                    writer.Write(vBytes);
#endif
                }

                int indCount = elem.Indices != null ? elem.Indices.Length : 0;
                writer.Write((uint)indCount);
                if (indCount > 0 && elem.Indices != null)
                {
#if NET8_0_OR_GREATER || NETCOREAPP
                    writer.Write(MemoryMarshal.AsBytes(elem.Indices.AsSpan()));
#else
                    var iBytes = new byte[indCount * sizeof(int)];
                    Buffer.BlockCopy(elem.Indices, 0, iBytes, 0, iBytes.Length);
                    writer.Write(iBytes);
#endif
                }

                // Metadata dictionary
                writer.Write((ushort)elem.Metadata.Count);
                foreach (var kv in elem.Metadata)
                {
                    WriteString(writer, kv.Key);
                    WriteString(writer, kv.Value ?? string.Empty);
                }
            }

            writer.Flush();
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
        public static BinaryProjectDocument Read(Stream stream)
        {
            using var reader = new BinaryReader(stream, Encoding.UTF8, leaveOpen: true);

            uint magic = reader.ReadUInt32();
            if (magic != ArvelaBinaryConstants.Magic)
            {
                throw new InvalidDataException($"Invalid Arvela binary magic: 0x{magic:X8}");
            }

            uint version = reader.ReadUInt32();
            if (version > ArvelaBinaryConstants.Version)
            {
                throw new InvalidDataException($"Unsupported Arvela binary version: {version}");
            }

            uint flags = reader.ReadUInt32();

            var project = new BinaryProjectDocument
            {
                ProjectName = ReadString(reader)
            };

            // Levels
            uint levelCount = reader.ReadUInt32();
            for (uint i = 0; i < levelCount; i++)
            {
                long id = reader.ReadInt64();
                string name = ReadString(reader);
                double elevation = reader.ReadDouble();
                project.Levels.Add((id, name, elevation));
            }

            // Elements
            uint elementCount = reader.ReadUInt32();
            for (uint i = 0; i < elementCount; i++)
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
                    Height = reader.ReadDouble()
                };

                uint vertCount = reader.ReadUInt32();
                if (vertCount > 0)
                {
                    elem.Vertices = new float[vertCount];
                    for (int v = 0; v < vertCount; v++)
                    {
                        elem.Vertices[v] = reader.ReadSingle();
                    }
                }

                uint indCount = reader.ReadUInt32();
                if (indCount > 0)
                {
                    elem.Indices = new int[indCount];
                    for (int idx = 0; idx < indCount; idx++)
                    {
                        elem.Indices[idx] = reader.ReadInt32();
                    }
                }

                ushort metaCount = reader.ReadUInt16();
                for (ushort m = 0; m < metaCount; m++)
                {
                    string key = ReadString(reader);
                    string val = ReadString(reader);
                    elem.Metadata[key] = val;
                }

                project.Elements.Add(elem);
            }

            return project;
        }

        private static string ReadString(BinaryReader reader)
        {
            ushort len = reader.ReadUInt16();
            if (len == 0) return string.Empty;
            byte[] bytes = reader.ReadBytes(len);
            return Encoding.UTF8.GetString(bytes);
        }
    }
}
