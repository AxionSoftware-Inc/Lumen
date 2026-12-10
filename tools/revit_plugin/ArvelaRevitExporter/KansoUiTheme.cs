using System;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ArvelaRevitExporter
{
    /// <summary>
    /// Centralized Kanso Studio WPF palette, typography, card builders, and
    /// crisp programmatic vector icons for the Revit Ribbon.
    /// </summary>
    public static class KansoUiTheme
    {
        public static readonly SolidColorBrush BgWindow = new SolidColorBrush(Color.FromRgb(248, 250, 252));
        public static readonly SolidColorBrush BgCard = new SolidColorBrush(Colors.White);
        public static readonly SolidColorBrush BgHeader = new SolidColorBrush(Color.FromRgb(15, 23, 42));
        public static readonly SolidColorBrush BgSubtle = new SolidColorBrush(Color.FromRgb(241, 245, 249));
        public static readonly SolidColorBrush BorderSubtle = new SolidColorBrush(Color.FromRgb(226, 232, 240));
        public static readonly SolidColorBrush TextPrimary = new SolidColorBrush(Color.FromRgb(15, 23, 42));
        public static readonly SolidColorBrush TextSecondary = new SolidColorBrush(Color.FromRgb(100, 116, 139));
        public static readonly SolidColorBrush AccentBlue = new SolidColorBrush(Color.FromRgb(37, 99, 235));
        public static readonly SolidColorBrush AccentTeal = new SolidColorBrush(Color.FromRgb(15, 118, 110));
        public static readonly SolidColorBrush AccentAmber = new SolidColorBrush(Color.FromRgb(217, 119, 6));
        public static readonly SolidColorBrush AccentRed = new SolidColorBrush(Color.FromRgb(220, 38, 38));
        public static readonly SolidColorBrush AccentGoogle = new SolidColorBrush(Color.FromRgb(26, 115, 232));

        public static Border CreateHeaderBanner(string title, string subtitle, string badgeText = "KANSO STUDIO")
        {
            var border = new Border
            {
                Background = BgHeader,
                Padding = new Thickness(22, 16, 22, 16)
            };

            var grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var stack = new StackPanel();
            var titleBlock = new TextBlock
            {
                Text = title,
                FontSize = 17,
                FontWeight = FontWeights.SemiBold,
                Foreground = Brushes.White
            };
            var subBlock = new TextBlock
            {
                Text = subtitle,
                FontSize = 11.5,
                Foreground = new SolidColorBrush(Color.FromRgb(148, 163, 184)),
                Margin = new Thickness(0, 3, 0, 0),
                TextWrapping = TextWrapping.Wrap
            };
            stack.Children.Add(titleBlock);
            stack.Children.Add(subBlock);

            var badge = new Border
            {
                Background = new SolidColorBrush(Color.FromRgb(30, 41, 59)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(51, 65, 85)),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(10, 4, 10, 4),
                VerticalAlignment = VerticalAlignment.Top,
                Margin = new Thickness(12, 0, 0, 0),
                Child = new TextBlock
                {
                    Text = badgeText,
                    FontSize = 10,
                    FontWeight = FontWeights.Bold,
                    Foreground = new SolidColorBrush(Color.FromRgb(96, 165, 250))
                }
            };

            Grid.SetColumn(stack, 0);
            Grid.SetColumn(badge, 1);
            grid.Children.Add(stack);
            grid.Children.Add(badge);
            border.Child = grid;
            return border;
        }

        public static Border CreateCard(UIElement child, Thickness? margin = null, Thickness? padding = null)
        {
            return new Border
            {
                Background = BgCard,
                BorderBrush = BorderSubtle,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(8),
                Padding = padding ?? new Thickness(14),
                Margin = margin ?? new Thickness(0, 0, 0, 12),
                Child = child
            };
        }

        public static Button CreatePrimaryButton(string text, SolidColorBrush? bg = null, double width = 175)
        {
            var btn = new Button
            {
                Content = text,
                Width = width,
                Height = 36,
                FontSize = 13,
                FontWeight = FontWeights.SemiBold,
                Background = bg ?? AccentBlue,
                Foreground = Brushes.White,
                BorderThickness = new Thickness(0),
                Cursor = System.Windows.Input.Cursors.Hand
            };
            return btn;
        }

        public static Button CreateSecondaryButton(string text, double width = 100)
        {
            return new Button
            {
                Content = text,
                Width = width,
                Height = 36,
                FontSize = 12.5,
                Background = BgCard,
                Foreground = TextPrimary,
                BorderBrush = BorderSubtle,
                BorderThickness = new Thickness(1),
                Cursor = System.Windows.Input.Cursors.Hand
            };
        }

        /// <summary>
        /// Renders a crisp programmatic icon for the Revit Ribbon so every button
        /// has a clean 16x16 / 32x32 Kanso visual without external asset drift.
        /// </summary>
        public static BitmapSource RenderBadgeIcon(int size, Color bgColor, string glyph)
        {
            var dv = new DrawingVisual();
            using (var dc = dv.RenderOpen())
            {
                double pad = size * 0.06;
                double rectSize = size - pad * 2;
                double radius = size * 0.22;
                var bgBrush = new SolidColorBrush(bgColor);
                var borderPen = new Pen(new SolidColorBrush(Color.FromArgb(60, 255, 255, 255)), Math.Max(1.0, size * 0.04));
                dc.DrawRoundedRectangle(bgBrush, borderPen, new Rect(pad, pad, rectSize, rectSize), radius, radius);

                var ft = new FormattedText(
                    glyph,
                    System.Globalization.CultureInfo.InvariantCulture,
                    FlowDirection.LeftToRight,
                    new Typeface(new FontFamily("Segoe UI"), FontStyles.Normal, FontWeights.Bold, FontStretches.Normal),
                    size * 0.42,
                    Brushes.White,
                    1.0);
                double x = (size - ft.Width) * 0.5;
                double y = (size - ft.Height) * 0.5 - size * 0.02;
                dc.DrawText(ft, new Point(x, y));
            }

            var rtb = new RenderTargetBitmap(size, size, 96, 96, PixelFormats.Pbgra32);
            rtb.Render(dv);
            rtb.Freeze();
            return rtb;
        }
    }
}
