using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.RegularExpressions;
using Autodesk.Revit.DB;

namespace LumenRevitExporter
{
    internal sealed class LumenExportOptions
    {
        public int MaxTextureSize { get; set; } = 1024;
        public bool IncludeLinkedModels { get; set; } = true;
        public bool BatchStaticGeometryByFloor { get; set; } = true;
        public bool FlipVCoordinate { get; set; } = true;
        public bool IncludeSiteTopography { get; set; } = true;
        public bool ExportLumenPackage { get; set; } = true;
        public bool SliceFloorsByLevel { get; set; } = true;
    }

    internal sealed class LumenLevelInfo
    {
        public int FloorNumber { get; set; }
        public string Tag { get; set; } = "Floor_01";
        public string Name { get; set; } = "Level 1";
        public double ElevationMeters { get; set; }
    }

    internal sealed class LumenExportStats
    {
        public int ElementsExported { get; set; }
        public int DoorsWindowsExported { get; set; }
        public int TrianglesExported { get; set; }
        public int MeshCount { get; set; }
        public int InstancedNodesCount { get; set; }
        public int UniqueSymbolsInstanced { get; set; }
        public int MaterialsCount { get; set; }
        public int TexturesCount { get; set; }
        public int InteriorNodesCount { get; set; }
        public int FloorsDetected { get; set; }
    }

    /// <summary>
    /// Revit CustomExporter IExportContext implementation producing glTF 2.0 (.glb)
    /// scaled to meters (Y-up), with GPU FamilySymbol instancing, per-floor static batching,
    /// and Lumen Interior Streaming node naming conventions.
    /// </summary>
    internal sealed class LumenGlbExportContext : IExportContext
    {
        private const float FeetToMeters = 0.3048f;

        private readonly Document _rootDoc;
        private readonly LumenExportOptions _options;
        private readonly GlbWriter _glb = new();
        private readonly RevitAppearanceMaterialExtractor _materials;

        private readonly Stack<Document> _docStack = new();
        private readonly Stack<Transform> _transformStack = new();
        private readonly Stack<ElementContext> _elementStack = new();

        private readonly Dictionary<Document, List<(int FloorNumber, double Elevation, string RawName, string CleanName)>> _levelsCache = new();
        private readonly List<LumenLevelInfo> _exportedLevels = new();

        // Static non-instanced mesh batches grouped by (NodeName -> MaterialIndex -> PrimitiveAccumulator)
        private readonly Dictionary<string, Dictionary<int, PrimitiveAccumulator>> _staticBatches = new(StringComparer.Ordinal);

        // Inside InstanceNode: accumulate local symbol primitives to enable true glTF mesh instancing.
        private readonly Stack<InstanceCapture> _instanceStack = new();
        private readonly Dictionary<string, int> _instancedSymbolMeshCache = new(StringComparer.Ordinal);

        private int _currentMaterialIndex = -1;
        private int _defaultMaterialIndex = -1;

        public LumenExportStats Stats { get; } = new();
        public GlbWriter Glb => _glb;
        public IReadOnlyList<LumenLevelInfo> ExportedLevels => _exportedLevels;

        private sealed class ElementContext
        {
            public long ElementId;
            public string FloorTag = "Floor_00";
            public bool IsInterior;
            public string CategoryTag = "Model";
            public bool ShouldSkip;
        }

        private sealed class InstanceCapture
        {
            public long SymbolId;
            public string SymbolUniqueKey = string.Empty;
            public Transform InstanceTransform = Transform.Identity;
            public string NodeName = string.Empty;
            public bool IsInterior;
            public bool HasReflection;
            public readonly Dictionary<int, PrimitiveAccumulator> Primitives = new();
        }

        private sealed class PrimitiveAccumulator
        {
            public readonly List<float> Positions = new();
            public readonly List<float> Normals = new();
            public readonly List<float> Uvs = new();
            public readonly List<int> Indices = new();
        }

        public LumenGlbExportContext(Document rootDoc, LumenExportOptions? options = null)
        {
            _rootDoc = rootDoc;
            _options = options ?? new LumenExportOptions();
            _materials = new RevitAppearanceMaterialExtractor(_glb, rootDoc, _options.MaxTextureSize);
        }

        public bool Start()
        {
            _docStack.Clear();
            _transformStack.Clear();
            _elementStack.Clear();
            _instanceStack.Clear();

            _docStack.Push(_rootDoc);
            _transformStack.Push(Transform.Identity);

            _defaultMaterialIndex = _glb.AddMaterial(new GlbWriter.MaterialSpec
            {
                Name = "Lumen_Default_Clay",
                BaseColorFactor = new[] { 0.78f, 0.78f, 0.76f, 1.0f },
                RoughnessFactor = 0.82f,
                MetallicFactor = 0.0f,
            });
            _currentMaterialIndex = _defaultMaterialIndex;

            var rootLevels = GetOrBuildLevels(_rootDoc);
            _exportedLevels.Clear();
            foreach (var lv in rootLevels)
            {
                _exportedLevels.Add(new LumenLevelInfo
                {
                    FloorNumber = lv.FloorNumber,
                    Tag = $"Floor_{lv.FloorNumber:D2}",
                    Name = lv.RawName,
                    ElevationMeters = Math.Round(lv.Elevation * FeetToMeters, 4),
                });
            }
            Stats.FloorsDetected = _exportedLevels.Count;
            return true;
        }

