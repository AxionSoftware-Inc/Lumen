using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.Json;
using Autodesk.AutoCAD.BoundaryRepresentation;
using Autodesk.AutoCAD.DatabaseServices;
using Autodesk.AutoCAD.Geometry;
using ArvelaRevitExporter;

namespace ArvelaAutoCadExporter
{
    public sealed class AutoCadConversionSummary
    {
        public int ObjectCount { get; set; }
        public long TotalTriangles { get; set; }
        public int LevelCount { get; set; }
        public string UnitsLabel { get; set; } = "m";
    }

    /// <summary>
    /// Converts an Autodesk AutoCAD Database (2D/3D entities, nested blocks,
    /// layers, colors, and Insunits) into Arvela Binary (TBEB) and .tec packages.
    /// </summary>
    public static class AutoCadModelConverter
    {
        private const int MaxBlockRecursionDepth = 8;
        private const double DefaultWallHeightMeters = 3.0;
        private const double DefaultWallThicknessMeters = 0.25;

        public static AutoCadConversionSummary ExportBinaryDocument(
            Database db,
            Stream outputStream,
            string? projectTitle = null)
        {
            var records = new List<BinaryElementRecord>();
            var summary = new AutoCadConversionSummary();
            double unitScale = UnitScaleToMeters(db.Insunits);
            summary.UnitsLabel = db.Insunits.ToString();

            // Emit default Level 1 at elevation 0.0m so 2D floorplans and level filters work seamlessly.
            const long defaultLevelId = 1L;
            records.Add(new BinaryElementRecord
            {
                Id = defaultLevelId,
                Kind = ArvelaBinaryConstants.KindLevel,
                Name = "Level 1",
                Revision = 1,
                LevelId = 0,
                PosZ = 0.0,
                Metadata = new Dictionary<string, string>
                {
                    ["elevation_meters"] = "0.0",
                    ["source"] = "autocad",
                },
            });
            summary.LevelCount = 1;

            long nextSyntheticId = 1000L;
            using (Transaction tr = db.TransactionManager.StartTransaction())
            {
                var bt = (BlockTable)tr.GetObject(db.BlockTableId, OpenMode.ForRead);
                var ms = (BlockTableRecord)tr.GetObject(bt[BlockTableRecord.ModelSpace], OpenMode.ForRead);
                var layerTable = (LayerTable)tr.GetObject(db.LayerTableId, OpenMode.ForRead);

                foreach (ObjectId objId in ms)
                {
                    if (objId.IsNull || objId.IsErased) continue;
                    var entity = tr.GetObject(objId, OpenMode.ForRead) as Entity;
                    if (entity == null || !entity.Visible) continue;

                    ProcessEntity(
                        tr,
                        layerTable,
                        entity,
                        Matrix3d.Identity,
                        unitScale,
                        defaultLevelId,
                        entity.Layer,
                        records,
                        summary,
                        ref nextSyntheticId,
                        depth: 0);
                }

                tr.Commit();
            }

            summary.ObjectCount = Math.Max(0, records.Count - 1);

            var projectDoc = new BinaryProjectDocument
            {
                ProjectName = string.IsNullOrWhiteSpace(projectTitle) ? "AutoCAD Drawing" : projectTitle!,
                Levels = new List<(long Id, string Name, double Elevation)>
                {
                    (defaultLevelId, "Level 1", 0.0),
                },
                Elements = records,
            };
            ArvelaBinaryWriter.Write(outputStream, projectDoc);

            return summary;
        }

