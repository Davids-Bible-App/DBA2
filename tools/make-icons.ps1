# powershell -ExecutionPolicy Bypass -File .\make-icons.ps1
# ---- settings ----
$inkscape = "C:\Program Files\Inkscape\bin\inkscape.com"
$source = Join-Path $PSScriptRoot "logo\SilverSource"      # Only Change Folder Here
$tile = Join-Path $source "book.svg"                       # full rounded-square icon
$fgSvg = Join-Path $source "android-foreground.svg"        # book only, transparent
$bgSvg = Join-Path $source "android-background.svg"        # optional
$monoSvg = Join-Path $source "android-mono.svg"            # optional
$bgColor = "#F25A1E"                                       # used only if no background SVG
$out = Join-Path $PSScriptRoot "logo"
# ------------------

foreach ($f in $tile, $fgSvg, $inkscape) { if (-not (Test-Path $f)) { throw "Can't find $f" } }
if (-not (Get-Command magick -ErrorAction SilentlyContinue)) { throw "ImageMagick (magick) isn't on PATH." }
New-Item -ItemType Directory -Force $out | Out-Null
Get-ChildItem -Path $out -File | Remove-Item -Force

function Export-Png($src, $size, $name) {
    $dest = Join-Path $out $name
    & $inkscape $src --export-type=png --export-area-page --export-filename=$dest -w $size -h $size | Out-Null
    if (-not (Test-Path $dest)) { throw "Inkscape failed for $name" }
}

function Get-Square($size) {
    $name = "ico_$size.png"
    Export-Png $tile $size $name
    return (Join-Path $out $name)
}

# Legacy icon (Android 7 and earlier) and foreground
Export-Png $tile  1024 "legacy-icon.png"
Export-Png $fgSvg 1024 "ic_foreground.png"

# Background: SVG if you made one, otherwise a flat colour
if (Test-Path $bgSvg) { Export-Png $bgSvg 1024 "ic_background.png" }
else { magick -size 1024x1024 "xc:$bgColor" ("PNG32:" + (Join-Path $out "ic_background.png")) }

# Monochrome (themed icons)
if (Test-Path $monoSvg) { Export-Png $monoSvg 1024 "ic_monochrome.png" }
else { magick (Join-Path $out "ic_foreground.png") -fill black -colorize 100 ("PNG32:" + (Join-Path $out "ic_monochrome.png")) }

# Play Store listing icon: full square, 512x512
magick (Join-Path $out "ic_background.png") (Join-Path $out "ic_foreground.png") `
    -gravity center -composite -resize 512x512 ("PNG32:" + (Join-Path $out "play-store-icon-512.png"))

# Multi-size .ico for the .exe
$icoSizes = 16, 20, 24, 32, 40, 48, 64, 256
$icoInputs = $icoSizes | ForEach-Object { Get-Square $_ }
magick @icoInputs -background none (Join-Path $out "app_icon.ico")

# Clean up the temporary per-size PNGs
$icoInputs | ForEach-Object { Remove-Item $_ -Force }

# Copy .ico into the Flutter Windows runner resources
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$winResDir = Join-Path $projectRoot "windows\runner\resources"
$icoSrc = Join-Path $out "app_icon.ico"
$icoDest = Join-Path $winResDir "app_icon.ico"

if (-not (Test-Path $winResDir)) { throw "Can't find $winResDir (is the script in <project>\tools?)" }
if (-not (Test-Path $icoSrc)) { throw "app_icon.ico was not created at $icoSrc" }

Copy-Item $icoSrc $icoDest -Force
Write-Host "Copied app_icon.ico -> $icoDest"

Write-Host "Done. Files are in $out"