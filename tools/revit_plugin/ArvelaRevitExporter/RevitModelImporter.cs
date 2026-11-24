using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using Autodesk.Revit.DB;

namespace ArvelaRevitExporter
{
    public class ImportSummary
    {
        public int CreatedCount { get; set; }
        public int LevelCount { get; set; }
        public List<string> Messages { get; set; } = new List<string>();
    }

    /// <summary>
    /// Planshetdan (Arvela BIM) qaytgan binary yoki JSON loyihani Revit ichiga
    /// haqiqiy Revit elementlari (DirectShape, Wall, Level) sifatida qabul qiluvchi import mexanizmi.
    /// </summary>
    public static class RevitModelImporter
    {
        public const double MetersToFeet = 1.0 / 0.3048;

        public static ImportSummary ImportProject(Document doc, BinaryProjectDocument project)
        {
            var summary = new ImportSummary();

            using var tx = new Transaction(doc, "Arvela BIM Loyihasini Import Qilish");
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

                // 2. Elementlarni yaratish (DirectShape & BIM elementlar)
                var categoryMap = new Dictionary<ushort, ElementId>
                {
                    { ArvelaBinaryConstants.KindWall, new ElementId(BuiltInCategory.OST_Walls) },
                    { ArvelaBinaryConstants.KindDoor, new ElementId(BuiltInCategory.OST_Doors) },
                    { ArvelaBinaryConstants.KindWindow, new ElementId(BuiltInCategory.OST_Windows) },
                    { ArvelaBinaryConstants.KindFloor, new ElementId(BuiltInCategory.OST_Floors) },
                    { ArvelaBinaryConstants.KindRoof, new ElementId(BuiltInCategory.OST_Roofs) },
                    { ArvelaBinaryConstants.KindColumn, new ElementId(BuiltInCategory.OST_Columns) },
                    { ArvelaBinaryConstants.KindBeam, new ElementId(BuiltInCategory.OST_StructuralFraming) },
                    { ArvelaBinaryConstants.KindStair, new ElementId(BuiltInCategory.OST_Stairs) },
                    { ArvelaBinaryConstants.KindCeiling, new ElementId(BuiltInCategory.OST_Ceilings) },
                    { ArvelaBinaryConstants.KindProxy, new ElementId(BuiltInCategory.OST_GenericModel) }
                };

                var defaultCatId = new ElementId(BuiltInCategory.OST_GenericModel);

                foreach (var record in project.Elements)
                {
                    if (record.Vertices == null || record.Vertices.Length < 9 ||
                        record.Indices == null || record.Indices.Length < 3)
                    {
                        continue;
                    }

                    try
                    {
                        ElementId catId = categoryMap.TryGetValue(record.Kind, out var cId) ? cId : defaultCatId;

                        double levelElev = 0.0;
                        var matchedLvl = project.Levels.FirstOrDefault(l => l.Id == record.LevelId);
                        if (matchedLvl.Id != 0)
                        {
                            levelElev = matchedLvl.Elevation;
                        }

                        // TessellatedShapeBuilder yordamida haqiqiy 3D Revit geometriyasini hosil qilish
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
                                (record.Vertices[i0 + 2] + levelElev) * MetersToFeet
                            );
                            XYZ p1 = new XYZ(
                                record.Vertices[i1] * MetersToFeet,
                                record.Vertices[i1 + 1] * MetersToFeet,
                                (record.Vertices[i1 + 2] + levelElev) * MetersToFeet
                            );
                            XYZ p2 = new XYZ(
                                record.Vertices[i2] * MetersToFeet,
                                record.Vertices[i2 + 1] * MetersToFeet,
                                (record.Vertices[i2 + 2] + levelElev) * MetersToFeet
                            );

                            // Yuzaning dejenere (nol maydonli) emasligini tekshirish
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

                            // Parametrlarni tiklash
                            if (record.Metadata.TryGetValue("revit_id", out var revitIdStr))
                            {
                                var param = ds.LookupParameter("Comments");
                                if (param != null && !param.IsReadOnly)
                                {
                                    param.Set($"Arvela ID: {record.Id} (Original: {revitIdStr})");
                                }
                            }

                            summary.CreatedCount++;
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
    }
}