        public static AutoCadConversionSummary ExportTecPackage(
            Database db,
            Stream outputStream,
            string projectTitle)
        {
            AutoCadConversionSummary summary;
            byte[] compressedBinary;
            using (var rawMs = new MemoryStream())
            {
                summary = ExportBinaryDocument(db, rawMs, projectTitle);
                rawMs.Position = 0;
                using (var gzMs = new MemoryStream())
                {
                    using (var gz = new GZipStream(gzMs, CompressionLevel.Optimal, leaveOpen: true))
                    {
                        rawMs.CopyTo(gz);
                    }
                    compressedBinary = gzMs.ToArray();
                }
            }

            using (var archive = new ZipArchive(outputStream, ZipArchiveMode.Create, leaveOpen: true))
            {
                var manifestEntry = archive.CreateEntry("manifest.json", CompressionLevel.Optimal);
                using (var writer = new StreamWriter(manifestEntry.Open(), Encoding.UTF8))
                {
                    var manifest = new Dictionary<string, object>
                    {
                        ["format"] = "tec",
                        ["schema_version"] = 1,
                        ["name"] = string.IsNullOrWhiteSpace(projectTitle) ? "AutoCAD Drawing" : projectTitle,
                        ["source"] = "autocad",
                        ["object_count"] = summary.ObjectCount,
                        ["level_count"] = summary.LevelCount,
                        ["created_utc"] = DateTime.UtcNow.ToString("O"),
                    };
                    writer.Write(JsonSerializer.Serialize(manifest));
                }

                var modelEntry = archive.CreateEntry("model.tbe.bin", CompressionLevel.NoCompression);
                using (var entryStream = modelEntry.Open())
                {
                    entryStream.Write(compressedBinary, 0, compressedBinary.Length);
                }
            }

            return summary;
        }

        private static void ProcessEntity(
            Transaction tr,
            LayerTable layerTable,
            Entity entity,
            Matrix3d transform,
            double unitScale,
            long defaultLevelId,
            string effectiveLayer,
            List<BinaryElementRecord> records,
            AutoCadConversionSummary summary,
            ref long nextSyntheticId,
            int depth)
        {
            if (entity is BlockReference blockRef)
            {
                if (depth >= MaxBlockRecursionDepth) return;
                var btr = tr.GetObject(blockRef.BlockTableRecord, OpenMode.ForRead) as BlockTableRecord;
                if (btr == null || btr.IsFromExternalReference && btr.IsUnloaded) return;

                string layer = string.Equals(blockRef.Layer, "0", StringComparison.OrdinalIgnoreCase)
                    ? effectiveLayer
                    : blockRef.Layer;
                ushort blockKind = ClassifyLayerKind(layer, btr.Name);
                Matrix3d nextTransform = transform * blockRef.BlockTransform;

                // If the block represents a door/window symbol on an opening layer, emit semantic metadata too.
                if (blockKind == ArvelaBinaryConstants.KindDoor || blockKind == ArvelaBinaryConstants.KindWindow)
                {
                    if (TryEmitBlockAsOpening(blockRef, btr, nextTransform, unitScale, defaultLevelId, layer, blockKind, ref nextSyntheticId, out var openingRec))
                    {
                        records.Add(openingRec);
                        if (openingRec.Indices != null) summary.TotalTriangles += openingRec.Indices.Length / 3;
                        return;
                    }
                }

                foreach (ObjectId childId in btr)
                {
                    if (childId.IsNull || childId.IsErased) continue;
                    var child = tr.GetObject(childId, OpenMode.ForRead) as Entity;
                    if (child == null || !child.Visible) continue;
                    string childLayer = string.Equals(child.Layer, "0", StringComparison.OrdinalIgnoreCase)
                        ? layer
                        : child.Layer;
                    ProcessEntity(
                        tr,
                        layerTable,
                        child,
                        nextTransform,
                        unitScale,
                        defaultLevelId,
                        childLayer,
                        records,
                        summary,
                        ref nextSyntheticId,
                        depth + 1);
                }
                return;
            }

            string colorHex = ResolveColorHex(tr, layerTable, entity, effectiveLayer);
            ushort kind = ClassifyLayerKind(effectiveLayer, entity.GetType().Name);
            long elemId = nextSyntheticId++;

            var vertices = new List<float>();
            var indices = new List<int>();
            var extraMeta = new Dictionary<string, string>
            {
                ["layer"] = effectiveLayer,
                ["material_color"] = colorHex,
                ["source"] = "autocad",
            };

            if (entity is Solid3d solid)
            {
                TessellateSolid3d(solid, transform, unitScale, vertices, indices);
            }
            else if (entity is SubDMesh subDMesh)
            {
                TessellateSubDMesh(subDMesh, transform, unitScale, vertices, indices);
            }
            else if (entity is Autodesk.AutoCAD.DatabaseServices.Face face3d)
            {
                TessellateFace3d(face3d, transform, unitScale, vertices, indices);
            }
            else if (entity is PolyFaceMesh polyFace)
            {
                TessellatePolyFaceMesh(tr, polyFace, transform, unitScale, vertices, indices);
            }
            else if (entity is Line line)
            {
                if (!TryExtrude2DLine(line, transform, unitScale, kind, DefaultWallThicknessMeters, DefaultWallHeightMeters, vertices, indices, extraMeta))
                    return;
            }
            else if (entity is Polyline poly)
            {
                if (!TryExtrude2DPolyline(poly, transform, unitScale, kind, DefaultWallThicknessMeters, DefaultWallHeightMeters, vertices, indices, extraMeta))
                    return;
            }
            else
            {
                return;
            }

            if (vertices.Count < 9 || indices.Count < 3) return;

            ComputeBounds(vertices, out double minX, out double minY, out double minZ, out double maxX, out double maxY, out double maxZ);

            var record = new BinaryElementRecord
            {
                Id = elemId,
                Kind = kind,
                Name = string.IsNullOrWhiteSpace(effectiveLayer) ? "AutoCAD Element" : effectiveLayer,
                Revision = 1,
                LevelId = defaultLevelId,
                PosX = (minX + maxX) * 0.5,
                PosY = (minY + maxY) * 0.5,
                PosZ = minZ,
                Width = Math.Max(0.01, maxX - minX),
                Depth = Math.Max(0.01, maxY - minY),
                Height = Math.Max(0.01, maxZ - minZ),
                Vertices = vertices.ToArray(),
                Indices = indices.ToArray(),
                Metadata = extraMeta,
            };

            records.Add(record);
            summary.TotalTriangles += indices.Count / 3;
        }

