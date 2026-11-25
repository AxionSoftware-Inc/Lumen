using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net.Http;
using Autodesk.Revit.Attributes;
using Autodesk.Revit.DB;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    [Transaction(TransactionMode.Manual)]
    public class WiFiPullCommand : IExternalCommand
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

            // 1. Oxirgi ishlatilgan IP manzilni olish
            string lastIp = ArvelaNetworkManager.LoadDeviceHistory().FirstOrDefault() ?? ArvelaNetworkManager.DefaultIp;

            // 2. Zamonaviy WPF ulanish dialogini ochish (Pull rejimida)
            var dialog = new ArvelaConnectDialog(ConnectDialogMode.PullFromTablet, lastIp, doc.Title);
            bool? dialogResult = dialog.ShowDialog();

            if (dialogResult != true || !dialog.IsConfirmed)
            {
                return Result.Cancelled;
            }

            string targetIp = dialog.SelectedIp;
            int targetPort = dialog.SelectedPort;

            try
            {
                using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(60) };
                string pullUrl = $"http://{targetIp}:{targetPort}/export/binary";

                var response = client.GetAsync(pullUrl).GetAwaiter().GetResult();
                if (!response.IsSuccessStatusCode)
                {
                    // Fallback to /export/project if binary endpoint is alternative
                    pullUrl = $"http://{targetIp}:{targetPort}/export/project";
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

                // Gzip tekshirish va dekompressiya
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

                ArvelaNetworkManager.SaveDeviceToHistory(targetIp);

                TaskDialog.Show(
                    "Arvela BIM — Ikki Tomonlama Sinxronizatsiya",
                    $"Planshetdan loyiha muvaffaqiyatli qabul qilindi! 🎉\n\n" +
                    $"• Yangi parametrik devorlar (Revit Wall): {importSummary.CreatedNativeWalls} ta\n" +
                    $"• 3D elementlar (DirectShape): {importSummary.CreatedDirectShapes} ta\n" +
                    $"• Mavjud elementlar (Dublikatsiz moslandi): {importSummary.ExistingMatched} ta\n" +
                    $"• Qavatlar: {importSummary.LevelCount} ta\n" +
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
