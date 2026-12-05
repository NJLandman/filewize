<#
  FileWize v2.1 (Find + Duplicates + Cleanup). Trimmed 6 Nov 2026; Cleanup Delete 6 Nov 2026; empty-folder Delete 6 Nov 2026; Delete all copies 6 Nov 2026.
  Finds files by name, by the words inside them and by what they are about; finds exact and near copies;
  lists same filenames in more than one folder, large files, and empty folders.
  From Cleanup you can send a selected file or empty folder to the Recycle Bin after you confirm. From Duplicates you can keep one, keep both, or delete all copies (Recycle Bin, after you confirm). Nothing is moved or renamed unless you confirm it first.
  FileWize does not start with Windows, has no tray icon, and does not file or tidy the Desktop.
  The search engine is a companion program in .\engine (portable Python + a small offline model).
  It listens on 127.0.0.1 only and keeps its index on this computer (%LOCALAPPDATA%\FileWize\index).
  Files: FileWize.ps1 (this, read-only in the Store package). settings.json, activity.json, activity-log.csv, errors.log,
  licence.json and index\ live in %LOCALAPPDATA%\FileWize (Windows removes them when the Store app is uninstalled).
  FileWize is paid: US$24.99 per year through the Microsoft Store, no trial. See the SUBSCRIPTION part.
#>
param(
  [string]$Settings = '',   # other settings file (used for testing in a sandbox)
  [switch]$NoGui,           # load the engine only (for testing)
  [string]$EngineData = '', # other index folder (tests)
  [switch]$Quit             # ask a running FileWize to close
)

$script:AppName = 'FileWize'
$script:AppDir  = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
# 9 Nov 2026: everything FileWize writes lives in %LOCALAPPDATA%\FileWize (the Store install folder is read-only)
$script:DataHome = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'FileWize' } else { Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'FileWize' }
$script:DefaultSettingsPath = Join-Path $script:DataHome 'settings.json'
if (-not $Settings) { $Settings = $script:DefaultSettingsPath }
$script:SettingsPath = [IO.Path]::GetFullPath($Settings)
$script:IsRealInstall = ($script:SettingsPath -ieq [IO.Path]::GetFullPath($script:DefaultSettingsPath))
$script:DataDir      = Split-Path -Parent $script:SettingsPath
try { [void][IO.Directory]::CreateDirectory($script:DataDir) } catch {}
# one-time move from an older copy that kept its files beside the script (never overwrites)
if ($script:IsRealInstall -and -not (Test-Path -LiteralPath $script:SettingsPath)) {
  foreach ($n in 'settings.json', 'activity.json', 'activity-log.csv') {
    $old = Join-Path $script:AppDir $n
    if ((Test-Path -LiteralPath $old) -and -not (Test-Path -LiteralPath (Join-Path $script:DataDir $n))) { try { Copy-Item -LiteralPath $old -Destination $script:DataDir } catch {} }
  }
}
$script:ActivityPath = Join-Path $script:DataDir 'activity.json'
$script:CsvPath      = Join-Path $script:DataDir 'activity-log.csv'
$script:ErrPath      = Join-Path $script:DataDir 'errors.log'
$script:IconPath     = Join-Path $script:AppDir 'FileWize.ico'
$script:LogoPath     = Join-Path $script:AppDir 'FileWize-256.png'
$script:SealPath     = Join-Path $script:AppDir 'NJLandman-seal.png'
$script:Utf8 = New-Object System.Text.UTF8Encoding($false)

# =====================================================================
#  ENGINE  (no windows here)
# =====================================================================
function Write-ErrLog([string]$msg) {
  try { [IO.File]::AppendAllText($script:ErrPath, ((Get-Date).ToString('yyyy-MM-dd HH:mm:ss') + '  ' + $msg + "`r`n"), $script:Utf8) } catch {}
}

function Get-DefaultRules {
  $pics   = @('jpg','jpeg','png','gif','heic','heif','bmp','webp','tif','tiff','dng','cr2','nef','arw','raw')
  $docs   = @('pdf','doc','docx','txt','rtf','odt','pages','eml','msg','xps','oxps')
  $sheets = @('xls','xlsx','xlsm','csv','ods','numbers')
  @(
    [ordered]@{ name='Screenshots';   folder='Screenshots';   words=@('screenshot','screen shot','screen-shot','skermkiek','skermgreep','snip','snipping'); types=$pics }
    [ordered]@{ name='Photos';        folder='Photos';        words=@(); types=$pics }
    [ordered]@{ name='Videos';        folder='Videos';        words=@(); types=@('mp4','mov','avi','mkv','wmv','m4v','webm','3gp','mpg','mpeg') }
    [ordered]@{ name='Music';         folder='Music';         words=@(); types=@('mp3','wav','m4a','flac','aac','ogg','wma','opus') }
    [ordered]@{ name='Installers';    folder='Installers';    words=@(); types=@('exe','msi','msix','msixbundle','appx','appxbundle') }
    [ordered]@{ name='Archives';      folder='Archives';      words=@(); types=@('zip','rar','7z','tar','gz','tgz','bz2','xz','iso') }
    [ordered]@{ name='Spreadsheets';  folder='Spreadsheets';  words=@(); types=$sheets }
    [ordered]@{ name='Presentations'; folder='Presentations'; words=@(); types=@('ppt','pptx','pps','ppsx','odp','key') }
    [ordered]@{ name='Documents';     folder='Documents';     words=@(); types=$docs }
  )
}

function New-DefaultSettings {
  [pscustomobject][ordered]@{
    version           = 2
    paused            = $true
    autoFile          = $false
    watchDownloads    = $false
    watchDesktop      = $true
    downloadsFolder   = (Join-Path $env:USERPROFILE 'Downloads')
    desktopFolder     = [Environment]::GetFolderPath('Desktop')
    destinationRoot   = (Join-Path $env:USERPROFILE 'Documents\FileWize')
    startWithWindows  = $false
    showNotifications = $true
    waitSeconds       = 10
    otherFolder       = 'Other'
    searchFolders     = @(Get-DefaultSearchFolders)
    includeCloud      = $false
    readingPaused     = $false
    rules             = @(Get-DefaultRules | ForEach-Object { [pscustomobject]$_ })
  }
}

function Write-JsonFile([string]$path, $obj) {
  $json = ConvertTo-Json -InputObject $obj -Depth 8
  if ($null -eq $json -or $json -eq '') { $json = '[]' }
  $tmp = $path + '.tmp'
  [IO.File]::WriteAllText($tmp, $json, $script:Utf8)
  [IO.File]::Copy($tmp, $path, $true)
  [IO.File]::Delete($tmp)   # only our own temp file
}

function Read-Settings {
  $def = New-DefaultSettings
  $cfg = $null
  if (Test-Path -LiteralPath $script:SettingsPath) {
    try { $cfg = [IO.File]::ReadAllText($script:SettingsPath) | ConvertFrom-Json } catch { Write-ErrLog "settings unreadable: $_" }
  }
  if (-not $cfg) { $cfg = $def }
  foreach ($p in $def.PSObject.Properties) {
    if (-not ($cfg.PSObject.Properties.Name -contains $p.Name)) { $cfg | Add-Member -NotePropertyName $p.Name -NotePropertyValue $p.Value }
  }
  if (-not $cfg.rules -or @($cfg.rules).Count -eq 0) { $cfg.rules = $def.rules }
  $oldNames = @('Invoices','Bank statements','Contracts','Medical')
  $hasOld = @($cfg.rules | Where-Object { $oldNames -contains [string]$_.name }).Count -gt 0
  if ($hasOld -or [int]$cfg.version -lt 2) {
    $cfg.version = 2
    $cfg.rules = $def.rules
    $cfg.autoFile = $false
    $cfg.paused = $true
    $cfg.watchDownloads = $false
    $cfg.watchDesktop = $true
    $script:Cfg = $cfg
    Save-Settings
    return
  }
  if (-not ($cfg.PSObject.Properties.Name -contains 'autoFile')) { $cfg | Add-Member -NotePropertyName 'autoFile' -NotePropertyValue $false }
  $script:Cfg = $cfg
  if (-not (Test-Path -LiteralPath $script:SettingsPath)) { Save-Settings }
}
function Save-Settings { try { Write-JsonFile $script:SettingsPath $script:Cfg } catch { Write-ErrLog "save settings: $_" } }

# ---------- activity log ----------
function Read-Activity {
  $script:Activity = New-Object System.Collections.ArrayList
  if (Test-Path -LiteralPath $script:ActivityPath) {
    try {
      $data = [IO.File]::ReadAllText($script:ActivityPath) | ConvertFrom-Json
      foreach ($e in @($data)) { if ($e -and $e.id) { [void]$script:Activity.Add($e) } }
    } catch { Write-ErrLog "activity unreadable: $_" }
  }
}
function Save-Activity {
  while ($script:Activity.Count -gt 5000) { $script:Activity.RemoveAt(0) }
  try { Write-JsonFile $script:ActivityPath @($script:Activity.ToArray()) } catch { Write-ErrLog "save activity: $_" }
}
function Add-CsvLog([string]$action, [string]$from, [string]$to, [string]$category) {
  try {
    if (-not (Test-Path -LiteralPath $script:CsvPath)) { [IO.File]::WriteAllText($script:CsvPath, "Time,Action,From,To,Category`r`n", $script:Utf8) }
    $q = { param($s) '"' + ([string]$s).Replace('"', '""') + '"' }
    $line = (@((Get-Date).ToString('yyyy-MM-dd HH:mm:ss'), $action, $from, $to, $category) | ForEach-Object { & $q $_ }) -join ','
    [IO.File]::AppendAllText($script:CsvPath, $line + "`r`n", $script:Utf8)
  } catch { Write-ErrLog "csv: $_" }
}

# ---------- deciding where a file goes ----------
function Get-NameTokens([string]$name) {
  $s = [regex]::Replace($name, '(?<=\p{Ll})(?=\p{Lu})', ' ')            # TaxInvoice -> Tax Invoice
  $s = $s.ToLowerInvariant()
  $s = [regex]::Replace($s, '(?<=\p{L})(?=\d)|(?<=\d)(?=\p{L})', ' ')   # inv2024 -> inv 2024
  $s = [regex]::Replace($s, '[^\p{L}\d]+', ' ')
  ' ' + $s.Trim() + ' '
}

function Get-Rule([string]$fileName) {
  $ext = [IO.Path]::GetExtension($fileName).TrimStart('.').ToLowerInvariant()
  $tok = Get-NameTokens ([IO.Path]::GetFileNameWithoutExtension($fileName))
  if ($ext) {
    foreach ($r in @($script:Cfg.rules)) {
      if (@($r.types) -notcontains $ext) { continue }
      $w = @($r.words | Where-Object { $_ })
      if ($w.Count -eq 0) { return $r }
      foreach ($k in $w) { if ($tok.Contains(' ' + (Get-NameTokens $k).Trim() + ' ')) { return $r } }
    }
  }
  [pscustomobject]@{ name = 'Other'; folder = $script:Cfg.otherFolder; words = @(); types = @() }
}

function Get-CleanName([string]$base) {
  $n = $base -replace '_', ' '
  $n = $n -replace '\s*\(\d{1,3}\)', ' '                          # (1) (2) ...
  $n = $n -replace '(?i)^\s*copy of\s+', ''                       # Copy of X
  $n = $n -replace '(?i)\s*-\s*copy\b', ' '                       # X - Copy
  $n = $n -replace '(?i)(?<=\S)\s+copy\s*$', ''                   # X copy
  $n = $n -replace '(?i)(?<=\S)[\s\-]+final(?:[\s\-]+final)*\b', ' '  # X final / X final-final
  $n = $n -replace '\s{2,}', ' '
  $n = $n.Trim(' ', '-', '.', ',')
  if (-not $n) { $n = 'File' }
  if ($n.Length -gt 120) { $n = $n.Substring(0, 120).TrimEnd() }
  if ([char]::IsLower($n[0])) { $n = $n.Substring(0, 1).ToUpper() + $n.Substring(1) }
  $n
}

function Get-TargetName($fi) {
  $clean = Get-CleanName ([IO.Path]::GetFileNameWithoutExtension($fi.Name))
  if ($clean -match '^\d{4}-\d{2}-\d{2}(\s|$)') { $name = $clean }
  else { $name = $fi.LastWriteTime.ToString('yyyy-MM-dd') + ' ' + $clean }
  ,@($name, $fi.Extension.ToLowerInvariant())
}

function Get-FreePath([string]$dir, [string]$name, [string]$ext, $reserved) {
  $p = [IO.Path]::Combine($dir, $name + $ext); $i = 2
  while ((Test-Path -LiteralPath $p) -or ($reserved -and $reserved.Contains($p.ToLowerInvariant()))) {
    $p = [IO.Path]::Combine($dir, "$name ($i)$ext"); $i++
  }
  if ($reserved) { [void]$reserved.Add($p.ToLowerInvariant()) }
  $p
}

# ---------- is a file ready to be moved? ----------
$script:IgnoreExt = @('.crdownload','.part','.partial','.tmp','.temp','.download','.opdownload','.lnk','.url','.ini','.aria2','.ytdl','.!ut','.!qb','.adadownload','.dtapart')
function Test-Ignored($fi) {
  if ($fi.PSIsContainer) { return 'folder' }
  if ($script:IgnoreExt -contains $fi.Extension.ToLowerInvariant()) { return 'unfinished download or shortcut' }
  if ($fi.Name -like '~$*' -or $fi.Name.StartsWith('.') -or $fi.Name -ieq 'thumbs.db' -or $fi.Name -ieq 'desktop.ini') { return 'system file' }
  $a = [int]$fi.Attributes
  if ($a -band 0x6) { return 'hidden or system file' }                     # Hidden | System
  if ($a -band (0x1000 -bor 0x40000 -bor 0x400000)) { return 'online-only OneDrive file' }  # Offline | RecallOnOpen | RecallOnDataAccess
  return $null
}
function Test-WasUndone($fi) {
  $stamp = "$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
  foreach ($e in $script:Activity) {
    if ($e.status -eq 'Undone' -and $e.restoredTo -ieq $fi.FullName -and $e.stamp -eq $stamp) { return $true }
  }
  $false
}
# returns: ready | wait:<why> | skip:<why> | undone | gone
function Get-FileState([string]$path, [hashtable]$memo) {
  if (-not (Test-Path -LiteralPath $path)) { return 'gone' }
  try { $fi = Get-Item -LiteralPath $path -Force -ErrorAction Stop } catch { return 'gone' }
  $ig = Test-Ignored $fi; if ($ig) { return "skip:$ig" }
  foreach ($sx in '.crdownload', '.part', '.download', '.partial') { if (Test-Path -LiteralPath ($path + $sx)) { return 'wait:still downloading' } }
  $newest = $fi.LastWriteTime; if ($fi.CreationTime -gt $newest) { $newest = $fi.CreationTime }
  if (((Get-Date) - $newest).TotalSeconds -lt [double]$script:Cfg.waitSeconds) { return 'wait:just arrived' }
  if ($fi.Length -eq 0) { return 'wait:empty file' }
  if ($memo) {
    if ($memo.ContainsKey('size') -and $memo['size'] -ne $fi.Length) { $memo['size'] = $fi.Length; return 'wait:still growing' }
    $memo['size'] = $fi.Length
  }
  try { $fs = [IO.File]::Open($path, 'Open', 'Read', 'None'); $fs.Close() } catch { return 'wait:open in another program' }
  if (Test-WasUndone $fi) { return 'undone' }
  'ready'
}

# ---------- moving and putting back ----------
function Move-OneFile([string]$path, [string]$batch) {
  throw 'Filing is switched off. FileWize finds and compares files; it does not move them.'
  $fi = Get-Item -LiteralPath $path -Force -ErrorAction Stop
  $rule = Get-Rule $fi.Name
  $nm = Get-TargetName $fi
  $dir = [IO.Path]::Combine($script:Cfg.destinationRoot, $rule.folder)
  [void][IO.Directory]::CreateDirectory($dir)
  $dest = $null
  for ($try = 0; $try -lt 5; $try++) {
    $cand = Get-FreePath $dir $nm[0] $nm[1] $null
    try { [IO.File]::Move($fi.FullName, $cand); $dest = $cand; break }          # File.Move never overwrites
    catch [System.IO.IOException] { if (Test-Path -LiteralPath $cand) { continue } else { throw } }
  }
  if (-not $dest) { throw "Could not find a free name for $($fi.Name)" }
  $e = [pscustomobject][ordered]@{
    id = [guid]::NewGuid().ToString('N').Substring(0, 12); batch = $batch; time = (Get-Date).ToString('s')
    name = $fi.Name; original = $fi.FullName; filed = $dest; newName = [IO.Path]::GetFileName($dest)
    category = $rule.name; folder = $rule.folder; status = 'Filed'; undoneTime = ''; restoredTo = ''; stamp = ''
  }
  [void]$script:Activity.Add($e)
  Save-Activity
  Add-CsvLog 'Filed' $e.original $e.filed $e.category
  $e
}

# returns $null when it worked, otherwise a plain-English problem
function Undo-Entry($e) {
  if ($e.status -ne 'Filed') { return "'$($e.name)' was already put back." }
  if (-not (Test-Path -LiteralPath $e.filed)) { return "I can't find '$($e.newName)' any more. It may have been moved or renamed since." }
  $odir = Split-Path -Parent $e.original
  [void][IO.Directory]::CreateDirectory($odir)
  $back = $null
  for ($try = 0; $try -lt 5; $try++) {
    $cand = Get-FreePath $odir ([IO.Path]::GetFileNameWithoutExtension($e.original)) ([IO.Path]::GetExtension($e.original)) $null
    try { [IO.File]::Move($e.filed, $cand); $back = $cand; break }
    catch [System.IO.IOException] { if (Test-Path -LiteralPath $cand) { continue } else { return "'$($e.newName)' is open in another program. Close it and try again." } }
    catch { return "Windows would not let me move '$($e.newName)' back ($($_.Exception.Message))." }
  }
  if (-not $back) { return "Could not put '$($e.newName)' back." }
  $fi = Get-Item -LiteralPath $back -Force
  $e.status = 'Undone'; $e.undoneTime = (Get-Date).ToString('s'); $e.restoredTo = $back
  $e.stamp = "$($fi.Length)|$($fi.LastWriteTimeUtc.Ticks)"
  Save-Activity
  Add-CsvLog 'Put back' $e.filed $back $e.category
  $null
}

function Undo-Batch([string]$batch) {
  $done = 0; $problems = @()
  foreach ($e in @($script:Activity | Where-Object { $_.batch -eq $batch -and $_.status -eq 'Filed' })) {
    $p = Undo-Entry $e; if ($p) { $problems += $p } else { $done++ }
  }
  [pscustomobject]@{ Done = $done; Problems = $problems }
}
function Undo-Last {
  $last = $null
  for ($i = $script:Activity.Count - 1; $i -ge 0; $i--) { if ($script:Activity[$i].status -eq 'Filed') { $last = $script:Activity[$i]; break } }
  if (-not $last) { return [pscustomobject]@{ Done = 0; Problems = @('There is nothing to undo.') } }
  Undo-Batch $last.batch
}

# ---------- Tidy now ----------
function Get-WatchFolders {
  $f = @()
  if ($script:Cfg.watchDownloads -and $script:Cfg.downloadsFolder) { $f += [pscustomobject]@{ Label = 'Downloads'; Path = $script:Cfg.downloadsFolder } }
  if ($script:Cfg.watchDesktop -and $script:Cfg.desktopFolder)     { $f += [pscustomobject]@{ Label = 'Desktop';   Path = $script:Cfg.desktopFolder } }
  $f
}
function Get-TidyPlan {
  $items = New-Object System.Collections.ArrayList
  $skipped = @{}
  $reserved = New-Object 'System.Collections.Generic.HashSet[string]'
  foreach ($wf in Get-WatchFolders) {
    if (-not (Test-Path -LiteralPath $wf.Path)) { continue }
    foreach ($fi in @(Get-ChildItem -LiteralPath $wf.Path -File -Force -ErrorAction SilentlyContinue | Sort-Object Name)) {
      $st = Get-FileState $fi.FullName $null
      if ($st -eq 'ready' -or $st -eq 'undone') {
        $rule = Get-Rule $fi.Name; $nm = Get-TargetName $fi
        $dest = Get-FreePath ([IO.Path]::Combine($script:Cfg.destinationRoot, $rule.folder)) $nm[0] $nm[1] $reserved
        [void]$items.Add([pscustomobject]@{ Path = $fi.FullName; Name = $fi.Name; From = $wf.Label; Folder = $rule.folder; Category = $rule.name; NewName = [IO.Path]::GetFileName($dest); Tick = ($st -eq 'ready'); Note = $(if ($st -eq 'undone') { 'You put this back before' } else { '' }) })
      } elseif ($st -like 'wait:*' -or $st -like 'skip:online*') {
        $why = $st.Substring(5); if (-not $skipped.ContainsKey($why)) { $skipped[$why] = 0 }; $skipped[$why]++
      }
    }
  }
  [pscustomobject]@{ Items = $items; Skipped = $skipped }
}
function Invoke-Tidy($items) {
  return [pscustomobject]@{ Batch = ''; Moved = @(); Problems = @('Tidy is no longer part of FileWize. Nothing was moved.') }
  $batch = 'T' + (Get-Date).ToString('yyyyMMddHHmmss')
  $moved = @(); $problems = @()
  foreach ($it in $items) {
    $st = Get-FileState $it.Path $null
    if ($st -ne 'ready' -and $st -ne 'undone') { $problems += "'$($it.Name)' was left alone ($($st -replace '^\w+:',''))."; continue }
    try { $moved += Move-OneFile $it.Path $batch } catch { $problems += "'$($it.Name)' could not be moved ($($_.Exception.Message))."; Write-ErrLog "tidy $($it.Path): $_" }
  }
  [pscustomobject]@{ Batch = $batch; Moved = $moved; Problems = $problems }
}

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