        private static void TessellateSolid3d(
            Solid3d solid,
            Matrix3d transform,
            double unitScale,
            List<float> vertices,
            List<int> indices)
        {
            try
            {
                using var brep = new Brep(solid);
                using var filter = new Mesh2dFilter();
                var control = new Mesh2dControl
                {
                    MaxSubdivisions = 64,
                    MaxNodeSpacing = 0.0,
                    AngleTolerance = 15.0 * Math.PI / 180.0,
                };
                filter.Insert(brep, control);
                using var mesh2d = new Mesh2d(filter);

                foreach (Element2d elem2d in mesh2d.Element2ds)
                {
                    var elemVerts = new List<Point3d>();
                    foreach (Node node in elem2d.Nodes)
                    {
                        Point3d p = node.Point.TransformBy(transform);
                        elemVerts.Add(p);
                    }
                    if (elemVerts.Count < 3) continue;

                    int baseIdx = vertices.Count / 3;
                    foreach (Point3d p in elemVerts)
                    {
                        vertices.Add((float)(p.X * unitScale));
                        vertices.Add((float)(p.Y * unitScale));
                        vertices.Add((float)(p.Z * unitScale));
                    }
                    for (int i = 1; i + 1 < elemVerts.Count; i++)
                    {
                        indices.Add(baseIdx);
                        indices.Add(baseIdx + i);
                        indices.Add(baseIdx + i + 1);
                    }
                }
            }
            catch
            {
                // Fallback to bounding-box prism if Brep tessellation fails on a degenerate solid.
                try
                {
                    Extents3d ext = solid.GeometricExtents;
                    Point3d pMin = ext.MinPoint.TransformBy(transform);
                    Point3d pMax = ext.MaxPoint.TransformBy(transform);
                    AppendBoxMesh(
                        Math.Min(pMin.X, pMax.X) * unitScale,
                        Math.Min(pMin.Y, pMax.Y) * unitScale,
                        Math.Min(pMin.Z, pMax.Z) * unitScale,
                        Math.Max(pMin.X, pMax.X) * unitScale,
                        Math.Max(pMin.Y, pMax.Y) * unitScale,
                        Math.Max(pMin.Z, pMax.Z) * unitScale,
                        vertices,
                        indices);
                }
                catch { }
            }
        }

