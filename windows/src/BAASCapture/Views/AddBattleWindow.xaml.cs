using System.Windows;
using System.Windows.Input;
using BAASCapture.Core;
using BAASCapture.ViewModels;

namespace BAASCapture.Views;

public partial class AddBattleWindow : Window
{
    private readonly CaptureViewModel _vm;

    public AddBattleWindow(CaptureViewModel vm)
    {
        InitializeComponent();
        _vm = vm;
        NoteBox.Text = $"进纯战斗画面开 AUTO 后按 {_vm.Shortcuts.SpecFor(HotKeyAction.Capture).DisplayString} 开录";
        SourceInitialized += (_, _) => ((App)Application.Current).ApplyBackdropToWindow(this);
        Loaded += (_, _) => TitleBox.Focus();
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
        if (e.Key == Key.Escape)
        {
            e.Handled = true;
            Close();
        }
    }

    private void CancelButton_Click(object sender, RoutedEventArgs e) => Close();

    private async void SubmitButton_Click(object sender, RoutedEventArgs e)
    {
        SubmitButton.IsEnabled = false;
        try
        {
            var boss = BossBox.Text.Trim();
            if (string.IsNullOrEmpty(boss)) boss = "Battle_Mock";
            var title = TitleBox.Text.Trim();
            if (string.IsNullOrEmpty(title)) title = boss;
            var fps = Fps10Radio.IsChecked == true ? 10.0 : 30.0;
            var duration = Dur90Radio.IsChecked == true ? 90.0 : (Dur60Radio.IsChecked == true ? 60.0 : (Dur0Radio.IsChecked == true ? 0.0 : 50.0));

            await _vm.AddCustomBattleItemAsync(
                title: title,
                boss: boss,
                formationDisplay: FormationDisplayBox.Text.Trim(),
                formationEn: FormationEnBox.Text.Trim(),
                borrow: BorrowBox.Text.Trim(),
                fps: fps,
                duration: duration,
                note: NoteBox.Text.Trim()
            );
            Close();
        }
        finally
        {
            SubmitButton.IsEnabled = true;
        }
    }
}
