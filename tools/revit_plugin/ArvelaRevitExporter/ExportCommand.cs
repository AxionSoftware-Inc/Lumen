using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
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
                var exportOptions = new ExportDisciplineOptions { IncludeLinkedModels = false };
                if (!isAuto)
                {
                    var allLinks = new FilteredElementCollector(doc)
                        .OfClass(typeof(RevitLinkInstance))
                        .Cast<RevitLinkInstance>()
                        .ToList();
                    var loadedLinkNames = new List<string>();
                    var unloadedLinkNames = new List<string>();
                    foreach (var l in allLinks)
                    {
                        Document? ld = null;
                        try { ld = l.GetLinkDocument(); } catch { }
                        if (ld != null)
                            loadedLinkNames.Add(ld.Title);
                        else
                            unloadedLinkNames.Add(l.Name);
                    }
                    int linkCount = loadedLinkNames.Count;
                    if (linkCount > 0 || unloadedLinkNames.Count > 0)
                    {
                        string unloadedNote = unloadedLinkNames.Count > 0
                            ? $"\n\nDIQQAT — {unloadedLinkNames.Count} ta link yuklanmagan (Unloaded), ular eksportga kirmaydi:\n• " +
                              string.Join("\n• ", unloadedLinkNames) +
                              "\n(Revit → Manage Links orqali Reload qiling)"
                            : string.Empty;
                        var linkPrompt = new TaskDialog("Arvela BIM — Bog'langan modellar")
                        {
                            MainInstruction = $"Yuklangan linklar: {linkCount} ta" +
                                (unloadedLinkNames.Count > 0 ? $" (Yuklanmagan: {unloadedLinkNames.Count} ta)" : string.Empty),
                            MainContent = (loadedLinkNames.Count > 0
                                ? "Yuklangan modellar:\n• " + string.Join("\n• ", loadedLinkNames)
                                : "Hech qanday link yuklanmagan.") +
                                unloadedNote +
                                "\n\nBog'langan modellarni qanday eksport qilishni xohlaysiz?",
                            CommonButtons = TaskDialogCommonButtons.No
                        };
                        linkPrompt.AddCommandLink(
                            TaskDialogCommandLinkId.CommandLink1,
                            "Tez bino foni (Tavsiya etiladi)",
                            "Faqat devor, pol, tom, eshik va derazalar — tez eksport, shaffof va tahrirlanmaydigan.");
                        linkPrompt.AddCommandLink(
                            TaskDialogCommandLinkId.CommandLink2,
                            "To'liq bog'langan modellar",
                            "Barcha elementlar bilan to'liq eksport (sekinroq bo'lishi mumkin).");
                        linkPrompt.DefaultButton = TaskDialogResult.CommandLink1;
                        var linkRes = linkPrompt.Show();
                        if (linkRes == TaskDialogResult.CommandLink1)
                        {
                            exportOptions.IncludeLinkedModels = true;
                            exportOptions.FastLinkedArchitectureContext = true;
                            exportOptions.OnlyArchitecturalLinks = true;
                        }
                        else if (linkRes == TaskDialogResult.CommandLink2)
                        {
                            exportOptions.IncludeLinkedModels = true;
                            exportOptions.FastLinkedArchitectureContext = false;
                        }
                        else
                        {
                            exportOptions.IncludeLinkedModels = false;
                        }
                    }
                }

                ConversionSummary summary;
                using (var fs = new FileStream(targetPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536))
                {
                    if (targetPath.EndsWith(".tec", StringComparison.OrdinalIgnoreCase))
                    {
                        summary = RevitModelConverter.ExportTecPackage(doc, fs, exportOptions);
                    }
                    else if (targetPath.EndsWith(".bin", StringComparison.OrdinalIgnoreCase))
                    {
                        // GZip orqali siqilgan ixcham ikkilik oqim (Wi-Fi uzatish hajmi bilan bir xil tez va ixcham)
                        using (var gz = new GZipStream(fs, CompressionLevel.Fastest, leaveOpen: true))
                        {
                            summary = RevitModelConverter.ExportBinaryDocument(doc, gz, exportOptions);
                        }
                    }
                    else
                    {
                        summary = RevitModelConverter.ExportDocument(doc, fs, exportOptions);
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
