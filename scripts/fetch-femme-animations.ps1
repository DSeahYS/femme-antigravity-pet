param(
    [string]$OutDir = '',
    [string]$IdleSpritePath = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($OutDir)) {
    $OutDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\animations'
}
if ([string]::IsNullOrWhiteSpace($IdleSpritePath)) {
    $IdleSpritePath = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\femme-sprite.png'
}

Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.IO.Compression.FileSystem

$ffmpegCmd = Get-Command 'ffmpeg.exe' -ErrorAction SilentlyContinue
if (-not $ffmpegCmd) {
    throw 'ffmpeg.exe was not found on PATH. Install FFmpeg and ensure ffmpeg.exe is available on PATH.'
}

if (-not ('FemmeImageProcessor' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Drawing' -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class FemmeImageProcessor
{
    public struct NormRect
    {
        public double X0, Y0, X1, Y1;
        public NormRect(double x0, double y0, double x1, double y1)
        {
            X0 = x0; Y0 = y0; X1 = x1; Y1 = y1;
        }
    }

    public struct NormPoint
    {
        public double X, Y;
        public NormPoint(double x, double y)
        {
            X = x; Y = y;
        }
    }

    public static void ProcessCutout(
        Bitmap sourceBmp,
        string outPath,
        int maxHeight,
        bool hasCrop,
        NormRect cropRect,
        NormRect[] maskRects,
        int maskR, int maskG, int maskB,
        bool runBfs,
        int bgR, int bgG, int bgB,
        int tolerance,
        int maxChroma,
        int featherRange,
        string borderMode,
        NormPoint[] extraSeeds,
        NormRect[] skipBorderBoxes)
    {
        int srcW = sourceBmp.Width;
        int srcH = sourceBmp.Height;
        int rx = 0, ry = 0, rw = srcW, rh = srcH;
        if (hasCrop)
        {
            rx = Math.Max(0, (int)Math.Floor(cropRect.X0 * srcW));
            ry = Math.Max(0, (int)Math.Floor(cropRect.Y0 * srcH));
            int rx2 = Math.Min(srcW, (int)Math.Ceiling(cropRect.X1 * srcW));
            int ry2 = Math.Min(srcH, (int)Math.Ceiling(cropRect.Y1 * srcH));
            rw = Math.Max(1, rx2 - rx);
            rh = Math.Max(1, ry2 - ry);
        }

        PixelFormat pf = PixelFormat.Format32bppArgb;
        Rectangle cropArea = new Rectangle(rx, ry, rw, rh);
        using (Bitmap workBmp = sourceBmp.Clone(cropArea, pf))
        {
            Rectangle workRect = new Rectangle(0, 0, rw, rh);
            byte[] bytes;
            int stride;
            BitmapData bd = workBmp.LockBits(workRect, ImageLockMode.ReadWrite, pf);
            try
            {
                stride = bd.Stride;
                bytes = new byte[stride * rh];
                Marshal.Copy(bd.Scan0, bytes, 0, bytes.Length);
            }
            finally
            {
                workBmp.UnlockBits(bd);
            }

            if (maskRects != null)
            {
                for (int i = 0; i < maskRects.Length; i++)
                {
                    NormRect r = maskRects[i];
                    int x0 = Math.Max(0, (int)Math.Floor(r.X0 * rw));
                    int y0 = Math.Max(0, (int)Math.Floor(r.Y0 * rh));
                    int x1 = Math.Min(rw - 1, (int)Math.Ceiling(r.X1 * rw));
                    int y1 = Math.Min(rh - 1, (int)Math.Ceiling(r.Y1 * rh));
                    for (int y = y0; y <= y1; y++)
                    {
                        int rowBase = y * stride;
                        for (int x = x0; x <= x1; x++)
                        {
                            int off = rowBase + (x * 4);
                            bytes[off]     = (byte)maskB;
                            bytes[off + 1] = (byte)maskG;
                            bytes[off + 2] = (byte)maskR;
                            bytes[off + 3] = 255;
                        }
                    }
                }
            }

            if (runBfs)
            {
                RunEdgeBfsAndFeather(bytes, rw, rh, stride, bgR, bgG, bgB, tolerance, maxChroma, featherRange, borderMode, extraSeeds, skipBorderBoxes);
            }

            int minX = rw, minY = rh, maxX = -1, maxY = -1;
            for (int y = 0; y < rh; y++)
            {
                int rowBase = y * stride;
                for (int x = 0; x < rw; x++)
                {
                    if (bytes[rowBase + (x * 4) + 3] > 4)
                    {
                        if (x < minX) minX = x;
                        if (x > maxX) maxX = x;
                        if (y < minY) minY = y;
                        if (y > maxY) maxY = y;
                    }
                }
            }

            if (maxX < minX || maxY < minY)
            {
                throw new InvalidOperationException("No visible pixels remained when processing " + outPath);
            }

            int trimW = maxX - minX + 1;
            int trimH = maxY - minY + 1;

            using (Bitmap trimmedBmp = new Bitmap(trimW, trimH, pf))
            {
                Rectangle trimRect = new Rectangle(0, 0, trimW, trimH);
                BitmapData tbd = trimmedBmp.LockBits(trimRect, ImageLockMode.WriteOnly, pf);
                try
                {
                    int tStride = tbd.Stride;
                    byte[] tBytes = new byte[tStride * trimH];
                    int copyLen = trimW * 4;
                    for (int row = 0; row < trimH; row++)
                    {
                        int sOff = ((minY + row) * stride) + (minX * 4);
                        int dOff = row * tStride;
                        Buffer.BlockCopy(bytes, sOff, tBytes, dOff, copyLen);
                    }
                    Marshal.Copy(tBytes, 0, tbd.Scan0, tBytes.Length);
                }
                finally
                {
                    trimmedBmp.UnlockBits(tbd);
                }

                int targetH = trimH > maxHeight ? maxHeight : trimH;
                int targetW = Math.Max(1, (int)Math.Round(trimW * (targetH / (double)trimH)));

                using (Bitmap scaledBmp = new Bitmap(targetW, targetH, pf))
                using (Graphics g = Graphics.FromImage(scaledBmp))
                using (ImageAttributes ia = new ImageAttributes())
                {
                    ia.SetWrapMode(WrapMode.TileFlipXY);
                    g.Clear(Color.Transparent);
                    g.CompositingMode = CompositingMode.SourceCopy;
                    g.CompositingQuality = CompositingQuality.HighQuality;
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = SmoothingMode.HighQuality;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    Rectangle destRect = new Rectangle(0, 0, targetW, targetH);
                    g.DrawImage(trimmedBmp, destRect, 0, 0, trimW, trimH, GraphicsUnit.Pixel, ia);
                    scaledBmp.Save(outPath, ImageFormat.Png);
                }
            }
        }
    }

    private static bool IsBgMatch(byte[] bytes, int off, int bgR, int bgG, int bgB, int tolerance, int maxChroma)
    {
        int a = bytes[off + 3];
        if (a == 0) return true;
        int b = bytes[off];
        int g = bytes[off + 1];
        int r = bytes[off + 2];
        int dist = Math.Abs(r - bgR) + Math.Abs(g - bgG) + Math.Abs(b - bgB);
        if (dist > tolerance) return false;
        int maxC = Math.Max(r, Math.Max(g, b));
        int minC = Math.Min(r, Math.Min(g, b));
        return (maxC - minC) <= maxChroma;
    }

    private static bool IsSkippedBorder(int x, int y, int w, int h, NormRect[] skipBoxes)
    {
        if (skipBoxes == null || skipBoxes.Length == 0) return false;
        double nx = x / (double)w;
        double ny = y / (double)h;
        for (int i = 0; i < skipBoxes.Length; i++)
        {
            NormRect sb = skipBoxes[i];
            if (nx >= sb.X0 && nx <= sb.X1 && ny >= sb.Y0 && ny <= sb.Y1) return true;
        }
        return false;
    }

    private static void TrySeed(int sx, int sy, int w, int h, int stride, byte[] bytes, bool[] visited, int[] queue, ref int tail,
        int bgR, int bgG, int bgB, int tolerance, int maxChroma, NormRect[] skipBoxes)
    {
        if (sx < 0 || sx >= w || sy < 0 || sy >= h) return;
        if (IsSkippedBorder(sx, sy, w, h, skipBoxes)) return;
        int idx = (sy * w) + sx;
        if (visited[idx]) return;
        int off = (sy * stride) + (sx * 4);
        if (IsBgMatch(bytes, off, bgR, bgG, bgB, tolerance, maxChroma))
        {
            visited[idx] = true;
            queue[tail++] = idx;
        }
    }

    private static void RunEdgeBfsAndFeather(
        byte[] bytes, int w, int h, int stride,
        int bgR, int bgG, int bgB, int tolerance, int maxChroma, int featherRange,
        string borderMode, NormPoint[] extraSeeds, NormRect[] skipBorderBoxes)
    {
        int total = w * h;
        bool[] visited = new bool[total];
        int[] queue = new int[total];
        int tail = 0;

        if (borderMode == "All" || borderMode == "TopSides")
        {
            for (int x = 0; x < w; x++)
            {
                TrySeed(x, 0, w, h, stride, bytes, visited, queue, ref tail, bgR, bgG, bgB, tolerance, maxChroma, skipBorderBoxes);
                if (borderMode == "All")
                {
                    TrySeed(x, h - 1, w, h, stride, bytes, visited, queue, ref tail, bgR, bgG, bgB, tolerance, maxChroma, skipBorderBoxes);
                }
            }
            for (int y = 1; y < h - 1; y++)
            {
                TrySeed(0, y, w, h, stride, bytes, visited, queue, ref tail, bgR, bgG, bgB, tolerance, maxChroma, skipBorderBoxes);
                TrySeed(w - 1, y, w, h, stride, bytes, visited, queue, ref tail, bgR, bgG, bgB, tolerance, maxChroma, skipBorderBoxes);
            }
        }
        else if (borderMode == "Custom")
        {
            for (int x = 0; x < w; x++)
            {
                TrySeed(x, 0, w, h, stride, bytes, visited, queue, ref tail, bgR, bgG, bgB, tolerance, maxChroma, skipBorderBoxes);
            }
            for (int y = 1; y < h; y++)
            {
                TrySeed(0, y, w, h, stride, bytes, visited, queue, ref tail, bgR, bgG, bgB, tolerance, maxChroma, skipBorderBoxes);
                TrySeed(w - 1, y, w, h, stride, bytes, visited, queue, ref tail, bgR, bgG, bgB, tolerance, maxChroma, skipBorderBoxes);
            }
        }

        if (extraSeeds != null)
        {
            for (int i = 0; i < extraSeeds.Length; i++)
            {
                int sx = Math.Max(0, Math.Min(w - 1, (int)Math.Round(extraSeeds[i].X * w)));
                int sy = Math.Max(0, Math.Min(h - 1, (int)Math.Round(extraSeeds[i].Y * h)));
                TrySeed(sx, sy, w, h, stride, bytes, visited, queue, ref tail, bgR, bgG, bgB, tolerance, maxChroma, null);
            }
        }

        int head = 0;
        while (head < tail)
        {
            int cur = queue[head++];
            int cx = cur % w;
            int cy = cur / w;
            int cOff = (cy * stride) + (cx * 4);
            bytes[cOff] = 0;
            bytes[cOff + 1] = 0;
            bytes[cOff + 2] = 0;
            bytes[cOff + 3] = 0;

            if (cx > 0)
            {
                int nIdx = cur - 1;
                if (!visited[nIdx] && IsBgMatch(bytes, cOff - 4, bgR, bgG, bgB, tolerance, maxChroma))
                {
                    visited[nIdx] = true;
                    queue[tail++] = nIdx;
                }
            }
            if (cx < w - 1)
            {
                int nIdx = cur + 1;
                if (!visited[nIdx] && IsBgMatch(bytes, cOff + 4, bgR, bgG, bgB, tolerance, maxChroma))
                {
                    visited[nIdx] = true;
                    queue[tail++] = nIdx;
                }
            }
            if (cy > 0)
            {
                int nIdx = cur - w;
                if (!visited[nIdx] && IsBgMatch(bytes, cOff - stride, bgR, bgG, bgB, tolerance, maxChroma))
                {
                    visited[nIdx] = true;
                    queue[tail++] = nIdx;
                }
            }
            if (cy < h - 1)
            {
                int nIdx = cur + w;
                if (!visited[nIdx] && IsBgMatch(bytes, cOff + stride, bgR, bgG, bgB, tolerance, maxChroma))
                {
                    visited[nIdx] = true;
                    queue[tail++] = nIdx;
                }
            }
        }

        if (featherRange > 0)
        {
            int maxDist = tolerance + featherRange;
            for (int y = 0; y < h; y++)
            {
                int rowBase = y * stride;
                int idxBase = y * w;
                for (int x = 0; x < w; x++)
                {
                    int idx = idxBase + x;
                    if (visited[idx]) continue;
                    int off = rowBase + (x * 4);
                    int a = bytes[off + 3];
                    if (a == 0) continue;

                    bool hasClearedNeighbor =
                        (x > 0 && visited[idx - 1]) ||
                        (x < w - 1 && visited[idx + 1]) ||
                        (y > 0 && visited[idx - w]) ||
                        (y < h - 1 && visited[idx + w]);
                    if (!hasClearedNeighbor) continue;

                    int b = bytes[off];
                    int g = bytes[off + 1];
                    int r = bytes[off + 2];
                    int dist = Math.Abs(r - bgR) + Math.Abs(g - bgG) + Math.Abs(b - bgB);
                    if (dist < maxDist)
                    {
                        int chroma = Math.Max(r, Math.Max(g, b)) - Math.Min(r, Math.Min(g, b));
                        if (chroma <= maxChroma + 20)
                        {
                            double t = Math.Max(0.0, Math.Min(1.0, (dist - tolerance) / (double)featherRange));
                            double alphaScale = 0.12 + (0.88 * t);
                            int newA = (int)Math.Round(a * alphaScale);
                            if (newA < 18)
                            {
                                bytes[off] = 0; bytes[off + 1] = 0; bytes[off + 2] = 0; bytes[off + 3] = 0;
                            }
                            else
                            {
                                double effA = Math.Max(0.28, newA / 255.0);
                                int dr = Math.Max(0, Math.Min(255, (int)Math.Round((r - (1.0 - effA) * bgR) / effA)));
                                int dg = Math.Max(0, Math.Min(255, (int)Math.Round((g - (1.0 - effA) * bgG) / effA)));
                                int db = Math.Max(0, Math.Min(255, (int)Math.Round((b - (1.0 - effA) * bgB) / effA)));
                                bytes[off]     = (byte)db;
                                bytes[off + 1] = (byte)dg;
                                bytes[off + 2] = (byte)dr;
                                bytes[off + 3] = (byte)newA;
                            }
                        }
                    }
                }
            }
        }
    }
}
'@
}

if (-not ('FemmeImgProc' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Drawing' -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;

public static class FemmeImgProc
{
    public struct RectD
    {
        public double X0, Y0, X1, Y1;
        public RectD(double x0, double y0, double x1, double y1) { X0 = x0; Y0 = y0; X1 = x1; Y1 = y1; }
        public bool IsValid { get { return X1 > X0 && Y1 > Y0; } }
    }

    public struct PointD
    {
        public double X, Y;
        public PointD(double x, double y) { X = x; Y = y; }
    }

    private struct WorkFrame
    {
        public int W, H, Stride;
        public byte[] Bytes;
    }

    public static void RemoveBackgroundBfs(
        string inPath, string outPath,
        double cropLeftFrac, double cropTopFrac, double cropRightFrac, double cropBottomFrac,
        double maskX0, double maskY0, double maskX1, double maskY1,
        int tolerance, int feather, int maxHeight,
        bool seedBlackCorners, bool onlyMatchSeededBg)
    {
        RectD[] masks = (maskX1 > maskX0 && maskY1 > maskY0)
            ? new RectD[] { new RectD(maskX0, maskY0, maskX1, maskY1) }
            : new RectD[0];
        ProcessBfsInternal(new string[] { inPath }, new string[] { outPath },
            cropLeftFrac, cropTopFrac, cropRightFrac, cropBottomFrac,
            masks, new PointD[0], tolerance, feather, maxHeight, seedBlackCorners, onlyMatchSeededBg, true, false);
    }

    public static void RemoveBackgroundBfs(
        string inPath, string outPath,
        double cropLeftFrac, double cropTopFrac, double cropRightFrac, double cropBottomFrac,
        RectD[] masks, PointD[] extraSeeds,
        int tolerance, int feather, int maxHeight,
        bool seedBlackCorners, bool onlyMatchSeededBg, bool allowCoolBlueLines)
    {
        ProcessBfsInternal(new string[] { inPath }, new string[] { outPath },
            cropLeftFrac, cropTopFrac, cropRightFrac, cropBottomFrac,
            masks ?? new RectD[0], extraSeeds ?? new PointD[0],
            tolerance, feather, maxHeight, seedBlackCorners, onlyMatchSeededBg, true, allowCoolBlueLines);
    }

    public static void BatchRemoveBackgroundBfs(
        string[] inPaths, string[] outPaths,
        double cropLeftFrac, double cropTopFrac, double cropRightFrac, double cropBottomFrac,
        RectD[] masks, PointD[] extraSeeds,
        int tolerance, int feather, int maxHeight,
        bool seedBlackCorners, bool onlyMatchSeededBg, bool allowCoolBlueLines)
    {
        ProcessBfsInternal(inPaths, outPaths,
            cropLeftFrac, cropTopFrac, cropRightFrac, cropBottomFrac,
            masks ?? new RectD[0], extraSeeds ?? new PointD[0],
            tolerance, feather, maxHeight, seedBlackCorners, onlyMatchSeededBg, true, allowCoolBlueLines);
    }

    private static bool InsideAnyRect(double nx, double ny, RectD[] rects)
    {
        for (int i = 0; i < rects.Length; i++)
        {
            if (rects[i].IsValid && nx >= rects[i].X0 && nx <= rects[i].X1 && ny >= rects[i].Y0 && ny <= rects[i].Y1)
                return true;
        }
        return false;
    }

    private static int Chroma(int r, int g, int b)
    {
        return Math.Max(r, Math.Max(g, b)) - Math.Min(r, Math.Min(g, b));
    }

    private static double EuclidDist(int r1, int g1, int b1, int r2, int g2, int b2)
    {
        double dr = r1 - r2, dg = g1 - g2, db = b1 - b2;
        return Math.Sqrt(dr * dr + dg * dg + db * db);
    }

    private static bool IsCoolBluePaperLine(int r, int g, int b)
    {
        return (b >= 205 && g >= 175 && r >= 145 && b >= g && g >= r && (b - r) >= 18);
    }

    private static Color SampleEdgeBackground(byte[] bytes, int w, int h, int stride, RectD[] masks, bool seedBlackCorners)
    {
        int[,] cornerPts = new int[,] {
            { 2, 2 }, { w - 3, 2 }, { 2, h - 3 }, { w - 3, h - 3 },
            { 6, 6 }, { w - 7, 6 }, { 6, h - 7 }, { w - 7, h - 7 }
        };
        List<Color> corners = new List<Color>();
        for (int i = 0; i < 8; i++)
        {
            int px = Math.Max(0, Math.Min(w - 1, cornerPts[i, 0]));
            int py = Math.Max(0, Math.Min(h - 1, cornerPts[i, 1]));
            if (InsideAnyRect(px / (double)w, py / (double)h, masks)) continue;
            int off = py * stride + px * 4;
            if (bytes[off + 3] < 128) continue;
            corners.Add(Color.FromArgb(255, bytes[off + 2], bytes[off + 1], bytes[off]));
        }

        if (seedBlackCorners)
        {
            int bestLum = 999;
            Color best = Color.FromArgb(255, 0, 0, 0);
            foreach (Color c in corners)
            {
                int lum = (c.R * 299 + c.G * 587 + c.B * 114) / 1000;
                if (lum < 75 && lum < bestLum) { bestLum = lum; best = c; }
            }
            return bestLum < 75 ? best : Color.FromArgb(255, 0, 0, 0);
        }

        if (corners.Count > 0)
        {
            int bestScore = -1;
            Color bestColor = corners[0];
            for (int i = 0; i < corners.Count; i++)
            {
                int matches = 0;
                int sumR = 0, sumG = 0, sumB = 0;
                for (int j = 0; j < corners.Count; j++)
                {
                    if (EuclidDist(corners[i].R, corners[i].G, corners[i].B, corners[j].R, corners[j].G, corners[j].B) <= 28.0)
                    {
                        matches++;
                        sumR += corners[j].R; sumG += corners[j].G; sumB += corners[j].B;
                    }
                }
                int lum = (corners[i].R + corners[i].G + corners[i].B) / 3;
                int score = matches * 1000 + lum;
                if (score > bestScore)
                {
                    bestScore = score;
                    bestColor = Color.FromArgb(255, sumR / matches, sumG / matches, sumB / matches);
                }
            }
            return bestColor;
        }
        return Color.White;
    }

    private static void ProcessBfsInternal(
        string[] inPaths, string[] outPaths,
        double cropL, double cropT, double cropR, double cropB,
        RectD[] masks, PointD[] extraSeeds,
        int tolerance, int feather, int maxHeight,
        bool seedBlackCorners, bool onlyMatchSeededBg, bool trimToBbox, bool allowCoolBlueLines)
    {
        if (inPaths == null || outPaths == null || inPaths.Length != outPaths.Length || inPaths.Length == 0)
            throw new ArgumentException("inPaths and outPaths must have equal non-zero length.");

        PixelFormat pf = PixelFormat.Format32bppArgb;
        WorkFrame[] frames = new WorkFrame[inPaths.Length];

        int unionMinX = int.MaxValue, unionMinY = int.MaxValue;
        int unionMaxX = -1, unionMaxY = -1;

        for (int f = 0; f < inPaths.Length; f++)
        {
            using (Bitmap src = new Bitmap(inPaths[f]))
            {
                int sw = src.Width, sh = src.Height;
                int rx = 0, ry = 0, rw = sw, rh = sh;
                if (cropR > cropL && cropB > cropT && (cropL > 0 || cropT > 0 || cropR < 1 || cropB < 1))
                {
                    rx = Math.Max(0, (int)Math.Floor(cropL * sw));
                    ry = Math.Max(0, (int)Math.Floor(cropT * sh));
                    int rx2 = Math.Min(sw, (int)Math.Ceiling(cropR * sw));
                    int ry2 = Math.Min(sh, (int)Math.Ceiling(cropB * sh));
                    rw = Math.Max(1, rx2 - rx);
                    rh = Math.Max(1, ry2 - ry);
                }

                byte[] bytes;
                int stride;
                using (Bitmap cropped = src.Clone(new Rectangle(rx, ry, rw, rh), pf))
                {
                    BitmapData bd = cropped.LockBits(new Rectangle(0, 0, rw, rh), ImageLockMode.ReadOnly, pf);
                    try
                    {
                        stride = bd.Stride;
                        bytes = new byte[stride * rh];
                        Marshal.Copy(bd.Scan0, bytes, 0, bytes.Length);
                    }
                    finally
                    {
                        cropped.UnlockBits(bd);
                    }
                }

                Color bg = SampleEdgeBackground(bytes, rw, rh, stride, masks, seedBlackCorners);
                int bgR = bg.R, bgG = bg.G, bgB = bg.B;
                int bgChroma = Chroma(bgR, bgG, bgB);
                bool neutralBg = (!seedBlackCorners && bgChroma <= 16);
                bool plumDarkBg = (seedBlackCorners && (bgR - bgG >= 6) && (bgB - bgG >= 4));

                for (int m = 0; m < masks.Length; m++)
                {
                    if (!masks[m].IsValid) continue;
                    int x0 = Math.Max(0, (int)Math.Floor(masks[m].X0 * rw));
                    int y0 = Math.Max(0, (int)Math.Floor(masks[m].Y0 * rh));
                    int x1 = Math.Min(rw - 1, (int)Math.Ceiling(masks[m].X1 * rw));
                    int y1 = Math.Min(rh - 1, (int)Math.Ceiling(masks[m].Y1 * rh));
                    for (int y = y0; y <= y1; y++)
                    {
                        int rb = y * stride;
                        for (int x = x0; x <= x1; x++)
                        {
                            int off = rb + x * 4;
                            bytes[off] = (byte)bgB;
                            bytes[off + 1] = (byte)bgG;
                            bytes[off + 2] = (byte)bgR;
                            bytes[off + 3] = 255;
                        }
                    }
                }

                int total = rw * rh;
                bool[] visited = new bool[total];
                int[] queue = new int[total];
                byte[] seedR = new byte[total];
                byte[] seedG = new byte[total];
                byte[] seedB = new byte[total];
                byte[] origRgb = (byte[])bytes.Clone();
                int tail = 0;

                double tol = Math.Max(1.0, (double)tolerance);
                double looseThresh = tol * 0.55;
                double localJumpLimit = Math.Max(14.0, tol * 0.65);

                for (int x = 0; x < rw; x++)
                {
                    SeedBorder(x, 0, rw, stride, origRgb, visited, queue, seedR, seedG, seedB, ref tail, bgR, bgG, bgB, tol, neutralBg, plumDarkBg, onlyMatchSeededBg, allowCoolBlueLines);
                    SeedBorder(x, rh - 1, rw, stride, origRgb, visited, queue, seedR, seedG, seedB, ref tail, bgR, bgG, bgB, tol, neutralBg, plumDarkBg, onlyMatchSeededBg, allowCoolBlueLines);
                }
                for (int y = 1; y < rh - 1; y++)
                {
                    SeedBorder(0, y, rw, stride, origRgb, visited, queue, seedR, seedG, seedB, ref tail, bgR, bgG, bgB, tol, neutralBg, plumDarkBg, onlyMatchSeededBg, allowCoolBlueLines);
                    SeedBorder(rw - 1, y, rw, stride, origRgb, visited, queue, seedR, seedG, seedB, ref tail, bgR, bgG, bgB, tol, neutralBg, plumDarkBg, onlyMatchSeededBg, allowCoolBlueLines);
                }
                for (int s = 0; s < extraSeeds.Length; s++)
                {
                    int sx = Math.Max(0, Math.Min(rw - 1, (int)Math.Round(extraSeeds[s].X * rw)));
                    int sy = Math.Max(0, Math.Min(rh - 1, (int)Math.Round(extraSeeds[s].Y * rh)));
                    int idx = sy * rw + sx;
                    if (!visited[idx])
                    {
                        int off = sy * stride + sx * 4;
                        visited[idx] = true;
                        seedR[idx] = origRgb[off + 2]; seedG[idx] = origRgb[off + 1]; seedB[idx] = origRgb[off];
                        queue[tail++] = idx;
                    }
                }

                int head = 0;
                while (head < tail)
                {
                    int cur = queue[head++];
                    int cx = cur % rw, cy = cur / rw;
                    int cOff = cy * stride + cx * 4;
                    int pr = origRgb[cOff + 2], pg = origRgb[cOff + 1], pb = origRgb[cOff];
                    int sr = seedR[cur], sg = seedG[cur], sb = seedB[cur];

                    bytes[cOff] = 0; bytes[cOff + 1] = 0; bytes[cOff + 2] = 0; bytes[cOff + 3] = 0;

                    int[] nxArr = new int[] { cx - 1, cx + 1, cx, cx };
                    int[] nyArr = new int[] { cy, cy, cy - 1, cy + 1 };
                    for (int k = 0; k < 4; k++)
                    {
                        int nx = nxArr[k], ny = nyArr[k];
                        if (nx < 0 || nx >= rw || ny < 0 || ny >= rh) continue;
                        int nIdx = ny * rw + nx;
                        if (visited[nIdx]) continue;
                        int nOff = ny * stride + nx * 4;
                        if (origRgb[nOff + 3] == 0)
                        {
                            visited[nIdx] = true; seedR[nIdx] = (byte)sr; seedG[nIdx] = (byte)sg; seedB[nIdx] = (byte)sb;
                            queue[tail++] = nIdx; continue;
                        }
                        int nr = origRgb[nOff + 2], ng = origRgb[nOff + 1], nb = origRgb[nOff];
                        if (allowCoolBlueLines && IsCoolBluePaperLine(nr, ng, nb))
                        {
                            visited[nIdx] = true; seedR[nIdx] = (byte)sr; seedG[nIdx] = (byte)sg; seedB[nIdx] = (byte)sb;
                            queue[tail++] = nIdx; continue;
                        }
                        if (neutralBg && Chroma(nr, ng, nb) > 22) continue;
                        if (plumDarkBg && Math.Abs(nr - ng) <= 5 && Math.Abs(nb - ng) <= 6 && nr < 105) continue;

                        double dSeed = EuclidDist(nr, ng, nb, sr, sg, sb);
                        double dLocal = EuclidDist(nr, ng, nb, pr, pg, pb);
                        if (dSeed <= tol)
                        {
                            if (dSeed > looseThresh && dLocal > localJumpLimit) continue;
                            visited[nIdx] = true; seedR[nIdx] = (byte)sr; seedG[nIdx] = (byte)sg; seedB[nIdx] = (byte)sb;
                            queue[tail++] = nIdx;
                        }
                        else if (!onlyMatchSeededBg && dLocal <= 9.0 && dSeed <= tol * 3.0)
                        {
                            if (neutralBg && Chroma(nr, ng, nb) > 15) continue;
                            if (plumDarkBg && !((nr - ng >= 6 && nb - ng >= 3) || (nr >= 115 && Chroma(nr, ng, nb) <= 24))) continue;
                            visited[nIdx] = true; seedR[nIdx] = (byte)sr; seedG[nIdx] = (byte)sg; seedB[nIdx] = (byte)sb;
                            queue[tail++] = nIdx;
                        }
                    }
                }

                if (feather > 0)
                {
                    int maxRadius = Math.Min(2, feather);
                    double featherSpan = Math.Max(24.0, tol * 0.9 + feather * 14.0);
                    for (int y = 0; y < rh; y++)
                    {
                        int rb = y * stride;
                        for (int x = 0; x < rw; x++)
                        {
                            int idx = y * rw + x;
                            if (visited[idx]) continue;
                            int off = rb + x * 4;
                            int a = bytes[off + 3];
                            if (a == 0) continue;
                            int minMan = 99;
                            int refIdx = -1;
                            for (int dy = -maxRadius; dy <= maxRadius; dy++)
                            {
                                int yy = y + dy; if (yy < 0 || yy >= rh) continue;
                                for (int dx = -maxRadius; dx <= maxRadius; dx++)
                                {
                                    int xx = x + dx; if (xx < 0 || xx >= rw) continue;
                                    int man = Math.Abs(dx) + Math.Abs(dy);
                                    if (man == 0 || man > maxRadius) continue;
                                    int nIdx = yy * rw + xx;
                                    if (visited[nIdx] && man < minMan) { minMan = man; refIdx = nIdx; }
                                }
                            }
                            if (refIdx < 0) continue;
                            int b = bytes[off], g = bytes[off + 1], r = bytes[off + 2];
                            if (neutralBg && Chroma(r, g, b) > 26) continue;
                            int sr = seedR[refIdx], sg = seedG[refIdx], sb = seedB[refIdx];
                            double dBg = EuclidDist(r, g, b, sr, sg, sb);
                            if (dBg < tol + featherSpan)
                            {
                                double t = Math.Max(0.0, Math.Min(1.0, (dBg - tol * 0.65) / featherSpan));
                                if (minMan == 2) t = Math.Max(t, 0.58);
                                int newA = (int)Math.Round(a * (0.14 + 0.86 * t));
                                if (newA < 18) { bytes[off]=0; bytes[off+1]=0; bytes[off+2]=0; bytes[off+3]=0; }
                                else
                                {
                                    double effA = Math.Max(0.32, newA / 255.0);
                                    bytes[off] = (byte)Math.Max(0, Math.Min(255, (int)Math.Round((b - (1.0 - effA) * sb) / effA)));
                                    bytes[off+1] = (byte)Math.Max(0, Math.Min(255, (int)Math.Round((g - (1.0 - effA) * sg) / effA)));
                                    bytes[off+2] = (byte)Math.Max(0, Math.Min(255, (int)Math.Round((r - (1.0 - effA) * sr) / effA)));
                                    bytes[off+3] = (byte)newA;
                                }
                            }
                        }
                    }
                }

                int minX = rw, minY = rh, maxX = -1, maxY = -1;
                for (int y = 0; y < rh; y++)
                {
                    int rb = y * stride;
                    for (int x = 0; x < rw; x++)
                    {
                        if (bytes[rb + x * 4 + 3] > 6)
                        {
                            if (x < minX) minX = x; if (x > maxX) maxX = x;
                            if (y < minY) minY = y; if (y > maxY) maxY = y;
                        }
                    }
                }
                if (maxX >= minX && maxY >= minY)
                {
                    if (minX < unionMinX) unionMinX = minX;
                    if (minY < unionMinY) unionMinY = minY;
                    if (maxX > unionMaxX) unionMaxX = maxX;
                    if (maxY > unionMaxY) unionMaxY = maxY;
                }

                frames[f] = new WorkFrame { W = rw, H = rh, Stride = stride, Bytes = bytes };
            }
        }

        for (int f = 0; f < frames.Length; f++)
        {
            WorkFrame wf = frames[f];
            int minX = 0, minY = 0, maxX = wf.W - 1, maxY = wf.H - 1;
            if (trimToBbox && unionMaxX >= unionMinX && unionMaxY >= unionMinY)
            {
                minX = Math.Max(0, unionMinX - 2);
                minY = Math.Max(0, unionMinY - 2);
                maxX = Math.Min(wf.W - 1, unionMaxX + 2);
                maxY = Math.Min(wf.H - 1, unionMaxY + 2);
            }
            int trimW = Math.Max(1, maxX - minX + 1), trimH = Math.Max(1, maxY - minY + 1);

            using (Bitmap trimmed = new Bitmap(trimW, trimH, pf))
            {
                BitmapData tbd = trimmed.LockBits(new Rectangle(0, 0, trimW, trimH), ImageLockMode.WriteOnly, pf);
                try
                {
                    byte[] tb = new byte[tbd.Stride * trimH];
                    int copyLen = trimW * 4;
                    for (int row = 0; row < trimH; row++)
                        Buffer.BlockCopy(wf.Bytes, (minY + row) * wf.Stride + minX * 4, tb, row * tbd.Stride, copyLen);
                    Marshal.Copy(tb, 0, tbd.Scan0, tb.Length);
                }
                finally
                {
                    trimmed.UnlockBits(tbd);
                }

                int targetH = (maxHeight > 0 && trimH > maxHeight) ? maxHeight : trimH;
                int targetW = Math.Max(1, (int)Math.Round(trimW * (targetH / (double)trimH)));
                using (Bitmap scaled = new Bitmap(targetW, targetH, pf))
                using (Graphics g = Graphics.FromImage(scaled))
                using (ImageAttributes ia = new ImageAttributes())
                {
                    ia.SetWrapMode(WrapMode.TileFlipXY);
                    g.Clear(Color.Transparent);
                    g.CompositingMode = CompositingMode.SourceCopy;
                    g.CompositingQuality = CompositingQuality.HighQuality;
                    g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                    g.SmoothingMode = SmoothingMode.HighQuality;
                    g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                    g.DrawImage(trimmed, new Rectangle(0, 0, targetW, targetH), 0, 0, trimW, trimH, GraphicsUnit.Pixel, ia);
                    scaled.Save(outPaths[f], ImageFormat.Png);
                }
            }
        }
    }

    private static void SeedBorder(
        int sx, int sy, int w, int stride, byte[] origRgb,
        bool[] visited, int[] queue, byte[] seedR, byte[] seedG, byte[] seedB, ref int tail,
        int bgR, int bgG, int bgB, double tol, bool neutralBg, bool plumDarkBg, bool onlyMatchSeededBg, bool allowCoolBlueLines)
    {
        int idx = sy * w + sx;
        if (visited[idx]) return;
        int off = sy * stride + sx * 4;
        if (origRgb[off + 3] == 0)
        {
            visited[idx] = true; seedR[idx] = (byte)bgR; seedG[idx] = (byte)bgG; seedB[idx] = (byte)bgB;
            queue[tail++] = idx; return;
        }
        int r = origRgb[off + 2], g = origRgb[off + 1], b = origRgb[off];
        if (allowCoolBlueLines && IsCoolBluePaperLine(r, g, b))
        {
            visited[idx] = true; seedR[idx] = (byte)bgR; seedG[idx] = (byte)bgG; seedB[idx] = (byte)bgB;
            queue[tail++] = idx; return;
        }
        if (neutralBg && Chroma(r, g, b) > 16) return;
        if (plumDarkBg && Math.Abs(r - g) <= 5 && Math.Abs(b - g) <= 6 && r < 105) return;
        double dBg = EuclidDist(r, g, b, bgR, bgG, bgB);
        if (dBg <= tol)
        {
            visited[idx] = true; seedR[idx] = (byte)bgR; seedG[idx] = (byte)bgG; seedB[idx] = (byte)bgB;
            queue[tail++] = idx;
        }
        else if (!onlyMatchSeededBg)
        {
            if (plumDarkBg && r - g >= 16 && b - g >= 6)
            {
                visited[idx] = true; seedR[idx] = (byte)r; seedG[idx] = (byte)g; seedB[idx] = (byte)b;
                queue[tail++] = idx;
            }
            else if (neutralBg && Chroma(r, g, b) <= 14 && r >= 150)
            {
                visited[idx] = true; seedR[idx] = (byte)r; seedG[idx] = (byte)g; seedB[idx] = (byte)b;
                queue[tail++] = idx;
            }
        }
    }

    public static void RoundCornerPng(string inPath, string outPath, int radiusPx, int maxHeight)
    {
        BatchRoundCornerPng(new string[] { inPath }, new string[] { outPath }, radiusPx, maxHeight, 0, 0, 1, 1);
    }

    public static void BatchRoundCornerPng(
        string[] inPaths, string[] outPaths, int radiusPx, int maxHeight,
        double cropL, double cropT, double cropR, double cropB)
    {
        PixelFormat pf = PixelFormat.Format32bppArgb;
        for (int f = 0; f < inPaths.Length; f++)
        {
            using (Bitmap src = new Bitmap(inPaths[f]))
            {
                int sw = src.Width, sh = src.Height;
                int rx = 0, ry = 0, rw = sw, rh = sh;
                if (cropR > cropL && cropB > cropT && (cropL > 0 || cropT > 0 || cropR < 1 || cropB < 1))
                {
                    rx = Math.Max(0, (int)Math.Floor(cropL * sw));
                    ry = Math.Max(0, (int)Math.Floor(cropT * sh));
                    int rx2 = Math.Min(sw, (int)Math.Ceiling(cropR * sw));
                    int ry2 = Math.Min(sh, (int)Math.Ceiling(cropB * sh));
                    rw = Math.Max(1, rx2 - rx);
                    rh = Math.Max(1, ry2 - ry);
                }

                int targetH = (maxHeight > 0 && rh > maxHeight) ? maxHeight : rh;
                int targetW = Math.Max(1, (int)Math.Round(rw * (targetH / (double)rh)));

                using (Bitmap scaled = new Bitmap(targetW, targetH, pf))
                {
                    using (Graphics g = Graphics.FromImage(scaled))
                    using (ImageAttributes ia = new ImageAttributes())
                    {
                        ia.SetWrapMode(WrapMode.TileFlipXY);
                        g.Clear(Color.Transparent);
                        g.CompositingMode = CompositingMode.SourceCopy;
                        g.CompositingQuality = CompositingQuality.HighQuality;
                        g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                        g.SmoothingMode = SmoothingMode.HighQuality;
                        g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                        g.DrawImage(src, new Rectangle(0, 0, targetW, targetH), rx, ry, rw, rh, GraphicsUnit.Pixel, ia);
                    }

                    if (radiusPx > 0)
                    {
                        double r = Math.Min(radiusPx, Math.Min(targetW, targetH) / 2.0);
                        BitmapData bd = scaled.LockBits(new Rectangle(0, 0, targetW, targetH), ImageLockMode.ReadWrite, pf);
                        try
                        {
                            byte[] bytes = new byte[bd.Stride * targetH];
                            Marshal.Copy(bd.Scan0, bytes, 0, bytes.Length);
                            for (int y = 0; y < targetH; y++)
                            {
                                int dy = Math.Min(y, targetH - 1 - y);
                                if (dy >= r) continue;
                                int rb = y * bd.Stride;
                                for (int x = 0; x < targetW; x++)
                                {
                                    int dx = Math.Min(x, targetW - 1 - x);
                                    if (dx >= r) continue;
                                    double cx = r - 0.5 - dx;
                                    double cy = r - 0.5 - dy;
                                    double dist = Math.Sqrt(cx * cx + cy * cy);
                                    if (dist >= r + 0.5)
                                    {
                                        int off = rb + x * 4;
                                        bytes[off] = 0; bytes[off + 1] = 0; bytes[off + 2] = 0; bytes[off + 3] = 0;
                                    }
                                    else if (dist > r - 0.5)
                                    {
                                        int off = rb + x * 4;
                                        double frac = r + 0.5 - dist;
                                        bytes[off + 3] = (byte)Math.Round(bytes[off + 3] * Math.Max(0.0, Math.Min(1.0, frac)));
                                    }
                                }
                            }
                            Marshal.Copy(bytes, 0, bd.Scan0, bytes.Length);
                        }
                        finally
                        {
                            scaled.UnlockBits(bd);
                        }
                    }

                    scaled.Save(outPaths[f], ImageFormat.Png);
                }
            }
        }
    }
}
'@
}

function Invoke-CurlDownload {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$DestPath,
        [string]$Referer = '',
        [string]$Accept = '*/*',
        [string]$UserAgent = 'Mozilla/5.0',
        [int]$MaxRetries = 3
    )

    $lastCode = 0
    for ($attempt = 1; $attempt -le $MaxRetries; $attempt++) {
        if (Test-Path -LiteralPath $DestPath) {
            Remove-Item -LiteralPath $DestPath -Force -ErrorAction SilentlyContinue
        }
        $args = @('-sL', '--fail', '--retry', '2', '--retry-delay', '1', '--connect-timeout', '20', '--max-time', '180', '-A', $UserAgent, '-H', "Accept: $Accept")
        if ($Referer) {
            $args += @('-e', $Referer)
        }
        $args += @($Url, '-o', $DestPath)

        & curl.exe @args
        $lastCode = $LASTEXITCODE
        if ($lastCode -eq 0 -and (Test-Path -LiteralPath $DestPath) -and ((Get-Item -LiteralPath $DestPath).Length -gt 0)) {
            return
        }
        if ($attempt -lt $MaxRetries) {
            Start-Sleep -Seconds ($attempt * 2)
        }
    }

    throw "Failed to download $Url after $MaxRetries attempts (exit code $lastCode)"
}

function Assert-GifHeader {
    param([Parameter(Mandatory = $true)][string]$Path)

    $bytes = Get-Content -LiteralPath $Path -Encoding Byte -TotalCount 6
    if ($bytes.Count -lt 4) {
        throw "Invalid GIF (too short): $Path"
    }
    $hdr = [System.Text.Encoding]::ASCII.GetString($bytes, 0, 4)
    if ($hdr -ne 'GIF8') {
        throw "Invalid GIF header '$hdr' in $Path"
    }
}

function Assert-ImageHeader {
    param([Parameter(Mandatory = $true)][string]$Path)

    $bytes = Get-Content -LiteralPath $Path -Encoding Byte -TotalCount 4
    if ($bytes.Count -lt 4) {
        throw "Invalid image (too short): $Path"
    }
    $isPng = ($bytes[0] -eq 0x89 -and $bytes[1] -eq 0x50 -and $bytes[2] -eq 0x4E -and $bytes[3] -eq 0x47)
    $isJpg = ($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xD8 -and $bytes[2] -eq 0xFF)
    if (-not $isPng -and -not $isJpg) {
        throw "Invalid PNG/JPEG header in $Path"
    }
}

function Invoke-Cutout {
    param(
        [Parameter(Mandatory = $true)][System.Drawing.Bitmap]$SourceBmp,
        [Parameter(Mandatory = $true)][string]$OutPath,
        [int]$MaxHeight = 280,
        [hashtable]$CropRect = $null,
        [object[]]$MaskRects = @(),
        [int]$MaskR = 255,
        [int]$MaskG = 255,
        [int]$MaskB = 255,
        [bool]$RunBfs = $true,
        [int]$BgR = 255,
        [int]$BgG = 255,
        [int]$BgB = 255,
        [int]$Tolerance = 26,
        [int]$MaxChroma = 14,
        [int]$FeatherRange = 48,
        [string]$BorderMode = 'All',
        [object[]]$ExtraSeeds = @(),
        [object[]]$SkipBorderBoxes = @()
    )

    $hasCrop = ($null -ne $CropRect)
    $cRect = if ($hasCrop) {
        [FemmeImageProcessor+NormRect]::new($CropRect.x0, $CropRect.y0, $CropRect.x1, $CropRect.y1)
    } else {
        [FemmeImageProcessor+NormRect]::new(0, 0, 1, 1)
    }

    $mList = [System.Collections.Generic.List[FemmeImageProcessor+NormRect]]::new()
    if ($null -ne $MaskRects) {
        foreach ($r in @($MaskRects)) {
            if ($null -ne $r) {
                $mList.Add([FemmeImageProcessor+NormRect]::new($r.x0, $r.y0, $r.x1, $r.y1))
            }
        }
    }

    $sList = [System.Collections.Generic.List[FemmeImageProcessor+NormPoint]]::new()
    if ($null -ne $ExtraSeeds) {
        foreach ($p in @($ExtraSeeds)) {
            if ($null -ne $p) {
                $sList.Add([FemmeImageProcessor+NormPoint]::new($p.x, $p.y))
            }
        }
    }

    $bList = [System.Collections.Generic.List[FemmeImageProcessor+NormRect]]::new()
    if ($null -ne $SkipBorderBoxes) {
        foreach ($b in @($SkipBorderBoxes)) {
            if ($null -ne $b) {
                $bList.Add([FemmeImageProcessor+NormRect]::new($b.x0, $b.y0, $b.x1, $b.y1))
            }
        }
    }

    [FemmeImageProcessor]::ProcessCutout(
        $SourceBmp,
        $OutPath,
        $MaxHeight,
        $hasCrop,
        $cRect,
        $mList.ToArray(),
        $MaskR, $MaskG, $MaskB,
        $RunBfs,
        $BgR, $BgG, $BgB,
        $Tolerance,
        $MaxChroma,
        $FeatherRange,
        $BorderMode,
        $sList.ToArray(),
        $bList.ToArray()
    )
}

$OutDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutDir)
$IdleSpritePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($IdleSpritePath)

