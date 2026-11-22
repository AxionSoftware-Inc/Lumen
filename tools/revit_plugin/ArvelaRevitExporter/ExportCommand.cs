using System;
using System.Collections.Generic;
using System.IO;
using System.Text.Encodings.Web;
using System.Text.Json;
using Autodesk.Revit.Attributes;
using Autodesk.Revit.DB;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    [Transaction(TransactionMode.ReadOnly)]
    public class ExportCommand : IExternalCommand
    {
        private const double FeetToMeters = 0.3048;

        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            UIDocument uiDoc = commandData.Application.ActiveUIDocument;
            if (uiDoc == null || uiDoc.Document == null)
            {
                TaskDialog.Show("Arvela BIM", "Iltimos, avval Revitda biron loyihani oching.");
                return Result.Cancelled;
            }

            Document doc = uiDoc.Document;

            // 1. Faylni qayerga saqlashni so'rash
            var saveDialog = new Microsoft.Win32.SaveFileDialog
            {
                Title = "Arvela BIM loyihasini saqlash",
                Filter = "Arvela BIM loyihasi (*.json)|*.json|Arvela fayli (*.arvela)|*.arvela",
                FileName = Path.GetFileNameWithoutExtension(doc.Title) + ".json",
                DefaultExt = ".json"
            };

            bool? dialogResult = saveDialog.ShowDialog();
            if (dialogResult != true)
            {
                return Result.Cancelled;
            }

            string targetPath = saveDialog.FileName;

            try
            {
                var scene = new ArvelaScene();
                var globalMin = new ArvelaPoint(double.MaxValue, double.MaxValue, double.MaxValue);
                var globalMax = new ArvelaPoint(double.MinValue, double.MinValue, double.MinValue);

                // 2. Darajalar (Levels) yig'ish
                var levelCollector = new FilteredElementCollector(doc).OfClass(typeof(Level));
                var levelMap = new Dictionary<ElementId, int>();

                foreach (Level lvl in levelCollector)
                {
                    int lvlId = (int)lvl.Id.Value;
                    double elevMeters = lvl.Elevation * FeetToMeters;
                    levelMap[lvl.Id] = lvlId;

                    scene.Levels.Add(new ArvelaLevel
                    {
                        Id = lvlId,
                        Name = lvl.Name,
                        Elevation = Math.Round(elevMeters, 4)
                    });
                }

                // 3. Modeldagi elementlarni yig'ish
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
                    BuiltInCategory.OST_GenericModel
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

                int totalVertices = 0;
                int totalIndices = 0;

                foreach (Element elem in elementCollector)
                {
                    if (elem.Category == null) continue;

                    string kind = MapCategoryToKind(elem.Category.BuiltInCategory);
                    int? levelId = null;
                    if (elem.LevelId != null && levelMap.TryGetValue(elem.LevelId, out int mappedLevelId))
                    {
                        levelId = mappedLevelId;
                    }

                    // Metadata yig'ish
                    var metadata = new Dictionary<string, object?>();
                    metadata["name"] = elem.Name;
                    metadata["category"] = elem.Category.Name;

                    ElementType? elemType = doc.GetElement(elem.GetTypeId()) as ElementType;
                    if (elemType != null)
                    {
                        metadata["family_name"] = elemType.FamilyName;
                        metadata["type_name"] = elemType.Name;
                    }

                    foreach (Parameter param in elem.Parameters)
                    {
                        if (param.HasValue && !string.IsNullOrWhiteSpace(param.Definition.Name))
                        {
                            string val = param.AsValueString() ?? param.AsString() ?? string.Empty;
                            if (!string.IsNullOrEmpty(val) && val.Length < 120 && !metadata.ContainsKey(param.Definition.Name))
                            {
                                metadata[param.Definition.Name] = val;
                            }
                        }
                    }

                    // Geometriya ekstraksiya qilish
                    GeometryElement geomElem = elem.get_Geometry(geomOptions);
                    if (geomElem == null) continue;

                    var mesh = new ArvelaMesh();
                    var featureEdges = new List<ArvelaFeatureEdge>();
                    var elemMin = new ArvelaPoint(double.MaxValue, double.MaxValue, double.MaxValue);
                    var elemMax = new ArvelaPoint(double.MinValue, double.MinValue, double.MinValue);

                    ExtractGeometry(geomElem, Transform.Identity, mesh, featureEdges, elemMin, elemMax);

                    if (mesh.Positions.Count == 0) continue;

                    // Global bounds yangilash
                    globalMin.X = Math.Min(globalMin.X, elemMin.X);
                    globalMin.Y = Math.Min(globalMin.Y, elemMin.Y);
                    globalMin.Z = Math.Min(globalMin.Z, elemMin.Z);

                    globalMax.X = Math.Max(globalMax.X, elemMax.X);
                    globalMax.Y = Math.Max(globalMax.Y, elemMax.Y);
                    globalMax.Z = Math.Max(globalMax.Z, elemMax.Z);

                    totalVertices += mesh.Positions.Count / 3;
                    totalIndices += mesh.Indices.Count;

                    var arvelaObj = new ArvelaObject
                    {
                        ElementId = elem.Id.Value,
                        Kind = kind,
                        LevelId = levelId,
                        MaterialCategory = elem.Category.Name,
                        Metadata = metadata,
                        Bounds = new ArvelaBounds
                        {
                            Min = elemMin,
                            Max = elemMax
                        },
                        Mesh = mesh,
                        FeatureEdges = featureEdges
                    };

                    scene.Objects.Add(arvelaObj);
                }

                // Scene umumiy ko'rsatkichlari
                scene.ObjectCount = scene.Objects.Count;
                scene.VertexCount = totalVertices;
                scene.IndexCount = totalIndices;
                scene.Bounds = new ArvelaBounds
                {
                    Min = globalMin.X == double.MaxValue ? new ArvelaPoint(0, 0, 0) : globalMin,
                    Max = globalMax.X == double.MinValue ? new ArvelaPoint(0, 0, 0) : globalMax
                };

                // JSON saqlash
                var jsonOptions = new JsonSerializerOptions
                {
                    WriteIndented = false,
                    Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping
                };

                string jsonString = JsonSerializer.Serialize(scene, jsonOptions);
                File.WriteAllText(targetPath, jsonString);

                // Planshet uchun avtomatik nusxa
                try
                {
                    File.WriteAllText(@"D:\BIM-Mobile\latest_revit_export.json", jsonString);
                }
                catch { }

                TaskDialog.Show(
                    "Arvela BIM",
                    $"Muvaffaqiyatli eksport qilindi!\n\n" +
                    $"• Obyektlar soni: {scene.ObjectCount}\n" +
                    $"• 3D Poligonlar: {totalIndices / 3}\n" +
                    $"• Darajalar: {scene.Levels.Count}\n" +
                    $"• Saqlangan joy: {targetPath}\n\n" +
                    "Endi ushbu faylni Arvela BIM dasturida to'g'ridan-to'g'ri ochishingiz mumkin."
                );

                return Result.Succeeded;
            }
            catch (Exception ex)
            {
                message = ex.Message + "\n" + ex.StackTrace;
                TaskDialog.Show("Arvela Eksport Xatolik", "Xatolik yuz berdi: " + ex.Message);
                return Result.Failed;
            }
        }

        private void ExtractGeometry(
            GeometryElement geomElem,
            Transform transform,
            ArvelaMesh mesh,
            List<ArvelaFeatureEdge> featureEdges,
            ArvelaPoint min,
            ArvelaPoint max)
        {
            foreach (GeometryObject geomObj in geomElem)
            {
                if (geomObj is Solid solid && solid.Volume > 1e-6)
                {
                    ExtractSolid(solid, transform, mesh, featureEdges, min, max);
                }
                else if (geomObj is GeometryInstance instance)
                {
                    Transform nextTransform = transform.Multiply(instance.Transform);
                    GeometryElement instGeom = instance.GetInstanceGeometry();
                    if (instGeom != null)
                    {
                        ExtractGeometry(instGeom, nextTransform, mesh, featureEdges, min, max);
                    }
                }
            }
        }

        private void ExtractSolid(
            Solid solid,
            Transform transform,
            ArvelaMesh mesh,
            List<ArvelaFeatureEdge> featureEdges,
            ArvelaPoint min,
            ArvelaPoint max)
        {
            foreach (Face face in solid.Faces)
            {
                Mesh revitMesh = face.Triangulate();
                if (revitMesh == null) continue;

                int baseIndex = mesh.Positions.Count / 3;

                // Nuqtalar (Vertices)
                for (int i = 0; i < revitMesh.Vertices.Count; i++)
                {
                    XYZ origPt = revitMesh.Vertices[i];
                    XYZ pt = transform.OfPoint(origPt);
                    double mx = pt.X * FeetToMeters;
                    double my = pt.Y * FeetToMeters;
                    double mz = pt.Z * FeetToMeters;

                    mesh.Positions.Add(Math.Round(mx, 4));
                    mesh.Positions.Add(Math.Round(my, 4));
                    mesh.Positions.Add(Math.Round(mz, 4));

                    min.X = Math.Min(min.X, mx);
                    min.Y = Math.Min(min.Y, my);
                    min.Z = Math.Min(min.Z, mz);

                    max.X = Math.Max(max.X, mx);
                    max.Y = Math.Max(max.Y, my);
                    max.Z = Math.Max(max.Z, mz);

                    // Normal vector (face normal)
                    UV uv = face.Project(origPt)?.UVPoint ?? new UV(0, 0);
                    XYZ norm = transform.OfVector(face.ComputeNormal(uv)).Normalize();
                    mesh.Normals.Add(Math.Round(norm.X, 3));
                    mesh.Normals.Add(Math.Round(norm.Y, 3));
                    mesh.Normals.Add(Math.Round(norm.Z, 3));
                }

                // Indekslar (Triangles)
                for (int i = 0; i < revitMesh.NumTriangles; i++)
                {
                    MeshTriangle tri = revitMesh.get_Triangle(i);
                    mesh.Indices.Add(baseIndex + (int)tri.get_Index(0));
                    mesh.Indices.Add(baseIndex + (int)tri.get_Index(1));
                    mesh.Indices.Add(baseIndex + (int)tri.get_Index(2));
                }
            }

            // Qirralar (Feature edges)
            foreach (Edge edge in solid.Edges)
            {
                IList<XYZ> edgePoints = edge.Tessellate();
                if (edgePoints != null && edgePoints.Count >= 2)
                {
                    for (int i = 0; i < edgePoints.Count - 1; i++)
                    {
                        XYZ p1 = transform.OfPoint(edgePoints[i]);
                        XYZ p2 = transform.OfPoint(edgePoints[i + 1]);

                        featureEdges.Add(new ArvelaFeatureEdge
                        {
                            Start = new ArvelaPoint(
                                Math.Round(p1.X * FeetToMeters, 4),
                                Math.Round(p1.Y * FeetToMeters, 4),
                                Math.Round(p1.Z * FeetToMeters, 4)),
                            End = new ArvelaPoint(
                                Math.Round(p2.X * FeetToMeters, 4),
                                Math.Round(p2.Y * FeetToMeters, 4),
                                Math.Round(p2.Z * FeetToMeters, 4))
                        });
                    }
                }
            }
        }

        private string MapCategoryToKind(BuiltInCategory category)
        {
            return category switch
            {
                BuiltInCategory.OST_Walls => "wall",
                BuiltInCategory.OST_Doors => "door",
                BuiltInCategory.OST_Windows => "window",
                BuiltInCategory.OST_Floors => "floor",
                BuiltInCategory.OST_Roofs => "roof",
                BuiltInCategory.OST_Columns or BuiltInCategory.OST_StructuralColumns => "column",
                BuiltInCategory.OST_StructuralFraming => "beam",
                BuiltInCategory.OST_Furniture or BuiltInCategory.OST_FurnitureSystems => "furniture",
                BuiltInCategory.OST_PlumbingFixtures => "fixture",
                BuiltInCategory.OST_Casework => "casework",
                BuiltInCategory.OST_Stairs => "stair",
                _ => "generic"
            };
        }
    }
}
