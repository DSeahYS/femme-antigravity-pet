param(
    [Parameter(Mandatory = $false)][string]$SourcePath = '',
    [string]$OutPath = '',
    [string]$SourceUrl = 'https://static.wikia.nocookie.net/villains/images/f/f2/Drunken_Goddess_Reflux_Femme_Soule_render2.png/revision/latest?format=original',
    [int]$MaxHeight = 280
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($OutPath)) {
    $OutPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\femme-sprite.png'
}
if ($MaxHeight -le 0) {
    throw 'MaxHeight must be positive.'
}

$OutPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutPath)

Add-Type -AssemblyName System.Drawing

function Assert-PngSignature {
    param([Parameter(Mandatory = $true)][string]$Path)

    $bytes = Get-Content -LiteralPath $Path -Encoding Byte -TotalCount 8
    if ($bytes.Count -lt 8 -or
        $bytes[0] -ne 0x89 -or $bytes[1] -ne 0x50 -or $bytes[2] -ne 0x4E -or $bytes[3] -ne 0x47 -or
        $bytes[4] -ne 0x0D -or $bytes[5] -ne 0x0A -or $bytes[6] -ne 0x1A -or $bytes[7] -ne 0x0A) {
        throw "Invalid PNG signature in $Path"
    }
}

$tempFile = $null
$srcRaw = $null
$workBmp = $null
$cropBmp = $null
$scaledBmp = $null
$downloadedFromUrl = $false

