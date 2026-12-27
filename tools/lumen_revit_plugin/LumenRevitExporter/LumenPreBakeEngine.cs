using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading.Tasks;

namespace LumenRevitExporter
{
    public sealed class LumenPreBakeOptions
    {
        public bool IsExterior { get; set; } = true;
        public int MaxTextureDimension { get; set; } = 1024;
        public bool EnableStreamingSplit { get; set; } = true;
        public bool CompressTexturesToEtc2 { get; set; } = true;
    }

    public sealed class LumenPreBakeResult
    {
        public string PackagePath { get; set; } = string.Empty;
        public long PackageSizeBytes { get; set; }
        public long ShellSizeBytes { get; set; }
        public int SourceTriangles { get; set; }
        public int ShellTriangles { get; set; }
        public int HlodSectors { get; set; }
        public int InteriorChunks { get; set; }
        public int LtexCount { get; set; }
        public long ElapsedMs { get; set; }
    }

    /// <summary>
    /// PC-side out-of-core `.lumenpkg` pre-baker for Revit / Unreal / Blender exports.
    /// Produces ready-to-mmap `shell.opt.glb`, spatial `HLOD` sectors, per-floor interior
    /// chunks, hardware `LTEX` ETC2 mipmaps, and `manifest.json` so Lumen Tablet opens
    /// multi-million triangle complexes in ~1-2 seconds with zero mobile CPU/RAM spike.
    /// </summary>
    public static class LumenPreBakeEngine
    {
        private static readonly string[] InteriorKeywords =
        {
            "chair", "sofa", "couch", "table", "desk", "bed", "cabinet", "wardrobe",
            "shelf", "book", "lamp", "light", "fixture", "toilet", "wc", "sink",
            "basin", "bath", "shower", "kitchen", "fridge", "oven", "stove",
            "washer", "tv", "monitor", "rug", "carpet", "pillow", "cushion",
            "plant", "vase", "decor", "furnit", "ifcfurnishing", "ifcsanitary",
            "equipment", "mebel", "stul", "divan", "stol", "shkaf", "krovat",
            "plumbing", "lighting", "appliances", "casework", "_int_", "interior_"
        };

        private static readonly string[] ShellProtectedKeywords =
        {
            "wall", "devor", "facade", "fasad", "roof", "tom", "slab", "plita",
            "storey", "ifcwall", "ifcslab", "ifcroof", "ifcwindow", "ifcdoor", "curtain",
            "curtainwall", "mullion", "transom", "window", "oyna", "deraza", "rom", "okno",
            "fenster", "fenetre", "glaz", "glaze", "glass", "shisha", "pane", "vitraj",
            "stair", "zina", "ramp", "door", "eshik", "dver", "porta", "balcony", "column",
            "beam", "railing", "baluster", "balustrade", "handle", "hardware", "hinge",
            "sash", "frame", "trim", "molding", "casing", "jamb", "skylight", "louver",
            "louvre", "shutter", "storefront", "shopfront", "threshold", "sill", "ground",
            "terrain", "site", "road", "paving", "planting", "окно", "дверь", "витраж", "фасад"
        };

        private sealed class PreparedGlbAsset
        {
            public byte[] GlbBytes = Array.Empty<byte>();
            public List<Dictionary<string, object>> Bindings = new();
        }

        public static LumenPreBakeResult BakeGlbToPackage(
            byte[] rawGlbBytes,
            string outputLumenPkgPath,
            LumenPreBakeOptions? options = null)
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            options ??= new LumenPreBakeOptions();

            var parsed = LumenGeometryOptimizer.ParseGlb(rawGlbBytes);
            int totalSourceTris = parsed.Nodes.Sum(n => n.TriCount);

            // Stage 1: Partition interior furniture vs exterior shell for multi-floor buildings
            var shellNodes = new List<LumenGeometryOptimizer.NodeInstance>(parsed.Nodes.Count);
            var interiorNodes = new List<LumenGeometryOptimizer.NodeInstance>();
            if (options.IsExterior && options.EnableStreamingSplit && parsed.Nodes.Count >= 24)
            {
                foreach (var n in parsed.Nodes)
                {
                    if (IsInteriorPropNode(n)) interiorNodes.Add(n);
                    else shellNodes.Add(n);
                }
                if (interiorNodes.Count < 8 || shellNodes.Count < 6)
                {
                    shellNodes.Clear();
                    shellNodes.AddRange(parsed.Nodes);
                    interiorNodes.Clear();
                }
            }
            else
            {
                shellNodes.AddRange(parsed.Nodes);
            }

