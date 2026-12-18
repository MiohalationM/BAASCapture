using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using BAASCapture.Core;
using BAASCapture.Interop;
using BAASCapture.ViewModels;

namespace BAASCapture.Views;

public partial class SettingsWindow : Window
{
    private readonly CaptureViewModel _vm;
    private bool _suppressEvents;
    private HotKeyAction? _recordingAction;

    public SettingsWindow(CaptureViewModel vm)
    {
        InitializeComponent();
        _vm = vm;
        SourceInitialized += (_, _) => ((App)Application.Current).ApplyBackdropToWindow(this);
        VersionFooterText.Text = $"{AppBrand.DisplayName} {AppBrand.VersionDisplay} · {AppBrand.BundleIdentifier}";
        RefreshContent();
    }

    private Brush ResBrush(string key) => (Brush)Application.Current.FindResource(key);

    public void RefreshContent()
    {
        _suppressEvents = true;

        ThemeSystemRadio.IsChecked = _vm.AppearanceMode == AppearanceMode.System;
        ThemeLightRadio.IsChecked = _vm.AppearanceMode == AppearanceMode.Light;
        ThemeDarkRadio.IsChecked = _vm.AppearanceMode == AppearanceMode.Dark;

        MatSolidRadio.IsChecked = _vm.SurfaceMaterial == SurfaceMaterial.Solid;
        MatMicaRadio.IsChecked = _vm.SurfaceMaterial == SurfaceMaterial.Mica;
        MatAcrylicRadio.IsChecked = _vm.SurfaceMaterial == SurfaceMaterial.Acrylic;

        if (!Win32Backdrop.SupportsSystemBackdrop)
        {
            MatMicaRadio.IsEnabled = false;
            MatAcrylicRadio.IsEnabled = false;
            MatMicaRadio.ToolTip = "需要 Windows 11 22H2 或更高版本";
            MatAcrylicRadio.ToolTip = "需要 Windows 11 22H2 或更高版本";
        }

        AutoDimCheckBox.IsChecked = _vm.AutoDimOnUnfocus;
        SoundEnabledCheckBox.IsChecked = _vm.SoundEnabled;

        RepoPathBox.Text = _vm.RepoRoot;
        RecentReposButton.Visibility = _vm.RecentRepos.Count > 1 ? Visibility.Visible : Visibility.Collapsed;

        PythonPathBox.Text = _vm.PythonPath;
        if (string.IsNullOrWhiteSpace(_vm.PythonPath) && !string.IsNullOrWhiteSpace(_vm.ResolvedPythonPath))
        {
            ResolvedPythonHintText.Visibility = Visibility.Visible;
            ResolvedPythonHintText.Text = $"当前使用：{_vm.ResolvedPythonPath}";
        }
        else
        {
            ResolvedPythonHintText.Visibility = Visibility.Collapsed;
        }

        AdbPathBox.Text = _vm.AdbPath;
        if (string.IsNullOrWhiteSpace(_vm.AdbPath) && !string.IsNullOrWhiteSpace(_vm.ResolvedAdbPath))
        {
            ResolvedAdbHintText.Visibility = Visibility.Visible;
            ResolvedAdbHintText.Text = $"当前使用：{_vm.ResolvedAdbPath}";
        }
        else
        {
            ResolvedAdbHintText.Visibility = Visibility.Collapsed;
        }

        RebuildHotkeyRows();
        _suppressEvents = false;
    }