        public void Finish()
        {
            SliceStaticBatchesByLevel();

            // Flush batched static floor/shell/interior geometry sorted bottom-to-top by floor name.
            // Keep one multi-primitive node per floor (`Floor_01`, `Floor_02`, ...) so Lumen's
            // BuildingExplorer cleanly discovers exact Revit levels for Exploded View.
            foreach (var (nodeName, matMap) in _staticBatches.OrderBy(kv => kv.Key, StringComparer.Ordinal))
            {
                var primitives = new List<GlbWriter.PrimitiveData>(matMap.Count);
                foreach (var (matIdx, acc) in matMap)
                {
                    if (acc.Indices.Count == 0)
                    {
                        continue;
                    }
                    primitives.Add(new GlbWriter.PrimitiveData
                    {
                        MaterialIndex = matIdx,
                        Positions = acc.Positions.ToArray(),
                        Normals = acc.Normals.ToArray(),
                        Uvs = acc.Uvs.ToArray(),
                        Indices = acc.Indices.ToArray(),
                    });
                }

                if (primitives.Count > 0)
                {
                    int meshIdx = _glb.AddMesh(nodeName, primitives);
                    _glb.AddNode(nodeName, meshIdx, columnMajorMatrix: null);
                    Stats.MeshCount++;
                }
            }

            if (_exportedLevels.Count > 0)
            {
                _glb.RootExtras = new Dictionary<string, object>
                {
                    ["lumenLevels"] = _exportedLevels.Select(lv => new Dictionary<string, object>
                    {
                        ["index"] = lv.FloorNumber,
                        ["tag"] = lv.Tag,
                        ["name"] = lv.Name,
                        ["elevation"] = lv.ElevationMeters,
                    }).ToList(),
                };
            }

            Stats.UniqueSymbolsInstanced = _instancedSymbolMeshCache.Count;
            Stats.MaterialsCount = _materials.ExtractedMaterialsCount + 1;
            Stats.TexturesCount = _materials.ExtractedTexturesCount;
        }

        private const double SlabAllowanceMeters = 0.30;
        private static readonly Regex PlainFloorNode = new(@"^Floor_\d+$", RegexOptions.Compiled);

        /// <summary>
        /// Revit assigns a whole element (curtain wall, facade, column grid, stair core) to ONE level, so a
        /// multi-storey facade would stay a single mesh and Exploded View could not separate it. Re-cuts every
        /// static architecture batch by the real level elevations (slab top - 0.30 m so each floor keeps its own
        /// slab) and regroups the clipped pieces under the matching `Floor_NN` node.
        /// </summary>
        private void SliceStaticBatchesByLevel()
        {
            if (!_options.SliceFloorsByLevel || _exportedLevels.Count < 2) return;

            var cuts = new double[_exportedLevels.Count - 1];
            for (int i = 1; i < _exportedLevels.Count; i++)
            {
                cuts[i - 1] = _exportedLevels[i].ElevationMeters - SlabAllowanceMeters;
                if (i > 1 && cuts[i - 1] <= cuts[i - 2]) cuts[i - 1] = cuts[i - 2] + 0.05;
            }

            var rebuilt = new Dictionary<string, Dictionary<int, PrimitiveAccumulator>>(StringComparer.Ordinal);
            foreach (var (nodeName, matMap) in _staticBatches)
            {
                if (!PlainFloorNode.IsMatch(nodeName))
                {
                    rebuilt[nodeName] = matMap;
                    continue;
                }

                foreach (var (matIdx, acc) in matMap)
                {
                    if (acc.Indices.Count < 3) continue;
                    var bands = LumenLevelSlicer.Slice(acc.Positions, acc.Normals, acc.Uvs, acc.Indices, cuts);
                    for (int b = 0; b < bands.Length; b++)
                    {
                        var band = bands[b];
                        if (band.Indices.Count < 3) continue;
                        string floorTag = $"Floor_{_exportedLevels[b].FloorNumber:D2}";
                        if (!rebuilt.TryGetValue(floorTag, out var floorMap))
                        {
                            floorMap = new Dictionary<int, PrimitiveAccumulator>();
                            rebuilt[floorTag] = floorMap;
                        }
                        var dst = GetOrCreateAccumulator(floorMap, matIdx);
                        int baseVertex = dst.Positions.Count / 3;
                        dst.Positions.AddRange(band.Positions);
                        dst.Normals.AddRange(band.Normals);
                        dst.Uvs.AddRange(band.Uvs);
                        foreach (int i in band.Indices) dst.Indices.Add(baseVertex + i);
                    }
                }
            }

            _staticBatches.Clear();
            foreach (var kv in rebuilt) _staticBatches[kv.Key] = kv.Value;
        }

        public bool IsCanceled() => false;

        public RenderNodeAction OnViewBegin(ViewNode node) => RenderNodeAction.Proceed;

        public void OnViewEnd(ElementId elementId) { }

        public RenderNodeAction OnLinkBegin(LinkNode node)
        {
            if (!_options.IncludeLinkedModels)
            {
                return RenderNodeAction.Skip;
            }
            Document? linkedDoc = node.GetDocument();
            if (linkedDoc == null)
            {
                return RenderNodeAction.Skip;
            }
            _docStack.Push(linkedDoc);
            _transformStack.Push(_transformStack.Peek().Multiply(node.GetTransform()));
            return RenderNodeAction.Proceed;
        }

