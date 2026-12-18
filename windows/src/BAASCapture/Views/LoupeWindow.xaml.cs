using System.ComponentModel;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using BAASCapture.Core;
using BAASCapture.ViewModels;

namespace BAASCapture.Views;

public partial class LoupeWindow : Window
{
    private readonly CaptureViewModel _vm;
    private bool _cropMode;
    private bool _isDraggingCrop;
    private Point _dragStart;
    private bool _suppressCoordEvents;

    private int _boxX1;
    private int _boxY1;
    private int _boxX2 = 100;
    private int _boxY2 = 40;

    private string _cachedRawPath = "";
    private byte[]? _cachedRawBgra;
    private int _cachedRawWidth;
    private int _cachedRawHeight;
    private string? _copyFeedback;

    public LoupeWindow(CaptureViewModel vm)
    {
        InitializeComponent();
        _vm = vm;
        _vm.OnLoupeContentUpdated += () =>
        {
            if (IsVisible)
            {
                Dispatcher.BeginInvoke(RefreshContent);
            }
        };
    }

    public void PositionBesideHud(Window hudWindow)
    {
        var work = SystemParameters.WorkArea;
        var targetLeft = hudWindow.Left - Width - 14;
        if (targetLeft < work.Left + 12)
        {
            targetLeft = Math.Min(work.Right - Width - 12, hudWindow.Left + hudWindow.Width + 14);
        }
        var targetTop = hudWindow.Top + (hudWindow.Height - Height) / 2.0;
        Left = Math.Max(work.Left + 12, targetLeft);
        Top = Math.Clamp(targetTop, work.Top + 12, Math.Max(work.Top + 12, work.Bottom - Height - 12));
    }

    public void RefreshContent()
    {
        var task = _vm.Navigator.LastCapturedTask;
        if (task?.Capture is not { } cap)
        {
            TitleText.Text = "大图检视";
            KeyText.Text = "";
            LoupeImage.Source = null;
            EmptyStateText.Visibility = Visibility.Visible;
            InspectBar.Visibility = Visibility.Visible;
            CropBar.Visibility = Visibility.Collapsed;
            IdleInfoText.Text = "";
            InspectRightHintText.Text = "";
            return;
        }

        EmptyStateText.Visibility = Visibility.Collapsed;
        TitleText.Text = $"#{task.Index} {task.Title}";
        KeyText.Text = task.Key;

        var displayPath = _cropMode ? cap.RawPath : cap.LoupePath;
        LoupeImage.Source = _vm.LoadLocalImage(displayPath) ?? _vm.LoadLocalImage(cap.RawPath);

        if (_cachedRawPath != cap.RawPath)
        {
            LoadRawPixelBuffer(cap.RawPath);
        }

        UpdateCropToggleVisual();
        UpdateBars(task, cap);
    }

    private void UpdateCropToggleVisual()
    {
        if (_cropMode)
        {
            CropToggleButton.Background = (Brush)Application.Current.FindResource("ThemeAccentBrush");
            CropToggleText.Foreground = Brushes.White;
        }
        else
        {
            CropToggleButton.Background = (Brush)Application.Current.FindResource("ThemeSurfaceBrush");
            CropToggleText.Foreground = (Brush)Application.Current.FindResource("ThemeTextPrimaryBrush");
        }
    }

    private void UpdateBars(CaptureTaskItem task, CaptureRecord cap)
    {
        if (_cropMode)
        {
            InspectBar.Visibility = Visibility.Collapsed;
            CropBar.Visibility = Visibility.Visible;
            CrosshairV.Visibility = Visibility.Collapsed;
            CrosshairH.Visibility = Visibility.Collapsed;
            UpdateCropOverlay();
            SyncCoordInputs();
        }
        else
        {
            InspectBar.Visibility = Visibility.Visible;
            CropBar.Visibility = Visibility.Collapsed;
            CropRectVisual.Visibility = Visibility.Collapsed;
            IdleInfoText.Text = $"{cap.Width}×{cap.Height} BGR · {task.BoxLabel}";
            UpdateInspectRightHint(cap);
        }
    }

    private void UpdateInspectRightHint(CaptureRecord cap)
    {
        if (!string.IsNullOrEmpty(_copyFeedback))
        {
            InspectRightHintText.Text = _copyFeedback;
            InspectRightHintText.Foreground = (Brush)Application.Current.FindResource("ThemeAccentTextBrush");
        }
        else if (cap.Quality.Warnings.Count > 0)
        {
            InspectRightHintText.Text = cap.Quality.Warnings[0].Message;
            InspectRightHintText.Foreground = (Brush)Application.Current.FindResource("ThemeAmberBrush");
        }
        else
        {
            InspectRightHintText.Text = "单击复制坐标 · Alt+单击复制 RGB";
            InspectRightHintText.Foreground = (Brush)Application.Current.FindResource("ThemeTextMutedBrush");
        }
    }