        private static void TessellateSubDMesh(
            SubDMesh mesh,
            Matrix3d transform,
            double unitScale,
            List<float> vertices,
            List<int> indices)
        {
            Point3dCollection pts = mesh.Vertices;
            Int32Collection faces = mesh.FaceArray;
            if (pts.Count < 3 || faces.Count < 4) return;

            int baseIdx = vertices.Count / 3;
            foreach (Point3d raw in pts)
            {
                Point3d p = raw.TransformBy(transform);
                vertices.Add((float)(p.X * unitScale));
                vertices.Add((float)(p.Y * unitScale));
                vertices.Add((float)(p.Z * unitScale));
            }

            int idx = 0;
            while (idx < faces.Count)
            {
                int count = faces[idx++];
                if (count < 3 || idx + count > faces.Count)
                {
                    idx += Math.Max(0, count);
                    continue;
                }
                int v0 = baseIdx + faces[idx];
                for (int i = 1; i + 1 < count; i++)
                {
                    indices.Add(v0);
                    indices.Add(baseIdx + faces[idx + i]);
                    indices.Add(baseIdx + faces[idx + i + 1]);
                }
                idx += count;
            }
        }

        private static void TessellateFace3d(
            Autodesk.AutoCAD.DatabaseServices.Face face,
            Matrix3d transform,
            double unitScale,
            List<float> vertices,
            List<int> indices)
        {
            var pts = new List<Point3d>(4);
            for (short i = 0; i < 4; i++)
            {
                Point3d p = face.GetVertexAt(i).TransformBy(transform);
                if (i == 3 && p.DistanceTo(pts[2]) < 1e-6) continue;
                pts.Add(p);
            }
            if (pts.Count < 3) return;

            int baseIdx = vertices.Count / 3;
            foreach (Point3d p in pts)
            {
                vertices.Add((float)(p.X * unitScale));
                vertices.Add((float)(p.Y * unitScale));
                vertices.Add((float)(p.Z * unitScale));
            }
            for (int i = 1; i + 1 < pts.Count; i++)
            {
                indices.Add(baseIdx);
                indices.Add(baseIdx + i);
                indices.Add(baseIdx + i + 1);
            }
        }

        private static void TessellatePolyFaceMesh(
            Transaction tr,
            PolyFaceMesh polyFace,
            Matrix3d transform,
            double unitScale,
            List<float> vertices,
            List<int> indices)
        {
            int baseIdx = vertices.Count / 3;
            int vertexCount = 0;
            foreach (ObjectId id in polyFace)
            {
                var obj = tr.GetObject(id, OpenMode.ForRead);
                if (obj is PolyFaceMeshVertex v)
                {
                    Point3d p = v.Position.TransformBy(transform);
                    vertices.Add((float)(p.X * unitScale));
                    vertices.Add((float)(p.Y * unitScale));
                    vertices.Add((float)(p.Z * unitScale));
                    vertexCount++;
                }
                else if (obj is FaceRecord f)
                {
                    var faceVerts = new List<int>(4);
                    for (short i = 0; i < 4; i++)
                    {
                        short rawIdx = f.GetVertexAt(i);
                        if (rawIdx == 0) continue;
                        int vIdx = Math.Abs(rawIdx) - 1;
                        if (vIdx >= 0 && vIdx < vertexCount) faceVerts.Add(baseIdx + vIdx);
                    }
                    for (int i = 1; i + 1 < faceVerts.Count; i++)
                    {
                        indices.Add(faceVerts[0]);
                        indices.Add(faceVerts[i]);
                        indices.Add(faceVerts[i + 1]);
                    }
                }
            }
        }

