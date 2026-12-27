using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using Autodesk.Revit.Attributes;
using Autodesk.Revit.DB;
using Autodesk.Revit.UI;
using Microsoft.Win32;

namespace LumenRevitExporter
{
    internal static class LumenExportRunner
    {
        public static List<View3D> CollectCandidate3DViews(Document doc, View? activeView)
        {
            var views = new FilteredElementCollector(doc)
                .OfClass(typeof(View3D))
                .Cast<View3D>()
                .Where(v => !v.IsTemplate && v.CanBePrinted)
                .OrderByDescending(v => activeView != null && v.Id.GetId() == activeView.Id.GetId())
                .ThenByDescending(v => v.Name.Equals("{3D}", StringComparison.OrdinalIgnoreCase))
                .ThenBy(v => v.Name, StringComparer.OrdinalIgnoreCase)
                .ToList();

            return views;
        }

        public static LumenExportStats RunExport(
            Document doc,
            View3D view3d,
            string outputGlbPath,
            LumenExportOptions options)
        {
            string? parentDir = Path.GetDirectoryName(outputGlbPath);
            if (!string.IsNullOrEmpty(parentDir))
            {
                Directory.CreateDirectory(parentDir);
            }

            var context = new LumenGlbExportContext(doc, options);
            var exporter = new CustomExporter(doc, context)
            {
                IncludeGeometricObjects = false,
                ShouldStopOnError = false,
            };

            // Duplicate into a temporary unlocked Fine/Coordination 3D view during export (rolled back
            // immediately so the .rvt stays untouched) so Revit never omits door panels, window frames/sashes,
            // curtain panels, mullions, or fixtures due to Coarse/Medium detail, Structural discipline, or View Templates.
            bool canTempConfigure = !doc.IsReadOnly && !doc.IsModifiable;
            if (canTempConfigure)
            {
                using var tx = new Transaction(doc, "Lumen Export Clean View3D");
                try
                {
                    tx.Start();
                    View3D exportView = view3d;
                    try
                    {
                        if (doc.GetElement(view3d.Duplicate(ViewDuplicateOption.Duplicate)) is View3D dup)
                        {
                            exportView = dup;
                        }
                    }
                    catch { }

                    try { exportView.ViewTemplateId = ElementId.InvalidElementId; } catch { }
                    try { exportView.DisableTemporaryViewMode(TemporaryViewMode.TemporaryHideIsolate); } catch { }
                    try { exportView.DetailLevel = ViewDetailLevel.Fine; } catch { }
                    try { exportView.Discipline = ViewDiscipline.Coordination; } catch { }
                    BuiltInCategory[] ensureVisibleCats =
                    {
                        BuiltInCategory.OST_Walls,
                        BuiltInCategory.OST_Floors,
                        BuiltInCategory.OST_Roofs,
                        BuiltInCategory.OST_Ceilings,
                        BuiltInCategory.OST_Doors,
                        BuiltInCategory.OST_Windows,
                        BuiltInCategory.OST_CurtainWallPanels,
                        BuiltInCategory.OST_CurtainWallMullions,
                        BuiltInCategory.OST_Stairs,
                        BuiltInCategory.OST_StairsRailing,
                        BuiltInCategory.OST_Columns,
                        BuiltInCategory.OST_StructuralColumns,
                        BuiltInCategory.OST_StructuralFraming,
                        BuiltInCategory.OST_Furniture,
                        BuiltInCategory.OST_FurnitureSystems,
                        BuiltInCategory.OST_Casework,
                        BuiltInCategory.OST_LightingFixtures,
                        BuiltInCategory.OST_LightingDevices,
                    };
                    foreach (var bic in ensureVisibleCats)
                    {
                        try
                        {
                            var cat = Category.GetCategory(doc, bic);
                            if (cat != null && exportView.CanCategoryBeHidden(cat.Id))
                            {
                                exportView.SetCategoryHidden(cat.Id, false);
                            }
                        }
                        catch { }
                    }
                    doc.Regenerate();
                    exporter.Export(exportView);
                }
                finally
                {
                    if (tx.GetStatus() == TransactionStatus.Started)
                    {
                        tx.RollBack();
                    }
                }
            }
            else
            {
                exporter.Export(view3d);
            }

            if (options.ExportLumenPackage ||
                outputGlbPath.EndsWith(".lumenpkg", StringComparison.OrdinalIgnoreCase))
            {
                using var ms = new MemoryStream(8 * 1024 * 1024);
                context.Glb.WriteToStream(ms);
                string pkgPath = outputGlbPath.EndsWith(".lumenpkg", StringComparison.OrdinalIgnoreCase)
                    ? outputGlbPath
                    : Path.ChangeExtension(outputGlbPath, ".lumenpkg");
                LumenPreBakeResult preBake = LumenPreBakeEngine.BakeGlbToPackage(
                    ms.ToArray(),
                    pkgPath,
                    new LumenPreBakeOptions
                    {
                        IsExterior = !options.IsInteriorScene,
                        MaxTextureDimension = options.MaxTextureSize,
                        EnableStreamingSplit = options.BatchStaticGeometryByFloor && !options.IsInteriorScene,
                        CompressTexturesToEtc2 = true,
                    });
                context.Stats.TrianglesExported = preBake.ShellTriangles;
            }
            else
            {
                using var fs = File.Create(outputGlbPath);
                context.Glb.WriteToStream(fs);
            }

            return context.Stats;
        }

