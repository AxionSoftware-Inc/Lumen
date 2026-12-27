using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace LumenRevitExporter
{
    /// <summary>
    /// Compact, specification-compliant glTF 2.0 binary (.glb) writer with
    /// content-deduplicated textures, shared instanced meshes, and 4-byte aligned BIN chunks.
    /// Pure .NET (testable outside Revit).
    /// </summary>
    public sealed class GlbWriter
    {
        public sealed class MaterialSpec
        {
            public string Name { get; set; } = "Default";
            public float[] BaseColorFactor { get; set; } = { 0.85f, 0.85f, 0.85f, 1.0f };
            public float MetallicFactor { get; set; } = 0.0f;
            public float RoughnessFactor { get; set; } = 0.65f;
            public int? BaseColorTextureIndex { get; set; }
            public int? NormalTextureIndex { get; set; }
            public int? OcclusionRoughnessMetallicTextureIndex { get; set; }
            public float[]? EmissiveFactor { get; set; }
            public string AlphaMode { get; set; } = "OPAQUE";
            public bool DoubleSided { get; set; } = false;
        }

        public sealed class PrimitiveData
        {
            public int MaterialIndex { get; set; }
            public float[] Positions { get; set; } = Array.Empty<float>(); // xyz * N
            public float[] Normals { get; set; } = Array.Empty<float>();   // xyz * N
            public float[] Uvs { get; set; } = Array.Empty<float>();       // uv * N
            public int[] Indices { get; set; } = Array.Empty<int>();
        }

        public sealed class LightSpec
        {
            public string Id { get; set; } = string.Empty;
            public string Name { get; set; } = "Light";
            public string Source { get; set; } = "revit";
            public string Type { get; set; } = "point"; // "point" | "spot" | "area"
            public string Category { get; set; } = "pendant";
            public float[] Position { get; set; } = { 0f, 0f, 0f };
            public float[] Direction { get; set; } = { 0f, -1f, 0f };
            public float[] Color { get; set; } = { 1f, 0.92f, 0.80f };
            public int Kelvin { get; set; } = 3000;
            public float Lumens { get; set; } = 1100f;
            public float Range { get; set; } = 6.5f;
            public float InnerConeRad { get; set; } = 0.35f;
            public float OuterConeRad { get; set; } = 0.85f;
            public bool CastShadows { get; set; } = true;
            public string FloorTag { get; set; } = "Floor_01";

            public Dictionary<string, object> ToLumenJson() => new()
            {
                ["id"] = Id,
                ["name"] = Name,
                ["source"] = Source,
                ["type"] = Type,
                ["category"] = Category,
                ["position"] = Position,
                ["direction"] = Direction,
                ["color"] = Color,
                ["kelvin"] = Kelvin,
                ["lumens"] = Lumens,
                ["range"] = Range,
                ["innerConeRad"] = InnerConeRad,
                ["outerConeRad"] = OuterConeRad,
                ["castShadows"] = CastShadows,
                ["floorTag"] = FloorTag,
            };
        }

        private sealed class GlbBufferView
        {
            [JsonPropertyName("buffer")] public int Buffer { get; set; }
            [JsonPropertyName("byteOffset")] public int ByteOffset { get; set; }
            [JsonPropertyName("byteLength")] public int ByteLength { get; set; }
            [JsonPropertyName("target")] public int? Target { get; set; }
        }

        private sealed class GlbAccessor
        {
            [JsonPropertyName("bufferView")] public int BufferView { get; set; }
            [JsonPropertyName("componentType")] public int ComponentType { get; set; }
            [JsonPropertyName("count")] public int Count { get; set; }
            [JsonPropertyName("type")] public string Type { get; set; } = "VEC3";
            [JsonPropertyName("min")] public float[]? Min { get; set; }
            [JsonPropertyName("max")] public float[]? Max { get; set; }
        }

        private sealed class GlbImage
        {
            [JsonPropertyName("bufferView")] public int BufferView { get; set; }
            [JsonPropertyName("mimeType")] public string MimeType { get; set; } = "image/jpeg";
            [JsonPropertyName("name")] public string? Name { get; set; }
        }

        private sealed class GlbTexture
        {
            [JsonPropertyName("sampler")] public int Sampler { get; set; }
            [JsonPropertyName("source")] public int Source { get; set; }
        }

        private sealed class GlbNode
        {
            [JsonPropertyName("name")] public string Name { get; set; } = string.Empty;
            [JsonPropertyName("mesh")] public int? Mesh { get; set; }
            [JsonPropertyName("matrix")] public double[]? Matrix { get; set; }
            [JsonPropertyName("extensions")] public Dictionary<string, object>? Extensions { get; set; }
        }

        private readonly MemoryStream _bin = new MemoryStream(4 * 1024 * 1024);
        private readonly List<GlbBufferView> _bufferViews = new();
        private readonly List<GlbAccessor> _accessors = new();
        private readonly List<GlbImage> _images = new();
        private readonly List<GlbTexture> _textures = new();
        private readonly List<Dictionary<string, object>> _materials = new();
        private readonly List<Dictionary<string, object>> _meshes = new();
        private readonly List<GlbNode> _nodes = new();
        private readonly List<Dictionary<string, object>> _punctualLights = new();
        private readonly Dictionary<string, int> _imageByHash = new();

        public Dictionary<string, object>? RootExtras { get; set; }

        public int ImageCount => _images.Count;
        public int MeshCount => _meshes.Count;
        public int NodeCount => _nodes.Count;
        public int MaterialCount => _materials.Count;
        public int LightCount => _punctualLights.Count;

        private int AppendAlignedBin(byte[] data, int? target = null)
        {
            int pad = (4 - ((int)_bin.Length & 3)) & 3;
            for (int i = 0; i < pad; i++) _bin.WriteByte(0);
            int offset = (int)_bin.Length;
            _bin.Write(data, 0, data.Length);
            int idx = _bufferViews.Count;
            _bufferViews.Add(new GlbBufferView
            {
                Buffer = 0,
                ByteOffset = offset,
                ByteLength = data.Length,
                Target = target,
            });
            return idx;
        }

        public int AddTexture(byte[] encodedBytes, string mimeType, string name)
        {
            using var sha = SHA256.Create();
            string hash = Convert.ToHexString(sha.ComputeHash(encodedBytes)) + "|" + mimeType;
            if (_imageByHash.TryGetValue(hash, out int existingTexIdx))
            {
                return existingTexIdx;
            }
            int bv = AppendAlignedBin(encodedBytes);
            int imgIdx = _images.Count;
            _images.Add(new GlbImage
            {
                BufferView = bv,
                MimeType = mimeType,
                Name = name,
            });
            int texIdx = _textures.Count;
            _textures.Add(new GlbTexture
            {
                Sampler = 0,
                Source = imgIdx,
            });
            _imageByHash[hash] = texIdx;
            return texIdx;
        }

        public int AddMaterial(MaterialSpec spec)
        {
            var pbr = new Dictionary<string, object>
            {
                ["baseColorFactor"] = spec.BaseColorFactor,
                ["metallicFactor"] = spec.MetallicFactor,
                ["roughnessFactor"] = spec.RoughnessFactor,
            };
            if (spec.BaseColorTextureIndex.HasValue)
            {
                pbr["baseColorTexture"] = new Dictionary<string, object> { ["index"] = spec.BaseColorTextureIndex.Value };
            }
            if (spec.OcclusionRoughnessMetallicTextureIndex.HasValue)
            {
                pbr["metallicRoughnessTexture"] = new Dictionary<string, object> { ["index"] = spec.OcclusionRoughnessMetallicTextureIndex.Value };
            }

            var mat = new Dictionary<string, object>
            {
                ["name"] = spec.Name,
                ["pbrMetallicRoughness"] = pbr,
                ["alphaMode"] = spec.AlphaMode,
                ["doubleSided"] = spec.DoubleSided,
            };
            if (spec.NormalTextureIndex.HasValue)
            {
                mat["normalTexture"] = new Dictionary<string, object>
                {
                    ["index"] = spec.NormalTextureIndex.Value,
                    ["scale"] = 1.0,
                };
            }
            if (spec.EmissiveFactor != null &&
                (spec.EmissiveFactor[0] > 0.001f || spec.EmissiveFactor[1] > 0.001f || spec.EmissiveFactor[2] > 0.001f))
            {
                mat["emissiveFactor"] = spec.EmissiveFactor;
            }
            int idx = _materials.Count;
            _materials.Add(mat);
            return idx;
        }

        public int AddMesh(string name, IReadOnlyList<PrimitiveData> primitives)
        {
            var gltfPrims = new List<Dictionary<string, object>>(primitives.Count);
            foreach (var prim in primitives)
            {
                int vertCount = prim.Positions.Length / 3;
                if (vertCount == 0 || prim.Indices.Length < 3) continue;

                float minX = float.PositiveInfinity, minY = float.PositiveInfinity, minZ = float.PositiveInfinity;
                float maxX = float.NegativeInfinity, maxY = float.NegativeInfinity, maxZ = float.NegativeInfinity;
                var posBytes = new byte[vertCount * 12];
                for (int i = 0; i < vertCount; i++)
                {
                    float x = prim.Positions[i * 3];
                    float y = prim.Positions[i * 3 + 1];
                    float z = prim.Positions[i * 3 + 2];
                    if (x < minX) minX = x; if (y < minY) minY = y; if (z < minZ) minZ = z;
                    if (x > maxX) maxX = x; if (y > maxY) maxY = y; if (z > maxZ) maxZ = z;
                }
                Buffer.BlockCopy(prim.Positions, 0, posBytes, 0, posBytes.Length);
                int posBv = AppendAlignedBin(posBytes, 34962);
                int posAcc = _accessors.Count;
                _accessors.Add(new GlbAccessor
                {
                    BufferView = posBv,
                    ComponentType = 5126,
                    Count = vertCount,
                    Type = "VEC3",
                    Min = new[] { minX, minY, minZ },
                    Max = new[] { maxX, maxY, maxZ },
                });

                var attrs = new Dictionary<string, int> { ["POSITION"] = posAcc };

                if (prim.Normals.Length == vertCount * 3)
                {
                    var normBytes = new byte[vertCount * 12];
                    Buffer.BlockCopy(prim.Normals, 0, normBytes, 0, normBytes.Length);
                    int normBv = AppendAlignedBin(normBytes, 34962);
                    int normAcc = _accessors.Count;
                    _accessors.Add(new GlbAccessor
                    {
                        BufferView = normBv,
                        ComponentType = 5126,
                        Count = vertCount,
                        Type = "VEC3",
                    });
                    attrs["NORMAL"] = normAcc;
                }

                if (prim.Uvs.Length == vertCount * 2)
                {
                    var uvBytes = new byte[vertCount * 8];
                    Buffer.BlockCopy(prim.Uvs, 0, uvBytes, 0, uvBytes.Length);
                    int uvBv = AppendAlignedBin(uvBytes, 34962);
                    int uvAcc = _accessors.Count;
                    _accessors.Add(new GlbAccessor
                    {
                        BufferView = uvBv,
                        ComponentType = 5126,
                        Count = vertCount,
                        Type = "VEC2",
                    });
                    attrs["TEXCOORD_0"] = uvAcc;
                }

                bool use16Bit = vertCount <= 65535;
                byte[] idxBytes;
                if (use16Bit)
                {
                    idxBytes = new byte[prim.Indices.Length * 2];
                    for (int i = 0; i < prim.Indices.Length; i++)
                    {
                        ushort v = (ushort)prim.Indices[i];
                        idxBytes[i * 2] = (byte)(v & 0xFF);
                        idxBytes[i * 2 + 1] = (byte)(v >> 8);
                    }
                }
                else
                {
                    idxBytes = new byte[prim.Indices.Length * 4];
                    Buffer.BlockCopy(prim.Indices, 0, idxBytes, 0, idxBytes.Length);
                }
                int idxBv = AppendAlignedBin(idxBytes, 34963);
                int idxAcc = _accessors.Count;
                _accessors.Add(new GlbAccessor
                {
                    BufferView = idxBv,
                    ComponentType = use16Bit ? 5123 : 5125,
                    Count = prim.Indices.Length,
                    Type = "SCALAR",
                });

                gltfPrims.Add(new Dictionary<string, object>
                {
                    ["attributes"] = attrs,
                    ["indices"] = idxAcc,
                    ["material"] = prim.MaterialIndex,
                    ["mode"] = 4,
                });
            }

            int meshIdx = _meshes.Count;
            _meshes.Add(new Dictionary<string, object>
            {
                ["name"] = name,
                ["primitives"] = gltfPrims,
            });
            return meshIdx;
        }

        public void AddNode(string name, int meshIndex, double[]? columnMajorMatrix = null)
        {
            _nodes.Add(new GlbNode
            {
                Name = name,
                Mesh = meshIndex,
                Matrix = columnMajorMatrix,
            });
        }

        public int AddPunctualLight(LightSpec spec)
        {
            string gltfType = spec.Type == "spot" ? "spot" : "point";
            var entry = new Dictionary<string, object>
            {
                ["name"] = spec.Name,
                ["type"] = gltfType,
                ["color"] = spec.Color,
                ["intensity"] = Math.Max(50f, spec.Lumens),
                ["range"] = Math.Max(1.5f, spec.Range),
            };
            if (gltfType == "spot")
            {
                float outer = Math.Clamp(spec.OuterConeRad, 0.15f, 1.50f);
                float inner = Math.Clamp(spec.InnerConeRad, 0.02f, outer * 0.92f);
                entry["spot"] = new Dictionary<string, object>
                {
                    ["innerConeAngle"] = inner,
                    ["outerConeAngle"] = outer,
                };
            }
            int idx = _punctualLights.Count;
            _punctualLights.Add(entry);
            return idx;
        }

        public void AddLightNode(string name, int lightIndex, float[] position, float[] direction)
        {
            double[] mat = BuildLookDownMatrix(position, direction);
            _nodes.Add(new GlbNode
            {
                Name = name,
                Matrix = mat,
                Extensions = new Dictionary<string, object>
                {
                    ["KHR_lights_punctual"] = new Dictionary<string, object>
                    {
                        ["light"] = lightIndex,
                    },
                },
            });
        }

        private static double[] BuildLookDownMatrix(float[] pos, float[] dir)
        {
            double fx = -dir[0], fy = -dir[1], fz = -dir[2]; // glTF light local +Z is opposite emit dir (-Z)
            double flen = Math.Sqrt(fx * fx + fy * fy + fz * fz);
            if (flen < 1e-5) { fx = 0; fy = 1; fz = 0; flen = 1; }
            fx /= flen; fy /= flen; fz /= flen;
            double upX = Math.Abs(fy) > 0.95 ? 0.0 : 0.0;
            double upY = Math.Abs(fy) > 0.95 ? 0.0 : 1.0;
            double upZ = Math.Abs(fy) > 0.95 ? 1.0 : 0.0;
            // rx = up x forward
            double rx = upY * fz - upZ * fy;
            double ry = upZ * fx - upX * fz;
            double rz = upX * fy - upY * fx;
            double rlen = Math.Sqrt(rx * rx + ry * ry + rz * rz);
            if (rlen < 1e-5) { rx = 1; ry = 0; rz = 0; rlen = 1; }
            rx /= rlen; ry /= rlen; rz /= rlen;
            double ux = fy * rz - fz * ry;
            double uy = fz * rx - fx * rz;
            double uz = fx * ry - fy * rx;
            return new[]
            {
                rx, ry, rz, 0.0,
                ux, uy, uz, 0.0,
                fx, fy, fz, 0.0,
                (double)pos[0], (double)pos[1], (double)pos[2], 1.0,
            };
        }

        public void WriteToStream(Stream output)
        {
            int binPad = (4 - ((int)_bin.Length & 3)) & 3;
            for (int i = 0; i < binPad; i++) _bin.WriteByte(0);
            byte[] binBytes = _bin.ToArray();

            var rootNodes = Enumerable.Range(0, _nodes.Count).ToArray();
            var root = new Dictionary<string, object>
            {
                ["asset"] = new Dictionary<string, string>
                {
                    ["version"] = "2.0",
                    ["generator"] = "Lumen Revit Exporter 1.0",
                },
                ["scene"] = 0,
                ["scenes"] = new[] { new Dictionary<string, object> { ["nodes"] = rootNodes } },
                ["nodes"] = _nodes,
                ["meshes"] = _meshes,
                ["materials"] = _materials,
                ["accessors"] = _accessors,
                ["bufferViews"] = _bufferViews,
                ["buffers"] = new[] { new Dictionary<string, int> { ["byteLength"] = binBytes.Length } },
            };
            if (RootExtras != null && RootExtras.Count > 0)
            {
                root["extras"] = RootExtras;
            }
            if (_punctualLights.Count > 0)
            {
                root["extensionsUsed"] = new[] { "KHR_lights_punctual" };
                root["extensions"] = new Dictionary<string, object>
                {
                    ["KHR_lights_punctual"] = new Dictionary<string, object>
                    {
                        ["lights"] = _punctualLights,
                    },
                };
            }
            if (_textures.Count > 0)
            {
                root["samplers"] = new[]
                {
                    new Dictionary<string, int>
                    {
                        ["magFilter"] = 9729,
                        ["minFilter"] = 9987,
                        ["wrapS"] = 10497,
                        ["wrapT"] = 10497,
                    }
                };
                root["textures"] = _textures;
                root["images"] = _images;
            }

            var jsonOpts = new JsonSerializerOptions
            {
                DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
                Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
            };
            byte[] rawJson = JsonSerializer.SerializeToUtf8Bytes(root, jsonOpts);
            int paddedJsonLen = (rawJson.Length + 3) & ~3;
            int totalLength = 12 + 8 + paddedJsonLen + 8 + binBytes.Length;

            using var bw = new BinaryWriter(output, Encoding.UTF8, leaveOpen: true);
            bw.Write(0x46546C67u); // "glTF"
            bw.Write(2u);          // version 2
            bw.Write((uint)totalLength);

            bw.Write((uint)paddedJsonLen);
            bw.Write(0x4E4F534Au); // "JSON"
            bw.Write(rawJson);
            for (int i = rawJson.Length; i < paddedJsonLen; i++) bw.Write((byte)0x20);

            bw.Write((uint)binBytes.Length);
            bw.Write(0x004E4942u); // "BIN\0"
            bw.Write(binBytes);
        }
    }
}
