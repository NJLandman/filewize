
# =====================================================================
#  SEARCH ENGINE CLIENT  (the companion program does the reading and searching)
# =====================================================================
$script:EngineDir  = Join-Path $script:AppDir 'engine'
# the index lives with the other data: %LOCALAPPDATA%\FileWize\index for the real install, <sandbox>\index for tests
$script:EngineData = if ($EngineData) { [IO.Path]::GetFullPath($EngineData) } else { Join-Path $script:DataDir 'index' }
$script:Eng = $null
$script:EngineMissing = $false
$script:EngineStarted = $null

function Get-DownloadsPath {
  try { $p = (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path; if ($p -and (Test-Path -LiteralPath $p)) { return $p } } catch {}
  Join-Path $env:USERPROFILE 'Downloads'
}
function Get-DefaultSearchFolders {
  @(
    [pscustomobject]@{ label = 'Documents'; path = [Environment]::GetFolderPath('MyDocuments'); on = $true; fixed = $true }
    [pscustomobject]@{ label = 'Desktop';   path = [Environment]::GetFolderPath('Desktop');     on = $true; fixed = $true }
    [pscustomobject]@{ label = 'Downloads'; path = (Get-DownloadsPath);                         on = $true; fixed = $true }
  )
}
function Get-SearchFolders { @($script:Cfg.searchFolders | Where-Object { $_ -and $_.path }) }
function Get-OnSearchFolders { @(Get-SearchFolders | Where-Object { $_.on }) }

function Write-EngineConfig {
  [void][IO.Directory]::CreateDirectory($script:EngineData)
  $o = [ordered]@{ roots = @(Get-OnSearchFolders | ForEach-Object { [string]$_.path }); include_cloud = [bool]$script:Cfg.includeCloud; paused = [bool]$script:Cfg.readingPaused }
  try { Write-JsonFile (Join-Path $script:EngineData 'engine-config.json') $o } catch { Write-ErrLog "engine config: $_" }
}
function Get-EngineInfo {
  $p = Join-Path $script:EngineData 'engine.json'
  if (-not (Test-Path -LiteralPath $p)) { return $null }
  try { return ([IO.File]::ReadAllText($p) | ConvertFrom-Json) } catch { return $null }
}
# one call to the engine: GET when $body is $null, else POST JSON. Returns the parsed answer or $null.
function Invoke-Engine([string]$path, $body = $null, [int]$timeout = 5000) {
  if (-not $script:Eng) { return $null }
  try {
    $req = [System.Net.HttpWebRequest]::Create("http://127.0.0.1:$($script:Eng.port)$path")
    $req.Proxy = $null; $req.Timeout = $timeout; $req.ReadWriteTimeout = $timeout; $req.KeepAlive = $false
    $req.Headers.Add('X-FileWize-Token', [string]$script:Eng.token)
    if ($null -ne $body) {
      $req.Method = 'POST'; $req.ContentType = 'application/json; charset=utf-8'
      $bytes = $script:Utf8.GetBytes((ConvertTo-Json -InputObject $body -Depth 8 -Compress))
      $req.ContentLength = $bytes.Length
      $st = $req.GetRequestStream(); $st.Write($bytes, 0, $bytes.Length); $st.Close()
    } else { $req.Method = 'GET' }
    $resp = $req.GetResponse()
    $sr = New-Object IO.StreamReader($resp.GetResponseStream(), [Text.Encoding]::UTF8)
    $txt = $sr.ReadToEnd(); $sr.Close(); $resp.Close()
    return ($txt | ConvertFrom-Json)
  } catch {
    $we = $_.Exception; while ($we -and -not ($we -is [System.Net.WebException])) { $we = $we.InnerException }
    if ($we -and $we.Response) { try { $we.Response.Close() } catch { } }   # an error answer still holds a connection
    Write-ErrLog "engine $path : $($_.Exception.Message)"; return $null
  }
}
# start the engine if it is not running yet (does not wait: the status timer picks it up)
function Start-Engine {
  if (-not (Test-LicenceUnlocked)) { return $false }   # nothing is read until the subscription is active
  $i = Get-EngineInfo
  if ($i) {
    $script:Eng = $i
    $p = Invoke-Engine '/ping' $null 1500
    if ($p -and $p.ok) { [void](Invoke-Engine '/adopt' @{ pid = $PID } 1500); Write-EngineConfig; [void](Invoke-Engine '/reload' @{}); return $true }
  }
  $script:Eng = $null
  $py = Join-Path $script:EngineDir 'python\pythonw.exe'
  if (-not (Test-Path -LiteralPath $py)) { $script:EngineMissing = $true; return $false }
  if ($script:EngineStarted -and ((Get-Date) - $script:EngineStarted).TotalSeconds -lt 20) { return $false }
  Write-EngineConfig
  # -B and PYTHONDONTWRITEBYTECODE: Python never writes .pyc files into the read-only install folder (the bundle ships them precompiled)
  $env:PYTHONDONTWRITEBYTECODE = '1'
  $a = @('-B', '-m', 'fwengine', '--data', ('"' + $script:EngineData + '"'), '--model', ('"' + (Join-Path $script:EngineDir 'model') + '"'), '--parent-pid', $PID)
  try { Start-Process -FilePath $py -ArgumentList $a -WorkingDirectory $script:EngineDir -WindowStyle Hidden; $script:EngineStarted = Get-Date }
  catch { Write-ErrLog "start engine: $_"; $script:EngineMissing = $true }
  $false
}
# the engine wrote engine.json and answers? (called by the status timer)
function Connect-Engine {
  if ($script:Eng) { return $true }
  $i = Get-EngineInfo
  if (-not $i) { return $false }
  $script:Eng = $i
  $p = Invoke-Engine '/ping' $null 1500
  if ($p -and $p.ok) { return $true }
  $script:Eng = $null; $false
}
function Stop-Engine { if ($script:Eng) { [void](Invoke-Engine '/shutdown' @{} 2000); $script:Eng = $null } }

# ---------- deleting: only ever to the Recycle Bin, only after a confirmation in the window ----------
function Test-CanRecycle([string]$path) {
  if (-not $path -or $path.StartsWith('\\')) { return 'it is on a network share, where Windows cannot use the Recycle Bin' }
  try { $dt = (New-Object IO.DriveInfo([IO.Path]::GetPathRoot($path))).DriveType } catch { return 'its drive could not be checked' }
  if ($dt -ne 'Fixed') { return "it is on a $($dt.ToString().ToLower()) drive, where Windows may delete it for good instead of using the Recycle Bin" }
  $null
}
function Test-DirIsEmpty([string]$path) {
  # True only when the folder exists and has no children (files or subfolders), including hidden ones.
  if (-not (Test-Path -LiteralPath $path -PathType Container)) { return $false }
  $any = @(Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue | Select-Object -First 1)
  return ($any.Count -eq 0)
}
function Remove-ToRecycleBin([string]$path, [string]$reason = 'Duplicate') {
  $why = Test-CanRecycle $path
  $name = [IO.Path]::GetFileName($path.TrimEnd('\'))
  if (-not $name) { $name = $path }
  if ($why) { return "'$name' was left alone because $why." }
  if (-not (Test-Path -LiteralPath $path)) { return "'$name' is not there any more." }
  $isDir = Test-Path -LiteralPath $path -PathType Container
  if ($isDir) {
    if (-not (Test-DirIsEmpty $path)) { return "'$name' is not empty, so nothing was deleted." }
  } elseif (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
    return "'$name' is not there any more."
  }
  try {
    Add-Type -AssemblyName Microsoft.VisualBasic
    if ($isDir) {
      # Re-check emptiness one last time; never call DeleteDirectory on a non-empty tree.
      if (-not (Test-DirIsEmpty $path)) { return "'$name' is not empty, so nothing was deleted." }
      [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
    } else {
      [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
    }
  } catch { return "'$name' could not be sent to the Recycle Bin ($($_.Exception.Message))." }
  if (Test-Path -LiteralPath $path) { return "'$name' is still there (Windows did not delete it)." }
  if (-not $reason) { $reason = 'Duplicate' }
  Add-CsvLog 'To Recycle Bin' $path '' $reason
  [void](Invoke-Engine '/forget' @{ path = $path })
  $null
}
# keep one file of a duplicate group, the others go to the Recycle Bin. The caller has already asked the user.
function Invoke-KeepOne($group, [string]$keepPath, [bool]$exact) {
  $others = @($group.files | Where-Object { $_.path -ne $keepPath } | ForEach-Object { [string]$_.path })
  if (-not (Test-Path -LiteralPath $keepPath)) { return [pscustomobject]@{ Done = 0; Problems = @("The file to keep is not there any more, so nothing was deleted.") } }
  if ($exact) {
    $chk = Invoke-Engine '/same-content' @{ paths = @(@($keepPath) + $others) } 60000
    if (-not $chk -or -not $chk.same) { return [pscustomobject]@{ Done = 0; Problems = @("Nothing was deleted: the files are not identical any more (checked again just now).") } }
  }
  $done = 0; $problems = @()
  foreach ($p in $others) { $r = Remove-ToRecycleBin $p; if ($r) { $problems += $r } else { $done++ } }
  [pscustomobject]@{ Done = $done; Problems = $problems }
}
# send every file in a duplicate set to the Recycle Bin. The caller has already asked the user.
# Paths are de-duplicated (case-insensitive) so a set that lists the same path twice only deletes once.
function Invoke-DeleteAllCopies($group) {
  $seen = @{}; $paths = @()
  foreach ($f in @($group.files)) {
    $p = [string]$f.path
    if (-not $p) { continue }
    $k = $p.ToLowerInvariant()
    if ($seen.ContainsKey($k)) { continue }
    $seen[$k] = $true
    $paths += $p
  }
  if (-not $paths.Count) { return [pscustomobject]@{ Done = 0; Problems = @('No files in this set.') } }
  $done = 0; $problems = @()
  foreach ($p in $paths) {
    $r = Remove-ToRecycleBin $p 'Duplicate all copies'
    if ($r) { $problems += $r } else { $done++ }
  }
  [pscustomobject]@{ Done = $done; Problems = $problems }
}
