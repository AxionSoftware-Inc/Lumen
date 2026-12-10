using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using Autodesk.Revit.Attributes;
using Autodesk.Revit.DB;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    [Transaction(TransactionMode.ReadOnly)]
    public class GoogleAccountCommand : IExternalCommand
    {
        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            var dlg = new KansoGoogleDialog(GoogleDialogMode.Account);
            dlg.ShowDialog();
            return Result.Succeeded;
        }
    }

    [Transaction(TransactionMode.ReadOnly)]
    public class GoogleShareCommand : IExternalCommand
    {
        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            UIDocument uiDoc = commandData.Application.ActiveUIDocument;
            if (uiDoc == null || uiDoc.Document == null)
            {
                TaskDialog.Show("Kanso", "Iltimos, avval Revitda biron loyihani oching.");
                return Result.Cancelled;
            }

            Document doc = uiDoc.Document;
            int linkedCount = new FilteredElementCollector(doc)
                .OfClass(typeof(RevitLinkInstance))
                .Cast<RevitLinkInstance>()
                .Count(l => { try { return l.GetLinkDocument() != null; } catch { return false; } });

            var dlg = new KansoGoogleDialog(GoogleDialogMode.Share, doc.Title, linkedCount);
            if (dlg.ShowDialog() != true || !dlg.IsConfirmed)
                return Result.Cancelled;

            try
            {
                ConversionSummary summary;
                byte[] rawBinary;
                using (var rawStream = new MemoryStream())
                {
                    summary = RevitModelConverter.ExportBinaryDocument(doc, rawStream, dlg.ExportOptions);
                    rawBinary = rawStream.ToArray();
                }

                string safeName = string.Join("_", (doc.Title ?? "KansoProject").Split(Path.GetInvalidFileNameChars()));
                if (!safeName.EndsWith(".tbe.bin", StringComparison.OrdinalIgnoreCase))
                    safeName += ".tbe.bin";

                var recipients = dlg.SelectedRecipientEmails;

                string fileId = ArvelaTransferProgressDialog.RunWithProgress(
                    "Kanso — Google orqali yuborish",
                    $"{safeName} tayyorlanmoqda...",
                    async (ct, updateStatus) =>
                    {
                        var session = await GoogleDriveSyncService.EnsureValidSessionAsync(ct).ConfigureAwait(false);
                        byte[] gzBytes;
                        using (var ms = new MemoryStream())
                        {
                            using (var gzip = new GZipStream(ms, CompressionLevel.Fastest, leaveOpen: true))
                            {
                                await gzip.WriteAsync(rawBinary, 0, rawBinary.Length, ct).ConfigureAwait(false);
                            }
                            gzBytes = ms.ToArray();
                        }
                        double mb = Math.Round(gzBytes.Length / (1024.0 * 1024.0), 2);
                        updateStatus($"Google orqali yuklanmoqda ({mb} MB)...");
                        string id = await GoogleDriveSyncService.UploadProjectAsync(session, safeName, gzBytes, ct).ConfigureAwait(false);

                        if (recipients.Count > 0)
                        {
                            updateStatus($"{recipients.Count} ta foydalanuvchiga ulashilmoqda...");
                            await GoogleDriveSyncService.ShareFileWithEmailsAsync(session, id, recipients, ct).ConfigureAwait(false);
                        }
                        return id;
                    });

                string sharedInfo = recipients.Count > 0
                    ? $"\n• Ulashildi: {string.Join(", ", recipients)}"
                    : "\n• Faqat sizning Google hisobingizga saqlandi";

                TaskDialog.Show("Kanso",
                    $"Loyiha Google orqali muvaffaqiyatli yuborildi!\n\n" +
                    $"• Fayl: {safeName}\n" +
                    $"• Elementlar: {summary.ObjectCount} ta" +
                    sharedInfo);
                return Result.Succeeded;
            }
            catch (OperationCanceledException)
            {
                return Result.Cancelled;
            }
            catch (Exception ex)
            {
                TaskDialog.Show("Kanso Google Xato", ex.Message);
                return Result.Failed;
            }
        }
    }
}
