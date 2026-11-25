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
                Filter = "Arvela Binary (*.tbe.bin)|*.tbe.bin|Barcha fayllar (*.*)|*.*",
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
                    // Gzip tekshirish
                    byte[] header = new byte[2];
                    fs.Read(header, 0, 2);
                    fs.Position = 0;

                    if (header[0] == 0x1f && header[1] == 0x8b)
                    {
                        using var gz = new GZipStream(fs, CompressionMode.Decompress);
                        project = ArvelaBinaryReader.Read(gz);
                    }
                    else
                    {
                        project = ArvelaBinaryReader.Read(fs);
                    }
                }

                var importSummary = RevitModelImporter.ImportProject(doc, project);

                TaskDialog.Show(
                    "Arvela BIM — Ikki Tomonlama Import",
                    $"Fayldan loyiha muvaffaqiyatli import qilindi! 🎉\n\n" +
                    $"• Yangi parametrik devorlar (Revit Wall): {importSummary.CreatedNativeWalls} ta\n" +
                    $"• 3D elementlar (DirectShape): {importSummary.CreatedDirectShapes} ta\n" +
                    $"• Mavjud elementlar (Dublikatsiz moslandi): {importSummary.ExistingMatched} ta\n" +
                    $"• Qavatlar: {importSummary.LevelCount} ta\n" +
                    $"• Loyiha nomi: {project.ProjectName}\n" +
                    $"• Fayl: {targetPath}"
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
