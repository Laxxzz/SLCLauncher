<#
.SYNOPSIS
    The SLCLauncher watcher: starts your World of Warcraft tools -- Archon,
    WowUp, CurseForge, Raider.IO, WowUtils Bridge, wowaudit, the Guilds of WoW
    app, the TSM app and programs of your own -- when the game launches, and
    can close them again when it exits.

.DESCRIPTION
    None of these apps can start themselves with the game. The addon managers
    and the others have no such setting at all, and Archon's "launch with game"
    only opens the window of an already-running instance -- there is no
    resident component to cold-start it. This watcher fills that gap: it polls
    for the WoW process and starts the chosen apps when it appears.

    Each is launched only if it is chosen, installed and not already running;
    one that is not installed is simply skipped. Any other program, script or
    file can be added by path, through the settings app or the CustomApps key.

    Each version of the game -- Retail, Forever, MoP Classic, Anniversary --
    has its own choice of apps and programs and its own quit setting, under
    Versions in config.json, and is told apart by the folder its executable
    runs from.

    This is the part that runs in the background, with no window and no tray
    icon, started at logon by the scheduled task. It is not what you open to
    change settings -- that is SLCLauncher.exe.

    Settings are read from config.json next to this script, if present, and
    re-read whenever that file changes -- the settings app relies on this, so
    saving there needs no restart. Command-line parameters override config.json,
    which overrides the defaults.

    Once a day, and never while the game is running, it asks GitHub whether a
    newer SLCLauncher has been released, and if so shows one Windows
    notification for that version. CheckForUpdates = false in config.json
    turns that off; nothing else is ever sent anywhere.

.PARAMETER ArchonExe
    Full path to "Archon App.exe". Auto-detected if omitted.

.PARAMETER WowUpExe
    Full path to "WowUp-CF.exe" or "WowUp.exe". Auto-detected if omitted.

.PARAMETER CurseForgeExe
    Full path to "CurseForge.exe". Auto-detected if omitted.

.PARAMETER RaiderIOExe
    Full path to "RaiderIO.exe". Auto-detected if omitted.

.PARAMETER WowUtilsBridgeExe
    Full path to "WowUtils.Bridge.App.exe". Auto-detected if omitted.

.PARAMETER WowAuditExe
    Full path to "wowaudit.exe". Auto-detected if omitted.

.PARAMETER GuildsOfWowExe
    Full path to the Guilds of WoW app. Auto-detected if omitted, including
    the Microsoft Store copy, which has no path of its own to give here.

.PARAMETER TSMExe
    Full path to "TSMApplication.exe". Auto-detected if omitted.

.PARAMETER NoArchon
    Never start the Archon App, even when it is installed.

.PARAMETER NoWowUp
    Never start WowUp, even when it is installed.

.PARAMETER NoCurseForge
    Never start CurseForge, even when it is installed.

.PARAMETER NoRaiderIO
    Never start the Raider.IO client, even when it is installed.

.PARAMETER NoWowUtilsBridge
    Never start WowUtils Bridge, even when it is installed.

.PARAMETER NoWowAudit
    Never start the wowaudit client, even when it is installed.

.PARAMETER NoGuildsOfWow
    Never start the Guilds of WoW app, even when it is installed.

.PARAMETER NoTSM
    Never start the TSM desktop app, even when it is installed.

.PARAMETER GamePattern
    Regex matched against process names (no .exe). Default covers retail,
    Classic, PTR and beta.

.PARAMETER PollSeconds
    Seconds between checks. Default 1.

.PARAMETER LaunchDelaySeconds
    Seconds to wait after spotting the game before starting the apps. Default 3.
    Set to 0 to launch immediately.

.PARAMETER QuitWithWow
    Also close the apps when WoW exits, for every version of the game.

.PARAMETER QuitGraceSeconds
    With QuitWithWow, how long to let an app close on its own before stopping
    it. Default 5. Set to 0 to only ever ask, which leaves apps that treat a
    close as "hide to the tray" -- WowUp by default -- still running.

.EXAMPLE
    .\SLCWatcher.ps1
    .\SLCWatcher.ps1 -GamePattern '^Wow$' -QuitWithWow
    .\SLCWatcher.ps1 -NoCurseForge
#>
[CmdletBinding()]
param(
    [string] $ArchonExe,
    [string] $WowUpExe,
    [string] $CurseForgeExe,
    [string] $RaiderIOExe,
    [string] $WowUtilsBridgeExe,
    [string] $WowAuditExe,
    [string] $GuildsOfWowExe,
    [string] $TSMExe,
    [switch] $NoArchon,
    [switch] $NoWowUp,
    [switch] $NoCurseForge,
    [switch] $NoRaiderIO,
    [switch] $NoWowUtilsBridge,
    [switch] $NoWowAudit,
    [switch] $NoGuildsOfWow,
    [switch] $NoTSM,
    [string] $GamePattern,
    [int]    $PollSeconds,
    [int]    $LaunchDelaySeconds = -1,
    [switch] $QuitWithWow,
    [int]    $QuitGraceSeconds = -1
)

$ErrorActionPreference = 'Stop'

# The single source of truth for the version. Install.ps1 and ViewLog.cmd read
# it back out of this file rather than keeping copies that can drift.
$SLCLauncherVersion = '2.8.0'

# ------------------------------------------------------------- single copy --
# Only one watcher may run at a time. The task starts this script from both a
# logon trigger and a repeating heartbeat, and the launcher shim means the task
# itself does not stay resident to block duplicates. Whoever creates the mutex
# owns the job; later starts exit silently rather than stacking up extra
# pollers and spamming the log.
$createdNew = $false
$script:SingletonMutex = New-Object System.Threading.Mutex(
    $true, 'Local\SLCLauncherWatcher', [ref]$createdNew)
if (-not $createdNew) { exit 0 }

# Read-Config runs again on every reload, from inside a function, where
# $PSBoundParameters would describe that function rather than this script.
$script:CliParams  = $PSBoundParameters
$script:ConfigPath = Join-Path $PSScriptRoot 'config.json'

function ConvertTo-Bool {
    # JSON gives real booleans, but a hand-edited config can just as easily say
    # "false" as a string -- and every non-empty string is truthy in PowerShell,
    # so a plain cast would turn every attempt to switch something off into
    # switching it on. Read the word rather than the type.
    param($Value)
    if ($Value -is [bool]) { return $Value }
    return (@('1', 'true', 'yes', 'on') -contains "$Value".Trim().ToLowerInvariant())
}

# ---------------------------------------------------------- game versions --
# Each version of the game the Battle.net launcher installs has its own folder
# under the World of Warcraft folder, and several share an executable name --
# Retail and Forever are both Wow.exe, MoP Classic and Anniversary both
# WowClassic.exe -- so a running game is told apart by the folder its
# executable is in. Each version has its own apps, programs and quit setting,
# under Versions in config.json. Test realms count as the version they test.
# The settings window keeps the same table.
$script:GameVersions = @(
    @{ Key = 'Retail';      Folders = @('_retail_', '_ptr_', '_xptr_', '_beta_') },
    @{ Key = 'Forever';     Folders = @('_forever_') },
    @{ Key = 'MoP';         Folders = @('_classic_', '_classic_ptr_', '_classic_beta_') },
    @{ Key = 'Anniversary'; Folders = @('_anniversary_') }
)

# The settings that differ from version to version. Everything else in
# config.json -- where the apps are, the delays, update checks -- is shared.
$script:BuiltInKeys = @('LaunchArchon', 'LaunchWowUp', 'LaunchCurseForge', 'LaunchRaiderIO',
                        'LaunchWowUtilsBridge', 'LaunchWowAudit', 'LaunchGuildsOfWow', 'LaunchTSM')

function Get-VersionSettings {
    # One version's settings: its own section of Versions, or -- for Retail in
    # a config.json from before there were versions -- the same keys at the
    # top level, which is where they used to live. A version with neither
    # starts from the defaults, as a fresh tab in the settings window does:
    # Retail with every app on, as SLCLauncher always started, and any other
    # version with nothing on, so installing it starts nothing unasked.
    param($FromFile, [string]$Key)

    $v = @{ CustomApps = @(); QuitWithWow = $false; TrayApps = @(); KeepOpenApps = @() }
    foreach ($k in $script:BuiltInKeys) { $v[$k] = ($Key -eq 'Retail') }

    $source = $null
    if ($FromFile) {
        $all = $FromFile.PSObject.Properties['Versions']
        if ($all -and $all.Value -and $all.Value.PSObject.Properties[$Key]) {
            $source = $all.Value.PSObject.Properties[$Key].Value
        } elseif ($Key -eq 'Retail') {
            $source = $FromFile
        }
    }
    if ($source) {
        foreach ($p in $source.PSObject.Properties) {
            if ($v.ContainsKey($p.Name) -and $null -ne $p.Value -and "$($p.Value)" -ne '') {
                $v[$p.Name] = $p.Value
            }
        }
    }
    return $v
}

