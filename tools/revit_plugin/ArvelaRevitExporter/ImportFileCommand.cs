using System;
using System.IO;
using System.IO.Compression;
using Autodesk.Revit.Attributes;
using Autodesk.Revit.DB;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    [Transaction(TransactionMode.Manual)]
    public class ImportFileCommand : IExternalCommand
    {
        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            UIDocument uiDoc = commandData.Application.ActiveUIDocument;
            if (uiDoc == null || uiDoc.Document == null)
            {
                TaskDialog.Show("Arvela BIM", "Iltimos, avval Revitda loyihani oching yoki yangi loyiha yarating.");
                return Result.Cancelled;
            }

            Document doc = uiDoc.Document;

            var openDialog = new Microsoft.Win32.OpenFileDialog
            {
                Title = "Arvela BIM loyihasini ochish",
                Filter = "Arvela loyihalari (*.tbe.bin;*.tec)|*.tbe.bin;*.tec|Arvela Binary (*.tbe.bin)|*.tbe.bin|Arvela Loyiha Paketi (*.tec)|*.tec|Barcha fayllar (*.*)|*.*",
                DefaultExt = ".tbe.bin"
            };

            bool? dialogResult = openDialog.ShowDialog();
            if (dialogResult != true) return Result.Cancelled;

            string targetPath = openDialog.FileName;

            try
            {
                BinaryProjectDocument project;
                using (var fs = new FileStream(targetPath, FileMode.Open, FileAccess.Read, FileShare.Read))
                {
                    byte[] header = new byte[4];
                    int readBytes = fs.Read(header, 0, 4);
                    fs.Position = 0;

                    // 1. ZIP / .tec package tekshirish (PK\x03\x04)
                    if (readBytes >= 4 && header[0] == 0x50 && header[1] == 0x4b && header[2] == 0x03 && header[3] == 0x04)
                    {
                        using var zip = new ZipArchive(fs, ZipArchiveMode.Read);
                        var entry = zip.GetEntry("model.tbe.bin");
                        if (entry == null) throw new InvalidOperationException("ZIP paketida model.tbe.bin topilmadi.");
                        using var entryStream = entry.Open();
                        using var memStream = new MemoryStream();
                        entryStream.CopyTo(memStream);
                        memStream.Position = 0;
                        if (memStream.Length >= 2)
                        {
                            byte[] subHeader = new byte[2];
                            memStream.Read(subHeader, 0, 2);
                            memStream.Position = 0;
                            if (subHeader[0] == 0x1f && subHeader[1] == 0x8b)
                            {
                                using var gz = new GZipStream(memStream, CompressionMode.Decompress);
                                project = ArvelaBinaryReader.Read(gz);
                            }
                            else
                            {
                                project = ArvelaBinaryReader.Read(memStream);
                            }
                        }
                        else
                        {
                            project = ArvelaBinaryReader.Read(memStream);
                        }
                    }
                    // 2. Gzip tekshirish (0x1f, 0x8b)
                    else if (readBytes >= 2 && header[0] == 0x1f && header[1] == 0x8b)
                    {
                        using var gz = new GZipStream(fs, CompressionMode.Decompress);
                        project = ArvelaBinaryReader.Read(gz);
                    }
                    // 3. Xom TBEB binary
                    else
                    {
                        project = ArvelaBinaryReader.Read(fs);
                    }
                }

                var importSummary = RevitModelImporter.ImportProject(doc, project);
                string warnings = importSummary.Messages.Count == 0 ? string.Empty :
                    "\n\nOgohlantirishlar (" + importSummary.Messages.Count + "):\n" +
                    string.Join("\n", importSummary.Messages.GetRange(0, Math.Min(5, importSummary.Messages.Count)));

                TaskDialog.Show(
                    "Kanso BIM — Ikki Tomonlama Import",
                    $"Fayldan loyiha muvaffaqiyatli import qilindi!\n\n" +
                    $"• Yangi parametrik BIM elementlar: {importSummary.CreatedNativeCount} ta " +
                    $"(Devor: {importSummary.CreatedNativeWalls}, Pol: {importSummary.CreatedNativeFloors}, " +
                    $"Eshik/Deraza: {importSummary.CreatedNativeOpenings}, Ustun: {importSummary.CreatedNativeColumns}, " +
                    $"MEP: {importSummary.CreatedNativeMepCurves}, Family: {importSummary.CreatedNativeFamilies}, " +
                    $"Sheet: {importSummary.CreatedSheets})\n" +
                    $"• Yangilangan elementlar (Diff Update): {importSummary.UpdatedElements} ta\n" +
                    $"• O'chirilgan elementlar: {importSummary.DeletedElements} ta\n" +
                    $"• DirectShape fallback: {importSummary.CreatedDirectShapes} ta\n" +
                    $"• O'zgarishsiz moslandi: {importSummary.ExistingMatched} ta\n" +
                    $"• Qavatlar: {importSummary.LevelCount} ta\n" +
                    $"• Loyiha nomi: {project.ProjectName}\n" +
                    $"• Fayl: {targetPath}" + warnings
                );

                return Result.Succeeded;
            }
            catch (Exception ex)
            {
                TaskDialog.Show("Arvela Import Xatosi", $"Faylni o'qishda xatolik yuz berdi:\n{ex.Message}");
                return Result.Failed;
            }
        }
    }
}
