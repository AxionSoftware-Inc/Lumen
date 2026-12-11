using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Text.Encodings.Web;
using System.Text.Json;
using Autodesk.Revit.DB;
using Autodesk.Revit.DB.Electrical;
using Autodesk.Revit.DB.Mechanical;
using Autodesk.Revit.DB.Plumbing;
using Autodesk.Revit.DB.Structure;
using Autodesk.Revit.DB.Visual;

namespace ArvelaRevitExporter
{
    public class ExportDisciplineOptions
    {
        public bool IncludeArchitecture { get; set; } = true;
        public bool IncludeStructure { get; set; } = true;
        public bool IncludeMep { get; set; } = true;
        public bool IncludeLinkedModels { get; set; } = true;
        public bool IncludeArchitectureContext { get; set; } = true;
        public bool FastLinkedArchitectureContext { get; set; } = false;
        public bool OnlyArchitecturalLinks { get; set; } = false;
        public static ExportDisciplineOptions All => new ExportDisciplineOptions();
    }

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

        [ThreadStatic]
        private static Dictionary<long, (string? DiffuseHex, double Roughness, double Metallic)>? _pbrAssetCache;

        [ThreadStatic]
        private static Dictionary<long, (string FamilyName, string TypeName, long TypeId)>? _elementTypeCache;

        private static void ResetPerExportCaches()
        {
            (_pbrAssetCache ??= new Dictionary<long, (string? DiffuseHex, double Roughness, double Metallic)>()).Clear();
            (_elementTypeCache ??= new Dictionary<long, (string FamilyName, string TypeName, long TypeId)>()).Clear();
        }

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

        public static ConversionSummary ExportDocument(Document doc, Stream outputStream, ExportDisciplineOptions? options = null)
        {
            options ??= ExportDisciplineOptions.All;
            ResetPerExportCaches();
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
            var categories = GetExportCategories(options);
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

                // Bog'langan (Linked) modellar (ichki/nested linklar bilan birga)
                if (options.IncludeLinkedModels)
                {
                    var linkMultiFilter = GetLinkMultiFilter(options);
                    foreach (var (linkDoc, linkTransform, linkInst) in CollectExportableLinks(doc, options))
                    {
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
                }

                writer.WriteEndArray(); // elements
                writer.WriteEndObject(); // document
                writer.WriteEndObject(); // root

                writer.Flush();
            }

            return summary;
        }

        public static ConversionSummary ExportBinaryDocument(Document doc, Stream outputStream, ExportDisciplineOptions? options = null)
        {
            options ??= ExportDisciplineOptions.All;
            ResetPerExportCaches();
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
            var categories = GetExportCategories(options);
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
            var geomSymbolTable = new Dictionary<string, List<CachedGeomSymbolPart>?>();
            uint nextSymbolId = 1;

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
                isLinked: false,
                options: options,
                geomSymbolTable: geomSymbolTable,
                nextSymbolId: ref nextSymbolId);

            // 2b. Bog'langan (Linked) modellar
            if (options.IncludeLinkedModels)
            {
                foreach (var (linkDoc, linkTransform, linkInst) in CollectExportableLinks(doc, options))
                {
                    bool isArchLink = IsArchitecturalLink(linkInst, linkDoc);
                    bool useFastArchContext = isArchLink &&
                        ((!options.IncludeArchitecture && options.IncludeArchitectureContext) || options.FastLinkedArchitectureContext);
                    var linkMultiFilter = useFastArchContext
                        ? GetCoreArchitecturalShellFilter()
                        : GetLinkMultiFilter(options);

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
                        isLinked: true,
                        options: options,
                        geomSymbolTable: geomSymbolTable,
                        nextSymbolId: ref nextSymbolId,
                        forceContextUnderlay: useFastArchContext);

                    // Bog'langan arxitektura modelidagi xonalar (Rooms) ham eksport qilinsin
                    CollectRoomsFromDocument(
                        linkDoc,
                        linkTransform,
                        levelElevMap,
                        fallbackLevelId,
                        usedIds,
                        ref maxId,
                        project,
                        includeMepSpaces: false);
                }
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

            // 2. Xonalar (Rooms) va MEP Spaces
            CollectRoomsFromDocument(
                doc,
                Transform.Identity,
                levelElevMap,
                fallbackLevelId,
                usedIds,
                ref maxId,
                project,
                includeMepSpaces: true);

            // 3. FloorPlan ko'rinishlari (ViewPlan)
            try
            {
                var viewPlans = new FilteredElementCollector(doc).OfClass(typeof(ViewPlan));
                foreach (ViewPlan vp in viewPlans)
                {
                    if (vp.IsTemplate) continue;
                    if (vp.ViewType != ViewType.FloorPlan &&
                        vp.ViewType != ViewType.CeilingPlan &&
                        vp.ViewType != ViewType.EngineeringPlan &&
                        vp.ViewType != ViewType.AreaPlan) continue;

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
                    var planMeta = new Dictionary<string, string>
                    {
                        { "arvela_type", "floor_plan" },
                        { "category", "Views" },
                        { "view_type", vp.ViewType.ToString() },
                        { "discipline", vp.Discipline.ToString() },
                        { "cut_offset_m", cutOffset.ToString(inv) },
                        { "top_offset_m", topOffset.ToString(inv) },
                        { "bottom_offset_m", bottomOffset.ToString(inv) },
                        { "scale", vp.Scale.ToString(inv) },
                        { "revit_id", vp.Id.GetId().ToString() }
                    };
                    try
                    {
                        if (vp.CropBoxActive)
                        {
                            BoundingBoxXYZ cb = vp.CropBox;
                            XYZ cMin = cb.Transform.OfPoint(cb.Min);
                            XYZ cMax = cb.Transform.OfPoint(cb.Max);
                            planMeta["crop_min_x"] = Math.Round(Math.Min(cMin.X, cMax.X) * FeetToMeters, 4).ToString(inv);
                            planMeta["crop_min_y"] = Math.Round(Math.Min(cMin.Y, cMax.Y) * FeetToMeters, 4).ToString(inv);
                            planMeta["crop_max_x"] = Math.Round(Math.Max(cMin.X, cMax.X) * FeetToMeters, 4).ToString(inv);
                            planMeta["crop_max_y"] = Math.Round(Math.Max(cMin.Y, cMax.Y) * FeetToMeters, 4).ToString(inv);
                        }
                    }
                    catch { }

                    project.Elements.Add(new BinaryElementRecord
                    {
                        Id = id,
                        Kind = ArvelaBinaryConstants.KindProxy,
                        Name = vp.Name ?? "Floor Plan",
                        LevelId = lvlId,
                        Vertices = Array.Empty<float>(),
                        Indices = Array.Empty<int>(),
                        Metadata = planMeta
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
                    if (vs.IsTemplate || (vs.ViewType != ViewType.Section && vs.ViewType != ViewType.Detail)) continue;
                    BoundingBoxXYZ? crop = null;
                    try { crop = vs.CropBox; } catch { }
                    if (crop == null || crop.Transform == null) continue;

                    XYZ p0 = crop.Transform.OfPoint(new XYZ(crop.Min.X, crop.Min.Y, 0));
                    XYZ p1 = crop.Transform.OfPoint(new XYZ(crop.Max.X, crop.Min.Y, 0));
                    XYZ pTop = crop.Transform.OfPoint(new XYZ(crop.Min.X, crop.Max.Y, 0));
                    if (p0.DistanceTo(p1) < 0.5) continue;

                    double minZ = Math.Min(p0.Z, pTop.Z) * FeetToMeters;
                    double maxZ = Math.Max(p0.Z, pTop.Z) * FeetToMeters;

                    long id = ++maxId;
                    usedIds.Add(id);
                    var secMeta = new Dictionary<string, string>
                    {
                        { "arvela_type", "section" },
                        { "category", "Sections" },
                        { "view_type", vs.ViewType.ToString() },
                        { "start_x", Math.Round(p0.X * FeetToMeters, 4).ToString(inv) },
                        { "start_y", Math.Round(p0.Y * FeetToMeters, 4).ToString(inv) },
                        { "end_x", Math.Round(p1.X * FeetToMeters, 4).ToString(inv) },
                        { "end_y", Math.Round(p1.Y * FeetToMeters, 4).ToString(inv) },
                        { "min_z", Math.Round(minZ, 4).ToString(inv) },
                        { "max_z", Math.Round(maxZ, 4).ToString(inv) },
                        { "scale", vs.Scale.ToString(inv) },
                        { "revit_id", vs.Id.GetId().ToString() }
                    };
                    try
                    {
                        XYZ dir = vs.ViewDirection;
                        secMeta["view_dir_x"] = Math.Round(dir.X, 4).ToString(inv);
                        secMeta["view_dir_y"] = Math.Round(dir.Y, 4).ToString(inv);
                        secMeta["view_dir_z"] = Math.Round(dir.Z, 4).ToString(inv);
                    }
                    catch { }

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
                        Metadata = secMeta
                    });
                }
            }
            catch { }

            // 5. Fasad va qirqim balandlik ko'rinishlari (Elevations)
            try
            {
                var elevations = new FilteredElementCollector(doc).OfClass(typeof(ViewSection));
                foreach (ViewSection vs in elevations)
                {
                    if (vs.IsTemplate || vs.ViewType != ViewType.Elevation) continue;
                    long id = ++maxId;
                    usedIds.Add(id);
                    var meta = new Dictionary<string, string>
                    {
                        { "arvela_type", "elevation" },
                        { "category", "Elevations" },
                        { "scale", vs.Scale.ToString(inv) },
                        { "revit_id", vs.Id.GetId().ToString() }
                    };
                    try
                    {
                        XYZ orig = vs.Origin;
                        XYZ dir = vs.ViewDirection;
                        meta["origin_x"] = Math.Round(orig.X * FeetToMeters, 4).ToString(inv);
                        meta["origin_y"] = Math.Round(orig.Y * FeetToMeters, 4).ToString(inv);
                        meta["origin_z"] = Math.Round(orig.Z * FeetToMeters, 4).ToString(inv);
                        meta["view_dir_x"] = Math.Round(dir.X, 4).ToString(inv);
                        meta["view_dir_y"] = Math.Round(dir.Y, 4).ToString(inv);
                        meta["view_dir_z"] = Math.Round(dir.Z, 4).ToString(inv);
                    }
                    catch { }

                    project.Elements.Add(new BinaryElementRecord
                    {
                        Id = id,
                        Kind = ArvelaBinaryConstants.KindProxy,
                        Name = vs.Name ?? "Elevation",
                        LevelId = fallbackLevelId,
                        Vertices = Array.Empty<float>(),
                        Indices = Array.Empty<int>(),
                        Metadata = meta
                    });
                }
            }
            catch { }

            // 6. 3D ko'rinishlar (View3D)
            try
            {
                var views3d = new FilteredElementCollector(doc).OfClass(typeof(View3D));
                foreach (View3D v3d in views3d)
                {
                    if (v3d.IsTemplate) continue;
                    long id = ++maxId;
                    usedIds.Add(id);
                    var meta = new Dictionary<string, string>
                    {
                        { "arvela_type", "view_3d" },
                        { "category", "3D Views" },
                        { "discipline", v3d.Discipline.ToString() },
                        { "is_perspective", v3d.IsPerspective ? "true" : "false" },
                        { "section_box_active", v3d.IsSectionBoxActive ? "true" : "false" },
                        { "revit_id", v3d.Id.GetId().ToString() }
                    };
                    try
                    {
                        if (v3d.IsSectionBoxActive)
                        {
                            BoundingBoxXYZ sb = v3d.GetSectionBox();
                            XYZ sMin = sb.Transform.OfPoint(sb.Min);
                            XYZ sMax = sb.Transform.OfPoint(sb.Max);
                            meta["sb_min_x"] = Math.Round(Math.Min(sMin.X, sMax.X) * FeetToMeters, 4).ToString(inv);
                            meta["sb_min_y"] = Math.Round(Math.Min(sMin.Y, sMax.Y) * FeetToMeters, 4).ToString(inv);
                            meta["sb_min_z"] = Math.Round(Math.Min(sMin.Z, sMax.Z) * FeetToMeters, 4).ToString(inv);
                            meta["sb_max_x"] = Math.Round(Math.Max(sMin.X, sMax.X) * FeetToMeters, 4).ToString(inv);
                            meta["sb_max_y"] = Math.Round(Math.Max(sMin.Y, sMax.Y) * FeetToMeters, 4).ToString(inv);
                            meta["sb_max_z"] = Math.Round(Math.Max(sMin.Z, sMax.Z) * FeetToMeters, 4).ToString(inv);
                        }
                    }
                    catch { }
                    try
                    {
                        ViewOrientation3D ori = v3d.GetOrientation();
                        meta["eye_x"] = Math.Round(ori.EyePosition.X * FeetToMeters, 4).ToString(inv);
                        meta["eye_y"] = Math.Round(ori.EyePosition.Y * FeetToMeters, 4).ToString(inv);
                        meta["eye_z"] = Math.Round(ori.EyePosition.Z * FeetToMeters, 4).ToString(inv);
                        meta["forward_x"] = Math.Round(ori.ForwardDirection.X, 4).ToString(inv);
                        meta["forward_y"] = Math.Round(ori.ForwardDirection.Y, 4).ToString(inv);
                        meta["forward_z"] = Math.Round(ori.ForwardDirection.Z, 4).ToString(inv);
                        meta["up_x"] = Math.Round(ori.UpDirection.X, 4).ToString(inv);
                        meta["up_y"] = Math.Round(ori.UpDirection.Y, 4).ToString(inv);
                        meta["up_z"] = Math.Round(ori.UpDirection.Z, 4).ToString(inv);
                    }
                    catch { }

                    project.Elements.Add(new BinaryElementRecord
                    {
                        Id = id,
                        Kind = ArvelaBinaryConstants.KindProxy,
                        Name = v3d.Name ?? "3D View",
                        LevelId = fallbackLevelId,
                        Vertices = Array.Empty<float>(),
                        Indices = Array.Empty<int>(),
                        Metadata = meta
                    });
                }
            }
            catch { }

