using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;

namespace ArvelaRevitExporter
{
    public sealed class GoogleSessionInfo
    {
        public string AccessToken { get; set; } = string.Empty;
        public string RefreshToken { get; set; } = string.Empty;
        public DateTime ExpiresAtUtc { get; set; } = DateTime.MinValue;
        public string Email { get; set; } = string.Empty;
        public string DisplayName { get; set; } = string.Empty;

        public bool IsSignedIn => !string.IsNullOrWhiteSpace(RefreshToken) || !string.IsNullOrWhiteSpace(AccessToken);
        public bool IsAccessTokenValid => !string.IsNullOrWhiteSpace(AccessToken) && DateTime.UtcNow.AddMinutes(2) < ExpiresAtUtc;
    }

    public sealed class KansoGoogleUser
    {
        public string Email { get; set; } = string.Empty;
        public string DisplayName { get; set; } = string.Empty;
        public DateTime LastSeenUtc { get; set; } = DateTime.UtcNow;

        public string Initials
        {
            get
            {
                string src = !string.IsNullOrWhiteSpace(DisplayName) ? DisplayName.Trim() : Email.Trim();
                if (string.IsNullOrEmpty(src)) return "K";
                var parts = src.Split(new[] { ' ', '.', '_', '@' }, StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length >= 2)
                    return $"{char.ToUpperInvariant(parts[0][0])}{char.ToUpperInvariant(parts[1][0])}";
                return src.Substring(0, Math.Min(2, src.Length)).ToUpperInvariant();
            }
        }
    }

    public sealed class GoogleDriveProjectFile
    {
        public string Id { get; set; } = string.Empty;
        public string Name { get; set; } = string.Empty;
        public long SizeBytes { get; set; }
        public DateTime ModifiedTimeUtc { get; set; }

        public string SizeLabel
        {
            get
            {
                if (SizeBytes <= 0) return "0 KB";
                if (SizeBytes < 1024 * 1024) return $"{Math.Round(SizeBytes / 1024.0, 1)} KB";
                return $"{Math.Round(SizeBytes / (1024.0 * 1024.0), 2)} MB";
            }
        }
    }

    /// <summary>
    /// Google OAuth 2.0 (Desktop PKCE + Loopback) and Google Drive REST v3 client
    /// for transferring .tbe.bin BIM projects between Revit and Kanso Tablet.
    /// </summary>
    public static class GoogleDriveSyncService
    {
        private const string Scope = "openid email profile https://www.googleapis.com/auth/drive.file";
        private const string KansoDriveFolderName = "Kanso BIM";

        private static readonly string SessionPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            "Kanso",
            "google_session.json");

