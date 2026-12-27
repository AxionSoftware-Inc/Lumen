using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace LumenRevitExporter
{
    /// <summary>
    /// Clean WPF configuration modal for Lumen 3D GLB export settings.
    /// </summary>
    internal sealed class LumenExportDialog : Window
    {
        private readonly ComboBox _textureSizeBox;
        private readonly CheckBox _linksCheck;
        private readonly CheckBox _batchFloorsCheck;
        private readonly CheckBox _siteTopoCheck;
        private readonly CheckBox _preBakeCheck;
        private readonly CheckBox _interiorSceneCheck;
        private readonly ComboBox _viewBox;

        public LumenExportOptions Options { get; } = new();
        public int SelectedViewIndex { get; private set; }

        public LumenExportDialog(string defaultFileName, string[] available3DViewNames, bool isAdbPush)
        {
            Title = isAdbPush ? "Lumen 3D — Planshetga Yuborish (ADB)" : "Lumen 3D — GLB / .lumenpkg Eksport";
            Width = 480;
            Height = 435;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            ResizeMode = ResizeMode.NoResize;
            Background = new SolidColorBrush(Color.FromRgb(20, 22, 27));
            Foreground = new SolidColorBrush(Color.FromRgb(236, 239, 244));

            var root = new StackPanel { Margin = new Thickness(20) };

            root.Children.Add(new TextBlock
            {
                Text = isAdbPush ? "Revit -> Planshet (To'g'ridan-to'g'ri ADB)" : "Revit -> Lumen Photorealistic GLB",
                FontSize = 16,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Color.FromRgb(125, 211, 252)),
                Margin = new Thickness(0, 0, 0, 4),
            });

            root.Children.Add(new TextBlock
            {
                Text = $"Model: {defaultFileName}.glb",
                FontSize = 12,
                Foreground = new SolidColorBrush(Color.FromRgb(156, 163, 175)),
                Margin = new Thickness(0, 0, 0, 14),
            });

            root.Children.Add(MakeLabel("3D Ko'rinish (View3D):"));
            _viewBox = new ComboBox
            {
                ItemsSource = available3DViewNames,
                SelectedIndex = 0,
                Margin = new Thickness(0, 2, 0, 10),
                Padding = new Thickness(6, 4, 6, 4),
            };
            root.Children.Add(_viewBox);

            root.Children.Add(MakeLabel("Maksimal Tekstura O'lchami (Planshet VRAM):"));
            _textureSizeBox = new ComboBox
            {
                ItemsSource = new[]
                {
                    "512 px (Ultra Yengil — katta majmualar uchun)",
                    "1024 px (Tavsiya etiladi — balans)",
                    "2048 px (Yuqori Detalizatsiya — interyer)",
                },
                SelectedIndex = 1,
                Margin = new Thickness(0, 2, 0, 12),
                Padding = new Thickness(6, 4, 6, 4),
            };
            root.Children.Add(_textureSizeBox);

            _linksCheck = MakeCheckBox("Bog'langan Revit fayllarini (RVT Links) qo'shish", true);
            _batchFloorsCheck = MakeCheckBox("Qavatma-qavat (Floor_XX) & Interyer streaming guruhlash", true);
            _siteTopoCheck = MakeCheckBox("Atrof yer / Toposolid elementlarini qo'shish", true);
            _interiorSceneCheck = MakeCheckBox("Interyer sahnasi (chiroqlar & xona yoritishi)", false);
            _preBakeCheck = MakeCheckBox("PC Pre-Bake (.lumenpkg — QEM + HLOD + ETC2, planshetda 1-2s)", true);

            root.Children.Add(_linksCheck);
            root.Children.Add(_batchFloorsCheck);
            root.Children.Add(_siteTopoCheck);
            root.Children.Add(_interiorSceneCheck);
            root.Children.Add(_preBakeCheck);

            var buttonRow = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                HorizontalAlignment = HorizontalAlignment.Right,
                Margin = new Thickness(0, 16, 0, 0),
            };

            var cancelBtn = new Button
            {
                Content = "Bekor qilish",
                Width = 100,
                Height = 32,
                Margin = new Thickness(0, 0, 10, 0),
                IsCancel = true,
            };
            var okBtn = new Button
            {
                Content = isAdbPush ? "Eksport & Yuborish" : "Eksport Qilish",
                Width = 140,
                Height = 32,
                IsDefault = true,
                Background = new SolidColorBrush(Color.FromRgb(14, 165, 233)),
                Foreground = Brushes.White,
                FontWeight = FontWeights.SemiBold,
                BorderThickness = new Thickness(0),
            };

            okBtn.Click += (_, _) =>
            {
                Options.MaxTextureSize = _textureSizeBox.SelectedIndex switch
                {
                    0 => 512,
                    2 => 2048,
                    _ => 1024,
                };
                Options.IncludeLinkedModels = _linksCheck.IsChecked == true;
                Options.BatchStaticGeometryByFloor = _batchFloorsCheck.IsChecked == true;
                Options.IncludeSiteTopography = _siteTopoCheck.IsChecked == true;
                Options.IsInteriorScene = _interiorSceneCheck.IsChecked == true;
                Options.ExportLumenPackage = _preBakeCheck.IsChecked == true;
                SelectedViewIndex = Math.Max(0, _viewBox.SelectedIndex);
                DialogResult = true;
            };

            buttonRow.Children.Add(cancelBtn);
            buttonRow.Children.Add(okBtn);
            root.Children.Add(buttonRow);

            Content = root;
        }

        private static TextBlock MakeLabel(string text)
        {
            return new TextBlock
            {
                Text = text,
                FontSize = 12,
                Foreground = new SolidColorBrush(Color.FromRgb(209, 213, 219)),
                Margin = new Thickness(0, 2, 0, 2),
            };
        }

        private static CheckBox MakeCheckBox(string text, bool isChecked)
        {
            return new CheckBox
            {
                Content = text,
                IsChecked = isChecked,
                Foreground = new SolidColorBrush(Color.FromRgb(229, 231, 235)),
                Margin = new Thickness(0, 4, 0, 4),
            };
        }
    }
}
