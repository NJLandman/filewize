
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
