using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using Autodesk.Revit.DB;

namespace ArvelaRevitExporter
{
    public class ImportSummary
    {
        public int CreatedNativeWalls { get; set; }
        public int CreatedDirectShapes { get; set; }
        public int ExistingMatched { get; set; }
        public int LevelCount { get; set; }
        public int CreatedCount => CreatedNativeWalls + CreatedDirectShapes;
        public List<string> Messages { get; set; } = new List<string>();
    }

    /// <summary>
    /// Planshetdan (Arvela BIM) qaytgan binary yoki JSON loyihani Revit ichiga
    /// haqiqiy parametrik BIM elementlari (Wall.Create, Level.Create) va DirectShape sifatida
    /// qabul qiluvchi ikki tomonlama (Bidirectional Parametric Sync) import mexanizmi.
    ///
    /// Xususiyatlari:
    /// 1. Diff / Merge: Revitdan borgan elementlarni (revit_id) taniydi va ularni qayta dublikat qilmaydi.
    /// 2. Native Parametric Wall: Planshetda yangi chizilgan devorlarni haqiqiy Revit tizimli devori (Wall) qiladi.
    /// 3. DirectShape Fallback: Murakkab shakllar va to'rlar uchun to'liq 3D geometriyani saqlab qoladi.
    /// </summary>
    public static class RevitModelImporter
    {
        public const double MetersToFeet = 1.0 / 0.3048;

        public static ImportSummary ImportProject(Document doc, BinaryProjectDocument project)
        {
            var summary = new ImportSummary();

            using var tx = new Transaction(doc, "Arvela BIM Ikki Tomonlama Sinxronizatsiya");
            tx.Start();

            try
            {
                // 1. Qavatlar (Levels) ni sinxronlash
                var existingLevels = new FilteredElementCollector(doc)
                    .OfClass(typeof(Level))
                    .Cast<Level>()
                    .ToDictionary(l => l.Name, l => l);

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
                        catch
                        {
                            levelMap[lvl.Id] = fallbackLevelId;
                        }
                    }
                }

                // 2. Mavjud Revit elementlarini xotirada tezkor indekslash (Diff & Merge)
                var existingElementIds = new HashSet<long>(
                    new FilteredElementCollector(doc)
                        .WhereElementIsNotElementType()
                        .ToElementIds()
                        .Select(id => id.GetId())
                );

                // Kategoriya xaritasi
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

                foreach (var record in project.Elements)
                {
                    // 3. Diff & Merge: agar element Revitdan eksport qilingan bo'lsa va Revitda hali mavjud bo'lsa
                    if (record.Metadata.TryGetValue("revit_id", out var revitIdStr) &&
                        long.TryParse(revitIdStr, out var origRevitId) &&
                        existingElementIds.Contains(origRevitId))
                    {
                        // Bu element Revit modelida allaqachon bor! Dublikat yaratilmaydi.
                        summary.ExistingMatched++;
                        continue;
                    }

                    // Qavat balandligini aniqlash
                    double levelElevMeters = 0.0;
                    ElementId targetLevelId = fallbackLevelId;

                    if (levelMap.TryGetValue(record.LevelId, out var mappedId))
                    {
                        targetLevelId = mappedId;
                        var matchedLvl = project.Levels.FirstOrDefault(l => l.Id == record.LevelId);
                        if (matchedLvl.Id != 0) levelElevMeters = matchedLvl.Elevation;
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

                    // 4. Parametrik Tizimli Devor Yaratish (Native Revit Wall)
                    if (record.Kind == ArvelaBinaryConstants.KindWall)
                    {
                        bool nativeWallCreated = TryCreateNativeWall(doc, record, targetLevelId, levelElevFeet);
                        if (nativeWallCreated)
                        {
                            summary.CreatedNativeWalls++;
                            continue;
                        }
                    }

                    // 5. DirectShape 3D Geometriya (Boshqa elementlar yoki devor fallback uchun)
                    if (record.Vertices == null || record.Vertices.Length < 9 ||
                        record.Indices == null || record.Indices.Length < 3)
                    {
                        continue;
                    }

                    try
                    {
                        ElementId catId = categoryMap.TryGetValue(record.Kind, out var cId) ? cId : defaultCatId;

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
                                commentParam.Set($"Arvela BIM (ID: #{record.Id})");
                            }

                            summary.CreatedDirectShapes++;
                        }
                    }
                    catch (Exception ex)
                    {
                        summary.Messages.Add($"Element #{record.Id} importida ogohlantirish: {ex.Message}");
                    }
                }

