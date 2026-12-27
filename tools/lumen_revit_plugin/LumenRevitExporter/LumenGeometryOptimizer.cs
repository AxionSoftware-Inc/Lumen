using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace LumenRevitExporter
{
    /// <summary>
    /// PC-side geometry optimizer performing glTF parsing, Hybrid Hardware Instancing,
    /// material draw-call consolidation, coplanar Z-Fighting resolution, and edge-preserving
    /// Garland-Heckbert Quadric Error Metric (QEM) decimation in parallel on desktop CPU cores.
    /// </summary>
    public static class LumenGeometryOptimizer
    {
        public sealed class NodeInstance
        {
            public int MeshIndex;
            public string Name = string.Empty;
            public double[] WorldMatrix = IdentityMatrix();
            public float MinX, MinY, MinZ, MaxX, MaxY, MaxZ;
            public int TriCount;
            public float Cx => (MinX + MaxX) * 0.5f;
            public float Cy => (MinY + MaxY) * 0.5f;
            public float Cz => (MinZ + MaxZ) * 0.5f;
            public float SpanX => MaxX - MinX;
            public float SpanZ => MaxZ - MinZ;
        }

        public sealed class ParsedGlb
        {
            public JsonNode Root = null!;
            public byte[] Bin = Array.Empty<byte>();
            public List<NodeInstance> Nodes = new();
        }

        public sealed class BucketGeometry
        {
            public string FloorTag = string.Empty;
            public string Name = "Batch";
            public int MaterialIndex;
            public int Priority;
            public bool DoubleSided;
            public float[] Positions = Array.Empty<float>();
            public float[] Normals = Array.Empty<float>();
            public float[] Uvs = Array.Empty<float>();
            public int[] Indices = Array.Empty<int>();
            public int VertexCount => Positions.Length / 3;
            public int TriCount => Indices.Length / 3;
        }

        public sealed class OptimizeStats
        {
            public int StaticNodes;
            public int InstancedNodes;
            public int InstancedGroups;
            public int UniqueMeshes;
            public int InputTris;
            public int OutputTris;
            public int ZFightDuplicatesRemoved;
            public int ZFightShiftedVerts;
        }

        private const int MinInstancesSmall = 6;
        private const int MinInstancesMedium = 4;
        private const int MinTrisForInstancing = 200;
        private const int MinSavedTris = 4500;
        private const int MaxInstancedGroups = 20;
        private const int MaxTotalInstancedNodes = 260;

        public static double[] IdentityMatrix() => new double[]
        {
            1, 0, 0, 0,
            0, 1, 0, 0,
            0, 0, 1, 0,
            0, 0, 0, 1
        };

        public static ParsedGlb ParseGlb(byte[] glbBytes)
        {
            if (glbBytes.Length < 28) throw new InvalidDataException("Invalid GLB length.");
            uint magic = BitConverter.ToUInt32(glbBytes, 0);
            uint version = BitConverter.ToUInt32(glbBytes, 4);
            if (magic != 0x46546C67u || version != 2u) throw new InvalidDataException("Not a glTF 2.0 binary GLB.");

            byte[]? jsonBytes = null;
            byte[]? binBytes = null;
            int pos = 12;
            while (pos + 8 <= glbBytes.Length)
            {
                int chunkLen = BitConverter.ToInt32(glbBytes, pos);
                uint chunkType = BitConverter.ToUInt32(glbBytes, pos + 4);
                int dataStart = pos + 8;
                if (chunkLen < 0 || dataStart + chunkLen > glbBytes.Length) break;
                if (chunkType == 0x4E4F534Au)
                {
                    jsonBytes = new byte[chunkLen];
                    Buffer.BlockCopy(glbBytes, dataStart, jsonBytes, 0, chunkLen);
                }
                else if (chunkType == 0x004E4942u)
                {
                    binBytes = new byte[chunkLen];
                    Buffer.BlockCopy(glbBytes, dataStart, binBytes, 0, chunkLen);
                }
                pos = dataStart + ((chunkLen + 3) & ~3);
            }

            if (jsonBytes == null || binBytes == null) throw new InvalidDataException("Missing JSON or BIN chunk in GLB.");
            string jsonText = Encoding.UTF8.GetString(jsonBytes).TrimEnd('\0', ' ');
            JsonNode root = JsonNode.Parse(jsonText) ?? throw new InvalidDataException("Invalid JSON chunk in GLB.");
            var parsed = new ParsedGlb { Root = root, Bin = binBytes };
            parsed.Nodes = CollectNodeInstances(parsed);
            return parsed;
        }

        public static byte[] OptimizeChunk(
            ParsedGlb parsed,
            IReadOnlyList<NodeInstance> subsetNodes,
            int maxStaticBuckets = 24,
            bool enableHybridInstancing = true,
            float? overrideQemRatio = null,
            float? overrideMaxError = null,
            string? nodeNamePrefix = null,
            bool preserveFloorGroups = false,
            OptimizeStats? outStats = null)
        {
            if (subsetNodes.Count == 0) return Array.Empty<byte>();
            var meshes = parsed.Root["meshes"]?.AsArray();
            var materials = parsed.Root["materials"]?.AsArray();
            var accessors = parsed.Root["accessors"]?.AsArray();
            var bufferViews = parsed.Root["bufferViews"]?.AsArray();
            var textures = parsed.Root["textures"]?.AsArray();
            var images = parsed.Root["images"]?.AsArray();
            if (meshes == null || accessors == null || bufferViews == null) return Array.Empty<byte>();

            // Map canonical mesh signatures for Hybrid Instancing
            var instancedGroups = new List<(int CanonMeshIdx, List<NodeInstance> Instances, int Tris)>();
            var staticNodes = new List<NodeInstance>(subsetNodes.Count);

            if (enableHybridInstancing && subsetNodes.Count >= 12)
            {
                var groupsBySig = new Dictionary<string, List<NodeInstance>>(StringComparer.Ordinal);
                foreach (var n in subsetNodes)
                {
                    if (Matrix3Det(n.WorldMatrix) < 0.0 || n.TriCount < MinTrisForInstancing)
                    {
                        staticNodes.Add(n);
                        continue;
                    }
                    // Never instance world-baked identity-transform meshes (e.g. Revit handrails,
                    // top rails, curtain segments exported with Identity matrix and offset vertices),
                    // otherwise unrelated elements on different floors collapse onto one location!
                    if (IsIdentityTransform(n.WorldMatrix) && !IsMeshCenteredNearOrigin(parsed, n.MeshIndex))
                    {
                        staticNodes.Add(n);
                        continue;
                    }
                    string sig = ComputeMeshSignature(parsed, n.MeshIndex, n.TriCount);
                    if (!groupsBySig.TryGetValue(sig, out var list))
                    {
                        list = new List<NodeInstance>();
                        groupsBySig[sig] = list;
                    }
                    list.Add(n);
                }

                var candidates = new List<(List<NodeInstance> Instances, int Tris, int Saved)>();
                foreach (var kv in groupsBySig)
                {
                    int minInst = kv.Value[0].TriCount >= 320 ? MinInstancesMedium : MinInstancesSmall;
                    int saved = (kv.Value.Count - 1) * kv.Value[0].TriCount;
                    if (kv.Value.Count >= minInst && saved >= MinSavedTris)
                    {
                        candidates.Add((kv.Value, kv.Value[0].TriCount, saved));
                    }
                    else
                    {
                        staticNodes.AddRange(kv.Value);
                    }
                }

                candidates.Sort((a, b) => (b.Saved / (float)b.Instances.Count).CompareTo(a.Saved / (float)a.Instances.Count));
                int totalInstNodes = 0;
                foreach (var cand in candidates)
                {
                    if (instancedGroups.Count < MaxInstancedGroups &&
                        (instancedGroups.Count == 0 || totalInstNodes + cand.Instances.Count <= MaxTotalInstancedNodes))
                    {
                        instancedGroups.Add((cand.Instances[0].MeshIndex, cand.Instances, cand.Tris));
                        totalInstNodes += cand.Instances.Count;
                    }
                    else
                    {
                        staticNodes.AddRange(cand.Instances);
                    }
                }
            }
            else
            {
                staticNodes.AddRange(subsetNodes);
            }

            // Group static nodes by (FloorTag, MaterialBucketKey) when preserveFloorGroups is true so
            // Revit levels (`Floor_01`, `Floor_02`, ...) survive optimization and Exploded View works cleanly.
            // Also read any `extras.lumenLevels` elevations so spanning static meshes are strictly sliced
            // into per-floor bands even if an input GLB wasn't pre-sliced during export.
            var levelFloorNumbers = new List<int>();
            var levelCuts = Array.Empty<double>();
            if (preserveFloorGroups && parsed.Root["extras"]?["lumenLevels"] is JsonArray lvArr && lvArr.Count >= 2)
            {
                var lvList = new List<(int FloorNum, double Elev)>(lvArr.Count);
                foreach (var item in lvArr)
                {
                    if (item == null) continue;
                    int fNum = item["index"]?.GetValue<int>() ?? 0;
                    double elev = item["elevation"]?.GetValue<double>() ?? double.NaN;
                    if (fNum > 0 && double.IsFinite(elev)) lvList.Add((fNum, elev));
                }
                lvList.Sort((a, b) => a.Elev.CompareTo(b.Elev));
                if (lvList.Count >= 2)
                {
                    levelFloorNumbers.AddRange(lvList.Select(x => x.FloorNum));
                    levelCuts = LumenLevelSlicer.BuildCutPlanes(lvList.Select(x => x.Elev).ToArray());
                }
            }

            var bucketsMap = new Dictionary<(string FloorTag, int MatKey, bool Protected), BucketAccum>();
            var matRepresentative = new Dictionary<int, int>();
            int totalInputTris = 0;
            foreach (var n in staticNodes)
            {
                totalInputTris += n.TriCount;
                string floorTag = preserveFloorGroups ? ExtractFloorTagOrDefault(n.Name) : string.Empty;
                bool isProtectedNode = IsProtectedGeometryNode(n.Name);
                var mesh = meshes[n.MeshIndex];
                var prims = mesh?["primitives"]?.AsArray();
                if (prims == null) continue;
                bool nodeSpansFloors = preserveFloorGroups && levelCuts.Length > 0 &&
                    !IsProtectedFromLevelSlicing(n.Name) &&
                    LumenLevelSlicer.SpansMultipleBands(n.MinY, n.MaxY, levelCuts, margin: 0.08f);
                foreach (var primNode in prims)
                {
                    if (primNode == null || (primNode["mode"]?.GetValue<int>() ?? 4) != 4) continue;
                    int origMatIdx = primNode["material"]?.GetValue<int>() ?? -1;
                    int bucketMatIdx = MapConsolidationMaterial(origMatIdx, materials, maxStaticBuckets, matRepresentative);
                    BucketAccum GetOrCreateBucket(string fTag)
                    {
                        var bKey = (fTag, bucketMatIdx, isProtectedNode);
                        if (!bucketsMap.TryGetValue(bKey, out var existingAcc))
                        {
                            int repMat = matRepresentative.TryGetValue(bucketMatIdx, out int rm) ? rm : origMatIdx;
                            string mName = repMat >= 0 && materials != null && repMat < materials.Count
                                ? materials[repMat]?["name"]?.GetValue<string>() ?? $"Mat_{repMat}"
                                : "Default";
                            string alphaMode = repMat >= 0 && materials != null && repMat < materials.Count
                                ? materials[repMat]?["alphaMode"]?.GetValue<string>() ?? "OPAQUE"
                                : "OPAQUE";
                            bool ds = repMat >= 0 && materials != null && repMat < materials.Count
                                && (materials[repMat]?["doubleSided"]?.GetValue<bool>() ?? false);
                            bool protectFromQem = isProtectedNode || alphaMode != "OPAQUE" ||
                                IsProtectedArchitecturalMaterial(mName);
                            existingAcc = new BucketAccum
                            {
                                FloorTag = fTag,
                                Name = mName,
                                OrigMatIdx = repMat,
                                Priority = repMat >= 0 ? repMat : 0,
                                DoubleSided = ds,
                                SkipQem = protectFromQem,
                            };
                            bucketsMap[bKey] = existingAcc;
                        }
                        return existingAcc;
                    }

                    if (!nodeSpansFloors)
                    {
                        AppendTransformedPrimitive(parsed, primNode, n.WorldMatrix, GetOrCreateBucket(floorTag));
                    }
                    else
                    {
                        var tempAcc = new BucketAccum();
                        AppendTransformedPrimitive(parsed, primNode, n.WorldMatrix, tempAcc);
                        if (tempAcc.Indices.Count < 3) continue;
                        var bands = LumenLevelSlicer.Slice(tempAcc.Pos, tempAcc.Norm, tempAcc.Uv, tempAcc.Indices, levelCuts);
                        for (int bi = 0; bi < bands.Length; bi++)
                        {
                            var band = bands[bi];
                            if (band.Indices.Count < 3) continue;
                            int fNum = bi < levelFloorNumbers.Count ? levelFloorNumbers[bi] : (bi + 1);
                            var dst = GetOrCreateBucket($"Floor_{fNum:D2}");
                            int baseV = dst.Pos.Count / 3;
                            dst.Pos.AddRange(band.Positions);
                            dst.Norm.AddRange(band.Normals);
                            if (band.Uvs.Count == (band.Positions.Count / 3) * 2)
                            {
                                dst.HasUv = true;
                                dst.Uv.AddRange(band.Uvs);
                            }
                            foreach (int idxVal in band.Indices) dst.Indices.Add(baseV + idxVal);
                        }
                    }
                }
            }

            // Optimize each static bucket (weld + QEM) in parallel across CPU cores, then Z-fight across buckets.
            // Skip QEM on glass/transparent/masked buckets so thin door/window panes never collapse.
            var bucketsArr = bucketsMap.Values.Where(a => a.Indices.Count >= 3).ToArray();
            var finalizedSlots = new BucketGeometry?[bucketsArr.Length];
            float qemRatio = overrideQemRatio ?? (totalInputTris >= 2_000_000 ? 0.50f : (totalInputTris >= 600_000 ? 0.62f : 0.80f));
            float qemErr = overrideMaxError ?? (totalInputTris >= 2_000_000 ? 0.004f : (totalInputTris >= 600_000 ? 0.003f : 0.002f));

            System.Threading.Tasks.Parallel.For(0, bucketsArr.Length, i =>
            {
                var bucket = BuildWeldedBucket(bucketsArr[i]);
                if (!bucketsArr[i].SkipQem && bucket.TriCount >= 1800 && (overrideQemRatio.HasValue || bucket.TriCount >= 4000))
                {
                    bucket = DecimateQem(bucket, qemRatio, qemErr);
                }
                finalizedSlots[i] = bucket;
            });
            var finalizedBuckets = finalizedSlots.Where(b => b != null).Select(b => b!).ToList();

            ResolveZFighting(finalizedBuckets, out int zDupes, out int zShifted);

            // Pack resulting meshes + instanced meshes into a clean binary GLB (preserving lights & levels!)
            var outGlb = new GlbWriter();
            var outExtras = new Dictionary<string, object>();
            if (parsed.Root["extras"]?["lumenLevels"] is JsonNode levelsNode)
            {
                outExtras["lumenLevels"] = JsonSerializer.Deserialize<object>(levelsNode.ToJsonString())!;
            }
            if (parsed.Root["extras"]?["lumenLights"] is JsonNode lightsNode)
            {
                outExtras["lumenLights"] = JsonSerializer.Deserialize<object>(lightsNode.ToJsonString())!;
            }
            if (outExtras.Count > 0) outGlb.RootExtras = outExtras;
            CopyPunctualLights(parsed, outGlb);
            var copiedMaterials = new Dictionary<int, int>();
            var copiedTextures = new Dictionary<int, int>();

            int EnsureOutMaterial(int origMatIdx)
            {
                if (copiedMaterials.TryGetValue(origMatIdx, out int mapped)) return mapped;
                if (origMatIdx < 0 || materials == null || origMatIdx >= materials.Count)
                {
                    int defIdx = outGlb.AddMaterial(new GlbWriter.MaterialSpec { Name = "Lumen_Default" });
                    copiedMaterials[origMatIdx] = defIdx;
                    return defIdx;
                }
                var mObj = materials[origMatIdx]!;
                var pbr = mObj["pbrMetallicRoughness"];
                float[] baseColor = { 0.85f, 0.85f, 0.85f, 1.0f };
                var bcArr = pbr?["baseColorFactor"]?.AsArray();
                if (bcArr != null && bcArr.Count >= 4)
                {
                    for (int i = 0; i < 4; i++) baseColor[i] = bcArr[i]?.GetValue<float>() ?? baseColor[i];
                }
                int? CopyTex(JsonNode? refObj)
                {
                    int ti = refObj?["index"]?.GetValue<int>() ?? -1;
                    if (ti < 0 || textures == null || images == null || ti >= textures.Count) return null;
                    if (copiedTextures.TryGetValue(ti, out int outTi)) return outTi;
                    int imgIdx = textures[ti]?["source"]?.GetValue<int>() ?? -1;
                    if (imgIdx < 0 || imgIdx >= images.Count) return null;
                    int bvIdx = images[imgIdx]?["bufferView"]?.GetValue<int>() ?? -1;
                    if (bvIdx < 0 || bvIdx >= bufferViews.Count) return null;
                    int byteOff = bufferViews[bvIdx]?["byteOffset"]?.GetValue<int>() ?? 0;
                    int byteLen = bufferViews[bvIdx]?["byteLength"]?.GetValue<int>() ?? 0;
                    if (byteLen <= 0 || byteOff + byteLen > parsed.Bin.Length) return null;
                    byte[] imgBytes = new byte[byteLen];
                    Buffer.BlockCopy(parsed.Bin, byteOff, imgBytes, 0, byteLen);
                    string mime = images[imgIdx]?["mimeType"]?.GetValue<string>() ?? "image/jpeg";
                    string name = images[imgIdx]?["name"]?.GetValue<string>() ?? $"tex_{ti}";
                    int created = outGlb.AddTexture(imgBytes, mime, name);
                    copiedTextures[ti] = created;
                    return created;
                }

                float[]? emissive = null;
                var efArr = mObj["emissiveFactor"]?.AsArray();
                if (efArr != null && efArr.Count >= 3)
                {
                    float er = efArr[0]?.GetValue<float>() ?? 0f;
                    float eg = efArr[1]?.GetValue<float>() ?? 0f;
                    float eb = efArr[2]?.GetValue<float>() ?? 0f;
                    if (er > 0.001f || eg > 0.001f || eb > 0.001f) emissive = new[] { er, eg, eb };
                }
                var spec = new GlbWriter.MaterialSpec
                {
                    Name = mObj["name"]?.GetValue<string>() ?? $"Mat_{origMatIdx}",
                    BaseColorFactor = baseColor,
                    MetallicFactor = pbr?["metallicFactor"]?.GetValue<float>() ?? 0.0f,
                    RoughnessFactor = pbr?["roughnessFactor"]?.GetValue<float>() ?? 0.75f,
                    BaseColorTextureIndex = CopyTex(pbr?["baseColorTexture"]),
                    OcclusionRoughnessMetallicTextureIndex = CopyTex(pbr?["metallicRoughnessTexture"]),
                    NormalTextureIndex = CopyTex(mObj["normalTexture"]),
                    EmissiveFactor = emissive,
                    AlphaMode = mObj["alphaMode"]?.GetValue<string>() ?? "OPAQUE",
                    DoubleSided = mObj["doubleSided"]?.GetValue<bool>() ?? false,
                };
                int res = outGlb.AddMaterial(spec);
                copiedMaterials[origMatIdx] = res;
                return res;
            }

            int outputTris = 0;
            if (preserveFloorGroups)
            {
                // Emit ONE multi-primitive node per floor (`Floor_01`, `Floor_02`, ...) so Lumen's
                // BuildingExplorer explodes and isolates each real Revit level cleanly.
                var byFloor = finalizedBuckets
                    .Where(b => b.Indices.Length >= 3)
                    .GroupBy(b => string.IsNullOrEmpty(b.FloorTag) ? "Floor_01" : b.FloorTag)
                    .OrderBy(g => g.Key, StringComparer.Ordinal);
                foreach (var fg in byFloor)
                {
                    var primsList = new List<GlbWriter.PrimitiveData>();
                    foreach (var b in fg)
                    {
                        int outMat = EnsureOutMaterial(b.MaterialIndex);
                        outputTris += b.TriCount;
                        primsList.Add(new GlbWriter.PrimitiveData
                        {
                            MaterialIndex = outMat,
                            Positions = b.Positions,
                            Normals = b.Normals,
                            Uvs = b.Uvs,
                            Indices = b.Indices,
                        });
                    }
                    if (primsList.Count > 0)
                    {
                        string nodeName = nodeNamePrefix != null ? $"{nodeNamePrefix}_{fg.Key}" : fg.Key;
                        int meshIdx = outGlb.AddMesh(nodeName, primsList);
                        outGlb.AddNode(nodeName, meshIdx, null);
                    }
                }
            }
            else
            {
                for (int i = 0; i < finalizedBuckets.Count; i++)
                {
                    var b = finalizedBuckets[i];
                    if (b.Indices.Length < 3) continue;
                    int outMat = EnsureOutMaterial(b.MaterialIndex);
                    outputTris += b.TriCount;
                    string nodeName = nodeNamePrefix != null ? $"{nodeNamePrefix}_{i}_{b.Name}" : $"LumenBatch_{i}_{b.Name}";
                    int meshIdx = outGlb.AddMesh(nodeName, new[]
                    {
                        new GlbWriter.PrimitiveData
                        {
                            MaterialIndex = outMat,
                            Positions = b.Positions,
                            Normals = b.Normals,
                            Uvs = b.Uvs,
                            Indices = b.Indices,
                        }
                    });
                    outGlb.AddNode(nodeName, meshIdx, null);
                }
            }

            // Emit canonical instanced groups (1 shared mesh + N transform nodes)
            int instNodesCount = 0;
            for (int g = 0; g < instancedGroups.Count; g++)
            {
                var group = instancedGroups[g];
                var meshObj = meshes[group.CanonMeshIdx];
                var prims = meshObj?["primitives"]?.AsArray();
                if (prims == null) continue;
                var canonPrims = new List<GlbWriter.PrimitiveData>(prims.Count);
                foreach (var primNode in prims)
                {
                    if (primNode == null || (primNode["mode"]?.GetValue<int>() ?? 4) != 4) continue;
                    int origMat = primNode["material"]?.GetValue<int>() ?? -1;
                    int outMat = EnsureOutMaterial(origMat);
                    var acc = new BucketAccum { OrigMatIdx = origMat };
                    AppendTransformedPrimitive(parsed, primNode, IdentityMatrix(), acc);
                    if (acc.Indices.Count < 3) continue;
                    var wb = BuildWeldedBucket(acc);
                    string matAlpha = origMat >= 0 && materials != null && origMat < materials.Count
                        ? materials[origMat]?["alphaMode"]?.GetValue<string>() ?? "OPAQUE"
                        : "OPAQUE";
                    string matName = origMat >= 0 && materials != null && origMat < materials.Count
                        ? materials[origMat]?["name"]?.GetValue<string>() ?? string.Empty
                        : string.Empty;
                    bool protectInst = matAlpha != "OPAQUE" || IsProtectedArchitecturalMaterial(matName);
                    if (!protectInst && wb.TriCount >= 1200) wb = DecimateQem(wb, 0.78f, 0.002f);
                    canonPrims.Add(new GlbWriter.PrimitiveData
                    {
                        MaterialIndex = outMat,
                        Positions = wb.Positions,
                        Normals = wb.Normals,
                        Uvs = wb.Uvs,
                        Indices = wb.Indices,
                    });
                }
                if (canonPrims.Count == 0) continue;
                string gName = $"LumenInst_{g}";
                int sharedMeshIdx = outGlb.AddMesh(gName, canonPrims);
                for (int n = 0; n < group.Instances.Count; n++)
                {
                    var inst = group.Instances[n];
                    outGlb.AddNode($"{inst.Name}", sharedMeshIdx, inst.WorldMatrix);
                    instNodesCount++;
                }
            }

            if (outStats != null)
            {
                outStats.StaticNodes = staticNodes.Count;
                outStats.InstancedNodes = instNodesCount;
                outStats.InstancedGroups = instancedGroups.Count;
                outStats.UniqueMeshes = outGlb.MeshCount;
                outStats.InputTris = totalInputTris;
                outStats.OutputTris = outputTris;
                outStats.ZFightDuplicatesRemoved = zDupes;
                outStats.ZFightShiftedVerts = zShifted;
            }

            using var outMs = new MemoryStream(1024 * 1024);
            outGlb.WriteToStream(outMs);
            return outMs.ToArray();
        }

        private static void CopyPunctualLights(ParsedGlb parsed, GlbWriter outGlb)
        {
            var srcLights = parsed.Root["extensions"]?["KHR_lights_punctual"]?["lights"]?.AsArray();
            var srcNodes = parsed.Root["nodes"]?.AsArray();
            var scenes = parsed.Root["scenes"]?.AsArray();
            if (srcLights == null || srcNodes == null || scenes == null || srcLights.Count == 0) return;

            var remap = new Dictionary<int, int>();
            for (int i = 0; i < srcLights.Count; i++)
            {
                var l = srcLights[i];
                if (l == null) continue;
                string lt = l["type"]?.GetValue<string>() ?? "point";
                if (lt == "directional") continue;
                var cArr = l["color"]?.AsArray();
                float[] col = cArr != null && cArr.Count >= 3
                    ? new[] { cArr[0]?.GetValue<float>() ?? 1f, cArr[1]?.GetValue<float>() ?? 1f, cArr[2]?.GetValue<float>() ?? 1f }
                    : new[] { 1f, 0.92f, 0.80f };
                var spotObj = l["spot"];
                var spec = new GlbWriter.LightSpec
                {
                    Name = l["name"]?.GetValue<string>() ?? $"Light_{i}",
                    Type = lt,
                    Color = col,
                    Lumens = l["intensity"]?.GetValue<float>() ?? 1000f,
                    Range = l["range"]?.GetValue<float>() ?? 6.5f,
                    InnerConeRad = spotObj?["innerConeAngle"]?.GetValue<float>() ?? 0.35f,
                    OuterConeRad = spotObj?["outerConeAngle"]?.GetValue<float>() ?? 0.85f,
                };
                remap[i] = outGlb.AddPunctualLight(spec);
            }

            int sceneIdx = parsed.Root["scene"]?.GetValue<int>() ?? 0;
            var rootNodes = scenes[sceneIdx]?["nodes"]?.AsArray();
            if (rootNodes == null) return;

            void VisitLights(int nodeIdx, double[] parent, string inherited)
            {
                if (nodeIdx < 0 || nodeIdx >= srcNodes.Count) return;
                var n = srcNodes[nodeIdx]!;
                double[] world = MulMat4(parent, NodeLocalMatrix(n));
                string name = n["name"]?.GetValue<string>() ?? inherited;
                int srcLightIdx = n["extensions"]?["KHR_lights_punctual"]?["light"]?.GetValue<int>() ?? -1;
                if (srcLightIdx >= 0 && remap.TryGetValue(srcLightIdx, out int outLightIdx))
                {
                    // glTF light forward axis is -Z (column 2 negated)
                    float[] pos = { (float)world[12], (float)world[13], (float)world[14] };
                    float dx = (float)(-world[8]), dy = (float)(-world[9]), dz = (float)(-world[10]);
                    float dlen = MathF.Sqrt(dx * dx + dy * dy + dz * dz);
                    if (dlen < 1e-4f) { dx = 0f; dy = -1f; dz = 0f; dlen = 1f; }
                    outGlb.AddLightNode(string.IsNullOrWhiteSpace(name) ? $"Light_{outLightIdx}" : name, outLightIdx, pos, new[] { dx / dlen, dy / dlen, dz / dlen });
                }
                var ch = n["children"]?.AsArray();
                if (ch != null)
                {
                    foreach (var c in ch) if (c != null) VisitLights(c.GetValue<int>(), world, name);
                }
            }

            double[] ident = IdentityMatrix();
            foreach (var rn in rootNodes) if (rn != null) VisitLights(rn.GetValue<int>(), ident, "");
        }

        // ------------------------ Z-Fighting Coplanar Solver ------------------------
        public static void ResolveZFighting(List<BucketGeometry> buckets, out int removedDupes, out int shiftedVerts)
        {
            removedDupes = 0;
            shiftedVerts = 0;
            if (buckets.Count == 0) return;

            // Step 1: exact coplanar duplicate triangle removal across all buckets (higher priority kept)
            var seenTris = new HashSet<long>(65536);
            var order = Enumerable.Range(0, buckets.Count).OrderByDescending(i => buckets[i].Priority).ToArray();
            foreach (int bIdx in order)
            {
                var b = buckets[bIdx];
                var kept = new List<int>(b.Indices.Length);
                for (int i = 0; i + 2 < b.Indices.Length; i += 3)
                {
                    int i0 = b.Indices[i], i1 = b.Indices[i + 1], i2 = b.Indices[i + 2];
                    long key = ComputeTriangleHashKey(b.Positions, b.Normals, i0, i1, i2);
                    if (seenTris.Add(key))
                    {
                        kept.Add(i0); kept.Add(i1); kept.Add(i2);
                    }
                    else
                    {
                        removedDupes++;
                    }
                }
                if (kept.Count != b.Indices.Length)
                {
                    b.Indices = kept.ToArray();
                }
            }

            // Step 2: micro-offset ONLY genuinely overlapping coplanar triangles (matched centroid + plane),
            // leaving neighboring non-overlapping wall panels completely untouched (no cracked seams!).
            var basePlaneCenters = new HashSet<long>();
            foreach (int bIdx in order)
            {
                var b = buckets[bIdx];
                var triOffsetMask = new bool[b.Indices.Length / 3];
                for (int i = 0; i + 2 < b.Indices.Length; i += 3)
                {
                    int i0 = b.Indices[i], i1 = b.Indices[i + 1], i2 = b.Indices[i + 2];
                    long planeCellKey = ComputeQuantizedPlaneCellKey(b.Positions, b.Normals, i0, i1, i2);
                    if (!basePlaneCenters.Add(planeCellKey))
                    {
                        triOffsetMask[i / 3] = true;
                    }
                }
                // Duplicate vertices only for offset triangles so adjacent panels never bend or crack.
                bool anyOffset = false;
                for (int t = 0; t < triOffsetMask.Length; t++) if (triOffsetMask[t]) { anyOffset = true; break; }
                if (!anyOffset) continue;
                var newPos = new List<float>(b.Positions);
                var newNorm = new List<float>(b.Normals);
                var newUv = new List<float>(b.Uvs);
                bool hasUv = b.Uvs.Length == b.VertexCount * 2;
                var dupMap = new Dictionary<int, int>();
                for (int t = 0; t < triOffsetMask.Length; t++)
                {
                    if (!triOffsetMask[t]) continue;
                    for (int k = 0; k < 3; k++)
                    {
                        int ov = b.Indices[t * 3 + k];
                        if (!dupMap.TryGetValue(ov, out int nv))
                        {
                            nv = newPos.Count / 3;
                            dupMap[ov] = nv;
                            float nx = b.Normals[ov * 3], ny = b.Normals[ov * 3 + 1], nz = b.Normals[ov * 3 + 2];
                            newPos.Add(b.Positions[ov * 3] + nx * 0.003f);
                            newPos.Add(b.Positions[ov * 3 + 1] + ny * 0.003f);
                            newPos.Add(b.Positions[ov * 3 + 2] + nz * 0.003f);
                            newNorm.Add(nx); newNorm.Add(ny); newNorm.Add(nz);
                            if (hasUv) { newUv.Add(b.Uvs[ov * 2]); newUv.Add(b.Uvs[ov * 2 + 1]); }
                            shiftedVerts++;
                        }
                        b.Indices[t * 3 + k] = nv;
                    }
                }
                b.Positions = newPos.ToArray();
                b.Normals = newNorm.ToArray();
                if (hasUv) b.Uvs = newUv.ToArray();
            }
        }

        private static long ComputeTriangleHashKey(float[] pos, float[] norm, int a, int b, int c)
        {
            long h0 = PackCoord(pos, a);
            long h1 = PackCoord(pos, b);
            long h2 = PackCoord(pos, c);
            if (h0 > h1) (h0, h1) = (h1, h0);
            if (h1 > h2) (h1, h2) = (h2, h1);
            if (h0 > h1) (h0, h1) = (h1, h0);
            // Include quantized normal direction so opposite-facing front/back faces of thin
            // single-pane door/window glass are never deleted as duplicate triangles.
            long nx = norm.Length > a * 3 + 2 ? (long)MathF.Round(norm[a * 3] * 4f) : 0L;
            long ny = norm.Length > a * 3 + 2 ? (long)MathF.Round(norm[a * 3 + 1] * 4f) : 0L;
            long nz = norm.Length > a * 3 + 2 ? (long)MathF.Round(norm[a * 3 + 2] * 4f) : 0L;
            unchecked
            {
                long h = 1469598103934665603L;
                h = (h ^ h0) * 1099511628211L;
                h = (h ^ h1) * 1099511628211L;
                h = (h ^ h2) * 1099511628211L;
                h = (h ^ nx) * 1099511628211L;
                h = (h ^ ny) * 1099511628211L;
                h = (h ^ nz) * 1099511628211L;
                return h;
            }
        }

        private static long PackCoord(float[] pos, int v)
        {
            long x = (long)MathF.Round(pos[v * 3] * 2000f);
            long y = (long)MathF.Round(pos[v * 3 + 1] * 2000f);
            long z = (long)MathF.Round(pos[v * 3 + 2] * 2000f);
            return ((x & 0x1FFFFFL) << 42) | ((y & 0x1FFFFFL) << 21) | (z & 0x1FFFFFL);
        }

        private static long ComputeQuantizedPlaneCellKey(float[] pos, float[] norm, int i0, int i1, int i2)
        {
            float cx = (pos[i0 * 3] + pos[i1 * 3] + pos[i2 * 3]) / 3f;
            float cy = (pos[i0 * 3 + 1] + pos[i1 * 3 + 1] + pos[i2 * 3 + 1]) / 3f;
            float cz = (pos[i0 * 3 + 2] + pos[i1 * 3 + 2] + pos[i2 * 3 + 2]) / 3f;
            float nx = norm[i0 * 3], ny = norm[i0 * 3 + 1], nz = norm[i0 * 3 + 2];
            long qnx = (long)MathF.Round(nx * 16f);
            long qny = (long)MathF.Round(ny * 16f);
            long qnz = (long)MathF.Round(nz * 16f);
            long dMm = (long)MathF.Round((cx * nx + cy * ny + cz * nz) * 500f);
            long qcx = (long)MathF.Round(cx * 8f);
            long qcy = (long)MathF.Round(cy * 8f);
            long qcz = (long)MathF.Round(cz * 8f);
            unchecked
            {
                long h = 1469598103934665603L;
                h = (h ^ dMm) * 1099511628211L;
                h = (h ^ qnx) * 1099511628211L;
                h = (h ^ qny) * 1099511628211L;
                h = (h ^ qnz) * 1099511628211L;
                h = (h ^ qcx) * 1099511628211L;
                h = (h ^ qcy) * 1099511628211L;
                h = (h ^ qcz) * 1099511628211L;
                return h;
            }
        }

        // ------------------------ Fast Zero-Alloc Garland-Heckbert QEM Decimator ------------------------
        public static BucketGeometry DecimateQem(BucketGeometry src, float targetRatio, float maxErrorMeters)
        {
            int vertCount = src.VertexCount;
            int triCount = src.TriCount;
            if (triCount < 120 || targetRatio >= 0.96f) return src;
            int targetTris = Math.Max(48, (int)(triCount * targetRatio));
            double maxErrSq = (double)maxErrorMeters * maxErrorMeters;

            // 1. Weld by (position, normal) so hard 90° wall corners, parapet caps, and jambs
            //    NEVER collapse perpendicular normals into smeared diagonal gradients!
            var spatialId = new int[vertCount];
            var spatialPos = new List<double>(vertCount * 3);
            var spatialOrigPos = new List<double>(vertCount * 3);
            var spatialNorm = new List<double>(vertCount * 3);
            var posOnlyMap = new Dictionary<long, int>(vertCount);
            var posOnlyId = new int[vertCount];
            var spatialMap = new Dictionary<(long posKey, long normKey), int>(vertCount);
            bool hasNormals = src.Normals.Length == src.Positions.Length;
            for (int v = 0; v < vertCount; v++)
            {
                long pk = PackCoord(src.Positions, v);
                if (!posOnlyMap.TryGetValue(pk, out int pid))
                {
                    pid = posOnlyMap.Count;
                    posOnlyMap[pk] = pid;
                }
                posOnlyId[v] = pid;

                float nx = hasNormals ? src.Normals[v * 3] : 0f;
                float ny = hasNormals ? src.Normals[v * 3 + 1] : 1f;
                float nz = hasNormals ? src.Normals[v * 3 + 2] : 0f;
                long nk = PackNormal(nx, ny, nz);
                if (!spatialMap.TryGetValue((pk, nk), out int sid))
                {
                    sid = spatialPos.Count / 3;
                    spatialMap[(pk, nk)] = sid;
                    spatialPos.Add(src.Positions[v * 3]);
                    spatialPos.Add(src.Positions[v * 3 + 1]);
                    spatialPos.Add(src.Positions[v * 3 + 2]);
                    spatialOrigPos.Add(src.Positions[v * 3]);
                    spatialOrigPos.Add(src.Positions[v * 3 + 1]);
                    spatialOrigPos.Add(src.Positions[v * 3 + 2]);
                    spatialNorm.Add(nx);
                    spatialNorm.Add(ny);
                    spatialNorm.Add(nz);
                }
                spatialId[v] = sid;
            }
            int spCount = spatialPos.Count / 3;

            // Detect hard creases where multiple distinct normals share the same 3D position.
            var posNormalCount = new int[posOnlyMap.Count];
            var seenSpForPos = new HashSet<(int pid, int sid)>(spCount);
            for (int v = 0; v < vertCount; v++)
            {
                if (seenSpForPos.Add((posOnlyId[v], spatialId[v])))
                {
                    posNormalCount[posOnlyId[v]]++;
                }
            }
            var borderLocked = new bool[spCount];
            for (int v = 0; v < vertCount; v++)
            {
                if (posNormalCount[posOnlyId[v]] > 1)
                {
                    borderLocked[spatialId[v]] = true;
                }
            }

            var quadrics = new double[spCount * 10];
            var edgeKeys = new ulong[triCount * 3];
            var incidentTris = new List<int>[spCount];
            int edgeWrite = 0;

            for (int t = 0; t < triCount; t++)
            {
                int a = src.Indices[t * 3], b = src.Indices[t * 3 + 1], c = src.Indices[t * 3 + 2];
                int sa = spatialId[a], sb = spatialId[b], sc = spatialId[c];
                if (sa == sb || sb == sc || sa == sc) continue;

                (incidentTris[sa] ??= new List<int>(6)).Add(t);
                (incidentTris[sb] ??= new List<int>(6)).Add(t);
                (incidentTris[sc] ??= new List<int>(6)).Add(t);

                edgeKeys[edgeWrite++] = PackEdge(sa, sb);
                edgeKeys[edgeWrite++] = PackEdge(sb, sc);
                edgeKeys[edgeWrite++] = PackEdge(sc, sa);

                double ax = spatialPos[sa * 3], ay = spatialPos[sa * 3 + 1], az = spatialPos[sa * 3 + 2];
                double bx = spatialPos[sb * 3] - ax, by = spatialPos[sb * 3 + 1] - ay, bz = spatialPos[sb * 3 + 2] - az;
                double cx = spatialPos[sc * 3] - ax, cy = spatialPos[sc * 3 + 1] - ay, cz = spatialPos[sc * 3 + 2] - az;
                double nx = by * cz - bz * cy, ny = bz * cx - bx * cz, nz = bx * cy - by * cx;
                double area2 = Math.Sqrt(nx * nx + ny * ny + nz * nz);
                if (area2 < 1e-10) continue;
                nx /= area2; ny /= area2; nz /= area2;
                double d = -(nx * ax + ny * ay + nz * az);
                AddPlaneQuadric(quadrics, sa * 10, nx, ny, nz, d, area2);
                AddPlaneQuadric(quadrics, sb * 10, nx, ny, nz, d, area2);
                AddPlaneQuadric(quadrics, sc * 10, nx, ny, nz, d, area2);
            }
            if (edgeWrite == 0) return src;

            // 2. Sort flat edge array (0 GC allocations) to lock BOTH boundary (1) AND non-manifold (>=3) edges
            Array.Sort(edgeKeys, 0, edgeWrite);
            var pq = new PriorityQueue<(int u, int v), double>();
            var collapsedTo = new int[spCount];
            for (int i = 0; i < spCount; i++) collapsedTo[i] = i;

            int idx = 0;
            while (idx < edgeWrite)
            {
                ulong ek = edgeKeys[idx];
                int runEnd = idx + 1;
                while (runEnd < edgeWrite && edgeKeys[runEnd] == ek) runEnd++;
                int u = (int)(ek >> 32), v = (int)(ek & 0xFFFFFFFFu);
                if (runEnd - idx != 2)
                {
                    borderLocked[u] = true;
                    borderLocked[v] = true;
                }
                idx = runEnd;
            }

            idx = 0;
            while (idx < edgeWrite)
            {
                ulong ek = edgeKeys[idx];
                while (idx < edgeWrite && edgeKeys[idx] == ek) idx++;
                int u = (int)(ek >> 32), v = (int)(ek & 0xFFFFFFFFu);
                if (borderLocked[u] && !borderLocked[v]) (u, v) = (v, u);
                if (borderLocked[u]) continue;
                double err = EvalQuadricError(quadrics, u * 10, v * 10,
                    spatialPos[v * 3], spatialPos[v * 3 + 1], spatialPos[v * 3 + 2]);
                if (err <= maxErrSq) pq.Enqueue((u, v), err);
            }

            // 3. Pop edges sorted by Quadric Error with strict crease, deviation & normal-flip rejection.
            int approxLiveTris = edgeWrite / 3;
            while (approxLiveTris > targetTris && pq.Count > 0)
            {
                var cand = pq.Dequeue();
                int u = FindRoot(collapsedTo, cand.u);
                int v = FindRoot(collapsedTo, cand.v);
                if (u == v || borderLocked[u]) continue;

                // Do not collapse across vertices with different normals (keeps flat wall shading crisp).
                double ndot = spatialNorm[u * 3] * spatialNorm[v * 3] +
                              spatialNorm[u * 3 + 1] * spatialNorm[v * 3 + 1] +
                              spatialNorm[u * 3 + 2] * spatialNorm[v * 3 + 2];
                if (ndot < 0.96) continue;

                // Reject chained drift beyond maxErrorMeters from u's original position.
                double vx = spatialPos[v * 3], vy = spatialPos[v * 3 + 1], vz = spatialPos[v * 3 + 2];
                double err = EvalQuadricError(quadrics, u * 10, v * 10, vx, vy, vz);
                if (err > maxErrSq) continue;

                // Reject collapses that flip or fold any triangle incident on u.
                var uTris = incidentTris[u];
                bool flips = false;
                if (uTris != null)
                {
                    for (int ti = 0; ti < uTris.Count; ti++)
                    {
                        int t = uTris[ti];
                        int sa = FindRoot(collapsedTo, spatialId[src.Indices[t * 3]]);
                        int sb = FindRoot(collapsedTo, spatialId[src.Indices[t * 3 + 1]]);
                        int sc = FindRoot(collapsedTo, spatialId[src.Indices[t * 3 + 2]]);
                        if (sa == sb || sb == sc || sa == sc) continue;
                        if (sa == v || sb == v || sc == v) continue; // Triangle will collapse cleanly.

                        // Original (current) triangle normal
                        double ax = spatialPos[sa * 3], ay = spatialPos[sa * 3 + 1], az = spatialPos[sa * 3 + 2];
                        double bx = spatialPos[sb * 3], by = spatialPos[sb * 3 + 1], bz = spatialPos[sb * 3 + 2];
                        double cx = spatialPos[sc * 3], cy = spatialPos[sc * 3 + 1], cz = spatialPos[sc * 3 + 2];
                        double onx = (by - ay) * (cz - az) - (bz - az) * (cy - ay);
                        double ony = (bz - az) * (cx - ax) - (bx - ax) * (cz - az);
                        double onz = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
                        double olen = Math.Sqrt(onx * onx + ony * ony + onz * onz);
                        if (olen < 1e-9) continue;

                        // New triangle normal with u replaced by v
                        if (sa == u) { ax = vx; ay = vy; az = vz; }
                        else if (sb == u) { bx = vx; by = vy; bz = vz; }
                        else if (sc == u) { cx = vx; cy = vy; cz = vz; }
                        double nnx = (by - ay) * (cz - az) - (bz - az) * (cy - ay);
                        double nny = (bz - az) * (cx - ax) - (bx - ax) * (cz - az);
                        double nnz = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
                        double nlen = Math.Sqrt(nnx * nnx + nny * nny + nnz * nnz);
                        if (nlen < 1e-9 || (onx * nnx + ony * nny + onz * nnz) < 0.75 * olen * nlen)
                        {
                            flips = true;
                            break;
                        }
                    }
                }
                if (flips) continue;

                collapsedTo[u] = v;
                if (uTris != null && uTris.Count > 0)
                {
                    var vTris = incidentTris[v] ??= new List<int>(uTris.Count + 4);
                    if (vTris.Count < 64) vTris.AddRange(uTris);
                }
                for (int k = 0; k < 10; k++) quadrics[v * 10 + k] += quadrics[u * 10 + k];
                approxLiveTris -= 2;
            }

            // 4. Compact retained non-degenerate triangles
            var repVert = new int[spCount];
            Array.Fill(repVert, -1);
            for (int v = 0; v < vertCount; v++)
            {
                int rootSp = FindRoot(collapsedTo, spatialId[v]);
                if (repVert[rootSp] < 0 || rootSp == spatialId[v]) repVert[rootSp] = v;
            }

            var outIndices = new List<int>(approxLiveTris * 3);
            for (int t = 0; t < triCount; t++)
            {
                int v0 = src.Indices[t * 3], v1 = src.Indices[t * 3 + 1], v2 = src.Indices[t * 3 + 2];
                int sa = FindRoot(collapsedTo, spatialId[v0]);
                int sb = FindRoot(collapsedTo, spatialId[v1]);
                int sc = FindRoot(collapsedTo, spatialId[v2]);
                if (sa == sb || sb == sc || sa == sc) continue;
                outIndices.Add(repVert[sa] >= 0 ? repVert[sa] : v0);
                outIndices.Add(repVert[sb] >= 0 ? repVert[sb] : v1);
                outIndices.Add(repVert[sc] >= 0 ? repVert[sc] : v2);
            }

            return outIndices.Count < src.Indices.Length * 0.92
                ? CompactIndexedBucket(src, outIndices.ToArray())
                : src;
        }

        private static ulong PackEdge(int a, int b) =>
            ((ulong)(uint)Math.Min(a, b) << 32) | (uint)Math.Max(a, b);

        private static long PackNormal(float nx, float ny, float nz)
        {
            long qx = (long)MathF.Round(Math.Clamp(nx, -1f, 1f) * 16f);
            long qy = (long)MathF.Round(Math.Clamp(ny, -1f, 1f) * 16f);
            long qz = (long)MathF.Round(Math.Clamp(nz, -1f, 1f) * 16f);
            return ((qx & 0x3FL) << 12) | ((qy & 0x3FL) << 6) | (qz & 0x3FL);
        }

        private static BucketGeometry CompactIndexedBucket(BucketGeometry src, int[] rawIdx)
        {
            var remap = new Dictionary<int, int>(rawIdx.Length / 2);
            var outPos = new List<float>();
            var outNorm = new List<float>();
            var outUv = new List<float>();
            var outIdx = new int[rawIdx.Length];
            bool hasUv = src.Uvs.Length == src.VertexCount * 2;
            for (int i = 0; i < rawIdx.Length; i++)
            {
                int ov = rawIdx[i];
                if (!remap.TryGetValue(ov, out int nv))
                {
                    nv = outPos.Count / 3;
                    remap[ov] = nv;
                    outPos.Add(src.Positions[ov * 3]);
                    outPos.Add(src.Positions[ov * 3 + 1]);
                    outPos.Add(src.Positions[ov * 3 + 2]);
                    outNorm.Add(src.Normals[ov * 3]);
                    outNorm.Add(src.Normals[ov * 3 + 1]);
                    outNorm.Add(src.Normals[ov * 3 + 2]);
                    if (hasUv)
                    {
                        outUv.Add(src.Uvs[ov * 2]);
                        outUv.Add(src.Uvs[ov * 2 + 1]);
                    }
                }
                outIdx[i] = nv;
            }
            return new BucketGeometry
            {
                FloorTag = src.FloorTag,
                Name = src.Name,
                MaterialIndex = src.MaterialIndex,
                Priority = src.Priority,
                DoubleSided = src.DoubleSided,
                Positions = outPos.ToArray(),
                Normals = outNorm.ToArray(),
                Uvs = outUv.ToArray(),
                Indices = outIdx,
            };
        }

        private static int FindRoot(int[] parent, int x)
        {
            while (parent[x] != x)
            {
                parent[x] = parent[parent[x]];
                x = parent[x];
            }
            return x;
        }

        private static void AddPlaneQuadric(double[] q, int off, double a, double b, double c, double d, double w)
        {
            q[off + 0] += w * a * a; q[off + 1] += w * a * b; q[off + 2] += w * a * c; q[off + 3] += w * a * d;
            q[off + 4] += w * b * b; q[off + 5] += w * b * c; q[off + 6] += w * b * d;
            q[off + 7] += w * c * c; q[off + 8] += w * c * d;
            q[off + 9] += w * d * d;
        }

        private static double EvalQuadricError(double[] q, int uOff, int vOff, double x, double y, double z)
        {
            double m0 = q[uOff + 0] + q[vOff + 0], m1 = q[uOff + 1] + q[vOff + 1], m2 = q[uOff + 2] + q[vOff + 2], m3 = q[uOff + 3] + q[vOff + 3];
            double m4 = q[uOff + 4] + q[vOff + 4], m5 = q[uOff + 5] + q[vOff + 5], m6 = q[uOff + 6] + q[vOff + 6];
            double m7 = q[uOff + 7] + q[vOff + 7], m8 = q[uOff + 8] + q[vOff + 8], m9 = q[uOff + 9] + q[vOff + 9];
            double e = m0 * x * x + 2 * m1 * x * y + 2 * m2 * x * z + 2 * m3 * x +
                       m4 * y * y + 2 * m5 * y * z + 2 * m6 * y +
                       m7 * z * z + 2 * m8 * z + m9;
            return e < 0 ? 0 : e;
        }

        // ------------------------ Helpers ------------------------
        private sealed class BucketAccum
        {
            public string FloorTag = string.Empty;
            public string Name = "Batch";
            public int OrigMatIdx;
            public int Priority;
            public bool DoubleSided;
            public bool SkipQem;
            public readonly List<float> Pos = new();
            public readonly List<float> Norm = new();
            public readonly List<float> Uv = new();
            public readonly List<int> Indices = new();
            public bool HasUv;
        }

        private static void AppendTransformedPrimitive(ParsedGlb parsed, JsonNode primNode, double[] world, BucketAccum acc)
        {
            var accessors = parsed.Root["accessors"]!.AsArray();
            var bufferViews = parsed.Root["bufferViews"]!.AsArray();
            var attrs = primNode["attributes"]!;
            int posAccIdx = attrs["POSITION"]?.GetValue<int>() ?? -1;
            if (posAccIdx < 0) return;

            var posData = ReadVecAccessor(parsed.Bin, accessors, bufferViews, posAccIdx, 3);
            int vertCount = posData.Length / 3;
            if (vertCount == 0) return;
            int normAccIdx = attrs["NORMAL"]?.GetValue<int>() ?? -1;
            float[] normData = normAccIdx >= 0 ? ReadVecAccessor(parsed.Bin, accessors, bufferViews, normAccIdx, 3) : Array.Empty<float>();
            int uvAccIdx = attrs["TEXCOORD_0"]?.GetValue<int>() ?? -1;
            float[] uvData = uvAccIdx >= 0 ? ReadVecAccessor(parsed.Bin, accessors, bufferViews, uvAccIdx, 2) : Array.Empty<float>();

            int baseVert = acc.Pos.Count / 3;
            for (int v = 0; v < vertCount; v++)
            {
                double lx = posData[v * 3], ly = posData[v * 3 + 1], lz = posData[v * 3 + 2];
                acc.Pos.Add((float)(world[0] * lx + world[4] * ly + world[8] * lz + world[12]));
                acc.Pos.Add((float)(world[1] * lx + world[5] * ly + world[9] * lz + world[13]));
                acc.Pos.Add((float)(world[2] * lx + world[6] * ly + world[10] * lz + world[14]));

                if (normData.Length == vertCount * 3)
                {
                    double nx = normData[v * 3], ny = normData[v * 3 + 1], nz = normData[v * 3 + 2];
                    double wx = world[0] * nx + world[4] * ny + world[8] * nz;
                    double wy = world[1] * nx + world[5] * ny + world[9] * nz;
                    double wz = world[2] * nx + world[6] * ny + world[10] * nz;
                    double l = Math.Sqrt(wx * wx + wy * wy + wz * wz);
                    if (l > 1e-6) { wx /= l; wy /= l; wz /= l; } else { wx = 0; wy = 1; wz = 0; }
                    acc.Norm.Add((float)wx); acc.Norm.Add((float)wy); acc.Norm.Add((float)wz);
                }
                else
                {
                    acc.Norm.Add(0); acc.Norm.Add(1); acc.Norm.Add(0);
                }

                if (uvData.Length == vertCount * 2)
                {
                    acc.HasUv = true;
                    acc.Uv.Add(uvData[v * 2]); acc.Uv.Add(uvData[v * 2 + 1]);
                }
                else if (acc.HasUv)
                {
                    acc.Uv.Add(0); acc.Uv.Add(0);
                }
            }

            bool hasNorm = normData.Length == vertCount * 3;
            bool flip = Matrix3Det(world) < 0.0;
            int idxAccIdx = primNode["indices"]?.GetValue<int>() ?? -1;
            int[] localIdx = idxAccIdx >= 0
                ? ReadIndexAccessor(parsed.Bin, accessors, bufferViews, idxAccIdx)
                : Enumerable.Range(0, vertCount).ToArray();
            for (int i = 0; i + 2 < localIdx.Length; i += 3)
            {
                int a = baseVert + localIdx[i];
                int b = baseVert + (flip ? localIdx[i + 2] : localIdx[i + 1]);
                int c = baseVert + (flip ? localIdx[i + 1] : localIdx[i + 2]);
                if (hasNorm)
                {
                    double ux = acc.Pos[b * 3] - acc.Pos[a * 3], uy = acc.Pos[b * 3 + 1] - acc.Pos[a * 3 + 1], uz = acc.Pos[b * 3 + 2] - acc.Pos[a * 3 + 2];
                    double vx = acc.Pos[c * 3] - acc.Pos[a * 3], vy = acc.Pos[c * 3 + 1] - acc.Pos[a * 3 + 1], vz = acc.Pos[c * 3 + 2] - acc.Pos[a * 3 + 2];
                    double gx = uy * vz - uz * vy, gy = uz * vx - ux * vz, gz = ux * vy - uy * vx;
                    double enx = acc.Norm[a * 3] + acc.Norm[b * 3] + acc.Norm[c * 3];
                    double eny = acc.Norm[a * 3 + 1] + acc.Norm[b * 3 + 1] + acc.Norm[c * 3 + 1];
                    double enz = acc.Norm[a * 3 + 2] + acc.Norm[b * 3 + 2] + acc.Norm[c * 3 + 2];
                    if ((gx * enx + gy * eny + gz * enz) < -1e-10)
                    {
                        (b, c) = (c, b);
                    }
                }
                acc.Indices.Add(a);
                acc.Indices.Add(b);
                acc.Indices.Add(c);
            }
        }

        private static BucketGeometry BuildWeldedBucket(BucketAccum acc) => new BucketGeometry
        {
            FloorTag = acc.FloorTag,
            Name = acc.Name,
            MaterialIndex = acc.OrigMatIdx,
            Priority = acc.Priority,
            DoubleSided = acc.DoubleSided,
            Positions = acc.Pos.ToArray(),
            Normals = acc.Norm.ToArray(),
            Uvs = acc.HasUv && acc.Uv.Count == (acc.Pos.Count / 3) * 2 ? acc.Uv.ToArray() : Array.Empty<float>(),
            Indices = acc.Indices.ToArray(),
        };

        /// <summary>
        /// Groups materials by physical PBR similarity (alphaMode, doubleSided, texture presence,
        /// metalness, roughness) instead of random modulo so glass/doors/windows never merge onto brick/concrete.
        /// </summary>
        private static int MapConsolidationMaterial(
            int origMatIdx,
            JsonArray? materials,
            int maxStaticBuckets,
            Dictionary<int, int> repByKey)
        {
            if (origMatIdx < 0 || materials == null || origMatIdx >= materials.Count)
            {
                repByKey.TryAdd(-1, -1);
                return -1;
            }
            if (materials.Count <= maxStaticBuckets)
            {
                repByKey.TryAdd(origMatIdx, origMatIdx);
                return origMatIdx;
            }
            var m = materials[origMatIdx];
            var pbr = m?["pbrMetallicRoughness"];
            string alphaMode = m?["alphaMode"]?.GetValue<string>() ?? "OPAQUE";
            bool ds = m?["doubleSided"]?.GetValue<bool>() ?? false;
            bool hasTex = pbr?["baseColorTexture"] != null ||
                pbr?["metallicRoughnessTexture"] != null ||
                m?["normalTexture"] != null ||
                m?["occlusionTexture"] != null ||
                m?["emissiveTexture"] != null;
            var efArr = m?["emissiveFactor"]?.AsArray();
            bool hasEmissive = efArr != null && efArr.Count >= 3 &&
                ((efArr[0]?.GetValue<float>() ?? 0f) > 0.01f ||
                 (efArr[1]?.GetValue<float>() ?? 0f) > 0.01f ||
                 (efArr[2]?.GetValue<float>() ?? 0f) > 0.01f);
            float metal = pbr?["metallicFactor"]?.GetValue<float>() ?? 0f;
            float rough = pbr?["roughnessFactor"]?.GetValue<float>() ?? 0.78f;

            // Keep textured, emissive, BLEND (glass), and MASK (cutout) materials strictly isolated from opaque walls.
            int alphaCode = alphaMode switch { "BLEND" => 2, "MASK" => 1, _ => 0 };
            if (alphaCode > 0 || hasTex || hasEmissive)
            {
                int exactKey = 1_000_000 + origMatIdx;
                repByKey.TryAdd(exactKey, origMatIdx);
                return exactKey;
            }
            // Isolate pure dielectrics (metal < 0.15) from semi-metals and bare metals so walls never inherit metallicFactor.
            int metalBin = metal < 0.15f ? 0 : (metal < 0.55f ? 1 : 2);
            // Use 5 roughness bands so matte plaster/stone (>=0.78) never shares a bucket with satin/glossy plastic.
            int roughBin = rough < 0.22f ? 0 : (rough < 0.42f ? 1 : (rough < 0.62f ? 2 : (rough < 0.80f ? 3 : 4)));
            int dsBit = ds ? 1 : 0;
            // Include quantized RGB color so saturated accent materials (e.g. yellow Parking Stripe)
            // never overwrite neutral gray/black/white steel, aluminum, frames, or railings!
            var bcArr = pbr?["baseColorFactor"]?.AsArray();
            float r = bcArr != null && bcArr.Count >= 3 ? Math.Clamp(bcArr[0]?.GetValue<float>() ?? 0.8f, 0f, 1f) : 0.8f;
            float g = bcArr != null && bcArr.Count >= 3 ? Math.Clamp(bcArr[1]?.GetValue<float>() ?? 0.8f, 0f, 1f) : 0.8f;
            float b = bcArr != null && bcArr.Count >= 3 ? Math.Clamp(bcArr[2]?.GetValue<float>() ?? 0.8f, 0f, 1f) : 0.8f;
            float maxC = Math.Max(r, Math.Max(g, b));
            float minC = Math.Min(r, Math.Min(g, b));
            float sat = maxC > 0.02f ? (maxC - minC) / maxC : 0f;
            if (sat >= 0.35f)
            {
                // Keep vivid accent colors (e.g. yellow parking stripes, orange cladding, signs) isolated.
                int exactAccent = 1_500_000 + origMatIdx;
                repByKey.TryAdd(exactAccent, origMatIdx);
                return exactAccent;
            }
            int rBin = (int)MathF.Round(r * 5f);
            int gBin = (int)MathF.Round(g * 5f);
            int bBin = (int)MathF.Round(b * 5f);
            int colorCode = (rBin << 6) | (gBin << 3) | bBin;
            int tierKey = 2_000_000 + (alphaCode << 18) + (metalBin << 16) + (roughBin << 13) + (dsBit << 12) + colorCode;
            repByKey.TryAdd(tierKey, origMatIdx);
            return tierKey;
        }

        private static string ExtractFloorTagOrDefault(string nodeName)
        {
            if (string.IsNullOrWhiteSpace(nodeName)) return "Floor_01";
            var m1 = System.Text.RegularExpressions.Regex.Match(nodeName, @"(?i)^floor_(\d{1,3})\b");
            if (m1.Success && int.TryParse(m1.Groups[1].Value, out int f1)) return $"Floor_{f1:D2}";
            var m2 = System.Text.RegularExpressions.Regex.Match(nodeName, @"(?i)^f(\d{1,3})_");
            if (m2.Success && int.TryParse(m2.Groups[1].Value, out int f2)) return $"Floor_{f2:D2}";
            return "Floor_01";
        }

        private static bool IsProtectedArchitecturalMaterial(string matName)
        {
            if (string.IsNullOrWhiteSpace(matName)) return false;
            string l = matName.ToLowerInvariant();
            return l.Contains("glass") || l.Contains("glaz") || l.Contains("oyna") || l.Contains("shisha") ||
                l.Contains("door") || l.Contains("eshik") || l.Contains("dver") ||
                l.Contains("window") || l.Contains("deraza") || l.Contains("okno") || l.Contains("rom") ||
                l.Contains("frame") || l.Contains("sash") || l.Contains("mullion") || l.Contains("curtain") ||
                l.Contains("handle") || l.Contains("hinge") || l.Contains("rail") || l.Contains("balust") ||
                l.Contains("vitraj") || l.Contains("стекло") || l.Contains("окно") || l.Contains("дверь");
        }

        private static bool IsProtectedGeometryNode(string nodeName)
        {
            if (string.IsNullOrWhiteSpace(nodeName)) return false;
            string l = nodeName.ToLowerInvariant();
            return l.Contains("_doors_") || l.Contains("_windows_") ||
                l.Contains("_curtainglass_") || l.Contains("_curtainmullions_") ||
                l.Contains("_door_") || l.Contains("_window_") ||
                l.Contains("_eshik_") || l.Contains("_deraza_") ||
                l.Contains("_railings_") || l.Contains("_lighting_");
        }

        private static bool IsProtectedFromLevelSlicing(string nodeName)
        {
            if (string.IsNullOrWhiteSpace(nodeName)) return false;
            string l = nodeName.ToLowerInvariant();
            return l.Contains("_interior_") || l.Contains("_doors_") || l.Contains("_windows_") ||
                l.Contains("_door") || l.Contains("_window") || l.Contains("_eshik") || l.Contains("_deraza") ||
                l.Contains("_curtain") || l.Contains("_mullion") || l.Contains("_railing") || l.Contains("_balust") ||
                l.Contains("_glass") || l.Contains("_glaz") || l.Contains("_vitraj") ||
                l.Contains("_furniture_") || l.Contains("_lighting_") || l.Contains("_plumbing_") ||
                l.Contains("_appliances_") || l.Contains("_casework_");
        }

        private static bool IsIdentityTransform(double[] m)
        {
            const double eps = 1e-3;
            return Math.Abs(m[0] - 1.0) < eps && Math.Abs(m[5] - 1.0) < eps && Math.Abs(m[10] - 1.0) < eps &&
                   Math.Abs(m[12]) < eps && Math.Abs(m[13]) < eps && Math.Abs(m[14]) < eps &&
                   Math.Abs(m[1]) < eps && Math.Abs(m[2]) < eps && Math.Abs(m[4]) < eps &&
                   Math.Abs(m[6]) < eps && Math.Abs(m[8]) < eps && Math.Abs(m[9]) < eps;
        }

        private static bool IsMeshCenteredNearOrigin(ParsedGlb parsed, int meshIdx)
        {
            var prims = parsed.Root["meshes"]?[meshIdx]?["primitives"]?.AsArray();
            if (prims == null || prims.Count == 0) return false;
            float mnX = float.PositiveInfinity, mnY = float.PositiveInfinity, mnZ = float.PositiveInfinity;
            float mxX = float.NegativeInfinity, mxY = float.NegativeInfinity, mxZ = float.NegativeInfinity;
            foreach (var prim in prims)
            {
                int posAcc = prim?["attributes"]?["POSITION"]?.GetValue<int>() ?? -1;
                var acc = posAcc >= 0 ? parsed.Root["accessors"]?[posAcc] : null;
                var min = acc?["min"]?.AsArray();
                var max = acc?["max"]?.AsArray();
                if (min == null || max == null || min.Count < 3 || max.Count < 3) return false;
                mnX = Math.Min(mnX, min[0]!.GetValue<float>());
                mnY = Math.Min(mnY, min[1]!.GetValue<float>());
                mnZ = Math.Min(mnZ, min[2]!.GetValue<float>());
                mxX = Math.Max(mxX, max[0]!.GetValue<float>());
                mxY = Math.Max(mxY, max[1]!.GetValue<float>());
                mxZ = Math.Max(mxZ, max[2]!.GetValue<float>());
            }
            if (!float.IsFinite(mnX)) return false;
            float cx = (mnX + mxX) * 0.5f;
            float cy = (mnY + mxY) * 0.5f;
            float cz = (mnZ + mxZ) * 0.5f;
            // True canonical FamilySymbol instances live near local origin (allow vertical origin at floor y=0).
            return Math.Abs(cx) < 1.5f && Math.Abs(cz) < 1.5f && Math.Abs(mnY) < 1.5f;
        }

        private static string ComputeMeshSignature(ParsedGlb parsed, int meshIdx, int tris)
        {
            var mesh = parsed.Root["meshes"]?[meshIdx];
            var prims = mesh?["primitives"]?.AsArray();
            var accessors = parsed.Root["accessors"]?.AsArray();
            var bufferViews = parsed.Root["bufferViews"]?.AsArray();
            if (prims == null || prims.Count == 0 || accessors == null || bufferViews == null) return $"m_{meshIdx}";
            var sb = new StringBuilder(192);
            sb.Append(tris).Append('|').Append(prims.Count);
            foreach (var prim in prims)
            {
                if (prim == null) continue;
                int posAcc = prim["attributes"]?["POSITION"]?.GetValue<int>() ?? -1;
                int idxAcc = prim["indices"]?.GetValue<int>() ?? -1;
                int mat = prim["material"]?.GetValue<int>() ?? -1;
                var acc = posAcc >= 0 ? accessors[posAcc] : null;
                int vCnt = acc?["count"]?.GetValue<int>() ?? 0;
                var min = acc?["min"]?.AsArray();
                var max = acc?["max"]?.AsArray();
                sb.Append('|').Append(mat).Append(':').Append(vCnt);
                if (min != null && max != null && min.Count >= 3 && max.Count >= 3)
                {
                    float mnX = min[0]!.GetValue<float>(), mnY = min[1]!.GetValue<float>(), mnZ = min[2]!.GetValue<float>();
                    float mxX = max[0]!.GetValue<float>(), mxY = max[1]!.GetValue<float>(), mxZ = max[2]!.GetValue<float>();
                    // Include BOTH quantized min origin AND size so offset/shifted symbols never collide!
                    sb.Append('@').Append((int)MathF.Round(mnX * 200f))
                      .Append(',').Append((int)MathF.Round(mnY * 200f))
                      .Append(',').Append((int)MathF.Round(mnZ * 200f))
                      .Append(':').Append((int)MathF.Round((mxX - mnX) * 200f))
                      .Append('x').Append((int)MathF.Round((mxY - mnY) * 200f))
                      .Append('x').Append((int)MathF.Round((mxZ - mnZ) * 200f));
                }
                else
                {
                    return $"m_{meshIdx}";
                }
                // Strided hash of actual local vertices so mirrored/different shapes of the same box never collide.
                if (posAcc >= 0 && vCnt > 0)
                {
                    float[] pts = ReadVecAccessor(parsed.Bin, accessors, bufferViews, posAcc, 3);
                    ulong h = 14695981039346656037UL;
                    int step = Math.Max(1, vCnt / 32);
                    for (int v = 0; v < vCnt; v += step)
                    {
                        unchecked
                        {
                            h ^= (uint)(int)MathF.Round(pts[v * 3] * 500f); h *= 1099511628211UL;
                            h ^= (uint)(int)MathF.Round(pts[v * 3 + 1] * 500f); h *= 1099511628211UL;
                            h ^= (uint)(int)MathF.Round(pts[v * 3 + 2] * 500f); h *= 1099511628211UL;
                        }
                    }
                    if (idxAcc >= 0)
                    {
                        int[] ind = ReadIndexAccessor(parsed.Bin, accessors, bufferViews, idxAcc);
                        int iStep = Math.Max(1, ind.Length / 32);
                        for (int k = 0; k < ind.Length; k += iStep)
                        {
                            unchecked { h ^= (uint)ind[k]; h *= 1099511628211UL; }
                        }
                    }
                    sb.Append('#').Append(h.ToString("X"));
                }
            }
            return sb.ToString();
        }

        private static List<NodeInstance> CollectNodeInstances(ParsedGlb parsed)
        {
            var meshes = parsed.Root["meshes"]?.AsArray();
            var nodes = parsed.Root["nodes"]?.AsArray();
            var accessors = parsed.Root["accessors"]?.AsArray();
            var bufferViews = parsed.Root["bufferViews"]?.AsArray();
            var scenes = parsed.Root["scenes"]?.AsArray();
            if (meshes == null || nodes == null || accessors == null || bufferViews == null || scenes == null)
            {
                return new List<NodeInstance>();
            }

            int meshCount = meshes.Count;
            var meshMins = new float[meshCount, 3];
            var meshMaxs = new float[meshCount, 3];
            var meshTris = new int[meshCount];
            for (int m = 0; m < meshCount; m++)
            {
                meshMins[m, 0] = meshMins[m, 1] = meshMins[m, 2] = float.PositiveInfinity;
                meshMaxs[m, 0] = meshMaxs[m, 1] = meshMaxs[m, 2] = float.NegativeInfinity;
                var prims = meshes[m]?["primitives"]?.AsArray();
                if (prims == null) continue;
                foreach (var p in prims)
                {
                    if (p == null || (p["mode"]?.GetValue<int>() ?? 4) != 4) continue;
                    int posIdx = p["attributes"]?["POSITION"]?.GetValue<int>() ?? -1;
                    int idxIdx = p["indices"]?.GetValue<int>() ?? -1;
                    if (posIdx < 0) continue;
                    var posAcc = accessors[posIdx]!;
                    int vCount = posAcc["count"]?.GetValue<int>() ?? 0;
                    int iCount = idxIdx >= 0 ? (accessors[idxIdx]?["count"]?.GetValue<int>() ?? vCount) : vCount;
                    meshTris[m] += iCount / 3;
                    var minArr = posAcc["min"]?.AsArray();
                    var maxArr = posAcc["max"]?.AsArray();
                    if (minArr != null && maxArr != null && minArr.Count >= 3 && maxArr.Count >= 3)
                    {
                        for (int k = 0; k < 3; k++)
                        {
                            meshMins[m, k] = Math.Min(meshMins[m, k], minArr[k]!.GetValue<float>());
                            meshMaxs[m, k] = Math.Max(meshMaxs[m, k], maxArr[k]!.GetValue<float>());
                        }
                    }
                    else
                    {
                        float[] pData = ReadVecAccessor(parsed.Bin, accessors, bufferViews, posIdx, 3);
                        for (int v = 0; v < vCount; v++)
                        {
                            for (int k = 0; k < 3; k++)
                            {
                                meshMins[m, k] = Math.Min(meshMins[m, k], pData[v * 3 + k]);
                                meshMaxs[m, k] = Math.Max(meshMaxs[m, k], pData[v * 3 + k]);
                            }
                        }
                    }
                }
            }

            var outList = new List<NodeInstance>(nodes.Count);
            int sceneIdx = parsed.Root["scene"]?.GetValue<int>() ?? 0;
            var rootNodes = scenes[sceneIdx]?["nodes"]?.AsArray();
            if (rootNodes == null) return outList;

            void Visit(int nodeIdx, double[] parent, string inherited)
            {
                if (nodeIdx < 0 || nodeIdx >= nodes.Count) return;
                var n = nodes[nodeIdx]!;
                double[] world = MulMat4(parent, NodeLocalMatrix(n));
                string name = n["name"]?.GetValue<string>() ?? inherited;
                int mIdx = n["mesh"]?.GetValue<int>() ?? -1;
                if (mIdx >= 0 && mIdx < meshCount && float.IsFinite(meshMins[mIdx, 0]))
                {
                    float mnX = float.PositiveInfinity, mnY = float.PositiveInfinity, mnZ = float.PositiveInfinity;
                    float mxX = float.NegativeInfinity, mxY = float.NegativeInfinity, mxZ = float.NegativeInfinity;
                    for (int c = 0; c < 8; c++)
                    {
                        double cx = (c & 1) == 0 ? meshMins[mIdx, 0] : meshMaxs[mIdx, 0];
                        double cy = (c & 2) == 0 ? meshMins[mIdx, 1] : meshMaxs[mIdx, 1];
                        double cz = (c & 4) == 0 ? meshMins[mIdx, 2] : meshMaxs[mIdx, 2];
                        float wx = (float)(world[0] * cx + world[4] * cy + world[8] * cz + world[12]);
                        float wy = (float)(world[1] * cx + world[5] * cy + world[9] * cz + world[13]);
                        float wz = (float)(world[2] * cx + world[6] * cy + world[10] * cz + world[14]);
                        mnX = Math.Min(mnX, wx); mnY = Math.Min(mnY, wy); mnZ = Math.Min(mnZ, wz);
                        mxX = Math.Max(mxX, wx); mxY = Math.Max(mxY, wy); mxZ = Math.Max(mxZ, wz);
                    }
                    outList.Add(new NodeInstance
                    {
                        MeshIndex = mIdx,
                        Name = string.IsNullOrWhiteSpace(name) ? $"node_{nodeIdx}" : name,
                        WorldMatrix = world,
                        MinX = mnX, MinY = mnY, MinZ = mnZ,
                        MaxX = mxX, MaxY = mxY, MaxZ = mxZ,
                        TriCount = meshTris[mIdx],
                    });
                }
                var ch = n["children"]?.AsArray();
                if (ch != null)
                {
                    foreach (var c in ch)
                    {
                        if (c != null) Visit(c.GetValue<int>(), world, name);
                    }
                }
            }

            double[] ident = IdentityMatrix();
            foreach (var rn in rootNodes)
            {
                if (rn != null) Visit(rn.GetValue<int>(), ident, "");
            }
            return outList;
        }

        private static float[] ReadVecAccessor(byte[] bin, JsonArray accessors, JsonArray bufferViews, int accIdx, int components)
        {
            var acc = accessors[accIdx]!;
            int bvIdx = acc["bufferView"]!.GetValue<int>();
            var bv = bufferViews[bvIdx]!;
            int count = acc["count"]!.GetValue<int>();
            int offset = (bv["byteOffset"]?.GetValue<int>() ?? 0) + (acc["byteOffset"]?.GetValue<int>() ?? 0);
            int stride = bv["byteStride"]?.GetValue<int>() ?? (components * 4);
            var outArr = new float[count * components];
            for (int i = 0; i < count; i++)
            {
                int src = offset + i * stride;
                for (int c = 0; c < components; c++)
                {
                    outArr[i * components + c] = BitConverter.ToSingle(bin, src + c * 4);
                }
            }
            return outArr;
        }

        private static int[] ReadIndexAccessor(byte[] bin, JsonArray accessors, JsonArray bufferViews, int accIdx)
        {
            var acc = accessors[accIdx]!;
            int bvIdx = acc["bufferView"]!.GetValue<int>();
            var bv = bufferViews[bvIdx]!;
            int count = acc["count"]!.GetValue<int>();
            int compType = acc["componentType"]!.GetValue<int>();
            int compSize = compType == 5121 ? 1 : (compType == 5123 ? 2 : 4);
            int offset = (bv["byteOffset"]?.GetValue<int>() ?? 0) + (acc["byteOffset"]?.GetValue<int>() ?? 0);
            int stride = bv["byteStride"]?.GetValue<int>() ?? compSize;
            var outArr = new int[count];
            for (int i = 0; i < count; i++)
            {
                int src = offset + i * stride;
                outArr[i] = compType switch
                {
                    5121 => bin[src],
                    5123 => BitConverter.ToUInt16(bin, src),
                    _ => (int)BitConverter.ToUInt32(bin, src),
                };
            }
            return outArr;
        }

        private static double[] NodeLocalMatrix(JsonNode n)
        {
            var mArr = n["matrix"]?.AsArray();
            if (mArr != null && mArr.Count == 16)
            {
                return mArr.Select(x => x!.GetValue<double>()).ToArray();
            }
            var t = n["translation"]?.AsArray();
            var r = n["rotation"]?.AsArray();
            var s = n["scale"]?.AsArray();
            double tx = t?[0]?.GetValue<double>() ?? 0, ty = t?[1]?.GetValue<double>() ?? 0, tz = t?[2]?.GetValue<double>() ?? 0;
            double qx = r?[0]?.GetValue<double>() ?? 0, qy = r?[1]?.GetValue<double>() ?? 0, qz = r?[2]?.GetValue<double>() ?? 0, qw = r?[3]?.GetValue<double>() ?? 1;
            double sx = s?[0]?.GetValue<double>() ?? 1, sy = s?[1]?.GetValue<double>() ?? 1, sz = s?[2]?.GetValue<double>() ?? 1;
            double xx = qx * qx, yy = qy * qy, zz = qz * qz;
            double xy = qx * qy, xz = qx * qz, yz = qy * qz;
            double wx = qw * qx, wy = qw * qy, wz = qw * qz;
            return new[]
            {
                (1 - 2 * (yy + zz)) * sx, (2 * (xy + wz)) * sx, (2 * (xz - wy)) * sx, 0,
                (2 * (xy - wz)) * sy, (1 - 2 * (xx + zz)) * sy, (2 * (yz + wx)) * sy, 0,
                (2 * (xz + wy)) * sz, (2 * (yz - wx)) * sz, (1 - 2 * (xx + yy)) * sz, 0,
                tx, ty, tz, 1
            };
        }

        private static double[] MulMat4(double[] a, double[] b)
        {
            var outM = new double[16];
            for (int col = 0; col < 4; col++)
            {
                int c4 = col * 4;
                for (int row = 0; row < 4; row++)
                {
                    outM[c4 + row] = a[row] * b[c4] + a[4 + row] * b[c4 + 1] + a[8 + row] * b[c4 + 2] + a[12 + row] * b[c4 + 3];
                }
            }
            return outM;
        }

        private static double Matrix3Det(double[] m) =>
            m[0] * (m[5] * m[10] - m[9] * m[6]) +
            m[4] * (m[9] * m[2] - m[1] * m[10]) +
            m[8] * (m[1] * m[6] - m[5] * m[2]);
    }
}
