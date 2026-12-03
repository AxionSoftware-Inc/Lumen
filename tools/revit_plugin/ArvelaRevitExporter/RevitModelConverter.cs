using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text.Encodings.Web;
using System.Text.Json;
using Autodesk.Revit.DB;
using Autodesk.Revit.DB.Structure;
using Autodesk.Revit.DB.Visual;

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

        private class ExtractedMeshPart
        {
            public List<double> Positions { get; } = new List<double>();
            public List<int> Indices { get; } = new List<int>();
            public double MinX = double.MaxValue, MinY = double.MaxValue, MinZ = double.MaxValue;
            public double MaxX = double.MinValue, MaxY = double.MinValue, MaxZ = double.MinValue;
            public ElementId MaterialId = ElementId.InvalidElementId;
            public bool IsGlass;

            public void Clear()
            {
                Positions.Clear();
                Indices.Clear();
                MinX = double.MaxValue; MinY = double.MaxValue; MinZ = double.MaxValue;
                MaxX = double.MinValue; MaxY = double.MinValue; MaxZ = double.MinValue;
                MaterialId = ElementId.InvalidElementId;
                IsGlass = false;
            }
        }

        public static ConversionSummary ExportDocument(Document doc, Stream outputStream)
        {
            var summary = new ConversionSummary();

            // 1. Darajalar (Levels) yig'ish
            var levelCollector = new FilteredElementCollector(doc).OfClass(typeof(Level));
            var levelElevMap = new Dictionary<long, double>();
            var levelList = new List<(long Id, string Name, double Elevation)>();

            foreach (Level lvl in levelCollector)
            {
                long lvlId = lvl.Id.GetId();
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
            var categories = GetExportCategories();
            var catFilters = new List<ElementFilter>();
            foreach (var cat in categories)
            {
                catFilters.Add(new ElementCategoryFilter(cat));
            }

            var multiFilter = new LogicalOrFilter(catFilters);

            View3D? default3D = FindBest3DView(doc);

            var geomOptions = new Options
            {
                DetailLevel = ViewDetailLevel.Fine,
                ComputeReferences = false,
                IncludeNonVisibleObjects = false
            };

            var jsonOptions = new JsonWriterOptions
            {
                Indented = false,
                Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
            };

            using (var writer = new Utf8JsonWriter(outputStream, jsonOptions))
            {
                writer.WriteStartObject(); // root
                writer.WriteString("format", "arvela_bim");
                writer.WriteNumber("version", 1);
                writer.WriteString("generator", "ArvelaRevitExporter");
                writer.WriteString("exported_at", DateTime.UtcNow.ToString("o"));

                writer.WriteStartObject("document");
                writer.WriteString("title", doc.Title);
                writer.WriteNumber("element_count_hint", 0);

                // Levels
                writer.WriteStartArray("levels");
                foreach (var lvl in levelList)
                {
                    writer.WriteStartObject();
                    writer.WriteNumber("id", lvl.Id);
                    writer.WriteString("name", lvl.Name);
                    writer.WriteNumber("elevation", lvl.Elevation);
                    writer.WriteEndObject();
                }
                writer.WriteEndArray();

                // Elements
                writer.WriteStartArray("elements");

                long maxId = 100000;
                foreach (var lvl in levelList)
                {
                    if (lvl.Id > maxId) maxId = lvl.Id;
                }

                var usedIds = new HashSet<long>(levelElevMap.Keys);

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
                    writer,
                    summary,
                    isLinked: false);

                // Bog'langan modellar (faqat Site / Topo / Context / Arch linklar; Structural va MEP o'tkazib yuboriladi)
                var linkCollector = new FilteredElementCollector(doc).OfClass(typeof(RevitLinkInstance));
                var linkMultiFilter = GetLinkMultiFilter();

                foreach (RevitLinkInstance linkInst in linkCollector)
                {
                    if (default3D != null && linkInst.IsHidden(default3D)) continue;
                    Document? linkDoc = null;
                    try { linkDoc = linkInst.GetLinkDocument(); } catch { }
                    if (linkDoc == null || !IsSiteOrContextLink(linkInst, linkDoc)) continue;

                    Transform linkTransform = Transform.Identity;
                    try { linkTransform = linkInst.GetTotalTransform(); } catch { }

                    View3D? link3D = FindBest3DView(linkDoc);

                    WriteElementsFromDocument(
                        linkDoc,
                        linkMultiFilter,
                        linkTransform,
                        geomOptions,
                        link3D,
                        levelElevMap,
                        levelList,
                        fallbackLevelId,
                        usedIds,
                        ref maxId,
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
                long lvlId = lvl.Id.GetId();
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
            var categories = GetExportCategories();
            var catFilters = new List<ElementFilter>();
            foreach (var cat in categories)
            {
                catFilters.Add(new ElementCategoryFilter(cat));
            }

            var multiFilter = new LogicalOrFilter(catFilters);

            View3D? default3D = FindBest3DView(doc);

            var geomOptions = new Options
            {
                DetailLevel = ViewDetailLevel.Fine,
                ComputeReferences = false,
                IncludeNonVisibleObjects = false
            };

            long maxId = 100000;
            foreach (var lvl in levelList)
            {
                if (lvl.Id > maxId) maxId = lvl.Id;
            }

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
                project,
                summary,
                isLinked: false);

            // 2b. Bog'langan (Linked) modellar: faqat Site / Topo / Context / Arch linklar eksport qilinadi
            var linkMultiFilter = GetLinkMultiFilter();
            var linkCollector = new FilteredElementCollector(doc).OfClass(typeof(RevitLinkInstance));

            foreach (RevitLinkInstance linkInst in linkCollector)
            {
                if (default3D != null && linkInst.IsHidden(default3D)) continue;
                Document? linkDoc = null;
                try { linkDoc = linkInst.GetLinkDocument(); } catch { }
                if (linkDoc == null || !IsSiteOrContextLink(linkInst, linkDoc)) continue;

                Transform linkTransform = Transform.Identity;
                try { linkTransform = linkInst.GetTotalTransform(); } catch { }

                View3D? link3D = FindBest3DView(linkDoc);

                CollectBinaryElements(
                    linkDoc,
                    linkMultiFilter,
                    linkTransform,
                    geomOptions,
                    link3D,
                    levelElevMap,
                    levelList,
                    fallbackLevelId,
                    usedIds,
                    ref maxId,
                    project,
                    summary,
                    isLinked: true);
            }

            // 3. Grid o'qlari, Xonalar (Rooms), FloorPlan va Section ko'rinishlarini yig'ish
            CollectBimAnnotationsAndViews(doc, levelElevMap, fallbackLevelId, usedIds, ref maxId, project);

            // Write compact binary format
            ArvelaBinaryWriter.Write(outputStream, project);

            return summary;
        }

        private static void CollectBimAnnotationsAndViews(
            Document doc,
            Dictionary<long, double> levelElevMap,
            long fallbackLevelId,
            HashSet<long> usedIds,
            ref long maxId,
            BinaryProjectDocument project)
        {
            var inv = System.Globalization.CultureInfo.InvariantCulture;

            // 1. Grid o'qlari (Structural/Architectural Grids)
            try
            {
                var grids = new FilteredElementCollector(doc).OfClass(typeof(Grid));
                foreach (Grid grid in grids)
                {
                    Curve? curve = null;
                    try { curve = grid.Curve; } catch { }
                    if (curve == null) continue;

                    XYZ p0 = curve.GetEndPoint(0);
                    XYZ p1 = curve.GetEndPoint(1);
                    long id = ++maxId;
                    usedIds.Add(id);

                    project.Elements.Add(new BinaryElementRecord
                    {
                        Id = id,
                        Kind = ArvelaBinaryConstants.KindProxy,
                        Name = grid.Name ?? "Grid",
                        LevelId = fallbackLevelId,
                        PosX = Math.Round((p0.X + p1.X) * 0.5 * FeetToMeters, 4),
                        PosY = Math.Round((p0.Y + p1.Y) * 0.5 * FeetToMeters, 4),
                        Vertices = Array.Empty<float>(),
                        Indices = Array.Empty<int>(),
                        Metadata = new Dictionary<string, string>
                        {
                            { "arvela_type", "grid" },
                            { "category", "Grids" },
                            { "tag", grid.Name ?? "Grid" },
                            { "start_x", Math.Round(p0.X * FeetToMeters, 4).ToString(inv) },
                            { "start_y", Math.Round(p0.Y * FeetToMeters, 4).ToString(inv) },
                            { "end_x", Math.Round(p1.X * FeetToMeters, 4).ToString(inv) },
                            { "end_y", Math.Round(p1.Y * FeetToMeters, 4).ToString(inv) },
                            { "revit_id", grid.Id.GetId().ToString() }
                        }
                    });
                }
            }
            catch { }

            // 2. Xonalar (Rooms)
            try
            {
                var boundaryOpts = new SpatialElementBoundaryOptions
                {
                    SpatialElementBoundaryLocation = SpatialElementBoundaryLocation.Finish
                };
                var rooms = new FilteredElementCollector(doc)
                    .OfCategory(BuiltInCategory.OST_Rooms)
                    .WhereElementIsNotElementType();

                foreach (Element elem in rooms)
                {
                    if (!(elem is SpatialElement room)) continue;
                    if (room.Location == null || room.Area <= 1e-4) continue;

                    long rawId = room.Id.GetId();
                    long id = !usedIds.Contains(rawId) ? rawId : ++maxId;
                    if (id > maxId) maxId = id;
                    usedIds.Add(id);

                    long lvlId = room.LevelId != ElementId.InvalidElementId && levelElevMap.ContainsKey(room.LevelId.GetId())
                        ? room.LevelId.GetId()
                        : fallbackLevelId;

                    string roomName = room.get_Parameter(BuiltInParameter.ROOM_NAME)?.AsString() ?? room.Name ?? "Room";
                    string roomNumber = room.Number ?? string.Empty;
                    double areaSqm = Math.Round(room.Area * 0.09290304, 3);
                    double perimM = Math.Round(room.Perimeter * FeetToMeters, 3);
                    double heightM = 3.0;
                    var hParam = room.get_Parameter(BuiltInParameter.ROOM_HEIGHT);
                    if (hParam != null && hParam.HasValue && hParam.AsDouble() > 0.1)
                    {
                        heightM = Math.Round(hParam.AsDouble() * FeetToMeters, 3);
                    }

                    double minX = double.MaxValue, minY = double.MaxValue;
                    double maxX = double.MinValue, maxY = double.MinValue;
                    var polyPts = new List<string>();

                    try
                    {
                        var loops = room.GetBoundarySegments(boundaryOpts);
                        if (loops != null && loops.Count > 0)
                        {
                            foreach (BoundarySegment seg in loops[0])
                            {
                                XYZ pt = seg.GetCurve().GetEndPoint(0);
                                double x = Math.Round(pt.X * FeetToMeters, 4);
                                double y = Math.Round(pt.Y * FeetToMeters, 4);
                                polyPts.Add($"{x.ToString(inv)},{y.ToString(inv)}");
                                if (x < minX) minX = x;
                                if (y < minY) minY = y;
                                if (x > maxX) maxX = x;
                                if (y > maxY) maxY = y;
                            }
                        }
                    }
                    catch { }

                    if (polyPts.Count < 3 && room.Location is LocationPoint lp)
                    {
                        double cx = Math.Round(lp.Point.X * FeetToMeters, 4);
                        double cy = Math.Round(lp.Point.Y * FeetToMeters, 4);
                        minX = cx - 1.0; maxX = cx + 1.0;
                        minY = cy - 1.0; maxY = cy + 1.0;
                    }
                    if (minX > maxX) { minX = 0; maxX = 1; minY = 0; maxY = 1; }

                    double posX = Math.Round((minX + maxX) * 0.5, 4);
                    double posY = Math.Round((minY + maxY) * 0.5, 4);
                    double width = Math.Max(0.2, Math.Round(maxX - minX, 4));
                    double depth = Math.Max(0.2, Math.Round(maxY - minY, 4));

                    var meta = new Dictionary<string, string>
                    {
                        { "arvela_type", "room" },
                        { "category", "Rooms" },
                        { "element_name", roomName },
                        { "number", roomNumber },
                        { "room_number", roomNumber },
                        { "area_m2", areaSqm.ToString(inv) },
                        { "perimeter_m", perimM.ToString(inv) },
                        { "height_m", heightM.ToString(inv) },
                        { "revit_id", rawId.ToString() }
                    };
                    if (polyPts.Count >= 3)
                    {
                        meta["boundary_polygon"] = string.Join(";", polyPts);
                    }

                    project.Elements.Add(new BinaryElementRecord
                    {
                        Id = id,
                        Kind = ArvelaBinaryConstants.KindRoom,
                        Name = roomName,
                        LevelId = lvlId,
                        PosX = posX,
                        PosY = posY,
                        PosZ = 0.0,
                        Width = width,
                        Depth = depth,
                        Height = heightM,
                        Vertices = Array.Empty<float>(),
                        Indices = Array.Empty<int>(),
                        Metadata = meta
                    });
                }
            }
            catch { }

            // 3. FloorPlan ko'rinishlari (ViewPlan)
            try
            {
                var viewPlans = new FilteredElementCollector(doc).OfClass(typeof(ViewPlan));
                foreach (ViewPlan vp in viewPlans)
                {
                    if (vp.IsTemplate) continue;
                    if (vp.ViewType != ViewType.FloorPlan && vp.ViewType != ViewType.CeilingPlan) continue;

                    long lvlId = vp.GenLevel != null && levelElevMap.ContainsKey(vp.GenLevel.Id.GetId())
                        ? vp.GenLevel.Id.GetId()
                        : fallbackLevelId;

                    double cutOffset = 1.2;
                    double topOffset = 2.4;
                    double bottomOffset = 0.0;
                    try
                    {
                        PlanViewRange vr = vp.GetViewRange();
                        cutOffset = Math.Round(vr.GetOffset(PlanViewPlane.CutPlane) * FeetToMeters, 3);
                        topOffset = Math.Round(vr.GetOffset(PlanViewPlane.TopClipPlane) * FeetToMeters, 3);
                        bottomOffset = Math.Round(vr.GetOffset(PlanViewPlane.BottomClipPlane) * FeetToMeters, 3);
                    }
                    catch { }

                    long id = ++maxId;
                    usedIds.Add(id);
                    project.Elements.Add(new BinaryElementRecord
                    {
                        Id = id,
                        Kind = ArvelaBinaryConstants.KindProxy,
                        Name = vp.Name ?? "Floor Plan",
                        LevelId = lvlId,
                        Vertices = Array.Empty<float>(),
                        Indices = Array.Empty<int>(),
                        Metadata = new Dictionary<string, string>
                        {
                            { "arvela_type", "floor_plan" },
                            { "category", "Views" },
                            { "view_type", vp.ViewType.ToString() },
                            { "cut_offset_m", cutOffset.ToString(inv) },
                            { "top_offset_m", topOffset.ToString(inv) },
                            { "bottom_offset_m", bottomOffset.ToString(inv) },
                            { "scale", vp.Scale.ToString(inv) },
                            { "revit_id", vp.Id.GetId().ToString() }
                        }
                    });
                }
            }
            catch { }

            // 4. Section qirqimlari (ViewSection)
            try
            {
                var sections = new FilteredElementCollector(doc).OfClass(typeof(ViewSection));
                foreach (ViewSection vs in sections)
                {
                    if (vs.IsTemplate || vs.ViewType != ViewType.Section) continue;
                    BoundingBoxXYZ? crop = null;
                    try { crop = vs.CropBox; } catch { }
                    if (crop == null || crop.Transform == null) continue;

                    XYZ p0 = crop.Transform.OfPoint(new XYZ(crop.Min.X, crop.Min.Y, 0));
                    XYZ p1 = crop.Transform.OfPoint(new XYZ(crop.Max.X, crop.Min.Y, 0));
                    if (p0.DistanceTo(p1) < 0.5) continue;

                    long id = ++maxId;
                    usedIds.Add(id);
                    project.Elements.Add(new BinaryElementRecord
                    {
                        Id = id,
                        Kind = ArvelaBinaryConstants.KindProxy,
                        Name = vs.Name ?? "Section",
                        LevelId = fallbackLevelId,
                        PosX = Math.Round((p0.X + p1.X) * 0.5 * FeetToMeters, 4),
                        PosY = Math.Round((p0.Y + p1.Y) * 0.5 * FeetToMeters, 4),
                        Vertices = Array.Empty<float>(),
                        Indices = Array.Empty<int>(),
                        Metadata = new Dictionary<string, string>
                        {
                            { "arvela_type", "section" },
                            { "category", "Sections" },
                            { "start_x", Math.Round(p0.X * FeetToMeters, 4).ToString(inv) },
                            { "start_y", Math.Round(p0.Y * FeetToMeters, 4).ToString(inv) },
                            { "end_x", Math.Round(p1.X * FeetToMeters, 4).ToString(inv) },
                            { "end_y", Math.Round(p1.Y * FeetToMeters, 4).ToString(inv) },
                            { "scale", vs.Scale.ToString(inv) },
                            { "revit_id", vs.Id.GetId().ToString() }
                        }
                    });
                }
            }
            catch { }
        }

        public static ConversionSummary ExportTecPackage(Document doc, Stream outputStream)
        {
            ConversionSummary summary;
            byte[] binaryBytes;
            using (var mem = new MemoryStream())
            {
                summary = ExportBinaryDocument(doc, mem);
                binaryBytes = mem.ToArray();
            }

            using (var archive = new ZipArchive(outputStream, ZipArchiveMode.Create, leaveOpen: true))
            {
                var manifestEntry = archive.CreateEntry("manifest.json", CompressionLevel.Optimal);
                using (var entryStream = manifestEntry.Open())
                using (var writer = new Utf8JsonWriter(entryStream, new JsonWriterOptions { Indented = true }))
                {
                    writer.WriteStartObject();
                    writer.WriteString("format", "tecton_project");
                    writer.WriteString("formatVersion", "0.1.0-alpha");
                    writer.WriteString("minEngineVersion", "0.1.0");
                    writer.WriteString("appVersion", "0.1.0-alpha");
                    writer.WriteString("projectId", "revit_" + Guid.NewGuid().ToString("N"));
                    writer.WriteString("name", doc.Title);
                    writer.WriteString("createdAt", DateTime.UtcNow.ToString("o"));
                    writer.WriteString("modifiedAt", DateTime.UtcNow.ToString("o"));
                    writer.WriteString("entryPoint", "model.tbe.bin");
                    writer.WriteNumber("binaryVersion", 1);
                    writer.WriteNumber("levelCount", summary.LevelCount);
                    writer.WriteNumber("elementCount", summary.ObjectCount);
                    writer.WriteEndObject();
                }

                var modelEntry = archive.CreateEntry("model.tbe.bin", CompressionLevel.Optimal);
                using (var entryStream = modelEntry.Open())
                {
                    entryStream.Write(binaryBytes, 0, binaryBytes.Length);
                }
            }

            return summary;
        }

        private static List<BuiltInCategory> GetExportCategories()
        {
            return new List<BuiltInCategory>
            {
                BuiltInCategory.OST_Walls,
                BuiltInCategory.OST_Doors,
                BuiltInCategory.OST_Windows,
                BuiltInCategory.OST_Floors,
                BuiltInCategory.OST_Roofs,
                BuiltInCategory.OST_Columns,
                BuiltInCategory.OST_StructuralColumns,
                BuiltInCategory.OST_StructuralFraming,
                BuiltInCategory.OST_StructuralFoundation,
                BuiltInCategory.OST_StructuralStiffener,
                BuiltInCategory.OST_StructuralTendons,
                BuiltInCategory.OST_Rebar,
                BuiltInCategory.OST_Coupler,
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
                BuiltInCategory.OST_LightingDevices,
                BuiltInCategory.OST_ElectricalFixtures,
                BuiltInCategory.OST_ElectricalEquipment,
                BuiltInCategory.OST_CableTray,
                BuiltInCategory.OST_CableTrayFitting,
                BuiltInCategory.OST_Conduit,
                BuiltInCategory.OST_ConduitFitting,
                BuiltInCategory.OST_FireAlarmDevices,
                BuiltInCategory.OST_CommunicationDevices,
                BuiltInCategory.OST_DataDevices,
                BuiltInCategory.OST_SecurityDevices,
                BuiltInCategory.OST_MechanicalEquipment,
                BuiltInCategory.OST_DuctCurves,
                BuiltInCategory.OST_DuctFitting,
                BuiltInCategory.OST_DuctAccessory,
                BuiltInCategory.OST_FlexDuctCurves,
                BuiltInCategory.OST_DuctTerminal,
                BuiltInCategory.OST_DuctInsulations,
                BuiltInCategory.OST_PipeCurves,
                BuiltInCategory.OST_PipeFitting,
                BuiltInCategory.OST_PipeAccessory,
                BuiltInCategory.OST_FlexPipeCurves,
                BuiltInCategory.OST_PipeInsulations,
                BuiltInCategory.OST_Sprinklers,
                BuiltInCategory.OST_ModelText
            };
        }

        private static bool IsSiteOrContextLink(RevitLinkInstance linkInst, Document linkDoc)
        {
            string combined = $"{linkInst.Name} {linkDoc.Title}".ToLowerInvariant();
            if (combined.Contains("struct") || combined.Contains("mep") ||
                combined.Contains("hvac") || combined.Contains("elec") ||
                combined.Contains("plumb") || combined.Contains("fire") ||
                combined.Contains("mech") || combined.Contains("pip") ||
                combined.Contains("duct") || combined.Contains("rebar"))
            {
                return false;
            }
            return true;
        }

        private static LogicalOrFilter GetLinkMultiFilter()
        {
            var linkCategories = GetExportCategories();
            var linkCatFilters = new List<ElementFilter>();
            foreach (var lcat in linkCategories)
            {
                linkCatFilters.Add(new ElementCategoryFilter(lcat));
            }
            return new LogicalOrFilter(linkCatFilters);
        }

        private static View3D? FindBest3DView(Document doc)
        {
            try
            {
                if (doc.ActiveView is View3D active3D && !active3D.IsTemplate)
                {
                    return active3D;
                }

                var views = new FilteredElementCollector(doc)
                    .OfClass(typeof(View3D))
                    .Cast<View3D>()
                    .Where(v => !v.IsTemplate)
                    .ToList();

                var defaultView = views.FirstOrDefault(v => v.Name.Contains("{3D}"));
                if (defaultView != null) return defaultView;

                return views.FirstOrDefault();
            }
            catch
            {
                return null;
            }
        }

        private static bool ShouldExportElement(Document sourceDoc, Element elem, View3D? active3D)
        {
            if (elem.Category == null) return false;

            // 1. Faol bo'lmagan Design Option lardagi elementlarni chiqarib tashlash
            try
            {
                if (elem.DesignOption != null && !elem.DesignOption.IsPrimary)
                    return false;
            }
            catch { }

            // 2. Buzilgan (Demolished) yoki kelajak (Future) fazadagi elementlarni o'tkazib yuborish
            try
            {
                // Agar element allaqachon buzilgan (demolished) bo'lsa, uni eksport qilmaymiz
                Parameter? phaseDemolishedParam = elem.get_Parameter(BuiltInParameter.PHASE_DEMOLISHED);
                if (phaseDemolishedParam != null && phaseDemolishedParam.HasValue)
                {
                    ElementId demoId = phaseDemolishedParam.AsElementId();
                    if (demoId != null && demoId != ElementId.InvalidElementId)
                    {
                        return false;
                    }
                }

                if (elem.DemolishedPhaseId != null && elem.DemolishedPhaseId != ElementId.InvalidElementId)
                {
                    return false;
                }

                if (active3D != null)
                {
                    Parameter? phaseParam = active3D.get_Parameter(BuiltInParameter.VIEW_PHASE);
                    if (phaseParam != null && phaseParam.HasValue)
                    {
                        ElementId phaseId = phaseParam.AsElementId();
                        if (phaseId != null && phaseId != ElementId.InvalidElementId)
                        {
                            ElementOnPhaseStatus status = elem.GetPhaseStatus(phaseId);
                            if (status == ElementOnPhaseStatus.Demolished || status == ElementOnPhaseStatus.Future)
                                return false;
                        }
                    }
                }
            }
            catch { }

            // 3. Faol 3D ko'rinishda yashirilgan element va kategoriyalarni o'tkazib yuborish
            if (active3D != null)
            {
                try
                {
                    if (elem.IsHidden(active3D)) return false;
                    if (active3D.GetCategoryHidden(elem.Category.Id)) return false;
                }
                catch { }
            }

            // 4. Curtain Wall (vitraj) va Stacked Wall ota-elementlarini solid devor qilib chiqarmaslik:
            // Vitraj panel va mullionlari alohida eksport qilinadi, aks holda ochiq joyda yopiq devor paydo bo'ladi.
            if (elem is Wall wall)
            {
                try
                {
                    if (wall.IsStackedWall) return false;
                    if (wall.WallType != null && wall.WallType.Kind == WallKind.Curtain)
                        return false;
                }
                catch { }
            }

            return true;
        }

        private static List<Element> GetAllExportableElements(Document sourceDoc, ElementFilter multiFilter, View3D? active3D)
        {
            var baseList = new FilteredElementCollector(sourceDoc)
                .WherePasses(multiFilter)
                .WhereElementIsNotElementType()
                .ToElements();

            var result = new List<Element>(baseList.Count);
            var seenIds = new HashSet<long>();

            foreach (var elem in baseList)
            {
                if (!ShouldExportElement(sourceDoc, elem, active3D)) continue;
                if (seenIds.Add(elem.Id.GetId()))
                {
                    result.Add(elem);
                }
            }

            // WallSweep (karnizlar, profillar) ni sinf darajasida ham kafolatli yig'ish
            try
            {
                var sweeps = new FilteredElementCollector(sourceDoc)
                    .OfClass(typeof(WallSweep))
                    .WhereElementIsNotElementType()
                    .ToElements();

                foreach (var sw in sweeps)
                {
                    if (!ShouldExportElement(sourceDoc, sw, active3D)) continue;
                    if (seenIds.Add(sw.Id.GetId()))
                    {
                        result.Add(sw);
                    }
                }
            }
            catch { }

            return result;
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
            BinaryProjectDocument project,
            ConversionSummary summary,
            bool isLinked)
        {
            var elements = GetAllExportableElements(sourceDoc, multiFilter, default3D);
            bool isLargeProject = elements.Count > 3000;
            Options effectiveGeomOptions = isLargeProject
                ? new Options
                {
                    DetailLevel = ViewDetailLevel.Medium,
                    ComputeReferences = false,
                    IncludeNonVisibleObjects = false
                }
                : geomOptions;
            var glassCache = new Dictionary<long, bool>();
            var symbolMeshCache = new Dictionary<long, CachedSymbolMesh?>();

            Options? fallbackViewOptions = default3D != null
                ? new Options
                {
                    ComputeReferences = false,
                    View = default3D,
                    IncludeNonVisibleObjects = false
                }
                : null;

            var partsByMat = new Dictionary<long, ExtractedMeshPart>();

            foreach (Element elem in elements)
            {
                if (elem.Category == null) continue;

                partsByMat.Clear();

                if (!TryExtractCachedSymbolGeometryByMaterial(
                        sourceDoc, elem, rootTransform, effectiveGeomOptions,
                        partsByMat, glassCache, symbolMeshCache, isLargeProject))
                {
                    ExtractElementGeometryByMaterial(
                        sourceDoc, elem, rootTransform, effectiveGeomOptions,
                        fallbackViewOptions, partsByMat, glassCache, isLargeProject);
                }

                var validParts = new List<ExtractedMeshPart>(partsByMat.Count);
                foreach (var kv in partsByMat)
                {
                    if (kv.Value.Positions.Count > 0 && kv.Value.Indices.Count > 0)
                    {
                        validParts.Add(kv.Value);
                    }
                }

                if (validParts.Count == 0) continue;

                long rawElemId = elem.Id.GetId();
                string catName = elem.Category.Name;
                BuiltInCategory bic = elem.Category.BuiltInCategory;
                bool usedPrimaryId = false;

                for (int pIdx = 0; pIdx < validParts.Count; pIdx++)
                {
                    var part = validParts[pIdx];
                    bool isPrimary = !usedPrimaryId;
                    long elemId = (isPrimary && !isLinked && !usedIds.Contains(rawElemId)) ? rawElemId : ++maxId;
                    if (elemId > maxId) maxId = elemId;
                    usedIds.Add(elemId);
                    if (isPrimary) usedPrimaryId = true;

                    long assignedLevelId = GetElementLevelId(elem, levelElevMap, levelList, (part.MinZ + part.MaxZ) * 0.5, fallbackLevelId);
                    double levelElevation = levelElevMap[assignedLevelId];

                    double width = Math.Max(0.01, Math.Round(part.MaxX - part.MinX, 4));
                    double depth = Math.Max(0.01, Math.Round(part.MaxY - part.MinY, 4));
                    double height = Math.Max(0.01, Math.Round(part.MaxZ - part.MinZ, 4));
                    double posX = Math.Round((part.MinX + part.MaxX) * 0.5, 4);
                    double posY = Math.Round((part.MinY + part.MaxY) * 0.5, 4);

                    var matInfo = ResolveMaterialInfoEx(sourceDoc, elem, part.MaterialId, bic, forceGlass: part.IsGlass);

                    float[] vertArray = new float[part.Positions.Count];
                    for (int i = 0; i < part.Positions.Count; i += 3)
                    {
                        vertArray[i] = (float)Math.Round(part.Positions[i], 4);
                        vertArray[i + 1] = (float)Math.Round(part.Positions[i + 1], 4);
                        vertArray[i + 2] = (float)Math.Round(part.Positions[i + 2] - levelElevation, 4);
                    }

                    string elemName = validParts.Count > 1
                        ? (matInfo.IsGlass ? $"{elem.Name} (Glass)" : $"{elem.Name} ({matInfo.Name})")
                        : elem.Name;

                    ushort recordKind = matInfo.IsGlass && validParts.Count > 1
                        ? ArvelaBinaryConstants.KindWindow
                        : ArvelaBinaryConstants.StringToKind(catName);

                    var record = new BinaryElementRecord
                    {
                        Id = elemId,
                        Kind = recordKind,
                        Name = elemName,
                        Revision = 0,
                        LevelId = assignedLevelId,
                        PosX = posX,
                        PosY = posY,
                        PosZ = 0.0,
                        Width = width,
                        Depth = depth,
                        Height = height,
                        Vertices = vertArray,
                        Indices = part.Indices.ToArray(),
                        Metadata = new Dictionary<string, string>
                        {
                            { "category", catName },
                            { "material_name", matInfo.Name },
                            { "material_color", matInfo.ColorHex },
                            { "material_category", matInfo.Category },
                            { "element_name", elem.Name },
                            { "revit_id", rawElemId.ToString() }
                        }
                    };

                    if (!isPrimary)
                        record.Metadata["parent_element_id"] = rawElemId.ToString();
                    if (matInfo.Transparency > 0)
                        record.Metadata["transparency"] = matInfo.Transparency.ToString();
                    if (matInfo.IsGlass)
                        record.Metadata["is_glass"] = "true";
                    if (matInfo.Roughness >= 0.0)
                        record.Metadata["material_roughness"] = Math.Round(matInfo.Roughness, 3).ToString(System.Globalization.CultureInfo.InvariantCulture);
                    if (matInfo.Metallic >= 0.0)
                        record.Metadata["material_metallic"] = Math.Round(matInfo.Metallic, 3).ToString(System.Globalization.CultureInfo.InvariantCulture);

                    if (isPrimary && elem is Wall revitWall && revitWall.Location is LocationCurve wallCurve && wallCurve.Curve is Line wallLine)
                    {
                        var p0 = rootTransform.OfPoint(wallLine.GetEndPoint(0));
                        var p1 = rootTransform.OfPoint(wallLine.GetEndPoint(1));
                        record.Metadata["axis_start_x"] = Math.Round(p0.X * FeetToMeters, 4).ToString(System.Globalization.CultureInfo.InvariantCulture);
                        record.Metadata["axis_start_y"] = Math.Round(p0.Y * FeetToMeters, 4).ToString(System.Globalization.CultureInfo.InvariantCulture);
                        record.Metadata["axis_end_x"] = Math.Round(p1.X * FeetToMeters, 4).ToString(System.Globalization.CultureInfo.InvariantCulture);
                        record.Metadata["axis_end_y"] = Math.Round(p1.Y * FeetToMeters, 4).ToString(System.Globalization.CultureInfo.InvariantCulture);
                        record.Metadata["thickness"] = Math.Round(revitWall.Width * FeetToMeters, 4).ToString(System.Globalization.CultureInfo.InvariantCulture);
                        record.Metadata["height"] = Math.Round(height, 4).ToString(System.Globalization.CultureInfo.InvariantCulture);
                    }

                    CopyElementTypeMetadata(sourceDoc, elem, record.Metadata);
                    CopyParametersToMetadata(elem, record.Metadata, isLargeProject);
                    PopulateMepMetadata(elem, bic, record.Metadata);

                    project.Elements.Add(record);
                    summary.ObjectCount++;
                    summary.TotalVertices += vertArray.Length / 3;
                    summary.TotalTriangles += part.Indices.Count / 3;
                }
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
            Utf8JsonWriter writer,
            ConversionSummary summary,
            bool isLinked)
        {
            var elements = GetAllExportableElements(sourceDoc, multiFilter, default3D);
            bool isLargeProject = elements.Count > 3000;
            Options effectiveGeomOptions = isLargeProject
                ? new Options
                {
                    DetailLevel = ViewDetailLevel.Medium,
                    ComputeReferences = false,
                    IncludeNonVisibleObjects = false
                }
                : geomOptions;
            var glassCache = new Dictionary<long, bool>();
            var symbolMeshCache = new Dictionary<long, CachedSymbolMesh?>();

            Options? fallbackViewOptions = default3D != null
                ? new Options
                {
                    ComputeReferences = false,
                    View = default3D,
                    IncludeNonVisibleObjects = false
                }
                : null;

            var opaquePart = new ExtractedMeshPart();
            var glassPart = new ExtractedMeshPart();

            foreach (Element elem in elements)
            {
                if (elem.Category == null) continue;

                opaquePart.Clear();
                glassPart.Clear();

                if (!TryExtractCachedSymbolGeometry(
                        sourceDoc, elem, rootTransform, effectiveGeomOptions,
                        opaquePart, glassPart, glassCache, symbolMeshCache, isLargeProject))
                {
                    ExtractElementGeometryParts(sourceDoc, elem, rootTransform, effectiveGeomOptions, fallbackViewOptions, opaquePart, glassPart, glassCache, isLargeProject);
                }

                bool hasOpaque = opaquePart.Positions.Count > 0 && opaquePart.Indices.Count > 0;
                bool hasGlass = glassPart.Positions.Count > 0 && glassPart.Indices.Count > 0;

                if (!hasOpaque && !hasGlass) continue;

                long rawElemId = elem.Id.GetId();
                string catName = elem.Category.Name;
                BuiltInCategory bic = elem.Category.BuiltInCategory;

                if (hasOpaque)
                {
                    long elemId = isLinked || usedIds.Contains(rawElemId) ? ++maxId : rawElemId;
                    if (elemId > maxId) maxId = elemId;
                    usedIds.Add(elemId);

                    long assignedLevelId = GetElementLevelId(elem, levelElevMap, levelList, (opaquePart.MinZ + opaquePart.MaxZ) * 0.5, fallbackLevelId);
                    double levelElevation = levelElevMap[assignedLevelId];

                    var matInfo = ResolveMaterialInfo(sourceDoc, elem, opaquePart.MaterialId, bic, forceGlass: false);

                    WriteSingleJsonElement(
                        writer,
                        elemId,
                        rawElemId,
                        hasGlass ? elem.Name + " (Frame)" : elem.Name,
                        assignedLevelId,
                        levelElevation,
                        opaquePart,
                        catName,
                        matInfo,
                        sourceDoc,
                        elem,
                        summary);
                }

                if (hasGlass)
                {
                    long glassElemId = (!hasOpaque && !isLinked && !usedIds.Contains(rawElemId)) ? rawElemId : ++maxId;
                    if (glassElemId > maxId) maxId = glassElemId;
                    usedIds.Add(glassElemId);

                    long assignedLevelId = GetElementLevelId(elem, levelElevMap, levelList, (glassPart.MinZ + glassPart.MaxZ) * 0.5, fallbackLevelId);
                    double levelElevation = levelElevMap[assignedLevelId];

                    var matInfo = ResolveMaterialInfo(sourceDoc, elem, glassPart.MaterialId, bic, forceGlass: true);

                    WriteSingleJsonElement(
                        writer,
                        glassElemId,
                        rawElemId,
                        hasOpaque ? elem.Name + " (Glass)" : elem.Name,
                        assignedLevelId,
                        levelElevation,
                        glassPart,
                        catName,
                        matInfo,
                        sourceDoc,
                        elem,
                        summary,
                        parentElemId: rawElemId);
                }
            }
        }

        private static void WriteSingleJsonElement(
            Utf8JsonWriter writer,
            long elemId,
            long rawElemId,
            string elementName,
            long assignedLevelId,
            double levelElevation,
            ExtractedMeshPart part,
            string catName,
            (string Name, string ColorHex, string Category, int Transparency, bool IsGlass) matInfo,
            Document sourceDoc,
            Element elem,
            ConversionSummary summary,
            long? parentElemId = null)
        {
            double width = Math.Max(0.01, Math.Round(part.MaxX - part.MinX, 4));
            double depth = Math.Max(0.01, Math.Round(part.MaxY - part.MinY, 4));
            double height = Math.Max(0.01, Math.Round(part.MaxZ - part.MinZ, 4));
            double posX = Math.Round((part.MinX + part.MaxX) * 0.5, 4);
            double posY = Math.Round((part.MinY + part.MaxY) * 0.5, 4);

            writer.WriteStartObject();
            writer.WriteNumber("id", elemId);
            writer.WriteString("name", elementName);
            writer.WriteNumber("revision", 0);

            writer.WriteStartObject("proxy");
            writer.WriteNumber("level_id", assignedLevelId);

            writer.WriteStartObject("position");
            writer.WriteNumber("x", posX);
            writer.WriteNumber("y", posY);
            writer.WriteEndObject();

            writer.WriteNumber("width", width);
            writer.WriteNumber("depth", depth);
            writer.WriteNumber("height", height);

            writer.WriteStartObject("mesh");
            writer.WriteStartArray("vertices");
            int vertCount = part.Positions.Count / 3;
            for (int i = 0; i < part.Positions.Count; i += 3)
            {
                writer.WriteStartObject();
                writer.WriteNumber("x", Math.Round(part.Positions[i], 4));
                writer.WriteNumber("y", Math.Round(part.Positions[i + 1], 4));
                writer.WriteNumber("z", Math.Round(part.Positions[i + 2] - levelElevation, 4));
                writer.WriteEndObject();
            }
            writer.WriteEndArray();

            writer.WriteStartArray("indices");
            foreach (int index in part.Indices)
            {
                writer.WriteNumberValue(index);
            }
            writer.WriteEndArray();
            writer.WriteEndObject(); // mesh
            writer.WriteEndObject(); // proxy

            writer.WriteStartObject("metadata");
            writer.WriteString("category", catName);
            writer.WriteString("material_name", matInfo.Name);
            writer.WriteString("material_color", matInfo.ColorHex);
            writer.WriteString("material_category", matInfo.Category);
            writer.WriteString("element_name", elem.Name);
            writer.WriteString("revit_id", rawElemId.ToString());

            if (parentElemId.HasValue)
                writer.WriteString("parent_element_id", parentElemId.Value.ToString());
            if (matInfo.Transparency > 0)
                writer.WriteString("transparency", matInfo.Transparency.ToString());
            if (matInfo.IsGlass)
                writer.WriteString("is_glass", "true");

            ElementType? elemType = sourceDoc.GetElement(elem.GetTypeId()) as ElementType;
            if (elemType != null)
            {
                if (!string.IsNullOrEmpty(elemType.FamilyName))
                    writer.WriteString("family_name", elemType.FamilyName);
                if (!string.IsNullOrEmpty(elemType.Name))
                    writer.WriteString("type_name", elemType.Name);
            }

            var metaMap = new Dictionary<string, string>();
            CopyParametersToMetadata(elem, metaMap);
            PopulateMepMetadata(elem, elem.Category?.BuiltInCategory ?? BuiltInCategory.INVALID, metaMap);
            foreach (var kvp in metaMap)
            {
                writer.WriteString(kvp.Key, kvp.Value);
            }

            writer.WriteEndObject(); // metadata
            writer.WriteEndObject(); // element

            summary.ObjectCount++;
            summary.TotalVertices += vertCount;
            summary.TotalTriangles += part.Indices.Count / 3;
        }

        private sealed class CachedMaterialSubMesh
        {
            public float[] Positions = Array.Empty<float>();
            public int[] Indices = Array.Empty<int>();
            public ElementId MaterialId = ElementId.InvalidElementId;
            public bool IsGlass;
        }

        private sealed class CachedSymbolMesh
        {
            public float[] OpaquePositions = Array.Empty<float>();
            public int[] OpaqueIndices = Array.Empty<int>();
            public ElementId OpaqueMaterialId = ElementId.InvalidElementId;
            public float[] GlassPositions = Array.Empty<float>();
            public int[] GlassIndices = Array.Empty<int>();
            public ElementId GlassMaterialId = ElementId.InvalidElementId;
            public List<CachedMaterialSubMesh> MaterialParts = new List<CachedMaterialSubMesh>();
        }

        private static bool IsCacheableSymbolCategory(BuiltInCategory bic)
        {
            switch (bic)
            {
                case BuiltInCategory.OST_Furniture:
                case BuiltInCategory.OST_FurnitureSystems:
                case BuiltInCategory.OST_Casework:
                case BuiltInCategory.OST_PlumbingFixtures:
                case BuiltInCategory.OST_LightingFixtures:
                case BuiltInCategory.OST_LightingDevices:
                case BuiltInCategory.OST_ElectricalFixtures:
                case BuiltInCategory.OST_ElectricalEquipment:
                case BuiltInCategory.OST_MechanicalEquipment:
                case BuiltInCategory.OST_SpecialityEquipment:
                case BuiltInCategory.OST_Planting:
                case BuiltInCategory.OST_Entourage:
                case BuiltInCategory.OST_Parking:
                case BuiltInCategory.OST_Sprinklers:
                case BuiltInCategory.OST_FireAlarmDevices:
                case BuiltInCategory.OST_CommunicationDevices:
                case BuiltInCategory.OST_DataDevices:
                case BuiltInCategory.OST_SecurityDevices:
                case BuiltInCategory.OST_DuctTerminal:
                case BuiltInCategory.OST_DuctFitting:
                case BuiltInCategory.OST_PipeFitting:
                case BuiltInCategory.OST_ConduitFitting:
                case BuiltInCategory.OST_CableTrayFitting:
                    return true;
                default:
                    return false;
            }
        }

        private static bool TryExtractCachedSymbolGeometry(
            Document sourceDoc,
            Element elem,
            Transform rootTransform,
            Options geomOptions,
            ExtractedMeshPart opaquePart,
            ExtractedMeshPart glassPart,
            Dictionary<long, bool> glassCache,
            Dictionary<long, CachedSymbolMesh?> symbolMeshCache,
            bool isLargeProject)
        {
            if (!(elem is FamilyInstance fi) || fi.Symbol == null || elem.Category == null)
                return false;
            if (fi.HasModifiedGeometry())
                return false;
            if (!IsCacheableSymbolCategory(elem.Category.BuiltInCategory))
                return false;

            long symId = fi.Symbol.Id.GetId();
            if (!symbolMeshCache.TryGetValue(symId, out CachedSymbolMesh? cached))
            {
                // Faqat bir marta local Symbol geometriyasini tesselyatsiya qilish
                var localOpaque = new ExtractedMeshPart();
                var localGlass = new ExtractedMeshPart();
                try
                {
                    GeometryElement? symGeom = fi.Symbol.get_Geometry(geomOptions);
                    if (symGeom != null)
                    {
                        ExtractSolidGeometry(
                            sourceDoc, elem, symGeom, Transform.Identity,
                            localOpaque, localGlass,
                            glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }

                if (localOpaque.Positions.Count == 0 && localGlass.Positions.Count == 0)
                {
                    symbolMeshCache[symId] = null;
                    return false;
                }

                cached = new CachedSymbolMesh
                {
                    OpaquePositions = localOpaque.Positions.Select(d => (float)d).ToArray(),
                    OpaqueIndices = localOpaque.Indices.ToArray(),
                    OpaqueMaterialId = localOpaque.MaterialId,
                    GlassPositions = localGlass.Positions.Select(d => (float)d).ToArray(),
                    GlassIndices = localGlass.Indices.ToArray(),
                    GlassMaterialId = localGlass.MaterialId
                };
                symbolMeshCache[symId] = cached;
            }

            if (cached == null) return false;

            Transform totalT;
            try { totalT = rootTransform.Multiply(fi.GetTotalTransform()); }
            catch { return false; }

            // CachedSymbolMesh ichidagi nuqtalar metrda (FeetToMeters ko'paytirilgan),
            // shuning uchun transform basis/origin ni ham metrda qo'llaymiz:
            XYZ bx = totalT.BasisX;
            XYZ by = totalT.BasisY;
            XYZ bz = totalT.BasisZ;
            double ox = totalT.Origin.X * FeetToMeters;
            double oy = totalT.Origin.Y * FeetToMeters;
            double oz = totalT.Origin.Z * FeetToMeters;

            if (cached.OpaquePositions.Length > 0 && cached.OpaqueIndices.Length > 0)
            {
                opaquePart.MaterialId = cached.OpaqueMaterialId;
                for (int i = 0; i < cached.OpaquePositions.Length; i += 3)
                {
                    double lx = cached.OpaquePositions[i];
                    double ly = cached.OpaquePositions[i + 1];
                    double lz = cached.OpaquePositions[i + 2];
                    double wx = lx * bx.X + ly * by.X + lz * bz.X + ox;
                    double wy = lx * bx.Y + ly * by.Y + lz * bz.Y + oy;
                    double wz = lx * bx.Z + ly * by.Z + lz * bz.Z + oz;
                    opaquePart.Positions.Add(wx);
                    opaquePart.Positions.Add(wy);
                    opaquePart.Positions.Add(wz);
                    UpdateBounds(opaquePart, wx, wy, wz);
                }
                opaquePart.Indices.AddRange(cached.OpaqueIndices);
            }

            if (cached.GlassPositions.Length > 0 && cached.GlassIndices.Length > 0)
            {
                glassPart.MaterialId = cached.GlassMaterialId;
                for (int i = 0; i < cached.GlassPositions.Length; i += 3)
                {
                    double lx = cached.GlassPositions[i];
                    double ly = cached.GlassPositions[i + 1];
                    double lz = cached.GlassPositions[i + 2];
                    double wx = lx * bx.X + ly * by.X + lz * bz.X + ox;
                    double wy = lx * bx.Y + ly * by.Y + lz * bz.Y + oy;
                    double wz = lx * bx.Z + ly * by.Z + lz * bz.Z + oz;
                    glassPart.Positions.Add(wx);
                    glassPart.Positions.Add(wy);
                    glassPart.Positions.Add(wz);
                    UpdateBounds(glassPart, wx, wy, wz);
                }
                glassPart.Indices.AddRange(cached.GlassIndices);
            }

            return true;
        }

        private static bool IsMaterialIdGlass(Document doc, ElementId matId, Dictionary<long, bool>? glassCache)
        {
            if (matId == null || matId == ElementId.InvalidElementId) return false;
            long id = matId.GetId();
            if (glassCache != null && glassCache.TryGetValue(id, out bool cached))
                return cached;

            bool isGlass = false;
            if (doc.GetElement(matId) is Material mat)
            {
                string lower = mat.Name.ToLowerInvariant();
                isGlass = mat.Transparency > 15 ||
                          lower.Contains("glass") || lower.Contains("shisha") ||
                          lower.Contains("oyna") || lower.Contains("vitraj") ||
                          lower.Contains("glaz");
            }
            if (glassCache != null) glassCache[id] = isGlass;
            return isGlass;
        }

        private static ExtractedMeshPart GetOrCreateMaterialPart(
            Document doc,
            Dictionary<long, ExtractedMeshPart> partsByMat,
            ElementId? matId,
            Dictionary<long, bool>? glassCache)
        {
            ElementId validId = (matId != null && matId != ElementId.InvalidElementId) ? matId : ElementId.InvalidElementId;
            long key = validId != ElementId.InvalidElementId ? validId.GetId() : -1L;
            if (!partsByMat.TryGetValue(key, out var part))
            {
                part = new ExtractedMeshPart
                {
                    MaterialId = validId,
                    IsGlass = IsMaterialIdGlass(doc, validId, glassCache),
                };
                partsByMat[key] = part;
            }
            return part;
        }

        private static bool TryExtractCachedSymbolGeometryByMaterial(
            Document sourceDoc,
            Element elem,
            Transform rootTransform,
            Options geomOptions,
            Dictionary<long, ExtractedMeshPart> partsByMat,
            Dictionary<long, bool> glassCache,
            Dictionary<long, CachedSymbolMesh?> symbolMeshCache,
            bool isLargeProject)
        {
            if (!(elem is FamilyInstance fi) || fi.Symbol == null || elem.Category == null)
                return false;
            if (fi.HasModifiedGeometry())
                return false;
            if (!IsCacheableSymbolCategory(elem.Category.BuiltInCategory))
                return false;

            long symId = fi.Symbol.Id.GetId();
            if (!symbolMeshCache.TryGetValue(symId, out CachedSymbolMesh? cached))
            {
                var localParts = new Dictionary<long, ExtractedMeshPart>();
                try
                {
                    GeometryElement? symGeom = fi.Symbol.get_Geometry(geomOptions);
                    if (symGeom != null)
                    {
                        ExtractSolidGeometryByMaterial(
                            sourceDoc, elem, symGeom, Transform.Identity,
                            localParts, glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }

                var subMeshes = new List<CachedMaterialSubMesh>();
                foreach (var kv in localParts)
                {
                    if (kv.Value.Positions.Count > 0 && kv.Value.Indices.Count > 0)
                    {
                        subMeshes.Add(new CachedMaterialSubMesh
                        {
                            Positions = kv.Value.Positions.Select(d => (float)d).ToArray(),
                            Indices = kv.Value.Indices.ToArray(),
                            MaterialId = kv.Value.MaterialId,
                            IsGlass = kv.Value.IsGlass,
                        });
                    }
                }

                if (subMeshes.Count == 0)
                {
                    symbolMeshCache[symId] = null;
                    return false;
                }

                cached = new CachedSymbolMesh { MaterialParts = subMeshes };
                symbolMeshCache[symId] = cached;
            }

            if (cached == null || cached.MaterialParts.Count == 0) return false;

            Transform totalT;
            try { totalT = rootTransform.Multiply(fi.GetTotalTransform()); }
            catch { return false; }

            XYZ bx = totalT.BasisX;
            XYZ by = totalT.BasisY;
            XYZ bz = totalT.BasisZ;
            double ox = totalT.Origin.X * FeetToMeters;
            double oy = totalT.Origin.Y * FeetToMeters;
            double oz = totalT.Origin.Z * FeetToMeters;

            foreach (var sub in cached.MaterialParts)
            {
                var target = GetOrCreateMaterialPart(sourceDoc, partsByMat, sub.MaterialId, glassCache);
                target.IsGlass = sub.IsGlass;
                int baseVertexOffset = target.Positions.Count / 3;
                for (int i = 0; i < sub.Positions.Length; i += 3)
                {
                    double lx = sub.Positions[i];
                    double ly = sub.Positions[i + 1];
                    double lz = sub.Positions[i + 2];
                    double wx = lx * bx.X + ly * by.X + lz * bz.X + ox;
                    double wy = lx * bx.Y + ly * by.Y + lz * bz.Y + oy;
                    double wz = lx * bx.Z + ly * by.Z + lz * bz.Z + oz;
                    target.Positions.Add(wx);
                    target.Positions.Add(wy);
                    target.Positions.Add(wz);
                    UpdateBounds(target, wx, wy, wz);
                }
                foreach (int idx in sub.Indices)
                {
                    target.Indices.Add(baseVertexOffset + idx);
                }
            }

            return true;
        }

        private static void ExtractElementGeometryByMaterial(
            Document sourceDoc,
            Element elem,
            Transform rootTransform,
            Options geomOptions,
            Options? fallbackViewOptions,
            Dictionary<long, ExtractedMeshPart> partsByMat,
            Dictionary<long, bool>? glassCache = null,
            bool isLargeProject = false)
        {
            bool isHostSweep = elem is WallSweep ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_Cornices ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_Reveals ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_Fascia ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_Gutter ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_RoofSoffit ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_EdgeSlab;

            bool isViewPriority = isHostSweep ||
                                  elem is Wall ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Walls ||
                                  elem is FamilyInstance ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Windows ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Doors ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_GenericModel ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Site ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Toposolid;

            if (isViewPriority && fallbackViewOptions != null)
            {
                try
                {
                    GeometryElement? viewGeom = elem.get_Geometry(fallbackViewOptions);
                    if (viewGeom != null)
                    {
                        ExtractSolidGeometryByMaterial(sourceDoc, elem, viewGeom, rootTransform, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }
            }

            if (partsByMat.Count == 0)
            {
                try
                {
                    GeometryElement? geomElem = elem.get_Geometry(geomOptions);
                    if (geomElem != null)
                    {
                        ExtractSolidGeometryByMaterial(sourceDoc, elem, geomElem, rootTransform, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }
            }

            if (partsByMat.Count == 0 && fallbackViewOptions != null)
            {
                try
                {
                    GeometryElement? viewGeom = elem.get_Geometry(fallbackViewOptions);
                    if (viewGeom != null)
                    {
                        ExtractSolidGeometryByMaterial(sourceDoc, elem, viewGeom, rootTransform, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }
            }

            if (partsByMat.Count == 0 && elem is FamilyInstance fi)
            {
                Options activeOpt = fallbackViewOptions ?? geomOptions;
                try
                {
                    GeometryElement? origGeom = fi.GetOriginalGeometry(activeOpt);
                    if (origGeom != null)
                    {
                        Transform totalT = rootTransform.Multiply(fi.GetTotalTransform());
                        ExtractSolidGeometryByMaterial(sourceDoc, elem, origGeom, totalT, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }

                if (partsByMat.Count == 0 && fi.Symbol != null)
                {
                    try
                    {
                        GeometryElement? symGeom = fi.Symbol.get_Geometry(activeOpt);
                        if (symGeom != null)
                        {
                            Transform totalT = rootTransform.Multiply(fi.GetTotalTransform());
                            ExtractSolidGeometryByMaterial(sourceDoc, elem, symGeom, totalT, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject);
                        }
                    }
                    catch { }
                }
            }

            if (partsByMat.Count == 0 && (elem is Rebar || elem is RebarInSystem))
            {
                var matId = elem.get_Parameter(BuiltInParameter.STRUCTURAL_MATERIAL_PARAM)?.AsElementId()
                            ?? elem.Category?.Material?.Id
                            ?? ElementId.InvalidElementId;
                var part = GetOrCreateMaterialPart(sourceDoc, partsByMat, matId, glassCache);
                TryExtractRebarFallbackGeometry(sourceDoc, elem, rootTransform, fallbackViewOptions, part);
                if (part.Positions.Count == 0)
                {
                    partsByMat.Remove(matId.GetId());
                }
            }
        }

        private static void ExtractSolidGeometryByMaterial(
            Document doc,
            Element elem,
            GeometryElement geomElem,
            Transform transform,
            Dictionary<long, ExtractedMeshPart> partsByMat,
            Dictionary<long, bool>? glassCache = null,
            bool isLargeProject = false)
        {
            foreach (GeometryObject geomObj in geomElem)
            {
                if (geomObj is Solid solid && !solid.Faces.IsEmpty)
                {
                    ExtractSolidFacesByMaterial(doc, solid, transform, partsByMat, glassCache, isLargeProject);
                }
                else if (geomObj is Mesh mesh && mesh.NumTriangles > 0)
                {
                    var part = GetOrCreateMaterialPart(doc, partsByMat, mesh.MaterialElementId, glassCache);
                    ExtractMesh(mesh, transform, part.Positions, part.Indices,
                        ref part.MinX, ref part.MinY, ref part.MinZ,
                        ref part.MaxX, ref part.MaxY, ref part.MaxZ);
                }
                else if (geomObj is GeometryInstance instance)
                {
                    int partsBefore = partsByMat.Values.Sum(p => p.Positions.Count);

                    GeometryElement? instGeom = null;
                    try { instGeom = instance.GetInstanceGeometry(); } catch { }
                    if (instGeom != null)
                    {
                        ExtractSolidGeometryByMaterial(doc, elem, instGeom, transform, partsByMat, glassCache, isLargeProject);
                    }

                    if (partsByMat.Values.Sum(p => p.Positions.Count) == partsBefore)
                    {
                        GeometryElement? symGeom = null;
                        try { symGeom = instance.GetSymbolGeometry(); } catch { }
                        if (symGeom != null)
                        {
                            Transform nextTransform = transform.Multiply(instance.Transform);
                            ExtractSolidGeometryByMaterial(doc, elem, symGeom, nextTransform, partsByMat, glassCache, isLargeProject);
                        }
                    }
                }
            }
        }

        private static void ExtractSolidFacesByMaterial(
            Document doc,
            Solid solid,
            Transform transform,
            Dictionary<long, ExtractedMeshPart> partsByMat,
            Dictionary<long, bool>? glassCache,
            bool isLargeProject)
        {
            bool hasCurvedFace = false;
            ElementId? singleMatId = null;
            bool multipleMaterials = false;

            foreach (Face face in solid.Faces)
            {
                if (!(face is PlanarFace)) hasCurvedFace = true;

                ElementId fMat = face.MaterialElementId ?? ElementId.InvalidElementId;
                if (singleMatId == null)
                {
                    singleMatId = fMat;
                }
                else if (singleMatId.GetId() != fMat.GetId())
                {
                    multipleMaterials = true;
                }
            }

            if (!multipleMaterials && hasCurvedFace && solid.Volume > 1e-7)
            {
                var singlePart = GetOrCreateMaterialPart(doc, partsByMat, singleMatId, glassCache);
                int countBefore = singlePart.Positions.Count;
                try
                {
                    var controls = new SolidOrShellTessellationControls
                    {
                        LevelOfDetail = isLargeProject ? 0.25 : 0.5
                    };
                    TriangulatedSolidOrShell shell = SolidUtils.TessellateSolidOrShell(solid, controls);
                    AddTessellatedShell(shell, transform, singlePart);
                    if (singlePart.Positions.Count > countBefore) return;
                }
                catch
                {
                    try
                    {
                        var fallbackControls = new SolidOrShellTessellationControls { LevelOfDetail = 0.1 };
                        TriangulatedSolidOrShell shell = SolidUtils.TessellateSolidOrShell(solid, fallbackControls);
                        AddTessellatedShell(shell, transform, singlePart);
                        if (singlePart.Positions.Count > countBefore) return;
                    }
                    catch { }
                }
            }

            foreach (Face face in solid.Faces)
            {
                var part = GetOrCreateMaterialPart(doc, partsByMat, face.MaterialElementId, glassCache);
                Mesh? revitMesh = null;
                try { revitMesh = face.Triangulate(); } catch { }

                if (revitMesh == null || revitMesh.NumTriangles == 0)
                {
                    double[] lods = new[] { 0.5, 0.2, 0.8, 1.0, 0.1, 0.05, 0.01 };
                    foreach (var lod in lods)
                    {
                        try { revitMesh = face.Triangulate(lod); } catch { }
                        if (revitMesh != null && revitMesh.NumTriangles > 0) break;
                    }
                }

                if (revitMesh != null && revitMesh.NumTriangles > 0)
                {
                    ExtractMesh(revitMesh, transform, part.Positions, part.Indices,
                        ref part.MinX, ref part.MinY, ref part.MinZ,
                        ref part.MaxX, ref part.MaxY, ref part.MaxZ);
                }
                else
                {
                    try { ExtractFaceFromEdges(face, transform, part); } catch { }
                }
            }
        }

        private static void ExtractElementGeometryParts(
            Document sourceDoc,
            Element elem,
            Transform rootTransform,
            Options geomOptions,
            Options? fallbackViewOptions,
            ExtractedMeshPart opaquePart,
            ExtractedMeshPart glassPart,
            Dictionary<long, bool>? glassCache = null,
            bool isLargeProject = false)
        {
            bool isHostSweep = elem is WallSweep ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_Cornices ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_Reveals ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_Fascia ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_Gutter ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_RoofSoffit ||
                               elem.Category?.BuiltInCategory == BuiltInCategory.OST_EdgeSlab;

            bool isViewPriority = isHostSweep ||
                                  elem is Wall ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Walls ||
                                  elem is FamilyInstance ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Windows ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Doors ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_GenericModel ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Site ||
                                  elem.Category?.BuiltInCategory == BuiltInCategory.OST_Toposolid;

            // 1. Agar element View talab qilsa (karniz, sweep, deraza, fasad dekoratsiyasi) va fallbackViewOptions mavjud bo'lsa:
            if (isViewPriority && fallbackViewOptions != null)
            {
                try
                {
                    GeometryElement? viewGeom = elem.get_Geometry(fallbackViewOptions);
                    if (viewGeom != null)
                    {
                        ExtractSolidGeometry(sourceDoc, elem, viewGeom, rootTransform, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }
            }

            // 2. Standart Fine options orqali geometriya olish (agar view berilmagan yoki bo'sh bo'lsa)
            if (opaquePart.Positions.Count == 0 && glassPart.Positions.Count == 0)
            {
                try
                {
                    GeometryElement? geomElem = elem.get_Geometry(geomOptions);
                    if (geomElem != null)
                    {
                        ExtractSolidGeometry(sourceDoc, elem, geomElem, rootTransform, opaquePart, glassPart);
                    }
                }
                catch { }
            }

            // 3. Fallback View options (3D view) orqali geometriya olish
            if ((opaquePart.Positions.Count == 0 && glassPart.Positions.Count == 0) && fallbackViewOptions != null)
            {
                try
                {
                    GeometryElement? viewGeom = elem.get_Geometry(fallbackViewOptions);
                    if (viewGeom != null)
                    {
                        ExtractSolidGeometry(sourceDoc, elem, viewGeom, rootTransform, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }
            }

            // 4. FamilyInstance (arkali deraza, eshik, dekoratsiya) qirqilmagan bo'lsa yoki cut muvaffaqiyatsiz bo'lsa:
            // GetOriginalGeometry va Symbol orqali geometriya olish
            if (opaquePart.Positions.Count == 0 && glassPart.Positions.Count == 0 && elem is FamilyInstance fi)
            {
                Options activeOpt = fallbackViewOptions ?? geomOptions;
                try
                {
                    GeometryElement? origGeom = fi.GetOriginalGeometry(activeOpt);
                    if (origGeom != null)
                    {
                        Transform totalT = rootTransform.Multiply(fi.GetTotalTransform());
                        ExtractSolidGeometry(sourceDoc, elem, origGeom, totalT, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject);
                    }
                }
                catch { }

                if (opaquePart.Positions.Count == 0 && glassPart.Positions.Count == 0 && fi.Symbol != null)
                {
                    try
                    {
                        GeometryElement? symGeom = fi.Symbol.get_Geometry(activeOpt);
                        if (symGeom != null)
                        {
                            Transform totalT = rootTransform.Multiply(fi.GetTotalTransform());
                            ExtractSolidGeometry(sourceDoc, elem, symGeom, totalT, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject);
                        }
                    }
                    catch { }
                }
            }

            if (opaquePart.Positions.Count == 0 && glassPart.Positions.Count == 0 && (elem is Rebar || elem is RebarInSystem))
            {
                TryExtractRebarFallbackGeometry(sourceDoc, elem, rootTransform, fallbackViewOptions, opaquePart);
            }
        }

        private static void TryExtractRebarFallbackGeometry(
            Document sourceDoc,
            Element elem,
            Transform rootTransform,
            Options? fallbackViewOptions,
            ExtractedMeshPart targetPart)
        {
            try
            {
                if (elem is Rebar rebar)
                {
                    var barType = sourceDoc.GetElement(rebar.GetTypeId()) as RebarBarType;
                    double diameterFeet = barType != null && barType.BarModelDiameter > 1e-6
                        ? barType.BarModelDiameter
                        : (12.0 / 304.8);
                    double radiusMeters = diameterFeet * 0.5 * FeetToMeters;

                    int barCount = rebar.NumberOfBarPositions;
                    for (int i = 0; i < barCount; i++)
                    {
                        if (!rebar.DoesBarExistAtPosition(i)) continue;
                        IList<Curve>? curves = null;
                        try
                        {
                            curves = rebar.GetTransformedCenterlineCurves(
                                false, false, false, MultiplanarOption.IncludeAllMultiplanarCurves, i);
                        }
                        catch
                        {
                            try
                            {
                                curves = rebar.GetCenterlineCurves(
                                    false, false, false, MultiplanarOption.IncludeAllMultiplanarCurves, i);
                            }
                            catch { }
                        }
                        if (curves == null) continue;
                        foreach (var curve in curves)
                        {
                            AppendTessellatedRebarCurve(curve, rootTransform, radiusMeters, targetPart);
                        }
                    }
                }
                else if (elem is RebarInSystem rebarInSys)
                {
                    var barType = sourceDoc.GetElement(rebarInSys.GetTypeId()) as RebarBarType;
                    double diameterFeet = barType != null && barType.BarModelDiameter > 1e-6
                        ? barType.BarModelDiameter
                        : (12.0 / 304.8);
                    double radiusMeters = diameterFeet * 0.5 * FeetToMeters;

                    int barCount = rebarInSys.NumberOfBarPositions;
                    for (int i = 0; i < barCount; i++)
                    {
                        if (!rebarInSys.DoesBarExistAtPosition(i)) continue;
                        IList<Curve>? curves = null;
                        try
                        {
                            curves = rebarInSys.GetCenterlineCurves(false, false, false);
                        }
                        catch { }
                        if (curves == null) continue;
                        foreach (var curve in curves)
                        {
                            AppendTessellatedRebarCurve(curve, rootTransform, radiusMeters, targetPart);
                        }
                    }
                }
            }
            catch { }
        }

        private static void AppendTessellatedRebarCurve(
            Curve curve,
            Transform transform,
            double radiusMeters,
            ExtractedMeshPart part)
        {
            IList<XYZ>? pts = null;
            try { pts = curve.Tessellate(); } catch { }
            if (pts == null || pts.Count < 2) return;

            for (int i = 0; i < pts.Count - 1; i++)
            {
                XYZ a = transform.OfPoint(pts[i]);
                XYZ b = transform.OfPoint(pts[i + 1]);
                double ax = a.X * FeetToMeters, ay = a.Y * FeetToMeters, az = a.Z * FeetToMeters;
                double bx = b.X * FeetToMeters, by = b.Y * FeetToMeters, bz = b.Z * FeetToMeters;
                AppendHexPrismSegment(ax, ay, az, bx, by, bz, radiusMeters, part);
            }
        }

        private static void AppendHexPrismSegment(
            double ax, double ay, double az,
            double bx, double by, double bz,
            double radius,
            ExtractedMeshPart part)
        {
            double dx = bx - ax, dy = by - ay, dz = bz - az;
            double len = Math.Sqrt(dx * dx + dy * dy + dz * dz);
            if (len < 1e-5) return;

            double ux = dx / len, uy = dy / len, uz = dz / len;
            // Orthonormal basis perpendicular to (ux, uy, uz)
            double refX = Math.Abs(uz) < 0.9 ? 0.0 : 1.0;
            double refY = 0.0;
            double refZ = Math.Abs(uz) < 0.9 ? 1.0 : 0.0;

            double nx = uy * refZ - uz * refY;
            double ny = uz * refX - ux * refZ;
            double nz = ux * refY - uy * refX;
            double nLen = Math.Sqrt(nx * nx + ny * ny + nz * nz);
            if (nLen < 1e-8) return;
            nx /= nLen; ny /= nLen; nz /= nLen;

            double vx = uy * nz - uz * ny;
            double vy = uz * nx - ux * nz;
            double vz = ux * ny - uy * nx;

            const int sides = 6;
            int baseIdx = part.Positions.Count / 3;

            for (int ring = 0; ring < 2; ring++)
            {
                double cx = ring == 0 ? ax : bx;
                double cy = ring == 0 ? ay : by;
                double cz = ring == 0 ? az : bz;
                for (int s = 0; s < sides; s++)
                {
                    double angle = (2.0 * Math.PI * s) / sides;
                    double c = Math.Cos(angle) * radius;
                    double sn = Math.Sin(angle) * radius;
                    double px = cx + nx * c + vx * sn;
                    double py = cy + ny * c + vy * sn;
                    double pz = cz + nz * c + vz * sn;

                    part.Positions.Add(px);
                    part.Positions.Add(py);
                    part.Positions.Add(pz);

                    if (px < part.MinX) part.MinX = px;
                    if (py < part.MinY) part.MinY = py;
                    if (pz < part.MinZ) part.MinZ = pz;
                    if (px > part.MaxX) part.MaxX = px;
                    if (py > part.MaxY) part.MaxY = py;
                    if (pz > part.MaxZ) part.MaxZ = pz;
                }
            }

            for (int s = 0; s < sides; s++)
            {
                int next = (s + 1) % sides;
                int a0 = baseIdx + s;
                int a1 = baseIdx + next;
                int b0 = baseIdx + sides + s;
                int b1 = baseIdx + sides + next;

                part.Indices.Add(a0);
                part.Indices.Add(b0);
                part.Indices.Add(a1);

                part.Indices.Add(a1);
                part.Indices.Add(b0);
                part.Indices.Add(b1);
            }
        }

        private static void ExtractSolidGeometry(
            Document doc,
            Element elem,
            GeometryElement geomElem,
            Transform transform,
            ExtractedMeshPart opaquePart,
            ExtractedMeshPart glassPart,
            bool isNestedInstance = false,
            Dictionary<long, bool>? glassCache = null,
            bool isLargeProject = false)
        {
            foreach (GeometryObject geomObj in geomElem)
            {
                if (geomObj is Solid solid && !solid.Faces.IsEmpty)
                {
                    bool isGlass = IsSolidGlass(doc, solid, glassCache);
                    ExtractedMeshPart targetPart = isGlass ? glassPart : opaquePart;

                    if (targetPart.MaterialId == ElementId.InvalidElementId)
                    {
                        ElementId sMatId = GetSolidMaterialId(solid);
                        if (sMatId != ElementId.InvalidElementId)
                        {
                            targetPart.MaterialId = sMatId;
                        }
                    }

                    ExtractSolidFaces(solid, transform, targetPart, isLargeProject);
                }
                else if (geomObj is Mesh mesh && mesh.NumTriangles > 0)
                {
                    ExtractMesh(mesh, transform, opaquePart.Positions, opaquePart.Indices,
                        ref opaquePart.MinX, ref opaquePart.MinY, ref opaquePart.MinZ,
                        ref opaquePart.MaxX, ref opaquePart.MaxY, ref opaquePart.MaxZ);
                }
                else if (geomObj is GeometryInstance instance)
                {
                    int countBefore = opaquePart.Positions.Count + glassPart.Positions.Count;

                    // 1. GetInstanceGeometry() orqali to'liq koordinata va qirqishlarni olish
                    GeometryElement? instGeom = null;
                    try { instGeom = instance.GetInstanceGeometry(); } catch { }

                    if (instGeom != null)
                    {
                        ExtractSolidGeometry(doc, elem, instGeom, transform, opaquePart, glassPart, isNestedInstance: true, glassCache: glassCache, isLargeProject: isLargeProject);
                    }

                    // 2. Agar GetInstanceGeometry() bo'sh qaytgan bo'lsa:
                    // SymbolGeometry olinib, unga transform.Multiply(instance.Transform) qo'llaniladi.
                    if (opaquePart.Positions.Count + glassPart.Positions.Count == countBefore)
                    {
                        GeometryElement? symGeom = null;
                        try { symGeom = instance.GetSymbolGeometry(); } catch { }

                        if (symGeom != null)
                        {
                            Transform nextTransform = transform.Multiply(instance.Transform);
                            ExtractSolidGeometry(doc, elem, symGeom, nextTransform, opaquePart, glassPart, isNestedInstance: true, glassCache: glassCache, isLargeProject: isLargeProject);
                        }
                    }
                }
            }
        }

        private static bool IsSolidGlass(Document doc, Solid solid, Dictionary<long, bool>? glassCache = null)
        {
            foreach (Face face in solid.Faces)
            {
                if (face.MaterialElementId != null && face.MaterialElementId != ElementId.InvalidElementId)
                {
                    long matId = face.MaterialElementId.GetId();
                    if (glassCache != null && glassCache.TryGetValue(matId, out bool cached))
                    {
                        if (cached) return true;
                        continue;
                    }
                    bool isGlassMat = false;
                    if (doc.GetElement(face.MaterialElementId) is Material mat)
                    {
                        string lower = mat.Name.ToLowerInvariant();
                        isGlassMat = mat.Transparency > 15 ||
                            lower.Contains("glass") || lower.Contains("shisha") ||
                            lower.Contains("oyna") || lower.Contains("vitraj") ||
                            lower.Contains("glaz");
                    }
                    if (glassCache != null) glassCache[matId] = isGlassMat;
                    if (isGlassMat) return true;
                }
            }
            return false;
        }

        private static ElementId GetSolidMaterialId(Solid solid)
        {
            foreach (Face face in solid.Faces)
            {
                if (face.MaterialElementId != null && face.MaterialElementId != ElementId.InvalidElementId)
                {
                    return face.MaterialElementId;
                }
            }
            return ElementId.InvalidElementId;
        }

        private static void ExtractSolidFaces(
            Solid solid,
            Transform transform,
            ExtractedMeshPart part,
            bool isLargeProject = false)
        {
            int countBefore = part.Positions.Count;

            // Arkalar, silindrlar, aylanma va nostandart egri yuzalar borligini aniqlash
            bool hasCurvedFace = false;
            foreach (Face face in solid.Faces)
            {
                if (!(face is PlanarFace))
                {
                    hasCurvedFace = true;
                    break;
                }
            }

            bool tessellated = false;

            // Arkali derazalar va karniz / dekoratsiyalar uchun SolidUtils.TessellateSolidOrShell
            if (hasCurvedFace && solid.Volume > 1e-7)
            {
                try
                {
                    var controls = new SolidOrShellTessellationControls
                    {
                        LevelOfDetail = isLargeProject ? 0.25 : 0.5
                    };
                    TriangulatedSolidOrShell shell = SolidUtils.TessellateSolidOrShell(solid, controls);
                    AddTessellatedShell(shell, transform, part);
                    tessellated = part.Positions.Count > countBefore;
                }
                catch
                {
                    try
                    {
                        var fallbackControls = new SolidOrShellTessellationControls
                        {
                            LevelOfDetail = 0.1
                        };
                        TriangulatedSolidOrShell shell = SolidUtils.TessellateSolidOrShell(solid, fallbackControls);
                        AddTessellatedShell(shell, transform, part);
                        tessellated = part.Positions.Count > countBefore;
                    }
                    catch { }
                }
            }

            // Agar solidda egri yuzalar bo'lmasa yoki SolidUtils o'xshamasa:
            // Yuzama-yuza triangulyatsiya
            if (!tessellated)
            {
                foreach (Face face in solid.Faces)
                {
                    Mesh? revitMesh = null;
                    try { revitMesh = face.Triangulate(); } catch { }

                    if (revitMesh == null || revitMesh.NumTriangles == 0)
                    {
                        double[] lods = new[] { 0.5, 0.2, 0.8, 1.0, 0.1, 0.05, 0.01 };
                        foreach (var lod in lods)
                        {
                            try { revitMesh = face.Triangulate(lod); } catch { }
                            if (revitMesh != null && revitMesh.NumTriangles > 0) break;
                        }
                    }

                    if (revitMesh != null && revitMesh.NumTriangles > 0)
                    {
                        ExtractMesh(revitMesh, transform, part.Positions, part.Indices,
                            ref part.MinX, ref part.MinY, ref part.MinZ,
                            ref part.MaxX, ref part.MaxY, ref part.MaxZ);
                    }
                    else
                    {
                        // Arkali murakkab yuzalar (face.Triangulate null bo'lganda):
                        // Qirralardan (Edge curve loops) to'liq triangulyatsiya
                        try
                        {
                            ExtractFaceFromEdges(face, transform, part);
                        }
                        catch { }
                    }
                }
            }
        }

        private static void ExtractFaceFromEdges(Face face, Transform transform, ExtractedMeshPart part)
        {
            var loops = face.GetEdgesAsCurveLoops();
            if (loops == null || loops.Count == 0) return;

            foreach (var loop in loops)
            {
                var pts = new List<XYZ>();
                foreach (Curve curve in loop)
                {
                    IList<XYZ> tess = curve.Tessellate();
                    if (tess != null && tess.Count > 0)
                    {
                        for (int i = 0; i < tess.Count - 1; i++)
                        {
                            pts.Add(tess[i]);
                        }
                    }
                }

                if (pts.Count < 3) continue;

                // Centroid (markaziy nuqta)
                double cx = 0, cy = 0, cz = 0;
                foreach (var p in pts)
                {
                    cx += p.X; cy += p.Y; cz += p.Z;
                }
                cx /= pts.Count; cy /= pts.Count; cz /= pts.Count;
                XYZ center = new XYZ(cx, cy, cz);

                int baseIdx = part.Positions.Count / 3;

                XYZ ptCenter = transform.OfPoint(center);
                double mcx = ptCenter.X * FeetToMeters;
                double mcy = ptCenter.Y * FeetToMeters;
                double mcz = ptCenter.Z * FeetToMeters;
                part.Positions.Add(mcx);
                part.Positions.Add(mcy);
                part.Positions.Add(mcz);
                UpdateBounds(part, mcx, mcy, mcz);

                for (int i = 0; i < pts.Count; i++)
                {
                    XYZ ptTrans = transform.OfPoint(pts[i]);
                    double mx = ptTrans.X * FeetToMeters;
                    double my = ptTrans.Y * FeetToMeters;
                    double mz = ptTrans.Z * FeetToMeters;
                    part.Positions.Add(mx);
                    part.Positions.Add(my);
                    part.Positions.Add(mz);
                    UpdateBounds(part, mx, my, mz);
                }

                bool isFlipped = transform.Determinant < 0;
                for (int i = 0; i < pts.Count; i++)
                {
                    int next = (i + 1) % pts.Count;
                    if (isFlipped)
                    {
                        part.Indices.Add(baseIdx);
                        part.Indices.Add(baseIdx + 1 + next);
                        part.Indices.Add(baseIdx + 1 + i);
                    }
                    else
                    {
                        part.Indices.Add(baseIdx);
                        part.Indices.Add(baseIdx + 1 + i);
                        part.Indices.Add(baseIdx + 1 + next);
                    }
                }
            }
        }

        private static void UpdateBounds(ExtractedMeshPart part, double x, double y, double z)
        {
            if (x < part.MinX) part.MinX = x;
            if (y < part.MinY) part.MinY = y;
            if (z < part.MinZ) part.MinZ = z;
            if (x > part.MaxX) part.MaxX = x;
            if (y > part.MaxY) part.MaxY = y;
            if (z > part.MaxZ) part.MaxZ = z;
        }

        private static void AddTessellatedShell(
            TriangulatedSolidOrShell tessellated,
            Transform transform,
            ExtractedMeshPart part)
        {
            bool isFlipped = transform.Determinant < 0;
            for (int c = 0; c < tessellated.ShellComponentCount; c++)
            {
                TriangulatedShellComponent comp = tessellated.GetShellComponent(c);
                int baseIndex = part.Positions.Count / 3;
                for (int v = 0; v < comp.VertexCount; v++)
                {
                    XYZ pt = transform.OfPoint(comp.GetVertex(v));
                    double mx = pt.X * FeetToMeters;
                    double my = pt.Y * FeetToMeters;
                    double mz = pt.Z * FeetToMeters;
                    part.Positions.Add(mx);
                    part.Positions.Add(my);
                    part.Positions.Add(mz);

                    if (mx < part.MinX) part.MinX = mx;
                    if (my < part.MinY) part.MinY = my;
                    if (mz < part.MinZ) part.MinZ = mz;
                    if (mx > part.MaxX) part.MaxX = mx;
                    if (my > part.MaxY) part.MaxY = my;
                    if (mz > part.MaxZ) part.MaxZ = mz;
                }

                for (int t = 0; t < comp.TriangleCount; t++)
                {
                    TriangleInShellComponent tri = comp.GetTriangle(t);
                    if (isFlipped)
                    {
                        part.Indices.Add(baseIndex + tri.VertexIndex0);
                        part.Indices.Add(baseIndex + tri.VertexIndex2);
                        part.Indices.Add(baseIndex + tri.VertexIndex1);
                    }
                    else
                    {
                        part.Indices.Add(baseIndex + tri.VertexIndex0);
                        part.Indices.Add(baseIndex + tri.VertexIndex1);
                        part.Indices.Add(baseIndex + tri.VertexIndex2);
                    }
                }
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

        public static (string Name, string ColorHex, string Category, int Transparency, bool IsGlass) ResolveMaterialInfo(
            Document doc,
            Element elem,
            ElementId preferredMatId,
            BuiltInCategory defaultCat,
            bool forceGlass = false)
        {
            var ex = ResolveMaterialInfoEx(doc, elem, preferredMatId, defaultCat, forceGlass);
            return (ex.Name, ex.ColorHex, ex.Category, ex.Transparency, ex.IsGlass);
        }

        private static (string? DiffuseHex, double Roughness, double Metallic) ReadAppearanceAssetPbr(Document doc, Material mat)
        {
            string? diffuseHex = null;
            double roughness = -1.0;
            double metallic = -1.0;

            try
            {
                if (mat.AppearanceAssetId == null || mat.AppearanceAssetId == ElementId.InvalidElementId)
                    return (diffuseHex, roughness, metallic);

                if (!(doc.GetElement(mat.AppearanceAssetId) is AppearanceAssetElement assetElem))
                    return (diffuseHex, roughness, metallic);

                Asset? asset = assetElem.GetRenderingAsset();
                if (asset == null) return (diffuseHex, roughness, metallic);

                string[] colorPropNames =
                {
                    "generic_diffuse", "wallpaint_color", "masonry_color", "ceramic_color",
                    "metal_color", "wood_tint_color", "concrete_color", "stone_color",
                    "plasticvinyl_color", "glazing_transmittance_color", "tint_color"
                };

                foreach (string propName in colorPropNames)
                {
                    if (asset.FindByName(propName) is AssetPropertyDoubleArray4d colorProp)
                    {
                        var rgba = colorProp.GetValueAsDoubles();
                        if (rgba != null && rgba.Count >= 3)
                        {
                            byte r = (byte)Math.Clamp(Math.Round(rgba[0] * 255.0), 0, 255);
                            byte g = (byte)Math.Clamp(Math.Round(rgba[1] * 255.0), 0, 255);
                            byte b = (byte)Math.Clamp(Math.Round(rgba[2] * 255.0), 0, 255);
                            diffuseHex = $"#{r:X2}{g:X2}{b:X2}";
                            break;
                        }
                    }
                }

                if (asset.FindByName("generic_glossiness") is AssetPropertyDouble glossProp)
                {
                    roughness = Math.Clamp(1.0 - glossProp.Value, 0.02, 1.0);
                }
                else if (asset.FindByName("generic_roughness") is AssetPropertyDouble roughProp)
                {
                    roughness = Math.Clamp(roughProp.Value, 0.02, 1.0);
                }

                if (asset.FindByName("generic_is_metal") is AssetPropertyBoolean metalBool)
                {
                    metallic = metalBool.Value ? 1.0 : 0.0;
                }
                else if (asset.FindByName("generic_reflectivity_at_0deg") is AssetPropertyDouble reflProp && reflProp.Value > 0.5)
                {
                    metallic = Math.Clamp(reflProp.Value, 0.0, 1.0);
                }
            }
            catch { }

            return (diffuseHex, roughness, metallic);
        }

        public static (string Name, string ColorHex, string Category, int Transparency, bool IsGlass, double Roughness, double Metallic) ResolveMaterialInfoEx(
            Document doc,
            Element elem,
            ElementId preferredMatId,
            BuiltInCategory defaultCat,
            bool forceGlass = false)
        {
            Material? mat = null;

            if (preferredMatId != null && preferredMatId != ElementId.InvalidElementId)
            {
                mat = doc.GetElement(preferredMatId) as Material;
            }

            if (mat == null)
            {
                try
                {
                    var matIds = elem.GetMaterialIds(false);
                    if (matIds != null && matIds.Count > 0)
                    {
                        foreach (var mid in matIds)
                        {
                            if (mid != ElementId.InvalidElementId)
                            {
                                var candidate = doc.GetElement(mid) as Material;
                                if (candidate != null)
                                {
                                    if (forceGlass)
                                    {
                                        string cName = candidate.Name.ToLowerInvariant();
                                        if (candidate.Transparency > 15 || cName.Contains("glass") || cName.Contains("shisha") || cName.Contains("oyna"))
                                        {
                                            mat = candidate;
                                            break;
                                        }
                                    }
                                    else
                                    {
                                        mat = candidate;
                                        break;
                                    }
                                }
                            }
                        }
                    }
                }
                catch { }
            }

            if (mat == null)
            {
                var param = elem.get_Parameter(BuiltInParameter.STRUCTURAL_MATERIAL_PARAM)
                            ?? elem.get_Parameter(BuiltInParameter.MATERIAL_ID_PARAM);
                if (param != null && param.HasValue && param.AsElementId() != ElementId.InvalidElementId)
                {
                    mat = doc.GetElement(param.AsElementId()) as Material;
                }
            }

            if (mat == null)
            {
                if (elem is Wall wall)
                {
                    try
                    {
                        var cs = wall.WallType.GetCompoundStructure();
                        if (cs != null)
                        {
                            var layers = cs.GetLayers();
                            for (int l = 0; l < layers.Count; l++)
                            {
                                var layer = layers[l];
                                if (layer.MaterialId != ElementId.InvalidElementId)
                                {
                                    mat = doc.GetElement(layer.MaterialId) as Material;
                                    if (mat != null) break;
                                }
                            }
                        }
                    }
                    catch { }
                }
                else if (elem is Floor floor)
                {
                    try
                    {
                        var cs = floor.FloorType.GetCompoundStructure();
                        if (cs != null)
                        {
                            foreach (var layer in cs.GetLayers())
                            {
                                if (layer.MaterialId != ElementId.InvalidElementId)
                                {
                                    mat = doc.GetElement(layer.MaterialId) as Material;
                                    if (mat != null) break;
                                }
                            }
                        }
                    }
                    catch { }
                }
                else if (elem is RoofBase roof)
                {
                    try
                    {
                        if (roof.RoofType != null)
                        {
                            var cs = roof.RoofType.GetCompoundStructure();
                            if (cs != null)
                            {
                                foreach (var layer in cs.GetLayers())
                                {
                                    if (layer.MaterialId != ElementId.InvalidElementId)
                                    {
                                        mat = doc.GetElement(layer.MaterialId) as Material;
                                        if (mat != null) break;
                                    }
                                }
                            }
                        }
                    }
                    catch { }
                }
            }

            if (mat == null)
            {
                try
                {
                    if (elem.Category?.Material != null)
                    {
                        mat = elem.Category.Material;
                    }
                }
                catch { }
            }

            string defaultCatColor = GetCategoryColor(defaultCat);

            if (mat != null)
            {
                string matName = mat.Name;
                string lower = matName.ToLowerInvariant();
                int transparency = mat.Transparency;
                bool isGlass = forceGlass || transparency > 15 ||
                               lower.Contains("glass") || lower.Contains("shisha") ||
                               lower.Contains("oyna") || lower.Contains("vitraj") ||
                               lower.Contains("glaz");

                string matCategory = "default";
                if (isGlass) matCategory = "glass";
                else if (lower.Contains("brick") || lower.Contains("g'isht") || lower.Contains("gisht")) matCategory = "brick";
                else if (lower.Contains("wood") || lower.Contains("timber") || lower.Contains("yog'och") || lower.Contains("eman") || lower.Contains("laminate") || lower.Contains("parquet")) matCategory = "wood";
                else if (lower.Contains("concrete") || lower.Contains("beton") || lower.Contains("cement")) matCategory = "concrete";
                else if (lower.Contains("stone") || lower.Contains("marble") || lower.Contains("granite") || lower.Contains("marmar") || lower.Contains("tosh")) matCategory = "stone";
                else if (lower.Contains("tile") || lower.Contains("ceramic") || lower.Contains("kafel")) matCategory = "ceramic";
                else if (lower.Contains("metal") || lower.Contains("steel") || lower.Contains("aluminum") || lower.Contains("temir") || lower.Contains("po'lat")) matCategory = "metal";
                else if (lower.Contains("plaster") || lower.Contains("gypsum") || lower.Contains("gips") || lower.Contains("suvoq")) matCategory = "plaster";
                else if (lower.Contains("paint") || lower.Contains("bo'yoq")) matCategory = "paint";
                else if (lower.Contains("roof") || lower.Contains("shingle") || lower.Contains("cherepitsa")) matCategory = "roof";
                else if (lower.Contains("asphalt") || lower.Contains("bitumen")) matCategory = "asphalt";
                else if (lower.Contains("grass") || lower.Contains("lawn") || lower.Contains("maysazor")) matCategory = "grass";
                else if (lower.Contains("water") || lower.Contains("suv") || lower.Contains("lake") || lower.Contains("pond") || lower.Contains("pool")) { matCategory = "water"; isGlass = true; if (transparency <= 0) transparency = 40; }
                else if (lower.Contains("earth") || lower.Contains("soil") || lower.Contains("yer") || lower.Contains("tuproq")) matCategory = "earth";

                Color revColor = mat.Color;
                var assetPbr = ReadAppearanceAssetPbr(doc, mat);
                string colorHex;
                bool isBlackOrUnset = (revColor.Red == 0 && revColor.Green == 0 && revColor.Blue == 0) || !revColor.IsValid;
                bool isGenericGray = revColor.IsValid && revColor.Red == revColor.Green && revColor.Green == revColor.Blue &&
                                     (revColor.Red == 80 || revColor.Red == 127 || revColor.Red == 128);

                if (isGlass)
                {
                    if (transparency <= 0) transparency = 70;
                    int alpha = (int)Math.Clamp(Math.Round((1.0 - transparency / 100.0) * 255.0), 30, 240);
                    if (!isBlackOrUnset)
                    {
                        colorHex = $"#{alpha:X2}{revColor.Red:X2}{revColor.Green:X2}{revColor.Blue:X2}";
                    }
                    else if (!string.IsNullOrEmpty(assetPbr.DiffuseHex) && assetPbr.DiffuseHex.Length == 7)
                    {
                        colorHex = $"#{alpha:X2}{assetPbr.DiffuseHex.Substring(1)}";
                    }
                    else
                    {
                        colorHex = matCategory == "water" ? $"#{alpha:X2}6CC3D9" : $"#{alpha:X2}93C5FD"; // Suv yoki oyna rangi
                    }
                }
                else
                {
                    if ((isBlackOrUnset || isGenericGray) && !string.IsNullOrEmpty(assetPbr.DiffuseHex))
                    {
                        colorHex = assetPbr.DiffuseHex!;
                    }
                    else if (isBlackOrUnset && !lower.Contains("black") && !lower.Contains("qora") && !lower.Contains("asphalt") && !lower.Contains("bitumen"))
                    {
                        if (matCategory == "grass") colorHex = "#688942";
                        else if (matCategory == "earth") colorHex = "#503A26";
                        else colorHex = defaultCatColor;
                    }
                    else
                    {
                        colorHex = $"#{revColor.Red:X2}{revColor.Green:X2}{revColor.Blue:X2}";
                    }
                }

                return (matName, colorHex, matCategory, transparency, isGlass, assetPbr.Roughness, assetPbr.Metallic);
            }

            if (forceGlass)
            {
                return ("Glass", "#3093C5FD", "glass", 75, true, 0.08, 0.0);
            }

            return (elem.Category?.Name ?? "Default", defaultCatColor, "default", 0, false, -1.0, -1.0);
        }

        private static void CopyElementTypeMetadata(Document sourceDoc, Element elem, Dictionary<string, string> metadata)
        {
            try
            {
                ElementType? elemType = sourceDoc.GetElement(elem.GetTypeId()) as ElementType;
                if (elemType != null)
                {
                    if (!string.IsNullOrEmpty(elemType.FamilyName))
                        metadata["family_name"] = elemType.FamilyName;
                    if (!string.IsNullOrEmpty(elemType.Name))
                        metadata["type_name"] = elemType.Name;
                    if (elem is FamilyInstance fi)
                    {
                        metadata["family_asset_key"] = $"revit_symbol:{elemType.Id.GetId()}";
                        try
                        {
                            Transform tr = fi.GetTotalTransform();
                            double rot = Math.Atan2(tr.BasisX.Y, tr.BasisX.X);
                            metadata["revit_rotation_rad"] = Math.Round(rot, 5).ToString(System.Globalization.CultureInfo.InvariantCulture);
                        }
                        catch { }
                    }
                }
            }
            catch { }
        }

        private static readonly HashSet<string> _essentialParamNames = new HashSet<string>(StringComparer.OrdinalIgnoreCase)
        {
            "Mark", "Type Mark", "Comments", "Area", "Volume", "Length", "Width", "Height",
            "Perimeter", "Thickness", "Elevation", "Offset", "Base Constraint", "Top Constraint",
            "Level", "Fire Rating", "Model", "Manufacturer", "Phase Created", "Phase Demolished",
            "Sill Height", "Head Height", "Slope", "System Name", "System Classification"
        };

        private static void CopyParametersToMetadata(Element elem, Dictionary<string, string> metadata, bool isLargeProject = false)
        {
            foreach (Parameter param in elem.Parameters)
            {
                string? defName = param.Definition?.Name;
                if (string.IsNullOrWhiteSpace(defName) || !param.HasValue) continue;
                if (isLargeProject && !_essentialParamNames.Contains(defName.Trim())) continue;
                string val = param.AsValueString() ?? param.AsString() ?? string.Empty;
                val = val.Replace("°", " deg");
                if (!string.IsNullOrEmpty(val) && val.Length < 250 && !val.Contains('\n'))
                {
                    string cleanKey = defName.Replace("\"", "").Trim();
                    if (!string.IsNullOrEmpty(cleanKey) && !metadata.ContainsKey(cleanKey))
                    {
                        metadata[cleanKey] = val;
                    }
                }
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
            if (elem.LevelId != null && elem.LevelId != ElementId.InvalidElementId && levelElevMap.ContainsKey(elem.LevelId.GetId()))
            {
                return elem.LevelId.GetId();
            }

            // 2. Agar FamilyInstance bo'lsa va uning Host'i bo'lsa
            if (elem is FamilyInstance fi && fi.Host != null && fi.Host.LevelId != null && fi.Host.LevelId != ElementId.InvalidElementId && levelElevMap.ContainsKey(fi.Host.LevelId.GetId()))
            {
                return fi.Host.LevelId.GetId();
            }

            // 3. Agar WallSweep bo'lsa va hosti bo'lsa
            if (elem is WallSweep ws)
            {
                try
                {
                    var hostIds = ws.GetHostIds();
                    if (hostIds != null && hostIds.Count > 0)
                    {
                        foreach (var hostId in hostIds)
                        {
                            if (hostId != null && hostId != ElementId.InvalidElementId)
                            {
                                Element host = elem.Document.GetElement(hostId);
                                if (host != null && host.LevelId != null && levelElevMap.ContainsKey(host.LevelId.GetId()))
                                {
                                    return host.LevelId.GetId();
                                }
                            }
                        }
                    }
                }
                catch { }
            }

            // 4. Built-in parametrlar orqali darajani qidirish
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

            // 5. Balandlik (Z) bo'yicha eng mos qavatni aniqlash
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
                BuiltInCategory.OST_StructuralFraming or BuiltInCategory.OST_StructuralTruss => "#64748B",
                BuiltInCategory.OST_StructuralFoundation => "#78716C",
                BuiltInCategory.OST_StructConnections or BuiltInCategory.OST_StructuralStiffener => "#475569",
                BuiltInCategory.OST_Rebar or BuiltInCategory.OST_AreaRein or BuiltInCategory.OST_PathRein or BuiltInCategory.OST_FabricReinforcement or BuiltInCategory.OST_Coupler or BuiltInCategory.OST_StructuralTendons => "#B45309",
                BuiltInCategory.OST_Furniture or BuiltInCategory.OST_FurnitureSystems => "#A78BFA",
                BuiltInCategory.OST_PlumbingFixtures => "#38BDF8",
                BuiltInCategory.OST_Casework => "#F59E0B",
                BuiltInCategory.OST_Stairs or BuiltInCategory.OST_Ramps => "#94A3B8",
                BuiltInCategory.OST_CurtainWallPanels => "#60A5FA",
                BuiltInCategory.OST_CurtainWallMullions => "#475569",
                BuiltInCategory.OST_Planting => "#4ADE80",
                BuiltInCategory.OST_Toposolid or BuiltInCategory.OST_Topography or BuiltInCategory.OST_Site or BuiltInCategory.OST_SiteProperty or BuiltInCategory.OST_BuildingPad => "#7C9082",
                BuiltInCategory.OST_PipeCurves or BuiltInCategory.OST_PipeFitting or BuiltInCategory.OST_PipeAccessory or BuiltInCategory.OST_FlexPipeCurves or BuiltInCategory.OST_PipeInsulations => "#0284C7",
                BuiltInCategory.OST_Sprinklers or BuiltInCategory.OST_FireAlarmDevices => "#EF4444",
                BuiltInCategory.OST_DuctCurves or BuiltInCategory.OST_DuctFitting or BuiltInCategory.OST_DuctAccessory or BuiltInCategory.OST_FlexDuctCurves or BuiltInCategory.OST_DuctTerminal or BuiltInCategory.OST_DuctInsulations => "#38BDF8",
                BuiltInCategory.OST_CableTray or BuiltInCategory.OST_CableTrayFitting or BuiltInCategory.OST_Conduit or BuiltInCategory.OST_ConduitFitting or BuiltInCategory.OST_ElectricalEquipment or BuiltInCategory.OST_ElectricalFixtures or BuiltInCategory.OST_LightingDevices or BuiltInCategory.OST_LightingFixtures => "#D97706",
                BuiltInCategory.OST_MechanicalEquipment => "#64748B",
                BuiltInCategory.OST_CommunicationDevices or BuiltInCategory.OST_DataDevices or BuiltInCategory.OST_SecurityDevices => "#8B5CF6",
                BuiltInCategory.OST_Roads or BuiltInCategory.OST_Parking => "#475569",
                BuiltInCategory.OST_Fascia or BuiltInCategory.OST_Cornices or BuiltInCategory.OST_Reveals or BuiltInCategory.OST_Gutter or BuiltInCategory.OST_RoofSoffit or BuiltInCategory.OST_EdgeSlab => "#CBD5E1",
                BuiltInCategory.OST_SpecialityEquipment => "#60A5FA",
                BuiltInCategory.OST_Entourage => "#F472B6",
                BuiltInCategory.OST_StairsRailing or BuiltInCategory.OST_StairsRailingBaluster or BuiltInCategory.OST_Railings => "#94A3B8",
                _ => "#CBD5E1"
            };
        }

        private static void PopulateMepMetadata(Element elem, BuiltInCategory bic, Dictionary<string, string> meta)
        {
            string? sysClass = elem.get_Parameter(BuiltInParameter.RBS_SYSTEM_CLASSIFICATION_PARAM)?.AsString();
            string? sysName = elem.get_Parameter(BuiltInParameter.RBS_SYSTEM_NAME_PARAM)?.AsString();
            string? sizeStr = elem.get_Parameter(BuiltInParameter.RBS_CALCULATED_SIZE)?.AsString();

            if (!string.IsNullOrWhiteSpace(sysClass))
                meta["mep_system_classification"] = sysClass.Trim();
            if (!string.IsNullOrWhiteSpace(sysName))
                meta["mep_system_name"] = sysName.Trim();
            if (!string.IsNullOrWhiteSpace(sizeStr))
                meta["mep_size"] = sizeStr.Trim();

            string? mepColor = ResolveMepSystemColorHex(sysClass, sysName, bic);
            if (!string.IsNullOrEmpty(mepColor))
            {
                // Apply authentic MEP system color unless an explicit non-default material color was already set
                if (!meta.TryGetValue("material_color", out var existingHex) ||
                    string.IsNullOrWhiteSpace(existingHex) ||
                    existingHex == "#CBD5E1" ||
                    existingHex == "#94A3B8")
                {
                    meta["material_color"] = mepColor;
                }
            }
        }

        private static string? ResolveMepSystemColorHex(string? sysClass, string? sysName, BuiltInCategory bic)
        {
            string token = $"{sysClass ?? ""} {sysName ?? ""}".Trim().ToLowerInvariant();
            if (!string.IsNullOrEmpty(token))
            {
                if (token.Contains("hot water") || token.Contains("dhw") || token.Contains("gvs")) return "#DC2626";
                if (token.Contains("cold water") || token.Contains("dcw") || token.Contains("hvs")) return "#0284C7";
                if (token.Contains("sanitary") || token.Contains("waste") || token.Contains("vent") || token.Contains("sewer")) return "#16A34A";
                if (token.Contains("fire") || token.Contains("sprinkler")) return "#EF4444";
                if (token.Contains("hydronic") || token.Contains("heating")) return "#EA580C";
                if (token.Contains("supply air")) return "#38BDF8";
                if (token.Contains("return air")) return "#8B5CF6";
                if (token.Contains("exhaust air")) return "#F59E0B";
                if (token.Contains("power") || token.Contains("lighting") || token.Contains("elec")) return "#D97706";
            }
            return bic switch
            {
                BuiltInCategory.OST_PipeCurves or BuiltInCategory.OST_PipeFitting or BuiltInCategory.OST_PipeAccessory or BuiltInCategory.OST_FlexPipeCurves => "#0284C7",
                BuiltInCategory.OST_Sprinklers or BuiltInCategory.OST_FireAlarmDevices => "#EF4444",
                BuiltInCategory.OST_DuctCurves or BuiltInCategory.OST_DuctFitting or BuiltInCategory.OST_DuctAccessory or BuiltInCategory.OST_FlexDuctCurves or BuiltInCategory.OST_DuctTerminal => "#38BDF8",
                BuiltInCategory.OST_CableTray or BuiltInCategory.OST_CableTrayFitting or BuiltInCategory.OST_Conduit or BuiltInCategory.OST_ConduitFitting or BuiltInCategory.OST_ElectricalEquipment => "#D97706",
                _ => null
            };
        }
    }
}
