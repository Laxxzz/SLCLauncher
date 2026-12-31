<#
.SYNOPSIS
    The SLCLauncher settings window.

.DESCRIPTION
    Edits config.json in %LOCALAPPDATA%\SLCLauncher: which apps start with
    World of Warcraft, whether they close with it, and any programs of your own.

    Its header says whether a newer SLCLauncher has been released, and
    installs it when asked: the installer is downloaded from the GitHub
    release, checked against the SHA-256 GitHub publishes for it, and run.
    The check is the same once-a-day request the watcher makes, and shares its
    answer through update.json, so between them it is still made once a day.

    The watcher notices the saved file within a second and reloads it without a
    restart; the new settings take effect the next time the game starts. Keys
    this window does not show -- GamePattern, the *Exe paths and so on -- are
    written back exactly as they were found.

    Drawn in SimpleLootCouncil's palette by the controls in SLCTheme.cs.

    SLCLauncher.exe runs this inside its own process; that is what the Start
    menu shortcut opens. It can equally be run with powershell.exe -STA -File,
    at the cost of a console window behind it.

.PARAMETER InstallDir
    The folder holding the watcher and its config.json. Defaults to where the
    installer puts them; pointing it elsewhere is for trying the window out
    without touching a real install.
#>
[CmdletBinding()]
param(
    [string] $InstallDir = (Join-Path $env:LOCALAPPDATA 'SLCLauncher')
)

$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms, System.Drawing