        private static bool TryExtrude2DLine(
            Line line,
            Matrix3d transform,
            double unitScale,
            ushort kind,
            double defaultThickness,
            double defaultHeight,
            List<float> vertices,
            List<int> indices,
            Dictionary<string, string> meta)
        {
            if (kind != ArvelaBinaryConstants.KindWall &&
                kind != ArvelaBinaryConstants.KindColumn &&
                kind != ArvelaBinaryConstants.KindBeam)
            {
                return false;
            }

            Point3d p1 = line.StartPoint.TransformBy(transform);
            Point3d p2 = line.EndPoint.TransformBy(transform);
            double x1 = p1.X * unitScale, y1 = p1.Y * unitScale, z1 = p1.Z * unitScale;
            double x2 = p2.X * unitScale, y2 = p2.Y * unitScale;
            return AppendWallSegmentPrism(x1, y1, x2, y2, z1, defaultThickness, defaultHeight, vertices, indices, meta);
        }

        private static bool TryExtrude2DPolyline(
            Polyline poly,
            Matrix3d transform,
            double unitScale,
            ushort kind,
            double defaultThickness,
            double defaultHeight,
            List<float> vertices,
            List<int> indices,
            Dictionary<string, string> meta)
        {
            if (poly.NumberOfVertices < 2) return false;
            if (kind != ArvelaBinaryConstants.KindWall &&
                kind != ArvelaBinaryConstants.KindColumn &&
                kind != ArvelaBinaryConstants.KindFloor &&
                kind != ArvelaBinaryConstants.KindRoof)
            {
                return false;
            }

            double thickness = poly.ConstantWidth > 1e-4
                ? poly.ConstantWidth * unitScale
                : defaultThickness;

            bool any = false;
            int segCount = poly.Closed ? poly.NumberOfVertices : poly.NumberOfVertices - 1;
            for (int i = 0; i < segCount; i++)
            {
                Point3d p1 = poly.GetPoint3dAt(i).TransformBy(transform);
                Point3d p2 = poly.GetPoint3dAt((i + 1) % poly.NumberOfVertices).TransformBy(transform);
                double height = (kind == ArvelaBinaryConstants.KindFloor || kind == ArvelaBinaryConstants.KindRoof)
                    ? 0.20
                    : defaultHeight;
                if (AppendWallSegmentPrism(
                    p1.X * unitScale,
                    p1.Y * unitScale,
                    p2.X * unitScale,
                    p2.Y * unitScale,
                    p1.Z * unitScale,
                    thickness,
                    height,
                    vertices,
                    indices,
                    i == 0 ? meta : null))
                {
                    any = true;
                }
            }
            return any;
        }

