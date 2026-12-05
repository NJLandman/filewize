
# =====================================================================
#  MAIN WINDOW  (search first; built for the DPI of its monitor, rebuilt if moved to other scaling)
# =====================================================================
$cTint = C '#E3F3F1'; $cPanel = C '#F7F9FB'; $cNoteBg = C '#EAF1F8'
function Format-Size([double]$b) {
  if ($b -lt 1024) { return "$([int]$b) bytes" }
  if ($b -lt 1MB) { return ('{0:0} KB' -f ($b / 1KB)) }
  if ($b -lt 1GB) { return ('{0:0.0} MB' -f ($b / 1MB)) }
  '{0:0.00} GB' -f ($b / 1GB)
}
function Format-When([double]$epoch) {
  $t = [DateTimeOffset]::FromUnixTimeMilliseconds([long]($epoch * 1000)).LocalDateTime
  if ($t.Date -eq (Get-Date).Date) { return 'Today ' + $t.ToString('HH:mm') }
  if ($t.Date -eq (Get-Date).Date.AddDays(-1)) { return 'Yesterday' }
  if ($t.Year -eq (Get-Date).Year) { return $t.ToString('d MMM') }
  $t.ToString('d MMM yyyy')
}
$script:KindLabel = @{ pdf = 'PDF'; word = 'Word'; sheet = 'Spreadsheet'; slides = 'Presentation'; text = 'Text or note'; email = 'Saved email'; image = 'Picture'; video = 'Video'; audio = 'Sound'; archive = 'Archive'; other = 'File' }

$form = New-Object System.Windows.Forms.Form
$script:Form = $form
$form.Text = 'FileWize'
$form.AutoScaleMode = 'None'
$form.StartPosition = 'Manual'
$form.FormBorderStyle = 'FixedSingle'; $form.MaximizeBox = $false
$form.BackColor = $cBg; $form.ForeColor = $cText
$form.Icon = $script:AppIcon
$form.KeyPreview = $true
Set-DoubleBuffer $form
$script:MainDpi = 0; $script:MainK = 1.0; $script:View = 'find'; $script:Rebuilding = $false
$form.Add_Paint({
  param($s, $e)
  $k = [double]$script:MainK; $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
  $W = $s.ClientSize.Width; $hh = SK 84 $k
  $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.Point(0, 0)), (New-Object System.Drawing.Point($W, $hh)), $cNavy, $cTeal)
  $g.FillRectangle($lg, 0, 0, $W, $hh); $lg.Dispose()
  $sealSz = SK 60 $k; $sealM = SK 22 $k
  if ($script:Logo) { $g.InterpolationMode = 'HighQualityBicubic'; $g.DrawImage($script:Logo, (SK 22 $k), (SK 12 $k), (SK 60 $k), (SK 60 $k)) }
  # NJ Landman sunrise seal (maker's mark): right end of header, same height as FileWize icon, HighQualityBicubic for 125% DPI
  if ($script:Seal) {
    $g.InterpolationMode = 'HighQualityBicubic'
    $g.DrawImage($script:Seal, ($W - $sealM - $sealSz), [int](($hh - $sealSz) / 2), $sealSz, $sealSz)
  }
  Draw-Text $g 'FileWize' (Get-UiFont 'title' $k) (SK 96 $k) (SK 6 $k) (SK 500 $k) (SK 44 $k) $cWhite
  # leave room on the right for the seal so the tagline never overlaps it
  Draw-Text $g 'Find any file by its name, the words inside it, or what it is about.' (Get-UiFont 'sub' $k) (SK 98 $k) (SK 50 $k) ($W - (SK 98 $k) - $sealM - $sealSz - (SK 16 $k)) (SK 24 $k) (C '#D7ECEE')
  Draw-Text $g 'Nothing is moved, renamed or deleted without asking you first. The index stays on this computer.' (Get-UiFont 'small' $k) (SK 22 $k) ($s.ClientSize.Height - (SK 27 $k)) ($W - (SK 44 $k)) (SK 22 $k) $cSub
})


# Keep the NJ Landman seal glued to the right end of the header if the client size changes
$form.Add_Resize({
  if (-not $script:picSeal -or $script:picSeal.IsDisposed) { return }
  $k = [double]$script:MainK; if ($k -le 0) { $k = 1.0 }
  $sealSz = SK 60 $k; $sealM = SK 22 $k; $hh = SK 84 $k
  $script:picSeal.SetBounds(($form.ClientSize.Width - $sealM - $sealSz), [int](($hh - $sealSz) / 2), $sealSz, $sealSz)
})
function Get-GearText {
  $n = (F 'icon').Name
  if ($n -like 'Segoe*Icons' -or $n -like 'Segoe MDL2*') { return [string][char]0xE713 }
  [string][char]0x2699
}
$script:FontSpec['smallb'] = @('Segoe UI Variable Text Semibold', 'Segoe UI Semibold', 13)
# a label painted with TextRenderer: clean "..." in the middle of long paths (PathEllipsis) or at the end
function New-PaintLabel([string]$text, [double]$x, [double]$y, [double]$w, [double]$h, $parent, [string]$font = 'small', [System.Drawing.Color]$color = $cText, [string]$flags = 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix', [System.Drawing.Color]$bg = $cCard) {
  $p = New-Object System.Windows.Forms.Panel
  $p.SetBounds((S $x), (S $y), (S $w), (S $h)); $p.BackColor = $bg
  $p.Tag = @{ text = $text; font = (F $font); color = $color; flags = $flags }
  $p.AccessibleName = $text
  Set-DoubleBuffer $p
  $p.Add_Paint({ param($s, $e) $t = $s.Tag; Draw-Text $e.Graphics $t.text $t.font 0 0 $s.Width $s.Height $t.color $t.flags })
  $parent.Controls.Add($p); $p
}
function Set-Cue($tb, [string]$text) { if ($script:HaveNative) { try { [void][FileWizeUi.Native]::SendMessage($tb.Handle, 0x1501, [IntPtr]1, $text) } catch {} } }
function New-Combo([double]$x, [double]$y, [double]$w, $parent, [string[]]$items) {
  $c = New-Object System.Windows.Forms.ComboBox
  $c.DropDownStyle = 'DropDownList'; $c.FlatStyle = 'Flat'; $c.Font = F 'base'; $c.ForeColor = $cText; $c.BackColor = $cCard
  $c.SetBounds((S $x), (S $y), (S $w), (S 30)); $c.IntegralHeight = $false; $c.MaxDropDownItems = 14
  foreach ($i in $items) { [void]$c.Items.Add($i) }
  if ($c.Items.Count) { $c.SelectedIndex = 0 }
  $parent.Controls.Add($c); $c
}

# draws text with [[highlighted]] parts in teal semibold, on one line, cut off at the right edge
function Draw-Snippet($g, [string]$text, $font, $bold, [int]$x, [int]$y, [int]$w, [int]$h) {
  $flags = [System.Windows.Forms.TextFormatFlags]'Left, VerticalCenter, SingleLine, NoPadding, NoPrefix'
  $parts = [regex]::Split((' ' + ($text -replace '\s+', ' ').Trim()), '(\[\[|\]\])')
  $hl = $false; $cx = $x; $right = $x + $w
  foreach ($p in $parts) {
    if ($p -eq '[[') { $hl = $true; continue }
    if ($p -eq ']]') { $hl = $false; continue }
    if (-not $p) { continue }
    $f = if ($hl) { $bold } else { $font }
    $sz = [System.Windows.Forms.TextRenderer]::MeasureText($g, $p, $f, (New-Object System.Drawing.Size(9999, $h)), $flags)
    if ($cx + $sz.Width -gt $right) {
      $rest = $right - $cx
      if ($rest -gt 20) { [System.Windows.Forms.TextRenderer]::DrawText($g, $p, $f, (New-Object System.Drawing.Rectangle($cx, $y, $rest, $h)), $(if ($hl) { $cTeal } else { $cText }), ([System.Windows.Forms.TextFormatFlags]($flags -bor [System.Windows.Forms.TextFormatFlags]::EndEllipsis))) }
      break
    }
    [System.Windows.Forms.TextRenderer]::DrawText($g, $p, $f, (New-Object System.Drawing.Rectangle($cx, $y, ($sz.Width + 2), $h)), $(if ($hl) { $cTeal } else { $cText }), $flags)
    $cx += $sz.Width
  }
}

function New-OwnerList([double]$x, [double]$y, [double]$w, [double]$h, [double]$itemH, $parent) {
  $lb = New-Object System.Windows.Forms.ListBox
  $lb.SetBounds((S $x), (S $y), (S $w), (S $h)); $lb.DrawMode = 'OwnerDrawFixed'; $lb.ItemHeight = [Math]::Min(255, (S $itemH))
  $lb.BorderStyle = 'FixedSingle'; $lb.IntegralHeight = $false; $lb.Font = F 'base'; $lb.BackColor = $cCard
  $lb.Tag = @{ k = $script:K }
  Set-DoubleBuffer $lb
  $parent.Controls.Add($lb); $lb
}

