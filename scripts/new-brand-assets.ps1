[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

function Get-MarkPng([int]$Size) {
    $bitmap = [Drawing.Bitmap]::new($Size, $Size)
    $canvas = [Drawing.Graphics]::FromImage($bitmap)
    $background = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(17, 24, 38))
    $gold = [Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(243, 191, 104))
    $ring = [Drawing.Pen]::new([Drawing.Color]::FromArgb(217, 158, 68), 34)
    $stream = [IO.MemoryStream]::new()
    try {
        $canvas.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $canvas.ScaleTransform($Size / 512.0, $Size / 512.0)
        $canvas.FillEllipse($background, 16, 16, 480, 480)
        $canvas.DrawEllipse($ring, 68, 68, 376, 376)
        $points = [Drawing.PointF[]]@(
            [Drawing.PointF]::new(208, 162),
            [Drawing.PointF]::new(351, 256),
            [Drawing.PointF]::new(208, 350)
        )
        $canvas.FillPolygon($gold, $points)
        $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
        return ,$stream.ToArray()
    } finally {
        $stream.Dispose(); $ring.Dispose(); $gold.Dispose(); $background.Dispose()
        $canvas.Dispose(); $bitmap.Dispose()
    }
}

[IO.File]::WriteAllBytes((Join-Path $root 'app/icon.png'), (Get-MarkPng 512))
$assets = Join-Path $root 'packaging/store/assets'
[void][IO.Directory]::CreateDirectory($assets)
foreach ($edge in @(44, 50, 150)) {
    [IO.File]::WriteAllBytes((Join-Path $assets "Logo$edge.png"), (Get-MarkPng $edge))
}

$sizes = @(16, 32, 48, 64, 128, 256)
$images = foreach ($size in $sizes) { ,(Get-MarkPng $size) }
$iconPath = Join-Path $root 'src-tauri/icons/icon.ico'
$icon = [IO.BinaryWriter]::new([IO.File]::Create($iconPath))
try {
    $icon.Write([uint16]0); $icon.Write([uint16]1); $icon.Write([uint16]$sizes.Count)
    $offset = 6 + $sizes.Count * 16
    for ($index = 0; $index -lt $sizes.Count; $index++) {
        $edge = [byte]($sizes[$index] % 256)
        $icon.Write($edge); $icon.Write($edge)
        $icon.Write([byte]0); $icon.Write([byte]0)
        $icon.Write([uint16]1); $icon.Write([uint16]32)
        $icon.Write([uint32]$images[$index].Length); $icon.Write([uint32]$offset)
        $offset += $images[$index].Length
    }
    foreach ($image in $images) { $icon.Write([byte[]]$image) }
} finally {
    $icon.Dispose()
}