# =====================================================================
#  SUBSCRIPTION (licence)  -  FileWize is paid from day one: US$24.99 per year, renews yearly, no trial.
#  The window asks the Store licence provider; it never talks to the Store itself.
#    FileWize.exe (the packaged launcher) answers  --licence / --buy --owner <hwnd> / --restore
#    with one line of JSON: {"ok":true,"active":true,"expires":"2027-11-09T08:00:00Z","everOwned":true,"price":"US$24.99"}
#    or {"ok":false,"error":"offline|cancelled|unavailable|..."}
#  This is the ONLY provider in the shipped app. There is no test switch and no clock override here:
#  the tests load tests/LicenceTestHooks.ps1 on top of this part (that file is never built into FileWize.ps1).
#  Resolve-Licence turns the Store's answer + the last good answer (licence.json) into one state.
#  licence.json is sealed with Windows DPAPI (this Windows user only), so a hand-edited file is ignored.
#  This part has no window code, so tests can load it on its own.
# =====================================================================
$script:PriceText = 'US$24.99'
$script:OfflineGraceDays = 7
$script:MaxCachedYearDays = 366      # a saved expiry can never be more than one paid year after the Store last answered
$script:LicenceCachePath = Join-Path $script:DataDir 'licence.json'
$script:Licence = $null
$script:ManageSubscriptionUrl = 'https://account.microsoft.com/services'
$script:StoreProblemMessage = 'The Microsoft Store did not answer, so nothing was charged. Please make sure FileWize was installed from the Microsoft Store, then try again.'

function ConvertTo-LicDate($v) {
  if ($null -eq $v -or [string]$v -eq '') { return $null }
  if ($v -is [datetime]) { return $v.ToUniversalTime() }
  try { return [DateTimeOffset]::Parse([string]$v, [Globalization.CultureInfo]::InvariantCulture).UtcDateTime } catch { return $null }
}
function Format-LicDate($d) { if ($null -eq $d) { return '' }; ([datetime]$d).ToLocalTime().ToString('d MMMM yyyy', [Globalization.CultureInfo]::GetCultureInfo('en-GB')) }
function ConvertTo-IsoUtc($d) { if ($null -eq $d) { return $null }; ([datetime]$d).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture) }
function Get-LicNow { [datetime]::UtcNow }

# ---------- the Store provider (FileWize.exe) ----------
function Invoke-LicenceHelper([string[]]$argList, [int]$timeoutSec = 120) {
  $exe = Join-Path $script:AppDir 'FileWize.exe'
  if (-not (Test-Path -LiteralPath $exe)) { return [pscustomobject]@{ ok = $false; error = 'unavailable' } }
  try {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe; $psi.Arguments = ($argList -join ' '); $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true; $psi.CreateNoWindow = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $out = $p.StandardOutput.ReadToEnd()
    if (-not $p.WaitForExit($timeoutSec * 1000)) { try { $p.Kill() } catch {}; return [pscustomobject]@{ ok = $false; error = 'timeout' } }
    $line = @($out -split "`r?`n" | Where-Object { $_.Trim().StartsWith('{') })[-1]
    if (-not $line) { return [pscustomobject]@{ ok = $false; error = 'no answer' } }
    return ($line | ConvertFrom-Json)
  } catch { Write-ErrLog "licence helper: $_"; return [pscustomobject]@{ ok = $false; error = 'helper failed' } }
}
function New-StoreLicenceProvider {
  [pscustomobject]@{
    Name    = 'store'
    Query   = { Invoke-LicenceHelper @('--licence') 60 }
    Buy     = { param([IntPtr]$owner) Invoke-LicenceHelper @('--buy', '--owner', ([string]$owner.ToInt64())) 900 }
    Restore = { Invoke-LicenceHelper @('--restore') 60 }
  }
}
function Get-LicenceProvider { New-StoreLicenceProvider }

# ---------- the rules (pure: answer + last good answer + now -> state) ----------
# states: active, grace (could not confirm a renewal, keeps working a few days), none (never subscribed),
#         expired, offline-new (never checked, no internet), check-needed (offline too long, or the clock was set back),
#         store-problem (the Store check could not run at all: not installed from the Store, helper failed or timed out)
# The saved answer is used ONLY when the Store helper says "offline". Its expiry is capped at the last good check
# + 366 days, and the 7-day grace is counted from that capped date.
function Resolve-Licence($answer, $cache, [datetime]$now) {
  $grace = $script:OfflineGraceDays
  $cExp = if ($cache) { ConvertTo-LicDate $cache.expires } else { $null }
  $cChecked = if ($cache) { ConvertTo-LicDate $cache.checked } else { $null }
  if ($cExp -and $cChecked -and $cExp -gt $cChecked.AddDays($script:MaxCachedYearDays)) { $cExp = $cChecked.AddDays($script:MaxCachedYearDays) }
  $everOwned = ($cache -and [bool]$cache.everOwned)
  $price = if ($answer -and $answer.price) { [string]$answer.price } elseif ($cache -and $cache.price) { [string]$cache.price } else { $script:PriceText }
  $r = [ordered]@{ state = ''; unlocked = $false; expires = $null; offline = $false; price = $price; graceUntil = $null; cache = $null; error = '' }
  if ($answer -and $answer.ok) {
    $exp = ConvertTo-LicDate $answer.expires
    $owned = ([bool]$answer.everOwned -or $everOwned -or [bool]$answer.active)
    $r.expires = $exp
    $r.cache = [pscustomobject]@{ active = [bool]$answer.active; expires = (ConvertTo-IsoUtc $exp); checked = (ConvertTo-IsoUtc $now); everOwned = $owned; price = $price }
    if ([bool]$answer.active -and (-not $exp -or $exp -gt $now)) { $r.state = 'active'; $r.unlocked = $true }
    elseif ($owned) { $r.state = 'expired' }
    else { $r.state = 'none' }
    return [pscustomobject]$r
  }
  $r.offline = $true; $r.error = if ($answer -and $answer.error) { [string]$answer.error } else { 'no answer' }
  if ($r.error -ne 'offline') {
    # the Store check could not run at all (unavailable, failed, timeout, helper failed, no answer, server): never unlock
    $r.offline = $false; $r.state = 'store-problem'
    return [pscustomobject]$r
  }
  # offline: use the last good answer from the Store, within its (capped) paid year + grace
  $r.expires = $cExp
  $clockBack = ($cChecked -and $now -lt $cChecked.AddDays(-1))   # the PC clock was set back (or the saved date is in the future)
  if ($cache -and [bool]$cache.active -and $cExp -and $cChecked -and -not $clockBack) {
    if ($now -lt $cExp) { $r.state = 'active'; $r.unlocked = $true }
    elseif ($now -lt $cExp.AddDays($grace)) { $r.state = 'grace'; $r.unlocked = $true; $r.graceUntil = $cExp.AddDays($grace) }
    else { $r.state = 'check-needed' }
  } elseif ($clockBack) { $r.state = 'check-needed' }
  elseif ($everOwned) { $r.state = 'expired' }
  else { $r.state = 'offline-new' }
  [pscustomobject]$r
}

# ---------- the saved last good answer (licence.json), sealed with DPAPI for this Windows user ----------
$script:LicenceSealEntropy = [Text.Encoding]::UTF8.GetBytes('FileWize licence cache v2')
function Protect-LicenceBytes([byte[]]$b) {
  Add-Type -AssemblyName System.Security
  [Security.Cryptography.ProtectedData]::Protect($b, $script:LicenceSealEntropy, [Security.Cryptography.DataProtectionScope]::CurrentUser)
}
function Unprotect-LicenceBytes([byte[]]$b) {
  Add-Type -AssemblyName System.Security
  [Security.Cryptography.ProtectedData]::Unprotect($b, $script:LicenceSealEntropy, [Security.Cryptography.DataProtectionScope]::CurrentUser)
}
function Read-LicenceCache {
  if (-not (Test-Path -LiteralPath $script:LicenceCachePath)) { return $null }
  try {
    $w = [IO.File]::ReadAllText($script:LicenceCachePath) | ConvertFrom-Json
    if ([int]$w.v -ne 2 -or -not $w.sealed) { return $null }            # plain or old files are ignored, never trusted
    $plain = Unprotect-LicenceBytes ([Convert]::FromBase64String([string]$w.sealed))
    return ([Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json)
  } catch { return $null }                                             # edited, copied from another user, or damaged
}
function Write-LicenceCache($c) {
  $json = ConvertTo-Json -InputObject $c -Depth 4 -Compress
  $sealed = [Convert]::ToBase64String((Protect-LicenceBytes ([Text.Encoding]::UTF8.GetBytes($json))))
  Write-JsonFile $script:LicenceCachePath ([pscustomobject]@{ v = 2; note = 'FileWize subscription check. Sealed by Windows for this user; edits make it invalid.'; sealed = $sealed })
}
function Save-LicenceResult($res) {
  if ($res.cache) { try { Write-LicenceCache $res.cache } catch { Write-ErrLog "licence cache: $_" } }
  $script:Licence = $res
  $res
}
function Update-Licence {
  $p = Get-LicenceProvider
  $a = try { & $p.Query } catch { Write-ErrLog "licence query: $_"; $null }
  Save-LicenceResult (Resolve-Licence $a (Read-LicenceCache) (Get-LicNow))
}
# returns @{ result; message } ; message is '' when it worked
function Invoke-LicenceBuy([IntPtr]$owner = [IntPtr]::Zero) {
  $p = Get-LicenceProvider
  $a = try { & $p.Buy $owner } catch { Write-ErrLog "licence buy: $_"; $null }
  if ($a -and -not $a.ok -and $a.error -eq 'cancelled') { return [pscustomobject]@{ result = $script:Licence; message = 'No payment was made. You can subscribe whenever you are ready.' } }
  $res = Save-LicenceResult (Resolve-Licence $a (Read-LicenceCache) (Get-LicNow))
  $msg = if ($res.unlocked) { '' } elseif ($res.state -eq 'store-problem') { $script:StoreProblemMessage } elseif ($res.offline) { 'FileWize could not reach the Microsoft Store. Please check your internet connection and try again.' } else { 'The payment did not go through. Nothing was charged. Please try again.' }
  [pscustomobject]@{ result = $res; message = $msg }
}
function Invoke-LicenceRestore {
  $p = Get-LicenceProvider
  $a = try { & $p.Restore } catch { Write-ErrLog "licence restore: $_"; $null }
  $res = Save-LicenceResult (Resolve-Licence $a (Read-LicenceCache) (Get-LicNow))
  $msg = if ($res.unlocked) { '' } elseif ($res.state -eq 'store-problem') { $script:StoreProblemMessage } elseif ($res.offline) { 'FileWize could not reach the Microsoft Store. Please check your internet connection and try again.' } else { 'No FileWize subscription was found for the Microsoft account on this PC. If you subscribed with a different account, sign in to the Microsoft Store with that account and try again.' }
  [pscustomobject]@{ result = $res; message = $msg }
}
function Test-LicenceUnlocked { if (-not $script:Licence) { [void](Update-Licence) }; [bool]$script:Licence.unlocked }

# ---------- the words on the subscribe screen (plain English; kept here so tests can read them) ----------
function Get-SubscribeText($lic) {
  $price = if ($lic -and $lic.price) { [string]$lic.price } else { $script:PriceText }
  $t = [ordered]@{
    title  = 'Welcome to FileWize'
    intro  = 'FileWize finds any file on this computer by its name, by the words inside it, or by what it is about. It also shows you copies, big forgotten files and empty folders, so you can tidy up with confidence.'
    points = @('Better search results: type a few words you remember and the right document comes up first.',
               'Exact copies and near copies side by side, so you choose what to keep.',
               'Everything stays on this computer. Nothing is deleted without asking you first, and deleted files go to the Recycle Bin.')
    price  = $price
    per    = 'per year'
    terms  = 'Renews every year. You can cancel any time in your Microsoft account, and FileWize keeps working until the end of the year you paid for.'
    trial  = 'There is no free trial. FileWize starts reading your folders as soon as you subscribe.'
    buy    = "Subscribe for $price a year"
    restore = 'I already subscribed'
    paidBy = 'Payment is handled safely by the Microsoft Store.'
    note   = ''
  }
  if ($lic) {
    switch ($lic.state) {
      'expired'      { $t.title = 'Your FileWize year has ended'; $t.intro = 'Thank you for using FileWize. Renew to carry on searching. Your folders, settings and index are all still here, so you can pick up where you left off.'; $t.buy = "Renew for $price a year"; $t.trial = '' }
      'offline-new'  { $t.note = 'FileWize needs the internet once to check your subscription with the Microsoft Store. Please connect, then choose "I already subscribed" or Subscribe.' }
      'store-problem' { $t.title = 'FileWize could not check your subscription'; $t.intro = 'The Microsoft Store did not answer. Please make sure FileWize was installed from the Microsoft Store and that you are signed in to the Store, then choose "I already subscribed". Your index and settings are safe.'; $t.trial = '' }
      'check-needed' { $t.title = 'Please connect to the internet'; $t.intro = 'FileWize has not been able to check your subscription with the Microsoft Store for a while. Connect to the internet and choose "I already subscribed". Your index and settings are safe.'; $t.trial = '' }
    }
  }
  [pscustomobject]$t
}
# the one-line subscription summary for Settings and the status line
function Get-LicenceSummary($lic) {
  if (-not $lic) { return 'Not checked yet.' }
  switch ($lic.state) {
    'active'       { if ($lic.expires) { return "Subscribed. Renews on $(Format-LicDate $lic.expires) at $($lic.price) a year." }; return "Subscribed ($($lic.price) a year)." }
    'grace'        { return "FileWize could not confirm your renewal with the Microsoft Store. It keeps working until $(Format-LicDate $lic.graceUntil); connect to the internet and it will check again." }
    'expired'      { return 'Your subscription has ended.' }
    'check-needed' { return 'Please connect to the internet so FileWize can check your subscription.' }
    'offline-new'  { return 'FileWize needs the internet once to check your subscription.' }
    'store-problem' { return 'FileWize could not check your subscription with the Microsoft Store.' }
    default        { return 'Not subscribed yet.' }
  }
}

# ---------- Start with Windows ----------
function Sync-Startup { }   # 9 Nov 2026: FileWize never touches the Startup folder

Read-Settings
if ($script:Cfg -and [bool]$script:Cfg.startWithWindows) { $script:Cfg.startWithWindows = $false; Save-Settings }
Read-Activity

# v2: folders to search (first run, or settings from v1.2)
if (-not @($script:Cfg.searchFolders | Where-Object { $_ -and $_.path }).Count) { $script:Cfg.searchFolders = @(Get-DefaultSearchFolders); Save-Settings }
if ($NoGui) { return }

# =====================================================================
#  WINDOWS (WinForms)
# =====================================================================
# ---------- sharp text: FileWize scales itself per monitor (must run before any window exists) ----------
$script:DpiMode = 'unaware'
try {
  Add-Type -Namespace FileWizeDpi -Name Api -ErrorAction Stop -MemberDefinition @'
[DllImport("user32.dll", SetLastError = true)] public static extern bool SetProcessDpiAwarenessContext(IntPtr v);
[DllImport("shcore.dll")] public static extern int SetProcessDpiAwareness(int v);
[DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
[DllImport("user32.dll")] public static extern uint GetDpiForWindow(IntPtr h);
[DllImport("user32.dll")] public static extern uint GetDpiForSystem();
[DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(POINT p, int f);
[DllImport("shcore.dll")] public static extern int GetDpiForMonitor(IntPtr m, int t, out uint x, out uint y);
public struct POINT { public int X; public int Y; }
'@
  if ([FileWizeDpi.Api]::SetProcessDpiAwarenessContext([IntPtr]-4)) { $script:DpiMode = 'permonitorv2' }
  else { try { if ([FileWizeDpi.Api]::SetProcessDpiAwareness(2) -eq 0) { $script:DpiMode = 'permonitor' } } catch {} }
  if ($script:DpiMode -eq 'unaware') { if ([FileWizeDpi.Api]::SetProcessDPIAware()) { $script:DpiMode = 'system' } }
} catch { Write-ErrLog "dpi: $_" }

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
try { [System.Windows.Forms.Application]::SetUnhandledExceptionMode('CatchException') } catch {}
[System.Windows.Forms.Application]::add_ThreadException({ param($s, $e) Write-ErrLog "ui: $($e.Exception)" })

# ---------- one copy only ----------
$sha = New-Object System.Security.Cryptography.SHA1Managed
$hash = ([BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($script:SettingsPath.ToLowerInvariant())))).Replace('-', '').Substring(0, 10)
$created = $false
$script:Mutex = New-Object System.Threading.Mutex($true, "Local\FileWize_$hash", [ref]$created)
$script:ShowEvent = New-Object System.Threading.EventWaitHandle($false, 'AutoReset', "Local\FileWize_Show_$hash")
$script:QuitEvent = New-Object System.Threading.EventWaitHandle($false, 'AutoReset', "Local\FileWize_Quit_$hash")
if ($Quit) { if (-not $created) { [void]$script:QuitEvent.Set() } else { $script:Mutex.ReleaseMutex() }; exit }
if (-not $created) { [void]$script:ShowEvent.Set(); exit }

try {
  Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -ErrorAction Stop -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Windows.Forms;
namespace FileWizeUi {
  public class NoteForm : Form {
    protected override bool ShowWithoutActivation { get { return true; } }
    protected override CreateParams CreateParams { get { CreateParams cp = base.CreateParams; cp.ExStyle |= 0x08000000 | 0x00000080 | 0x00000008; return cp; } }
  }
  public static class Native {
    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
    [DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);
    [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT v, int s);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, string l);
  }
}
'@
  $script:HaveNative = $true
} catch { $script:HaveNative = $false; Write-ErrLog "native helpers: $_" }
if ($script:HaveNative) { try { [void][FileWizeUi.Native]::SetCurrentProcessExplicitAppUserModelID('Nico.FileWize') } catch {} }

# ---------- DPI helpers ----------
function Get-PointDpi([int]$x, [int]$y) {
  try {
    $p = New-Object FileWizeDpi.Api+POINT; $p.X = $x; $p.Y = $y
    $m = [FileWizeDpi.Api]::MonitorFromPoint($p, 2); $dx = [uint32]0; $dy = [uint32]0
    if ([FileWizeDpi.Api]::GetDpiForMonitor($m, 0, [ref]$dx, [ref]$dy) -eq 0 -and $dx -gt 0) { return [int]$dx }
  } catch {}
  try { return [int][FileWizeDpi.Api]::GetDpiForSystem() } catch { return 96 }
}
function Get-ScreenDpi($scr) { Get-PointDpi ($scr.Bounds.X + [int]($scr.Bounds.Width / 2)) ($scr.Bounds.Y + [int]($scr.Bounds.Height / 2)) }
function Get-WindowDpi($frm) { try { $d = [int][FileWizeDpi.Api]::GetDpiForWindow($frm.Handle); if ($d -gt 0) { return $d } } catch {}; 96 }
function Get-SystemDpi { try { [int][FileWizeDpi.Api]::GetDpiForSystem() } catch { 96 } }
if ($script:DpiMode -eq 'unaware') { function Get-PointDpi([int]$x, [int]$y) { 96 }; function Get-WindowDpi($frm) { 96 }; function Get-SystemDpi { 96 } }

$script:K = 1.0          # scale used while building a window (1.0 = 100%, 1.25 = 125%)
function S([double]$v) { [int][Math]::Round($v * $script:K) }
function SK([double]$v, [double]$k) { [int][Math]::Round($v * $k) }

# ---------- look ----------
function C([string]$hex) { [System.Drawing.ColorTranslator]::FromHtml($hex) }
function Mix-Color([System.Drawing.Color]$a, [System.Drawing.Color]$b, [double]$t) {
  [System.Drawing.Color]::FromArgb(255, [int]($a.R + ($b.R - $a.R) * $t), [int]($a.G + ($b.G - $a.G) * $t), [int]($a.B + ($b.B - $a.B) * $t))
}
$cNavy = C '#123A5A'; $cTeal = C '#1E9A8A'; $cOrange = C '#F0A23B'; $cCoral = C '#D9583F'
$cBg = C '#EEF2F6'; $cCard = [System.Drawing.Color]::White; $cBorder = C '#D5DDE6'
$cText = C '#1F2D3A'; $cSub = C '#5E6E7E'; $cTabOff = C '#E6ECF2'; $cGreyBtn = C '#A3AEB9'; $cFaint = C '#A9B4BF'
$cWhite = [System.Drawing.Color]::White; $cBlack = [System.Drawing.Color]::Black

# fonts: Segoe UI Variable (Windows 11), falling back to Segoe UI. Sizes are pixels at 100%.
$script:FontSpec = @{
  base  = @('Segoe UI Variable Text', 'Segoe UI', 14.5)
  list  = @('Segoe UI Variable Text', 'Segoe UI', 14.5)
  small = @('Segoe UI Variable Text', 'Segoe UI', 13)
  cap   = @('Segoe UI Variable Text Semibold', 'Segoe UI Semibold', 11.5)
  btn   = @('Segoe UI Variable Text Semibold', 'Segoe UI Semibold', 14.5)
  big   = @('Segoe UI Variable Display Semibold', 'Segoe UI Semibold', 25)
  title = @('Segoe UI Variable Display Semibold', 'Segoe UI Semibold', 34)
  sub   = @('Segoe UI Variable Text', 'Segoe UI', 14.5)
  find  = @('Segoe UI Variable Text', 'Segoe UI', 16.5)
  head  = @('Segoe UI Variable Display Semibold', 'Segoe UI Semibold', 17)
  icon  = @('Segoe Fluent Icons', 'Segoe MDL2 Assets', 17)
}
$script:FontCache = @{}
function Get-UiFont([string]$role, [double]$k) {
  $key = "$role|$k"
  if ($script:FontCache.ContainsKey($key)) { return $script:FontCache[$key] }
  $sp = $script:FontSpec[$role]; $px = [float]($sp[2] * $k); $f = $null
  foreach ($n in @($sp[0], $sp[1])) {
    $t = New-Object System.Drawing.Font($n, $px, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
    if ($t.Name.Length -ge 8 -and $n.StartsWith($t.Name)) { $f = $t; break } else { $t.Dispose() }
  }
  if (-not $f) { $f = New-Object System.Drawing.Font('Segoe UI', $px, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel) }
  $script:FontCache[$key] = $f; $f
}
function F([string]$role) { Get-UiFont $role $script:K }

$script:AppIcon = $null; $script:Logo = $null; $script:Seal = $null
try { $script:AppIcon = New-Object System.Drawing.Icon($script:IconPath) } catch { $script:AppIcon = [System.Drawing.SystemIcons]::Application }
try { $script:Logo = [System.Drawing.Image]::FromFile($script:LogoPath) } catch {}
try { $script:Seal = [System.Drawing.Image]::FromFile($script:SealPath) } catch {}
$script:tip = New-Object System.Windows.Forms.ToolTip

function RoundPath([System.Drawing.RectangleF]$r, [float]$rad) {
  $p = New-Object System.Drawing.Drawing2D.GraphicsPath; $d = $rad * 2
  $p.AddArc($r.X, $r.Y, $d, $d, 180, 90); $p.AddArc($r.Right - $d, $r.Y, $d, $d, 270, 90)
  $p.AddArc($r.Right - $d, $r.Bottom - $d, $d, $d, 0, 90); $p.AddArc($r.X, $r.Bottom - $d, $d, $d, 90, 90)
  $p.CloseFigure(); $p
}
function Set-DoubleBuffer($ctl) { $ctl.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]'NonPublic,Instance').SetValue($ctl, $true, $null) }
function Set-TitleBar($frm) {
  if (-not $script:HaveNative) { return }
  try {
    $cap = 0x005A3A12; $txt = 0x00FFFFFF; $one = 1
    [void][FileWizeUi.Native]::DwmSetWindowAttribute($frm.Handle, 20, [ref]$one, 4)
    [void][FileWizeUi.Native]::DwmSetWindowAttribute($frm.Handle, 35, [ref]$cap, 4)
    [void][FileWizeUi.Native]::DwmSetWindowAttribute($frm.Handle, 36, [ref]$txt, 4)
  } catch {}
}
function Draw-Text($g, [string]$text, $font, [int]$x, [int]$y, [int]$w, [int]$h, [System.Drawing.Color]$color, [string]$flags = 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding') {
  [System.Windows.Forms.TextRenderer]::DrawText($g, $text, $font, (New-Object System.Drawing.Rectangle($x, $y, $w, $h)), $color, [System.Windows.Forms.TextFormatFlags]$flags)
}

