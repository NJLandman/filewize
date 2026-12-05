# Sample-only Recycle Bin delete via Invoke-DeleteAllCopies. Never touches real media.
$ErrorActionPreference = 'Stop'
$app = (Join-Path $env:USERPROFILE 'FileWize')
$ps1 = Join-Path $app 'FileWize.ps1'
$raw = Get-Content -LiteralPath $ps1 -Raw
$ok = 0; $fail = 0
function Check([string]$name, [bool]$cond, $extra = '') {
  if ($cond) { $script:ok++; "  ok   $name" } else { $script:fail++; "  FAIL $name $extra" }
}
Check 'Confirm-DeleteAllCopies in FileWize.ps1' ($raw -match 'function Confirm-DeleteAllCopies')
Check 'Delete all copies button in FileWize.ps1' ($raw -match "New-Btn 'Delete all copies'")
Check 'Invoke-DeleteAllCopies in FileWize.ps1' ($raw -match 'function Invoke-DeleteAllCopies')
$sandbox = Join-Path $env:TEMP 'filewize-delete-all-copies-test'
if (Test-Path -LiteralPath $sandbox) { Remove-Item -LiteralPath $sandbox -Recurse -Force }
New-Item -ItemType Directory -Force -Path $sandbox | Out-Null
$a = Join-Path $sandbox 'sample-a.txt'
$b = Join-Path $sandbox 'sample-b.txt'
$c = Join-Path $sandbox 'sample-c.txt'
$body = "FileWize delete-all-copies sample $(Get-Date -Format o)"
Set-Content -LiteralPath $a -Value $body -Encoding UTF8
Set-Content -LiteralPath $b -Value $body -Encoding UTF8
Set-Content -LiteralPath $c -Value $body -Encoding UTF8
# duplicate path listed twice (simulates same-path bug) should still only delete once
$group = [pscustomobject]@{
  files = @(
    [pscustomobject]@{ path = $a; name = 'sample-a.txt' },
    [pscustomobject]@{ path = $b; name = 'sample-b.txt' },
    [pscustomobject]@{ path = $c; name = 'sample-c.txt' },
    [pscustomobject]@{ path = $a; name = 'sample-a.txt' }
  )
}
$engData = Join-Path $env:TEMP ("fw-del-all-index-{0}" -f [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force -Path $engData | Out-Null
. $ps1 -NoGui -EngineData $engData
foreach ($p in @($a, $b, $c)) { Check "exists before: $(Split-Path $p -Leaf)" (Test-Path -LiteralPath $p) }
$why = @(@($a, $b, $c) | ForEach-Object { Test-CanRecycle $_ } | Where-Object { $_ })
Check 'all three are recyclable' ($why.Count -eq 0) ($why -join '; ')
$r = Invoke-DeleteAllCopies $group
Check 'Done is 3 (same path counted once)' ($r.Done -eq 3) ("Done=$($r.Done) Problems=$($r.Problems -join ' | ')")
Check 'no problems' ($r.Problems.Count -eq 0) ($r.Problems -join ' | ')
foreach ($p in @($a, $b, $c)) { Check "gone from disk: $(Split-Path $p -Leaf)" (-not (Test-Path -LiteralPath $p)) }
$rb = (New-Object -ComObject Shell.Application).NameSpace(10)
$restored = 0
foreach ($name in @('sample-a.txt', 'sample-b.txt', 'sample-c.txt')) {
  $item = @($rb.Items() | Where-Object {
    $_.Name -like ($name + '*') -and
    ($_.ExtendedProperty('System.Recycle.DeletedFrom') -eq $sandbox)
  })[0]
  if (-not $item) { $item = @($rb.Items() | Where-Object { $_.Name -like ($name + '*') })[0] }
  Check "in Recycle Bin: $name" ([bool]$item)
  if ($item) { $item.InvokeVerb('undelete'); $restored++ }
}
Start-Sleep -Seconds 2
foreach ($p in @($a, $b, $c)) { Check "restored: $(Split-Path $p -Leaf)" (Test-Path -LiteralPath $p) }
$log = Get-Content -LiteralPath $script:CsvPath -Raw -ErrorAction SilentlyContinue
Check 'activity log notes Duplicate all copies' ($log -like '*Duplicate all copies*')
if (Test-Path -LiteralPath $sandbox) { Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue }
try { Stop-Engine } catch {}
"RESULT $ok ok, $fail failed"
if ($fail) { exit 1 } else { exit 0 }
