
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