# ---------- framed, rounded buttons (same look everywhere) ----------
# light = a pale button with dark text (e.g. Cancel, inactive tabs)
function New-Btn([string]$text, [double]$x, [double]$y, [double]$w, [double]$h, [System.Drawing.Color]$color, $parent, [System.Drawing.Color]$bg = [System.Drawing.Color]::White, [System.Drawing.Color]$fore = [System.Drawing.Color]::White) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.SetBounds((S $x), (S $y), (S $w), (S $h))
  $b.FlatStyle = 'Flat'; $b.FlatAppearance.BorderSize = 0; $b.UseVisualStyleBackColor = $false
  $b.BackColor = $bg; $b.FlatAppearance.MouseOverBackColor = $bg; $b.FlatAppearance.MouseDownBackColor = $bg
  $b.Font = F 'btn'; $b.Cursor = [System.Windows.Forms.Cursors]::Hand; $b.UseMnemonic = $false
  $b.Tag = @{ color = $color; fore = $fore; bg = $bg; hover = $false; down = $false; k = $script:K }
  Set-DoubleBuffer $b
  $b.Add_MouseEnter({ $this.Tag.hover = $true; $this.Invalidate() })
  $b.Add_MouseLeave({ $this.Tag.hover = $false; $this.Tag.down = $false; $this.Invalidate() })
  $b.Add_MouseDown({ $this.Tag.down = $true; $this.Invalidate() })
  $b.Add_MouseUp({ $this.Tag.down = $false; $this.Invalidate() })
  $b.Add_EnabledChanged({ $this.Invalidate() })
  $b.Add_Paint({
    param($s, $e)
    $t = $s.Tag; $k = [double]$t.k; $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'; $g.Clear($t.bg)
    $base = $t.color
    $light = (($base.R * 0.299 + $base.G * 0.587 + $base.B * 0.114) -gt 190)
    if (-not $s.Enabled) { $base = $cGreyBtn; $light = $false }
    $fill = $base
    if ($t.down) { $fill = Mix-Color $base $cBlack 0.10 }
    elseif ($t.hover) { if ($light) { $fill = Mix-Color $base $cNavy 0.07 } else { $fill = Mix-Color $base $cWhite 0.14 } }
    $w = [float]($s.Width); $h = [float]($s.Height)
    $rad = [float][Math]::Min(10 * $k, ($h - 2) / 2)
    $outer = RoundPath (New-Object System.Drawing.RectangleF(0.75, 0.75, ($w - 1.5), ($h - 1.5))) $rad
    $br = New-Object System.Drawing.SolidBrush($fill); $g.FillPath($br, $outer); $br.Dispose()
    # outer edge: a slightly darker shade of the fill
    $edgeCol = if ($light) { [System.Drawing.Color]::FromArgb(90, $cNavy) } else { Mix-Color $base $cBlack 0.22 }
    $pe = New-Object System.Drawing.Pen($edgeCol, [float](1.0 * $k)); $g.DrawPath($pe, $outer); $pe.Dispose(); $outer.Dispose()
    # inner frame: a clean white line just inside the edge
    $ins = [float](2.6 * $k); $pw = [float](1.6 * $k)
    $inner = RoundPath (New-Object System.Drawing.RectangleF($ins, $ins, ($w - 2 * $ins), ($h - 2 * $ins))) ([float][Math]::Max(2, $rad - $ins + 0.5))
    $alpha = if ($t.hover) { 255 } else { 205 }
    $pi = New-Object System.Drawing.Pen([System.Drawing.Color]::FromArgb($alpha, 255, 255, 255), $pw); $g.DrawPath($pi, $inner); $pi.Dispose(); $inner.Dispose()
    $fc = if ($s.Enabled) { $t.fore } else { $cWhite }
    [System.Windows.Forms.TextRenderer]::DrawText($g, $s.Text, $s.Font, $s.ClientRectangle, $fc, [System.Windows.Forms.TextFormatFlags]'HorizontalCenter, VerticalCenter, SingleLine, EndEllipsis')
  })
  $parent.Controls.Add($b); $b
}
function Set-BtnColor($b, [System.Drawing.Color]$color, [System.Drawing.Color]$fore) { $b.Tag.color = $color; $b.Tag.fore = $fore; $b.Invalidate() }

function New-Card([double]$x, [double]$y, [double]$w, [double]$h, $parent) {
  $p = New-Object System.Windows.Forms.Panel
  $p.SetBounds((S $x), (S $y), (S $w), (S $h)); $p.BackColor = $cBg
  $p.Tag = @{ k = $script:K }
  Set-DoubleBuffer $p
  $p.Add_Paint({
    param($s, $e)
    $k = [double]$s.Tag.k; $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
    $sh = RoundPath (New-Object System.Drawing.RectangleF(1, [float](3 * $k), ($s.Width - 3), ($s.Height - 2 - 3 * $k))) ([float](14 * $k))
    $b1 = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(24, 18, 58, 90)); $g.FillPath($b1, $sh); $b1.Dispose()
    $rp = RoundPath (New-Object System.Drawing.RectangleF(0.5, 0.5, ($s.Width - 3), ($s.Height - 2 - 3 * $k))) ([float](14 * $k))
    $g.FillPath([System.Drawing.Brushes]::White, $rp)
    $pen = New-Object System.Drawing.Pen($cBorder, [float]$k); $g.DrawPath($pen, $rp); $pen.Dispose()
  })
  $parent.Controls.Add($p); $p
}
function New-Lbl([string]$text, [double]$x, [double]$y, [double]$w, [double]$h, $parent, [string]$font = 'base', [System.Drawing.Color]$color = $cText) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.SetBounds((S $x), (S $y), (S $w), (S $h)); $l.Font = F $font; $l.ForeColor = $color; $l.BackColor = $cCard
  $l.UseMnemonic = $false
  $parent.Controls.Add($l); $l
}
function New-Check([string]$text, [double]$x, [double]$y, [double]$w, $parent) {
  $c = New-Object System.Windows.Forms.CheckBox
  $c.Text = $text; $c.SetBounds((S $x), (S $y), (S $w), (S 28)); $c.Font = F 'base'; $c.ForeColor = $cText; $c.BackColor = $cCard
  $c.Cursor = [System.Windows.Forms.Cursors]::Hand; $c.UseMnemonic = $false
  $parent.Controls.Add($c); $c
}
function New-List([double]$x, [double]$y, [double]$w, [double]$h, $parent, [array]$cols) {
  $lv = New-Object System.Windows.Forms.ListView
  $lv.SetBounds((S $x), (S $y), (S $w), (S $h)); $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.HideSelection = $false
  $lv.BorderStyle = 'FixedSingle'; $lv.Font = F 'list'; $lv.ForeColor = $cText; $lv.HeaderStyle = 'Nonclickable'; $lv.MultiSelect = $false; $lv.ShowItemToolTips = $true
  foreach ($c in $cols) { [void]$lv.Columns.Add($c[0], (S $c[1])) }
  Set-DoubleBuffer $lv
  $parent.Controls.Add($lv); $lv
}
function Show-InFolder([string]$path) {
  if ($path -and (Test-Path -LiteralPath $path)) { Start-Process explorer.exe "/select,`"$path`"" }
  elseif ($path -and (Test-Path -LiteralPath (Split-Path -Parent $path))) { Start-Process explorer.exe "`"$(Split-Path -Parent $path)`"" }
}
function Open-File([string]$path) { if ($path -and (Test-Path -LiteralPath $path)) { try { Start-Process -FilePath $path } catch { Show-InFolder $path } } }
function Get-WindowRect($frm) {
  $r = $frm.Bounds
  if ($script:HaveNative) {
    try { $rc = New-Object FileWizeUi.Native+RECT; if ([FileWizeUi.Native]::DwmGetWindowAttribute($frm.Handle, 9, [ref]$rc, 16) -eq 0 -and $rc.Right -gt $rc.Left) { $r = [System.Drawing.Rectangle]::FromLTRB($rc.Left, $rc.Top, $rc.Right, $rc.Bottom) } } catch {}
  }
  $r
}
# the screen a new pop-up should appear on: where FileWize's window is, else where the mouse is
function Get-TargetScreen {
  if ($script:Form -and $script:Form.Visible) { return [System.Windows.Forms.Screen]::FromControl($script:Form) }
  [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position)
}

# =====================================================================
#  SMALL CORNER MESSAGE ("Filed X as Y  [Undo]")
# =====================================================================
$script:Note = $null; $script:NoteUndo = $null; $script:NoteOpen = $null
function Close-Note { if ($script:Note) { try { $script:NoteTimer.Stop(); $script:Note.Close(); $script:Note.Dispose() } catch {}; $script:Note = $null } }
$script:NoteTimer = New-Object System.Windows.Forms.Timer
$script:NoteTimer.Interval = 9000
$script:NoteTimer.Add_Tick({ Close-Note })

# undo = @{ batch='...' } or $null ; open = path to show in folder
function Show-Note([string]$title, [string]$detail, $undo, [string]$open, [switch]$Force) {
  if (-not $Force -and -not $script:Cfg.showNotifications) { return }
  Close-Note
  $script:NoteUndo = $undo; $script:NoteOpen = $open
  $scr = Get-TargetScreen
  $saveK = $script:K; $script:K = (Get-ScreenDpi $scr) / 96.0
  try {
    if ($script:HaveNative) { $n = New-Object FileWizeUi.NoteForm } else { $n = New-Object System.Windows.Forms.Form; $n.TopMost = $true }
    $n.AutoScaleMode = 'None'
    $n.FormBorderStyle = 'None'; $n.StartPosition = 'Manual'; $n.ShowInTaskbar = $false
    $n.ClientSize = New-Object System.Drawing.Size((S 430), (S 124)); $n.BackColor = $cCard; $n.Font = F 'base'
    $n.Text = 'FileWize'
    Set-DoubleBuffer $n
    $n.Tag = @{ title = $title; detail = $detail; k = $script:K }
    $n.Add_Paint({
      param($s, $e)
      $k = [double]$s.Tag.k; $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
      $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point(0, 0)), (New-Object System.Drawing.Point(0, $s.Height)), $cNavy, $cTeal)
      $g.FillRectangle($lg, 0, 0, (SK 6 $k), $s.Height); $lg.Dispose()
      if ($script:Logo) { $g.InterpolationMode = 'HighQualityBicubic'; $g.DrawImage($script:Logo, (SK 20 $k), (SK 16 $k), (SK 46 $k), (SK 46 $k)) }
      Draw-Text $g $s.Tag.title (Get-UiFont 'btn' $k) (SK 80 $k) (SK 12 $k) ($s.Width - (SK 116 $k)) (SK 24 $k) $cNavy
      Draw-Text $g $s.Tag.detail (Get-UiFont 'small' $k) (SK 80 $k) (SK 38 $k) ($s.Width - (SK 94 $k)) (SK 40 $k) $cSub 'Left, Top, WordBreak, EndEllipsis, NoPadding'
      $pen = New-Object System.Drawing.Pen($cBorder); $g.DrawRectangle($pen, 0, 0, ($s.Width - 1), ($s.Height - 1)); $pen.Dispose()
    })
    $x = New-Object System.Windows.Forms.Label
    $x.Text = 'x'; $x.Font = F 'btn'; $x.ForeColor = $cSub; $x.BackColor = $cCard; $x.TextAlign = 'MiddleCenter'
    $x.SetBounds((S 396), (S 6), (S 28), (S 26)); $x.Cursor = [System.Windows.Forms.Cursors]::Hand
    $x.Add_Click({ Close-Note }); $n.Controls.Add($x)
    $bx = 80
    if ($undo) {
      $u = New-Btn 'Undo' $bx 82 96 32 $cCoral $n
      $u.Add_Click({
        $what = $script:NoteUndo; Close-Note
        if ($what) { $r = Undo-Batch $what.batch; Refresh-Activity; Report-Undo $r }
      })
      $bx += 106
    }
    if ($open) {
      $o = New-Btn 'Show me' $bx 82 110 32 $cNavy $n
      $o.Add_Click({ $p = $script:NoteOpen; Close-Note; Show-InFolder $p })
    }
    $n.Add_MouseEnter({ $script:NoteTimer.Stop(); $script:NoteTimer.Start() })
    $wa = $scr.WorkingArea
    $n.Location = New-Object System.Drawing.Point(($wa.Right - $n.Width - (S 16)), ($wa.Bottom - $n.Height - (S 16)))
  } finally { $script:K = $saveK }
  $script:Note = $n
  $n.Show()
  if ($script:HaveNative) { try { $two = 2; [void][FileWizeUi.Native]::DwmSetWindowAttribute($n.Handle, 33, [ref]$two, 4) } catch {} }
  $script:NoteTimer.Stop(); $script:NoteTimer.Start()
}

function Report-Undo($r) {
  if ($r.Problems.Count -gt 0 -and $r.Done -eq 0) { Set-Status ($r.Problems -join ' ') $cCoral; Show-Note 'Could not put it back' ($r.Problems[0]) $null $null -Force; return }
  $msg = if ($r.Done -eq 1) { 'Put 1 file back where it was.' } else { "Put $($r.Done) files back where they were." }
  if ($r.Problems.Count) { $msg += ' ' + ($r.Problems -join ' ') }
  Set-Status $msg $cTeal
}

# =====================================================================
#  MAIN WINDOW  (search first; built for the DPI of its monitor, rebuilt if moved to other scaling)
# =====================================================================
$cTint = C '#E3F3F1'; $cPanel = C '#F7F9FB'; $cNoteBg = C '#EAF1F8'
function Format-Size([double]$b) {
  if ($b -lt 1024) { return "$([int]$b) bytes" }
  if ($b -lt 1MB) { return ('{0:0} KB' -f ($b / 1KB)) }
  if ($b -lt 1GB) { return ('{0:0.0} MB' -f ($b / 1MB)) }
  '{0:0.00} GB' -f ($b / 1GB)
}
function Format-When([double]$epoch) {
  $t = [DateTimeOffset]::FromUnixTimeMilliseconds([long]($epoch * 1000)).LocalDateTime
  if ($t.Date -eq (Get-Date).Date) { return 'Today ' + $t.ToString('HH:mm') }
  if ($t.Date -eq (Get-Date).Date.AddDays(-1)) { return 'Yesterday' }
  if ($t.Year -eq (Get-Date).Year) { return $t.ToString('d MMM') }
  $t.ToString('d MMM yyyy')
}
$script:KindLabel = @{ pdf = 'PDF'; word = 'Word'; sheet = 'Spreadsheet'; slides = 'Presentation'; text = 'Text or note'; email = 'Saved email'; image = 'Picture'; video = 'Video'; audio = 'Sound'; archive = 'Archive'; other = 'File' }

$form = New-Object System.Windows.Forms.Form
$script:Form = $form
$form.Text = 'FileWize'
$form.AutoScaleMode = 'None'
$form.StartPosition = 'Manual'
$form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false
$form.BackColor = $cBg; $form.ForeColor = $cText
$form.Icon = $script:AppIcon
$form.KeyPreview = $true
Set-DoubleBuffer $form
$script:MainDpi = 0; $script:MainK = 1.0; $script:View = 'find'; $script:Rebuilding = $false
$form.Add_Paint({
  param($s, $e)
  $k = [double]$script:MainK; $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
  $W = $s.ClientSize.Width; $hh = SK 84 $k
  $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point(0, 0)), (New-Object System.Drawing.Point($W, $hh)), $cNavy, $cTeal)
  $g.FillRectangle($lg, 0, 0, $W, $hh); $lg.Dispose()
  $sealSz = SK 60 $k; $sealM = SK 22 $k
  if ($script:Logo) { $g.InterpolationMode = 'HighQualityBicubic'; $g.DrawImage($script:Logo, (SK 22 $k), (SK 12 $k), (SK 60 $k), (SK 60 $k)) }
  # NJ Landman sunrise seal (maker's mark): right end of header, same height as FileWize icon, HighQualityBicubic for 125% DPI
  if ($script:Seal) {
    $g.InterpolationMode = 'HighQualityBicubic'
    $g.DrawImage($script:Seal, ($W - $sealM - $sealSz), [int](($hh - $sealSz) / 2), $sealSz, $sealSz)
  }
  Draw-Text $g 'FileWize' (Get-UiFont 'title' $k) (SK 96 $k) (SK 6 $k) (SK 500 $k) (SK 44 $k) $cWhite
  # leave room on the right for the seal so the tagline never overlaps it
  Draw-Text $g 'Find any file by its name, the words inside it, or what it is about.' (Get-UiFont 'sub' $k) (SK 98 $k) (SK 50 $k) ($W - (SK 98 $k) - $sealM - $sealSz - (SK 16 $k)) (SK 24 $k) (C '#D7ECEE')
  Draw-Text $g 'Nothing is moved, renamed or deleted without asking you first. The index stays on this computer.' (Get-UiFont 'small' $k) (SK 22 $k) ($s.ClientSize.Height - (SK 27 $k)) ($W - (SK 44 $k)) (SK 22 $k) $cSub
})