function Read-Config {
    # Defaults, then config.json, then the command line. Throws when config.json
    # exists but cannot be parsed, and leaves the caller to decide what that
    # means: at startup it is ignored, on a reload the current settings stand.
    param([switch]$IgnoreFile)

    # ------------------------------------------------------------ defaults --
    $c = @{
        ArchonExe            = ''
        WowUpExe             = ''
        CurseForgeExe        = ''
        RaiderIOExe          = ''
        WowUtilsBridgeExe    = ''
        WowAuditExe          = ''
        GuildsOfWowExe       = ''
        TSMExe               = ''
        CheckForUpdates      = $true
        GamePattern          = '^Wow(Classic|T|B)?$'
        PollSeconds          = 1
        LaunchDelaySeconds   = 3
        QuitGraceSeconds     = 5
        LogFile              = Join-Path $env:LOCALAPPDATA 'SLCLauncher\launcher.log'
        MaxLogBytes          = 1MB
    }

    # --------------------------------------------------------- config.json --
    $fromFile = $null
    if (-not $IgnoreFile -and (Test-Path $script:ConfigPath)) {
        $fromFile = Get-Content $script:ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($fromFile) {
            foreach ($p in $fromFile.PSObject.Properties) {
                if ($c.ContainsKey($p.Name) -and $null -ne $p.Value -and "$($p.Value)" -ne '') {
                    $c[$p.Name] = $p.Value
                }
            }
        }
    }
    $c.Versions = [ordered]@{}
    foreach ($gv in $script:GameVersions) {
        $c.Versions[$gv.Key] = Get-VersionSettings $fromFile $gv.Key
    }

    # --------------------------------------------- parameter overrides ------
    $cli = $script:CliParams
    foreach ($k in @('ArchonExe', 'WowUpExe', 'CurseForgeExe', 'RaiderIOExe',
                     'WowUtilsBridgeExe', 'WowAuditExe', 'GuildsOfWowExe', 'TSMExe',
                     'GamePattern', 'PollSeconds')) {
        if ($cli.ContainsKey($k)) { $c[$k] = $cli[$k] }
    }
    if ($LaunchDelaySeconds -ge 0) { $c.LaunchDelaySeconds   = $LaunchDelaySeconds }
    if ($QuitGraceSeconds -ge 0)   { $c.QuitGraceSeconds     = $QuitGraceSeconds }
    # The switches predate versions, and apply to all of them.
    $off = @{
        LaunchArchon = $NoArchon; LaunchWowUp = $NoWowUp; LaunchCurseForge = $NoCurseForge
        LaunchRaiderIO = $NoRaiderIO; LaunchWowUtilsBridge = $NoWowUtilsBridge
        LaunchWowAudit = $NoWowAudit; LaunchGuildsOfWow = $NoGuildsOfWow; LaunchTSM = $NoTSM
    }
    foreach ($v in $c.Versions.Values) {
        if ($QuitWithWow) { $v.QuitWithWow = $true }
        foreach ($k in $off.Keys) { if ($off[$k]) { $v[$k] = $false } }
    }

    # -------------------------------------------------------- sanity check --
    # Start-Sleep -Seconds 0 returns instantly, which would spin a core at 100%.
    # A negative value throws outright. Clamp both rather than trusting the file.
    if ($c.PollSeconds        -lt 1) { $c.PollSeconds        = 1 }
    if ($c.LaunchDelaySeconds -lt 0) { $c.LaunchDelaySeconds = 0 }
    if ($c.QuitGraceSeconds   -lt 0) { $c.QuitGraceSeconds   = 0 }

    $c.CheckForUpdates = ConvertTo-Bool $c.CheckForUpdates

    foreach ($v in $c.Versions.Values) {
        foreach ($k in $script:BuiltInKeys + 'QuitWithWow') { $v[$k] = ConvertTo-Bool $v[$k] }

        # The built-in apps this version starts in the tray, by their Launch key.
        $v.TrayApps = @(@($v.TrayApps) | Where-Object { $_ } | ForEach-Object { "$_".Trim() })

        # The built-in apps quit-with-wow leaves running, the same way.
        $v.KeepOpenApps = @(@($v.KeepOpenApps) | Where-Object { $_ } | ForEach-Object { "$_".Trim() })

        # Your own programs: { "Name": ..., "Path": ..., "Enabled": ..., "InTray": ...,
        # "KeepOpen": ... }. An
        # entry with no path is meaningless and one switched off is simply left
        # out, so everything downstream sees only the programs it should start.
        $custom = @()
        foreach ($a in @($v.CustomApps)) {
            if ($null -eq $a -or -not "$($a.Path)".Trim()) { continue }
            if ($null -ne $a.Enabled -and -not (ConvertTo-Bool $a.Enabled)) { continue }
            $path = "$($a.Path)".Trim()
            $name = "$($a.Name)".Trim()
            if (-not $name) { $name = [System.IO.Path]::GetFileNameWithoutExtension($path) }
            $custom += @{ Name = $name; Path = $path; InTray = (ConvertTo-Bool $a.InTray)
                          KeepOpen = (ConvertTo-Bool $a.KeepOpen) }
        }
        $v.CustomApps = $custom
    }

    return $c
}

function Get-ConfigStamp {
    # Cheap enough to take every poll: one file stat, no read. Size is included
    # because a quick save can land inside the same timestamp tick.
    $item = Get-Item -LiteralPath $script:ConfigPath -ErrorAction SilentlyContinue
    if ($item) { return "$($item.LastWriteTimeUtc.Ticks):$($item.Length)" }
    return ''
}

# Taken before the read, so a save that lands during it is seen next poll.
$script:ConfigStamp = Get-ConfigStamp
$configError = $null
try {
    $cfg = Read-Config
} catch {
    # A malformed config must not stop the watcher from running.
    $configError = "$_"
    $cfg = Read-Config -IgnoreFile
}

New-Item -ItemType Directory -Force -Path (Split-Path $cfg.LogFile) | Out-Null

# ------------------------------------------------------------------- utils --
function Write-Log {
    param([string]$Message)
    $line = "[{0:yyyy-MM-dd HH:mm:ss}] {1}" -f (Get-Date), $Message
    Write-Verbose $line
    try {
        $item = Get-Item $cfg.LogFile -ErrorAction SilentlyContinue
        if ($item -and $item.Length -gt $cfg.MaxLogBytes) {
            Move-Item $cfg.LogFile "$($cfg.LogFile).1" -Force
        }
        Add-Content -Path $cfg.LogFile -Value $line -Encoding utf8
    } catch {
        # Never let logging failures kill the loop.
    }
}

# -------------------------------------------------------------- companions --
# Archon, WowUp, CurseForge and Raider.IO are electron-builder installs and
# describe themselves identically in the uninstall registry -- empty
# InstallLocation, a "<exe>,0" DisplayIcon. WowUtils Bridge and the TSM app are
# Inno Setup installs and wowaudit an MSI, all of which fill InstallLocation
# in. One resolver serves all of them. The Guilds of WoW app comes from the
# Microsoft Store instead, which has no uninstall entry and cannot be started
# by its path, so it is found as a Store package and started through the
# shell, as its Start menu tile would be.
#
# A companion is a plain record: how to find it, how to recognise its process,
# and, once resolved, where it actually is.
function New-Companion {
    param(
        [string]   $Name,
        [string[]] $ExeNames,
        [string]   $RegistryPattern,
        [string]   $ProcessPrefix,
        [string]   $StorePackage,
        [string[]] $Fallbacks,
        [string]   $Configured,
        [bool]     $Custom,
        [switch]   $TrayHide,
        [switch]   $TrayReshows,
        [string]   $TrayArgs
    )
    @{
        Name            = $Name
        ExeNames        = @($ExeNames | Where-Object { $_ })
        RegistryPattern = $RegistryPattern
        ProcessPrefix   = $ProcessPrefix
        StorePackage    = $StorePackage
        Fallbacks       = @($Fallbacks | Where-Object { $_ })
        Configured      = $Configured
        Custom          = $Custom
        TrayHide        = [bool]$TrayHide   # hide its window for the tray rather than close it
        TrayReshows     = [bool]$TrayReshows    # shows its window again while loading, so close it again
        TrayArgs        = $TrayArgs         # the app's own start-hidden switch, used instead of closing
        Exe             = $null
        Pattern         = $null
        LaunchVia       = $null   # shell:AppsFolder\... for a Store app, else the Exe itself
        LaunchedByUs    = $false
        ByPath          = $false   # a file of your own that is not a program: see Get-ScriptHost
        Process         = $null    # what was started for it, when Windows says
    }
}

