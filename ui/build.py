r"""Builds src-v2-search/FileWize.ps1 from parts/.
A, B, C are slices of the v1.2 window (src/FileWize.ps1, 19 Oct 2026), taken by build.py itself
so they stay identical to the installed v1.2 code apart from the patches below.
6 Nov 2026: Tidy dialog (old slice T) is no longer included; Sync-Startup is Clear-Startup
(remove only); startWithWindows defaults to false; Move-OneFile / Invoke-Tidy refuse.
9 Nov 2026 (Store build): data (settings, logs, licence, index) in %LOCALAPPDATA%\FileWize, not beside the
script; no Startup shortcut code, no tray icon, no screenshot hook; subscription parts 2b-licence + 3b-subscribe.
The build fails if the word in BANNED appears in any part or in the output (case-insensitive).
Run: python3 build.py"""
import os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', 'store'))
from check_banned import scan_text   # the maker's-mark rule: see store/check_banned.py
here = os.path.dirname(os.path.abspath(__file__)); d = os.path.join(here, 'parts')
v12 = open(os.path.join(here, '..', '..', 'src', 'FileWize.ps1'), encoding='utf-8-sig').read().replace('\r\n', '\n').split('\n')
sl = lambda a, b: '\n'.join(v12[a - 1:b]) + '\n'
A = sl(17, 321)
B = sl(416, 437)
C = sl(440, 750)
def patch(text, old, new):
    assert old in text, old[:80]
    return text.replace(old, new)
A = patch(A, "    otherFolder       = 'Other'", "    otherFolder       = 'Other'\n    searchFolders     = @(Get-DefaultSearchFolders)\n    includeCloud      = $false\n    readingPaused     = $false")
A = patch(A, '    startWithWindows  = $true', '    startWithWindows  = $false')
A = patch(A, "$script:DefaultSettingsPath = Join-Path $script:AppDir 'settings.json'",
"""# 9 Nov 2026: everything FileWize writes lives in %LOCALAPPDATA%\\FileWize (the Store install folder is read-only)
$script:DataHome = if ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'FileWize' } else { Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'FileWize' }
$script:DefaultSettingsPath = Join-Path $script:DataHome 'settings.json'""")
A = patch(A, "$script:DataDir      = Split-Path -Parent $script:SettingsPath\n",
"""$script:DataDir      = Split-Path -Parent $script:SettingsPath
try { [void][IO.Directory]::CreateDirectory($script:DataDir) } catch {}
# one-time move from an older copy that kept its files beside the script (never overwrites)
if ($script:IsRealInstall -and -not (Test-Path -LiteralPath $script:SettingsPath)) {
  foreach ($n in 'settings.json', 'activity.json', 'activity-log.csv') {
    $old = Join-Path $script:AppDir $n
    if ((Test-Path -LiteralPath $old) -and -not (Test-Path -LiteralPath (Join-Path $script:DataDir $n))) { try { Copy-Item -LiteralPath $old -Destination $script:DataDir } catch {} }
  }
}
""")
A = patch(A,
    "$script:LogoPath     = Join-Path $script:AppDir 'FileWize-256.png'",
    "$script:LogoPath     = Join-Path $script:AppDir 'FileWize-256.png'\n$script:SealPath     = Join-Path $script:AppDir 'NJLandman-seal.png'")

