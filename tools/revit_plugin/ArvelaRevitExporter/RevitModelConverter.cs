using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Encodings.Web;
using System.Text.Json;
using Autodesk.Revit.DB;

namespace ArvelaRevitExporter
{
    public class ConversionSummary
    {
        public int ObjectCount { get; set; }
        public int LevelCount { get; set; }
        public int TotalVertices { get; set; }
        public int TotalTriangles { get; set; }
        public long RawBytes { get; set; }
    }

    public static class RevitModelConverter
    {
        public const double FeetToMeters = 0.3048;

        public static ConversionSummary ExportDocument(Document doc, Stream outputStream)
        {
            var summary = new ConversionSummary();

            // 1. Darajalar (Levels) yig'ish
            var levelCollector = new FilteredElementCollector(doc).OfClass(typeof(Level));
            var levelElevMap = new Dictionary<long, double>();
            var levelList = new List<(long Id, string Name, double Elevation)>();

            foreach (Level lvl in levelCollector)
            {
                long lvlId = lvl.Id.Value;
                double elevMeters = Math.Round(lvl.Elevation * FeetToMeters, 4);
                levelElevMap[lvlId] = elevMeters;
                levelList.Add((lvlId, lvl.Name, elevMeters));
            }

            long fallbackLevelId = 1;
            if (levelList.Count > 0)
            {
                fallbackLevelId = levelList[0].Id;
            }
            else
            {
                fallbackLevelId = 1;
                levelElevMap[fallbackLevelId] = 0.0;
                levelList.Add((fallbackLevelId, "Ground Level", 0.0));
            }

            summary.LevelCount = levelList.Count;

            // 2. Modeldagi elementlarni yig'ish
            var categories = new List<BuiltInCategory>
            {
                BuiltInCategory.OST_Walls,
                BuiltInCategory.OST_Doors,
                BuiltInCategory.OST_Windows,
                BuiltInCategory.OST_Floors,
                BuiltInCategory.OST_Roofs,
                BuiltInCategory.OST_Columns,
                BuiltInCategory.OST_StructuralColumns,
                BuiltInCategory.OST_StructuralFraming,
                BuiltInCategory.OST_Furniture,
                BuiltInCategory.OST_FurnitureSystems,
                BuiltInCategory.OST_PlumbingFixtures,
                BuiltInCategory.OST_Casework,
                BuiltInCategory.OST_Stairs,
                BuiltInCategory.OST_GenericModel,
                BuiltInCategory.OST_CurtainWallPanels,
                BuiltInCategory.OST_CurtainWallMullions,
                BuiltInCategory.OST_StairsRailing,
                BuiltInCategory.OST_Planting,
                BuiltInCategory.OST_Ceilings
            };

            var catFilters = new List<ElementFilter>();
            foreach (var cat in categories)
            {
                catFilters.Add(new ElementCategoryFilter(cat));
            }

            var multiFilter = new LogicalOrFilter(catFilters);
            var elementCollector = new FilteredElementCollector(doc)
                .WherePasses(multiFilter)
                .WhereElementIsNotElementType();

            var geomOptions = new Options
            {
                DetailLevel = ViewDetailLevel.Fine,
                ComputeReferences = false
            };

            long maxId = 100000;
            foreach (var lvl in levelList)
            {
                if (lvl.Id > maxId) maxId = lvl.Id;
            }

            // Stream orqali xotirani tejab to'g'ridan-to'g'ri yozish
            var writerOptions = new JsonWriterOptions
            {
                Indented = false,
                Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
            };

            using (var writer = new Utf8JsonWriter(outputStream, writerOptions))
            {
                writer.WriteStartObject();
                writer.WriteString("schema", "tbe.project.v1");
                writer.WriteNumber("schema_version", 1);
                writer.WriteString("engine_version", "1.0");
                writer.WriteString("project_name", doc.Title);

                writer.WriteStartObject("document");
                writer.WriteString("schema", "tbe.document.v1");
                writer.WriteString("name", doc.Title);
                writer.WriteNumber("next_id", maxId + 100000);

                writer.WriteStartArray("elements");

                // Darajalarni yozish
                foreach (var lvl in levelList)
                {
                    writer.WriteStartObject();
                    writer.WriteNumber("id", lvl.Id);
                    writer.WriteString("kind", "Level");
                    writer.WriteString("name", lvl.Name);
                    writer.WriteNumber("revision", 0);

                    writer.WriteStartObject("level");
                    writer.WriteString("name", lvl.Name);
                    writer.WriteNumber("elevation", lvl.Elevation);
                    writer.WriteNumber("default_wall_height", 3.0);
                    writer.WriteBoolean("is_story", true);
                    writer.WriteEndObject(); // level

                    writer.WriteEndObject(); // element
                }

                // Elementlarni yozish
                var posList = new List<double>();
                var indList = new List<int>();

                foreach (Element elem in elementCollector)
                {
                    if (elem.Category == null) continue;

                    GeometryElement geomElem = elem.get_Geometry(geomOptions);
                    if (geomElem == null) continue;

                    posList.Clear();
                    indList.Clear();
                    double minX = double.MaxValue, minY = double.MaxValue, minZ = double.MaxValue;
                    double maxX = double.MinValue, maxY = double.MinValue, maxZ = double.MinValue;

                    ExtractSolidGeometry(geomElem, Transform.Identity, posList, indList, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                    if (posList.Count == 0 || indList.Count == 0) continue;

                    long elemId = elem.Id.Value;
                    if (elemId > maxId) maxId = elemId;

                    long assignedLevelId = fallbackLevelId;
                    if (elem.LevelId != null && levelElevMap.ContainsKey(elem.LevelId.Value))
                    {
                        assignedLevelId = elem.LevelId.Value;
                    }

                    double levelElevation = levelElevMap[assignedLevelId];

                    double width = Math.Max(0.01, Math.Round(maxX - minX, 4));
                    double depth = Math.Max(0.01, Math.Round(maxY - minY, 4));
                    double height = Math.Max(0.01, Math.Round(maxZ - minZ, 4));
                    double posX = Math.Round((minX + maxX) * 0.5, 4);
                    double posY = Math.Round((minY + maxY) * 0.5, 4);

                    string catName = elem.Category.Name;
                    string catColor = GetCategoryColor(elem.Category.BuiltInCategory);

                    writer.WriteStartObject();
                    writer.WriteNumber("id", elemId);
                    writer.WriteString("kind", "Proxy");
                    writer.WriteString("name", elem.Name);
                    writer.WriteNumber("revision", 0);

                    // Proxy obyekti
                    writer.WriteStartObject("proxy");
                    writer.WriteNumber("level_id", assignedLevelId);

                    writer.WriteStartObject("position");
                    writer.WriteNumber("x", posX);
                    writer.WriteNumber("y", posY);
                    writer.WriteEndObject(); // position

                    writer.WriteNumber("width", width);
                    writer.WriteNumber("depth", depth);
                    writer.WriteNumber("height", height);

                    // Mesh buferi
                    writer.WriteStartObject("mesh");
                    writer.WriteStartArray("vertices");
                    int vertCount = posList.Count / 3;
                    for (int i = 0; i < posList.Count; i += 3)
                    {
                        writer.WriteStartObject();
                        writer.WriteNumber("x", Math.Round(posList[i], 4));
                        writer.WriteNumber("y", Math.Round(posList[i + 1], 4));
                        writer.WriteNumber("z", Math.Round(posList[i + 2] - levelElevation, 4));
                        writer.WriteEndObject();
                    }
                    writer.WriteEndArray(); // vertices

                    writer.WriteStartArray("indices");
                    foreach (int index in indList)
                    {
                        writer.WriteNumberValue(index);
                    }
                    writer.WriteEndArray(); // indices
                    writer.WriteEndObject(); // mesh

                    writer.WriteEndObject(); // proxy

                    // Metadata
                    writer.WriteStartObject("metadata");
                    writer.WriteString("category", catName);
                    writer.WriteString("material_color", catColor);
                    writer.WriteString("element_name", elem.Name);
                    writer.WriteString("revit_id", elemId.ToString());

                    ElementType? elemType = doc.GetElement(elem.GetTypeId()) as ElementType;
                    if (elemType != null)
                    {
                        if (!string.IsNullOrEmpty(elemType.FamilyName))
                            writer.WriteString("family_name", elemType.FamilyName);
                        if (!string.IsNullOrEmpty(elemType.Name))
                            writer.WriteString("type_name", elemType.Name);
                    }

                    foreach (Parameter param in elem.Parameters)
                    {
                        if (param.HasValue && !string.IsNullOrWhiteSpace(param.Definition.Name))
                        {
                            string val = param.AsValueString() ?? param.AsString() ?? string.Empty;
                            if (!string.IsNullOrEmpty(val) && val.Length < 100 && !val.Contains('\n'))
                            {
                                string cleanKey = param.Definition.Name.Replace("\"", "").Trim();
                                if (!string.IsNullOrEmpty(cleanKey))
                                {
                                    try
                                    {
                                        writer.WriteString(cleanKey, val);
                                    }
                                    catch { }
                                }
                            }
                        }
                    }

                    writer.WriteEndObject(); // metadata

                    writer.WriteEndObject(); // element

                    summary.ObjectCount++;
                    summary.TotalVertices += vertCount;
                    summary.TotalTriangles += indList.Count / 3;
                }

                writer.WriteEndArray(); // elements
                writer.WriteEndObject(); // document
                writer.WriteEndObject(); // root

                writer.Flush();
            }

            return summary;
        }

        private static void ExtractSolidGeometry(
            GeometryElement geomElem,
            Transform transform,
            List<double> positions,
            List<int> indices,
            ref double minX, ref double minY, ref double minZ,
            ref double maxX, ref double maxY, ref double maxZ)
        {
            foreach (GeometryObject geomObj in geomElem)
            {
                if (geomObj is Solid solid && solid.Volume > 1e-6)
                {
                    ExtractFaces(solid, transform, positions, indices, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                }
                else if (geomObj is GeometryInstance instance)
                {
                    Transform nextTransform = transform.Multiply(instance.Transform);
                    GeometryElement instGeom = instance.GetInstanceGeometry();
                    if (instGeom != null)
                    {
                        ExtractSolidGeometry(instGeom, nextTransform, positions, indices, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                    }
                }
            }
        }

        private static void ExtractFaces(
            Solid solid,
            Transform transform,
            List<double> positions,
            List<int> indices,
            ref double minX, ref double minY, ref double minZ,
            ref double maxX, ref double maxY, ref double maxZ)
        {
            foreach (Face face in solid.Faces)
            {
                Mesh revitMesh = face.Triangulate();
                if (revitMesh == null) continue;

                int baseIndex = positions.Count / 3;

                for (int i = 0; i < revitMesh.Vertices.Count; i++)
                {
                    XYZ origPt = revitMesh.Vertices[i];
                    XYZ pt = transform.OfPoint(origPt);
                    double mx = pt.X * FeetToMeters;
                    double my = pt.Y * FeetToMeters;
                    double mz = pt.Z * FeetToMeters;

                    positions.Add(mx);
                    positions.Add(my);
                    positions.Add(mz);

                    if (mx < minX) minX = mx;
                    if (my < minY) minY = my;
                    if (mz < minZ) minZ = mz;
                    if (mx > maxX) maxX = mx;
                    if (my > maxY) maxY = my;
                    if (mz > maxZ) maxZ = mz;
                }

                for (int i = 0; i < revitMesh.NumTriangles; i++)
                {
                    MeshTriangle tri = revitMesh.get_Triangle(i);
                    indices.Add(baseIndex + (int)tri.get_Index(0));
                    indices.Add(baseIndex + (int)tri.get_Index(1));
                    indices.Add(baseIndex + (int)tri.get_Index(2));
                }
            }
        }

        public static string GetCategoryColor(BuiltInCategory cat)
        {
            return cat switch
            {
                BuiltInCategory.OST_Walls => "#CBD5E1",
                BuiltInCategory.OST_Doors => "#D97706",
                BuiltInCategory.OST_Windows => "#93C5FD",
                BuiltInCategory.OST_Floors => "#E2E8F0",
                BuiltInCategory.OST_Roofs => "#64748B",
                BuiltInCategory.OST_Columns or BuiltInCategory.OST_StructuralColumns => "#94A3B8",
                BuiltInCategory.OST_StructuralFraming => "#64748B",
                BuiltInCategory.OST_Furniture or BuiltInCategory.OST_FurnitureSystems => "#A78BFA",
                BuiltInCategory.OST_PlumbingFixtures => "#38BDF8",
                BuiltInCategory.OST_Casework => "#F59E0B",
                BuiltInCategory.OST_Stairs => "#94A3B8",
                BuiltInCategory.OST_CurtainWallPanels => "#60A5FA",
                BuiltInCategory.OST_CurtainWallMullions => "#475569",
                BuiltInCategory.OST_Planting => "#4ADE80",
                _ => "#CBD5E1"
            };
        }
    }
}
