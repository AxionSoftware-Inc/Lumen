using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Autodesk.Revit.DB;
using Autodesk.Revit.DB.Electrical;
using Autodesk.Revit.DB.Mechanical;
using Autodesk.Revit.DB.Plumbing;
using Autodesk.Revit.DB.Structure;

namespace ArvelaRevitExporter
{
    public class ImportSummary
    {
        public int CreatedNativeWalls { get; set; }
        public int CreatedNativeFloors { get; set; }
        public int CreatedNativeOpenings { get; set; }
        public int CreatedNativeColumns { get; set; }
        public int CreatedNativeMepCurves { get; set; }
        public int CreatedNativeFamilies { get; set; }
        public int CreatedSheets { get; set; }
        public int CreatedDirectShapes { get; set; }
        public int UpdatedElements { get; set; }
        public int DeletedElements { get; set; }
        public int ExistingMatched { get; set; }
        public int LevelCount { get; set; }
        public int CreatedNativeCount =>
            CreatedNativeWalls + CreatedNativeFloors + CreatedNativeOpenings +
            CreatedNativeColumns + CreatedNativeMepCurves + CreatedNativeFamilies + CreatedSheets;
        public int CreatedCount => CreatedNativeCount + CreatedDirectShapes;
        public List<string> Messages { get; set; } = new List<string>();
    }

    /// <summary>
    /// Planshetdan (Kanso / Arvela BIM) qaytgan binary yoki paket loyihani Revit ichiga
    /// haqiqiy parametrik BIM elementlari (Wall, Floor, Door, Window, Column, FamilyInstance,
    /// Pipe, Duct, CableTray, Conduit, ViewSheet), Diff Update/Delete va DirectShape fallback
    /// sifatida qabul qiluvchi ikki tomonlama (Bidirectional Parametric Sync) import mexanizmi.
    /// </summary>
    public static class RevitModelImporter
    {
        public const double MetersToFeet = 1.0 / 0.3048;

        private static readonly HashSet<string> _nonGeometryProxyTypes = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "grid", "room", "floor_plan", "section", "elevation", "view_3d", "schedule"
        };

