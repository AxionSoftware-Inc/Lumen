using System;
using System.Collections.Generic;
using System.Linq;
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
    }

    internal sealed class LumenExportStats
    {
        public int ElementsExported { get; set; }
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

        private readonly Dictionary<Document, List<(int FloorNumber, double Elevation, string CleanName)>> _levelsCache = new();

        // Static non-instanced mesh batches grouped by (NodeName -> MaterialIndex -> PrimitiveAccumulator)
        private readonly Dictionary<string, Dictionary<int, PrimitiveAccumulator>> _staticBatches = new(StringComparer.Ordinal);

        // Inside InstanceNode: accumulate local symbol primitives to enable true glTF mesh instancing.
        private readonly Stack<InstanceCapture> _instanceStack = new();
        private readonly Dictionary<string, int> _instancedSymbolMeshCache = new(StringComparer.Ordinal);

        private int _currentMaterialIndex = -1;
        private int _defaultMaterialIndex = -1;

        public LumenExportStats Stats { get; } = new();
        public GlbWriter Glb => _glb;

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

            Stats.FloorsDetected = GetOrBuildLevels(_rootDoc).Count;
            return true;
        }

        public void Finish()
        {
            // Flush batched static floor/shell/interior geometry into compact glTF nodes.
            foreach (var (nodeName, matMap) in _staticBatches)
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

            Stats.UniqueSymbolsInstanced = _instancedSymbolMeshCache.Count;
            Stats.MaterialsCount = _materials.ExtractedMaterialsCount + 1;
            Stats.TexturesCount = _materials.ExtractedTexturesCount;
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
            string nodeName = $"{elemCtx.FloorTag}_{scope}{elemCtx.CategoryTag}_{elemCtx.ElementId}_{symbolId}";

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

            if (capture.HasReflection)
            {
                // Mirrored instances are already baked in world space with corrected winding;
                // emit with identity node matrix so no negative-determinant matrix ever reaches glTF.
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
            string scope = elemCtx.IsInterior ? "Interior_" : string.Empty;
            string batchNodeName = _options.BatchStaticGeometryByFloor
                ? $"{elemCtx.FloorTag}_{scope}{elemCtx.CategoryTag}"
                : $"{elemCtx.FloorTag}_{scope}{elemCtx.CategoryTag}_{elemCtx.ElementId}";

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
            var levels = GetOrBuildLevels(doc);
            if (levels.Count == 0)
            {
                return "Floor_00";
            }

            ElementId levelId = elem.LevelId;
            if (levelId == null || levelId == ElementId.InvalidElementId)
            {
                BuiltInParameter[] candidateParams =
                {
                    BuiltInParameter.FAMILY_LEVEL_PARAM,
                    BuiltInParameter.INSTANCE_SCHEDULE_ONLY_LEVEL_PARAM,
                    BuiltInParameter.SCHEDULE_LEVEL_PARAM,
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

            if (levelId != null && levelId != ElementId.InvalidElementId && doc.GetElement(levelId) is Level lvl)
            {
                for (int i = 0; i < levels.Count; i++)
                {
                    if (Math.Abs(levels[i].Elevation - lvl.Elevation) < 0.01)
                    {
                        return $"Floor_{levels[i].FloorNumber:D2}";
                    }
                }
            }

            // Fallback: match element's Z bounding box bottom against sorted floor elevations.
            BoundingBoxXYZ? bb = elem.get_BoundingBox(null);
            if (bb != null)
            {
                double minZ = bb.Min.Z;
                int matchedFloor = levels[0].FloorNumber;
                for (int i = 0; i < levels.Count; i++)
                {
                    if (levels[i].Elevation <= minZ + 0.5)
                    {
                        matchedFloor = levels[i].FloorNumber;
                    }
                }
                return $"Floor_{matchedFloor:D2}";
            }

            return "Floor_00";
        }

        private List<(int FloorNumber, double Elevation, string CleanName)> GetOrBuildLevels(Document doc)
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

            var result = new List<(int, double, string)>(rawLevels.Count);
            for (int i = 0; i < rawLevels.Count; i++)
            {
                result.Add((i + 1, rawLevels[i].Elevation, SanitizeToken(rawLevels[i].Name)));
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