            // Group interior props by exact Revit floor tag (`F01_` / `Floor_01_`) when available,
            // falling back to vertical height bands only for untagged models.
            var floorChunksSpec = new List<(int FloorIdx, float MinY, float MaxY, List<LumenGeometryOptimizer.NodeInstance> Nodes)>();
            if (interiorNodes.Count > 0)
            {
                var byFloor = new Dictionary<int, List<LumenGeometryOptimizer.NodeInstance>>();
                int taggedCount = 0;
                foreach (var n in interiorNodes)
                {
                    if (TryParseFloorNumber(n.Name, out int fNum))
                    {
                        taggedCount++;
                        if (!byFloor.TryGetValue(fNum, out var list))
                        {
                            list = new List<LumenGeometryOptimizer.NodeInstance>();
                            byFloor[fNum] = list;
                        }
                        list.Add(n);
                    }
                }
                if (taggedCount < interiorNodes.Count / 2)
                {
                    byFloor.Clear();
                    float gMinY = interiorNodes.Min(n => n.MinY);
                    float gMaxY = interiorNodes.Max(n => n.MaxY);
                    float height = Math.Max(3.2f, gMaxY - gMinY);
                    int floorCount = Math.Clamp((int)(height / 3.2f), 2, 16);
                    float step = height / floorCount;
                    foreach (var n in interiorNodes)
                    {
                        int fIdx = Math.Clamp((int)((n.Cy - gMinY) / step), 0, floorCount - 1) + 1;
                        if (!byFloor.TryGetValue(fIdx, out var list))
                        {
                            list = new List<LumenGeometryOptimizer.NodeInstance>();
                            byFloor[fIdx] = list;
                        }
                        list.Add(n);
                    }
                }
                else
                {
                    // Assign any untagged stragglers to nearest elevation floor band.
                    var existing = byFloor.Select(kv => (Floor: kv.Key, AvgY: kv.Value.Average(x => x.Cy))).ToList();
                    foreach (var n in interiorNodes)
                    {
                        if (TryParseFloorNumber(n.Name, out _)) continue;
                        int nearest = existing.OrderBy(e => Math.Abs(e.AvgY - n.Cy)).First().Floor;
                        byFloor[nearest].Add(n);
                    }
                }
                foreach (var kv in byFloor.OrderBy(k => k.Key))
                {
                    floorChunksSpec.Add((kv.Key, kv.Value.Min(x => x.MinY), kv.Value.Max(x => x.MaxY), kv.Value));
                }
            }

            // Stage 2: Spatial Exterior HLOD splitting when multi-building (>= 72m) or >= 2.2M shell tris
            int shellTrisRaw = shellNodes.Sum(n => n.TriCount);
            float sMinX = shellNodes.Count > 0 ? shellNodes.Min(n => n.MinX) : 0f;
            float sMaxX = shellNodes.Count > 0 ? shellNodes.Max(n => n.MaxX) : 0f;
            float sMinZ = shellNodes.Count > 0 ? shellNodes.Min(n => n.MinZ) : 0f;
            float sMaxZ = shellNodes.Count > 0 ? shellNodes.Max(n => n.MaxZ) : 0f;
            float spanX = Math.Max(0.1f, sMaxX - sMinX);
            float spanZ = Math.Max(0.1f, sMaxZ - sMinZ);
            float spanXZ = Math.Max(spanX, spanZ);

            // Preserve per-floor `Floor_NN` sliced Revit buildings so Exploded View never loses its floor nodes!
            int floorNodeCount = shellNodes.Count(n =>
                System.Text.RegularExpressions.Regex.IsMatch(n.Name ?? string.Empty, @"^Floor_\d+$", System.Text.RegularExpressions.RegexOptions.IgnoreCase));
            bool isSingleFloorSlicedBuilding = floorNodeCount >= 2 && spanXZ < 200f;
            bool enableHlod = options.IsExterior && options.EnableStreamingSplit && !isSingleFloorSlicedBuilding &&
                ((spanXZ >= 72f && (shellTrisRaw >= 220_000 || shellNodes.Count >= 350)) ||
                 (spanXZ >= 24f && shellTrisRaw >= 2_200_000));

            var hlodSectorsRaw = new List<(int SectorId, List<LumenGeometryOptimizer.NodeInstance> Nodes)>();
            var baseGlobalNodes = new List<LumenGeometryOptimizer.NodeInstance>();
            if (enableHlod)
            {
                int cols = (spanX > 110f || (spanX > 65f && shellTrisRaw >= 2_500_000)) ? 3 : (spanX >= 28f ? 2 : 1);
                int rows = (spanZ > 110f || (spanZ > 65f && shellTrisRaw >= 2_500_000)) ? 3 : (spanZ >= 28f ? 2 : 1);
                if (cols * rows >= 2)
                {
                    float cellW = spanX / cols;
                    float cellH = spanZ / rows;
                    var cells = Enumerable.Range(0, cols * rows).Select(_ => new List<LumenGeometryOptimizer.NodeInstance>()).ToArray();
                    foreach (var n in shellNodes)
                    {
                        if (n.SpanX > spanX * 0.85f && n.SpanZ > spanZ * 0.85f)
                        {
                            baseGlobalNodes.Add(n);
                        }
                        else
                        {
                            int col = Math.Clamp((int)((n.Cx - sMinX) / cellW), 0, cols - 1);
                            int row = Math.Clamp((int)((n.Cz - sMinZ) / cellH), 0, rows - 1);
                            cells[row * cols + col].Add(n);
                        }
                    }

                    int nextId = 0;
                    foreach (var bucket in cells)
                    {
                        if (bucket.Count == 0) continue;
                        int bTris = bucket.Sum(x => x.TriCount);
                        if ((bTris >= 20_000 || bucket.Count >= 45) && nextId < 9)
                        {
                            hlodSectorsRaw.Add((nextId++, bucket));
                        }
                        else
                        {
                            baseGlobalNodes.AddRange(bucket);
                        }
                    }
                    if (hlodSectorsRaw.Count < 2)
                    {
                        hlodSectorsRaw.Clear();
                        baseGlobalNodes.Clear();
                        enableHlod = false;
                    }
                }
                else
                {
                    enableHlod = false;
                }
            }