        public static ImportSummary ImportProject(Document doc, BinaryProjectDocument project)
        {
            var summary = new ImportSummary();
            var importRecords = new List<BinaryElementRecord>(project.Elements);
            var symbols = project.Symbols.ToDictionary(s => s.SymbolId);
            foreach (var inst in project.SymbolInstances)
            {
                if (!symbols.TryGetValue(inst.SymbolId, out var symbol))
                {
                    summary.Messages.Add($"Symbol #{inst.SymbolId} topilmadi; element #{inst.Id} o'tkazib yuborildi.");
                    continue;
                }
                var vertices = new float[symbol.Vertices.Length];
                var m = inst.Transform3x4;
                if (m.Length != 12 || symbol.Vertices.Length % 3 != 0)
                {
                    summary.Messages.Add($"Element #{inst.Id} transformi noto'g'ri.");
                    continue;
                }
                for (int i = 0; i < vertices.Length; i += 3)
                {
                    float x = symbol.Vertices[i], y = symbol.Vertices[i + 1], z = symbol.Vertices[i + 2];
                    vertices[i] = m[0] * x + m[1] * y + m[2] * z + m[3];
                    vertices[i + 1] = m[4] * x + m[5] * y + m[6] * z + m[7];
                    vertices[i + 2] = m[8] * x + m[9] * y + m[10] * z + m[11];
                }
                importRecords.Add(new BinaryElementRecord
                {
                    Id = inst.Id, Kind = inst.Kind, Name = inst.Name, Revision = inst.Revision,
                    LevelId = inst.LevelId, PosX = inst.PosX, PosY = inst.PosY,
                    PosZ = inst.PosZ, Width = inst.Width, Depth = inst.Depth, Height = inst.Height,
                    Vertices = vertices, Indices = symbol.Indices,
                    Metadata = new Dictionary<string, string>(inst.Metadata)
                });
            }

            using var tx = new Transaction(doc, "Kanso BIM Ikki Tomonlama Sinxronizatsiya");
            tx.Start();

            try
            {
                // 1. Qavatlar (Levels) ni sinxronlash
                var existingLevels = new Dictionary<string, Level>(StringComparer.OrdinalIgnoreCase);
                foreach (Level l in new FilteredElementCollector(doc).OfClass(typeof(Level)).Cast<Level>())
                {
                    if (!existingLevels.ContainsKey(l.Name)) existingLevels[l.Name] = l;
                }

                var levelMap = new Dictionary<long, ElementId>();
                ElementId fallbackLevelId = existingLevels.Values.FirstOrDefault()?.Id ?? ElementId.InvalidElementId;

                foreach (var lvl in project.Levels)
                {
                    if (existingLevels.TryGetValue(lvl.Name, out var existingLvl))
                    {
                        levelMap[lvl.Id] = existingLvl.Id;
                    }
                    else
                    {
                        try
                        {
                            double elevationFeet = lvl.Elevation * MetersToFeet;
                            Level newLvl = Level.Create(doc, elevationFeet);
                            newLvl.Name = lvl.Name;
                            existingLevels[lvl.Name] = newLvl;
                            levelMap[lvl.Id] = newLvl.Id;
                            summary.LevelCount++;
                        }
                        catch (Exception ex)
                        {
                            levelMap[lvl.Id] = fallbackLevelId;
                            summary.Messages.Add($"Qavat '{lvl.Name}' yaratilmadi: {ex.Message}");
                        }
                    }
                }

                // 2. Mavjud Revit elementlarini tezkor indekslash (Diff, Update & Delete)
                var existingElementIds = new HashSet<long>(
                    new FilteredElementCollector(doc)
                        .WhereElementIsNotElementType()
                        .ToElementIds()
                        .Select(id => id.GetId())
                );

                var existingWalls = new FilteredElementCollector(doc)
                    .OfClass(typeof(Wall))
                    .Cast<Wall>()
                    .ToList();

                var existingSheetNumbers = new HashSet<string>(
                    new FilteredElementCollector(doc)
                        .OfClass(typeof(ViewSheet))
                        .Cast<ViewSheet>()
                        .Select(s => s.SheetNumber ?? string.Empty),
                    StringComparer.OrdinalIgnoreCase
                );

                var categoryMap = new Dictionary<ushort, ElementId>
                {
                    { ArvelaBinaryConstants.KindWall, RevitCompat.ToCategoryId(BuiltInCategory.OST_Walls) },
                    { ArvelaBinaryConstants.KindDoor, RevitCompat.ToCategoryId(BuiltInCategory.OST_Doors) },
                    { ArvelaBinaryConstants.KindWindow, RevitCompat.ToCategoryId(BuiltInCategory.OST_Windows) },
                    { ArvelaBinaryConstants.KindFloor, RevitCompat.ToCategoryId(BuiltInCategory.OST_Floors) },
                    { ArvelaBinaryConstants.KindRoof, RevitCompat.ToCategoryId(BuiltInCategory.OST_Roofs) },
                    { ArvelaBinaryConstants.KindColumn, RevitCompat.ToCategoryId(BuiltInCategory.OST_Columns) },
                    { ArvelaBinaryConstants.KindBeam, RevitCompat.ToCategoryId(BuiltInCategory.OST_StructuralFraming) },
                    { ArvelaBinaryConstants.KindStair, RevitCompat.ToCategoryId(BuiltInCategory.OST_Stairs) },
                    { ArvelaBinaryConstants.KindCeiling, RevitCompat.ToCategoryId(BuiltInCategory.OST_Ceilings) },
                    { ArvelaBinaryConstants.KindProxy, RevitCompat.ToCategoryId(BuiltInCategory.OST_GenericModel) }
                };

                var defaultCatId = RevitCompat.ToCategoryId(BuiltInCategory.OST_GenericModel);

                foreach (var record in importRecords)
                {
                    string arvelaType = record.Metadata.TryGetValue("arvela_type", out var atVal)
                        ? (atVal ?? string.Empty).Trim().ToLowerInvariant()
                        : string.Empty;

                    // Sheetlar (ViewSheet) ni Revitga yaratish
                    if (arvelaType == "sheet")
                    {
                        if (TryCreateMissingSheet(doc, record, existingSheetNumbers))
                        {
                            summary.CreatedSheets++;
                        }
                        else
                        {
                            summary.ExistingMatched++;
                        }
                        continue;
                    }

                    // Geometriyasiz view/grid/room proxy larni DirectShape ga aylantirmaslik
                    if (_nonGeometryProxyTypes.Contains(arvelaType))
                    {
                        continue;
                    }

                    // 3. Diff, Update & Delete: Revitdan borgan element (revit_id)
                    if (record.Metadata.TryGetValue("revit_id", out var revitIdStr) &&
                        long.TryParse(revitIdStr, out var origRevitId) &&
                        existingElementIds.Contains(origRevitId))
                    {
                        Element? existingElem = doc.GetElement(RevitCompat.ToElementId(origRevitId));
                        if (existingElem != null)
                        {
                            if (!record.Metadata.TryGetValue("revit_unique_id", out var expectedUniqueId) ||
                                !string.Equals(existingElem.UniqueId, expectedUniqueId, StringComparison.Ordinal))
                            {
                                summary.Messages.Add($"Element #{record.Id}: Revit UniqueId mos kelmadi; o'zgartirish o'tkazib yuborildi.");
                                continue;
                            }
                            if (record.Metadata.TryGetValue("deleted", out var delVal) &&
                                string.Equals(delVal, "true", StringComparison.OrdinalIgnoreCase))
                            {
                                try
                                {
                                    doc.Delete(existingElem.Id);
                                    existingElementIds.Remove(origRevitId);
                                    summary.DeletedElements++;
                                }
                                catch (Exception ex)
                                {
                                    summary.Messages.Add($"Element #{record.Id} o'chirilmadi: {ex.Message}");
                                }
                                continue;
                            }

                            if (TryUpdateExistingElement(existingElem, record, ResolveLevelElevationFeet(project, levelMap, existingLevels, record.LevelId), summary))
                            {
                                summary.UpdatedElements++;
                            }
                            else
                            {
                                summary.ExistingMatched++;
                            }
                            continue;
                        }
                    }

                    // Agar o'chirilgan yangi element bo'lsa, yaratmaymiz
                    if (record.Metadata.TryGetValue("deleted", out var delNew) &&
                        string.Equals(delNew, "true", StringComparison.OrdinalIgnoreCase))
                    {
                        continue;
                    }

                    // Qavat va balandlikni aniqlash
                    double levelElevMeters = 0.0;
                    ElementId targetLevelId = fallbackLevelId;
                    if (levelMap.TryGetValue(record.LevelId, out var mappedId))
                    {
                        targetLevelId = mappedId;
                        var matchedElevation = project.Levels
                            .Where(l => l.Id == record.LevelId)
                            .Select(l => (double?)l.Elevation)
                            .FirstOrDefault();
                        if (matchedElevation.HasValue) levelElevMeters = matchedElevation.Value;
                    }
                    else
                    {
                        var firstLvl = existingLevels.Values.FirstOrDefault();
                        if (firstLvl != null)
                        {
                            targetLevelId = firstLvl.Id;
                            levelElevMeters = firstLvl.Elevation / MetersToFeet;
                        }
                    }
                    double levelElevFeet = levelElevMeters * MetersToFeet;
                    Level? targetLevel = doc.GetElement(targetLevelId) as Level;

                    // 4. Native BIM elementlar yaratish
                    if (record.Kind == ArvelaBinaryConstants.KindWall)
                    {
                        Wall? createdWall = TryCreateNativeWall(doc, record, targetLevelId, levelElevFeet);
                        if (createdWall != null)
                        {
                            existingWalls.Add(createdWall);
                            summary.CreatedNativeWalls++;
                            continue;
                        }
                    }
                    else if (record.Kind == ArvelaBinaryConstants.KindDoor || record.Kind == ArvelaBinaryConstants.KindWindow)
                    {
                        if (targetLevel != null && TryCreateNativeHostedOpening(doc, record, targetLevel, levelElevFeet, existingWalls))
                        {
                            summary.CreatedNativeOpenings++;
                            continue;
                        }
                    }
                    else if (record.Kind == ArvelaBinaryConstants.KindFloor)
                    {
                        if (TryCreateNativeFloor(doc, record, targetLevelId))
                        {
                            summary.CreatedNativeFloors++;
                            continue;
                        }
                    }
                    else if (record.Kind == ArvelaBinaryConstants.KindColumn)
                    {
                        if (targetLevel != null && TryCreateNativeColumn(doc, record, targetLevel, levelElevFeet))
                        {
                            summary.CreatedNativeColumns++;
                            continue;
                        }
                    }
                    else
                    {
                        // MEP Curve (Pipe, Duct, CableTray, Conduit)
                        if (TryCreateNativeMepCurve(doc, record, targetLevelId, levelElevFeet))
                        {
                            summary.CreatedNativeMepCurves++;
                            continue;
                        }
                        // Umumiy FamilyInstance (Furniture, Plumbing, Mechanical, Electrical, Lighting)
                        if (targetLevel != null && TryCreateNativeFamilyInstance(doc, record, targetLevel, levelElevFeet))
                        {
                            summary.CreatedNativeFamilies++;
                            continue;
                        }
                    }

                    // 5. DirectShape 3D Geometriya (Fallback)
                    if (record.Vertices == null || record.Vertices.Length < 9 ||
                        record.Indices == null || record.Indices.Length < 3)
                    {
                        summary.Messages.Add($"Element #{record.Id}: native element ham, 3D geometriya ham yaratilmadi.");
                        continue;
                    }

                    try
                    {
                        ElementId catId = ResolveDirectShapeCategoryId(record, categoryMap, defaultCatId);

                        var builder = new TessellatedShapeBuilder
                        {
                            Target = TessellatedShapeBuilderTarget.AnyGeometry,
                            Fallback = TessellatedShapeBuilderFallback.Mesh
                        };

                        builder.OpenConnectedFaceSet(false);

                        for (int t = 0; t < record.Indices.Length; t += 3)
                        {
                            int i0 = record.Indices[t] * 3;
                            int i1 = record.Indices[t + 1] * 3;
                            int i2 = record.Indices[t + 2] * 3;

                            if (i0 + 2 >= record.Vertices.Length ||
                                i1 + 2 >= record.Vertices.Length ||
                                i2 + 2 >= record.Vertices.Length)
                            {
                                continue;
                            }

                            XYZ p0 = new XYZ(
                                record.Vertices[i0] * MetersToFeet,
                                record.Vertices[i0 + 1] * MetersToFeet,
                                (record.Vertices[i0 + 2] + levelElevMeters) * MetersToFeet
                            );
                            XYZ p1 = new XYZ(
                                record.Vertices[i1] * MetersToFeet,
                                record.Vertices[i1 + 1] * MetersToFeet,
                                (record.Vertices[i1 + 2] + levelElevMeters) * MetersToFeet
                            );
                            XYZ p2 = new XYZ(
                                record.Vertices[i2] * MetersToFeet,
                                record.Vertices[i2 + 1] * MetersToFeet,
                                (record.Vertices[i2 + 2] + levelElevMeters) * MetersToFeet
                            );

                            if (p0.DistanceTo(p1) > 0.001 && p1.DistanceTo(p2) > 0.001 && p2.DistanceTo(p0) > 0.001)
                            {
                                builder.AddFace(new TessellatedFace(new List<XYZ> { p0, p1, p2 }, ElementId.InvalidElementId));
                            }
                        }

                        builder.CloseConnectedFaceSet();
                        builder.Build();

                        var buildResult = builder.GetBuildResult();
                        var geomObjects = buildResult.GetGeometricalObjects();

                        if (geomObjects != null && geomObjects.Count > 0)
                        {
                            DirectShape ds = DirectShape.CreateElement(doc, catId);
                            ds.SetShape(geomObjects);
                            if (!string.IsNullOrEmpty(record.Name))
                            {
                                ds.Name = record.Name;
                            }

                            var commentParam = ds.LookupParameter("Comments");
                            if (commentParam != null && !commentParam.IsReadOnly)
                            {
                                commentParam.Set($"Kanso BIM (ID: #{record.Id})");
                            }

                            summary.CreatedDirectShapes++;
                        }
                    }
                    catch (Exception ex)
                    {
                        summary.Messages.Add($"Element #{record.Id} importida ogohlantirish: {ex.Message}");
                    }
                }

                if (tx.Commit() != TransactionStatus.Committed)
                    throw new InvalidOperationException("Revit import tranzaksiyasini yakunlay olmadi.");
            }
            catch (Exception ex)
            {
                if (tx.GetStatus() == TransactionStatus.Started) tx.RollBack();
                summary.Messages.Add($"Import xatoligi: {ex.Message}");
                throw;
            }

            return summary;
        }

