using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net.Http;
using Autodesk.AutoCAD.ApplicationServices;
using Autodesk.AutoCAD.EditorInput;
using Autodesk.AutoCAD.Runtime;
using ArvelaRevitExporter;

[assembly: ExtensionApplication(typeof(ArvelaAutoCadExporter.AutoCadExtension))]
[assembly: CommandClass(typeof(ArvelaAutoCadExporter.AutoCadCommands))]

namespace ArvelaAutoCadExporter
{
    public class AutoCadExtension : IExtensionApplication
    {
        public void Initialize()
        {
            var doc = Application.DocumentManager.MdiActiveDocument;
            doc?.Editor?.WriteMessage(
                "\n[Arvela BIM] AutoCAD Connector yuklandi. Buyruqlar: ARVELAEXPORT, ARVELAWIFISYNC, ARVELAWIFIPULL, ARVELAINFO\n");
        }

        public void Terminate() { }
    }

    public class AutoCadCommands
    {
        [CommandMethod("ARVELAINFO")]
        public void ShowInfo()
        {
            var doc = Application.DocumentManager.MdiActiveDocument;
            doc?.Editor?.WriteMessage(
                "\n=== Arvela BIM AutoCAD Connector v1.0.0 ===\n" +
                "  ARVELAEXPORT   - DWG modelni .tbe.bin yoki .tec faylga eksport qilish\n" +
                "  ARVELAWIFISYNC - Loyihani planshetga Wi-Fi orqali yuborish\n" +
                "  ARVELAWIFIPULL - Planshetdan o'zgartirilgan modelni AutoCAD'ga tortib olish\n");
        }

        [CommandMethod("ARVELAEXPORT")]
        public void ExportCommand()
        {
            var doc = Application.DocumentManager.MdiActiveDocument;
            if (doc == null) return;
            Editor ed = doc.Editor;

            string title = Path.GetFileNameWithoutExtension(doc.Name);
            if (string.IsNullOrWhiteSpace(title)) title = "AutoCAD_Drawing";

            var saveDialog = new Microsoft.Win32.SaveFileDialog
            {
                Title = "Arvela BIM loyihasini saqlash",
                Filter = "Arvela Binary (*.tbe.bin)|*.tbe.bin|Arvela Loyiha Paketi (*.tec)|*.tec",
                FileName = title + ".tbe.bin",
                DefaultExt = ".tbe.bin",
            };

            if (saveDialog.ShowDialog() != true) return;
            string targetPath = saveDialog.FileName;

            try
            {
                AutoCadConversionSummary summary;
                using (doc.LockDocument())
                using (var fs = new FileStream(targetPath, FileMode.Create, FileAccess.Write, FileShare.None, 65536))
                {
                    if (targetPath.EndsWith(".tec", StringComparison.OrdinalIgnoreCase))
                    {
                        summary = AutoCadModelConverter.ExportTecPackage(doc.Database, fs, title);
                    }
                    else
                    {
                        using var gz = new GZipStream(fs, CompressionLevel.Optimal, leaveOpen: true);
                        summary = AutoCadModelConverter.ExportBinaryDocument(doc.Database, gz, title);
                    }
                }

                double mb = Math.Round(new FileInfo(targetPath).Length / (1024.0 * 1024.0), 2);
                ed.WriteMessage(
                    $"\n[Arvela BIM] Eksport muvaffaqiyatli! Obyektlar: {summary.ObjectCount}, Poligonlar: {summary.TotalTriangles:N0}, Hajm: {mb} MB -> {targetPath}\n");
            }
            catch (System.Exception ex)
            {
                ed.WriteMessage($"\n[Arvela BIM] Eksport xatosi: {ex.Message}\n");
            }
        }

