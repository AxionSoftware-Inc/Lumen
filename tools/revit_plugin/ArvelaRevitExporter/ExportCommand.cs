using System;
using System.IO;
using System.IO.Compression;
using Autodesk.Revit.Attributes;
using Autodesk.Revit.DB;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    [Transaction(TransactionMode.ReadOnly)]
    public class ExportCommand : IExternalCommand
    {
        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            UIDocument uiDoc = commandData.Application.ActiveUIDocument;
            if (uiDoc == null || uiDoc.Document == null)
            {
                TaskDialog.Show("Arvela BIM", "Iltimos, avval Revitda loyihani oching.");
                return Result.Cancelled;
            }

            Document doc = uiDoc.Document;

            string? autoPath = Environment.GetEnvironmentVariable("ARVELA_EXPORT_PATH");
            string targetPath;
            bool isAuto = !string.IsNullOrWhiteSpace(autoPath);

            if (isAuto)
            {
                targetPath = autoPath!;
            }
            else
            {
                var saveDialog = new Microsoft.Win32.SaveFileDialog
                {
                    Title = "Arvela BIM loyihasini saqlash",
                    Filter = "Arvela Binary (*.tbe.bin)|*.tbe.bin|Arvela Loyiha Paketi (*.tec)|*.tec|Arvela BIM JSON (*.tbe.json)|*.tbe.json|BIM JSON (*.json)|*.json",
                    FileName = Path.GetFileNameWithoutExtension(doc.Title) + ".tbe.bin",
                    DefaultExt = ".tbe.bin"
                };

                bool? dialogResult = saveDialog.ShowDialog();
                if (dialogResult != true)
                {
                    return Result.Cancelled;
                }

                targetPath = saveDialog.FileName;
            }

            try
            {
                ConversionSummary summary;
                using (var fs = new FileStream(targetPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536))
                {
                    if (targetPath.EndsWith(".tec", StringComparison.OrdinalIgnoreCase))
                    {
                        summary = RevitModelConverter.ExportTecPackage(doc, fs);
                    }
                    else if (targetPath.EndsWith(".bin", StringComparison.OrdinalIgnoreCase))
                    {
                        // GZip orqali siqilgan ixcham ikkilik oqim (Wi-Fi uzatish hajmi bilan bir xil ixcham)
                        using (var gz = new GZipStream(fs, CompressionLevel.Optimal, leaveOpen: true))
                        {
                            summary = RevitModelConverter.ExportBinaryDocument(doc, gz);
                        }
                    }
                    else
                    {
                        summary = RevitModelConverter.ExportDocument(doc, fs);
                    }
                }

                long fileSizeBytes = new FileInfo(targetPath).Length;
                double sizeMb = Math.Round(fileSizeBytes / (1024.0 * 1024.0), 2);

                if (!isAuto)
                {
                    TaskDialog.Show(
                        "Arvela BIM",
                        $"Muvaffaqiyatli eksport qilindi!\n\n" +
                        $"• Obyektlar soni: {summary.ObjectCount}\n" +
                        $"• 3D Poligonlar (Triangles): {summary.TotalTriangles:N0}\n" +
                        $"• Qavatlar/Darajalar: {summary.LevelCount}\n" +
                        $"• Fayl hajmi: {sizeMb} MB\n" +
                        $"• Saqlangan joy: {targetPath}\n\n" +
                        "Ushbu ixcham fayl planshet ilovasida to'liq va bir zumda ochiladi."
                    );
                }

                return Result.Succeeded;
            }
            catch (Exception ex)
            {
                message = ex.Message + "\n" + ex.StackTrace;
                TaskDialog.Show("Arvela Eksport Xatolik", "Eksportda xatolik yuz berdi: " + ex.Message);
                return Result.Failed;
            }
        }
    }
}
