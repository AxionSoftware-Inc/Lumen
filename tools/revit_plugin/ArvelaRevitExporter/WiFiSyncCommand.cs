using System;
using System.IO;
using System.IO.Compression;
using System.Net.Http;
using System.Text;
using System.Threading.Tasks;
using Autodesk.Revit.Attributes;
using Autodesk.Revit.DB;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    [Transaction(TransactionMode.ReadOnly)]
    public class WiFiSyncCommand : IExternalCommand
    {
        private const int DefaultPort = 48888;
        private const string DefaultIp = "192.168.8.102";

        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            UIDocument uiDoc = commandData.Application.ActiveUIDocument;
            if (uiDoc == null || uiDoc.Document == null)
            {
                TaskDialog.Show("Arvela BIM", "Iltimos, avval Revitda biron loyihani oching.");
                return Result.Cancelled;
            }

            Document doc = uiDoc.Document;

            // Oxirgi ishlatilgan IP manzilni o'qish
            string targetIp = LoadLastIp();

            // Foydalanuvchidan IP tasdiqlash yoki o'zgartirishni so'rash
            var ipDialog = new TaskDialog("Arvela Wi-Fi Sinxronizatsiya")
            {
                MainInstruction = "Loyihani planshetga simsiz (Wi-Fi orqali) uzatish",
                MainContent = $"Maqsadli planshet IP manzili: {targetIp}\n\n" +
                              "Planshet va kompyuter bitta Wi-Fi tarmog'ida bo'lishi hamda planshetda Arvela ilovasi ochiq turishi kerak.",
                CommonButtons = TaskDialogCommonButtons.Ok | TaskDialogCommonButtons.Cancel
            };

            ipDialog.AddCommandLink(TaskDialogCommandLinkId.CommandLink1, $"Ushbu qurilmaga yuborish ({targetIp})");
            ipDialog.AddCommandLink(TaskDialogCommandLinkId.CommandLink2, "Boshqa IP manzil kiritish...");

            var choice = ipDialog.Show();
            if (choice == TaskDialogResult.Cancel)
            {
                return Result.Cancelled;
            }
            else if (choice == TaskDialogResult.CommandLink2)
            {
                // Boshqa IP kiritish
                string promptIp = PromptForIp(targetIp);
                if (string.IsNullOrWhiteSpace(promptIp))
                {
                    return Result.Cancelled;
                }
                targetIp = promptIp.Trim();
                SaveLastIp(targetIp);
            }

            // Sinxronizatsiyani bajarish
            try
            {
                using var client = new HttpClient { Timeout = TimeSpan.FromSeconds(45) };

                // 1. Aloqani tekshirish (Ping)
                string statusUrl = $"http://{targetIp}:{DefaultPort}/status";
                try
                {
                    var pingTask = client.GetAsync(statusUrl);
                    pingTask.Wait(TimeSpan.FromSeconds(3));
                    if (!pingTask.IsCompletedSuccessfully || !pingTask.Result.IsSuccessStatusCode)
                    {
                        TaskDialog.Show(
                            "Arvela Wi-Fi Xatolik",
                            $"Planshet bilan bog'lanib bo'lmadi ({targetIp}:{DefaultPort}).\n\n" +
                            "Iltimos, tekshiring:\n" +
                            "1. Planshetda Arvela (Tecton) ilovasi ishlab turibdimi?\n" +
                            "2. Kompyuter va planshet bir xil Wi-Fi ga ulanganmi?\n" +
                            "3. IP manzil to'g'ri kiritilganmi?"
                        );
                        return Result.Failed;
                    }
                }
                catch (Exception pingEx)
                {
                    TaskDialog.Show(
                        "Arvela Wi-Fi Xatolik",
                        $"Planshet topilmadi ({targetIp}): {pingEx.Message}\n\n" +
                        "Iltimos, planshetda ilovani oching va Wi-Fi tarmog'ini tekshiring."
                    );
                    return Result.Failed;
                }

                // 2. Modelni siqilgan (GZip) ko'rinishda RAMda hosil qilish
                ConversionSummary summary;
                byte[] compressedBytes;

                using (var memoryStream = new MemoryStream())
                {
                    using (var gzipStream = new GZipStream(memoryStream, CompressionLevel.Fastest, leaveOpen: true))
                    {
                        summary = RevitModelConverter.ExportDocument(doc, gzipStream);
                    }
                    compressedBytes = memoryStream.ToArray();
                }

                double rawMb = Math.Round(summary.TotalVertices * 0.0001, 1); // Taxminiy raw hajmi
                double compMb = Math.Round(compressedBytes.Length / (1024.0 * 1024.0), 2);

                // 3. Planshetga HTTP POST orqali uzatish
                string uploadUrl = $"http://{targetIp}:{DefaultPort}/project?name={Uri.EscapeDataString(doc.Title)}";
                using var content = new ByteArrayContent(compressedBytes);
                content.Headers.Add("Content-Encoding", "gzip");
                content.Headers.ContentType = new System.Net.Http.Headers.MediaTypeHeaderValue("application/json");

                var postResponse = client.PostAsync(uploadUrl, content).GetAwaiter().GetResult();
                if (!postResponse.IsSuccessStatusCode)
                {
                    string errBody = postResponse.Content.ReadAsStringAsync().GetAwaiter().GetResult();
                    TaskDialog.Show("Arvela Uzatish Xatolik", $"Planshet xatosi: {postResponse.StatusCode}\n{errBody}");
                    return Result.Failed;
                }

                SaveLastIp(targetIp);

                TaskDialog.Show(
                    "Arvela Wi-Fi Uzatish",
                    $"Loyiha planshetga muvaffaqiyatli uzatildi! 🚀\n\n" +
                    $"• Qurilma: {targetIp}\n" +
                    $"• Obyektlar soni: {summary.ObjectCount}\n" +
                    $"• 3D Poligonlar: {summary.TotalTriangles:N0}\n" +
                    $"• Qavatlar: {summary.LevelCount}\n" +
                    $"• Uzatilgan hajm (GZip): {compMb} MB\n\n" +
                    "Planshet ekranida loyiha avtomatik ochildi!"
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

        private static string GetConfigPath()
        {
            string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Arvela");
            if (!Directory.Exists(dir)) Directory.CreateDirectory(dir);
            return Path.Combine(dir, "device_ip.txt");
        }

        private static string LoadLastIp()
        {
            try
            {
                string path = GetConfigPath();
                if (File.Exists(path))
                {
                    string ip = File.ReadAllText(path).Trim();
                    if (!string.IsNullOrEmpty(ip)) return ip;
                }
            }
            catch { }
            return DefaultIp;
        }

        private static void SaveLastIp(string ip)
        {
            try
            {
                File.WriteAllText(GetConfigPath(), ip.Trim());
            }
            catch { }
        }

        private static string PromptForIp(string defaultIp)
        {
            // Windows forms or simple prompt fallback
            try
            {
                return Microsoft.VisualBasic.Interaction.InputBox(
                    "Planshetning Wi-Fi IP manzilini kiriting (masalan, 192.168.8.102):",
                    "Arvela Qurilma Manzili",
                    defaultIp
                );
            }
            catch
            {
                return defaultIp;
            }
        }
    }
}
