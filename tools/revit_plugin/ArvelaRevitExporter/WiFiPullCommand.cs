using System;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using Autodesk.Revit.Attributes;
using Autodesk.Revit.DB;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    [Transaction(TransactionMode.Manual)]
    public class WiFiPullCommand : IExternalCommand
    {
        private const int DefaultPort = 48888;
        private const string DefaultIp = "192.168.8.100";

        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            UIDocument uiDoc = commandData.Application.ActiveUIDocument;
            if (uiDoc == null || uiDoc.Document == null)
            {
                TaskDialog.Show("Arvela BIM", "Iltimos, avval Revitda loyihani oching yoki yangi loyiha yarating.");
                return Result.Cancelled;
            }

            Document doc = uiDoc.Document;
            string targetIp = WiFiSyncCommand.LoadLastIpHelper();

            var dialog = new TaskDialog("Arvela Wi-Fi Qabul Qilish")
            {
                MainInstruction = "Planshetdagi loyihani Revitga yuklash (Pull)",
                MainContent = $"Planshet manzili: {targetIp}:{DefaultPort}\n\n" +
                              "Planshetda loyiha ochiq bo'lishi kerak.",
                CommonButtons = TaskDialogCommonButtons.Ok | TaskDialogCommonButtons.Cancel
            };

            dialog.AddCommandLink(TaskDialogCommandLinkId.CommandLink1, $"Planshetdan yuklash ({targetIp})");
            dialog.AddCommandLink(TaskDialogCommandLinkId.CommandLink2, "Boshqa IP manzil kiritish...");

            var choice = dialog.Show();
            if (choice == TaskDialogResult.Cancel) return Result.Cancelled;

            if (choice == TaskDialogResult.CommandLink2)
            {
                string inputIp = Microsoft.VisualBasic.Interaction.InputBox(
                    "Planshetning Wi-Fi IP manzilini kiriting:",
                    "Arvela Qurilma Manzili",
                    targetIp
                );
                if (string.IsNullOrWhiteSpace(inputIp)) return Result.Cancelled;
                targetIp = inputIp.Trim();
                WiFiSyncCommand.SaveLastIpHelper(targetIp);
            }

            try
            {
                using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(60) };
                string pullUrl = $"http://{targetIp}:{DefaultPort}/export/binary";

                var response = client.GetAsync(pullUrl).GetAwaiter().GetResult();
                if (!response.IsSuccessStatusCode)
                {
                    // Fallback to json if binary not yet on device
                    pullUrl = $"http://{targetIp}:{DefaultPort}/export/project";
                    response = client.GetAsync(pullUrl).GetAwaiter().GetResult();
                }

                if (!response.IsSuccessStatusCode)
                {
                    TaskDialog.Show("Arvela Xatolik", $"Planshetdan loyihani olib bo'lmadi: {response.StatusCode}");
                    return Result.Failed;
                }

                byte[] data = response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult();
                if (data == null || data.Length == 0)
                {
                    TaskDialog.Show("Arvela Xatolik", "Planshetdan bo'sh ma'lumot keldi.");
                    return Result.Failed;
                }

                // Gzip tekshirish
                if (data.Length >= 2 && data[0] == 0x1f && data[1] == 0x8b)
                {
                    using var ms = new MemoryStream(data);
                    using var gz = new GZipStream(ms, CompressionMode.Decompress);
                    using var decompressed = new MemoryStream();
                    gz.CopyTo(decompressed);
                    data = decompressed.ToArray();
                }

                BinaryProjectDocument project;
                using (var ms = new MemoryStream(data))
                {
                    project = ArvelaBinaryReader.Read(ms);
                }

                var importSummary = RevitModelImporter.ImportProject(doc, project);

                TaskDialog.Show(
                    "Arvela BIM",
                    $"Planshetdan loyiha muvaffaqiyatli qabul qilindi! 🎉\n\n" +
                    $"• Qabul qilingan elementlar: {importSummary.CreatedCount}\n" +
                    $"• Yangilangan qavatlar: {importSummary.LevelCount}\n" +
                    $"• Loyiha nomi: {project.ProjectName}"
                );

                return Result.Succeeded;
            }
            catch (Exception ex)
            {
                TaskDialog.Show("Arvela Import Xatosi", $"Xatolik yuz berdi:\n{ex.Message}");
                return Result.Failed;
            }
        }
    }
}
