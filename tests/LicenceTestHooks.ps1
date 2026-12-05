# TEST ONLY. Never built into FileWize.ps1 and never copied into the Store package (build.py and stage_package.py check).
# Dot-source AFTER ui/parts/2b-licence.ps1 (or after FileWize.ps1 -NoGui). It replaces three things for tests:
#   Get-LicenceProvider : $script:TestProvider = 'fake' uses fake-store.json in the data folder; anything else = the real Store helper
#   Get-LicNow          : $script:TestNow (a UTC datetime) moves the clock
#   Protect/Unprotect-LicenceBytes : only off Windows (the box), where DPAPI does not exist: an HMAC stand-in with a per-run key,
#                                    so an edited licence.json is still rejected. On Windows the real DPAPI code is tested.
$script:TestProvider = 'fake'
$script:TestNow = $null
$script:FakeStorePath = Join-Path $script:DataDir 'fake-store.json'
function Get-LicNow { if ($script:TestNow) { return ([datetime]$script:TestNow).ToUniversalTime() }; [datetime]::UtcNow }
function Read-FakeStore {
  $d = [ordered]@{ network = 'online'; owned = $false; expires = $null; price = $script:PriceText; nextBuy = 'succeed'; error = 'offline' }
  if (Test-Path -LiteralPath $script:FakeStorePath) {
    try { $j = [IO.File]::ReadAllText($script:FakeStorePath) | ConvertFrom-Json; foreach ($p in $j.PSObject.Properties) { $d[$p.Name] = $p.Value } } catch {}
  }
  $d
}
function Get-FakeAnswer($s) {
  if ($s.network -ne 'online') { return [pscustomobject]@{ ok = $false; error = [string]$s.error } }
  $exp = ConvertTo-LicDate $s.expires
  [pscustomobject]@{ ok = $true; active = ([bool]$s.owned -and $exp -and $exp -gt (Get-LicNow)); expires = (ConvertTo-IsoUtc $exp); everOwned = [bool]$s.owned; price = [string]$s.price }
}
function New-FakeLicenceProvider {
  [pscustomobject]@{
    Name    = 'fake'
    Query   = { Get-FakeAnswer (Read-FakeStore) }
    Restore = { Get-FakeAnswer (Read-FakeStore) }
    Buy     = {
      param([IntPtr]$owner)
      $s = Read-FakeStore
      if ($s.network -ne 'online') { return [pscustomobject]@{ ok = $false; error = [string]$s.error } }
      if ($s.nextBuy -eq 'cancel') { return [pscustomobject]@{ ok = $false; error = 'cancelled' } }
      $s.owned = $true; $s.expires = ConvertTo-IsoUtc ((Get-LicNow).AddDays(365))
      Write-JsonFile $script:FakeStorePath ([pscustomobject]$s)
      Get-FakeAnswer $s
    }
  }
}
function Get-LicenceProvider { if ($script:TestProvider -eq 'fake') { return New-FakeLicenceProvider }; New-StoreLicenceProvider }
$script:TestOnWindows = ([Environment]::OSVersion.Platform -eq 'Win32NT')
if (-not $script:TestOnWindows) {
  $script:TestSealKey = New-Object byte[] 32; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($script:TestSealKey)
  function Protect-LicenceBytes([byte[]]$b) { $h = (New-Object Security.Cryptography.HMACSHA256 (, $script:TestSealKey)).ComputeHash($b); [byte[]]($h + $b) }
  function Unprotect-LicenceBytes([byte[]]$b) {
    $h = [byte[]]$b[0..31]; $p = [byte[]]$b[32..($b.Length - 1)]
    $want = (New-Object Security.Cryptography.HMACSHA256 (, $script:TestSealKey)).ComputeHash($p)
    if ([Convert]::ToBase64String($h) -ne [Convert]::ToBase64String($want)) { throw 'seal check failed' }
    $p
  }
}
