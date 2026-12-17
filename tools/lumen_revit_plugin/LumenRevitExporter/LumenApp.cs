using System;
using System.Reflection;
using System.Windows.Media;
using Autodesk.Revit.UI;

namespace LumenRevitExporter
{
    /// <summary>
    /// Registers the dedicated "Lumen 3D" Ribbon tab inside Autodesk Revit.
    /// </summary>
    public sealed class LumenApp : IExternalApplication
    {
        private const string TabName = "Lumen 3D";
        private const string PanelName = "Lumen Eksport";

        public Result OnStartup(UIControlledApplication application)
        {
            try
            {
                try
                {
                    application.CreateRibbonTab(TabName);
                }
                catch
                {
                    // Tab may already exist during hot-reload.
                }

                RibbonPanel panel = application.CreateRibbonPanel(TabName, PanelName);
                string assemblyPath = Assembly.GetExecutingAssembly().Location;

                var exportBtn = new PushButtonData(
                    "LumenExportGlb",
                    "GLB\nEksport",
                    assemblyPath,
                    "LumenRevitExporter.ExportLumenGlbCommand")
                {
                    ToolTip = "Revit modelini qavatlar, materiallar va instancing bilan Lumen 3D (.glb) formatida saqlash.",
                    LargeImage = RevitCompat.RenderBadgeIcon(32, Color.FromRgb(14, 165, 233), "GLB"),
                    Image = RevitCompat.RenderBadgeIcon(16, Color.FromRgb(14, 165, 233), "G"),
                };
                panel.AddItem(exportBtn);

                var pushBtn = new PushButtonData(
                    "LumenPushTablet",
                    "Planshetga\nYuborish",
                    assemblyPath,
                    "LumenRevitExporter.PushToTabletCommand")
                {
                    ToolTip = "Modelni GLB ga eksport qilib, ulangan Android planshetga ADB orqali to'g'ridan-to'g'ri yuborish.",
                    LargeImage = RevitCompat.RenderBadgeIcon(32, Color.FromRgb(16, 185, 129), "TAB"),
                    Image = RevitCompat.RenderBadgeIcon(16, Color.FromRgb(16, 185, 129), "T"),
                };
                panel.AddItem(pushBtn);

                return Result.Succeeded;
            }
            catch
            {
                return Result.Failed;
            }
        }

        public Result OnShutdown(UIControlledApplication application) => Result.Succeeded;
    }
}