        private static double ResolveLevelElevationFeet(
            BinaryProjectDocument project,
            Dictionary<long, ElementId> levelMap,
            Dictionary<string, Level> existingLevels,
            long recordLevelId)
        {
            var matchedElevation = project.Levels
                .Where(l => l.Id == recordLevelId)
                .Select(l => (double?)l.Elevation)
                .FirstOrDefault();
            if (matchedElevation.HasValue) return matchedElevation.Value * MetersToFeet;
            return existingLevels.Values.FirstOrDefault()?.Elevation ?? 0.0;
        }

        private static bool TryUpdateExistingElement(Element elem, BinaryElementRecord record, double levelElevFeet, ImportSummary summary)
        {
            bool changed = false;
            try
            {
                if (elem is Wall wall && wall.Location is LocationCurve wallCurve)
                {
                    if (TryParseAxisPoints(record, levelElevFeet, out XYZ p0, out XYZ p1) &&
                        wallCurve.Curve is Line existingLine)
                    {
                        XYZ ep0 = existingLine.GetEndPoint(0);
                        XYZ ep1 = existingLine.GetEndPoint(1);
                        if (ep0.DistanceTo(p0) > 0.02 || ep1.DistanceTo(p1) > 0.02)
                        {
                            wallCurve.Curve = Line.CreateBound(p0, p1);
                            changed = true;
                        }
                    }
                    if (record.Height > 0.1)
                    {
                        var hParam = wall.get_Parameter(BuiltInParameter.WALL_USER_HEIGHT_PARAM);
                        double targetH = record.Height * MetersToFeet;
                        if (hParam != null && !hParam.IsReadOnly && Math.Abs(hParam.AsDouble() - targetH) > 0.02)
                        {
                            hParam.Set(targetH);
                            changed = true;
                        }
                    }
                }
                else if (elem is MEPCurve mepCurve && mepCurve.Location is LocationCurve mepLoc)
                {
                    if (TryParseAxisPoints(record, levelElevFeet, out XYZ p0, out XYZ p1) &&
                        mepLoc.Curve is Line existingLine)
                    {
                        if (existingLine.GetEndPoint(0).DistanceTo(p0) > 0.02 ||
                            existingLine.GetEndPoint(1).DistanceTo(p1) > 0.02)
                        {
                            mepLoc.Curve = Line.CreateBound(p0, p1);
                            changed = true;
                        }
                    }
                }
                else if (elem is DirectShape directShape &&
                         TryBuildMeshGeometry(record, levelElevFeet, out var geometry))
                {
                    directShape.SetShape(geometry);
                    changed = true;
                }
                else if (elem.Location is LocationPoint lp && (Math.Abs(record.PosX) > 1e-5 || Math.Abs(record.PosY) > 1e-5))
                {
                    XYZ target = new XYZ(record.PosX * MetersToFeet, record.PosY * MetersToFeet, lp.Point.Z);
                    XYZ delta = target - lp.Point;
                    if (delta.GetLength() > 0.02)
                    {
                        ElementTransformUtils.MoveElement(elem.Document, elem.Id, delta);
                        changed = true;
                    }
                }

                if (!string.IsNullOrWhiteSpace(record.Name))
                {
                    var mark = elem.get_Parameter(BuiltInParameter.ALL_MODEL_MARK);
                    if (mark != null && !mark.IsReadOnly && mark.AsString() != record.Name)
                    {
                        mark.Set(record.Name);
                        changed = true;
                    }
                }
            }
            catch (Exception ex)
            {
                summary.Messages.Add($"Element #{record.Id} yangilanmadi: {ex.Message}");
            }
            return changed;
        }