function Build-Main {
  $script:Rebuilding = $true
  $keepQ = if ($script:txtSearch) { $script:txtSearch.Text } else { '' }
  $form.SuspendLayout()
  try {
    $old = @($form.Controls); $form.Controls.Clear()
    foreach ($c in $old) {
      if ($script:picSeal -and [object]::ReferenceEquals($c, $script:picSeal)) { try { $c.Image = $null } catch {} }
      try { $c.Dispose() } catch {}
    }
    $script:picSeal = $null
    $script:K = $script:MainK
    $form.Font = F 'base'
    $form.ClientSize = New-Object System.Drawing.Size((S 1120), (S 744))

    # NJ Landman maker's mark at the right of the teal header (same height as FileWize icon). Painted here so the tooltip works; fill matches the teal end of the header gradient.
    if ($script:Seal) {
      $sealSz = S 60; $sealM = S 22; $hh = S 84
      $picSeal = New-Object System.Windows.Forms.Panel
      $picSeal.SetBounds(($form.ClientSize.Width - $sealM - $sealSz), [int](($hh - $sealSz) / 2), $sealSz, $sealSz)
      $picSeal.BackColor = $cTeal
      $picSeal.AccessibleName = 'NJ Landman'
      $script:tip.SetToolTip($picSeal, 'NJ Landman')
      Set-DoubleBuffer $picSeal
      $picSeal.Add_Paint({
        param($s, $e)
        if (-not $script:Seal) { return }
        $g = $e.Graphics; $g.InterpolationMode = 'HighQualityBicubic'; $g.SmoothingMode = 'AntiAlias'
        $g.Clear($cTeal)
        $g.DrawImage($script:Seal, 0, 0, $s.Width, $s.Height)
      })
      $form.Controls.Add($picSeal)
      $script:picSeal = $picSeal
    }

    # ---------- top bar: Find, Duplicates, Cleanup, reading status, Settings ----------
    $bar = New-Card 20 96 1080 64 $form
    $script:barMain = $bar
    $script:btnFind = New-Btn 'Find' 14 10 104 40 $cNavy $bar
    $script:btnDup = New-Btn 'Duplicates' 126 10 128 40 $cTabOff $bar -fore $cNavy
    $script:btnClean = New-Btn 'Cleanup' 262 10 120 40 $cTabOff $bar -fore $cNavy
    $script:pnlStatus = New-Object System.Windows.Forms.Panel
    $script:pnlStatus.SetBounds((S 400), (S 7), (S 612), (S 48)); $script:pnlStatus.BackColor = $cCard
    $script:pnlStatus.Tag = @{ k = $script:K; state = 'Starting search...'; stateColor = $cNavy; msg = ''; msgColor = $cSub; pct = -1 }
    Set-DoubleBuffer $script:pnlStatus
    $script:pnlStatus.Add_Paint({
      param($s, $e)
      $t = $s.Tag; $k = [double]$t.k; $g = $e.Graphics; $g.SmoothingMode = 'AntiAlias'
      $dot = SK 10 $k
      $br = New-Object System.Drawing.SolidBrush($t.stateColor); $g.FillEllipse($br, 1, (SK 7 $k), $dot, $dot); $br.Dispose()
      Draw-Text $g $t.state (Get-UiFont 'btn' $k) (SK 20 $k) 0 ($s.Width - (SK 20 $k)) (SK 24 $k) $t.stateColor
      $mx = SK 20 $k
      if ($t.pct -ge 0) {
        $bw = SK 150 $k; $bh = SK 8 $k; $by = (SK 27 $k) + [int]((SK 18 $k) - $bh) / 2
        $r = New-Object System.Drawing.RectangleF($mx, $by, $bw, $bh)
        $p1 = RoundPath $r ([float]($bh / 2)); $b1 = New-Object System.Drawing.SolidBrush($cTabOff); $g.FillPath($b1, $p1); $b1.Dispose(); $p1.Dispose()
        $fw = [float][Math]::Max($bh, $bw * [Math]::Min(1.0, $t.pct / 100.0))
        $p2 = RoundPath (New-Object System.Drawing.RectangleF($mx, $by, $fw, $bh)) ([float]($bh / 2))
        $lg = New-Object System.Drawing.Drawing2D.LinearGradientBrush((New-Object System.Drawing.PointF($mx, 0)), (New-Object System.Drawing.PointF(($mx + $bw), 0)), $cTeal, $cNavy)
        $g.FillPath($lg, $p2); $lg.Dispose(); $p2.Dispose()
        $mx += $bw + (SK 10 $k)
      }
      Draw-Text $g $t.msg (Get-UiFont 'small' $k) $mx (SK 26 $k) ($s.Width - $mx) (SK 20 $k) $t.msgColor
    })
    $bar.Controls.Add($script:pnlStatus)
    $btnGear = New-Btn '' 1024 10 42 40 $cTabOff $bar -fore $cNavy
    $btnGear.Font = F 'icon'; $btnGear.Text = Get-GearText
    $btnGear.AccessibleName = 'Settings'
    $script:tip.SetToolTip($script:btnFind, 'Search by name, by words inside documents, or by what a document is about')
    $script:tip.SetToolTip($script:btnDup, 'Exact copies and near copies (including drafts under different names). Nothing is deleted until you confirm.')
    $script:tip.SetToolTip($script:btnClean, 'Same filename in two folders, very large files, and empty folders. You can send a selected file or empty folder to the Recycle Bin after you confirm.')
    $script:tip.SetToolTip($btnGear, 'Settings: folders to search, and reading')

    $card = New-Card 20 172 1080 540 $form
    $script:cardMain = $card

    # ================= FIND =================
    $pF = New-Object System.Windows.Forms.Panel; $pF.SetBounds((S 20), (S 16), (S 1040), (S 506)); $pF.BackColor = $cCard; $card.Controls.Add($pF)
    $script:pageFind = $pF
    $script:txtSearch = New-Object System.Windows.Forms.TextBox
    $script:txtSearch.Font = F 'find'; $script:txtSearch.BorderStyle = 'FixedSingle'
    $script:txtSearch.SetBounds(0, (S 1), (S 700), (S 34))
    $pF.Controls.Add($script:txtSearch)
    $script:txtSearch.Add_HandleCreated({ Set-Cue $this 'Type a name, words from inside a file, or what it is about' })
    $script:cboWhere = New-Combo 712 3 328 $pF @()
    $script:cboType = New-Combo 0 46 214 $pF @('Any type', 'Documents (all kinds)', 'PDF', 'Word', 'Spreadsheets', 'Presentations', 'Text and notes', 'Saved emails', 'Pictures', 'Other files')
    $script:cboDate = New-Combo 224 46 178 $pF @('Any time', 'Past week', 'Past month', 'Past year', 'Older than a year')
    $script:cboSize = New-Combo 412 46 164 $pF @('Any size', 'Under 1 MB', '1 to 10 MB', 'Over 10 MB')
    $script:lblCount = New-Lbl '' 590 48 450 26 $pF 'small' $cSub
    $script:lblCount.TextAlign = 'MiddleRight'

    # the first-read note (only while the first read is running)
    $script:pnlFirst = New-Object System.Windows.Forms.Panel
    $script:pnlFirst.SetBounds(0, (S 86), (S 1040), (S 64)); $script:pnlFirst.BackColor = $cNoteBg; $script:pnlFirst.Visible = $false
    $script:pnlFirst.Tag = @{ k = $script:K }
    $script:pnlFirst.Add_Paint({
      param($s, $e); $k = [double]$s.Tag.k; $g = $e.Graphics
      $br = New-Object System.Drawing.SolidBrush($cTeal); $g.FillRectangle($br, 0, 0, (SK 5 $k), $s.Height); $br.Dispose()
      Draw-Text $g 'The first read takes a while, and only happens once.' (Get-UiFont 'btn' $k) (SK 16 $k) (SK 6 $k) ($s.Width - (SK 60 $k)) (SK 22 $k) $cNavy
      Draw-Text $g 'FileWize is reading your documents so it can search inside them. It runs gently in the background, so this can take an hour or more on a big Documents folder. Names can be searched straight away.' (Get-UiFont 'small' $k) (SK 16 $k) (SK 28 $k) ($s.Width - (SK 60 $k)) (SK 36 $k) $cSub 'Left, Top, WordBreak, EndEllipsis, NoPadding'
    })
    $x1 = New-Object System.Windows.Forms.Label; $x1.Text = 'x'; $x1.Font = F 'btn'; $x1.ForeColor = $cSub; $x1.BackColor = $cNoteBg; $x1.TextAlign = 'MiddleCenter'
    $x1.SetBounds((S 1006), (S 4), (S 28), (S 26)); $x1.Cursor = [System.Windows.Forms.Cursors]::Hand
    $x1.Add_Click({ $script:FirstNoteClosed = $true; Update-FindLayout })
    $script:pnlFirst.Controls.Add($x1)
    $pF.Controls.Add($script:pnlFirst)

    $script:lbRes = New-OwnerList 0 86 604 420 66 $pF
    $script:lbRes.Add_DrawItem({
      param($s, $e)
      if ($e.Index -lt 0) { return }
      $k = [double]$s.Tag.k; $g = $e.Graphics; $r = $e.Bounds; $it = $s.Items[$e.Index]
      $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
      $bg = if ($sel) { $cTint } else { $cCard }
      $br = New-Object System.Drawing.SolidBrush($bg); $g.FillRectangle($br, $r); $br.Dispose()
      if ($sel) { $b2 = New-Object System.Drawing.SolidBrush($cTeal); $g.FillRectangle($b2, $r.X, $r.Y, (SK 4 $k), $r.Height); $b2.Dispose() }
      $pen = New-Object System.Drawing.Pen($cTabOff); $g.DrawLine($pen, $r.X, $r.Bottom - 1, $r.Right, $r.Bottom - 1); $pen.Dispose()
      $x = $r.X + (SK 14 $k); $w = $r.Width - (SK 24 $k)
      # right side: how it was found, and when it changed
      $how = @($it.match | ForEach-Object { switch ($_) { 'name' { 'Name' } 'text' { 'Words' } 'meaning' { 'Meaning' } default { 'Filter' } } }) -join ' + '
      $rw = SK 170 $k
      Draw-Text $g $how (Get-UiFont 'cap' $k) ($r.Right - $rw - (SK 10 $k)) ($r.Y + (SK 5 $k)) $rw (SK 20 $k) $(if (@($it.match) -contains 'meaning' -and @($it.match).Count -eq 1) { $cOrange } else { $cTeal }) 'Right, VerticalCenter, SingleLine, NoPadding'
      Draw-Text $g ((Format-When $it.mtime) + '   ' + (Format-Size $it.size)) (Get-UiFont 'small' $k) ($r.Right - $rw - (SK 10 $k)) ($r.Y + (SK 24 $k)) $rw (SK 20 $k) $cSub 'Right, VerticalCenter, SingleLine, NoPadding'
      Draw-Text $g $it.name (Get-UiFont 'btn' $k) $x ($r.Y + (SK 4 $k)) ($w - $rw - (SK 6 $k)) (SK 22 $k) $cNavy 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
      Draw-Text $g $it.dir (Get-UiFont 'small' $k) $x ($r.Y + (SK 24 $k)) ($w - $rw - (SK 6 $k)) (SK 20 $k) $cSub 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix'
      $sn = if ($it.snippet) { [string]$it.snippet } elseif ($it.summary) { [string]$it.summary } else { '' }
      if ($sn) { Draw-Snippet $g $sn (Get-UiFont 'small' $k) (Get-UiFont 'smallb' $k) $x ($r.Y + (SK 43 $k)) $w (SK 20 $k) }
    })
    $script:lblEmpty = New-Lbl '' 1 87 602 418 $pF 'base' $cSub
    $script:lblEmpty.TextAlign = 'MiddleCenter'; $script:lblEmpty.BringToFront()

    # preview on the right
    $pv = New-Object System.Windows.Forms.Panel; $pv.SetBounds((S 618), (S 86), (S 422), (S 420)); $pv.BackColor = $cPanel; $pv.BorderStyle = 'FixedSingle'
    $pF.Controls.Add($pv); $script:pnlPrev = $pv
    $script:lblPName = New-Lbl 'Nothing selected' 14 10 392 28 $pv 'head' $cNavy; $script:lblPName.BackColor = $cPanel; $script:lblPName.AutoEllipsis = $true
    $script:txtPPath = New-Object System.Windows.Forms.TextBox
    $script:txtPPath.Multiline = $true; $script:txtPPath.ReadOnly = $true; $script:txtPPath.BorderStyle = 'None'; $script:txtPPath.BackColor = $cPanel
    $script:txtPPath.Font = F 'small'; $script:txtPPath.ForeColor = $cText; $script:txtPPath.SetBounds((S 14), (S 40), (S 392), (S 38)); $script:txtPPath.TabStop = $false
    $pv.Controls.Add($script:txtPPath)
    $script:lblPInfo = New-Lbl '' 14 80 392 20 $pv 'small' $cSub; $script:lblPInfo.BackColor = $cPanel
    $script:btnPOpen = New-Btn 'Open' 14 104 96 34 $cTeal $pv $cPanel
    $script:btnPShow = New-Btn 'Show in folder' 118 104 148 34 $cNavy $pv $cPanel
    $script:rtbPrev = New-Object System.Windows.Forms.RichTextBox
    $script:rtbPrev.ReadOnly = $true; $script:rtbPrev.BorderStyle = 'None'; $script:rtbPrev.BackColor = $cCard; $script:rtbPrev.Font = F 'small'
    $script:rtbPrev.SetBounds((S 14), (S 148), (S 392), (S 158)); $script:rtbPrev.DetectUrls = $false; $script:rtbPrev.ScrollBars = 'Vertical'
    $pv.Controls.Add($script:rtbPrev)
    $script:picPrev = New-Object System.Windows.Forms.PictureBox
    $script:picPrev.SetBounds((S 14), (S 148), (S 392), (S 158)); $script:picPrev.SizeMode = 'Zoom'; $script:picPrev.BackColor = $cCard; $script:picPrev.Visible = $false
    $pv.Controls.Add($script:picPrev)
    $script:lblRel = New-Lbl 'RELATED DOCUMENTS' 14 314 392 18 $pv 'cap' $cSub; $script:lblRel.BackColor = $cPanel
    $script:lbRel = New-OwnerList 14 334 392 72 36 $pv
    $script:lbRel.BorderStyle = 'None'; $script:lbRel.BackColor = $cPanel
    $script:lbRel.Add_DrawItem({
      param($s, $e)
      if ($e.Index -lt 0) { return }
      $k = [double]$s.Tag.k; $g = $e.Graphics; $r = $e.Bounds; $it = $s.Items[$e.Index]
      $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
      $br = New-Object System.Drawing.SolidBrush($(if ($sel) { $cTint } else { $cPanel })); $g.FillRectangle($br, $r); $br.Dispose()
      if ($it -is [string]) { Draw-Text $g $it (Get-UiFont 'small' $k) ($r.X + (SK 2 $k)) $r.Y ($r.Width - (SK 4 $k)) $r.Height $cSub; return }
      Draw-Text $g $it.name (Get-UiFont 'small' $k) ($r.X + (SK 2 $k)) ($r.Y + (SK 1 $k)) ($r.Width - (SK 60 $k)) (SK 18 $k) $cNavy 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
      Draw-Text $g ('{0:0}% alike' -f ($it.similarity * 100)) (Get-UiFont 'small' $k) ($r.Right - (SK 80 $k)) ($r.Y + (SK 1 $k)) (SK 78 $k) (SK 18 $k) $cTeal 'Right, VerticalCenter, SingleLine, NoPadding'
      Draw-Text $g $it.dir (Get-UiFont 'small' $k) ($r.X + (SK 2 $k)) ($r.Y + (SK 17 $k)) ($r.Width - (SK 4 $k)) (SK 18 $k) $cSub 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix'
    })

    # ================= DUPLICATES =================
    $pD = New-Object System.Windows.Forms.Panel; $pD.SetBounds((S 20), (S 16), (S 1040), (S 506)); $pD.BackColor = $cCard; $pD.Visible = $false; $card.Controls.Add($pD)
    $script:pageDup = $pD
    $script:lblDupHead = New-Lbl 'Looking for duplicates...' 0 0 860 30 $pD 'head' $cNavy
    $script:btnDupAgain = New-Btn 'Check again' 900 0 140 34 $cTabOff $pD -fore $cNavy
    $null = New-Lbl 'Exact copies are identical byte for byte. Near copies share most of their text (for example a draft and a final under different names). Nothing is deleted until you confirm, and deleted files go to the Recycle Bin.' 0 34 1040 22 $pD 'small' $cSub
    $script:lbGroups = New-OwnerList 0 64 380 442 60 $pD
    $script:lbGroups.Add_DrawItem({
      param($s, $e)
      if ($e.Index -lt 0) { return }
      $k = [double]$s.Tag.k; $g = $e.Graphics; $r = $e.Bounds; $it = $s.Items[$e.Index]
      $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
      $br = New-Object System.Drawing.SolidBrush($(if ($sel) { $cTint } else { $cCard })); $g.FillRectangle($br, $r); $br.Dispose()
      $acc = if ($it.kind -eq 'exact') { $cTeal } else { $cOrange }
      $b2 = New-Object System.Drawing.SolidBrush($acc); $g.FillRectangle($b2, $r.X, $r.Y + (SK 8 $k), (SK 4 $k), $r.Height - (SK 16 $k)); $b2.Dispose()
      $pen = New-Object System.Drawing.Pen($cTabOff); $g.DrawLine($pen, $r.X, $r.Bottom - 1, $r.Right, $r.Bottom - 1); $pen.Dispose()
      $x = $r.X + (SK 16 $k); $w = $r.Width - (SK 24 $k)
      Draw-Text $g $it.title (Get-UiFont 'btn' $k) $x ($r.Y + (SK 6 $k)) $w (SK 22 $k) $cNavy 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
      Draw-Text $g $it.sub (Get-UiFont 'small' $k) $x ($r.Y + (SK 30 $k)) $w (SK 20 $k) $cSub 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
    })
    $script:pnlDetail = New-Object System.Windows.Forms.Panel
    $script:pnlDetail.SetBounds((S 396), (S 64), (S 644), (S 442)); $script:pnlDetail.BackColor = $cCard; $script:pnlDetail.AutoScroll = $true; $script:pnlDetail.BorderStyle = 'FixedSingle'
    $pD.Controls.Add($script:pnlDetail)

    # ================= CLEANUP =================
    $pC = New-Object System.Windows.Forms.Panel; $pC.SetBounds((S 20), (S 16), (S 1040), (S 506)); $pC.BackColor = $cCard; $pC.Visible = $false; $card.Controls.Add($pC)
    $script:pageClean = $pC
    $script:lblCleanHead = New-Lbl 'Cleanup lists' 0 0 560 30 $pC 'head' $cNavy
    $script:btnCleanDel = New-Btn 'Delete' 740 0 140 34 $cCoral $pC
    $script:btnCleanDel.Enabled = $false
    $script:btnCleanDel.AccessibleName = 'Delete'
    $script:tip.SetToolTip($script:btnCleanDel, 'Send the selected file or empty folder to the Recycle Bin. You confirm first. Folders that are no longer empty are left alone.')
    $script:btnCleanAgain = New-Btn 'Refresh' 900 0 140 34 $cTabOff $pC -fore $cNavy
    $null = New-Lbl 'These lists help you decide. FileWize does not move or tidy files for you. Highlight a file or empty folder and choose Delete to send it to the Recycle Bin (you confirm first).' 0 34 1040 36 $pC 'small' $cSub
    $script:btnCleanSame = New-Btn 'Same name' 0 78 150 34 $cNavy $pC
    $script:btnCleanLarge = New-Btn 'Large files' 160 78 150 34 $cTabOff $pC -fore $cNavy
    $script:btnCleanEmpty = New-Btn 'Empty folders' 320 78 160 34 $cTabOff $pC -fore $cNavy
    $script:lblCleanHint = New-Lbl '' 500 82 540 28 $pC 'small' $cSub
    $script:lbClean = New-OwnerList 0 124 380 382 56 $pC
    $script:lbClean.Add_DrawItem({
      param($s, $e)
      if ($e.Index -lt 0) { return }
      $k = [double]$s.Tag.k; $g = $e.Graphics; $r = $e.Bounds; $it = $s.Items[$e.Index]
      $sel = (($e.State -band [System.Windows.Forms.DrawItemState]::Selected) -ne 0)
      $br = New-Object System.Drawing.SolidBrush($(if ($sel) { $cTint } else { $cCard })); $g.FillRectangle($br, $r); $br.Dispose()
      $b2 = New-Object System.Drawing.SolidBrush($cTeal); $g.FillRectangle($b2, $r.X, $r.Y + (SK 8 $k), (SK 4 $k), $r.Height - (SK 16 $k)); $b2.Dispose()
      $pen = New-Object System.Drawing.Pen($cTabOff); $g.DrawLine($pen, $r.X, $r.Bottom - 1, $r.Right, $r.Bottom - 1); $pen.Dispose()
      $x = $r.X + (SK 16 $k); $w = $r.Width - (SK 24 $k)
      Draw-Text $g $it.title (Get-UiFont 'btn' $k) $x ($r.Y + (SK 6 $k)) $w (SK 22 $k) $cNavy 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
      Draw-Text $g $it.sub (Get-UiFont 'small' $k) $x ($r.Y + (SK 28 $k)) $w (SK 20 $k) $cSub 'Left, VerticalCenter, SingleLine, EndEllipsis, NoPadding, NoPrefix'
    })
    $script:pnlCleanDetail = New-Object System.Windows.Forms.Panel
    $script:pnlCleanDetail.SetBounds((S 396), (S 124), (S 644), (S 382)); $script:pnlCleanDetail.BackColor = $cCard; $script:pnlCleanDetail.AutoScroll = $true; $script:pnlCleanDetail.BorderStyle = 'FixedSingle'
    $pC.Controls.Add($script:pnlCleanDetail)

    # ---------- wiring ----------
    $script:btnFind.Add_Click({ Select-View 'find' })
    $script:btnDup.Add_Click({ Select-View 'dup' })
    $script:btnClean.Add_Click({ Select-View 'clean' })
    $btnGear.Add_Click({ Show-Settings })
    $script:btnCleanSame.Add_Click({ Set-CleanMode 'same' })
    $script:btnCleanLarge.Add_Click({ Set-CleanMode 'large' })
    $script:btnCleanEmpty.Add_Click({ Set-CleanMode 'empty' })
    $script:btnCleanAgain.Add_Click({ Refresh-Cleanup -Force })
    $script:btnCleanDel.Add_Click({ Confirm-CleanupDelete (Get-SelectedCleanupPath) })
    $script:lbClean.Add_SelectedIndexChanged({
      if ($this.SelectedIndex -ge 0) {
        $it = $this.SelectedItem
        if ($it.kind -eq 'large' -or $it.kind -eq 'empty') { $script:CurCleanPath = [string]$it.g.path } else { $script:CurCleanPath = $null }
        Show-CleanDetail $it
        Update-CleanDeleteEnabled
      } else {
        $script:CurCleanPath = $null
        Update-CleanDeleteEnabled
      }
    })
    $script:lbClean.Add_KeyDown({
      param($s, $e)
      if ($e.KeyCode -eq 'Delete') {
        $e.SuppressKeyPress = $true
        Confirm-CleanupDelete (Get-SelectedCleanupPath)
      }
    })

    $script:txtSearch.Add_TextChanged({ $script:tFind.Stop(); $script:tFind.Start() })
    $script:txtSearch.Add_KeyDown({
      param($s, $e)
      if ($e.KeyCode -eq 'Enter') { $e.SuppressKeyPress = $true; $script:tFind.Stop(); Run-Search; if ($script:lbRes.Items.Count) { $script:lbRes.SelectedIndex = 0 } }
      elseif ($e.KeyCode -eq 'Down' -and $script:lbRes.Items.Count) { $e.SuppressKeyPress = $true; $script:lbRes.Focus(); if ($script:lbRes.SelectedIndex -lt 0) { $script:lbRes.SelectedIndex = 0 } }
    })
    foreach ($cb in @($script:cboType, $script:cboDate, $script:cboSize)) { $cb.Add_SelectedIndexChanged({ if (-not $script:Loading) { Run-Search } }) }
    $script:cboWhere.Add_SelectedIndexChanged({ if (-not $script:Loading) { On-WhereChanged } })
    $script:lbRes.Add_SelectedIndexChanged({ if ($this.SelectedIndex -ge 0) { Show-Preview ([string]$this.SelectedItem.path) } })
    $script:lbRes.Add_DoubleClick({ if ($this.SelectedIndex -ge 0) { Open-File ([string]$this.SelectedItem.path) } })
    $script:lbRes.Add_KeyDown({ param($s, $e) if ($e.KeyCode -eq 'Enter' -and $s.SelectedIndex -ge 0) { Open-File ([string]$s.SelectedItem.path) } })
    $script:lbRes.Add_MouseMove({ param($s, $e) $i = $s.IndexFromPoint($e.Location); if ($i -ge 0 -and $i -ne $script:TipIndex) { $script:TipIndex = $i; $script:tip.SetToolTip($s, [string]$s.Items[$i].path) } })
    $script:lbRes.ContextMenuStrip = $script:ResMenu
    $script:btnPOpen.Add_Click({ if ($script:PrevPath) { Open-File $script:PrevPath } })
    $script:btnPShow.Add_Click({ if ($script:PrevPath) { Show-InFolder $script:PrevPath } })
    $script:lbRel.Add_DoubleClick({ if ($this.SelectedIndex -ge 0 -and $this.SelectedItem -isnot [string]) { Show-Preview ([string]$this.SelectedItem.path) } })
    $script:lbRel.Add_MouseMove({ param($s, $e) $i = $s.IndexFromPoint($e.Location); if ($i -ge 0 -and $s.Items[$i] -isnot [string]) { $script:tip.SetToolTip($s, ([string]$s.Items[$i].path) + '  (double-click to preview)') } })
    $script:btnDupAgain.Add_Click({ Refresh-Dupes -Force })
    $script:lbGroups.Add_SelectedIndexChanged({ if ($this.SelectedIndex -ge 0) { Show-DupDetail $this.SelectedItem } })

    Fill-Where
    Update-FindLayout
    if ($keepQ) { $script:Loading = $true; $script:txtSearch.Text = $keepQ; $script:Loading = $false; Run-Search } else { Run-Search }
    Select-View $script:View
    if ($script:LastDupes) { Fill-Dupes $script:LastDupes }
    if ($script:LastCleanup -and $script:CleanMode) {
      Set-BtnColor $script:btnCleanSame $(if ($script:CleanMode -eq 'same') { $cNavy } else { $cTabOff }) $(if ($script:CleanMode -eq 'same') { $cWhite } else { $cNavy })
      Set-BtnColor $script:btnCleanLarge $(if ($script:CleanMode -eq 'large') { $cNavy } else { $cTabOff }) $(if ($script:CleanMode -eq 'large') { $cWhite } else { $cNavy })
      Set-BtnColor $script:btnCleanEmpty $(if ($script:CleanMode -eq 'empty') { $cNavy } else { $cTabOff }) $(if ($script:CleanMode -eq 'empty') { $cWhite } else { $cNavy })
      $d = $script:LastCleanup.data
      if ($script:LastCleanup.mode -eq 'same') { Fill-CleanupSame $d }
      elseif ($script:LastCleanup.mode -eq 'large') { Fill-CleanupLarge $d }
      else { Fill-CleanupEmpty $d }
    }
    Refresh-Status $script:LastStatus
    $script:pnlSub = $null
    if ($script:Licence -and -not $script:Licence.unlocked) { $bar.Visible = $false; $card.Visible = $false; Show-SubscribePanel $script:Licence }
  } finally {
    $form.ResumeLayout()
    $script:Rebuilding = $false
  }
  $form.Invalidate()
}
$script:tFind = New-Object System.Windows.Forms.Timer; $script:tFind.Interval = 280
$script:tFind.Add_Tick({ $this.Stop(); Run-Search })

