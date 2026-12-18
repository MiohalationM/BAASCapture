using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using BAASCapture.ViewModels;

namespace BAASCapture.Views;

public partial class VerifyWindow : Window
{
    private readonly CaptureViewModel _vm;

    public VerifyWindow(CaptureViewModel vm)
    {
        InitializeComponent();
        _vm = vm;
        SourceInitialized += (_, _) => ((App)Application.Current).ApplyBackdropToWindow(this);
        RefreshContent();
    }

    private Brush ResBrush(string key) => (Brush)Application.Current.FindResource(key);

    public void RefreshContent()
    {
        RowsStack.Children.Clear();
        var report = _vm.VerifyReport;
        if (report is null)
        {
            HeaderTitleText.Text = "校验结果";
            StatusIconText.Text = "";
            CopyMarkdownButton.Visibility = Visibility.Collapsed;
            return;
        }

        CopyMarkdownButton.Visibility = Visibility.Visible;
        StatusIconText.Text = report.Passed ? "✓" : "!";
        StatusIconText.Foreground = report.Passed ? ResBrush("ThemeEmeraldBrush") : ResBrush("ThemeAmberBrush");
        HeaderTitleText.Text = report.Passed ? "校验通过" : $"{report.ErrorCount} 项异常";

        var mono = (FontFamily)Application.Current.FindResource("MonoFont");
        foreach (var row in report.Rows)
        {
            var g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(20) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var icon = new TextBlock
            {
                Text = row.Ok ? "✓" : "✕",
                FontWeight = FontWeights.Bold,
                FontSize = 12,
                Foreground = row.Ok ? ResBrush("ThemeEmeraldBrush") : ResBrush("ThemeCrimsonBrush"),
                VerticalAlignment = VerticalAlignment.Center
            };
            Grid.SetColumn(icon, 0);
            g.Children.Add(icon);

            var keyTb = new TextBlock
            {
                Text = row.Key,
                FontFamily = mono,
                FontSize = 11.5,
                TextTrimming = TextTrimming.CharacterEllipsis,
                VerticalAlignment = VerticalAlignment.Center
            };
            Grid.SetColumn(keyTb, 1);
            g.Children.Add(keyTb);

            var right = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            if (row.PosScore.HasValue)
            {
                right.Children.Add(new TextBlock
                {
                    Text = row.PosScore.Value.ToString("0.0000", CultureInfo.InvariantCulture),
                    FontFamily = mono,
                    FontSize = 11,
                    Foreground = ResBrush("ThemeEmeraldBrush"),
                    Margin = new Thickness(8, 0, 0, 0)
                });
            }
            if (!string.IsNullOrEmpty(row.MaxNegKey) && row.MaxNegScore.HasValue)
            {
                right.Children.Add(new TextBlock
                {
                    Text = $"neg({row.MaxNegKey}) {row.MaxNegScore.Value.ToString("0.000", CultureInfo.InvariantCulture)}",
                    FontFamily = mono,
                    FontSize = 10.5,
                    Foreground = ResBrush("ThemeTextMutedBrush"),
                    Margin = new Thickness(8, 0, 0, 0)
                });
            }
            if (!row.Exists)
            {
                right.Children.Add(new TextBlock
                {
                    Text = "未落盘",
                    FontSize = 10.5,
                    Foreground = ResBrush("ThemeAmberBrush"),
                    Margin = new Thickness(8, 0, 0, 0)
                });
            }
            Grid.SetColumn(right, 2);
            g.Children.Add(right);

            RowsStack.Children.Add(new Border
            {
                Background = ResBrush("ThemeSurfaceBrush"),
                BorderBrush = ResBrush("ThemeHairlineBrush"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(10, 6, 10, 6),
                Margin = new Thickness(0, 0, 4, 4),
                Child = g
            });
        }
    }

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed)
        {
            try { DragMove(); } catch { }
        }
    }

    private void CopyMarkdownButton_Click(object sender, RoutedEventArgs e)
    {
        if (_vm.VerifyReport?.MarkdownReport is { } md)
        {
            CaptureViewModel.CopyToClipboard(md);
            _vm.ShowBanner("已复制 Markdown", isError: false);
        }
    }

    private void CloseButton_Click(object sender, RoutedEventArgs e) => Close();

    private void Window_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            e.Handled = true;
            Close();
        }
    }
}