    private void UpdateCropOverlay()
    {
        var x1 = Math.Min(_boxX1, _boxX2);
        var y1 = Math.Min(_boxY1, _boxY2);
        var x2 = Math.Max(_boxX1, _boxX2);
        var y2 = Math.Max(_boxY1, _boxY2);

        CropRectVisual.Visibility = Visibility.Visible;
        Canvas.SetLeft(CropRectVisual, x1 / 2.0);
        Canvas.SetTop(CropRectVisual, y1 / 2.0);
        CropRectVisual.Width = Math.Max(2, (x2 - x1) / 2.0);
        CropRectVisual.Height = Math.Max(2, (y2 - y1) / 2.0);

        var w = Math.Max(0, x2 - x1);
        var h = Math.Max(0, y2 - y1);
        CropSizeText.Text = $"{w}×{h}";
        ApplyCropButton.IsEnabled = w >= 4 && h >= 4;
    }

    private void SyncCoordInputs()
    {
        _suppressCoordEvents = true;
        BoxX1Input.Text = _boxX1.ToString();
        BoxY1Input.Text = _boxY1.ToString();
        BoxX2Input.Text = _boxX2.ToString();
        BoxY2Input.Text = _boxY2.ToString();
        _suppressCoordEvents = false;
    }

    private void LoadRawPixelBuffer(string rawPath)
    {
        _cachedRawPath = rawPath;
        _cachedRawBgra = null;
        _cachedRawWidth = 0;
        _cachedRawHeight = 0;
        if (string.IsNullOrEmpty(rawPath) || !File.Exists(rawPath)) return;

        try
        {
            var bytes = File.ReadAllBytes(rawPath);
            using var ms = new MemoryStream(bytes, writable: false);
            var decoder = BitmapDecoder.Create(ms, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
            var frame = decoder.Frames[0];
            var formatted = new FormatConvertedBitmap(frame, PixelFormats.Bgra32, null, 0);
            var w = formatted.PixelWidth;
            var h = formatted.PixelHeight;
            var stride = w * 4;
            var pixels = new byte[stride * h];
            formatted.CopyPixels(pixels, stride, 0);
            _cachedRawWidth = w;
            _cachedRawHeight = h;
            _cachedRawBgra = pixels;
        }
        catch
        {
            // Ignore unreadable image
        }
    }

    private (byte R, byte G, byte B)? SampleRawRgb(int x, int y)
    {
        if (_cachedRawBgra is null || x < 0 || y < 0 || x >= _cachedRawWidth || y >= _cachedRawHeight)
            return null;
        var offset = (y * _cachedRawWidth + x) * 4;
        if (offset + 2 >= _cachedRawBgra.Length) return null;
        return (_cachedRawBgra[offset + 2], _cachedRawBgra[offset + 1], _cachedRawBgra[offset]);
    }

    private void Header_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed)
        {
            try { DragMove(); } catch { }
        }
    }

    private void CropToggleButton_Click(object sender, RoutedEventArgs e)
    {
        var task = _vm.Navigator.LastCapturedTask;
        if (!_cropMode && task is not null && task.Box.Count == 4)
        {
            _boxX1 = task.Box[0];
            _boxY1 = task.Box[1];
            _boxX2 = task.Box[2];
            _boxY2 = task.Box[3];
        }
        _cropMode = !_cropMode;
        RefreshContent();
    }

    private async void RetakeButton_Click(object sender, RoutedEventArgs e)
    {
        _vm.CloseLoupe();
        await _vm.RetakeLastAsync();
    }

    private void CloseButton_Click(object sender, RoutedEventArgs e) => _vm.CloseLoupe();

    private void Window_PreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            e.Handled = true;
            _vm.CloseLoupe();
        }
    }

    private void Window_Closing(object? sender, CancelEventArgs e)
    {
        e.Cancel = true;
        _vm.CloseLoupe();
    }

    private void ImageStage_MouseMove(object sender, MouseEventArgs e)
    {
        var pos = e.GetPosition(ImageStageGrid);
        var gx = Math.Clamp((int)Math.Round(pos.X * 2.0), 0, 1279);
        var gy = Math.Clamp((int)Math.Round(pos.Y * 2.0), 0, 719);

        if (_cropMode)
        {
            if (_isDraggingCrop && e.LeftButton == MouseButtonState.Pressed)
            {
                var xA = Math.Clamp((int)Math.Round(Math.Min(_dragStart.X, pos.X) * 2.0), 0, 1280);
                var yA = Math.Clamp((int)Math.Round(Math.Min(_dragStart.Y, pos.Y) * 2.0), 0, 720);
                var xB = Math.Clamp((int)Math.Round(Math.Max(_dragStart.X, pos.X) * 2.0), 0, 1280);
                var yB = Math.Clamp((int)Math.Round(Math.Max(_dragStart.Y, pos.Y) * 2.0), 0, 720);
                if (xB - xA >= 4 && yB - yA >= 4)
                {
                    _boxX1 = xA;
                    _boxY1 = yA;
                    _boxX2 = xB;
                    _boxY2 = yB;
                    UpdateCropOverlay();
                    SyncCoordInputs();
                }
            }
            return;
        }

        // Normal crosshair + RGB live readout
        CrosshairV.X1 = CrosshairV.X2 = gx / 2.0;
        CrosshairH.Y1 = CrosshairH.Y2 = gy / 2.0;
        CrosshairV.Visibility = Visibility.Visible;
        CrosshairH.Visibility = Visibility.Visible;

        var rgb = SampleRawRgb(gx, gy);
        if (rgb is { } c)
        {
            HoverReadoutStack.Visibility = Visibility.Visible;
            IdleInfoText.Visibility = Visibility.Collapsed;
            ColorSwatchBorder.Background = new SolidColorBrush(Color.FromRgb(c.R, c.G, c.B));
            HoverCoordsRgbText.Text = $"({gx}, {gy})  RGB({c.R}, {c.G}, {c.B})";
        }
    }

    private void ImageStage_MouseLeave(object sender, MouseEventArgs e)
    {
        CrosshairV.Visibility = Visibility.Collapsed;
        CrosshairH.Visibility = Visibility.Collapsed;
        HoverReadoutStack.Visibility = Visibility.Collapsed;
        IdleInfoText.Visibility = Visibility.Visible;
    }

    private void ImageStage_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        var pos = e.GetPosition(ImageStageGrid);
        if (_cropMode)
        {
            _isDraggingCrop = true;
            _dragStart = pos;
            ImageStageGrid.CaptureMouse();
            return;
        }

        var task = _vm.Navigator.LastCapturedTask;
        if (task?.Capture is not { } cap) return;

        var gx = Math.Clamp((int)Math.Round(pos.X * 2.0), 0, 1279);
        var gy = Math.Clamp((int)Math.Round(pos.Y * 2.0), 0, 719);
        var copyRgb = (Keyboard.Modifiers & ModifierKeys.Alt) != 0;

        if (copyRgb && SampleRawRgb(gx, gy) is { } rgb)
        {
            var text = $"({rgb.R}, {rgb.G}, {rgb.B})";
            CaptureViewModel.CopyToClipboard(text);
            _copyFeedback = $"已复制 RGB {text}";
        }
        else
        {
            var text = $"({gx}, {gy})";
            CaptureViewModel.CopyToClipboard(text);
            _copyFeedback = $"已复制坐标 {text}";
        }
        UpdateInspectRightHint(cap);
    }

    private void ImageStage_MouseLeftButtonUp(object sender, MouseButtonEventArgs e)
    {
        if (_isDraggingCrop)
        {
            _isDraggingCrop = false;
            ImageStageGrid.ReleaseMouseCapture();
        }
    }

    private void CoordInput_TextChanged(object sender, TextChangedEventArgs e)
    {
        if (_suppressCoordEvents) return;
        if (int.TryParse(BoxX1Input.Text, out var x1)) _boxX1 = Math.Clamp(x1, 0, 1279);
        if (int.TryParse(BoxY1Input.Text, out var y1)) _boxY1 = Math.Clamp(y1, 0, 719);
        if (int.TryParse(BoxX2Input.Text, out var x2)) _boxX2 = Math.Clamp(x2, 1, 1280);
        if (int.TryParse(BoxY2Input.Text, out var y2)) _boxY2 = Math.Clamp(y2, 1, 720);
        UpdateCropOverlay();
    }

    private void NudgeButton_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { Tag: string tag }) return;
        var parts = tag.Split(':');
        if (parts.Length != 2 || !int.TryParse(parts[1], out var delta)) return;
        switch (parts[0])
        {
            case "x1": _boxX1 = Math.Clamp(_boxX1 + delta, 0, 1279); break;
            case "y1": _boxY1 = Math.Clamp(_boxY1 + delta, 0, 719); break;
            case "x2": _boxX2 = Math.Clamp(_boxX2 + delta, 1, 1280); break;
            case "y2": _boxY2 = Math.Clamp(_boxY2 + delta, 1, 720); break;
        }
        SyncCoordInputs();
        UpdateCropOverlay();
    }

    private async void ApplyCropButton_Click(object sender, RoutedEventArgs e)
    {
        var task = _vm.Navigator.LastCapturedTask;
        if (task is null) return;
        var ordered = new[]
        {
            Math.Min(_boxX1, _boxX2),
            Math.Min(_boxY1, _boxY2),
            Math.Max(_boxX1, _boxX2),
            Math.Max(_boxY1, _boxY2)
        };
        await _vm.ApplyCropBoxAsync(task.Key, ordered);
    }
}
