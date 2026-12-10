using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace ArvelaRevitExporter
{
    public enum GoogleDialogMode
    {
        Share,
        Account
    }

    /// <summary>
    /// Canva-style Google Share & Account dialog for Kanso Revit Connector.
    /// Lists all registered Google users with live email/username search and
    /// one-click project sharing.
    /// </summary>
    public sealed class KansoGoogleDialog : Window
    {
        public bool IsConfirmed { get; private set; }
        public GoogleSessionInfo Session { get; private set; }
        public List<string> SelectedRecipientEmails { get; } = new List<string>();
        public ExportDisciplineOptions ExportOptions { get; private set; } = ExportDisciplineOptions.All;

        private readonly GoogleDialogMode _mode;
        private readonly TextBlock _accountTitle;
        private readonly TextBlock _accountSubtitle;
        private readonly Button _authButton;
        private readonly Button _signOutButton;
        private readonly TextBlock _statusText;
        private readonly TextBox? _searchBox;
        private readonly StackPanel? _usersStack;
        private readonly Button? _actionButton;
        private readonly CheckBox? _archCheckBox;
        private readonly CheckBox? _structCheckBox;
        private readonly CheckBox? _mepCheckBox;
        private readonly CheckBox? _linksCheckBox;

        private List<KansoGoogleUser> _allUsers = new List<KansoGoogleUser>();
        private readonly HashSet<string> _checkedEmails = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        public KansoGoogleDialog(GoogleDialogMode mode, string? projectName = null, int linkedModelCount = 0)
        {
            _mode = mode;
            Session = GoogleDriveSyncService.LoadSession();
            _allUsers = GoogleDriveSyncService.LoadUserDirectory();

            Title = mode == GoogleDialogMode.Share
                ? "Kanso — Google orqali ulashish"
                : "Kanso — Google Hisob";

            Width = 520;
            Height = mode == GoogleDialogMode.Account ? 380 : 620;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            ResizeMode = ResizeMode.NoResize;
            Background = KansoUiTheme.BgWindow;
            FontFamily = new FontFamily("Segoe UI, Arial");

            var root = new DockPanel();

            var header = KansoUiTheme.CreateHeaderBanner(
                mode == GoogleDialogMode.Share
                    ? "Google orqali loyihani ulashish"
                    : "Google OAuth 2.0 Hisob",
                mode == GoogleDialogMode.Share
                    ? $"Loyiha: {projectName ?? "Revit Model"}  •  Email yoki ism bo'yicha qidiring"
                    : $"Client ID: {KansoAuthConfig.DesktopClientId}",
                "KANSO SHARE"
            );
            DockPanel.SetDock(header, Dock.Top);
            root.Children.Add(header);

            var body = new Grid { Margin = new Thickness(22, 16, 22, 18) };
            body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Account card
            body.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) }); // Share / Info
            body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Discipline options (Share)
            body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Status
            body.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto }); // Buttons

            // 1. Account Card
            var accGrid = new Grid();
            accGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            accGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var accStack = new StackPanel();
            _accountTitle = new TextBlock
            {
                FontSize = 13.5,
                FontWeight = FontWeights.SemiBold,
                Foreground = KansoUiTheme.TextPrimary
            };
            _accountSubtitle = new TextBlock
            {
                FontSize = 11.5,
                Foreground = KansoUiTheme.TextSecondary,
                Margin = new Thickness(0, 2, 0, 0)
            };
            accStack.Children.Add(_accountTitle);
            accStack.Children.Add(_accountSubtitle);

            var accBtns = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            _authButton = KansoUiTheme.CreatePrimaryButton("Google bilan kirish", KansoUiTheme.AccentGoogle, 145);
            _authButton.Height = 32;
            _authButton.FontSize = 12;
            _authButton.Click += async (_, __) => await HandleSignInAsync();

            _signOutButton = KansoUiTheme.CreateSecondaryButton("Chiqish", 78);
            _signOutButton.Height = 32;
            _signOutButton.Margin = new Thickness(8, 0, 0, 0);
            _signOutButton.Click += (_, __) =>
            {
                GoogleDriveSyncService.SignOut();
                Session = new GoogleSessionInfo();
                RefreshAccountUi();
                _statusText.Text = "Google hisobdan chiqildi.";
            };

            accBtns.Children.Add(_authButton);
            accBtns.Children.Add(_signOutButton);
            Grid.SetColumn(accStack, 0);
            Grid.SetColumn(accBtns, 1);
            accGrid.Children.Add(accStack);
            accGrid.Children.Add(accBtns);

            var accCard = KansoUiTheme.CreateCard(accGrid);
            Grid.SetRow(accCard, 0);
            body.Children.Add(accCard);

            // 2. Canva-style People Search & Directory
            if (mode == GoogleDialogMode.Share)
            {
                var shareGrid = new Grid();
                shareGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                shareGrid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                shareGrid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });

                var titleRow = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
                var refreshUsersBtn = KansoUiTheme.CreateSecondaryButton("Yangilash", 82);
                refreshUsersBtn.Height = 26;
                refreshUsersBtn.FontSize = 11;
                refreshUsersBtn.Click += async (_, __) => await RefreshUsersFromCloudAsync();
                DockPanel.SetDock(refreshUsersBtn, Dock.Right);
                titleRow.Children.Add(refreshUsersBtn);
                titleRow.Children.Add(new TextBlock
                {
                    Text = "Foydalanuvchilar (email yoki ism):",
                    FontSize = 12.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = KansoUiTheme.TextPrimary,
                    VerticalAlignment = VerticalAlignment.Center
                });

                _searchBox = new TextBox
                {
                    Height = 34,
                    Padding = new Thickness(10, 6, 10, 6),
                    FontSize = 12.5,
                    BorderBrush = KansoUiTheme.BorderSubtle,
                    BorderThickness = new Thickness(1),
                    Margin = new Thickness(0, 0, 0, 8),
                    ToolTip = "Email yoki foydalanuvchi ismini kiriting..."
                };
                _searchBox.TextChanged += (_, __) => RenderUserList();

                _usersStack = new StackPanel();
                var scroll = new ScrollViewer
                {
                    VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                    Background = KansoUiTheme.BgSubtle,
                    Padding = new Thickness(6),
                    Content = _usersStack
                };

                Grid.SetRow(titleRow, 0);
                Grid.SetRow(_searchBox, 1);
                Grid.SetRow(scroll, 2);
                shareGrid.Children.Add(titleRow);
                shareGrid.Children.Add(_searchBox);
                shareGrid.Children.Add(scroll);

                var card = KansoUiTheme.CreateCard(shareGrid);
                Grid.SetRow(card, 1);
                body.Children.Add(card);

                // 3. Compact discipline options
                var discPanel = new WrapPanel { Margin = new Thickness(0, 0, 0, 6) };
                _archCheckBox = new CheckBox { Content = "Arxitektura", IsChecked = true, Margin = new Thickness(0, 0, 14, 4), FontSize = 11.5 };
                _structCheckBox = new CheckBox { Content = "Struktura", IsChecked = true, Margin = new Thickness(0, 0, 14, 4), FontSize = 11.5 };
                _mepCheckBox = new CheckBox { Content = "MEP", IsChecked = true, Margin = new Thickness(0, 0, 14, 4), FontSize = 11.5 };
                discPanel.Children.Add(_archCheckBox);
                discPanel.Children.Add(_structCheckBox);
                discPanel.Children.Add(_mepCheckBox);
                if (linkedModelCount > 0)
                {
                    _linksCheckBox = new CheckBox
                    {
                        Content = $"Linklar ({linkedModelCount})",
                        IsChecked = true,
                        FontSize = 11.5
                    };
                    discPanel.Children.Add(_linksCheckBox);
                }
                var optCard = KansoUiTheme.CreateCard(discPanel, new Thickness(0, 0, 0, 10), new Thickness(12, 8, 12, 6));
                Grid.SetRow(optCard, 2);
                body.Children.Add(optCard);
            }
            else
            {
                var infoStack = new StackPanel();
                infoStack.Children.Add(new TextBlock
                {
                    Text = "Google OAuth 2.0",
                    FontSize = 13,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = KansoUiTheme.TextPrimary,
                    Margin = new Thickness(0, 0, 0, 6)
                });
                infoStack.Children.Add(new TextBlock
                {
                    Text = "Kanso Revit va planshet ilovasi bir xil Google hisoblar orqali modellarni ulashadi.\n\n" +
                           $"Desktop Client ID:\n{KansoAuthConfig.DesktopClientId}",
                    FontSize = 11.5,
                    Foreground = KansoUiTheme.TextSecondary,
                    TextWrapping = TextWrapping.Wrap
                });
                var card = KansoUiTheme.CreateCard(infoStack);
                card.VerticalAlignment = VerticalAlignment.Top;
                Grid.SetRow(card, 1);
                body.Children.Add(card);
            }

            // 4. Status
            _statusText = new TextBlock
            {
                FontSize = 11.5,
                Foreground = KansoUiTheme.TextSecondary,
                Margin = new Thickness(2, 0, 2, 10),
                TextWrapping = TextWrapping.Wrap
            };
            Grid.SetRow(_statusText, 3);
            body.Children.Add(_statusText);

            // 5. Buttons
            var btnPanel = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
            var cancelBtn = KansoUiTheme.CreateSecondaryButton(mode == GoogleDialogMode.Account ? "Yopish" : "Bekor qilish", 105);
            cancelBtn.Click += (_, __) => { DialogResult = false; Close(); };

            if (mode == GoogleDialogMode.Share)
            {
                _actionButton = KansoUiTheme.CreatePrimaryButton("Yuborish", KansoUiTheme.AccentBlue, 160);
                _actionButton.Margin = new Thickness(10, 0, 0, 0);
                _actionButton.IsEnabled = Session.IsSignedIn;
                _actionButton.Click += OnActionClick;
                btnPanel.Children.Add(cancelBtn);
                btnPanel.Children.Add(_actionButton);
            }
            else
            {
                btnPanel.Children.Add(cancelBtn);
            }

            Grid.SetRow(btnPanel, 4);
            body.Children.Add(btnPanel);

            root.Children.Add(body);
            Content = root;

            RefreshAccountUi();
            if (mode == GoogleDialogMode.Share)
            {
                RenderUserList();
                if (Session.IsSignedIn)
                {
                    Loaded += async (_, __) => await RefreshUsersFromCloudAsync();
                }
            }
        }

        private void RefreshAccountUi()
        {
            if (Session.IsSignedIn)
            {
                _accountTitle.Text = string.IsNullOrWhiteSpace(Session.DisplayName) ? "Google hisob ulangan" : Session.DisplayName;
                _accountSubtitle.Text = string.IsNullOrWhiteSpace(Session.Email) ? "Faol" : Session.Email;
                _authButton.Content = "Almashtirish";
                _signOutButton.Visibility = Visibility.Visible;
                if (_actionButton != null)
                    _actionButton.IsEnabled = true;
            }
            else
            {
                _accountTitle.Text = "Google hisob ulanmagan";
                _accountSubtitle.Text = "Ulashish uchun Google hisobingizga kiring";
                _authButton.Content = "Google bilan kirish";
                _signOutButton.Visibility = Visibility.Collapsed;
                if (_actionButton != null)
                    _actionButton.IsEnabled = false;
            }
        }

        private async Task HandleSignInAsync()
        {
            _authButton.IsEnabled = false;
            _statusText.Text = "Brauzerda Google OAuth oynasi ochilmoqda...";
            _statusText.Foreground = KansoUiTheme.AccentBlue;
            try
            {
                Session = await GoogleDriveSyncService.SignInInteractiveAsync();
                RefreshAccountUi();
                _statusText.Text = $"Ulandi: {Session.Email}";
                _statusText.Foreground = KansoUiTheme.AccentTeal;
                if (_mode == GoogleDialogMode.Share)
                    await RefreshUsersFromCloudAsync();
            }
            catch (Exception ex)
            {
                _statusText.Text = $"Kirishda xato: {ex.Message}";
                _statusText.Foreground = KansoUiTheme.AccentRed;
            }
            finally
            {
                _authButton.IsEnabled = true;
            }
        }

        private async Task RefreshUsersFromCloudAsync()
        {
            if (_usersStack == null) return;
            try
            {
                Session = await GoogleDriveSyncService.EnsureValidSessionAsync();
                _allUsers = await GoogleDriveSyncService.SyncAndListUsersAsync(Session);
                RenderUserList();
                _statusText.Text = $"{_allUsers.Count} ta ro'yxatdan o'tgan foydalanuvchi topildi.";
                _statusText.Foreground = KansoUiTheme.TextSecondary;
            }
            catch (Exception ex)
            {
                _statusText.Text = $"Ro'yxatni yangilashda xato: {ex.Message}";
                _statusText.Foreground = KansoUiTheme.AccentRed;
            }
        }

        private void RenderUserList()
        {
            if (_usersStack == null) return;
            _usersStack.Children.Clear();
            string query = (_searchBox?.Text ?? string.Empty).Trim();
            string qLower = query.ToLowerInvariant();

            var filtered = string.IsNullOrEmpty(qLower)
                ? _allUsers
                : _allUsers.Where(u =>
                    u.Email.ToLowerInvariant().Contains(qLower) ||
                    u.DisplayName.ToLowerInvariant().Contains(qLower)).ToList();

            // If user typed a new email not in directory, offer instant add/share like Canva
            bool looksLikeEmail = query.Contains("@") && query.Contains(".");
            bool alreadyInList = filtered.Any(u => string.Equals(u.Email, query, StringComparison.OrdinalIgnoreCase));
            if (looksLikeEmail && !alreadyInList)
            {
                var customUser = new KansoGoogleUser { Email = query, DisplayName = query.Split('@')[0] };
                _usersStack.Children.Add(BuildUserRow(customUser, isNewInvite: true));
            }

            if (filtered.Count == 0 && (!looksLikeEmail || alreadyInList))
            {
                _usersStack.Children.Add(new TextBlock
                {
                    Text = "Foydalanuvchi topilmadi. Email kiriting (masalan: user@gmail.com).",
                    FontSize = 12,
                    Foreground = KansoUiTheme.TextSecondary,
                    Margin = new Thickness(8, 16, 8, 16),
                    TextWrapping = TextWrapping.Wrap
                });
                return;
            }

            foreach (var user in filtered)
            {
                _usersStack.Children.Add(BuildUserRow(user, isNewInvite: false));
            }
        }

        private UIElement BuildUserRow(KansoGoogleUser user, bool isNewInvite)
        {
            bool isSelf = !string.IsNullOrEmpty(Session.Email) &&
                string.Equals(user.Email, Session.Email, StringComparison.OrdinalIgnoreCase);

            var rowGrid = new Grid { Margin = new Thickness(2, 2, 2, 2) };
            rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            rowGrid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var avatar = new Border
            {
                Width = 32,
                Height = 32,
                CornerRadius = new CornerRadius(16),
                Background = isNewInvite ? KansoUiTheme.AccentTeal : KansoUiTheme.AccentBlue,
                Margin = new Thickness(0, 0, 10, 0),
                Child = new TextBlock
                {
                    Text = isNewInvite ? "+" : user.Initials,
                    Foreground = Brushes.White,
                    FontWeight = FontWeights.Bold,
                    FontSize = 12,
                    HorizontalAlignment = HorizontalAlignment.Center,
                    VerticalAlignment = VerticalAlignment.Center
                }
            };

            var info = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            info.Children.Add(new TextBlock
            {
                Text = isNewInvite
                    ? $"Yangi email ga yuborish: {user.Email}"
                    : (isSelf ? $"{user.DisplayName} (Siz)" : user.DisplayName),
                FontSize = 12.5,
                FontWeight = FontWeights.SemiBold,
                Foreground = KansoUiTheme.TextPrimary
            });
            info.Children.Add(new TextBlock
            {
                Text = user.Email,
                FontSize = 11,
                Foreground = KansoUiTheme.TextSecondary
            });

            var check = new CheckBox
            {
                IsChecked = _checkedEmails.Contains(user.Email),
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(8, 0, 4, 0)
            };
            check.Checked += (_, __) => _checkedEmails.Add(user.Email);
            check.Unchecked += (_, __) => _checkedEmails.Remove(user.Email);

            Grid.SetColumn(avatar, 0);
            Grid.SetColumn(info, 1);
            Grid.SetColumn(check, 2);
            rowGrid.Children.Add(avatar);
            rowGrid.Children.Add(info);
            rowGrid.Children.Add(check);

            return new Border
            {
                Background = KansoUiTheme.BgCard,
                BorderBrush = KansoUiTheme.BorderSubtle,
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(8, 6, 8, 6),
                Margin = new Thickness(0, 0, 0, 6),
                Child = rowGrid
            };
        }

        private void OnActionClick(object sender, RoutedEventArgs e)
        {
            if (!Session.IsSignedIn)
            {
                _statusText.Text = "Avval Google hisobingizga kiring.";
                _statusText.Foreground = KansoUiTheme.AccentRed;
                return;
            }
            bool incArch = _archCheckBox?.IsChecked == true;
            bool incStruct = _structCheckBox?.IsChecked == true;
            bool incMep = _mepCheckBox?.IsChecked == true;
            if (!incArch && !incStruct && !incMep)
            {
                _statusText.Text = "Kamida bitta bo'limni tanlang.";
                _statusText.Foreground = KansoUiTheme.AccentRed;
                return;
            }
            ExportOptions = new ExportDisciplineOptions
            {
                IncludeArchitecture = incArch,
                IncludeStructure = incStruct,
                IncludeMep = incMep,
                IncludeLinkedModels = _linksCheckBox == null || _linksCheckBox.IsChecked == true,
                IncludeArchitectureContext = true
            };

            SelectedRecipientEmails.Clear();
            SelectedRecipientEmails.AddRange(_checkedEmails);

            IsConfirmed = true;
            DialogResult = true;
            Close();
        }
    }
}
