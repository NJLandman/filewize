# Subscription (licence) states with the FAKE provider (tests/LicenceTestHooks.ps1, test only). Runs on the box (pwsh) and on Windows (PowerShell 5.1).
# Loads ui/parts/2b-licence.ps1 on its own (no window, no engine) + the test hooks, and checks the part is in the built FileWize.ps1 unchanged.
# Also checks the built (Store) FileWize.ps1 has no test switch at all, in a separate PowerShell process without the hooks.
# Usage: pwsh -File Test-Licence.ps1      (uses a temp folder; never touches %LOCALAPPDATA%\FileWize)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$part = Join-Path $here '..\ui\parts\2b-licence.ps1'
$built = Join-Path $here '..\FileWize.ps1'
$ok = 0; $fail = 0
function Check([string]$name, [bool]$cond, $extra = '') { if ($cond) { $script:ok++; "  ok   $name" } else { $script:fail++; "  FAIL $name $extra" } }

# what the part expects from the rest of FileWize
$root = Join-Path ([IO.Path]::GetTempPath()) ('fw-licence-test-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
[void][IO.Directory]::CreateDirectory($root)
$script:DataDir = $root; $script:AppDir = $root
$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
function Write-ErrLog([string]$m) { }
function Write-JsonFile([string]$path, $obj) { [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $obj -Depth 8), $script:Utf8) }
. $part
. (Join-Path $here 'LicenceTestHooks.ps1')

$partText = ([IO.File]::ReadAllText($part)).Replace("`r`n", "`n")
$builtText = ([IO.File]::ReadAllText($built)).Replace("`r`n", "`n")
Check 'licence part is in the built FileWize.ps1 unchanged' ($builtText.Contains($partText.Trim()))

function Set-Fake([hashtable]$h) { Write-JsonFile $script:FakeStorePath ([pscustomobject]$h) }
function Reset-All { Remove-Item -LiteralPath $script:FakeStorePath, $script:LicenceCachePath -ErrorAction SilentlyContinue; $script:Licence = $null }
$day0 = [datetime]::new(2026, 11, 9, 8, 0, 0, [DateTimeKind]::Utc)
function Set-Now([datetime]$d) { $script:TestNow = $d }