                tx.Commit();
            }
            catch (Exception ex)
            {
                tx.RollBack();
                summary.Messages.Add($"Import xatoligi: {ex.Message}");
                throw;
            }

            return summary;
        }

        /// <summary>
        /// Planshetdan kelgan devor parametrlari (markaziy o'q, balandlik, qalinlik) asosida
        /// haqiqiy Revit tizimli devorini (Autodesk.Revit.DB.Wall) yaratish.
        /// </summary>
        private static bool TryCreateNativeWall(Document doc, BinaryElementRecord record, ElementId targetLevelId, double levelElevFeet)
        {
            try
            {
                double startX = 0, startY = 0, endX = 0, endY = 0;
                double heightMeters = record.Height > 0.1 ? record.Height : 3.0;
                double thicknessMeters = record.Width > 0.05 ? record.Width : 0.2;

                bool hasExplicitAxis = false;
                if (record.Metadata.TryGetValue("axis_start_x", out var sxStr) &&
                    record.Metadata.TryGetValue("axis_start_y", out var syStr) &&
                    record.Metadata.TryGetValue("axis_end_x", out var exStr) &&
                    record.Metadata.TryGetValue("axis_end_y", out var eyStr))
                {
                    if (double.TryParse(sxStr, NumberStyles.Float, CultureInfo.InvariantCulture, out startX) &&
                        double.TryParse(syStr, NumberStyles.Float, CultureInfo.InvariantCulture, out startY) &&
                        double.TryParse(exStr, NumberStyles.Float, CultureInfo.InvariantCulture, out endX) &&
                        double.TryParse(eyStr, NumberStyles.Float, CultureInfo.InvariantCulture, out endY))
                    {
                        hasExplicitAxis = true;
                    }
                }

                if (!hasExplicitAxis)
                {
                    // Agar o'q berilmagan bo'lsa, o'lchamlardan o'qni hisoblab olish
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
                }

                XYZ p0 = new XYZ(startX * MetersToFeet, startY * MetersToFeet, levelElevFeet);
                XYZ p1 = new XYZ(endX * MetersToFeet, endY * MetersToFeet, levelElevFeet);

                // Revit devori minimal 1/16 dyuym (~0.05 ft) dan uzun bo'lishi shart
                if (p0.DistanceTo(p1) < 0.05)
                {
                    return false;
                }

                // Revitdagi eng yaqin WallType ni topish
                WallType? wallType = GetBestWallType(doc, thicknessMeters * MetersToFeet);
                if (wallType == null) return false;

                Curve curve = Line.CreateBound(p0, p1);
                double heightFeet = heightMeters * MetersToFeet;

                Wall wall = Wall.Create(doc, curve, wallType.Id, targetLevelId, heightFeet, 0.0, false, false);
                if (wall != null)
                {
                    if (!string.IsNullOrEmpty(record.Name))
                    {
                        var markParam = wall.get_Parameter(BuiltInParameter.ALL_MODEL_MARK);
                        if (markParam != null && !markParam.IsReadOnly)
                        {
                            markParam.Set(record.Name);
                        }
                    }

                    var commentParam = wall.get_Parameter(BuiltInParameter.ALL_MODEL_INSTANCE_COMMENTS);
                    if (commentParam != null && !commentParam.IsReadOnly)
                    {
                        commentParam.Set($"Created on Arvela Tablet (ID: #{record.Id})");
                    }

                    return true;
                }
            }
            catch
            {
                // Parametrik devor yaratilolmasa, DirectShape fallback ga o'tadi
            }

            return false;
        }

        private static WallType? GetBestWallType(Document doc, double targetThicknessFeet)
        {
            var wallTypes = new FilteredElementCollector(doc)
                .OfClass(typeof(WallType))
                .Cast<WallType>()
                .Where(wt => wt.Kind == WallKind.Basic)
                .ToList();

            if (wallTypes.Count == 0) return null;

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
    }
}