        public void OnLinkEnd(LinkNode node)
        {
            if (_transformStack.Count > 1)
            {
                _transformStack.Pop();
            }
            if (_docStack.Count > 1)
            {
                _docStack.Pop();
            }
        }

        public RenderNodeAction OnElementBegin(ElementId elementId)
        {
            Document doc = _docStack.Peek();
            Element? elem = doc.GetElement(elementId);
            if (elem == null)
            {
                _elementStack.Push(new ElementContext { ShouldSkip = true });
                return RenderNodeAction.Skip;
            }

            BuiltInCategory bic = RevitCompat.GetBuiltInCategory(elem.Category);
            if (ShouldSkipCategory(bic))
            {
                _elementStack.Push(new ElementContext { ShouldSkip = true });
                return RenderNodeAction.Skip;
            }

            bool isInterior = IsInteriorCategory(bic);
            string catTag = FormatCategoryTag(bic, elem.Category?.Name);
            string floorTag = ResolveFloorTag(doc, elem);

            if (bic is BuiltInCategory.OST_Doors or BuiltInCategory.OST_Windows or BuiltInCategory.OST_CurtainWallPanels or BuiltInCategory.OST_CurtainWallMullions)
            {
                Stats.DoorsWindowsExported++;
            }
            _elementStack.Push(new ElementContext
            {
                ElementId = elementId.GetId(),
                FloorTag = floorTag,
                IsInterior = isInterior,
                CategoryTag = catTag,
                ShouldSkip = false,
            });
            Stats.ElementsExported++;
            return RenderNodeAction.Proceed;
        }

        public void OnElementEnd(ElementId elementId)
        {
            if (_elementStack.Count > 0)
            {
                _elementStack.Pop();
            }
        }

        public RenderNodeAction OnInstanceBegin(InstanceNode node)
        {
            ElementContext elemCtx = _elementStack.Count > 0 ? _elementStack.Peek() : new ElementContext();
            if (elemCtx.ShouldSkip)
            {
                return RenderNodeAction.Skip;
            }

            Transform combined = _transformStack.Peek().Multiply(node.GetTransform());
            _transformStack.Push(combined);

            (long symbolId, string symbolKey) = RevitCompat.GetInstanceSymbolInfo(node);
            string scope = elemCtx.IsInterior ? "Interior_" : string.Empty;
            // Use compact `F01_` prefix on instanced elements (doors, windows, furniture) so Lumen's
            // BuildingExplorer does not treat every door/window instance as a separate building floor,
            // while still retaining exact Revit floor tagging for pre-bake & streaming chunks.
            string compactFloor = elemCtx.FloorTag.StartsWith("Floor_", StringComparison.Ordinal)
                ? "F" + elemCtx.FloorTag.Substring("Floor_".Length)
                : elemCtx.FloorTag;
            string nodeName = $"{compactFloor}_{scope}{elemCtx.CategoryTag}_{elemCtx.ElementId}_{symbolId}";

            _instanceStack.Push(new InstanceCapture
            {
                SymbolId = symbolId,
                SymbolUniqueKey = symbolKey,
                InstanceTransform = combined,
                NodeName = nodeName,
                IsInterior = elemCtx.IsInterior,
                HasReflection = combined.HasReflection,
            });

            return RenderNodeAction.Proceed;
        }