        public static string BuildSummaryText(string filePath, LumenExportStats stats, long fileSizeBytes, string? extraNote = null)
        {
            double sizeMb = fileSizeBytes / (1024.0 * 1024.0);
            var sb = new StringBuilder();
            sb.AppendLine($"Fayl: {filePath} ({sizeMb:F2} MB)");
            sb.AppendLine($"Qavatlar aniqlandi: {stats.FloorsDetected}");
            sb.AppendLine($"Elementlar: {stats.ElementsExported:N0} (Eshik/Deraza/Vitraj: {stats.DoorsWindowsExported:N0})");
            sb.AppendLine($"Uchburchaklar (Tris): {stats.TrianglesExported:N0}");
            sb.AppendLine($"Mesh / GPU Instancing: {stats.MeshCount:N0} ta mesh ({stats.UniqueSymbolsInstanced:N0} unikal Family -> {stats.InstancedNodesCount:N0} ta instance node)");
            sb.AppendLine($"Interyer streaming nodelari: {stats.InteriorNodesCount:N0}");
            sb.AppendLine($"Chiroqlar (Lights): {stats.LightsExported:N0}");
            sb.AppendLine($"Materiallar / Teksturalar: {stats.MaterialsCount} / {stats.TexturesCount}");
            if (!string.IsNullOrWhiteSpace(extraNote))
            {
                sb.AppendLine();
                sb.AppendLine(extraNote);
            }
            return sb.ToString();
        }
    }

    [Transaction(TransactionMode.Manual)]
    public sealed class ExportLumenGlbCommand : IExternalCommand
    {
        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            Document doc = commandData.Application.ActiveUIDocument.Document;
            View activeView = commandData.Application.ActiveUIDocument.ActiveView;
            List<View3D> views = LumenExportRunner.CollectCandidate3DViews(doc, activeView);
            if (views.Count == 0)
            {
                TaskDialog.Show("Lumen 3D", "Hujjatda 3D ko'rinish ({3D}) topilmadi. Avval 3D ko'rinish oching.");
                return Result.Cancelled;
            }

            string docName = Path.GetFileNameWithoutExtension(string.IsNullOrWhiteSpace(doc.Title) ? "LumenModel" : doc.Title);
            var dlg = new LumenExportDialog(docName, views.Select(v => v.Name).ToArray(), isAdbPush: false);
            if (dlg.ShowDialog() != true)
            {
                return Result.Cancelled;
            }