            // Stage 3: Optimize Shell (+ embedded HLOD LOD1 proxies), HLOD LOD0 chunks, and Floor chunks in parallel
            var ltexCache = new ConcurrentDictionary<string, byte[]>(StringComparer.Ordinal);
            byte[] shellOptBytes;
            int outShellTris = 0;

            if (enableHlod)
            {
                var partGlbs = new ConcurrentBag<(int Order, byte[] Bytes)>();
                if (baseGlobalNodes.Count > 0)
                {
                    var st = new LumenGeometryOptimizer.OptimizeStats();
                    byte[] baseBytes = LumenGeometryOptimizer.OptimizeChunk(
                        parsed, baseGlobalNodes, maxStaticBuckets: 18, enableHybridInstancing: true,
                        preserveFloorGroups: true, outStats: st);
                    if (baseBytes.Length > 0) { partGlbs.Add((-1, baseBytes)); outShellTris += st.OutputTris; }
                }

                Parallel.ForEach(hlodSectorsRaw, sec =>
                {
                    var st = new LumenGeometryOptimizer.OptimizeStats();
                    byte[] proxyBytes = LumenGeometryOptimizer.OptimizeChunk(
                        parsed,
                        sec.Nodes,
                        maxStaticBuckets: 6,
                        enableHybridInstancing: false,
                        overrideQemRatio: 0.40f,
                        overrideMaxError: 0.008f,
                        nodeNamePrefix: $"HLOD_Proxy_{sec.SectorId}",
                        outStats: st);
                    if (proxyBytes.Length > 0)
                    {
                        partGlbs.Add((sec.SectorId, proxyBytes));
                        System.Threading.Interlocked.Add(ref outShellTris, st.OutputTris);
                    }
                });

                shellOptBytes = CombineGlbsSimple(partGlbs.OrderBy(p => p.Order).Select(p => p.Bytes).ToList());
            }
            else
            {
                var st = new LumenGeometryOptimizer.OptimizeStats();
                shellOptBytes = LumenGeometryOptimizer.OptimizeChunk(
                    parsed, shellNodes, maxStaticBuckets: 28, enableHybridInstancing: true,
                    preserveFloorGroups: true, outStats: st);
                outShellTris = st.OutputTris;
            }

            var shellPrepared = PrepareEtc2InGlb(shellOptBytes, options, ltexCache);

            var hlodManifest = new List<Dictionary<string, object>>(hlodSectorsRaw.Count);
            var hlodChunkFiles = new ConcurrentBag<(string RelPath, byte[] Bytes)>();
            Parallel.ForEach(hlodSectorsRaw, sec =>
            {
                byte[] lod0 = LumenGeometryOptimizer.OptimizeChunk(parsed, sec.Nodes, maxStaticBuckets: 24, enableHybridInstancing: true);
                if (lod0.Length == 0) return;
                var prep = PrepareEtc2InGlb(lod0, options, ltexCache);
                string rel = $"chunks/hlod_{sec.SectorId}_lod0.opt.glb";
                hlodChunkFiles.Add((rel, prep.GlbBytes));

                float mnX = sec.Nodes.Min(x => x.MinX), mnY = sec.Nodes.Min(x => x.MinY), mnZ = sec.Nodes.Min(x => x.MinZ);
                float mxX = sec.Nodes.Max(x => x.MaxX), mxY = sec.Nodes.Max(x => x.MaxY), mxZ = sec.Nodes.Max(x => x.MaxZ);
                float hx = Math.Max(0.5f, (mxX - mnX) * 0.5f);
                float hy = Math.Max(0.5f, (mxY - mnY) * 0.5f);
                float hz = Math.Max(0.5f, (mxZ - mnZ) * 0.5f);
                float radius = MathF.Sqrt(hx * hx + hy * hy + hz * hz);
                float swDist = Math.Max(50f, Math.Max(radius * 4.5f, spanXZ * 1.9f));

                lock (hlodManifest)
                {
                    hlodManifest.Add(new Dictionary<string, object>
                    {
                        ["s"] = sec.SectorId,
                        ["cx"] = (mnX + mxX) * 0.5f,
                        ["cy"] = (mnY + mxY) * 0.5f,
                        ["cz"] = (mnZ + mxZ) * 0.5f,
                        ["hx"] = hx,
                        ["hy"] = hy,
                        ["hz"] = hz,
                        ["sw"] = swDist,
                        ["file"] = $"hlod_{sec.SectorId}_lod0.opt.glb",
                        ["tex"] = prep.Bindings,
                    });
                }
            });