        [CommandMethod("ARVELAWIFISYNC")]
        public void WiFiSyncCommand()
        {
            var doc = Application.DocumentManager.MdiActiveDocument;
            if (doc == null) return;
            Editor ed = doc.Editor;

            string title = Path.GetFileNameWithoutExtension(doc.Name);
            if (string.IsNullOrWhiteSpace(title)) title = "AutoCAD_Drawing";

            string lastIp = ArvelaNetworkManager.LoadDeviceHistory().FirstOrDefault() ?? ArvelaNetworkManager.DefaultIp;
            var dialog = new ArvelaConnectDialog(ConnectDialogMode.PushToTablet, lastIp, title);
            if (dialog.ShowDialog() != true || !dialog.IsConfirmed) return;

            string targetIp = dialog.SelectedIp;
            int targetPort = dialog.SelectedPort;

            try
            {
                AutoCadConversionSummary summary;
                byte[] rawBinary;
                using (doc.LockDocument())
                using (var rawMs = new MemoryStream())
                {
                    summary = AutoCadModelConverter.ExportBinaryDocument(doc.Database, rawMs, title);
                    rawBinary = rawMs.ToArray();
                }

                byte[] gzBytes = ArvelaTransferProgressDialog.RunWithProgress(
                    "Arvela Wi-Fi Uzatish",
                    $"Model siqilmoqda va {targetIp}:{targetPort} ga uzatilmoqda...",
                    async (ct, updateStatus) =>
                    {
                        byte[] compressed;
                        using (var ms = new MemoryStream())
                        {
                            using (var gz = new GZipStream(ms, CompressionLevel.Fastest, leaveOpen: true))
                            {
                                await gz.WriteAsync(rawBinary, 0, rawBinary.Length, ct).ConfigureAwait(false);
                            }
                            compressed = ms.ToArray();
                        }

                        double mb = Math.Round(compressed.Length / (1024.0 * 1024.0), 2);
                        updateStatus($"Planshetga yuborilmoqda ({mb} MB)...");

                        using var client = new HttpClient { Timeout = TimeSpan.FromMinutes(15) };
                        string uploadUrl = $"http://{targetIp}:{targetPort}/project?name={Uri.EscapeDataString(title)}&format=binary";
                        using var content = new ByteArrayContent(compressed);
                        content.Headers.Add("Content-Encoding", "gzip");
                        content.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue("application/octet-stream");

                        var response = await client.PostAsync(uploadUrl, content, ct).ConfigureAwait(false);
                        if (!response.IsSuccessStatusCode)
                        {
                            string err = await response.Content.ReadAsStringAsync().ConfigureAwait(false);
                            throw new InvalidOperationException($"Planshet xatosi: {response.StatusCode}\n{err}");
                        }
                        return compressed;
                    });

                ArvelaNetworkManager.SaveDeviceToHistory(targetIp);
                double compMb = Math.Round(gzBytes.Length / (1024.0 * 1024.0), 2);
                ed.WriteMessage(
                    $"\n[Arvela BIM] Wi-Fi Sync muvaffaqiyatli! {targetIp}:{targetPort} | Obyektlar: {summary.ObjectCount} | Hajm: {compMb} MB\n");
            }
            catch (System.Exception ex)
            {
                ed.WriteMessage($"\n[Arvela BIM] Wi-Fi Sync xatosi: {ex.Message}\n");
            }
        }

        [CommandMethod("ARVELAWIFIPULL")]
        public void WiFiPullCommand()
        {
            var doc = Application.DocumentManager.MdiActiveDocument;
            if (doc == null) return;
            Editor ed = doc.Editor;

            string title = Path.GetFileNameWithoutExtension(doc.Name);
            string lastIp = ArvelaNetworkManager.LoadDeviceHistory().FirstOrDefault() ?? ArvelaNetworkManager.DefaultIp;
            var dialog = new ArvelaConnectDialog(ConnectDialogMode.PullFromTablet, lastIp, title);
            if (dialog.ShowDialog() != true || !dialog.IsConfirmed) return;

            string targetIp = dialog.SelectedIp;
            int targetPort = dialog.SelectedPort;

            try
            {
                string json = ArvelaTransferProgressDialog.RunWithProgress(
                    "Arvela Wi-Fi Pull",
                    $"{targetIp}:{targetPort} dan loyiha yuklab olinmoqda...",
                    async (ct, updateStatus) =>
                    {
                        using var client = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };
                        string pullUrl = $"http://{targetIp}:{targetPort}/project";
                        var response = await client.GetAsync(pullUrl, ct).ConfigureAwait(false);
                        response.EnsureSuccessStatusCode();
                        return await response.Content.ReadAsStringAsync().ConfigureAwait(false);
                    });

                AutoCadImportSummary summary;
                using (doc.LockDocument())
                {
                    summary = AutoCadModelImporter.ImportJsonIntoDatabase(doc.Database, json);
                }

                ArvelaNetworkManager.SaveDeviceToHistory(targetIp);
                ed.WriteMessage($"\n[Arvela BIM] Planshetdan {summary.CreatedCount} ta element AutoCAD'ga yuklandi!\n");
            }
            catch (System.Exception ex)
            {
                ed.WriteMessage($"\n[Arvela BIM] Wi-Fi Pull xatosi: {ex.Message}\n");
            }
        }
    }
}
