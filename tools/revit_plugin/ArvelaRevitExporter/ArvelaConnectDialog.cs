using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace ArvelaRevitExporter
{
    public enum ConnectDialogMode
    {
        PushToTablet,
        PullFromTablet
    }

    /// <summary>
    /// Zamonaviy WPF ulanish va sinxronizatsiya dialog oynasi.
    /// Qadimiy VB InputBox o'rniga to'liq professional, qulay interfeys taqdim etadi.
    /// </summary>
    public class ArvelaConnectDialog : Window
    {
        public string SelectedIp { get; private set; } = ArvelaNetworkManager.DefaultIp;
        public int SelectedPort { get; private set; } = ArvelaNetworkManager.DefaultPort;
        public string SelectedToken { get; private set; } = string.Empty;
        public bool IsConfirmed { get; private set; } = false;
        public ExportDisciplineOptions ExportOptions { get; private set; } = ExportDisciplineOptions.All;

        private readonly ConnectDialogMode _mode;
        private readonly ComboBox _ipComboBox;
        private readonly TextBox _portTextBox;
        private readonly PasswordBox _tokenTextBox;
        private readonly TextBlock _statusBadge;
        private readonly Button _actionButton;
        private readonly Button _pingButton;
        private readonly Button _scanButton;
        private readonly ProgressBar _progressBar;
        private readonly CheckBox? _archCheckBox;
        private readonly CheckBox? _structCheckBox;
        private readonly CheckBox? _mepCheckBox;
        private readonly CheckBox? _linksCheckBox;
        private readonly CheckBox? _archContextCheckBox;

        private CancellationTokenSource? _scanCts;

        public ArvelaConnectDialog(ConnectDialogMode mode, string? initialIp = null, string? projectName = null, int linkedModelCount = 0)
        {
            _mode = mode;

            Title = mode == ConnectDialogMode.PushToTablet
                ? "Arvela BIM — Planshetga Uzatish (Wi-Fi)"
                : "Arvela BIM — Planshetdan Qabul Qilish (Wi-Fi)";

            Width = 480;
            Height = mode == ConnectDialogMode.PushToTablet
                ? (linkedModelCount > 0 ? 540 : 500)
                : 430;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            ResizeMode = ResizeMode.NoResize;
            Background = new SolidColorBrush(Color.FromRgb(248, 249, 250));
            FontFamily = new FontFamily("Segoe UI, Arial");

            var mainGrid = new Grid { Margin = new Thickness(24) };
            mainGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Header
            mainGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Project Info
            mainGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Controls
            mainGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Export Disciplines (Push only)
            mainGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // Status
            mainGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Actions

            // 1. Header
            var headerStack = new StackPanel { Margin = new Thickness(0, 0, 0, 16) };
            var titleText = new TextBlock
            {
                Text = mode == ConnectDialogMode.PushToTablet
                    ? "Planshetga Uzatish (Binary Stream)"
                    : "Planshetdagi Loyihani Revitga Yuklash",
                FontSize = 18,
                FontWeight = FontWeights.SemiBold,
                Foreground = new SolidColorBrush(Color.FromRgb(30, 41, 59))
            };
            var subtitleText = new TextBlock
            {
                Text = "Wi-Fi tarmog'i orqali planshetdagi Arvela ilovasi bilan to'g'ridan-to'g'ri aloqa.",
                FontSize = 12,
                Foreground = new SolidColorBrush(Color.FromRgb(100, 116, 139)),
                Margin = new Thickness(0, 4, 0, 0)
            };
            headerStack.Children.Add(titleText);
            headerStack.Children.Add(subtitleText);
            Grid.SetRow(headerStack, 0);
            mainGrid.Children.Add(headerStack);

            // 2. Project Info Banner (agar mavjud bo'lsa)
            if (!string.IsNullOrEmpty(projectName))
            {
                var banner = new Border
                {
                    Background = new SolidColorBrush(Color.FromRgb(241, 245, 249)),
                    BorderBrush = new SolidColorBrush(Color.FromRgb(226, 232, 240)),
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(6),
                    Padding = new Thickness(12, 8, 12, 8),
                    Margin = new Thickness(0, 0, 0, 16)
                };
                var bannerText = new TextBlock
                {
                    Text = $"Loyiha: {projectName}",
                    FontSize = 12,
                    FontWeight = FontWeights.Medium,
                    Foreground = new SolidColorBrush(Color.FromRgb(51, 65, 85))
                };
                banner.Child = bannerText;
                Grid.SetRow(banner, 1);
                mainGrid.Children.Add(banner);
            }

            // 3. Form Controls (IP & Port & Scan)
            var formGrid = new Grid { Margin = new Thickness(0, 0, 0, 12) };
            formGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            formGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(80) });
            formGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            formGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            var ipBoxStack = new StackPanel { Margin = new Thickness(0, 0, 8, 0) };
            var ipLabel = new TextBlock
            {
                Text = "Planshet IP Manzili:",
                FontSize = 12,
                FontWeight = FontWeights.Medium,
                Foreground = new SolidColorBrush(Color.FromRgb(71, 85, 105)),
                Margin = new Thickness(0, 0, 0, 4)
            };

            _ipComboBox = new ComboBox
            {
                IsEditable = true,
                Height = 32,
                FontSize = 13,
                Padding = new Thickness(6, 4, 6, 4)
            };

            var history = ArvelaNetworkManager.LoadDeviceHistory();
            foreach (var h in history)
            {
                _ipComboBox.Items.Add(h);
            }

            if (!string.IsNullOrWhiteSpace(initialIp) && _ipComboBox.Items.Contains(initialIp.Trim()))
            {
                _ipComboBox.SelectedItem = initialIp.Trim();
            }
            else if (_ipComboBox.Items.Count > 0)
            {
                _ipComboBox.SelectedIndex = 0;
            }

            ipBoxStack.Children.Add(ipLabel);
            ipBoxStack.Children.Add(_ipComboBox);
            Grid.SetColumn(ipBoxStack, 0);
            formGrid.Children.Add(ipBoxStack);

            var portBoxStack = new StackPanel();
            var portLabel = new TextBlock
            {
                Text = "Port:",
                FontSize = 12,
                FontWeight = FontWeights.Medium,
                Foreground = new SolidColorBrush(Color.FromRgb(71, 85, 105)),
                Margin = new Thickness(0, 0, 0, 4)
            };
            _portTextBox = new TextBox
            {
                Text = ArvelaNetworkManager.DefaultPort.ToString(),
                Height = 32,
                FontSize = 13,
                Padding = new Thickness(6, 4, 6, 4)
            };
            portBoxStack.Children.Add(portLabel);
            portBoxStack.Children.Add(_portTextBox);
            Grid.SetColumn(portBoxStack, 1);
            formGrid.Children.Add(portBoxStack);

            var tokenStack = new StackPanel { Margin = new Thickness(0, 10, 0, 0) };
            tokenStack.Children.Add(new TextBlock { Text = "Qurilma tokeni (agar yoqilgan bo'lsa):", FontSize = 12 });
            _tokenTextBox = new PasswordBox { Height = 32, FontSize = 13, Padding = new Thickness(6, 4, 6, 4) };
            tokenStack.Children.Add(_tokenTextBox);
            Grid.SetRow(tokenStack, 1);
            Grid.SetColumnSpan(tokenStack, 2);
            formGrid.Children.Add(tokenStack);

            Grid.SetRow(formGrid, 2);
            mainGrid.Children.Add(formGrid);

            if (mode == ConnectDialogMode.PushToTablet)
            {
                var discBorder = new Border
                {
                    Background = new SolidColorBrush(Color.FromRgb(241, 245, 249)),
                    BorderBrush = new SolidColorBrush(Color.FromRgb(226, 232, 240)),
                    BorderThickness = new Thickness(1),
                    CornerRadius = new CornerRadius(6),
                    Padding = new Thickness(12, 8, 12, 8),
                    Margin = new Thickness(0, 0, 0, 12)
                };
                var discStack = new StackPanel();
                discStack.Children.Add(new TextBlock
                {
                    Text = "Eksport bo'limlari (Disciplines):",
                    FontSize = 12,
                    FontWeight = FontWeights.Medium,
                    Foreground = new SolidColorBrush(Color.FromRgb(51, 65, 85)),
                    Margin = new Thickness(0, 0, 0, 6)
                });
                var checkRow = new StackPanel { Orientation = Orientation.Horizontal };
                _archCheckBox = new CheckBox { Content = "Arxitektura", IsChecked = true, Margin = new Thickness(0, 0, 16, 0), FontSize = 12 };
                _structCheckBox = new CheckBox { Content = "Struktura", IsChecked = true, Margin = new Thickness(0, 0, 16, 0), FontSize = 12 };
                _mepCheckBox = new CheckBox { Content = "MEP", IsChecked = true, FontSize = 12 };
                checkRow.Children.Add(_archCheckBox);
                checkRow.Children.Add(_structCheckBox);
                checkRow.Children.Add(_mepCheckBox);
                discStack.Children.Add(checkRow);

                _archContextCheckBox = new CheckBox
                {
                    Content = "Asosiy bino foni (tez, shaffof va tahrirlanmaydigan)",
                    IsChecked = true,
                    IsEnabled = false,
                    Margin = new Thickness(0, 8, 0, 0),
                    FontSize = 12,
                    Foreground = new SolidColorBrush(Color.FromRgb(71, 85, 105))
                };
                _archCheckBox.Checked += (s, e) => { if (_archContextCheckBox != null) _archContextCheckBox.IsEnabled = false; };
                _archCheckBox.Unchecked += (s, e) => { if (_archContextCheckBox != null) _archContextCheckBox.IsEnabled = true; };
                discStack.Children.Add(_archContextCheckBox);

                if (linkedModelCount > 0)
                {
                    _linksCheckBox = new CheckBox
                    {
                        Content = $"Bog'langan modellarni qo'shish ({linkedModelCount} ta Revit Link)",
                        IsChecked = true,
                        Margin = new Thickness(0, 8, 0, 0),
                        FontSize = 12,
                        Foreground = new SolidColorBrush(Color.FromRgb(30, 64, 175))
                    };
                    discStack.Children.Add(_linksCheckBox);
                }

                discBorder.Child = discStack;
                Grid.SetRow(discBorder, 3);
                mainGrid.Children.Add(discBorder);
            }

            // 4. Status Badge & Network Actions (Ping & Scan buttons)
            var statusStack = new StackPanel { Margin = new Thickness(0, 4, 0, 16) };

            var buttonsRow = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 0, 0, 8) };

            _pingButton = new Button
            {
                Content = "Aloqani Tekshirish",
                Height = 28,
                Padding = new Thickness(12, 0, 12, 0),
                Margin = new Thickness(0, 0, 8, 0),
                Background = new SolidColorBrush(Color.FromRgb(241, 245, 249)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(203, 213, 225)),
                Cursor = Cursors.Hand
            };
            _pingButton.Click += async (s, e) => await CheckConnectionAsync();

            _scanButton = new Button
            {
                Content = "Tarmoqni Qidirish (Scan)",
                Height = 28,
                Padding = new Thickness(12, 0, 12, 0),
                Background = new SolidColorBrush(Color.FromRgb(241, 245, 249)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(203, 213, 225)),
                Cursor = Cursors.Hand
            };
            _scanButton.Click += async (s, e) => await ScanNetworkAsync();

            buttonsRow.Children.Add(_pingButton);
            buttonsRow.Children.Add(_scanButton);
            statusStack.Children.Add(buttonsRow);

            _progressBar = new ProgressBar
            {
                Height = 4,
                IsIndeterminate = true,
                Visibility = Visibility.Collapsed,
                Margin = new Thickness(0, 0, 0, 6)
            };
            statusStack.Children.Add(_progressBar);

            _statusBadge = new TextBlock
            {
                Text = "Aloqani tekshirish uchun 'Tekshirish' tugmasini bosing.",
                FontSize = 12,
                Foreground = new SolidColorBrush(Color.FromRgb(100, 116, 139))
            };
            statusStack.Children.Add(_statusBadge);

            Grid.SetRow(statusStack, 4);
            mainGrid.Children.Add(statusStack);

            // 5. Actions Row (Confirm & Cancel)
            var actionGrid = new Grid();
            actionGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            actionGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            actionGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var cancelButton = new Button
            {
                Content = "Bekor qilish",
                Width = 100,
                Height = 34,
                Margin = new Thickness(0, 0, 8, 0),
                Background = new SolidColorBrush(Color.FromRgb(241, 245, 249)),
                BorderBrush = new SolidColorBrush(Color.FromRgb(203, 213, 225)),
                Cursor = Cursors.Hand
            };
            cancelButton.Click += (s, e) => { DialogResult = false; Close(); };

            _actionButton = new Button
            {
                Content = mode == ConnectDialogMode.PushToTablet ? "Planshetga Uzatish" : "Qabul Qilish",
                Width = 140,
                Height = 34,
                FontWeight = FontWeights.SemiBold,
                Foreground = Brushes.White,
                Background = new SolidColorBrush(Color.FromRgb(37, 99, 235)), // Blue-600
                BorderThickness = new Thickness(0),
                Cursor = Cursors.Hand
            };
            _actionButton.Click += (s, e) => ConfirmSelection();

            Grid.SetColumn(cancelButton, 1);
            Grid.SetColumn(_actionButton, 2);
            actionGrid.Children.Add(cancelButton);
            actionGrid.Children.Add(_actionButton);

            Grid.SetRow(actionGrid, 5);
            mainGrid.Children.Add(actionGrid);

            Content = mainGrid;

            // Avtomatik orqa fonda tezkor tekshirish
            Loaded += async (s, e) => await CheckConnectionAsync();
        }

        private async Task CheckConnectionAsync()
        {
            string ip = _ipComboBox.Text.Trim();
            if (string.IsNullOrEmpty(ip)) return;

            int port = int.TryParse(_portTextBox.Text.Trim(), out int p) ? p : ArvelaNetworkManager.DefaultPort;

            _progressBar.Visibility = Visibility.Visible;
            _statusBadge.Text = "Planshet bilan bog'lanilmoqda...";
            _statusBadge.Foreground = new SolidColorBrush(Color.FromRgb(100, 116, 139));
            _pingButton.IsEnabled = false;

            try
            {
                var res = await ArvelaNetworkManager.PingDeviceAsync(ip, port);
                if (res.IsOnline)
                {
                    _statusBadge.Text = $"✓ {res.StatusMessage}";
                    _statusBadge.Foreground = new SolidColorBrush(Color.FromRgb(22, 163, 74)); // Green
                }
                else
                {
                    _statusBadge.Text = $"✕ {res.StatusMessage}";
                    _statusBadge.Foreground = new SolidColorBrush(Color.FromRgb(220, 38, 38)); // Red
                }
            }
            finally
            {
                _progressBar.Visibility = Visibility.Collapsed;
                _pingButton.IsEnabled = true;
            }
        }

        private async Task ScanNetworkAsync()
        {
            int port = int.TryParse(_portTextBox.Text.Trim(), out int p) ? p : ArvelaNetworkManager.DefaultPort;

            _scanCts?.Cancel();
            _scanCts = new CancellationTokenSource();

            _progressBar.Visibility = Visibility.Visible;
            _scanButton.IsEnabled = false;

            var progress = new Progress<string>(msg =>
            {
                _statusBadge.Text = msg;
                _statusBadge.Foreground = new SolidColorBrush(Color.FromRgb(100, 116, 139));
            });

            try
            {
                var found = await ArvelaNetworkManager.SafeDiscoverDevicesAsync(port, progress, _scanCts.Token);
                if (found.Count > 0)
                {
                    foreach (var ip in found)
                    {
                        if (!_ipComboBox.Items.Contains(ip))
                        {
                            _ipComboBox.Items.Insert(0, ip);
                        }
                    }
                    _ipComboBox.SelectedItem = found[0];
                    _statusBadge.Text = $"✓ Tarmoqda {found.Count} ta qurilma topildi!";
                    _statusBadge.Foreground = new SolidColorBrush(Color.FromRgb(22, 163, 74));
                }
                else
                {
                    _statusBadge.Text = "Tarmoqda ochiq Arvela ilovasi topilmadi. IP manzilni qo'lda kiriting.";
                    _statusBadge.Foreground = new SolidColorBrush(Color.FromRgb(202, 138, 4)); // Yellow/Amber
                }
            }
            catch (Exception ex)
            {
                _statusBadge.Text = $"Qidiruv xatoligi: {ex.Message}";
                _statusBadge.Foreground = new SolidColorBrush(Color.FromRgb(220, 38, 38));
            }
            finally
            {
                _progressBar.Visibility = Visibility.Collapsed;
                _scanButton.IsEnabled = true;
            }
        }

        private void ConfirmSelection()
        {
            string ip = _ipComboBox.Text.Trim();
            if (string.IsNullOrWhiteSpace(ip))
            {
                MessageBox.Show("Iltimos, planshet IP manzilini kiriting.", "Arvela BIM", MessageBoxButton.OK, MessageBoxImage.Warning);
                return;
            }

            int port = int.TryParse(_portTextBox.Text.Trim(), out int p) ? p : ArvelaNetworkManager.DefaultPort;

            if (_mode == ConnectDialogMode.PushToTablet)
            {
                bool incArch = _archCheckBox?.IsChecked == true;
                bool incStruct = _structCheckBox?.IsChecked == true;
                bool incMep = _mepCheckBox?.IsChecked == true;
                if (!incArch && !incStruct && !incMep)
                {
                    _statusBadge.Text = "Kamida bitta bo'limni (Arxitektura, Struktura yoki MEP) tanlang.";
                    _statusBadge.Foreground = new SolidColorBrush(Color.FromRgb(220, 38, 38));
                    return;
                }
                ExportOptions = new ExportDisciplineOptions
                {
                    IncludeArchitecture = incArch,
                    IncludeStructure = incStruct,
                    IncludeMep = incMep,
                    IncludeLinkedModels = _linksCheckBox == null || _linksCheckBox.IsChecked == true,
                    IncludeArchitectureContext = _archContextCheckBox == null || _archContextCheckBox.IsChecked == true
                };
            }

            SelectedIp = ip;
            SelectedPort = port;
            SelectedToken = _tokenTextBox.Password.Trim();
            IsConfirmed = true;

            ArvelaNetworkManager.SaveDeviceToHistory(ip);

            DialogResult = true;
            Close();
        }

        protected override void OnClosed(EventArgs e)
        {
            _scanCts?.Cancel();
            base.OnClosed(e);
        }
    }
}