    private void RebuildHotkeyRows()
    {
        HotkeysStack.Children.Clear();
        var mono = (FontFamily)Application.Current.FindResource("MonoFont");

        foreach (var action in HotKeyActionExtensions.All)
        {
            var isRec = _recordingAction == action;
            var g = new Grid();
            g.Children.Add(new TextBlock
            {
                Text = action.Title(),
                FontSize = 12,
                VerticalAlignment = VerticalAlignment.Center
            });

            var keyBtn = new Button
            {
                Style = (Style)Application.Current.FindResource("PlainButton"),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center,
                Content = new Border
                {
                    Background = isRec ? ResBrush("ThemeAccentBrush") : ResBrush("ThemeSurfaceControlBrush"),
                    CornerRadius = new CornerRadius(6),
                    Padding = new Thickness(10, 4, 10, 4),
                    Child = new TextBlock
                    {
                        Text = isRec ? "按下组合键…" : _vm.Shortcuts.SpecFor(action).DisplayString,
                        FontFamily = mono,
                        FontSize = 11.5,
                        FontWeight = FontWeights.Medium,
                        Foreground = isRec ? Brushes.White : ResBrush("ThemeTextPrimaryBrush")
                    }
                }
            };
            var captured = action;
            keyBtn.Click += (_, _) =>
            {
                _recordingAction = captured;
                HotkeyConflictText.Visibility = Visibility.Collapsed;
                RebuildHotkeyRows();
            };
            g.Children.Add(keyBtn);

            HotkeysStack.Children.Add(new Border
            {
                Background = ResBrush("ThemeSurfaceBrush"),
                BorderBrush = ResBrush("ThemeHairlineBrush"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(10, 4, 10, 4),
                Margin = new Thickness(0, 0, 0, 3),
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

    private void Window_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        var key = e.Key == Key.System ? e.SystemKey : e.Key;

        if (_recordingAction is { } action)
        {
            e.Handled = true;
            if (key == Key.Escape)
            {
                _recordingAction = null;
                RebuildHotkeyRows();
                return;
            }
            if (IsModifierOnlyKey(key)) return;

            var mods = Keyboard.Modifiers;
            var vk = (uint)KeyInterop.VirtualKeyFromKey(key);
            if (vk == 0) return;

            var spec = new ShortcutSpec(
                VirtualKey: vk,
                Alt: (mods & ModifierKeys.Alt) != 0,
                Shift: (mods & ModifierKeys.Shift) != 0,
                Control: (mods & ModifierKeys.Control) != 0,
                Win: (mods & ModifierKeys.Windows) != 0
            );
            if (!spec.HasModifier)
            {
                HotkeyConflictText.Text = "需至少包含一个修饰键（Alt / Ctrl / Shift / Win）";
                HotkeyConflictText.Visibility = Visibility.Visible;
                return;
            }
            var conflict = _vm.Shortcuts.FindConflict(spec, action);
            if (conflict is { } existing)
            {
                HotkeyConflictText.Text = $"与「{existing.Title()}」冲突";
                HotkeyConflictText.Visibility = Visibility.Visible;
                return;
            }

            _vm.UpdateShortcut(action, spec);
            _recordingAction = null;
            HotkeyConflictText.Visibility = Visibility.Collapsed;
            RebuildHotkeyRows();
            return;
        }

        if (key == Key.Escape)
        {
            e.Handled = true;
            Close();
        }
    }

    private static bool IsModifierOnlyKey(Key key) => key is
        Key.LeftCtrl or Key.RightCtrl or
        Key.LeftAlt or Key.RightAlt or
        Key.LeftShift or Key.RightShift or
        Key.LWin or Key.RWin;

    private void AppearanceRadio_Checked(object sender, RoutedEventArgs e)
    {
        if (_suppressEvents) return;
        if (ThemeLightRadio.IsChecked == true) _vm.UpdateAppearance(AppearanceMode.Light);
        else if (ThemeDarkRadio.IsChecked == true) _vm.UpdateAppearance(AppearanceMode.Dark);
        else _vm.UpdateAppearance(AppearanceMode.System);
        RebuildHotkeyRows();
    }

    private void MaterialRadio_Checked(object sender, RoutedEventArgs e)
    {
        if (_suppressEvents) return;
        if (MatSolidRadio.IsChecked == true) _vm.UpdateSurfaceMaterial(SurfaceMaterial.Solid);
        else if (MatAcrylicRadio.IsChecked == true) _vm.UpdateSurfaceMaterial(SurfaceMaterial.Acrylic);
        else _vm.UpdateSurfaceMaterial(SurfaceMaterial.Mica);
        RebuildHotkeyRows();
    }

    private void AutoDimCheckBox_Changed(object sender, RoutedEventArgs e)
    {
        if (_suppressEvents) return;
        _vm.UpdateAutoDim(AutoDimCheckBox.IsChecked == true);
    }

    private void SoundCheckBox_Changed(object sender, RoutedEventArgs e)
    {
        if (_suppressEvents) return;
        _vm.SoundEnabled = SoundEnabledCheckBox.IsChecked == true;
    }

    private void ResetShortcutsButton_Click(object sender, RoutedEventArgs e)
    {
        _recordingAction = null;
        HotkeyConflictText.Visibility = Visibility.Collapsed;
        _vm.ResetShortcuts();
        RebuildHotkeyRows();
    }

    private void CopyMcpJsonButton_Click(object sender, RoutedEventArgs e) => _vm.CopyMcpConfigSnippet();
    private void CopyClaudeCliButton_Click(object sender, RoutedEventArgs e) => _vm.CopyClaudeMcpCommand();
    private void CopySkillButton_Click(object sender, RoutedEventArgs e) => _vm.CopySkillDocument();
    private void RevealSkillButton_Click(object sender, RoutedEventArgs e) => _vm.RevealSkillFolder();
    private void CopyDiagnosticButton_Click(object sender, RoutedEventArgs e) => _vm.CopyDiagnosticSummary();

    private async void RepoPathBox_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter)
        {
            e.Handled = true;
            await _vm.SwitchRepoAsync(RepoPathBox.Text);
            RefreshContent();
        }
    }

    private void RecentReposButton_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu { Style = (Style)Application.Current.FindResource("ModernContextMenu") };
        var itemStyle = (Style)Application.Current.FindResource("ModernMenuItem");
        foreach (var path in _vm.RecentRepos)
        {
            var mi = new MenuItem { Header = path, Style = itemStyle };
            var captured = path;
            mi.Click += async (_, _) =>
            {
                await _vm.SwitchRepoAsync(captured);
                RefreshContent();
            };
            menu.Items.Add(mi);
        }
        menu.PlacementTarget = RecentReposButton;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    private void ChooseRepoButton_Click(object sender, RoutedEventArgs e)
    {
        _vm.ChooseRepoWithDialog(this);
        RefreshContent();
    }

    private void ChoosePythonButton_Click(object sender, RoutedEventArgs e)
    {
        _vm.ChoosePythonWithDialog(this);
        RefreshContent();
    }

    private async void RestartBackendButton_Click(object sender, RoutedEventArgs e)
    {
        _vm.PythonPath = PythonPathBox.Text.Trim();
        _vm.SavePreferences();
        await _vm.StartAsync();
        RefreshContent();
    }

    private void ChooseAdbButton_Click(object sender, RoutedEventArgs e)
    {
        _vm.ChooseAdbWithDialog(this);
        RefreshContent();
    }

    private async void ApplyAdbButton_Click(object sender, RoutedEventArgs e)
    {
        _vm.AdbPath = AdbPathBox.Text.Trim();
        await _vm.ApplyAdbPathAsync();
        RefreshContent();
    }

    private async void AdbPathBox_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter)
        {
            e.Handled = true;
            _vm.AdbPath = AdbPathBox.Text.Trim();
            await _vm.ApplyAdbPathAsync();
            RefreshContent();
        }
    }

    private void CloseButton_Click(object sender, RoutedEventArgs e)
    {
        _recordingAction = null;
        Close();
    }
}