        public void OnInstanceEnd(InstanceNode node)
        {
            if (_transformStack.Count > 1)
            {
                _transformStack.Pop();
            }
            if (_instanceStack.Count == 0)
            {
                return;
            }

            InstanceCapture capture = _instanceStack.Pop();
            if (capture.Primitives.Count == 0)
            {
                return;
            }

            // Build canonical cache key incorporating SymbolId, reflection parity, vertex/triangle signature, and material IDs.
            // If another FamilyInstance uses identical geometry + materials, reuse the exact glTF mesh index!
            int totalTris = 0;
            var matSigParts = new List<string>(capture.Primitives.Count);
            if (!capture.HasReflection)
            {
                foreach (var (matIdx, acc) in capture.Primitives.OrderBy(kv => kv.Key))
                {
                    int v = acc.Positions.Count / 3;
                    int t = acc.Indices.Count / 3;
                    totalTris += t;

                    // Quantized local AABB + FNV-1a hash prevents parameterized FamilySymbols
                    // (e.g. different width/height Curtain Panels or Windows) with identical v:t from colliding.
                    float mnX = float.MaxValue, mnY = float.MaxValue, mnZ = float.MaxValue;
                    float mxX = float.MinValue, mxY = float.MinValue, mxZ = float.MinValue;
                    ulong posHash = 14695981039346656037UL;
                    for (int i = 0; i < acc.Positions.Count; i += 3)
                    {
                        float px = acc.Positions[i];
                        float py = acc.Positions[i + 1];
                        float pz = acc.Positions[i + 2];
                        if (px < mnX) mnX = px; if (px > mxX) mxX = px;
                        if (py < mnY) mnY = py; if (py > mxY) mxY = py;
                        if (pz < mnZ) mnZ = pz; if (pz > mxZ) mxZ = pz;
                        unchecked
                        {
                            posHash ^= (uint)(int)Math.Round(px * 1000f); posHash *= 1099511628211UL;
                            posHash ^= (uint)(int)Math.Round(py * 1000f); posHash *= 1099511628211UL;
                            posHash ^= (uint)(int)Math.Round(pz * 1000f); posHash *= 1099511628211UL;
                        }
                    }
                    // Include normals and indices hash so differently oriented or indexed door/window variants never collide.
                    for (int i = 0; i < acc.Normals.Count; i += 6)
                    {
                        unchecked
                        {
                            posHash ^= (uint)(int)Math.Round(acc.Normals[i] * 250f); posHash *= 1099511628211UL;
                        }
                    }
                    int idxStep = Math.Max(1, acc.Indices.Count / 64);
                    for (int i = 0; i < acc.Indices.Count; i += idxStep)
                    {
                        unchecked
                        {
                            posHash ^= (uint)acc.Indices[i]; posHash *= 1099511628211UL;
                        }
                    }
                    int sx = (int)Math.Round((mxX - mnX) * 1000f);
                    int sy = (int)Math.Round((mxY - mnY) * 1000f);
                    int sz = (int)Math.Round((mxZ - mnZ) * 1000f);
                    matSigParts.Add($"{matIdx}:{v}:{t}:{sx}x{sy}x{sz}:{posHash:X}");
                }
            }
            else
            {
                foreach (var acc in capture.Primitives.Values)
                {
                    totalTris += acc.Indices.Count / 3;
                }
            }

            if (totalTris == 0)
            {
                return;
            }

            bool isIdentityWorldBaked = capture.InstanceTransform.IsIdentity;
            if (capture.HasReflection || isIdentityWorldBaked)
            {
                // Mirrored instances and world-baked identity-transform instances (e.g. Revit handrails,
                // top rails, curtain segments) are emitted directly in world space so they can never
                // collide with unrelated instances on other floors or introduce negative determinants.
                var primitives = new List<GlbWriter.PrimitiveData>(capture.Primitives.Count);
                foreach (var (matIdx, acc) in capture.Primitives)
                {
                    if (acc.Indices.Count == 0)
                    {
                        continue;
                    }
                    primitives.Add(new GlbWriter.PrimitiveData
                    {
                        MaterialIndex = matIdx,
                        Positions = acc.Positions.ToArray(),
                        Normals = acc.Normals.ToArray(),
                        Uvs = acc.Uvs.ToArray(),
                        Indices = acc.Indices.ToArray(),
                    });
                }
                if (primitives.Count > 0)
                {
                    int mirroredMeshIdx = _glb.AddMesh(capture.NodeName, primitives);
                    _glb.AddNode(capture.NodeName, mirroredMeshIdx, columnMajorMatrix: null);
                    Stats.MeshCount++;
                    if (capture.IsInterior)
                    {
                        Stats.InteriorNodesCount++;
                    }
                }
                return;
            }

            string symbolKey = $"{capture.SymbolUniqueKey}|{string.Join(",", matSigParts)}";
            if (!_instancedSymbolMeshCache.TryGetValue(symbolKey, out int meshIndex))
            {
                var primitives = new List<GlbWriter.PrimitiveData>(capture.Primitives.Count);
                foreach (var (matIdx, acc) in capture.Primitives)
                {
                    if (acc.Indices.Count == 0)
                    {
                        continue;
                    }
                    primitives.Add(new GlbWriter.PrimitiveData
                    {
                        MaterialIndex = matIdx,
                        Positions = acc.Positions.ToArray(),
                        Normals = acc.Normals.ToArray(),
                        Uvs = acc.Uvs.ToArray(),
                        Indices = acc.Indices.ToArray(),
                    });
                }

                meshIndex = _glb.AddMesh($"Symbol_{capture.SymbolId}", primitives);
                _instancedSymbolMeshCache[symbolKey] = meshIndex;
                Stats.MeshCount++;
            }

            double[] matrixColMajor = ToGltfNodeMatrix(capture.InstanceTransform);
            _glb.AddNode(capture.NodeName, meshIndex, matrixColMajor);
            Stats.InstancedNodesCount++;
            if (capture.IsInterior)
            {
                Stats.InteriorNodesCount++;
            }
        }

        public RenderNodeAction OnFaceBegin(FaceNode node) => RenderNodeAction.Proceed;

        public void OnFaceEnd(FaceNode node) { }

        public void OnMaterial(MaterialNode node)
        {
            Document doc = _docStack.Peek();
            _currentMaterialIndex = _materials.GetOrCreateMaterial(doc, node);
        }

        public void OnLight(LightNode node) { }

        public void OnRPC(RPCNode node) { }

