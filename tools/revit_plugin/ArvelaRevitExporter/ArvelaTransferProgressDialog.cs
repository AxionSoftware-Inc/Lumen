using System;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace ArvelaRevitExporter
{
    /// <summary>
    /// Non-blocking WPF progress modal for Wi-Fi Push/Pull operations so Revit's
    /// UI message loop stays responsive and the user can cancel long transfers.
    /// </summary>
    public sealed class ArvelaTransferProgressDialog : Window
    {
        private readonly TextBlock _statusText;
        private readonly CancellationTokenSource _cts = new CancellationTokenSource();
        private Exception? _capturedError;

        private ArvelaTransferProgressDialog(string title, string initialMessage)
        {
            Title = title;
            Width = 420;
            Height = 165;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            ResizeMode = ResizeMode.NoResize;
            WindowStyle = WindowStyle.ToolWindow;
            Background = new SolidColorBrush(Color.FromRgb(15, 23, 42));
            Foreground = Brushes.White;

            var root = new StackPanel { Margin = new Thickness(18) };
            _statusText = new TextBlock
            {
                Text = initialMessage,
                FontSize = 13,
                Foreground = Brushes.White,
                TextWrapping = TextWrapping.Wrap,
                Margin = new Thickness(0, 0, 0, 12)
            };

            var progressBar = new ProgressBar
            {
                IsIndeterminate = true,
                Height = 8,
                Margin = new Thickness(0, 0, 0, 14)
            };

            var cancelBtn = new Button
            {
                Content = "Bekor qilish",
                Width = 110,
                Height = 30,
                HorizontalAlignment = HorizontalAlignment.Right
            };
            cancelBtn.Click += (_, __) =>
            {
                _statusText.Text = "Bekor qilinmoqda...";
                _cts.Cancel();
            };

            root.Children.Add(_statusText);
            root.Children.Add(progressBar);
            root.Children.Add(cancelBtn);
            Content = root;
        }

        public void UpdateStatus(string message)
        {
            Dispatcher.BeginInvoke(new Action(() => _statusText.Text = message));
        }

        public static T RunWithProgress<T>(
            string title,
            string initialMessage,
            Func<CancellationToken, Action<string>, Task<T>> work)
        {
            var dlg = new ArvelaTransferProgressDialog(title, initialMessage);
            T result = default!;

            dlg.Loaded += async (_, __) =>
            {
                try
                {
                    result = await Task.Run(() => work(dlg._cts.Token, dlg.UpdateStatus), dlg._cts.Token);
                }
                catch (Exception ex)
                {
                    dlg._capturedError = ex;
                }
                finally
                {
                    dlg.Close();
                }
            };

            dlg.ShowDialog();
            if (dlg._capturedError != null)
            {
                throw dlg._capturedError;
            }
            return result;
        }
    }
}
