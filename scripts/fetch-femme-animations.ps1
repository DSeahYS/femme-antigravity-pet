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

function Invoke-CurlDownload {
    param(
        [Parameter(Mandatory = $true)][string]$Url,
        [Parameter(Mandatory = $true)][string]$DestPath,
        [string]$Referer = '',
        [string]$Accept = '*/*'
    )

    $args = @('-sL', '--fail', '-A', 'Mozilla/5.0', '-H', "Accept: $Accept")
    if ($Referer) {
        $args += @('-e', $Referer)
    }
    $args += @($Url, '-o', $DestPath)

    & curl.exe @args
    if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $DestPath)) {
        throw "Failed to download $Url (exit code $LASTEXITCODE)"
    }
    if ((Get-Item -LiteralPath $DestPath).Length -le 0) {
        throw "Downloaded empty file from $Url"
    }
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

$tempDir = Join-Path ([System.IO.Path]::GetTempPath()) ('femme-anim-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $tempDir -Force | Out-Null

try {
    # A. 17 Verified 7TV Transparent Animated GIFs (4x.gif)
    $sevenTvSpecs = @(
        @{ File = '7tv_femme_dance1.gif';       Id = '01M9D2HT5SE83KAT8EB1JV0GCN'; Moods = @('celebrate', 'happy', 'command'); Emotions = @('completed', 'celebrating');                TargetHeight = 96  },
        @{ File = '7tv_femme_dance.gif';        Id = '01M9D1TTTBWEWX9TNS3N1BEX9E'; Moods = @('action', 'coding', 'celebrate'); Emotions = @('coding', 'executing');                   TargetHeight = 96  },
        @{ File = '7tv_femme_wide_dance.gif';   Id = '01M9EE0QZ1CDV0NEGTSS17QTTM'; Moods = @('celebrate', 'action');           Emotions = @('celebrating', 'completed');                TargetHeight = 96  },
        @{ File = '7tv_femme_jam.gif';          Id = '01M9CMFWZJY23DWEV17XYPETWF'; Moods = @('action', 'coding');              Emotions = @('coding', 'executing', 'testing');        TargetHeight = 96  },
        @{ File = '7tv_femme_smug_sway.gif';    Id = '01M9D2PMA7CH1R2YCFW1BJYD6V'; Moods = @('idle', 'ready', 'sleep');        Emotions = @('idle', 'resting', 'ready');               TargetHeight = 96  },
        @{ File = '7tv_femme_vibe_guns.gif';    Id = '01M9E9DQMR4FMRR2QSABPVBR3Q'; Moods = @('happy', 'celebrate', 'idle');    Emotions = @('completed', 'greet', 'ready');            TargetHeight = 96  },
        @{ File = '7tv_femme_vibe_calm.gif';    Id = '01M9E9EY8G2M6WP3DY2MJG6HXS'; Moods = @('idle', 'ready', 'sleep');        Emotions = @('idle', 'ready', 'resting');               TargetHeight = 96  },
        @{ File = '7tv_femme_shocked.gif';      Id = '01M9E9GSH26J4ZMZZTDDHNNC3B'; Moods = @('search', 'command', 'alert');    Emotions = @('searching', 'verifying', 'needs_input');  TargetHeight = 96  },
        @{ File = '7tv_femme_vibe_fast.gif';    Id = '01M9EAS05BX39C3MBYBXYTCVFA'; Moods = @('action', 'coding');              Emotions = @('coding', 'building', 'executing');       TargetHeight = 96  },
        @{ File = '7tv_femme_cheers.gif';       Id = '01M9E9W8254DH85TWG9MX86RV1'; Moods = @('idle', 'ready', 'happy');        Emotions = @('ready', 'idle', 'resting');               TargetHeight = 96  },
        @{ File = '7tv_femme_cheers_close.gif'; Id = '01M9E9XG02B8RK981B3KBVYA1R'; Moods = @('celebrate', 'happy');            Emotions = @('completed', 'celebrating', 'greet');       TargetHeight = 96  },
        @{ File = '7tv_femme_puke.gif';         Id = '01M9E9YJ1M2SZ9TDYSR5TQWHC7'; Moods = @('error', 'alert');                Emotions = @('error', 'blocked');                      TargetHeight = 96  },
        @{ File = '7tv_femme_deception.gif';    Id = '01M9D5EAMSNZ7Y9010616J635Z'; Moods = @('thinking', 'command');           Emotions = @('thinking', 'planning', 'needs_input');   TargetHeight = 96  },
        @{ File = '7tv_femme_sing.gif';         Id = '01M9D2M6ECW8Q605MHN9W7B874'; Moods = @('idle', 'sleep', 'ready');        Emotions = @('idle', 'resting', 'background');          TargetHeight = 96  },
        @{ File = '7tv_femme_scheme_point.gif'; Id = '01M9D33WDDNQXY214QVC9AQPM0'; Moods = @('thinking', 'action');            Emotions = @('thinking', 'planning', 'executing');     TargetHeight = 96  },
        @{ File = '7tv_femme_jam_head.gif';     Id = '01M9GHX0E8J2TN31PYBG46RHWQ'; Moods = @('action', 'coding');              Emotions = @('coding', 'debugging', 'testing');        TargetHeight = 96  },
        @{ File = '7tv_femme_bounce.gif';       Id = '01M9GMF76J0CCW8RKA7MQM3V0C'; Moods = @('walk', 'celebrate', 'action');   Emotions = @('walk', 'executing', 'celebrating');      TargetHeight = 104 }
    )

    Write-Host 'Downloading 17 7TV Femme Soule animated GIFs...'
    foreach ($g in $sevenTvSpecs) {
        $dest = Join-Path $OutDir $g.File
        $url = "https://cdn.7tv.app/emote/$($g.Id)/4x.gif"
        Invoke-CurlDownload -Url $url -DestPath $dest -Accept 'image/gif,*/*'
        Assert-GifHeader -Path $dest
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

    $staticClips = @(
        [ordered]@{ id = 'official_render_stand';  style = 'official'; moods = @('idle', 'ready');                 emotions = @('idle', 'ready', 'greet');               type = 'frames'; files = @('official_render_stand.png');  frameMs = 500; targetHeight = 148 },
        [ordered]@{ id = 'official_sheet_front';   style = 'official'; moods = @('idle', 'ready');                 emotions = @('idle', 'ready', 'greet');               type = 'frames'; files = @('official_sheet_front.png');   frameMs = 500; targetHeight = 148 },
        [ordered]@{ id = 'official_sheet_side';    style = 'official'; moods = @('walk', 'action');                emotions = @('walk', 'searching', 'executing');       type = 'frames'; files = @('official_sheet_side.png');    frameMs = 500; targetHeight = 148 },
        [ordered]@{ id = 'official_sheet_cloaked'; style = 'official'; moods = @('thinking', 'command');           emotions = @('thinking', 'planning');                 type = 'frames'; files = @('official_sheet_cloaked.png'); frameMs = 500; targetHeight = 124 },
        [ordered]@{ id = 'official_expr_happy';    style = 'official'; moods = @('happy', 'celebrate');            emotions = @('celebrating', 'completed', 'greet');    type = 'frames'; files = @('official_expr_happy.png');    frameMs = 500; targetHeight = 96  },
        [ordered]@{ id = 'official_expr_smug';     style = 'official'; moods = @('thinking', 'ready');             emotions = @('thinking', 'planning', 'ready');        type = 'frames'; files = @('official_expr_smug.png');     frameMs = 500; targetHeight = 96  },
        [ordered]@{ id = 'official_expr_tired';    style = 'official'; moods = @('sleep', 'idle');                 emotions = @('resting', 'sleep', 'blocked');          type = 'frames'; files = @('official_expr_tired.png');    frameMs = 500; targetHeight = 96  },
        [ordered]@{ id = 'official_expr_ecstatic'; style = 'official'; moods = @('celebrate', 'happy');            emotions = @('celebrating', 'completed');             type = 'frames'; files = @('official_expr_ecstatic.png'); frameMs = 500; targetHeight = 96  },
        [ordered]@{ id = 'official_promo_glasses'; style = 'official'; moods = @('action', 'celebrate', 'ready');  emotions = @('executing', 'celebrating', 'ready');    type = 'frames'; files = @('official_promo_glasses.png'); frameMs = 500; targetHeight = 136 },
        [ordered]@{ id = 'official_chibi_run';     style = 'chibi';    moods = @('walk', 'action', 'coding');      emotions = @('walk', 'coding', 'searching', 'executing'); type = 'frames'; files = @('official_chibi_run.png'); frameMs = 500; targetHeight = 104 },
        [ordered]@{ id = 'official_wishlist_200k'; style = 'official'; moods = @('alert', 'search', 'celebrate');  emotions = @('searching', 'verifying', 'celebrating'); type = 'frames'; files = @('official_wishlist_200k.png'); frameMs = 500; targetHeight = 128 },
        [ordered]@{ id = 'official_wishlist_1m';   style = 'official'; moods = @('celebrate', 'happy');            emotions = @('celebrating', 'completed');             type = 'frames'; files = @('official_wishlist_1m.png');   frameMs = 500; targetHeight = 132 },
        [ordered]@{ id = 'chibi_fgd_cheer';        style = 'chibi';    moods = @('celebrate', 'happy');            emotions = @('celebrating', 'completed', 'greet');    type = 'frames'; files = @('chibi_fgd_cheer.png');        frameMs = 500; targetHeight = 102 },
        [ordered]@{ id = 'chibi_ninia_wave';       style = 'chibi';    moods = @('command', 'happy', 'idle');      emotions = @('needs_input', 'greet', 'ready');        type = 'frames'; files = @('chibi_ninia_wave.png');       frameMs = 500; targetHeight = 104 },
        [ordered]@{ id = 'chibi_shitace_darling';  style = 'chibi';    moods = @('happy', 'celebrate', 'idle');    emotions = @('celebrating', 'greet', 'idle');         type = 'frames'; files = @('chibi_shitace_darling.png');  frameMs = 500; targetHeight = 98  },
        [ordered]@{ id = 'chibi_soru_curious';     style = 'fanart';   moods = @('thinking', 'search', 'command'); emotions = @('thinking', 'searching', 'needs_input'); type = 'frames'; files = @('chibi_soru_curious.png');     frameMs = 500; targetHeight = 124 },
        [ordered]@{ id = 'fanart_zhuti_pointing';  style = 'fanart';   moods = @('action', 'command', 'celebrate'); emotions = @('executing', 'needs_input', 'celebrating'); type = 'frames'; files = @('fanart_zhuti_pointing.png'); frameMs = 500; targetHeight = 136 },
        [ordered]@{ id = 'chibi_seiko_leap';       style = 'chibi';    moods = @('celebrate', 'action');           emotions = @('celebrating', 'executing');             type = 'frames'; files = @('chibi_seiko_leap.png');       frameMs = 500; targetHeight = 128 },
        [ordered]@{ id = 'fanart_minji_fullbody';  style = 'fanart';   moods = @('idle', 'walk', 'ready');         emotions = @('idle', 'walk', 'ready');                type = 'frames'; files = @('fanart_minji_fullbody.png');  frameMs = 500; targetHeight = 148 },
        [ordered]@{ id = 'fanart_rk1z11_pour';     style = 'fanart';   moods = @('action', 'coding');              emotions = @('coding', 'executing', 'testing');       type = 'frames'; files = @('fanart_rk1z11_pour.png');     frameMs = 500; targetHeight = 136 },
        [ordered]@{ id = 'fanart_rednote_spill';   style = 'fanart';   moods = @('walk', 'idle', 'ready');         emotions = @('walk', 'idle', 'ready');                type = 'frames'; files = @('fanart_rednote_spill.png');   frameMs = 500; targetHeight = 146 },
        [ordered]@{ id = 'fanart_ekrix_rest';      style = 'fanart';   moods = @('sleep', 'idle');                 emotions = @('resting', 'sleep', 'background');       type = 'frames'; files = @('fanart_ekrix_rest.png');      frameMs = 500; targetHeight = 112 },
        [ordered]@{ id = 'fanart_osonon_wink';     style = 'fanart';   moods = @('idle', 'happy', 'ready');        emotions = @('idle', 'greet', 'ready');               type = 'frames'; files = @('fanart_osonon_wink.png');     frameMs = 500; targetHeight = 124 },
        [ordered]@{ id = 'fanart_koko_floating';   style = 'fanart';   moods = @('action', 'coding', 'celebrate'); emotions = @('coding', 'executing', 'celebrating');   type = 'frames'; files = @('fanart_koko_floating.png');   frameMs = 500; targetHeight = 130 },
        [ordered]@{ id = 'fanart_isotwen_heart';   style = 'fanart';   moods = @('happy', 'celebrate');            emotions = @('celebrating', 'completed', 'greet');    type = 'frames'; files = @('fanart_isotwen_heart.png');   frameMs = 500; targetHeight = 126 }
    )

    foreach ($sc in $staticClips) {
        $clips.Add($sc)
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
}