        private static bool TryBuildMeshGeometry(BinaryElementRecord record, double levelElevFeet, out IList<GeometryObject> geometry)
        {
            geometry = new List<GeometryObject>();
            if (record.Vertices == null || record.Indices == null ||
                record.Vertices.Length % 3 != 0 || record.Indices.Length % 3 != 0)
                return false;
            var builder = new TessellatedShapeBuilder
            {
                Target = TessellatedShapeBuilderTarget.AnyGeometry,
                Fallback = TessellatedShapeBuilderFallback.Mesh
            };
            builder.OpenConnectedFaceSet(false);
            int faceCount = 0;
            for (int i = 0; i < record.Indices.Length; i += 3)
            {
                int a = record.Indices[i], b = record.Indices[i + 1], c = record.Indices[i + 2];
                int vertexCount = record.Vertices.Length / 3;
                if (a < 0 || b < 0 || c < 0 || a >= vertexCount || b >= vertexCount || c >= vertexCount)
                    continue;
                XYZ Point(int index) => new XYZ(
                    record.Vertices[index * 3] * MetersToFeet,
                    record.Vertices[index * 3 + 1] * MetersToFeet,
                    record.Vertices[index * 3 + 2] * MetersToFeet + levelElevFeet);
                XYZ p0 = Point(a), p1 = Point(b), p2 = Point(c);
                if (p0.DistanceTo(p1) < 0.001 || p1.DistanceTo(p2) < 0.001 || p2.DistanceTo(p0) < 0.001)
                    continue;
                builder.AddFace(new TessellatedFace(new List<XYZ> { p0, p1, p2 }, ElementId.InvalidElementId));
                faceCount++;
            }
            builder.CloseConnectedFaceSet();
            if (faceCount == 0) return false;
            builder.Build();
            geometry = builder.GetBuildResult().GetGeometricalObjects();
            return geometry.Count > 0;
        }