function Get-CompanionFromStore {
    # A Store app lives under WindowsApps, where starting the executable
    # directly fails: Windows only runs it with its package identity, which the
    # shell supplies. So this returns the executable -- its name is how the
    # running app is recognised, and its path shows it is still installed --
    # and records the shell name it is started by.
    param([hashtable]$App)

    try {
        $pkg = @(Get-AppxPackage -Name $App.StorePackage -ErrorAction Stop) |
               Sort-Object Version -Descending | Select-Object -First 1
    } catch {
        return $null
    }
    if (-not $pkg -or -not $pkg.InstallLocation) { return $null }

    try {
        [xml]$manifest = Get-Content -LiteralPath (Join-Path $pkg.InstallLocation 'AppxManifest.xml') -Raw
    } catch {
        return $null
    }
    foreach ($a in @($manifest.Package.Applications.Application)) {
        if (-not $a.Id -or -not $a.Executable) { continue }
        $exe = Join-Path $pkg.InstallLocation $a.Executable
        if (-not (Test-Path -LiteralPath $exe)) { continue }
        $App.LaunchVia = "shell:AppsFolder\$($pkg.PackageFamilyName)!$($a.Id)"
        return $exe
    }
    return $null
}

function Get-CompanionFromRegistry {
    param([hashtable]$App)

    # An empty pattern would match every program on the machine.
    if (-not $App.RegistryPattern) { return $null }

    $keys = @(
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($k in $keys) {
        $entries = Get-ItemProperty $k -ErrorAction SilentlyContinue |
                   Where-Object { $_.DisplayName -match $App.RegistryPattern }

        foreach ($e in $entries) {
            # Cleanest source, but the electron-builder apps ship this empty.
            if ($e.InstallLocation) {
                foreach ($n in $App.ExeNames) {
                    $c = Join-Path $e.InstallLocation $n
                    if (Test-Path $c) { return $c }
                }
            }
            # DisplayIcon is the executable followed by an icon index: "...\x.exe,0"
            if ($e.DisplayIcon) {
                $c = ($e.DisplayIcon -replace ',\s*\d+\s*$', '').Trim('"', ' ')
                if ($c -and $c -match '\.exe$' -and (Test-Path $c)) {
                    # Prefer the app's own executable if the icon happens to name
                    # something else in the same folder, such as an uninstaller.
                    if ($App.ExeNames -contains (Split-Path $c -Leaf)) { return $c }
                    $dir = Split-Path $c -Parent
                    foreach ($n in $App.ExeNames) {
                        $sibling = Join-Path $dir $n
                        if (Test-Path $sibling) { return $sibling }
                    }
                    return $c
                }
            }
            # UninstallString sits in the install directory alongside the app.
            if ($e.UninstallString) {
                $u = $e.UninstallString
                if ($u -match '^\s*"([^"]+)"') { $u = $matches[1] }
                else { $u = ($u -split '\s+/')[0].Trim() }
                if ($u) {
                    $dir = Split-Path $u -Parent
                    if ($dir) {
                        foreach ($n in $App.ExeNames) {
                            $c = Join-Path $dir $n
                            if (Test-Path $c) { return $c }
                        }
                    }
                }
            }
        }
    }
    return $null
}

function Get-CompanionFromRunningProcess {
    param([hashtable]$App)
    # If the app happens to be running, its own image path is ground truth --
    # useful when the registry no longer describes the install correctly.
    # Without a prefix there is nothing to look for: "*" is every process.
    if (-not $App.ProcessPrefix) { return $null }
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
        if ($p.ProcessName -notlike "$($App.ProcessPrefix)*") { continue }
        try {
            # Path is inaccessible for processes we cannot open; skip those
            # rather than giving up on the ones we can read.
            if ($p.Path -and (Test-Path $p.Path)) { return $p.Path }
        } catch {
        }
    }
    return $null
}

function Resolve-CompanionExe {
    param([hashtable]$App)

    # Only the Store search sets this, and only when it is the one that finds it.
    $App.LaunchVia = $null

    if ($App.Configured -and (Test-Path -LiteralPath $App.Configured)) { return $App.Configured }

    # A program you added yourself is known only by the path you gave. The
    # searches below need a name to look for, and an empty pattern would match
    # every uninstall entry and every process on the machine.
    if ($App.Custom) { return $null }

    if ($App.StorePackage) {
        $fromStore = Get-CompanionFromStore $App
        if ($fromStore) { return $fromStore }
    }

    $fromRegistry = Get-CompanionFromRegistry $App
    if ($fromRegistry) { return $fromRegistry }

    $fromProcess = Get-CompanionFromRunningProcess $App
    if ($fromProcess) { return $fromProcess }

    # Last resort: the locations these apps have historically installed to.
    foreach ($f in $App.Fallbacks) {
        if (Test-Path $f) { return $f }
    }

    return $null
}

function Get-ExeNamePattern {
    param([string]$Path)
    '^' + [regex]::Escape([System.IO.Path]::GetFileNameWithoutExtension($Path)) + '$'
}

function Set-CompanionExe {
    param([hashtable]$App, [string]$Path)
    $App.Exe    = $Path
    $App.ByPath = [bool]($App.Custom -and [System.IO.Path]::GetExtension($Path) -notin '.exe', '.com')
    # No process is named by a whole path, so a file that is not a program is
    # never taken for running by name, while still being told from another.
    $App.Pattern = if ($App.ByPath) { '^' + [regex]::Escape($Path) + '$' } else { Get-ExeNamePattern $Path }
}