        public void OnPolymesh(PolymeshTopology polymesh)
        {
            IList<XYZ> pts = polymesh.GetPoints();
            IList<PolymeshFacet> facets = polymesh.GetFacets();
            if (pts.Count == 0 || facets.Count == 0)
            {
                return;
            }

            IList<UV> uvs = polymesh.GetUVs();
            IList<XYZ> normals = polymesh.GetNormals();
            DistributionOfNormals dist = polymesh.DistributionOfNormals;

            bool insideInstance = _instanceStack.Count > 0;
            bool mirroredInstance = insideInstance && _instanceStack.Peek().HasReflection;
            // Non-reflected instances stay in local symbol coordinates for glTF mesh instancing.
            // Mirrored instances bake world transform into vertices (and flip winding once)
            // so glTF never receives negative-determinant matrices or inverted normals.
            Transform activeTransform = (insideInstance && !mirroredInstance)
                ? Transform.Identity
                : _transformStack.Peek();
            bool reverseWinding = activeTransform.HasReflection;

            PrimitiveAccumulator acc = insideInstance
                ? GetOrCreateAccumulator(_instanceStack.Peek().Primitives, _currentMaterialIndex)
                : GetOrCreateStaticAccumulator(_currentMaterialIndex);

            int baseVertex = acc.Positions.Count / 3;
            bool perPointNormals = dist == DistributionOfNormals.AtEachPoint && normals.Count == pts.Count;
            bool singleFaceNormal = dist == DistributionOfNormals.OnePerFace && normals.Count >= 1;

            if (perPointNormals || singleFaceNormal)
            {
                XYZ constantNorm = singleFaceNormal
                    ? TransformVectorToGltf(activeTransform, normals[0])
                    : new XYZ(0, 1, 0);

                for (int i = 0; i < pts.Count; i++)
                {
                    XYZ wp = activeTransform.OfPoint(pts[i]);
                    acc.Positions.Add((float)wp.X * FeetToMeters);
                    acc.Positions.Add((float)wp.Z * FeetToMeters);
                    acc.Positions.Add((float)(-wp.Y) * FeetToMeters);

                    XYZ gn = perPointNormals ? TransformVectorToGltf(activeTransform, normals[i]) : constantNorm;
                    acc.Normals.Add((float)gn.X);
                    acc.Normals.Add((float)gn.Y);
                    acc.Normals.Add((float)gn.Z);

                    if (i < uvs.Count)
                    {
                        acc.Uvs.Add((float)uvs[i].U);
                        acc.Uvs.Add(_options.FlipVCoordinate ? 1.0f - (float)uvs[i].V : (float)uvs[i].V);
                    }
                    else
                    {
                        acc.Uvs.Add(0f);
                        acc.Uvs.Add(0f);
                    }
                }

                foreach (PolymeshFacet f in facets)
                {
                    int i0 = baseVertex + f.V1;
                    int i1 = baseVertex + f.V2;
                    int i2 = baseVertex + f.V3;
                    if (reverseWinding)
                    {
                        acc.Indices.Add(i0);
                        acc.Indices.Add(i2);
                        acc.Indices.Add(i1);
                    }
                    else
                    {
                        acc.Indices.Add(i0);
                        acc.Indices.Add(i1);
                        acc.Indices.Add(i2);
                    }
                    Stats.TrianglesExported++;
                }
            }
            else
            {
                // Per-facet or missing normals: expand corners cleanly so hard edges stay razor sharp.
                for (int fi = 0; fi < facets.Count; fi++)
                {
                    PolymeshFacet f = facets[fi];
                    int[] vIdx = reverseWinding
                        ? new[] { f.V1, f.V3, f.V2 }
                        : new[] { f.V1, f.V2, f.V3 };

                    XYZ p0 = TransformPointToGltf(activeTransform, pts[vIdx[0]]);
                    XYZ p1 = TransformPointToGltf(activeTransform, pts[vIdx[1]]);
                    XYZ p2 = TransformPointToGltf(activeTransform, pts[vIdx[2]]);

                    XYZ fn;
                    if (dist == DistributionOfNormals.OnEachFacet && fi < normals.Count)
                    {
                        fn = TransformVectorToGltf(activeTransform, normals[fi]);
                    }
                    else
                    {
                        fn = (p1 - p0).CrossProduct(p2 - p0);
                        if (!fn.IsZeroLength())
                        {
                            fn = fn.Normalize();
                        }
                        else
                        {
                            fn = new XYZ(0, 1, 0);
                        }
                    }

                    XYZ[] cornerPts = { p0, p1, p2 };
                    for (int k = 0; k < 3; k++)
                    {
                        int srcIdx = vIdx[k];
                        acc.Positions.Add((float)cornerPts[k].X);
                        acc.Positions.Add((float)cornerPts[k].Y);
                        acc.Positions.Add((float)cornerPts[k].Z);

                        acc.Normals.Add((float)fn.X);
                        acc.Normals.Add((float)fn.Y);
                        acc.Normals.Add((float)fn.Z);

                        if (srcIdx < uvs.Count)
                        {
                            acc.Uvs.Add((float)uvs[srcIdx].U);
                            acc.Uvs.Add(_options.FlipVCoordinate ? 1.0f - (float)uvs[srcIdx].V : (float)uvs[srcIdx].V);
                        }
                        else
                        {
                            acc.Uvs.Add(0f);
                            acc.Uvs.Add(0f);
                        }
                        acc.Indices.Add(baseVertex++);
                    }
                    Stats.TrianglesExported++;
                }
            }
        }

