using System;
using System.Reflection;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    public class ArvelaApp : IExternalApplication
    {
        public Result OnStartup(UIControlledApplication application)
        {
            try
            {
                string tabName = "Arvela BIM";
                try
                {
                    application.CreateRibbonTab(tabName);
                }
                catch
                {
                    // Tab allaqachon mavjud bo'lishi mumkin
                }

                RibbonPanel panel = application.CreateRibbonPanel(tabName, "Sinxronizatsiya");
                string assemblyPath = Assembly.GetExecutingAssembly().Location;

                // 1. Wi-Fi orqali planshetga to'g'ridan-to'g'ri uzatish (Binary)
                PushButtonData wifiButton = new PushButtonData(
                    "SyncToTabletWiFi",
                    "Planshetga\nUzatish (Wi-Fi)",
                    assemblyPath,
                    "ArvelaRevitExporter.WiFiSyncCommand"
                )
                {
                    ToolTip = "Loyihani Wi-Fi orqali yuqori tezlikda (Binary) to'g'ridan-to'g'ri planshetga uzatish",
                    LongDescription = "Loyiha ixcham Arvela Binary formatida RAMdan siqilgan holda uzatiladi. Planshetda model bir lahzada ochiladi.",
                    LargeImage = RevitCompat.LoadEmbeddedPng("wifi_push_32.png"),
                    Image = RevitCompat.LoadEmbeddedPng("wifi_push_16.png")
                };

                // 2. Wi-Fi orqali planshetdagi loyihani Revitga yuklash (Pull)
                PushButtonData pullButton = new PushButtonData(
                    "PullFromTabletWiFi",
                    "Planshetdan\nQabul (Wi-Fi)",
                    assemblyPath,
                    "ArvelaRevitExporter.WiFiPullCommand"
                )
                {
                    ToolTip = "Planshetdagi loyihani Wi-Fi orqali Revit ichiga qabul qilish",
                    LongDescription = "Planshetda yaratilgan yoki tahrirlangan devorlar, qavatlar va 3D modellarni to'g'ridan-to'g'ri Revit modeliga qo'shadi.",
                    LargeImage = RevitCompat.LoadEmbeddedPng("wifi_pull_32.png"),
                    Image = RevitCompat.LoadEmbeddedPng("wifi_pull_16.png")
                };

                // 3. Faylga eksport qilish (*.tbe.bin / *.tbe.json)
                PushButtonData exportButton = new PushButtonData(
                    "ExportToArvela",
                    "Faylga\nEksport",
                    assemblyPath,
                    "ArvelaRevitExporter.ExportCommand"
                )
                {
                    ToolTip = "Revit loyihasini Arvela Binary (*.tbe.bin) formatida saqlash",
                    LongDescription = "Ushbu buyruq modeldagi barcha elementlarni ixcham binary formatda saqlab beradi.",
                    LargeImage = RevitCompat.LoadEmbeddedPng("export_bin_32.png"),
                    Image = RevitCompat.LoadEmbeddedPng("export_bin_16.png")
                };

                // 4. Fayldan import qilish (*.tbe.bin)
                PushButtonData importFileButton = new PushButtonData(
                    "ImportFromArvela",
                    "Fayldan\nImport",
                    assemblyPath,
                    "ArvelaRevitExporter.ImportFileCommand"
                )
                {
                    ToolTip = "Arvela Binary (*.tbe.bin) faylini Revitga yuklash",
                    LongDescription = "Planshetdan eksport qilingan binary loyihani Revit modeliga import qiladi.",
                    LargeImage = RevitCompat.LoadEmbeddedPng("import_bin_32.png"),
                    Image = RevitCompat.LoadEmbeddedPng("import_bin_16.png")
                };

                panel.AddItem(wifiButton);
                panel.AddItem(pullButton);
                panel.AddItem(exportButton);
                panel.AddItem(importFileButton);
                return Result.Succeeded;
            }
            catch (Exception)
            {
                return Result.Failed;
            }
        }

        public Result OnShutdown(UIControlledApplication application)
        {
            return Result.Succeeded;
        }
    }
}
