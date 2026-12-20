$ErrorActionPreference = 'Stop'

if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
    throw 'FFmpeg is required to regenerate the demo media.'
}
Add-Type -AssemblyName System.Drawing
$backgroundPath = Join-Path (Join-Path $PSScriptRoot 'artwork') 'cinematic-backgrounds.png'
if (-not (Test-Path -LiteralPath $backgroundPath -PathType Leaf)) {
    throw 'The original cinematic artwork sheet is required to regenerate the posters.'
}
foreach ($directory in @('images','live','movie','series')) {
    [System.IO.Directory]::CreateDirectory((Join-Path $PSScriptRoot $directory)) | Out-Null
}

function New-DemoArtwork {
    param(
        [string]$Name,
        [string]$Title,
        [int]$Width,
        [int]$Height,
        [System.Drawing.Color]$Accent
    )
    $bitmap = [System.Drawing.Bitmap]::new($Width, $Height, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $rectangle = [System.Drawing.Rectangle]::new(0, 0, $Width, $Height)
    $background = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
        $rectangle, [System.Drawing.Color]::FromArgb(13, 24, 45), $Accent, [single]35
    )
    $white = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(240, 248, 255))
    $soft = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(38, 240, 248, 255))
    $font = [System.Drawing.Font]::new('Segoe UI', [single]($Width / 14), [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $smallFont = [System.Drawing.Font]::new('Segoe UI', [single]($Width / 24), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
    $format = [System.Drawing.StringFormat]::new()
    try {
        $graphics.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $format.Alignment = [System.Drawing.StringAlignment]::Center
        $format.LineAlignment = [System.Drawing.StringAlignment]::Center
        $graphics.FillRectangle($background, $rectangle)
        $graphics.FillEllipse($soft, [single](-$Width / 3), [single]($Height / 6), [single]($Width * 1.2), [single]($Width * 1.2))
        $graphics.FillEllipse($soft, [single]($Width / 2), [single](-$Width / 2), [single]$Width, [single]$Width)
        $points = [System.Drawing.PointF[]]@(
            [System.Drawing.PointF]::new($Width * 0.42, $Height * 0.35),
            [System.Drawing.PointF]::new($Width * 0.42, $Height * 0.55),
            [System.Drawing.PointF]::new($Width * 0.65, $Height * 0.45)
        )
        $graphics.FillPolygon($white, $points)
        $graphics.DrawString('DEMO', $font, $white, [System.Drawing.RectangleF]::new(20, 20, $Width - 40, $Height * 0.15), $format)
        $graphics.DrawString($Title, $font, $white, [System.Drawing.RectangleF]::new(20, $Height * 0.65, $Width - 40, $Height * 0.15), $format)
        $graphics.DrawString('Original test media', $smallFont, $white, [System.Drawing.RectangleF]::new(20, $Height * 0.82, $Width - 40, $Height * 0.1), $format)
        $bitmap.Save((Join-Path (Join-Path $PSScriptRoot 'images') "$Name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $format.Dispose()
        $smallFont.Dispose()
        $font.Dispose()
        $soft.Dispose()
        $white.Dispose()
        $background.Dispose()
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

New-DemoArtwork 'channel' 'Demo Channel' 512 512 ([System.Drawing.Color]::FromArgb(20, 119, 149))
New-DemoArtwork 'movie' 'Demo Movie' 600 900 ([System.Drawing.Color]::FromArgb(72, 45, 139))
New-DemoArtwork 'series' 'Demo Series' 600 900 ([System.Drawing.Color]::FromArgb(21, 108, 109))

function New-DemoPoster {
    param(
        [System.Drawing.Image]$Background,
        [string]$Name,
        [string]$Title,
        [int]$Scene,
        [string]$Genre,
        [string]$Tagline,
        [bool]$IsSeries
    )
    $width = 600
    $height = 900
    $bitmap = [System.Drawing.Bitmap]::new($width, $height, [System.Drawing.Imaging.PixelFormat]::Format24bppRgb)
    $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
    $rectangle = [System.Drawing.Rectangle]::new(0, 0, $width, $height)
    $topRectangle = [System.Drawing.Rectangle]::new(0, 0, $width, 270)
    $bottomRectangle = [System.Drawing.Rectangle]::new(0, 405, $width, 495)
    $topShade = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
        $topRectangle, [System.Drawing.Color]::FromArgb(190, 0, 0, 0), [System.Drawing.Color]::FromArgb(0, 0, 0, 0), [single]90
    )
    $bottomShade = [System.Drawing.Drawing2D.LinearGradientBrush]::new(
        $bottomRectangle, [System.Drawing.Color]::FromArgb(0, 0, 0, 0), [System.Drawing.Color]::FromArgb(245, 0, 0, 0), [single]90
    )
    $topShade.WrapMode = [System.Drawing.Drawing2D.WrapMode]::TileFlipXY
    $bottomShade.WrapMode = [System.Drawing.Drawing2D.WrapMode]::TileFlipXY
    $white = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(246, 246, 240))
    $muted = [System.Drawing.SolidBrush]::new([System.Drawing.Color]::FromArgb(200, 212, 218))
    $titleFont = [System.Drawing.Font]::new('Segoe UI', [single]50, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $taglineFont = [System.Drawing.Font]::new('Segoe UI', [single]23, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
    $smallFont = [System.Drawing.Font]::new('Segoe UI', [single]18, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
    $format = [System.Drawing.StringFormat]::new()
    try {
        $graphics.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $graphics.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
        $format.Alignment = [System.Drawing.StringAlignment]::Center
        $format.LineAlignment = [System.Drawing.StringAlignment]::Center
        $tileWidth = $Background.Width / 3
        $tileHeight = $Background.Height / 2
        $source = [System.Drawing.Rectangle]::new(
            ($Scene % 3) * $tileWidth, [Math]::Floor($Scene / 3) * $tileHeight, $tileWidth, $tileHeight
        )
        $graphics.DrawImage($Background, $rectangle, $source, [System.Drawing.GraphicsUnit]::Pixel)
        $graphics.FillRectangle($topShade, $topRectangle)
        $graphics.FillRectangle($bottomShade, $bottomRectangle)
        $label = if ($IsSeries) { 'BUBO ORIGINAL SERIES' } else { 'BUBO DEMO PICTURES' }
        $credits = if ($IsSeries) { 'AN ORIGINAL FICTIONAL DEMO SERIES' } else { 'AN ORIGINAL FICTIONAL DEMO FILM' }
        $graphics.DrawString($label, $smallFont, $white, [System.Drawing.RectangleF]::new(36, 28, 528, 35), $format)
        $graphics.DrawString($Tagline, $taglineFont, $white, [System.Drawing.RectangleF]::new(48, 84, 504, 90), $format)
        $graphics.DrawString($Genre.ToUpperInvariant(), $smallFont, $muted, [System.Drawing.RectangleF]::new(36, 540, 528, 35), $format)
        $graphics.DrawString($Title.ToUpperInvariant(), $titleFont, $white, [System.Drawing.RectangleF]::new(36, 580, 528, 225), $format)
        $graphics.DrawString($credits, $smallFont, $muted, [System.Drawing.RectangleF]::new(36, 827, 528, 45), $format)
        $bitmap.Save((Join-Path (Join-Path $PSScriptRoot 'images') "$Name.png"), [System.Drawing.Imaging.ImageFormat]::Png)
    } finally {
        $format.Dispose()
        $smallFont.Dispose()
        $taglineFont.Dispose()
        $titleFont.Dispose()
        $muted.Dispose()
        $white.Dispose()
        $bottomShade.Dispose()
        $topShade.Dispose()
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

function Add-DemoEntry {
    param(
        [System.Collections.Generic.List[string]]$Playlist,
        [string]$Id,
        [string]$Title,
        [string]$Group,
        [string]$Artwork,
        [string]$Stream
    )
    $baseUrl = 'http://127.0.0.1:8766'
    $artworkPath = Join-Path (Join-Path $PSScriptRoot 'images') "$Artwork.png"
    $revision = (Get-FileHash -LiteralPath $artworkPath -Algorithm SHA256).Hash.ToLowerInvariant().Substring(0, 12)
    $Playlist.Add("#EXTINF:-1 tvg-id=`"$Id`" tvg-name=`"$Title`" tvg-logo=`"$baseUrl/images/$Artwork.png?v=$revision`" group-title=`"$Group`",$Title")
    $Playlist.Add("$baseUrl/$Stream")
}

$channels = @(
    'Demo News 24', 'Demo World News', 'Demo City News', 'Demo Evening News',
    'Demo Wild Horizons', 'Demo Ocean Life', 'Demo Mountain Trails', 'Demo Starwatch',
    'Demo Arena', 'Demo Matchday', 'Demo Victory', 'Demo Courtside'
)
$channelGroups = @('Demo News', 'Demo Discovery', 'Demo Sports')
$channelColors = @(
    [System.Drawing.Color]::FromArgb(25, 83, 155),
    [System.Drawing.Color]::FromArgb(23, 115, 92),
    [System.Drawing.Color]::FromArgb(155, 60, 32)
)
$movies = @(
    @{ Title='Beyond the Copper Sky'; Scene=0 },
    @{ Title='Summit of the Blue Dawn'; Scene=1 },
    @{ Title='The Forgotten Compass'; Scene=4 },
    @{ Title='Across the Alpine Sky'; Scene=1 },
    @{ Title='The Northern Passage'; Scene=1 },
    @{ Title='A Map of Distant Stars'; Scene=0 },
    @{ Title='Signals from the Rain'; Scene=2 },
    @{ Title='The Glass Observatory'; Scene=2 },
    @{ Title='Secrets of Hollow Pines'; Scene=4 },
    @{ Title='The Midnight Archive'; Scene=2 },
    @{ Title='When the Forest Listens'; Scene=4 },
    @{ Title='The Last Lantern'; Scene=4 },
    @{ Title='Letters from Juniper Bay'; Scene=3 },
    @{ Title='A Summer in Willow Lane'; Scene=5 },
    @{ Title='The Harbour Between Us'; Scene=3 },
    @{ Title='Three Days of Sunshine'; Scene=5 },
    @{ Title='The Quiet Atlas'; Scene=3 },
    @{ Title='A Table for Tomorrow'; Scene=3 }
)
$shows = @(
    @{ Title='The Copper Horizon'; Scene=0 },
    @{ Title='Trails of the North'; Scene=1 },
    @{ Title='Beyond Meridian'; Scene=1 },
    @{ Title='The Rain District'; Scene=2 },
    @{ Title='Hollow Pine Files'; Scene=4 },
    @{ Title='The Observatory Papers'; Scene=2 },
    @{ Title='Life in Juniper Bay'; Scene=3 },
    @{ Title='Willow Lane Stories'; Scene=5 },
    @{ Title='The Harbour Letters'; Scene=3 }
)
$genres = @('Adventure', 'Mystery', 'Drama')
$taglines = @(
    'Every horizon hides a new beginning.',
    'Some secrets should stay in the dark.',
    'The smallest moments change everything.'
)
$playlist = [System.Collections.Generic.List[string]]::new()
$playlist.Add('#EXTM3U')
for ($index = 0; $index -lt $channels.Count; $index++) {
    $groupIndex = [int][Math]::Floor($index / 4)
    $id = 'live-{0:00}' -f ($index + 1)
    New-DemoArtwork $id $channels[$index] 512 512 $channelColors[$groupIndex]
    Add-DemoEntry $playlist $id $channels[$index] $channelGroups[$groupIndex] $id "live/channel.m3u8?demo=$id"
}
$background = [System.Drawing.Image]::FromFile($backgroundPath)
try {
    if ($background.Width % 3 -ne 0 -or $background.Height % 2 -ne 0) {
        throw 'The cinematic artwork sheet must contain a regular three-column, two-row grid.'
    }
    for ($index = 0; $index -lt $movies.Count; $index++) {
        $groupIndex = [int][Math]::Floor($index / 6)
        $movie = $movies[$index]
        $id = 'movie-{0:00}' -f ($index + 1)
        New-DemoPoster $background $id $movie.Title $movie.Scene $genres[$groupIndex] $taglines[$groupIndex] $false
        Add-DemoEntry $playlist $id $movie.Title "Demo $($genres[$groupIndex]) Movies" $id "movie/movie.mp4?demo=$id"
    }
    for ($index = 0; $index -lt $shows.Count; $index++) {
        $groupIndex = [int][Math]::Floor($index / 3)
        $show = $shows[$index]
        $id = 'series-{0:00}' -f ($index + 1)
        $group = "Demo $($genres[$groupIndex]) Series"
        New-DemoPoster $background $id $show.Title $show.Scene $genres[$groupIndex] $taglines[$groupIndex] $true
        foreach ($season in 1..2) {
            foreach ($episode in 1..3) {
                $number = 'S{0:00}E{1:00}' -f $season, $episode
                $episodeId = "$id-$($number.ToLowerInvariant())"
                Add-DemoEntry $playlist $episodeId "$($show.Title) $number" $group $id "series/episode.mp4?demo=$episodeId"
            }
        }
    }
} finally {
    $background.Dispose()
}
[System.IO.File]::WriteAllLines(
    (Join-Path $PSScriptRoot 'playlist.m3u'), $playlist, [System.Text.UTF8Encoding]::new($false)
)
Write-Output 'Generated 12 channels, 18 movies and 9 series with 2 seasons and 3 episodes per season (84 playlist entries).'

foreach ($entry in @(
    @{ Image='channel'; Directory='live'; File='channel.m3u8'; Hls=$true },
    @{ Image='movie'; Directory='movie'; File='movie.mp4'; Hls=$false },
    @{ Image='series'; Directory='series'; File='episode.mp4'; Hls=$false }
)) {
    $image = Join-Path (Join-Path $PSScriptRoot 'images') "$($entry.Image).png"
    $destination = Join-Path (Join-Path $PSScriptRoot $entry.Directory) $entry.File
    $arguments = @(
        '-hide_banner', '-loglevel', 'error', '-y',
        '-loop', '1', '-framerate', '24', '-i', $image,
        '-f', 'lavfi', '-i', 'anullsrc=channel_layout=stereo:sample_rate=48000',
        '-t', '15', '-vf', 'scale=640:360:force_original_aspect_ratio=decrease,pad=640:360:(ow-iw)/2:(oh-ih)/2,format=yuv420p',
        '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '28',
        '-c:a', 'aac', '-b:a', '64k'
    )
    if ($entry.Hls) {
        $arguments += @('-g', '120', '-keyint_min', '120', '-sc_threshold', '0', '-f', 'hls', '-hls_time', '5', '-hls_playlist_type', 'vod')
    } else {
        $arguments += @('-movflags', '+faststart')
    }
    & ffmpeg @arguments $destination
    if ($LASTEXITCODE -ne 0) {
        throw "Could not generate the $($entry.Image) demo clip."
    }
    Write-Output "Generated $($entry.Directory)\$($entry.File) (15 seconds, silent H.264/AAC)."
}
