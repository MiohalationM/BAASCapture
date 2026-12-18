using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using BAASCapture.ViewModels;

namespace BAASCapture.Views;

public partial class AuditWindow : Window
{
    private readonly CaptureViewModel _vm;

    public AuditWindow(CaptureViewModel vm)
    {
        InitializeComponent();
        _vm = vm;
        SourceInitialized += (_, _) => ((App)Application.Current).ApplyBackdropToWindow(this);
        RefreshContent();
    }

    private Brush ResBrush(string key) => (Brush)Application.Current.FindResource(key);

    public void RefreshContent()
    {
        LocaleSummaryGrid.Children.Clear();
        HotspotsStack.Children.Clear();

        var audit = _vm.AuditSummary;
        if (audit is null || !audit.Valid)
        {
            EmptyAuditText.Visibility = Visibility.Visible;
            return;
        }
        EmptyAuditText.Visibility = Visibility.Collapsed;

        var mono = (FontFamily)Application.Current.FindResource("MonoFont");

        foreach (var loc in audit.Locales)
        {
            audit.PerLocale.TryGetValue(loc, out var c);
            var missing = c?.Missing ?? 0;
            var mismatched = c?.Mismatched ?? 0;
            var parts = new List<string>();
            if (missing > 0) parts.Add($"缺{missing}");
            if (mismatched > 0) parts.Add($"偏{mismatched}");
            var summary = parts.Count == 0 ? "正常" : string.Join(" ", parts);

            var card = new Border
            {
                Background = ResBrush("ThemeSurfaceBrush"),
                BorderBrush = ResBrush("ThemeHairlineBrush"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(8, 6, 8, 6),
                Margin = new Thickness(0, 0, 6, 0),
                Child = new StackPanel
                {
                    Children =
                    {
                        new TextBlock
                        {
                            Text = loc,
                            FontFamily = mono,
                            FontSize = 10.5,
                            FontWeight = FontWeights.SemiBold,
                            TextTrimming = TextTrimming.CharacterEllipsis
                        },
                        new TextBlock
                        {
                            Text = summary,
                            FontFamily = mono,
                            FontSize = 10,
                            Foreground = missing > 0 ? ResBrush("ThemeAmberBrush") : ResBrush("ThemeEmeraldBrush"),
                            Margin = new Thickness(0, 2, 0, 0)
                        }
                    }
                }
            };
            LocaleSummaryGrid.Children.Add(card);
        }

        foreach (var spot in audit.Hotspots)
        {
            var row = new Grid();
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(28) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(110) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var pri = new TextBlock
            {
                Text = spot.Priority,
                FontFamily = mono,
                FontSize = 10.5,
                FontWeight = FontWeights.Bold,
                Foreground = spot.Priority == "P0" ? ResBrush("ThemeCrimsonBrush") : ResBrush("ThemeAmberBrush"),
                VerticalAlignment = VerticalAlignment.Center
            };
            Grid.SetColumn(pri, 0);
            row.Children.Add(pri);

            var locTb = new TextBlock
            {
                Text = spot.Locale,
                FontFamily = mono,
                FontSize = 11.5,
                FontWeight = FontWeights.Medium,
                VerticalAlignment = VerticalAlignment.Center
            };
            Grid.SetColumn(locTb, 1);
            row.Children.Add(locTb);

            var modTb = new TextBlock
            {
                Text = spot.Module,
                FontFamily = mono,
                FontSize = 11.5,
                VerticalAlignment = VerticalAlignment.Center,
                TextTrimming = TextTrimming.CharacterEllipsis
            };
            Grid.SetColumn(modTb, 2);
            row.Children.Add(modTb);

            var badges = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
            if (spot.Missing > 0)
            {
                badges.Children.Add(new TextBlock
                {
                    Text = $"缺 {spot.Missing}",
                    FontFamily = mono,
                    FontSize = 10.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = ResBrush("ThemeCrimsonBrush"),
                    Margin = new Thickness(8, 0, 0, 0)
                });
            }
            if (spot.Underscore > 0)
            {
                badges.Children.Add(new TextBlock
                {
                    Text = $"命名 {spot.Underscore}",
                    FontFamily = mono,
                    FontSize = 10.5,
                    FontWeight = FontWeights.SemiBold,
                    Foreground = ResBrush("ThemeAmberBrush"),
                    Margin = new Thickness(8, 0, 0, 0)
                });
            }
            if (spot.Mismatched > 0)
            {
                badges.Children.Add(new TextBlock
                {
                    Text = $"偏 {spot.Mismatched}",
                    FontFamily = mono,
                    FontSize = 10.5,
                    Foreground = ResBrush("ThemeTextSecondaryBrush"),
                    Margin = new Thickness(8, 0, 0, 0)
                });
            }
            badges.Children.Add(new TextBlock
            {
                Text = "›",
                FontSize = 13,
                Foreground = ResBrush("ThemeTextMutedBrush"),
                Margin = new Thickness(8, 0, 0, 0)
            });
            Grid.SetColumn(badges, 3);
            row.Children.Add(badges);

            var btn = new Button
            {
                Style = (Style)Application.Current.FindResource("CardRowButton"),
                Padding = new Thickness(10, 7, 10, 7),
                Margin = new Thickness(0, 0, 4, 4),
                Content = row
            };
            var captured = spot;
            btn.Click += async (_, _) =>
            {
                Close();
                await _vm.JumpToHotspotAsync(captured);
            };
            HotspotsStack.Children.Add(btn);
        }
    }

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed)
        {
            try { DragMove(); } catch { }
        }
    }

    private async void RescanButton_Click(object sender, RoutedEventArgs e)
    {
        await _vm.ReloadRepoAndSessionAsync();
        RefreshContent();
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