        private PrimitiveAccumulator GetOrCreateStaticAccumulator(int materialIndex)
        {
            ElementContext elemCtx = _elementStack.Count > 0 ? _elementStack.Peek() : new ElementContext();
            string batchNodeName;
            if (_options.BatchStaticGeometryByFloor)
            {
                // Keep interior furniture separated under `F01_Interior_*` for streaming while keeping
                // ALL static floor architecture (walls, slabs, roofs, doors, windows, stairs, railings)
                // cleanly grouped inside `Floor_01`, `Floor_02`, ... so Exploded View works natively!
                if (elemCtx.IsInterior)
                {
                    string compactFloor = elemCtx.FloorTag.StartsWith("Floor_", StringComparison.Ordinal)
                        ? "F" + elemCtx.FloorTag.Substring("Floor_".Length)
                        : elemCtx.FloorTag;
                    batchNodeName = $"{compactFloor}_Interior_{elemCtx.CategoryTag}";
                }
                else
                {
                    batchNodeName = elemCtx.FloorTag;
                }
            }
            else
            {
                string compactFloor = elemCtx.FloorTag.StartsWith("Floor_", StringComparison.Ordinal)
                    ? "F" + elemCtx.FloorTag.Substring("Floor_".Length)
                    : elemCtx.FloorTag;
                string scope = elemCtx.IsInterior ? "Interior_" : string.Empty;
                batchNodeName = $"{compactFloor}_{scope}{elemCtx.CategoryTag}_{elemCtx.ElementId}";
            }

            if (!_staticBatches.TryGetValue(batchNodeName, out var matMap))
            {
                matMap = new Dictionary<int, PrimitiveAccumulator>();
                _staticBatches[batchNodeName] = matMap;
                if (elemCtx.IsInterior)
                {
                    Stats.InteriorNodesCount++;
                }
            }

            return GetOrCreateAccumulator(matMap, materialIndex);
        }

        private static PrimitiveAccumulator GetOrCreateAccumulator(
            Dictionary<int, PrimitiveAccumulator> map,
            int materialIndex)
        {
            if (!map.TryGetValue(materialIndex, out var acc))
            {
                acc = new PrimitiveAccumulator();
                map[materialIndex] = acc;
            }
            return acc;
        }

        private static XYZ TransformPointToGltf(Transform tr, XYZ pt)
        {
            XYZ wp = tr.OfPoint(pt);
            return new XYZ(wp.X * FeetToMeters, wp.Z * FeetToMeters, -wp.Y * FeetToMeters);
        }

        private static XYZ TransformVectorToGltf(Transform tr, XYZ vec)
        {
            XYZ wv = tr.OfVector(vec);
            XYZ gltfVec = new XYZ(wv.X, wv.Z, -wv.Y);
            return gltfVec.IsZeroLength() ? new XYZ(0, 1, 0) : gltfVec.Normalize();
        }

        /// <summary>
        /// Converts Revit transform (feet, Z-up) into glTF column-major 4x4 matrix (meters, Y-up):
        /// M_gltf = (S * R) * T_revit * (S * R)^(-1).
        /// </summary>
        private static double[] ToGltfNodeMatrix(Transform tr)
        {
            // Revit BasisX/Y/Z columns in Z-up space:
            XYZ bx = tr.BasisX;
            XYZ by = tr.BasisY;
            XYZ bz = tr.BasisZ;
            XYZ org = tr.Origin;

            // R transforms (x, y, z) -> (x, z, -y); R^T maps glTF basis back to Revit axes:
            // col0 = R * bx, col1 = R * bz, col2 = R * (-by), col3 = S * R * org
            double c0x = bx.X, c0y = bx.Z, c0z = -bx.Y;
            double c1x = bz.X, c1y = bz.Z, c1z = -bz.Y;
            double c2x = -by.X, c2y = -by.Z, c2z = by.Y;
            double tx = org.X * FeetToMeters;
            double ty = org.Z * FeetToMeters;
            double tz = -org.Y * FeetToMeters;

            return new[]
            {
                c0x, c0y, c0z, 0.0,
                c1x, c1y, c1z, 0.0,
                c2x, c2y, c2z, 0.0,
                tx,  ty,  tz,  1.0,
            };
        }