# The themed controls are compiled into SLCLauncher.exe, so inside it they are
# already loaded. Run any other way, they are compiled from the source beside
# this script -- which takes a second, and is why the exe carries them.
if (-not ('SLCLauncher.Theme.Palette' -as [type])) {
    Add-Type -Path (Join-Path $PSScriptRoot 'SLCTheme.cs') `
             -ReferencedAssemblies System.Windows.Forms, System.Drawing
}

# Without this Windows draws the window at 96 DPI and stretches the bitmap,
# which reads as blurry text on any display scaled above 100%.
$null = [SLCLauncher.Theme.Native]::SetProcessDPIAware()
[System.Windows.Forms.Application]::EnableVisualStyles()

$installDir = $InstallDir
$configPath = Join-Path $installDir 'config.json'

function Show-Message {
    param([string]$Text, [string]$Icon = 'Information')
    $null = [System.Windows.Forms.MessageBox]::Show($Text, 'SLCLauncher', 'OK', $Icon)
}

if (-not (Test-Path (Join-Path $installDir 'SLCWatcher.ps1'))) {
    Show-Message "SLCLauncher is not installed.`n`nRun the SLCLauncher installer first, then open SLCLauncher again." 'Warning'
    exit 1
}

function ConvertTo-Bool {
    # Same reading as the watcher's, so "false" typed into the file by hand
    # shows as unticked here rather than as the non-empty string it is.
    param($Value)
    if ($Value -is [bool]) { return $Value }
    return (@('1', 'true', 'yes', 'on') -contains "$Value".Trim().ToLowerInvariant())
}

# ------------------------------------------------------------ current state --
$config = $null
if (Test-Path $configPath) {
    try {
        $config = Get-Content $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        Show-Message ("config.json could not be read, so these options start from the defaults. " +
                      "Saving will replace it.`n`n$_") 'Warning'
    }
}
if (-not $config) { $config = New-Object PSObject }

function Get-Setting {
    # Missing or empty means the watcher's default, exactly as the watcher reads it.
    param([string]$Name, $Default)
    $p = $config.PSObject.Properties[$Name]
    if ($p -and $null -ne $p.Value -and "$($p.Value)" -ne '') { return $p.Value }
    return $Default
}

# The built-in apps, in the order they are shown: down the left column, then
# down the right.
$builtIns = @(
    @{ Key = 'LaunchArchon';         Label = 'Archon App' },
    @{ Key = 'LaunchWowUp';          Label = 'WowUp' },
    @{ Key = 'LaunchCurseForge';     Label = 'CurseForge' },
    @{ Key = 'LaunchRaiderIO';       Label = 'Raider.IO' },
    @{ Key = 'LaunchWowUtilsBridge'; Label = 'WowUtils Bridge' },
    @{ Key = 'LaunchWowAudit';       Label = 'wowaudit' },
    @{ Key = 'LaunchGuildsOfWow';    Label = 'Guilds of WoW' },
    @{ Key = 'LaunchTSM';            Label = 'TSM Desktop App' }
)

# The versions of the game, each with a tab of its own settings. The same
# table as the watcher's: a version is told apart by the folder under the
# World of Warcraft folder that its executable is in.
$gameVersions = @(
    @{ Key = 'Retail';      Folders = @('_retail_', '_ptr_', '_xptr_', '_beta_') },
    @{ Key = 'Forever';     Folders = @('_forever_') },
    @{ Key = 'MoP';         Folders = @('_classic_', '_classic_ptr_', '_classic_beta_') },
    @{ Key = 'Anniversary'; Folders = @('_anniversary_') }
)

# What each version's tab holds. Saved under Versions in config.json; the
# rest of config.json is shared.
$versionKeys = @($builtIns | ForEach-Object { $_.Key }) + 'QuitWithWow', 'CustomApps', 'TrayApps', 'KeepOpenApps'

function Find-InstalledVersions {
    # The versions installed on this PC: a version's folder with a game in it,
    # under any World of Warcraft folder the Battle.net app has recorded. A
    # folder left behind empty by an uninstall does not count.
    $roots = @()
    foreach ($hive in 'HKLM:\SOFTWARE\WOW6432Node', 'HKLM:\SOFTWARE') {
        Get-ItemProperty "$hive\Microsoft\Windows\CurrentVersion\Uninstall\*" -ErrorAction SilentlyContinue |
            Where-Object { "$($_.UninstallString)" -match '--uid=wow' -and $_.InstallLocation } |
            ForEach-Object { $roots += "$($_.InstallLocation)" }
        $blizzard = Get-ItemProperty "$hive\Blizzard Entertainment\World of Warcraft" -ErrorAction SilentlyContinue
        if ($blizzard -and $blizzard.InstallPath) { $roots += Split-Path "$($blizzard.InstallPath)".TrimEnd('\') -Parent }
    }
    foreach ($pf in ${env:ProgramFiles(x86)}, $env:ProgramFiles) {
        if ($pf) { $roots += Join-Path $pf 'World of Warcraft' }
    }
    $roots = @($roots | ForEach-Object { $_.TrimEnd('\') } | Sort-Object -Unique)

    $found = @()
    foreach ($gv in $gameVersions) {
        :version foreach ($root in $roots) {
            foreach ($folder in $gv.Folders) {
                $dir = Join-Path $root $folder
                if ((Test-Path -LiteralPath $dir) -and
                    (Get-ChildItem -LiteralPath $dir -Filter 'Wow*.exe' -File -ErrorAction SilentlyContinue)) {
                    $found += $gv.Key
                    break version
                }
            }
        }
    }
    return $found
}

$shownVersions = @(Find-InstalledVersions)
# Nothing found -- the game installed somewhere unusual -- still leaves the
# settings for the version most people play.
if ($shownVersions.Count -eq 0) { $shownVersions = @('Retail') }

function Get-VersionSource {
    # Where a version's settings are: its own section of Versions, or for
    # Retail in a config.json from before there were versions, the top level.
    # A version with neither shows the defaults, as the watcher reads it.
    param([string]$Key)
    $all = $config.PSObject.Properties['Versions']
    if ($all -and $all.Value -and $all.Value.PSObject.Properties[$Key]) {
        return $all.Value.PSObject.Properties[$Key].Value
    }
    if ($Key -eq 'Retail') { return $config }
    return $null
}

function Get-VersionSetting {
    param([string]$Version, [string]$Name, $Default)
    $src = Get-VersionSource $Version
    if ($src) {
        $p = $src.PSObject.Properties[$Name]
        if ($p -and $null -ne $p.Value -and "$($p.Value)" -ne '') { return $p.Value }
    }
    return $Default
}

# The installed version, from the one place it is written down.
$currentVersion = '0.0.0'
$vMatch = Select-String -LiteralPath (Join-Path $installDir 'SLCWatcher.ps1') `
                        -Pattern "SLCLauncherVersion\s*=\s*'([^']+)'" | Select-Object -First 1
if ($vMatch) { $currentVersion = $vMatch.Matches[0].Groups[1].Value }

# ------------------------------------------------------------------ window --
$P = [SLCLauncher.Theme.Palette]

# No Windows title bar: the header below is the title bar, with its own
# minimize and close buttons, and the window is dragged by it. The text still
# names the window on the taskbar and in Alt+Tab.
$form = New-Object SLCLauncher.Theme.ThemedWindow
$form.Text            = 'SLCLauncher'
$form.Font            = New-Object System.Drawing.Font('Segoe UI', 9.5)
$form.MaximizeBox     = $false
$form.StartPosition   = 'CenterScreen'
$form.AutoSize        = $true
$form.AutoSizeMode    = 'GrowAndShrink'
$form.ForeColor       = $P::Text

# Fixed sizes are given at 96 DPI and scaled; text sizes itself from the font,
# which is already the right size for the display.
$scale = $form.CreateGraphics().DpiX / 96
function S { param([double]$Px) [int][math]::Round($Px * $scale) }

$pad      = S 18                  # window edge -> content
$cardPad  = S 14                  # card edge -> its contents
# The width every card shares: 640, so the hints wrap to few lines and the
# window stays short, unless something that cannot wrap needs
# more -- the app list with its Keep open and Tray columns, a checkbox's text, the header's
# subtitle beside the version, the footer's status beside its buttons.
$fontColHead = New-Object System.Drawing.Font('Segoe UI Semibold', 8.25)
$measureCheck = {
    param([string]$Text)
    $c = New-Object SLCLauncher.Theme.ThemedCheckBox
    $c.Font = $form.Font
    $c.Text = $Text
    $c.GetPreferredSize([System.Drawing.Size]::Empty).Width
}
$measureText = {
    param([string]$Text, $Font)
    [System.Windows.Forms.TextRenderer]::MeasureText($Text, $Font).Width
}
$checkBoxW = S 17                 # a checkbox's box alone, with no text
$trayColW  = [math]::Max((& $measureText 'Tray' $fontColHead), $checkBoxW) + (S 4)
$keepColW  = [math]::Max((& $measureText 'Keep open' $fontColHead), $checkBoxW) + (S 4)
# The apps sit a little in from the card's edge, so the Apps heading can be
# centred over their boxes without running off the card.
$appsIndent = [math]::Max(0, [int](((& $measureText 'Apps' $fontColHead) - $checkBoxW) / 2) + 1)
$removeW    = S 16                # the same size as a checkbox's box
$customRowH = S 52                # a program of your own: its name, and its path beneath
$appRowH     = S 28               # one app in the scrolling list
$visibleRows = 4                  # how many of them show at once
$innerNeed = @(
    ((S 359) + [int]($trayColW / 2)),
    (& $measureCheck 'Close them all when Anniversary closes'),
    (& $measureCheck 'Check for a new version once a day')
) | Measure-Object -Maximum | ForEach-Object { $_.Maximum }

# The header's subtitle shares its line with the version number, and the
# footer's status with the Cancel and Save buttons.
$smallFont = New-Object System.Drawing.Font('Segoe UI', 8.75)
$probe = New-Object SLCLauncher.Theme.ThemedButton
$probe.Font = $form.Font
$probe.Text = 'Cancel'
$buttonNeed = $probe.GetPreferredSize([System.Drawing.Size]::Empty).Width
$headerNeed = (S 54) + (& $measureText 'Your World of Warcraft tools, started with the game.' $smallFont) +
              (S 16) + (& $measureText "v$currentVersion" $smallFont)
$statusNeed = @('Changes apply the next time WoW starts.', 'The watcher is not running right now.' |
                ForEach-Object { & $measureText $_ $smallFont }) | Measure-Object -Maximum | ForEach-Object { $_.Maximum }
$footerNeed = $statusNeed + (S 8) + 2 * $buttonNeed + (S 8)

$contentW = [int](@((S 640), ($innerNeed + 2 * $cardPad), $headerNeed, $footerNeed) | Measure-Object -Maximum).Maximum
$innerW   = $contentW - 2 * $cardPad
# The Tray column, centred 31 in from the card's right edge, and Keep open's
# just left of it.
$trayX    = $innerW - (S 31) - [int]($trayColW / 2)
$keepX    = $trayX - $keepColW
$top      = S 20                  # room above the title for the window buttons

# The taskbar shows the window's icon, not the file's, so the icon embedded in
# SLCLauncher.exe has to be given to the window as well. The .ico carries
# every size, and Windows picks the one each place needs.
$iconPath = Join-Path $PSScriptRoot 'SLCLauncher.ico'
$appIcon  = $null
if (Test-Path $iconPath) {
    $appIcon   = New-Object System.Drawing.Icon($iconPath)
    $form.Icon = $appIcon
}

$fontTitle   = New-Object System.Drawing.Font('Segoe UI Semibold', 14)
$fontHeading = New-Object System.Drawing.Font('Segoe UI Semibold', 8.25)
$fontSmall   = New-Object System.Drawing.Font('Segoe UI', 8.75)

function New-Label {
    param([string]$Text, $Font = $form.Font, $Color = $P::Text, [int]$Width = 0)
    $l = New-Object System.Windows.Forms.Label
    # GDI, as the themed controls draw, not GDI+: GDI+ spaces a line by its
    # whole length, so "...start it with Retail" and "...with Anniversary"
    # would set the same opening words differently from tab to tab.
    $l.UseCompatibleTextRendering = $false
    $l.Text      = $Text
    $l.Font      = $Font
    $l.ForeColor = $Color
    $l.BackColor = [System.Drawing.Color]::Transparent
    $l.AutoSize  = $true
    if ($Width -gt 0) { $l.MaximumSize = New-Object System.Drawing.Size($Width, 0) }
    return $l
}

function New-Stack {
    # A top-to-bottom column that sizes itself to what is in it.
    param([int]$Padding = 0)
    $f = New-Object System.Windows.Forms.FlowLayoutPanel
    $f.FlowDirection = 'TopDown'
    $f.WrapContents  = $false
    $f.AutoSize      = $true
    $f.AutoSizeMode  = 'GrowAndShrink'
    $f.BackColor     = [System.Drawing.Color]::Transparent
    $f.Padding       = New-Object System.Windows.Forms.Padding($Padding)
    $f.Margin        = New-Object System.Windows.Forms.Padding(0)
    return $f
}

function Add-Section {
    # A tracked-caps heading over a card, as SLC's settings lay out a group.
    # Returns the column inside the card for the section's rows.
    param([string]$Title, $Parent = $body)
    $h = New-Label $Title.ToUpperInvariant() $fontHeading $P::TextFaint
    $h.Margin = New-Object System.Windows.Forms.Padding((S 2), (S 14), 0, (S 6))
    $Parent.Controls.Add($h)

    $card = New-Object SLCLauncher.Theme.Card
    $card.AutoSize     = $true
    $card.AutoSizeMode = 'GrowAndShrink'
    $card.Margin       = New-Object System.Windows.Forms.Padding(0)
    $stack = New-Stack $cardPad
    $stack.MinimumSize = New-Object System.Drawing.Size($contentW, 0)
    $card.Controls.Add($stack)
    $Parent.Controls.Add($card)
    return $stack
}

function New-Check {
    param([string]$Text, [bool]$Checked)
    $c = New-Object SLCLauncher.Theme.ThemedCheckBox
    $c.Text    = $Text
    $c.Checked = $Checked
    $c.Margin  = New-Object System.Windows.Forms.Padding(0, 0, 0, (S 2))
    return $c
}

function New-OptionCheck {
    # A box beside an app, under the Keep open or Tray heading. No text of its
    # own. Greyed out while the app itself is unticked, since it would not
    # start. The app's box holds its option boxes, to grey them.
    param($AppBox, [bool]$Checked, [string]$Tip)
    $t = New-Check '' $Checked
    $t.AutoSize = $false
    $t.Size     = New-Object System.Drawing.Size($checkBoxW, (S 26))
    $t.Enabled  = $AppBox.Checked
    $tips.SetToolTip($t, $Tip)
    if (-not $AppBox.Tag) {
        $AppBox.Tag = New-Object System.Collections.ArrayList
        $AppBox.Add_CheckedChanged({
            param($sender)
            foreach ($o in $sender.Tag) { $o.Enabled = $sender.Checked }
        })
    }
    $null = $AppBox.Tag.Add($t)
    return $t
}

function New-KeepCheck {
    # Leave the app running when the game closes.
    param($AppBox, [bool]$Checked, [string]$AppName)
    New-OptionCheck $AppBox $Checked "Keep $AppName open when the game closes"
}

function New-TrayCheck {
    # Start the app with its window closed to the tray.
    param($AppBox, [bool]$Checked, [string]$AppName)
    New-OptionCheck $AppBox $Checked "Start $AppName with its window closed to the system tray"
}

function New-Hint {
    param([string]$Text)
    $h = New-Label $Text $fontSmall $P::TextFaint $innerW
    $h.Margin = New-Object System.Windows.Forms.Padding(0, (S 6), 0, 0)
    return $h
}

# The window is three bands stacked: header, body, footer. The page is the
# canvas colour itself, not see-through: what shows round it is the window's
# one-pixel edge.
$page = New-Stack
$page.BackColor = $P::Canvas
$form.Controls.Add($page)

# ------------------------------------------------------------------ header --
$tabH   = S 36                   # the strip of version tabs along the header's foot
$header = New-Object SLCLauncher.Theme.HeaderBand
$header.Size   = New-Object System.Drawing.Size(($contentW + 2 * $pad), ($top + (S 80) + $tabH))
$header.Margin = New-Object System.Windows.Forms.Padding(0)
$page.Controls.Add($header)

# Minimize and close, flush with the top right corner as Windows puts them.
$buttonW = S 46; $buttonH = S 30
$closeButton = New-Object SLCLauncher.Theme.CaptionButton
$closeButton.IsClose  = $true
$closeButton.Size     = New-Object System.Drawing.Size($buttonW, $buttonH)
$closeButton.Location = New-Object System.Drawing.Point(($header.Width - $buttonW), 0)
$header.Controls.Add($closeButton)
$minButton = New-Object SLCLauncher.Theme.CaptionButton
$minButton.Size     = New-Object System.Drawing.Size($buttonW, $buttonH)
$minButton.Location = New-Object System.Drawing.Point(($header.Width - 2 * $buttonW), 0)
$header.Controls.Add($minButton)

$titleX = $pad
if ($appIcon) {
    $logo = New-Object System.Windows.Forms.PictureBox
    $logo.Size      = New-Object System.Drawing.Size((S 40), (S 40))
    $logo.Location  = New-Object System.Drawing.Point($pad, ($top + (S 16)))
    $logo.SizeMode  = 'Zoom'
    $logo.BackColor = [System.Drawing.Color]::Transparent
    # The .ico's largest frame is stored as a PNG, which Icon.ToBitmap cannot
    # unpack on the .NET Framework. Read that PNG straight out of the file:
    # a 6-byte header, then 16 bytes per frame giving its size and offset.
    $ico   = [System.IO.File]::ReadAllBytes($iconPath)
    $count = [BitConverter]::ToUInt16($ico, 4)
    $best  = 0; $bestSize = 0; $bestOffset = 0
    for ($i = 0; $i -lt $count; $i++) {
        $e = 6 + 16 * $i
        $dim = if ($ico[$e] -eq 0) { 256 } else { $ico[$e] }
        if ($dim -gt $best) {
            $best = $dim
            $bestSize   = [BitConverter]::ToInt32($ico, $e + 8)
            $bestOffset = [BitConverter]::ToInt32($ico, $e + 12)
        }
    }
    $logo.Image = [System.Drawing.Image]::FromStream(
        (New-Object System.IO.MemoryStream(, [byte[]]$ico[$bestOffset..($bestOffset + $bestSize - 1)])))
    $header.Controls.Add($logo)
    $titleX = $pad + (S 52)
}
$title = New-Label 'SLCLauncher' $fontTitle $P::Text
$title.Location = New-Object System.Drawing.Point($titleX, ($top + (S 12)))
$header.Controls.Add($title)
$subtitle = New-Label 'Your World of Warcraft tools, started with the game.' $fontSmall $P::TextMuted
$subtitle.Location = New-Object System.Drawing.Point(($titleX + (S 2)), ($top + (S 42)))
$header.Controls.Add($subtitle)

# Top right: whether this is the latest version, and the version itself under
# it. Both right-aligned by hand, since their text changes as a check runs.
$updateLabel = New-Label '' $fontSmall $P::TextFaint
$header.Controls.Add($updateLabel)
$versionLabel = New-Label "v$currentVersion" $fontSmall $P::TextFaint
$header.Controls.Add($versionLabel)

function Set-HeaderRight {
    param($Label, [int]$Y)
    $Label.Location = New-Object System.Drawing.Point(($header.Width - $pad - $Label.PreferredWidth), $Y)
}
Set-HeaderRight $versionLabel ($top + (S 42))

# Anywhere on the header drags the window, as a title bar would -- except the
# update line, which is a button whenever there is something to click.
foreach ($c in @($header, $logo, $title, $subtitle, $versionLabel)) {
    if ($c) { [SLCLauncher.Theme.Native]::DragsWindow($c) }
}

# -------------------------------------------------------------------- body --
# The body scrolls between the header and the footer, which stay put. It goes
# into its frame once everything is in it.
$body = New-Stack
$body.Padding = New-Object System.Windows.Forms.Padding($pad, (S 4), $pad, $pad)
$bodyScroll = New-Object SLCLauncher.Theme.ScrollView
$bodyScroll.Margin = New-Object System.Windows.Forms.Padding(0)
$bodyScroll.Step   = S 32
$page.Controls.Add($bodyScroll)

# --------------------------------------------------------- version panels --
# One panel per installed version, holding the three sections that differ
# between them; only the selected tab's panel is shown. Updates, below them,
# is the same whichever tab is open.
$tips = New-Object System.Windows.Forms.ToolTip

$versionsHost = New-Stack
$body.Controls.Add($versionsHost)

# Each version's controls, in one record per tab. Saving reads them back, so
# there is no second copy of any setting to fall out of step.
$versionStates = New-Object System.Collections.ArrayList

function Update-VersionsHeight {
    # Every tab as tall as the tallest, so switching tabs never resizes the
    # window or moves Updates: the window stays put and only the panel changes.
    $tallest = 0
    foreach ($s in $versionStates) {
        $tallest = [math]::Max($tallest, $s.Panel.GetPreferredSize([System.Drawing.Size]::Empty).Height)
    }
    $versionsHost.MinimumSize = New-Object System.Drawing.Size(0, $tallest)
}

function Update-Empty {
    # After a program is added or removed: the "none yet" line, and the
    # height every tab shares.
    param($State)
    $State.Empty.Visible = $State.CustomRows.Count -eq 0
    # As tall as what is in it, up to two programs; any more scroll.
    $State.Frame.Height = if ($State.CustomRows.Count -eq 0) { $State.Empty.Height }
                          else { [math]::Min(2, $State.CustomRows.Count) * $customRowH }
    Update-VersionsHeight
}

function Get-ShortPath {
    # One line, however long the path. The folders in the middle go first,
    # because the drive says where it lives and the file name says what it is:
    # "C:\...\bin\64bit\obs64.exe", not "C:\Program Files\obs-st...".
    param([string]$Path, $Font, [int]$Width)
    $fits = { param($s) [System.Windows.Forms.TextRenderer]::MeasureText($s, $Font).Width -le $Width }
    if (& $fits $Path) { return $Path }
    $parts = $Path.Split('\')
    for ($drop = 1; $drop -lt $parts.Count - 1; $drop++) {
        $keep = $parts.Count - 1 - $drop
        $s = $parts[0] + '\...\' + (($parts[($parts.Count - $keep)..($parts.Count - 1)]) -join '\')
        if ($keep -eq 0) { $s = $parts[0] + '\...\' + $parts[-1] }
        if (& $fits $s) { return $s }
    }
    return '...\' + $parts[-1]
}

function Resolve-Shortcut {
    # A shortcut that only points at a program is stored as the program, which
    # can then be seen running and be closed. Any other stays a shortcut.
    param([string]$Path)
    if ($Path -notmatch '\.lnk$') { return $Path }
    try {
        $link = (New-Object -ComObject WScript.Shell).CreateShortcut($Path)
        if ($link.TargetPath -match '\.exe$' -and -not $link.Arguments -and
            (Test-Path -LiteralPath $link.TargetPath)) { return $link.TargetPath }
    } catch { }
    return $Path
}

function Add-CustomRow {
    # One program of a version's own: its tick box, Keep open box and Tray box,
    # lined up with the apps above, a button to drop it, and its path on a line
    # beneath.
    param($State, [string]$Name, [string]$Path, [bool]$Enabled, [bool]$InTray, [bool]$KeepOpen)

    $row = New-Object System.Windows.Forms.Panel
    $row.Size      = New-Object System.Drawing.Size($innerW, $customRowH)
    $row.Margin    = New-Object System.Windows.Forms.Padding(0)
    $row.BackColor = [System.Drawing.Color]::Transparent

    $box = New-Check $Name $Enabled
    $box.AutoSize = $false
    # A little short of the Keep open column, so a long name, cut off with "...",
    # stops clear of the box.
    $box.Size     = New-Object System.Drawing.Size(($keepX - $appsIndent - (S 10)), (S 26))
    $box.Location = New-Object System.Drawing.Point($appsIndent, 0)
    $tips.SetToolTip($box, $Name)
    $row.Controls.Add($box)

    # The Tray box on the name's line, in the Tray column, and the remove
    # button centred beneath it on the path's line.
    $trayCentre = $trayX + [int]($trayColW / 2)
    $keep = New-KeepCheck $box $KeepOpen $Name
    $keep.Location = New-Object System.Drawing.Point(($keepX + [int](($keepColW - $checkBoxW) / 2)), 0)
    $row.Controls.Add($keep)
    $tray = New-TrayCheck $box $InTray $Name
    $tray.Location = New-Object System.Drawing.Point(($trayCentre - [int]($checkBoxW / 2)), 0)
    $row.Controls.Add($tray)

    # As the watcher treats it. Only a program can go to the tray, so anything
    # else starts minimised instead. A file that is not a script either is
    # opened by another program, which is never closed: Keep open is not a choice.
    if ($Path -notmatch '\.(exe|com)$') {
        $tips.SetToolTip($tray, "Start $Name minimised")
        if ($Path -notmatch '\.(vbs|vbe|js|jse|wsf|ps1|bat|cmd)$') {
            $box.Tag.Remove($keep)
            $keep.Checked = $true
            $keep.Enabled = $false
        }
    }

    # Under the name, a little below it, where the name's text starts.
    $pathX = $appsIndent + (S 25)
    $pathW = $keepX - $pathX - (S 8)
    $pathLabel = New-Object System.Windows.Forms.Label
    $pathLabel.UseCompatibleTextRendering = $false   # as New-Label, and as Get-ShortPath measures
    $pathLabel.Text      = Get-ShortPath $Path $fontSmall $pathW
    $pathLabel.Font      = $fontSmall
    $pathLabel.ForeColor = $P::TextMuted
    $pathLabel.BackColor = [System.Drawing.Color]::Transparent
    $pathLabel.AutoSize  = $false
    $pathLabel.TextAlign = 'MiddleLeft'
    $pathLabel.Location  = New-Object System.Drawing.Point($pathX, (S 30))
    $pathLabel.Size      = New-Object System.Drawing.Size($pathW, (S 18))
    $tips.SetToolTip($pathLabel, $Path)
    $row.Controls.Add($pathLabel)

    $remove = New-Object SLCLauncher.Theme.ThemedButton
    $remove.Text     = [string][char]0x00D7   # a multiplication sign; Segoe UI has it, so no emoji fallback
    $remove.Cross    = $true              # drawn, so it sits dead centre; the text stays for screen readers
    $remove.AutoSize = $false
    $remove.Size     = New-Object System.Drawing.Size($removeW, $removeW)
    # Centred on the path's line.
    $remove.Location = New-Object System.Drawing.Point(($trayCentre - [int]($removeW / 2)),
                                                       ($pathLabel.Top + [int](($pathLabel.Height - $removeW) / 2)))
    $tips.SetToolTip($remove, "Remove $Name")
    $row.Controls.Add($remove)

    # The entry rides on the button rather than in a closure: a closure would
    # cut the handler off from the functions it calls.
    $entry = @{ Name = $Name; Path = $Path; Box = $box; Keep = $keep; Tray = $tray; Row = $row; State = $State }
    $remove.Tag = $entry
    $remove.Add_Click({
        param($sender)
        $s = $sender.Tag.State
        $s.Rows.Controls.Remove($sender.Tag.Row)
        $s.CustomRows.Remove($sender.Tag)
        Update-Empty $s
    })

    $State.Rows.Controls.Add($row)
    $null = $State.CustomRows.Add($entry)
    Update-Empty $State
    return $entry
}

function New-VersionPanel {
    param([string]$Version)

    $panel = New-Stack
    $panel.Visible = $false
    $versionsHost.Controls.Add($panel)
    $state = @{ Key = $Version; Panel = $panel; ScrollTop = 0; AppBoxes = @{}; KeepBoxes = @{}; TrayBoxes = @{}
                CustomRows = (New-Object System.Collections.ArrayList) }

    # --------------------------------------------------- the built-in apps --
    $apps = Add-Section 'Start with World of Warcraft' $panel

    # One column of apps, each with its Keep open and Tray boxes beside it,
    # under Apps, Keep open and Tray headings. The headings stay put; the apps scroll beneath them,
    # $visibleRows at a time, with SLC's scrollbar.
    $newColumns = {
        param([int]$Rows)
        $g = New-Object System.Windows.Forms.TableLayoutPanel
        $g.ColumnCount  = 3
        $g.RowCount     = $Rows
        $g.AutoSize     = $true
        $g.AutoSizeMode = 'GrowAndShrink'
        $g.BackColor    = [System.Drawing.Color]::Transparent
        $g.Margin       = New-Object System.Windows.Forms.Padding(0)
        foreach ($w in @($keepX, $keepColW, $trayColW)) {
            $null = $g.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Absolute', $w)))
        }
        $g
    }
    $grid = & $newColumns 1
    $apps.Controls.Add($grid)

    $list = & $newColumns $builtIns.Count
    for ($i = 0; $i -lt $builtIns.Count; $i++) {
        $null = $list.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', $appRowH)))
    }
    $scroller = New-Object SLCLauncher.Theme.ScrollView
    $scroller.Size   = New-Object System.Drawing.Size($innerW, ($visibleRows * $appRowH))
    $scroller.Margin = New-Object System.Windows.Forms.Padding(0)
    $scroller.Step   = $appRowH
    $apps.Controls.Add($scroller)

    # Each heading centred over the boxes below it, with a line's worth of
    # space between it and the first of them.
    $headH = [System.Windows.Forms.TextRenderer]::MeasureText('Apps', $fontColHead).Height
    $headW = [System.Windows.Forms.TextRenderer]::MeasureText('Apps', $fontColHead).Width
    $appsHead = New-Label 'Apps' $fontColHead $P::TextMuted
    $appsHead.AutoSize  = $false
    $appsHead.Size      = New-Object System.Drawing.Size($headW, $headH)
    $appsHead.Margin    = New-Object System.Windows.Forms.Padding(
        [math]::Max(0, $appsIndent + [int](($checkBoxW - $headW) / 2)), 0, 0, ($headH + (S 4)))
    $grid.Controls.Add($appsHead, 0, 0)
    $keepHead = New-Label 'Keep open' $fontColHead $P::TextMuted
    $keepHead.AutoSize  = $false
    $keepHead.Size      = New-Object System.Drawing.Size($keepColW, $headH)
    $keepHead.TextAlign = 'TopCenter'
    $keepHead.Margin    = New-Object System.Windows.Forms.Padding(0, 0, 0, ($headH + (S 4)))
    $tips.SetToolTip($keepHead, "Left running when $Version closes")
    $grid.Controls.Add($keepHead, 1, 0)
    $trayHead = New-Label 'Tray' $fontColHead $P::TextMuted
    $trayHead.AutoSize  = $false
    $trayHead.Size      = New-Object System.Drawing.Size($trayColW, $headH)
    $trayHead.TextAlign = 'TopCenter'
    $trayHead.Margin    = New-Object System.Windows.Forms.Padding(0, 0, 0, ($headH + (S 4)))
    $grid.Controls.Add($trayHead, 2, 0)

    $trayApps = @(Get-VersionSetting $Version 'TrayApps' @())
    $keepApps = @(Get-VersionSetting $Version 'KeepOpenApps' @())
    for ($i = 0; $i -lt $builtIns.Count; $i++) {
        $b = $builtIns[$i]
        # Defaults as the watcher's: Retail starts everything, a version new
        # to SLCLauncher starts nothing until it is ticked here.
        $box = New-Check $b.Label (ConvertTo-Bool (Get-VersionSetting $Version $b.Key ($Version -eq 'Retail')))
        $box.Margin = New-Object System.Windows.Forms.Padding($appsIndent, 0, 0, 0)
        $box.Anchor = 'Left'                 # centred on its row's height
        $list.Controls.Add($box, 0, $i)
        $state.AppBoxes[$b.Key] = $box
        $keep = New-KeepCheck $box ($keepApps -contains $b.Key) $b.Label
        $keep.Anchor = 'None'                # centred in its column, under the heading
        $list.Controls.Add($keep, 1, $i)
        $state.KeepBoxes[$b.Key] = $keep
        $tray = New-TrayCheck $box ($trayApps -contains $b.Key) $b.Label
        $tray.Anchor = 'None'                # centred in its column, under the heading
        $list.Controls.Add($tray, 2, $i)
        $state.TrayBoxes[$b.Key] = $tray
    }
    # Its size settled before it goes in, so the scrollbar knows the range.
    $list.PerformLayout()
    $list.Size = $list.GetPreferredSize([System.Drawing.Size]::Empty)
    $scroller.SetContent($list)
    $apps.Controls.Add((New-Hint ("Started when $Version starts. Anything ticked that is not installed is skipped. " +
        'Keep open leaves an app running when the game closes. ' +
        'Tray closes the app''s window as soon as it opens, so it waits in the tray instead of covering ' +
        'your screen; an app with no tray icon is started again and left open.')))

    # -------------------------------------------------- your own programs ---
    $own = Add-Section 'Your own programs' $panel

    # Two programs show at once; the rest scroll, as the apps above do. With
    # none, the frame is only as tall as the line saying so (Update-Empty).
    $state.Rows  = New-Stack
    $state.Frame = New-Object SLCLauncher.Theme.ScrollView
    $state.Frame.Size   = New-Object System.Drawing.Size($innerW, (S 24))
    $state.Frame.Margin = New-Object System.Windows.Forms.Padding(0)
    $state.Frame.Step   = [int]($customRowH / 2)
    $state.Frame.SetContent($state.Rows)
    $own.Controls.Add($state.Frame)
    $state.Empty = New-Label "None yet. Add any program or script to start it with $Version." $form.Font $P::TextMuted
    $state.Empty.AutoSize  = $false
    $state.Empty.Size      = New-Object System.Drawing.Size($innerW, (S 24))
    $state.Empty.TextAlign = 'MiddleLeft'
    $state.Empty.Margin    = New-Object System.Windows.Forms.Padding(0)
    $state.Rows.Controls.Add($state.Empty)

    foreach ($a in @(Get-VersionSetting $Version 'CustomApps' @())) {
        if ($null -eq $a -or -not "$($a.Path)".Trim()) { continue }
        $path = "$($a.Path)".Trim()
        $name = "$($a.Name)".Trim()
        if (-not $name) { $name = [System.IO.Path]::GetFileNameWithoutExtension($path) }
        $enabled = ($null -eq $a.Enabled) -or (ConvertTo-Bool $a.Enabled)
        $null = Add-CustomRow $state $name $path $enabled (ConvertTo-Bool $a.InTray) (ConvertTo-Bool $a.KeepOpen)
    }

    $addButton = New-Object SLCLauncher.Theme.ThemedButton
    $addButton.Text   = 'Add program...'
    $addButton.Margin = New-Object System.Windows.Forms.Padding(0, (S 8), 0, 0)
    $addButton.Tag    = $state
    $own.Controls.Add($addButton)

    $own.Controls.Add((New-Hint ('Ticked programs start with WoW unless they are already running. ' +
        'Pick the program itself, not a launcher or updater that starts it. Scripts and other files ' +
        'work too.')))

    $addButton.Add_Click({
        param($sender)
        $s = $sender.Tag
        $dialog = New-Object System.Windows.Forms.OpenFileDialog
        $dialog.Title  = "Choose a program or file to start with $($s.Key)"
        $dialog.Filter = 'All files (*.*)|*.*'
        # A shortcut is taken as it is, so that one with arguments keeps them.
        $dialog.DereferenceLinks = $false
        $dialog.InitialDirectory = $env:ProgramFiles
        if ($dialog.ShowDialog($form) -ne 'OK') { return }
        $path = Resolve-Shortcut $dialog.FileName

        foreach ($existing in $s.CustomRows) {
            if ($existing.Path -eq $path) {
                $existing.Box.Checked = $true
                $existing.Box.Focus()
                $s.Frame.ScrollIntoView($existing.Row)
                return
            }
        }

        # The name the program gives itself reads better than its file name:
        # "Microsoft Edge" rather than "msedge".
        $name = $null
        try { $name = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($path).FileDescription } catch { }
        if (-not "$name".Trim()) { $name = [System.IO.Path]::GetFileNameWithoutExtension($path) }

        $entry = Add-CustomRow $s "$name".Trim() $path $true $false $false
        $s.Frame.ScrollIntoView($entry.Row)
    })

    # ------------------------------------------------------ close with WoW --
    $closing = Add-Section 'When WoW closes' $panel
    $state.QuitBox = New-Check "Close them all when $Version closes" `
                               (ConvertTo-Bool (Get-VersionSetting $Version 'QuitWithWow' $false))
    $closing.Controls.Add($state.QuitBox)
    $closing.Controls.Add((New-Hint ('Each app is asked to close first. Anything still running a few seconds ' +
        'later - an app that hides in the tray instead - is stopped. Apps another version still running ' +
        'uses are left open, as are those ticked Keep open above, and programs and scripts of your own are closed only if ' +
        'SLCLauncher started them.')))

    $null = $versionStates.Add($state)
}

foreach ($v in $shownVersions) { New-VersionPanel $v }

# ------------------------------------------------------------- the tabs --
# Along the foot of the header, one per installed version.
$fontTab = New-Object System.Drawing.Font('Segoe UI Semibold', 9.5)
$tabX = $pad - (S 6)
foreach ($state in $versionStates) {
    $tab = New-Object SLCLauncher.Theme.TabButton
    $tab.Text = $state.Key
    $tab.Font = $fontTab
    $w = $tab.GetPreferredSize([System.Drawing.Size]::Empty).Width
    $tab.Size     = New-Object System.Drawing.Size($w, ($tabH - 1))
    $tab.Location = New-Object System.Drawing.Point($tabX, ($header.Height - $tabH))
    $tab.Tag      = $state.Key
    $header.Controls.Add($tab)
    $state.Tab = $tab
    $tabX += $w
    $tab.Add_Click({ param($sender) Select-Version $sender.Tag })
}

function Select-Version {
    param([string]$Key)
    # The new panel is shown before the old is hidden, and nothing is drawn
    # until both are done, so no in-between layout ever reaches the screen.
    $frozen = $body.IsHandleCreated
    if ($frozen) { [SLCLauncher.Theme.Native]::Freeze($body) }
    # Each tab keeps its own place on the page, and starts at the top. The old
    # one's is noted first: hiding its panel can move the focus, and so the page.
    foreach ($s in $versionStates) {
        if ($s.Tab.Selected) { $s.ScrollTop = $bodyScroll.Position }
    }
    $versionsHost.SuspendLayout()
    foreach ($s in $versionStates) {
        if ($s.Key -eq $Key) { $s.Panel.Visible = $true }
    }
    foreach ($s in $versionStates) {
        $on = $s.Key -eq $Key
        if (-not $on) { $s.Panel.Visible = $false }
        $s.Tab.Selected = $on
    }
    $versionsHost.ResumeLayout($true)
    foreach ($s in $versionStates) {
        if ($s.Key -eq $Key) { $bodyScroll.Position = $s.ScrollTop }
    }
    if ($frozen) { [SLCLauncher.Theme.Native]::Thaw($body) }
}
Update-VersionsHeight
Select-Version $versionStates[0].Key

# ----------------------------------------------------------------- updates --
$updates = Add-Section 'Updates'
$updateBox = New-Check 'Check for a new version once a day' (ConvertTo-Bool (Get-Setting 'CheckForUpdates' $true))
$updates.Controls.Add($updateBox)
$updates.Controls.Add((New-Hint ('Asks GitHub for the number of the latest release, and shows a notification ' +
    'when there is a newer one. Nothing about you or your settings is sent.')))

# The frame stops where the Updates heading starts, so that section is wholly
# below the fold until scrolled to -- and shorter still on a screen with no room
# for that. The window so never outgrows the screen, or changes size.
$workArea = [System.Windows.Forms.Screen]::FromPoint([System.Windows.Forms.Cursor]::Position).WorkingArea
$bodyW    = $contentW + 2 * $pad
$foldH    = $body.Padding.Top + $versionsHost.MinimumSize.Height + (S 14)   # 14: the heading's top margin
$roomH    = $workArea.Height - $header.Height - (S 60) - (S 24)             # 60: the footer
$body.PerformLayout()
$body.Size = $body.GetPreferredSize([System.Drawing.Size]::Empty)
# A little narrower than the window, so the scrollbar stands clear of its edge.
$bodyScroll.Size = New-Object System.Drawing.Size(($bodyW - (S 4)), [math]::Min($foldH, $roomH))
$bodyScroll.SetContent($body)

# ------------------------------------------------------------------ footer --
$footer = New-Object SLCLauncher.Theme.FooterBand
$footer.Size   = New-Object System.Drawing.Size(($contentW + 2 * $pad), (S 60))
$footer.Margin = New-Object System.Windows.Forms.Padding(0)
$page.Controls.Add($footer)

$cancelButton = New-Object SLCLauncher.Theme.ThemedButton
$cancelButton.Text         = 'Cancel'
$cancelButton.DialogResult = 'Cancel'
$footer.Controls.Add($cancelButton)

$saveButton = New-Object SLCLauncher.Theme.ThemedButton
$saveButton.Text    = 'Save'
$saveButton.Primary = $true
$footer.Controls.Add($saveButton)

# Right-aligned by hand: the buttons size themselves to their text, so their
# positions are known only once they exist.
$cancelSize = $cancelButton.GetPreferredSize([System.Drawing.Size]::Empty)
$saveSize   = $saveButton.GetPreferredSize([System.Drawing.Size]::Empty)
$saveSize   = New-Object System.Drawing.Size([math]::Max($saveSize.Width, $cancelSize.Width), $saveSize.Height)
$buttonY    = [int](($footer.Height - $saveSize.Height) / 2)
$saveButton.AutoSize   = $false
$saveButton.Size       = $saveSize
$saveButton.Location   = New-Object System.Drawing.Point(($footer.Width - $pad - $saveSize.Width), $buttonY)
$cancelButton.AutoSize = $false
$cancelButton.Size     = $saveSize
$cancelButton.Location = New-Object System.Drawing.Point(($saveButton.Left - (S 8) - $saveSize.Width), $buttonY)

# The same check ViewLog.cmd makes.
$watcher = Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
           Where-Object { $_.CommandLine -like '*SLCWatcher.ps1*' } |
           Select-Object -First 1
if ($watcher) {
    $status = New-Label 'Changes apply the next time WoW starts.' $fontSmall $P::TextMuted
} else {
    $status = New-Label 'The watcher is not running right now.' $fontSmall $P::Bad
}
$status.Location = New-Object System.Drawing.Point($pad, [int](($footer.Height - $status.PreferredHeight) / 2))
$footer.Controls.Add($status)

$form.AcceptButton = $saveButton
$form.CancelButton = $cancelButton

function Set-Setting {
    param([string]$Name, $Value)
    $config | Add-Member -NotePropertyName $Name -NotePropertyValue $Value -Force
}

$saveButton.Add_Click({
    Set-Setting 'CheckForUpdates' $updateBox.Checked

    # Versions not installed here keep whatever was saved for them.
    $versions = [ordered]@{}
    $saved = $config.PSObject.Properties['Versions']
    if ($saved -and $saved.Value) {
        foreach ($p in $saved.Value.PSObject.Properties) { $versions[$p.Name] = $p.Value }
    }
    # Retail's settings from before there were versions, at the top level, move
    # into its section -- even when it has no tab here, so nothing is lost.
    if (-not $versions.Contains('Retail')) {
        $legacy = [ordered]@{}
        foreach ($k in $versionKeys) {
            $p = $config.PSObject.Properties[$k]
            if ($p) { $legacy[$k] = $p.Value }
        }
        if ($legacy.Count) { $versions['Retail'] = [pscustomobject]$legacy }
    }
    foreach ($k in $versionKeys) { $config.PSObject.Properties.Remove($k) }

    foreach ($s in $versionStates) {
        $v = [ordered]@{}
        foreach ($b in $builtIns) { $v[$b.Key] = $s.AppBoxes[$b.Key].Checked }
        $v.TrayApps = @($builtIns | Where-Object { $s.TrayBoxes[$_.Key].Checked } | ForEach-Object { $_.Key })
        $v.KeepOpenApps = @($builtIns | Where-Object { $s.KeepBoxes[$_.Key].Checked } | ForEach-Object { $_.Key })
        $v.QuitWithWow = $s.QuitBox.Checked
        $custom = @()
        foreach ($entry in $s.CustomRows) {
            $custom += [pscustomobject][ordered]@{
                Name    = $entry.Name
                Path    = $entry.Path
                Enabled = $entry.Box.Checked
                InTray  = $entry.Tray.Checked
                KeepOpen = $entry.Keep.Checked
            }
        }
        $v.CustomApps = $custom
        $versions[$s.Key] = [pscustomobject]$v
    }
    Set-Setting 'Versions' ([pscustomobject]$versions)

    # Written beside the real file and then moved over it, so the watcher --
    # which rereads the file the moment it changes -- never sees half of it.
    $json = ConvertTo-Json -InputObject $config -Depth 8
    $temp = "$configPath.saving"
    try {
        [System.IO.File]::WriteAllText($temp, $json, (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $temp -Destination $configPath -Force
    } catch {
        Show-Message "Your settings could not be saved.`n`n$_" 'Error'
        return
    }
    $form.DialogResult = 'OK'
})

# ----------------------------------------------------------------- updates --
# The same request the watcher makes, to the same address, sharing its answer
# through update.json: a check either of them made in the last day stands.
# Requests run asynchronously and a timer looks in on them, so the window never
# waits on the network; everything below runs on the window's own thread.
$releaseApi      = 'https://api.github.com/repos/Laxxzz/SLCLauncher/releases/latest'
$updateStatePath = Join-Path $installDir 'update.json'

# One record the handlers change in place: a handler that assigned to a plain
# variable would only make its own copy.
$upd = @{
    Action  = $null   # what clicking the header line does: 'check', 'install' or nothing
    Release = $null   # the release as GitHub last described it
    Job     = $null   # the request in flight: Client, Task, Deadline, Kind
    InstallWhenChecked = $false
}

function Read-UpdateState {
    $s = $null
    if (Test-Path -LiteralPath $updateStatePath) {
        try { $s = Get-Content -LiteralPath $updateStatePath -Raw | ConvertFrom-Json } catch { }
    }
    if (-not $s) { $s = New-Object PSObject }
    foreach ($k in 'LastCheck', 'LatestVersion', 'ReleaseUrl', 'NotifiedVersion') {
        if (-not $s.PSObject.Properties[$k]) { $s | Add-Member -NotePropertyName $k -NotePropertyValue '' }
    }
    return $s
}

function Write-UpdateState {
    param($State)
    try {
        $temp = "$updateStatePath.saving"
        [System.IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $State),
                                       (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $temp -Destination $updateStatePath -Force
    } catch { }
}

function Test-Newer {
    param([string]$Latest)
    $v = $null; $mine = $null
    if (-not [version]::TryParse($Latest, [ref]$v)) { return $false }
    if (-not [version]::TryParse($currentVersion, [ref]$mine)) { return $true }
    return $v -gt $mine
}

function Set-UpdateStatus {
    param([string]$Text, $Color, [string]$Action, [string]$Tip)
    $updateLabel.Text      = $Text
    $updateLabel.ForeColor = $Color
    $updateLabel.Cursor    = if ($Action) { [System.Windows.Forms.Cursors]::Hand } else { [System.Windows.Forms.Cursors]::Default }
    $upd.Action = $Action
    $tips.SetToolTip($updateLabel, $Tip)
    Set-HeaderRight $updateLabel ($top + (S 18))
}

function Show-Latest {
    # The header for a known latest version. Seeing it here counts as being
    # told, so the watcher does not announce the same version again.
    param($State)
    if (Test-Newer $State.LatestVersion) {
        Set-UpdateStatus 'Update available' $P::Notice 'install' `
            "SLCLauncher $($State.LatestVersion) is out. Click to install it - your settings are kept."
        if ($State.NotifiedVersion -ne $State.LatestVersion) {
            $State.NotifiedVersion = $State.LatestVersion
            Write-UpdateState $State
        }
    } else {
        Set-UpdateStatus 'Up to date' $P::Accent 'check' 'This is the latest version. Click to check again.'
    }
}

function Start-Request {
    param([string]$Kind, [string]$Url, [string]$File, [int]$Seconds)
    [Net.ServicePointManager]::SecurityProtocol =
        [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $client = New-Object System.Net.WebClient
    $client.Headers['User-Agent'] = "SLCLauncher/$currentVersion"
    if ($Kind -eq 'check') {
        $client.Headers['Accept'] = 'application/vnd.github+json'
        $task = $client.DownloadStringTaskAsync($Url)
    } else {
        $task = $client.DownloadFileTaskAsync($Url, $File)
    }
    $upd.Job = @{ Kind = $Kind; Client = $client; Task = $task; File = $File
                  Deadline = (Get-Date).AddSeconds($Seconds) }
    $pollTimer.Start()
}

function Start-UpdateCheck {
    if ($upd.Job) { return }
    Set-UpdateStatus 'Checking for updates...' $P::TextFaint $null ''
    try {
        Start-Request 'check' $releaseApi $null 20
    } catch {
        Set-UpdateStatus 'Could not check for updates' $P::TextFaint 'check' "$_`nClick to try again."
    }
}

function Complete-UpdateCheck {
    param($Job)
    $failed = $Job.Task.IsFaulted -or $Job.Task.IsCanceled
    $release = $null
    if (-not $failed) {
        try { $release = $Job.Task.Result | ConvertFrom-Json } catch { $failed = $true }
    }
    if ($failed -or -not $release.tag_name) {
        $why = if ($Job.Task.Exception) { $Job.Task.Exception.GetBaseException().Message } else { 'No answer from GitHub.' }
        Set-UpdateStatus 'Could not check for updates' $P::TextFaint 'check' "$why`nClick to try again."
        $upd.InstallWhenChecked = $false
        return
    }
    $upd.Release = $release
    $state = Read-UpdateState
    $state.LastCheck     = (Get-Date).ToUniversalTime().ToString('o')
    $state.LatestVersion = "$($release.tag_name)" -replace '^[vV]', ''
    $state.ReleaseUrl    = "$($release.html_url)"
    Write-UpdateState $state
    Show-Latest $state

    if ($upd.InstallWhenChecked) {
        $upd.InstallWhenChecked = $false
        if (Test-Newer $state.LatestVersion) { Invoke-Update }
    }
}

function Invoke-Update {
    # Installing needs the release's files and their checksums, which only a
    # fresh answer from GitHub has; a day-old note in update.json does not.
    if (-not $upd.Release) {
        $upd.InstallWhenChecked = $true
        Start-UpdateCheck
        return
    }
    $latest = "$($upd.Release.tag_name)" -replace '^[vV]', ''
    $answer = [System.Windows.Forms.MessageBox]::Show($form,
        ("SLCLauncher $latest is available. You have $currentVersion.`n`n" +
         "Yes - download and install it now. Your settings are kept.`n" +
         "No - read what is new on GitHub first.`n`n" +
         "This window closes while it installs; changes not yet saved are lost."),
        'SLCLauncher', 'YesNoCancel', 'Information')
    if ($answer -eq 'No') { Start-Process "$($upd.Release.html_url)"; return }
    if ($answer -ne 'Yes') { return }

    $asset = @($upd.Release.assets | Where-Object { "$($_.name)" -match '^SLCLauncher-Setup-.+\.exe$' })[0]
    if (-not $asset -or "$($asset.digest)" -notmatch '^sha256:[0-9a-fA-F]{64}$') {
        # Never run an installer there is nothing to check against.
        Show-Message ("This release has no installer with a published checksum, so it cannot be " +
                      "installed from here. Its GitHub page will open instead.") 'Warning'
        Start-Process "$($upd.Release.html_url)"
        return
    }

    $dir = Join-Path ([System.IO.Path]::GetTempPath()) 'SLCLauncher-update'
    $file = Join-Path $dir $asset.name
    try {
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
        $upd.Asset = $asset
        Set-UpdateStatus 'Downloading update...' $P::TextFaint $null ''
        Start-Request 'download' "$($asset.browser_download_url)" $file 600
    } catch {
        Show-Message "The update could not be downloaded.`n`n$_" 'Error'
        Show-Latest (Read-UpdateState)
    }
}

function Complete-Download {
    param($Job)
    $asset = $upd.Asset
    if ($Job.Task.IsFaulted -or $Job.Task.IsCanceled) {
        $why = if ($Job.Task.Exception) { $Job.Task.Exception.GetBaseException().Message } else { 'The download was stopped.' }
        Remove-Item -LiteralPath $Job.File -Force -ErrorAction SilentlyContinue
        Show-Message "The update could not be downloaded.`n`n$why" 'Error'
        Show-Latest (Read-UpdateState)
        return
    }

    $want = ("$($asset.digest)" -replace '^sha256:', '').ToLowerInvariant()
    $got  = (Get-FileHash -LiteralPath $Job.File -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($got -ne $want) {
        Remove-Item -LiteralPath $Job.File -Force -ErrorAction SilentlyContinue
        Show-Message ("The downloaded installer does not match the checksum GitHub publishes for it, " +
                      "so it has been deleted and not run.`n`nTry again later, or download it from the " +
                      "release page yourself.") 'Error'
        Show-Latest (Read-UpdateState)
        return
    }

    # The installer stops the watcher, closes this window, replaces the old
    # version and keeps config.json; /RELAUNCH opens the settings again after.
    Set-UpdateStatus 'Installing...' $P::TextFaint $null ''
    try {
        Start-Process -FilePath $Job.File -ArgumentList '/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/RELAUNCH'
    } catch {
        Show-Message "The installer could not be started.`n`n$_" 'Error'
        Show-Latest (Read-UpdateState)
        return
    }
    $form.DialogResult = 'Cancel'
}

$pollTimer = New-Object System.Windows.Forms.Timer
$pollTimer.Interval = 200
$pollTimer.Add_Tick({
    $job = $upd.Job
    if (-not $job) { $pollTimer.Stop(); return }

    if (-not $job.Task.IsCompleted) {
        if ((Get-Date) -gt $job.Deadline) {
            $job.Client.CancelAsync()   # completes the task as cancelled; handled next tick
            $job.Deadline = [datetime]::MaxValue
        } elseif ($job.Kind -eq 'download' -and $upd.Asset.size -gt 0) {
            $have = (Get-Item -LiteralPath $job.File -ErrorAction SilentlyContinue).Length
            if ($have) {
                $pct = [math]::Min(99, [int](100 * $have / $upd.Asset.size))
                Set-UpdateStatus "Downloading update... $pct%" $P::TextFaint $null ''
            }
        }
        return
    }

    $pollTimer.Stop()
    $upd.Job = $null
    $job.Client.Dispose()
    if ($job.Kind -eq 'check') { Complete-UpdateCheck $job } else { Complete-Download $job }
})

$updateLabel.Add_Click({
    switch ($upd.Action) {
        'check'   { Start-UpdateCheck }
        'install' { Invoke-Update }
    }
})

$form.Add_FormClosed({
    $pollTimer.Stop()
    if ($upd.Job) { try { $upd.Job.Client.CancelAsync() } catch { } }
})

# What the header says on opening: a check made in the last day stands, by
# this window or the watcher; otherwise a new one is made now -- unless checks
# are switched off, when the line just offers one.
function Initialize-UpdateStatus {
    $state = Read-UpdateState
    $fresh = $false
    if ($state.LastCheck -and $state.LatestVersion) {
        try {
            $last = [datetime]::Parse($state.LastCheck, $null, 'RoundtripKind').ToLocalTime()
            $fresh = ((Get-Date) - $last).TotalHours -lt 24
        } catch { }
    }
    if ($fresh) {
        Show-Latest $state
    } elseif (ConvertTo-Bool (Get-Setting 'CheckForUpdates' $true)) {
        Start-UpdateCheck
    } else {
        Set-UpdateStatus 'Check for updates' $P::TextFaint 'check' 'Click to ask GitHub for the latest version.'
    }
}

# Nothing is focused to begin with, rather than the first tick box wearing a
# focus edge before anyone has touched the keyboard.
$form.Add_Shown({
    $form.ActiveControl = $null
    Initialize-UpdateStatus
})

$null = $form.ShowDialog()