            var floorManifest = new List<Dictionary<string, object>>(floorChunksSpec.Count);
            var floorChunkFiles = new ConcurrentBag<(string RelPath, byte[] Bytes)>();
            Parallel.ForEach(floorChunksSpec, fc =>
            {
                byte[] fBytes = LumenGeometryOptimizer.OptimizeChunk(parsed, fc.Nodes, maxStaticBuckets: 24, enableHybridInstancing: true);
                if (fBytes.Length == 0) return;
                var prep = PrepareEtc2InGlb(fBytes, options, ltexCache);
                string fileName = $"floor_{fc.FloorIdx}_interior.opt.glb";
                floorChunkFiles.Add(($"chunks/{fileName}", prep.GlbBytes));

                float mnX = fc.Nodes.Min(x => x.MinX), mnZ = fc.Nodes.Min(x => x.MinZ);
                float mxX = fc.Nodes.Max(x => x.MaxX), mxZ = fc.Nodes.Max(x => x.MaxZ);
                lock (floorManifest)
                {
                    floorManifest.Add(new Dictionary<string, object>
                    {
                        ["f"] = fc.FloorIdx,
                        ["minY"] = fc.MinY,
                        ["maxY"] = fc.MaxY,
                        ["cx"] = (mnX + mxX) * 0.5f,
                        ["cy"] = (fc.MinY + fc.MaxY) * 0.5f,
                        ["cz"] = (mnZ + mxZ) * 0.5f,
                        ["hx"] = Math.Max(0.5f, (mxX - mnX) * 0.5f),
                        ["hy"] = Math.Max(0.5f, (fc.MaxY - fc.MinY) * 0.5f),
                        ["hz"] = Math.Max(0.5f, (mxZ - mnZ) * 0.5f),
                        ["file"] = fileName,
                        ["tex"] = prep.Bindings,
                    });
                }
            });

            hlodManifest.Sort((a, b) => ((int)a["s"]).CompareTo((int)b["s"]));
            floorManifest.Sort((a, b) => ((int)a["f"]).CompareTo((int)b["f"]));

            var manifest = new Dictionary<string, object>
            {
                ["format"] = "lumenpkg",
                ["version"] = 1,
                ["isExterior"] = options.IsExterior,
                ["preOptimized"] = true,
                ["shell"] = "shell.opt.glb",
                ["shellTex"] = shellPrepared.Bindings,
                ["hlodSectors"] = hlodManifest,
                ["interiorChunks"] = floorManifest,
                ["stats"] = new Dictionary<string, object>
                {
                    ["srcTris"] = totalSourceTris,
                    ["outShellTris"] = outShellTris,
                    ["hlodSectors"] = hlodManifest.Count,
                    ["interiorChunks"] = floorManifest.Count,
                    ["ltexCount"] = ltexCache.Count,
                },
            };
            if (parsed.Root["extras"]?["lumenLevels"] is JsonNode levelsNode)
            {
                manifest["levels"] = JsonSerializer.Deserialize<object>(levelsNode.ToJsonString())!;
            }
            if (parsed.Root["extras"]?["lumenLights"] is JsonNode lightsNode)
            {
                manifest["lights"] = JsonSerializer.Deserialize<object>(lightsNode.ToJsonString())!;
            }

            string? dir = Path.GetDirectoryName(outputLumenPkgPath);
            if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);
            string tmpPath = outputLumenPkgPath + ".tmp";
            if (File.Exists(tmpPath)) File.Delete(tmpPath);

            using (var fs = File.Create(tmpPath))
            using (var zip = new ZipArchive(fs, ZipArchiveMode.Create, leaveOpen: false))
            {
                WriteZipEntry(zip, "manifest.json", JsonSerializer.SerializeToUtf8Bytes(manifest));
                WriteZipEntry(zip, "shell.opt.glb", shellPrepared.GlbBytes);
                foreach (var c in hlodChunkFiles) WriteZipEntry(zip, c.RelPath, c.Bytes);
                foreach (var f in floorChunkFiles) WriteZipEntry(zip, f.RelPath, f.Bytes);
                foreach (var kv in ltexCache) WriteZipEntry(zip, $"tex/{kv.Key}", kv.Value);
            }

            if (File.Exists(outputLumenPkgPath)) File.Delete(outputLumenPkgPath);
            File.Move(tmpPath, outputLumenPkgPath);