function New-CompanionSet {
    # Everything any version of the game starts, resolved once: an app two
    # versions both start is one record, so it is started once and known to be
    # running whichever version started it. Get-VersionCompanions picks out
    # one version's share. Can be empty -- nothing chosen yet -- and the
    # watcher then simply idles.
    param([hashtable]$Config)

    $want = @{}
    foreach ($v in $Config.Versions.Values) {
        foreach ($k in $script:BuiltInKeys) { if ($v[$k]) { $want[$k] = $true } }
    }

    $set = @()

    if ($want.LaunchArchon) {
        $set += New-Companion `
            -Name 'Archon' `
            -ExeNames @('Archon App.exe') `
            -RegistryPattern 'Archon App' `
            -ProcessPrefix 'Archon' `
            -TrayHide `
            -Configured $Config.ArchonExe `
            -Fallbacks @(
                (Join-Path $env:ProgramFiles        'Archon App\Archon App.exe'),
                (Join-Path ${env:ProgramFiles(x86)} 'Archon App\Archon App.exe'),
                (Join-Path $env:LOCALAPPDATA        'Programs\Archon App\Archon App.exe')
            )
    }

    if ($want.LaunchWowUp) {
        # WowUp-CF is the maintained build and plain WowUp the older one. Either
        # will do; the CF build is tried first because it is what anyone still
        # running WowUp today is running.
        $set += New-Companion `
            -Name 'WowUp' `
            -ExeNames @('WowUp-CF.exe', 'WowUp.exe') `
            -RegistryPattern '^WowUp' `
            -ProcessPrefix 'WowUp' `
            -Configured $Config.WowUpExe `
            -Fallbacks @(
                (Join-Path $env:LOCALAPPDATA        'Programs\wowup-cf\WowUp-CF.exe'),
                (Join-Path $env:LOCALAPPDATA        'Programs\wowup\WowUp.exe'),
                (Join-Path $env:ProgramFiles        'WowUp-CF\WowUp-CF.exe'),
                (Join-Path ${env:ProgramFiles(x86)} 'WowUp-CF\WowUp-CF.exe'),
                (Join-Path $env:ProgramFiles        'WowUp\WowUp.exe'),
                (Join-Path ${env:ProgramFiles(x86)} 'WowUp\WowUp.exe')
            )
    }

    if ($want.LaunchCurseForge) {
        $set += New-Companion `
            -Name 'CurseForge' `
            -ExeNames @('CurseForge.exe') `
            -RegistryPattern '^CurseForge' `
            -ProcessPrefix 'CurseForge' `
            -TrayArgs '--minimized' `
            -Configured $Config.CurseForgeExe `
            -Fallbacks @(
                (Join-Path $env:LOCALAPPDATA        'Programs\CurseForge Windows\CurseForge.exe'),
                (Join-Path $env:ProgramFiles        'CurseForge Windows\CurseForge.exe'),
                (Join-Path ${env:ProgramFiles(x86)} 'CurseForge Windows\CurseForge.exe')
            )
    }

    if ($want.LaunchRaiderIO) {
        # The uninstall entry reads "RaiderIO 4.x"; the dot is optional so a
        # rename back to the site's own spelling still matches.
        $set += New-Companion `
            -Name 'Raider.IO' `
            -ExeNames @('RaiderIO.exe') `
            -RegistryPattern '^Raider\.?IO' `
            -ProcessPrefix 'RaiderIO' `
            -Configured $Config.RaiderIOExe `
            -Fallbacks @(
                (Join-Path $env:ProgramFiles        'RaiderIO\RaiderIO.exe'),
                (Join-Path ${env:ProgramFiles(x86)} 'RaiderIO\RaiderIO.exe'),
                (Join-Path $env:LOCALAPPDATA        'Programs\RaiderIO\RaiderIO.exe')
            )
    }

    if ($want.LaunchWowUtilsBridge) {
        $set += New-Companion `
            -Name 'WowUtils Bridge' `
            -ExeNames @('WowUtils.Bridge.App.exe') `
            -RegistryPattern '^WowUtils Bridge' `
            -ProcessPrefix 'WowUtils' `
            -Configured $Config.WowUtilsBridgeExe `
            -Fallbacks @(
                (Join-Path $env:LOCALAPPDATA        'Programs\WowUtils Bridge\WowUtils.Bridge.App.exe'),
                (Join-Path $env:ProgramFiles        'WowUtils Bridge\WowUtils.Bridge.App.exe'),
                (Join-Path ${env:ProgramFiles(x86)} 'WowUtils Bridge\WowUtils.Bridge.App.exe')
            )
    }

    if ($want.LaunchWowAudit) {
        # The uninstall entry is the bare name, lower case, from an MSI.
        $set += New-Companion `
            -Name 'wowaudit' `
            -ExeNames @('wowaudit.exe') `
            -RegistryPattern '^wowaudit' `
            -ProcessPrefix 'wowaudit' `
            -Configured $Config.WowAuditExe `
            -Fallbacks @(
                (Join-Path $env:ProgramFiles        'wowaudit\wowaudit.exe'),
                (Join-Path ${env:ProgramFiles(x86)} 'wowaudit\wowaudit.exe'),
                (Join-Path $env:LOCALAPPDATA        'Programs\wowaudit\wowaudit.exe')
            )
    }

    if ($want.LaunchGuildsOfWow) {
        # "GoW Sync App" in the Microsoft Store, which is where the Guilds of
        # WoW site sends Windows users. The uninstall pattern is there in case
        # it is ever offered as an ordinary installer too. No process prefix:
        # anything short enough to be sure of, such as "GoW", would also match
        # programs that have nothing to do with it.
        $set += New-Companion `
            -Name 'Guilds of WoW' `
            -StorePackage '37605Nhea.GoWSyncApp' `
            -RegistryPattern '^(GoW Sync|Guilds of WoW)' `
            -TrayReshows `
            -Configured $Config.GuildsOfWowExe
    }

    if ($want.LaunchTSM) {
        # The program is in app\ below the install folder; updater\ beside it
        # holds TSMUpdater.exe, which is not what the Start menu opens.
        $set += New-Companion `
            -Name 'TSM' `
            -ExeNames @('TSMApplication.exe') `
            -RegistryPattern '^TradeSkillMaster Application' `
            -ProcessPrefix 'TSMApplication' `
            -Configured $Config.TSMExe `
            -Fallbacks @(
                (Join-Path ${env:ProgramFiles(x86)} 'TradeSkillMaster Application\app\TSMApplication.exe'),
                (Join-Path $env:ProgramFiles        'TradeSkillMaster Application\app\TSMApplication.exe'),
                (Join-Path $env:LOCALAPPDATA        'Programs\TradeSkillMaster Application\app\TSMApplication.exe')
            )
    }

    # Which setting asks for each built-in, so a version can say whether it wants it.
    $keyOf = @{
        'Archon' = 'LaunchArchon'; 'WowUp' = 'LaunchWowUp'; 'CurseForge' = 'LaunchCurseForge'
        'Raider.IO' = 'LaunchRaiderIO'; 'WowUtils Bridge' = 'LaunchWowUtilsBridge'
        'wowaudit' = 'LaunchWowAudit'; 'Guilds of WoW' = 'LaunchGuildsOfWow'; 'TSM' = 'LaunchTSM'
    }
    foreach ($app in $set) { $app.Key = $keyOf[$app.Name] }

    # A program of your own named by more than one version is one record too,
    # known by its path.
    $seen = @{}
    foreach ($v in $Config.Versions.Values) {
        foreach ($a in $v.CustomApps) {
            $key = 'custom:' + $a.Path.ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            $app = New-Companion `
                -Name $a.Name `
                -ExeNames @() `
                -Configured $a.Path `
                -Custom $true
            $app.Key = $key
            $set += $app
        }
    }

    foreach ($app in $set) {
        $found = Resolve-CompanionExe $app
        if ($found) { Set-CompanionExe $app $found }
    }
    return ,$set
}

function Get-VersionCompanions {
    # The share of the companion set one version of the game starts.
    param([string]$Version)
    # Returned one by one into the pipeline, so callers can filter it.
    $v = $cfg.Versions[$Version]
    if (-not $v) { return }
    $mine = @{}
    foreach ($k in $script:BuiltInKeys) { if ($v[$k]) { $mine[$k] = $true } }
    foreach ($a in $v.CustomApps) { $mine['custom:' + $a.Path.ToLowerInvariant()] = $true }
    $script:Companions | Where-Object { $mine.ContainsKey($_.Key) }
}

function Get-GameVersion {
    # Which version a running game is, from the folder its executable is in.
    # Empty for a version SLCLauncher has no settings for (Classic Era, say),
    # or a process whose path cannot be read.
    param($Process)
    $path = $null
    try { $path = $Process.Path } catch { }
    if (-not $path) { return '' }
    $folder = Split-Path (Split-Path $path -Parent) -Leaf
    foreach ($gv in $script:GameVersions) {
        if ($gv.Folders -contains $folder) { return $gv.Key }
    }
    return ''
}

function Get-RunningGames {
    # Every running game process, id -> version. Identity matters, not just
    # presence: a game that restarts can have the old process still shutting
    # down as the new one starts, leaving no moment where nothing matched, and
    # comparing process IDs catches the new one anyway. A process already in Known
    # keeps the version found for it then, rather than having its path read
    # again every poll.
    param([hashtable]$Known)
    $games = @{}
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) {
        if ($p.ProcessName -notmatch $cfg.GamePattern) { continue }
        if ($Known -and $Known.ContainsKey($p.Id)) { $games[$p.Id] = $Known[$p.Id] }
        else { $games[$p.Id] = Get-GameVersion $p }
    }
    return $games
}

function Get-ProcessNameSnapshot {
    # One enumeration answers "is it running?" for every companion at once,
    # rather than walking the whole process table once per app.
    $names = @()
    foreach ($p in (Get-Process -ErrorAction SilentlyContinue)) { $names += $p.ProcessName }
    return ,$names
}

function Test-NameMatch {
    param([string[]]$Names, [string]$Pattern)
    foreach ($n in $Names) {
        if ($n -match $Pattern) { return $true }
    }
    return $false
}

# ------------------------------------------------- scripts and other files --
# A program of your own can be any file. An .exe (or .com) is known by its
# process name, as the built-in apps are. Anything else runs in a program shared
# with everything of its kind -- wscript, cmd, powershell, whatever opens the
# file -- so that program's name says nothing: it is known only by its own path
# on a script host's command line, or as the process this watcher started.

function Get-ScriptHost {
    # The programs that run a script of this kind, the one that starts it first.
    # Nothing for any other file.
    param([string]$Path)
    switch -Regex ([System.IO.Path]::GetExtension($Path)) {
        '^\.(vbs|vbe|js|jse|wsf)$' { 'wscript.exe', 'cscript.exe' }
        '^\.ps1$'                  { 'powershell.exe', 'pwsh.exe' }
        '^\.(bat|cmd)$'            { 'cmd.exe' }
    }
}

function Test-CanOpen {
    # Whether Windows has a program for this kind of file. Asked first, because
    # opening one that has none puts up "How do you want to open this file?" and
    # holds the watcher there until it is answered.
    param([string]$Path)

    $kind = [System.IO.Path]::GetExtension($Path)
    # Windows opens these itself and lists no program for them.
    if ($kind -in '.lnk', '.exe', '.com') { return $true }
    if (-not $kind) { return $false }
    try {
        if (-not ('SLCLauncher.Assoc' -as [type])) {
            Add-Type -Namespace SLCLauncher -Name Assoc -MemberDefinition (
                '[DllImport("shlwapi.dll", CharSet = CharSet.Unicode)] public static extern int ' +
                'AssocQueryString(uint flags, int what, string kind, string verb, ' +
                'System.Text.StringBuilder result, ref uint length);')
        }
        # The command, the handler of a Store app, or a Store app's id: any of
        # them means something opens it. 0x400 leaves out the "unknown" fallback.
        foreach ($what in 1, 18, 21) {
            $text = New-Object System.Text.StringBuilder 1024
            [uint32]$length = 1024
            if ([SLCLauncher.Assoc]::AssocQueryString(0x400, $what, $kind, [NullString]::Value, $text, [ref]$length) -eq 0) {
                return $true
            }
        }
        return $false
    } catch {
        return $true    # cannot ask, so try it
    }
}

function Start-OwnFile {
    # Scripts are handed to their host by name: opening one would show it in an
    # editor wherever that is what its file type says, as is usual for .ps1.
    # Anything else is opened as a double-click would. Returns the process, or
    # nothing where an already running program took the file.
    param([string]$Path, [switch]$Minimized)

    $system = [Environment]::SystemDirectory
    $info = New-Object System.Diagnostics.ProcessStartInfo
    $info.WorkingDirectory = [System.IO.Path]::GetDirectoryName($Path)
    if ($Minimized) { $info.WindowStyle = 'Minimized' }
    switch (@(Get-ScriptHost $Path)[0]) {
        'wscript.exe' {
            $info.FileName  = Join-Path $system 'wscript.exe'
            $info.Arguments = "`"$Path`""
        }
        'powershell.exe' {
            # Windows runs no scripts at all by default; this one was chosen.
            $info.FileName = Join-Path $system 'WindowsPowerShell\v1.0\powershell.exe'
            $run = "-File `"$Path`""
            # Windows PowerShell takes [ ] in the working folder for a wildcard
            # and starts somewhere else, so say where literally.
            if ($info.WorkingDirectory -match '[\[\]]') {
                $folder = $info.WorkingDirectory -replace "'", "''"
                $script = $Path -replace "'", "''"
                $run = "-Command `"Set-Location -LiteralPath '$folder'; & '$script'`""
            }
            $info.Arguments = "-NoProfile -ExecutionPolicy Bypass $run"
        }
        'cmd.exe' {
            # /s takes off the outer quotes and leaves the path's own, so spaces,
            # & and brackets in it are safe.
            $info.FileName  = Join-Path $system 'cmd.exe'
            $info.Arguments = "/s /c `"`"$Path`"`""
        }
        default {
            if (-not (Test-CanOpen $Path)) {
                throw "no program is set to open $([System.IO.Path]::GetExtension($Path)) files"
            }
            $info.FileName = $Path
        }
    }
    return [System.Diagnostics.Process]::Start($info)
}

