using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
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
                BuiltInCategory.OST_CurtaSystem,
                BuiltInCategory.OST_StairsRailing,
                BuiltInCategory.OST_StairsRailingBaluster,
                BuiltInCategory.OST_Railings,
                BuiltInCategory.OST_Planting,
                BuiltInCategory.OST_Ceilings,
                BuiltInCategory.OST_Toposolid,
                BuiltInCategory.OST_Topography,
                BuiltInCategory.OST_Site,
                BuiltInCategory.OST_SiteProperty,
                BuiltInCategory.OST_Roads,
                BuiltInCategory.OST_Ramps,
                BuiltInCategory.OST_Fascia,
                BuiltInCategory.OST_Gutter,
                BuiltInCategory.OST_Cornices,
                BuiltInCategory.OST_Reveals,
                BuiltInCategory.OST_SpecialityEquipment,
                BuiltInCategory.OST_Entourage,
                BuiltInCategory.OST_BuildingPad,
                BuiltInCategory.OST_Parking,
                BuiltInCategory.OST_RoofSoffit,
                BuiltInCategory.OST_EdgeSlab,
                BuiltInCategory.OST_LightingFixtures,
                BuiltInCategory.OST_ElectricalFixtures,
                BuiltInCategory.OST_MechanicalEquipment,
                BuiltInCategory.OST_Parts,
                BuiltInCategory.OST_ModelText,
                BuiltInCategory.OST_Mass
            };

            var catFilters = new List<ElementFilter>();
            foreach (var cat in categories)
            {
                catFilters.Add(new ElementCategoryFilter(cat));
            }

            var multiFilter = new LogicalOrFilter(catFilters);

            View3D? default3D = new FilteredElementCollector(doc)
                .OfClass(typeof(View3D))
                .Cast<View3D>()
                .FirstOrDefault(v => !v.IsTemplate);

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

                var posList = new List<double>();
                var indList = new List<int>();
                var usedIds = new HashSet<long>(levelElevMap.Keys);

                // 2a. Asosiy loyiha elementlarini yozish
                WriteElementsFromDocument(
                    doc,
                    multiFilter,
                    Transform.Identity,
                    geomOptions,
                    default3D,
                    levelElevMap,
                    levelList,
                    fallbackLevelId,
                    usedIds,
                    ref maxId,
                    posList,
                    indList,
                    writer,
                    summary,
                    isLinked: false);

                // 2b. Bog'langan (Linked) Revit modellardan faqat topos, sayt, atrof binolar va arxitektura linklarni yozish
                // (MEP va konstruktiv/structural linklar o'tkazib yuboriladi)
                var linkMultiFilter = GetLinkMultiFilter();

                var linkCollector = new FilteredElementCollector(doc)
                    .OfClass(typeof(RevitLinkInstance));

                foreach (RevitLinkInstance linkInst in linkCollector)
                {
                    if (default3D != null && linkInst.IsHidden(default3D)) continue;
                    Document? linkDoc = null;
                    try { linkDoc = linkInst.GetLinkDocument(); } catch { }
                    if (linkDoc == null || !IsArchitectureOrSiteLink(linkInst, linkDoc)) continue;

                    Transform linkTransform = Transform.Identity;
                    try { linkTransform = linkInst.GetTotalTransform(); } catch { }

                    WriteElementsFromDocument(
                        linkDoc,
                        linkMultiFilter,
                        linkTransform,
                        geomOptions,
                        default3D: null,
                        levelElevMap,
                        levelList,
                        fallbackLevelId,
                        usedIds,
                        ref maxId,
                        posList,
                        indList,
                        writer,
                        summary,
                        isLinked: true);
                }

                writer.WriteEndArray(); // elements
                writer.WriteEndObject(); // document
                writer.WriteEndObject(); // root

                writer.Flush();
            }

            return summary;
        }

        public static ConversionSummary ExportBinaryDocument(Document doc, Stream outputStream)
        {
            var summary = new ConversionSummary();
            var project = new BinaryProjectDocument
            {
                ProjectName = doc.Title
            };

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
                project.Levels.Add((lvlId, lvl.Name, elevMeters));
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
                project.Levels.Add((fallbackLevelId, "Ground Level", 0.0));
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
                BuiltInCategory.OST_CurtaSystem,
                BuiltInCategory.OST_StairsRailing,
                BuiltInCategory.OST_StairsRailingBaluster,
                BuiltInCategory.OST_Railings,
                BuiltInCategory.OST_Planting,
                BuiltInCategory.OST_Ceilings,
                BuiltInCategory.OST_Toposolid,
                BuiltInCategory.OST_Topography,
                BuiltInCategory.OST_Site,
                BuiltInCategory.OST_SiteProperty,
                BuiltInCategory.OST_Roads,
                BuiltInCategory.OST_Ramps,
                BuiltInCategory.OST_Fascia,
                BuiltInCategory.OST_Gutter,
                BuiltInCategory.OST_Cornices,
                BuiltInCategory.OST_Reveals,
                BuiltInCategory.OST_SpecialityEquipment,
                BuiltInCategory.OST_Entourage,
                BuiltInCategory.OST_BuildingPad,
                BuiltInCategory.OST_Parking,
                BuiltInCategory.OST_RoofSoffit,
                BuiltInCategory.OST_EdgeSlab,
                BuiltInCategory.OST_LightingFixtures,
                BuiltInCategory.OST_ElectricalFixtures,
                BuiltInCategory.OST_MechanicalEquipment,
                BuiltInCategory.OST_Parts,
                BuiltInCategory.OST_ModelText,
                BuiltInCategory.OST_Mass
            };

            var catFilters = new List<ElementFilter>();
            foreach (var cat in categories)
            {
                catFilters.Add(new ElementCategoryFilter(cat));
            }

            var multiFilter = new LogicalOrFilter(catFilters);

            View3D? default3D = new FilteredElementCollector(doc)
                .OfClass(typeof(View3D))
                .Cast<View3D>()
                .FirstOrDefault(v => !v.IsTemplate);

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

            var posList = new List<double>();
            var indList = new List<int>();
            var usedIds = new HashSet<long>(levelElevMap.Keys);

            // 2a. Asosiy loyiha elementlarini yig'ish
            CollectBinaryElements(
                doc,
                multiFilter,
                Transform.Identity,
                geomOptions,
                default3D,
                levelElevMap,
                levelList,
                fallbackLevelId,
                usedIds,
                ref maxId,
                posList,
                indList,
                project,
                summary,
                isLinked: false);

            // 2b. Bog'langan (Linked) modellar (MEP va konstruktiv linklarsiz, faqat site/topos/atrof binolar)
            var linkMultiFilter = GetLinkMultiFilter();

            var linkCollector = new FilteredElementCollector(doc)
                .OfClass(typeof(RevitLinkInstance));

            foreach (RevitLinkInstance linkInst in linkCollector)
            {
                if (default3D != null && linkInst.IsHidden(default3D)) continue;
                Document? linkDoc = null;
                try { linkDoc = linkInst.GetLinkDocument(); } catch { }
                if (linkDoc == null || !IsArchitectureOrSiteLink(linkInst, linkDoc)) continue;

                Transform linkTransform = Transform.Identity;
                try { linkTransform = linkInst.GetTotalTransform(); } catch { }

                CollectBinaryElements(
                    linkDoc,
                    linkMultiFilter,
                    linkTransform,
                    geomOptions,
                    default3D: null,
                    levelElevMap,
                    levelList,
                    fallbackLevelId,
                    usedIds,
                    ref maxId,
                    posList,
                    indList,
                    project,
                    summary,
                    isLinked: true);
            }

            // Write compact binary format
            ArvelaBinaryWriter.Write(outputStream, project);

            return summary;
        }

        private static void CollectBinaryElements(
            Document sourceDoc,
            ElementFilter multiFilter,
            Transform rootTransform,
            Options geomOptions,
            View3D? default3D,
            Dictionary<long, double> levelElevMap,
            List<(long Id, string Name, double Elevation)> levelList,
            long fallbackLevelId,
            HashSet<long> usedIds,
            ref long maxId,
            List<double> posList,
            List<int> indList,
            BinaryProjectDocument project,
            ConversionSummary summary,
            bool isLinked)
        {
            var elementCollector = new FilteredElementCollector(sourceDoc)
                .WherePasses(multiFilter)
                .WhereElementIsNotElementType();

            Options? fallbackViewOptions = default3D != null
                ? new Options
                {
                    ComputeReferences = false,
                    View = default3D
                }
                : null;

            foreach (Element elem in elementCollector)
            {
                if (elem.Category == null) continue;

                posList.Clear();
                indList.Clear();
                double minX = double.MaxValue, minY = double.MaxValue, minZ = double.MaxValue;
                double maxX = double.MinValue, maxY = double.MinValue, maxZ = double.MinValue;

                GeometryElement? geomElem = null;
                try { geomElem = elem.get_Geometry(geomOptions); } catch { }
                if (geomElem != null)
                {
                    ExtractSolidGeometry(elem, geomElem, rootTransform, posList, indList, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                }

                if ((posList.Count == 0 || indList.Count == 0) && fallbackViewOptions != null)
                {
                    posList.Clear();
                    indList.Clear();
                    minX = double.MaxValue; minY = double.MaxValue; minZ = double.MaxValue;
                    maxX = double.MinValue; maxY = double.MinValue; maxZ = double.MinValue;
                    try
                    {
                        GeometryElement? viewGeom = elem.get_Geometry(fallbackViewOptions);
                        if (viewGeom != null)
                        {
                            ExtractSolidGeometry(elem, viewGeom, rootTransform, posList, indList, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                        }
                    }
                    catch { }
                }

                if (posList.Count == 0 || indList.Count == 0) continue;

                long rawElemId = elem.Id.Value;
                long elemId = isLinked || usedIds.Contains(rawElemId) ? ++maxId : rawElemId;
                if (elemId > maxId) maxId = elemId;
                usedIds.Add(elemId);

                long assignedLevelId = GetElementLevelId(elem, levelElevMap, levelList, (minZ + maxZ) * 0.5, fallbackLevelId);
                double levelElevation = levelElevMap[assignedLevelId];

                double width = Math.Max(0.01, Math.Round(maxX - minX, 4));
                double depth = Math.Max(0.01, Math.Round(maxY - minY, 4));
                double height = Math.Max(0.01, Math.Round(maxZ - minZ, 4));
                double posX = Math.Round((minX + maxX) * 0.5, 4);
                double posY = Math.Round((minY + maxY) * 0.5, 4);

                string catName = elem.Category.Name;
                string catColor = GetCategoryColor(elem.Category.BuiltInCategory);

                int vertCount = posList.Count / 3;
                float[] vertArray = new float[posList.Count];
                for (int i = 0; i < posList.Count; i += 3)
                {
                    vertArray[i] = (float)Math.Round(posList[i], 4);
                    vertArray[i + 1] = (float)Math.Round(posList[i + 1], 4);
                    vertArray[i + 2] = (float)Math.Round(posList[i + 2] - levelElevation, 4);
                }

                var record = new BinaryElementRecord
                {
                    Id = elemId,
                    Kind = ArvelaBinaryConstants.StringToKind(catName),
                    Name = elem.Name,
                    Revision = 0,
                    LevelId = assignedLevelId,
                    PosX = posX,
                    PosY = posY,
                    PosZ = 0.0,
                    Width = width,
                    Depth = depth,
                    Height = height,
                    Vertices = vertArray,
                    Indices = indList.ToArray(),
                    Metadata = new Dictionary<string, string>
                    {
                        { "category", catName },
                        { "material_color", catColor },
                        { "element_name", elem.Name },
                        { "revit_id", rawElemId.ToString() }
                    }
                };

                ElementType? elemType = sourceDoc.GetElement(elem.GetTypeId()) as ElementType;
                if (elemType != null)
                {
                    if (!string.IsNullOrEmpty(elemType.FamilyName))
                        record.Metadata["family_name"] = elemType.FamilyName;
                    if (!string.IsNullOrEmpty(elemType.Name))
                        record.Metadata["type_name"] = elemType.Name;
                }

                foreach (Parameter param in elem.Parameters)
                {
                    if (param.HasValue && !string.IsNullOrWhiteSpace(param.Definition.Name))
                    {
                        string val = param.AsValueString() ?? param.AsString() ?? string.Empty;
                        val = val.Replace("°", " deg");
                        if (!string.IsNullOrEmpty(val) && val.Length < 100 && !val.Contains('\n'))
                        {
                            string cleanKey = param.Definition.Name.Replace("\"", "").Trim();
                            if (!string.IsNullOrEmpty(cleanKey) && !record.Metadata.ContainsKey(cleanKey))
                            {
                                record.Metadata[cleanKey] = val;
                            }
                        }
                    }
                }

                project.Elements.Add(record);

                summary.ObjectCount++;
                summary.TotalVertices += vertCount;
                summary.TotalTriangles += indList.Count / 3;
            }
        }

        private static void WriteElementsFromDocument(
            Document sourceDoc,
            ElementFilter multiFilter,
            Transform rootTransform,
            Options geomOptions,
            View3D? default3D,
            Dictionary<long, double> levelElevMap,
            List<(long Id, string Name, double Elevation)> levelList,
            long fallbackLevelId,
            HashSet<long> usedIds,
            ref long maxId,
            List<double> posList,
            List<int> indList,
            Utf8JsonWriter writer,
            ConversionSummary summary,
            bool isLinked)
        {
            var elementCollector = new FilteredElementCollector(sourceDoc)
                .WherePasses(multiFilter)
                .WhereElementIsNotElementType();

            Options? fallbackViewOptions = default3D != null
                ? new Options
                {
                    ComputeReferences = false,
                    View = default3D
                }
                : null;

            foreach (Element elem in elementCollector)
            {
                if (elem.Category == null) continue;

                posList.Clear();
                indList.Clear();
                double minX = double.MaxValue, minY = double.MaxValue, minZ = double.MaxValue;
                double maxX = double.MinValue, maxY = double.MinValue, maxZ = double.MinValue;

                GeometryElement? geomElem = null;
                try { geomElem = elem.get_Geometry(geomOptions); } catch { }
                if (geomElem != null)
                {
                    ExtractSolidGeometry(elem, geomElem, rootTransform, posList, indList, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                }

                // Agar standart options bilan geometriya chiqmagan bo'lsa (masalan arkali deraza/dekoratsiya), 3D view orqali sinab ko'ramiz
                if ((posList.Count == 0 || indList.Count == 0) && fallbackViewOptions != null)
                {
                    posList.Clear();
                    indList.Clear();
                    minX = double.MaxValue; minY = double.MaxValue; minZ = double.MaxValue;
                    maxX = double.MinValue; maxY = double.MinValue; maxZ = double.MinValue;
                    try
                    {
                        GeometryElement? viewGeom = elem.get_Geometry(fallbackViewOptions);
                        if (viewGeom != null)
                        {
                            ExtractSolidGeometry(elem, viewGeom, rootTransform, posList, indList, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                        }
                    }
                    catch { }
                }

                if (posList.Count == 0 || indList.Count == 0) continue;

                long rawElemId = elem.Id.Value;
                long elemId = isLinked || usedIds.Contains(rawElemId) ? ++maxId : rawElemId;
                if (elemId > maxId) maxId = elemId;
                usedIds.Add(elemId);

                long assignedLevelId = GetElementLevelId(elem, levelElevMap, levelList, (minZ + maxZ) * 0.5, fallbackLevelId);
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
                writer.WriteString("revit_id", rawElemId.ToString());

                ElementType? elemType = sourceDoc.GetElement(elem.GetTypeId()) as ElementType;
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
                        val = val.Replace("°", " deg");
                        if (!string.IsNullOrEmpty(val) && val.Length < 100 && !val.Contains('\n'))
                        {
                            string cleanKey = param.Definition.Name.Replace("\"", "").Trim();
                            if (!string.IsNullOrEmpty(cleanKey) &&
                                cleanKey != "category" &&
                                cleanKey != "material_color" &&
                                cleanKey != "element_name" &&
                                cleanKey != "revit_id" &&
                                cleanKey != "family_name" &&
                                cleanKey != "type_name")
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
        }

        private static long GetElementLevelId(
            Element elem,
            Dictionary<long, double> levelElevMap,
            List<(long Id, string Name, double Elevation)> levelList,
            double elemCenterZ,
            long fallbackLevelId)
        {
            // 1. Elementning to'g'ridan-to'g'ri LevelId si
            if (elem.LevelId != null && elem.LevelId != ElementId.InvalidElementId && levelElevMap.ContainsKey(elem.LevelId.Value))
            {
                return elem.LevelId.Value;
            }

            // 2. Agar FamilyInstance bo'lsa (eshik, deraza va h.k.) va uning Host'i (devor) bo'lsa
            if (elem is FamilyInstance fi && fi.Host != null && fi.Host.LevelId != null && fi.Host.LevelId != ElementId.InvalidElementId && levelElevMap.ContainsKey(fi.Host.LevelId.Value))
            {
                return fi.Host.LevelId.Value;
            }

            // 3. Built-in parametrlar orqali darajani qidirish
            BuiltInParameter[] levelParams = new[]
            {
                BuiltInParameter.FAMILY_LEVEL_PARAM,
                BuiltInParameter.SCHEDULE_LEVEL_PARAM,
                BuiltInParameter.INSTANCE_REFERENCE_LEVEL_PARAM,
                BuiltInParameter.ROOM_LEVEL_ID
            };

            foreach (var bp in levelParams)
            {
                var param = elem.get_Parameter(bp);
                if (param != null && param.HasValue)
                {
                    ElementId id = param.AsElementId();
                    if (id != null && id != ElementId.InvalidElementId && levelElevMap.ContainsKey(id.Value))
                    {
                        return id.Value;
                    }
                }
            }

            // 4. Balandlik (Z) bo'yicha eng mos qavatni aniqlash
            if (levelList.Count > 0)
            {
                long bestId = fallbackLevelId;
                double minDiff = double.MaxValue;
                foreach (var lvl in levelList)
                {
                    double diff = Math.Abs(elemCenterZ - lvl.Elevation);
                    if (diff < minDiff)
                    {
                        minDiff = diff;
                        bestId = lvl.Id;
                    }
                }
                return bestId;
            }

            return fallbackLevelId;
        }

        private static void ExtractSolidGeometry(
            Element elem,
            GeometryElement geomElem,
            Transform transform,
            List<double> positions,
            List<int> indices,
            ref double minX, ref double minY, ref double minZ,
            ref double maxX, ref double maxY, ref double maxZ)
        {
            foreach (GeometryObject geomObj in geomElem)
            {
                if (geomObj is Solid solid && !solid.Faces.IsEmpty)
                {
                    ExtractFaces(solid, transform, positions, indices, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                }
                else if (geomObj is Mesh mesh && mesh.NumTriangles > 0)
                {
                    // TopographySurface va to'g'ridan-to'g'ri to'r (Mesh) elementlari uchun
                    ExtractMesh(mesh, transform, positions, indices, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                }
                else if (geomObj is GeometryInstance instance)
                {
                    int countBefore = positions.Count;

                    // 1. Agar ildiz darajasida bo'lsak (transform.IsIdentity):
                    // instance.GetInstanceGeometry() Revit tomonidan butun elementni (eshik, deraza, mebel va h.k.)
                    // barcha qirqishlar, flip va devorga birikishlar bilan birga
                    // to'g'ridan-to'g'ri loyiha (world) koordinatalarida beradi.
                    if (transform.IsIdentity)
                    {
                        GeometryElement? instGeom = null;
                        try
                        {
                            instGeom = instance.GetInstanceGeometry();
                        }
                        catch { }

                        if (instGeom != null)
                        {
                            ExtractSolidGeometry(elem, instGeom, Transform.Identity, positions, indices, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                        }
                    }

                    // 2. Agar GetInstanceGeometry() bo'sh qaytgan bo'lsa yoki ichki (nested) instance bo'lsa:
                    // SymbolGeometry olinib, unga transform.Multiply(instance.Transform) qo'llaniladi.
                    // DIQQAT: fi.GetTotalTransform() ISHLATILMAYDI! Chunki SymbolGeometry aynan instance.Transform
                    // orqali to'g'ri loyiha koordinatalariga o'tadi.
                    if (positions.Count == countBefore)
                    {
                        GeometryElement? symGeom = null;
                        try
                        {
                            symGeom = instance.GetSymbolGeometry();
                        }
                        catch { }

                        if (symGeom != null)
                        {
                            Transform nextTransform = transform.Multiply(instance.Transform);
                            ExtractSolidGeometry(elem, symGeom, nextTransform, positions, indices, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
                        }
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
            int countBefore = positions.Count;
            foreach (Face face in solid.Faces)
            {
                Mesh? revitMesh = null;
                try
                {
                    revitMesh = face.Triangulate();
                }
                catch { }

                // Arkali yoki egri yuzalarda (arched windows/sweeps) standart triangulyatsiya
                // bo'sh qaytsa, 0.5, 0.1, 0.0, 1.0 darajali triangulyatsiya ishlatamiz
                if (revitMesh == null || revitMesh.NumTriangles == 0)
                {
                    try { revitMesh = face.Triangulate(0.5); } catch { }
                }
                if (revitMesh == null || revitMesh.NumTriangles == 0)
                {
                    try { revitMesh = face.Triangulate(0.1); } catch { }
                }
                if (revitMesh == null || revitMesh.NumTriangles == 0)
                {
                    try { revitMesh = face.Triangulate(0.0); } catch { }
                }
                if (revitMesh == null || revitMesh.NumTriangles == 0)
                {
                    try { revitMesh = face.Triangulate(1.0); } catch { }
                }

                if (revitMesh == null || revitMesh.NumTriangles == 0) continue;

                ExtractMesh(revitMesh, transform, positions, indices, ref minX, ref minY, ref minZ, ref maxX, ref maxY, ref maxZ);
            }

            // Agar face.Triangulate arkali yoki murakkab solidni triangulyatsiya qila olmasa,
            // butun solidni TessellateSolidOrShell orqali yechamiz
            if (positions.Count == countBefore)
            {
                try
                {
                    var controls = new SolidOrShellTessellationControls
                    {
                        LevelOfDetail = 0.25,
                        MinAngleInTriangle = 0.1,
                        MinExternalAngleBetweenTriangles = 0.25
                    };
                    TriangulatedSolidOrShell tessellated = SolidUtils.TessellateSolidOrShell(solid, controls);
                    bool isFlipped = transform.Determinant < 0;
                    for (int c = 0; c < tessellated.ShellComponentCount; c++)
                    {
                        TriangulatedShellComponent comp = tessellated.GetShellComponent(c);
                        int baseIndex = positions.Count / 3;
                        for (int v = 0; v < comp.VertexCount; v++)
                        {
                            XYZ pt = transform.OfPoint(comp.GetVertex(v));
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
                        for (int t = 0; t < comp.TriangleCount; t++)
                        {
                            TriangleInShellComponent tri = comp.GetTriangle(t);
                            if (isFlipped)
                            {
                                indices.Add(baseIndex + tri.VertexIndex0);
                                indices.Add(baseIndex + tri.VertexIndex2);
                                indices.Add(baseIndex + tri.VertexIndex1);
                            }
                            else
                            {
                                indices.Add(baseIndex + tri.VertexIndex0);
                                indices.Add(baseIndex + tri.VertexIndex1);
                                indices.Add(baseIndex + tri.VertexIndex2);
                            }
                        }
                    }
                }
                catch { }
            }
        }

        private static void ExtractMesh(
            Mesh revitMesh,
            Transform transform,
            List<double> positions,
            List<int> indices,
            ref double minX, ref double minY, ref double minZ,
            ref double maxX, ref double maxY, ref double maxZ)
        {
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

            bool isFlipped = transform.Determinant < 0;
            for (int i = 0; i < revitMesh.NumTriangles; i++)
            {
                MeshTriangle tri = revitMesh.get_Triangle(i);
                if (isFlipped)
                {
                    indices.Add(baseIndex + (int)tri.get_Index(0));
                    indices.Add(baseIndex + (int)tri.get_Index(2));
                    indices.Add(baseIndex + (int)tri.get_Index(1));
                }
                else
                {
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
                BuiltInCategory.OST_Stairs or BuiltInCategory.OST_Ramps => "#94A3B8",
                BuiltInCategory.OST_CurtainWallPanels => "#60A5FA",
                BuiltInCategory.OST_CurtainWallMullions => "#475569",
                BuiltInCategory.OST_Planting => "#4ADE80",
                BuiltInCategory.OST_Toposolid or BuiltInCategory.OST_Topography or BuiltInCategory.OST_Site or BuiltInCategory.OST_SiteProperty or BuiltInCategory.OST_BuildingPad => "#7C9082",
                BuiltInCategory.OST_Roads or BuiltInCategory.OST_Parking => "#475569",
                BuiltInCategory.OST_Fascia or BuiltInCategory.OST_Cornices or BuiltInCategory.OST_Reveals or BuiltInCategory.OST_Gutter or BuiltInCategory.OST_RoofSoffit or BuiltInCategory.OST_EdgeSlab => "#CBD5E1",
                BuiltInCategory.OST_LightingFixtures or BuiltInCategory.OST_ElectricalFixtures => "#FBBF24",
                BuiltInCategory.OST_MechanicalEquipment => "#94A3B8",
                BuiltInCategory.OST_SpecialityEquipment => "#60A5FA",
                BuiltInCategory.OST_Entourage => "#F472B6",
                BuiltInCategory.OST_StairsRailing or BuiltInCategory.OST_StairsRailingBaluster or BuiltInCategory.OST_Railings => "#94A3B8",
                BuiltInCategory.OST_Mass => "#CBD5E1",
                _ => "#CBD5E1"
            };
        }

        private static bool IsArchitectureOrSiteLink(RevitLinkInstance linkInst, Document linkDoc)
        {
            string combined = $"{linkInst.Name} {linkDoc.Title}".ToLowerInvariant();
            if (combined.Contains("struct") || combined.Contains("mep") ||
                combined.Contains("hvac") || combined.Contains("elec") ||
                combined.Contains("plumb") || combined.Contains("fire") ||
                combined.Contains("mech") || combined.Contains("pip") ||
                combined.Contains("duct") || combined.Contains("rebar") ||
                combined.Contains("konstr") || combined.Contains("armatur"))
            {
                return false;
            }
            return true;
        }

        private static LogicalOrFilter GetLinkMultiFilter()
        {
            var linkCategories = new List<BuiltInCategory>
            {
                BuiltInCategory.OST_Toposolid,
                BuiltInCategory.OST_Topography,
                BuiltInCategory.OST_Site,
                BuiltInCategory.OST_SiteProperty,
                BuiltInCategory.OST_BuildingPad,
                BuiltInCategory.OST_Roads,
                BuiltInCategory.OST_Parking,
                BuiltInCategory.OST_Planting,
                BuiltInCategory.OST_Entourage,
                BuiltInCategory.OST_Mass,
                BuiltInCategory.OST_GenericModel,
                BuiltInCategory.OST_Walls,
                BuiltInCategory.OST_Roofs,
                BuiltInCategory.OST_Floors
            };
            var linkCatFilters = new List<ElementFilter>(linkCategories.Count);
            foreach (var lcat in linkCategories)
            {
                linkCatFilters.Add(new ElementCategoryFilter(lcat));
            }
            return new LogicalOrFilter(linkCatFilters);
        }
    }
}