        private static bool TryEmitBlockAsOpening(
            BlockReference blockRef,
            BlockTableRecord btr,
            Matrix3d transform,
            double unitScale,
            long defaultLevelId,
            string layer,
            ushort kind,
            ref long nextSyntheticId,
            out BinaryElementRecord record)
        {
            record = new BinaryElementRecord();
            try
            {
                Extents3d ext = blockRef.GeometricExtents;
                double minX = ext.MinPoint.X * unitScale;
                double minY = ext.MinPoint.Y * unitScale;
                double minZ = ext.MinPoint.Z * unitScale;
                double maxX = ext.MaxPoint.X * unitScale;
                double maxY = ext.MaxPoint.Y * unitScale;
                double maxZ = Math.Max(minZ + (kind == ArvelaBinaryConstants.KindDoor ? 2.1 : 1.4), ext.MaxPoint.Z * unitScale);

                double width = Math.Max(0.6, Math.Max(maxX - minX, maxY - minY));
                double height = maxZ - minZ;

                var verts = new List<float>();
                var inds = new List<int>();
                AppendBoxMesh(minX, minY, minZ, maxX, maxY, maxZ, verts, inds);

                record = new BinaryElementRecord
                {
                    Id = nextSyntheticId++,
                    Kind = kind,
                    Name = btr.Name,
                    Revision = 1,
                    LevelId = defaultLevelId,
                    PosX = (minX + maxX) * 0.5,
                    PosY = (minY + maxY) * 0.5,
                    PosZ = minZ,
                    Width = width,
                    Depth = Math.Max(0.15, Math.Min(maxX - minX, maxY - minY)),
                    Height = height,
                    Vertices = verts.ToArray(),
                    Indices = inds.ToArray(),
                    Metadata = new Dictionary<string, string>
                    {
                        ["layer"] = layer,
                        ["family_name"] = btr.Name,
                        ["width_meters"] = width.ToString("F3", CultureInfo.InvariantCulture),
                        ["height_meters"] = height.ToString("F3", CultureInfo.InvariantCulture),
                        ["source"] = "autocad",
                    },
                };
                return true;
            }
            catch
            {
                return false;
            }
        }

        private static bool AppendWallSegmentPrism(
            double x1,
            double y1,
            double x2,
            double y2,
            double zBase,
            double thickness,
            double height,
            List<float> vertices,
            List<int> indices,
            Dictionary<string, string>? meta)
        {
            double dx = x2 - x1;
            double dy = y2 - y1;
            double len = Math.Sqrt(dx * dx + dy * dy);
            if (len < 0.02) return false;

            double nx = (-dy / len) * (thickness * 0.5);
            double ny = (dx / len) * (thickness * 0.5);

            if (meta != null)
            {
                meta["start_x"] = x1.ToString("F4", CultureInfo.InvariantCulture);
                meta["start_y"] = y1.ToString("F4", CultureInfo.InvariantCulture);
                meta["end_x"] = x2.ToString("F4", CultureInfo.InvariantCulture);
                meta["end_y"] = y2.ToString("F4", CultureInfo.InvariantCulture);
                meta["thickness_meters"] = thickness.ToString("F3", CultureInfo.InvariantCulture);
            }

            double zTop = zBase + height;
            int baseIdx = vertices.Count / 3;
            double[] p =
            {
                x1 + nx, y1 + ny, zBase,
                x2 + nx, y2 + ny, zBase,
                x2 - nx, y2 - ny, zBase,
                x1 - nx, y1 - ny, zBase,
                x1 + nx, y1 + ny, zTop,
                x2 + nx, y2 + ny, zTop,
                x2 - nx, y2 - ny, zTop,
                x1 - nx, y1 - ny, zTop,
            };
            for (int i = 0; i < p.Length; i++) vertices.Add((float)p[i]);

            int[] boxTris =
            {
                0, 2, 1, 0, 3, 2,
                4, 5, 6, 4, 6, 7,
                0, 1, 5, 0, 5, 4,
                1, 2, 6, 1, 6, 5,
                2, 3, 7, 2, 7, 6,
                3, 0, 4, 3, 4, 7,
            };
            foreach (int t in boxTris) indices.Add(baseIdx + t);
            return true;
        }

        private static void AppendBoxMesh(
            double minX, double minY, double minZ,
            double maxX, double maxY, double maxZ,
            List<float> vertices, List<int> indices)
        {
            int baseIdx = vertices.Count / 3;
            double[] p =
            {
                minX, minY, minZ,
                maxX, minY, minZ,
                maxX, maxY, minZ,
                minX, maxY, minZ,
                minX, minY, maxZ,
                maxX, minY, maxZ,
                maxX, maxY, maxZ,
                minX, maxY, maxZ,
            };
            for (int i = 0; i < p.Length; i++) vertices.Add((float)p[i]);
            int[] boxTris =
            {
                0, 2, 1, 0, 3, 2,
                4, 5, 6, 4, 6, 7,
                0, 1, 5, 0, 5, 4,
                1, 2, 6, 1, 6, 5,
                2, 3, 7, 2, 7, 6,
                3, 0, 4, 3, 4, 7,
            };
            foreach (int t in boxTris) indices.Add(baseIdx + t);
        }