            // 7. Sheetlar (ViewSheet) va ulardagi Viewport joylashuvi
            try
            {
                const double feetToMm = 304.8;
                var sheets = new FilteredElementCollector(doc).OfClass(typeof(ViewSheet));
                foreach (ViewSheet sheet in sheets)
                {
                    if (sheet.IsTemplate || sheet.IsPlaceholder) continue;
                    long id = ++maxId;
                    usedIds.Add(id);

                    double widthMm = 841.0;
                    double heightMm = 594.0;
                    double originX = 0.0;
                    double originY = 0.0;
                    try
                    {
                        BoundingBoxUV outline = sheet.Outline;
                        if (outline != null)
                        {
                            double w = (outline.Max.U - outline.Min.U) * feetToMm;
                            double h = (outline.Max.V - outline.Min.V) * feetToMm;
                            if (w > 10.0 && h > 10.0)
                            {
                                originX = outline.Min.U;
                                originY = outline.Min.V;
                                widthMm = Math.Round(w, 1);
                                heightMm = Math.Round(h, 1);
                            }
                        }
                    }
                    catch { }

                    var vpEntries = new List<string>();
                    try
                    {
                        foreach (ElementId vpId in sheet.GetAllViewports())
                        {
                            if (!(doc.GetElement(vpId) is Viewport vp)) continue;
                            View? placedView = doc.GetElement(vp.ViewId) as View;
                            string vName = (placedView?.Name ?? "View").Replace("|", "/").Replace(";", ",");
                            string vType = placedView?.ViewType.ToString() ?? "Unknown";
                            int vScale = placedView?.Scale ?? 100;
                            XYZ center = vp.GetBoxCenter();
                            Outline box = vp.GetBoxOutline();
                            double cxMm = Math.Round((center.X - originX) * feetToMm, 1);
                            double cyMm = Math.Round((center.Y - originY) * feetToMm, 1);
                            double wMm = Math.Round((box.MaximumPoint.X - box.MinimumPoint.X) * feetToMm, 1);
                            double hMm = Math.Round((box.MaximumPoint.Y - box.MinimumPoint.Y) * feetToMm, 1);
                            string detailNum = (vp.get_Parameter(BuiltInParameter.VIEWPORT_DETAIL_NUMBER)?.AsString() ?? string.Empty)
                                .Replace("|", "/")
                                .Replace(";", ",");
                            vpEntries.Add(
                                $"{vp.ViewId.GetId()}|{vName}|{vType}|{cxMm.ToString(inv)}|{cyMm.ToString(inv)}|{wMm.ToString(inv)}|{hMm.ToString(inv)}|{vScale}|{detailNum}");
                        }
                    }
                    catch { }

                    // Sheetga joylashtirilgan ScheduleSheetInstance larni ham yig'amiz
                    try
                    {
                        var schedInstances = new FilteredElementCollector(doc, sheet.Id)
                            .OfClass(typeof(ScheduleSheetInstance));
                        foreach (ScheduleSheetInstance ssi in schedInstances)
                        {
                            if (ssi.IsTitleblockRevisionSchedule) continue;
                            ViewSchedule? vs = doc.GetElement(ssi.ScheduleId) as ViewSchedule;
                            string sName = (vs?.Name ?? ssi.Name ?? "Schedule").Replace("|", "/").Replace(";", ",");
                            BoundingBoxXYZ? bb = null;
                            try { bb = ssi.get_BoundingBox(sheet); } catch { }
                            if (bb == null) continue;
                            double cxMm = Math.Round(((bb.Min.X + bb.Max.X) * 0.5 - originX) * feetToMm, 1);
                            double cyMm = Math.Round(((bb.Min.Y + bb.Max.Y) * 0.5 - originY) * feetToMm, 1);
                            double wMm = Math.Round(Math.Max(40.0, (bb.Max.X - bb.Min.X) * feetToMm), 1);
                            double hMm = Math.Round(Math.Max(30.0, (bb.Max.Y - bb.Min.Y) * feetToMm), 1);
                            vpEntries.Add(
                                $"{ssi.ScheduleId.GetId()}|{sName}|Schedule|{cxMm.ToString(inv)}|{cyMm.ToString(inv)}|{wMm.ToString(inv)}|{hMm.ToString(inv)}|1");
                        }
                    }
                    catch { }

                    var sheetMeta = new Dictionary<string, string>
                    {
                        { "arvela_type", "sheet" },
                        { "category", "Sheets" },
                        { "sheet_number", sheet.SheetNumber ?? string.Empty },
                        { "sheet_name", sheet.Name ?? string.Empty },
                        { "width_mm", widthMm.ToString(inv) },
                        { "height_mm", heightMm.ToString(inv) },
                        { "viewports", string.Join(";", vpEntries) },
                        { "revit_id", sheet.Id.GetId().ToString() }
                    };
                    try
                    {
                        string drawnBy = sheet.get_Parameter(BuiltInParameter.SHEET_DRAWN_BY)?.AsString() ?? string.Empty;
                        string checkedBy = sheet.get_Parameter(BuiltInParameter.SHEET_CHECKED_BY)?.AsString() ?? string.Empty;
                        string approvedBy = sheet.get_Parameter(BuiltInParameter.SHEET_APPROVED_BY)?.AsString() ?? string.Empty;
                        string issueDate = sheet.get_Parameter(BuiltInParameter.SHEET_ISSUE_DATE)?.AsString() ?? string.Empty;
                        string currentRev = sheet.get_Parameter(BuiltInParameter.SHEET_CURRENT_REVISION)?.AsString() ?? string.Empty;
                        if (!string.IsNullOrWhiteSpace(drawnBy)) sheetMeta["drawn_by"] = drawnBy;
                        if (!string.IsNullOrWhiteSpace(checkedBy)) sheetMeta["checked_by"] = checkedBy;
                        if (!string.IsNullOrWhiteSpace(approvedBy)) sheetMeta["approved_by"] = approvedBy;
                        if (!string.IsNullOrWhiteSpace(issueDate)) sheetMeta["issue_date"] = issueDate;
                        if (!string.IsNullOrWhiteSpace(currentRev)) sheetMeta["revision"] = currentRev;
                    }
                    catch { }

                    project.Elements.Add(new BinaryElementRecord
                    {
                        Id = id,
                        Kind = ArvelaBinaryConstants.KindProxy,
                        Name = $"{sheet.SheetNumber} - {sheet.Name}",
                        LevelId = fallbackLevelId,
                        Vertices = Array.Empty<float>(),
                        Indices = Array.Empty<int>(),
                        Metadata = sheetMeta
                    });
                }
            }
            catch { }