try {
  $script:TestProvider = 'fake'
  Set-Now $day0

  # 1. never subscribed, online
  Reset-All; Set-Fake @{ network = 'online'; owned = $false }
  $l = Update-Licence
  Check 'new user: state none, locked' ($l.state -eq 'none' -and -not $l.unlocked) $l.state
  Check 'Test-LicenceUnlocked is false' (-not (Test-LicenceUnlocked))
  $t = Get-SubscribeText $l
  $all = ($t.title, $t.intro, ($t.points -join ' '), $t.price, $t.per, $t.terms, $t.trial, $t.buy, $t.restore, $t.paidBy) -join ' '
  Check 'shows US$24.99' ($t.price -eq 'US$24.99' -and $t.buy -eq 'Subscribe for US$24.99 a year') $t.buy
  Check 'says per year and renews every year' ($t.per -eq 'per year' -and $t.terms -like 'Renews every year*')
  Check 'says plainly there is no free trial' ($t.trial -like 'There is no free trial*')
  Check 'no trial offered anywhere else' (($all -replace 'There is no free trial', '') -notmatch '(?i)trial')
  Check 'no "AI" wording' ($all -cnotmatch '\bAI\b' -and $all -notmatch '(?i)artificial')
  Check 'mentions it stays on this computer' ($all -like '*stays on this computer*')

  # 2. subscribe, but the person cancels the Store window
  Set-Fake @{ network = 'online'; owned = $false; nextBuy = 'cancel' }
  $r = Invoke-LicenceBuy
  Check 'cancelled purchase: still locked, kind message' (-not $script:Licence.unlocked -and $r.message -like 'No payment was made*') $r.message

  # 3. subscribe and pay
  Set-Fake @{ network = 'online'; owned = $false; nextBuy = 'succeed' }
  $r = Invoke-LicenceBuy
  $exp = ConvertTo-LicDate $r.result.expires
  Check 'paid: active and unlocked' ($r.result.state -eq 'active' -and $r.result.unlocked -and -not $r.message) $r.result.state
  Check 'paid: runs for one year' ($exp -and [int]($exp - $day0).TotalDays -eq 365) $exp
  Check 'paid: last good answer saved' (Test-Path -LiteralPath $script:LicenceCachePath)
  Check 'summary shows renewal date and price' ((Get-LicenceSummary $script:Licence) -eq 'Subscribed. Renews on 9 November 2027 at US$24.99 a year.') (Get-LicenceSummary $script:Licence)

  # 4. restore on another PC / after reinstall (cache gone, Store says owned)
  Remove-Item -LiteralPath $script:LicenceCachePath
  $r = Invoke-LicenceRestore
  Check 'restore: finds the subscription' ($r.result.state -eq 'active' -and -not $r.message)

  # 5. restore when nothing was bought
  Reset-All; Set-Fake @{ network = 'online'; owned = $false }
  $r = Invoke-LicenceRestore
  Check 'restore without a subscription: locked, explains' (-not $r.result.unlocked -and $r.message -like 'No FileWize subscription was found*') $r.message

  # offline cases start from a paid year (bought day0, ends day0+365)
  $end = $day0.AddDays(365)
  function Start-Paid { Reset-All; Set-Fake @{ network = 'online'; owned = $true; expires = $end.ToString('o') }; Set-Now $day0; [void](Update-Licence); Set-Fake @{ network = 'offline'; owned = $true; expires = $end.ToString('o') } }

  # 6. offline during the paid year
  Start-Paid; Set-Now $day0.AddDays(200)
  $l = Update-Licence
  Check 'offline in the paid year: keeps working' ($l.state -eq 'active' -and $l.unlocked -and $l.offline) $l.state

  # 7. offline just after the end date: short grace (a renewal may not have been seen yet)
  Start-Paid; Set-Now $end.AddDays(3)
  $l = Update-Licence
  Check 'offline 3 days after the end: grace, still unlocked' ($l.state -eq 'grace' -and $l.unlocked) $l.state
  Check 'grace message names the last day' ((Get-LicenceSummary $l) -like "*keeps working until 16 November 2027*") (Get-LicenceSummary $l)

  # 8. offline too long after the end
  Start-Paid; Set-Now $end.AddDays(8)
  $l = Update-Licence
  Check 'offline 8 days after the end: locked, asks to connect' ($l.state -eq 'check-needed' -and -not $l.unlocked) $l.state
  Check 'check-needed screen asks for the internet' ((Get-SubscribeText $l).title -eq 'Please connect to the internet')

  # 9. back online and renewed: unlocked again
  Set-Fake @{ network = 'online'; owned = $true; expires = $end.AddDays(365).ToString('o') }
  $l = Update-Licence
  Check 'renewed and online again: active' ($l.state -eq 'active' -and $l.unlocked)

  # 10. year ended and not renewed (online)
  Start-Paid; Set-Fake @{ network = 'online'; owned = $true; expires = $end.ToString('o') }; Set-Now $end.AddDays(1)
  $l = Update-Licence
  $t = Get-SubscribeText $l
  Check 'not renewed: expired, locked' ($l.state -eq 'expired' -and -not $l.unlocked) $l.state
  Check 'expired screen offers renewal at US$24.99' ($t.buy -eq 'Renew for US$24.99 a year' -and $t.title -eq 'Your FileWize year has ended') $t.buy

  # 11. first start with no internet
  Reset-All; Set-Fake @{ network = 'offline' }; Set-Now $day0
  $l = Update-Licence
  Check 'first start offline: locked, explains internet is needed once' ($l.state -eq 'offline-new' -and -not $l.unlocked -and (Get-SubscribeText $l).note -like '*needs the internet once*') $l.state
  $r = Invoke-LicenceBuy
  Check 'subscribe while offline: says it could not reach the Store' ($r.message -like 'FileWize could not reach the Microsoft Store*') $r.message

  # 12. clock set back while offline
  Start-Paid; Set-Now $day0.AddDays(-30)
  $l = Update-Licence
  Check 'clock set back: locked until it can check' ($l.state -eq 'check-needed' -and -not $l.unlocked) $l.state

  # 13. the Store helper (FileWize.exe) is missing: treated as no answer, never unlocked by mistake
  Reset-All; $script:TestProvider = 'store'; Set-Now $day0
  $l = Update-Licence
  Check 'real provider without FileWize.exe: locked' (-not $l.unlocked -and $l.error -eq 'unavailable' -and $l.state -eq 'store-problem') "$($l.state) $($l.error)"
  Check 'store-problem screen explains, no trial text' ((Get-SubscribeText $l).title -eq 'FileWize could not check your subscription' -and -not (Get-SubscribeText $l).trial)

  # 14. the Store's local price is shown when it sends one
  $script:TestProvider = 'fake'
  Reset-All; Set-Fake @{ network = 'online'; owned = $false; price = 'R459.99' }
  $l = Update-Licence
  Check "local price from the Store is used" ((Get-SubscribeText $l).buy -eq 'Subscribe for R459.99 a year') (Get-SubscribeText $l).buy

  # 15. a damaged cache file never unlocks
  Reset-All; Set-Fake @{ network = 'offline' }
  [IO.File]::WriteAllText($script:LicenceCachePath, '{ this is not json')
  $l = Update-Licence
  Check 'damaged licence.json: locked' (-not $l.unlocked) $l.state

  # ---------- audit fix 2 (9 Nov 2026): a hand-edited or out-of-range licence.json never unlocks ----------
  # 16. the saved answer is sealed: the file on disk does not show the dates in plain text
  Start-Paid
  $raw = [IO.File]::ReadAllText($script:LicenceCachePath)
  Check 'licence.json is sealed (no plain expiry date in it)' ($raw -notmatch '"expires"' -and $raw -match '"sealed"') $raw
  # 17. hand-edited plain file saying active until 2099, Store offline
  Reset-All; Set-Fake @{ network = 'offline'; error = 'offline' }; Set-Now $day0
  Write-JsonFile $script:LicenceCachePath ([pscustomobject]@{ active = $true; expires = '2099-12-31T00:00:00Z'; checked = $day0.ToString('o'); everOwned = $true; price = 'US$24.99' })
  $l = Update-Licence
  Check 'hand-edited licence.json (active until 2099): locked' (-not $l.unlocked) $l.state
  # 18. same, with the sealed text changed by one character
  Start-Paid
  $w = [IO.File]::ReadAllText($script:LicenceCachePath) | ConvertFrom-Json
  $b = [Convert]::FromBase64String($w.sealed); $b[$b.Length - 3] = $b[$b.Length - 3] -bxor 1; $w.sealed = [Convert]::ToBase64String($b)
  Write-JsonFile $script:LicenceCachePath $w; Set-Now $day0.AddDays(10)
  $l = Update-Licence
  Check 'sealed licence.json changed by one byte: locked' (-not $l.unlocked) $l.state
  # 19. a correctly sealed answer claiming 2099 (as if forged): capped at the last check + 366 days, then 7 days grace
  Reset-All; Set-Fake @{ network = 'offline'; error = 'offline' }
  Write-LicenceCache ([pscustomobject]@{ active = $true; expires = '2099-12-31T00:00:00Z'; checked = $day0.ToString('o'); everOwned = $true; price = 'US$24.99' })
  Set-Now $day0.AddDays(370); $l = Update-Licence
  Check 'sealed 2099 expiry: 370 days after the last check only grace (cap 366 + 7)' ($l.state -eq 'grace' -and ([datetime]$l.graceUntil) -eq $day0.AddDays(373)) "$($l.state) $($l.graceUntil)"
  Set-Now $day0.AddDays(374); $l = Update-Licence
  Check 'sealed 2099 expiry: 374 days after the last check: locked' ($l.state -eq 'check-needed' -and -not $l.unlocked) $l.state
  # 20. saved "checked" date in the future (edited): locked
  Reset-All; Set-Fake @{ network = 'offline'; error = 'offline' }; Set-Now $day0
  Write-LicenceCache ([pscustomobject]@{ active = $true; expires = '2099-12-31T00:00:00Z'; checked = '2099-01-01T00:00:00Z'; everOwned = $true })
  $l = Update-Licence
  Check 'saved check date in the future: locked' (-not $l.unlocked -and $l.state -eq 'check-needed') $l.state
  # 21. a good saved year is NOT used when the Store check could not run at all (only "offline" may use it)
  foreach ($e in 'unavailable', 'failed', 'timeout', 'helper failed', 'no answer', 'server') {
    Start-Paid; Set-Fake @{ network = 'offline'; error = $e; owned = $true; expires = $end.ToString('o') }; Set-Now $day0.AddDays(10)
    $l = Update-Licence
    Check "Store error '$e' with a good saved year: locked (store-problem)" (-not $l.unlocked -and $l.state -eq 'store-problem') $l.state
  }
  # 22. an old plain (v1) licence.json from before the fix is ignored
  Reset-All; Set-Fake @{ network = 'offline'; error = 'offline' }; Set-Now $day0
  Write-JsonFile $script:LicenceCachePath ([pscustomobject]@{ active = $true; expires = $end.ToString('o'); checked = $day0.ToString('o'); everOwned = $true })
  $l = Update-Licence
  Check 'old plain licence.json: ignored (offline-new, locked)' ($l.state -eq 'offline-new' -and -not $l.unlocked) $l.state

  # ---------- audit fix 1 (9 Nov 2026): the Store build has no test switch ----------
  $hookWords = 'FILEWIZE_LICENCE_', 'New-FakeLicenceProvider', 'Read-FakeStore', 'Get-FakeAnswer', 'fake-store', 'TestProvider', 'TestNow', 'TestSealKey'
  $found = @($hookWords | Where-Object { $builtText.IndexOf($_, [StringComparison]::OrdinalIgnoreCase) -ge 0 })
  Check 'built FileWize.ps1 has no fake provider, clock override or test hook names' ($found.Count -eq 0) ($found -join ', ')
  # 23. run the built licence code in a clean PowerShell (no test hooks) with the old switch set: it must ignore it
  $cleanDir = Join-Path $root 'clean'; [void][IO.Directory]::CreateDirectory($cleanDir)
  $i = $builtText.IndexOf($partText.Trim()); $section = $builtText.Substring($i, $partText.Trim().Length)
  [IO.File]::WriteAllText((Join-Path $cleanDir 'fake-store.json'), '{"network":"online","owned":true,"expires":"2099-01-01T00:00:00Z","nextBuy":"succeed"}')
  $probe = @'
$ErrorActionPreference = 'Stop'
$script:DataDir = $args[0]; $script:AppDir = $args[0]
function Write-ErrLog([string]$m) { }
function Write-JsonFile([string]$path, $obj) { [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject $obj -Depth 8)) }
. (Join-Path $args[0] 'section.ps1')
$p = Get-LicenceProvider
$b = Invoke-LicenceBuy
$n = Get-LicNow
'RESULT ' + (ConvertTo-Json -Compress @{ provider = $p.Name; unlocked = [bool]$b.result.unlocked; state = [string]$b.result.state; nowOk = ([math]::Abs(($n - [datetime]::UtcNow).TotalMinutes) -lt 5); fakeFns = [bool](Get-Command New-FakeLicenceProvider -ErrorAction SilentlyContinue) })
'@
  [IO.File]::WriteAllText((Join-Path $cleanDir 'section.ps1'), $section, (New-Object System.Text.UTF8Encoding($true)))
  [IO.File]::WriteAllText((Join-Path $cleanDir 'probe.ps1'), $probe, (New-Object System.Text.UTF8Encoding($true)))
  $env:FILEWIZE_LICENCE_PROVIDER = 'fake'; $env:FILEWIZE_LICENCE_NOW = '2026-11-09T08:00:00Z'
  $psExe = (Get-Process -Id $PID).Path
  $out = & $psExe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $cleanDir 'probe.ps1') $cleanDir 2>&1 | Out-String
  Remove-Item Env:FILEWIZE_LICENCE_PROVIDER, Env:FILEWIZE_LICENCE_NOW -ErrorAction SilentlyContinue
  $line = @($out -split "`r?`n" | Where-Object { $_ -like 'RESULT *' })[-1]
  $pr = if ($line) { $line.Substring(7) | ConvertFrom-Json } else { $null }
  Check 'Store build with FILEWIZE_LICENCE_PROVIDER=fake: still uses the Store provider' ($pr -and $pr.provider -eq 'store' -and -not $pr.fakeFns) $out
  Check 'Store build with the old switch: Subscribe does not unlock' ($pr -and -not $pr.unlocked) $out
  Check 'Store build with FILEWIZE_LICENCE_NOW set: uses the real clock' ($pr -and $pr.nowOk) $out
} finally {
  Remove-Item Env:FILEWIZE_LICENCE_PROVIDER, Env:FILEWIZE_LICENCE_NOW -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
"RESULT ok=$ok fail=$fail"
if ($fail) { exit 1 }