function Check-Dpi {
  if ($script:Rebuilding -or -not $script:Form.IsHandleCreated) { return }
  $d = Get-WindowDpi $script:Form
  if ($d -ne $script:MainDpi) { $script:MainDpi = $d; $script:MainK = $d / 96.0; Build-Main }
}
try { $form.add_DpiChanged({ param($s, $e) $e.Cancel = $true }) } catch {}
$form.Add_LocationChanged({ Check-Dpi })
$form.Add_Shown({ Check-Dpi; $script:txtSearch.Focus() })

function Select-View([string]$v) {
  $script:View = $v
  $script:pageFind.Visible = ($v -eq 'find'); $script:pageDup.Visible = ($v -eq 'dup'); $script:pageClean.Visible = ($v -eq 'clean')
  Set-BtnColor $script:btnFind $(if ($v -eq 'find') { $cNavy } else { $cTabOff }) $(if ($v -eq 'find') { $cWhite } else { $cNavy })
  Set-BtnColor $script:btnDup $(if ($v -eq 'dup') { $cNavy } else { $cTabOff }) $(if ($v -eq 'dup') { $cWhite } else { $cNavy })
  Set-BtnColor $script:btnClean $(if ($v -eq 'clean') { $cNavy } else { $cTabOff }) $(if ($v -eq 'clean') { $cWhite } else { $cNavy })
  if ($v -eq 'find') { if (-not $script:Rebuilding) { $script:txtSearch.Focus() } }
  elseif ($v -eq 'dup') { if (-not $script:Rebuilding) { Refresh-Dupes } }
  elseif ($v -eq 'clean') { if (-not $script:Rebuilding) { Refresh-Cleanup } }
}