try {
    $inputPath = $SourcePath
    if ([string]::IsNullOrWhiteSpace($inputPath)) {
        $tempFile = Join-Path ([System.IO.Path]::GetTempPath()) ('femme-sprite-src-' + [guid]::NewGuid().ToString('N') + '.png')
        & curl.exe -sL --fail -A 'Mozilla/5.0' -e 'https://villains.fandom.com/' -H 'Accept: image/png,image/*,*/*' $SourceUrl -o $tempFile
        if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $tempFile) -or (Get-Item -LiteralPath $tempFile).Length -le 0) {
            throw "Failed to download Femme Soule render from $SourceUrl (exit code $LASTEXITCODE)"
        }
        Assert-PngSignature -Path $tempFile
        $inputPath = $tempFile
        $downloadedFromUrl = $true
    }
    else {
        $inputPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($inputPath)
        if (-not (Test-Path -LiteralPath $inputPath)) {
            throw "Source sprite not found: $inputPath"
        }
    }

    $srcRaw = [System.Drawing.Bitmap]::new($inputPath)
    $width = $srcRaw.Width
    $height = $srcRaw.Height
    $rect = [System.Drawing.Rectangle]::new(0, 0, $width, $height)
    $pixelFormat = [System.Drawing.Imaging.PixelFormat]::Format32bppArgb
    $workBmp = $srcRaw.Clone($rect, $pixelFormat)
    $srcRaw.Dispose()
    $srcRaw = $null

    $bmpData = $workBmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadWrite, $pixelFormat)
    try {
        $stride = $bmpData.Stride
        $byteCount = $stride * $height
        $pixels = New-Object 'byte[]' $byteCount
        [System.Runtime.InteropServices.Marshal]::Copy($bmpData.Scan0, $pixels, 0, $byteCount)

        $transparentCount = 0
        $opaqueCount = 0
        for ($y = 0; $y -lt $height; $y++) {
            $rowBase = $y * $stride
            for ($x = 0; $x -lt $width; $x++) {
                $a = $pixels[$rowBase + ($x * 4) + 3]
                if ($a -lt 255) { $transparentCount++ }
                if ($a -gt 0) { $opaqueCount++ }
            }
        }

        if ($opaqueCount -eq 0) {
            throw 'Source sprite has no opaque pixels.'
        }

        if ($downloadedFromUrl -and $transparentCount -eq 0) {
            throw 'Downloaded render2.png lacks an alpha transparency channel.'
        }

        # If a custom opaque source image was provided without transparency, key out border background via BFS
        if ($transparentCount -eq 0) {
            $bgB = [int]$pixels[0]
            $bgG = [int]$pixels[1]
            $bgR = [int]$pixels[2]
            $totalPixels = $width * $height
            $visited = New-Object 'bool[]' $totalPixels
            $queue = New-Object 'int[]' $totalPixels
            $head = 0
            $tail = 0

            for ($x = 0; $x -lt $width; $x++) {
                $idxTop = $x
                $off = $x * 4
                if (([Math]::Abs([int]$pixels[$off + 2] - $bgR) + [Math]::Abs([int]$pixels[$off + 1] - $bgG) + [Math]::Abs([int]$pixels[$off] - $bgB)) -le 48) {
                    $visited[$idxTop] = $true; $queue[$tail] = $idxTop; $tail++
                }
                $botY = $height - 1
                $idxBot = ($botY * $width) + $x
                $off = ($botY * $stride) + ($x * 4)
                if (-not $visited[$idxBot] -and ([Math]::Abs([int]$pixels[$off + 2] - $bgR) + [Math]::Abs([int]$pixels[$off + 1] - $bgG) + [Math]::Abs([int]$pixels[$off] - $bgB)) -le 48) {
                    $visited[$idxBot] = $true; $queue[$tail] = $idxBot; $tail++
                }
            }
            for ($y = 1; $y -lt ($height - 1); $y++) {
                $idxLeft = $y * $width
                $off = $y * $stride
                if (-not $visited[$idxLeft] -and ([Math]::Abs([int]$pixels[$off + 2] - $bgR) + [Math]::Abs([int]$pixels[$off + 1] - $bgG) + [Math]::Abs([int]$pixels[$off] - $bgB)) -le 48) {
                    $visited[$idxLeft] = $true; $queue[$tail] = $idxLeft; $tail++
                }
                $rightX = $width - 1
                $idxRight = ($y * $width) + $rightX
                $off = ($y * $stride) + ($rightX * 4)
                if (-not $visited[$idxRight] -and ([Math]::Abs([int]$pixels[$off + 2] - $bgR) + [Math]::Abs([int]$pixels[$off + 1] - $bgG) + [Math]::Abs([int]$pixels[$off] - $bgB)) -le 48) {
                    $visited[$idxRight] = $true; $queue[$tail] = $idxRight; $tail++
                }
            }

            while ($head -lt $tail) {
                $cur = $queue[$head]; $head++
                $cx = $cur % $width
                $cy = [int][Math]::Floor($cur / $width)
                $cOff = ($cy * $stride) + ($cx * 4)
                $pixels[$cOff] = 0; $pixels[$cOff + 1] = 0; $pixels[$cOff + 2] = 0; $pixels[$cOff + 3] = 0

                if ($cx -gt 0) {
                    $nIdx = $cur - 1
                    if (-not $visited[$nIdx]) {
                        $nOff = $cOff - 4
                        if (([Math]::Abs([int]$pixels[$nOff + 2] - $bgR) + [Math]::Abs([int]$pixels[$nOff + 1] - $bgG) + [Math]::Abs([int]$pixels[$nOff] - $bgB)) -le 48) {
                            $visited[$nIdx] = $true; $queue[$tail] = $nIdx; $tail++
                        }
                    }
                }
                if ($cx -lt ($width - 1)) {
                    $nIdx = $cur + 1
                    if (-not $visited[$nIdx]) {
                        $nOff = $cOff + 4
                        if (([Math]::Abs([int]$pixels[$nOff + 2] - $bgR) + [Math]::Abs([int]$pixels[$nOff + 1] - $bgG) + [Math]::Abs([int]$pixels[$nOff] - $bgB)) -le 48) {
                            $visited[$nIdx] = $true; $queue[$tail] = $nIdx; $tail++
                        }
                    }
                }
                if ($cy -gt 0) {
                    $nIdx = $cur - $width
                    if (-not $visited[$nIdx]) {
                        $nOff = $cOff - $stride
                        if (([Math]::Abs([int]$pixels[$nOff + 2] - $bgR) + [Math]::Abs([int]$pixels[$nOff + 1] - $bgG) + [Math]::Abs([int]$pixels[$nOff] - $bgB)) -le 48) {
                            $visited[$nIdx] = $true; $queue[$tail] = $nIdx; $tail++
                        }
                    }
                }
                if ($cy -lt ($height - 1)) {
                    $nIdx = $cur + $width
                    if (-not $visited[$nIdx]) {
                        $nOff = $cOff + $stride
                        if (([Math]::Abs([int]$pixels[$nOff + 2] - $bgR) + [Math]::Abs([int]$pixels[$nOff + 1] - $bgG) + [Math]::Abs([int]$pixels[$nOff] - $bgB)) -le 48) {
                            $visited[$nIdx] = $true; $queue[$tail] = $nIdx; $tail++
                        }
                    }
                }
            }
        }

        # Find tight non-transparent bounding box
        $minX = $width; $minY = $height; $maxX = -1; $maxY = -1
        for ($y = 0; $y -lt $height; $y++) {
            $rowBase = $y * $stride
            for ($x = 0; $x -lt $width; $x++) {
                if ($pixels[$rowBase + ($x * 4) + 3] -gt 2) {
                    if ($x -lt $minX) { $minX = $x }
                    if ($x -gt $maxX) { $maxX = $x }
                    if ($y -lt $minY) { $minY = $y }
                    if ($y -gt $maxY) { $maxY = $y }
                }
            }
        }

        if ($maxX -lt $minX -or $maxY -lt $minY) {
            throw 'No visible pixels remained after trimming.'
        }

        $cropW = $maxX - $minX + 1
        $cropH = $maxY - $minY + 1
        $cropBmp = [System.Drawing.Bitmap]::new($cropW, $cropH, $pixelFormat)
        $cropRect = [System.Drawing.Rectangle]::new(0, 0, $cropW, $cropH)
        $cropData = $cropBmp.LockBits($cropRect, [System.Drawing.Imaging.ImageLockMode]::WriteOnly, $pixelFormat)
        try {
            $cropStride = $cropData.Stride
            $cropBytes = New-Object 'byte[]' ($cropStride * $cropH)
            $copyLen = $cropW * 4
            for ($row = 0; $row -lt $cropH; $row++) {
                $srcOff = (($minY + $row) * $stride) + ($minX * 4)
                $dstOff = $row * $cropStride
                [System.Buffer]::BlockCopy($pixels, $srcOff, $cropBytes, $dstOff, $copyLen)
            }
            [System.Runtime.InteropServices.Marshal]::Copy($cropBytes, 0, $cropData.Scan0, $cropBytes.Length)
        }
        finally {
            $cropBmp.UnlockBits($cropData)
        }
    }
    finally {
        $workBmp.UnlockBits($bmpData)
    }

    $targetH = if ($cropBmp.Height -gt $MaxHeight) { $MaxHeight } else { $cropBmp.Height }
    $targetW = [Math]::Max(1, [int][Math]::Round($cropBmp.Width * ($targetH / [double]$cropBmp.Height)))

    $scaledBmp = [System.Drawing.Bitmap]::new($targetW, $targetH, $pixelFormat)
    $g = [System.Drawing.Graphics]::FromImage($scaledBmp)
    $ia = [System.Drawing.Imaging.ImageAttributes]::new()
    try {
        $ia.SetWrapMode([System.Drawing.Drawing2D.WrapMode]::TileFlipXY)
        $g.Clear([System.Drawing.Color]::Transparent)
        $g.CompositingMode = [System.Drawing.Drawing2D.CompositingMode]::SourceCopy
        $g.CompositingQuality = [System.Drawing.Drawing2D.CompositingQuality]::HighQuality
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
        $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
        $destRect = [System.Drawing.Rectangle]::new(0, 0, $targetW, $targetH)
        $g.DrawImage($cropBmp, $destRect, 0, 0, $cropBmp.Width, $cropBmp.Height, [System.Drawing.GraphicsUnit]::Pixel, $ia)
    }
    finally {
        $ia.Dispose()
        $g.Dispose()
    }

    $outDir = Split-Path -Parent $OutPath
    if ($outDir -and -not (Test-Path -LiteralPath $outDir)) {
        New-Item -ItemType Directory -Path $outDir -Force | Out-Null
    }
    $scaledBmp.Save($OutPath, [System.Drawing.Imaging.ImageFormat]::Png)
    Write-Output "Prepared Femme sprite: $OutPath (${targetW}x${targetH}, srcCrop=${cropW}x${cropH})"
}
finally {
    if ($null -ne $scaledBmp) { $scaledBmp.Dispose() }
    if ($null -ne $cropBmp) { $cropBmp.Dispose() }
    if ($null -ne $workBmp) { $workBmp.Dispose() }
    if ($null -ne $srcRaw) { $srcRaw.Dispose() }
    if ($tempFile -and (Test-Path -LiteralPath $tempFile)) {
        Remove-Item -LiteralPath $tempFile -Force -ErrorAction SilentlyContinue
    }
}
