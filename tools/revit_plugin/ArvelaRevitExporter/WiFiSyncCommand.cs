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
    [Transaction(TransactionMode.ReadOnly)]
    public class WiFiSyncCommand : IExternalCommand
    {
        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            UIDocument uiDoc = commandData.Application.ActiveUIDocument;
            if (uiDoc == null || uiDoc.Document == null)
            {
                TaskDialog.Show("Arvela BIM", "Iltimos, avval Revitda biron loyihani oching.");
                return Result.Cancelled;
            }

            Document doc = uiDoc.Document;

            // 1. Oxirgi ishlatilgan IP manzilni olish
            string lastIp = ArvelaNetworkManager.LoadDeviceHistory().FirstOrDefault() ?? ArvelaNetworkManager.DefaultIp;

            // 2. Zamonaviy WPF ulanish dialogini ochish
            var dialog = new ArvelaConnectDialog(ConnectDialogMode.PushToTablet, lastIp, doc.Title);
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

                // 3. Modelni RAMda siqilgan Binary (GZip) ko'rinishida generatsiya qilish
                ConversionSummary summary;
                byte[] compressedBytes;

                using (var memoryStream = new MemoryStream())
                {
                    using (var gzipStream = new GZipStream(memoryStream, CompressionLevel.Fastest, leaveOpen: true))
                    {
                        summary = RevitModelConverter.ExportBinaryDocument(doc, gzipStream);
                    }
                    compressedBytes = memoryStream.ToArray();
                }

                double compMb = Math.Round(compressedBytes.Length / (1024.0 * 1024.0), 2);

                // 4. Planshetga HTTP POST orqali Binary formatda uzatish
                string uploadUrl = $"http://{targetIp}:{targetPort}/project?name={Uri.EscapeDataString(doc.Title)}&format=binary";
                using var content = new ByteArrayContent(compressedBytes);
                content.Headers.Add("Content-Encoding", "gzip");
                content.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue("application/octet-stream");

                var postResponse = client.PostAsync(uploadUrl, content).GetAwaiter().GetResult();
                if (!postResponse.IsSuccessStatusCode)
                {
                    string errBody = postResponse.Content.ReadAsStringAsync().GetAwaiter().GetResult();
                    TaskDialog.Show("Arvela Uzatish Xatolik", $"Planshet xatosi: {postResponse.StatusCode}\n{errBody}");
                    return Result.Failed;
                }

                ArvelaNetworkManager.SaveDeviceToHistory(targetIp);

                TaskDialog.Show(
                    "Arvela Wi-Fi Uzatish",
                    $"Loyiha planshetga Binary formatda muvaffaqiyatli uzatildi! 🚀\n\n" +
                    $"• Qurilma: {targetIp}:{targetPort}\n" +
                    $"• Format: Arvela High-Speed Binary (TBEB)\n" +
                    $"• Obyektlar soni: {summary.ObjectCount}\n" +
                    $"• 3D Poligonlar: {summary.TotalTriangles:N0}\n" +
                    $"• Qavatlar: {summary.LevelCount}\n" +
                    $"• Hajmi (GZip): {compMb} MB\n\n" +
                    "Planshet ekranida loyiha bir lahzada ochildi!"
                );

                return Result.Succeeded;
            }
            catch (Exception ex)
            {
                message = ex.Message + "\n" + ex.StackTrace;
                TaskDialog.Show("Arvela Wi-Fi Xatolik", "Uzatish jarayonida xatolik yuz berdi: " + ex.Message);
                return Result.Failed;
            }
        }
    }
}