# Keep the NJ Landman seal glued to the right end of the header if the client size changes
$form.Add_Resize({
  if (-not $script:picSeal -or $script:picSeal.IsDisposed) { return }
  $k = [double]$script:MainK; if ($k -le 0) { $k = 1.0 }
  $sealSz = SK 60 $k; $sealM = SK 22 $k; $hh = SK 84 $k
  $script:picSeal.SetBounds(($form.ClientSize.Width - $sealM - $sealSz), [int](($hh - $sealSz) / 2), $sealSz, $sealSz)
})
function Get-GearText {
  $n = (F 'icon').Name
  if ($n -like 'Segoe*Icons' -or $n -like 'Segoe MDL2*') { return [string][char]0xE713 }
  [string][char]0x2699
}
$script:FontSpec['smallb'] = @('Segoe UI Variable Text Semibold', 'Segoe UI Semibold', 13)
# a label painted with TextRenderer: clean "..." in the middle of long paths (PathEllipsis) or at the end
function New-PaintLabel([string]$text, [double]$x, [double]$y, [double]$w, [double]$h, $parent, [string]$font = 'small', [System.Drawing.Color]$color = $cText, [string]$flags = 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix', [System.Drawing.Color]$bg = $cCard) {
  $p = New-Object System.Windows.Forms.Panel
  $p.SetBounds((S $x), (S $y), (S $w), (S $h)); $p.BackColor = $bg
  $p.Tag = @{ text = $text; font = (F $font); color = $color; flags = $flags }
  $p.AccessibleName = $text
  Set-DoubleBuffer $p
  $p.Add_Paint({ param($s, $e) $t = $s.Tag; Draw-Text $e.Graphics $t.text $t.font 0 0 $s.Width $s.Height $t.color $t.flags })
  $parent.Controls.Add($p); $p
}
function Set-Cue($tb, [string]$text) { if ($script:HaveNative) { try { [void][FileWizeUi.Native]::SendMessage($tb.Handle, 0x1501, [IntPtr]1, $text) } catch {} } }
function New-Combo([double]$x, [double]$y, [double]$w, $parent, [string[]]$items) {
  $c = New-Object System.Windows.Forms.ComboBox
  $c.DropDownStyle = 'DropDownList'; $c.FlatStyle = 'Flat'; $c.Font = F 'base'; $c.ForeColor = $cText; $c.BackColor = $cCard
  $c.SetBounds((S $x), (S $y), (S $w), (S 30)); $c.IntegralHeight = $false; $c.MaxDropDownItems = 14
  foreach ($i in $items) { [void]$c.Items.Add($i) }
  if ($c.Items.Count) { $c.SelectedIndex = 0 }
  $parent.Controls.Add($c); $c
}

# draws text with [[highlighted]] parts in teal semibold, on one line, cut off at the right edge
function Draw-Snippet($g, [string]$text, $font, $bold, [int]$x, [int]$y, [int]$w, [int]$h) {
  $flags = [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, NoPadding, NoPrefix'
  $parts = [regex]::Split((' ' + ($text -replace '\s+', ' ').Trim()), '(\[\[|\]\])')
  $hl = $false; $cx = $x; $right = $x + $w
  foreach ($p in $parts) {
    if ($p -eq '[[') { $hl = $true; continue }
    if ($p -eq ']]') { $hl = $false; continue }
    if (-not $p) { continue }
    $f = if ($hl) { $bold } else { $font }
    $sz = [System.Windows.Forms.TextRenderer]::MeasureText($g, $p, $f, (New-Object System.Drawing.Size(9999, $h)), $flags)
    if ($cx + $sz.Width -gt $right) {
      $rest = $right - $cx
      if ($rest -gt 20) { [System.Windows.Forms.TextRenderer]::DrawText($g, $p, $f, (New-Object System.Drawing.Rectangle($cx, $y, $rest, $h)), $(if ($hl) { $cTeal } else { $cText }), ([System.Windows.Forms.TextFormatFlags]($flags -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis))) }
      break
    }
    [System.Windows.Forms.TextRenderer]::DrawText($g, $p, $f, (New-Object System.Drawing.Rectangle($cx, $y, ($sz.Width + 2), $h)), $(if ($hl) { $cTeal } else { $cText }), $flags)
    $cx += $sz.Width
  }
}

function New-OwnerList([double]$x, [double]$y, [double]$w, [double]$h, [double]$itemH, $parent) {
  $lb = New-Object System.Windows.Forms.ListBox
  $lb.SetBounds((S $x), (S $y), (S $w), (S $h)); $lb.DrawMode = 'OwnerDrawFixed'; $lb.ItemHeight = [Math]::Min(255, (S $itemH))
  $lb.BorderStyle = 'FixedSingle'; $lb.IntegralHeight = $false; $lb.Font = F 'base'; $lb.BackColor = $cCard
  $lb.Tag = @{ k = $script:K }
  Set-DoubleBuffer $lb
  $parent.Controls.Add($lb); $lb
}

function Build-Main {
  $script:Rebuilding = $true
  $keepQ = if ($script:txtSearch) { $script:txtSearch.Text } else { '' }
  $form.SuspendLayout()
  try {
    $old = @($form.Controls); $form.Controls.Clear()
    foreach ($c in $old) {
      if ($script:picSeal -and [object]::ReferenceEquals($c, $script:picSeal)) { try { $c.Image = $null } catch {} }
      try { $c.Dispose() } catch {}
    }
    $script:picSeal = $null
    $script:K = $script:MainK
    $form.Font = F 'base'
    $form.ClientSize = New-Object System.Drawing.Size((S 1120), (S 744))

    # NJ Landman maker's mark at the right of the teal header (same height as FileWize icon). Painted here so the tooltip works; fill matches the teal end of the header gradient.
    if ($script:Seal) {
      $sealSz = S 60; $sealM = S 22; $hh = S 84
      $picSeal = New-Object System.Windows.Forms.Panel
      $picSeal.SetBounds(($form.ClientSize.Width - $sealM - $sealSz), [int](($hh - $sealSz) / 2), $sealSz, $sealSz)
      $picSeal.BackColor = $cTeal
      $picSeal.AccessibleName = 'NJ Landman'
      $script:tip.SetToolTip($picSeal, 'NJ Landman')
      Set-DoubleBuffer $picSeal
      $picSeal.Add_Paint({
        param($s, $e)
        if (-not $script:Seal) { return }
        $g = $e.Graphics; $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($cTeal)
        $g.DrawImage($script:Seal, 0, 0, $s.Width, $s.Height)
      })
      $form.Controls.Add($picSeal)
      $script:picSeal = $picSeal
    }

    # ---------- top bar: Find, Duplicates, Cleanup, reading status, Settings ----------
    $bar = New-Card 20 96 1080 64 $form
    $script:barMain = $bar
    $script:btnFind = New-Btn 'Find' 14 10 104 40 $cNavy $bar
    $script:btnDup = New-Btn 'Duplicates' 126 10 128 40 $cTabOff $bar -fore $cNavy
    $script:btnClean = New-Btn 'Cleanup' 262 10 120 40 $cTabOff $bar -fore $cNavy
    $script:pnlStatus = New-Object System.Windows.Forms.Panel
    $script:pnlStatus.SetBounds((S 400), (S 7), (S 612), (S 48)); $script:pnlStatus.BackColor = $cCard
    $script:pnlStatus.Tag = @{ k = $script:K; state = 'Starting search...'; stateColor = $cNavy; msg = ''; msgColor = $cSub; pct = -1 }
    Set-DoubleBuffer $script:pnlStatus
    $script:pnlStatus.Add_Paint({
      param($s, $e)
      $t = $s.Tag; $k = [double]$t.k; $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
      $dot = SK 10 $k
      $br = New-Object System.Drawing.SolidBrush($t.stateColor); $g.FillEllipse($br, 1, (SK 7 $k), $dot, $dot); $br.Dispose()
      Draw-Text $g $t.state (Get-UiFont 'btn' $k) (SK 20 $k) 0 ($s.Width - (SK 20 $k)) (SK 24 $k) $t.stateColor
      $mx = SK 20 $k
      if ($t.pct -ge 0) {
        $bw = SK 150 $k; $bh = SK 8 $k; $by = (SK 27 $k) + [int]((SK 18 $k) - $bh) / 2
        $r = New-Object System.Drawing.RectangleF($mx, $by, $bw, $bh)
        $p1 = RoundPath $r ([float]($bh / 2)); $b1 = New-Object System.Drawing.SolidBrush($cTabOff); $g.FillPath($b1, $p1); $b1.Dispose(); $p1.Dispose()
        $fw = [float][Math]::Max($bh, $bw * [Math]::Min(1.0, $t.pct / 100.0))
        $p2 = RoundPath (New-Object System.Drawing.RectangleF($mx, $by, $fw, $bh)) ([float]($bh / 2))
        $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.PointF($mx, 0)), (New-Object System.Drawing.PointF(($mx + $bw), 0)), $cTeal, $cNavy)
        $g.FillPath($lg, $p2); $lg.Dispose(); $p2.Dispose()
        $mx += $bw + (SK 10 $k)
      }
      Draw-Text $g $t.msg (Get-UiFont 'small' $k) $mx (SK 26 $k) ($s.Width - $mx) (SK 20 $k) $t.msgColor
    })
    $bar.Controls.Add($script:pnlStatus)
    $btnGear = New-Btn '' 1024 10 42 40 $cTabOff $bar -fore $cNavy
    $btnGear.Font = F 'icon'; $btnGear.Text = Get-GearText
    $btnGear.AccessibleName = 'Settings'
    $script:tip.SetToolTip($script:btnFind, 'Search by name, by words inside documents, or by what a document is about')
    $script:tip.SetToolTip($script:btnDup, 'Exact copies and near copies (including drafts under different names). Nothing is deleted until you confirm.')
    $script:tip.SetToolTip($script:btnClean, 'Same filename in two folders, very large files, and empty folders. You can send a selected file or empty folder to the Recycle Bin after you confirm.')
    $script:tip.SetToolTip($btnGear, 'Settings: folders to search, and reading')

    $card = New-Card 20 172 1080 540 $form
    $script:cardMain = $card

    # ================= FIND =================
    $pF = New-Object System.Windows.Forms.Panel; $pF.SetBounds((S 20), (S 16), (S 1040), (S 506)); $pF.BackColor = $cCard; $card.Controls.Add($pF)
    $script:pageFind = $pF
    $script:txtSearch = New-Object System.Windows.Forms.TextBox
    $script:txtSearch.Font = F 'find'; $script:txtSearch.BorderStyle = 'FixedSingle'
    $script:txtSearch.SetBounds(0, (S 1), (S 700), (S 34))
    $pF.Controls.Add($script:txtSearch)
    $script:txtSearch.Add_HandleCreated({ Set-Cue $this 'Type a name, words from inside a file, or what it is about' })
    $script:cboWhere = New-Combo 712 3 328 $pF @()
    $script:cboType = New-Combo 0 46 214 $pF @('Any type', 'Documents (all kinds)', 'PDF', 'Word', 'Spreadsheets', 'Presentations', 'Text and notes', 'Saved emails', 'Pictures', 'Other files')
    $script:cboDate = New-Combo 224 46 178 $pF @('Any time', 'Past week', 'Past month', 'Past year', 'Older than a year')
    $script:cboSize = New-Combo 412 46 164 $pF @('Any size', 'Under 1 MB', '1 to 10 MB', 'Over 10 MB')
    $script:lblCount = New-Lbl '' 590 48 450 26 $pF 'small' $cSub
    $script:lblCount.TextAlign = 'MiddleRight'

    # the first-read note (only while the first read is running)
    $script:pnlFirst = New-Object System.Windows.Forms.Panel
    $script:pnlFirst.SetBounds(0, (S 86), (S 1040), (S 64)); $script:pnlFirst.BackColor = $cNoteBg; $script:pnlFirst.Visible = $false
    $script:pnlFirst.Tag = @{ k = $script:K }
    $script:pnlFirst.Add_Paint({
      param($s, $e); $k = [double]$s.Tag.k; $g = $e.Graphics
      $br = New-Object System.Drawing.SolidBrush($cTeal); $g.FillRectangle($br, 0, 0, (SK 5 $k), $s.Height); $br.Dispose()
      Draw-Text $g 'The first read takes a while, and only happens once.' (Get-UiFont 'btn' $k) (SK 16 $k) (SK 6 $k) ($s.Width - (SK 60 $k)) (SK 22 $k) $cNavy
      Draw-Text $g 'FileWize is reading your documents so it can search inside them. It runs gently in the background, so this can take an hour or more on a big Documents folder. Names can be searched straight away.' (Get-UiFont 'small' $k) (SK 16 $k) (SK 28 $k) ($s.Width - (SK 60 $k)) (SK 36 $k) $cSub 'Left, Top, WordBreak, EndEllipsis, NoPadding'
    })
    $x1 = New-Object System.Windows.Forms.Label; $x1.Text = 'x'; $x1.Font = F 'btn'; $x1.ForeColor = $cSub; $x1.BackColor = $cNoteBg; $x1.TextAlign = 'MiddleCenter'
    $x1.SetBounds((S 1006), (S 4), (S 28), (S 26)); $x1.Cursor = [System.Windows.Forms.Cursors]::Hand
    $x1.Add_Click({ $script:FirstNoteClosed = $true; Update-FindLayout })
    $script:pnlFirst.Controls.Add($x1)
    $pF.Controls.Add($script:pnlFirst)

    $script:lbRes = New-OwnerList 0 86 604 420 66 $pF
    $script:lbRes.Add_DrawItem({
      param($s, $e)
      if ($e.Index -lt 0) { return }
      $k = [double]$s.Tag.k; $g = $e.Graphics; $r = $e.Bounds; $it = $s.Items[$e.Index]
      $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
      $bg = if ($sel) { $cTint } else { $cCard }
      $br = New-Object System.Drawing.SolidBrush($bg); $g.FillRectangle($br, $r); $br.Dispose()
      if ($sel) { $b2 = New-Object System.Drawing.SolidBrush($cTeal); $g.FillRectangle($b2, $r.X, $r.Y, (SK 4 $k), $r.Height); $b2.Dispose() }
      $pen = New-Object System.Drawing.Pen($cTabOff); $g.DrawLine($pen, $r.X, $r.Bottom - 1, $r.Right, $r.Bottom - 1); $pen.Dispose()
      $x = $r.X + (SK 14 $k); $w = $r.Width - (SK 24 $k)
      # right side: how it was found, and when it changed
      $how = @($it.match | ForEach-Object { switch ($_) { 'name' { 'Name' } 'text' { 'Words' } 'meaning' { 'Meaning' } default { 'Filter' } } }) -join ' + '
      $rw = SK 170 $k
      Draw-Text $g $how (Get-UiFont 'cap' $k) ($r.Right - $rw - (SK 10 $k)) ($r.Y + (SK 5 $k)) $rw (SK 20 $k) $(if (@($it.match) -contains 'meaning' -and @($it.match).Count -eq 1) { $cOrange } else { $cTeal }) 'Right, VerticalCenter, SingleLine, NoPadding'
      Draw-Text $g ((Format-When $it.mtime) + '   ' + (Format-Size $it.size)) (Get-UiFont 'small' $k) ($r.Right - $rw - (SK 10 $k)) ($r.Y + (SK 24 $k)) $rw (SK 20 $k) $cSub 'Right, VerticalCenter, SingleLine, NoPadding'
      Draw-Text $g $it.name (Get-UiFont 'btn' $k) $x ($r.Y + (SK 4 $k)) ($w - $rw - (SK 6 $k)) (SK 22 $k) $cNavy 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
      Draw-Text $g $it.dir (Get-UiFont 'small' $k) $x ($r.Y + (SK 24 $k)) ($w - $rw - (SK 6 $k)) (SK 20 $k) $cSub 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix'
      $sn = if ($it.snippet) { [string]$it.snippet } elseif ($it.summary) { [string]$it.summary } else { '' }
      if ($sn) { Draw-Snippet $g $sn (Get-UiFont 'small' $k) (Get-UiFont 'smallb' $k) $x ($r.Y + (SK 43 $k)) $w (SK 20 $k) }
    })
    $script:lblEmpty = New-Lbl '' 1 87 602 418 $pF 'base' $cSub
    $script:lblEmpty.TextAlign = 'MiddleCenter'; $script:lblEmpty.BringToFront()

    # preview on the right
    $pv = New-Object System.Windows.Forms.Panel; $pv.SetBounds((S 618), (S 86), (S 422), (S 420)); $pv.BackColor = $cPanel; $pv.BorderStyle = 'FixedSingle'
    $pF.Controls.Add($pv); $script:pnlPrev = $pv
    $script:lblPName = New-Lbl 'Nothing selected' 14 10 392 28 $pv 'head' $cNavy; $script:lblPName.BackColor = $cPanel; $script:lblPName.AutoEllipsis = $true
    $script:txtPPath = New-Object System.Windows.Forms.TextBox
    $script:txtPPath.Multiline = $true; $script:txtPPath.ReadOnly = $true; $script:txtPPath.BorderStyle = 'None'; $script:txtPPath.BackColor = $cPanel
    $script:txtPPath.Font = F 'small'; $script:txtPPath.ForeColor = $cText; $script:txtPPath.SetBounds((S 14), (S 40), (S 392), (S 38)); $script:txtPPath.TabStop = $false
    $pv.Controls.Add($script:txtPPath)
    $script:lblPInfo = New-Lbl '' 14 80 392 20 $pv 'small' $cSub; $script:lblPInfo.BackColor = $cPanel
    $script:btnPOpen = New-Btn 'Open' 14 104 96 34 $cTeal $pv $cPanel
    $script:btnPShow = New-Btn 'Show in folder' 118 104 148 34 $cNavy $pv $cPanel
    $script:rtbPrev = New-Object System.Windows.Forms.RichTextBox
    $script:rtbPrev.ReadOnly = $true; $script:rtbPrev.BorderStyle = 'None'; $script:rtbPrev.BackColor = $cCard; $script:rtbPrev.Font = F 'small'
    $script:rtbPrev.SetBounds((S 14), (S 148), (S 392), (S 158)); $script:rtbPrev.DetectUrls = $false; $script:rtbPrev.ScrollBars = 'Vertical'
    $pv.Controls.Add($script:rtbPrev)
    $script:picPrev = New-Object System.Windows.Forms.PictureBox
    $script:picPrev.SetBounds((S 14), (S 148), (S 392), (S 158)); $script:picPrev.SizeMode = 'Zoom'; $script:picPrev.BackColor = $cCard; $script:picPrev.Visible = $false
    $pv.Controls.Add($script:picPrev)
    $script:lblRel = New-Lbl 'RELATED DOCUMENTS' 14 314 392 18 $pv 'cap' $cSub; $script:lblRel.BackColor = $cPanel
    $script:lbRel = New-OwnerList 14 334 392 72 36 $pv
    $script:lbRel.BorderStyle = 'None'; $script:lbRel.BackColor = $cPanel
    $script:lbRel.Add_DrawItem({
      param($s, $e)
      if ($e.Index -lt 0) { return }
      $k = [double]$s.Tag.k; $g = $e.Graphics; $r = $e.Bounds; $it = $s.Items[$e.Index]
      $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
      $br = New-Object System.Drawing.SolidBrush($(if ($sel) { $cTint } else { $cPanel })); $g.FillRectangle($br, $r); $br.Dispose()
      if ($it -is [string]) { Draw-Text $g $it (Get-UiFont 'small' $k) ($r.X + (SK 2 $k)) $r.Y ($r.Width - (SK 4 $k)) $r.Height $cSub; return }
      Draw-Text $g $it.name (Get-UiFont 'small' $k) ($r.X + (SK 2 $k)) ($r.Y + (SK 1 $k)) ($r.Width - (SK 60 $k)) (SK 18 $k) $cNavy 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
      Draw-Text $g ('{0:0}% alike' -f ($it.similarity * 100)) (Get-UiFont 'small' $k) ($r.Right - (SK 80 $k)) ($r.Y + (SK 1 $k)) (SK 78 $k) (SK 18 $k) $cTeal 'Right, VerticalCenter, SingleLine, NoPadding'
      Draw-Text $g $it.dir (Get-UiFont 'small' $k) ($r.X + (SK 2 $k)) ($r.Y + (SK 17 $k)) ($r.Width - (SK 4 $k)) (SK 18 $k) $cSub 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix'
    })

    # ================= DUPLICATES =================
    $pD = New-Object System.Windows.Forms.Panel; $pD.SetBounds((S 20), (S 16), (S 1040), (S 506)); $pD.BackColor = $cCard; $pD.Visible = $false; $card.Controls.Add($pD)
    $script:pageDup = $pD
    $script:lblDupHead = New-Lbl 'Looking for duplicates...' 0 0 860 30 $pD 'head' $cNavy
    $script:btnDupAgain = New-Btn 'Check again' 900 0 140 34 $cTabOff $pD -fore $cNavy
    $null = New-Lbl 'Exact copies are identical byte for byte. Near copies share most of their text (for example a draft and a final under different names). Nothing is deleted until you confirm, and deleted files go to the Recycle Bin.' 0 34 1040 22 $pD 'small' $cSub
    $script:lbGroups = New-OwnerList 0 64 380 442 60 $pD
    $script:lbGroups.Add_DrawItem({
      param($s, $e)
      if ($e.Index -lt 0) { return }
      $k = [double]$s.Tag.k; $g = $e.Graphics; $r = $e.Bounds; $it = $s.Items[$e.Index]
      $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
      $br = New-Object System.Drawing.SolidBrush($(if ($sel) { $cTint } else { $cCard })); $g.FillRectangle($br, $r); $br.Dispose()
      $acc = if ($it.kind -eq 'exact') { $cTeal } else { $cOrange }
      $b2 = New-Object System.Drawing.SolidBrush($acc); $g.FillRectangle($b2, $r.X, $r.Y + (SK 8 $k), (SK 4 $k), $r.Height - (SK 16 $k)); $b2.Dispose()
      $pen = New-Object System.Drawing.Pen($cTabOff); $g.DrawLine($pen, $r.X, $r.Bottom - 1, $r.Right, $r.Bottom - 1); $pen.Dispose()
      $x = $r.X + (SK 16 $k); $w = $r.Width - (SK 24 $k)
      Draw-Text $g $it.title (Get-UiFont 'btn' $k) $x ($r.Y + (SK 6 $k)) $w (SK 22 $k) $cNavy 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
      Draw-Text $g $it.sub (Get-UiFont 'small' $k) $x ($r.Y + (SK 30 $k)) $w (SK 20 $k) $cSub 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
    })
    $script:pnlDetail = New-Object System.Windows.Forms.Panel
    $script:pnlDetail.SetBounds((S 396), (S 64), (S 644), (S 442)); $script:pnlDetail.BackColor = $cCard; $script:pnlDetail.AutoScroll = $true; $script:pnlDetail.BorderStyle = 'FixedSingle'
    $pD.Controls.Add($script:pnlDetail)

    # ================= CLEANUP =================
    $pC = New-Object System.Windows.Forms.Panel; $pC.SetBounds((S 20), (S 16), (S 1040), (S 506)); $pC.BackColor = $cCard; $pC.Visible = $false; $card.Controls.Add($pC)
    $script:pageClean = $pC
    $script:lblCleanHead = New-Lbl 'Cleanup lists' 0 0 560 30 $pC 'head' $cNavy
    $script:btnCleanDel = New-Btn 'Delete' 740 0 140 34 $cCoral $pC
    $script:btnCleanDel.Enabled = $false
    $script:btnCleanDel.AccessibleName = 'Delete'
    $script:tip.SetToolTip($script:btnCleanDel, 'Send the selected file or empty folder to the Recycle Bin. You confirm first. Folders that are no longer empty are left alone.')
    $script:btnCleanAgain = New-Btn 'Refresh' 900 0 140 34 $cTabOff $pC -fore $cNavy
    $null = New-Lbl 'These lists help you decide. FileWize does not move or tidy files for you. Highlight a file or empty folder and choose Delete to send it to the Recycle Bin (you confirm first).' 0 34 1040 36 $pC 'small' $cSub
    $script:btnCleanSame = New-Btn 'Same name' 0 78 150 34 $cNavy $pC
    $script:btnCleanLarge = New-Btn 'Large files' 160 78 150 34 $cTabOff $pC -fore $cNavy
    $script:btnCleanEmpty = New-Btn 'Empty folders' 320 78 160 34 $cTabOff $pC -fore $cNavy
    $script:lblCleanHint = New-Lbl '' 500 82 540 28 $pC 'small' $cSub
    $script:lbClean = New-OwnerList 0 124 380 382 56 $pC
    $script:lbClean.Add_DrawItem({
      param($s, $e)
      if ($e.Index -lt 0) { return }
      $k = [double]$s.Tag.k; $g = $e.Graphics; $r = $e.Bounds; $it = $s.Items[$e.Index]
      $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
      $br = New-Object System.Drawing.SolidBrush($(if ($sel) { $cTint } else { $cCard })); $g.FillRectangle($br, $r); $br.Dispose()
      $b2 = New-Object System.Drawing.SolidBrush($cTeal); $g.FillRectangle($b2, $r.X, $r.Y + (SK 8 $k), (SK 4 $k), $r.Height - (SK 16 $k)); $b2.Dispose()
      $pen = New-Object System.Drawing.Pen($cTabOff); $g.DrawLine($pen, $r.X, $r.Bottom - 1, $r.Right, $r.Bottom - 1); $pen.Dispose()
      $x = $r.X + (SK 16 $k); $w = $r.Width - (SK 24 $k)
      Draw-Text $g $it.title (Get-UiFont 'btn' $k) $x ($r.Y + (SK 6 $k)) $w (SK 22 $k) $cNavy 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
      Draw-Text $g $it.sub (Get-UiFont 'small' $k) $x ($r.Y + (SK 28 $k)) $w (SK 20 $k) $cSub 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
    })
    $script:pnlCleanDetail = New-Object System.Windows.Forms.Panel
    $script:pnlCleanDetail.SetBounds((S 396), (S 124), (S 644), (S 382)); $script:pnlCleanDetail.BackColor = $cCard; $script:pnlCleanDetail.AutoScroll = $true; $script:pnlCleanDetail.BorderStyle = 'FixedSingle'
    $pC.Controls.Add($script:pnlCleanDetail)

    # ---------- wiring ----------
    $script:btnFind.Add_Click({ Select-View 'find' })
    $script:btnDup.Add_Click({ Select-View 'dup' })
    $script:btnClean.Add_Click({ Select-View 'clean' })
    $btnGear.Add_Click({ Show-Settings })
    $script:btnCleanSame.Add_Click({ Set-CleanMode 'same' })
    $script:btnCleanLarge.Add_Click({ Set-CleanMode 'large' })
    $script:btnCleanEmpty.Add_Click({ Set-CleanMode 'empty' })
    $script:btnCleanAgain.Add_Click({ Refresh-Cleanup -Force })
    $script:btnCleanDel.Add_Click({ Confirm-CleanupDelete (Get-SelectedCleanupPath) })
    $script:lbClean.Add_SelectedIndexChanged({
      if ($this.SelectedIndex -ge 0) {
        $it = $this.SelectedItem
        if ($it.kind -eq 'large' -or $it.kind -eq 'empty') { $script:CurCleanPath = [string]$it.g.path } else { $script:CurCleanPath = $null }
        Show-CleanDetail $it
        Update-CleanDeleteEnabled
      } else {
        $script:CurCleanPath = $null
        Update-CleanDeleteEnabled
      }
    })
    $script:lbClean.Add_KeyDown({
      param($s, $e)
      if ($e.KeyCode -eq 'Delete') {
        $e.SuppressKeyPress = $true
        Confirm-CleanupDelete (Get-SelectedCleanupPath)
      }
    })

    $script:txtSearch.Add_TextChanged({ $script:tFind.Stop(); $script:tFind.Start() })
    $script:txtSearch.Add_KeyDown({
      param($s, $e)
      if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; $script:tFind.Stop(); Run-Search; if ($script:lbRes.Items.Count) { $script:lbRes.SelectedIndex = 0 } }
      elseif ($e.KeyCode -eq 'Down' -and $script:lbRes.Items.Count) { $e.SuppressKeyPress = $true; $script:lbRes.Focus(); if ($script:lbRes.SelectedIndex -lt 0) { $script:lbRes.SelectedIndex = 0 } }
    })
    foreach ($cb in @($script:cboType, $script:cboDate, $script:cboSize)) { $cb.Add_SelectedIndexChanged({ if (-not $script:Loading) { Run-Search } }) }
    $script:cboWhere.Add_SelectedIndexChanged({ if (-not $script:Loading) { On-WhereChanged } })
    $script:lbRes.Add_SelectedIndexChanged({ if ($this.SelectedIndex -ge 0) { Show-Preview ([string]$this.SelectedItem.path) } })
    $script:lbRes.Add_DoubleClick({ if ($this.SelectedIndex -ge 0) { Open-File ([string]$this.SelectedItem.path) } })
    $script:lbRes.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter' -and $s.SelectedIndex -ge 0) { Open-File ([string]$s.SelectedItem.path) } })
    $script:lbRes.Add_MouseMove({ param($s, $e) $i = $s.IndexFromPoint($e.Location); if ($i -ge 0 -and $i -ne $script:TipIndex) { $script:TipIndex = $i; $script:tip.SetToolTip($s, [string]$s.Items[$i].path) } })
    $script:lbRes.ContextMenuStrip = $script:ResMenu
    $script:btnPOpen.Add_Click({ if ($script:PrevPath) { Open-File $script:PrevPath } })
    $script:btnPShow.Add_Click({ if ($script:PrevPath) { Show-InFolder $script:PrevPath } })
    $script:lbRel.Add_DoubleClick({ if ($this.SelectedIndex -ge 0 -and $this.SelectedItem -isnot [string]) { Show-Preview ([string]$this.SelectedItem.path) } })
    $script:lbRel.Add_MouseMove({ param($s, $e) $i = $s.IndexFromPoint($e.Location); if ($i -ge 0 -and $s.Items[$i] -isnot [string]) { $script:tip.SetToolTip($s, ([string]$s.Items[$i].path) + '  (double-click to preview)') } })
    $script:btnDupAgain.Add_Click({ Refresh-Dupes -Force })
    $script:lbGroups.Add_SelectedIndexChanged({ if ($this.SelectedIndex -ge 0) { Show-DupDetail $this.SelectedItem } })

    Fill-Where
    Update-FindLayout
    if ($keepQ) { $script:Loading = $true; $script:txtSearch.Text = $keepQ; $script:Loading = $false; Run-Search } else { Run-Search }
    Select-View $script:View
    if ($script:LastDupes) { Fill-Dupes $script:LastDupes }
    if ($script:LastCleanup -and $script:CleanMode) {
      Set-BtnColor $script:btnCleanSame $(if ($script:CleanMode -eq 'same') { $cNavy } else { $cTabOff }) $(if ($script:CleanMode -eq 'same') { $cWhite } else { $cNavy })
      Set-BtnColor $script:btnCleanLarge $(if ($script:CleanMode -eq 'large') { $cNavy } else { $cTabOff }) $(if ($script:CleanMode -eq 'large') { $cWhite } else { $cNavy })
      Set-BtnColor $script:btnCleanEmpty $(if ($script:CleanMode -eq 'empty') { $cNavy } else { $cTabOff }) $(if ($script:CleanMode -eq 'empty') { $cWhite } else { $cNavy })
      $d = $script:LastCleanup.data
      if ($script:LastCleanup.mode -eq 'same') { Fill-CleanupSame $d }
      elseif ($script:LastCleanup.mode -eq 'large') { Fill-CleanupLarge $d }
      else { Fill-CleanupEmpty $d }
    }
    Refresh-Status $script:LastStatus
    $script:pnlSub = $null
    if ($script:Licence -and -not $script:Licence.unlocked) { $bar.Visible = $false; $card.Visible = $false; Show-SubscribePanel $script:Licence }
  } finally {
    $form.ResumeLayout()
    $script:Rebuilding = $false
  }
  $form.Invalidate()
}
$script:tFind = New-Object System.Windows.Forms.Timer; $script:tFind.Interval = 280
$script:tFind.Add_Tick({ $this.Stop(); Run-Search })