        private static bool TryParseAxisPoints(BinaryElementRecord record, double levelElevFeet, out XYZ p0, out XYZ p1)
        {
            p0 = XYZ.Zero;
            p1 = XYZ.Zero;
            if (!record.Metadata.TryGetValue("axis_start_x", out var sxStr) ||
                !record.Metadata.TryGetValue("axis_start_y", out var syStr) ||
                !record.Metadata.TryGetValue("axis_end_x", out var exStr) ||
                !record.Metadata.TryGetValue("axis_end_y", out var eyStr))
            {
                return false;
            }
            if (!double.TryParse(sxStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double sx) ||
                !double.TryParse(syStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double sy) ||
                !double.TryParse(exStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double ex) ||
                !double.TryParse(eyStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double ey))
            {
                return false;
            }

            double sz = levelElevFeet;
            double ez = levelElevFeet;
            if (record.Metadata.TryGetValue("axis_start_z", out var szStr) &&
                double.TryParse(szStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double szM))
            {
                sz = szM * MetersToFeet;
            }
            if (record.Metadata.TryGetValue("axis_end_z", out var ezStr) &&
                double.TryParse(ezStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double ezM))
            {
                ez = ezM * MetersToFeet;
            }

            p0 = new XYZ(sx * MetersToFeet, sy * MetersToFeet, sz);
            p1 = new XYZ(ex * MetersToFeet, ey * MetersToFeet, ez);
            return p0.DistanceTo(p1) >= 0.05;
        }

        private static Wall? TryCreateNativeWall(Document doc, BinaryElementRecord record, ElementId targetLevelId, double levelElevFeet)
        {
            try
            {
                double heightMeters = record.Height > 0.1 ? record.Height : 3.0;
                double thicknessMeters = record.Width > 0.05 ? record.Width : 0.2;

                if (!TryParseAxisPoints(record, levelElevFeet, out XYZ p0, out XYZ p1))
                {
                    double startX, startY, endX, endY;
                    if (record.Width >= record.Depth)
                    {
                        startX = record.PosX - record.Width * 0.5;
                        endX = record.PosX + record.Width * 0.5;
                        startY = record.PosY;
                        endY = record.PosY;
                    }
                    else
                    {
                        startX = record.PosX;
                        endX = record.PosX;
                        startY = record.PosY - record.Depth * 0.5;
                        endY = record.PosY + record.Depth * 0.5;
                    }
                    p0 = new XYZ(startX * MetersToFeet, startY * MetersToFeet, levelElevFeet);
                    p1 = new XYZ(endX * MetersToFeet, endY * MetersToFeet, levelElevFeet);
                }

                if (p0.DistanceTo(p1) < 0.05) return null;

                WallType? wallType = GetBestWallType(doc, thicknessMeters * MetersToFeet, record);
                if (wallType == null) return null;

                Curve curve = Line.CreateBound(p0, p1);
                double heightFeet = heightMeters * MetersToFeet;

                Wall wall = Wall.Create(doc, curve, wallType.Id, targetLevelId, heightFeet, 0.0, false, false);
                if (wall != null)
                {
                    ApplyStandardInstanceMetadata(wall, record);
                    return wall;
                }
            }
            catch { }

            return null;
        }

        private static bool TryCreateNativeHostedOpening(
            Document doc,
            BinaryElementRecord record,
            Level targetLevel,
            double levelElevFeet,
            List<Wall> existingWalls)
        {
            try
            {
                BuiltInCategory bic = record.Kind == ArvelaBinaryConstants.KindDoor
                    ? BuiltInCategory.OST_Doors
                    : BuiltInCategory.OST_Windows;

                FamilySymbol? symbol = FindBestFamilySymbol(doc, bic, record);
                if (symbol == null) return false;
                if (!symbol.IsActive) symbol.Activate();

                XYZ pt = new XYZ(record.PosX * MetersToFeet, record.PosY * MetersToFeet, levelElevFeet);
                Wall? hostWall = null;
                double bestDist = 5.0; // ~1.5 m tolerance
                foreach (var w in existingWalls)
                {
                    if (w.Location is LocationCurve lc && lc.Curve != null)
                    {
                        double d = lc.Curve.Distance(new XYZ(pt.X, pt.Y, lc.Curve.GetEndPoint(0).Z));
                        if (d < bestDist)
                        {
                            bestDist = d;
                            hostWall = w;
                        }
                    }
                }
                if (hostWall == null) return false;

                double sillFeet = record.Kind == ArvelaBinaryConstants.KindWindow ? 0.9 * MetersToFeet : 0.0;
                if (record.Metadata.TryGetValue("sill_height_m", out var shStr) &&
                    double.TryParse(shStr, NumberStyles.Float, CultureInfo.InvariantCulture, out double shM))
                {
                    sillFeet = shM * MetersToFeet;
                }
                XYZ insertPt = new XYZ(pt.X, pt.Y, levelElevFeet + sillFeet);
                FamilyInstance inst = doc.Create.NewFamilyInstance(insertPt, symbol, hostWall, targetLevel, StructuralType.NonStructural);
                if (inst != null)
                {
                    ApplyStandardInstanceMetadata(inst, record);
                    return true;
                }
            }
            catch { }
            return false;
        }

