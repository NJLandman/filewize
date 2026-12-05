# Sample-only Recycle Bin delete via Remove-ToRecycleBin (Cleanup reason).
# Never touches real media. Creates and removes only filewize-junk-delete-me.txt under FileWize\test-cleanup-delete.
$ErrorActionPreference = 'Stop'
$app = (Join-Path $env:USERPROFILE 'FileWize')
$ps1 = Join-Path $app 'FileWize.ps1'
$raw = Get-Content -LiteralPath $ps1 -Raw
$ok = 0; $fail = 0
function Check([string]$name, [bool]$cond, $extra = '') {
  if ($cond) { $script:ok++; "  ok   $name" } else { $script:fail++; "  FAIL $name $extra" }
}
Check 'Confirm-CleanupDelete in FileWize.ps1' ($raw -match 'function Confirm-CleanupDelete')
Check 'btnCleanDel Delete button in FileWize.ps1' ($raw -match "btnCleanDel = New-Btn 'Delete'")
Check 'Cleanup reason passed to Recycle Bin' ($raw -like "*Remove-ToRecycleBin `$path 'Cleanup'*")
$sandbox = Join-Path $app 'test-cleanup-delete'
New-Item -ItemType Directory -Force -Path $sandbox | Out-Null
$junk = Join-Path $sandbox 'filewize-junk-delete-me.txt'
Set-Content -LiteralPath $junk -Value "FileWize sample delete test $(Get-Date -Format o)" -Encoding UTF8
$engData = Join-Path $env:TEMP ("fw-cleanup-del-index-{0}" -f [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $engData | Out-Null
. $ps1 -NoGui -EngineData $engData
Check 'junk file exists before delete' (Test-Path -LiteralPath $junk)
$why = Test-CanRecycle $junk
Check 'junk is on a recyclable drive' (-not [bool]$why) $why
$err = Remove-ToRecycleBin $junk 'Cleanup'
Check 'Remove-ToRecycleBin returned no error' (-not [bool]$err) $err
Check 'junk file gone from disk' (-not (Test-Path -LiteralPath $junk))
$rb = (New-Object -ComObject Shell.Application).NameSpace(10)
$item = @($rb.Items() | Where-Object {
  $_.Name -like 'filewize-junk-delete-me*' -and
  ($_.ExtendedProperty('System.Recycle.DeletedFrom') -eq $sandbox)
})[0]
if (-not $item) {
  $item = @($rb.Items() | Where-Object { $_.Name -like 'filewize-junk-delete-me*' })[0]
}
Check 'junk is in the Recycle Bin' ([bool]$item)
if ($item) { $item.InvokeVerb('undelete'); Start-Sleep -Seconds 2 }
Check 'junk restored from Recycle Bin' (Test-Path -LiteralPath $junk)
$log = Get-Content -LiteralPath $script:CsvPath -Raw -ErrorAction SilentlyContinue
Check 'activity log notes Cleanup' ($log -like '*To Recycle Bin*filewize-junk-delete-me.txt*Cleanup*')
if (Test-Path -LiteralPath $junk) { Remove-Item -LiteralPath $junk -Force }
if (Test-Path -LiteralPath $sandbox) { Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue }
try { Stop-Engine } catch {}
"RESULT $ok ok, $fail failed"
if ($fail) { exit 1 } else { exit 0 }