        private static readonly string DirectoryPath = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
            "Kanso",
            "users_directory.json");

        private static readonly HttpClient Http = new HttpClient { Timeout = TimeSpan.FromMinutes(10) };

        public static GoogleSessionInfo LoadSession()
        {
            try
            {
                if (!File.Exists(SessionPath)) return new GoogleSessionInfo();
                string json = File.ReadAllText(SessionPath, Encoding.UTF8);
                return JsonSerializer.Deserialize<GoogleSessionInfo>(json) ?? new GoogleSessionInfo();
            }
            catch
            {
                return new GoogleSessionInfo();
            }
        }

        public static void SaveSession(GoogleSessionInfo session)
        {
            string? dir = Path.GetDirectoryName(SessionPath);
            if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                Directory.CreateDirectory(dir);
            string json = JsonSerializer.Serialize(session, new JsonSerializerOptions { WriteIndented = true });
            File.WriteAllText(SessionPath, json, Encoding.UTF8);
        }

        public static void SignOut()
        {
            try
            {
                if (File.Exists(SessionPath)) File.Delete(SessionPath);
            }
            catch { }
        }

        public static async Task<GoogleSessionInfo> SignInInteractiveAsync(CancellationToken ct = default)
        {
            int port = GetFreeLoopbackPort();
            string redirectUri = $"http://127.0.0.1:{port}/callback/";

            string codeVerifier = GenerateRandomBase64Url(32);
            string codeChallenge = ComputeS256Challenge(codeVerifier);
            string state = GenerateRandomBase64Url(16);

            string authUrl =
                "https://accounts.google.com/o/oauth2/v2/auth" +
                $"?client_id={Uri.EscapeDataString(KansoAuthConfig.DesktopClientId)}" +
                $"&redirect_uri={Uri.EscapeDataString(redirectUri)}" +
                "&response_type=code" +
                $"&scope={Uri.EscapeDataString(Scope)}" +
                $"&code_challenge={Uri.EscapeDataString(codeChallenge)}" +
                "&code_challenge_method=S256" +
                $"&state={Uri.EscapeDataString(state)}" +
                "&access_type=offline" +
                "&prompt=consent";

            using var listener = new HttpListener();
            listener.Prefixes.Add(redirectUri);
            listener.Start();

            Process.Start(new ProcessStartInfo
            {
                FileName = authUrl,
                UseShellExecute = true
            });

            string? authCode = null;
            using (ct.Register(() => { try { listener.Stop(); } catch { } }))
            {
                while (true)
                {
                    var context = await listener.GetContextAsync().ConfigureAwait(false);
                    var req = context.Request;
                    var resp = context.Response;

                    string? err = req.QueryString["error"];
                    string? recvState = req.QueryString["state"];
                    string? code = req.QueryString["code"];

                    string html = !string.IsNullOrEmpty(err)
                        ? "<html><body style='font-family:Segoe UI;text-align:center;padding:48px'><h2>Kirish bekor qilindi</h2><p>Revit oynasiga qaytishingiz mumkin.</p></body></html>"
                        : "<html><body style='font-family:Segoe UI;text-align:center;padding:48px;background:#0f172a;color:#fff'><h2>Kanso BIM — Google hisob ulandi!</h2><p>Ushbu oynani yopib, Revitga qaytishingiz mumkin.</p></body></html>";

                    byte[] buf = Encoding.UTF8.GetBytes(html);
                    resp.ContentType = "text/html; charset=utf-8";
                    resp.ContentLength64 = buf.Length;
                    await resp.OutputStream.WriteAsync(buf, 0, buf.Length, ct).ConfigureAwait(false);
                    resp.Close();

                    if (!string.IsNullOrEmpty(err))
                        throw new InvalidOperationException($"Google OAuth xatosi: {err}");

                    if (!string.IsNullOrEmpty(code) && recvState == state)
                    {
                        authCode = code;
                        break;
                    }
                }
            }

            if (string.IsNullOrEmpty(authCode))
                throw new InvalidOperationException("Google auth code olinmadi.");

            var form = new Dictionary<string, string>
            {
                { "client_id", KansoAuthConfig.DesktopClientId },
                { "code", authCode },
                { "code_verifier", codeVerifier },
                { "grant_type", "authorization_code" },
                { "redirect_uri", redirectUri }
            };

            using var tokenRes = await Http.PostAsync(
                "https://oauth2.googleapis.com/token",
                new FormUrlEncodedContent(form),
                ct).ConfigureAwait(false);
            string tokenJson = await tokenRes.Content.ReadAsStringAsync().ConfigureAwait(false);
            if (!tokenRes.IsSuccessStatusCode)
                throw new InvalidOperationException($"Token almashishda xato: {tokenJson}");

            using var doc = JsonDocument.Parse(tokenJson);
            var root = doc.RootElement;
            var session = new GoogleSessionInfo
            {
                AccessToken = root.GetProperty("access_token").GetString() ?? string.Empty,
                RefreshToken = root.TryGetProperty("refresh_token", out var rt) ? (rt.GetString() ?? string.Empty) : string.Empty,
                ExpiresAtUtc = DateTime.UtcNow.AddSeconds(root.TryGetProperty("expires_in", out var exp) ? exp.GetInt32() : 3500)
            };

            await PopulateUserInfoAsync(session, ct).ConfigureAwait(false);
            SaveSession(session);
            if (!string.IsNullOrWhiteSpace(session.Email))
                RecordUserInDirectory(session.Email, session.DisplayName);
            return session;
        }

        public static async Task<GoogleSessionInfo> EnsureValidSessionAsync(CancellationToken ct = default)
        {
            var session = LoadSession();
            if (!session.IsSignedIn)
                return await SignInInteractiveAsync(ct).ConfigureAwait(false);

            if (session.IsAccessTokenValid)
                return session;

            if (!string.IsNullOrWhiteSpace(session.RefreshToken))
            {
                var form = new Dictionary<string, string>
                {
                    { "client_id", KansoAuthConfig.DesktopClientId },
                    { "refresh_token", session.RefreshToken },
                    { "grant_type", "refresh_token" }
                };
                using var res = await Http.PostAsync("https://oauth2.googleapis.com/token", new FormUrlEncodedContent(form), ct).ConfigureAwait(false);
                if (res.IsSuccessStatusCode)
                {
                    string json = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
                    using var doc = JsonDocument.Parse(json);
                    session.AccessToken = doc.RootElement.GetProperty("access_token").GetString() ?? string.Empty;
                    int expiresIn = doc.RootElement.TryGetProperty("expires_in", out var exp) ? exp.GetInt32() : 3500;
                    session.ExpiresAtUtc = DateTime.UtcNow.AddSeconds(expiresIn);
                    if (string.IsNullOrWhiteSpace(session.Email))
                        await PopulateUserInfoAsync(session, ct).ConfigureAwait(false);
                    SaveSession(session);
                    return session;
                }
            }

            return await SignInInteractiveAsync(ct).ConfigureAwait(false);
        }

        private static async Task PopulateUserInfoAsync(GoogleSessionInfo session, CancellationToken ct)
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, "https://www.googleapis.com/oauth2/v2/userinfo");
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
            using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
            if (!res.IsSuccessStatusCode) return;
            string json = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
            using var doc = JsonDocument.Parse(json);
            session.Email = doc.RootElement.TryGetProperty("email", out var em) ? (em.GetString() ?? string.Empty) : string.Empty;
            session.DisplayName = doc.RootElement.TryGetProperty("name", out var nm) ? (nm.GetString() ?? string.Empty) : string.Empty;
        }

        public static async Task<string> EnsureKansoFolderAsync(GoogleSessionInfo session, CancellationToken ct)
        {
            string query = Uri.EscapeDataString($"name='{KansoDriveFolderName}' and mimeType='application/vnd.google-apps.folder' and trashed=false");
            string listUrl = $"https://www.googleapis.com/drive/v3/files?q={query}&fields=files(id,name)&pageSize=5";
            using (var req = new HttpRequestMessage(HttpMethod.Get, listUrl))
            {
                req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
                using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
                string body = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
                if (res.IsSuccessStatusCode)
                {
                    using var doc = JsonDocument.Parse(body);
                    if (doc.RootElement.TryGetProperty("files", out var files) && files.GetArrayLength() > 0)
                    {
                        return files[0].GetProperty("id").GetString() ?? string.Empty;
                    }
                }
            }

            string createBody = JsonSerializer.Serialize(new
            {
                name = KansoDriveFolderName,
                mimeType = "application/vnd.google-apps.folder"
            });
            using (var req = new HttpRequestMessage(HttpMethod.Post, "https://www.googleapis.com/drive/v3/files?fields=id"))
            {
                req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
                req.Content = new StringContent(createBody, Encoding.UTF8, "application/json");
                using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
                string body = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
                if (!res.IsSuccessStatusCode)
                    throw new InvalidOperationException($"Google Drive papka yaratishda xato: {body}");
                using var doc = JsonDocument.Parse(body);
                return doc.RootElement.GetProperty("id").GetString() ?? string.Empty;
            }
        }

        public static async Task<List<GoogleDriveProjectFile>> ListProjectsAsync(GoogleSessionInfo session, CancellationToken ct = default)
        {
            string folderId = await EnsureKansoFolderAsync(session, ct).ConfigureAwait(false);
            string q = Uri.EscapeDataString($"'{folderId}' in parents and trashed=false");
            string url = $"https://www.googleapis.com/drive/v3/files?q={q}&orderBy=modifiedTime desc&fields=files(id,name,size,modifiedTime)&pageSize=50";

            using var req = new HttpRequestMessage(HttpMethod.Get, url);
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
            using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
            string body = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
            if (!res.IsSuccessStatusCode)
                throw new InvalidOperationException($"Google Drive ro'yxatini olishda xato: {body}");

            var result = new List<GoogleDriveProjectFile>();
            using var doc = JsonDocument.Parse(body);
            if (doc.RootElement.TryGetProperty("files", out var files))
            {
                foreach (var f in files.EnumerateArray())
                {
                    string name = f.TryGetProperty("name", out var n) ? (n.GetString() ?? string.Empty) : string.Empty;
                    if (!name.EndsWith(".tbe.bin", StringComparison.OrdinalIgnoreCase) &&
                        !name.EndsWith(".tec", StringComparison.OrdinalIgnoreCase))
                        continue;

                    long size = 0;
                    if (f.TryGetProperty("size", out var s) && long.TryParse(s.GetString(), out long parsedSize))
                        size = parsedSize;

                    DateTime mod = DateTime.UtcNow;
                    if (f.TryGetProperty("modifiedTime", out var m) && DateTime.TryParse(m.GetString(), out DateTime parsedDate))
                        mod = parsedDate.ToUniversalTime();

                    result.Add(new GoogleDriveProjectFile
                    {
                        Id = f.GetProperty("id").GetString() ?? string.Empty,
                        Name = name,
                        SizeBytes = size,
                        ModifiedTimeUtc = mod
                    });
                }
            }
            return result;
        }

        public static async Task<string> UploadProjectAsync(
            GoogleSessionInfo session,
            string fileName,
            byte[] gzippedBinaryBytes,
            CancellationToken ct = default)
        {
            string folderId = await EnsureKansoFolderAsync(session, ct).ConfigureAwait(false);

            // Check if a file with same name already exists in Kanso BIM folder
            string existingId = string.Empty;
            string q = Uri.EscapeDataString($"'{folderId}' in parents and name='{fileName.Replace("'", "\\'")}' and trashed=false");
            using (var checkReq = new HttpRequestMessage(HttpMethod.Get, $"https://www.googleapis.com/drive/v3/files?q={q}&fields=files(id)&pageSize=1"))
            {
                checkReq.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
                using var checkRes = await Http.SendAsync(checkReq, ct).ConfigureAwait(false);
                if (checkRes.IsSuccessStatusCode)
                {
                    string checkBody = await checkRes.Content.ReadAsStringAsync().ConfigureAwait(false);
                    using var doc = JsonDocument.Parse(checkBody);
                    if (doc.RootElement.TryGetProperty("files", out var files) && files.GetArrayLength() > 0)
                        existingId = files[0].GetProperty("id").GetString() ?? string.Empty;
                }
            }

            string boundary = "kanso_" + Guid.NewGuid().ToString("N");
            string metaJson = string.IsNullOrEmpty(existingId)
                ? JsonSerializer.Serialize(new { name = fileName, parents = new[] { folderId } })
                : JsonSerializer.Serialize(new { name = fileName });

            byte[] headerBytes = Encoding.UTF8.GetBytes(
                $"--{boundary}\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n{metaJson}\r\n--{boundary}\r\nContent-Type: application/octet-stream\r\n\r\n");
            byte[] footerBytes = Encoding.UTF8.GetBytes($"\r\n--{boundary}--\r\n");

            byte[] payload = new byte[headerBytes.Length + gzippedBinaryBytes.Length + footerBytes.Length];
            Buffer.BlockCopy(headerBytes, 0, payload, 0, headerBytes.Length);
            Buffer.BlockCopy(gzippedBinaryBytes, 0, payload, headerBytes.Length, gzippedBinaryBytes.Length);
            Buffer.BlockCopy(footerBytes, 0, payload, headerBytes.Length + gzippedBinaryBytes.Length, footerBytes.Length);

            string uploadUrl = string.IsNullOrEmpty(existingId)
                ? "https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart&fields=id,name"
                : $"https://www.googleapis.com/upload/drive/v3/files/{existingId}?uploadType=multipart&fields=id,name";
            var method = string.IsNullOrEmpty(existingId) ? HttpMethod.Post : new HttpMethod("PATCH");

            using var req = new HttpRequestMessage(method, uploadUrl);
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
            req.Content = new ByteArrayContent(payload);
            req.Content.Headers.ContentType = MediaTypeHeaderValue.Parse($"multipart/related; boundary={boundary}");

            using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
            string body = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
            if (!res.IsSuccessStatusCode)
                throw new InvalidOperationException($"Google Drive yuklashda xato: {body}");

            using var resDoc = JsonDocument.Parse(body);
            return resDoc.RootElement.GetProperty("id").GetString() ?? string.Empty;
        }

        public static List<KansoGoogleUser> LoadUserDirectory()
        {
            var list = new List<KansoGoogleUser>();
            try
            {
                if (File.Exists(DirectoryPath))
                {
                    string json = File.ReadAllText(DirectoryPath, Encoding.UTF8);
                    var loaded = JsonSerializer.Deserialize<List<KansoGoogleUser>>(json);
                    if (loaded != null) list.AddRange(loaded);
                }
            }
            catch { }

            var session = LoadSession();
            if (session.IsSignedIn && !string.IsNullOrWhiteSpace(session.Email))
            {
                UpsertUser(list, session.Email, session.DisplayName);
            }
            return list;
        }

        public static void RecordUserInDirectory(string email, string? displayName = null)
        {
            if (string.IsNullOrWhiteSpace(email)) return;
            var list = LoadUserDirectory();
            UpsertUser(list, email.Trim(), displayName);
            try
            {
                string? dir = Path.GetDirectoryName(DirectoryPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                    Directory.CreateDirectory(dir);
                string json = JsonSerializer.Serialize(list, new JsonSerializerOptions { WriteIndented = true });
                File.WriteAllText(DirectoryPath, json, Encoding.UTF8);
            }
            catch { }
        }

        private static void UpsertUser(List<KansoGoogleUser> list, string email, string? displayName)
        {
            string norm = email.Trim().ToLowerInvariant();
            var existing = list.Find(u => u.Email.Trim().ToLowerInvariant() == norm);
            if (existing != null)
            {
                if (!string.IsNullOrWhiteSpace(displayName))
                    existing.DisplayName = displayName.Trim();
                existing.LastSeenUtc = DateTime.UtcNow;
            }
            else
            {
                list.Add(new KansoGoogleUser
                {
                    Email = email.Trim(),
                    DisplayName = string.IsNullOrWhiteSpace(displayName) ? email.Split('@')[0] : displayName.Trim(),
                    LastSeenUtc = DateTime.UtcNow
                });
            }
        }

        /// <summary>
        /// Discovers users from Google Drive shared files/permissions and merges
        /// them into the local Kanso user directory.
        /// </summary>
        public static async Task<List<KansoGoogleUser>> SyncAndListUsersAsync(
            GoogleSessionInfo session,
            CancellationToken ct = default)
        {
            var users = LoadUserDirectory();
            try
            {
                string url = "https://www.googleapis.com/drive/v3/files" +
                    "?q=" + Uri.EscapeDataString("trashed=false") +
                    "&fields=" + Uri.EscapeDataString("files(owners(emailAddress,displayName),sharingUser(emailAddress,displayName),permissions(emailAddress,displayName))") +
                    "&pageSize=50";
                using var req = new HttpRequestMessage(HttpMethod.Get, url);
                req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
                using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
                if (res.IsSuccessStatusCode)
                {
                    string json = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
                    using var doc = JsonDocument.Parse(json);
                    if (doc.RootElement.TryGetProperty("files", out var files))
                    {
                        foreach (var f in files.EnumerateArray())
                        {
                            ExtractUsersFromArray(f, "owners", users);
                            ExtractUsersFromArray(f, "permissions", users);
                            if (f.TryGetProperty("sharingUser", out var su))
                                ExtractUserObject(su, users);
                        }
                    }
                }
                string? dir = Path.GetDirectoryName(DirectoryPath);
                if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir))
                    Directory.CreateDirectory(dir);
                File.WriteAllText(DirectoryPath, JsonSerializer.Serialize(users, new JsonSerializerOptions { WriteIndented = true }), Encoding.UTF8);
            }
            catch { }
            return users;
        }

        private static void ExtractUsersFromArray(JsonElement parent, string prop, List<KansoGoogleUser> users)
        {
            if (!parent.TryGetProperty(prop, out var arr) || arr.ValueKind != JsonValueKind.Array) return;
            foreach (var item in arr.EnumerateArray())
                ExtractUserObject(item, users);
        }

        private static void ExtractUserObject(JsonElement obj, List<KansoGoogleUser> users)
        {
            if (obj.ValueKind != JsonValueKind.Object) return;
            string? email = obj.TryGetProperty("emailAddress", out var e) ? e.GetString() : null;
            string? name = obj.TryGetProperty("displayName", out var n) ? n.GetString() : null;
            if (!string.IsNullOrWhiteSpace(email))
                UpsertUser(users, email!, name);
        }

        public static async Task ShareFileWithEmailsAsync(
            GoogleSessionInfo session,
            string fileId,
            IEnumerable<string> emails,
            CancellationToken ct = default)
        {
            foreach (string rawEmail in emails)
            {
                string email = rawEmail.Trim();
                if (string.IsNullOrEmpty(email)) continue;
                RecordUserInDirectory(email);
                if (string.Equals(email, session.Email, StringComparison.OrdinalIgnoreCase))
                    continue;

                string payload = JsonSerializer.Serialize(new
                {
                    type = "user",
                    role = "writer",
                    emailAddress = email
                });
                using var req = new HttpRequestMessage(
                    HttpMethod.Post,
                    $"https://www.googleapis.com/drive/v3/files/{fileId}/permissions?sendNotificationEmail=true");
                req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
                req.Content = new StringContent(payload, Encoding.UTF8, "application/json");
                using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
                // Ignore non-fatal permission warnings if already shared
                if (!res.IsSuccessStatusCode)
                {
                    string err = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
                    Debug.WriteLine($"Share permission warning for {email}: {err}");
                }
            }
        }

        public static async Task<byte[]> DownloadProjectAsync(
            GoogleSessionInfo session,
            string fileId,
            CancellationToken ct = default)
        {
            string url = $"https://www.googleapis.com/drive/v3/files/{fileId}?alt=media";
            using var req = new HttpRequestMessage(HttpMethod.Get, url);
            req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", session.AccessToken);
            using var res = await Http.SendAsync(req, ct).ConfigureAwait(false);
            if (!res.IsSuccessStatusCode)
            {
                string err = await res.Content.ReadAsStringAsync().ConfigureAwait(false);
                throw new InvalidOperationException($"Google Drive yuklab olishda xato: {err}");
            }
            return await res.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
        }

        private static int GetFreeLoopbackPort()
        {
            var listener = new TcpListener(IPAddress.Loopback, 0);
            listener.Start();
            int port = ((IPEndPoint)listener.LocalEndpoint).Port;
            listener.Stop();
            return port;
        }

        private static string GenerateRandomBase64Url(int byteCount)
        {
            byte[] bytes = new byte[byteCount];
            using var rng = RandomNumberGenerator.Create();
            rng.GetBytes(bytes);
            return Base64UrlEncode(bytes);
        }

        private static string ComputeS256Challenge(string verifier)
        {
            using var sha = SHA256.Create();
            byte[] hash = sha.ComputeHash(Encoding.ASCII.GetBytes(verifier));
            return Base64UrlEncode(hash);
        }

        private static string Base64UrlEncode(byte[] bytes)
        {
            return Convert.ToBase64String(bytes)
                .TrimEnd('=')
                .Replace('+', '-')
                .Replace('/', '_');
        }
    }
}