        private string ResolveFloorTag(Document doc, Element elem)
        {
            var levels = GetOrBuildLevels(_rootDoc);
            var docLevels = doc == _rootDoc ? levels : GetOrBuildLevels(doc);
            if (levels.Count == 0)
            {
                return "Floor_01";
            }

            ElementId? levelId = elem.LevelId;
            if (levelId == null || levelId == ElementId.InvalidElementId)
            {
                BuiltInParameter[] candidateParams =
                {
                    BuiltInParameter.FAMILY_LEVEL_PARAM,
                    BuiltInParameter.INSTANCE_REFERENCE_LEVEL_PARAM,
                    BuiltInParameter.INSTANCE_SCHEDULE_ONLY_LEVEL_PARAM,
                    BuiltInParameter.SCHEDULE_LEVEL_PARAM,
                    BuiltInParameter.LEVEL_PARAM,
                    BuiltInParameter.RBS_START_LEVEL_PARAM,
                    BuiltInParameter.STAIRS_BASE_LEVEL_PARAM,
                    BuiltInParameter.ROOF_BASE_LEVEL_PARAM,
                    BuiltInParameter.WALL_BASE_CONSTRAINT,
                };
                foreach (BuiltInParameter bip in candidateParams)
                {
                    Parameter? p = elem.get_Parameter(bip);
                    if (p != null && p.StorageType == StorageType.ElementId)
                    {
                        ElementId val = p.AsElementId();
                        if (val != null && val != ElementId.InvalidElementId)
                        {
                            levelId = val;
                            break;
                        }
                    }
                }
            }

            // Doors, windows, and hosted fixtures often report InvalidElementId for LevelId;
            // fall back to their host wall/ceiling/floor element's level.
            if ((levelId == null || levelId == ElementId.InvalidElementId) &&
                elem is FamilyInstance fi && fi.Host != null)
            {
                ElementId hostLvl = fi.Host.LevelId;
                if (hostLvl != null && hostLvl != ElementId.InvalidElementId)
                {
                    levelId = hostLvl;
                }
            }

            if (levelId != null && levelId != ElementId.InvalidElementId && doc.GetElement(levelId) is Level lvl)
            {
                double worldElev = doc == _rootDoc
                    ? lvl.Elevation
                    : _transformStack.Peek().OfPoint(new XYZ(0, 0, lvl.Elevation)).Z;
                int bestFloor = MatchElevationToRootFloor(levels, worldElev);
                if (bestFloor > 0) return $"Floor_{bestFloor:D2}";
            }

            // Fallback: match element's world-space Z bounding box bottom against root floor elevations.
            BoundingBoxXYZ? bb = elem.get_BoundingBox(null);
            if (bb != null)
            {
                double minZ = doc == _rootDoc
                    ? bb.Min.Z
                    : _transformStack.Peek().OfPoint(bb.Min).Z;
                int matched = MatchElevationToRootFloor(levels, minZ);
                if (matched > 0) return $"Floor_{matched:D2}";
            }

            return docLevels.Count > 0 ? $"Floor_{docLevels[0].FloorNumber:D2}" : "Floor_01";
        }

        private static int MatchElevationToRootFloor(
            List<(int FloorNumber, double Elevation, string RawName, string CleanName)> levels,
            double worldZ)
        {
            if (levels.Count == 0) return 0;
            for (int i = 0; i < levels.Count; i++)
            {
                if (Math.Abs(levels[i].Elevation - worldZ) < 0.05)
                {
                    return levels[i].FloorNumber;
                }
            }
            int matchedFloor = levels[0].FloorNumber;
            for (int i = 0; i < levels.Count; i++)
            {
                if (levels[i].Elevation <= worldZ + 0.75)
                {
                    matchedFloor = levels[i].FloorNumber;
                }
            }
            return matchedFloor;
        }

        private static readonly string[] NonStoryLevelKeywords =
        {
            "parapet", "roof", "hardscape", "top of", "t.o.", "b.o.", "bottom of",
            "footing", "foundation", "datum", "ref", "reference", "ridge", "eave",
            "soffit", "ceiling", "plenum", "slab edge", "curb", "grade", "site",
            "terrace", "mech", "penthouse", "elevator", "shaft", "overrun", "canopy",
            "awnings", "coping", "sill", "head", "tom", "poydevor", "karniz",
        };

        private static readonly Regex StoryNamePattern = new(
            @"^(?:l|lvl|level|floor|fl|f|storey|story|qavat|etaj|b|basement|p|parking|ug|m|mezz|mezzanine)\s*[-_.]?\s*\d{0,3}\b",
            RegexOptions.IgnoreCase | RegexOptions.Compiled);

        private List<(int FloorNumber, double Elevation, string RawName, string CleanName)> GetOrBuildLevels(Document doc)
        {
            if (_levelsCache.TryGetValue(doc, out var cached))
            {
                return cached;
            }

            var rawLevels = new FilteredElementCollector(doc)
                .OfClass(typeof(Level))
                .Cast<Level>()
                .OrderBy(l => l.Elevation)
                .ToList();

            // 1. Prefer real Revit building stories (`LEVEL_IS_BUILDING_STORY == 1`) and drop
            //    obvious datum / parapet / roof / hardscape helper levels.
            var storyCandidates = new List<Level>();
            foreach (var lvl in rawLevels)
            {
                string rawName = string.IsNullOrWhiteSpace(lvl.Name) ? "Level" : lvl.Name.Trim();
                string lower = rawName.ToLowerInvariant();
                bool isExcludedByName = NonStoryLevelKeywords.Any(kw => lower.Contains(kw)) ||
                    Regex.IsMatch(lower, @"^r\s*\d+$"); // e.g. R1, R2, R3 roof levels
                bool isBuildingStory = true;
                Parameter? pStory = lvl.get_Parameter(BuiltInParameter.LEVEL_IS_BUILDING_STORY);
                if (pStory != null && pStory.StorageType == StorageType.Integer)
                {
                    isBuildingStory = pStory.AsInteger() == 1;
                }
                if (isBuildingStory && !isExcludedByName)
                {
                    storyCandidates.Add(lvl);
                }
            }

            if (storyCandidates.Count == 0)
            {
                // Fallback if a model disabled Building Story on every level
                storyCandidates.AddRange(rawLevels.Where(lvl =>
                {
                    string lower = (lvl.Name ?? string.Empty).Trim().ToLowerInvariant();
                    return !NonStoryLevelKeywords.Any(kw => lower.Contains(kw)) && !Regex.IsMatch(lower, @"^r\s*\d+$");
                }));
            }
            if (storyCandidates.Count == 0)
            {
                storyCandidates.AddRange(rawLevels);
            }

            // 2. Cluster levels that are closer than 2.0m (6.56 ft) — e.g. Revit stepped block offsets
            //    (`L1 - Block 35`, `L1 - Block 37`, `L1 - Block 43`, `M1`) become ONE clean building story.
            const double minStorySpacingFeet = 2.0 / FeetToMeters; // ~6.56 ft
            var clustered = new List<List<Level>>();
            foreach (var lvl in storyCandidates.OrderBy(l => l.Elevation))
            {
                if (clustered.Count == 0)
                {
                    clustered.Add(new List<Level> { lvl });
                    continue;
                }
                var lastGroup = clustered[clustered.Count - 1];
                double groupBaseElev = lastGroup[0].Elevation;
                bool isBasementLike = (lvl.Name ?? "").Contains("park", StringComparison.OrdinalIgnoreCase) ||
                                      (lvl.Name ?? "").Contains("basem", StringComparison.OrdinalIgnoreCase) ||
                                      (lastGroup[0].Name ?? "").Contains("park", StringComparison.OrdinalIgnoreCase);
                if (!isBasementLike && (lvl.Elevation - groupBaseElev) < minStorySpacingFeet)
                {
                    lastGroup.Add(lvl);
                }
                else
                {
                    clustered.Add(new List<Level> { lvl });
                }
            }

            var result = new List<(int, double, string, string)>(clustered.Count);
            for (int i = 0; i < clustered.Count; i++)
            {
                var group = clustered[i];
                // Pick the cleanest representative name (e.g. "L1", "L2", "Parking") inside a merged cluster.
                Level rep = group
                    .OrderByDescending(l => StoryNamePattern.IsMatch((l.Name ?? "").Trim()))
                    .ThenBy(l => (l.Name ?? "").Length)
                    .First();
                string rawName = string.IsNullOrWhiteSpace(rep.Name) ? $"Level {i + 1}" : rep.Name.Trim();
                // Use the lowest elevation of the cluster as the story base so floor matching stays accurate.
                result.Add((i + 1, group[0].Elevation, rawName, SanitizeToken(rawName)));
            }

            _levelsCache[doc] = result;
            return result;
        }

