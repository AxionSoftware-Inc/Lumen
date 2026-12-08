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

            // 1. Oxirgi ishlatilgan IP manzilni va bog'langan modellar sonini olish
            string lastIp = ArvelaNetworkManager.LoadDeviceHistory().FirstOrDefault() ?? ArvelaNetworkManager.DefaultIp;
            int linkedModelCount = new FilteredElementCollector(doc)
                .OfClass(typeof(RevitLinkInstance))
                .Cast<RevitLinkInstance>()
                .Count(l => { try { return l.GetLinkDocument() != null; } catch { return false; } });

            // 2. Zamonaviy WPF ulanish dialogini ochish
            var dialog = new ArvelaConnectDialog(ConnectDialogMode.PushToTablet, lastIp, doc.Title, linkedModelCount);
            bool? dialogResult = dialog.ShowDialog();

            if (dialogResult != true || !dialog.IsConfirmed)
            {
                return Result.Cancelled;
            }

            string targetIp = dialog.SelectedIp;
            int targetPort = dialog.SelectedPort;
            string targetToken = dialog.SelectedToken;

            try
            {
                // 3. Modelni Revit asosiy oqimida RAMga Binary formatda yig'ish
                ConversionSummary summary;
                byte[] rawBinary;
                using (var rawStream = new MemoryStream())
                {
                    summary = RevitModelConverter.ExportBinaryDocument(doc, rawStream, dialog.ExportOptions);
                    rawBinary = rawStream.ToArray();
                }

                // 4. GZip siqish va HTTP POST uzatishni fon oqimida (UI qotmasdan) bajarish
                byte[] compressedBytes = ArvelaTransferProgressDialog.RunWithProgress(
                    "Arvela Wi-Fi Uzatish",
                    $"Model siqilmoqda va {targetIp}:{targetPort} ga uzatilmoqda...",
                    async (ct, updateStatus) =>
                    {
                        byte[] gzBytes;
                        using (var memoryStream = new MemoryStream())
                        {
                            using (var gzipStream = new GZipStream(memoryStream, CompressionLevel.Fastest, leaveOpen: true))
                            {
                                await gzipStream.WriteAsync(rawBinary, 0, rawBinary.Length, ct).ConfigureAwait(false);
                            }
                            gzBytes = memoryStream.ToArray();
                        }

                        double mb = Math.Round(gzBytes.Length / (1024.0 * 1024.0), 2);
                        updateStatus($"Planshetga yuborilmoqda ({mb} MB)...");

                        using var client = new HttpClient { Timeout = TimeSpan.FromMinutes(15) };
                        string uploadUrl = $"http://{targetIp}:{targetPort}/project?name={Uri.EscapeDataString(doc.Title)}&format=binary";
                        using var content = new ByteArrayContent(gzBytes);
                        if (!string.IsNullOrEmpty(targetToken))
                            client.DefaultRequestHeaders.Add("X-Arvela-Token", targetToken);
                        content.Headers.Add("Content-Encoding", "gzip");
                        content.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue("application/octet-stream");

                        var postResponse = await client.PostAsync(uploadUrl, content, ct).ConfigureAwait(false);
                        if (!postResponse.IsSuccessStatusCode)
                        {
                            string errBody = await postResponse.Content.ReadAsStringAsync().ConfigureAwait(false);
                            throw new InvalidOperationException($"Planshet xatosi: {postResponse.StatusCode}\n{errBody}");
                        }
                        return gzBytes;
                    });

                double compMb = Math.Round(compressedBytes.Length / (1024.0 * 1024.0), 2);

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
