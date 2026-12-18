using System.Windows;
using System.Windows.Media;
using BAASCapture.Core;

namespace BAASCapture.Theme;

/// <summary>
/// Restrained Precision Darkroom developer-tool palette (adaptive Win11 Light/Dark + Mica/Acrylic/Solid, >= 4.5:1 contrast).
/// Updates DynamicResource brushes live across all windows with zero flicker.
/// </summary>
public static class StudioTheme
{
    public static void Apply(ResourceDictionary resources, bool isDark, SurfaceMaterial material)
    {
        var canvas = isDark ? Rgb(21, 23, 28) : Rgb(245, 246, 248);
        var chromeSolid = isDark ? Rgb(27, 30, 36) : Rgb(251, 252, 253);
        var surfaceSolid = isDark ? Rgb(30, 33, 40) : Rgb(255, 255, 255);

        // Backdrop-aware root & card brushes so genuine Win11 Mica/Acrylic glows through cleanly
        Color rootBg = material switch
        {
            SurfaceMaterial.Mica => isDark ? Argb(18, 16, 18, 24) : Argb(14, 255, 255, 255),
            SurfaceMaterial.Acrylic => isDark ? Argb(52, 16, 18, 24) : Argb(44, 255, 255, 255),
            _ => canvas
        };

        Color chromeBg = material switch
        {
            SurfaceMaterial.Solid => chromeSolid,
            SurfaceMaterial.Mica => isDark ? Argb(34, 20, 22, 28) : Argb(95, 255, 255, 255),
            SurfaceMaterial.Acrylic => isDark ? Argb(48, 20, 22, 28) : Argb(115, 255, 255, 255),
            _ => chromeSolid
        };

        Color surfaceBg = material switch
        {
            SurfaceMaterial.Solid => surfaceSolid,
            SurfaceMaterial.Mica => isDark ? Argb(135, 34, 38, 46) : Argb(196, 255, 255, 255),
            SurfaceMaterial.Acrylic => isDark ? Argb(145, 34, 38, 46) : Argb(185, 255, 255, 255),
            _ => surfaceSolid
        };

        var surfaceHover = isDark ? Argb(18, 255, 255, 255) : Argb(12, 0, 0, 0);
        var surfaceControl = isDark ? Argb(22, 255, 255, 255) : Argb(15, 0, 0, 0);
        var previewWell = isDark ? Argb(16, 255, 255, 255) : Argb(13, 0, 0, 0);
        var hairline = isDark ? Argb(24, 255, 255, 255) : Argb(22, 0, 0, 0);
        var hairlineStrong = isDark ? Argb(42, 255, 255, 255) : Argb(38, 0, 0, 0);

        var accent = isDark ? Rgb(23, 139, 250) : Rgb(11, 113, 223);
        var accentText = isDark ? Rgb(79, 192, 253) : Rgb(8, 102, 206);
        var accentSoft = isDark ? Argb(42, 23, 139, 250) : Argb(28, 11, 113, 223);
        var accentHover = isDark ? Rgb(41, 152, 255) : Rgb(17, 126, 240);

        var emerald = isDark ? Rgb(47, 206, 113) : Rgb(19, 136, 64);
        var emeraldSoft = isDark ? Argb(36, 47, 206, 113) : Argb(28, 19, 136, 64);
        var amber = isDark ? Rgb(247, 167, 37) : Rgb(185, 103, 4);
        var amberSoft = isDark ? Argb(36, 247, 167, 37) : Argb(28, 185, 103, 4);
        var crimson = isDark ? Rgb(244, 88, 88) : Rgb(195, 37, 44);
        var crimsonSoft = isDark ? Argb(36, 244, 88, 88) : Argb(28, 195, 37, 44);

        var textPrimary = isDark ? Rgb(241, 243, 247) : Rgb(25, 28, 35);
        var textSecondary = isDark ? Rgb(168, 178, 194) : Rgb(79, 89, 105);
        var textMuted = isDark ? Rgb(122, 132, 151) : Rgb(117, 128, 143);

        var reviewDockBg = material == SurfaceMaterial.Solid
            ? (isDark ? Argb(185, 27, 30, 36) : Argb(185, 251, 252, 253))
            : (isDark ? Argb(28, 16, 18, 24) : Argb(64, 255, 255, 255));

        var popupBg = isDark ? Rgb(30, 33, 41) : Rgb(250, 251, 253);

        SetBrush(resources, "ThemeCanvasBrush", canvas);
        SetBrush(resources, "ThemeBackdropRootBrush", rootBg);
        SetBrush(resources, "ThemeChromeBrush", chromeBg);
        SetBrush(resources, "ThemeReviewDockBrush", reviewDockBg);
        SetBrush(resources, "ThemeSurfaceBrush", surfaceBg);
        SetBrush(resources, "ThemeSurfaceSolidBrush", surfaceSolid);
        SetBrush(resources, "ThemePopupBgBrush", popupBg);
        SetBrush(resources, "ThemeSurfaceHoverBrush", surfaceHover);
        SetBrush(resources, "ThemeSurfaceControlBrush", surfaceControl);
        SetBrush(resources, "ThemePreviewWellBrush", previewWell);
        SetBrush(resources, "ThemeHairlineBrush", hairline);
        SetBrush(resources, "ThemeHairlineStrongBrush", hairlineStrong);
        SetBrush(resources, "ThemeAccentBrush", accent);
        SetBrush(resources, "ThemeAccentHoverBrush", accentHover);
        SetBrush(resources, "ThemeAccentTextBrush", accentText);
        SetBrush(resources, "ThemeAccentSoftBrush", accentSoft);
        SetBrush(resources, "ThemeEmeraldBrush", emerald);
        SetBrush(resources, "ThemeEmeraldSoftBrush", emeraldSoft);
        SetBrush(resources, "ThemeAmberBrush", amber);
        SetBrush(resources, "ThemeAmberSoftBrush", amberSoft);
        SetBrush(resources, "ThemeCrimsonBrush", crimson);
        SetBrush(resources, "ThemeCrimsonSoftBrush", crimsonSoft);
        SetBrush(resources, "ThemeTextPrimaryBrush", textPrimary);
        SetBrush(resources, "ThemeTextSecondaryBrush", textSecondary);
        SetBrush(resources, "ThemeTextMutedBrush", textMuted);
    }

    private static void SetBrush(ResourceDictionary resources, string key, Color color)
    {
        var brush = new SolidColorBrush(color);
        brush.Freeze();
        resources[key] = brush;
    }

    private static Color Rgb(byte r, byte g, byte b) => Color.FromRgb(r, g, b);
    private static Color Argb(byte a, byte r, byte g, byte b) => Color.FromArgb(a, r, g, b);
}
