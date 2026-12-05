# Tests the window's non-visual logic (Recycle Bin deletes, re-check before delete, engine client) on the SAMPLE sandbox.
param([Parameter(Mandatory)][string]$Root)
$ErrorActionPreference = 'Continue'
$s = Join-Path $Root 'samples'; $settingsFile = Join-Path $Root 'data-samples\settings.json'
# 9 Nov 2026: reading starts only with an active subscription. Tests use the fake Store (a paid year) in the sandbox,
# from tests/LicenceTestHooks.ps1 (test only; the Store build has no fake provider).
[void][IO.Directory]::CreateDirectory((Split-Path -Parent $settingsFile))
[IO.File]::WriteAllText((Join-Path (Split-Path -Parent $settingsFile) 'fake-store.json'), ('{"network":"online","owned":true,"expires":"' + (Get-Date).ToUniversalTime().AddDays(365).ToString('yyyy-MM-ddTHH:mm:ssZ') + '"}'))
. (Join-Path $Root 'app\FileWize.ps1') -NoGui -Settings $settingsFile
. (Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) 'LicenceTestHooks.ps1')
$ok = 0; $fail = 0
function Check([string]$name, [bool]$cond, $extra = '') { if ($cond) { $script:ok++; "  ok   $name" } else { $script:fail++; "  FAIL $name $extra" } }
$bad = @(Get-OnSearchFolders | Where-Object { -not ([string]$_.path).StartsWith($Root, [StringComparison]::OrdinalIgnoreCase) })
if ($bad.Count -or $script:IsRealInstall) { throw 'Refusing to run: settings do not point at the sandbox.' }
Check 'sandbox settings, not the real install' (-not $script:IsRealInstall)
Check 'index folder is in the sandbox' ($script:EngineData.StartsWith($Root, [StringComparison]::OrdinalIgnoreCase)) $script:EngineData
$t0 = Get-Date
[void](Start-Engine)
while (-not (Connect-Engine) -and ((Get-Date) - $t0).TotalSeconds -lt 60) { Start-Sleep -Milliseconds 200 }
Check "engine started (pythonw, hidden) in $([int]((Get-Date) - $t0).TotalSeconds) s" ([bool]$script:Eng)
do { Start-Sleep -Milliseconds 300; $st = Invoke-Engine '/status' } while (-not $st.first_read_done -and ((Get-Date) - $t0).TotalSeconds -lt 300)
Check "first read finished ($([int]((Get-Date) - $t0).TotalSeconds) s, $($st.total) files)" ([bool]$st.first_read_done)
$r = Invoke-Engine '/search' @{ q = 'loodgieter'; filters = @{} }
Check 'search through the window client (Afrikaans word)' (@($r.results | Where-Object { $_.name -eq 'Boodskaplys.txt' }).Count -eq 1)
$r = Invoke-Engine '/search' @{ q = 'the letter about the solvency ratio'; filters = @{} }
Check 'meaning search through the window client' ($r.results[0].name -eq 'Letter to Botha.docx') ($r.results | ForEach-Object name)
Check 'no Recycle Bin on a network share' ([bool](Test-CanRecycle '\\server\share\a.txt'))
Check 'local fixed drive is fine' (-not (Test-CanRecycle (Join-Path $s 'Desktop\To do.txt')))
do { Start-Sleep -Milliseconds 300; $d = Invoke-Engine '/duplicates' } while ($d.state -ne 'ready')
$g = @($d.exact | Where-Object { @($_.files | ForEach-Object name) -contains 'bobotie copy.txt' })[0]
Check 'exact duplicate group found' ([bool]$g)
$keep = (Join-Path $s 'Documents\Recipes\Bobotie.txt'); $copy = (Join-Path $s 'Desktop\bobotie copy.txt')
# 1) a copy changed after the check: nothing may be deleted
$orig = [IO.File]::ReadAllBytes($copy)
[IO.File]::AppendAllText($copy, "extra line`r`n")
$r = Invoke-KeepOne $g $keep $true
Check 'changed since the check: nothing deleted' ($r.Done -eq 0 -and (Test-Path -LiteralPath $copy)) ($r.Problems -join ' ')
[IO.File]::WriteAllBytes($copy, $orig); (Get-Item -LiteralPath $copy).LastWriteTime = (Get-Item -LiteralPath $keep).LastWriteTime
# 2) keep one: the copy goes to the Recycle Bin
$r = Invoke-KeepOne $g $keep $true
Check 'keep one: copy sent away, original kept' ($r.Done -eq 1 -and -not (Test-Path -LiteralPath $copy) -and (Test-Path -LiteralPath $keep)) ($r.Problems -join ' ')
$rb = (New-Object -ComObject Shell.Application).NameSpace(10)
$item = @($rb.Items() | Where-Object { $_.ExtendedProperty('System.Recycle.DeletedFrom') -eq (Join-Path $s 'Desktop') -and $_.Name -like 'bobotie copy*' })[0]
Check 'it is in the Recycle Bin (not deleted for good)' ([bool]$item)
if ($item) { $item.InvokeVerb('undelete'); Start-Sleep -Seconds 2 }
Check 'restored from the Recycle Bin (test clean-up)' (Test-Path -LiteralPath $copy)
Check 'logged in activity-log.csv' ((Get-Content -LiteralPath $script:CsvPath -Raw) -like '*To Recycle Bin*bobotie copy.txt*')
Check 'missing file: clear message' ([bool](Remove-ToRecycleBin (Join-Path $s 'Desktop\not here.txt')))
Stop-Engine; Start-Sleep -Seconds 2
Check 'engine stopped' (-not (Test-Path -LiteralPath (Join-Path $script:EngineData 'engine.json')))
"RESULT $ok ok, $fail failed"
