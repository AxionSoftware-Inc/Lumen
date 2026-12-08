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
            string targetToken = dialog.SelectedToken;

            try
            {
                byte[] data = ArvelaTransferProgressDialog.RunWithProgress(
                    "Arvela Wi-Fi Qabul Qilish",
                    $"{targetIp}:{targetPort} dan loyiha yuklab olinmoqda...",
                    async (ct, updateStatus) =>
                    {
                        using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(120) };
                        if (!string.IsNullOrEmpty(targetToken))
                            client.DefaultRequestHeaders.Add("X-Arvela-Token", targetToken);
                        string pullUrl = $"http://{targetIp}:{targetPort}/export/delta";

                        var response = await client.GetAsync(pullUrl, ct).ConfigureAwait(false);
                        if (!response.IsSuccessStatusCode)
                        {
                            response.Dispose();
                            pullUrl = $"http://{targetIp}:{targetPort}/export/binary";
                            response = await client.GetAsync(pullUrl, ct).ConfigureAwait(false);
                        }
                        if (!response.IsSuccessStatusCode)
                        {
                            response.Dispose();
                            pullUrl = $"http://{targetIp}:{targetPort}/export/project";
                            response = await client.GetAsync(pullUrl, ct).ConfigureAwait(false);
                        }

                        if (!response.IsSuccessStatusCode)
                        {
                            response.Dispose();
                            throw new InvalidOperationException($"Planshetdan loyihani olib bo'lmadi: {response.StatusCode}");
                        }

                        const int maxBytes = 512 * 1024 * 1024;
                        using var bodyStream = await response.Content.ReadAsStreamAsync().ConfigureAwait(false);
                        using var bodyBuffer = new MemoryStream();
                        byte[] block = new byte[65536];
                        int count;
                        while ((count = await bodyStream.ReadAsync(block, 0, block.Length, ct).ConfigureAwait(false)) > 0)
                        {
                            if (bodyBuffer.Length + count > maxBytes)
                                throw new InvalidDataException("Planshetdan kelgan loyiha 512 MB dan katta.");
                            bodyBuffer.Write(block, 0, count);
                        }
                        byte[] raw = bodyBuffer.ToArray();
                        response.Dispose();
                        if (raw == null || raw.Length == 0)
                        {
                            throw new InvalidOperationException("Planshetdan bo'sh ma'lumot keldi.");
                        }

                        if (raw.Length >= 2 && raw[0] == 0x1f && raw[1] == 0x8b)
                        {
                            updateStatus("Ma'lumot ochilmoqda (GZip)...");
                            using var ms = new MemoryStream(raw);
                            using var gz = new GZipStream(ms, CompressionMode.Decompress);
                            using var decompressed = new MemoryStream();
                            while ((count = await gz.ReadAsync(block, 0, block.Length, ct).ConfigureAwait(false)) > 0)
                            {
                                if (decompressed.Length + count > maxBytes)
                                    throw new InvalidDataException("Ochilgan loyiha 512 MB dan katta.");
                                decompressed.Write(block, 0, count);
                            }
                            raw = decompressed.ToArray();
                        }
                        return raw;
                    });

                BinaryProjectDocument project;
                using (var ms = new MemoryStream(data))
                {
                    project = ArvelaBinaryReader.Read(ms);
                }

                var importSummary = RevitModelImporter.ImportProject(doc, project);
                string warnings = importSummary.Messages.Count == 0 ? string.Empty :
                    "\n\nOgohlantirishlar (" + importSummary.Messages.Count + "):\n" +
                    string.Join("\n", importSummary.Messages.GetRange(0, Math.Min(5, importSummary.Messages.Count)));

                ArvelaNetworkManager.SaveDeviceToHistory(targetIp);

                TaskDialog.Show(
                    "Kanso BIM — Ikki Tomonlama Sinxronizatsiya",
                    $"Planshetdan loyiha muvaffaqiyatli qabul qilindi!\n\n" +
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
                    $"• Loyiha nomi: {project.ProjectName}" + warnings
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