            sw.Stop();
            return new LumenPreBakeResult
            {
                PackagePath = outputLumenPkgPath,
                PackageSizeBytes = new FileInfo(outputLumenPkgPath).Length,
                ShellSizeBytes = shellPrepared.GlbBytes.Length,
                SourceTriangles = totalSourceTris,
                ShellTriangles = outShellTris,
                HlodSectors = hlodManifest.Count,
                InteriorChunks = floorManifest.Count,
                LtexCount = ltexCache.Count,
                ElapsedMs = sw.ElapsedMilliseconds,
            };
        }

        private static void WriteZipEntry(ZipArchive zip, string path, byte[] data)
        {
            var entry = zip.CreateEntry(path, CompressionLevel.NoCompression);
            using var stream = entry.Open();
            stream.Write(data, 0, data.Length);
        }

        private static PreparedGlbAsset PrepareEtc2InGlb(
            byte[] glbBytes,
            LumenPreBakeOptions options,
            ConcurrentDictionary<string, byte[]> ltexCache)
        {
            if (!options.CompressTexturesToEtc2 || glbBytes.Length < 28)
            {
                return new PreparedGlbAsset { GlbBytes = glbBytes };
            }

            var parsed = LumenGeometryOptimizer.ParseGlb(glbBytes);
            var root = parsed.Root;
            var images = root["images"]?.AsArray();
            var textures = root["textures"]?.AsArray();
            var materials = root["materials"]?.AsArray();
            var bufferViews = root["bufferViews"]?.AsArray();
            if (images == null || textures == null || materials == null || bufferViews == null)
            {
                return new PreparedGlbAsset { GlbBytes = glbBytes };
            }

            var normalImages = new HashSet<int>();
            var srgbImages = new HashSet<int>();
            var alphaImages = new HashSet<int>();
            var compressible = new HashSet<int>();
            var slotUses = new List<(int MatIdx, string MatName, string Slot, int ImgIdx)>();

            int ResolveImg(JsonNode? refObj)
            {
                int tIdx = refObj?["index"]?.GetValue<int>() ?? -1;
                if (tIdx < 0 || tIdx >= textures.Count) return -1;
                return textures[tIdx]?["source"]?.GetValue<int>() ?? -1;
            }

            for (int m = 0; m < materials.Count; m++)
            {
                var mat = materials[m]!;
                string mName = mat["name"]?.GetValue<string>() ?? "";
                string alphaMode = mat["alphaMode"]?.GetValue<string>() ?? "OPAQUE";
                bool preserveAlpha = alphaMode is "BLEND" or "MASK";
                var pbr = mat["pbrMetallicRoughness"];

                int ni = ResolveImg(mat["normalTexture"]);
                if (ni >= 0) normalImages.Add(ni);

                int bc = ResolveImg(pbr?["baseColorTexture"]);
                if (bc >= 0)
                {
                    srgbImages.Add(bc);
                    if (preserveAlpha) alphaImages.Add(bc);
                    compressible.Add(bc);
                    slotUses.Add((m, mName, "baseColorMap", bc));
                }

                int mr = ResolveImg(pbr?["metallicRoughnessTexture"]);
                if (mr >= 0)
                {
                    compressible.Add(mr);
                    slotUses.Add((m, mName, "metallicRoughnessMap", mr));
                }

                int ao = ResolveImg(mat["occlusionTexture"]);
                if (ao >= 0)
                {
                    compressible.Add(ao);
                    slotUses.Add((m, mName, "occlusionMap", ao));
                }

                int em = ResolveImg(mat["emissiveTexture"]);
                if (em >= 0)
                {
                    srgbImages.Add(em);
                    compressible.Add(em);
                    slotUses.Add((m, mName, "emissiveMap", em));
                }
            }

            compressible.ExceptWith(normalImages);
            if (compressible.Count == 0) return new PreparedGlbAsset { GlbBytes = glbBytes };

            var imgToLtex = new Dictionary<int, string>();
            var microThumbs = new Dictionary<int, byte[]>();
            foreach (int imgIdx in compressible)
            {
                if (imgIdx < 0 || imgIdx >= images.Count) continue;
                int bvIdx = images[imgIdx]?["bufferView"]?.GetValue<int>() ?? -1;
                if (bvIdx < 0 || bvIdx >= bufferViews.Count) continue;
                int off = bufferViews[bvIdx]?["byteOffset"]?.GetValue<int>() ?? 0;
                int len = bufferViews[bvIdx]?["byteLength"]?.GetValue<int>() ?? 0;
                if (len <= 0 || off + len > parsed.Bin.Length) continue;

                byte[] raw = new byte[len];
                Buffer.BlockCopy(parsed.Bin, off, raw, 0, len);
                bool isSrgb = srgbImages.Contains(imgIdx);
                bool pAlpha = alphaImages.Contains(imgIdx);

                string fileName = LumenLtexEncoder.ComputeLtexFileName(raw, isSrgb, pAlpha, options.MaxTextureDimension);
                byte[]? thumb = null;
                if (!ltexCache.ContainsKey(fileName))
                {
                    byte[] ltex = LumenLtexEncoder.EncodeEncodedImageToLtex(
                        raw, isSrgb, pAlpha, options.MaxTextureDimension, out thumb, out _, out _);
                    if (ltex.Length == 0) continue;
                    ltexCache.TryAdd(fileName, ltex);
                }
                else
                {
                    LumenLtexEncoder.EncodeEncodedImageToLtex(raw, isSrgb, pAlpha, 16, out thumb, out _, out _);
                }

                if (thumb != null) microThumbs[imgIdx] = thumb;
                imgToLtex[imgIdx] = fileName;
            }

            if (imgToLtex.Count == 0) return new PreparedGlbAsset { GlbBytes = glbBytes };

            // Repack GLB swapping full PNGs for 16x16 micro-thumbnails
            byte[] repacked = ReplaceImagesInGlb(parsed, microThumbs);
            var bindings = new List<Dictionary<string, object>>();
            foreach (var u in slotUses)
            {
                if (!imgToLtex.TryGetValue(u.ImgIdx, out string? fName)) continue;
                bindings.Add(new Dictionary<string, object>
                {
                    ["m"] = u.MatIdx,
                    ["n"] = u.MatName,
                    ["s"] = u.Slot,
                    ["f"] = fName,
                });
            }
            return new PreparedGlbAsset { GlbBytes = repacked, Bindings = bindings };
        }

        private static byte[] ReplaceImagesInGlb(LumenGeometryOptimizer.ParsedGlb parsed, Dictionary<int, byte[]> microThumbs)
        {
            var root = parsed.Root.DeepClone();
            var bvs = root["bufferViews"]!.AsArray();
            var images = root["images"]!.AsArray();
            var newBin = new MemoryStream(parsed.Bin.Length / 2);

            byte[] CopySlice(int bvIdx)
            {
                int off = bvs[bvIdx]?["byteOffset"]?.GetValue<int>() ?? 0;
                int len = bvs[bvIdx]?["byteLength"]?.GetValue<int>() ?? 0;
                byte[] res = new byte[len];
                if (len > 0 && off + len <= parsed.Bin.Length) Buffer.BlockCopy(parsed.Bin, off, res, 0, len);
                return res;
            }

            int AppendBin(byte[] bytes)
            {
                int pad = (4 - ((int)newBin.Length & 3)) & 3;
                for (int i = 0; i < pad; i++) newBin.WriteByte(0);
                int off = (int)newBin.Length;
                newBin.Write(bytes, 0, bytes.Length);
                return off;
            }

            var imgBvMap = new Dictionary<int, int>();
            for (int i = 0; i < images.Count; i++)
            {
                int bvIdx = images[i]?["bufferView"]?.GetValue<int>() ?? -1;
                if (bvIdx >= 0) imgBvMap[bvIdx] = i;
            }

            for (int bv = 0; bv < bvs.Count; bv++)
            {
                if (imgBvMap.TryGetValue(bv, out int imgIdx) && microThumbs.TryGetValue(imgIdx, out byte[]? micro))
                {
                    int newOff = AppendBin(micro);
                    bvs[bv]!["byteOffset"] = newOff;
                    bvs[bv]!["byteLength"] = micro.Length;
                    images[imgIdx]!["mimeType"] = "image/png";
                }
                else
                {
                    byte[] raw = CopySlice(bv);
                    int newOff = AppendBin(raw);
                    bvs[bv]!["byteOffset"] = newOff;
                    bvs[bv]!["byteLength"] = raw.Length;
                }
            }

            int endPad = (4 - ((int)newBin.Length & 3)) & 3;
            for (int i = 0; i < endPad; i++) newBin.WriteByte(0);
            byte[] finalBin = newBin.ToArray();
            root["buffers"]![0]!["byteLength"] = finalBin.Length;

            byte[] rawJson = Encoding.UTF8.GetBytes(root.ToJsonString(new JsonSerializerOptions
            {
                Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
            }));
            int paddedJsonLen = (rawJson.Length + 3) & ~3;
            int totalLength = 12 + 8 + paddedJsonLen + 8 + finalBin.Length;
            using var outMs = new MemoryStream(totalLength);
            using var bw = new BinaryWriter(outMs);
            bw.Write(0x46546C67u);
            bw.Write(2u);
            bw.Write((uint)totalLength);
            bw.Write((uint)paddedJsonLen);
            bw.Write(0x4E4F534Au);
            bw.Write(rawJson);
            for (int i = rawJson.Length; i < paddedJsonLen; i++) bw.Write((byte)0x20);
            bw.Write((uint)finalBin.Length);
            bw.Write(0x004E4942u);
            bw.Write(finalBin);
            bw.Flush();
            return outMs.ToArray();
        }

        private static byte[] CombineGlbsSimple(List<byte[]> parts)
        {
            if (parts.Count == 0) return Array.Empty<byte>();
            if (parts.Count == 1) return parts[0];

            var outGlb = new GlbWriter();
            foreach (byte[] part in parts)
            {
                var p = LumenGeometryOptimizer.ParseGlb(part);
                if (outGlb.RootExtras == null && p.Root["extras"]?["lumenLevels"] is JsonNode levelsNode)
                {
                    outGlb.RootExtras = new Dictionary<string, object>
                    {
                        ["lumenLevels"] = JsonSerializer.Deserialize<object>(levelsNode.ToJsonString())!,
                    };
                }
                var materials = p.Root["materials"]?.AsArray();
                var textures = p.Root["textures"]?.AsArray();
                var images = p.Root["images"]?.AsArray();
                var meshes = p.Root["meshes"]?.AsArray();
                var bufferViews = p.Root["bufferViews"]?.AsArray();
                if (meshes == null) continue;

                var matMap = new Dictionary<int, int>();
                var texMap = new Dictionary<int, int>();
                int CopyMat(int mIdx)
                {
                    if (matMap.TryGetValue(mIdx, out int existing)) return existing;
                    if (mIdx < 0 || materials == null || mIdx >= materials.Count)
                    {
                        int d = outGlb.AddMaterial(new GlbWriter.MaterialSpec());
                        matMap[mIdx] = d;
                        return d;
                    }
                    var m = materials[mIdx]!;
                    var pbr = m["pbrMetallicRoughness"];
                    int? CopyTex(JsonNode? refObj)
                    {
                        int ti = refObj?["index"]?.GetValue<int>() ?? -1;
                        if (ti < 0 || textures == null || images == null || bufferViews == null) return null;
                        if (texMap.TryGetValue(ti, out int outT)) return outT;
                        int ii = textures[ti]?["source"]?.GetValue<int>() ?? -1;
                        int bv = ii >= 0 ? (images[ii]?["bufferView"]?.GetValue<int>() ?? -1) : -1;
                        if (bv < 0) return null;
                        int off = bufferViews[bv]?["byteOffset"]?.GetValue<int>() ?? 0;
                        int len = bufferViews[bv]?["byteLength"]?.GetValue<int>() ?? 0;
                        if (len <= 0 || off + len > p.Bin.Length) return null;
                        byte[] raw = new byte[len];
                        Buffer.BlockCopy(p.Bin, off, raw, 0, len);
                        int resT = outGlb.AddTexture(raw, images[ii]?["mimeType"]?.GetValue<string>() ?? "image/png", $"t_{ti}");
                        texMap[ti] = resT;
                        return resT;
                    }

                    float[] bc = { 0.85f, 0.85f, 0.85f, 1.0f };
                    var bca = pbr?["baseColorFactor"]?.AsArray();
                    if (bca != null && bca.Count >= 4)
                    {
                        for (int k = 0; k < 4; k++) bc[k] = bca[k]!.GetValue<float>();
                    }
                    float[]? em = null;
                    var efa = m["emissiveFactor"]?.AsArray();
                    if (efa != null && efa.Count >= 3)
                    {
                        float er = efa[0]?.GetValue<float>() ?? 0f;
                        float eg = efa[1]?.GetValue<float>() ?? 0f;
                        float eb = efa[2]?.GetValue<float>() ?? 0f;
                        if (er > 0.001f || eg > 0.001f || eb > 0.001f) em = new[] { er, eg, eb };
                    }
                    int created = outGlb.AddMaterial(new GlbWriter.MaterialSpec
                    {
                        Name = m["name"]?.GetValue<string>() ?? $"Mat_{mIdx}",
                        BaseColorFactor = bc,
                        MetallicFactor = pbr?["metallicFactor"]?.GetValue<float>() ?? 0f,
                        RoughnessFactor = pbr?["roughnessFactor"]?.GetValue<float>() ?? 0.75f,
                        BaseColorTextureIndex = CopyTex(pbr?["baseColorTexture"]),
                        OcclusionRoughnessMetallicTextureIndex = CopyTex(pbr?["metallicRoughnessTexture"]),
                        NormalTextureIndex = CopyTex(m["normalTexture"]),
                        EmissiveFactor = em,
                        AlphaMode = m["alphaMode"]?.GetValue<string>() ?? "OPAQUE",
                        DoubleSided = m["doubleSided"]?.GetValue<bool>() ?? false,
                    });
                    matMap[mIdx] = created;
                    return created;
                }

                var meshRemap = new Dictionary<int, int>();
                foreach (var n in p.Nodes)
                {
                    if (!meshRemap.TryGetValue(n.MeshIndex, out int newMeshIdx))
                    {
                        var meshObj = meshes[n.MeshIndex]!;
                        var prims = meshObj["primitives"]?.AsArray();
                        var outPrims = new List<GlbWriter.PrimitiveData>();
                        if (prims != null)
                        {
                            foreach (var pr in prims)
                            {
                                if (pr == null) continue;
                                var accs = p.Root["accessors"]!.AsArray();
                                var bvs = p.Root["bufferViews"]!.AsArray();
                                int posIdx = pr["attributes"]?["POSITION"]?.GetValue<int>() ?? -1;
                                if (posIdx < 0) continue;
                                var posAcc = accs[posIdx]!;
                                var normIdx = pr["attributes"]?["NORMAL"]?.GetValue<int>() ?? -1;
                                var uvIdx = pr["attributes"]?["TEXCOORD_0"]?.GetValue<int>() ?? -1;
                                var idxIdx = pr["indices"]?.GetValue<int>() ?? -1;

                                float[] posF = ReadFloats(p.Bin, accs, bvs, posIdx, 3);
                                float[] normF = normIdx >= 0 ? ReadFloats(p.Bin, accs, bvs, normIdx, 3) : Array.Empty<float>();
                                float[] uvF = uvIdx >= 0 ? ReadFloats(p.Bin, accs, bvs, uvIdx, 2) : Array.Empty<float>();
                                int[] indI = idxIdx >= 0 ? ReadInts(p.Bin, accs, bvs, idxIdx) : Enumerable.Range(0, posF.Length / 3).ToArray();
                                outPrims.Add(new GlbWriter.PrimitiveData
                                {
                                    MaterialIndex = CopyMat(pr["material"]?.GetValue<int>() ?? -1),
                                    Positions = posF,
                                    Normals = normF,
                                    Uvs = uvF,
                                    Indices = indI,
                                });
                            }
                        }
                        newMeshIdx = outGlb.AddMesh(meshObj["name"]?.GetValue<string>() ?? "m", outPrims);
                        meshRemap[n.MeshIndex] = newMeshIdx;
                    }
                    outGlb.AddNode(n.Name, newMeshIdx, n.WorldMatrix);
                }
            }

            using var ms = new MemoryStream(1024 * 1024);
            outGlb.WriteToStream(ms);
            return ms.ToArray();
        }

        private static float[] ReadFloats(byte[] bin, JsonArray accs, JsonArray bvs, int idx, int comps)
        {
            var acc = accs[idx]!;
            var bv = bvs[acc["bufferView"]!.GetValue<int>()]!;
            int count = acc["count"]!.GetValue<int>();
            int off = (bv["byteOffset"]?.GetValue<int>() ?? 0) + (acc["byteOffset"]?.GetValue<int>() ?? 0);
            int stride = bv["byteStride"]?.GetValue<int>() ?? (comps * 4);
            var outF = new float[count * comps];
            for (int i = 0; i < count; i++)
            {
                for (int c = 0; c < comps; c++) outF[i * comps + c] = BitConverter.ToSingle(bin, off + i * stride + c * 4);
            }
            return outF;
        }

        private static int[] ReadInts(byte[] bin, JsonArray accs, JsonArray bvs, int idx)
        {
            var acc = accs[idx]!;
            var bv = bvs[acc["bufferView"]!.GetValue<int>()]!;
            int count = acc["count"]!.GetValue<int>();
            int ct = acc["componentType"]!.GetValue<int>();
            int csz = ct == 5121 ? 1 : (ct == 5123 ? 2 : 4);
            int off = (bv["byteOffset"]?.GetValue<int>() ?? 0) + (acc["byteOffset"]?.GetValue<int>() ?? 0);
            int stride = bv["byteStride"]?.GetValue<int>() ?? csz;
            var outI = new int[count];
            for (int i = 0; i < count; i++)
            {
                int src = off + i * stride;
                outI[i] = ct == 5121 ? bin[src] : (ct == 5123 ? BitConverter.ToUInt16(bin, src) : (int)BitConverter.ToUInt32(bin, src));
            }
            return outI;
        }

        private static bool TryParseFloorNumber(string nodeName, out int floorNumber)
        {
            floorNumber = 0;
            if (string.IsNullOrWhiteSpace(nodeName)) return false;
            var m1 = System.Text.RegularExpressions.Regex.Match(nodeName, @"(?i)^floor_(\d{1,3})\b");
            if (m1.Success && int.TryParse(m1.Groups[1].Value, out floorNumber) && floorNumber > 0) return true;
            var m2 = System.Text.RegularExpressions.Regex.Match(nodeName, @"(?i)^f(\d{1,3})_");
            if (m2.Success && int.TryParse(m2.Groups[1].Value, out floorNumber) && floorNumber > 0) return true;
            return false;
        }

        private static bool IsInteriorPropNode(LumenGeometryOptimizer.NodeInstance n)
        {
            string lower = n.Name.ToLowerInvariant();
            // Always protect architectural shell, doors, windows, glazing, mullions, and railings
            // BEFORE checking `_int_` / `interior_` (so e.g. `Door_Interior_Single` never disappears).
            foreach (string kw in ShellProtectedKeywords)
            {
                if (lower.Contains(kw)) return false;
            }
            if (lower.Contains("_int_") || lower.Contains("interior_")) return true;
            foreach (string kw in InteriorKeywords)
            {
                if (lower.Contains(kw)) return true;
            }
            return false;
        }
    }
}
