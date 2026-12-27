using System.ComponentModel;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Shapes;
using BAASCapture.Core;
using BAASCapture.Interop;
using BAASCapture.ViewModels;

namespace BAASCapture.Views;

public partial class MainWindow : Window
{
    private readonly CaptureViewModel _vm;
    private double _savedExpandedHeight = 780;
    private readonly Dictionary<string, FrameworkElement> _rowElements = new(StringComparer.Ordinal);
    private readonly Dictionary<string, (bool Active, string Status)> _rowStates = new(StringComparer.Ordinal);
    private readonly Dictionary<string, TextBlock> _groupCounters = new(StringComparer.Ordinal);
    private SessionNavigator? _renderedNavigator;
    private bool _renderedGapsOnly;
    private double _progressWidth = -1;
    private AuditWindow? _auditWindow;
    private SettingsWindow? _settingsWindow;
    private VerifyWindow? _verifyWindow;
    private AddBattleWindow? _addBattleWindow;

    public MainWindow(CaptureViewModel vm)
    {
        InitializeComponent();
        _vm = vm;

        PositionRightDocked();

        SourceInitialized += (_, _) =>
        {
            NonActivatingWindow.Attach(this, hideFromTaskbarAltTab: true);
        };

        ProgressTrackGrid.SizeChanged += (_, _) => UpdateProgressHairline();
        BattleLiveProgressTrack.SizeChanged += (_, _) => UpdateBattleLiveProgressBar();

        _vm.PropertyChanged += Vm_PropertyChanged;
        _vm.OnMiniModeChanged = ApplyMiniMode;
        _vm.OnOpenDevicePopoverRequested = () =>
        {
            RefreshDevicePopupContent();
            DevicePopup.IsOpen = true;
        };
        _vm.OnOpenVerifyWindowRequested = OpenVerifyWindow;
        _vm.OnCaptureFlash = TriggerCaptureFlash;
        _vm.OnActiveKeyChanged = ScrollActiveRowIntoView;

        RefreshAll();
    }

    private void PositionRightDocked()
    {
        var work = SystemParameters.WorkArea;
        var clampedH = Math.Min(780, Math.Max(420, work.Height - 24));
        Height = clampedH;
        _savedExpandedHeight = clampedH;
        Left = work.Right - Width - 14;
        Top = work.Top + 12;
    }

