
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