A = patch(A,
"function Move-OneFile([string]$path, [string]$batch) {\n  $fi = Get-Item -LiteralPath $path -Force -ErrorAction Stop",
"function Move-OneFile([string]$path, [string]$batch) {\n  throw 'Filing is switched off. FileWize finds and compares files; it does not move them.'\n  $fi = Get-Item -LiteralPath $path -Force -ErrorAction Stop")
A = patch(A,
"function Invoke-Tidy($items) {\n  $batch = 'T' + (Get-Date).ToString('yyyyMMddHHmmss')\n  $moved = @(); $problems = @()\n  foreach ($it in $items) {",
"function Invoke-Tidy($items) {\n  return [pscustomobject]@{ Batch = ''; Moved = @(); Problems = @('Tidy is no longer part of FileWize. Nothing was moved.') }\n  $batch = 'T' + (Get-Date).ToString('yyyyMMddHHmmss')\n  $moved = @(); $problems = @()\n  foreach ($it in $items) {")
import re
B, n = re.subn(r"function Sync-Startup \{.*?\n\}\n?", "function Sync-Startup { }   # 9 Nov 2026: FileWize never touches the Startup folder\n", B, count=1, flags=re.S)
assert n == 1, 'Sync-Startup not found'
B = patch(B, 'Read-Settings\nRead-Activity\n',
"""Read-Settings
if ($script:Cfg -and [bool]$script:Cfg.startWithWindows) { $script:Cfg.startWithWindows = $false; Save-Settings }
Read-Activity
""")
C = patch(C,
    "$script:AppIcon = $null; $script:Logo = $null\ntry { $script:AppIcon = New-Object System.Drawing.Icon($script:IconPath) } catch { $script:AppIcon = [System.Drawing.SystemIcons]::Application }\ntry { $script:Logo = [System.Drawing.Image]::FromFile($script:LogoPath) } catch {}",
    "$script:AppIcon = $null; $script:Logo = $null; $script:Seal = $null\ntry { $script:AppIcon = New-Object System.Drawing.Icon($script:IconPath) } catch { $script:AppIcon = [System.Drawing.SystemIcons]::Application }\ntry { $script:Logo = [System.Drawing.Image]::FromFile($script:LogoPath) } catch {}\ntry { $script:Seal = [System.Drawing.Image]::FromFile($script:SealPath) } catch {}")
C = patch(C, '    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);',
          '    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);\n    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, string l);')
import re
C, n = re.subn(r"function Save-Shot\(\$frm, \[string\]\$file\) \{.*?\n\}\n", "", C, count=1, flags=re.S)
assert n == 1, 'Save-Shot not found'
C = patch(C, "if (-not $created) { if (-not $Tray) { [void]$script:ShowEvent.Set() }; exit }", "if (-not $created) { [void]$script:ShowEvent.Set(); exit }")
mid = """
# v2: folders to search (first run, or settings from v1.2)
if (-not @($script:Cfg.searchFolders | Where-Object { $_ -and $_.path }).Count) { $script:Cfg.searchFolders = @(Get-DefaultSearchFolders); Save-Settings }
if ($NoGui) { return }

"""
tidy_stub = """
# Tidy / Organise removed 6 Nov 2026 (Find + Duplicates + Cleanup only)
function Show-TidyPreview {
  [void](Show-Confirm 'Tidy is no longer part of FileWize' 'FileWize finds files, finds copies, and lists cleanup helpers. It does not file or tidy the Desktop for you.' 'OK' $cNavy '')
}
function Get-TidyPlan { @() }
"""
rd = lambda n: open(os.path.join(d, n), encoding='utf-8').read()
out = ''.join([rd('1-header.ps1'), A, rd('2-engine-client.ps1'), rd('2b-licence.ps1'), '\n', B, mid, C, rd('3-main.ps1'), rd('3b-subscribe.ps1'), rd('4-settings.ps1'), tidy_stub, rd('6-app.ps1')])
for name in ['1-header.ps1', '2-engine-client.ps1', '2b-licence.ps1', '3-main.ps1', '3b-subscribe.ps1', '4-settings.ps1', '6-app.ps1']:
    hits = scan_text(rd(name)); assert not hits, 'banned word in parts/%s: %s' % (name, hits)
low = out.lower()
leftovers = [w for w in ('$shotdir', 'save-shot', 'notifyicon', '$tray', 'createshortcut', "getfolderpath('startup')", 'printwindow') if w in low]
assert not leftovers, 'old startup/tray/screenshot code is back: %s' % leftovers
# 9 Nov 2026 (security audit fix 1): the Store build must carry no test switch, fake provider or clock override.
# Tests get those from tests/LicenceTestHooks.ps1, which is never built in.
TEST_ONLY = ('filewize_licence_', 'new-fakelicenceprovider', 'read-fakestore', 'get-fakeanswer', 'fake-store', 'testprovider', 'testnow', 'testsealkey')
test_hits = [w for w in TEST_ONLY if w in low]
assert not test_hits, 'test-only licence code in the Store build: %s' % test_hits
out = out.replace('\r\n', '\n').replace('\n', '\r\n')
hits = scan_text(out); assert not hits, 'banned word in the built FileWize.ps1: %s' % hits
open(os.path.join(here, '..', 'FileWize.ps1'), 'w', encoding='utf-8-sig', newline='').write(out)
print('built FileWize.ps1,', out.count('\r\n'), 'lines')