        private static bool TryCreateNativeFloor(Document doc, BinaryElementRecord record, ElementId targetLevelId)
        {
            try
            {
                var pts = new List<XYZ>();
                if (record.Metadata.TryGetValue("footprint_points", out var fpRaw) && !string.IsNullOrWhiteSpace(fpRaw))
                {
                    foreach (var pair in fpRaw.Split(';'))
                    {
                        var xy = pair.Split(',');
                        if (xy.Length >= 2 &&
                            double.TryParse(xy[0], NumberStyles.Float, CultureInfo.InvariantCulture, out double x) &&
                            double.TryParse(xy[1], NumberStyles.Float, CultureInfo.InvariantCulture, out double y))
                        {
                            pts.Add(new XYZ(x * MetersToFeet, y * MetersToFeet, 0));
                        }
                    }
                }

                if (pts.Count < 3 && record.Width > 0.1 && record.Depth > 0.1)
                {
                    double hw = record.Width * 0.5 * MetersToFeet;
                    double hd = record.Depth * 0.5 * MetersToFeet;
                    double cx = record.PosX * MetersToFeet;
                    double cy = record.PosY * MetersToFeet;
                    pts.Add(new XYZ(cx - hw, cy - hd, 0));
                    pts.Add(new XYZ(cx + hw, cy - hd, 0));
                    pts.Add(new XYZ(cx + hw, cy + hd, 0));
                    pts.Add(new XYZ(cx - hw, cy + hd, 0));
                }

                if (pts.Count < 3) return false;

                var loop = new CurveLoop();
                for (int i = 0; i < pts.Count; i++)
                {
                    XYZ a = pts[i];
                    XYZ b = pts[(i + 1) % pts.Count];
                    if (a.DistanceTo(b) < 0.01) continue;
                    loop.Append(Line.CreateBound(a, b));
                }
                if (loop.NumberOfCurves() < 3) return false;

                FloorType? floorType = GetBestFloorType(doc, record);
                if (floorType == null) return false;

#if REVIT2022_OR_GREATER || REVIT2024_OR_GREATER || REVIT2025_OR_GREATER
                Floor floor = Floor.Create(doc, new List<CurveLoop> { loop }, floorType.Id, targetLevelId);
#else
                var curveArray = new CurveArray();
                foreach (Curve c in loop) curveArray.Append(c);
                Floor floor = doc.Create.NewFloor(curveArray, floorType, doc.GetElement(targetLevelId) as Level, false);
#endif
                if (floor != null)
                {
                    ApplyStandardInstanceMetadata(floor, record);
                    return true;
                }
            }
            catch { }
            return false;
        }

        private static bool TryCreateNativeColumn(Document doc, BinaryElementRecord record, Level targetLevel, double levelElevFeet)
        {
            try
            {
                FamilySymbol? symbol = FindBestFamilySymbol(doc, BuiltInCategory.OST_StructuralColumns, record)
                    ?? FindBestFamilySymbol(doc, BuiltInCategory.OST_Columns, record);
                if (symbol == null) return false;
                if (!symbol.IsActive) symbol.Activate();

                XYZ pt = new XYZ(record.PosX * MetersToFeet, record.PosY * MetersToFeet, levelElevFeet);
                FamilyInstance col = doc.Create.NewFamilyInstance(pt, symbol, targetLevel, StructuralType.Column);
                if (col != null)
                {
                    ApplyStandardInstanceMetadata(col, record);
                    return true;
                }
            }
            catch { }
            return false;
        }

        private static bool TryCreateNativeMepCurve(Document doc, BinaryElementRecord record, ElementId targetLevelId, double levelElevFeet)
        {
            try
            {
                string cat = ResolveCategoryToken(record);
                if (string.IsNullOrEmpty(cat)) return false;

                if (!TryParseAxisPoints(record, levelElevFeet, out XYZ p0, out XYZ p1))
                {
                    return false;
                }

                if (cat.Contains("pipe"))
                {
                    var sysType = new FilteredElementCollector(doc).OfClass(typeof(PipingSystemType)).Cast<PipingSystemType>().FirstOrDefault();
                    var pipeType = new FilteredElementCollector(doc).OfClass(typeof(PipeType)).Cast<PipeType>().FirstOrDefault();
                    if (sysType != null && pipeType != null)
                    {
                        Pipe pipe = Pipe.Create(doc, sysType.Id, pipeType.Id, targetLevelId, p0, p1);
                        if (pipe != null) { ApplyStandardInstanceMetadata(pipe, record); return true; }
                    }
                }
                else if (cat.Contains("duct"))
                {
                    var sysType = new FilteredElementCollector(doc).OfClass(typeof(MechanicalSystemType)).Cast<MechanicalSystemType>().FirstOrDefault();
                    var ductType = new FilteredElementCollector(doc).OfClass(typeof(DuctType)).Cast<DuctType>().FirstOrDefault();
                    if (sysType != null && ductType != null)
                    {
                        Duct duct = Duct.Create(doc, sysType.Id, ductType.Id, targetLevelId, p0, p1);
                        if (duct != null) { ApplyStandardInstanceMetadata(duct, record); return true; }
                    }
                }
                else if (cat.Contains("cable tray") || cat.Contains("cable_tray") || cat.Contains("cabletray"))
                {
                    var trayType = new FilteredElementCollector(doc).OfClass(typeof(CableTrayType)).Cast<CableTrayType>().FirstOrDefault();
                    if (trayType != null)
                    {
                        CableTray tray = CableTray.Create(doc, trayType.Id, p0, p1, targetLevelId);
                        if (tray != null) { ApplyStandardInstanceMetadata(tray, record); return true; }
                    }
                }
                else if (cat.Contains("conduit"))
                {
                    var conduitType = new FilteredElementCollector(doc).OfClass(typeof(ConduitType)).Cast<ConduitType>().FirstOrDefault();
                    if (conduitType != null)
                    {
                        Conduit conduit = Conduit.Create(doc, conduitType.Id, p0, p1, targetLevelId);
                        if (conduit != null) { ApplyStandardInstanceMetadata(conduit, record); return true; }
                    }
                }
            }
            catch { }
            return false;
        }