# ---------- the status line (reading progress) ----------
$script:StatusMsg = ''; $script:StatusMsgColor = $cSub; $script:StatusMsgLive = $false
$script:tStatusMsg = New-Object System.Windows.Forms.Timer; $script:tStatusMsg.Interval = 15000
$script:tStatusMsg.Add_Tick({ $this.Stop(); $script:StatusMsgLive = $false; Refresh-Status $script:LastStatus })
function Set-Status([string]$text, [System.Drawing.Color]$color) {
  $script:StatusMsg = $text; $script:StatusMsgColor = $color; $script:StatusMsgLive = $true
  $script:tStatusMsg.Stop(); $script:tStatusMsg.Start()
  Refresh-Status $script:LastStatus
}
function Refresh-Activity { }   # (v1 Activity list is gone; filing/Tidy removed 6 Nov 2026)
function Refresh-Status($s) {
  if (-not $script:pnlStatus) { return }
  $t = $script:pnlStatus.Tag; $t.pct = -1
  if ($script:EngineMissing) {
    $t.state = 'Search engine not found'; $t.stateColor = $cCoral; $msg = 'The engine folder should sit next to FileWize.ps1.'; $mc = $cCoral
  } elseif (-not $s) {
    $t.state = 'Starting search...'; $t.stateColor = $cNavy; $msg = 'One moment.'; $mc = $cSub
  } else {
    $readable = [Math]::Max(1, [int]$s.readable)
    $textDone = [int]$s.readable - [int]$s.text_wait; $vec = [int]$s.vec_done
    $pct = [Math]::Round(100.0 * (0.15 * $textDone + 0.85 * ($vec + [Math]::Max(0, $textDone - $vec - [int]$s.vec_wait))) / $readable)
    if ($s.phase -eq 'paused') {
      $t.state = 'Reading paused'; $t.stateColor = $cOrange; $msg = [string]$s.paused_reason; $mc = $cSub
      if (-not $s.first_read_done) { $t.pct = $pct }
    } elseif ($s.phase -eq 'listing' -and -not $s.first_read_done) {
      $t.state = 'Listing your files...'; $t.stateColor = $cNavy; $msg = ('{0:N0} found so far' -f [int]$s.total); $mc = $cSub
    } elseif (-not $s.first_read_done) {
      $t.state = ('First read: {0}%' -f [int]$pct); $t.stateColor = $cNavy; $t.pct = $pct
      $msg = if ([int]$s.text_wait -gt 0) { ('Reading words: {0:N0} of {1:N0} documents' -f $textDone, [int]$s.readable) } else { ('Meaning: {0:N0} of {1:N0} documents' -f $vec, [int]$s.readable) }
      $mc = $cSub
    } else {
      $t.state = ('Ready: {0:N0} files, {1:N0} documents read' -f [int]$s.total, $vec); $t.stateColor = $cTeal
      $msg = if ([int]$s.text_wait -gt 0 -or [int]$s.vec_wait -gt 0) { ('Adding {0:N0} new or changed files...' -f ([int]$s.text_wait + [int]$s.vec_wait)) } else { 'New and changed files are added within a few minutes.' }
      $mc = $cSub
    }
    if ($s.meaning_error) { $msg = 'Search by meaning is off (model missing). Names and words still work.'; $mc = $cCoral }
  }
  if ($script:StatusMsgLive) { $msg = $script:StatusMsg; $mc = $script:StatusMsgColor; $t.pct = -1 }
  $t.msg = $msg; $t.msgColor = $mc
  $script:tip.SetToolTip($script:pnlStatus, ($t.state + '. ' + $msg))
  $script:pnlStatus.AccessibleName = $t.state; $script:pnlStatus.AccessibleDescription = $msg
  $script:pnlStatus.Invalidate()
  $first = ($s -and -not $s.first_read_done -and -not $script:FirstNoteClosed)
  if ($script:pnlFirst -and $script:pnlFirst.Visible -ne $first) { Update-FindLayout }
}
function Update-FindLayout {
  if (-not $script:pnlFirst) { return }
  $s = $script:LastStatus
  $show = [bool]($s -and -not $s.first_read_done -and -not $script:FirstNoteClosed)
  $script:pnlFirst.Visible = $show
  $top = if ($show) { S 158 } else { S 86 }
  $h = (S 506) - $top
  $script:lbRes.SetBounds(0, $top, (S 604), $h); $script:pnlPrev.SetBounds((S 618), $top, (S 422), $h)
  $script:lblEmpty.SetBounds(1, ($top + 1), ((S 604) - 2), ($h - 2))
  $ph = $h - (S 420)
  $script:rtbPrev.Height = (S 158) + $ph; $script:picPrev.Height = (S 158) + $ph
  $script:lblRel.Top = (S 314) + $ph; $script:lbRel.Top = (S 334) + $ph
}

# ---------- engine heartbeat: connect, follow progress, restart if it went away ----------
$script:LastStatus = $null; $script:EngineFails = 0
$tEngine = New-Object System.Windows.Forms.Timer; $tEngine.Interval = 1500
$tEngine.Add_Tick({
  if ($script:EngineMissing) { return }
  if (-not $script:Licence -or -not $script:Licence.unlocked) { return }   # locked: no reading, no reconnecting
  if (-not $script:Eng) {
    if (Connect-Engine) { [void](Invoke-Engine '/adopt' @{ pid = $PID } 1500); $script:EngineFails = 0; Run-Search }
    elseif ($script:EngineStarted -and ((Get-Date) - $script:EngineStarted).TotalSeconds -gt 25) { $script:EngineStarted = $null; [void](Start-Engine) }
    Refresh-Status $null; return
  }
  $s = Invoke-Engine '/status' $null 2500
  if ($s) {
    $was = $script:LastStatus; $script:LastStatus = $s; $script:EngineFails = 0
    Refresh-Status $s
    # results get better while reading: refresh the list now and then (not while the user is looking at a preview)
    if ($was -and $script:View -eq 'find' -and $script:txtSearch.Text.Trim() -and $script:lbRes.SelectedIndex -lt 0 -and ([int]$s.vec_done -ne [int]$was.vec_done -or [int]$s.text_wait -ne [int]$was.text_wait)) {
      if (((Get-Date) - $script:LastSearchAt).TotalSeconds -gt 6) { Run-Search }
    }
    if ($script:View -eq 'dup' -and $script:DupWorking) { Poll-Dupes }
  } else {
    $script:EngineFails++
    if ($script:EngineFails -ge 3) { $script:Eng = $null; $script:LastStatus = $null; [void](Start-Engine); Refresh-Status $null }
  }
})