        private static void ComputeBounds(
            List<float> vertices,
            out double minX, out double minY, out double minZ,
            out double maxX, out double maxY, out double maxZ)
        {
            minX = minY = minZ = double.PositiveInfinity;
            maxX = maxY = maxZ = double.NegativeInfinity;
            for (int i = 0; i + 2 < vertices.Count; i += 3)
            {
                double x = vertices[i], y = vertices[i + 1], z = vertices[i + 2];
                if (x < minX) minX = x; if (x > maxX) maxX = x;
                if (y < minY) minY = y; if (y > maxY) maxY = y;
                if (z < minZ) minZ = z; if (z > maxZ) maxZ = z;
            }
        }

        private static string ResolveColorHex(
            Transaction tr,
            LayerTable layerTable,
            Entity entity,
            string layerName)
        {
            try
            {
                System.Drawing.Color c = entity.Color.ColorValue;
                if (entity.Color.IsByLayer && layerTable.Has(layerName))
                {
                    var ltr = tr.GetObject(layerTable[layerName], OpenMode.ForRead) as LayerTableRecord;
                    if (ltr != null) c = ltr.Color.ColorValue;
                }
                return $"#{c.R:X2}{c.G:X2}{c.B:X2}";
            }
            catch
            {
                return "#CBD5E1";
            }
        }

        public static ushort ClassifyLayerKind(string? layerName, string? entityHint)
        {
            string l = (layerName ?? string.Empty).Trim().ToLowerInvariant();
            if (l.Contains("wall") || l.Contains("devor") || l.Contains("stena")) return ArvelaBinaryConstants.KindWall;
            if (l.Contains("door") || l.Contains("eshik") || l.Contains("dver")) return ArvelaBinaryConstants.KindDoor;
            if (l.Contains("win") || l.Contains("glaz") || l.Contains("deraza") || l.Contains("okno")) return ArvelaBinaryConstants.KindWindow;
            if (l.Contains("col") || l.Contains("ustun") || l.Contains("kolon")) return ArvelaBinaryConstants.KindColumn;
            if (l.Contains("beam") || l.Contains("balka") || l.Contains("to'sin")) return ArvelaBinaryConstants.KindBeam;
            if (l.Contains("stair") || l.Contains("zina") || l.Contains("lestn")) return ArvelaBinaryConstants.KindStair;
            if (l.Contains("roof") || l.Contains("tom") || l.Contains("krov")) return ArvelaBinaryConstants.KindRoof;
            if (l.Contains("floor") || l.Contains("slab") || l.Contains("pol")) return ArvelaBinaryConstants.KindFloor;
            if (l.Contains("ceil") || l.Contains("potol") || l.Contains("shift")) return ArvelaBinaryConstants.KindCeiling;
            if (l.Contains("room") || l.Contains("xona")) return ArvelaBinaryConstants.KindRoom;
            return ArvelaBinaryConstants.KindProxy;
        }

        public static double UnitScaleToMeters(UnitsValue units) => units switch
        {
            UnitsValue.Millimeters => 0.001,
            UnitsValue.Centimeters => 0.01,
            UnitsValue.Decimeters => 0.1,
            UnitsValue.Meters => 1.0,
            UnitsValue.Kilometers => 1000.0,
            UnitsValue.Inches => 0.0254,
            UnitsValue.Feet => 0.3048,
            UnitsValue.Yards => 0.9144,
            UnitsValue.Miles => 1609.344,
            _ => 0.001,
        };
    }
}