            // 8. Jadvallar va miqdorlar (ViewSchedule / Quantity Takeoffs)
            try
            {
                var schedules = new FilteredElementCollector(doc).OfClass(typeof(ViewSchedule));
                foreach (ViewSchedule vs in schedules)
                {
                    if (vs.IsTemplate || vs.IsTitleblockRevisionSchedule || vs.IsInternalKeynoteSchedule) continue;
                    try
                    {
                        TableData td = vs.GetTableData();
                        TableSectionData body = td.GetSectionData(SectionType.Body);
                        if (body == null || body.NumberOfColumns <= 0) continue;

                        int colCount = body.NumberOfColumns;
                        int rowCount = body.NumberOfRows;
                        var headers = new List<string>(colCount);
                        int dataStartRow = 0;

                        if (vs.Definition.ShowHeaders && rowCount > 0)
                        {
                            for (int c = 0; c < colCount; c++)
                            {
                                headers.Add(vs.GetCellText(SectionType.Body, 0, c)?.Trim() ?? $"Col {c + 1}");
                            }
                            dataStartRow = 1;
                        }
                        else
                        {
                            for (int c = 0; c < colCount; c++)
                            {
                                string colName = $"Col {c + 1}";
                                try
                                {
                                    var field = vs.Definition.GetField(c);
                                    if (!string.IsNullOrWhiteSpace(field?.ColumnHeading))
                                        colName = field.ColumnHeading;
                                }
                                catch { }
                                headers.Add(colName);
                            }
                        }

                        var rows = new List<List<string>>();
                        int maxRows = Math.Min(rowCount, dataStartRow + 2000);
                        for (int r = dataStartRow; r < maxRows; r++)
                        {
                            var row = new List<string>(colCount);
                            bool anyNonEmpty = false;
                            for (int c = 0; c < colCount; c++)
                            {
                                string cell = vs.GetCellText(SectionType.Body, r, c)?.Trim() ?? string.Empty;
                                if (!string.IsNullOrEmpty(cell)) anyNonEmpty = true;
                                row.Add(cell);
                            }
                            if (anyNonEmpty) rows.Add(row);
                        }

                        string catName = "Multi-Category";
                        try
                        {
                            if (vs.Definition.CategoryId != ElementId.InvalidElementId)
                            {
                                catName = Category.GetCategory(doc, vs.Definition.CategoryId)?.Name ?? catName;
                            }
                        }
                        catch { }

                        long id = ++maxId;
                        usedIds.Add(id);
                        project.Elements.Add(new BinaryElementRecord
                        {
                            Id = id,
                            Kind = ArvelaBinaryConstants.KindProxy,
                            Name = vs.Name ?? "Schedule",
                            LevelId = fallbackLevelId,
                            Vertices = Array.Empty<float>(),
                            Indices = Array.Empty<int>(),
                            Metadata = new Dictionary<string, string>
                            {
                                { "arvela_type", "schedule" },
                                { "category", "Schedules" },
                                { "schedule_name", vs.Name ?? "Schedule" },
                                { "schedule_category", catName },
                                { "headers_json", JsonSerializer.Serialize(headers) },
                                { "rows_json", JsonSerializer.Serialize(rows) },
                                { "row_count", rows.Count.ToString(inv) },
                                { "revit_id", vs.Id.GetId().ToString() }
                            }
                        });
                    }
                    catch { }
                }
            }
            catch { }
        }

        public static ConversionSummary ExportTecPackage(Document doc, Stream outputStream, ExportDisciplineOptions? options = null)
        {
            ConversionSummary summary;
            byte[] binaryBytes;
            using (var mem = new MemoryStream())
            {
                summary = ExportBinaryDocument(doc, mem, options);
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

                var modelEntry = archive.CreateEntry("model.tbe.bin", CompressionLevel.Fastest);
                using (var entryStream = modelEntry.Open())
                {
                    entryStream.Write(binaryBytes, 0, binaryBytes.Length);
                }
            }

            return summary;
        }

        public static string GetDisciplineForCategory(BuiltInCategory bic)
        {
            switch (bic)
            {
                case BuiltInCategory.OST_Columns:
                case BuiltInCategory.OST_StructuralColumns:
                case BuiltInCategory.OST_StructuralFraming:
                case BuiltInCategory.OST_StructuralFoundation:
                case BuiltInCategory.OST_StructuralStiffener:
                case BuiltInCategory.OST_StructuralTendons:
                case BuiltInCategory.OST_Rebar:
                case BuiltInCategory.OST_Coupler:
                case BuiltInCategory.OST_EdgeSlab:
                    return "structure";

                case BuiltInCategory.OST_LightingFixtures:
                case BuiltInCategory.OST_LightingDevices:
                case BuiltInCategory.OST_ElectricalFixtures:
                case BuiltInCategory.OST_ElectricalEquipment:
                case BuiltInCategory.OST_CableTray:
                case BuiltInCategory.OST_CableTrayFitting:
                case BuiltInCategory.OST_Conduit:
                case BuiltInCategory.OST_ConduitFitting:
                case BuiltInCategory.OST_Wire:
                case BuiltInCategory.OST_FireAlarmDevices:
                case BuiltInCategory.OST_CommunicationDevices:
                case BuiltInCategory.OST_DataDevices:
                case BuiltInCategory.OST_SecurityDevices:
                case BuiltInCategory.OST_TelephoneDevices:
                case BuiltInCategory.OST_NurseCallDevices:
                case BuiltInCategory.OST_MechanicalEquipment:
                case BuiltInCategory.OST_DuctCurves:
                case BuiltInCategory.OST_DuctFitting:
                case BuiltInCategory.OST_DuctAccessory:
                case BuiltInCategory.OST_FlexDuctCurves:
                case BuiltInCategory.OST_DuctTerminal:
                case BuiltInCategory.OST_DuctInsulations:
                case BuiltInCategory.OST_PipeCurves:
                case BuiltInCategory.OST_PipeFitting:
                case BuiltInCategory.OST_PipeAccessory:
                case BuiltInCategory.OST_FlexPipeCurves:
                case BuiltInCategory.OST_PipeInsulations:
                case BuiltInCategory.OST_Sprinklers:
                case BuiltInCategory.OST_PlumbingFixtures:
                case BuiltInCategory.OST_PlumbingEquipment:
                    return "mep";

                default:
                    return "architecture";
            }
        }

        private static List<BuiltInCategory> GetExportCategories(ExportDisciplineOptions? options = null)
        {
            options ??= ExportDisciplineOptions.All;
            var all = new List<BuiltInCategory>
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
                RevitCompat.ToposolidCategory,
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
                BuiltInCategory.OST_Wire,
                BuiltInCategory.OST_FireAlarmDevices,
                BuiltInCategory.OST_CommunicationDevices,
                BuiltInCategory.OST_DataDevices,
                BuiltInCategory.OST_SecurityDevices,
                BuiltInCategory.OST_TelephoneDevices,
                BuiltInCategory.OST_NurseCallDevices,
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
                BuiltInCategory.OST_PlumbingEquipment,
                BuiltInCategory.OST_ModelText
            };

            if (options.IncludeArchitecture && options.IncludeStructure && options.IncludeMep)
            {
                return all;
            }

            var filtered = new List<BuiltInCategory>();
            bool includeArchShell = !options.IncludeArchitecture && options.IncludeArchitectureContext && (options.IncludeMep || options.IncludeStructure);
            foreach (var cat in all)
            {
                string disc = GetDisciplineForCategory(cat);
                if (disc == "architecture" &&
                    (options.IncludeArchitecture ||
                     (includeArchShell && IsCoreArchitecturalShellCategory(cat)) ||
                     (options.IncludeMep && (cat == BuiltInCategory.OST_SpecialityEquipment || cat == BuiltInCategory.OST_GenericModel))))
                    filtered.Add(cat);
                else if (disc == "structure" && options.IncludeStructure)
                    filtered.Add(cat);
                else if (disc == "mep" && options.IncludeMep)
                    filtered.Add(cat);
            }
            if (options.IncludeStructure && !options.IncludeArchitecture)
            {
                if (!filtered.Contains(BuiltInCategory.OST_Walls)) filtered.Add(BuiltInCategory.OST_Walls);
                if (!filtered.Contains(BuiltInCategory.OST_Floors)) filtered.Add(BuiltInCategory.OST_Floors);
            }
            return filtered.Count > 0 ? filtered : all;
        }

        private static bool IsCoreArchitecturalShellCategory(BuiltInCategory bic)
        {
            return bic == BuiltInCategory.OST_Walls ||
                   bic == BuiltInCategory.OST_Floors ||
                   bic == BuiltInCategory.OST_Roofs ||
                   bic == BuiltInCategory.OST_Ceilings ||
                   bic == BuiltInCategory.OST_Columns ||
                   bic == BuiltInCategory.OST_StructuralColumns;
        }

        private static List<(Document LinkDoc, Transform LinkTransform, RevitLinkInstance LinkInst)> CollectExportableLinks(
            Document rootDoc,
            ExportDisciplineOptions options)
        {
            var results = new List<(Document, Transform, RevitLinkInstance)>();
            var visitedKeys = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

            void Traverse(Document currentDoc, Transform parentTransform, int depth)
            {
                if (depth > 4) return;
                var linkCollector = new FilteredElementCollector(currentDoc).OfClass(typeof(RevitLinkInstance));
                foreach (RevitLinkInstance linkInst in linkCollector)
                {
                    Document? linkDoc = null;
                    try { linkDoc = linkInst.GetLinkDocument(); } catch { }
                    if (linkDoc == null) continue;

                    Transform localTransform = Transform.Identity;
                    try { localTransform = linkInst.GetTotalTransform(); } catch { }
                    Transform combinedTransform = parentTransform.Multiply(localTransform);

                    string docKey = !string.IsNullOrEmpty(linkDoc.PathName)
                        ? linkDoc.PathName
                        : linkDoc.Title;
                    string instanceKey = $"{docKey}|{Math.Round(combinedTransform.Origin.X, 3)}|{Math.Round(combinedTransform.Origin.Y, 3)}|{Math.Round(combinedTransform.Origin.Z, 3)}";
                    if (!visitedKeys.Add(instanceKey)) continue;

                    if (ShouldIncludeLink(linkInst, linkDoc, options))
                    {
                        results.Add((linkDoc, combinedTransform, linkInst));
                    }

                    Traverse(linkDoc, combinedTransform, depth + 1);
                }
            }

            Traverse(rootDoc, Transform.Identity, 0);
            return results;
        }

        private static LogicalOrFilter GetCoreArchitecturalShellFilter()
        {
            var filters = new List<ElementFilter>
            {
                new ElementCategoryFilter(BuiltInCategory.OST_Walls),
                new ElementCategoryFilter(BuiltInCategory.OST_Floors),
                new ElementCategoryFilter(BuiltInCategory.OST_Roofs),
                new ElementCategoryFilter(BuiltInCategory.OST_Ceilings),
                new ElementCategoryFilter(BuiltInCategory.OST_Columns),
                new ElementCategoryFilter(BuiltInCategory.OST_StructuralColumns),
                new ElementCategoryFilter(BuiltInCategory.OST_CurtainWallPanels),
                new ElementCategoryFilter(BuiltInCategory.OST_CurtainWallMullions),
                new ElementCategoryFilter(BuiltInCategory.OST_Doors),
                new ElementCategoryFilter(BuiltInCategory.OST_Windows),
                new ElementCategoryFilter(BuiltInCategory.OST_Stairs),
                new ElementCategoryFilter(BuiltInCategory.OST_StairsRuns),
                new ElementCategoryFilter(BuiltInCategory.OST_StairsLandings),
                new ElementCategoryFilter(BuiltInCategory.OST_Railings),
                new ElementCategoryFilter(BuiltInCategory.OST_Furniture),
                new ElementCategoryFilter(BuiltInCategory.OST_FurnitureSystems),
                new ElementCategoryFilter(BuiltInCategory.OST_Casework),
                new ElementCategoryFilter(BuiltInCategory.OST_PlumbingFixtures),
                new ElementCategoryFilter(BuiltInCategory.OST_SpecialityEquipment),
                new ElementCategoryFilter(BuiltInCategory.OST_GenericModel)
            };
            return new LogicalOrFilter(filters);
        }

        private static void CollectRoomsFromDocument(
            Document sourceDoc,
            Transform transform,
            Dictionary<long, double> levelElevMap,
            long fallbackLevelId,
            HashSet<long> usedIds,
            ref long maxId,
            BinaryProjectDocument project,
            bool includeMepSpaces)
        {
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            try
            {
                var boundaryOpts = new SpatialElementBoundaryOptions
                {
                    SpatialElementBoundaryLocation = SpatialElementBoundaryLocation.Finish
                };

                var collectors = new List<FilteredElementCollector>
                {
                    new FilteredElementCollector(sourceDoc)
                        .OfCategory(BuiltInCategory.OST_Rooms)
                        .WhereElementIsNotElementType()
                };
                if (includeMepSpaces)
                {
                    collectors.Add(
                        new FilteredElementCollector(sourceDoc)
                            .OfCategory(BuiltInCategory.OST_MEPSpaces)
                            .WhereElementIsNotElementType());
                }

                foreach (var collector in collectors)
                {
                    foreach (Element elem in collector)
                    {
                        if (!(elem is SpatialElement room)) continue;
                        if (room.Location == null || room.Area <= 1e-4) continue;

                        long rawId = room.Id.GetId();
                        long id = !usedIds.Contains(rawId) ? rawId : ++maxId;
                        if (id > maxId) maxId = id;
                        usedIds.Add(id);

                        long lvlId = fallbackLevelId;
                        if (room.LevelId != ElementId.InvalidElementId)
                        {
                            long srcLvlId = room.LevelId.GetId();
                            if (levelElevMap.ContainsKey(srcLvlId))
                            {
                                lvlId = srcLvlId;
                            }
                            else if (sourceDoc.GetElement(room.LevelId) is Level srcLvl && levelElevMap.Count > 0)
                            {
                                double targetElev = srcLvl.Elevation * FeetToMeters + transform.Origin.Z * FeetToMeters;
                                double bestDiff = double.MaxValue;
                                foreach (var kv in levelElevMap)
                                {
                                    double diff = Math.Abs(kv.Value - targetElev);
                                    if (diff < bestDiff)
                                    {
                                        bestDiff = diff;
                                        lvlId = kv.Key;
                                    }
                                }
                            }
                        }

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
                                    XYZ pt = transform.OfPoint(seg.GetCurve().GetEndPoint(0));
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
                            XYZ pt = transform.OfPoint(lp.Point);
                            double cx = Math.Round(pt.X * FeetToMeters, 4);
                            double cy = Math.Round(pt.Y * FeetToMeters, 4);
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
            }
            catch { }
        }

        private static bool IsArchitecturalLink(RevitLinkInstance linkInst, Document linkDoc)
        {
            string combined = $"{linkInst.Name} {linkDoc.Title}".ToLowerInvariant();
            if (combined.Contains("arch") || combined.Contains("facade") ||
                combined.Contains("shell") || combined.Contains("arx") ||
                combined.Contains("bino")) return true;
            if (combined.Contains("struct") || combined.Contains("rebar")) return false;
            if (combined.Contains("mep") ||
                combined.Contains("hvac") || combined.Contains("elec") ||
                combined.Contains("plumb") || combined.Contains("fire") ||
                combined.Contains("mech") || combined.Contains("pip") ||
                combined.Contains("duct")) return false;
            if (combined.Contains("site") || combined.Contains("topo") ||
                combined.Contains("land") || combined.Contains("civil")) return false;
            return true;
        }

        private static bool ShouldIncludeLink(RevitLinkInstance linkInst, Document linkDoc, ExportDisciplineOptions options)
        {
            if (!options.IncludeLinkedModels) return false;
            if (options.OnlyArchitecturalLinks)
            {
                return IsArchitecturalLink(linkInst, linkDoc);
            }
            string combined = $"{linkInst.Name} {linkDoc.Title}".ToLowerInvariant();
            if (combined.Contains("struct") || combined.Contains("rebar"))
            {
                return options.IncludeStructure;
            }
            if (combined.Contains("mep") ||
                combined.Contains("hvac") || combined.Contains("elec") ||
                combined.Contains("plumb") || combined.Contains("fire") ||
                combined.Contains("mech") || combined.Contains("pip") ||
                combined.Contains("duct"))
            {
                return options.IncludeMep;
            }
            return options.IncludeArchitecture || (options.IncludeArchitectureContext && (options.IncludeMep || options.IncludeStructure));
        }

        private static LogicalOrFilter GetLinkMultiFilter(ExportDisciplineOptions? options = null)
        {
            var linkCategories = GetExportCategories(options);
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

        private static bool ShouldExportElement(Document sourceDoc, Element elem, View3D? active3D, ExportDisciplineOptions? options = null, bool isLinked = false)
        {
            if (elem.Category == null) return false;

            if (options != null && options.IncludeStructure && !options.IncludeArchitecture && !options.IncludeArchitectureContext)
            {
                if (elem is Wall strWall)
                {
                    if (strWall.StructuralUsage == StructuralWallUsage.NonBearing) return false;
                }
                else if (elem is Floor strFloor)
                {
                    var isStrParam = strFloor.get_Parameter(BuiltInParameter.FLOOR_PARAM_IS_STRUCTURAL);
                    if (isStrParam == null || isStrParam.AsInteger() != 1) return false;
                }
            }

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

                if (!isLinked && active3D != null)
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

            // 3. Curtain Wall (vitraj) va Stacked Wall ota-elementlarini solid devor qilib chiqarmaslik:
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

        private static List<Element> GetAllExportableElements(Document sourceDoc, ElementFilter multiFilter, View3D? active3D, ExportDisciplineOptions? options = null, bool isLinked = false)
        {
            var baseList = new FilteredElementCollector(sourceDoc)
                .WherePasses(multiFilter)
                .WhereElementIsNotElementType()
                .ToElements();

            var result = new List<Element>(baseList.Count);
            var seenIds = new HashSet<long>();

            foreach (var elem in baseList)
            {
                if (!ShouldExportElement(sourceDoc, elem, active3D, options, isLinked)) continue;
                if (seenIds.Add(elem.Id.GetId()))
                {
                    result.Add(elem);
                }
            }

            // WallSweep (karnizlar, profillar) faqat Arxitektura yoqilgan bo'lsa yig'iladi
            if (options == null || options.IncludeArchitecture)
            {
                try
                {
                    var sweeps = new FilteredElementCollector(sourceDoc)
                        .OfClass(typeof(WallSweep))
                        .WhereElementIsNotElementType()
                        .ToElements();

                    foreach (var sw in sweeps)
                    {
                        if (!ShouldExportElement(sourceDoc, sw, active3D, options, isLinked)) continue;
                        if (seenIds.Add(sw.Id.GetId()))
                        {
                            result.Add(sw);
                        }
                    }
                }
                catch { }
            }

            return result;
        }

        private sealed class CachedGeomSymbolPart
        {
            public uint SymbolId;
            public ElementId MaterialId = ElementId.InvalidElementId;
            public bool IsGlass;
            public double MinX, MinY, MinZ, MaxX, MaxY, MaxZ;
            public int VertexCount;
            public int TriangleCount;
        }

        private static bool IsElementContextUnderlay(
            Element elem,
            string elemDiscipline,
            ExportDisciplineOptions? options,
            bool forceContextUnderlay)
        {
            if (forceContextUnderlay && elemDiscipline != "mep")
                return true;
            if (options == null || options.IncludeArchitecture || !options.IncludeArchitectureContext)
                return false;
            if (elemDiscipline == "mep")
                return false;
            if (options.IncludeStructure)
            {
                if (elemDiscipline == "structure")
                    return false;
                if (elem is Wall strWall && strWall.StructuralUsage != StructuralWallUsage.NonBearing)
                    return false;
                if (elem is Floor strFloor)
                {
                    var isStrParam = strFloor.get_Parameter(BuiltInParameter.FLOOR_PARAM_IS_STRUCTURAL);
                    if (isStrParam != null && isStrParam.AsInteger() == 1)
                        return false;
                }
            }
            return true;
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
            bool isLinked,
            ExportDisciplineOptions? options,
            Dictionary<string, List<CachedGeomSymbolPart>?> geomSymbolTable,
            ref uint nextSymbolId,
            bool forceContextUnderlay = false)
        {
            var elements = GetAllExportableElements(sourceDoc, multiFilter, default3D, options, isLinked);
            bool isLargeProject = elements.Count > 3000;
            Options effectiveGeomOptions = isLargeProject
                ? new Options
                {
                    DetailLevel = ViewDetailLevel.Medium,
                    ComputeReferences = false,
                    IncludeNonVisibleObjects = false
                }
                : geomOptions;
            Options coarseContextGeomOptions = new Options
            {
                DetailLevel = ViewDetailLevel.Coarse,
                ComputeReferences = false,
                IncludeNonVisibleObjects = false
            };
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

            var levelPlanViews = new Dictionary<long, ViewPlan>();
            ViewPlan? fallbackPlanView = null;
            try
            {
                foreach (ViewPlan vp in new FilteredElementCollector(sourceDoc).OfClass(typeof(ViewPlan)))
                {
                    if (vp.IsTemplate) continue;
                    if (vp.ViewType != ViewType.FloorPlan &&
                        vp.ViewType != ViewType.EngineeringPlan &&
                        vp.ViewType != ViewType.CeilingPlan)
                    {
                        continue;
                    }
                    fallbackPlanView ??= vp;
                    if (vp.GenLevel != null && !levelPlanViews.ContainsKey(vp.GenLevel.Id.GetId()))
                    {
                        levelPlanViews[vp.GenLevel.Id.GetId()] = vp;
                    }
                }
            }
            catch { }

            var partsByMat = new Dictionary<long, ExtractedMeshPart>();

            foreach (Element elem in elements)
            {
                if (elem.Category == null) continue;

                partsByMat.Clear();
                BuiltInCategory elemBic = RevitCompat.GetBuiltInCategory(elem.Category);
                string rawDisc = GetDisciplineForCategory(elemBic);
                bool isMepElem = rawDisc == "mep";
                bool isContextUnderlay = IsElementContextUnderlay(elem, rawDisc, options, forceContextUnderlay);
                bool isFamilyInst = elem is FamilyInstance;
                Options elemGeomOpts = (isMepElem || isFamilyInst)
                    ? geomOptions
                    : (isContextUnderlay ? coarseContextGeomOptions : effectiveGeomOptions);

                if (isFamilyInst &&
                    TryCollectBinarySymbolInstance(
                        sourceDoc, elem, rootTransform, elemGeomOpts,
                        levelElevMap, levelList, fallbackLevelId,
                        usedIds, ref maxId, project, summary, isLinked,
                        options, isLargeProject, isMepElem, glassCache,
                        geomSymbolTable, ref nextSymbolId,
                        levelPlanViews, fallbackPlanView,
                        isContextUnderlay: isContextUnderlay))
                {
                    continue;
                }

                if (elem is Autodesk.Revit.DB.Electrical.Wire wireElem &&
                    TryCollectBinaryWire(
                        sourceDoc, wireElem, rootTransform,
                        levelElevMap, levelList, fallbackLevelId,
                        usedIds, ref maxId, project, summary))
                {
                    continue;
                }

                if (!TryExtractCachedSymbolGeometryByMaterial(
                        sourceDoc, elem, rootTransform, elemGeomOpts,
                        partsByMat, glassCache, symbolMeshCache, isLargeProject))
                {
                    ExtractElementGeometryByMaterial(
                        sourceDoc, elem, rootTransform, elemGeomOpts,
                        fallbackViewOptions, partsByMat, glassCache, isLargeProject);
                    if (partsByMat.Count == 0 && !ReferenceEquals(elemGeomOpts, geomOptions))
                    {
                        ExtractElementGeometryByMaterial(
                            sourceDoc, elem, rootTransform, geomOptions,
                            fallbackViewOptions, partsByMat, glassCache, isLargeProject);
                    }
                }

                var validParts = new List<ExtractedMeshPart>(partsByMat.Count);
                foreach (var kv in partsByMat)
                {
                    if (kv.Value.Positions.Count > 0 && kv.Value.Indices.Count > 0)
                    {
                        validParts.Add(kv.Value);
                    }
                }

                if (validParts.Count == 0 &&
                    elem is MEPCurve fallbackMep &&
                    fallbackMep.Location is LocationCurve fallbackLoc &&
                    fallbackLoc.Curve != null)
                {
                    var fallbackPart = BuildMepCurveFallbackPart(fallbackMep, fallbackLoc.Curve, rootTransform);
                    if (fallbackPart != null)
                    {
                        validParts.Add(fallbackPart);
                    }
                }

                if (validParts.Count == 0) continue;

                long rawElemId = elem.Id.GetId();
                string catName = elem.Category.Name;
                BuiltInCategory bic = RevitCompat.GetBuiltInCategory(elem.Category);
                string elemDiscipline = GetDisciplineForCategory(bic);
                if (options != null && options.IncludeStructure && !options.IncludeArchitecture &&
                    (elem is Wall || elem is Floor))
                {
                    elemDiscipline = "structure";
                }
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

                    var matInfo = isContextUnderlay
                        ? (Name: "Context Shell", ColorHex: "#CBD5E1", Category: "default", Transparency: 0, IsGlass: part.IsGlass, Roughness: -1.0, Metallic: -1.0)
                        : ResolveMaterialInfoEx(sourceDoc, elem, part.MaterialId, bic, forceGlass: part.IsGlass);

                    int posCount = part.Positions.Count;
                    float[] vertArray = new float[posCount];
                    for (int i = 0; i < posCount; i += 3)
                    {
                        vertArray[i] = (float)part.Positions[i];
                        vertArray[i + 1] = (float)part.Positions[i + 1];
                        vertArray[i + 2] = (float)(part.Positions[i + 2] - levelElevation);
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
                            { "discipline", elemDiscipline },
                            { "material_name", matInfo.Name },
                            { "material_color", matInfo.ColorHex },
                            { "material_category", matInfo.Category },
                            { "element_name", elem.Name },
                            { "revit_id", rawElemId.ToString() },
                            { "revit_unique_id", elem.UniqueId }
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

                    if (!isContextUnderlay && isPrimary && elem is Wall revitWall && revitWall.Location is LocationCurve wallCurve && wallCurve.Curve is Line wallLine)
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

                    if (!isContextUnderlay && isPrimary && elem is MEPCurve mepCurve && mepCurve.Location is LocationCurve mepLocCurve && mepLocCurve.Curve != null)
                    {
                        var inv = System.Globalization.CultureInfo.InvariantCulture;
                        var p0 = rootTransform.OfPoint(mepLocCurve.Curve.GetEndPoint(0));
                        var p1 = rootTransform.OfPoint(mepLocCurve.Curve.GetEndPoint(1));
                        record.Metadata["axis_start_x"] = Math.Round(p0.X * FeetToMeters, 4).ToString(inv);
                        record.Metadata["axis_start_y"] = Math.Round(p0.Y * FeetToMeters, 4).ToString(inv);
                        record.Metadata["axis_start_z"] = Math.Round(p0.Z * FeetToMeters, 4).ToString(inv);
                        record.Metadata["axis_end_x"] = Math.Round(p1.X * FeetToMeters, 4).ToString(inv);
                        record.Metadata["axis_end_y"] = Math.Round(p1.Y * FeetToMeters, 4).ToString(inv);
                        record.Metadata["axis_end_z"] = Math.Round(p1.Z * FeetToMeters, 4).ToString(inv);
                        try
                        {
                            if (mepCurve.Diameter > 1e-5)
                                record.Metadata["diameter_m"] = Math.Round(mepCurve.Diameter * FeetToMeters, 4).ToString(inv);
                        }
                        catch { }
                        try
                        {
                            if (mepCurve.Width > 1e-5)
                                record.Metadata["width_m"] = Math.Round(mepCurve.Width * FeetToMeters, 4).ToString(inv);
                            if (mepCurve.Height > 1e-5)
                                record.Metadata["height_m"] = Math.Round(mepCurve.Height * FeetToMeters, 4).ToString(inv);
                        }
                        catch { }
                    }
                    if (!isContextUnderlay && isPrimary && elemDiscipline == "mep")
                    {
                        try
                        {
                            ConnectorSet? conns = (elem as MEPCurve)?.ConnectorManager?.Connectors
                                ?? (elem as FamilyInstance)?.MEPModel?.ConnectorManager?.Connectors;
                            if (conns != null)
                            {
                                var connectedIds = new List<string>();
                                long selfId = elem.Id.GetId();
                                foreach (Connector c in conns)
                                {
                                    if (!c.IsConnected) continue;
                                    foreach (Connector refConn in c.AllRefs)
                                    {
                                        if (refConn.Owner == null) continue;
                                        long otherId = refConn.Owner.Id.GetId();
                                        if (otherId != selfId)
                                        {
                                            string idStr = otherId.ToString(System.Globalization.CultureInfo.InvariantCulture);
                                            if (!connectedIds.Contains(idStr))
                                                connectedIds.Add(idStr);
                                        }
                                    }
                                }
                                if (connectedIds.Count > 0)
                                    record.Metadata["mep_connected_ids"] = string.Join(",", connectedIds);
                            }
                        }
                        catch { }
                    }

                    if (!isContextUnderlay)
                    {
                        CopyElementTypeMetadata(sourceDoc, elem, record.Metadata, rootTransform);
                    }
                    if (isPrimary && !isContextUnderlay)
                    {
                        CopyParametersToMetadata(elem, record.Metadata, isLargeProject);
                    }
                    if (isContextUnderlay)
                    {
                        record.Metadata["is_context_underlay"] = "true";
                        record.Metadata["read_only"] = "true";
                    }
                    if (elemDiscipline == "mep")
                    {
                        PopulateMepMetadata(sourceDoc, elem, bic, record.Metadata, isDefaultFallbackMaterial: matInfo.Category == "default");
                    }
                    PopulateCompoundStructureMetadata(sourceDoc, elem, record.Metadata);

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
            var elements = GetAllExportableElements(sourceDoc, multiFilter, default3D, options: null, isLinked: isLinked);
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
                BuiltInCategory bic = RevitCompat.GetBuiltInCategory(elem.Category);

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
                        summary,
                        rootTransform: rootTransform);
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
                        parentElemId: rawElemId,
                        rootTransform: rootTransform);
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
            long? parentElemId = null,
            Transform? rootTransform = null)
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
            writer.WriteString("material_category", matInfo.Category);
            writer.WriteString("element_name", elem.Name);
            writer.WriteString("revit_id", rawElemId.ToString());

            if (parentElemId.HasValue)
                writer.WriteString("parent_element_id", parentElemId.Value.ToString());
            if (matInfo.Transparency > 0)
                writer.WriteString("transparency", matInfo.Transparency.ToString());
            if (matInfo.IsGlass)
                writer.WriteString("is_glass", "true");

            var metaMap = new Dictionary<string, string>
            {
                { "material_color", matInfo.ColorHex }
            };
            CopyElementTypeMetadata(sourceDoc, elem, metaMap, rootTransform);
            CopyParametersToMetadata(elem, metaMap);
            BuiltInCategory jsonBic = RevitCompat.GetBuiltInCategory(elem.Category);
            if (GetDisciplineForCategory(jsonBic) == "mep")
            {
                PopulateMepMetadata(sourceDoc, elem, jsonBic, metaMap, isDefaultFallbackMaterial: matInfo.Category == "default");
            }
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

        private static bool TryCollectBinaryWire(
            Document sourceDoc,
            Autodesk.Revit.DB.Electrical.Wire wire,
            Transform rootTransform,
            Dictionary<long, double> levelElevMap,
            List<(long Id, string Name, double Elevation)> levelList,
            long fallbackLevelId,
            HashSet<long> usedIds,
            ref long maxId,
            BinaryProjectDocument project,
            ConversionSummary summary)
        {
            try
            {
                int count = wire.NumberOfVertices;
                if (count < 2) return false;

                var inv = System.Globalization.CultureInfo.InvariantCulture;
                long assignedLevelId = fallbackLevelId;
                if (wire.OwnerViewId != ElementId.InvalidElementId &&
                    sourceDoc.GetElement(wire.OwnerViewId) is ViewPlan vp &&
                    vp.GenLevel != null &&
                    levelElevMap.ContainsKey(vp.GenLevel.Id.GetId()))
                {
                    assignedLevelId = vp.GenLevel.Id.GetId();
                }
                double levelElevation = levelElevMap[assignedLevelId];

                var rawPts = new List<XYZ>(count);
                for (int i = 0; i < count; i++)
                {
                    XYZ p = rootTransform.OfPoint(wire.GetVertex(i));
                    rawPts.Add(new XYZ(p.X * FeetToMeters, p.Y * FeetToMeters, p.Z * FeetToMeters));
                }

                // Interpolate 3-point Arc wires into smooth polyline segments
                var pts = new List<XYZ>();
                if (wire.WiringType == Autodesk.Revit.DB.Electrical.WiringType.Arc && rawPts.Count == 3)
                {
                    XYZ p0 = rawPts[0], p1 = rawPts[1], p2 = rawPts[2];
                    const int steps = 8;
                    for (int s = 0; s <= steps; s++)
                    {
                        double t = s / (double)steps;
                        double u = 1.0 - t;
                        // Quadratic Bezier passing near control p1 (or exact through p1 at t=0.5)
                        XYZ ctrl = new XYZ(
                            2.0 * p1.X - 0.5 * (p0.X + p2.X),
                            2.0 * p1.Y - 0.5 * (p0.Y + p2.Y),
                            2.0 * p1.Z - 0.5 * (p0.Z + p2.Z));
                        pts.Add(new XYZ(
                            u * u * p0.X + 2 * u * t * ctrl.X + t * t * p2.X,
                            u * u * p0.Y + 2 * u * t * ctrl.Y + t * t * p2.Y,
                            u * u * p0.Z + 2 * u * t * ctrl.Z + t * t * p2.Z));
                    }
                }
                else
                {
                    pts.AddRange(rawPts);
                }

                // If Z is 0 from 2D view, place wire at ceiling/plan height (+2.6m above level) or level+0.05m
                double zOffset = Math.Abs(pts[0].Z - levelElevation) < 0.01 ? levelElevation + 0.05 : pts[0].Z;

                var positions = new List<float>();
                var indices = new List<int>();
                const double halfW = 0.015;
                double minX = double.MaxValue, minY = double.MaxValue, minZ = double.MaxValue;
                double maxX = double.MinValue, maxY = double.MinValue, maxZ = double.MinValue;
                var wirePtStrings = new List<string>(pts.Count);

                for (int i = 0; i < pts.Count; i++)
                {
                    double x = pts[i].X;
                    double y = pts[i].Y;
                    double z = Math.Abs(pts[i].Z - levelElevation) < 0.01 ? zOffset : pts[i].Z;
                    wirePtStrings.Add($"{Math.Round(x, 4).ToString(inv)},{Math.Round(y, 4).ToString(inv)},{Math.Round(z, 4).ToString(inv)}");
                    if (x < minX) minX = x; if (y < minY) minY = y; if (z < minZ) minZ = z;
                    if (x > maxX) maxX = x; if (y > maxY) maxY = y; if (z > maxZ) maxZ = z;

                    if (i + 1 < pts.Count)
                    {
                        double nx = pts[i + 1].X, ny = pts[i + 1].Y;
                        double nz = Math.Abs(pts[i + 1].Z - levelElevation) < 0.01 ? zOffset : pts[i + 1].Z;
                        double dx = nx - x, dy = ny - y;
                        double len = Math.Sqrt(dx * dx + dy * dy);
                        double px = len > 1e-6 ? (-dy / len) * halfW : halfW;
                        double py = len > 1e-6 ? (dx / len) * halfW : 0.0;

                        int baseIdx = positions.Count / 3;
                        float lz0 = (float)(z - levelElevation);
                        float lz1 = (float)(nz - levelElevation);
                        positions.Add((float)(x - px)); positions.Add((float)(y - py)); positions.Add(lz0);
                        positions.Add((float)(x + px)); positions.Add((float)(y + py)); positions.Add(lz0);
                        positions.Add((float)(nx + px)); positions.Add((float)(ny + py)); positions.Add(lz1);
                        positions.Add((float)(nx - px)); positions.Add((float)(ny - py)); positions.Add(lz1);

                        indices.Add(baseIdx); indices.Add(baseIdx + 1); indices.Add(baseIdx + 2);
                        indices.Add(baseIdx); indices.Add(baseIdx + 2); indices.Add(baseIdx + 3);
                    }
                }

                if (positions.Count == 0 || indices.Count == 0) return false;

                long rawId = wire.Id.GetId();
                long id = !usedIds.Contains(rawId) ? rawId : ++maxId;
                if (id > maxId) maxId = id;
                usedIds.Add(id);

                double width = Math.Max(0.02, Math.Round(maxX - minX, 4));
                double depth = Math.Max(0.02, Math.Round(maxY - minY, 4));
                double height = Math.Max(0.02, Math.Round(maxZ - minZ, 4));

                var meta = new Dictionary<string, string>
                {
                    { "category", "Wires" },
                    { "revit_category", "Wires" },
                    { "discipline", "electrical" },
                    { "material_name", "Electrical Wire" },
                    { "material_color", "#DC2626" },
                    { "material_category", "electrical" },
                    { "element_name", wire.Name ?? "Wire" },
                    { "revit_id", rawId.ToString() },
                    { "revit_unique_id", wire.UniqueId },
                    { "wire_type", wire.WiringType.ToString() },
                    { "wire_points", string.Join(";", wirePtStrings) }
                };
                CopyParametersToMetadata(wire, meta);

                project.Elements.Add(new BinaryElementRecord
                {
                    Id = id,
                    Kind = ArvelaBinaryConstants.KindProxy,
                    Name = wire.Name ?? "Wire",
                    LevelId = assignedLevelId,
                    PosX = Math.Round((minX + maxX) * 0.5, 4),
                    PosY = Math.Round((minY + maxY) * 0.5, 4),
                    PosZ = 0.0,
                    Width = width,
                    Depth = depth,
                    Height = height,
                    Vertices = positions.ToArray(),
                    Indices = indices.ToArray(),
                    Metadata = meta
                });

                summary.ObjectCount++;
                summary.TotalVertices += positions.Count / 3;
                summary.TotalTriangles += indices.Count / 3;
                return true;
            }
            catch
            {
                return false;
            }
        }

        private static ExtractedMeshPart? BuildMepCurveFallbackPart(
            MEPCurve mepCurve,
            Curve curve,
            Transform rootTransform)
        {
            try
            {
                var tess = curve.Tessellate();
                if (tess == null || tess.Count < 2) return null;

                double radius = 0.02;
                try
                {
                    if (mepCurve.Diameter > 1e-5) radius = Math.Max(0.012, (mepCurve.Diameter * FeetToMeters) * 0.5);
                    else if (mepCurve.Width > 1e-5) radius = Math.Max(0.015, (mepCurve.Width * FeetToMeters) * 0.5);
                }
                catch { }

                var part = new ExtractedMeshPart();
                void AddV(double vx0, double vy0, double vz0)
                {
                    part.Positions.Add(vx0);
                    part.Positions.Add(vy0);
                    part.Positions.Add(vz0);
                    if (vx0 < part.MinX) part.MinX = vx0;
                    if (vy0 < part.MinY) part.MinY = vy0;
                    if (vz0 < part.MinZ) part.MinZ = vz0;
                    if (vx0 > part.MaxX) part.MaxX = vx0;
                    if (vy0 > part.MaxY) part.MaxY = vy0;
                    if (vz0 > part.MaxZ) part.MaxZ = vz0;
                }
                const int sides = 6;
                for (int s = 0; s + 1 < tess.Count; s++)
                {
                    XYZ p0 = rootTransform.OfPoint(tess[s]);
                    XYZ p1 = rootTransform.OfPoint(tess[s + 1]);
                    double x0 = p0.X * FeetToMeters, y0 = p0.Y * FeetToMeters, z0 = p0.Z * FeetToMeters;
                    double x1 = p1.X * FeetToMeters, y1 = p1.Y * FeetToMeters, z1 = p1.Z * FeetToMeters;
                    double dx = x1 - x0, dy = y1 - y0, dz = z1 - z0;
                    double len = Math.Sqrt(dx * dx + dy * dy + dz * dz);
                    if (len < 1e-5) continue;
                    double nx = dx / len, ny = dy / len, nz = dz / len;
                    // Orthonormal basis around axis
                    double ux = Math.Abs(nz) < 0.9 ? -ny : 1.0;
                    double uy = Math.Abs(nz) < 0.9 ? nx : 0.0;
                    double uz = 0.0;
                    double uLen = Math.Sqrt(ux * ux + uy * uy + uz * uz);
                    if (uLen < 1e-6) { ux = 1; uy = 0; uz = 0; uLen = 1; }
                    ux /= uLen; uy /= uLen; uz /= uLen;
                    double vx = ny * uz - nz * uy;
                    double vy = nz * ux - nx * uz;
                    double vz = nx * uy - ny * ux;

                    int ring0 = part.Positions.Count / 3;
                    for (int k = 0; k < sides; k++)
                    {
                        double ang = (2.0 * Math.PI * k) / sides;
                        double ca = Math.Cos(ang) * radius;
                        double sa = Math.Sin(ang) * radius;
                        double ox = ux * ca + vx * sa;
                        double oy = uy * ca + vy * sa;
                        double oz = uz * ca + vz * sa;
                        AddV(x0 + ox, y0 + oy, z0 + oz);
                    }
                    int ring1 = part.Positions.Count / 3;
                    for (int k = 0; k < sides; k++)
                    {
                        double ang = (2.0 * Math.PI * k) / sides;
                        double ca = Math.Cos(ang) * radius;
                        double sa = Math.Sin(ang) * radius;
                        double ox = ux * ca + vx * sa;
                        double oy = uy * ca + vy * sa;
                        double oz = uz * ca + vz * sa;
                        AddV(x1 + ox, y1 + oy, z1 + oz);
                    }
                    for (int k = 0; k < sides; k++)
                    {
                        int nk = (k + 1) % sides;
                        part.Indices.Add(ring0 + k); part.Indices.Add(ring1 + k); part.Indices.Add(ring1 + nk);
                        part.Indices.Add(ring0 + k); part.Indices.Add(ring1 + nk); part.Indices.Add(ring0 + nk);
                    }
                }
                return part.Positions.Count > 0 && part.Indices.Count > 0 ? part : null;
            }
            catch
            {
                return null;
            }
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

        private static bool TryCollectBinarySymbolInstance(
            Document sourceDoc,
            Element elem,
            Transform rootTransform,
            Options elemGeomOpts,
            Dictionary<long, double> levelElevMap,
            List<(long Id, string Name, double Elevation)> levelList,
            long fallbackLevelId,
            HashSet<long> usedIds,
            ref long maxId,
            BinaryProjectDocument project,
            ConversionSummary summary,
            bool isLinked,
            ExportDisciplineOptions? options,
            bool isLargeProject,
            bool isMepElem,
            Dictionary<long, bool> glassCache,
            Dictionary<string, List<CachedGeomSymbolPart>?> geomSymbolTable,
            ref uint nextSymbolId,
            Dictionary<long, ViewPlan>? levelPlanViews = null,
            ViewPlan? fallbackPlanView = null,
            bool isContextUnderlay = false)
        {
            if (!(elem is FamilyInstance fi) || fi.Symbol == null || elem.Category == null)
                return false;
            if (fi.HasModifiedGeometry())
                return false;

            GeometryElement? geomElem = null;
            try { geomElem = elem.get_Geometry(elemGeomOpts); } catch { }
            if (geomElem == null) return false;

            GeometryInstance? singleGi = null;
            bool hasDirectSolidsOrMultiple = false;
            foreach (GeometryObject obj in geomElem)
            {
                if (obj is Solid s && !s.Faces.IsEmpty) { hasDirectSolidsOrMultiple = true; break; }
                if (obj is Mesh m && m.NumTriangles > 0) { hasDirectSolidsOrMultiple = true; break; }
                if (obj is GeometryInstance gi)
                {
                    if (singleGi != null) { hasDirectSolidsOrMultiple = true; break; }
                    singleGi = gi;
                }
            }

            if (fi.Symbol.Id == ElementId.InvalidElementId)
                return false;

            bool useFamilyTransform = hasDirectSolidsOrMultiple || singleGi == null;
            if (useFamilyTransform && fi.Host != null)
                return false;

            Transform giTransform = useFamilyTransform ? fi.GetTransform() : singleGi!.Transform;
            if (Math.Abs(giTransform.Determinant) < 1e-9)
                return false;

            BuiltInCategory bic = RevitCompat.GetBuiltInCategory(elem.Category);
            string? variantSig = BuildSymbolVariantSignature(fi, giTransform, bic, isMepElem);
            if (variantSig == null)
                return false;

            string cacheKey = $"{sourceDoc.GetHashCode()}:{fi.Symbol.Id.GetId()}:{variantSig}";
            if (!geomSymbolTable.TryGetValue(cacheKey, out List<CachedGeomSymbolPart>? cachedParts))
            {
                var localParts = new Dictionary<long, ExtractedMeshPart>();
                if (!useFamilyTransform && singleGi != null)
                {
                    try
                    {
                        GeometryElement? instGeom = singleGi.GetInstanceGeometry();
                        if (instGeom != null)
                        {
                            Transform invGi = giTransform.Inverse;
                            ExtractSolidGeometryByMaterial(
                                sourceDoc, elem, instGeom, invGi,
                                localParts, glassCache: glassCache, isLargeProject: false, isMep: isMepElem);
                        }
                    }
                    catch { }

                    if (localParts.Count == 0)
                    {
                        try
                        {
                            GeometryElement? symGeom = singleGi.GetSymbolGeometry();
                            if (symGeom != null)
                            {
                                ExtractSolidGeometryByMaterial(
                                    sourceDoc, elem, symGeom, Transform.Identity,
                                    localParts, glassCache: glassCache, isLargeProject: false, isMep: isMepElem);
                            }
                        }
                        catch { }
                    }
                }
                else
                {
                    try
                    {
                        Transform invGi = giTransform.Inverse;
                        ExtractSolidGeometryByMaterial(
                            sourceDoc, elem, geomElem, invGi,
                            localParts, glassCache: glassCache, isLargeProject: false, isMep: isMepElem);
                    }
                    catch { }
                }

                var built = new List<CachedGeomSymbolPart>();
                foreach (var kv in localParts)
                {
                    var part = kv.Value;
                    if (part.Positions.Count == 0 || part.Indices.Count == 0) continue;

                    uint symId = nextSymbolId++;
                    float[] verts = new float[part.Positions.Count];
                    for (int i = 0; i < part.Positions.Count; i++)
                        verts[i] = (float)part.Positions[i];

                    project.Symbols.Add(new BinarySymbolMeshRecord
                    {
                        SymbolId = symId,
                        Vertices = verts,
                        Indices = part.Indices.ToArray(),
                    });

                    built.Add(new CachedGeomSymbolPart
                    {
                        SymbolId = symId,
                        MaterialId = part.MaterialId,
                        IsGlass = part.IsGlass,
                        MinX = part.MinX, MinY = part.MinY, MinZ = part.MinZ,
                        MaxX = part.MaxX, MaxY = part.MaxY, MaxZ = part.MaxZ,
                        VertexCount = verts.Length / 3,
                        TriangleCount = part.Indices.Count / 3,
                    });
                }

                if (built.Count == 0)
                {
                    geomSymbolTable[cacheKey] = null;
                    return false;
                }

                cachedParts = built;
                geomSymbolTable[cacheKey] = cachedParts;
            }

            if (cachedParts == null || cachedParts.Count == 0)
                return false;

            Transform totalT = rootTransform.Multiply(giTransform);
            XYZ bx = totalT.BasisX;
            XYZ by = totalT.BasisY;
            XYZ bz = totalT.BasisZ;
            double ox = totalT.Origin.X * FeetToMeters;
            double oy = totalT.Origin.Y * FeetToMeters;
            double oz = totalT.Origin.Z * FeetToMeters;

            long rawElemId = elem.Id.GetId();
            string catName = elem.Category.Name;
            string elemDiscipline = GetDisciplineForCategory(bic);
            bool usedPrimaryId = false;

            for (int pIdx = 0; pIdx < cachedParts.Count; pIdx++)
            {
                var part = cachedParts[pIdx];
                bool isPrimary = !usedPrimaryId;
                long elemId = (isPrimary && !isLinked && !usedIds.Contains(rawElemId)) ? rawElemId : ++maxId;
                if (elemId > maxId) maxId = elemId;
                usedIds.Add(elemId);
                if (isPrimary) usedPrimaryId = true;

                // Transform 8 corners of local AABB (in meters) to world meters
                double wMinX = double.MaxValue, wMinY = double.MaxValue, wMinZ = double.MaxValue;
                double wMaxX = double.MinValue, wMaxY = double.MinValue, wMaxZ = double.MinValue;
                for (int cx = 0; cx < 2; cx++)
                {
                    double lx = cx == 0 ? part.MinX : part.MaxX;
                    for (int cy = 0; cy < 2; cy++)
                    {
                        double ly = cy == 0 ? part.MinY : part.MaxY;
                        for (int cz = 0; cz < 2; cz++)
                        {
                            double lz = cz == 0 ? part.MinZ : part.MaxZ;
                            double wx = lx * bx.X + ly * by.X + lz * bz.X + ox;
                            double wy = lx * bx.Y + ly * by.Y + lz * bz.Y + oy;
                            double wz = lx * bx.Z + ly * by.Z + lz * bz.Z + oz;
                            if (wx < wMinX) wMinX = wx; if (wy < wMinY) wMinY = wy; if (wz < wMinZ) wMinZ = wz;
                            if (wx > wMaxX) wMaxX = wx; if (wy > wMaxY) wMaxY = wy; if (wz > wMaxZ) wMaxZ = wz;
                        }
                    }
                }

                long assignedLevelId = GetElementLevelId(elem, levelElevMap, levelList, (wMinZ + wMaxZ) * 0.5, fallbackLevelId);
                double levelElevation = levelElevMap[assignedLevelId];

                double width = Math.Max(0.01, Math.Round(wMaxX - wMinX, 4));
                double depth = Math.Max(0.01, Math.Round(wMaxY - wMinY, 4));
                double height = Math.Max(0.01, Math.Round(wMaxZ - wMinZ, 4));
                double posX = Math.Round((wMinX + wMaxX) * 0.5, 4);
                double posY = Math.Round((wMinY + wMaxY) * 0.5, 4);

                var matInfo = ResolveMaterialInfoEx(sourceDoc, elem, part.MaterialId, bic, forceGlass: part.IsGlass);

                string elemName = cachedParts.Count > 1
                    ? (matInfo.IsGlass ? $"{elem.Name} (Glass)" : $"{elem.Name} ({matInfo.Name})")
                    : elem.Name;

                ushort recordKind = matInfo.IsGlass && cachedParts.Count > 1
                    ? ArvelaBinaryConstants.KindWindow
                    : ArvelaBinaryConstants.StringToKind(catName);

                var instRecord = new BinarySymbolInstanceRecord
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
                    SymbolId = part.SymbolId,
                    Transform3x4 = new float[]
                    {
                        (float)bx.X, (float)by.X, (float)bz.X, (float)ox,
                        (float)bx.Y, (float)by.Y, (float)bz.Y, (float)oy,
                        (float)bx.Z, (float)by.Z, (float)bz.Z, (float)(oz - levelElevation),
                    },
                    Metadata = new Dictionary<string, string>
                    {
                        { "category", catName },
                        { "discipline", elemDiscipline },
                        { "material_name", matInfo.Name },
                        { "material_color", matInfo.ColorHex },
                        { "material_category", matInfo.Category },
                        { "element_name", elem.Name },
                        { "revit_id", rawElemId.ToString() },
                        { "revit_unique_id", elem.UniqueId },
                        { "family_symbol_mesh_id", part.SymbolId.ToString() },
                    }
                };

                if (!isPrimary)
                    instRecord.Metadata["parent_element_id"] = rawElemId.ToString();
                if (matInfo.Transparency > 0)
                    instRecord.Metadata["transparency"] = matInfo.Transparency.ToString();
                if (matInfo.IsGlass)
                    instRecord.Metadata["is_glass"] = "true";
                if (matInfo.Roughness >= 0.0)
                    instRecord.Metadata["material_roughness"] = Math.Round(matInfo.Roughness, 3).ToString(System.Globalization.CultureInfo.InvariantCulture);
                if (matInfo.Metallic >= 0.0)
                    instRecord.Metadata["material_metallic"] = Math.Round(matInfo.Metallic, 3).ToString(System.Globalization.CultureInfo.InvariantCulture);

                CopyElementTypeMetadata(sourceDoc, elem, instRecord.Metadata, rootTransform);
                if (isPrimary && !isContextUnderlay)
                {
                    CopyParametersToMetadata(elem, instRecord.Metadata, isLargeProject);
                    string? planSvg = ExtractFamilyPlanSvg(
                        fi, rootTransform, posX, posY, assignedLevelId, levelPlanViews, fallbackPlanView);
                    if (!string.IsNullOrEmpty(planSvg))
                    {
                        instRecord.Metadata["family_plan_svg"] = planSvg;
                    }
                }
                if (isContextUnderlay)
                {
                    instRecord.Metadata["is_context_underlay"] = "true";
                    instRecord.Metadata["read_only"] = "true";
                }
                if (elemDiscipline == "mep")
                {
                    PopulateMepMetadata(sourceDoc, elem, bic, instRecord.Metadata, isDefaultFallbackMaterial: matInfo.Category == "default");
                }
                PopulateCompoundStructureMetadata(sourceDoc, elem, instRecord.Metadata);

                project.SymbolInstances.Add(instRecord);
                summary.ObjectCount++;
                summary.TotalVertices += part.VertexCount;
                summary.TotalTriangles += part.TriangleCount;
            }

            return true;
        }

        private static string? ExtractFamilyPlanSvg(
            FamilyInstance fi,
            Transform rootTransform,
            double centerX,
            double centerY,
            long assignedLevelId,
            Dictionary<long, ViewPlan>? levelPlanViews,
            ViewPlan? fallbackPlanView)
        {
            ViewPlan? planView = null;
            if (levelPlanViews != null && levelPlanViews.TryGetValue(assignedLevelId, out var lvlVp))
            {
                planView = lvlVp;
            }
            planView ??= fallbackPlanView;
            if (planView == null) return null;

            GeometryElement? planGeom = null;
            try
            {
                var planOpts = new Options
                {
                    View = planView,
                    DetailLevel = ViewDetailLevel.Fine,
                    ComputeReferences = false,
                    IncludeNonVisibleObjects = false
                };
                planGeom = fi.get_Geometry(planOpts);
            }
            catch { }

            if (planGeom == null) return null;

            var paths = new List<string>();
            CollectPlanSvgPaths(planGeom, rootTransform, centerX, centerY, paths, depth: 0);
            if (paths.Count == 0) return null;
            if (paths.Count > 64) paths.RemoveRange(64, paths.Count - 64);

            var sb = new System.Text.StringBuilder(256);
            sb.Append("<svg>");
            foreach (var d in paths)
            {
                sb.Append("<path d=\"").Append(d).Append("\"/>");
            }
            sb.Append("</svg>");
            return sb.ToString();
        }

        private static void CollectPlanSvgPaths(
            GeometryElement geomElem,
            Transform transform,
            double centerX,
            double centerY,
            List<string> paths,
            int depth)
        {
            if (depth > 3 || paths.Count >= 64) return;
            var inv = System.Globalization.CultureInfo.InvariantCulture;

            foreach (GeometryObject obj in geomElem)
            {
                if (paths.Count >= 64) break;
                if (obj is Curve curve)
                {
                    IList<XYZ>? pts = null;
                    try { pts = curve.Tessellate(); } catch { }
                    if (pts == null || pts.Count < 2) continue;

                    var sb = new System.Text.StringBuilder(pts.Count * 14);
                    for (int i = 0; i < pts.Count; i++)
                    {
                        XYZ wp = transform.OfPoint(pts[i]);
                        double dx = Math.Round(wp.X * FeetToMeters - centerX, 4);
                        double dy = Math.Round(wp.Y * FeetToMeters - centerY, 4);
                        sb.Append(i == 0 ? 'M' : 'L')
                          .Append(' ')
                          .Append(dx.ToString(inv))
                          .Append(' ')
                          .Append(dy.ToString(inv));
                        if (i + 1 < pts.Count) sb.Append(' ');
                    }
                    paths.Add(sb.ToString());
                }
                else if (obj is PolyLine poly)
                {
                    IList<XYZ>? pts = null;
                    try { pts = poly.GetCoordinates(); } catch { }
                    if (pts == null || pts.Count < 2) continue;

                    var sb = new System.Text.StringBuilder(pts.Count * 14);
                    for (int i = 0; i < pts.Count; i++)
                    {
                        XYZ wp = transform.OfPoint(pts[i]);
                        double dx = Math.Round(wp.X * FeetToMeters - centerX, 4);
                        double dy = Math.Round(wp.Y * FeetToMeters - centerY, 4);
                        sb.Append(i == 0 ? 'M' : 'L')
                          .Append(' ')
                          .Append(dx.ToString(inv))
                          .Append(' ')
                          .Append(dy.ToString(inv));
                        if (i + 1 < pts.Count) sb.Append(' ');
                    }
                    paths.Add(sb.ToString());
                }
                else if (obj is GeometryInstance gi)
                {
                    GeometryElement? sub = null;
                    try { sub = gi.GetInstanceGeometry(); } catch { }
                    if (sub != null)
                    {
                        CollectPlanSvgPaths(sub, transform, centerX, centerY, paths, depth + 1);
                    }
                }
            }
        }

        private static readonly string[] _variantDimensionParamNames =
        {
            "Angle", "Nominal Diameter", "Nominal Radius", "Diameter", "Radius",
            "Width", "Height", "Depth", "Length", "Thickness"
        };

        private static string? BuildSymbolVariantSignature(
            FamilyInstance fi,
            Transform giTransform,
            BuiltInCategory bic,
            bool isMepElem)
        {
            var inv = System.Globalization.CultureInfo.InvariantCulture;
            var sb = new System.Text.StringBuilder(64);
            sb.Append(giTransform.Determinant < 0 ? 'M' : 'P');

            if (fi.Host is Wall hostWall)
            {
                sb.Append("|hw=").Append(Math.Round(hostWall.Width * FeetToMeters, 3).ToString(inv));
            }

            if (IsCacheableSymbolCategory(bic) && !isMepElem)
            {
                return sb.ToString();
            }

            int connectorCount = 0;
            try
            {
                var connectors = fi.MEPModel?.ConnectorManager?.Connectors;
                if (connectors != null && connectors.Size > 0)
                {
                    Transform invT = giTransform.Inverse;
                    var connTokens = new List<string>(connectors.Size);
                    foreach (Connector c in connectors)
                    {
                        if (c == null) continue;
                        connectorCount++;
                        XYZ lp = invT.OfPoint(c.Origin);
                        XYZ ld = invT.OfVector(c.CoordinateSystem.BasisZ).Normalize();
                        string sizeStr;
                        if (c.Shape == ConnectorProfileType.Round)
                        {
                            sizeStr = $"R:{Math.Round(c.Radius * FeetToMeters, 4).ToString(inv)}";
                        }
                        else if (c.Shape == ConnectorProfileType.Rectangular || c.Shape == ConnectorProfileType.Oval)
                        {
                            sizeStr = $"{(int)c.Shape}:{Math.Round(c.Width * FeetToMeters, 4).ToString(inv)}x{Math.Round(c.Height * FeetToMeters, 4).ToString(inv)}";
                        }
                        else
                        {
                            sizeStr = $"O:{(int)c.Shape}";
                        }
                        connTokens.Add(string.Format(
                            inv,
                            "{0}:{1},{2},{3}:{4},{5},{6}",
                            sizeStr,
                            Math.Round(lp.X * FeetToMeters, 4),
                            Math.Round(lp.Y * FeetToMeters, 4),
                            Math.Round(lp.Z * FeetToMeters, 4),
                            Math.Round(ld.X, 3),
                            Math.Round(ld.Y, 3),
                            Math.Round(ld.Z, 3)));
                    }
                    connTokens.Sort(StringComparer.Ordinal);
                    foreach (var tok in connTokens)
                    {
                        sb.Append('|').Append(tok);
                    }
                }
            }
            catch { }

            bool isMepFittingOrAccessory =
                bic == BuiltInCategory.OST_PipeFitting ||
                bic == BuiltInCategory.OST_DuctFitting ||
                bic == BuiltInCategory.OST_ConduitFitting ||
                bic == BuiltInCategory.OST_CableTrayFitting ||
                bic == BuiltInCategory.OST_PipeAccessory ||
                bic == BuiltInCategory.OST_DuctAccessory;

            int dimParamCount = 0;
            if (isMepFittingOrAccessory)
            {
                var paramTokens = new List<string>();
                try
                {
                    foreach (Parameter p in fi.Parameters)
                    {
                        if (p == null || !p.HasValue || p.IsReadOnly) continue;
                        if (p.StorageType != StorageType.Double && p.StorageType != StorageType.Integer) continue;
                        string? pName = p.Definition?.Name;
                        if (string.IsNullOrWhiteSpace(pName)) continue;
                        string val = p.StorageType == StorageType.Double
                            ? Math.Round(p.AsDouble(), 5).ToString(inv)
                            : p.AsInteger().ToString(inv);
                        paramTokens.Add($"{pName}={val}");
                    }
                    paramTokens.Sort(StringComparer.Ordinal);
                    dimParamCount = paramTokens.Count;
                    foreach (var tok in paramTokens)
                    {
                        sb.Append('|').Append(tok);
                    }
                }
                catch { }
            }
            else
            {
                foreach (var pName in _variantDimensionParamNames)
                {
                    try
                    {
                        Parameter? p = fi.LookupParameter(pName);
                        if (p != null && p.HasValue && !p.IsReadOnly && p.StorageType == StorageType.Double)
                        {
                            dimParamCount++;
                            sb.Append('|').Append(pName).Append('=').Append(Math.Round(p.AsDouble(), 5).ToString(inv));
                        }
                    }
                    catch { }
                }
            }

            if (isMepElem && connectorCount == 0 && dimParamCount == 0 && isMepFittingOrAccessory)
            {
                return null;
            }

            return sb.ToString();
        }

        private static bool IsCacheableSymbolCategory(BuiltInCategory bic)
        {
            switch (bic)
            {
                case BuiltInCategory.OST_Doors:
                case BuiltInCategory.OST_Windows:
                case BuiltInCategory.OST_Columns:
                case BuiltInCategory.OST_StructuralColumns:
                case BuiltInCategory.OST_PlumbingFixtures:
                case BuiltInCategory.OST_MechanicalEquipment:
                case BuiltInCategory.OST_ElectricalEquipment:
                case BuiltInCategory.OST_DuctTerminal:
                case BuiltInCategory.OST_Furniture:
                case BuiltInCategory.OST_FurnitureSystems:
                case BuiltInCategory.OST_Casework:
                case BuiltInCategory.OST_LightingFixtures:
                case BuiltInCategory.OST_LightingDevices:
                case BuiltInCategory.OST_ElectricalFixtures:
                case BuiltInCategory.OST_SpecialityEquipment:
                case BuiltInCategory.OST_Planting:
                case BuiltInCategory.OST_Entourage:
                case BuiltInCategory.OST_Parking:
                case BuiltInCategory.OST_Sprinklers:
                case BuiltInCategory.OST_FireAlarmDevices:
                case BuiltInCategory.OST_CommunicationDevices:
                case BuiltInCategory.OST_DataDevices:
                case BuiltInCategory.OST_SecurityDevices:
                case BuiltInCategory.OST_TelephoneDevices:
                case BuiltInCategory.OST_NurseCallDevices:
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
            if (fi.HasModifiedGeometry() || fi.Host != null)
                return false;
            BuiltInCategory fbBic = RevitCompat.GetBuiltInCategory(elem.Category);
            if (GetDisciplineForCategory(fbBic) == "mep" || !IsCacheableSymbolCategory(fbBic))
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
                        bool isMep = elem.Category != null && GetDisciplineForCategory(RevitCompat.GetBuiltInCategory(elem.Category)) == "mep";
                        ExtractSolidGeometry(
                            sourceDoc, elem, symGeom, Transform.Identity,
                            localOpaque, localGlass,
                            glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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

            bool isFlipped = totalT.Determinant < 0;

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
                int baseVertexOffset = opaquePart.Positions.Count / 3;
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
                if (isFlipped)
                {
                    for (int t = 0; t + 2 < cached.OpaqueIndices.Length; t += 3)
                    {
                        opaquePart.Indices.Add(baseVertexOffset + cached.OpaqueIndices[t]);
                        opaquePart.Indices.Add(baseVertexOffset + cached.OpaqueIndices[t + 2]);
                        opaquePart.Indices.Add(baseVertexOffset + cached.OpaqueIndices[t + 1]);
                    }
                }
                else
                {
                    for (int t = 0; t < cached.OpaqueIndices.Length; t++)
                    {
                        opaquePart.Indices.Add(baseVertexOffset + cached.OpaqueIndices[t]);
                    }
                }
            }

            if (cached.GlassPositions.Length > 0 && cached.GlassIndices.Length > 0)
            {
                glassPart.MaterialId = cached.GlassMaterialId;
                int baseVertexOffset = glassPart.Positions.Count / 3;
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
                if (isFlipped)
                {
                    for (int t = 0; t + 2 < cached.GlassIndices.Length; t += 3)
                    {
                        glassPart.Indices.Add(baseVertexOffset + cached.GlassIndices[t]);
                        glassPart.Indices.Add(baseVertexOffset + cached.GlassIndices[t + 2]);
                        glassPart.Indices.Add(baseVertexOffset + cached.GlassIndices[t + 1]);
                    }
                }
                else
                {
                    for (int t = 0; t < cached.GlassIndices.Length; t++)
                    {
                        glassPart.Indices.Add(baseVertexOffset + cached.GlassIndices[t]);
                    }
                }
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
            if (fi.HasModifiedGeometry() || fi.Host != null)
                return false;
            BuiltInCategory fbBic = RevitCompat.GetBuiltInCategory(elem.Category);
            if (GetDisciplineForCategory(fbBic) == "mep" || !IsCacheableSymbolCategory(fbBic))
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
                        bool isMep = elem.Category != null && GetDisciplineForCategory(RevitCompat.GetBuiltInCategory(elem.Category)) == "mep";
                        ExtractSolidGeometryByMaterial(
                            sourceDoc, elem, symGeom, Transform.Identity,
                            localParts, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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

            bool isFlipped = totalT.Determinant < 0;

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
                if (isFlipped)
                {
                    for (int t = 0; t + 2 < sub.Indices.Length; t += 3)
                    {
                        target.Indices.Add(baseVertexOffset + sub.Indices[t]);
                        target.Indices.Add(baseVertexOffset + sub.Indices[t + 2]);
                        target.Indices.Add(baseVertexOffset + sub.Indices[t + 1]);
                    }
                }
                else
                {
                    foreach (int idx in sub.Indices)
                    {
                        target.Indices.Add(baseVertexOffset + idx);
                    }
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
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Cornices ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Reveals ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Fascia ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Gutter ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_RoofSoffit ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_EdgeSlab;

            bool isMep = elem.Category != null && GetDisciplineForCategory(RevitCompat.GetBuiltInCategory(elem.Category)) == "mep";
            bool isViewPriority = !isMep && (isHostSweep ||
                                  elem is Wall ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Walls ||
                                  elem is FamilyInstance ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Windows ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Doors ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_GenericModel ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Site ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == RevitCompat.ToposolidCategory);

            if (isViewPriority && fallbackViewOptions != null)
            {
                try
                {
                    GeometryElement? viewGeom = elem.get_Geometry(fallbackViewOptions);
                    if (viewGeom != null)
                    {
                        ExtractSolidGeometryByMaterial(sourceDoc, elem, viewGeom, rootTransform, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                        ExtractSolidGeometryByMaterial(sourceDoc, elem, geomElem, rootTransform, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                        ExtractSolidGeometryByMaterial(sourceDoc, elem, viewGeom, rootTransform, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                        ExtractSolidGeometryByMaterial(sourceDoc, elem, origGeom, totalT, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                            ExtractSolidGeometryByMaterial(sourceDoc, elem, symGeom, totalT, partsByMat, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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

            if (CountPartTriangles(partsByMat) < 6 && elem is MEPCurve)
            {
                var matId = elem.Category?.Material?.Id ?? ElementId.InvalidElementId;
                var part = GetOrCreateMaterialPart(sourceDoc, partsByMat, matId, glassCache);
                TryExtractMepCurveFallbackGeometry(elem, rootTransform, geomOptions, part);
                if (part.Positions.Count == 0)
                {
                    partsByMat.Remove(matId.GetId());
                }
            }

            if (partsByMat.Count == 0 && elem is Wire wireElem)
            {
                var matId = elem.Category?.Material?.Id ?? ElementId.InvalidElementId;
                var part = GetOrCreateMaterialPart(sourceDoc, partsByMat, matId, glassCache);
                TryExtractWireFallbackGeometry(wireElem, rootTransform, geomOptions, part);
                if (part.Positions.Count == 0)
                {
                    partsByMat.Remove(matId.GetId());
                }
            }
        }

        private static int CountPartPositions(Dictionary<long, ExtractedMeshPart> partsByMat)
        {
            int total = 0;
            foreach (var p in partsByMat.Values)
                total += p.Positions.Count;
            return total;
        }

        private static int CountPartTriangles(Dictionary<long, ExtractedMeshPart> partsByMat)
        {
            int total = 0;
            foreach (var p in partsByMat.Values)
                total += p.Indices.Count / 3;
            return total;
        }

        private static void ExtractSolidGeometryByMaterial(
            Document doc,
            Element elem,
            GeometryElement geomElem,
            Transform transform,
            Dictionary<long, ExtractedMeshPart> partsByMat,
            Dictionary<long, bool>? glassCache = null,
            bool isLargeProject = false,
            bool isMep = false)
        {
            foreach (GeometryObject geomObj in geomElem)
            {
                if (geomObj is Solid solid && !solid.Faces.IsEmpty)
                {
                    ExtractSolidFacesByMaterial(doc, solid, transform, partsByMat, glassCache, isLargeProject, isMep);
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
                    int partsBefore = CountPartPositions(partsByMat);

                    GeometryElement? instGeom = null;
                    try { instGeom = instance.GetInstanceGeometry(); } catch { }
                    if (instGeom != null)
                    {
                        ExtractSolidGeometryByMaterial(doc, elem, instGeom, transform, partsByMat, glassCache, isLargeProject, isMep);
                    }

                    if (CountPartPositions(partsByMat) == partsBefore)
                    {
                        GeometryElement? symGeom = null;
                        try { symGeom = instance.GetSymbolGeometry(); } catch { }
                        if (symGeom != null)
                        {
                            Transform nextTransform = transform.Multiply(instance.Transform);
                            ExtractSolidGeometryByMaterial(doc, elem, symGeom, nextTransform, partsByMat, glassCache, isLargeProject, isMep);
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
            bool isLargeProject,
            bool isMep = false)
        {
            // Tessellate each Revit Face independently instead of SolidUtils.TessellateSolidOrShell:
            // closed welded shells share corner vertices between cylinders and caps, producing
            // blurred "clay-like" normals. Per-face triangulation keeps sharp edges and clean UVs.
            double curvedLod = isMep ? (isLargeProject ? 0.55 : 0.65) : (isLargeProject ? 0.50 : 0.65);
            foreach (Face face in solid.Faces)
            {
                var part = GetOrCreateMaterialPart(doc, partsByMat, face.MaterialElementId, glassCache);
                Mesh? revitMesh = null;
                try
                {
                    revitMesh = face is PlanarFace
                        ? face.Triangulate()
                        : face.Triangulate(curvedLod);
                }
                catch { }

                if (revitMesh == null || revitMesh.NumTriangles == 0)
                {
                    double[] lods = new[] { 0.5, 0.2, 0.8, 1.0, 0.1, 0.05 };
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
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Cornices ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Reveals ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Fascia ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Gutter ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_RoofSoffit ||
                               RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_EdgeSlab;

            bool isMep = elem.Category != null && GetDisciplineForCategory(RevitCompat.GetBuiltInCategory(elem.Category)) == "mep";
            bool isViewPriority = !isMep && (isHostSweep ||
                                  elem is Wall ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Walls ||
                                  elem is FamilyInstance ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Windows ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Doors ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_GenericModel ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == BuiltInCategory.OST_Site ||
                                  RevitCompat.GetBuiltInCategory(elem.Category) == RevitCompat.ToposolidCategory);

            // 1. Agar element View talab qilsa (karniz, sweep, deraza, fasad dekoratsiyasi) va fallbackViewOptions mavjud bo'lsa:
            if (isViewPriority && fallbackViewOptions != null)
            {
                try
                {
                    GeometryElement? viewGeom = elem.get_Geometry(fallbackViewOptions);
                    if (viewGeom != null)
                    {
                        ExtractSolidGeometry(sourceDoc, elem, viewGeom, rootTransform, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                        ExtractSolidGeometry(sourceDoc, elem, geomElem, rootTransform, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                        ExtractSolidGeometry(sourceDoc, elem, viewGeom, rootTransform, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                        ExtractSolidGeometry(sourceDoc, elem, origGeom, totalT, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                            ExtractSolidGeometry(sourceDoc, elem, symGeom, totalT, opaquePart, glassPart, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
                        }
                    }
                    catch { }
                }
            }

            if (opaquePart.Positions.Count == 0 && glassPart.Positions.Count == 0 && (elem is Rebar || elem is RebarInSystem))
            {
                TryExtractRebarFallbackGeometry(sourceDoc, elem, rootTransform, fallbackViewOptions, opaquePart);
            }

            if ((opaquePart.Indices.Count / 3 + glassPart.Indices.Count / 3) < 6 && elem is MEPCurve)
            {
                TryExtractMepCurveFallbackGeometry(elem, rootTransform, geomOptions, opaquePart);
            }

            if (opaquePart.Positions.Count == 0 && glassPart.Positions.Count == 0 && elem is Wire wireElem)
            {
                TryExtractWireFallbackGeometry(wireElem, rootTransform, geomOptions, opaquePart);
            }
        }

        private static void AppendPointChainSegments(
            IList<XYZ> points,
            Transform transform,
            double radiusMeters,
            ExtractedMeshPart targetPart,
            int sides = 6)
        {
            if (points == null || points.Count < 2) return;
            for (int i = 0; i < points.Count - 1; i++)
            {
                XYZ a = transform.OfPoint(points[i]);
                XYZ b = transform.OfPoint(points[i + 1]);
                AppendHexPrismSegment(
                    a.X * FeetToMeters, a.Y * FeetToMeters, a.Z * FeetToMeters,
                    b.X * FeetToMeters, b.Y * FeetToMeters, b.Z * FeetToMeters,
                    radiusMeters, targetPart, sides);
            }
        }

        private static void ExtractCurvesFromGeometryElement(
            GeometryElement? geomElem,
            Transform transform,
            double radiusMeters,
            ExtractedMeshPart targetPart,
            int sides = 6)
        {
            if (geomElem == null) return;
            foreach (GeometryObject obj in geomElem)
            {
                if (obj is Curve curve)
                {
                    AppendTessellatedRebarCurve(curve, transform, radiusMeters, targetPart, sides);
                }
                else if (obj is PolyLine poly)
                {
                    AppendPointChainSegments(poly.GetCoordinates(), transform, radiusMeters, targetPart, sides);
                }
                else if (obj is GeometryInstance gi)
                {
                    try
                    {
                        ExtractCurvesFromGeometryElement(gi.GetInstanceGeometry(), transform, radiusMeters, targetPart, sides);
                    }
                    catch { }
                }
            }
        }

        private static void TryExtractWireFallbackGeometry(
            Wire wire,
            Transform rootTransform,
            Options? geomOptions,
            ExtractedMeshPart targetPart)
        {
            try
            {
                const double radiusMeters = 0.008;
                int before = targetPart.Positions.Count;
                if (wire.NumberOfVertices >= 2)
                {
                    var pts = new List<XYZ>(wire.NumberOfVertices);
                    for (int i = 0; i < wire.NumberOfVertices; i++)
                    {
                        pts.Add(wire.GetVertex(i));
                    }
                    AppendPointChainSegments(pts, rootTransform, radiusMeters, targetPart);
                }
                if (targetPart.Positions.Count == before &&
                    wire.Location is LocationCurve locCurve &&
                    locCurve.Curve != null)
                {
                    AppendTessellatedRebarCurve(locCurve.Curve, rootTransform, radiusMeters, targetPart);
                }
                if (targetPart.Positions.Count == before && geomOptions != null)
                {
                    ExtractCurvesFromGeometryElement(wire.get_Geometry(geomOptions), rootTransform, radiusMeters, targetPart);
                }
            }
            catch { }
        }

        private static void TryExtractMepCurveFallbackGeometry(
            Element elem,
            Transform rootTransform,
            Options? geomOptions,
            ExtractedMeshPart targetPart)
        {
            try
            {
                if (elem is MEPCurve mepCurve)
                {
                    double diameterFeet = 0.0;
                    try { diameterFeet = mepCurve.Diameter; } catch { }
                    if (diameterFeet <= 1e-5)
                    {
                        double w = 0.0, h = 0.0;
                        try { w = mepCurve.Width; } catch { }
                        try { h = mepCurve.Height; } catch { }
                        diameterFeet = Math.Max(w, h);
                    }
                    if (diameterFeet <= 1e-5) diameterFeet = 0.1; // ~30 mm fallback
                    double radiusMeters = diameterFeet * 0.5 * FeetToMeters;
                    int before = targetPart.Positions.Count;

                    if (mepCurve.Location is LocationCurve locCurve && locCurve.Curve != null)
                    {
                        bool isRectTrayOrDuct = false;
                        double wMeters = 0.0, hMeters = 0.0;
                        if (elem is CableTray || (diameterFeet <= 1e-5))
                        {
                            try
                            {
                                double rw = mepCurve.Width;
                                double rh = mepCurve.Height;
                                if (rw > 1e-5 && rh > 1e-5)
                                {
                                    isRectTrayOrDuct = true;
                                    wMeters = rw * FeetToMeters;
                                    hMeters = rh * FeetToMeters;
                                }
                            }
                            catch { }
                        }
                        if (isRectTrayOrDuct)
                        {
                            AppendRectangularAlongCurve(locCurve.Curve, rootTransform, wMeters, hMeters, targetPart);
                        }
                        else
                        {
                            AppendTessellatedRebarCurve(locCurve.Curve, rootTransform, radiusMeters, targetPart, sides: 16);
                        }
                    }
                    if (targetPart.Positions.Count == before && elem is FlexPipe flexPipe && flexPipe.Points != null)
                    {
                        AppendPointChainSegments(flexPipe.Points, rootTransform, radiusMeters, targetPart, sides: 16);
                    }
                    if (targetPart.Positions.Count == before && elem is FlexDuct flexDuct && flexDuct.Points != null)
                    {
                        AppendPointChainSegments(flexDuct.Points, rootTransform, radiusMeters, targetPart, sides: 16);
                    }
                    if (targetPart.Positions.Count == before && geomOptions != null)
                    {
                        ExtractCurvesFromGeometryElement(elem.get_Geometry(geomOptions), rootTransform, radiusMeters, targetPart, sides: 16);
                    }
                }
            }
            catch { }
        }

        private static void AppendRectangularAlongCurve(
            Curve curve,
            Transform rootTransform,
            double widthMeters,
            double heightMeters,
            ExtractedMeshPart targetPart)
        {
            var rawPts = curve.Tessellate();
            if (rawPts == null || rawPts.Count < 2) return;
            double hw = Math.Max(0.005, widthMeters * 0.5);
            double hh = Math.Max(0.005, heightMeters * 0.5);

            for (int i = 0; i < rawPts.Count - 1; i++)
            {
                XYZ a = rootTransform.OfPoint(rawPts[i]);
                XYZ b = rootTransform.OfPoint(rawPts[i + 1]);
                double dx = (b.X - a.X) * FeetToMeters;
                double dy = (b.Y - a.Y) * FeetToMeters;
                double dz = (b.Z - a.Z) * FeetToMeters;
                double len = Math.Sqrt(dx * dx + dy * dy + dz * dz);
                if (len < 1e-5) continue;

                double fx = dx / len, fy = dy / len, fz = dz / len;
                // Side vector perpendicular to curve tangent (prefer horizontal XY plane)
                double sx = -fy, sy = fx, sz = 0.0;
                double sLen = Math.Sqrt(sx * sx + sy * sy);
                if (sLen < 1e-5)
                {
                    sx = 1.0; sy = 0.0; sz = 0.0;
                }
                else
                {
                    sx /= sLen; sy /= sLen;
                }
                // Up vector = forward x side
                double ux = fy * sz - fz * sy;
                double uy = fz * sx - fx * sz;
                double uz = fx * sy - fy * sx;

                double ax = a.X * FeetToMeters, ay = a.Y * FeetToMeters, az = a.Z * FeetToMeters;
                double bx = b.X * FeetToMeters, by = b.Y * FeetToMeters, bz = b.Z * FeetToMeters;

                int baseIdx = targetPart.Positions.Count / 3;
                void AddV(double px, double py, double pz)
                {
                    targetPart.Positions.Add((float)px);
                    targetPart.Positions.Add((float)py);
                    targetPart.Positions.Add((float)pz);
                }

                // 4 corners at start (0..3) and end (4..7)
                double[] ox = { -sx * hw - ux * hh, sx * hw - ux * hh, sx * hw + ux * hh, -sx * hw + ux * hh };
                double[] oy = { -sy * hw - uy * hh, sy * hw - uy * hh, sy * hw + uy * hh, -sy * hw + uy * hh };
                double[] oz = { -sz * hw - uz * hh, sz * hw - uz * hh, sz * hw + uz * hh, -sz * hw + uz * hh };
                for (int k = 0; k < 4; k++) AddV(ax + ox[k], ay + oy[k], az + oz[k]);
                for (int k = 0; k < 4; k++) AddV(bx + ox[k], by + oy[k], bz + oz[k]);

                int[] quad = { 0, 1, 5, 4, 1, 2, 6, 5, 2, 3, 7, 6, 3, 0, 4, 7 };
                for (int q = 0; q < 16; q += 4)
                {
                    targetPart.Indices.Add(baseIdx + quad[q]);
                    targetPart.Indices.Add(baseIdx + quad[q + 1]);
                    targetPart.Indices.Add(baseIdx + quad[q + 2]);
                    targetPart.Indices.Add(baseIdx + quad[q]);
                    targetPart.Indices.Add(baseIdx + quad[q + 2]);
                    targetPart.Indices.Add(baseIdx + quad[q + 3]);
                }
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
                    double diameterFeet = barType?.get_Parameter(BuiltInParameter.REBAR_BAR_DIAMETER)?.AsDouble() ?? (12.0 / 304.8);
                    double radiusMeters = diameterFeet * 0.5 * FeetToMeters;

                    int barCount = rebar.NumberOfBarPositions;
                    for (int i = 0; i < barCount; i++)
                    {
                        if (!rebar.DoesBarExistAtPosition(i)) continue;
                        IList<Curve>? curves = null;
                        try
                        {
#if REVIT2024_OR_GREATER
                            curves = rebar.GetTransformedCenterlineCurves(
                                false, false, false, MultiplanarOption.IncludeAllMultiplanarCurves, i);
#else
                            curves = rebar.GetCenterlineCurves(
                                false, false, false, MultiplanarOption.IncludeAllMultiplanarCurves, i);
#endif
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
                    double diameterFeet = barType?.get_Parameter(BuiltInParameter.REBAR_BAR_DIAMETER)?.AsDouble() ?? (12.0 / 304.8);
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
            ExtractedMeshPart part,
            int sides = 6)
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
                AppendHexPrismSegment(ax, ay, az, bx, by, bz, radiusMeters, part, sides);
            }
        }

        private static void AppendHexPrismSegment(
            double ax, double ay, double az,
            double bx, double by, double bz,
            double radius,
            ExtractedMeshPart part,
            int sides = 6)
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
            bool isLargeProject = false,
            bool isMep = false)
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

                    ExtractSolidFaces(solid, transform, targetPart, isLargeProject, isMep);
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
                        ExtractSolidGeometry(doc, elem, instGeom, transform, opaquePart, glassPart, isNestedInstance: true, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
                            ExtractSolidGeometry(doc, elem, symGeom, nextTransform, opaquePart, glassPart, isNestedInstance: true, glassCache: glassCache, isLargeProject: isLargeProject, isMep: isMep);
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
            bool isLargeProject = false,
            bool isMep = false)
        {
            double curvedLod = isMep ? (isLargeProject ? 0.55 : 0.65) : (isLargeProject ? 0.50 : 0.65);
            foreach (Face face in solid.Faces)
            {
                Mesh? revitMesh = null;
                try
                {
                    revitMesh = face is PlanarFace
                        ? face.Triangulate()
                        : face.Triangulate(curvedLod);
                }
                catch { }

                if (revitMesh == null || revitMesh.NumTriangles == 0)
                {
                    double[] lods = new[] { 0.5, 0.2, 0.8, 1.0, 0.1, 0.05 };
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
                    try
                    {
                        ExtractFaceFromEdges(face, transform, part);
                    }
                    catch { }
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

                long assetIdKey = mat.AppearanceAssetId.GetId();
                if (_pbrAssetCache != null && _pbrAssetCache.TryGetValue(assetIdKey, out var cachedPbr))
                {
                    return cachedPbr;
                }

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
                            byte r = (byte)RevitCompat.Clamp(Math.Round(rgba[0] * 255.0), 0, 255);
                            byte g = (byte)RevitCompat.Clamp(Math.Round(rgba[1] * 255.0), 0, 255);
                            byte b = (byte)RevitCompat.Clamp(Math.Round(rgba[2] * 255.0), 0, 255);
                            diffuseHex = $"#{r:X2}{g:X2}{b:X2}";
                            break;
                        }
                    }
                }

                if (asset.FindByName("generic_glossiness") is AssetPropertyDouble glossProp)
                {
                    roughness = RevitCompat.Clamp(1.0 - glossProp.Value, 0.02, 1.0);
                }
                else if (asset.FindByName("generic_roughness") is AssetPropertyDouble roughProp)
                {
                    roughness = RevitCompat.Clamp(roughProp.Value, 0.02, 1.0);
                }

                if (asset.FindByName("generic_is_metal") is AssetPropertyBoolean metalBool)
                {
                    metallic = metalBool.Value ? 1.0 : 0.0;
                }
                else if (asset.FindByName("generic_reflectivity_at_0deg") is AssetPropertyDouble reflProp && reflProp.Value > 0.5)
                {
                    metallic = RevitCompat.Clamp(reflProp.Value, 0.0, 1.0);
                }
            }
            catch { }

            if (mat.AppearanceAssetId != null && mat.AppearanceAssetId != ElementId.InvalidElementId && _pbrAssetCache != null)
            {
                _pbrAssetCache[mat.AppearanceAssetId.GetId()] = (diffuseHex, roughness, metallic);
            }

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
                    int alpha = (int)RevitCompat.Clamp(Math.Round((1.0 - transparency / 100.0) * 255.0), 30, 240);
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

        private static void CopyElementTypeMetadata(
            Document sourceDoc,
            Element elem,
            Dictionary<string, string> metadata,
            Transform? rootTransform = null)
        {
            try
            {
                ElementId typeIdObj = elem.GetTypeId();
                if (typeIdObj == null || typeIdObj == ElementId.InvalidElementId) return;
                long typeKey = typeIdObj.GetId();

                if (_elementTypeCache == null || !_elementTypeCache.TryGetValue(typeKey, out var typeInfo))
                {
                    ElementType? elemType = sourceDoc.GetElement(typeIdObj) as ElementType;
                    if (elemType == null) return;
                    typeInfo = (elemType.FamilyName ?? string.Empty, elemType.Name ?? string.Empty, elemType.Id.GetId());
                    if (_elementTypeCache != null)
                    {
                        _elementTypeCache[typeKey] = typeInfo;
                    }
                }

                if (!string.IsNullOrEmpty(typeInfo.FamilyName))
                    metadata["family_name"] = typeInfo.FamilyName;
                if (!string.IsNullOrEmpty(typeInfo.TypeName))
                    metadata["type_name"] = typeInfo.TypeName;
                if (elem is FamilyInstance fi)
                {
                    string symbolId = $"revit_symbol:{typeInfo.TypeId}";
                    metadata["family_asset_key"] = symbolId;
                    metadata["family_asset_id"] = symbolId;
                    metadata["family_type_id"] = symbolId;
                    if (!string.IsNullOrEmpty(typeInfo.TypeName))
                        metadata["family_type_name"] = typeInfo.TypeName;
                    metadata["family_origin"] = "imported_auto_family";
                    if (elem.Category?.Name is { Length: > 0 } catName)
                        metadata["family_category"] = catName.ToLowerInvariant();
                    try
                    {
                        Transform tr = rootTransform != null ? rootTransform.Multiply(fi.GetTotalTransform()) : fi.GetTotalTransform();
                        var inv = System.Globalization.CultureInfo.InvariantCulture;
                        double rot = Math.Atan2(tr.BasisX.Y, tr.BasisX.X);
                        metadata["revit_rotation_rad"] = Math.Round(rot, 5).ToString(inv);

                        XYZ bx = tr.BasisX.Normalize();
                        XYZ by = tr.BasisY.Normalize();
                        XYZ bz = tr.BasisZ.Normalize();
                        metadata["revit_basis"] = string.Format(
                            inv,
                            "{0},{1},{2},{3},{4},{5},{6},{7},{8}",
                            Math.Round(bx.X, 6), Math.Round(bx.Y, 6), Math.Round(bx.Z, 6),
                            Math.Round(by.X, 6), Math.Round(by.Y, 6), Math.Round(by.Z, 6),
                            Math.Round(bz.X, 6), Math.Round(bz.Y, 6), Math.Round(bz.Z, 6));

                        if (tr.Determinant < 0)
                        {
                            metadata["revit_mirrored"] = "true";
                        }
                    }
                    catch { }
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

        private static readonly (BuiltInParameter Param, string Key)[] _fastEssentialBuiltInParams =
        {
            (BuiltInParameter.ALL_MODEL_MARK, "Mark"),
            (BuiltInParameter.ALL_MODEL_INSTANCE_COMMENTS, "Comments"),
            (BuiltInParameter.HOST_AREA_COMPUTED, "Area"),
            (BuiltInParameter.HOST_VOLUME_COMPUTED, "Volume"),
            (BuiltInParameter.CURVE_ELEM_LENGTH, "Length"),
            (BuiltInParameter.WALL_USER_HEIGHT_PARAM, "Height"),
            (BuiltInParameter.WALL_ATTR_WIDTH_PARAM, "Width"),
            (BuiltInParameter.RBS_PIPE_DIAMETER_PARAM, "Diameter"),
            (BuiltInParameter.RBS_CURVE_WIDTH_PARAM, "Duct Width"),
            (BuiltInParameter.RBS_CURVE_HEIGHT_PARAM, "Duct Height"),
            (BuiltInParameter.RBS_CTC_SERVICE_TYPE, "Service Type"),
            (BuiltInParameter.RBS_ELEC_PANEL_NAME, "Panel"),
            (BuiltInParameter.RBS_ELEC_CIRCUIT_NUMBER, "Circuit Number"),
            (BuiltInParameter.RBS_ELEC_VOLTAGE, "Voltage")
        };

        private static void CopyParametersToMetadata(Element elem, Dictionary<string, string> metadata, bool isLargeProject = false)
        {
            if (isLargeProject)
            {
                foreach (var (bp, key) in _fastEssentialBuiltInParams)
                {
                    try
                    {
                        Parameter? p = elem.get_Parameter(bp);
                        if (p == null || !p.HasValue) continue;
                        string val = p.AsValueString() ?? p.AsString() ?? string.Empty;
                        if (!string.IsNullOrEmpty(val) && val.Length < 250 && !metadata.ContainsKey(key))
                        {
                            metadata[key] = val.Replace("°", " deg");
                        }
                    }
                    catch { }
                }
                return;
            }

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

        private static readonly BuiltInParameter[] _levelParams =
        {
            BuiltInParameter.FAMILY_LEVEL_PARAM,
            BuiltInParameter.SCHEDULE_LEVEL_PARAM,
            BuiltInParameter.INSTANCE_REFERENCE_LEVEL_PARAM,
            BuiltInParameter.ROOM_LEVEL_ID
        };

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
            foreach (var bp in _levelParams)
            {
                var param = elem.get_Parameter(bp);
                if (param != null && param.HasValue)
                {
                    ElementId id = param.AsElementId();
                    if (id != null && id != ElementId.InvalidElementId && levelElevMap.ContainsKey(id.GetId()))
                    {
                        return id.GetId();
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
                BuiltInCategory.OST_Doors => "#CBD5E1",
                BuiltInCategory.OST_Windows => "#93C5FD",
                BuiltInCategory.OST_Floors => "#E2E8F0",
                BuiltInCategory.OST_Roofs => "#94A3B8",
                BuiltInCategory.OST_Columns or BuiltInCategory.OST_StructuralColumns => "#94A3B8",
                BuiltInCategory.OST_StructuralFraming or BuiltInCategory.OST_StructuralTruss => "#94A3B8",
                BuiltInCategory.OST_StructuralFoundation => "#94A3B8",
                BuiltInCategory.OST_StructConnections or BuiltInCategory.OST_StructuralStiffener => "#64748B",
                BuiltInCategory.OST_Rebar or BuiltInCategory.OST_AreaRein or BuiltInCategory.OST_PathRein or BuiltInCategory.OST_FabricReinforcement or BuiltInCategory.OST_Coupler or BuiltInCategory.OST_StructuralTendons => "#B45309",
                BuiltInCategory.OST_Furniture or BuiltInCategory.OST_FurnitureSystems => "#CBD5E1",
                BuiltInCategory.OST_PlumbingFixtures => "#CBD5E1",
                BuiltInCategory.OST_Casework => "#CBD5E1",
                BuiltInCategory.OST_Stairs or BuiltInCategory.OST_Ramps => "#CBD5E1",
                BuiltInCategory.OST_CurtainWallPanels => "#93C5FD",
                BuiltInCategory.OST_CurtainWallMullions => "#64748B",
                BuiltInCategory.OST_Planting => "#CBD5E1",
                RevitCompat.ToposolidCategory or BuiltInCategory.OST_Topography or BuiltInCategory.OST_Site or BuiltInCategory.OST_SiteProperty or BuiltInCategory.OST_BuildingPad => "#CBD5E1",
                BuiltInCategory.OST_PipeCurves or BuiltInCategory.OST_PipeFitting or BuiltInCategory.OST_PipeAccessory or BuiltInCategory.OST_FlexPipeCurves or BuiltInCategory.OST_PipeInsulations => "#0284C7",
                BuiltInCategory.OST_Sprinklers or BuiltInCategory.OST_FireAlarmDevices => "#EF4444",
                BuiltInCategory.OST_DuctCurves or BuiltInCategory.OST_DuctFitting or BuiltInCategory.OST_DuctAccessory or BuiltInCategory.OST_FlexDuctCurves or BuiltInCategory.OST_DuctInsulations => "#0EA5E9",
                BuiltInCategory.OST_DuctTerminal => "#38BDF8",
                BuiltInCategory.OST_CableTray or BuiltInCategory.OST_CableTrayFitting => "#B45309",
                BuiltInCategory.OST_Conduit or BuiltInCategory.OST_ConduitFitting => "#D97706",
                BuiltInCategory.OST_Wire => "#E11D48",
                BuiltInCategory.OST_ElectricalEquipment => "#EA580C",
                BuiltInCategory.OST_ElectricalFixtures => "#F97316",
                BuiltInCategory.OST_LightingFixtures => "#FACC15",
                BuiltInCategory.OST_LightingDevices => "#FBBF24",
                BuiltInCategory.OST_MechanicalEquipment => "#475569",
                BuiltInCategory.OST_CommunicationDevices or BuiltInCategory.OST_DataDevices or BuiltInCategory.OST_SecurityDevices or BuiltInCategory.OST_TelephoneDevices or BuiltInCategory.OST_NurseCallDevices => "#7C3AED",
                BuiltInCategory.OST_Roads or BuiltInCategory.OST_Parking => "#94A3B8",
                BuiltInCategory.OST_Fascia or BuiltInCategory.OST_Cornices or BuiltInCategory.OST_Reveals or BuiltInCategory.OST_Gutter or BuiltInCategory.OST_RoofSoffit or BuiltInCategory.OST_EdgeSlab => "#CBD5E1",
                BuiltInCategory.OST_SpecialityEquipment => "#CBD5E1",
                BuiltInCategory.OST_Entourage => "#CBD5E1",
                BuiltInCategory.OST_StairsRailing or BuiltInCategory.OST_StairsRailingBaluster or BuiltInCategory.OST_Railings => "#94A3B8",
                _ => "#CBD5E1"
            };
        }

        private static readonly Dictionary<long, string> _compoundLayerCache = new Dictionary<long, string>();

        private static void PopulateCompoundStructureMetadata(
            Document doc,
            Element elem,
            Dictionary<string, string> meta)
        {
            try
            {
                ElementType? elemType = null;
                CompoundStructure? cs = null;
                if (elem is Wall wall)
                {
                    elemType = wall.WallType;
                    cs = wall.WallType?.GetCompoundStructure();
                }
                else if (elem is Floor floor)
                {
                    elemType = floor.FloorType;
                    cs = floor.FloorType?.GetCompoundStructure();
                }
                else if (elem is RoofBase roof)
                {
                    elemType = roof.RoofType;
                    cs = roof.RoofType?.GetCompoundStructure();
                }
                if (elemType == null || cs == null) return;

                if (!string.IsNullOrWhiteSpace(elemType.Name) && !meta.ContainsKey("type_name"))
                {
                    meta["type_name"] = elemType.Name.Trim();
                }

                long typeId = elemType.Id.GetId();
                if (!_compoundLayerCache.TryGetValue(typeId, out string? encoded))
                {
                    var layers = cs.GetLayers();
                    if (layers != null && layers.Count > 0)
                    {
                        var inv = System.Globalization.CultureInfo.InvariantCulture;
                        var parts = new List<string>(layers.Count);
                        foreach (var layer in layers)
                        {
                            double thickMm = Math.Round(layer.Width * 304.8, 2);
                            string fn = layer.Function.ToString();
                            string matName = "Generic";
                            string hex = "#CBD5E1";
                            if (layer.MaterialId != ElementId.InvalidElementId &&
                                doc.GetElement(layer.MaterialId) is Material mat)
                            {
                                matName = (mat.Name ?? "Generic").Replace("|", "/").Replace(";", ",");
                                if (mat.Color != null && mat.Color.IsValid)
                                {
                                    hex = $"#{mat.Color.Red:X2}{mat.Color.Green:X2}{mat.Color.Blue:X2}";
                                }
                            }
                            parts.Add($"{fn}|{matName}|{thickMm.ToString(inv)}|{hex}");
                        }
                        encoded = string.Join(";", parts);
                    }
                    else
                    {
                        encoded = string.Empty;
                    }
                    _compoundLayerCache[typeId] = encoded;
                }

                if (!string.IsNullOrEmpty(encoded))
                {
                    meta["compound_layers"] = encoded;
                    try
                    {
                        meta["core_start_layer"] = cs.GetFirstCoreLayerIndex().ToString(System.Globalization.CultureInfo.InvariantCulture);
                        meta["core_end_layer"] = cs.GetLastCoreLayerIndex().ToString(System.Globalization.CultureInfo.InvariantCulture);
                    }
                    catch { }
                }
            }
            catch { }
        }

        private static void PopulateMepMetadata(
            Document doc,
            Element elem,
            BuiltInCategory bic,
            Dictionary<string, string> meta,
            bool isDefaultFallbackMaterial = false)
        {
            string? sysClass = elem.get_Parameter(BuiltInParameter.RBS_SYSTEM_CLASSIFICATION_PARAM)?.AsString();
            string? sysName = elem.get_Parameter(BuiltInParameter.RBS_SYSTEM_NAME_PARAM)?.AsString();
            string? sizeStr = elem.get_Parameter(BuiltInParameter.RBS_CALCULATED_SIZE)?.AsString();

            // Electrical tizimlar (CableTray, Conduit, Panel, Circuit, Lighting, Devices) uchun
            // Revit'da RBS_SYSTEM_* bo'sh bo'lgani uchun Service Type va ElectricalSystem o'qiladi.
            if (string.IsNullOrWhiteSpace(sysClass))
            {
                sysClass = elem.get_Parameter(BuiltInParameter.RBS_CTC_SERVICE_TYPE)?.AsString();
            }
            if (elem is MEPCurve mepCurveForSize && string.IsNullOrWhiteSpace(sizeStr))
            {
                try
                {
                    if (mepCurveForSize is CableTray)
                    {
                        double wMm = Math.Round(mepCurveForSize.Width * 304.8);
                        double hMm = Math.Round(mepCurveForSize.Height * 304.8);
                        if (wMm > 0 && hMm > 0) sizeStr = $"{wMm}x{hMm} mm";
                    }
                    else if (mepCurveForSize is Conduit)
                    {
                        double dMm = Math.Round(mepCurveForSize.Diameter * 304.8);
                        if (dMm > 0) sizeStr = $"Ø{dMm} mm";
                    }
                }
                catch { }
            }
            if (bic == BuiltInCategory.OST_ElectricalEquipment)
            {
                string? panelName = elem.get_Parameter(BuiltInParameter.RBS_ELEC_PANEL_NAME)?.AsString();
                if (string.IsNullOrWhiteSpace(sysName) && !string.IsNullOrWhiteSpace(panelName))
                    sysName = panelName;
                if (string.IsNullOrWhiteSpace(sysClass))
                    sysClass = "Power Distribution";
                string? distSys = elem.LookupParameter("Distribution System")?.AsValueString();
                if (!string.IsNullOrWhiteSpace(distSys) && !meta.ContainsKey("distribution_system"))
                    meta["distribution_system"] = distSys.Trim();
            }
            try
            {
                ElectricalSystem? elecSys = (elem as Wire)?.MEPSystem as ElectricalSystem;
                if (elecSys == null && elem is FamilyInstance elecFi)
                {
                    var systems = elecFi.MEPModel?.GetElectricalSystems();
                    if (systems != null)
                    {
                        foreach (ElectricalSystem es in systems)
                        {
                            elecSys = es;
                            break;
                        }
                    }
                }
                if (elecSys != null)
                {
                    if (string.IsNullOrWhiteSpace(sysClass))
                        sysClass = elecSys.SystemType.ToString();
                    string panel = elecSys.PanelName ?? string.Empty;
                    string circuit = elecSys.CircuitNumber ?? string.Empty;
                    if (string.IsNullOrWhiteSpace(sysName))
                    {
                        sysName = !string.IsNullOrWhiteSpace(panel) && !string.IsNullOrWhiteSpace(circuit)
                            ? $"{panel} / {circuit}"
                            : (!string.IsNullOrWhiteSpace(elecSys.Name) ? elecSys.Name : panel);
                    }
                    if (!string.IsNullOrWhiteSpace(circuit) && !meta.ContainsKey("circuit_number"))
                        meta["circuit_number"] = circuit;
                    if (!string.IsNullOrWhiteSpace(panel) && !meta.ContainsKey("panel_name"))
                        meta["panel_name"] = panel;
                    if (!string.IsNullOrWhiteSpace(elecSys.LoadName) && !meta.ContainsKey("load_name"))
                        meta["load_name"] = elecSys.LoadName;
                }
            }
            catch { }

            if (!string.IsNullOrWhiteSpace(sysClass))
                meta["mep_system_classification"] = sysClass.Trim();
            if (!string.IsNullOrWhiteSpace(sysName))
                meta["mep_system_name"] = sysName.Trim();
            if (!string.IsNullOrWhiteSpace(sizeStr))
                meta["mep_size"] = sizeStr.Trim();

            bool isEquipmentOrFixture =
                bic == BuiltInCategory.OST_MechanicalEquipment ||
                bic == BuiltInCategory.OST_PlumbingFixtures ||
                bic == BuiltInCategory.OST_ElectricalEquipment;
            string? mepColor = (isEquipmentOrFixture ? null : ResolveRevitMepSystemTypeColorHex(doc, elem))
                ?? ResolveMepSystemColorHex(sysClass, sysName, bic);
            if (!string.IsNullOrEmpty(mepColor))
            {
                // For MEP distribution elements (pipes, ducts, fittings, terminals),
                // Revit system color is authoritative so every element in a system
                // shares one consistent color across 2D and 3D.
                if (!isEquipmentOrFixture ||
                    isDefaultFallbackMaterial ||
                    !meta.TryGetValue("material_color", out var existingHex) ||
                    IsNeutralGreyHex(existingHex))
                {
                    meta["material_color"] = mepColor;
                }
            }
        }

        private static string? ResolveRevitMepSystemTypeColorHex(Document doc, Element elem)
        {
            try
            {
                MEPSystem? mepSys = (elem as MEPCurve)?.MEPSystem;
                if (mepSys == null && elem is FamilyInstance fi)
                {
                    var conns = fi.MEPModel?.ConnectorManager?.Connectors;
                    if (conns != null)
                    {
                        foreach (Connector c in conns)
                        {
                            if (c?.MEPSystem != null)
                            {
                                mepSys = c.MEPSystem;
                                break;
                            }
                        }
                    }
                }
                if (mepSys == null) return null;

                if (doc.GetElement(mepSys.GetTypeId()) is MEPSystemType sysType)
                {
                    if (sysType.LineColor != null && sysType.LineColor.IsValid)
                    {
                        string lineHex = $"#{sysType.LineColor.Red:X2}{sysType.LineColor.Green:X2}{sysType.LineColor.Blue:X2}";
                        if (!IsNeutralGreyHex(lineHex)) return lineHex;
                    }
                    if (sysType.MaterialId != null && sysType.MaterialId != ElementId.InvalidElementId &&
                        doc.GetElement(sysType.MaterialId) is Material sysMat && sysMat.Color != null && sysMat.Color.IsValid)
                    {
                        string matHex = $"#{sysMat.Color.Red:X2}{sysMat.Color.Green:X2}{sysMat.Color.Blue:X2}";
                        if (!IsNeutralGreyHex(matHex)) return matHex;
                    }
                }
            }
            catch { }
            return null;
        }

        private static bool IsNeutralGreyHex(string? hex)
        {
            if (string.IsNullOrWhiteSpace(hex)) return true;
            string clean = hex.Trim().TrimStart('#');
            if (clean.Length < 6) return true;
            if (!int.TryParse(clean.Substring(0, 2), System.Globalization.NumberStyles.HexNumber, null, out int r) ||
                !int.TryParse(clean.Substring(2, 2), System.Globalization.NumberStyles.HexNumber, null, out int g) ||
                !int.TryParse(clean.Substring(4, 2), System.Globalization.NumberStyles.HexNumber, null, out int b))
            {
                return true;
            }
            return Math.Abs(r - g) < 14 && Math.Abs(g - b) < 14 && Math.Abs(r - b) < 14;
        }

        private static string? ResolveMepSystemColorHex(string? sysClass, string? sysName, BuiltInCategory bic)
        {
            string token = $"{sysClass ?? ""} {sysName ?? ""}".Trim().ToLowerInvariant();
            if (!string.IsNullOrEmpty(token))
            {
                if (token.Contains("hot water") || token.Contains("dhw") || token.Contains("gvs") || token.Contains("гвс") || token.Contains("горяч")) return "#DC2626";
                if (token.Contains("cold water") || token.Contains("dcw") || token.Contains("hvs") || token.Contains("хвс") || token.Contains("холод")) return "#0284C7";
                if (token.Contains("vent") || token.Contains("вытяж") && token.Contains("фан")) return "#84CC16";
                if (token.Contains("storm") || token.Contains("drain") || token.Contains("дренаж") || token.Contains("ливн")) return "#0D9488";
                if (token.Contains("sanitary") || token.Contains("waste") || token.Contains("sewer") || token.Contains("канализ")) return "#15803D";
                if (token.Contains("fire") || token.Contains("sprinkler") || token.Contains("пожар")) return "#EF4444";
                if (token.Contains("hydronic return") || token.Contains("chw return") || token.Contains("обрат")) return "#2563EB";
                if (token.Contains("hydronic") || token.Contains("heating") || token.Contains("отоп") || token.Contains("тепл")) return "#EA580C";
                if (token.Contains("outside") || token.Contains("fresh")) return "#10B981";
                if (token.Contains("supply air") || token.Contains("приточ")) return "#0EA5E9";
                if (token.Contains("return air") || token.Contains("рецирк")) return "#8B5CF6";
                if (token.Contains("exhaust air") || token.Contains("вытяж") || token.Contains("дымоудал")) return "#F59E0B";
                if (token.Contains("data") || token.Contains("comm") || token.Contains("security") || token.Contains("tele") || token.Contains("nurse") || token.Contains("low voltage")) return "#7C3AED";
                if (token.Contains("fire") || token.Contains("sprinkler") || token.Contains("пожар")) return "#EF4444";
                if (token.Contains("emergency") || token.Contains("авар")) return "#DC2626";
                if (token.Contains("lighting") || token.Contains("освещ")) return "#FACC15";
                if (token.Contains("cable tray") || token.Contains("лоток")) return "#B45309";
                if (token.Contains("conduit") || token.Contains("гофр")) return "#D97706";
                if (token.Contains("power") || token.Contains("elec") || token.Contains("panel") || token.Contains("circuit") || token.Contains("силов") || token.Contains("электр")) return "#EA580C";
            }
            return bic switch
            {
                BuiltInCategory.OST_PipeCurves or BuiltInCategory.OST_PipeFitting or BuiltInCategory.OST_PipeAccessory or BuiltInCategory.OST_FlexPipeCurves or BuiltInCategory.OST_PipeInsulations => "#0284C7",
                BuiltInCategory.OST_PlumbingFixtures => "#94A3B8",
                BuiltInCategory.OST_Sprinklers or BuiltInCategory.OST_FireAlarmDevices => "#EF4444",
                BuiltInCategory.OST_DuctCurves or BuiltInCategory.OST_DuctFitting or BuiltInCategory.OST_DuctAccessory or BuiltInCategory.OST_FlexDuctCurves or BuiltInCategory.OST_DuctInsulations => "#0EA5E9",
                BuiltInCategory.OST_DuctTerminal => "#38BDF8",
                BuiltInCategory.OST_MechanicalEquipment => "#475569",
                BuiltInCategory.OST_CableTray or BuiltInCategory.OST_CableTrayFitting => "#B45309",
                BuiltInCategory.OST_Conduit or BuiltInCategory.OST_ConduitFitting => "#D97706",
                BuiltInCategory.OST_Wire => "#E11D48",
                BuiltInCategory.OST_ElectricalEquipment => "#EA580C",
                BuiltInCategory.OST_ElectricalFixtures => "#F97316",
                BuiltInCategory.OST_LightingFixtures => "#FACC15",
                BuiltInCategory.OST_LightingDevices => "#FBBF24",
                BuiltInCategory.OST_CommunicationDevices or BuiltInCategory.OST_DataDevices or BuiltInCategory.OST_SecurityDevices or BuiltInCategory.OST_TelephoneDevices or BuiltInCategory.OST_NurseCallDevices => "#7C3AED",
                _ => null
            };
        }
    }
}
