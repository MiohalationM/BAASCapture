using System.IO;
using System.Media;

namespace BAASCapture.Interop;

/// <summary>
/// Synthesizes ultra-crisp, zero-dependency in-memory WAV feedback sounds (camera shutter, step tick, warning).
/// </summary>
public static class SoundFeedback
{
    private static readonly Lazy<byte[]> ShutterWav = new(BuildShutterWav);
    private static readonly Lazy<byte[]> StepWav = new(BuildStepWav);
    private static readonly Lazy<byte[]> WarningWav = new(BuildWarningWav);

    public static void PlayShutter() => PlayAsync(ShutterWav.Value);
    public static void PlayStep() => PlayAsync(StepWav.Value);
    public static void PlayWarning() => PlayAsync(WarningWav.Value);

    private static void PlayAsync(byte[] wavBytes)
    {
        _ = Task.Run(() =>
        {
            try
            {
                using var ms = new MemoryStream(wavBytes, writable: false);
                using var player = new SoundPlayer(ms);
                player.PlaySync();
            }
            catch
            {
                // Non-critical audio failure
            }
        });
    }

    private static byte[] BuildShutterWav()
    {
        // Crisp 56ms dual-transient mechanical camera click
        const int sr = 22050;
        var len = (int)(sr * 0.056);
        var samples = new short[len];
        var rng = new Random(42);
        for (var i = 0; i < len; i++)
        {
            var t = (double)i / sr;
            double v = 0;
            // First curtain transient (0..18ms)
            if (t < 0.018)
            {
                var env = Math.Exp(-t * 280.0);
                var tone = Math.Sin(2 * Math.PI * 1950 * t) * 0.55 + (rng.NextDouble() * 2 - 1) * 0.45;
                v += tone * env * 0.48;
            }
            // Second curtain snap (22..50ms)
            if (t >= 0.022)
            {
                var dt = t - 0.022;
                var env = Math.Exp(-dt * 230.0);
                var tone = Math.Sin(2 * Math.PI * 1420 * dt) * 0.6 + (rng.NextDouble() * 2 - 1) * 0.35;
                v += tone * env * 0.36;
            }
            samples[i] = (short)Math.Clamp(v * 32767.0, short.MinValue, short.MaxValue);
        }
        return EncodePcm16Wav(samples, sr);
    }

    private static byte[] BuildStepWav()
    {
        // Quiet 20ms soft UI tick
        const int sr = 22050;
        var len = (int)(sr * 0.020);
        var samples = new short[len];
        for (var i = 0; i < len; i++)
        {
            var t = (double)i / sr;
            var env = Math.Exp(-t * 260.0);
            var v = Math.Sin(2 * Math.PI * 1180 * t) * env * 0.25;
            samples[i] = (short)Math.Clamp(v * 32767.0, short.MinValue, short.MaxValue);
        }
        return EncodePcm16Wav(samples, sr);
    }

    private static byte[] BuildWarningWav()
    {
        // Subtle 120ms low two-tone alert
        const int sr = 22050;
        var len = (int)(sr * 0.120);
        var samples = new short[len];
        for (var i = 0; i < len; i++)
        {
            var t = (double)i / sr;
            var freq = t < 0.055 ? 440.0 : 349.23;
            var localT = t < 0.055 ? t : t - 0.055;
            var env = Math.Exp(-localT * 38.0);
            var v = Math.Sin(2 * Math.PI * freq * localT) * env * 0.30;
            samples[i] = (short)Math.Clamp(v * 32767.0, short.MinValue, short.MaxValue);
        }
        return EncodePcm16Wav(samples, sr);
    }

    private static byte[] EncodePcm16Wav(short[] samples, int sampleRate)
    {
        using var ms = new MemoryStream(44 + samples.Length * 2);
        using var bw = new BinaryWriter(ms);
        var dataBytes = samples.Length * 2;
        bw.Write("RIFF"u8);
        bw.Write(36 + dataBytes);
        bw.Write("WAVE"u8);
        bw.Write("fmt "u8);
        bw.Write(16);
        bw.Write((short)1); // PCM
        bw.Write((short)1); // Mono
        bw.Write(sampleRate);
        bw.Write(sampleRate * 2);
        bw.Write((short)2);
        bw.Write((short)16);
        bw.Write("data"u8);
        bw.Write(dataBytes);
        foreach (var s in samples)
        {
            bw.Write(s);
        }
        return ms.ToArray();
    }
}