        private static bool TryCreateNativeFamilyInstance(Document doc, BinaryElementRecord record, Level targetLevel, double levelElevFeet)
        {
            try
            {
                string cat = ResolveCategoryToken(record);
                BuiltInCategory? bic = cat switch
                {
                    var s when s.Contains("furniture") => BuiltInCategory.OST_Furniture,
                    var s when s.Contains("plumbing") => BuiltInCategory.OST_PlumbingFixtures,
                    var s when s.Contains("mechanical") => BuiltInCategory.OST_MechanicalEquipment,
                    var s when s.Contains("electrical equipment") => BuiltInCategory.OST_ElectricalEquipment,
                    var s when s.Contains("electrical fixture") => BuiltInCategory.OST_ElectricalFixtures,
                    var s when s.Contains("lighting fixture") => BuiltInCategory.OST_LightingFixtures,
                    var s when s.Contains("lighting device") => BuiltInCategory.OST_LightingDevices,
                    var s when s.Contains("air terminal") || s.Contains("duct terminal") => BuiltInCategory.OST_DuctTerminal,
                    var s when s.Contains("sprinkler") => BuiltInCategory.OST_Sprinklers,
                    _ => null
                };
                if (bic == null) return false;

                FamilySymbol? symbol = FindBestFamilySymbol(doc, bic.Value, record);
                if (symbol == null) return false;
                if (!symbol.IsActive) symbol.Activate();

                XYZ pt = new XYZ(record.PosX * MetersToFeet, record.PosY * MetersToFeet, levelElevFeet);
                FamilyInstance inst = doc.Create.NewFamilyInstance(pt, symbol, targetLevel, StructuralType.NonStructural);
                if (inst != null)
                {
                    ApplyStandardInstanceMetadata(inst, record);
                    return true;
                }
            }
            catch { }
            return false;
        }

        private static bool TryCreateMissingSheet(Document doc, BinaryElementRecord record, HashSet<string> existingSheetNumbers)
        {
            try
            {
                string sheetNumber = record.Metadata.TryGetValue("sheet_number", out var sn) ? sn.Trim() : string.Empty;
                string sheetName = record.Metadata.TryGetValue("sheet_name", out var sname) ? sname.Trim() : record.Name;
                if (string.IsNullOrEmpty(sheetNumber) || existingSheetNumbers.Contains(sheetNumber))
                {
                    return false;
                }

                ElementId titleBlockId = new FilteredElementCollector(doc)
                    .OfCategory(BuiltInCategory.OST_TitleBlocks)
                    .OfClass(typeof(FamilySymbol))
                    .FirstElementId();

                ViewSheet sheet = ViewSheet.Create(doc, titleBlockId != null ? titleBlockId : ElementId.InvalidElementId);
                if (sheet != null)
                {
                    sheet.SheetNumber = sheetNumber;
                    if (!string.IsNullOrWhiteSpace(sheetName)) sheet.Name = sheetName;
                    existingSheetNumbers.Add(sheetNumber);
                    return true;
                }
            }
            catch { }
            return false;
        }

        private static FamilySymbol? FindBestFamilySymbol(Document doc, BuiltInCategory bic, BinaryElementRecord record)
        {
            var symbols = new FilteredElementCollector(doc)
                .OfCategory(bic)
                .OfClass(typeof(FamilySymbol))
                .Cast<FamilySymbol>()
                .ToList();
            if (symbols.Count == 0) return null;

            string typeName = record.Metadata.TryGetValue("type_name", out var tn) ? tn.Trim() : string.Empty;
            string famName = record.Metadata.TryGetValue("family_name", out var fn) ? fn.Trim() : string.Empty;

            if (!string.IsNullOrEmpty(typeName))
            {
                var exact = symbols.FirstOrDefault(s =>
                    string.Equals(s.Name, typeName, StringComparison.OrdinalIgnoreCase) &&
                    (string.IsNullOrEmpty(famName) || string.Equals(s.FamilyName, famName, StringComparison.OrdinalIgnoreCase)));
                if (exact != null) return exact;
            }
            if (!string.IsNullOrEmpty(famName))
            {
                var famMatch = symbols.FirstOrDefault(s => string.Equals(s.FamilyName, famName, StringComparison.OrdinalIgnoreCase));
                if (famMatch != null) return famMatch;
            }
            return symbols.First();
        }

        private static string ResolveCategoryToken(BinaryElementRecord record)
        {
            if (record.Metadata.TryGetValue("revit_category", out var rc) && !string.IsNullOrWhiteSpace(rc))
                return rc.Trim().ToLowerInvariant();
            if (record.Metadata.TryGetValue("family_category", out var fc) && !string.IsNullOrWhiteSpace(fc))
                return fc.Trim().ToLowerInvariant();
            if (record.Metadata.TryGetValue("category", out var c) && !string.IsNullOrWhiteSpace(c))
                return c.Trim().ToLowerInvariant();
            return string.Empty;
        }

        private static ElementId ResolveDirectShapeCategoryId(
            BinaryElementRecord record,
            Dictionary<ushort, ElementId> categoryMap,
            ElementId defaultCatId)
        {
            string cat = ResolveCategoryToken(record);
            if (cat.Contains("pipe")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_PipeCurves);
            if (cat.Contains("duct")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_DuctCurves);
            if (cat.Contains("cable tray") || cat.Contains("cable_tray")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_CableTray);
            if (cat.Contains("conduit")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_Conduit);
            if (cat.Contains("electrical equipment")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_ElectricalEquipment);
            if (cat.Contains("electrical fixture")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_ElectricalFixtures);
            if (cat.Contains("lighting")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_LightingFixtures);
            if (cat.Contains("mechanical")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_MechanicalEquipment);
            if (cat.Contains("plumbing")) return RevitCompat.ToCategoryId(BuiltInCategory.OST_PlumbingFixtures);
            return categoryMap.TryGetValue(record.Kind, out var cId) ? cId : defaultCatId;
        }

