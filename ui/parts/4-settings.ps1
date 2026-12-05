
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
