using System.Windows;

namespace BAASCapture.Interop;

public static class WindowPositioner
{
    /// <summary>
    /// Positions a dialog cleanly beside the right-docked HUD (or centered in WorkArea),
    /// clamped inside the visible work area with safe margins so it never clips off-screen.
    /// </summary>
    public static void PositionBesideHudOrClamped(Window dialog, Window? owner)
    {
        var work = SystemParameters.WorkArea;
        if (dialog.Height > work.Height - 32)
        {
            dialog.Height = Math.Max(360, work.Height - 32);
        }
        if (dialog.Width > work.Width - 32)
        {
            dialog.Width = Math.Max(360, work.Width - 32);
        }

        double targetLeft;
        double targetTop;
        if (owner is not null && owner.IsVisible)
        {
            // Prefer opening cleanly to the left of the right-docked HUD
            targetLeft = owner.Left - dialog.Width - 14;
            if (targetLeft < work.Left + 16)
            {
                targetLeft = owner.Left + (owner.Width - dialog.Width) / 2.0;
            }
            targetTop = owner.Top + Math.Max(0, (owner.Height - dialog.Height) / 2.0);
        }
        else
        {
            targetLeft = work.Left + (work.Width - dialog.Width) / 2.0;
            targetTop = work.Top + (work.Height - dialog.Height) / 2.0;
        }

        dialog.WindowStartupLocation = WindowStartupLocation.Manual;
        dialog.Left = Math.Clamp(targetLeft, work.Left + 16, Math.Max(work.Left + 16, work.Right - dialog.Width - 16));
        dialog.Top = Math.Clamp(targetTop, work.Top + 16, Math.Max(work.Top + 16, work.Bottom - dialog.Height - 16));
    }
}