# ---------- Find ----------
function Fill-Where {
  $script:Loading = $true
  try {
    $keep = if ($script:cboWhere.SelectedItem) { [string]$script:WhereSel } else { '' }
    $script:cboWhere.Items.Clear(); $script:WherePaths = @('')
    [void]$script:cboWhere.Items.Add('All my folders')
    foreach ($f in Get-OnSearchFolders) { [void]$script:cboWhere.Items.Add(('In ' + $f.label)); $script:WherePaths += [string]$f.path }
    [void]$script:cboWhere.Items.Add('Add a folder...'); $script:WherePaths += '*add*'
    $i = [array]::IndexOf($script:WherePaths, $keep); if ($i -lt 0) { $i = 0 }
    $script:cboWhere.SelectedIndex = $i; $script:WhereSel = $script:WherePaths[$i]
  } finally { $script:Loading = $false }
}
function On-WhereChanged {
  $p = $script:WherePaths[$script:cboWhere.SelectedIndex]
  if ($p -eq '*add*') {
    $new = Add-SearchFolder
    Fill-Where
    if ($new) { $i = [array]::IndexOf($script:WherePaths, $new); if ($i -ge 0) { $script:Loading = $true; $script:cboWhere.SelectedIndex = $i; $script:Loading = $false; $script:WhereSel = $new } }
    else { $i = [Math]::Max(0, [array]::IndexOf($script:WherePaths, [string]$script:WhereSel)); $script:Loading = $true; $script:cboWhere.SelectedIndex = $i; $script:Loading = $false }
  } else { $script:WhereSel = $p }
  Run-Search
}
# a new folder to search (from the dropdown or Settings). Returns its path, or $null.
function Add-SearchFolder($owner = $script:Form) {
  $fb = New-Object System.Windows.Forms.FolderBrowserDialog
  $fb.Description = 'Choose a folder for FileWize to search. Its files stay where they are.'
  $fb.ShowNewFolderButton = $false
  $res = $fb.ShowDialog($owner); $p = $fb.SelectedPath; $fb.Dispose()
  if ($res -ne 'OK' -or -not $p) { return $null }
  $why = Test-SearchFolder $p
  if ($why) { [void](Show-Confirm 'That folder is left out' $why 'OK' $cNavy ''); return $null }
  $list = @(Get-SearchFolders)
  if (-not ($list | Where-Object { $_.path -ieq $p })) {
    $list += [pscustomobject]@{ label = (Split-Path -Leaf $p); path = $p; on = $true; fixed = $false }
    $script:Cfg.searchFolders = $list; Save-Settings; Write-EngineConfig; [void](Invoke-Engine '/reload' @{})
    Set-Status "Added $(Split-Path -Leaf $p). Its files are being listed now." $cTeal
  }
  $p
}
function Test-SearchFolder([string]$p) {
  $full = [IO.Path]::GetFullPath($p).TrimEnd('\')
  foreach ($sys in @($env:WINDIR, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:APPDATA, $env:LOCALAPPDATA)) {
    if (-not $sys) { continue }
    $s = $sys.TrimEnd('\')
    if ($full -ieq $s -or $full.StartsWith($s + '\', [StringComparison]::OrdinalIgnoreCase)) { return "$full is a Windows, program or app-data folder. FileWize never reads those, so they stay fast and private." }
  }
  $null
}
$script:LastSearchAt = Get-Date
function Get-Filters {
  $f = @{}
  $types = @('', 'documents', 'pdf', 'word', 'sheet', 'slides', 'text', 'email', 'image', 'other')
  if ($script:cboType.SelectedIndex -gt 0) { $f.type = $types[$script:cboType.SelectedIndex] }
  switch ($script:cboDate.SelectedIndex) { 1 { $f.days = 7 } 2 { $f.days = 31 } 3 { $f.days = 365 } 4 { $f.days = -365 } }
  switch ($script:cboSize.SelectedIndex) { 1 { $f.max_size = 1MB } 2 { $f.min_size = 1MB; $f.max_size = 10MB } 3 { $f.min_size = 10MB } }
  if ($script:WhereSel) { $f.folder = [string]$script:WhereSel }
  $f
}
function Run-Search {
  if ($script:Loading -or -not $script:lbRes) { return }
  $script:LastSearchAt = Get-Date
  $q = $script:txtSearch.Text
  $f = Get-Filters
  $lb = $script:lbRes
  $keepSel = if ($lb.SelectedIndex -ge 0) { [string]$lb.SelectedItem.path } else { '' }
  $hasFilter = ($f.Count -gt 0)
  if (-not $q.Trim() -and -not $hasFilter) {
    $lb.Items.Clear(); $script:lblCount.Text = ''
    $script:lblEmpty.Text = "Type a file name, a few words from inside a document,`r`nor describe what it is about, like ""the letter about the solvency ratio""."
    $script:lblEmpty.Visible = $true; Clear-Preview; return
  }
  if (-not $script:Eng) { $script:lblEmpty.Text = 'Search starts in a moment...'; $script:lblEmpty.Visible = $true; return }
  $r = Invoke-Engine '/search' @{ q = $q; filters = $f; limit = 150 } 8000
  if (-not $r) { $script:lblEmpty.Text = 'Search did not answer. Try again in a moment.'; $script:lblEmpty.Visible = $true; return }
  $res = @($r.results)
  $lb.BeginUpdate()
  try {
    $lb.Items.Clear()
    foreach ($x in $res) { [void]$lb.Items.Add($x) }
  } finally { $lb.EndUpdate() }
  $script:TipIndex = -1
  $nameN = @($res | Where-Object { @($_.match) -contains 'name' }).Count
  $txtN = @($res | Where-Object { @($_.match) -contains 'text' }).Count
  $meanN = @($res | Where-Object { @($_.match) -contains 'meaning' }).Count
  if ($res.Count) {
    $bits = @(); if ($nameN) { $bits += "$nameN by name" }; if ($txtN) { $bits += "$txtN by words" }; if ($meanN) { $bits += "$meanN by meaning" }
    $script:lblCount.Text = ("$($res.Count) found" + $(if ($bits.Count) { ': ' + ($bits -join ', ') } else { '' }))
    $script:lblEmpty.Visible = $false
  } else {
    $script:lblCount.Text = ''
    $s = $script:LastStatus
    $script:lblEmpty.Text = if ($s -and -not $s.first_read_done) { "Nothing yet. FileWize is still reading your documents,`r`nso try again a little later." } else { "Nothing matched by name, by words inside, or by meaning.`r`nTry other words, or set the filters back to Any." }
    $script:lblEmpty.Visible = $true
  }
  if ($keepSel) { for ($i = 0; $i -lt $lb.Items.Count; $i++) { if ([string]$lb.Items[$i].path -eq $keepSel) { $lb.SelectedIndex = $i; break } } }
  if ($lb.SelectedIndex -lt 0) { Clear-Preview }
}
function Clear-Preview {
  $script:PrevPath = $null
  if (-not $script:lblPName) { return }
  $script:lblPName.Text = 'Nothing selected'; $script:txtPPath.Text = 'Click a result to see where it is and what is in it.'; $script:lblPInfo.Text = ''
  $script:rtbPrev.Clear(); $script:rtbPrev.Visible = $true; $script:picPrev.Visible = $false
  if ($script:picPrev.Image) { $script:picPrev.Image.Dispose(); $script:picPrev.Image = $null }
  $script:lbRel.Items.Clear(); $script:btnPOpen.Enabled = $false; $script:btnPShow.Enabled = $false
}
function Show-Preview([string]$path) {
  if (-not $path) { return }
  $script:PrevPath = $path
  $p = Invoke-Engine '/preview' @{ path = $path } 8000
  $script:lblPName.Text = [IO.Path]::GetFileName($path)
  $script:tip.SetToolTip($script:lblPName, [IO.Path]::GetFileName($path))
  $script:txtPPath.Text = $path
  $script:btnPOpen.Enabled = $true; $script:btnPShow.Enabled = $true
  if ($script:picPrev.Image) { $script:picPrev.Image.Dispose(); $script:picPrev.Image = $null }
  $script:rtbPrev.Clear(); $script:lbRel.Items.Clear()
  if (-not $p -or -not $p.found) { $script:lblPInfo.Text = 'Not in the index any more.'; return }
  $kl = $script:KindLabel[[string]$p.kind]; if (-not $kl) { $kl = 'File' }
  $info = "$kl   $(Format-Size $p.size)   changed $(Format-When $p.mtime)"
  if ([int]$p.words -gt 0) { $info += ('   {0:N0} words' -f [int]$p.words) }
  $script:lblPInfo.Text = $info
  $isImg = ($p.kind -eq 'image' -and (Test-Path -LiteralPath $path) -and (Get-Item -LiteralPath $path).Length -lt 25MB)
  if ($isImg) {
    try {
      $ms = New-Object IO.MemoryStream(,[IO.File]::ReadAllBytes($path))
      $script:picPrev.Image = [System.Drawing.Image]::FromStream($ms)
      $script:picPrev.Visible = $true; $script:rtbPrev.Visible = $false
    } catch { $isImg = $false }
  }
  if (-not $isImg) {
    $script:picPrev.Visible = $false; $script:rtbPrev.Visible = $true
    $txt = [string]$p.text
    if (-not $txt) {
      $txt = switch ([int]$p.text_state) { 0 { 'Not read yet. FileWize will read this file soon.' } 3 { 'This file could not be read (it may be protected or damaged).' } default { 'There is no text to show for this kind of file. Open it to see it.' } }
      $script:rtbPrev.ForeColor = $cSub
    } else { $script:rtbPrev.ForeColor = $cText; if ($p.more) { $txt += "`r`n`r`n(...more in the file)" } }
    $script:rtbPrev.Text = $txt
    Mark-Words $script:rtbPrev $script:txtSearch.Text
    $script:rtbPrev.SelectionStart = 0; $script:rtbPrev.ScrollToCaret()
  }
  $rel = @($p.related)
  if ($rel.Count) { foreach ($x in $rel) { [void]$script:lbRel.Items.Add($x) } }
  else { [void]$script:lbRel.Items.Add($(if ([int]$p.words -gt 0) { 'None found yet.' } else { 'Related documents are found from the words inside.' })) }
}
# the search words in the preview get a soft highlight
function Mark-Words($rtb, [string]$q) {
  $stop = @('the','and','for','with','about','that','this','from','was','were','what','which','when','where','who','how','our','your','are','has','have','had','not','but','van','die','het','wat','vir','met')
  $words = @($q -split '[^\p{L}\p{Nd}]+' | Where-Object { $_.Length -ge 3 -and $stop -notcontains $_.ToLowerInvariant() })
  if (-not $words.Count) { return }
  $t = $rtb.Text; $n = 0
  foreach ($w in $words) {
    $i = $t.IndexOf($w, [StringComparison]::OrdinalIgnoreCase)
    while ($i -ge 0 -and $n -lt 200) {
      $rtb.Select($i, $w.Length); $rtb.SelectionBackColor = (C '#FBE7C3'); $n++
      $i = $t.IndexOf($w, $i + $w.Length, [StringComparison]::OrdinalIgnoreCase)
    }
  }
  $rtb.Select(0, 0)
}
# right-click on a result
$script:ResMenu = New-Object System.Windows.Forms.ContextMenuStrip
$rmk = (Get-SystemDpi) / 96.0; $script:ResMenu.Font = Get-UiFont 'base' $rmk
$miRO = $script:ResMenu.Items.Add('Open'); $miRO.Font = Get-UiFont 'btn' $rmk
$miRS = $script:ResMenu.Items.Add('Show in folder')
$miRC = $script:ResMenu.Items.Add('Copy the full path')
$miRO.Add_Click({ if ($script:lbRes.SelectedIndex -ge 0) { Open-File ([string]$script:lbRes.SelectedItem.path) } })
$miRS.Add_Click({ if ($script:lbRes.SelectedIndex -ge 0) { Show-InFolder ([string]$script:lbRes.SelectedItem.path) } })
$miRC.Add_Click({ if ($script:lbRes.SelectedIndex -ge 0) { [System.Windows.Forms.Clipboard]::SetText([string]$script:lbRes.SelectedItem.path); Set-Status 'Path copied.' $cTeal } })
$script:ResMenu.Add_Opening({ $pt = $script:lbRes.PointToClient([System.Windows.Forms.Cursor]::Position); $i = $script:lbRes.IndexFromPoint($pt); if ($i -ge 0) { $script:lbRes.SelectedIndex = $i } else { $_.Cancel = $true } })

# ---------- Cleanup (lists; file or empty-folder Delete to Recycle Bin after confirm; no tidy) ----------
$script:CleanMode = 'same'
$script:LastCleanup = $null
$script:CurCleanPath = $null
function Update-CleanDeleteEnabled {
  if (-not $script:btnCleanDel) { return }
  $path = Get-SelectedCleanupPath
  $script:btnCleanDel.Enabled = [bool]$path
}
function Get-SelectedCleanupPath {
  # Large files / empty folders: the highlighted list row. Same name: the path last chosen in the detail pane (Delete there sets it).
  if ($script:CleanMode -eq 'large') {
    if ($script:lbClean -and $script:lbClean.SelectedIndex -ge 0 -and $script:lbClean.SelectedItem.kind -eq 'large') {
      return [string]$script:lbClean.SelectedItem.g.path
    }
    return $null
  }
  if ($script:CleanMode -eq 'empty') {
    if ($script:lbClean -and $script:lbClean.SelectedIndex -ge 0 -and $script:lbClean.SelectedItem.kind -eq 'empty') {
      return [string]$script:lbClean.SelectedItem.g.path
    }
    return $null
  }
  if ($script:CleanMode -eq 'same' -and $script:CurCleanPath) { return [string]$script:CurCleanPath }
  $null
}
function Confirm-CleanupDelete([string]$path) {
  if (-not $path) {
    if ($script:CleanMode -eq 'empty') {
      [void](Show-Confirm 'Pick a folder first' 'Highlight an empty folder in the list, then choose Delete.' 'OK' $cNavy '')
    } elseif ($script:CleanMode -eq 'same') {
      [void](Show-Confirm 'Pick a file first' 'In Same name, choose Delete next to the path you want to remove. Only that one file is sent to the Recycle Bin, not the whole group.' 'OK' $cNavy '')
    } else {
      [void](Show-Confirm 'Pick a file first' 'Highlight a file in the list, then choose Delete.' 'OK' $cNavy '')
    }
    return
  }
  $isDir = Test-Path -LiteralPath $path -PathType Container
  $isFile = Test-Path -LiteralPath $path -PathType Leaf
  $name = [IO.Path]::GetFileName($path.TrimEnd('\'))
  if (-not $name) { $name = $path }
  if (-not $isDir -and -not $isFile) {
    [void](Show-Confirm 'Not found' ("'$name' is not there any more.`r`n`r`n$path") 'OK' $cNavy '')
    Refresh-Cleanup -Force
    return
  }
  if ($isDir) {
    if (-not (Test-DirIsEmpty $path)) {
      [void](Show-Confirm 'Folder not empty' ("'$name' is not empty (it has files or subfolders, including online-only OneDrive files), so FileWize will not delete it.`r`n`r`n$path") 'OK' $cNavy '')
      Refresh-Cleanup -Force
      return
    }
  }
  $why = Test-CanRecycle $path
  if ($why) {
    [void](Show-Confirm 'Cannot use the Recycle Bin' ("Nothing was deleted, because:`r`n$path ($why)") 'OK' $cNavy '')
    return
  }
  if ($isDir) {
    $body = "Send this empty folder to the Recycle Bin?`r`n`r`n   $name`r`n   $path`r`n`r`nYou can restore it from the Recycle Bin. FileWize checks again first; if anything is inside (including online-only OneDrive files), it leaves the folder alone."
  } else {
    $body = "Send this file to the Recycle Bin?`r`n`r`n   $name`r`n   $path`r`n`r`nYou can restore it from the Recycle Bin."
  }
  $ok = Show-Confirm 'Send to the Recycle Bin?' $body 'Send to Recycle Bin' $cCoral 'Cancel'
  if (-not $ok) { return }
  if ($isDir) {
    if (-not (Test-Path -LiteralPath $path -PathType Container)) {
      [void](Show-Confirm 'Not found' ("'$name' is not there any more.`r`n`r`n$path") 'OK' $cNavy '')
      Refresh-Cleanup -Force
      return
    }
    if (-not (Test-DirIsEmpty $path)) {
      [void](Show-Confirm 'Folder not empty' ("'$name' is not empty (it has files or subfolders, including online-only OneDrive files), so FileWize will not delete it.`r`n`r`n$path") 'OK' $cNavy '')
      Refresh-Cleanup -Force
      return
    }
  }
  $err = Remove-ToRecycleBin $path 'Cleanup'
  if ($err) {
    [void](Show-Confirm 'Not deleted' $err 'OK' $cNavy '')
    return
  }
  $script:CurCleanPath = $null
  Set-Status "Sent '$name' to the Recycle Bin. You can restore it from there." $cTeal
  Refresh-Cleanup -Force
}
function Set-CleanMode([string]$m) {
  $script:CleanMode = $m
  $script:CurCleanPath = $null
  Set-BtnColor $script:btnCleanSame $(if ($m -eq 'same') { $cNavy } else { $cTabOff }) $(if ($m -eq 'same') { $cWhite } else { $cNavy })
  Set-BtnColor $script:btnCleanLarge $(if ($m -eq 'large') { $cNavy } else { $cTabOff }) $(if ($m -eq 'large') { $cWhite } else { $cNavy })
  Set-BtnColor $script:btnCleanEmpty $(if ($m -eq 'empty') { $cNavy } else { $cTabOff }) $(if ($m -eq 'empty') { $cWhite } else { $cNavy })
  Refresh-Cleanup -Force
}
function Refresh-Cleanup([switch]$Force) {
  if (-not $script:Eng) { $script:lblCleanHead.Text = 'Search is starting, one moment...'; return }
  $script:lblCleanHead.Text = 'Loading cleanup list...'
  $mode = $script:CleanMode
  if ($mode -eq 'same') {
    $d = Invoke-Engine '/cleanup/same-name' $null 15000
    if (-not $d) { $script:lblCleanHead.Text = 'Could not load the list. Try again.'; return }
    $script:LastCleanup = @{ mode = 'same'; data = $d }
    Fill-CleanupSame $d
  } elseif ($mode -eq 'large') {
    $d = Invoke-Engine '/cleanup/large-files' $null 15000
    if (-not $d) { $script:lblCleanHead.Text = 'Could not load the list. Try again.'; return }
    $script:LastCleanup = @{ mode = 'large'; data = $d }
    Fill-CleanupLarge $d
  } else {
    $d = Invoke-Engine '/cleanup/empty-folders' $null 30000
    if (-not $d) { $script:lblCleanHead.Text = 'Could not load the list. Try again.'; return }
    $script:LastCleanup = @{ mode = 'empty'; data = $d }
    Fill-CleanupEmpty $d
  }
}
function Fill-CleanupSame($d) {
  $lb = $script:lbClean; $lb.BeginUpdate(); $lb.Items.Clear()
  foreach ($g in @($d.groups)) {
    $n = @($g.files).Count
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'same'; key = $g.key; g = $g; title = [string]$g.name; sub = ("Same name in {0} folders ({1} files)" -f [int]$g.folders, $n) })
  }
  $lb.EndUpdate()
  $n = [int]$d.total
  $script:lblCleanHead.Text = if ($n -eq 0) { 'No matching filenames in more than one folder.' } else { "$n filename$(if ($n -ne 1) { 's' }) appear in more than one folder" }
  $script:lblCleanHint.Text = 'Same name does not mean same content. Delete removes only the path you pick.'
  $script:CurCleanPath = $null
  if ($lb.Items.Count) { $lb.SelectedIndex = 0 } else { Clear-CleanDetail }
  Update-CleanDeleteEnabled
}
function Fill-CleanupLarge($d) {
  $lb = $script:lbClean; $lb.BeginUpdate(); $lb.Items.Clear()
  foreach ($f in @($d.files)) {
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'large'; key = [string]$f.path; g = $f; title = [string]$f.name; sub = ("$(Format-Size $f.size)   $([string]$f.dir)") })
  }
  $lb.EndUpdate()
  $n = @($d.files).Count
  $script:lblCleanHead.Text = if ($n -eq 0) { "No files over $(Format-Size $d.min_size) in the index yet." } else { "$n large file$(if ($n -ne 1) { 's' }) (over $(Format-Size $d.min_size))" }
  $script:lblCleanHint.Text = 'Highlight a file and choose Delete to send it to the Recycle Bin (you confirm first).'
  if ($lb.Items.Count) { $lb.SelectedIndex = 0 } else { Clear-CleanDetail; $script:CurCleanPath = $null }
  Update-CleanDeleteEnabled
}
function Fill-CleanupEmpty($d) {
  $lb = $script:lbClean; $lb.BeginUpdate(); $lb.Items.Clear()
  foreach ($f in @($d.folders)) {
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'empty'; key = [string]$f.path; g = $f; title = [string]$f.name; sub = [string]$f.path })
  }
  $lb.EndUpdate()
  $n = [int]$d.total
  $script:lblCleanHead.Text = if ($n -eq 0) { 'No empty folders found under your search folders.' } else { "$n empty folder$(if ($n -ne 1) { 's' })" }
  $script:lblCleanHint.Text = 'Only truly empty folders. Online-only OneDrive files count as content. Delete asks first, then Recycle Bin; leaves alone if anything is inside.'
  $script:CurCleanPath = $null
  if ($lb.Items.Count) { $lb.SelectedIndex = 0 } else { Clear-CleanDetail }
  Update-CleanDeleteEnabled
}
function Clear-CleanDetail {
  if (-not $script:pnlCleanDetail) { return }
  $old = @($script:pnlCleanDetail.Controls); $script:pnlCleanDetail.Controls.Clear(); foreach ($c in $old) { try { $c.Dispose() } catch {} }
}
function Show-CleanDetail($item) {
  if (-not $item) { return }
  $saveK = $script:K; $script:K = $script:MainK
  $script:pnlCleanDetail.SuspendLayout()
  try {
    Clear-CleanDetail
    $pn = $script:pnlCleanDetail; $W = 600
    if ($item.kind -eq 'same') {
      $g = $item.g
      $null = New-Lbl ([string]$g.name) 16 12 $W 26 $pn 'head' $cNavy
      $null = New-Lbl ("This name sits in {0} folders. The files may differ. Open each to compare. Delete sends only that one path to the Recycle Bin after you confirm." -f [int]$g.folders) 16 42 $W 44 $pn 'small' $cSub
      $y = 96
      foreach ($f in @($g.files)) {
        $row = New-Object System.Windows.Forms.Panel; $row.SetBounds((S 16), (S $y), (S $W), (S 88)); $row.BackColor = $cPanel
        $pn.Controls.Add($row)
        $null = New-PaintLabel ([string]$f.name) 12 8 360 22 $row 'btn' $cNavy -bg $cPanel
        $b = New-PaintLabel ([string]$f.path) 12 32 576 20 $row 'small' $cText 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix' $cPanel; $script:tip.SetToolTip($b, [string]$f.path)
        $null = New-Lbl ("$(Format-Size $f.size)   changed $(Format-When $f.mtime)") 12 54 360 20 $row 'small' $cSub
        $k2 = New-Btn 'Show' 380 8 90 30 $cNavy $row $cPanel; $k2.Font = F 'small'
        $k3 = New-Btn 'Delete' 480 8 100 30 $cCoral $row $cPanel; $k3.Font = F 'small'
        $k2.Tag = @{ path = [string]$f.path }; $k3.Tag = @{ path = [string]$f.path }
        $script:tip.SetToolTip($k3, 'Send this one file to the Recycle Bin (you confirm first). The other paths with this name stay.')
        $k2.Add_Click({ Show-InFolder $this.Tag.path })
        $k3.Add_Click({ $script:CurCleanPath = [string]$this.Tag.path; Update-CleanDeleteEnabled; Confirm-CleanupDelete ([string]$this.Tag.path) })
        $y += 98
      }
    } elseif ($item.kind -eq 'large') {
      $f = $item.g
      $script:CurCleanPath = [string]$f.path
      $null = New-Lbl ([string]$f.name) 16 12 $W 26 $pn 'head' $cNavy
      $null = New-PaintLabel ([string]$f.path) 16 44 $W 40 $pn 'small' $cText 'Left, Top, WordBreak, PathEllipsis, NoPadding, NoPrefix'
      $null = New-Lbl ("$(Format-Size $f.size)   changed $(Format-When $f.mtime)") 16 90 $W 22 $pn 'small' $cSub
      $null = New-Lbl 'Choose Delete to send this file to the Recycle Bin. You confirm first, and you can restore it from there.' 16 120 $W 40 $pn 'small' $cSub
      $b1 = New-Btn 'Open' 16 170 110 38 $cTeal $pn
      $b2 = New-Btn 'Show in folder' 136 170 160 38 $cNavy $pn
      $b3 = New-Btn 'Delete' 306 170 120 38 $cCoral $pn
      $b1.Tag = @{ path = [string]$f.path }; $b2.Tag = @{ path = [string]$f.path }; $b3.Tag = @{ path = [string]$f.path }
      $script:tip.SetToolTip($b3, 'Send this file to the Recycle Bin (you confirm first)')
      $b1.Add_Click({ Open-File $this.Tag.path }); $b2.Add_Click({ Show-InFolder $this.Tag.path })
      $b3.Add_Click({ Confirm-CleanupDelete ([string]$this.Tag.path) })
      Update-CleanDeleteEnabled
    } else {
      $f = $item.g
      $script:CurCleanPath = [string]$f.path
      $null = New-Lbl ([string]$f.name) 16 12 $W 26 $pn 'head' $cNavy
      $null = New-PaintLabel ([string]$f.path) 16 44 $W 60 $pn 'small' $cText 'Left, Top, WordBreak, PathEllipsis, NoPadding, NoPrefix'
      $null = New-Lbl 'This folder looks empty (including online-only OneDrive files as content). Choose Delete to send it to the Recycle Bin. You confirm first; FileWize leaves it alone if anything is inside.' 16 110 $W 56 $pn 'small' $cSub
      $b2 = New-Btn 'Show parent folder' 16 170 200 38 $cNavy $pn
      $b3 = New-Btn 'Delete' 226 170 120 38 $cCoral $pn
      $parent = [string]$f.parent; if (-not $parent) { $parent = [string]$f.path }
      $b2.Tag = @{ path = $parent }
      $b3.Tag = @{ path = [string]$f.path }
      $script:tip.SetToolTip($b3, 'Send this empty folder to the Recycle Bin (you confirm first)')
      $b2.Add_Click({ try { Start-Process explorer.exe "`"$($this.Tag.path)`"" } catch { Write-ErrLog "open empty parent: $_" } })
      $b3.Add_Click({ Confirm-CleanupDelete ([string]$this.Tag.path) })
      Update-CleanDeleteEnabled
    }
  } finally { $script:pnlCleanDetail.ResumeLayout(); $script:K = $saveK }
}

# ---------- Duplicates ----------
$script:DupWorking = $false; $script:LastDupes = $null
function Refresh-Dupes([switch]$Force) {
  if (-not $script:Eng) { $script:lblDupHead.Text = 'Search is starting, one moment...'; return }
  $script:DupWorking = $true
  if ($Force -or -not $script:LastDupes) { $script:lblDupHead.Text = 'Looking for duplicates...' }
  Poll-Dupes
}
function Poll-Dupes {
  $d = Invoke-Engine '/duplicates' $null 8000
  if (-not $d) { return }
  if ($d.state -eq 'ready') { $script:DupWorking = $false; $script:LastDupes = $d; Fill-Dupes $d }
}
function Fill-Dupes($d) {
  $lb = $script:lbGroups
  $keep = if ($lb.SelectedIndex -ge 0) { [string]$lb.SelectedItem.key } else { '' }
  $lb.BeginUpdate(); $lb.Items.Clear()
  $wasted = 0
  foreach ($g in @($d.exact)) {
    $n = @($g.files).Count; $wasted += [double]$g.wasted
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'exact'; key = $g.key; g = $g; title = ([string]$g.files[0].name); sub = "Exact copies: $n files, $(Format-Size $g.size) each" })
  }
  foreach ($p in @($d.near)) {
    $nw = Get-NearWords $p
    [void]$lb.Items.Add([pscustomobject]@{ kind = 'near'; key = $p.key; g = $p; title = ([string]$p.files[0].name + '  /  ' + [string]$p.files[1].name); sub = $nw.short + $(if ($p.can_merge) { ', can be merged' } else { '' }) })
  }
  $lb.EndUpdate()
  $ne = @($d.exact).Count; $nn = @($d.near).Count
  $script:lblDupHead.Text = if ($ne + $nn -eq 0) {
    $s = $script:LastStatus
    if ($s -and -not $s.first_read_done) { 'No duplicates found yet (still reading).' } else { 'No duplicates found.' }
  } else { "$ne set$(if ($ne -ne 1) { 's' }) of exact copies ($(Format-Size $wasted) could be freed) and $nn near-duplicate$(if ($nn -ne 1) { 's' })" }
  $sel = -1
  for ($i = 0; $i -lt $lb.Items.Count; $i++) { if ([string]$lb.Items[$i].key -eq $keep) { $sel = $i; break } }
  if ($sel -lt 0 -and $lb.Items.Count) { $sel = 0 }
  if ($sel -ge 0) { $lb.SelectedIndex = $sel } else { Clear-DupDetail }
}
# honest wording for a near-duplicate pair: "one is inside the other" is not the same as "95% the same"
function Get-NearWords($p) {
  $f = @($p.files); $small = if ([int]$f[0].words -le [int]$f[1].words) { $f[0] } else { $f[1] }
  if ([double]$p.contained -ge 0.9) {
    $c = [int][Math]::Round(100 * [double]$p.contained)
    @{ short = "Near copies: $c% of the shorter one is in the other"; head = "$c% of $([string]$small.name) is also in the other file. Often a draft and a final under different names." }
  } else {
    $o = [int][Math]::Round(100 * [double]$p.overlap)
    @{ short = "Near copies: about $o% the same text"; head = "These two share about $o% of their text. Often a draft and a final under different names." }
  }
}
function Clear-DupDetail {
  $old = @($script:pnlDetail.Controls); $script:pnlDetail.Controls.Clear(); foreach ($c in $old) { try { $c.Dispose() } catch {} }
}
function Show-DupDetail($item) {
  $saveK = $script:K; $script:K = $script:MainK
  $script:pnlDetail.SuspendLayout()
  try {
    Clear-DupDetail
    $pn = $script:pnlDetail; $g = $item.g; $exact = ($item.kind -eq 'exact')
    $W = 600
    if ($exact) {
      $h1 = 'These files are identical, byte for byte.'
      $h2 = "Keeping one and sending the other$(if (@($g.files).Count -gt 2) { 's' }) to the Recycle Bin frees $(Format-Size $g.wasted)."
    } else {
      $h1 = (Get-NearWords $g).head
      $h2 = 'They are similar, not identical, so each may hold something the other does not.'
    }
    $l1 = New-Lbl $h1 16 12 $W 26 $pn 'head' $cNavy
    $l2 = New-Lbl $h2 16 40 $W 22 $pn 'small' $cSub
    $y = 72
    foreach ($f in @($g.files)) {
      $row = New-Object System.Windows.Forms.Panel; $row.SetBounds((S 16), (S $y), (S $W), (S 112)); $row.BackColor = $cPanel
      $pn.Controls.Add($row)
      $a = New-PaintLabel ([string]$f.name) 12 8 410 24 $row 'btn' $cNavy -bg $cPanel
      $b = New-PaintLabel ([string]$f.path) 12 32 576 20 $row 'small' $cText 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix' $cPanel; $script:tip.SetToolTip($b, [string]$f.path)
      $info = "$(Format-Size $f.size)   changed $(Format-When $f.mtime)"
      if ([int]$f.words -gt 0) { $info += ('   {0:N0} words' -f [int]$f.words) }
      $c = New-Lbl $info 12 52 576 20 $row 'small' $cSub; $c.BackColor = $cPanel
      $sm = if ($f.summary) { '"' + [string]$f.summary + '"' } elseif ($f.kind -eq 'image') { 'A picture.' } else { 'No text to summarise.' }
      $d = New-PaintLabel $sm 12 74 576 36 $row 'small' $cText 'Left, Top, WordBreak, EndEllipsis, NoPadding, NoPrefix' $cPanel; $script:tip.SetToolTip($d, $sm)
      $k1 = New-Btn 'Keep this one' 428 4 104 30 $cTeal $row $cPanel; $k1.Font = F 'small'
      $k2 = New-Btn 'Show' 538 4 52 30 $cTabOff $row $cPanel -fore $cNavy; $k2.Font = F 'small'
      $k1.Tag.path = [string]$f.path; $k2.Tag.path = [string]$f.path
      $script:tip.SetToolTip($k1, $(if ($exact) { 'Keep this file and send the other copies to the Recycle Bin (you confirm first)' } else { 'Keep this file and send the other one to the Recycle Bin (you confirm first)' }))
      $k1.Add_Click({ Confirm-KeepOne $script:CurDup $this.Tag.path })
      $k2.Add_Click({ Show-InFolder $this.Tag.path })
      $y += 122
    }
    $kb = New-Btn $(if (@($g.files).Count -gt 2) { 'Keep all' } else { 'Keep both' }) 16 ($y + 4) 130 38 $cTabOff $pn -fore $cNavy
    $script:tip.SetToolTip($kb, 'Leave these files as they are and stop showing them here')
    $kb.Add_Click({ $r = Invoke-Engine '/keep-both' @{ key = [string]$script:CurDup.key }; if ($r -and $r.ok) { Set-Status 'Kept. FileWize will not show these as duplicates again.' $cTeal; Refresh-Dupes -Force } })
    $da = New-Btn 'Delete all copies' 156 ($y + 4) 170 38 $cCoral $pn
    $script:tip.SetToolTip($da, 'Send every file in this set to the Recycle Bin (you confirm first). Nothing is deleted for good.')
    $da.Add_Click({ Confirm-DeleteAllCopies $script:CurDup })
    if (-not $exact) {
      $mb = New-Btn 'Merge...' 336 ($y + 4) 120 38 $cNavy $pn
      $mb.Enabled = [bool]$g.can_merge
      $mb.Add_Click({ Show-MergePreview $script:CurDup })
      $why = if ($g.can_merge) { 'Adds what is only in the thinner note to the richer one. You see a preview first.' } else { 'Merge is for .txt and .md notes only. Word and PDF files would lose their layout.' }
      $ml = New-Lbl $why 466 ($y + 2) 150 44 $pn 'small' $cSub
    }
    $script:CurDup = $item
  } finally { $script:pnlDetail.ResumeLayout(); $script:K = $saveK }
}
function Confirm-KeepOne($item, [string]$keep) {
  $g = $item.g; $exact = ($item.kind -eq 'exact')
  $others = @($g.files | Where-Object { [string]$_.path -ne $keep } | ForEach-Object { [string]$_.path })
  $bad = @($others | ForEach-Object { $w = Test-CanRecycle $_; if ($w) { "$_ ($w)" } })
  if ($bad.Count) { [void](Show-Confirm 'Cannot use the Recycle Bin' ("Nothing was deleted, because:`r`n" + ($bad -join "`r`n")) 'OK' $cNavy ''); return }
  $list = ($others | ForEach-Object { '   ' + $_ }) -join "`r`n"
  if ($exact) {
    $body = "Keep:`r`n   $keep`r`n`r`nSend to the Recycle Bin:`r`n$list`r`n`r`nThey are identical. FileWize checks that again just before deleting. You can restore them from the Recycle Bin."
    $ok = Show-Confirm "Keep one copy and send $($others.Count) to the Recycle Bin?" $body 'Send to Recycle Bin' $cCoral 'Cancel'
  } else {
    $body = "Keep:`r`n   $keep`r`n`r`nSend to the Recycle Bin:`r`n$list`r`n`r`nThese files are similar, not identical. The one you delete may have text that is not in the one you keep. If you are not sure, choose Keep both$(if ($g.can_merge) { ' or Merge' }). You can restore it from the Recycle Bin."
    $ok = Show-Confirm 'Keep one and send the other to the Recycle Bin?' $body 'Send to Recycle Bin' $cCoral 'Cancel'
  }
  if (-not $ok) { return }
  $r = Invoke-KeepOne $g $keep $exact
  if ($r.Problems.Count) { [void](Show-Confirm 'Not everything was deleted' ($r.Problems -join "`r`n") 'OK' $cNavy '') }
  if ($r.Done) { Set-Status "Sent $($r.Done) file$(if ($r.Done -ne 1) { 's' }) to the Recycle Bin. You can restore from there." $cTeal }
  Refresh-Dupes -Force
}

function Confirm-DeleteAllCopies($item) {
  if (-not $item -or -not $item.g) { return }
  $g = $item.g; $exact = ($item.kind -eq 'exact')
  $seen = @{}; $paths = @()
  foreach ($f in @($g.files)) {
    $p = [string]$f.path
    if (-not $p) { continue }
    $k = $p.ToLowerInvariant()
    if ($seen.ContainsKey($k)) { continue }
    $seen[$k] = $true
    $paths += $p
  }
  $n = $paths.Count
  if ($n -lt 1) { return }
  $setName = [string]$g.files[0].name
  if (-not $setName) { $setName = [IO.Path]::GetFileName($paths[0]) }
  $bad = @($paths | ForEach-Object { $w = Test-CanRecycle $_; if ($w) { "$_ ($w)" } })
  if ($bad.Count) { [void](Show-Confirm 'Cannot use the Recycle Bin' ("Nothing was deleted, because:`r`n" + ($bad -join "`r`n")) 'OK' $cNavy ''); return }
  $list = ($paths | ForEach-Object { '   ' + $_ }) -join "`r`n"
  $kind = if ($exact) { 'exact copies' } else { 'near copies' }
  $body = "Set: $setName`r`nFiles in this set: $n ($kind)`r`n`r`nEVERY file below will go to the Recycle Bin, including ones you may still want. There is no 'keep one' in this step.`r`n`r`n$list`r`n`r`nNothing is deleted for good. You can restore from the Recycle Bin. If you want to keep one copy, Cancel and use Keep this one instead."
  $ok = Show-Confirm "Delete all $n copies of $setName?" $body 'Send all to Recycle Bin' $cCoral 'Cancel'
  if (-not $ok) { return }
  $r = Invoke-DeleteAllCopies $g
  if ($r.Problems.Count) { [void](Show-Confirm 'Not everything was deleted' ($r.Problems -join "`r`n") 'OK' $cNavy '') }
  if ($r.Done) { Set-Status "Sent $($r.Done) file$(if ($r.Done -ne 1) { 's' }) to the Recycle Bin. You can restore from there." $cTeal }
  Refresh-Dupes -Force
}

# ---------- a branded yes/no box (also used as a plain message when $cancelText is empty) ----------
function Show-Confirm([string]$title, [string]$body, [string]$okText, [System.Drawing.Color]$okColor, [string]$cancelText = 'Cancel') {
  $scr = Get-TargetScreen
  $saveK = $script:K; $script:K = (Get-ScreenDpi $scr) / 96.0
  try {
    $d = New-Object System.Windows.Forms.Form
    $d.AutoScaleMode = 'None'; $d.Text = 'FileWize'
    $d.StartPosition = 'Manual'; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $d.BackColor = $cCard; $d.Font = F 'base'; $d.Icon = $script:AppIcon; $d.ShowInTaskbar = $false
    $d.Add_HandleCreated({ Set-TitleBar $this })
    $W = 600
    $sz = [System.Windows.Forms.TextRenderer]::MeasureText($body, (F 'base'), (New-Object System.Drawing.Size((S ($W - 48)), 4000)), [System.Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix')
    $bh = [Math]::Min((S 420), $sz.Height + (S 8))
    $d.ClientSize = New-Object System.Drawing.Size((S $W), ((S 64) + $bh + (S 76)))
    $t = New-Lbl $title 24 18 ($W - 48) 30 $d 'head' $cNavy
    $b = New-Object System.Windows.Forms.Label; $b.Text = $body; $b.Font = F 'base'; $b.ForeColor = $cText; $b.BackColor = $cCard; $b.UseMnemonic = $false
    $b.SetBounds((S 24), (S 56), (S ($W - 48)), $bh); $d.Controls.Add($b)
    $by = [int](((S 64) + $bh + (S 16)) / $script:K)
    $okB = New-Btn $okText 24 $by 220 42 $okColor $d
    $okB.DialogResult = 'OK'; $d.AcceptButton = $okB
    if ($cancelText) { $cb = New-Btn $cancelText 256 $by 120 42 $cTabOff $d -fore $cNavy; $cb.DialogResult = 'Cancel'; $d.CancelButton = $cb } else { $d.CancelButton = $okB }
    $owner = $script:Form
    if ($owner.Visible) { $ob = $owner.Bounds; $d.Location = New-Object System.Drawing.Point(($ob.X + [int](($ob.Width - $d.Width) / 2)), ($ob.Y + [int][Math]::Max(0, ($ob.Height - $d.Height) / 2))) }
    else { $wa = $scr.WorkingArea; $d.Location = New-Object System.Drawing.Point(($wa.X + [int](($wa.Width - $d.Width) / 2)), ($wa.Y + [int](($wa.Height - $d.Height) / 2))) }
  } finally { $script:K = $saveK }
  $res = if ($script:Form.Visible) { $d.ShowDialog($script:Form) } else { $d.TopMost = $true; $d.ShowDialog() }
  $d.Dispose()
  ($res -eq 'OK' -and $cancelText)
}
# ---------- Merge (plain-text notes only) ----------
function Show-MergePreview($item, [string]$target = '') {
  $g = $item.g
  $a = [string]$g.files[0].path; $b = [string]$g.files[1].path
  $body = @{ a = $a; b = $b }; if ($target) { $body.target = $target }
  $p = Invoke-Engine '/merge-preview' $body 15000
  if (-not $p) { return }
  if (-not $p.ok) { [void](Show-Confirm 'These cannot be merged' ([string]$p.reason) 'OK' $cNavy ''); return }
  $scr = Get-TargetScreen
  $saveK = $script:K; $script:K = (Get-ScreenDpi $scr) / 96.0
  try {
    $d = New-Object System.Windows.Forms.Form
    $d.AutoScaleMode = 'None'; $d.Text = 'FileWize - Merge preview'
    $d.ClientSize = New-Object System.Drawing.Size((S 860), (S 640))
    $d.StartPosition = 'Manual'; $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false
    $d.BackColor = $cCard; $d.Font = F 'base'; $d.Icon = $script:AppIcon; $d.ShowInTaskbar = $false
    $d.Add_HandleCreated({ Set-TitleBar $this })
    $added = [int]$p.added
    $null = New-Lbl $(if ($added) { "Merge preview: $added paragraph$(if ($added -ne 1) { 's' }) to fold in" } else { 'Nothing to fold in' }) 24 16 812 30 $d 'head' $cNavy
    $null = New-Lbl 'Nothing has been written yet. The highlighted parts are only in the thinner file and would be added. Nothing is reworded or removed.' 24 48 812 22 $d 'small' $cSub
    $c1 = New-Object System.Windows.Forms.Panel; $c1.SetBounds((S 24), (S 78), (S 812), (S 96)); $c1.BackColor = $cPanel; $d.Controls.Add($c1)
    $x = New-Lbl 'KEPT AND UPDATED (more content)' 12 8 300 18 $c1 'cap' $cTeal; $x.BackColor = $cPanel
    $x = New-PaintLabel ("$([IO.Path]::GetFileName([string]$p.target))   ({0:N0} words, name and folder stay the same)" -f [int]$p.target_words) 12 26 790 22 $c1 'btn' $cNavy -bg $cPanel
    $x = New-PaintLabel ([string]$p.target) 12 48 790 20 $c1 'small' $cText 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix' $cPanel
    $x = New-PaintLabel ("Folded in from:  $([IO.Path]::GetFileName([string]$p.thin))  ({0:N0} words),  $([string]$p.thin)" -f [int]$p.thin_words) 12 70 790 20 $c1 'small' $cSub 'Left, VerticalCenter, SingleLine, PathEllipsis, NoPadding, NoPrefix' $cPanel; $script:tip.SetToolTip($x, [string]$p.thin)
    $rtb = New-Object System.Windows.Forms.RichTextBox
    $rtb.SetBounds((S 24), (S 184), (S 812), (S 330)); $rtb.ReadOnly = $true; $rtb.BorderStyle = 'FixedSingle'; $rtb.BackColor = $cCard
    $rtb.Font = F 'small'; $rtb.DetectUrls = $false; $d.Controls.Add($rtb)
    $hl = C '#D3F0EA'
    foreach ($s in @($p.segments)) {
      $start = $rtb.TextLength
      $rtb.AppendText([string]$s.text + "`n`n")
      if ($s.added) { $rtb.Select($start, ([string]$s.text).Length); $rtb.SelectionBackColor = $hl; $rtb.SelectionColor = $cNavy; $rtb.SelectionFont = F 'smallb' }
    }
    $rtb.Select(0, 0)
    $null = New-Lbl ("A backup of $([IO.Path]::GetFileName([string]$p.target)) is saved first, so this can be undone by hand. Plain-text merge only: works for .txt and .md notes.") 24 520 812 40 $d 'small' $cSub
    $go = New-Btn 'Merge and save' 24 574 200 44 $cTeal $d; $go.Enabled = ($added -gt 0)
    $sw = New-Btn 'Use the other file as the target' 236 574 290 44 $cTabOff $d -fore $cNavy
    $cn = New-Btn 'Cancel' 538 574 120 44 $cTabOff $d -fore $cNavy
    $go.DialogResult = 'OK'; $cn.DialogResult = 'Cancel'; $sw.DialogResult = 'Retry'; $d.CancelButton = $cn
    $owner = $script:Form
    if ($owner.Visible) { $ob = $owner.Bounds; $d.Location = New-Object System.Drawing.Point(($ob.X + [int](($ob.Width - $d.Width) / 2)), ($ob.Y + [int][Math]::Max(0, ($ob.Height - $d.Height) / 2))) }
    else { $wa = $scr.WorkingArea; $d.Location = New-Object System.Drawing.Point(($wa.X + [int](($wa.Width - $d.Width) / 2)), ($wa.Y + [int](($wa.Height - $d.Height) / 2))) }
  } finally { $script:K = $saveK }
  $res = $d.ShowDialog($script:Form); $d.Dispose()
  if ($res -eq 'Retry') { Show-MergePreview $item ([string]$p.thin); return }
  if ($res -ne 'OK') { return }
  $r = Invoke-Engine '/merge-apply' @{ a = $a; b = $b; target = [string]$p.target; token = [string]$p.token } 20000
  if (-not $r -or -not $r.ok) { [void](Show-Confirm 'Nothing was merged' $(if ($r) { [string]$r.reason } else { 'The search engine did not answer.' }) 'OK' $cNavy ''); return }
  Add-CsvLog 'Merged' ([string]$r.thin) ([string]$r.target) 'Merge'
  $del = Show-Confirm 'Merged. Delete the thinner file?' ("$([IO.Path]::GetFileName([string]$r.target)) now has everything from both files.`r`nA backup of how it was before is here:`r`n   $([string]$r.backup)`r`n`r`nDo you want to send the thinner file to the Recycle Bin?`r`n   $([string]$r.thin)") 'Send to Recycle Bin' $cCoral 'Keep it'
  if ($del) { $e = Remove-ToRecycleBin ([string]$r.thin); if ($e) { [void](Show-Confirm 'Not deleted' $e 'OK' $cNavy '') } else { Set-Status 'Merged, and the thinner file is in the Recycle Bin.' $cTeal } }
  else { Set-Status "Merged into $([IO.Path]::GetFileName([string]$r.target)). Both files kept." $cTeal }
  Refresh-Dupes -Force
}