        private static void ApplyStandardInstanceMetadata(Element elem, BinaryElementRecord record)
        {
            if (!string.IsNullOrEmpty(record.Name))
            {
                var markParam = elem.get_Parameter(BuiltInParameter.ALL_MODEL_MARK);
                if (markParam != null && !markParam.IsReadOnly)
                {
                    markParam.Set(record.Name);
                }
            }
            var commentParam = elem.get_Parameter(BuiltInParameter.ALL_MODEL_INSTANCE_COMMENTS);
            if (commentParam != null && !commentParam.IsReadOnly)
            {
                commentParam.Set($"Synced from Kanso (ID: #{record.Id})");
            }
        }

        private static WallType? GetBestWallType(Document doc, double targetThicknessFeet, BinaryElementRecord record)
        {
            var wallTypes = new FilteredElementCollector(doc)
                .OfClass(typeof(WallType))
                .Cast<WallType>()
                .Where(wt => wt.Kind == WallKind.Basic)
                .ToList();

            if (wallTypes.Count == 0) return null;

            if (record.Metadata.TryGetValue("type_name", out var tn) && !string.IsNullOrWhiteSpace(tn))
            {
                string typeName = tn.Trim();
                var named = wallTypes.FirstOrDefault(wt => string.Equals(wt.Name, typeName, StringComparison.OrdinalIgnoreCase));
                if (named != null) return named;

                // Agar planshetda yangi qatlamli devor turi yaratilgan bo'lsa, Revitda yaratamiz
                if (record.Metadata.TryGetValue("compound_layers", out var rawLayers) && !string.IsNullOrWhiteSpace(rawLayers))
                {
                    var created = TryDuplicateLayeredHostType(doc, wallTypes.First(), typeName, rawLayers) as WallType;
                    if (created != null) return created;
                }
            }

            WallType? best = null;
            double bestDiff = double.MaxValue;

            foreach (var wt in wallTypes)
            {
                double diff = Math.Abs(wt.Width - targetThicknessFeet);
                if (diff < bestDiff)
                {
                    bestDiff = diff;
                    best = wt;
                    if (diff < 0.01) break;
                }
            }

            return best ?? wallTypes.First();
        }

        private static FloorType? GetBestFloorType(Document doc, BinaryElementRecord record)
        {
            var floorTypes = new FilteredElementCollector(doc)
                .OfClass(typeof(FloorType))
                .Cast<FloorType>()
                .Where(ft => !ft.IsFoundationSlab)
                .ToList();
            if (floorTypes.Count == 0) return null;

            if (record.Metadata.TryGetValue("type_name", out var tn) && !string.IsNullOrWhiteSpace(tn))
            {
                string typeName = tn.Trim();
                var named = floorTypes.FirstOrDefault(ft => string.Equals(ft.Name, typeName, StringComparison.OrdinalIgnoreCase));
                if (named != null) return named;

                if (record.Metadata.TryGetValue("compound_layers", out var rawLayers) && !string.IsNullOrWhiteSpace(rawLayers))
                {
                    var created = TryDuplicateLayeredHostType(doc, floorTypes.First(), typeName, rawLayers) as FloorType;
                    if (created != null) return created;
                }
            }

            return floorTypes.First();
        }

        private static HostObjAttributes? TryDuplicateLayeredHostType(
            Document doc,
            HostObjAttributes baseType,
            string newTypeName,
            string rawLayers)
        {
            try
            {
                var parsedLayers = new List<CompoundStructureLayer>();
                var materialsByName = new Dictionary<string, ElementId>(StringComparer.OrdinalIgnoreCase);
                foreach (Material m in new FilteredElementCollector(doc).OfClass(typeof(Material)).Cast<Material>())
                {
                    if (!string.IsNullOrWhiteSpace(m.Name) && !materialsByName.ContainsKey(m.Name))
                    {
                        materialsByName[m.Name] = m.Id;
                    }
                }

                foreach (var entry in rawLayers.Split(';'))
                {
                    if (string.IsNullOrWhiteSpace(entry)) continue;
                    var parts = entry.Split('|');
                    if (parts.Length < 3) continue;
                    if (!double.TryParse(parts[2], NumberStyles.Float, CultureInfo.InvariantCulture, out double thickMm) || thickMm <= 0.1)
                    {
                        continue;
                    }

                    MaterialFunctionAssignment fn = MaterialFunctionAssignment.Structure;
                    Enum.TryParse(parts[0].Trim(), ignoreCase: true, out fn);
                    if (fn == MaterialFunctionAssignment.None) fn = MaterialFunctionAssignment.Structure;

                    ElementId matId = ElementId.InvalidElementId;
                    string matName = parts[1].Trim();
                    if (!string.IsNullOrEmpty(matName) && materialsByName.TryGetValue(matName, out var foundMatId))
                    {
                        matId = foundMatId;
                    }

                    parsedLayers.Add(new CompoundStructureLayer(thickMm / 304.8, fn, matId));
                }

                if (parsedLayers.Count == 0) return null;

                if (baseType.Duplicate(newTypeName) is HostObjAttributes duplicated)
                {
                    CompoundStructure cs = CompoundStructure.CreateSimpleCompoundStructure(parsedLayers);
                    duplicated.SetCompoundStructure(cs);
                    return duplicated;
                }
            }
            catch { }
            return null;
        }
    }
}
