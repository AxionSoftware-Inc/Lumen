using System;
using System.Reflection;
using System.Windows.Media;
using Autodesk.Revit.UI;

namespace ArvelaRevitExporter
{
    public class ArvelaApp : IExternalApplication
    {
        public Result OnStartup(UIControlledApplication application)
        {
            try
            {
                string tabName = "Kanso";
                try
                {
                    application.CreateRibbonTab(tabName);
                }
                catch
                {
                    // Tab allaqachon mavjud bo'lishi mumkin
                }

                string assemblyPath = Assembly.GetExecutingAssembly().Location;

                // Bitta qatorda, dropdownsiz asosiy Kanso tugmalari
                RibbonPanel panel = application.CreateRibbonPanel(tabName, "Kanso");

                PushButtonData googleShareBtn = new PushButtonData(
                    "KansoGoogleShare",
                    "Google\nYuborish",
                    assemblyPath,
                    "ArvelaRevitExporter.GoogleShareCommand"
                )
                {
                    ToolTip = "Loyihani Google orqali foydalanuvchilarga yuborish (Canva uslubida)",
                    LongDescription = "Ro'yxatdan o'tgan Google foydalanuvchilarini email yoki ism orqali qidirib, loyihani to'g'ridan-to'g'ri ulashing.",
                    LargeImage = KansoUiTheme.RenderBadgeIcon(32, Color.FromRgb(26, 115, 232), "G"),
                    Image = KansoUiTheme.RenderBadgeIcon(16, Color.FromRgb(26, 115, 232), "G")
                };

                PushButtonData exportBtn = new PushButtonData(
                    "ExportToKanso",
                    "Faylga\nEksport",
                    assemblyPath,
                    "ArvelaRevitExporter.ExportCommand"
                )
                {
                    ToolTip = "Revit loyihasini Kanso Binary (*.tbe.bin) formatida saqlash",
                    LongDescription = "Modeldagi barcha elementlarni ixcham binary formatda saqlab beradi.",
                    LargeImage = RevitCompat.LoadEmbeddedPng("export_bin_32.png")
                        ?? KansoUiTheme.RenderBadgeIcon(32, Color.FromRgb(15, 118, 110), "EX"),
                    Image = RevitCompat.LoadEmbeddedPng("export_bin_16.png")
                        ?? KansoUiTheme.RenderBadgeIcon(16, Color.FromRgb(15, 118, 110), "EX")
                };

                PushButtonData importBtn = new PushButtonData(
                    "ImportFromKanso",
                    "Fayldan\nImport",
                    assemblyPath,
                    "ArvelaRevitExporter.ImportFileCommand"
                )
                {
                    ToolTip = "Kanso Binary (*.tbe.bin) faylini Revitga yuklash",
                    LongDescription = "Planshetdan eksport qilingan binary loyihani Revit modeliga import qiladi.",
                    LargeImage = RevitCompat.LoadEmbeddedPng("import_bin_32.png")
                        ?? KansoUiTheme.RenderBadgeIcon(32, Color.FromRgb(71, 85, 105), "IM"),
                    Image = RevitCompat.LoadEmbeddedPng("import_bin_16.png")
                        ?? KansoUiTheme.RenderBadgeIcon(16, Color.FromRgb(71, 85, 105), "IM")
                };

                PushButtonData googleAccountBtn = new PushButtonData(
                    "KansoGoogleAccount",
                    "Google\nHisob",
                    assemblyPath,
                    "ArvelaRevitExporter.GoogleAccountCommand"
                )
                {
                    ToolTip = "Google hisobni ulash yoki almashtirish",
                    LongDescription = $"Kanso Google OAuth 2.0 ({KansoAuthConfig.DesktopClientId})",
                    LargeImage = KansoUiTheme.RenderBadgeIcon(32, Color.FromRgb(15, 23, 42), "ID"),
                    Image = KansoUiTheme.RenderBadgeIcon(16, Color.FromRgb(15, 23, 42), "ID")
                };

                panel.AddItem(googleShareBtn);
                panel.AddItem(exportBtn);
                panel.AddItem(importBtn);
                panel.AddItem(googleAccountBtn);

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