    private void Vm_PropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (!Dispatcher.CheckAccess())
        {
            Dispatcher.BeginInvoke(() => Vm_PropertyChanged(sender, e));
            return;
        }
        switch (e.PropertyName)
        {
            case nameof(CaptureViewModel.IsHudHovered):
            // These notifications accompany Navigator or BattleState. Render changes once.
            case nameof(CaptureViewModel.GroupedTasks):
            case nameof(CaptureViewModel.GapsOnly):
            case nameof(CaptureViewModel.CompletionProgress):
            case nameof(CaptureViewModel.AutoDimOnUnfocus):
            case nameof(CaptureViewModel.SoundEnabled):
            case nameof(CaptureViewModel.BattleLive):
            case nameof(CaptureViewModel.BattleAssemble):
            case nameof(CaptureViewModel.BattleAutoRun):
            case nameof(CaptureViewModel.AutoFormationReady):
            case nameof(CaptureViewModel.BattleAutoSkillCasts):
            case nameof(CaptureViewModel.BattlePendingCount):
            case nameof(CaptureViewModel.CanAssembleActiveBattle):
            case nameof(CaptureViewModel.CanStartBattleAutoRun):
            case nameof(CaptureViewModel.ActiveBattleItem):
            case nameof(CaptureViewModel.ActiveBattleIndex):
            case nameof(CaptureViewModel.BattleRecordedCount):
            case nameof(CaptureViewModel.BattleTotalCount):
            case nameof(CaptureViewModel.BattleCompletionProgress):
            case nameof(CaptureViewModel.BattleDatasetShortName):
                return;

            case nameof(CaptureViewModel.StatusBanner):
            case nameof(CaptureViewModel.StatusBannerIsError):
            case nameof(CaptureViewModel.GitBranch):
            case nameof(CaptureViewModel.GitBranches):
            case nameof(CaptureViewModel.GitDirtyCount):
            case nameof(CaptureViewModel.GitDirtyFiles):
            case nameof(CaptureViewModel.IsVerifying):
                UpdateFooter();
                if (_vm.WorkspaceMode == AppWorkspaceMode.Battle) UpdateBattleViews();
                if (GitPopup.IsOpen) RefreshGitPopupContent();
                return;

            case nameof(CaptureViewModel.BattleState):
            case nameof(CaptureViewModel.BattleFpsOverride):
            case nameof(CaptureViewModel.BattleDurationOverride):
            case nameof(CaptureViewModel.EffectiveBattleFps):
            case nameof(CaptureViewModel.EffectiveBattleDuration):
            case nameof(CaptureViewModel.IsStartingBattle):
                UpdateChrome();
                UpdateBattleViews();
                UpdatePersistentActivityBorder();
                return;

            case nameof(CaptureViewModel.WorkspaceMode):
                RefreshAll();
                return;

            case nameof(CaptureViewModel.DeviceHealth):
            case nameof(CaptureViewModel.Devices):
            case nameof(CaptureViewModel.SelectedSerial):
            case nameof(CaptureViewModel.CurrentDeviceButtonLabel):
            case nameof(CaptureViewModel.AllDeviceChecksOk):
            case nameof(CaptureViewModel.IsScanningDevices):
            case nameof(CaptureViewModel.AdbAvailable):
            case nameof(CaptureViewModel.ResolvedAdbPath):
                UpdateChrome();
                if (DevicePopup.IsOpen) RefreshDevicePopupContent();
                return;

            case nameof(CaptureViewModel.IsCapturing):
                UpdateShutter();
                UpdatePersistentActivityBorder();
                return;

            case nameof(CaptureViewModel.Navigator):
                UpdateChrome();
                UpdateMissionAndMini();
                UpdateReviewDock();
                UpdateFooter();
                if (!_vm.IsMiniMode) UpdateChecklist();
                return;

            case nameof(CaptureViewModel.Shortcuts):
                UpdateChrome();
                UpdateMissionAndMini();
                UpdateReviewDock();
                if (_vm.WorkspaceMode == AppWorkspaceMode.Battle) UpdateBattleViews();
                return;

            default:
                RefreshAll();
                return;
        }
    }

    public void RefreshAll()
    {
        UpdateChrome();
        UpdateBodyState();
        if (_vm.WorkspaceMode == AppWorkspaceMode.Battle)
        {
            UpdateBattleViews();
        }
        else
        {
            UpdateMissionAndMini();
            UpdateReviewDock();
            _renderedNavigator = null;
            if (!_vm.IsMiniMode) UpdateChecklist();
        }
        UpdateFooter();
        UpdatePersistentActivityBorder();
        if (DevicePopup.IsOpen) RefreshDevicePopupContent();
        if (GitPopup.IsOpen) RefreshGitPopupContent();
    }

    private Brush ResBrush(string key) =>
        (Brush?)Application.Current.TryFindResource(key) ?? Brushes.Gray;

    private void UpdatePersistentActivityBorder()
    {
        if (_vm.BattleLive.Recording)
        {
            CaptureFlashBorder.BeginAnimation(OpacityProperty, null);
            CaptureFlashBorder.BorderBrush = ResBrush("ThemeCrimsonBrush");
            CaptureFlashBorder.Opacity = 0.72;
        }
        else if (_vm.IsCapturing || _vm.BattleAssemble.Running || _vm.BattleAutoRun.Running)
        {
            CaptureFlashBorder.BeginAnimation(OpacityProperty, null);
            CaptureFlashBorder.BorderBrush = ResBrush("ThemeAccentBrush");
            CaptureFlashBorder.Opacity = 0.65;
        }
        else
        {
            CaptureFlashBorder.BeginAnimation(OpacityProperty, null);
            CaptureFlashBorder.Opacity = 0;
        }
    }

    private void UpdateChrome()
    {
        var isBattle = _vm.WorkspaceMode == AppWorkspaceMode.Battle;
        var isRecording = _vm.BattleLive.Recording;

        ModeTemplateBorder.Background = !isBattle ? ResBrush("ThemeAccentBrush") : Brushes.Transparent;
        ModeTemplateText.Foreground = !isBattle ? Brushes.White : ResBrush("ThemeTextSecondaryBrush");
        ModeTemplateText.FontWeight = !isBattle ? FontWeights.SemiBold : FontWeights.Medium;

        ModeBattleBorder.Background = isBattle
            ? ResBrush(isRecording ? "ThemeCrimsonBrush" : "ThemeAccentBrush")
            : Brushes.Transparent;
        ModeBattleText.Foreground = isBattle ? Brushes.White : ResBrush("ThemeTextSecondaryBrush");
        ModeBattleText.FontWeight = isBattle ? FontWeights.SemiBold : FontWeights.Medium;

        McpBadgeButton.Visibility = !isBattle && _vm.PlanSource is not null ? Visibility.Visible : Visibility.Collapsed;
        McpPopupScopeText.Text = $"{_vm.SelectedLocale} / {_vm.SelectedModule}";
        AuditButton.Visibility = isBattle ? Visibility.Collapsed : Visibility.Visible;

        if (isBattle)
        {
            ProgressCounterText.Text = $"{_vm.BattleRecordedCount}/{_vm.BattleTotalCount}";
            ProgressCounterText.Foreground = isRecording
                ? ResBrush("ThemeCrimsonBrush")
                : (_vm.BattleTotalCount > 0 && _vm.BattleRecordedCount == _vm.BattleTotalCount
                    ? ResBrush("ThemeEmeraldBrush")
                    : ResBrush("ThemeTextSecondaryBrush"));
        }
        else
        {
            ProgressCounterText.Text = $"{_vm.Navigator.CapturedCount}/{_vm.Navigator.TotalCount}";
            ProgressCounterText.Foreground = _vm.Navigator.IsAllCaptured
                ? ResBrush("ThemeEmeraldBrush")
                : ResBrush("ThemeTextSecondaryBrush");
        }

        MiniModeButton.ToolTip = _vm.IsMiniMode ? "展开面板" : "迷你条";
        CloseHudButton.ToolTip = $"隐藏悬浮窗 ({_vm.Shortcuts.SpecFor(HotKeyAction.ToggleHud).DisplayString})";

        DeviceLabelText.Text = _vm.CurrentDeviceButtonLabel;
        DeviceStatusDot.Fill = !_vm.DeviceHealth.Connected
            ? ResBrush("ThemeCrimsonBrush")
            : (_vm.AllDeviceChecksOk ? ResBrush("ThemeEmeraldBrush") : ResBrush("ThemeAmberBrush"));

        LocaleLabelText.Text = _vm.ShortSelectedLocale;
        ModuleLabelText.Text = _vm.SelectedModule;

        if (isBattle)
        {
            Divider1.Visibility = Visibility.Visible;
            LocaleButton.Visibility = Visibility.Collapsed;
            Divider2.Visibility = Visibility.Collapsed;
            ModuleButton.Visibility = Visibility.Collapsed;
            MiniScopeText.Visibility = Visibility.Collapsed;
            BattleScopeText.Visibility = Visibility.Visible;
            BattleScopeText.Text = $"{_vm.BattleState?.Server ?? "Global"} · {_vm.BattleState?.Language ?? "zh-tw"}";
            Divider3.Visibility = _vm.IsMiniMode ? Visibility.Collapsed : Visibility.Visible;
            RefreshTasksButton.Visibility = _vm.IsMiniMode ? Visibility.Collapsed : Visibility.Visible;
            RefreshTasksButton.ToolTip = "刷新录屏清单";
        }
        else
        {
            var normalVis = _vm.IsMiniMode ? Visibility.Collapsed : Visibility.Visible;
            Divider1.Visibility = normalVis;
            LocaleButton.Visibility = normalVis;
            Divider2.Visibility = normalVis;
            ModuleButton.Visibility = normalVis;
            Divider3.Visibility = normalVis;
            RefreshTasksButton.Visibility = normalVis;
            RefreshTasksButton.ToolTip = "刷新清单";
            BattleScopeText.Visibility = Visibility.Collapsed;
            MiniScopeText.Visibility = _vm.IsMiniMode ? Visibility.Visible : Visibility.Collapsed;
            MiniScopeText.Text = $"{_vm.ShortSelectedLocale} · {_vm.SelectedModule}";
        }

        UpdateProgressHairline();
    }

    private void UpdateProgressHairline()
    {
        var trackW = ProgressTrackGrid.ActualWidth;
        if (trackW <= 0) return;

        var isBattle = _vm.WorkspaceMode == AppWorkspaceMode.Battle;
        double frac;
        Brush fill;
        if (isBattle)
        {
            var live = _vm.BattleLive;
            if (live.Recording && live.DurationSec > 0)
            {
                frac = Math.Clamp(live.ElapsedSec / live.DurationSec, 0.0, 1.0);
                fill = ResBrush("ThemeCrimsonBrush");
            }
            else
            {
                frac = _vm.BattleCompletionProgress;
                fill = live.Recording
                    ? ResBrush("ThemeCrimsonBrush")
                    : (_vm.BattleTotalCount > 0 && _vm.BattleRecordedCount == _vm.BattleTotalCount
                        ? ResBrush("ThemeEmeraldBrush")
                        : ResBrush("ThemeAccentBrush"));
            }
        }
        else
        {
            frac = _vm.CompletionProgress;
            fill = _vm.Navigator.IsAllCaptured
                ? ResBrush("ThemeEmeraldBrush")
                : ResBrush("ThemeAccentBrush");
        }

        var targetW = trackW * frac;
        ProgressHairlineFill.Background = fill;

        if (Math.Abs(_progressWidth - targetW) < 0.01) return;
        _progressWidth = targetW;
        if (!SystemParameters.ClientAreaAnimation)
        {
            ProgressHairlineFill.BeginAnimation(WidthProperty, null);
            ProgressHairlineFill.Width = targetW;
            return;
        }
        var anim = new DoubleAnimation(targetW, TimeSpan.FromMilliseconds(140))
        {
            EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut }
        };
        ProgressHairlineFill.BeginAnimation(WidthProperty, anim);
    }

    private void UpdateBodyState()
    {
        BackendErrorPanel.Visibility = Visibility.Collapsed;
        LoadingPanel.Visibility = Visibility.Collapsed;
        OnboardingPanel.Visibility = Visibility.Collapsed;
        MiniModePanel.Visibility = Visibility.Collapsed;
        FullWorkspacePanel.Visibility = Visibility.Collapsed;
        BattleMiniPanel.Visibility = Visibility.Collapsed;
        BattleWorkspacePanel.Visibility = Visibility.Collapsed;

        if (!string.IsNullOrEmpty(_vm.BackendError))
        {
            BackendErrorPanel.Visibility = Visibility.Visible;
            BackendErrorText.Text = _vm.BackendError;
            var missVis = _vm.BackendErrorIsMissingPython ? Visibility.Visible : Visibility.Collapsed;
            CopySetupCmdButton.Visibility = missVis;
            ChoosePythonErrorButton.Visibility = missVis;
        }
        else if (!_vm.BackendReady)
        {
            LoadingPanel.Visibility = Visibility.Visible;
        }
        else if (_vm.WorkspaceMode == AppWorkspaceMode.Battle)
        {
            if (_vm.IsMiniMode)
                BattleMiniPanel.Visibility = Visibility.Visible;
            else
                BattleWorkspacePanel.Visibility = Visibility.Visible;
        }
        else if (!_vm.HasValidRepo)
        {
            OnboardingPanel.Visibility = Visibility.Visible;
            var recents = _vm.RecentRepos.Take(4).ToList();
            OnboardingRecentPanel.Visibility = recents.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            OnboardingRecentList.ItemsSource = recents;
        }
        else if (_vm.IsMiniMode)
        {
            MiniModePanel.Visibility = Visibility.Visible;
        }
        else
        {
            FullWorkspacePanel.Visibility = Visibility.Visible;
        }
    }

    private void UpdateMissionAndMini()
    {
        var task = _vm.Navigator.ActiveTask;
        UpdateShutter();
        var capShortcut = _vm.Shortcuts.SpecFor(HotKeyAction.Capture).DisplayString;
        CaptureShortcutText.Text = capShortcut;
        MiniCaptureShortcutText.Text = capShortcut;
        PreviousButton.ToolTip = $"上一项 ({_vm.Shortcuts.SpecFor(HotKeyAction.PreviousItem).DisplayString})";
        SkipButton.ToolTip = $"跳过 ({_vm.Shortcuts.SpecFor(HotKeyAction.SkipNext).DisplayString})";

        if (task is null)
        {
            MissionActiveContent.Visibility = Visibility.Collapsed;
            MissionEmptyText.Visibility = Visibility.Visible;
            MiniIndexText.Text = "";
            MiniTitleText.Text = "当前筛选无任务";
            MiniInstructionText.Text = "";
            MiniCostBadge.Visibility = Visibility.Collapsed;
            return;
        }

        MissionActiveContent.Visibility = Visibility.Visible;
        MissionEmptyText.Visibility = Visibility.Collapsed;

        MissionIndexText.Text = $"#{task.Index}";
        MissionTitleText.Text = task.Title;
        MissionInstructionText.Text = task.Instruction;
        ApplyCostBadge(MissionCostBadge, MissionCostText, task.Cost);

        if (!string.IsNullOrWhiteSpace(task.Caution) && task.Caution != task.Cost.BadgeTitle())
        {
            MissionCautionRow.Visibility = Visibility.Visible;
            MissionCautionText.Text = task.Caution;
        }
        else
        {
            MissionCautionRow.Visibility = Visibility.Collapsed;
        }

        var reference = _vm.IsMiniMode ? null : task.Reference;
        ReferenceWellBorder.Visibility = reference is null ? Visibility.Collapsed : Visibility.Visible;
        ReferenceLocaleBadgeText.Text = reference?.Locale ?? "";
        FramePreview.Display(ReferenceSpecimenImage, reference?.Path, _vm.TaskRevision.ToString());

        MissionKeyText.Text = task.Key;
        MissionKeyText.ToolTip = task.Key;
        MissionBoxText.Text = task.BoxLabel;
        // Mini strip sync
        MiniIndexText.Text = $"#{task.Index}";
        MiniTitleText.Text = task.Title;
        ApplyCostBadge(MiniCostBadge, MiniCostText, task.Cost);
    }

    private void UpdateShutter()
    {
        var task = _vm.Navigator.ActiveTask;
        CaptureButtonLabel.Text = MiniCaptureLabel.Text =
            _vm.IsCapturing ? "拍摄中…" : task?.IsCaptured == true ? "重拍" : "拍摄";
        CaptureButton.IsEnabled = MiniCaptureButton.IsEnabled = !_vm.IsCapturing && task != null;
        var last = _vm.Navigator.LastCapturedTask;
        MiniInstructionText.Text = _vm.StatusBannerIsError ? _vm.StatusBanner : task?.Instruction ?? "";
        MiniInstructionText.Foreground = ResBrush(_vm.StatusBannerIsError ? "ThemeCrimsonBrush" : "ThemeTextSecondaryBrush");
        MiniInstructionText.ToolTip = MiniInstructionText.Text;
        MiniResultText.Text = _vm.IsCapturing || _vm.StatusBannerIsError ? ""
            : last?.Capture is { } cap && _vm.LastTiming is { } t && t.CapturedAt == cap.CapturedAt
                ? cap.Quality.IsWarning ? $"#{last.Index} 待检查" : $"✓ #{last.Index} · {t.Milliseconds} ms"
                : "";
        MiniResultText.ToolTip = _vm.StatusBanner;
    }

    private void ApplyCostBadge(Border badge, TextBlock label, CostTier cost)
    {
        var title = cost.BadgeTitle();
        if (string.IsNullOrEmpty(title))
        {
            badge.Visibility = Visibility.Collapsed;
            return;
        }
        badge.Visibility = Visibility.Visible;
        label.Text = title;
        if (cost == CostTier.Daily)
        {
            badge.Background = ResBrush("ThemeCrimsonSoftBrush");
            label.Foreground = ResBrush("ThemeCrimsonBrush");
        }
        else
        {
            badge.Background = ResBrush("ThemeAmberSoftBrush");
            label.Foreground = ResBrush("ThemeAmberBrush");
        }
    }

    private void UpdateReviewDock()
    {
        var lastTask = _vm.Navigator.LastCapturedTask;
        if (_vm.IsMiniMode || lastTask?.Capture is not { } cap)
        {
            FramePreview.Display(ReviewFocusImage, null);
            FramePreview.Display(ReviewThumbImage, null);
            InstantReviewDock.Visibility = Visibility.Collapsed;
            return;
        }

        InstantReviewDock.Visibility = Visibility.Visible;
        var statusBrush = cap.Quality.IsError
            ? ResBrush("ThemeCrimsonBrush")
            : (cap.Quality.IsWarning ? ResBrush("ThemeAmberBrush") : ResBrush("ThemeEmeraldBrush"));

        ReviewStatusDot.Fill = statusBrush;
        ReviewKeyText.Text = $"#{lastTask.Index} {lastTask.Key}";
        RetakeShortcutText.Text = _vm.Shortcuts.SpecFor(HotKeyAction.RetakeLast).DisplayString;
        FocusPreviewBorder.BorderBrush = statusBrush;

        FramePreview.Display(ReviewFocusImage, cap.FocusPath, cap.CapturedAt);
        FramePreview.Display(ReviewThumbImage, cap.ThumbPath, cap.CapturedAt);
        ReviewDurationText.Text = _vm.LastTiming is { } t && t.CapturedAt == cap.CapturedAt
            ? $"{t.Milliseconds} ms" : "";

        if (cap.Quality.Warnings.Count > 0)
        {
            ReviewTelemetryText.Text = cap.Quality.Warnings[0].Message;
            ReviewTelemetryText.Foreground = statusBrush;
            ReviewTelemetryText.FontFamily = (FontFamily)Application.Current.FindResource("UiFont");
        }
        else
        {
            ReviewTelemetryText.Text = $"{cap.Width}×{cap.Height} · Y={(int)cap.Quality.RoiMeanLuma}";
            ReviewTelemetryText.Foreground = ResBrush("ThemeTextMutedBrush");
            ReviewTelemetryText.FontFamily = (FontFamily)Application.Current.FindResource("MonoFont");
        }
    }

    private void UpdateChecklist()
    {
        if (GapsOnlyCheckBox.IsChecked != _vm.GapsOnly)
        {
            GapsOnlyCheckBox.IsChecked = _vm.GapsOnly;
        }

        var groups = _vm.GroupedTasks;
        var rebuild = _renderedNavigator != _vm.Navigator || _renderedGapsOnly != _vm.GapsOnly
            || groups.Sum(g => g.TotalCount) != _rowElements.Count;
        if (rebuild)
        {
            _renderedNavigator = _vm.Navigator;
            _renderedGapsOnly = _vm.GapsOnly;
            ChecklistContainer.Children.Clear();
            _rowElements.Clear();
            _rowStates.Clear();
            _groupCounters.Clear();
        }

        var uiFont = (FontFamily)Application.Current.FindResource("UiFont");
        var monoFont = (FontFamily)Application.Current.FindResource("MonoFont");

        foreach (var group in groups)
        {
            if (!rebuild)
            {
                _groupCounters[group.Name].Text = group.CounterText;
                foreach (var row in group.Items)
                {
                    var state = (row.IsActive, row.StatusKind);
                    if (_rowStates[row.Key] == state) continue;
                    var index = ChecklistContainer.Children.IndexOf(_rowElements[row.Key]);
                    var replacement = BuildTaskRow(row, uiFont, monoFont);
                    ChecklistContainer.Children[index] = replacement;
                    _rowElements[row.Key] = replacement;
                    _rowStates[row.Key] = state;
                }
                continue;
            }
            var headerGrid = new Grid { Margin = new Thickness(12, 8, 12, 3) };
            headerGrid.Children.Add(new TextBlock
            {
                Text = group.Name,
                FontFamily = uiFont,
                FontSize = 10.5,
                FontWeight = FontWeights.SemiBold,
                Foreground = ResBrush("ThemeTextMutedBrush")
            });
            var counter = new TextBlock
            {
                Text = group.CounterText,
                FontFamily = monoFont,
                FontSize = 10.5,
                Foreground = ResBrush("ThemeTextMutedBrush"),
                HorizontalAlignment = HorizontalAlignment.Right
            };
            _groupCounters[group.Name] = counter;
            headerGrid.Children.Add(counter);
            ChecklistContainer.Children.Add(headerGrid);

            foreach (var row in group.Items)
            {
                var rowBorder = BuildTaskRow(row, uiFont, monoFont);
                _rowElements[row.Key] = rowBorder;
                _rowStates[row.Key] = (row.IsActive, row.StatusKind);
                ChecklistContainer.Children.Add(rowBorder);
            }
        }
    }

    private Border BuildTaskRow(TaskRowViewModel row, FontFamily uiFont, FontFamily monoFont)
    {
        var border = new Border
        {
            CornerRadius = new CornerRadius(6),
            Margin = new Thickness(6, 1, 6, 1),
            Padding = new Thickness(8, 5, 8, 5),
            Cursor = Cursors.Hand,
            Background = row.IsActive ? ResBrush("ThemeAccentSoftBrush") : Brushes.Transparent
        };

        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(24) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

        // Status glyph
        var statusEl = BuildStatusGlyph(row.StatusKind);
        Grid.SetColumn(statusEl, 0);
        grid.Children.Add(statusEl);

        // Index
        var idxTb = new TextBlock
        {
            Text = row.IndexText,
            FontFamily = monoFont,
            FontSize = 11,
            Foreground = ResBrush("ThemeTextMutedBrush"),
            HorizontalAlignment = HorizontalAlignment.Right,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 0, 6, 0)
        };
        Grid.SetColumn(idxTb, 1);
        grid.Children.Add(idxTb);

        // Title + Key
        var titleStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        titleStack.Children.Add(new TextBlock
        {
            Text = row.Title,
            FontFamily = uiFont,
            FontSize = 12,
            FontWeight = row.IsActive ? FontWeights.SemiBold : FontWeights.Normal,
            Foreground = row.IsCaptured ? ResBrush("ThemeTextSecondaryBrush") : ResBrush("ThemeTextPrimaryBrush"),
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        titleStack.Children.Add(new TextBlock
        {
            Text = row.Key,
            FontFamily = monoFont,
            FontSize = 10,
            Foreground = ResBrush("ThemeTextMutedBrush"),
            TextTrimming = TextTrimming.CharacterEllipsis
        });
        Grid.SetColumn(titleStack, 2);
        grid.Children.Add(titleStack);

        // Right-side actions or audit badge
        FrameworkElement? actionPanel = null;
        if (row.IsCaptured)
        {
            var stack = new StackPanel
            {
                Orientation = Orientation.Horizontal,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(4, 0, 0, 0),
                Opacity = row.IsActive ? 1.0 : 0.45
            };

            var previewBtn = new Button
            {
                Style = (Style)Application.Current.FindResource("ToolbarIconButton"),
                Width = 22,
                Height = 22,
                ToolTip = "查看大图",
                Content = new Path
                {
                    Data = Geometry.Parse("M 5.5,1.5 A 4,4 0 1 0 5.5,9.5 A 4,4 0 1 0 5.5,1.5 M 8.5,8.5 L 11.5,11.5"),
                    Stroke = ResBrush("ThemeTextSecondaryBrush"),
                    StrokeThickness = 1.3,
                    StrokeStartLineCap = PenLineCap.Round,
                    StrokeEndLineCap = PenLineCap.Round,
                    Width = 11,
                    Height = 11,
                    Stretch = Stretch.Uniform
                }
            };
            previewBtn.Click += (_, e) =>
            {
                e.Handled = true;
                _vm.OpenLoupe(row.Key);
            };

            var clearBtn = new Button
            {
                Style = (Style)Application.Current.FindResource("ToolbarIconButton"),
                Width = 22,
                Height = 22,
                ToolTip = "清除",
                Content = new Path
                {
                    Data = Geometry.Parse("M 3,3 L 9,9 M 9,3 L 3,9"),
                    Stroke = ResBrush("ThemeTextMutedBrush"),
                    StrokeThickness = 1.3,
                    StrokeStartLineCap = PenLineCap.Round,
                    Width = 9,
                    Height = 9,
                    Stretch = Stretch.Uniform
                }
            };
            clearBtn.Click += async (_, e) =>
            {
                e.Handled = true;
                await _vm.ClearCaptureAsync(row.Key);
            };

            stack.Children.Add(previewBtn);
            stack.Children.Add(clearBtn);
            actionPanel = stack;
            Grid.SetColumn(stack, 3);
            grid.Children.Add(stack);
        }
        else if (row.HasAuditBadge)
        {
            var badge = new Border
            {
                Background = ResBrush("ThemeAmberSoftBrush"),
                CornerRadius = new CornerRadius(4),
                Padding = new Thickness(5, 1.5, 5, 1.5),
                Margin = new Thickness(4, 0, 0, 0),
                VerticalAlignment = VerticalAlignment.Center,
                Child = new TextBlock
                {
                    Text = row.AuditShortBadge,
                    FontFamily = uiFont,
                    FontSize = 9.5,
                    FontWeight = FontWeights.Medium,
                    Foreground = ResBrush("ThemeAmberBrush")
                }
            };
            Grid.SetColumn(badge, 3);
            grid.Children.Add(badge);
        }

        border.Child = grid;

        border.MouseEnter += (_, _) =>
        {
            if (!row.IsActive) border.Background = ResBrush("ThemeSurfaceHoverBrush");
            if (actionPanel is not null) actionPanel.Opacity = 1.0;
        };
        border.MouseLeave += (_, _) =>
        {
            if (!row.IsActive) border.Background = Brushes.Transparent;
            if (actionPanel is not null && !row.IsActive) actionPanel.Opacity = 0.45;
        };
        border.MouseLeftButtonDown += (_, _) => _vm.SelectTask(row.Key);

        return border;
    }

    private UIElement BuildStatusGlyph(string statusKind)
    {
        return statusKind switch
        {
            "done" => new Path
            {
                Data = Geometry.Parse("M 6,0.8 A 5.2,5.2 0 1 0 6,11.2 A 5.2,5.2 0 1 0 6,0.8 M 3.5,6.2 L 5.2,8 L 8.6,4.2"),
                Stroke = ResBrush("ThemeEmeraldBrush"),
                StrokeThickness = 1.4,
                StrokeStartLineCap = PenLineCap.Round,
                StrokeEndLineCap = PenLineCap.Round,
                StrokeLineJoin = PenLineJoin.Round,
                Width = 12,
                Height = 12,
                VerticalAlignment = VerticalAlignment.Center,
                Stretch = Stretch.Uniform
            },
            "warning" => new Path
            {
                Data = Geometry.Parse("M 6,1 L 11.3,10.5 L 0.7,10.5 Z M 6,4.5 L 6,7.3 M 6,8.8 L 6,9.1"),
                Stroke = ResBrush("ThemeAmberBrush"),
                StrokeThickness = 1.35,
                StrokeLineJoin = PenLineJoin.Round,
                Width = 12,
                Height = 11,
                VerticalAlignment = VerticalAlignment.Center,
                Stretch = Stretch.Uniform
            },
            "error" => new Path
            {
                Data = Geometry.Parse("M 6,0.8 A 5.2,5.2 0 1 0 6,11.2 A 5.2,5.2 0 1 0 6,0.8 M 6,3.5 L 6,6.8 M 6,8.4 L 6,8.7"),
                Stroke = ResBrush("ThemeCrimsonBrush"),
                StrokeThickness = 1.4,
                Width = 12,
                Height = 12,
                VerticalAlignment = VerticalAlignment.Center,
                Stretch = Stretch.Uniform
            },
            "active" => new Grid
            {
                Width = 12,
                Height = 12,
                VerticalAlignment = VerticalAlignment.Center,
                Children =
                {
                    new Ellipse { Width = 11, Height = 11, Stroke = ResBrush("ThemeAccentTextBrush"), StrokeThickness = 1.4 },
                    new Ellipse { Width = 5, Height = 5, Fill = ResBrush("ThemeAccentTextBrush") }
                }
            },
            "skipped" => new Path
            {
                Data = Geometry.Parse("M 3,3 L 7,6 L 3,9 M 8.5,3 L 8.5,9"),
                Stroke = ResBrush("ThemeTextMutedBrush"),
                StrokeThickness = 1.35,
                StrokeStartLineCap = PenLineCap.Round,
                StrokeEndLineCap = PenLineCap.Round,
                Width = 10,
                Height = 10,
                VerticalAlignment = VerticalAlignment.Center,
                Stretch = Stretch.Uniform
            },
            _ => new Ellipse
            {
                Width = 10,
                Height = 10,
                Stroke = ResBrush("ThemeTextMutedBrush"),
                Opacity = 0.65,
                StrokeThickness = 1.2,
                VerticalAlignment = VerticalAlignment.Center
            }
        };
    }

    private void ScrollActiveRowIntoView(string? key)
    {
        if (string.IsNullOrEmpty(key)) return;
        Dispatcher.BeginInvoke(() =>
        {
            if (_rowElements.TryGetValue(key, out var el))
            {
                el.BringIntoView();
            }
        }, System.Windows.Threading.DispatcherPriority.Loaded);
    }

    private void UpdateFooter()
    {
        if (_vm.IsMiniMode) UpdateShutter();
        if (!string.IsNullOrEmpty(_vm.StatusBanner) &&
            _vm.StatusBanner != _vm.Navigator.LastCapturedTask?.Capture?.Quality.Warnings.FirstOrDefault()?.Message)
        {
            var dotBrush = _vm.StatusBannerIsError ? ResBrush("ThemeCrimsonBrush") : ResBrush("ThemeAccentTextBrush");
            var txtBrush = _vm.StatusBannerIsError ? ResBrush("ThemeCrimsonBrush") : ResBrush("ThemeTextSecondaryBrush");

            StatusBannerRow.Visibility = Visibility.Visible;
            StatusBannerText.Text = _vm.StatusBanner;
            StatusBannerDot.Fill = dotBrush;
            StatusBannerText.Foreground = txtBrush;

            OnboardingBannerFooter.Visibility = Visibility.Visible;
            OnboardingBannerText.Text = _vm.StatusBanner;
            OnboardingBannerDot.Fill = dotBrush;
            OnboardingBannerText.Foreground = txtBrush;
        }
        else
        {
            StatusBannerRow.Visibility = Visibility.Collapsed;
            OnboardingBannerFooter.Visibility = Visibility.Collapsed;
        }

        if (!string.IsNullOrWhiteSpace(_vm.GitBranch))
        {
            GitBranchButton.Visibility = Visibility.Visible;
            GitBranchText.Text = _vm.GitBranch;
            if (_vm.GitDirtyCount > 0)
            {
                GitDirtyText.Visibility = Visibility.Visible;
                GitDirtyText.Text = $"*{_vm.GitDirtyCount}";
            }
            else
            {
                GitDirtyText.Visibility = Visibility.Collapsed;
            }
        }
        else
        {
            GitBranchButton.Visibility = Visibility.Collapsed;
        }

        VerifyButton.IsEnabled = !_vm.IsVerifying;
        VerifyButtonText.Text = _vm.IsVerifying ? "校验中" : "校验";
    }

    // MARK: - Battle Recorder Views

    private static string FormatBattleTime(double elapsed, double duration)
    {
        var el = elapsed.ToString("0.0", CultureInfo.InvariantCulture);
        if (duration > 0)
        {
            var dur = duration.ToString("0", CultureInfo.InvariantCulture);
            return $"{el}s / {dur}s";
        }
        return $"{el}s";
    }

    private Brush BattleFpsBrush(double actual, double target)
    {
        if (actual <= 0) return ResBrush("ThemeTextMutedBrush");
        if (actual >= target * 0.92) return ResBrush("ThemeEmeraldBrush");
        if (actual >= target * 0.75) return ResBrush("ThemeAmberBrush");
        return ResBrush("ThemeCrimsonBrush");
    }

    private void UpdateBattleLiveProgressBar()
    {
        var live = _vm.BattleLive;
        if (!live.Recording || live.DurationSec <= 0)
        {
            BattleLiveProgressTrack.Visibility = Visibility.Collapsed;
            return;
        }
        BattleLiveProgressTrack.Visibility = Visibility.Visible;
        var trackW = BattleLiveProgressTrack.ActualWidth;
        if (trackW <= 0) return;
        var frac = Math.Clamp(live.ElapsedSec / live.DurationSec, 0.0, 1.0);
        BattleLiveProgressFill.Width = Math.Max(4.0, trackW * frac);
    }

    private void UpdateBattleViews()
    {
        var state = _vm.BattleState;
        var live = _vm.BattleLive;
        var asm = _vm.BattleAssemble;
        var ar = _vm.BattleAutoRun;
        var item = _vm.ActiveBattleItem;
        var capShortcut = _vm.Shortcuts.SpecFor(HotKeyAction.Capture).DisplayString;
        var markShortcut = _vm.Shortcuts.SpecFor(HotKeyAction.RetakeLast).DisplayString;
        var prevShortcut = _vm.Shortcuts.SpecFor(HotKeyAction.PreviousItem).DisplayString;
        var nextShortcut = _vm.Shortcuts.SpecFor(HotKeyAction.SkipNext).DisplayString;
        var asmShortcut = _vm.Shortcuts.SpecFor(HotKeyAction.ToggleLoupe).DisplayString;

        var recordLabel = live.Stopping
            ? "封装 MCAP…"
            : (_vm.IsStartingBattle
                ? "启动抓帧…"
                : (live.Recording ? "停止并保存" : (item?.Recorded == true ? "重新录制" : "开始录制")));
        var recordStyle = (Style)Application.Current.FindResource(live.Recording ? "PrimaryDangerButton" : "PrimaryAccentButton");
        var recordEnabled = !(_vm.IsStartingBattle || live.Stopping || asm.Running || ar.Running);

        // 1. Mini Battle Strip
        BattleMiniIndexText.Text = _vm.ActiveBattleIndex.HasValue ? $"#{_vm.ActiveBattleIndex.Value}" : "";
        BattleMiniIndexText.Foreground = ResBrush(live.Recording ? "ThemeCrimsonBrush" : "ThemeAccentTextBrush");
        BattleMiniTitleText.Text = item?.Title ?? "快速战斗录屏";
        BattleMiniFpsBadgeText.Text = $"{(int)Math.Round(_vm.EffectiveBattleFps)} FPS";

        BattleMiniLiveRow.Visibility = Visibility.Collapsed;
        BattleMiniProgressRow.Visibility = Visibility.Collapsed;
        BattleMiniHintText.Visibility = Visibility.Collapsed;

        if (live.Recording)
        {
            BattleMiniLiveRow.Visibility = Visibility.Visible;
            BattleMiniTimeText.Text = FormatBattleTime(live.ElapsedSec, live.DurationSec);
            BattleMiniActualFpsText.Text = $"{live.ActualFps.ToString("0.0", CultureInfo.InvariantCulture)} fps";
            BattleMiniActualFpsText.Foreground = BattleFpsBrush(live.ActualFps, live.TargetFps);
            BattleMiniDropText.Text = $"丢 {live.DroppedSlots}";
            BattleMiniDropText.Foreground = ResBrush(live.DroppedSlots > 5 ? "ThemeAmberBrush" : "ThemeTextMutedBrush");
            BattleMiniSizeText.Text = $"{live.SizeMb.ToString("0", CultureInfo.InvariantCulture)} MB";
        }
        else if (ar.Running)
        {
            BattleMiniProgressRow.Visibility = Visibility.Visible;
            var stage = string.IsNullOrWhiteSpace(ar.Stage) ? "执行中…" : ar.Stage;
            BattleMiniProgressText.Text = $"连录 {ar.CurrentIndex}/{ar.TotalCount} · {stage}";
        }
        else if (asm.Running)
        {
            BattleMiniProgressRow.Visibility = Visibility.Visible;
            BattleMiniProgressText.Text = string.IsNullOrWhiteSpace(asm.Stage) ? "正在自动编队…" : asm.Stage;
        }
        else
        {
            BattleMiniHintText.Visibility = Visibility.Visible;
            BattleMiniHintText.Text = _vm.StatusBannerIsError
                ? (_vm.StatusBanner ?? "")
                : (!string.IsNullOrWhiteSpace(item?.FormationDisplay)
                    ? item!.FormationDisplay
                    : "进入纯战斗画面后按快捷键开始无损录制");
            BattleMiniHintText.Foreground = ResBrush(_vm.StatusBannerIsError ? "ThemeCrimsonBrush" : "ThemeTextSecondaryBrush");
        }

        if (ar.Running)
        {
            BattleMiniStopAutoRunButton.Visibility = Visibility.Visible;
            BattleMiniStopAutoRunButton.IsEnabled = !ar.Stopping;
            BattleMiniStopAutoRunLabel.Text = ar.Stopping ? "正在中止连录…" : "中止自动连录";
            BattleMiniIdleActionsGrid.Visibility = Visibility.Collapsed;
        }
        else
        {
            BattleMiniStopAutoRunButton.Visibility = Visibility.Collapsed;
            BattleMiniIdleActionsGrid.Visibility = Visibility.Visible;
            BattleMiniRecordButton.Style = recordStyle;
            BattleMiniRecordButton.IsEnabled = recordEnabled;
            BattleMiniRecordLabel.Text = recordLabel;
            BattleMiniRecordShortcutText.Text = capShortcut;
            BattleMiniMarkButton.Visibility = live.Recording ? Visibility.Visible : Visibility.Collapsed;
            BattleMiniMarkButton.ToolTip = $"标记难例帧 ({markShortcut})";
            BattleMiniAssembleButton.Visibility = live.Recording ? Visibility.Collapsed : Visibility.Visible;
            BattleMiniAssembleButton.IsEnabled = _vm.CanAssembleActiveBattle;
            BattleMiniAssembleButton.Opacity = _vm.CanAssembleActiveBattle ? 1.0 : 0.45;
            BattleMiniAssembleButton.ToolTip = $"一键自动编队 ({asmShortcut})";
            BattleMiniPrevButton.Visibility = live.Recording ? Visibility.Collapsed : Visibility.Visible;
            BattleMiniNextButton.Visibility = live.Recording ? Visibility.Collapsed : Visibility.Visible;
        }

        if (_vm.IsMiniMode) return;

        // 2. Full Battle Mission Stage
        BattlePythonWarnBorder.Visibility = state is not null && !state.RecorderPythonReady
            ? Visibility.Visible
            : Visibility.Collapsed;

        BattleMissionIndexText.Text = _vm.ActiveBattleIndex.HasValue ? $"#{_vm.ActiveBattleIndex.Value}" : "";
        BattleMissionIndexText.Foreground = ResBrush(live.Recording ? "ThemeCrimsonBrush" : "ThemeAccentTextBrush");
        BattleMissionTitleText.Text = item?.Title ?? "自由战斗录制";
        BattleMissionBossText.Text = item?.Boss ?? "";
        BattleMissionBossText.ToolTip = item?.Boss;

        BattleRecordButton.Style = recordStyle;
        BattleRecordButton.IsEnabled = recordEnabled;
        BattleRecordLabel.Text = recordLabel;
        BattleRecordShortcutText.Text = capShortcut;
        BattleRecordDot.Width = live.Recording ? 8 : 8.5;
        BattleRecordDot.Height = live.Recording ? 8 : 8.5;

        BattleMarkButton.Visibility = live.Recording ? Visibility.Visible : Visibility.Collapsed;
        BattleMarkLabel.Text = live.MarkedCount > 0 ? $"难例 {live.MarkedCount}" : "标难例";
        BattleMarkButton.ToolTip = $"在当前帧写入难例标记 ({markShortcut})";
        BattlePrevButton.Visibility = live.Recording ? Visibility.Collapsed : Visibility.Visible;
        BattleNextButton.Visibility = live.Recording ? Visibility.Collapsed : Visibility.Visible;
        BattlePrevButton.IsEnabled = !ar.Running;
        BattleNextButton.IsEnabled = !ar.Running;
        BattlePrevButton.ToolTip = $"上一局 ({prevShortcut})";
        BattleNextButton.ToolTip = $"下一局 ({nextShortcut})";

        // FPS & Duration pill toggles
        var controlsEnabled = !live.Recording && !ar.Running;
        var curFps = (int)Math.Round(_vm.EffectiveBattleFps);
        var curDur = (int)Math.Round(_vm.EffectiveBattleDuration);
        ApplyPillToggle(BattleFps30Button, BattleFps30Border, BattleFps30Text, curFps == 30, controlsEnabled);
        ApplyPillToggle(BattleFps10Button, BattleFps10Border, BattleFps10Text, curFps == 10, controlsEnabled);
        ApplyPillToggle(BattleDur50Button, BattleDur50Border, BattleDur50Text, curDur == 50, controlsEnabled);
        ApplyPillToggle(BattleDur60Button, BattleDur60Border, BattleDur60Text, curDur == 60, controlsEnabled);
        ApplyPillToggle(BattleDur90Button, BattleDur90Border, BattleDur90Text, curDur == 90, controlsEnabled);
        ApplyPillToggle(BattleDur0Button, BattleDur0Border, BattleDur0Text, curDur == 0, controlsEnabled);

        var skillOn = _vm.BattleAutoSkillCasts;
        BattleSkillCastToggleButton.IsEnabled = controlsEnabled;
        BattleSkillCastToggleText.Text = skillOn ? "技能暗屏: 开" : "技能暗屏: 关";
        BattleSkillCastToggleText.Foreground = ResBrush(skillOn ? "ThemeEmeraldBrush" : "ThemeTextSecondaryBrush");
        BattleSkillCastToggleBorder.Background = ResBrush(skillOn ? "ThemeEmeraldSoftBrush" : "ThemeSurfaceControlBrush");
        BattleSkillCastToggleBorder.BorderBrush = ResBrush(skillOn ? "ThemeEmeraldBrush" : "ThemeHairlineStrongBrush");

        if (ar.Running)
        {
            BattleStopAutoRunButton.Visibility = Visibility.Visible;
            BattleStopAutoRunButton.IsEnabled = !ar.Stopping;
            BattleStopAutoRunLabel.Text = ar.Stopping ? "中止中" : "中止连录";
            BattleAutoRunButton.Visibility = Visibility.Collapsed;
        }
        else
        {
            BattleStopAutoRunButton.Visibility = Visibility.Collapsed;
            BattleAutoRunButton.Visibility = Visibility.Visible;
            BattleAutoRunButton.IsEnabled = _vm.CanStartBattleAutoRun;
            BattleAutoRunLabel.Text = _vm.BattlePendingCount > 0 ? $"自动连录({_vm.BattlePendingCount})" : "自动连录";
            BattleAutoRunLabel.Foreground = ResBrush(_vm.CanStartBattleAutoRun ? "ThemeAccentTextBrush" : "ThemeTextMutedBrush");
            BattleAutoRunBorder.Background = ResBrush(_vm.CanStartBattleAutoRun ? "ThemeAccentSoftBrush" : "ThemeSurfaceControlBrush");
            BattleAutoRunBorder.BorderBrush = ResBrush(_vm.CanStartBattleAutoRun ? "ThemeAccentBrush" : "ThemeHairlineBrush");
        }

        // Auto-Run card (can co-exist above live telemetry while auto-run is recording)
        if (ar.Running)
        {
            BattleAutoRunCard.Visibility = Visibility.Visible;
            BattleAutoRunCountText.Text = $"自动连录 {ar.CurrentIndex}/{ar.TotalCount}";
            BattleAutoRunItemTitleText.Text = ar.ItemTitle;
            BattleAutoRunStageText.Text = string.IsNullOrWhiteSpace(ar.Stage) ? "正在执行无人值守队列…" : ar.Stage;
        }
        else
        {
            BattleAutoRunCard.Visibility = Visibility.Collapsed;
        }

        // Live Telemetry vs Assemble vs Idle Formation card
        BattleLiveTelemetryCard.Visibility = Visibility.Collapsed;
        BattleAssembleCard.Visibility = Visibility.Collapsed;
        BattleFormationCard.Visibility = Visibility.Collapsed;

        if (live.Recording)
        {
            BattleLiveTelemetryCard.Visibility = Visibility.Visible;
            var castsDone = live.SkillCastsDone ?? 0;
            BattleLiveStatusText.Text = live.Stopping
                ? "正在封装无损 MCAP…"
                : (castsDone > 0 ? $"正在无损录制 · 技能 {castsDone}" : "正在无损录制 1280×720");
            BattleLiveTimeText.Text = FormatBattleTime(live.ElapsedSec, live.DurationSec);
            BattleLiveFpsText.Text = live.ActualFps.ToString("0.0", CultureInfo.InvariantCulture);
            BattleLiveFpsText.Foreground = BattleFpsBrush(live.ActualFps, live.TargetFps);
            BattleLiveDupText.Text = $"{(live.DuplicateRate * 100.0).ToString("0.0", CultureInfo.InvariantCulture)}%";
            BattleLiveDupText.Foreground = ResBrush(live.DuplicateRate > 0.15 ? "ThemeAmberBrush" : "ThemeTextPrimaryBrush");
            BattleLiveDropText.Text = live.DroppedSlots.ToString(CultureInfo.InvariantCulture);
            BattleLiveDropText.Foreground = ResBrush(live.DroppedSlots > 5 ? "ThemeAmberBrush" : "ThemeEmeraldBrush");
            BattleLiveSizeText.Text = $"{live.SizeMb.ToString("0", CultureInfo.InvariantCulture)}M";
            UpdateBattleLiveProgressBar();
        }
        else if (!ar.Running && asm.Running)
        {
            BattleAssembleCard.Visibility = Visibility.Visible;
            BattleAssembleStageText.Text = string.IsNullOrWhiteSpace(asm.Stage) ? "正在扫描并勾选目标阵容…" : asm.Stage;
        }
        else if (!ar.Running && item is not null)
        {
            BattleFormationCard.Visibility = Visibility.Visible;
            BattleFormationDisplayText.Visibility = string.IsNullOrWhiteSpace(item.FormationDisplay) ? Visibility.Collapsed : Visibility.Visible;
            BattleFormationDisplayText.Text = item.FormationDisplay;
            BattleNoteText.Visibility = string.IsNullOrWhiteSpace(item.Note) ? Visibility.Collapsed : Visibility.Visible;
            BattleNoteText.Text = item.Note;
            BattleAssembleButton.Visibility = _vm.AutoFormationReady && item.Formation.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            BattleAssembleButton.ToolTip = $"在游戏「編輯」或「快速編輯」界面调用 BAAS 自动编队 ({asmShortcut})";
        }

        // 3. Last Recorded QC Review Dock
        var lastRes = state?.LastResult;
        if (lastRes is not null && !live.Recording)
        {
            BattleReviewDock.Visibility = Visibility.Visible;
            var statusBrush = ResBrush(lastRes.IsHealthy ? "ThemeEmeraldBrush" : "ThemeAmberBrush");
            BattleReviewStatusIcon.Text = lastRes.IsHealthy ? "✓" : "!";
            BattleReviewStatusIcon.Foreground = statusBrush;
            BattleReviewSampleIdText.Text = lastRes.SampleId;
            BattleReviewSampleIdText.ToolTip = lastRes.SampleId;
            BattleDeleteLastButton.IsEnabled = !live.Recording && !ar.Running;

            var hasThumbs = !string.IsNullOrEmpty(lastRes.FirstPreviewPath) || !string.IsNullOrEmpty(lastRes.LastPreviewPath);
            BattleThumbsGrid.Visibility = hasThumbs ? Visibility.Visible : Visibility.Collapsed;
            BattleFirstThumbBorder.BorderBrush = statusBrush;
            BattleLastThumbBorder.BorderBrush = statusBrush;
            FramePreview.Display(BattleFirstThumbImage, lastRes.FirstPreviewPath, lastRes.RecordedAt);
            FramePreview.Display(BattleLastThumbImage, lastRes.LastPreviewPath, lastRes.RecordedAt);

            var fpsStr = lastRes.ActualFps.ToString("0.0", CultureInfo.InvariantCulture);
            var dupStr = (lastRes.DuplicateRate * 100.0).ToString("0.0", CultureInfo.InvariantCulture);
            BattleReviewStatsText.Text = $"{lastRes.Ticks} 帧 · {fpsStr} fps · 重复 {dupStr}% · 丢 {lastRes.DroppedSlots}";
            BattleReviewStatsText.Foreground = ResBrush(lastRes.IsHealthy ? "ThemeTextSecondaryBrush" : "ThemeAmberBrush");
            BattleReviewSizeText.Text = $"{lastRes.SizeMb.ToString("0", CultureInfo.InvariantCulture)} MB";
        }
        else
        {
            FramePreview.Display(BattleFirstThumbImage, null);
            FramePreview.Display(BattleLastThumbImage, null);
            BattleReviewDock.Visibility = Visibility.Collapsed;
        }

        // 4. Battle Queue Checklist
        BattleAddCustomButton.IsEnabled = !live.Recording && !ar.Running;
        UpdateBattleQueue();

        // 5. Battle Footer Bar
        if (!string.IsNullOrEmpty(_vm.StatusBanner))
        {
            BattleStatusBannerRow.Visibility = Visibility.Visible;
            BattleStatusBannerText.Text = _vm.StatusBanner;
            BattleStatusBannerDot.Fill = ResBrush(_vm.StatusBannerIsError ? "ThemeCrimsonBrush" : "ThemeAccentTextBrush");
            BattleStatusBannerText.Foreground = ResBrush(_vm.StatusBannerIsError ? "ThemeCrimsonBrush" : "ThemeTextSecondaryBrush");
        }
        else
        {
            BattleStatusBannerRow.Visibility = Visibility.Collapsed;
        }
        BattleDatasetNameText.Text = _vm.BattleDatasetShortName;
        BattleDatasetFolderButton.ToolTip = $"切换 MCAP 输出目录：{state?.DatasetRoot ?? ""}";
        BattleDatasetFolderButton.IsEnabled = !live.Recording && !ar.Running;
    }

    private void ApplyPillToggle(Button btn, Border bd, TextBlock tb, bool selected, bool enabled)
    {
        btn.IsEnabled = enabled;
        bd.Background = selected ? ResBrush("ThemeAccentBrush") : Brushes.Transparent;
        tb.Foreground = selected ? Brushes.White : ResBrush("ThemeTextSecondaryBrush");
        tb.FontWeight = selected ? FontWeights.SemiBold : FontWeights.Medium;
    }

    private void UpdateBattleQueue()
    {
        var items = _vm.BattleState?.Items;
        BattleQueueContainer.Children.Clear();
        if (items is not { Count: > 0 })
        {
            BattleQueueEmptyPanel.Visibility = Visibility.Visible;
            BattleQueueScrollViewer.Visibility = Visibility.Collapsed;
            return;
        }

        BattleQueueEmptyPanel.Visibility = Visibility.Collapsed;
        BattleQueueScrollViewer.Visibility = Visibility.Visible;

        var activeId = _vm.ActiveBattleItem?.Id;
        var liveId = _vm.BattleLive.Recording ? _vm.BattleLive.ItemId : null;
        var busy = _vm.BattleLive.Recording || _vm.BattleAutoRun.Running;
        var uiFont = (FontFamily)Application.Current.FindResource("UiFont");
        var monoFont = (FontFamily)Application.Current.FindResource("MonoFont");

        for (var i = 0; i < items.Count; i++)
        {
            var item = items[i];
            var isActive = activeId == item.Id;
            var isRec = liveId == item.Id;
            var rowStatus = isRec ? "error" : (item.Result is { } r ? (r.IsHealthy ? "done" : "warning") : (isActive ? "active" : "pending"));

            var border = new Border
            {
                CornerRadius = new CornerRadius(6),
                Margin = new Thickness(6, 1, 6, 1),
                Padding = new Thickness(8, 5, 8, 5),
                Cursor = busy ? Cursors.Arrow : Cursors.Hand,
                Background = isRec
                    ? ResBrush("ThemeCrimsonSoftBrush")
                    : (isActive ? ResBrush("ThemeAccentSoftBrush") : Brushes.Transparent)
            };

            var grid = new Grid();
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(24) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var glyph = BuildStatusGlyph(rowStatus);
            Grid.SetColumn(glyph, 0);
            grid.Children.Add(glyph);

            var idxTb = new TextBlock
            {
                Text = $"{i + 1}.",
                FontFamily = monoFont,
                FontSize = 11,
                Foreground = ResBrush("ThemeTextMutedBrush"),
                HorizontalAlignment = HorizontalAlignment.Right,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(0, 0, 6, 0)
            };
            Grid.SetColumn(idxTb, 1);
            grid.Children.Add(idxTb);

            var titleStack = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
            titleStack.Children.Add(new TextBlock
            {
                Text = item.Title,
                FontFamily = uiFont,
                FontSize = 12,
                FontWeight = isActive ? FontWeights.SemiBold : FontWeights.Normal,
                Foreground = item.Recorded ? ResBrush("ThemeTextSecondaryBrush") : ResBrush("ThemeTextPrimaryBrush"),
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            titleStack.Children.Add(new TextBlock
            {
                Text = string.IsNullOrWhiteSpace(item.FormationDisplay) ? item.Boss : item.FormationDisplay,
                FontFamily = uiFont,
                FontSize = 10,
                Foreground = ResBrush("ThemeTextMutedBrush"),
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            Grid.SetColumn(titleStack, 2);
            grid.Children.Add(titleStack);

            Button? delBtn = null;
            if (item.Result is { } res)
            {
                var rightStack = new StackPanel
                {
                    Orientation = Orientation.Horizontal,
                    VerticalAlignment = VerticalAlignment.Center,
                    Margin = new Thickness(4, 0, 0, 0)
                };
                rightStack.Children.Add(new TextBlock
                {
                    Text = $"{res.ActualFps.ToString("0", CultureInfo.InvariantCulture)}f · {res.SizeMb.ToString("0", CultureInfo.InvariantCulture)}M",
                    FontFamily = monoFont,
                    FontSize = 10,
                    Foreground = ResBrush(res.IsHealthy ? "ThemeEmeraldBrush" : "ThemeAmberBrush"),
                    VerticalAlignment = VerticalAlignment.Center,
                    Margin = new Thickness(0, 0, 2, 0)
                });
                var capturedSampleId = item.SampleId;
                var capturedItemId = item.Id;
                delBtn = new Button
                {
                    Style = (Style)Application.Current.FindResource("ToolbarIconButton"),
                    Width = 20,
                    Height = 20,
                    IsEnabled = !busy,
                    Opacity = isActive ? 1.0 : 0.45,
                    ToolTip = "删除该局录像以便重录",
                    Content = new Path
                    {
                        Data = Geometry.Parse("M 3,3 L 9,9 M 9,3 L 3,9"),
                        Stroke = ResBrush("ThemeTextMutedBrush"),
                        StrokeThickness = 1.3,
                        StrokeStartLineCap = PenLineCap.Round,
                        Width = 8.5,
                        Height = 8.5,
                        Stretch = Stretch.Uniform
                    }
                };
                delBtn.Click += async (_, e) =>
                {
                    e.Handled = true;
                    await _vm.DeleteBattleRecordingAsync(capturedSampleId, capturedItemId);
                };
                rightStack.Children.Add(delBtn);
                Grid.SetColumn(rightStack, 3);
                grid.Children.Add(rightStack);
            }
            else
            {
                var durLabel = item.Duration > 0 ? $"{(int)Math.Round(item.Duration)}s" : "手";
                var pill = new Border
                {
                    Background = ResBrush("ThemeSurfaceControlBrush"),
                    CornerRadius = new CornerRadius(4),
                    Padding = new Thickness(5, 1.5, 5, 1.5),
                    Margin = new Thickness(4, 0, 0, 0),
                    VerticalAlignment = VerticalAlignment.Center,
                    Child = new TextBlock
                    {
                        Text = $"{(int)Math.Round(item.Fps)}f/{durLabel}",
                        FontFamily = monoFont,
                        FontSize = 9.5,
                        Foreground = ResBrush("ThemeTextMutedBrush")
                    }
                };
                Grid.SetColumn(pill, 3);
                grid.Children.Add(pill);
            }

            border.Child = grid;
            var selectId = item.Id;
            border.MouseEnter += (_, _) =>
            {
                if (!isActive && !isRec) border.Background = ResBrush("ThemeSurfaceHoverBrush");
                if (delBtn is not null) delBtn.Opacity = 1.0;
            };
            border.MouseLeave += (_, _) =>
            {
                if (!isActive && !isRec) border.Background = Brushes.Transparent;
                if (delBtn is not null && !isActive) delBtn.Opacity = 0.45;
            };
            border.MouseLeftButtonDown += async (_, _) =>
            {
                if (!busy) await _vm.SelectBattleItemAsync(selectId);
            };
            BattleQueueContainer.Children.Add(border);
        }
    }

    private void ApplyMiniMode(bool mini)
    {
        if (mini)
        {
            if (ActualHeight > 260) _savedExpandedHeight = ActualHeight;
            Height = 194;
        }
        else
        {
            var work = SystemParameters.WorkArea;
            var targetH = Math.Min(Math.Max(560, _savedExpandedHeight), work.Height - 24);
            Height = targetH;
            if (Top + Height > work.Bottom - 8)
            {
                Top = Math.Max(work.Top + 8, work.Bottom - Height - 8);
            }
        }
        RefreshAll();
    }

    private void TriggerCaptureFlash(CaptureViewModel.CaptureResult result)
    {
        CaptureFlashBorder.BeginAnimation(OpacityProperty, null);
        CaptureFlashBorder.Opacity = 0;
        if (!SystemParameters.ClientAreaAnimation) return;
        CaptureFlashBorder.BorderBrush = ResBrush(result switch
        {
            CaptureViewModel.CaptureResult.Warning => "ThemeAmberBrush",
            CaptureViewModel.CaptureResult.Failed => "ThemeCrimsonBrush",
            _ => "ThemeEmeraldBrush"
        });
        var anim = new DoubleAnimation(0.85, 0.0, TimeSpan.FromMilliseconds(150))
        {
            EasingFunction = new QuadraticEase { EasingMode = EasingMode.EaseOut }
        };
        CaptureFlashBorder.BeginAnimation(OpacityProperty, anim);
    }

    // MARK: - Device & Git Popup Builders

    private void RefreshDevicePopupContent()
    {
        if (!_vm.DeviceHealth.Connected && !string.IsNullOrWhiteSpace(_vm.SelectedSerial))
        {
            ReconnectDeviceButton.Visibility = Visibility.Visible;
            ReconnectDeviceText.Text = $"重连 {_vm.CurrentDeviceButtonLabel}";
        }
        else
        {
            ReconnectDeviceButton.Visibility = Visibility.Collapsed;
        }

        DeviceListStack.Children.Clear();
        NoDevicesHintText.Visibility = _vm.Devices.Count == 0 ? Visibility.Visible : Visibility.Collapsed;

        var uiFont = (FontFamily)Application.Current.FindResource("UiFont");
        var monoFont = (FontFamily)Application.Current.FindResource("MonoFont");

        foreach (var dev in _vm.Devices)
        {
            var selected = dev.Serial == _vm.SelectedSerial;
            var btn = new Button
            {
                Style = (Style)Application.Current.FindResource("PlainButton"),
                Margin = new Thickness(0, 0, 0, 4)
            };
            var card = new Border
            {
                Background = selected ? ResBrush("ThemeAccentSoftBrush") : ResBrush("ThemeSurfaceSolidBrush"),
                BorderBrush = ResBrush("ThemeHairlineBrush"),
                BorderThickness = new Thickness(1),
                CornerRadius = new CornerRadius(6),
                Padding = new Thickness(8, 6, 8, 6)
            };
            var g = new Grid();
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            var sp = new StackPanel();
            sp.Children.Add(new TextBlock
            {
                Text = dev.Label,
                FontFamily = uiFont,
                FontSize = 12,
                FontWeight = selected ? FontWeights.SemiBold : FontWeights.Normal,
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            sp.Children.Add(new TextBlock
            {
                Text = $"{dev.Transport.ToUpperInvariant()} · {dev.State}",
                FontFamily = monoFont,
                FontSize = 10,
                Foreground = ResBrush("ThemeTextMutedBrush")
            });
            Grid.SetColumn(sp, 0);
            g.Children.Add(sp);

            if (selected)
            {
                var chk = new TextBlock
                {
                    Text = "✓",
                    FontWeight = FontWeights.Bold,
                    Foreground = ResBrush("ThemeAccentTextBrush"),
                    VerticalAlignment = VerticalAlignment.Center,
                    Margin = new Thickness(6, 0, 0, 0)
                };
                Grid.SetColumn(chk, 1);
                g.Children.Add(chk);
            }

            card.Child = g;
            btn.ChildContentSafe(card);
            btn.Click += async (_, _) =>
            {
                await _vm.SelectDeviceAsync(dev.Serial);
                RefreshDevicePopupContent();
            };
            DeviceListStack.Children.Add(btn);
        }

        if (_vm.DeviceHealth.Connected)
        {
            DeviceHealthCard.Visibility = Visibility.Visible;
            HealthResolutionText.Text = string.IsNullOrEmpty(_vm.DeviceHealth.WmSizeRaw) ? "未知" : _vm.DeviceHealth.WmSizeRaw;
            HealthResolutionText.Foreground = _vm.DeviceHealth.ResolutionOk ? ResBrush("ThemeEmeraldBrush") : ResBrush("ThemeAmberBrush");
            HealthPointerOffText.Visibility = _vm.DeviceHealth.PointerLocationOff ? Visibility.Visible : Visibility.Collapsed;
            FixPointerButton.Visibility = _vm.DeviceHealth.PointerLocationOff ? Visibility.Collapsed : Visibility.Visible;
        }
        else
        {
            DeviceHealthCard.Visibility = Visibility.Collapsed;
        }

        ProbePortsButton.IsEnabled = !_vm.IsScanningDevices;
        ProbePortsText.Text = _vm.IsScanningDevices ? "扫描中…" : "扫描本机端口";

        if (!_vm.AdbAvailable)
        {
            AdbPathFooterText.Text = "未检测到 adb，可在设置中手动指定路径";
            AdbPathFooterText.Foreground = ResBrush("ThemeAmberBrush");
        }
        else if (!string.IsNullOrEmpty(_vm.ResolvedAdbPath))
        {
            AdbPathFooterText.Text = $"ADB · {_vm.ResolvedAdbPath}";
            AdbPathFooterText.Foreground = ResBrush("ThemeTextMutedBrush");
        }
        else
        {
            AdbPathFooterText.Text = "";
        }
    }

    private void RefreshGitPopupContent()
    {
        GitPopupStatusText.Text = _vm.GitDirtyCount > 0 ? $"{_vm.GitDirtyCount} 处未提交" : "工作区干净";
        GitPopupStatusText.Foreground = _vm.GitDirtyCount > 0 ? ResBrush("ThemeAmberBrush") : ResBrush("ThemeEmeraldBrush");

        GitDirtyFilesStack.Children.Clear();
        var monoFont = (FontFamily)Application.Current.FindResource("MonoFont");
        if (_vm.GitDirtyFiles.Count > 0)
        {
            GitDirtyFilesBox.Visibility = Visibility.Visible;
            foreach (var line in _vm.GitDirtyFiles.Take(8))
            {
                GitDirtyFilesStack.Children.Add(new TextBlock
                {
                    Text = line,
                    FontFamily = monoFont,
                    FontSize = 10,
                    Foreground = ResBrush("ThemeTextMutedBrush"),
                    TextTrimming = TextTrimming.CharacterEllipsis
                });
            }
        }
        else
        {
            GitDirtyFilesBox.Visibility = Visibility.Collapsed;
        }

        GitBranchListStack.Children.Clear();
        foreach (var br in _vm.GitBranches)
        {
            var isCurrent = br == _vm.GitBranch;
            var btn = new Button
            {
                Style = (Style)Application.Current.FindResource("PlainButton"),
                Margin = new Thickness(0, 0, 0, 3),
                IsEnabled = !isCurrent && _vm.GitDirtyCount == 0
            };
            var card = new Border
            {
                Background = isCurrent ? ResBrush("ThemeAccentSoftBrush") : ResBrush("ThemeSurfaceSolidBrush"),
                CornerRadius = new CornerRadius(5),
                Padding = new Thickness(8, 5, 8, 5)
            };
            var g = new Grid();
            g.Children.Add(new TextBlock
            {
                Text = br,
                FontFamily = monoFont,
                FontSize = 11,
                TextTrimming = TextTrimming.CharacterEllipsis
            });
            if (isCurrent)
            {
                g.Children.Add(new TextBlock
                {
                    Text = "✓",
                    HorizontalAlignment = HorizontalAlignment.Right,
                    FontWeight = FontWeights.Bold,
                    Foreground = ResBrush("ThemeAccentTextBrush")
                });
            }
            card.Child = g;
            btn.Content = card;
            btn.Click += async (_, _) =>
            {
                var err = await _vm.CheckoutGitBranchAsync(br);
                if (err is null)
                {
                    GitPopup.IsOpen = false;
                }
                else
                {
                    GitErrorText.Visibility = Visibility.Visible;
                    GitErrorText.Text = err;
                }
            };
            GitBranchListStack.Children.Add(btn);
        }

        CreateBranchButton.IsEnabled = _vm.GitDirtyCount == 0;
    }

    // MARK: - Event Handlers

    private void TitleBar_MouseLeftButtonDown(object sender, MouseButtonEventArgs e)
    {
        if (e.ButtonState == MouseButtonState.Pressed)
        {
            try { DragMove(); } catch { }
        }
    }

    private void Window_MouseEnter(object sender, MouseEventArgs e) => _vm.SetHudHovered(true);
    private void Window_MouseLeave(object sender, MouseEventArgs e) => _vm.SetHudHovered(false);

    private void Window_DragEnter(object sender, DragEventArgs e)
    {
        if (e.Data.GetDataPresent(DataFormats.FileDrop))
        {
            e.Effects = DragDropEffects.Copy;
            DropOverlay.Visibility = Visibility.Visible;
        }
        else
        {
            e.Effects = DragDropEffects.None;
        }
        e.Handled = true;
    }

    private void Window_DragOver(object sender, DragEventArgs e)
    {
        e.Effects = e.Data.GetDataPresent(DataFormats.FileDrop) ? DragDropEffects.Copy : DragDropEffects.None;
        e.Handled = true;
    }

    private void Window_DragLeave(object sender, DragEventArgs e) => DropOverlay.Visibility = Visibility.Collapsed;

    private async void Window_Drop(object sender, DragEventArgs e)
    {
        DropOverlay.Visibility = Visibility.Collapsed;
        if (e.Data.GetDataPresent(DataFormats.FileDrop) && e.Data.GetData(DataFormats.FileDrop) is string[] files)
        {
            await _vm.HandleDroppedPathsAsync(files);
        }
    }

    private void Window_Closing(object? sender, CancelEventArgs e)
    {
        // Hide to tray instead of quitting, matching macOS floating HUD lifecycle
        e.Cancel = true;
        Hide();
        _vm.CloseLoupe();
    }

    private void CloseHudButton_Click(object sender, RoutedEventArgs e)
    {
        Hide();
        _vm.CloseLoupe();
    }

    private void McpBadgeButton_Click(object sender, RoutedEventArgs e) => McpPopup.IsOpen = !McpPopup.IsOpen;

    private async void ClearPlanButton_Click(object sender, RoutedEventArgs e)
    {
        McpPopup.IsOpen = false;
        await _vm.ClearCurrentPlanAsync();
    }

    private void MiniModeButton_Click(object sender, RoutedEventArgs e) => _vm.ToggleMiniMode();

    private void AuditButton_Click(object sender, RoutedEventArgs e)
    {
        if (_auditWindow is not null && _auditWindow.IsLoaded)
        {
            _auditWindow.RefreshContent();
            _auditWindow.Activate();
            return;
        }
        _auditWindow = new AuditWindow(_vm) { Owner = this };
        WindowPositioner.PositionBesideHudOrClamped(_auditWindow, this);
        _auditWindow.Closed += (_, _) => _auditWindow = null;
        _auditWindow.Show();
    }

    private void SettingsButton_Click(object sender, RoutedEventArgs e)
    {
        if (_settingsWindow is not null && _settingsWindow.IsLoaded)
        {
            _settingsWindow.RefreshContent();
            _settingsWindow.Activate();
            return;
        }
        _settingsWindow = new SettingsWindow(_vm) { Owner = this };
        WindowPositioner.PositionBesideHudOrClamped(_settingsWindow, this);
        _settingsWindow.Closed += (_, _) => _settingsWindow = null;
        _settingsWindow.Show();
    }

    private void OpenVerifyWindow()
    {
        if (_verifyWindow is not null && _verifyWindow.IsLoaded)
        {
            _verifyWindow.RefreshContent();
            _verifyWindow.Activate();
            return;
        }
        _verifyWindow = new VerifyWindow(_vm) { Owner = this };
        WindowPositioner.PositionBesideHudOrClamped(_verifyWindow, this);
        _verifyWindow.Closed += (_, _) => _verifyWindow = null;
        _verifyWindow.Show();
    }

    private void DeviceSelectorButton_Click(object sender, RoutedEventArgs e)
    {
        RefreshDevicePopupContent();
        DevicePopup.IsOpen = !DevicePopup.IsOpen;
    }

    private void LocaleButton_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu { Style = (Style)Application.Current.FindResource("ModernContextMenu") };
        var itemStyle = (Style)Application.Current.FindResource("ModernMenuItem");
        foreach (var loc in _vm.Locales)
        {
            var label = loc;
            if (_vm.AuditSummary?.PerLocale.TryGetValue(loc, out var counts) == true && counts.Missing > 0)
            {
                label = $"{loc}  ·  缺 {counts.Missing}";
            }
            var mi = new MenuItem { Header = label, Style = itemStyle };
            var capturedLoc = loc;
            mi.Click += async (_, _) => await _vm.SwitchLocaleAsync(capturedLoc);
            menu.Items.Add(mi);
        }
        menu.PlacementTarget = LocaleButton;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    private void ModuleButton_Click(object sender, RoutedEventArgs e)
    {
        var menu = new ContextMenu { Style = (Style)Application.Current.FindResource("ModernContextMenu") };
        var itemStyle = (Style)Application.Current.FindResource("ModernMenuItem");
        foreach (var mod in _vm.Modules)
        {
            var pri = string.IsNullOrEmpty(mod.Priority) ? "" : $"[{mod.Priority}] ";
            var gap = string.IsNullOrEmpty(mod.GapSummary) ? "" : $"  ·  {mod.GapSummary}";
            var mi = new MenuItem { Header = $"{pri}{mod.Id}{gap}", Style = itemStyle };
            var capturedId = mod.Id;
            mi.Click += async (_, _) => await _vm.SwitchModuleAsync(capturedId);
            menu.Items.Add(mi);
        }
        menu.PlacementTarget = ModuleButton;
        menu.Placement = System.Windows.Controls.Primitives.PlacementMode.Bottom;
        menu.IsOpen = true;
    }

    private async void RefreshTasksButton_Click(object sender, RoutedEventArgs e)
    {
        if (_vm.WorkspaceMode == AppWorkspaceMode.Battle)
            await _vm.RefreshBattleStateAsync();
        else
            await _vm.ReloadTasksAsync();
    }

    private void ModeTemplateButton_Click(object sender, RoutedEventArgs e) =>
        _vm.SwitchWorkspaceMode(AppWorkspaceMode.Template);

    private void ModeBattleButton_Click(object sender, RoutedEventArgs e) =>
        _vm.SwitchWorkspaceMode(AppWorkspaceMode.Battle);

    private async void BattleRecordButton_Click(object sender, RoutedEventArgs e) =>
        await _vm.ToggleBattleRecordingAsync();

    private async void BattleMarkButton_Click(object sender, RoutedEventArgs e) =>
        await _vm.MarkBattleFrameAsync();

    private async void BattlePrevButton_Click(object sender, RoutedEventArgs e) =>
        await _vm.SelectAdjacentBattleItemAsync(-1);

    private async void BattleNextButton_Click(object sender, RoutedEventArgs e) =>
        await _vm.SelectAdjacentBattleItemAsync(1);

    private void BattleFps30Button_Click(object sender, RoutedEventArgs e) => _vm.BattleFpsOverride = 30.0;
    private void BattleFps10Button_Click(object sender, RoutedEventArgs e) => _vm.BattleFpsOverride = 10.0;
    private void BattleDur50Button_Click(object sender, RoutedEventArgs e) => _vm.BattleDurationOverride = 50.0;
    private void BattleDur60Button_Click(object sender, RoutedEventArgs e) => _vm.BattleDurationOverride = 60.0;
    private void BattleDur90Button_Click(object sender, RoutedEventArgs e) => _vm.BattleDurationOverride = 90.0;
    private void BattleDur0Button_Click(object sender, RoutedEventArgs e) => _vm.BattleDurationOverride = 0.0;

    private async void BattleSkillCastToggleButton_Click(object sender, RoutedEventArgs e) =>
        await _vm.ToggleBattleAutoSkillCastsAsync();

    private async void BattleAssembleButton_Click(object sender, RoutedEventArgs e) =>
        await _vm.AssembleActiveBattleTeamAsync();

    private async void BattleAutoRunButton_Click(object sender, RoutedEventArgs e) =>
        await _vm.StartBattleAutoRunAsync();

    private async void BattleStopAutoRunButton_Click(object sender, RoutedEventArgs e) =>
        await _vm.StopBattleAutoRunAsync();

    private async void BattleDeleteLastButton_Click(object sender, RoutedEventArgs e)
    {
        if (_vm.BattleState?.LastResult is { } last)
        {
            await _vm.DeleteBattleRecordingAsync(last.SampleId, last.ItemId);
        }
    }

    private void BattleAddCustomButton_Click(object sender, RoutedEventArgs e)
    {
        if (_addBattleWindow is not null && _addBattleWindow.IsLoaded)
        {
            _addBattleWindow.Activate();
            return;
        }
        _addBattleWindow = new AddBattleWindow(_vm) { Owner = this };
        WindowPositioner.PositionBesideHudOrClamped(_addBattleWindow, this);
        _addBattleWindow.Closed += (_, _) => _addBattleWindow = null;
        _addBattleWindow.Show();
    }

    private void BattleDatasetFolderButton_Click(object sender, RoutedEventArgs e) =>
        _vm.ChooseBattleDatasetFolder(this);

    private void BattleOpenDatasetButton_Click(object sender, RoutedEventArgs e) =>
        _vm.RevealBattleDatasetInExplorer();
    private async void CaptureButton_Click(object sender, RoutedEventArgs e) => await _vm.CaptureCurrentAsync();
    private async void RetakeButton_Click(object sender, RoutedEventArgs e) => await _vm.RetakeLastAsync();
    private void PreviousButton_Click(object sender, RoutedEventArgs e) => _vm.MovePrevious();
    private void SkipButton_Click(object sender, RoutedEventArgs e) => _vm.SkipCurrent();
    private void OpenLastLoupe_Click(object sender, RoutedEventArgs e) => _vm.OpenLoupe(_vm.Navigator.LastCapturedTask?.Key);

    private void GapsOnlyCheckBox_Changed(object sender, RoutedEventArgs e)
    {
        _vm.GapsOnly = GapsOnlyCheckBox.IsChecked == true;
    }

    private void GitBranchButton_Click(object sender, RoutedEventArgs e)
    {
        GitErrorText.Visibility = Visibility.Collapsed;
        RefreshGitPopupContent();
        GitPopup.IsOpen = !GitPopup.IsOpen;
        if (GitPopup.IsOpen) _ = _vm.SyncHudStateAsync(applyRemoteControl: false);
    }

    private void CopyPromptButton_Click(object sender, RoutedEventArgs e) => _vm.CopyAgentWorkflowPrompt();
    private void OpenSessionFolderButton_Click(object sender, RoutedEventArgs e) => _vm.RevealSessionInExplorer();
    private async void VerifyButton_Click(object sender, RoutedEventArgs e) => await _vm.RunVerifyAsync();

    private async void RetryBackendButton_Click(object sender, RoutedEventArgs e) => await _vm.StartAsync();
    private void CopySetupCmdButton_Click(object sender, RoutedEventArgs e) => _vm.CopyPythonSetupCommand();
    private void ChoosePythonErrorButton_Click(object sender, RoutedEventArgs e) => _vm.ChoosePythonWithDialog(this);
    private void ChooseRepoButton_Click(object sender, RoutedEventArgs e) => _vm.ChooseRepoWithDialog(this);

    private async void RecentRepoItem_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { Tag: string path })
        {
            await _vm.SwitchRepoAsync(path);
        }
    }

    // Device & Git Popup Actions
    private void PopupTextBox_PreviewMouseDown(object sender, MouseButtonEventArgs e)
    {
        if (sender is UIElement el)
        {
            NonActivatingWindow.FocusTextInput(el);
        }
    }

    private async void DeviceRefreshButton_Click(object sender, RoutedEventArgs e)
    {
        await _vm.RefreshDevicesAsync(probeLocal: false);
        RefreshDevicePopupContent();
    }

    private async void ReconnectDeviceButton_Click(object sender, RoutedEventArgs e)
    {
        await _vm.ReconnectSelectedDeviceAsync();
        RefreshDevicePopupContent();
    }

    private async void FixPointerButton_Click(object sender, RoutedEventArgs e)
    {
        await _vm.FixPointerLocationAsync();
        RefreshDevicePopupContent();
    }

    private async void ConnectManualDeviceButton_Click(object sender, RoutedEventArgs e) => await DoConnectManualAsync();

    private async void ManualAddressBox_KeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter)
        {
            e.Handled = true;
            await DoConnectManualAsync();
        }
    }

    private async Task DoConnectManualAsync()
    {
        var addr = ManualAddressBox.Text.Trim();
        if (string.IsNullOrEmpty(addr)) return;
        var msg = await _vm.ConnectCustomDeviceAsync(addr);
        ConnectFeedbackText.Text = msg;
        ConnectFeedbackText.Visibility = Visibility.Visible;
        RefreshDevicePopupContent();
    }

    private async void ProbePortsButton_Click(object sender, RoutedEventArgs e)
    {
        await _vm.RefreshDevicesAsync(probeLocal: true);
        RefreshDevicePopupContent();
    }

    private async void CreateBranchButton_Click(object sender, RoutedEventArgs e)
    {
        var name = NewBranchNameBox.Text.Trim();
        if (string.IsNullOrEmpty(name)) return;
        var err = await _vm.CheckoutGitBranchAsync(name, createFrom: "origin/master");
        if (err is null)
        {
            NewBranchNameBox.Text = "";
            GitPopup.IsOpen = false;
        }
        else
        {
            GitErrorText.Visibility = Visibility.Visible;
            GitErrorText.Text = err;
        }
    }
}

internal static class ButtonContentExt
{
    public static void ChildContentSafe(this Button btn, object content) => btn.Content = content;
}