function Test-OwnFileRunning {
    # A script is running if the copy started here still is, or a script host
    # has its path on its command line. A document opened by another program
    # shows neither, unless that program was started for it and is still up.
    param([hashtable]$App)

    try { if ($App.Process -and -not $App.Process.HasExited) { return $true } } catch { }

    $hosts = @(Get-ScriptHost $App.Exe)
    if ($hosts.Count -eq 0) { return $false }
    $filter = ($hosts | ForEach-Object { "Name='$_'" }) -join ' OR '
    $path   = '(^|[\s"''=])' + [regex]::Escape($App.Exe) + '($|[\s"''])'
    foreach ($p in @(Get-CimInstance Win32_Process -Filter $filter -ErrorAction SilentlyContinue)) {
        if ($p.ProcessId -ne $PID -and $p.CommandLine -match $path) { return $true }
    }
    return $false
}

function Test-CompanionRunning {
    param([hashtable]$App, [string[]]$Names)
    if ($App.ByPath) { return Test-OwnFileRunning $App }
    return Test-NameMatch $Names $App.Pattern
}

function Get-ScriptProcesses {
    # The script started here and what it is running, for quit-with-wow. Only
    # while the script itself is still going: once it has ended, what it left
    # behind is left alone, and so is a document, whose program may well hold
    # other work.
    param([hashtable]$App)

    $root = $App.Process
    if (-not $root -or @(Get-ScriptHost $App.Exe).Count -eq 0) { return }
    if ($root.HasExited) { return }

    $all  = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $tree = @($all | Where-Object { $_.ProcessId -eq $root.Id })
    for ($i = 0; $i -lt $tree.Count; $i++) {
        $parent = $tree[$i]
        # Ids are reused: a real child is no older than its parent.
        $tree += @($all | Where-Object {
            $_.ParentProcessId -eq $parent.ProcessId -and $_.CreationDate -ge $parent.CreationDate })
    }
    foreach ($p in $tree) { Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue }
}

# ---------------------------------------------------------- start in tray --
# Each app a version marks "in tray" -- TrayApps for the built-ins, InTray on
# a program of your own -- has its window closed as soon as this watcher
# starts it, so a game launch does not bury the desktop under five windows.
# Closing means what the X button sends, which an app with a tray icon reads
# as "go to the tray". Hiding the window behind the app's back
# would be quicker, but an app with no tray icon would then be left running
# with no way back to it.
#
# An app that has no tray quits instead. It is started again and left open,
# and is not closed again until the watcher restarts.
#
# Archon is the exception: it does have a tray, but only its own title-bar X
# sends it there, and a close from Windows quits it. Its window is hidden
# instead (TrayHide), which is where its X puts it, and its tray icon shows it
# again.
#
# CurseForge drops a close that arrives before its interface has loaded, so it
# is started with its own --minimized switch (TrayArgs) and no window is
# closed at all.
#
# Guilds of WoW shows its window early (it restores a maximized size first) and
# again once it has loaded, so a window that comes back is closed again
# (TrayReshows), a few times at most.
#
# Only resizable windows are touched. A fixed-size one is a splash, login or
# update screen -- Raider.IO's, say, which shuts the app down when closed,
# while the app itself starts in its own tray anyway.
#
# A window is watched for from launch until TrayWatchSeconds have passed, or
# until TrayQuietSeconds after the last one closed, and one opened by hand
# from the tray a little later is left alone.
$script:TrayWatches      = New-Object System.Collections.ArrayList
$script:NoTray           = @{}
$script:TrayNative       = $null    # $null not tried yet, $false unavailable
$script:TrayWatchSeconds = 45
$script:TrayQuietSeconds = 5
$script:TrayReshowSeconds = 15      # TrayReshows: the second showing comes once it has loaded

function Initialize-TrayNative {
    if ($null -ne $script:TrayNative) { return $script:TrayNative }
    try {
        Add-Type -ErrorAction Stop -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
namespace SLCLauncher {
    public static class TrayWindows {
        delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint cmd);
        [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr hwnd);
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr hwnd, int index);
        [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd, uint msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int cmd);

        // The windows that would show on the taskbar -- visible, titled, owned
        // by no other window and not a tool window -- and are resizable: a
        // fixed-size one is a splash, login or update screen.
        public static long[] Find(int[] pids) {
            var want = new HashSet<uint>();
            foreach (int p in pids) want.Add((uint)p);
            var found = new List<long>();
            EnumWindows(delegate (IntPtr h, IntPtr l) {
                uint pid;
                GetWindowThreadProcessId(h, out pid);
                if (!want.Contains(pid) || !IsWindowVisible(h)) return true;
                if (GetWindow(h, 4) != IntPtr.Zero) return true;            // GW_OWNER
                int ex = GetWindowLong(h, -20);                              // GWL_EXSTYLE
                bool tool = (ex & 0x80) != 0, app = (ex & 0x40000) != 0;     // TOOLWINDOW, APPWINDOW
                if (tool && !app) return true;
                if ((GetWindowLong(h, -16) & 0x40000) == 0) return true;     // GWL_STYLE, WS_THICKFRAME
                if (GetWindowTextLength(h) == 0) return true;
                found.Add(h.ToInt64());
                return true;
            }, IntPtr.Zero);
            return found.ToArray();
        }

        // What clicking X sends. A plain WM_CLOSE would do for most apps, but
        // some -- WinForms ones among them -- only treat the system command as
        // the user closing the window, and quit outright on anything else.
        public static void Close(long hwnd) {
            PostMessage(new IntPtr(hwnd), 0x0112, new IntPtr(0xF060), IntPtr.Zero); // WM_SYSCOMMAND, SC_CLOSE
        }

        // For an app whose tray only its own X reaches.
        public static void Hide(long hwnd) {
            ShowWindow(new IntPtr(hwnd), 0);                                         // SW_HIDE
        }
    }
}
'@
        $script:TrayNative = $true
    } catch {
        Write-Log "start in tray unavailable - apps will open normally: $_"
        $script:TrayNative = $false
    }
    return $script:TrayNative
}

function Add-TrayWatch {
    param([hashtable]$App)
    if (-not (Initialize-TrayNative)) { return }
    $now = Get-Date
    $null = $script:TrayWatches.Add(@{
        App       = $App
        Deadline  = $now.AddSeconds($script:TrayWatchSeconds)
        QuietAt   = $null      # set by the first close
        Closed    = @{}
        ClosedAt  = @{}
        GoneSince = $null
    })
}