        private bool ShouldSkipCategory(BuiltInCategory bic)
        {
            if (!_options.IncludeSiteTopography &&
                (bic == BuiltInCategory.OST_Topography || bic == RevitCompat.ToposolidCategory || bic == BuiltInCategory.OST_Site))
            {
                return true;
            }

            return bic is BuiltInCategory.OST_Cameras
                or BuiltInCategory.OST_Views
                or BuiltInCategory.OST_Rooms
                or BuiltInCategory.OST_MEPSpaces
                or BuiltInCategory.OST_Levels
                or BuiltInCategory.OST_Grids
                or BuiltInCategory.OST_SectionBox
                or BuiltInCategory.OST_VolumeOfInterest
                or BuiltInCategory.OST_ShaftOpening;
        }

        private static bool IsInteriorCategory(BuiltInCategory bic)
        {
            return bic is BuiltInCategory.OST_Furniture
                or BuiltInCategory.OST_FurnitureSystems
                or BuiltInCategory.OST_Casework
                or BuiltInCategory.OST_PlumbingFixtures
                or BuiltInCategory.OST_LightingFixtures
                or BuiltInCategory.OST_LightingDevices
                or BuiltInCategory.OST_ElectricalFixtures
                or BuiltInCategory.OST_ElectricalEquipment
                or BuiltInCategory.OST_SpecialityEquipment
                or BuiltInCategory.OST_MechanicalEquipment
                or BuiltInCategory.OST_Entourage;
        }

        private static string FormatCategoryTag(BuiltInCategory bic, string? fallback)
        {
            return bic switch
            {
                BuiltInCategory.OST_Walls => "Walls",
                BuiltInCategory.OST_Floors => "Floors",
                BuiltInCategory.OST_Roofs => "Roofs",
                BuiltInCategory.OST_Ceilings => "Ceilings",
                BuiltInCategory.OST_Windows => "Windows",
                BuiltInCategory.OST_Doors => "Doors",
                BuiltInCategory.OST_CurtainWallPanels => "CurtainGlass",
                BuiltInCategory.OST_CurtainWallMullions => "CurtainMullions",
                BuiltInCategory.OST_Stairs => "Stairs",
                BuiltInCategory.OST_Ramps => "Ramps",
                BuiltInCategory.OST_StairsRailing => "Railings",
                BuiltInCategory.OST_Columns or BuiltInCategory.OST_StructuralColumns => "Columns",
                BuiltInCategory.OST_StructuralFraming => "Beams",
                BuiltInCategory.OST_Furniture or BuiltInCategory.OST_FurnitureSystems => "Furniture",
                BuiltInCategory.OST_Casework => "Casework",
                BuiltInCategory.OST_PlumbingFixtures => "Plumbing",
                BuiltInCategory.OST_LightingFixtures => "Lighting",
                BuiltInCategory.OST_SpecialityEquipment => "Appliances",
                BuiltInCategory.OST_Planting => "Planting",
                _ => SanitizeToken(fallback ?? "Model"),
            };
        }

        private static string SanitizeToken(string raw)
        {
            if (string.IsNullOrWhiteSpace(raw))
            {
                return "Model";
            }
            var chars = raw.Where(c => char.IsLetterOrDigit(c) || c == '_').ToArray();
            return chars.Length > 0 ? new string(chars) : "Model";
        }
    }
}
