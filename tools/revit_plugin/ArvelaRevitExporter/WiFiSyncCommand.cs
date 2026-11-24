using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.Sockets;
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
        private const string DefaultIp = "192.168.8.100";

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
                MainContent = $"Oxirgi ishlatilgan manzil: {targetIp}\n\n" +
                              "Planshetda Arvela (Tecton) ilovasi ochiq turgan bo'lishi kerak.",
                CommonButtons = TaskDialogCommonButtons.Ok | TaskDialogCommonButtons.Cancel
            };

            ipDialog.AddCommandLink(TaskDialogCommandLinkId.CommandLink1, $"Oxirgi qurilmaga yuborish ({targetIp})");
            ipDialog.AddCommandLink(TaskDialogCommandLinkId.CommandLink2, "Wi-Fi tarmog'idan avtomatik qidirish (Scan)...");
            ipDialog.AddCommandLink(TaskDialogCommandLinkId.CommandLink3, "Boshqa IP manzil kiritish...");

            var choice = ipDialog.Show();
            if (choice == TaskDialogResult.Cancel)
            {
                return Result.Cancelled;
            }
            else if (choice == TaskDialogResult.CommandLink2)
            {
                // Wi-Fi tarmog'idagi qurilmalarni qidirish
                var devices = DiscoverDevices();
                if (devices.Count == 0)
                {
                    TaskDialog.Show("Arvela Qidiruv", "Wi-Fi tarmog'ida Arvela ilovasi ochiq bo'lgan qurilma topilmadi.\n\nIltimos, planshetda ilova ochiqligini va bir xil Wi-Fi ga ulanganligini tekshiring.");
                    return Result.Cancelled;
                }
                else if (devices.Count == 1)
                {
                    targetIp = devices[0];
                    SaveLastIp(targetIp);
                }
                else
                {
                    var devDialog = new TaskDialog("Topilgan Qurilmalar")
                    {
                        MainInstruction = "Qaysi qurilmaga yuborilsin?",
                        MainContent = $"Wi-Fi tarmog'ida {devices.Count} ta qurilma topildi:"
                    };
                    for (int i = 0; i < Math.Min(devices.Count, 4); i++)
                    {
                        var linkId = i switch
                        {
                            0 => TaskDialogCommandLinkId.CommandLink1,
                            1 => TaskDialogCommandLinkId.CommandLink2,
                            2 => TaskDialogCommandLinkId.CommandLink3,
                            _ => TaskDialogCommandLinkId.CommandLink4
                        };
                        devDialog.AddCommandLink(linkId, devices[i]);
                    }
                    var devChoice = devDialog.Show();
                    int chosenIdx = devChoice switch
                    {
                        TaskDialogResult.CommandLink1 => 0,
                        TaskDialogResult.CommandLink2 => 1,
                        TaskDialogResult.CommandLink3 => 2,
                        TaskDialogResult.CommandLink4 => 3,
                        _ => -1
                    };
                    if (chosenIdx < 0 || chosenIdx >= devices.Count) return Result.Cancelled;
                    targetIp = devices[chosenIdx];
                    SaveLastIp(targetIp);
                }
            }
            else if (choice == TaskDialogResult.CommandLink3)
            {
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
                        // Agar ulanolmasa, orqa fonda avtomatik tarmoqni skanerlash
                        var discovered = DiscoverDevices();
                        if (discovered.Count > 0)
                        {
                            targetIp = discovered[0];
                            SaveLastIp(targetIp);
                            statusUrl = $"http://{targetIp}:{DefaultPort}/status";
                            var retryPing = client.GetAsync(statusUrl);
                            retryPing.Wait(TimeSpan.FromSeconds(3));
                            if (!retryPing.IsCompletedSuccessfully || !retryPing.Result.IsSuccessStatusCode)
                            {
                                throw new Exception($"Bog'lanib bo'lmadi ({targetIp})");
                            }
                        }
                        else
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
                }
                catch (Exception)
                {
                    // Zaxira avtomatik skanerlash
                    var discovered = DiscoverDevices();
                    if (discovered.Count > 0)
                    {
                        targetIp = discovered[0];
                        SaveLastIp(targetIp);
                        statusUrl = $"http://{targetIp}:{DefaultPort}/status";
                    }
                    else
                    {
                        TaskDialog.Show(
                            "Arvela Wi-Fi Xatolik",
                            $"Planshet topilmadi ({targetIp}).\n\n" +
                            "Iltimos, planshetda ilovani oching va Wi-Fi tarmog'ini tekshiring."
                        );
                        return Result.Failed;
                    }
                }

                // 2. Modelni siqilgan Binary (GZip) ko'rinishda RAMda hosil qilish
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

                // 3. Planshetga HTTP POST orqali uzatish (Binary format)
                string uploadUrl = $"http://{targetIp}:{DefaultPort}/project?name={Uri.EscapeDataString(doc.Title)}&format=binary";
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

                SaveLastIp(targetIp);

                TaskDialog.Show(
                    "Arvela Wi-Fi Uzatish",
                    $"Loyiha planshetga Binary formatda muvaffaqiyatli uzatildi! 🚀\n\n" +
                    $"• Qurilma: {targetIp}\n" +
                    $"• Format: Arvela High-Speed Binary (TBEB)\n" +
                    $"• Obyektlar soni: {summary.ObjectCount}\n" +
                    $"• 3D Poligonlar: {summary.TotalTriangles:N0}\n" +
                    $"• Qavatlar: {summary.LevelCount}\n" +
                    $"• Siqilgan hajm (GZip): {compMb} MB\n\n" +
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

        public static string LoadLastIpHelper() => LoadLastIp();
        public static void SaveLastIpHelper(string ip) => SaveLastIp(ip);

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

        private static List<string> DiscoverDevices(int port = DefaultPort, int timeoutMs = 600)
        {
            var foundIps = new List<string>();
            try
            {
                var candidateIps = new HashSet<string>();

                // Oxirgi ishlatilgan IP ni birinchi bo'lib qo'shish
                string lastIp = LoadLastIp();
                if (!string.IsNullOrEmpty(lastIp)) candidateIps.Add(lastIp);

                // Tarmoq interfeyslarining IPv4 manzillarini topish
                var interfaces = NetworkInterface.GetAllNetworkInterfaces()
                    .Where(ni => ni.OperationalStatus == OperationalStatus.Up &&
                                 ni.NetworkInterfaceType != NetworkInterfaceType.Loopback)
                    .ToList();

                foreach (var iface in interfaces)
                {
                    var ipProps = iface.GetIPProperties();
                    foreach (var addr in ipProps.UnicastAddresses)
                    {
                        if (addr.Address.AddressFamily == AddressFamily.InterNetwork)
                        {
                            byte[] bytes = addr.Address.GetAddressBytes();
                            string prefix = $"{bytes[0]}.{bytes[1]}.{bytes[2]}.";
                            for (int i = 1; i <= 254; i++)
                            {
                                candidateIps.Add($"{prefix}{i}");
                            }
                        }
                    }
                }

                using var scanClient = new HttpClient { Timeout = TimeSpan.FromMilliseconds(timeoutMs) };
                var tasks = candidateIps.Select(async ip =>
                {
                    try
                    {
                        var resp = await scanClient.GetAsync($"http://{ip}:{port}/status");
                        if (resp.IsSuccessStatusCode)
                        {
                            string json = await resp.Content.ReadAsStringAsync();
                            if (json.Contains("Arvela BIM") || json.Contains("ready"))
                            {
                                lock (foundIps)
                                {
                                    if (!foundIps.Contains(ip)) foundIps.Add(ip);
                                }
                            }
                        }
                    }
                    catch { }
                });

                Task.WaitAll(tasks.ToArray(), TimeSpan.FromSeconds(3));
            }
            catch { }

            return foundIps;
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