            bool asPkg = dlg.Options.ExportLumenPackage;
            var sfd = new SaveFileDialog
            {
                Title = asPkg ? "Lumen Pre-Bake Paket (.lumenpkg) saqlash" : "Lumen GLB faylini saqlash",
                Filter = asPkg
                    ? "Lumen Pre-Baked Package (*.lumenpkg)|*.lumenpkg|glTF Binary (*.glb)|*.glb"
                    : "glTF Binary (*.glb)|*.glb|Lumen Pre-Baked Package (*.lumenpkg)|*.lumenpkg",
                FileName = asPkg ? $"{docName}.lumenpkg" : $"{docName}.glb",
                DefaultExt = asPkg ? ".lumenpkg" : ".glb",
            };
            if (sfd.ShowDialog() != true)
            {
                return Result.Cancelled;
            }

            try
            {
                View3D targetView = views[dlg.SelectedViewIndex];
                LumenExportStats stats = LumenExportRunner.RunExport(doc, targetView, sfd.FileName, dlg.Options);
                long size = new FileInfo(sfd.FileName).Length;

                TaskDialog.Show(
                    "Lumen 3D — Eksport Tugadi",
                    LumenExportRunner.BuildSummaryText(sfd.FileName, stats, size));
                return Result.Succeeded;
            }
            catch (Exception ex)
            {
                message = ex.Message;
                TaskDialog.Show("Lumen 3D Xato", ex.ToString());
                return Result.Failed;
            }
        }
    }

    [Transaction(TransactionMode.Manual)]
    public sealed class PushToTabletCommand : IExternalCommand
    {
        public Result Execute(ExternalCommandData commandData, ref string message, ElementSet elements)
        {
            Document doc = commandData.Application.ActiveUIDocument.Document;
            View activeView = commandData.Application.ActiveUIDocument.ActiveView;
            List<View3D> views = LumenExportRunner.CollectCandidate3DViews(doc, activeView);
            if (views.Count == 0)
            {
                TaskDialog.Show("Lumen 3D", "Hujjatda 3D ko'rinish ({3D}) topilmadi. Avval 3D ko'rinish oching.");
                return Result.Cancelled;
            }

            string? adbPath = FindAdbExecutable();
            if (adbPath == null)
            {
                TaskDialog.Show(
                    "Lumen 3D — ADB topilmadi",
                    "Planshetga to'g'ridan-to'g'ri yuborish uchun Android Platform Tools (adb.exe) topilmadi.\n" +
                    "GLB Eksport tugmasi orqali kompyuterga saqlab yuborishingiz mumkin.");
                return Result.Cancelled;
            }

            List<string> devices = GetConnectedAdbDevices(adbPath);
            if (devices.Count == 0)
            {
                TaskDialog.Show(
                    "Lumen 3D — Planshet Ulanmagan",
                    $"adb topildi: {adbPath}\nAmmo birorta online Android qurilma (USB/Wi-Fi ADB) topilmadi.");
                return Result.Cancelled;
            }

            string docName = Path.GetFileNameWithoutExtension(string.IsNullOrWhiteSpace(doc.Title) ? "LumenModel" : doc.Title);
            var dlg = new LumenExportDialog(docName, views.Select(v => v.Name).ToArray(), isAdbPush: true);
            if (dlg.ShowDialog() != true)
            {
                return Result.Cancelled;
            }

            try
            {
                string exportFolder = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
                    "LumenExports");
                string ext = dlg.Options.ExportLumenPackage ? ".lumenpkg" : ".glb";
                string localGlbPath = Path.Combine(exportFolder, $"{docName}{ext}");

                View3D targetView = views[dlg.SelectedViewIndex];
                LumenExportStats stats = LumenExportRunner.RunExport(doc, targetView, localGlbPath, dlg.Options);
                long size = new FileInfo(localGlbPath).Length;

                string targetDevice = devices[0];
                string remoteDir = "/sdcard/Android/data/com.lumen/files/models";
                RunAdb(adbPath, $"-s \"{targetDevice}\" shell mkdir -p \"{remoteDir}\"");
                (int exitCode, string stdOut, string stdErr) = RunAdb(
                    adbPath,
                    $"-s \"{targetDevice}\" push \"{localGlbPath}\" \"{remoteDir}/{docName}{ext}\"");

                if (exitCode != 0)
                {
                    TaskDialog.Show(
                        "Lumen 3D — ADB Push Xatosi",
                        $"Fayl mahalliy saqlandi: {localGlbPath}\nADB xatosi: {stdErr}\n{stdOut}");
                    return Result.Failed;
                }

                TaskDialog.Show(
                    "Lumen 3D — Planshetga Yuborildi!",
                    LumenExportRunner.BuildSummaryText(
                        localGlbPath,
                        stats,
                        size,
                        $"Planshet ({targetDevice}) manzili:\n{remoteDir}/{docName}{ext}"));
                return Result.Succeeded;
            }
            catch (Exception ex)
            {
                message = ex.Message;
                TaskDialog.Show("Lumen 3D Xato", ex.ToString());
                return Result.Failed;
            }
        }

        private static string? FindAdbExecutable()
        {
            string localAppData = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            string userProfile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            string? androidHome = Environment.GetEnvironmentVariable("ANDROID_HOME")
                ?? Environment.GetEnvironmentVariable("ANDROID_SDK_ROOT");

            var candidates = new List<string>
            {
                Path.Combine(localAppData, "Android", "Sdk", "platform-tools", "adb.exe"),
                Path.Combine(userProfile, "AppData", "Local", "Android", "Sdk", "platform-tools", "adb.exe"),
                @"C:\Android\platform-tools\adb.exe",
            };
            if (!string.IsNullOrWhiteSpace(androidHome))
            {
                candidates.Insert(0, Path.Combine(androidHome, "platform-tools", "adb.exe"));
            }

            foreach (string path in candidates)
            {
                if (File.Exists(path))
                {
                    return path;
                }
            }

            string? pathEnv = Environment.GetEnvironmentVariable("PATH");
            if (!string.IsNullOrEmpty(pathEnv))
            {
                foreach (string dir in pathEnv.Split(Path.PathSeparator))
                {
                    if (string.IsNullOrWhiteSpace(dir))
                    {
                        continue;
                    }
                    string candidate = Path.Combine(dir.Trim(), "adb.exe");
                    if (File.Exists(candidate))
                    {
                        return candidate;
                    }
                }
            }

            return null;
        }

        private static List<string> GetConnectedAdbDevices(string adbPath)
        {
            var (exit, output, _) = RunAdb(adbPath, "devices");
            var devices = new List<string>();
            if (exit != 0)
            {
                return devices;
            }

            foreach (string rawLine in output.Split(new[] { '\r', '\n' }, StringSplitOptions.RemoveEmptyEntries))
            {
                string line = rawLine.Trim();
                if (line.StartsWith("List of devices", StringComparison.OrdinalIgnoreCase))
                {
                    continue;
                }
                string[] parts = line.Split(new[] { '\t', ' ' }, StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length >= 2 && parts[1].Equals("device", StringComparison.OrdinalIgnoreCase))
                {
                    devices.Add(parts[0]);
                }
            }

            return devices;
        }

        private static (int ExitCode, string StdOut, string StdErr) RunAdb(string adbPath, string arguments)
        {
            using var proc = new Process();
            proc.StartInfo = new ProcessStartInfo
            {
                FileName = adbPath,
                Arguments = arguments,
                UseShellExecute = false,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                CreateNoWindow = true,
            };
            proc.Start();
            string stdout = proc.StandardOutput.ReadToEnd();
            string stderr = proc.StandardError.ReadToEnd();
            proc.WaitForExit(120000);
            return (proc.ExitCode, stdout, stderr);
        }
    }
}