function Invoke-TrayTick {
    # One pass over every app still being watched: close any new window, and
    # notice an app that quit rather than going to the tray.
    if ($script:TrayWatches.Count -eq 0) { return }
    $procs = @(Get-Process -ErrorAction SilentlyContinue)
    $now   = Get-Date
    foreach ($w in @($script:TrayWatches)) {
        $app  = $w.App
        $pids = [int[]]@($procs | Where-Object { $_.ProcessName -match $app.Pattern } | ForEach-Object { $_.Id })

        if ($w.Closed.Count -gt 0) {
            if ($pids.Count -gt 0) { $w.GoneSince = $null }
            elseif (-not $w.GoneSince) { $w.GoneSince = $now }
            elseif (($now - $w.GoneSince).TotalSeconds -ge 2) {
                # Two seconds gone, so not an app restarting itself to update.
                $script:TrayWatches.Remove($w)
                $script:NoTray[$app.Key] = $true
                Write-Log "$($app.Name) quit when its window was closed - it has no tray; starting it again and leaving it open"
                Start-Companion $app -LeaveOpen
                continue
            }
        }

        if ($pids.Count -gt 0) {
            foreach ($h in [SLCLauncher.TrayWindows]::Find($pids)) {
                if ($app.TrayHide) {
                    # A hidden window can be shown again by the app as it
                    # finishes loading; hide it again, a few times at most.
                    $n = [int]$w.Closed[$h]
                    if ($n -ge 3) { continue }
                    $w.Closed[$h] = $n + 1
                    [SLCLauncher.TrayWindows]::Hide($h)
                    if ($n -eq 0) { Write-Log "$($app.Name): hid its window in the tray" }
                } else {
                    $n = [int]$w.Closed[$h]
                    $most = if ($app.TrayReshows) { 3 } else { 1 }
                    if ($n -ge $most) { continue }
                    # Give the last close a second to take effect.
                    if ($n -gt 0 -and ($now - $w.ClosedAt[$h]).TotalSeconds -lt 1) { continue }
                    $w.Closed[$h] = $n + 1
                    $w.ClosedAt[$h] = $now
                    [SLCLauncher.TrayWindows]::Close($h)
                    if ($n -eq 0) { Write-Log "$($app.Name): closed its window to the tray" }
                }
                $quiet = if ($app.TrayReshows) { $script:TrayReshowSeconds } else { $script:TrayQuietSeconds }
                $w.QuietAt = $now.AddSeconds($quiet)
            }
        }

        $done = ($now -ge $w.Deadline) -or ($w.QuietAt -and $now -ge $w.QuietAt -and -not $w.GoneSince)
        if ($done) {
            if ($w.Closed.Count -eq 0) { Write-Log "$($app.Name): no window appeared to close" }
            $script:TrayWatches.Remove($w)
        }
    }
}

function Start-Companion {
    param([hashtable]$App, [switch]$InTray, [switch]$LeaveOpen)

    # An update can relocate the executable long after we resolved it at
    # startup, so re-resolve rather than launching a path that is no longer there.
    if (-not (Test-Path -LiteralPath $App.Exe)) {
        Write-Log "$($App.Name) no longer at $($App.Exe) - re-resolving"
        $found = Resolve-CompanionExe $App
        if ($found) {
            Set-CompanionExe $App $found
            Write-Log ("{0,-10}: {1}" -f $App.Name, $App.Exe)
        } else {
            Write-Log "FAILED: cannot locate $($App.Name) anywhere - skipping this launch"
            return
        }
    }

    $tray = $InTray -and -not $LeaveOpen -and -not $script:NoTray[$App.Key]
    try {
        if ($App.LaunchVia) {
            # A Store app: the shell starts it with the identity it needs.
            Start-Process -FilePath $App.LaunchVia
        } elseif ($App.ByPath) {
            # A script or document has no tray, and closing its window would
            # end it, so "in tray" starts it minimised instead.
            $App.Process = Start-OwnFile $App.Exe -Minimized:$tray
        } else {
            # Started from its own folder, as a shortcut would: a program of your
            # own may look for files beside itself relative to where it is run.
            $launch = @{ FilePath = $App.Exe; WorkingDirectory = (Split-Path $App.Exe -Parent) }
            if ($tray -and $App.TrayArgs) { $launch.ArgumentList = $App.TrayArgs }
            Start-Process @launch
        }
        $App.LaunchedByUs = $true
        Write-Log "launched $($App.Exe)"
        if ($tray -and -not $App.TrayArgs -and -not $App.ByPath) {
            Add-TrayWatch $App
        }
    } catch {
        Write-Log "$($App.Name) launch FAILED: $_"
    }
}

function Stop-Companions {
    # Asking means a WM_CLOSE to the main window -- the same message clicking
    # the X sends. An app is free to read that as "hide to the tray" rather
    # than "exit", which is precisely what WowUp does by default: it obeys the
    # request and stays running, leaving quit-with-wow half honoured. So
    # anything still alive at the end of the grace window is stopped outright.
    #
    # Everything is asked first and the grace window then serves the whole set,
    # rather than one wait per app. The game has just exited, but a watcher
    # asleep for three consecutive waits is three launches it cannot see.
    #
    # A program of your own is closed only if this watcher started it. It is
    # matched by executable name, and closing every process called, say,
    # "chrome" because WoW exited would take the browser you had open anyway.
    # A script of your own is closed as the processes it was started as, never
    # by the name of its host, and any other file is left open.
    #
    # Apps is the share to close: the exited version's, less anything a
    # version still running starts too.
    param([int]$GraceSeconds, [object[]]$Apps)

    $asked = @()
    foreach ($app in $Apps) {
        if (-not $app.Exe) { continue }
        if ($app.Custom -and -not $app.LaunchedByUs) { continue }
        $app.LaunchedByUs = $false
        $procs = @(if ($app.ByPath) { Get-ScriptProcesses $app }
                   else { Get-Process -ErrorAction SilentlyContinue |
                          Where-Object { $_.ProcessName -match $app.Pattern } })
        if ($procs.Count -eq 0) { continue }
        foreach ($p in $procs) {
            try { $null = $p.CloseMainWindow() } catch { }
        }
        Write-Log "asked $($app.Name) to close"
        # A script's processes are listed only now, while it still ties them
        # together; a program's are looked up by name each time.
        $asked += @{ App = $app; Procs = $procs }
    }

    # What is left of one that was asked.
    function Get-Left($a) {
        if ($a.App.ByPath) {
            $a.Procs | Where-Object { Get-Process -Id $_.Id -ErrorAction SilentlyContinue }
        } else {
            Get-Process -ErrorAction SilentlyContinue |
                Where-Object { $_.ProcessName -match $a.App.Pattern }
        }
    }

    if ($asked.Count -eq 0 -or $GraceSeconds -le 0) { return }

    # Give them the chance to go quietly; most will, and that is the better exit.
    $deadline = (Get-Date).AddSeconds($GraceSeconds)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 500
        $stillUp = @($asked | Where-Object { @(Get-Left $_).Count -gt 0 })
        if ($stillUp.Count -eq 0) { return }
    }

    foreach ($a in $asked) {
        $left = @(Get-Left $a)
        if ($left.Count -eq 0) { continue }
        foreach ($p in $left) {
            try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { }
        }
        Write-Log "$($a.App.Name) ignored the close request - stopped it"
    }
}

function Get-CompanionsToClose {
    # Quit-with-wow's share when a version's game has exited: what it starts,
    # less anything a version still running starts too, and anything it keeps
    # open. Kept apps are matched by executable as well as by key, since
    # closing goes by executable name: a program of your own can be the same
    # one as a built-in app, and either box keeps it.
    param([string]$Version, [string[]]$StillRunning)

    $used = @{}
    foreach ($other in $StillRunning) {
        foreach ($app in (Get-VersionCompanions $other)) { $used[$app.Key] = $true }
    }
    $mine = @(Get-VersionCompanions $Version)
    $keep = Get-VersionKeepOpenKeys $Version
    $kept = @{}
    foreach ($app in $mine) {
        if ($keep.ContainsKey($app.Key) -and $app.Pattern) { $kept[$app.Pattern] = $true }
    }
    $mine | Where-Object {
        -not $used.ContainsKey($_.Key) -and -not $keep.ContainsKey($_.Key) -and
        -not ($_.Pattern -and $kept.ContainsKey($_.Pattern))
    }
}