function Check-Dpi {
  if ($script:Rebuilding -or -not $script:Form.IsHandleCreated) { return }
  $d = Get-WindowDpi $script:Form
  if ($d -ne $script:MainDpi) { $script:MainDpi = $d; $script:MainK = $d / 96.0; Build-Main }
}
try { $form.add_DpiChanged({ param($s, $e) $e.Cancel = $true }) } catch {}
$form.Add_LocationChanged({ Check-Dpi })
$form.Add_Shown({ Check-Dpi; $script:txtSearch.Focus() })

function Select-View([string]$v) {
  $script:View = $v
  $script:pageFind.Visible = ($v -eq 'find'); $script:pageDup.Visible = ($v -eq 'dup'); $script:pageClean.Visible = ($v -eq 'clean')
  Set-BtnColor $script:btnFind $(if ($v -eq 'find') { $cNavy } else { $cTabOff }) $(if ($v -eq 'find') { $cWhite } else { $cNavy })
  Set-BtnColor $script:btnDup $(if ($v -eq 'dup') { $cNavy } else { $cTabOff }) $(if ($v -eq 'dup') { $cWhite } else { $cNavy })
  Set-BtnColor $script:btnClean $(if ($v -eq 'clean') { $cNavy } else { $cTabOff }) $(if ($v -eq 'clean') { $cWhite } else { $cNavy })
  if ($v -eq 'find') { if (-not $script:Rebuilding) { $script:txtSearch.Focus() } }
  elseif ($v -eq 'dup') { if (-not $script:Rebuilding) { Refresh-Dupes } }
  elseif ($v -eq 'clean') { if (-not $script:Rebuilding) { Refresh-Cleanup } }
}

# ---------- the status line (reading progress) ----------
$script:StatusMsg = ''; $script:StatusMsgColor = $cSub; $script:StatusMsgLive = $false
$script:tStatusMsg = New-Object System.Windows.Forms.Timer; $script:tStatusMsg.Interval = 15000
$script:tStatusMsg.Add_Tick({ $this.Stop(); $script:StatusMsgLive = $false; Refresh-Status $script:LastStatus })
function Set-Status([string]$text, [System.Drawing.Color]$color) {
  $script:StatusMsg = $text; $script:StatusMsgColor = $color; $script:StatusMsgLive = $true
  $script:tStatusMsg.Stop(); $script:tStatusMsg.Start()
  Refresh-Status $script:LastStatus
}
function Refresh-Activity { }   # (v1 Activity list is gone; filing/Tidy removed 6 Nov 2026)
function Refresh-Status($s) {
  if (-not $script:pnlStatus) { return }
  $t = $script:pnlStatus.Tag; $t.pct = -1
  if ($script:EngineMissing) {
    $t.state = 'Search engine not found'; $t.stateColor = $cCoral; $msg = 'The engine folder should sit next to FileWize.ps1.'; $mc = $cCoral
  } elseif (-not $s) {
    $t.state = 'Starting search...'; $t.stateColor = $cNavy; $msg = 'One moment.'; $mc = $cSub
  } else {
    $readable = [Math]::Max(1, [int]$s.readable)
    $textDone = [int]$s.readable - [int]$s.text_wait; $vec = [int]$s.vec_done
    $pct = [Math]::Round(100.0 * (0.15 * $textDone + 0.85 * ($vec + [Math]::Max(0, $textDone - $vec - [int]$s.vec_wait))) / $readable)
    if ($s.phase -eq 'paused') {
      $t.state = 'Reading paused'; $t.stateColor = $cOrange; $msg = [string]$s.paused_reason; $mc = $cSub
      if (-not $s.first_read_done) { $t.pct = $pct }
    } elseif ($s.phase -eq 'listing' -and -not $s.first_read_done) {
      $t.state = 'Listing your files...'; $t.stateColor = $cNavy; $msg = ('{0:N0} found so far' -f [int]$s.total); $mc = $cSub
    } elseif (-not $s.first_read_done) {
      $t.state = ('First read: {0}%' -f [int]$pct); $t.stateColor = $cNavy; $t.pct = $pct
      $msg = if ([int]$s.text_wait -gt 0) { ('Reading words: {0:N0} of {1:N0} documents' -f $textDone, [int]$s.readable) } else { ('Meaning: {0:N0} of {1:N0} documents' -f $vec, [int]$s.readable) }
      $mc = $cSub
    } else {
      $t.state = ('Ready: {0:N0} files, {1:N0} documents read' -f [int]$s.total, $vec); $t.stateColor = $cTeal
      $msg = if ([int]$s.text_wait -gt 0 -or [int]$s.vec_wait -gt 0) { ('Adding {0:N0} new or changed files...' -f ([int]$s.text_wait + [int]$s.vec_wait)) } else { 'New and changed files are added within a few minutes.' }
      $mc = $cSub
    }
    if ($s.meaning_error) { $msg = 'Search by meaning is off (model missing). Names and words still work.'; $mc = $cCoral }
  }
  if ($script:StatusMsgLive) { $msg = $script:StatusMsg; $mc = $script:StatusMsgColor; $t.pct = -1 }
  $t.msg = $msg; $t.msgColor = $mc
  $script:tip.SetToolTip($script:pnlStatus, ($t.state + '. ' + $msg))
  $script:pnlStatus.AccessibleName = $t.state; $script:pnlStatus.AccessibleDescription = $msg
  $script:pnlStatus.Invalidate()
  $first = ($s -and -not $s.first_read_done -and -not $script:FirstNoteClosed)
  if ($script:pnlFirst -and $script:pnlFirst.Visible -ne $first) { Update-FindLayout }
}
function Update-FindLayout {
  if (-not $script:pnlFirst) { return }
  $s = $script:LastStatus
  $show = [bool]($s -and -not $s.first_read_done -and -not $script:FirstNoteClosed)
  $script:pnlFirst.Visible = $show
  $top = if ($show) { S 158 } else { S 86 }
  $h = (S 506) - $top
  $script:lbRes.SetBounds(0, $top, (S 604), $h); $script:pnlPrev.SetBounds((S 618), $top, (S 422), $h)
  $script:lblEmpty.SetBounds(1, ($top + 1), ((S 604) - 2), ($h - 2))
  $ph = $h - (S 420)
  $script:rtbPrev.Height = (S 158) + $ph; $script:picPrev.Height = (S 158) + $ph
  $script:lblRel.Top = (S 314) + $ph; $script:lbRel.Top = (S 334) + $ph
}

# ---------- engine heartbeat: connect, follow progress, restart if it went away ----------
$script:LastStatus = $null; $script:EngineFails = 0
$tEngine = New-Object System.Windows.Forms.Timer; $tEngine.Interval = 1500
$tEngine.Add_Tick({
  if ($script:EngineMissing) { return }
  if (-not $script:Licence -or -not $script:Licence.unlocked) { return }   # locked: no reading, no reconnecting
  if (-not $script:Eng) {
    if (Connect-Engine) { [void](Invoke-Engine '/adopt' @{ pid = $PID } 1500); $script:EngineFails = 0; Run-Search }
    elseif ($script:EngineStarted -and ((Get-Date) - $script:EngineStarted).TotalSeconds -gt 25) { $script:EngineStarted = $null; [void](Start-Engine) }
    Refresh-Status $null; return
  }
  $s = Invoke-Engine '/status' $null 2500
  if ($s) {
    $was = $script:LastStatus; $script:LastStatus = $s; $script:EngineFails = 0
    Refresh-Status $s
    # results get better while reading: refresh the list now and then (not while the user is looking at a preview)
    if ($was -and $script:View -eq 'find' -and $script:txtSearch.Text.Trim() -and $script:lbRes.SelectedIndex -lt 0 -and ([int]$s.vec_done -ne [int]$was.vec_done -or [int]$s.text_wait -ne [int]$was.text_wait)) {
      if (((Get-Date) - $script:LastSearchAt).TotalSeconds -gt 6) { Run-Search }
    }
    if ($script:View -eq 'dup' -and $script:DupWorking) { Poll-Dupes }
  } else {
    $script:EngineFails++
    if ($script:EngineFails -ge 3) { $script:Eng = $null; $script:LastStatus = $null; [void](Start-Engine); Refresh-Status $null }
  }
})

