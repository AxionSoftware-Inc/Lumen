using System;
using System.IO;
using System.Reflection;
using System.Windows.Media.Imaging;
using Autodesk.Revit.DB;

namespace ArvelaRevitExporter
{
    /// <summary>
    /// Revit API va .NET Framework 4.8 / .NET 8 versiyalararo moslik qatlami (Compatibility Layer).
    /// Revit 2021, 2022, 2023, 2024, 2025 va 2026 versiyalarida bir xil barqaror ishlashni ta'minlaydi.
    /// </summary>
    public static class RevitCompat
    {
#if REVIT2024_OR_GREATER
        public const BuiltInCategory ToposolidCategory = BuiltInCategory.OST_Toposolid;
#else
        public const BuiltInCategory ToposolidCategory = (BuiltInCategory)(-9999999);
#endif

        public static BuiltInCategory GetBuiltInCategory(Category? category) =>
            category == null ? BuiltInCategory.INVALID : (BuiltInCategory)category.Id.GetId();

        public static double Clamp(double value, double min, double max) =>
            Math.Min(max, Math.Max(min, value));

        /// <summary>
        /// ElementId ni xavfsiz long (int64) qiymat sifatida olish.
        /// Revit 2024+ da ElementId.Value, Revit 2021-2023 da ElementId.IntegerValue ishlatiladi.
        /// </summary>
        public static long GetId(this ElementId id)
        {
            if (id == null) return -1;
#if REVIT2024_OR_GREATER
            return id.Value;
#else
            // Revit 2021-2023 da IntegerValue int bo'ladi, lekin runtime'da reflection orqali
            // yoki shartli direktiva bilan xavfsiz olinadi:
            try
            {
                var valProp = typeof(ElementId).GetProperty("Value");
                if (valProp != null)
                {
                    return (long)valProp.GetValue(id);
                }
            }
            catch { }
            return (long)id.IntegerValue;
#endif
        }

        /// <summary>
        /// long qiymatdan ElementId hosil qilish.
        /// </summary>
        public static ElementId ToElementId(long id)
        {
#if REVIT2024_OR_GREATER
            return new ElementId(id);
#else
            return new ElementId((int)id);
#endif
        }

        /// <summary>
        /// BuiltInCategory dan ElementId hosil qilish.
        /// </summary>
        public static ElementId ToCategoryId(BuiltInCategory bic)
        {
            return new ElementId(bic);
        }

        /// <summary>
        /// Yig'ma (Assembly) ichiga o'rnatilgan PNG resursidan WPF BitmapSource yuklash.
        /// Ribbon piktogrammalari (32x32 va 16x16) uchun ishlatiladi.
        /// </summary>
        public static BitmapSource? LoadEmbeddedPng(string resourceName)
        {
            try
            {
                var assembly = Assembly.GetExecutingAssembly();
                using var stream = assembly.GetManifestResourceStream(resourceName);
                if (stream == null)
                {
                    // Agar resurs topilmasa, nomi orqali qidirish
                    foreach (var name in assembly.GetManifestResourceNames())
                    {
                        if (name.EndsWith(resourceName, StringComparison.OrdinalIgnoreCase))
                        {
                            using var foundStream = assembly.GetManifestResourceStream(name);
                            if (foundStream != null)
                            {
                                return CreateBitmapFromStream(foundStream);
                            }
                        }
                    }
                    return null;
                }
                return CreateBitmapFromStream(stream);
            }
            catch
            {
                return null;
            }
        }

        private static BitmapSource CreateBitmapFromStream(Stream stream)
        {
            var decoder = BitmapDecoder.Create(
                stream,
                BitmapCreateOptions.PreservePixelFormat,
                BitmapCacheOption.OnLoad
            );
            return decoder.Frames[0];
        }
    }
}
