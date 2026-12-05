# Unpacks a SAMPLE file set and writes a sandbox settings.json that points FileWize at it (never at real folders).
param([Parameter(Mandatory)][string]$Root, [string]$Set = 'samples')
$ErrorActionPreference = 'Stop'
$Root = [IO.Path]::GetFullPath($Root)
if (-not $Root.StartsWith([IO.Path]::GetFullPath($env:TEMP), [StringComparison]::OrdinalIgnoreCase)) { throw "Sandbox must be under %TEMP%: $Root" }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$s = Join-Path $Root $Set
if (Test-Path -LiteralPath $s) { Remove-Item -LiteralPath $s -Recurse -Force }   # our own sandbox only
[IO.Compression.ZipFile]::ExtractToDirectory((Join-Path $Root "$Set.zip"), $s)
$data = Join-Path $Root "data-$Set"
if (Test-Path -LiteralPath $data) { Remove-Item -LiteralPath $data -Recurse -Force }
New-Item -ItemType Directory -Path $data | Out-Null
$cfg = [ordered]@{
  version = 2; paused = $true; autoFile = $false; watchDownloads = $false; watchDesktop = $true
  downloadsFolder = "$s\Downloads"; desktopFolder = "$s\Desktop"; destinationRoot = "$s\Filed"
  startWithWindows = $false; showNotifications = $false; waitSeconds = 10; otherFolder = 'Other'
  searchFolders = @(
    [ordered]@{ label = 'Documents'; path = "$s\Documents"; on = $true; fixed = $true }
    [ordered]@{ label = 'Desktop'; path = "$s\Desktop"; on = $true; fixed = $true }
    [ordered]@{ label = 'Downloads'; path = "$s\Downloads"; on = $true; fixed = $true })
  includeCloud = $false; readingPaused = $false
}
[IO.File]::WriteAllText((Join-Path $data 'settings.json'), (ConvertTo-Json $cfg -Depth 5), (New-Object Text.UTF8Encoding($false)))
"sandbox $s ($((Get-ChildItem -LiteralPath $s -Recurse -File).Count) files), settings $data\settings.json"
