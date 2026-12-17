using System;
using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Autodesk.Revit.DB;

namespace LumenRevitExporter
{
    internal static class RevitCompat
    {
#if REVIT2024_OR_GREATER
        public const BuiltInCategory ToposolidCategory = BuiltInCategory.OST_Toposolid;
#else
        public const BuiltInCategory ToposolidCategory = (BuiltInCategory)(-9999999);
#endif

        public static long GetId(this ElementId? id)
        {
            if (id == null) return -1;
#if REVIT2024_OR_GREATER
            return id.Value;
#else
            try
            {
                var prop = typeof(ElementId).GetProperty("Value");
                if (prop != null) return (long)(prop.GetValue(id) ?? -1L);
            }
            catch { }
            return (long)id.IntegerValue;
#endif
        }

        public static BuiltInCategory GetBuiltInCategory(Category? category)
        {
            if (category == null) return BuiltInCategory.INVALID;
            return (BuiltInCategory)category.Id.GetId();
        }

        public static (long SymbolId, string UniqueKey) GetInstanceSymbolInfo(InstanceNode node)
        {
#if REVIT2024_OR_GREATER
            SymbolGeometryId sgid = node.GetSymbolGeometryId();
            return (sgid.SymbolId.GetId(), sgid.AsUniqueIdentifier());
#else
            try
            {
                var m = typeof(InstanceNode).GetMethod("GetSymbolId");
                if (m?.Invoke(node, null) is ElementId id)
                {
                    long sid = id.GetId();
                    return (sid, sid.ToString());
                }
            }
            catch { }
            string fallback = node.NodeName ?? "Instance";
            return (-1, fallback);
#endif
        }

        public static BitmapSource RenderBadgeIcon(int size, System.Windows.Media.Color bgColor, string glyph)
        {
            var visual = new DrawingVisual();
            using (var dc = visual.RenderOpen())
            {
                double radius = size * 0.22;
                var rect = new Rect(0, 0, size, size);
                dc.DrawRoundedRectangle(new SolidColorBrush(bgColor), null, rect, radius, radius);

                var formatted = new System.Windows.Media.FormattedText(
                    glyph,
                    System.Globalization.CultureInfo.InvariantCulture,
                    FlowDirection.LeftToRight,
                    new Typeface(new FontFamily("Segoe UI"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal),
                    size * (glyph.Length > 2 ? 0.30 : 0.38),
                    Brushes.White,
                    1.0);
                double x = (size - formatted.Width) * 0.5;
                double y = (size - formatted.Height) * 0.5;
                dc.DrawText(formatted, new System.Windows.Point(x, y));
            }
            var bmp = new RenderTargetBitmap(size, size, 96, 96, PixelFormats.Pbgra32);
            bmp.Render(visual);
            bmp.Freeze();
            return bmp;
        }
    }
}
