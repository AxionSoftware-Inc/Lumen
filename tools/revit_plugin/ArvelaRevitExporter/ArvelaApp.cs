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
                    // Tab might already exist
                }

                RibbonPanel panel = application.CreateRibbonPanel(tabName, "Sinxronizatsiya");
                string assemblyPath = Assembly.GetExecutingAssembly().Location;

                // 1. Wi-Fi orqali planshetga to'g'ridan-to'g'ri uzatish
                PushButtonData wifiButton = new PushButtonData(
                    "SyncToTabletWiFi",
                    "Planshetga\nUzatish (Wi-Fi)",
                    assemblyPath,
                    "ArvelaRevitExporter.WiFiSyncCommand"
                )
                {
                    ToolTip = "Loyihani Wi-Fi orqali to'g'ridan-to'g'ri planshetdagi Arvela ilovasiga uzatish",
                    LongDescription = "Fayl saqlab o'tirmasdan, loyihani RAMdan siqilgan holda mahalliy tarmoq orqali planshetga uzatadi. Planshetda model bir zumda avtomatik ochiladi."
                };

                // 2. Faylga eksport qilish
                PushButtonData exportButton = new PushButtonData(
                    "ExportToArvela",
                    "Faylga\nEksport",
                    assemblyPath,
                    "ArvelaRevitExporter.ExportCommand"
                )
                {
                    ToolTip = "Revit loyihasini yo'qotishlarsiz Arvela BIM (*.tbe.json) formatida saqlash",
                    LongDescription = "Ushbu buyruq Revit modelidagi barcha devorlar, eshiklar, derazalar, pollar, tomlar va mebellarni to'liq geometriyasi va parametrlari bilan Arvela formatida saqlab beradi."
                };

                panel.AddItem(wifiButton);
                panel.AddItem(exportButton);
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