# ---------- Find ----------
function Fill-Where {
  $script:Loading = $true
  try {
    $keep = if ($script:cboWhere.SelectedItem) { [string]$script:WhereSel } else { '' }
    $script:cboWhere.Items.Clear(); $script:WherePaths = @('')
    [void]$script:cboWhere.Items.Add('All my folders')
    foreach ($f in Get-OnSearchFolders) { [void]$script:cboWhere.Items.Add(('In ' + $f.label)); $script:WherePaths += [string]$f.path }
    [void]$script:cboWhere.Items.Add('Add a folder...'); $script:WherePaths += '*add*'
    $i = [array]::IndexOf($script:WherePaths, $keep); if ($i -lt 0) { $i = 0 }
    $script:cboWhere.SelectedIndex = $i; $script:WhereSel = $script:WherePaths[$i]
  } finally { $script:Loading = $false }
}
function On-WhereChanged {
  $p = $script:WherePaths[$script:cboWhere.SelectedIndex]
  if ($p -eq '*add*') {
    $new = Add-SearchFolder
    Fill-Where
    if ($new) { $i = [array]::IndexOf($script:WherePaths, $new); if ($i -ge 0) { $script:Loading = $true; $script:cboWhere.SelectedIndex = $i; $script:Loading = $false; $script:WhereSel = $new } }
    else { $i = [Math]::Max(0, [array]::IndexOf($script:WherePaths, [string]$script:WhereSel)); $script:Loading = $true; $script:cboWhere.SelectedIndex = $i; $script:Loading = $false }
  } else { $script:WhereSel = $p }
  Run-Search
}
# a new folder to search (from the dropdown or Settings). Returns its path, or $null.
function Add-SearchFolder($owner = $script:Form) {
  $fb = New-Object System.Windows.Forms.FolderBrowserDialog
  $fb.Description = 'Choose a folder for FileWize to search. Its files stay where they are.'
  $fb.ShowNewFolderButton = $false
  $res = $fb.ShowDialog($owner); $p = $fb.SelectedPath; $fb.Dispose()
  if ($res -ne 'OK' -or -not $p) { return $null }
  $why = Test-SearchFolder $p
  if ($why) { [void](Show-Confirm 'That folder is left out' $why 'OK' $cNavy ''); return $null }
  $list = @(Get-SearchFolders)
  if (-not ($list | Where-Object { $_.path -ieq $p })) {
    $list += [pscustomobject]@{ label = (Split-Path -Leaf $p); path = $p; on = $true; fixed = $false }
    $script:Cfg.searchFolders = $list; Save-Settings; Write-EngineConfig; [void](Invoke-Engine '/reload' @{})
    Set-Status "Added $(Split-Path -Leaf $p). Its files are being listed now." $cTeal
  }
  $p
}
function Test-SearchFolder([string]$p) {
  $full = [IO.Path]::GetFullPath($p).TrimEnd('\')
  foreach ($sys in @($env:WINDIR, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA)) {
    if (-not $sys) { continue }
    $s = $sys.TrimEnd('\')
    if ($full -ieq $s -or $full.StartsWith($s + '\', [StringComparison]::OrdinalIgnoreCase)) { return "$full is a Windows, program or app-data folder. FileWize never reads those, so they stay fast and private." }
  }
  $null
}
$script:LastSearchAt = Get-Date
function Get-Filters {
  $f = @{}
  $types = @('', 'documents', 'pdf', 'word', 'sheet', 'slides', 'text', 'email', 'image', 'other')
  if ($script:cboType.SelectedIndex -gt 0) { $f.type = $types[$script:cboType.SelectedIndex] }
  switch ($script:cboDate.SelectedIndex) { 1 { $f.days = 7 } 2 { $f.days = 31 } 3 { $f.days = 365 } 4 { $f.days = -365 } }
  switch ($script:cboSize.SelectedIndex) { 1 { $f.max_size = 1MB } 2 { $f.min_size = 1MB; $f.max_size = 10MB } 3 { $f.min_size = 10MB } }
  if ($script:WhereSel) { $f.folder = [string]$script:WhereSel }
  $f
}
function Run-Search {
  if ($script:Loading -or -not $script:lbRes) { return }
  $script:LastSearchAt = Get-Date
  $q = $script:txtSearch.Text
  $f = Get-Filters
  $lb = $script:lbRes
  $keepSel = if ($lb.SelectedIndex -ge 0) { [string]$lb.SelectedItem.path } else { '' }
  $hasFilter = ($f.Count -gt 0)
  if (-not $q.Trim() -and -not $hasFilter) {
    $lb.Items.Clear(); $script:lblCount.Text = ''
    $script:lblEmpty.Text = "Type a file name, a few words from inside a document,`r`nor describe what it is about, like ""the letter about the solvency ratio""."
    $script:lblEmpty.Visible = $true; Clear-Preview; return
  }
  if (-not $script:Eng) { $script:lblEmpty.Text = 'Search starts in a moment...'; $script:lblEmpty.Visible = $true; return }
  $r = Invoke-Engine '/search' @{ q = $q; filters = $f; limit = 150 } 8000
  if (-not $r) { $script:lblEmpty.Text = 'Search did not answer. Try again in a moment.'; $script:lblEmpty.Visible = $true; return }
  $res = @($r.results)
  $lb.BeginUpdate()
  try {
    $lb.Items.Clear()
    foreach ($x in $res) { [void]$lb.Items.Add($x) }
  } finally { $lb.EndUpdate() }
  $script:TipIndex = -1
  $nameN = @($res | Where-Object { @($_.match) -contains 'name' }).Count
  $txtN = @($res | Where-Object { @($_.match) -contains 'text' }).Count
  $meanN = @($res | Where-Object { @($_.match) -contains 'meaning' }).Count
  if ($res.Count) {
    $bits = @(); if ($nameN) { $bits += "$nameN by name" }; if ($txtN) { $bits += "$txtN by words" }; if ($meanN) { $bits += "$meanN by meaning" }
    $script:lblCount.Text = ("$($res.Count) found" + $(if ($bits.Count) { ': ' + ($bits -join ', ') } else { '' }))
    $script:lblEmpty.Visible = $false
  } else {
    $script:lblCount.Text = ''
    $s = $script:LastStatus
    $script:lblEmpty.Text = if ($s -and -not $s.first_read_done) { "Nothing yet. FileWize is still reading your documents,`r`nso try again a little later." } else { "Nothing matched by name, by words inside, or by meaning.`r`nTry other words, or set the filters back to Any." }
    $script:lblEmpty.Visible = $true
  }
  if ($keepSel) { for ($i = 0; $i -lt $lb.Items.Count; $i++) { if ([string]$lb.Items[$i].path -eq $keepSel) { $lb.SelectedIndex = $i; break } } }
  if ($lb.SelectedIndex -lt 0) { Clear-Preview }
}
function Clear-Preview {
  $script:PrevPath = $null
  if (-not $script:lblPName) { return }
  $script:lblPName.Text = 'Nothing selected'; $script:txtPPath.Text = 'Click a result to see where it is and what is in it.'; $script:lblPInfo.Text = ''
  $script:rtbPrev.Clear(); $script:rtbPrev.Visible = $true; $script:picPrev.Visible = $false
  if ($script:picPrev.Image) { $script:picPrev.Image.Dispose(); $script:picPrev.Image = $null }
  $script:lbRel.Items.Clear(); $script:btnPOpen.Enabled = $false; $script:btnPShow.Enabled = $false
}
function Show-Preview([string]$path) {
  if (-not $path) { return }
  $script:PrevPath = $path
  $p = Invoke-Engine '/preview' @{ path = $path } 8000
  $script:lblPName.Text = [IO.Path]::GetFileName($path)
  $script:tip.SetToolTip($script:lblPName, [IO.Path]::GetFileName($path))
  $script:txtPPath.Text = $path
  $script:btnPOpen.Enabled = $true; $script:btnPShow.Enabled = $true
  if ($script:picPrev.Image) { $script:picPrev.Image.Dispose(); $script:picPrev.Image = $null }
  $script:rtbPrev.Clear(); $script:lbRel.Items.Clear()
  if (-not $p -or -not $p.found) { $script:lblPInfo.Text = 'Not in the index any more.'; return }
  $kl = $script:KindLabel[[string]$p.kind]; if (-not $kl) { $kl = 'File' }
  $info = "$kl   $(Format-Size $p.size)   changed $(Format-When $p.mtime)"
  if ([int]$p.words -gt 0) { $info += ('   {0:N0} words' -f [int]$p.words) }
  $script:lblPInfo.Text = $info
  $isImg = ($p.kind -eq 'image' -and (Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).Length -lt 25MB)
  if ($isImg) {
    try {
      $ms = New-Object IO.MemoryStream(,[IO.File]::ReadAllBytes($path))
      $script:picPrev.Image = [System.Drawing.Image]::FromStream($ms)
      $script:picPrev.Visible = $true; $script:rtbPrev.Visible = $false
    } catch { $isImg = $false }
  }
  if (-not $isImg) {
    $script:picPrev.Visible = $false; $script:rtbPrev.Visible = $true
    $txt = [string]$p.text
    if (-not $txt) {
      $txt = switch ([int]$p.text_state) { 0 { 'Not read yet. FileWize will read this file soon.' } 3 { 'This file could not be read (it may be protected or damaged).' } default { 'There is no text to show for this kind of file. Open it to see it.' } }
      $script:rtbPrev.ForeColor = $cSub
    } else { $script:rtbPrev.ForeColor = $cText; if ($p.more) { $txt += "`r`n`r`n(...more in the file)" } }
    $script:rtbPrev.Text = $txt
    Mark-Words $script:rtbPrev $script:txtSearch.Text
    $script:rtbPrev.SelectionStart = 0; $script:rtbPrev.ScrollToCaret()
  }
  $rel = @($p.related)
  if ($rel.Count) { foreach ($x in $rel) { [void]$script:lbRel.Items.Add($x) } }
  else { [void]$script:lbRel.Items.Add($(if ([int]$p.words -gt 0) { 'None found yet.' } else { 'Related documents are found from the words inside.' })) }
}
# the search words in the preview get a soft highlight
function Mark-Words($rtb, [string]$q) {
  $stop = @('the','and','for','with','about','that','this','from','was','were','what','which','when','where','who','how','our','your','are','has','have','had','not','but','van','die','het','wat','vir','met')
  $words = @($q -split '[^\p{L}\p{Nd}]+' | Where-Object { $_.Length -ge 3 -and $stop -notcontains $_.ToLowerInvariant() })
  if (-not $words.Count) { return }
  $t = $rtb.Text; $n = 0
  foreach ($w in $words) {
    $i = $t.IndexOf($w, [StringComparison]::OrdinalIgnoreCase)
    while ($i -ge 0 -and $n -lt 200) {
      $rtb.Select($i, $w.Length); $rtb.SelectionBackColor = (C '#FBE7C3'); $n++
      $i = $t.IndexOf($w, $i + $w.Length, [StringComparison]::OrdinalIgnoreCase)
    }
  }
  $rtb.Select(0, 0)
}
# right-click on a result
$script:ResMenu = New-Object System.Windows.Forms.ContextMenuStrip
$rmk = (Get-SystemDpi) / 96.0; $script:ResMenu.Font = Get-UiFont 'base' $rmk
$miRO = $script:ResMenu.Items.Add('Open'); $miRO.Font = Get-UiFont 'btn' $rmk
$miRS = $script:ResMenu.Items.Add('Show in folder')
$miRC = $script:ResMenu.Items.Add('Copy the full path')
$miRO.Add_Click({ if ($script:lbRes.SelectedIndex -ge 0) { Open-File ([string]$script:lbRes.SelectedItem.path) } })
$miRS.Add_Click({ if ($script:lbRes.SelectedIndex -ge 0) { Show-InFolder ([string]$script:lbRes.SelectedItem.path) } })
$miRC.Add_Click({ if ($script:lbRes.SelectedIndex -ge 0) { [System.Windows.Forms.Clipboard]::SetText([string]$script:lbRes.SelectedItem.path); Set-Status 'Path copied.' $cTeal } })
$script:ResMenu.Add_Opening({ $pt = $script:lbRes.PointToClient([System.Windows.Forms.Cursor]::Position); $i = $script:lbRes.IndexFromPoint($pt); if ($i -ge 0) { $script:lbRes.SelectedIndex = $i } else { $_.Cancel = $true } })

# ---------- Cleanup (lists; file or empty-folder Delete to Recycle Bin after confirm; no tidy) ----------
$script:CleanMode = 'same'
$script:LastCleanup = $null
$script:CurCleanPath = $null
function Update-CleanDeleteEnabled {
  if (-not $script:btnCleanDel) { return }
  $path = Get-SelectedCleanupPath
  $script:btnCleanDel.Enabled = [bool]$path
}
function Get-SelectedCleanupPath {
  # Large files / empty folders: the highlighted list row. Same name: the path last chosen in the detail pane (Delete there sets it).
  if ($script:CleanMode -eq 'large') {
    if ($script:lbClean -and $script:lbClean.SelectedIndex -ge 0 -and $script:lbClean.SelectedItem.kind -eq 'large') {
      return [string]$script:lbClean.SelectedItem.g.path
    }
    return $null
  }
  if ($script:CleanMode -eq 'empty') {
    if ($script:lbClean -and $script:lbClean.SelectedIndex -ge 0 -and $script:lbClean.SelectedItem.kind -eq 'empty') {
      return [string]$script:lbClean.SelectedItem.g.path
    }
    return $null
  }
  if ($script:CleanMode -eq 'same' -and $script:CurCleanPath) { return [string]$script:CurCleanPath }
  $null
}
function Confirm-CleanupDelete([string]$path) {
  if (-not $path) {
    if ($script:CleanMode -eq 'empty') {
      [void](Show-Confirm 'Pick a folder first' 'Highlight an empty folder in the list, then choose Delete.' 'OK' $cNavy '')
    } elseif ($script:CleanMode -eq 'same') {
      [void](Show-Confirm 'Pick a file first' 'In Same name, choose Delete next to the path you want to remove. Only that one file is sent to the Recycle Bin, not the whole group.' 'OK' $cNavy '')
    } else {
      [void](Show-Confirm 'Pick a file first' 'Highlight a file in the list, then choose Delete.' 'OK' $cNavy '')
    }
    return
  }
  $isDir = Test-Path -LiteralPath $path -PathType Container
  $isFile = Test-Path -LiteralPath $path -PathType Leaf
  $name = [IO.Path]::GetFileName($path.TrimEnd('\'))
  if (-not $name) { $name = $path }
  if (-not $isDir -and -not $isFile) {
    [void](Show-Confirm 'Not found' ("'$name' is not there any more.`r`n`r`n$path") 'OK' $cNavy '')
    Refresh-Cleanup -Force
    return
  }
  if ($isDir) {
    if (-not (Test-DirIsEmpty $path)) {
      [void](Show-Confirm 'Folder not empty' ("'$name' is not empty (it has files or subfolders, including online-only OneDrive files), so FileWize will not delete it.`r`n`r`n$path") 'OK' $cNavy '')
      Refresh-Cleanup -Force
      return
    }
  }
  $why = Test-CanRecycle $path
  if ($why) {
    [void](Show-Confirm 'Cannot use the Recycle Bin' ("Nothing was deleted, because:`r`n$path ($why)") 'OK' $cNavy '')
    return
  }
  if ($isDir) {
    $body = "Send this empty folder to the Recycle Bin?`r`n`r`n   $name`r`n   $path`r`n`r`nYou can restore it from the Recycle Bin. FileWize checks again first; if anything is inside (including online-only OneDrive files), it leaves the folder alone."
  } else {
    $body = "Send this file to the Recycle Bin?`r`n`r`n   $name`r`n   $path`r`n`r`nYou can restore it from the Recycle Bin."
  }
  $ok = Show-Confirm 'Send to the Recycle Bin?' $body 'Send to Recycle Bin' $cCoral 'Cancel'
  if (-not $ok) { return }
  if ($isDir) {
    if (-not (Test-Path -LiteralPath $path -PathType Container)) {
      [void](Show-Confirm 'Not found' ("'$name' is not there any more.`r`n`r`n$path") 'OK' $cNavy '')
      Refresh-Cleanup -Force
      return
    }
    if (-not (Test-DirIsEmpty $path)) {
      [void](Show-Confirm 'Folder not empty' ("'$name' is not empty (it has files or subfolders, including online-only OneDrive files), so FileWize will not delete it.`r`n`r`n$path") 'OK' $cNavy '')
      Refresh-Cleanup -Force
      return
    }
  }
  $err = Remove-ToRecycleBin $path 'Cleanup'
  if ($err) {
    [void](Show-Confirm 'Not deleted' $err 'OK' $cNavy '')
    return
  }
  $script:CurCleanPath = $null
  Set-Status "Sent '$name' to the Recycle Bin. You can restore it from there." $cTeal
  Refresh-Cleanup -Force
}
function Set-CleanMode([string]$m) {
  $script:CleanMode = $m
  $script:CurCleanPath = $null
  Set-BtnColor $script:btnCleanSame $(if ($m -eq 'same') { $cNavy } else { $cTabOff }) $(if ($m -eq 'same') { $cWhite } else { $cNavy })
  Set-BtnColor $script:btnCleanLarge $(if ($m -eq 'large') { $cNavy } else { $cTabOff }) $(if ($m -eq 'large') { $cWhite } else { $cNavy })
  Set-BtnColor $script:btnCleanEmpty $(if ($m -eq 'empty') { $cNavy } else { $cTabOff }) $(if ($m -eq 'empty') { $cWhite } else { $cNavy })
  Refresh-Cleanup -Force
}
function Refresh-Cleanup([switch]$Force) {
  if (-not $script:Eng) { $script:lblCleanHead.Text = 'Search is starting, one moment...'; return }
  $script:lblCleanHead.Text = 'Loading cleanup list...'
  $mode = $script:CleanMode
  if ($mode -eq 'same') {
    $d = Invoke-Engine '/cleanup/same-name' $null 15000
    if (-not $d) { $script:lblCleanHead.Text = 'Could not load the list. Try again.'; return }
    $script:LastCleanup = @{ mode = 'same'; data = $d }
    Fill-CleanupSame $d
  } elseif ($mode -eq 'large') {
    $d = Invoke-Engine '/cleanup/large-files' $null 15000
    if (-not $d) { $script:lblCleanHead.Text = 'Could not load the list. Try again.'; return }
    $script:LastCleanup = @{ mode = 'large'; data = $d }
    Fill-CleanupLarge $d
  } else {
    $d = Invoke-Engine '/cleanup/empty-folders' $null 30000
    if (-not $d) { $script:lblCleanHead.Text = 'Could not load the list. Try again.'; return }
    $script:LastCleanup = @{ mode = 'empty'; data = $d }
    Fill-CleanupEmpty $d
  }
}
function Fill-CleanupSame($d) {
  $lb = $script:lbClean; $lb.BeginUpdate(); $lb.Items.Clear()
  foreach ($g in @($d.groups)) {
    $n = @($g.files).Count
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'same'; key = $g.key; g = $g; title = [string]$g.name; sub = ("Same name in {0} folders ({1} files)" -f [int]$g.folders, $n) })
  }
  $lb.EndUpdate()
  $n = [int]$d.total
  $script:lblCleanHead.Text = if ($n -eq 0) { 'No matching filenames in more than one folder.' } else { "$n filename$(if ($n -ne 1) { 's' }) appear in more than one folder" }
  $script:lblCleanHint.Text = 'Same name does not mean same content. Delete removes only the path you pick.'
  $script:CurCleanPath = $null
  if ($lb.Items.Count) { $lb.SelectedIndex = 0 } else { Clear-CleanDetail }
  Update-CleanDeleteEnabled
}
function Fill-CleanupLarge($d) {
  $lb = $script:lbClean; $lb.BeginUpdate(); $lb.Items.Clear()
  foreach ($f in @($d.files)) {
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'large'; key = [string]$f.path; g = $f; title = [string]$f.name; sub = ("$(Format-Size $f.size)   $([string]$f.dir)") })
  }
  $lb.EndUpdate()
  $n = @($d.files).Count
  $script:lblCleanHead.Text = if ($n -eq 0) { "No files over $(Format-Size $d.min_size) in the index yet." } else { "$n large file$(if ($n -ne 1) { 's' }) (over $(Format-Size $d.min_size))" }
  $script:lblCleanHint.Text = 'Highlight a file and choose Delete to send it to the Recycle Bin (you confirm first).'
  if ($lb.Items.Count) { $lb.SelectedIndex = 0 } else { Clear-CleanDetail; $script:CurCleanPath = $null }
  Update-CleanDeleteEnabled
}
function Fill-CleanupEmpty($d) {
  $lb = $script:lbClean; $lb.BeginUpdate(); $lb.Items.Clear()
  foreach ($f in @($d.folders)) {
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'empty'; key = [string]$f.path; g = $f; title = [string]$f.name; sub = [string]$f.path })
  }
  $lb.EndUpdate()
  $n = [int]$d.total
  $script:lblCleanHead.Text = if ($n -eq 0) { 'No empty folders found under your search folders.' } else { "$n empty folder$(if ($n -ne 1) { 's' })" }
  $script:lblCleanHint.Text = 'Only truly empty folders. Online-only OneDrive files count as content. Delete asks first, then Recycle Bin; leaves alone if anything is inside.'
  $script:CurCleanPath = $null
  if ($lb.Items.Count) { $lb.SelectedIndex = 0 } else { Clear-CleanDetail }
  Update-CleanDeleteEnabled
}
function Clear-CleanDetail {
  if (-not $script:pnlCleanDetail) { return }
  $old = @($script:pnlCleanDetail.Controls); $script:pnlCleanDetail.Controls.Clear(); foreach ($c in $old) { try { $c.Dispose() } catch {} }
}
function Show-CleanDetail($item) {
  if (-not $item) { return }
  $saveK = $script:K; $script:K = $script:MainK
  $script:pnlCleanDetail.SuspendLayout()
  try {
    Clear-CleanDetail
    $pn = $script:pnlCleanDetail; $W = 600
    if ($item.kind -eq 'same') {
      $g = $item.g
      $null = New-Lbl ([string]$g.name) 16 12 $W 26 $pn 'head' $cNavy
      $null = New-Lbl ("This name sits in {0} folders. The files may differ. Open each to compare. Delete sends only that one path to the Recycle Bin after you confirm." -f [int]$g.folders) 16 42 $W 44 $pn 'small' $cSub
      $y = 96
      foreach ($f in @($g.files)) {
        $row = New-Object System.Windows.Forms.Panel; $row.SetBounds((S 16), (S $y), (S $W), (S 88)); $row.BackColor = $cPanel
        $pn.Controls.Add($row)
        $null = New-PaintLabel ([string]$f.name) 12 8 360 22 $row 'btn' $cNavy -bg $cPanel
        $b = New-PaintLabel ([string]$f.path) 12 32 576 20 $row 'small' $cText 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix' $cPanel; $script:tip.SetToolTip($b, [string]$f.path)
        $null = New-Lbl ("$(Format-Size $f.size)   changed $(Format-When $f.mtime)") 12 54 360 20 $row 'small' $cSub
        $k2 = New-Btn 'Show' 380 8 90 30 $cNavy $row $cPanel; $k2.Font = F 'small'
        $k3 = New-Btn 'Delete' 480 8 100 30 $cCoral $row $cPanel; $k3.Font = F 'small'
        $k2.Tag = @{ path = [string]$f.path }; $k3.Tag = @{ path = [string]$f.path }
        $script:tip.SetToolTip($k3, 'Send this one file to the Recycle Bin (you confirm first). The other paths with this name stay.')
        $k2.Add_Click({ Show-InFolder $this.Tag.path })
        $k3.Add_Click({ $script:CurCleanPath = [string]$this.Tag.path; Update-CleanDeleteEnabled; Confirm-CleanupDelete ([string]$this.Tag.path) })
        $y += 98
      }
    } elseif ($item.kind -eq 'large') {
      $f = $item.g
      $script:CurCleanPath = [string]$f.path
      $null = New-Lbl ([string]$f.name) 16 12 $W 26 $pn 'head' $cNavy
      $null = New-PaintLabel ([string]$f.path) 16 44 $W 40 $pn 'small' $cText 'Left, Top, WordBreak, PathEllipsis, NoPadding, NoPrefix'
      $null = New-Lbl ("$(Format-Size $f.size)   changed $(Format-When $f.mtime)") 16 90 $W 22 $pn 'small' $cSub
      $null = New-Lbl 'Choose Delete to send this file to the Recycle Bin. You confirm first, and you can restore it from there.' 16 120 $W 40 $pn 'small' $cSub
      $b1 = New-Btn 'Open' 16 170 110 38 $cTeal $pn
      $b2 = New-Btn 'Show in folder' 136 170 160 38 $cNavy $pn
      $b3 = New-Btn 'Delete' 306 170 120 38 $cCoral $pn
      $b1.Tag = @{ path = [string]$f.path }; $b2.Tag = @{ path = [string]$f.path }; $b3.Tag = @{ path = [string]$f.path }
      $script:tip.SetToolTip($b3, 'Send this file to the Recycle Bin (you confirm first)')
      $b1.Add_Click({ Open-File $this.Tag.path }); $b2.Add_Click({ Show-InFolder $this.Tag.path })
      $b3.Add_Click({ Confirm-CleanupDelete ([string]$this.Tag.path) })
      Update-CleanDeleteEnabled
    } else {
      $f = $item.g
      $script:CurCleanPath = [string]$f.path
      $null = New-Lbl ([string]$f.name) 16 12 $W 26 $pn 'head' $cNavy
      $null = New-PaintLabel ([string]$f.path) 16 44 $W 60 $pn 'small' $cText 'Left, Top, WordBreak, PathEllipsis, NoPadding, NoPrefix'
      $null = New-Lbl 'This folder looks empty (including online-only OneDrive files as content). Choose Delete to send it to the Recycle Bin. You confirm first; FileWize leaves it alone if anything is inside.' 16 110 $W 56 $pn 'small' $cSub
      $b2 = New-Btn 'Show parent folder' 16 170 200 38 $cNavy $pn
      $b3 = New-Btn 'Delete' 226 170 120 38 $cCoral $pn
      $parent = [string]$f.parent; if (-not $parent) { $parent = [string]$f.path }
      $b2.Tag = @{ path = $parent }
      $b3.Tag = @{ path = [string]$f.path }
      $script:tip.SetToolTip($b3, 'Send this empty folder to the Recycle Bin (you confirm first)')
      $b2.Add_Click({ try { Start-Process explorer.exe "`"$($this.Tag.path)`"" } catch { Write-ErrLog "open empty parent: $_" } })
      $b3.Add_Click({ Confirm-CleanupDelete ([string]$this.Tag.path) })
      Update-CleanDeleteEnabled
    }
  } finally { $script:pnlCleanDetail.ResumeLayout(); $script:K = $saveK }
}

# ---------- Duplicates ----------
$script:DupWorking = $false; $script:LastDupes = $null
function Refresh-Dupes([switch]$Force) {
  if (-not $script:Eng) { $script:lblDupHead.Text = 'Search is starting, one moment...'; return }
  $script:DupWorking = $true
  if ($Force -or -not $script:LastDupes) { $script:lblDupHead.Text = 'Looking for duplicates...' }
  Poll-Dupes
}
function Poll-Dupes {
  $d = Invoke-Engine '/duplicates' $null 8000
  if (-not $d) { return }
  if ($d.state -eq 'ready') { $script:DupWorking = $false; $script:LastDupes = $d; Fill-Dupes $d }
}
function Fill-Dupes($d) {
  $lb = $script:lbGroups
  $keep = if ($lb.SelectedIndex -ge 0) { [string]$lb.SelectedItem.key } else { '' }
  $lb.BeginUpdate(); $lb.Items.Clear()
  $wasted = 0
  foreach ($g in @($d.exact)) {
    $n = @($g.files).Count; $wasted += [double]$g.wasted
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'exact'; key = $g.key; g = $g; title = ([string]$g.files[0].name); sub = "Exact copies: $n files, $(Format-Size $g.size) each" })
  }
  foreach ($p in @($d.near)) {
    $nw = Get-NearWords $p
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'near'; key = $p.key; g = $p; title = ([string]$p.files[0].name + '  /  ' + [string]$p.files[1].name); sub = $nw.short + $(if ($p.can_merge) { ', can be merged' } else { '' }) })
  }
  $lb.EndUpdate()
  $ne = @($d.exact).Count; $nn = @($d.near).Count
  $script:lblDupHead.Text = if ($ne + $nn -eq 0) {
    $s = $script:LastStatus
    if ($s -and -not $s.first_read_done) { 'No duplicates found yet (still reading).' } else { 'No duplicates found.' }
  } else { "$ne set$(if ($ne -ne 1) { 's' }) of exact copies ($(Format-Size $wasted) could be freed) and $nn near-duplicate$(if ($nn -ne 1) { 's' })" }
  $sel = -1
  for ($i = 0; $i -lt $lb.Items.Count; $i++) { if ([string]$lb.Items[$i].key -eq $keep) { $sel = $i; break } }
  if ($sel -lt 0 -and $lb.Items.Count) { $sel = 0 }
  if ($sel -ge 0) { $lb.SelectedIndex = $sel } else { Clear-DupDetail }
}
# honest wording for a near-duplicate pair: "one is inside the other" is not the same as "95% the same"
function Get-NearWords($p) {
  $f = @($p.files); $small = if ([int]$f[0].words -le [int]$f[1].words) { $f[0] } else { $f[1] }
  if ([double]$p.contained -ge 0.9) {
    $c = [int][Math]::Round(100 * [double]$p.contained)
    @{ short = "Near copies: $c% of the shorter one is in the other"; head = "$c% of $([string]$small.name) is also in the other file. Often a draft and a final under different names." }
  } else {
    $o = [int][Math]::Round(100 * [double]$p.overlap)
    @{ short = "Near copies: about $o% the same text"; head = "These two share about $o% of their text. Often a draft and a final under different names." }
  }
}
function Clear-DupDetail {
  $old = @($script:pnlDetail.Controls); $script:pnlDetail.Controls.Clear(); foreach ($c in $old) { try { $c.Dispose() } catch {} }
}
function Show-DupDetail($item) {
  $saveK = $script:K; $script:K = $script:MainK
  $script:pnlDetail.SuspendLayout()
  try {
    Clear-DupDetail
    $pn = $script:pnlDetail; $g = $item.g; $exact = ($item.kind -eq 'exact')
    $W = 600
    if ($exact) {
      $h1 = 'These files are identical, byte for byte.'
      $h2 = "Keeping one and sending the other$(if (@($g.files).Count -gt 2) { 's' }) to the Recycle Bin frees $(Format-Size $g.wasted)."
    } else {
      $h1 = (Get-NearWords $g).head
      $h2 = 'They are similar, not identical, so each may hold something the other does not.'
    }
    $l1 = New-Lbl $h1 16 12 $W 26 $pn 'head' $cNavy
    $l2 = New-Lbl $h2 16 40 $W 22 $pn 'small' $cSub
    $y = 72
    foreach ($f in @($g.files)) {
      $row = New-Object System.Windows.Forms.Panel; $row.SetBounds((S 16), (S $y), (S $W), (S 112)); $row.BackColor = $cPanel
      $pn.Controls.Add($row)
      $a = New-PaintLabel ([string]$f.name) 12 8 410 24 $row 'btn' $cNavy -bg $cPanel
      $b = New-PaintLabel ([string]$f.path) 12 32 576 20 $row 'small' $cText 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix' $cPanel; $script:tip.SetToolTip($b, [string]$f.path)
      $info = "$(Format-Size $f.size)   changed $(Format-When $f.mtime)"
      if ([int]$f.words -gt 0) { $info += ('   {0:N0} words' -f [int]$f.words) }
      $c = New-Lbl $info 12 52 576 20 $row 'small' $cSub; $c.BackColor = $cPanel
      $sm = if ($f.summary) { '"' + [string]$f.summary + '"' } elseif ($f.kind -eq 'image') { 'A picture.' } else { 'No text to summarise.' }
      $d = New-PaintLabel $sm 12 74 576 36 $row 'small' $cText 'Left, Top, WordBreak, EndEllipsis, NoPadding, NoPrefix' $cPanel; $script:tip.SetToolTip($d, $sm)
      $k1 = New-Btn 'Keep this one' 428 4 104 30 $cTeal $row $cPanel; $k1.Font = F 'small'
      $k2 = New-Btn 'Show' 538 4 52 30 $cTabOff $row $cPanel -fore $cNavy; $k2.Font = F 'small'
      $k1.Tag.path = [string]$f.path; $k2.Tag.path = [string]$f.path
      $script:tip.SetToolTip($k1, $(if ($exact) { 'Keep this file and send the other copies to the Recycle Bin (you confirm first)' } else { 'Keep this file and send the other one to the Recycle Bin (you confirm first)' }))
      $k1.Add_Click({ Confirm-KeepOne $script:CurDup $this.Tag.path })
      $k2.Add_Click({ Show-InFolder $this.Tag.path })
      $y += 122
    }
    $kb = New-Btn $(if (@($g.files).Count -gt 2) { 'Keep all' } else { 'Keep both' }) 16 ($y + 4) 130 38 $cTabOff $pn -fore $cNavy
    $script:tip.SetToolTip($kb, 'Leave these files as they are and stop showing them here')
    $kb.Add_Click({ $r = Invoke-Engine '/keep-both' @{ key = [string]$script:CurDup.key }; if ($r -and $r.ok) { Set-Status 'Kept. FileWize will not show these as duplicates again.' $cTeal; Refresh-Dupes -Force } })
    $da = New-Btn 'Delete all copies' 156 ($y + 4) 170 38 $cCoral $pn
    $script:tip.SetToolTip($da, 'Send every file in this set to the Recycle Bin (you confirm first). Nothing is deleted for good.')
    $da.Add_Click({ Confirm-DeleteAllCopies $script:CurDup })
    if (-not $exact) {
      $mb = New-Btn 'Merge...' 336 ($y + 4) 120 38 $cNavy $pn
      $mb.Enabled = [bool]$g.can_merge
      $mb.Add_Click({ Show-MergePreview $script:CurDup })
      $why = if ($g.can_merge) { 'Adds what is only in the thinner note to the richer one. You see a preview first.' } else { 'Merge is for .txt and .md notes only. Word and PDF files would lose their layout.' }
      $ml = New-Lbl $why 466 ($y + 2) 150 44 $pn 'small' $cSub
    }
    $script:CurDup = $item
  } finally { $script:pnlDetail.ResumeLayout(); $script:K = $saveK }
}
function Confirm-KeepOne($item, [string]$keep) {
  $g = $item.g; $exact = ($item.kind -eq 'exact')
  $others = @($g.files | Where-Object { [string]$_.path -ne $keep } | ForEach-Object { [string]$_.path })
  $bad = @($others | ForEach-Object { $w = Test-CanRecycle $_; if ($w) { "$_ ($w)" } })
  if ($bad.Count) { [void](Show-Confirm 'Cannot use the Recycle Bin' ("Nothing was deleted, because:`r`n" + ($bad -join "`r`n")) 'OK' $cNavy ''); return }
  $list = ($others | ForEach-Object { '   ' + $_ }) -join "`r`n"
  if ($exact) {
    $body = "Keep:`r`n   $keep`r`n`r`nSend to the Recycle Bin:`r`n$list`r`n`r`nThey are identical. FileWize checks that again just before deleting. You can restore them from the Recycle Bin."
    $ok = Show-Confirm "Keep one copy and send $($others.Count) to the Recycle Bin?" $body 'Send to Recycle Bin' $cCoral 'Cancel'
  } else {
    $body = "Keep:`r`n   $keep`r`n`r`nSend to the Recycle Bin:`r`n$list`r`n`r`nThese files are similar, not identical. The one you delete may have text that is not in the one you keep. If you are not sure, choose Keep both$(if ($g.can_merge) { ' or Merge' }). You can restore it from the Recycle Bin."
    $ok = Show-Confirm 'Keep one and send the other to the Recycle Bin?' $body 'Send to Recycle Bin' $cCoral 'Cancel'
  }
  if (-not $ok) { return }
  $r = Invoke-KeepOne $g $keep $exact
  if ($r.Problems.Count) { [void](Show-Confirm 'Not everything was deleted' ($r.Problems -join "`r`n") 'OK' $cNavy '') }
  if ($r.Done) { Set-Status "Sent $($r.Done) file$(if ($r.Done -ne 1) { 's' }) to the Recycle Bin. You can restore from there." $cTeal }
  Refresh-Dupes -Force
}

function Confirm-DeleteAllCopies($item) {
  if (-not $item -or -not $item.g) { return }
  $g = $item.g; $exact = ($item.kind -eq 'exact')
  $seen = @{}; $paths = @()
  foreach ($f in @($g.files)) {
    $p = [string]$f.path
    if (-not $p) { continue }
    $k = $p.ToLowerInvariant()
    if ($seen.ContainsKey($k)) { continue }
    $seen[$k] = $true
    $paths += $p
  }
  $n = $paths.Count
  if ($n -lt 1) { return }
  $setName = [string]$g.files[0].name
  if (-not $setName) { $setName = [IO.Path]::GetFileName($paths[0]) }
  $bad = @($paths | ForEach-Object { $w = Test-CanRecycle $_; if ($w) { "$_ ($w)" } })
  if ($bad.Count) { [void](Show-Confirm 'Cannot use the Recycle Bin' ("Nothing was deleted, because:`r`n" + ($bad -join "`r`n")) 'OK' $cNavy ''); return }
  $list = ($paths | ForEach-Object { '   ' + $_ }) -join "`r`n"
  $kind = if ($exact) { 'exact copies' } else { 'near copies' }
  $body = "Set: $setName`r`nFiles in this set: $n ($kind)`r`n`r`nEVERY file below will go to the Recycle Bin, including ones you may still want. There is no 'keep one' in this step.`r`n`r`n$list`r`n`r`nNothing is deleted for good. You can restore from the Recycle Bin. If you want to keep one copy, Cancel and use Keep this one instead."
  $ok = Show-Confirm "Delete all $n copies of $setName?" $body 'Send all to Recycle Bin' $cCoral 'Cancel'
  if (-not $ok) { return }
  $r = Invoke-DeleteAllCopies $g
  if ($r.Problems.Count) { [void](Show-Confirm 'Not everything was deleted' ($r.Problems -join "`r`n") 'OK' $cNavy '') }
  if ($r.Done) { Set-Status "Sent $($r.Done) file$(if ($r.Done -ne 1) { 's' }) to the Recycle Bin. You can restore from there." $cTeal }
  Refresh-Dupes -Force
}

# ---------- a branded yes/no box (also used as a plain message when $cancelText is empty) ----------
function Show-Confirm([string]$title, [string]$body, [string]$okText, [System.Drawing.Color]$okColor, [string]$cancelText = 'Cancel') {
  $scr = Get-TargetScreen
  $saveK = $script:K; $script:K = (Get-ScreenDpi $scr) / 96.0
  try {
    $d = New-Object System.Windows.Forms.Form
    $d.AutoScaleMode = 'None'; $d.Text = 'FileWize'
    $d.StartPosition = 'Manual'; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $d.BackColor = $cCard; $d.Font = F 'base'; $d.Icon = $script:AppIcon; $d.ShowInTaskbar = $false
    $d.Add_HandleCreated({ Set-TitleBar $this })
    $W = 600
    $sz = [System.Windows.Forms.TextRenderer]::MeasureText($body, (F 'base'), (New-Object System.Drawing.Size((S ($W - 48)), 4000)), [System.Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix')
    $bh = [Math]::Min((S 420), $sz.Height + (S 8))
    $d.ClientSize = New-Object System.Drawing.Size((S $W), ((S 64) + $bh + (S 76)))
    $t = New-Lbl $title 24 18 ($W - 48) 30 $d 'head' $cNavy
    $b = New-Object System.Windows.Forms.Label; $b.Text = $body; $b.Font = F 'base'; $b.ForeColor = $cText; $b.BackColor = $cCard; $b.UseMnemonic = $false
    $b.SetBounds((S 24), (S 56), (S ($W - 48)), $bh); $d.Controls.Add($b)
    $by = [int](((S 64) + $bh + (S 16)) / $script:K)
    $okB = New-Btn $okText 24 $by 220 42 $okColor $d
    $okB.DialogResult = 'OK'; $d.AcceptButton = $okB
    if ($cancelText) { $cb = New-Btn $cancelText 256 $by 120 42 $cTabOff $d -fore $cNavy; $cb.DialogResult = 'Cancel'; $d.CancelButton = $cb } else { $d.CancelButton = $okB }
    $owner = $script:Form
    if ($owner.Visible) { $ob = $owner.Bounds; $d.Location = New-Object System.Drawing.Point(($ob.X + [int](($ob.Width - $d.Width) / 2)), ($ob.Y + [int][Math]::Max(0, ($ob.Height - $d.Height) / 2))) }
    else { $wa = $scr.WorkingArea; $d.Location = New-Object System.Drawing.Point(($wa.X + [int](($wa.Width - $d.Width) / 2)), ($wa.Y + [int](($wa.Height - $d.Height) / 2))) }
  } finally { $script:K = $saveK }
  $res = if ($script:Form.Visible) { $d.ShowDialog($script:Form) } else { $d.TopMost = $true; $d.ShowDialog() }
  $d.Dispose()
  ($res -eq 'OK' -and $cancelText)
}
# ---------- Merge (plain-text notes only) ----------
function Show-MergePreview($item, [string]$target = '') {
  $g = $item.g
  $a = [string]$g.files[0].path; $b = [string]$g.files[1].path
  $body = @{ a = $a; b = $b }; if ($target) { $body.target = $target }
  $p = Invoke-Engine '/merge-preview' $body 15000
  if (-not $p) { return }
  if (-not $p.ok) { [void](Show-Confirm 'These cannot be merged' ([string]$p.reason) 'OK' $cNavy ''); return }
  $scr = Get-TargetScreen
  $saveK = $script:K; $script:K = (Get-ScreenDpi $scr) / 96.0
  try {
    $d = New-Object System.Windows.Forms.Form
    $d.AutoScaleMode = 'None'; $d.Text = 'FileWize - Merge preview'
    $d.ClientSize = New-Object System.Drawing.Size((S 860), (S 640))
    $d.StartPosition = 'Manual'; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $d.BackColor = $cCard; $d.Font = F 'base'; $d.Icon = $script:AppIcon; $d.ShowInTaskbar = $false
    $d.Add_HandleCreated({ Set-TitleBar $this })
    $added = [int]$p.added
    $null = New-Lbl $(if ($added) { "Merge preview: $added paragraph$(if ($added -ne 1) { 's' }) to fold in" } else { 'Nothing to fold in' }) 24 16 812 30 $d 'head' $cNavy
    $null = New-Lbl 'Nothing has been written yet. The highlighted parts are only in the thinner file and would be added. Nothing is reworded or removed.' 24 48 812 22 $d 'small' $cSub
    $c1 = New-Object System.Windows.Forms.Panel; $c1.SetBounds((S 24), (S 78), (S 812), (S 96)); $c1.BackColor = $cPanel; $d.Controls.Add($c1)
    $x = New-Lbl 'KEPT AND UPDATED (more content)' 12 8 300 18 $c1 'cap' $cTeal; $x.BackColor = $cPanel
    $x = New-PaintLabel ("$([IO.Path]::GetFileName([string]$p.target))   ({0:N0} words, name and folder stay the same)" -f [int]$p.target_words) 12 26 790 22 $c1 'btn' $cNavy -bg $cPanel
    $x = New-PaintLabel ([string]$p.target) 12 48 790 20 $c1 'small' $cText 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix' $cPanel
    $x = New-PaintLabel ("Folded in from:  $([IO.Path]::GetFileName([string]$p.thin))  ({0:N0} words),  $([string]$p.thin)" -f [int]$p.thin_words) 12 70 790 20 $c1 'small' $cSub 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix' $cPanel; $script:tip.SetToolTip($x, [string]$p.thin)
    $rtb = New-Object System.Windows.Forms.RichTextBox
    $rtb.SetBounds((S 24), (S 184), (S 812), (S 330)); $rtb.ReadOnly = $true; $rtb.BorderStyle = 'FixedSingle'; $rtb.BackColor = $cCard
    $rtb.Font = F 'small'; $rtb.DetectUrls = $false; $d.Controls.Add($rtb)
    $hl = C '#D3F0EA'
    foreach ($s in @($p.segments)) {
      $start = $rtb.TextLength
      $rtb.AppendText([string]$s.text + "`n`n")
      if ($s.added) { $rtb.Select($start, ([string]$s.text).Length); $rtb.SelectionBackColor = $hl; $rtb.SelectionColor = $cNavy; $rtb.SelectionFont = F 'smallb' }
    }
    $rtb.Select(0, 0)
    $null = New-Lbl ("A backup of $([IO.Path]::GetFileName([string]$p.target)) is saved first, so this can be undone by hand. Plain-text merge only: works for .txt and .md notes.") 24 520 812 40 $d 'small' $cSub
    $go = New-Btn 'Merge and save' 24 574 200 44 $cTeal $d; $go.Enabled = ($added -gt 0)
    $sw = New-Btn 'Use the other file as the target' 236 574 290 44 $cTabOff $d -fore $cNavy
    $cn = New-Btn 'Cancel' 538 574 120 44 $cTabOff $d -fore $cNavy
    $go.DialogResult = 'OK'; $cn.DialogResult = 'Cancel'; $sw.DialogResult = 'Retry'; $d.CancelButton = $cn
    $owner = $script:Form
    if ($owner.Visible) { $ob = $owner.Bounds; $d.Location = New-Object System.Drawing.Point(($ob.X + [int](($ob.Width - $d.Width) / 2)), ($ob.Y + [int][Math]::Max(0, ($ob.Height - $d.Height) / 2))) }
    else { $wa = $scr.WorkingArea; $d.Location = New-Object System.Drawing.Point(($wa.X + [int](($wa.Width - $d.Width) / 2)), ($wa.Y + [int](($wa.Height - $d.Height) / 2))) }
  } finally { $script:K = $saveK }
  $res = $d.ShowDialog($script:Form); $d.Dispose()
  if ($res -eq 'Retry') { Show-MergePreview $item ([string]$p.thin); return }
  if ($res -ne 'OK') { return }
  $r = Invoke-Engine '/merge-apply' @{ a = $a; b = $b; target = [string]$p.target; token = [string]$p.token } 20000
  if (-not $r -or -not $r.ok) { [void](Show-Confirm 'Nothing was merged' $(if ($r) { [string]$r.reason } else { 'The search engine did not answer.' }) 'OK' $cNavy ''); return }
  Add-CsvLog 'Merged' ([string]$r.thin) ([string]$r.target) 'Merge'
  $del = Show-Confirm 'Merged. Delete the thinner file?' ("$([IO.Path]::GetFileName([string]$r.target)) now has everything from both files.`r`nA backup of how it was before is here:`r`n   $([string]$r.backup)`r`n`r`nDo you want to send the thinner file to the Recycle Bin?`r`n   $([string]$r.thin)") 'Send to Recycle Bin' $cCoral 'Keep it'
  if ($del) { $e = Remove-ToRecycleBin ([string]$r.thin); if ($e) { [void](Show-Confirm 'Not deleted' $e 'OK' $cNavy '') } else { Set-Status 'Merged, and the thinner file is in the Recycle Bin.' $cTeal } }
  else { Set-Status "Merged into $([IO.Path]::GetFileName([string]$r.target)). Both files kept." $cTeal }
  Refresh-Dupes -Force
}

# =====================================================================
#  SUBSCRIBE SCREEN  (covers the work area until the subscription is active; the teal header and seal stay)
# =====================================================================
function Remove-SubscribePanel {
  if ($script:pnlSub -and -not $script:pnlSub.IsDisposed) { $form.Controls.Remove($script:pnlSub); try { $script:pnlSub.Dispose() } catch {} }
  $script:pnlSub = $null
}
function Show-SubscribePanel($lic, [string]$message = '') {
  Remove-SubscribePanel
  $t = Get-SubscribeText $lic
  $p = New-Card 20 96 1080 616 $form
  $script:pnlSub = $p
  $p.AccessibleName = $t.title
  $null = New-Lbl $t.title 40 34 580 40 $p 'head' $cNavy
  $intro = New-Lbl $t.intro 40 82 580 92 $p 'base' $cText; $intro.UseMnemonic = $false
  $y = 190
  foreach ($pt in $t.points) {
    $dot = New-Object System.Windows.Forms.Panel; $dot.SetBounds((S 40), (S ($y + 6)), (S 12), (S 12)); $dot.BackColor = $cCard
    $dot.Add_Paint({ param($s, $e) $e.Graphics.SmoothingMode = 'AntiAlias'; $b = New-Object System.Drawing.SolidBrush($cTeal); $e.Graphics.FillEllipse($b, 0, 0, ($s.Width - 1), ($s.Height - 1)); $b.Dispose() })
    $p.Controls.Add($dot)
    $l = New-Lbl $pt 64 $y 556 52 $p 'base' $cText; $l.UseMnemonic = $false
    $y += 64
  }
  if ($t.trial) { $null = New-Lbl $t.trial 40 ($y + 8) 580 26 $p 'small' $cSub }

  # price box on the right
  $box = New-Object System.Windows.Forms.Panel; $box.SetBounds((S 660), (S 34), (S 380), (S 440)); $box.BackColor = $cTint
  $p.Controls.Add($box)
  $null = (New-Lbl 'FileWize for a year' 28 24 324 28 $box 'btn' $cNavy) | ForEach-Object { $_.BackColor = $cTint; $_ }
  $lp = New-Lbl $t.price 28 60 324 56 $box 'title' $cNavy; $lp.BackColor = $cTint
  $l2 = New-Lbl $t.per 28 114 324 24 $box 'base' $cSub; $l2.BackColor = $cTint
  $lt = New-Lbl $t.terms 28 148 324 86 $box 'small' $cText; $lt.BackColor = $cTint
  $script:btnSubscribe = New-Btn $t.buy 28 246 324 48 $cTeal $box $cTint
  $script:btnRestore = New-Btn $t.restore 28 306 324 42 $cCard $box $cTint -fore $cNavy
  $lb = New-Lbl $t.paidBy 28 360 324 22 $box 'small' $cSub; $lb.BackColor = $cTint
  $note = if ($message) { $message } else { $t.note }
  $script:lblSubMsg = New-Lbl $note 28 386 324 48 $box 'small' $cCoral; $script:lblSubMsg.BackColor = $cTint; $script:lblSubMsg.UseMnemonic = $false
  $script:tip.SetToolTip($script:btnSubscribe, 'Opens the Microsoft Store payment window')
  $script:tip.SetToolTip($script:btnRestore, 'Checks the Microsoft Store for a subscription you already have')
  $script:btnSubscribe.Add_Click({ On-Subscribe })
  $script:btnRestore.Add_Click({ On-Restore })
  $null = New-Lbl 'Questions? The FileWize page in the Microsoft Store has our contact details.' 40 576 580 22 $p 'small' $cSub
  $p.BringToFront()
  if ($script:picSeal) { $script:picSeal.BringToFront() }
}
function Set-SubBusy([bool]$busy, [string]$text = '') {
  foreach ($b in @($script:btnSubscribe, $script:btnRestore)) { if ($b) { $b.Enabled = -not $busy } }
  if ($script:lblSubMsg) { $script:lblSubMsg.ForeColor = $(if ($busy) { $cSub } else { $cCoral }); $script:lblSubMsg.Text = $text }
  $form.Cursor = $(if ($busy) { [System.Windows.Forms.Cursors]::WaitCursor } else { [System.Windows.Forms.Cursors]::Default })
  [System.Windows.Forms.Application]::DoEvents()
}
function On-Subscribe {
  Set-SubBusy $true 'Opening the Microsoft Store...'
  $r = Invoke-LicenceBuy $form.Handle
  Set-SubBusy $false ''
  Update-LicenceView $r.message
  if ($r.result -and $r.result.unlocked) { Set-Status 'Thank you for subscribing! FileWize is now reading your folders.' $cTeal }
}
function On-Restore {
  Set-SubBusy $true 'Checking with the Microsoft Store...'
  $r = Invoke-LicenceRestore
  Set-SubBusy $false ''
  Update-LicenceView $r.message
  if ($r.result -and $r.result.unlocked) { Set-Status 'Welcome back. Your subscription is active.' $cTeal }
}
# show the work area or the subscribe screen, and start or stop reading to match
function Update-LicenceView([string]$message = '') {
  $lic = $script:Licence
  if ($lic -and $lic.unlocked) {
    Remove-SubscribePanel
    foreach ($c in @($script:barMain, $script:cardMain)) { if ($c) { $c.Visible = $true } }
    [void](Start-Engine)
    if ($lic.state -eq 'grace') { Set-Status (Get-LicenceSummary $lic) $cOrange }
  } else {
    Stop-Engine
    foreach ($c in @($script:barMain, $script:cardMain)) { if ($c) { $c.Visible = $false } }
    Show-SubscribePanel $lic $message
  }
  $form.Invalidate()
}

# =====================================================================
#  SETTINGS  (the gear). Nothing changes until you press Save.
# =====================================================================
function Show-Settings {
  if ($script:SettingsOpen) { return }
  $script:SettingsOpen = $true
  try {
  $scr = Get-TargetScreen
  $saveK = $script:K; $script:K = (Get-ScreenDpi $scr) / 96.0
  try {
    $d = New-Object System.Windows.Forms.Form
    $d.AutoScaleMode = 'None'
    $d.Text = 'FileWize - Settings'; $d.ClientSize = New-Object System.Drawing.Size((S 640), (S 628))
    $d.StartPosition = 'Manual'; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $d.BackColor = $cBg; $d.Font = F 'base'; $d.Icon = $script:AppIcon; $d.ShowInTaskbar = $false
    $d.Add_HandleCreated({ Set-TitleBar $this })
    $t1 = New-Lbl 'Settings' 24 12 592 32 $d 'head' $cNavy; $t1.BackColor = $cBg
    $t2 = New-Lbl 'Change what you need, then press Save. Cancel leaves everything as it was.' 24 42 592 22 $d 'small' $cSub; $t2.BackColor = $cBg

    # 1. folders to search
    $c1 = New-Card 20 70 600 258 $d
    $null = New-Lbl 'FOLDERS TO SEARCH' 20 12 400 18 $c1 'cap' $cSub
    $clb = New-Object System.Windows.Forms.CheckedListBox
    $clb.SetBounds((S 20), (S 34), (S 560), (S 112)); $clb.CheckOnClick = $true; $clb.BorderStyle = 'FixedSingle'; $clb.Font = F 'base'; $clb.IntegralHeight = $false
    $c1.Controls.Add($clb)
    $bAdd = New-Btn 'Add a folder...' 20 152 150 34 $cNavy $c1
    $bRem = New-Btn 'Remove' 180 152 100 34 $cTabOff $c1 -fore $cNavy
    $chkCloud = New-Check 'Also read OneDrive files that are only in the cloud' 20 192 560 $c1
    $null = New-Lbl 'Off is best: reading them downloads every one. Windows, program and system folders are always left out.' 20 218 560 34 $c1 'small' $cSub
    $script:tip.SetToolTip($bRem, 'Stops searching a folder you added. Its files are not touched.')

    # 2. reading
    $c2 = New-Card 20 338 600 110 $d
    $null = New-Lbl 'READING' 20 12 400 18 $c2 'cap' $cSub
    $chkPause = New-Check 'Pause reading for now' 20 32 560 $c2
    $null = New-Lbl 'Reading runs at low priority and waits when the battery is low. The index stays on this computer, in:' 20 62 560 22 $c2 'small' $cSub
    $null = New-PaintLabel ([string]$script:EngineData) 20 82 560 20 $c2 'small' $cText 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix'

    # 3. subscription
    $c3 = New-Card 20 458 600 100 $d
    $null = New-Lbl 'SUBSCRIPTION' 20 12 400 18 $c3 'cap' $cSub
    $ls = New-Lbl (Get-LicenceSummary $script:Licence) 20 32 400 56 $c3 'small' $cText; $ls.UseMnemonic = $false
    $bMan = New-Btn 'Manage subscription' 424 40 156 34 $cTabOff $c3 -fore $cNavy; $bMan.Font = F 'small'
    $script:tip.SetToolTip($bMan, 'Opens your Microsoft account in the browser, where you can see or cancel your FileWize subscription')
    $bMan.Add_Click({ try { Start-Process $script:ManageSubscriptionUrl } catch { Write-ErrLog "manage subscription: $_" } })

    $btnSave = New-Btn 'Save' 364 576 136 42 $cTeal $d $cBg
    $btnCancel = New-Btn 'Cancel' 510 576 110 42 $cTabOff $d $cBg -fore $cNavy
    $d.AcceptButton = $btnSave; $d.CancelButton = $btnCancel
    $btnSave.DialogResult = 'OK'; $btnCancel.DialogResult = 'Cancel'

    # current values (a working copy: nothing changes until Save)
    $work = New-Object System.Collections.ArrayList
    foreach ($f in Get-SearchFolders) { [void]$work.Add([pscustomobject]@{ label = [string]$f.label; path = [string]$f.path; on = [bool]$f.on; fixed = [bool]$f.fixed }) }
    $fill = {
      param($clb, $work)
      $clb.Items.Clear()
      foreach ($f in $work) { [void]$clb.Items.Add(("{0}   {1}" -f $f.label, $f.path), [bool]$f.on) }
    }
    & $fill $clb $work
    $chkCloud.Checked = [bool]$script:Cfg.includeCloud
    $chkPause.Checked = [bool]$script:Cfg.readingPaused
    $d.Tag = @{ work = $work; clb = $clb; fill = $fill }
    $clb.Add_ItemCheck({ param($s, $e) $t = $s.FindForm().Tag; $t.work[$e.Index].on = ($e.NewValue -eq 'Checked') })
    $bAdd.Add_Click({
      $t = $this.FindForm().Tag
      $fb = New-Object System.Windows.Forms.FolderBrowserDialog
      $fb.Description = 'Choose a folder for FileWize to search. Its files stay where they are.'; $fb.ShowNewFolderButton = $false
      if ($fb.ShowDialog($this.FindForm()) -eq 'OK' -and $fb.SelectedPath) {
        $p = $fb.SelectedPath; $why = Test-SearchFolder $p
        if ($why) { [System.Windows.Forms.MessageBox]::Show($this.FindForm(), $why, 'FileWize') | Out-Null }
        elseif (-not ($t.work | Where-Object { $_.path -ieq $p })) { [void]$t.work.Add([pscustomobject]@{ label = (Split-Path -Leaf $p); path = $p; on = $true; fixed = $false }); & $t.fill $t.clb $t.work }
      }
      $fb.Dispose()
    })
    $bRem.Add_Click({
      $t = $this.FindForm().Tag; $i = $t.clb.SelectedIndex
      if ($i -lt 0) { return }
      if ($t.work[$i].fixed) { [System.Windows.Forms.MessageBox]::Show($this.FindForm(), 'Documents, Desktop and Downloads can be switched off with their tick, but not removed.', 'FileWize') | Out-Null; return }
      $t.work.RemoveAt($i); & $t.fill $t.clb $t.work
    })

    $owner = $script:Form
    if ($owner.Visible) { $ob = $owner.Bounds; $d.Location = New-Object System.Drawing.Point(($ob.X + [int](($ob.Width - $d.Width) / 2)), ($ob.Y + [int][Math]::Max(0, ($ob.Height - $d.Height) / 2))) }
    else { $wa = $scr.WorkingArea; $d.Location = New-Object System.Drawing.Point(($wa.X + [int](($wa.Width - $d.Width) / 2)), ($wa.Y + [int][Math]::Max(0, ($wa.Height - $d.Height) / 2))) }
    $wa = $scr.WorkingArea
    if ($d.Bottom -gt $wa.Bottom) { $d.Top = [Math]::Max($wa.Y, $wa.Bottom - $d.Height) }
  } finally { $script:K = $saveK }

  $res = if ($script:Form.Visible) { $d.ShowDialog($script:Form) } else { $d.TopMost = $true; $d.ShowDialog() }
  $new = @{ folders = @($d.Tag.work); cloud = $chkCloud.Checked; pause = $chkPause.Checked }
  $d.Dispose()
  if ($res -ne 'OK') { return }
  $c = $script:Cfg
  $oldF = (@(Get-SearchFolders | ForEach-Object { "$($_.path)|$($_.on)" }) -join ';'); $newF = (@($new.folders | ForEach-Object { "$($_.path)|$($_.on)" }) -join ';')
  $engChanged = ($oldF -ne $newF) -or ([bool]$c.includeCloud -ne $new.cloud) -or ([bool]$c.readingPaused -ne $new.pause)
  $c.searchFolders = @($new.folders); $c.includeCloud = $new.cloud; $c.readingPaused = $new.pause
  $c.startWithWindows = $false
  Save-Settings
  if ($engChanged) { Write-EngineConfig; [void](Invoke-Engine '/reload' @{}); Fill-Where }
  Set-Status $(if ($engChanged) { 'Saved. The folder list is being checked now.' } else { 'Settings saved.' }) $cTeal
  if ($engChanged) { Run-Search }
  } finally { $script:SettingsOpen = $false }
}

# Tidy / Organise removed 6 Nov 2026 (Find + Duplicates + Cleanup only)
function Show-TidyPreview {
  [void](Show-Confirm 'Tidy is no longer part of FileWize' 'FileWize finds files, finds copies, and lists cleanup helpers. It does not file or tidy the Desktop for you.' 'OK' $cNavy '')
}
function Get-TidyPlan { @() }

# =====================================================================
#  START  (one window; no tray icon. Closing the window closes FileWize and its search engine.)
# =====================================================================
function Show-Main($scr = $null) {
  if (-not $script:Form.Visible) {
    if (-not $scr) { $scr = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position) }
    $d = Get-ScreenDpi $scr
    if ($d -ne $script:MainDpi) { $script:MainDpi = $d; $script:MainK = $d / 96.0; Build-Main }
    $wa = $scr.WorkingArea
    $script:Form.Location = New-Object System.Drawing.Point(($wa.X + [int][Math]::Max(0, ($wa.Width - $script:Form.Width) / 2)), ($wa.Y + [int][Math]::Max(0, ($wa.Height - $script:Form.Height) / 2)))
    $script:Form.Show()
  }
  if ($script:Form.WindowState -eq 'Minimized') { $script:Form.WindowState = 'Normal' }
  $script:Form.Activate(); $script:Form.BringToFront()
}
$script:Exiting = $false
function Exit-App {
  if ($script:Exiting) { return }
  $script:Exiting = $true
  try { $tEngine.Stop(); $tSignal.Stop(); $tLicence.Stop() } catch {}
  Stop-Engine; Close-Note
  try { $script:Form.Close() } catch {}
  try { $script:Mutex.ReleaseMutex() } catch {}
  $script:Ctx.ExitThread()
}

$form.Add_HandleCreated({ Set-TitleBar $this })
$form.Add_FormClosing({ param($s, $e) if (-not $script:Exiting) { $e.Cancel = $true; Exit-App } })
$form.Add_KeyDown({ param($s, $e) if ($e.Control -and $e.KeyCode -eq 'F' -and $script:Licence.unlocked) { Select-View 'find'; $script:txtSearch.SelectAll(); $script:txtSearch.Focus(); $e.SuppressKeyPress = $true } })

# a second copy was started (show this window) or -Quit was used (close)
$tSignal = New-Object System.Windows.Forms.Timer; $tSignal.Interval = 700
$tSignal.Add_Tick({ if ($script:QuitEvent.WaitOne(0)) { Exit-App; return }; if ($script:ShowEvent.WaitOne(0)) { Show-Main } })

# check the subscription again every 6 hours, and soon after a paid year ends
$script:LicenceCheckedAt = Get-Date
$tLicence = New-Object System.Windows.Forms.Timer; $tLicence.Interval = 600000   # every 10 minutes: is a check due?
$tLicence.Add_Tick({
  $lic = $script:Licence
  $due = ((Get-Date) - $script:LicenceCheckedAt).TotalHours -ge 6
  if ($lic -and $lic.expires -and (Get-LicNow) -ge ([datetime]$lic.expires)) { $due = $true }
  if ($lic -and -not $lic.unlocked) { $due = $false }   # locked: the buttons on the subscribe screen do the checking
  if (-not $due) { return }
  $was = [bool]$lic.unlocked
  [void](Update-Licence); $script:LicenceCheckedAt = Get-Date
  if ($was -ne [bool]$script:Licence.unlocked -or $script:Licence.state -eq 'grace') { Update-LicenceView }
})

$script:MainDpi = Get-PointDpi ([System.Windows.Forms.Cursor]::Position.X) ([System.Windows.Forms.Cursor]::Position.Y)
$script:MainK = $script:MainDpi / 96.0
[void](Update-Licence)
Build-Main
$null = $form.Handle
Update-LicenceView
$tEngine.Start(); $tSignal.Start(); $tLicence.Start()

Show-Main
$script:Ctx = New-Object System.Windows.Forms.ApplicationContext
[System.Windows.Forms.Application]::Run($script:Ctx)