if (-not (Test-Path -LiteralPath $OutDir)) {
    New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
}
$idleDir = Split-Path -Parent $IdleSpritePath
if ($idleDir -and -not (Test-Path -LiteralPath $idleDir)) {
    New-Item -ItemType Directory -Path $idleDir -Force | Out-Null
}

$tempBuildRoot = Join-Path $env:TEMP 'femme-pet-build'
$tempDir = Join-Path $tempBuildRoot ('run-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

function Invoke-AnimatedGifBuild {
    param(
        [Parameter(Mandatory = $true)][hashtable]$Spec,
        [Parameter(Mandatory = $true)][string]$RawPath,
        [Parameter(Mandatory = $true)][string]$OutGifPath,
        [Parameter(Mandatory = $true)][string]$WorkDir
    )

    if ($Spec.Mode -eq 'copy') {
        Copy-Item -LiteralPath $RawPath -Destination $OutGifPath -Force
        Assert-GifHeader -Path $OutGifPath
        return
    }

    New-Item -ItemType Directory -Path $WorkDir -Force | Out-Null
    $inDir = Join-Path $WorkDir 'in'
    $procDir = Join-Path $WorkDir 'proc'
    New-Item -ItemType Directory -Path $inDir -Force | Out-Null
    New-Item -ItemType Directory -Path $procDir -Force | Out-Null

    try {
        $delays = $null
        $fps = if ($Spec.ContainsKey('Fps')) { [int]$Spec.Fps } else { 12 }
        $maxColors = if ($Spec.ContainsKey('MaxColors')) { [int]$Spec.MaxColors } else { 160 }
        $bayerScale = if ($Spec.ContainsKey('BayerScale')) { [int]$Spec.BayerScale } else { 4 }

        if ($Spec.Mode -like 'gif_*') {
            if ($Spec.ContainsKey('ResampleFps') -and $Spec.ResampleFps) {
                $tArgs = if ($Spec.ContainsKey('MaxSec')) { @('-t', "$($Spec.MaxSec)") } else { @() }
                $scaleH = if ($Spec.Mode -eq 'gif_round') { $Spec.MaxH } else { [Math]::Max(190, $Spec.MaxH) }
                & ffmpeg -y -v error -i $RawPath @tArgs -vf "fps=$($fps),scale=-2:$($scaleH):flags=lanczos" (Join-Path $inDir 'f_%06d.png')
                if ($LASTEXITCODE -ne 0) { throw "ffmpeg failed extracting frames from $RawPath" }
            }
            else {
                $img = [System.Drawing.Image]::FromFile($RawPath)
                try {
                    $dim = [System.Drawing.Imaging.FrameDimension]::Time
                    $fc = $img.GetFrameCount($dim)
                    $delayBytes = $null
                    try {
                        $prop = $img.GetPropertyItem(0x5100)
                        if ($prop) { $delayBytes = $prop.Value }
                    }
                    catch { $delayBytes = $null }

                    $delaysList = [System.Collections.Generic.List[int]]::new()
                    $elapsed = 0
                    for ($i = 0; $i -lt $fc; $i++) {
                        $ms = 80
                        if ($delayBytes -and $delayBytes.Length -ge (($i + 1) * 4)) {
                            $rawMs = [BitConverter]::ToInt32($delayBytes, $i * 4) * 10
                            if ($rawMs -gt 0) { $ms = [Math]::Max(30, $rawMs) }
                        }
                        if ($Spec.ContainsKey('MaxSec') -and (($elapsed + $ms) / 1000.0) -gt $Spec.MaxSec -and $i -gt 0) {
                            break
                        }
                        $elapsed += $ms
                        [void]$img.SelectActiveFrame($dim, $i)
                        $fp = Join-Path $inDir ("f_{0:D6}.png" -f $i)
                        $bmp = [System.Drawing.Bitmap]::new($img)
                        try {
                            $bmp.Save($fp, [System.Drawing.Imaging.ImageFormat]::Png)
                        }
                        finally {
                            $bmp.Dispose()
                        }
                        $delaysList.Add($ms)
                    }
                    $delays = $delaysList.ToArray()
                }
                finally {
                    $img.Dispose()
                }
            }
        }
        elseif ($Spec.Mode -like 'zip_*') {
            [System.IO.Compression.ZipFile]::ExtractToDirectory($RawPath, $inDir)
            $animJsonPath = Join-Path $inDir 'animation.json'
            $frameFiles = @(Get-ChildItem -LiteralPath $inDir | Where-Object { $_.Extension.ToLowerInvariant() -in @('.jpg', '.jpeg', '.png') } | Sort-Object Name)
            if (Test-Path -LiteralPath $animJsonPath) {
                $aj = Get-Content -LiteralPath $animJsonPath -Raw | ConvertFrom-Json
                $dMap = @{}
                foreach ($fr in $aj.frames) {
                    $dMap[$fr.file] = [int]$fr.delay
                }
                $delays = [int[]]@($frameFiles | ForEach-Object {
                    if ($dMap.ContainsKey($_.Name)) { [Math]::Max(30, $dMap[$_.Name]) } else { 70 }
                })
            }
            else {
                $fps = 14
            }
        }
        elseif ($Spec.Mode -like 'mp4_*') {
            $ssArg = if ($Spec.ContainsKey('StartSec')) { @('-ss', "$($Spec.StartSec)") } else { @() }
            $tArg = if ($Spec.ContainsKey('MaxSec')) { @('-t', "$($Spec.MaxSec)") } else { @('-t', '2.8') }
            if ($Spec.ContainsKey('NativeShort') -and $Spec.NativeShort) {
                if (Get-Command 'ffprobe.exe' -ErrorAction SilentlyContinue) {
                    $probe = (& ffprobe.exe -v error -select_streams v:0 -show_entries stream=r_frame_rate -of csv=p=0 $RawPath).Trim()
                    if ($probe -match '^(\d+)/(\d+)$' -and [double]$Matches[2] -gt 0) {
                        $fps = [Math]::Max(6, [Math]::Min(16, [int][Math]::Round([double]$Matches[1] / [double]$Matches[2])))
                    }
                }
                $vf = if ($Spec.Mode -eq 'mp4_round') { "scale=-2:$($Spec.MaxH):flags=lanczos" } else { 'scale=-2:240:flags=lanczos' }
                & ffmpeg -y -v error @ssArg -i $RawPath @tArg -fps_mode passthrough -vf $vf (Join-Path $inDir 'f_%06d.png')
            }
            else {
                $vf = if ($Spec.Mode -eq 'mp4_round') { "fps=$($fps),scale=-2:$($Spec.MaxH):flags=lanczos" } else { "fps=$($fps),scale=-2:220:flags=lanczos" }
                & ffmpeg -y -v error @ssArg -i $RawPath @tArg -vf $vf (Join-Path $inDir 'f_%06d.png')
            }
            if ($LASTEXITCODE -ne 0) { throw "ffmpeg failed decoding $RawPath" }
        }

        $rawFrames = @(Get-ChildItem -LiteralPath $inDir | Where-Object { $_.Extension.ToLowerInvariant() -in @('.jpg', '.jpeg', '.png') } | Sort-Object Name)
        if ($rawFrames.Count -eq 0) {
            throw "No frames extracted for $($Spec.File)"
        }

        $inPaths = [string[]]@($rawFrames | ForEach-Object { $_.FullName })
        $outPaths = [string[]]@(for ($i = 0; $i -lt $inPaths.Length; $i++) { Join-Path $procDir ("p_{0:D6}.png" -f $i) })
        $crop = if ($Spec.ContainsKey('Crop')) { $Spec.Crop } else { @(0.0, 0.0, 1.0, 1.0) }

        if ($Spec.Mode -like '*_bfs') {
            $mList = [System.Collections.Generic.List[FemmeImgProc+RectD]]::new()
            if ($Spec.ContainsKey('Masks') -and $null -ne $Spec.Masks) {
                foreach ($m in @($Spec.Masks)) {
                    if ($null -ne $m) {
                        $mList.Add([FemmeImgProc+RectD]::new($m.x0, $m.y0, $m.x1, $m.y1))
                    }
                }
            }
            $sList = [System.Collections.Generic.List[FemmeImgProc+PointD]]::new()
            if ($Spec.ContainsKey('ExtraSeeds') -and $null -ne $Spec.ExtraSeeds) {
                foreach ($pt in @($Spec.ExtraSeeds)) {
                    if ($null -ne $pt) {
                        $sList.Add([FemmeImgProc+PointD]::new($pt.x, $pt.y))
                    }
                }
            }
            $seedBlack = ($Spec.ContainsKey('SeedBlack') -and $Spec.SeedBlack)
            $onlyBg = if ($Spec.ContainsKey('OnlyBg')) { [bool]$Spec.OnlyBg } else { $true }
            $coolBlue = ($Spec.ContainsKey('CoolBlue') -and $Spec.CoolBlue)
            [FemmeImgProc]::BatchRemoveBackgroundBfs($inPaths, $outPaths, $crop[0], $crop[1], $crop[2], $crop[3], $mList.ToArray(), $sList.ToArray(), $Spec.Tol, 1, $Spec.MaxH, $seedBlack, $onlyBg, $coolBlue)
        }
        else {
            [FemmeImgProc]::BatchRoundCornerPng($inPaths, $outPaths, $Spec.Radius, $Spec.MaxH, $crop[0], $crop[1], $crop[2], $crop[3])
        }

        $filterGraph = "[0:v]split[a][b];[a]palettegen=max_colors=$($maxColors):stats_mode=diff:reserve_transparent=1[p];[b][p]paletteuse=dither=bayer:bayer_scale=$($bayerScale):alpha_threshold=128"
        if ($delays -and $delays.Count -eq $outPaths.Length) {
            $concatPath = Join-Path $WorkDir 'frames.ffconcat'
            $lines = [System.Collections.Generic.List[string]]::new()
            $lines.Add('ffconcat version 1.0')
            for ($i = 0; $i -lt $outPaths.Length; $i++) {
                $pEsc = $outPaths[$i].Replace('\', '/').Replace("'", "\'")
                $durSec = [Math]::Max(0.03, $delays[$i] / 1000.0)
                $lines.Add("file '$pEsc'")
                $lines.Add(("duration {0:F3}" -f $durSec))
            }
            $lastEsc = $outPaths[-1].Replace('\', '/').Replace("'", "\'")
            $lines.Add("file '$lastEsc'")
            [System.IO.File]::WriteAllLines($concatPath, $lines)
            & ffmpeg -y -v error -f concat -safe 0 -i $concatPath -filter_complex $filterGraph -loop 0 $OutGifPath
        }
        else {
            $pat = Join-Path $procDir 'p_%06d.png'
            & ffmpeg -y -v error -framerate $fps -i $pat -filter_complex $filterGraph -loop 0 $OutGifPath
        }
        if ($LASTEXITCODE -ne 0) {
            throw "ffmpeg GIF encode failed for $OutGifPath"
        }
        Assert-GifHeader -Path $OutGifPath
    }
    finally {
        if (Test-Path -LiteralPath $WorkDir) {
            Remove-Item -LiteralPath $WorkDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}

try {
    # A. 17 Verified 7TV Transparent Animated GIFs (4x.gif) + 6 Extra 7TV GIFs
    $sevenTvSpecs = @(
        @{ File = '7tv_femme_dance1.gif';       Id = '01M9D2HT5SE83KAT8EB1JV0GCN'; Moods = @('ready', 'working', 'celebrate', 'happy', 'command');                  Emotions = @('completed', 'celebrating');                TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_dance.gif';        Id = '01M9D1TTTBWEWX9TNS3N1BEX9E'; Moods = @('working', 'ready', 'action', 'coding', 'celebrate');                  Emotions = @('coding', 'executing');                   TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_wide_dance.gif';   Id = '01M9EE0QZ1CDV0NEGTSS17QTTM'; Moods = @('ready', 'working', 'celebrate', 'action');                            Emotions = @('celebrating', 'completed');                TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_jam.gif';          Id = '01M9CMFWZJY23DWEV17XYPETWF'; Moods = @('working', 'background', 'action', 'coding');                          Emotions = @('coding', 'executing', 'testing');        TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_smug_sway.gif';    Id = '01M9D2PMA7CH1R2YCFW1BJYD6V'; Moods = @('idle', 'ready', 'sleeping', 'background', 'sleep');                   Emotions = @('idle', 'resting', 'ready');               TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_vibe_guns.gif';    Id = '01M9E9DQMR4FMRR2QSABPVBR3Q'; Moods = @('idle', 'ready', 'happy', 'celebrate');                              Emotions = @('completed', 'greet', 'ready');            TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_vibe_calm.gif';    Id = '01M9E9EY8G2M6WP3DY2MJG6HXS'; Moods = @('idle', 'ready', 'sleeping', 'background', 'sleep');                   Emotions = @('idle', 'ready', 'resting');               TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_shocked.gif';      Id = '01M9E9GSH26J4ZMZZTDDHNNC3B'; Moods = @('needs_input', 'blocked', 'working', 'search', 'command', 'alert');    Emotions = @('searching', 'verifying', 'needs_input');  TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_vibe_fast.gif';    Id = '01M9EAS05BX39C3MBYBXYTCVFA'; Moods = @('working', 'action', 'coding');                                        Emotions = @('coding', 'building', 'executing');       TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_cheers.gif';       Id = '01M9E9W8254DH85TWG9MX86RV1'; Moods = @('idle', 'ready', 'background', 'happy');                               Emotions = @('ready', 'idle', 'resting');               TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_cheers_close.gif'; Id = '01M9E9XG02B8RK981B3KBVYA1R'; Moods = @('ready', 'celebrate', 'happy');                                        Emotions = @('completed', 'celebrating', 'greet');       TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_puke.gif';         Id = '01M9E9YJ1M2SZ9TDYSR5TQWHC7'; Moods = @('blocked', 'error', 'alert');                                          Emotions = @('error', 'blocked');                      TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_deception.gif';    Id = '01M9D5EAMSNZ7Y9010616J635Z'; Moods = @('working', 'needs_input', 'thinking', 'command');                      Emotions = @('thinking', 'planning', 'needs_input');   TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_sing.gif';         Id = '01M9D2M6ECW8Q605MHN9W7B874'; Moods = @('idle', 'sleeping', 'ready', 'background', 'sleep');                   Emotions = @('idle', 'resting', 'background');          TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_scheme_point.gif'; Id = '01M9D33WDDNQXY214QVC9AQPM0'; Moods = @('working', 'thinking', 'action');                                      Emotions = @('thinking', 'planning', 'executing');     TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_jam_head.gif';     Id = '01M9GHX0E8J2TN31PYBG46RHWQ'; Moods = @('working', 'background', 'action', 'coding');                          Emotions = @('coding', 'debugging', 'testing');        TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_bounce.gif';       Id = '01M9GMF76J0CCW8RKA7MQM3V0C'; Moods = @('walk', 'ready', 'working', 'celebrate', 'action');                    Emotions = @('walk', 'executing', 'celebrating');      TargetHeight = 104; Mode = 'copy' },

        # Group 1: 6 Extra 7TV Animated GIFs
        @{ File = '7tv_femme_hop.gif';          Id = '01M9F739SV6XP2YZ09XXKFBSZ4'; Moods = @('idle', 'walk', 'ready', 'happy');       Emotions = @('idle', 'ready', 'greet', 'celebrating'); TargetHeight = 96;  Mode = 'copy' },
        @{ File = '7tv_femme_double_point.gif'; Id = '01M9EDFAZ4E1VMFY85V5A9MNY0'; Moods = @('working', 'ready', 'celebrate');        Emotions = @('coding', 'executing', 'celebrating');    TargetHeight = 102; Mode = 'gif_bfs'; Tol = 38; MaxH = 190; SeedBlack = $false; OnlyBg = $true; MaxColors = 160; BayerScale = 3 },
        @{ File = '7tv_femme_vibe_pukey.gif';   Id = '01KWM2WJRH39VCYZVA6RJVB5B9'; Moods = @('working', 'ready', 'background');       Emotions = @('coding', 'building', 'background');        TargetHeight = 100; Mode = 'gif_round'; Radius = 14; MaxH = 128; MaxColors = 160; BayerScale = 4 },
        @{ File = '7tv_femme_eye_glow.gif';     Id = '01M9EE3PXHCEX8PMHXQTHEJ69P'; Moods = @('working', 'needs_input');             Emotions = @('thinking', 'planning', 'searching');       TargetHeight = 100; Mode = 'gif_round'; Radius = 14; MaxH = 112; MaxSec = 2.8; ResampleFps = $true; Fps = 12; MaxColors = 128; BayerScale = 5 },
        @{ File = '7tv_femme_bar_dance.gif';    Id = '01M9CR2XXJS9JETNAD34WV1F8Q'; Moods = @('working', 'ready');                   Emotions = @('coding', 'executing', 'celebrating');    TargetHeight = 100; Mode = 'gif_round'; Radius = 14; MaxH = 128; MaxColors = 160; BayerScale = 4 }
    )

    Write-Host "Downloading & preparing $($sevenTvSpecs.Count) 7TV Femme Soule animated GIFs..."
    foreach ($g in $sevenTvSpecs) {
        $dest = Join-Path $OutDir $g.File
        $url = "https://cdn.7tv.app/emote/$($g.Id)/4x.gif"
        if ($g.Mode -eq 'copy') {
            Invoke-CurlDownload -Url $url -DestPath $dest -Accept 'image/gif,*/*'
            Assert-GifHeader -Path $dest
        }
        else {
            $rawGif = Join-Path $tempDir ("raw_" + $g.File)
            Invoke-CurlDownload -Url $url -DestPath $rawGif -Accept 'image/gif,*/*'
            Assert-GifHeader -Path $rawGif
            $workSub = Join-Path $tempDir ('w_' + [System.IO.Path]::GetFileNameWithoutExtension($g.File))
            Invoke-AnimatedGifBuild -Spec $g -RawPath $rawGif -OutGifPath $dest -WorkDir $workSub
        }
    }

    # Group 2: 18 Danbooru & Official Animated GIF Conversions
    $danbooruAnimSpecs = @(
        @{ File = 'anim_odyk_official_lean.gif';     Url = 'https://cdn.donmai.us/original/89/02/8902cf6bc0b21bfb331411e1ff2292c4.mp4'; Moods = @('idle', 'working', 'ready');        Emotions = @('thinking', 'idle', 'ready');                    TargetHeight = 128; Mode = 'mp4_bfs';   Crop = @(0.18, 0.0, 0.82, 1.0); Tol = 42; MaxH = 160; StartSec = 0.45; MaxSec = 2.4; Fps = 12; SeedBlack = $false; OnlyBg = $true; MaxColors = 128; BayerScale = 4 },
        @{ File = 'anim_memi_bike.gif';              Url = 'https://cdn.donmai.us/original/87/05/8705b2d560ba112fe0a84095daa6f98f.mp4'; Moods = @('walk', 'working');                 Emotions = @('walk', 'coding', 'searching');                TargetHeight = 118; Mode = 'mp4_bfs';   Masks = @(@{ x0 = 0.60; y0 = 0.0; x1 = 1.0; y1 = 0.28 }); Tol = 38; MaxH = 190; MaxSec = 2.6; NativeShort = $true; SeedBlack = $false; OnlyBg = $true; MaxColors = 160; BayerScale = 3 },
        @{ File = 'anim_yatsuka_rainbow_puke.gif';   Url = 'https://cdn.donmai.us/original/30/7b/307bdd21ff93229041e3bcd83fe0164a.mp4'; Moods = @('blocked');                         Emotions = @('blocked', 'error');                           TargetHeight = 116; Mode = 'mp4_bfs';   Tol = 32; MaxH = 190; MaxSec = 2.6; Fps = 12; SeedBlack = $false; OnlyBg = $true; MaxColors = 160; BayerScale = 4 },
        @{ File = 'anim_014115r_fullbody_dance.gif'; Url = 'https://cdn.donmai.us/original/47/0c/470c3936bc4bfb0b4f5b0431bd12dd1c.zip'; Moods = @('ready', 'working', 'walk');        Emotions = @('celebrating', 'completed', 'executing', 'walk'); TargetHeight = 144; Mode = 'zip_bfs';   Tol = 48; MaxH = 190; SeedBlack = $false; OnlyBg = $true; CoolBlue = $true; MaxColors = 144; BayerScale = 4 },
        @{ File = 'anim_fu_nie_chibi_wiggle.gif';    Url = 'https://cdn.donmai.us/original/43/90/4390afad254933431ead59caff9a0a1f.zip'; Moods = @('idle', 'ready', 'sleeping');       Emotions = @('idle', 'ready', 'resting', 'greet');          TargetHeight = 102; Mode = 'zip_bfs';   Tol = 36; MaxH = 190; SeedBlack = $false; OnlyBg = $true; MaxColors = 160; BayerScale = 3 },
        @{ File = 'anim_oimotarou_mouthwash.gif';    Url = 'https://cdn.donmai.us/original/36/fd/36fd5b756b87a30eba58029c53a4d59d.zip'; Moods = @('working', 'blocked', 'needs_input'); Emotions = @('thinking', 'blocked', 'verifying', 'needs_input'); TargetHeight = 116; Mode = 'zip_bfs'; Tol = 38; MaxH = 190; SeedBlack = $false; OnlyBg = $true; MaxColors = 160; BayerScale = 3 },
        @{ File = 'anim_panatisia_chibi_bounce.gif'; Url = 'https://cdn.donmai.us/original/0d/5d/0d5d23eeeec64317c502883d737d17cc.mp4'; Moods = @('needs_input', 'working');          Emotions = @('needs_input', 'searching', 'verifying');      TargetHeight = 104; Mode = 'mp4_round'; Crop = @(0.06, 0.06, 0.94, 0.94); Radius = 18; MaxH = 190; NativeShort = $true; MaxColors = 160; BayerScale = 3 },
        @{ File = 'anim_menrome_unhinged.gif';       Url = 'https://cdn.donmai.us/original/ef/80/ef80bd4646109b94842f204f4ff186bf.mp4'; Moods = @('working', 'ready');                Emotions = @('executing', 'celebrating', 'thinking');       TargetHeight = 128; Mode = 'mp4_round'; Crop = @(0.05, 0.05, 0.95, 0.95); Radius = 16; MaxH = 160; StartSec = 0.65; MaxSec = 1.85; Fps = 12; MaxColors = 128; BayerScale = 4 },
        @{ File = 'anim_fhantzii_sparkle_sip.gif';   Url = 'https://cdn.donmai.us/original/cf/16/cf1678cfa5fc598f776439672c883d63.mp4'; Moods = @('ready', 'idle');                   Emotions = @('completed', 'greet', 'ready');                TargetHeight = 108; Mode = 'mp4_bfs';   Tol = 28; MaxH = 190; MaxSec = 2.6; NativeShort = $true; SeedBlack = $true; OnlyBg = $true; MaxColors = 160; BayerScale = 3 },
        @{ File = 'anim_junho_groove.gif';           Url = 'https://cdn.donmai.us/original/f1/de/f1de017c34761a0a7c94d659203de617.mp4'; Moods = @('working', 'ready', 'walk');        Emotions = @('coding', 'executing', 'celebrating');         TargetHeight = 116; Mode = 'mp4_round'; Radius = 18; MaxH = 190; NativeShort = $true; MaxColors = 160; BayerScale = 4 },
        @{ File = 'anim_pandahiro_blush_pinup.gif';  Url = 'https://cdn.donmai.us/original/28/87/2887b24717c7c736d7386188c116ddc3.zip'; Moods = @('idle', 'ready', 'needs_input');    Emotions = @('ready', 'greet', 'needs_input');            TargetHeight = 124; Mode = 'zip_round'; Radius = 16; MaxH = 190; MaxColors = 160; BayerScale = 3 },
        @{ File = 'anim_odyk_smug_sip.gif';          Url = 'https://cdn.donmai.us/original/4e/fe/4efefe232e7c7e7938e0be492e863ac6.mp4'; Moods = @('idle', 'sleeping', 'ready');       Emotions = @('idle', 'resting', 'ready', 'background');   TargetHeight = 112; Mode = 'mp4_round'; Radius = 16; MaxH = 150; MaxSec = 2.8; Fps = 10; MaxColors = 112; BayerScale = 5 },
        @{ File = 'anim_pukeygoddess_popup.gif';     Url = 'https://cdn.donmai.us/original/31/c9/31c934554ce6e3949c0d66c38d181528.mp4'; Moods = @('ready', 'needs_input', 'working'); Emotions = @('celebrating', 'needs_input', 'greet');        TargetHeight = 114; Mode = 'mp4_round'; Radius = 16; MaxH = 160; StartSec = 0.20; MaxSec = 2.6; Fps = 12; MaxColors = 128; BayerScale = 4 },
        @{ File = 'anim_taiga_floating_shots.gif';   Url = 'https://cdn.donmai.us/original/a3/3f/a33f44fbc32fb845520f3914ed257300.mp4'; Moods = @('working', 'background');           Emotions = @('coding', 'building', 'background');           TargetHeight = 112; Mode = 'mp4_round'; Radius = 16; MaxH = 144; MaxSec = 2.6; Fps = 10; MaxColors = 96; BayerScale = 5 },
        @{ File = 'anim_twistedgrim_smirk.gif';      Url = 'https://cdn.donmai.us/original/0a/98/0a985dd36c1f566d2471db11705d312e.mp4'; Moods = @('working', 'ready');                Emotions = @('executing', 'thinking', 'planning');          TargetHeight = 120; Mode = 'mp4_round'; Radius = 16; MaxH = 150; MaxSec = 2.6; Fps = 10; MaxColors = 112; BayerScale = 5 },
        @{ File = 'anim_walk430_blush_shot.gif';     Url = 'https://cdn.donmai.us/original/f7/fd/f7fd53166f64227f6b05c952cbf33bcd.mp4'; Moods = @('idle', 'ready', 'needs_input');    Emotions = @('ready', 'greet', 'resting');                TargetHeight = 120; Mode = 'mp4_round'; Crop = @(0.03, 0.03, 0.97, 0.97); Radius = 16; MaxH = 150; StartSec = 11.5; MaxSec = 2.8; Fps = 10; MaxColors = 112; BayerScale = 5 },
        @{ File = 'anim_denkyoku_showdown.gif';      Url = 'https://cdn.donmai.us/original/ed/23/ed237f7fdbee7ec2ce060d20492f87d2.mp4'; Moods = @('working', 'blocked');              Emotions = @('testing', 'verifying', 'executing');          TargetHeight = 110; Mode = 'mp4_round'; Radius = 16; MaxH = 144; MaxSec = 2.8; Fps = 10; MaxColors = 96; BayerScale = 5 },
        @{ File = 'anim_lir_scoreboard.gif';         Url = 'https://cdn.donmai.us/original/e6/76/e6761c584dcd78b98b615daed82ba49e.mp4'; Moods = @('ready', 'working');                Emotions = @('completed', 'celebrating', 'testing');        TargetHeight = 110; Mode = 'mp4_round'; Radius = 16; MaxH = 150; MaxSec = 2.6; Fps = 12; MaxColors = 112; BayerScale = 5 }
    )

    Write-Host "Downloading & converting $($danbooruAnimSpecs.Count) Danbooru/official animations..."
    foreach ($da in $danbooruAnimSpecs) {
        $ext = [System.IO.Path]::GetExtension($da.Url)
        $rawAnim = Join-Path $tempDir (([System.IO.Path]::GetFileNameWithoutExtension($da.File)) + $ext)
        $destGif = Join-Path $OutDir $da.File
        Invoke-CurlDownload -Url $da.Url -DestPath $rawAnim -UserAgent 'FemmePetAssetFetcher/1.0'
        $workSub = Join-Path $tempDir ('w_' + [System.IO.Path]::GetFileNameWithoutExtension($da.File))
        Invoke-AnimatedGifBuild -Spec $da -RawPath $rawAnim -OutGifPath $destGif -WorkDir $workSub
    }

    # B1. Official Villains Wiki transparent render
    Write-Host 'Downloading & preparing official Femme Soule render...'
    $renderRaw = Join-Path $tempDir 'render2.png'
    Invoke-CurlDownload -Url 'https://static.wikia.nocookie.net/villains/images/f/f2/Drunken_Goddess_Reflux_Femme_Soule_render2.png/revision/latest?format=original' -DestPath $renderRaw -Referer 'https://villains.fandom.com/' -Accept 'image/png,image/*,*/*'
    Assert-ImageHeader -Path $renderRaw
    $renderBmp = [System.Drawing.Bitmap]::new($renderRaw)
    try {
        Invoke-Cutout -SourceBmp $renderBmp -OutPath (Join-Path $OutDir 'official_render_stand.png') -MaxHeight 320 -RunBfs $false
    }
    finally {
        $renderBmp.Dispose()
    }

    if (-not (Test-Path -LiteralPath $IdleSpritePath)) {
        $prepScript = Join-Path $PSScriptRoot 'prepare-femme-sprite.ps1'
        & $prepScript -OutPath $IdleSpritePath
    }

    # B2. Official Character Design Sheet (SB 7370494, 11000x7600 by odyk)
    Write-Host 'Downloading & cropping official character sheet (SB 7370494)...'
    $sheetRaw = Join-Path $tempDir 'sb_7370494_sheet.png'
    Invoke-CurlDownload -Url 'https://safebooru.org/images/861/1a2a8111b9a206c6c6d9b72b3faf90faa9605352.png' -DestPath $sheetRaw -Referer 'https://safebooru.org/' -Accept 'image/png,image/*,*/*'
    Assert-ImageHeader -Path $sheetRaw
    $sheetBmp = [System.Drawing.Bitmap]::new($sheetRaw)
    try {
        Invoke-Cutout -SourceBmp $sheetBmp -OutPath (Join-Path $OutDir 'official_sheet_front.png') -MaxHeight 340 `
            -CropRect @{ x0 = 0.156; y0 = 0.115; x1 = 0.459; y1 = 0.946 } `
            -MaskRects @(
                @{ x0 = 0.000; y0 = 0.000; x1 = 0.078; y1 = 0.429 },
                @{ x0 = 0.000; y0 = 0.482; x1 = 0.078; y1 = 1.000 },
                @{ x0 = 0.715; y0 = 0.020; x1 = 0.768; y1 = 0.125 },
                @{ x0 = 0.768; y0 = 0.020; x1 = 1.000; y1 = 0.112 },
                @{ x0 = 0.788; y0 = 0.110; x1 = 1.000; y1 = 0.145 },
                @{ x0 = 0.922; y0 = 0.470; x1 = 1.000; y1 = 1.000 }
            ) `
            -ExtraSeeds @(@{ x = 0.61; y = 0.71 }, @{ x = 0.73; y = 0.80 }) `
            -Tolerance 18 -MaxChroma 10 -FeatherRange 36

        Invoke-Cutout -SourceBmp $sheetBmp -OutPath (Join-Path $OutDir 'official_sheet_side.png') -MaxHeight 340 `
            -CropRect @{ x0 = 0.436; y0 = 0.115; x1 = 0.795; y1 = 0.946 } `
            -MaskRects @(
                @{ x0 = 0.000; y0 = 0.000; x1 = 0.068; y1 = 0.482 },
                @{ x0 = 0.678; y0 = 0.000; x1 = 1.000; y1 = 0.355 },
                @{ x0 = 0.762; y0 = 0.350; x1 = 1.000; y1 = 0.750 }
            ) `
            -Tolerance 18 -MaxChroma 10 -FeatherRange 36

        Invoke-Cutout -SourceBmp $sheetBmp -OutPath (Join-Path $OutDir 'official_sheet_cloaked.png') -MaxHeight 260 `
            -CropRect @{ x0 = 0.682; y0 = 0.082; x1 = 0.948; y1 = 0.398 } `
            -Tolerance 18 -MaxChroma 10 -FeatherRange 36

        Invoke-Cutout -SourceBmp $sheetBmp -OutPath (Join-Path $OutDir 'official_expr_happy.png') -MaxHeight 220 `
            -CropRect @{ x0 = 0.056; y0 = 0.120; x1 = 0.176; y1 = 0.288 } `
            -Tolerance 14 -MaxChroma 8 -FeatherRange 24
        Invoke-Cutout -SourceBmp $sheetBmp -OutPath (Join-Path $OutDir 'official_expr_smug.png') -MaxHeight 220 `
            -CropRect @{ x0 = 0.056; y0 = 0.305; x1 = 0.176; y1 = 0.468 } `
            -Tolerance 14 -MaxChroma 8 -FeatherRange 24
        Invoke-Cutout -SourceBmp $sheetBmp -OutPath (Join-Path $OutDir 'official_expr_tired.png') -MaxHeight 220 `
            -CropRect @{ x0 = 0.056; y0 = 0.513; x1 = 0.176; y1 = 0.676 } `
            -Tolerance 14 -MaxChroma 8 -FeatherRange 24
        Invoke-Cutout -SourceBmp $sheetBmp -OutPath (Join-Path $OutDir 'official_expr_ecstatic.png') -MaxHeight 220 `
            -CropRect @{ x0 = 0.056; y0 = 0.700; x1 = 0.176; y1 = 0.865 } `
            -Tolerance 14 -MaxChroma 8 -FeatherRange 24
    }
    finally {
        $sheetBmp.Dispose()
    }

    # B3 & C: Single Safebooru official promos & curated chibi/fanart cutouts
    $cutouts = @(
        @{
            Id = 'official_promo_glasses'; File = 'official_promo_glasses.png'
            Url = 'https://safebooru.org/images/825/2fcddb6519a884a7487df490e84c0b5bac4a742b.jpg'
            MaxHeight = 300; BgR = 0; BgG = 0; BgB = 0; Tolerance = 20; MaxChroma = 14; FeatherRange = 32
            BorderMode = 'TopSides'; SkipBorderBoxes = @(@{ x0 = 0.0; y0 = 0.80; x1 = 0.10; y1 = 1.0 }, @{ x0 = 0.90; y0 = 0.80; x1 = 1.0; y1 = 1.0 })
            ExtraSeeds = @(@{ x = 0.26; y = 0.24 }, @{ x = 0.87; y = 0.66 })
        },
        @{
            Id = 'official_chibi_run'; File = 'official_chibi_run.png'
            Url = 'https://safebooru.org/images/4191/52efa0a3a062175a43eaead7dee2b0b62d9b4abf.jpg'
            MaxHeight = 240; BgR = 255; BgG = 255; BgB = 255; Tolerance = 26; MaxChroma = 14; FeatherRange = 46
        },
        @{
            Id = 'official_wishlist_200k'; File = 'official_wishlist_200k.png'
            Url = 'https://safebooru.org/images/59/1d03e7bfc7b98ba72bf0b4191bb7083758a8d639.png'
            MaxHeight = 280; BgR = 14; BgG = 14; BgB = 14; Tolerance = 22; MaxChroma = 12; FeatherRange = 28
            CropRect = @{ x0 = 0.405; y0 = 0.0; x1 = 1.0; y1 = 1.0 }
            MaskR = 14; MaskG = 14; MaskB = 14
            MaskRects = @(
                @{ x0 = 0.000; y0 = 0.000; x1 = 0.250; y1 = 0.260 },
                @{ x0 = 0.250; y0 = 0.150; x1 = 0.360; y1 = 0.240 },
                @{ x0 = 0.000; y0 = 0.250; x1 = 0.130; y1 = 0.560 },
                @{ x0 = 0.000; y0 = 0.555; x1 = 0.082; y1 = 0.610 },
                @{ x0 = 0.000; y0 = 0.610; x1 = 0.064; y1 = 0.650 },
                @{ x0 = 0.000; y0 = 0.648; x1 = 0.032; y1 = 0.668 },
                @{ x0 = 0.000; y0 = 0.710; x1 = 0.062; y1 = 0.730 },
                @{ x0 = 0.000; y0 = 0.730; x1 = 0.045; y1 = 0.755 },
                @{ x0 = 0.000; y0 = 0.755; x1 = 0.025; y1 = 0.840 },
                @{ x0 = 0.000; y0 = 0.835; x1 = 0.156; y1 = 0.905 },
                @{ x0 = 0.910; y0 = 0.000; x1 = 1.000; y1 = 0.480 },
                @{ x0 = 0.820; y0 = 0.850; x1 = 1.000; y1 = 0.960 }
            )
            BorderMode = 'Custom'; SkipBorderBoxes = @(@{ x0 = 0.44; y0 = 0.0; x1 = 0.56; y1 = 0.05 }, @{ x0 = 0.92; y0 = 0.85; x1 = 1.0; y1 = 1.0 })
            ExtraSeeds = @(@{ x = 0.02; y = 0.02 }, @{ x = 0.96; y = 0.02 })
        },
        @{
            Id = 'official_wishlist_1m'; File = 'official_wishlist_1m.png'
            Url = 'https://safebooru.org/images/606/e23f2e7cd21b4d1c3eb8bdfe9bf83cfc33c2e074.jpg'
            MaxHeight = 300; BgR = 251; BgG = 249; BgB = 250; Tolerance = 28; MaxChroma = 14; FeatherRange = 46
            MaskR = 251; MaskG = 249; MaskB = 250
            MaskRects = @(
                @{ x0 = 0.555; y0 = 0.025; x1 = 0.975; y1 = 0.295 },
                @{ x0 = 0.020; y0 = 0.805; x1 = 0.432; y1 = 0.955 },
                @{ x0 = 0.430; y0 = 0.825; x1 = 0.451; y1 = 0.920 }
            )
            ExtraSeeds = @(@{ x = 0.56; y = 0.86 }, @{ x = 0.70; y = 0.90 })
        },
        @{
            Id = 'chibi_fgd_cheer'; File = 'chibi_fgd_cheer.png'
            Url = 'https://safebooru.org/images/1115/cf2e35bf4a0c948c7aee70e73fa6b53230b250cf.png'
            MaxHeight = 230; BgR = 255; BgG = 255; BgB = 255; Tolerance = 20; MaxChroma = 12; FeatherRange = 40
            MaskRects = @(@{ x0 = 0.0; y0 = 0.925; x1 = 0.200; y1 = 1.000 })
        },
        @{
            Id = 'chibi_ninia_wave'; File = 'chibi_ninia_wave.png'
            Url = 'https://safebooru.org/images/4191/3ba586e683fa902a68d2aeb584942f78073f7454.jpg'
            MaxHeight = 230; BgR = 255; BgG = 255; BgB = 255; Tolerance = 24; MaxChroma = 12; FeatherRange = 42
            ExtraSeeds = @(@{ x = 0.24; y = 0.60 })
        },
        @{
            Id = 'chibi_shitace_darling'; File = 'chibi_shitace_darling.png'
            Url = 'https://safebooru.org/images/3935/4ef3ca415c781a935dcc92cdb94cdd6a09ffdc8e.jpg'
            MaxHeight = 220; BgR = 255; BgG = 255; BgB = 255; Tolerance = 26; MaxChroma = 14; FeatherRange = 44
            CropRect = @{ x0 = 0.388; y0 = 0.0; x1 = 1.0; y1 = 1.0 }
            MaskRects = @(@{ x0 = 0.0; y0 = 0.545; x1 = 0.032; y1 = 0.630 })
        },
        @{
            Id = 'chibi_soru_curious'; File = 'chibi_soru_curious.png'
            Url = 'https://safebooru.org/images/96/dbb2e2c6d8e97cf505f22b5d0257a0c487583d1a.jpg'
            MaxHeight = 260; BgR = 255; BgG = 255; BgB = 255; Tolerance = 24; MaxChroma = 12; FeatherRange = 42
            ExtraSeeds = @(@{ x = 0.31; y = 0.46 }, @{ x = 0.69; y = 0.54 })
        },
        @{
            Id = 'fanart_zhuti_pointing'; File = 'fanart_zhuti_pointing.png'
            Url = 'https://safebooru.org/images/96/42a8d00e44ea2986843fd53fb4ad28d78bc3eb24.png'
            MaxHeight = 320; BgR = 255; BgG = 255; BgB = 255; Tolerance = 22; MaxChroma = 12; FeatherRange = 40
            MaskRects = @(
                @{ x0 = 0.695; y0 = 0.675; x1 = 0.775; y1 = 0.780 },
                @{ x0 = 0.810; y0 = 0.955; x1 = 1.000; y1 = 1.000 }
            )
            ExtraSeeds = @(@{ x = 0.17; y = 0.355 })
        },
        @{
            Id = 'chibi_seiko_leap'; File = 'chibi_seiko_leap.png'
            Url = 'https://safebooru.org/images/96/a3f15daa1fdedffa38d885a0095378380fc49d0d.jpg'
            MaxHeight = 260; BgR = 254; BgG = 253; BgB = 251; Tolerance = 24; MaxChroma = 14; FeatherRange = 40
        },
        @{
            Id = 'fanart_minji_fullbody'; File = 'fanart_minji_fullbody.png'
            Url = 'https://safebooru.org/images/96/8b618329c7d1445d80230def7a8b6f1685394916.jpg'
            MaxHeight = 340; BgR = 234; BgG = 234; BgB = 234; Tolerance = 26; MaxChroma = 12; FeatherRange = 42
            ExtraSeeds = @(@{ x = 0.25; y = 0.36 }, @{ x = 0.55; y = 0.66 })
        },
        @{
            Id = 'fanart_rk1z11_pour'; File = 'fanart_rk1z11_pour.png'
            Url = 'https://safebooru.org/images/4191/bd2421fdb75aec05fc18557ad3a8519d01538e62.jpg'
            MaxHeight = 300; BgR = 255; BgG = 255; BgB = 255; Tolerance = 26; MaxChroma = 14; FeatherRange = 44
            ExtraSeeds = @(@{ x = 0.65; y = 0.44 })
        },
        @{
            Id = 'fanart_rednote_spill'; File = 'fanart_rednote_spill.png'
            Url = 'https://safebooru.org/images/4191/aa35c17244201178ece19bd1b49484f763930b1c.png'
            MaxHeight = 320; BgR = 255; BgG = 255; BgB = 255; Tolerance = 22; MaxChroma = 12; FeatherRange = 40
            ExtraSeeds = @(@{ x = 0.25; y = 0.36 }, @{ x = 0.27; y = 0.32 }, @{ x = 0.69; y = 0.35 }, @{ x = 0.72; y = 0.39 }, @{ x = 0.75; y = 0.25 })
        },
        @{
            Id = 'fanart_ekrix_rest'; File = 'fanart_ekrix_rest.png'
            Url = 'https://safebooru.org/images/4191/c3ec5f5d4ffa37bd89d1cbf00869e431d7d86b8a.png'
            MaxHeight = 240; BgR = 255; BgG = 255; BgB = 255; Tolerance = 22; MaxChroma = 12; FeatherRange = 38
        },
        @{
            Id = 'fanart_osonon_wink'; File = 'fanart_osonon_wink.png'
            Url = 'https://safebooru.org/images/3935/b25014801222502207643e2e7cb2e4ffcaeb7c9c.png'
            MaxHeight = 260; BgR = 255; BgG = 255; BgB = 255; Tolerance = 20; MaxChroma = 12; FeatherRange = 38
        },
        @{
            Id = 'fanart_koko_floating'; File = 'fanart_koko_floating.png'
            Url = 'https://safebooru.org/images/3935/ded57acee004ad19b6e2433639e8b2b3edb31fe2.jpg'
            MaxHeight = 280; BgR = 255; BgG = 255; BgB = 255; Tolerance = 24; MaxChroma = 14; FeatherRange = 42
            ExtraSeeds = @(@{ x = 0.75; y = 0.35 }, @{ x = 0.56; y = 0.31 }, @{ x = 0.14; y = 0.59 })
        },
        @{
            Id = 'fanart_isotwen_heart'; File = 'fanart_isotwen_heart.png'
            Url = 'https://safebooru.org/images/4191/41c8d7e228185e9cb6e78d013b5c2c31f2350441.jpg'
            MaxHeight = 280; BgR = 255; BgG = 255; BgB = 255; Tolerance = 24; MaxChroma = 14; FeatherRange = 42
            MaskRects = @(
                @{ x0 = 0.000; y0 = 0.000; x1 = 0.055; y1 = 0.045 },
                @{ x0 = 0.700; y0 = 0.140; x1 = 0.925; y1 = 0.228 }
            )
        }
    )

    Write-Host 'Downloading & processing curated official/chibi/fanart cutouts...'
    foreach ($item in $cutouts) {
        $rawPath = Join-Path $tempDir "$($item.Id)_raw"
        Invoke-CurlDownload -Url $item.Url -DestPath $rawPath -Referer 'https://safebooru.org/' -Accept 'image/png,image/jpeg,image/*,*/*'
        Assert-ImageHeader -Path $rawPath
        $bmp = [System.Drawing.Bitmap]::new($rawPath)
        try {
            $cropRect = if ($item.ContainsKey('CropRect')) { $item.CropRect } else { $null }
            $maskRects = if ($item.ContainsKey('MaskRects') -and $null -ne $item.MaskRects) { @($item.MaskRects) } else { @() }
            $maskR = if ($item.ContainsKey('MaskR')) { $item.MaskR } else { 255 }
            $maskG = if ($item.ContainsKey('MaskG')) { $item.MaskG } else { 255 }
            $maskB = if ($item.ContainsKey('MaskB')) { $item.MaskB } else { 255 }
            $borderMode = if ($item.ContainsKey('BorderMode')) { $item.BorderMode } else { 'All' }
            $extraSeeds = if ($item.ContainsKey('ExtraSeeds') -and $null -ne $item.ExtraSeeds) { @($item.ExtraSeeds) } else { @() }
            $skipBoxes = if ($item.ContainsKey('SkipBorderBoxes') -and $null -ne $item.SkipBorderBoxes) { @($item.SkipBorderBoxes) } else { @() }

            Invoke-Cutout -SourceBmp $bmp -OutPath (Join-Path $OutDir $item.File) `
                -MaxHeight $item.MaxHeight -CropRect $cropRect `
                -MaskRects $maskRects -MaskR $maskR -MaskG $maskG -MaskB $maskB `
                -RunBfs $true -BgR $item.BgR -BgG $item.BgG -BgB $item.BgB `
                -Tolerance $item.Tolerance -MaxChroma $item.MaxChroma -FeatherRange $item.FeatherRange `
                -BorderMode $borderMode -ExtraSeeds $extraSeeds -SkipBorderBoxes $skipBoxes
        }
        finally {
            $bmp.Dispose()
        }
    }

    # Group 3: 14 New Curated Expressive / Pinup Cutouts (processed via FemmeImgProc.RemoveBackgroundBfs)
    $bfsCutoutSpecs = @(
        @{
            File = 'cut_vermin_jacket.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/66/8a/668ae71380e0cce0c286e3c08c238155.jpg'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(); Tol = 32; Feather = 2; MaxH = 280; SeedBlack = $false; OnlyBg = $true
            Moods = @('ready', 'working', 'idle'); Emotions = @('celebrating', 'thinking', 'ready'); TargetHeight = 134
        },
        @{
            File = 'cut_fenmao_lean.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/4f/35/4f35f22604e2ef99dfff84023293cc9a.jpg'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(); Tol = 32; Feather = 2; MaxH = 280; SeedBlack = $false; OnlyBg = $true
            Moods = @('ready', 'idle'); Emotions = @('greet', 'celebrating', 'ready'); TargetHeight = 128
        },
        @{
            File = 'cut_fenmao_chibi_mini.png'; Style = 'chibi'; Url = 'https://cdn.donmai.us/original/9a/c9/9ac98c543d7d14a75f718592680e06a3.jpg'
            Crop = @(0.0, 0.0, 0.535, 1.0)
            Masks = @(
                @{ x0 = 0.700; y0 = 0.000; x1 = 1.000; y1 = 0.240 },
                @{ x0 = 0.905; y0 = 0.370; x1 = 1.000; y1 = 0.520 },
                @{ x0 = 0.945; y0 = 0.520; x1 = 1.000; y1 = 0.580 },
                @{ x0 = 0.835; y0 = 0.820; x1 = 1.000; y1 = 1.000 }
            )
            Seeds = @(); Tol = 32; Feather = 2; MaxH = 260; SeedBlack = $false; OnlyBg = $true
            Moods = @('ready', 'idle', 'needs_input'); Emotions = @('celebrating', 'greet'); TargetHeight = 104
        },
        @{
            File = 'cut_fenmao_tall_pour.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/9a/c9/9ac98c543d7d14a75f718592680e06a3.jpg'
            Crop = @(0.365, 0.0, 1.0, 1.0)
            Masks = @(
                @{ x0 = 0.000; y0 = 0.220; x1 = 0.178; y1 = 0.420 },
                @{ x0 = 0.000; y0 = 0.420; x1 = 0.187; y1 = 0.520 },
                @{ x0 = 0.000; y0 = 0.520; x1 = 0.228; y1 = 0.580 },
                @{ x0 = 0.000; y0 = 0.580; x1 = 0.283; y1 = 0.770 },
                @{ x0 = 0.000; y0 = 0.770; x1 = 0.118; y1 = 1.000 }
            )
            Seeds = @(); Tol = 32; Feather = 2; MaxH = 320; SeedBlack = $false; OnlyBg = $true
            Moods = @('walk', 'working'); Emotions = @('walk', 'coding', 'executing'); TargetHeight = 148
        },
        @{
            File = 'cut_matsuda_sit.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/f8/08/f80884afbf9c8c014aa8b7280121270c.jpg'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(@{ x = 0.77; y = 0.42 }, @{ x = 0.17; y = 0.60 }); Tol = 32; Feather = 2; MaxH = 320; SeedBlack = $false; OnlyBg = $true
            Moods = @('idle', 'sleeping', 'ready'); Emotions = @('idle', 'resting', 'ready'); TargetHeight = 134
        },
        @{
            File = 'cut_rina_ecstatic_glow.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/07/54/0754c521734dc88d649e09b6e6e91399.jpg'
            Crop = @(0.0, 0.0, 0.996, 0.996); Masks = @(@{ x0 = 0.880; y0 = 0.920; x1 = 1.000; y1 = 1.000 }); Seeds = @(); Tol = 32; Feather = 2; MaxH = 280; SeedBlack = $false; OnlyBg = $true
            Moods = @('ready', 'working'); Emotions = @('celebrating', 'completed', 'greet'); TargetHeight = 134
        },
        @{
            File = 'cut_taiyang_pinup.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/de/31/de31e9558629b8a5c2c00411cc367c64.png'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(@{ x = 0.16; y = 0.48 }, @{ x = 0.96; y = 0.94 }); Tol = 24; Feather = 2; MaxH = 320; SeedBlack = $true; OnlyBg = $false
            Moods = @('idle', 'ready', 'working'); Emotions = @('ready', 'executing', 'celebrating'); TargetHeight = 142
        },
        @{
            File = 'cut_seion_stare.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/72/18/7218a063b4beba5975140b101303f5d2.jpg'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(@{ x = 0.81; y = 0.19 }, @{ x = 0.42; y = 0.96 }, @{ x = 0.03; y = 0.92 }); Tol = 28; Feather = 2; MaxH = 260; SeedBlack = $false; OnlyBg = $false
            Moods = @('working', 'needs_input', 'blocked'); Emotions = @('searching', 'thinking', 'needs_input'); TargetHeight = 128
        },
        @{
            File = 'cut_taiyaki_kneel.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/a1/ae/a1ae23d92e87e16eca15b3466267fcf4.jpg'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(@{ x = 0.17; y = 0.50 }); Tol = 32; Feather = 2; MaxH = 320; SeedBlack = $false; OnlyBg = $true
            Moods = @('idle', 'ready'); Emotions = @('idle', 'ready', 'greet'); TargetHeight = 144
        },
        @{
            File = 'cut_masoq_contract.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/bb/a0/bba0b01d16ed2c1c52e87c91de3121eb.jpg'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(); Tol = 32; Feather = 2; MaxH = 320; SeedBlack = $false; OnlyBg = $true
            Moods = @('needs_input', 'working'); Emotions = @('planning', 'needs_input', 'verifying'); TargetHeight = 140
        },
        @{
            File = 'cut_m4k3inu_sit.png'; Style = 'fanart'; Url = 'https://cdn.donmai.us/original/1d/d4/1dd4fc4637b88111044be0df23968f45.jpg'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(); Tol = 45; Feather = 2; MaxH = 320; SeedBlack = $false; OnlyBg = $true
            Moods = @('working', 'blocked'); Emotions = @('coding', 'blocked', 'thinking'); TargetHeight = 136
        },
        @{
            File = 'cut_wanikoro_yandere.png'; Style = 'fanart'; Url = 'https://safebooru.org/images/96/f5ee02cc43d8f8554988a9f52f0a52fda132f4de.png'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(); Tol = 42; Feather = 2; MaxH = 260; SeedBlack = $false; OnlyBg = $true
            Moods = @('working', 'needs_input', 'blocked'); Emotions = @('thinking', 'planning', 'needs_input'); TargetHeight = 128
        },
        @{
            File = 'cut_shifusart_manic.png'; Style = 'fanart'; Url = 'https://safebooru.org/images/96/b640561c2040a16944f6c354286b79839099a4a7.jpg'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(@{ x0 = 0.000; y0 = 0.000; x1 = 0.180; y1 = 0.180 }); Seeds = @(@{ x = 0.08; y = 0.54 }, @{ x = 0.94; y = 0.50 }); Tol = 34; Feather = 2; MaxH = 260; SeedBlack = $false; OnlyBg = $true
            Moods = @('working', 'needs_input'); Emotions = @('thinking', 'executing', 'searching'); TargetHeight = 124
        },
        @{
            File = 'cut_spilled_bottle.png'; Style = 'fanart'; Url = 'https://safebooru.org/images/4191/ab6de9e5ed93c3b17e1193d46d7e152ab9a2a49e.png'
            Crop = @(0.0, 0.0, 1.0, 1.0); Masks = @(); Seeds = @(); Tol = 32; Feather = 2; MaxH = 320; SeedBlack = $false; OnlyBg = $true
            Moods = @('idle', 'ready', 'sleeping'); Emotions = @('resting', 'ready', 'greet'); TargetHeight = 140
        }
    )

    Write-Host "Downloading & processing $($bfsCutoutSpecs.Count) curated expressive/pinup cutouts..."
    $urlRawCache = @{}
    foreach ($item in $bfsCutoutSpecs) {
        if ($urlRawCache.ContainsKey($item.Url)) {
            $rawPath = $urlRawCache[$item.Url]
        }
        else {
            $rawPath = Join-Path $tempDir ("bfs_" + [System.IO.Path]::GetFileNameWithoutExtension($item.File) + "_raw")
            if ($item.Url -like '*safebooru.org*') {
                Invoke-CurlDownload -Url $item.Url -DestPath $rawPath -Referer 'https://safebooru.org/' -Accept 'image/png,image/jpeg,image/*,*/*'
            }
            else {
                Invoke-CurlDownload -Url $item.Url -DestPath $rawPath -UserAgent 'FemmePetAssetFetcher/1.0' -Accept 'image/png,image/jpeg,image/*,*/*'
            }
            Assert-ImageHeader -Path $rawPath
            $urlRawCache[$item.Url] = $rawPath
        }

        $mList = [System.Collections.Generic.List[FemmeImgProc+RectD]]::new()
        foreach ($m in @($item.Masks)) {
            if ($null -ne $m) {
                $mList.Add([FemmeImgProc+RectD]::new($m.x0, $m.y0, $m.x1, $m.y1))
            }
        }
        $sList = [System.Collections.Generic.List[FemmeImgProc+PointD]]::new()
        foreach ($pt in @($item.Seeds)) {
            if ($null -ne $pt) {
                $sList.Add([FemmeImgProc+PointD]::new($pt.x, $pt.y))
            }
        }
        $outCut = Join-Path $OutDir $item.File
        [FemmeImgProc]::RemoveBackgroundBfs(
            $rawPath, $outCut,
            $item.Crop[0], $item.Crop[1], $item.Crop[2], $item.Crop[3],
            $mList.ToArray(), $sList.ToArray(),
            $item.Tol, $item.Feather, $item.MaxH,
            $item.SeedBlack, $item.OnlyBg, $false
        )
    }

    # Build manifest.json
    $clips = [System.Collections.Generic.List[object]]::new()

    foreach ($g in $sevenTvSpecs) {
        $id = [System.IO.Path]::GetFileNameWithoutExtension($g.File)
        $clips.Add([ordered]@{
            id           = $id
            style        = 'animated'
            moods        = @($g.Moods)
            emotions     = @($g.Emotions)
            type         = 'gif'
            files        = @($g.File)
            frameMs      = 90
            targetHeight = $g.TargetHeight
        })
    }

    foreach ($da in $danbooruAnimSpecs) {
        $id = [System.IO.Path]::GetFileNameWithoutExtension($da.File)
        $clips.Add([ordered]@{
            id           = $id
            style        = 'animated'
            moods        = @($da.Moods)
            emotions     = @($da.Emotions)
            type         = 'gif'
            files        = @($da.File)
            frameMs      = 90
            targetHeight = $da.TargetHeight
        })
    }

    $staticClips = @(
        [ordered]@{ id = 'official_render_stand';  style = 'official'; moods = @('idle', 'ready');                                                  emotions = @('idle', 'ready', 'greet');                type = 'frames'; files = @('official_render_stand.png');  frameMs = 500; targetHeight = 148 },
        [ordered]@{ id = 'official_sheet_front';   style = 'official'; moods = @('idle', 'ready');                                                  emotions = @('idle', 'ready', 'greet');                type = 'frames'; files = @('official_sheet_front.png');   frameMs = 500; targetHeight = 148 },
        [ordered]@{ id = 'official_sheet_side';    style = 'official'; moods = @('walk', 'working', 'action');                                      emotions = @('walk', 'searching', 'executing');        type = 'frames'; files = @('official_sheet_side.png');    frameMs = 500; targetHeight = 148 },
        [ordered]@{ id = 'official_sheet_cloaked'; style = 'official'; moods = @('working', 'needs_input', 'background', 'thinking', 'command');    emotions = @('thinking', 'planning');                  type = 'frames'; files = @('official_sheet_cloaked.png'); frameMs = 500; targetHeight = 124 },
        [ordered]@{ id = 'official_expr_happy';    style = 'official'; moods = @('ready', 'happy', 'celebrate');                                    emotions = @('celebrating', 'completed', 'greet');     type = 'frames'; files = @('official_expr_happy.png');    frameMs = 500; targetHeight = 96  },
        [ordered]@{ id = 'official_expr_smug';     style = 'official'; moods = @('working', 'ready', 'idle', 'thinking');                           emotions = @('thinking', 'planning', 'ready');         type = 'frames'; files = @('official_expr_smug.png');     frameMs = 500; targetHeight = 96  },
        [ordered]@{ id = 'official_expr_tired';    style = 'official'; moods = @('sleeping', 'idle', 'blocked', 'sleep');                           emotions = @('resting', 'sleep', 'blocked');           type = 'frames'; files = @('official_expr_tired.png');    frameMs = 500; targetHeight = 96  },
        [ordered]@{ id = 'official_expr_ecstatic'; style = 'official'; moods = @('ready', 'celebrate', 'happy');                                    emotions = @('celebrating', 'completed');              type = 'frames'; files = @('official_expr_ecstatic.png'); frameMs = 500; targetHeight = 96  },
        [ordered]@{ id = 'official_promo_glasses'; style = 'official'; moods = @('working', 'ready', 'action', 'celebrate');                        emotions = @('executing', 'celebrating', 'ready');     type = 'frames'; files = @('official_promo_glasses.png'); frameMs = 500; targetHeight = 136 },
        [ordered]@{ id = 'official_chibi_run';     style = 'chibi';    moods = @('walk', 'working', 'action', 'coding');                            emotions = @('walk', 'coding', 'searching', 'executing'); type = 'frames'; files = @('official_chibi_run.png'); frameMs = 500; targetHeight = 104 },
        [ordered]@{ id = 'official_wishlist_200k'; style = 'official'; moods = @('needs_input', 'ready', 'working', 'alert', 'search', 'celebrate'); emotions = @('searching', 'verifying', 'celebrating'); type = 'frames'; files = @('official_wishlist_200k.png'); frameMs = 500; targetHeight = 128 },
        [ordered]@{ id = 'official_wishlist_1m';   style = 'official'; moods = @('ready', 'celebrate', 'happy');                                    emotions = @('celebrating', 'completed');              type = 'frames'; files = @('official_wishlist_1m.png');   frameMs = 500; targetHeight = 132 },
        [ordered]@{ id = 'chibi_fgd_cheer';        style = 'chibi';    moods = @('ready', 'celebrate', 'happy');                                    emotions = @('celebrating', 'completed', 'greet');     type = 'frames'; files = @('chibi_fgd_cheer.png');        frameMs = 500; targetHeight = 102 },
        [ordered]@{ id = 'chibi_ninia_wave';       style = 'chibi';    moods = @('needs_input', 'ready', 'idle', 'command', 'happy');               emotions = @('needs_input', 'greet', 'ready');         type = 'frames'; files = @('chibi_ninia_wave.png');       frameMs = 500; targetHeight = 104 },
        [ordered]@{ id = 'chibi_shitace_darling';  style = 'chibi';    moods = @('idle', 'ready', 'happy', 'celebrate');                            emotions = @('celebrating', 'greet', 'idle');          type = 'frames'; files = @('chibi_shitace_darling.png');  frameMs = 500; targetHeight = 98  },
        [ordered]@{ id = 'chibi_soru_curious';     style = 'fanart';   moods = @('working', 'needs_input', 'thinking', 'search', 'command');        emotions = @('thinking', 'searching', 'needs_input');  type = 'frames'; files = @('chibi_soru_curious.png');     frameMs = 500; targetHeight = 124 },
        [ordered]@{ id = 'fanart_zhuti_pointing';  style = 'fanart';   moods = @('working', 'needs_input', 'ready', 'action', 'command', 'celebrate'); emotions = @('executing', 'needs_input', 'celebrating'); type = 'frames'; files = @('fanart_zhuti_pointing.png'); frameMs = 500; targetHeight = 136 },
        [ordered]@{ id = 'chibi_seiko_leap';       style = 'chibi';    moods = @('ready', 'working', 'celebrate', 'action');                        emotions = @('celebrating', 'executing');              type = 'frames'; files = @('chibi_seiko_leap.png');       frameMs = 500; targetHeight = 128 },
        [ordered]@{ id = 'fanart_minji_fullbody';  style = 'fanart';   moods = @('idle', 'walk', 'ready');                                          emotions = @('idle', 'walk', 'ready');                 type = 'frames'; files = @('fanart_minji_fullbody.png');  frameMs = 500; targetHeight = 148 },
        [ordered]@{ id = 'fanart_rk1z11_pour';     style = 'fanart';   moods = @('working', 'action', 'coding');                                    emotions = @('coding', 'executing', 'testing');        type = 'frames'; files = @('fanart_rk1z11_pour.png');     frameMs = 500; targetHeight = 136 },
        [ordered]@{ id = 'fanart_rednote_spill';   style = 'fanart';   moods = @('walk', 'idle', 'ready');                                          emotions = @('walk', 'idle', 'ready');                 type = 'frames'; files = @('fanart_rednote_spill.png');   frameMs = 500; targetHeight = 146 },
        [ordered]@{ id = 'fanart_ekrix_rest';      style = 'fanart';   moods = @('sleeping', 'idle', 'background', 'sleep');                        emotions = @('resting', 'sleep', 'background');        type = 'frames'; files = @('fanart_ekrix_rest.png');      frameMs = 500; targetHeight = 112 },
        [ordered]@{ id = 'fanart_osonon_wink';     style = 'fanart';   moods = @('idle', 'ready', 'happy');                                         emotions = @('idle', 'greet', 'ready');                type = 'frames'; files = @('fanart_osonon_wink.png');     frameMs = 500; targetHeight = 124 },
        [ordered]@{ id = 'fanart_koko_floating';   style = 'fanart';   moods = @('working', 'ready', 'action', 'coding', 'celebrate');              emotions = @('coding', 'executing', 'celebrating');    type = 'frames'; files = @('fanart_koko_floating.png');   frameMs = 500; targetHeight = 130 },
        [ordered]@{ id = 'fanart_isotwen_heart';   style = 'fanart';   moods = @('ready', 'happy', 'celebrate');                                    emotions = @('celebrating', 'completed', 'greet');     type = 'frames'; files = @('fanart_isotwen_heart.png');   frameMs = 500; targetHeight = 126 }
    )

    foreach ($sc in $staticClips) {
        $clips.Add($sc)
    }

    foreach ($item in $bfsCutoutSpecs) {
        $id = [System.IO.Path]::GetFileNameWithoutExtension($item.File)
        $clips.Add([ordered]@{
            id           = $id
            style        = $item.Style
            moods        = @($item.Moods)
            emotions     = @($item.Emotions)
            type         = 'frames'
            files        = @($item.File)
            frameMs      = 500
            targetHeight = $item.TargetHeight
        })
    }

    foreach ($clip in $clips) {
        if ($clip.files.Count -eq 0) {
            throw "Clip '$($clip.id)' has no files."
        }
        foreach ($f in $clip.files) {
            $fp = Join-Path $OutDir $f
            if (-not (Test-Path -LiteralPath $fp)) {
                throw "Missing clip file '$fp' for clip '$($clip.id)'"
            }
            if ((Get-Item -LiteralPath $fp).Length -le 0) {
                throw "Empty clip file '$fp' for clip '$($clip.id)'"
            }
        }
    }

    $manifest = [ordered]@{ clips = @($clips) }
    $manifestPath = Join-Path $OutDir 'manifest.json'
    $json = $manifest | ConvertTo-Json -Depth 5
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($manifestPath, $json, $utf8NoBom)

    Write-Host "Femme Soule animation pack ready: $manifestPath ($($clips.Count) clips)"
}
finally {
    if (Test-Path -LiteralPath $tempDir) {
        Remove-Item -LiteralPath $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ((Test-Path -LiteralPath $tempBuildRoot) -and (@(Get-ChildItem -LiteralPath $tempBuildRoot -Force -ErrorAction SilentlyContinue).Count -eq 0)) {
        Remove-Item -LiteralPath $tempBuildRoot -Force -ErrorAction SilentlyContinue
    }
}