function Invoke-CompanionLaunch {
    # Shared by the startup catch-up and the poll loop. Immediate skips the
    # delay: at startup the game has already been up for a while, so there is
    # nothing left to wait for. Version is the game that started, whose share
    # of the apps is launched.
    param([string]$Version, [switch]$Immediate)

    $names   = Get-ProcessNameSnapshot
    $pending = @()
    $running = @()

    foreach ($app in (Get-VersionCompanions $Version)) {
        if (-not $app.Exe) {
            # Installed since the watcher started, most likely. Cheap to check
            # here: this runs once per game launch, not once per poll.
            $found = Resolve-CompanionExe $app
            if (-not $found) { continue }
            Set-CompanionExe $app $found
            Write-Log "$($app.Name) is now installed at $($app.Exe)"
        }
        if (Test-CompanionRunning $app $names) { $running += $app.Name }
        else                                   { $pending += $app }
    }

    if ($running.Count -gt 0) {
        Write-Log "already running: $($running -join ', ')"
    }
    if ($pending.Count -eq 0) {
        Write-Log 'nothing left to launch'
        return
    }

    if (-not $Immediate -and $cfg.LaunchDelaySeconds -gt 0) {
        Write-Log "waiting $($cfg.LaunchDelaySeconds)s before launching"
        Start-Sleep -Seconds $cfg.LaunchDelaySeconds
        # The game can disappear during the wait (crash, wrong client, instant alt-F4).
        if ((Get-RunningGames).Values -notcontains $Version) {
            Write-Log 'game gone during the delay - not launching'
            return
        }
        # The user can equally have opened one of these by hand while we waited.
        $names = Get-ProcessNameSnapshot
    }

    $tray = Get-VersionTrayKeys $Version

    # A program of your own can name the same executable as a built-in one --
    # Raider.IO added by hand as well as ticked, say. Start it once.
    $started = @{}
    foreach ($app in $pending) {
        if (Test-CompanionRunning $app $names) {
            Write-Log "$($app.Name) started on its own during the delay - skipping"
            continue
        }
        if ($started.ContainsKey($app.Pattern)) { continue }
        $started[$app.Pattern] = $true
        Start-Companion $app -InTray:($tray.ContainsKey($app.Key))
    }
}

function Get-VersionTrayKeys {
    # The companion keys a version starts in the tray.
    param([string]$Version)
    $keys = @{}
    $v = $cfg.Versions[$Version]
    if (-not $v) { return $keys }
    foreach ($k in @($v.TrayApps)) { $keys[$k] = $true }
    foreach ($a in $v.CustomApps) {
        if ($a.InTray) { $keys['custom:' + $a.Path.ToLowerInvariant()] = $true }
    }
    return $keys
}

function Get-VersionKeepOpenKeys {
    # The companion keys a version leaves running when its game exits.
    param([string]$Version)
    $keys = @{}
    $v = $cfg.Versions[$Version]
    if (-not $v) { return $keys }
    foreach ($k in @($v.KeepOpenApps)) { $keys[$k] = $true }
    foreach ($a in $v.CustomApps) {
        if ($a.KeepOpen) { $keys['custom:' + $a.Path.ToLowerInvariant()] = $true }
    }
    return $keys
}

function Write-Settings {
    if (@($script:Companions).Count -eq 0) {
        Write-Log 'apps      : none chosen - pick some in SLCLauncher'
    }
    foreach ($app in $script:Companions) {
        if ($app.Exe) {
            Write-Log ("{0,-10}: {1}" -f $app.Name, $app.Exe)
        } elseif ($app.Custom) {
            Write-Log ("{0,-10}: not found at {1} - skipping" -f $app.Name, $app.Configured)
        } else {
            # Not a fault: the companion apps are launched only if you have them.
            Write-Log ("{0,-10}: not installed - skipping" -f $app.Name)
        }
    }
    foreach ($key in $cfg.Versions.Keys) {
        $names = @(Get-VersionCompanions $key | ForEach-Object { $_.Name })
        $list  = if ($names.Count) { $names -join ', ' } else { 'nothing' }
        $quit  = if ($cfg.Versions[$key].QuitWithWow) { 'closes them' } else { 'leaves them open' }
        Write-Log ("{0,-10}: starts {1}; exiting {2}" -f $key, $list, $quit)
        $tray  = Get-VersionTrayKeys $key
        $trayN = @(Get-VersionCompanions $key | Where-Object { $tray.ContainsKey($_.Key) } | ForEach-Object { $_.Name })
        if ($trayN.Count) { Write-Log ("{0,-10}  in the tray: {1}" -f '', ($trayN -join ', ')) }
        $keep  = Get-VersionKeepOpenKeys $key
        $keepN = @(Get-VersionCompanions $key | Where-Object { $keep.ContainsKey($_.Key) } | ForEach-Object { $_.Name })
        if ($cfg.Versions[$key].QuitWithWow -and $keepN.Count) {
            Write-Log ("{0,-10}  kept open: {1}" -f '', ($keepN -join ', '))
        }
    }
    Write-Log "watching  : $($cfg.GamePattern)  every $($cfg.PollSeconds)s"
    Write-Log "delay     : $($cfg.LaunchDelaySeconds)s after the game is spotted"
    if ($cfg.QuitGraceSeconds -gt 0) {
        Write-Log "quit-with-wow: stopping anything still up after $($cfg.QuitGraceSeconds)s"
    } else {
        Write-Log 'quit-with-wow: asking only'
    }
}

function Test-GamePattern {
    param([string]$Pattern)
    try { $null = [regex]::new($Pattern); return $true } catch { return $false }
}

function Update-Settings {
    # config.json changed underneath us -- most likely the settings app
    # saving. Anything wrong with the new settings leaves the current ones in
    # force, rather than a watcher that falls back to defaults or stops dead
    # because of one bad save.
    param([string]$Stamp)

    # Recorded whatever the outcome, so a file that stays broken is reported
    # once rather than once a second. The next save changes the stamp again.
    $script:ConfigStamp = $Stamp

    try {
        $new = Read-Config
    } catch {
        Write-Log "config.json changed but cannot be read - keeping the current settings: $_"
        return
    }
    if (-not (Test-GamePattern $new.GamePattern)) {
        Write-Log "config.json changed but GamePattern is not a valid regex - keeping the current settings"
        return
    }
    $set = New-CompanionSet $new

    # Carry over which programs of your own this watcher started, so that
    # saving mid-session does not stop quit-with-wow closing them afterwards.
    foreach ($app in $set) {
        foreach ($old in $script:Companions) {
            if ($old.Custom -and $app.Custom -and $old.Exe -eq $app.Exe) {
                if ($old.LaunchedByUs) { $app.LaunchedByUs = $true }
                if ($old.Process)      { $app.Process = $old.Process }
            }
        }
    }

    $script:cfg        = $new
    $script:Companions = $set
    New-Item -ItemType Directory -Force -Path (Split-Path $cfg.LogFile) | Out-Null
    Write-Log 'settings changed - reloaded config.json, effective from the next game launch'
    Write-Settings
}

# ----------------------------------------------------------------- updates --
# At most one request a day, to GitHub's public "latest release" address, with
# nothing in it but a User-Agent naming this version. Never while the game is
# running, and not in the first minutes after logon, when everything else is
# starting too. The answer goes in update.json -- not config.json, which the
# watcher would take for a settings change -- where the settings window reads
# it for the "Update available" line in its header.
#
# A newer version is announced with one Windows notification, once per
# version; the settings window is where it is downloaded and installed.
$script:ReleaseApi       = 'https://api.github.com/repos/Laxxzz/SLCLauncher/releases/latest'
$script:UpdateStatePath  = Join-Path $PSScriptRoot 'update.json'
$script:UpdateEvery      = New-TimeSpan -Hours 24
$script:UpdateRetry      = New-TimeSpan -Hours 1
$script:UpdateTimeout    = New-TimeSpan -Seconds 20
$script:UpdateCheck      = $null
$script:NoticePending    = $false

function ConvertTo-ReleaseVersion {
    # "v2.2.0" -> 2.2.0. Anything that is not a plain version is $null, and
    # never counts as newer.
    param([string]$Tag)
    $v = $null
    if ([version]::TryParse(($Tag.Trim() -replace '^[vV]', ''), [ref]$v)) { return $v }
    return $null
}

function Read-UpdateState {
    $s = $null
    if (Test-Path -LiteralPath $script:UpdateStatePath) {
        try { $s = Get-Content -LiteralPath $script:UpdateStatePath -Raw | ConvertFrom-Json } catch { }
    }
    if (-not $s) { $s = New-Object PSObject }
    foreach ($k in 'LastCheck', 'LatestVersion', 'ReleaseUrl', 'NotifiedVersion') {
        if (-not $s.PSObject.Properties[$k]) { $s | Add-Member -NotePropertyName $k -NotePropertyValue '' }
    }
    return $s
}

function Write-UpdateState {
    # Beside the real file, then moved over it, as the settings window saves
    # config.json: the window reads this file too.
    param($State)
    try {
        $temp = "$($script:UpdateStatePath).saving"
        [System.IO.File]::WriteAllText($temp, (ConvertTo-Json -InputObject $State),
                                       (New-Object System.Text.UTF8Encoding($false)))
        Move-Item -LiteralPath $temp -Destination $script:UpdateStatePath -Force
    } catch {
        Write-Log "could not save update.json: $_"
    }
}

