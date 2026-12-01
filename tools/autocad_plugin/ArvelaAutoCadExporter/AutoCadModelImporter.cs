using System;
using System.Collections.Generic;
using System.Text.Json;
using Autodesk.AutoCAD.Colors;
using Autodesk.AutoCAD.DatabaseServices;
using Autodesk.AutoCAD.Geometry;
using ArvelaRevitExporter;

namespace ArvelaAutoCadExporter
{
    public sealed class AutoCadImportSummary
    {
        public int CreatedCount { get; set; }
    }

    /// <summary>
    /// Imports an Arvela RenderScene JSON payload pulled from the tablet back into
    /// AutoCAD ModelSpace on dedicated ARVELA_* layers, scaled to active Insunits.
    /// </summary>
    public static class AutoCadModelImporter
    {
        public static AutoCadImportSummary ImportJsonIntoDatabase(Database db, string json)
        {
            var summary = new AutoCadImportSummary();
            var scene = JsonSerializer.Deserialize<ArvelaScene>(json);
            if (scene == null || scene.Objects == null || scene.Objects.Count == 0)
            {
                return summary;
            }

            double metersToDrawing = 1.0 / AutoCadModelConverter.UnitScaleToMeters(db.Insunits);

            using (Transaction tr = db.TransactionManager.StartTransaction())
            {
                var bt = (BlockTable)tr.GetObject(db.BlockTableId, OpenMode.ForRead);
                var ms = (BlockTableRecord)tr.GetObject(bt[BlockTableRecord.ModelSpace], OpenMode.ForWrite);
                var lt = (LayerTable)tr.GetObject(db.LayerTableId, OpenMode.ForWrite);

                foreach (var obj in scene.Objects)
                {
                    if (obj.Mesh == null || obj.Mesh.Positions == null || obj.Mesh.Positions.Count < 9)
                        continue;

                    string layerName = EnsureLayer(tr, lt, $"ARVELA_{obj.Kind.ToUpperInvariant()}");
                    var polyMesh = new PolyFaceMesh { Layer = layerName };
                    ms.AppendEntity(polyMesh);
                    tr.AddNewlyCreatedDBObject(polyMesh, true);

                    var pos = obj.Mesh.Positions;
                    for (int i = 0; i + 2 < pos.Count; i += 3)
                    {
                        var v = new PolyFaceMeshVertex(new Point3d(
                            pos[i] * metersToDrawing,
                            pos[i + 1] * metersToDrawing,
                            pos[i + 2] * metersToDrawing));
                        polyMesh.AppendVertex(v);
                        tr.AddNewlyCreatedDBObject(v, true);
                    }

                    var inds = obj.Mesh.Indices;
                    if (inds != null)
                    {
                        for (int i = 0; i + 2 < inds.Count; i += 3)
                        {
                            var face = new FaceRecord(
                                (short)(inds[i] + 1),
                                (short)(inds[i + 1] + 1),
                                (short)(inds[i + 2] + 1),
                                0);
                            polyMesh.AppendFaceRecord(face);
                            tr.AddNewlyCreatedDBObject(face, true);
                        }
                    }

                    summary.CreatedCount++;
                }

                tr.Commit();
            }

            return summary;
        }

        private static string EnsureLayer(Transaction tr, LayerTable lt, string name)
        {
            if (lt.Has(name)) return name;
            var ltr = new LayerTableRecord
            {
                Name = name,
                Color = Color.FromColorIndex(ColorMethod.ByAci, 7),
            };
            lt.Add(ltr);
            tr.AddNewlyCreatedDBObject(ltr, true);
            return name;
        }
    }
}
