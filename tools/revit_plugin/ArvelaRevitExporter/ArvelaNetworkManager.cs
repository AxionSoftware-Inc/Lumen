using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace ArvelaRevitExporter
{
    public class DeviceStatusInfo
    {
        public bool IsOnline { get; set; }
        public string AppName { get; set; } = string.Empty;
        public string DeviceOS { get; set; } = string.Empty;
        public string StatusMessage { get; set; } = string.Empty;
        public long ResponseTimeMs { get; set; }
    }

    /// <summary>
    /// Tarmoq aloqasi, xavfsiz qidiruv (discovery) va qurilmalar tarixini boshqaruvchi xizmat.
    /// Korporativ tarmoqlarni ortiqcha yuklamasdan, tejamkor va xavfsiz ishlaydi.
    /// </summary>
    public static class ArvelaNetworkManager
    {
        public const int DefaultPort = 48888;
        public const string DefaultIp = "192.168.8.100";

        private static readonly HttpClient _httpClient = new HttpClient
        {
            Timeout = TimeSpan.FromSeconds(15)
        };

        private static string ConfigDirectory =>
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Arvela");

        private static string HistoryFilePath =>
            Path.Combine(ConfigDirectory, "device_history.json");

        public static List<string> LoadDeviceHistory()
        {
            var list = new List<string>();
            try
            {
                if (File.Exists(HistoryFilePath))
                {
                    string json = File.ReadAllText(HistoryFilePath);
                    var loaded = JsonSerializer.Deserialize<List<string>>(json);
                    if (loaded != null && loaded.Count > 0)
                    {
                        list.AddRange(loaded.Where(ip => !string.IsNullOrWhiteSpace(ip)).Select(ip => ip.Trim()));
                    }
                }
            }
            catch { }

            if (!list.Contains(DefaultIp))
            {
                list.Add(DefaultIp);
            }

            return list.Distinct().ToList();
        }

        public static void SaveDeviceToHistory(string ip)
        {
            if (string.IsNullOrWhiteSpace(ip)) return;
            try
            {
                if (!Directory.Exists(ConfigDirectory))
                {
                    Directory.CreateDirectory(ConfigDirectory);
                }

                var history = LoadDeviceHistory();
                history.Remove(ip.Trim());
                history.Insert(0, ip.Trim());

                if (history.Count > 10)
                {
                    history = history.Take(10).ToList();
                }

                string json = JsonSerializer.Serialize(history, new JsonSerializerOptions { WriteIndented = true });
                File.WriteAllText(HistoryFilePath, json);
            }
            catch { }
        }

        public static async Task<DeviceStatusInfo> PingDeviceAsync(string ip, int port = DefaultPort, CancellationToken ct = default)
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            var info = new DeviceStatusInfo();

            try
            {
                string url = $"http://{ip}:{port}/status";
                using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
                cts.CancelAfter(TimeSpan.FromSeconds(4));

                var response = await _httpClient.GetAsync(url, cts.Token).ConfigureAwait(false);
                sw.Stop();
                info.ResponseTimeMs = sw.ElapsedMilliseconds;

                if (response.IsSuccessStatusCode)
                {
                    string body = await response.Content.ReadAsStringAsync().ConfigureAwait(false);
                    try
                    {
                        using var doc = JsonDocument.Parse(body);
                        var root = doc.RootElement;
                        info.IsOnline = true;
                        info.AppName = root.TryGetProperty("app", out var appProp) ? appProp.GetString() ?? "Arvela" : "Arvela";
                        info.DeviceOS = root.TryGetProperty("device", out var devProp) ? devProp.GetString() ?? "Mobile" : "Mobile";
                        info.StatusMessage = $"Bog'landi: {info.AppName} ({info.DeviceOS}, {info.ResponseTimeMs} ms)";
                        return info;
                    }
                    catch
                    {
                        if (body.Contains("Arvela") || body.Contains("ready"))
                        {
                            info.IsOnline = true;
                            info.StatusMessage = $"Bog'landi ({info.ResponseTimeMs} ms)";
                            return info;
                        }
                    }
                }

                info.IsOnline = false;
                info.StatusMessage = $"Xatolik kodi: {response.StatusCode}";
            }
            catch (OperationCanceledException)
            {
                info.IsOnline = false;
                info.StatusMessage = "Vaqt tugadi (Timeout: 4s). Qurilma tarmoqda yo'q.";
            }
            catch (Exception ex)
            {
                info.IsOnline = false;
                info.StatusMessage = $"Ulanib bo'lmadi: {ex.Message}";
            }

            return info;
        }

        public static async Task<List<string>> SafeDiscoverDevicesAsync(int port = DefaultPort, IProgress<string>? progress = null, CancellationToken ct = default)
        {
            var discovered = new List<string>();
            var history = LoadDeviceHistory();

            // 1. Avvalo tarixda bor bo'lgan IP larni tekshirish (juda tez)
            progress?.Report("Oxirgi ulangan qurilmalar tekshirilmoqda...");
            foreach (var ip in history)
            {
                if (ct.IsCancellationRequested) break;
                var res = await PingDeviceAsync(ip, port, ct).ConfigureAwait(false);
                if (res.IsOnline)
                {
                    discovered.Add(ip);
                }
            }

            if (discovered.Count > 0)
            {
                return discovered.Distinct().ToList();
            }

            // 2. Agar tarixda topilmasa, lokal router interfeysidan faqat yaqin 20 ta IP ni xavfsiz tekshirish
            progress?.Report("Lokal tarmoq qidirilmoqda...");
            var subnets = GetLocalSubnetPrefixes();
            var candidates = new List<string>();

            foreach (var prefix in subnets)
            {
                // Butun 254 ta IP ni emas, asosan router ajratadigan yaqin diapazonni tekshirish
                for (int i = 100; i <= 120; i++)
                {
                    candidates.Add($"{prefix}{i}");
                }
                for (int i = 2; i <= 15; i++)
                {
                    candidates.Add($"{prefix}{i}");
                }
            }

            using var throttler = new SemaphoreSlim(8);
            var tasks = candidates.Distinct().Select(async ip =>
            {
                if (ct.IsCancellationRequested) return;
                await throttler.WaitAsync(ct).ConfigureAwait(false);
                try
                {
                    var ping = await PingDeviceAsync(ip, port, ct).ConfigureAwait(false);
                    if (ping.IsOnline)
                    {
                        lock (discovered)
                        {
                            discovered.Add(ip);
                        }
                    }
                }
                finally
                {
                    throttler.Release();
                }
            });

            try
            {
                await Task.WhenAll(tasks).ConfigureAwait(false);
            }
            catch { }

            return discovered.Distinct().ToList();
        }

        private static List<string> GetLocalSubnetPrefixes()
        {
            var prefixes = new List<string>();
            try
            {
                var interfaces = NetworkInterface.GetAllNetworkInterfaces()
                    .Where(ni => ni.OperationalStatus == OperationalStatus.Up &&
                                 ni.NetworkInterfaceType != NetworkInterfaceType.Loopback);

                foreach (var iface in interfaces)
                {
                    foreach (var addr in iface.GetIPProperties().UnicastAddresses)
                    {
                        if (addr.Address.AddressFamily == AddressFamily.InterNetwork)
                        {
                            byte[] b = addr.Address.GetAddressBytes();
                            prefixes.Add($"{b[0]}.{b[1]}.{b[2]}.");
                        }
                    }
                }
            }
            catch { }
            return prefixes.Distinct().ToList();
        }
    }
}