function Get-NextUpdateCheck {
    # A day after the last check, whoever made it -- the settings window checks
    # too -- and never sooner than a few minutes after the watcher starts.
    $soonest = $script:WatcherStarted.AddMinutes(3)
    $last = [datetime]::MinValue
    $stamp = "$((Read-UpdateState).LastCheck)"
    if ($stamp) {
        try { $last = [datetime]::Parse($stamp, $null, 'RoundtripKind').ToLocalTime() } catch { }
    }
    $next = $last + $script:UpdateEvery
    if ($next -lt $soonest) { return $soonest }
    return $next
}

function Start-UpdateCheck {
    try {
        # Windows PowerShell 5.1 still offers TLS 1.0 first; GitHub wants 1.2.
        [Net.ServicePointManager]::SecurityProtocol =
            [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $client = New-Object System.Net.WebClient
        $client.Headers['User-Agent'] = "SLCLauncher/$SLCLauncherVersion"
        $client.Headers['Accept']     = 'application/vnd.github+json'
        # Asynchronous, so a slow network never holds up spotting the game.
        # The loop looks in on it once a poll.
        $script:UpdateCheck = @{
            Client   = $client
            Task     = $client.DownloadStringTaskAsync($script:ReleaseApi)
            Deadline = (Get-Date) + $script:UpdateTimeout
        }
    } catch {
        Write-Log "update check could not start: $_"
        $script:NextUpdateCheck = (Get-Date) + $script:UpdateRetry
    }
}

function Complete-UpdateCheck {
    # Called once a poll while a check is out. Returns without doing anything
    # until the answer is in, or the deadline passes.
    $check = $script:UpdateCheck
    if (-not $check.Task.IsCompleted) {
        if ((Get-Date) -lt $check.Deadline) { return }
        $check.Client.CancelAsync()
        Write-Log 'update check timed out - trying again in an hour'
        $script:UpdateCheck     = $null
        $script:NextUpdateCheck = (Get-Date) + $script:UpdateRetry
        return
    }
    $script:UpdateCheck = $null
    $check.Client.Dispose()

    if ($check.Task.IsFaulted -or $check.Task.IsCanceled) {
        $why = if ($check.Task.Exception) { $check.Task.Exception.GetBaseException().Message } else { 'cancelled' }
        Write-Log "update check failed - trying again in an hour: $why"
        $script:NextUpdateCheck = (Get-Date) + $script:UpdateRetry
        return
    }

    try {
        $release = $check.Task.Result | ConvertFrom-Json
    } catch {
        Write-Log "update check gave an unreadable answer - trying again in an hour"
        $script:NextUpdateCheck = (Get-Date) + $script:UpdateRetry
        return
    }

    $state = Read-UpdateState
    $state.LastCheck     = (Get-Date).ToUniversalTime().ToString('o')
    $state.LatestVersion = "$($release.tag_name)" -replace '^[vV]', ''
    $state.ReleaseUrl    = "$($release.html_url)"
    Write-UpdateState $state
    $script:NextUpdateCheck = Get-NextUpdateCheck

    $latest = ConvertTo-ReleaseVersion $state.LatestVersion
    if ($latest -and $latest -gt [version]$SLCLauncherVersion) {
        Write-Log "update    : $($state.LatestVersion) is available (this is $SLCLauncherVersion)"
        $script:NoticePending = $true
    }
}

function Show-UpdateNotice {
    # Once per version. The settings window marks a version as told, too, when
    # it shows it -- someone who has already seen it there needs no reminder.
    $script:NoticePending = $false
    $state = Read-UpdateState
    if (-not $state.LatestVersion -or $state.NotifiedVersion -eq $state.LatestVersion) { return }

    # SLCLauncher.exe draws the notification: a Windows one, from an app with
    # a name and icon, that opens the settings window when clicked.
    $app = Join-Path $PSScriptRoot 'SLCLauncher.exe'
    if (-not (Test-Path -LiteralPath $app)) { return }
    try {
        Start-Process -FilePath $app -ArgumentList '--update-available', $state.LatestVersion
        Write-Log "update    : notified about $($state.LatestVersion)"
    } catch {
        Write-Log "update notification failed: $_"
    }
    $state.NotifiedVersion = $state.LatestVersion
    Write-UpdateState $state
}

function Invoke-UpdateTick {
    # The whole of the update work, given one look per poll while the game is
    # not running. Almost always this is one comparison of two times.
    if ($script:UpdateCheck) { Complete-UpdateCheck; return }
    if ($script:NoticePending) { Show-UpdateNotice; return }
    if ($cfg.CheckForUpdates -and (Get-Date) -ge $script:NextUpdateCheck) { Start-UpdateCheck }
}

# -------------------------------------------------------------------- main --
if ($configError) {
    Write-Log "ignoring unreadable config.json: $configError"
}

# Validate the pattern before the loop, or a typo throws once a second forever.
if (-not (Test-GamePattern $cfg.GamePattern)) {
    Write-Log "FATAL: GamePattern is not a valid regex: $($cfg.GamePattern)"
    exit 1
}

$script:Companions = New-CompanionSet $cfg

Write-Log "watcher started (pid $PID)"
Write-Log "version   : $SLCLauncherVersion"
Write-Settings
if (-not $cfg.CheckForUpdates) { Write-Log 'updates   : not checking (CheckForUpdates is off)' }

$script:WatcherStarted  = Get-Date
$script:NextUpdateCheck = Get-NextUpdateCheck

# The watcher can start mid-session: at logon with the game already up, or when
# the heartbeat revives it after a kill. Waiting for a fresh launch that already
# happened would leave it dormant for the rest of the session, so catch up
# instead -- game up and the apps down is the state this tool exists to fix.
#
# Each version is tracked on its own: Retail starting launches Retail's apps
# even with Anniversary already open, and Anniversary closing closes only what
# Anniversary started and nothing still running wants.
function Start-NewGames {
    # Launches for each version among the new processes, once per version.
    param([hashtable]$Games, [object[]]$Ids, [switch]$Immediate)
    $done = @{}
    foreach ($id in $Ids) {
        $version = $Games[$id]
        if (-not $version) {
            Write-Log "game detected (pid $id) - not a version SLCLauncher has settings for, nothing launched"
            continue
        }
        if ($done.ContainsKey($version)) { continue }
        $done[$version] = $true
        Write-Log "$version detected (pid $id)"
        Invoke-CompanionLaunch -Version $version -Immediate:$Immediate
    }
}

$knownGames = Get-RunningGames
if ($knownGames.Count -gt 0) {
    Write-Log 'game already running at startup'
    Start-NewGames $knownGames @($knownGames.Keys) -Immediate
}

while ($true) {
    # While an app's window is awaited, look for it four times a second, so it
    # is gone almost as soon as it is drawn; otherwise just sleep.
    $wake = (Get-Date).AddSeconds($cfg.PollSeconds)
    do {
        if ($script:TrayWatches.Count -gt 0) {
            Start-Sleep -Milliseconds 250
            try { Invoke-TrayTick } catch { Write-Log "start in tray failed: $_"; $script:TrayWatches.Clear() }
        } else {
            $left = [int]($wake - (Get-Date)).TotalMilliseconds
            if ($left -gt 0) { Start-Sleep -Milliseconds $left }
        }
    } while ((Get-Date) -lt $wake)

    $stamp = Get-ConfigStamp
    if ($stamp -ne $script:ConfigStamp) { Update-Settings $stamp }

    try {
        $games = Get-RunningGames $knownGames
    } catch {
        Write-Log "process query failed: $_"
        continue
    }

    $isRunning = $games.Count -gt 0
    $newIds    = @($games.Keys | Where-Object { -not $knownGames.ContainsKey($_) })
    if ($newIds.Count -gt 0) { Start-NewGames $games $newIds }

    # A version is gone once none of its processes are left; a restart that
    # overlaps the old process never looks gone, and is caught above instead.
    $before = @($knownGames.Values | Where-Object { $_ } | Sort-Object -Unique)
    $now    = @($games.Values | Where-Object { $_ })
    foreach ($version in $before) {
        if ($now -contains $version) { continue }
        Write-Log "$version exited"
        if (-not $cfg.Versions[$version].QuitWithWow) { continue }
        $close = @(Get-CompanionsToClose $version @($now | Sort-Object -Unique))
        Stop-Companions -GraceSeconds $cfg.QuitGraceSeconds -Apps $close
    }

    $knownGames = $games

    # A check already out is still collected mid-game; its notice waits.
    if (-not $isRunning -or $script:UpdateCheck) {
        try { Invoke-UpdateTick } catch { Write-Log "update check failed: $_" }
    }
}
