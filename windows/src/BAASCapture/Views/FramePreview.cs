using System.IO;
using System.Windows.Controls;
using System.Windows.Media.Imaging;

namespace BAASCapture.Views;

/// <summary>Each image control owns just its visible frame. A late decode cannot replace a newer request.</summary>
internal static class FramePreview
{
    private sealed record Request(string Path, string Version);

    public static async void Display(Image target, string? path, string version = "")
    {
        if (string.IsNullOrEmpty(path))
        {
            target.Tag = null;
            target.Source = null;
            return;
        }

        var request = new Request(path, version);
        if (target.Tag is Request previous && request == previous) return;
        target.Tag = request;
        target.Source = null;
        var bitmap = await Task.Run(() => Decode(path));
        if (!ReferenceEquals(target.Tag, request)) return;
        target.Source = bitmap;
        if (bitmap is null) target.Tag = null;
    }

    private static BitmapSource? Decode(string path)
    {
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
            var frame = BitmapDecoder.Create(stream, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad).Frames[0];
            frame.Freeze();
            return frame;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or NotSupportedException
                                  or FormatException or ArgumentException or System.Runtime.InteropServices.COMException)
        {
            return null;
        }
    }
}
