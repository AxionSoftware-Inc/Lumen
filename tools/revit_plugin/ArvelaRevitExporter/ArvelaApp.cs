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

                RibbonPanel panel = application.CreateRibbonPanel(tabName, "Eksport");
                string assemblyPath = Assembly.GetExecutingAssembly().Location;

                PushButtonData buttonData = new PushButtonData(
                    "ExportToArvela",
                    "Arvela BIMga\nEksport",
                    assemblyPath,
                    "ArvelaRevitExporter.ExportCommand"
                )
                {
                    ToolTip = "Revit loyihasini yo'qotishlarsiz Arvela BIM formatida eksport qilish (RAMdan to'g'ridan-to'g'ri)",
                    LongDescription = "Ushbu buyruq Revit modelidagi barcha devorlar, eshiklar, derazalar, pollar, tomlar va mebellarni to'liq geometriyasi va parametrlari bilan Arvela formatida saqlab beradi."
                };

                panel.AddItem(buttonData);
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
