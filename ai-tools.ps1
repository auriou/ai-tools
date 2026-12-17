#Requires -Version 5.1

<#
.SYNOPSIS
    Install, update, and diagnose local AI tools on Windows.

    Managed tools:
    - RTK
    - Token Optimizer MCP + dashboard
    - Serena + dashboard
    - Codebase Memory MCP + Graph UI
    - REA (Android APK reverse engineering MCP)

    The script installs itself in:
    %USERPROFILE%\.ai-tools\bin\ai-tools.ps1

    and adds only:
    %USERPROFILE%\.ai-tools\bin
    to the user PATH.

.DESCRIPTION
    FIRST RUN
        - explains the purpose of each tool;
        - offers "Install all" or individual tool selection;
        - saves the selection in ~/.ai-tools/state/installed.json.

    SUBSEQUENT RUNS
        - reuses the saved selection;
        - checks installed and available versions;
        - updates only what needs updating;
        - checks/repairs MCP configuration for VS Code / VS Code Insiders / Codex;
        - updates the state file.

    RUNNING A DOWNLOADED COPY
        - if the manager is already installed, an external copy updates only
            the installed script and exits without changing tools or configuration;
        - run 'ai-tools -All' afterward to install or update all tools;
        - diagnostic mode never copies the script.

    MAIN PARAMETERS
    .\ai-tools.ps1
        Shows the menu: updates, reinstallation, dashboards, diagnostics, or uninstallation.

    .\ai-tools.ps1 -ForceReinstall -All
        Reinstalls all tools, even if they are up to date.

    .\ai-tools.ps1 -ForceReinstall -Tools Serena,TokenOptimizer
        Reinstalls only the specified tools.

    .\ai-tools.ps1 -check
        Diagnostics only; no installation or updates.

    .\ai-tools.ps1 -verbose
        Shows versions, prerequisites, paths, and technical commands.

    .\ai-tools.ps1 -ChooseTools
        Reopens managed tool selection.

    .\ai-tools.ps1 -All
        Selects all four tools without prompting.

    .\ai-tools.ps1 -Tools RTK,TokenOptimizer,Serena,CodebaseMemory,REA
        Explicit selection, useful for automation.

    .\ai-tools.ps1 dash
        Shows managed tool dashboards and asks which one to launch.

    .\ai-tools.ps1 dash token
    .\ai-tools.ps1 dash serena
    .\ai-tools.ps1 dash graph
        Launches the requested dashboard directly.

    .\ai-tools.ps1 dash rtk
        Shows RTK savings with 'rtk gain'.

    .\ai-tools.ps1 -UI TokenOptimizer
    .\ai-tools.ps1 -UI Serena
    .\ai-tools.ps1 -UI CodebaseMemory
        Launches the requested interface (automation compatibility).

.NOTES
    - RTK uses the latest GitHub Windows x64 release.
    - Token Optimizer is managed through npm.
    - Serena is managed through uv.
    - Codebase Memory uses its native installer/updater.
    - installed.json is a state log, NOT the source of truth:
        every run also checks actual binaries / package managers.
#>

[CmdletBinding()]
param(
    [switch]$Check,
    [switch]$ChooseTools,
    [switch]$All,
    [switch]$ForceReinstall,

    [ValidateSet("RTK","TokenOptimizer","Serena","CodebaseMemory","REA")]
    [string[]]$Tools,

    [ValidateSet("RTK","TokenOptimizer","Serena","CodebaseMemory","REA")]
    [string]$UI,

    [Parameter(Position=0)]
    [ValidateSet("dash")]
    [string]$Command,

    [Parameter(Position=1)]
    [ValidateSet("token","serena","graph","rtk")]
    [string]$Dashboard,

    [switch]$SkipDashboardBuild,
    [switch]$SkipPrerequisiteInstall
)

$AiToolsVersion = "1.1.4"

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"

# ===========================================================================
# Managed locations
# ===========================================================================

$AiRoot     = Join-Path $env:USERPROFILE ".ai-tools"
$BinDir     = Join-Path $AiRoot "bin"
$StateDir   = Join-Path $AiRoot "state"
$AppsDir    = Join-Path $AiRoot "apps"
$LogsDir    = Join-Path $AiRoot "logs"

$InstalledStatePath = Join-Path $StateDir "installed.json"
$ManagedScriptPath  = Join-Path $BinDir "ai-tools.ps1"

# RTK
$RtkOwner      = "rtk-ai"
$RtkRepo       = "rtk"
$RtkAssetName  = "rtk-x86_64-pc-windows-msvc.zip"
$RtkExe        = Join-Path $BinDir "rtk.exe"
$RtkApiLatest  = "https://api.github.com/repos/$RtkOwner/$RtkRepo/releases/latest"

# Token Optimizer
$TokenPackage       = "@ooples/token-optimizer-mcp"
$TokenDashboardRepo = "https://github.com/ooples/token-optimizer-mcp.git"
$TokenDashboardDir  = Join-Path $AppsDir "token-optimizer-dashboard"
$TokenDashboardBuildPath = Join-Path $StateDir "token-optimizer-dashboard-build.txt"

# Serena
$SerenaTool   = "serena-agent"
$SerenaBinDir = Join-Path $env:USERPROFILE ".local\bin"
$SerenaPypi   = "https://pypi.org/pypi/serena-agent/json"

# Codebase Memory
$CbmInstallDir   = Join-Path $env:LOCALAPPDATA "Programs\codebase-memory-mcp"
$CbmExe          = Join-Path $CbmInstallDir "codebase-memory-mcp.exe"
$ReaPrefix = Join-Path $AiRoot "npm"
$ReaExe = Join-Path $ReaPrefix "rea.cmd"
$ReaPackage = "rea-agents"

$CbmInstallerUrl = "https://raw.githubusercontent.com/DeusData/codebase-memory-mcp/main/install.ps1"
$CbmApiLatest    = "https://api.github.com/repos/DeusData/codebase-memory-mcp/releases/latest"

# Copilot global user instructions
$CopilotInstructionsDir = Join-Path $env:USERPROFILE ".copilot\instructions"
$AiInstructionFile      = Join-Path $CopilotInstructionsDir "ai-tools.instructions.md"
$CopilotHome             = if (-not [string]::IsNullOrWhiteSpace($env:COPILOT_HOME)) { $env:COPILOT_HOME } else { Join-Path $env:USERPROFILE ".copilot" }
$CopilotMcpConfigPath    = Join-Path $CopilotHome "mcp-config.json"

# Codex global user instructions
$CodexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $env:USERPROFILE ".codex" }
$CodexAgentsFile = Join-Path $CodexHome "AGENTS.md"

$AllToolNames = @("RTK","TokenOptimizer","Serena","CodebaseMemory","REA")
$InstallPlan = @{}
$SerenaPython = $null

# ===========================================================================
# Output
# ===========================================================================

function Write-Section([string]$Text,[switch]$Always) {
    if (-not $Always -and $VerbosePreference -ne "Continue") { return }
    Write-Host ""
    Write-Host ("=" * 78) -ForegroundColor DarkGray
    Write-Host " $Text" -ForegroundColor Cyan
    Write-Host ("=" * 78) -ForegroundColor DarkGray
}
function Write-OK([string]$Text)    { Write-Host "[OK]   $Text" -ForegroundColor Green }
function Write-Info([string]$Text)  {
    if ($VerbosePreference -eq "Continue") {
        Write-Host "[INFO] $Text" -ForegroundColor Cyan
    }
}
function Write-Warn2([string]$Text) { Write-Host "[WARN] $Text" -ForegroundColor Yellow }
function Write-Fail([string]$Text)  { Write-Host "[ERR]  $Text" -ForegroundColor Red }

function Show-ToolDescriptions {
    Write-Section "Available AI tools"

    Write-Host "1. RTK" -ForegroundColor Yellow
    Write-Host "   Purpose: reduce terminal output before it reaches the model."
    Write-Host "   Useful for: git, tests, logs, Docker, kubectl, and other verbose commands."
    Write-Host "   In short: 'show less'."
    Write-Host ""

    Write-Host "2. Token Optimizer" -ForegroundColor Yellow
    Write-Host "   Purpose: reduce the context returned by file reads and searches."
    Write-Host "   Useful for: smart_read, smart_grep, smart_glob, smart_diff, caching, reports."
    Write-Host "   In short: 'read less'."
    Write-Host ""

    Write-Host "3. Serena" -ForegroundColor Yellow
    Write-Host "   Purpose: navigate code by symbols instead of reading entire files."
    Write-Host "   Useful for: classes, functions, methods, definitions, and references."
    Write-Host "   In short: 'go straight to the right symbol'."
    Write-Host ""

    Write-Host "4. Codebase Memory" -ForegroundColor Yellow
    Write-Host "   Purpose: build structured memory of the repository and its relationships."
    Write-Host "   Useful for: architecture, dependencies, calls, impact, and semantic search."
    Write-Host "   Includes a local Graph UI."
    Write-Host "   In short: 'understand the whole repository'."
    Write-Host ""
    Write-Host "5. REA" -ForegroundColor Yellow
    Write-Host "   Purpose: analyze Android APKs and software through an MCP server."
    Write-Host "   Installs to user profile and configures Codex."
    Write-Host ""

    Write-Host "How they work together:" -ForegroundColor White
    Write-Host "   RTK -> terminal | Token Optimizer -> context | Serena -> symbols | Codebase Memory -> architecture"
}

# ===========================================================================
# Directories / PATH / helpers
# ===========================================================================

function Ensure-AiDirectories {
    foreach ($d in @($AiRoot,$BinDir,$StateDir,$AppsDir,$LogsDir)) {
        New-Item -ItemType Directory -Path $d -Force | Out-Null
    }
}

function Refresh-ProcessPath {
    $machine = [Environment]::GetEnvironmentVariable("Path","Machine")
    $user    = [Environment]::GetEnvironmentVariable("Path","User")
    $env:Path = "$machine;$user"
}

function Add-UserPath([string]$PathToAdd) {
    if ([string]::IsNullOrWhiteSpace($PathToAdd)) { return }
    if (-not (Test-Path $PathToAdd)) {
        Write-Warn2 "PATH not updated because the directory does not exist: $PathToAdd"
        return
    }

    if ($Check) {
        $env:Path = "$PathToAdd;$env:Path"
        return
    }

    $current = [Environment]::GetEnvironmentVariable("Path","User")
    $entries = @()
    if ($current) {
        $entries = $current -split ";" | Where-Object { $_ -and $_.Trim() }
    }

    $target = $PathToAdd.Trim().TrimEnd("\")
    $exists = $false
    foreach ($entry in $entries) {
        $expanded = [Environment]::ExpandEnvironmentVariables($entry.Trim().Trim('"')).TrimEnd("\")
        if ($expanded -ieq $target) {
            $exists = $true
            break
        }
    }

    if (-not $exists) {
        $newValue = (($entries + $PathToAdd) -join ";")
        [Environment]::SetEnvironmentVariable("Path",$newValue,"User")
        Write-OK "Added to the user PATH: $PathToAdd"
    } else {
        Write-Info "Already in the user PATH: $PathToAdd"
    }

    Refresh-ProcessPath
}

function Ensure-CodexCliPath {
    # The Codex Windows app installs its CLI in a versioned subdirectory of
    # %LOCALAPPDATA%\OpenAI\Codex\bin. Discover it instead of hardcoding
    # a directory that changes with each update.
    $codexBinRoot = Join-Path $env:LOCALAPPDATA "OpenAI\Codex\bin"
    if (-not (Test-Path $codexBinRoot)) { return $false }

    $codexExe = Get-ChildItem -LiteralPath $codexBinRoot -Recurse -Filter "codex.exe" -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending |
        Select-Object -First 1

    if (-not $codexExe) { return $false }

    if ($Check) {
        # Diagnostics must not modify the user PATH.
        $env:Path = "$($codexExe.DirectoryName);$env:Path"
    } else {
        Add-UserPath $codexExe.DirectoryName
    }
    Write-Info "Codex CLI detected: $($codexExe.FullName)"
    return $true
}

function Test-Command([string]$Name) {
    return $null -ne (Get-Command $Name -ErrorAction SilentlyContinue)
}

function Invoke-External {
    param(
        [Parameter(Mandatory=$true)][string]$Command,
        [Parameter(ValueFromRemainingArguments=$true)][string[]]$Arguments
    )
    Write-Host "       > $Command $($Arguments -join ' ')" -ForegroundColor DarkGray
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "Command failed ($LASTEXITCODE): $Command $($Arguments -join ' ')"
    }
}

function Invoke-ExternalWithRetry {
    param(
        [Parameter(Mandatory=$true)][string]$Operation,
        [Parameter(Mandatory=$true)][scriptblock]$Action
    )
    try {
        & $Action
    } catch {
        Write-Warn2 "$Operation failed; retrying once in 2 seconds. $($_.Exception.Message)"
        Start-Sleep -Seconds 2
        & $Action
    }
}

function Normalize-Version([string]$Version) {
    if ([string]::IsNullOrWhiteSpace($Version)) { return $null }
    $m = [regex]::Match($Version, 'v?(\d+\.\d+\.\d+(?:[-+][0-9A-Za-z\.-]+)?)')
    if ($m.Success) { return $m.Groups[1].Value }
    return $Version.Trim().TrimStart("v")
}

function Compare-VersionText([string]$A,[string]$B) {
    $na = Normalize-Version $A
    $nb = Normalize-Version $B
    if (-not $na -or -not $nb) { return $false }
    return ($na -eq $nb)
}

function Get-GitHubLatestRelease([string]$Url,[string]$UserAgent = "ai-tools-updater") {
    $headers = @{
        "User-Agent" = $UserAgent
        "Accept"     = "application/vnd.github+json"
    }
    return Invoke-RestMethod -Uri $Url -Headers $headers
}

# ===========================================================================
# Persistent state
# ===========================================================================

function New-DefaultState {
    return @{
        schemaVersion  = 1
        selectedTools  = @()
        lastRun        = $null
        tools          = @{}
    }
}

function Load-State {
    if (-not (Test-Path $InstalledStatePath)) {
        return New-DefaultState
    }

    try {
        $raw = Get-Content $InstalledStatePath -Raw
        if ([string]::IsNullOrWhiteSpace($raw)) { return New-DefaultState }
        $obj = $raw | ConvertFrom-Json

        $state = New-DefaultState
        if ($obj.schemaVersion) { $state.schemaVersion = [int]$obj.schemaVersion }
        if ($obj.selectedTools) { $state.selectedTools = @($obj.selectedTools) }
        if ($obj.lastRun)       { $state.lastRun = [string]$obj.lastRun }

        if ($obj.tools) {
            foreach ($p in $obj.tools.PSObject.Properties) {
                $entry = @{}
                foreach ($ep in $p.Value.PSObject.Properties) {
                    $entry[$ep.Name] = $ep.Value
                }
                $state.tools[$p.Name] = $entry
            }
        }
        return $state
    } catch {
        $backup = "$InstalledStatePath.corrupt.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        if ($Check) {
            Write-Warn2 "Cannot read installed.json. Running diagnostics with empty state."
        } else {
            Copy-Item $InstalledStatePath $backup -Force -ErrorAction SilentlyContinue
            Write-Warn2 "Cannot read installed.json. Backup: $backup"
        }
        return New-DefaultState
    }
}

function Save-State($State) {
    $State.lastRun = (Get-Date).ToString("o")
    $json = $State | ConvertTo-Json -Depth 20
    [IO.File]::WriteAllText($InstalledStatePath,$json,(New-Object Text.UTF8Encoding($false)))
}

function Set-ToolState($State,[string]$Tool,[string]$Installed,[string]$Latest,[string]$Status,[bool]$WasUpdated=$false) {
    $previousInstalled = $null
    if ($State.tools.ContainsKey($Tool)) {
        $previousInstalled = [string]$State.tools[$Tool].installed
    }

    $updatedFrom = if ($WasUpdated -and $previousInstalled -and $Installed -and $previousInstalled -ne $Installed) { $previousInstalled } else { $null }
    $State.tools[$Tool] = @{
        installed   = $Installed
        latest      = $Latest
        status      = $Status
        updatedFrom = $updatedFrom
        lastChecked = (Get-Date).ToString("o")
    }
}

# ===========================================================================
# Script self-installation
# ===========================================================================

function Install-Self([switch]$UpdateOnly) {
    if (-not $UpdateOnly) {
        Ensure-AiDirectories
        Add-UserPath $BinDir
    }

    $source = $MyInvocation.ScriptName
    if ([string]::IsNullOrWhiteSpace($source) -or -not (Test-Path -LiteralPath $source -PathType Leaf)) {
        $source = $PSCommandPath
    }

    if ($source -and (Test-Path -LiteralPath $source -PathType Leaf)) {
        $sourceFull = [IO.Path]::GetFullPath($source)
        $destFull   = [IO.Path]::GetFullPath($ManagedScriptPath)

        if ($sourceFull -ine $destFull) {
            Copy-Item -LiteralPath $sourceFull -Destination $ManagedScriptPath -Force
            if ($UpdateOnly) {
                Write-OK "Manager script updated to ai-tools ${AiToolsVersion}: $ManagedScriptPath"
            } else {
                Write-OK "ai-tools $AiToolsVersion installed: $ManagedScriptPath"
            }
        }
    }

    if ($UpdateOnly) { return }

    # A .cmd wrapper enables the "ai-tools" command in CMD/PowerShell.
    $cmdPath = Join-Path $BinDir "ai-tools.cmd"
    $cmd = '@echo off' + "`r`n" +
           'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0ai-tools.ps1" %*' + "`r`n"
    [IO.File]::WriteAllText($cmdPath,$cmd,(New-Object Text.ASCIIEncoding))
}

# ===========================================================================
# Interactive selection
# ===========================================================================

function Read-YesNo([string]$Question,[bool]$DefaultYes=$true) {
    $suffix = if ($DefaultYes) { "[Y/n]" } else { "[y/N]" }
    while ($true) {
        $r = Read-Host "$Question $suffix"
        if ([string]::IsNullOrWhiteSpace($r)) { return $DefaultYes }
        switch ($r.Trim().ToLowerInvariant()) {
            "o"   { return $true }
            "oui" { return $true }
            "y"   { return $true }
            "yes" { return $true }
            "n"   { return $false }
            "non" { return $false }
            "no"  { return $false }
        }
        Write-Warn2 "Please answer Y or N."
    }
}

function Select-ToolsInteractive([string]$Action = "Install") {
    Show-ToolDescriptions

    Write-Host ""
    Write-Host "What would you like to do?" -ForegroundColor White
    Write-Host "  [A] $Action all tools"
    Write-Host "  [C] Choose individual tools"
    Write-Host "  [Q] Quit"
    Write-Host ""

    while ($true) {
        $choice = (Read-Host "Choice [A/C/Q]").Trim().ToUpperInvariant()
        if (-not $choice) { $choice = "A" }

        switch ($choice) {
            "A" { return @($AllToolNames) }
            "C" {
                $selected = @()
                $defaultYes = $Action -ne "Uninstall"
                if (Read-YesNo "$Action RTK ?" $defaultYes) {
                    $selected += "RTK"
                }
                if (Read-YesNo "$Action Token Optimizer ?" $defaultYes) {
                    $selected += "TokenOptimizer"
                }
                if (Read-YesNo "$Action Serena ?" $defaultYes) {
                    $selected += "Serena"
                }
                if (Read-YesNo "$Action Codebase Memory ?" $defaultYes) {
                    $selected += "CodebaseMemory"
                }
                if (Read-YesNo "$Action REA (Android reverse engineering) ?" $defaultYes) {
                    $selected += "REA"
                }
                return $selected
            }
            "Q" { return @() }
            default { Write-Warn2 "Invalid choice." }
        }
    }
}

function Resolve-SelectedTools($State) {
    if ($All) {
        return @($AllToolNames)
    }

    if ($Tools -and $Tools.Count -gt 0) {
        return @($Tools | Select-Object -Unique)
    }

    if ($ForceReinstall) {
        return @(Select-ToolsInteractive "Reinstall")
    }
    if ($Check -and (-not $State.selectedTools -or $State.selectedTools.Count -eq 0)) {
        return @($AllToolNames)
    }

    if ($ChooseTools -or -not $State.selectedTools -or $State.selectedTools.Count -eq 0) {
        return @(Select-ToolsInteractive)
    }

    return @($State.selectedTools)
}

function Read-MainAction {
    Write-Section "AI Tools" -Always
    Write-Host "  [1] Install / update"
    Write-Host "  [2] Force reinstallation"
    Write-Host "  [3] Dashboards"
    Write-Host "  [4] Diagnostics"
    Write-Host "  [5] Uninstall tools"
    Write-Host "  [Q] Quit"
    while ($true) {
        switch ((Read-Host "Choice [1-5/Q]").Trim().ToLowerInvariant()) {
            "1" { return "update" }
            "2" { return "reinstall" }
            "3" { return "dash" }
            "4" { return "check" }
            "5" { return "uninstall" }
            "q" { return "quit" }
            default { Write-Warn2 "Invalid choice." }
        }
    }
}

function Uninstall-Tools([string[]]$Selected) {
    Write-Warn2 "Tool data, dashboards, prerequisites, and assistant configuration will be kept."
    Write-Warn2 "Existing MCP entries may still launch tools; npx can download Token Optimizer again."
    if (-not (Read-YesNo "Uninstall $($Selected -join ', ') ?" $false)) { return }
    $State = Load-State
    Ensure-AiDirectories

    $failed = $false
    foreach ($tool in $Selected) {
        try {
            switch ($tool) {
                "RTK" { if (Test-Path -LiteralPath $RtkExe) { Remove-Item -LiteralPath $RtkExe -Force } }
                "TokenOptimizer" { Invoke-External npm "uninstall" "-g" $TokenPackage }
                "Serena" {
                    if (-not (Test-Command "uv")) { throw "uv is missing." }
                    $installedTools = & uv tool list
                    if ($LASTEXITCODE -ne 0) { throw "uv tool list failed ($LASTEXITCODE)." }
                    if (($installedTools | Out-String) -match '(?m)^serena-agent\s') {
                        Invoke-External uv "tool" "uninstall" $SerenaTool
                    }
                }
                "CodebaseMemory" { if (Test-Path -LiteralPath $CbmExe) { Remove-Item -LiteralPath $CbmExe -Force } }
                "REA" {
                    if (Test-Path -LiteralPath $ReaExe) { Invoke-External npm "uninstall" "--global" "--prefix" $ReaPrefix $ReaPackage }
                    Write-Warn2 "REA MCP registrations remain in your user config; use the official REA uninstall workflow if desired."
                }
            }
        } catch {
            Write-Fail "Cannot uninstall $tool : $($_.Exception.Message)"
            $failed = $true
            continue
        }
        $State.selectedTools = @($State.selectedTools | Where-Object { $_ -ne $tool })
        $State.tools.Remove($tool)
        Save-State $State
        Write-OK "$tool uninstalled."
    }
    if ($failed) { throw "One or more tools could not be uninstalled." }
}

# ===========================================================================
# Prerequisites
# ===========================================================================

function Ensure-Winget {
    if (-not (Test-Command "winget")) {
        throw "winget is missing. Install 'App Installer' from Microsoft Store and try again."
    }
}

function Ensure-Git {
    if (Test-Command "git") {
        Write-Info "Git : $((& git --version) -join ' ')"
        return
    }
    if ($Check) {
        Write-Warn2 "Git is missing."
        return
    }
    if ($SkipPrerequisiteInstall) { throw "Git is missing." }

    Ensure-Winget
    Write-Info "Installing Git..."
    Invoke-External winget "install" "--id" "Git.Git" "-e" "--accept-package-agreements" "--accept-source-agreements"
    Refresh-ProcessPath
    if (Test-Path "$env:ProgramFiles\Git\cmd") { Add-UserPath "$env:ProgramFiles\Git\cmd" }
}

function Ensure-Node {
    if ((Test-Command "node") -and (Test-Command "npm") -and (Test-Command "npx")) {
        Write-Info "Node : $(& node --version) / npm $(& npm --version)"
        if (-not $Check -and -not (Test-Path "$env:APPDATA\npm")) {
            New-Item -ItemType Directory -Path "$env:APPDATA\npm" -Force | Out-Null
        }
        Add-UserPath "$env:APPDATA\npm"
        return
    }

    if ($Check) {
        Write-Warn2 "Node/npm/npx are missing or incomplete."
        return
    }
    if ($SkipPrerequisiteInstall) { throw "Node/npm/npx are missing." }

    Ensure-Winget
    Write-Info "Installing Node.js LTS..."
    Invoke-External winget "install" "--id" "OpenJS.NodeJS.LTS" "-e" "--accept-package-agreements" "--accept-source-agreements"
    Refresh-ProcessPath
    if (Test-Path "$env:ProgramFiles\nodejs") { Add-UserPath "$env:ProgramFiles\nodejs" }
    if (Test-Path "$env:APPDATA\npm") { Add-UserPath "$env:APPDATA\npm" }
}

function Ensure-Uv {
    if (Test-Command "uv") {
        Write-Info "uv : $(& uv --version)"
        if (Test-Path $SerenaBinDir) { Add-UserPath $SerenaBinDir }
        return
    }

    if ($Check) {
        Write-Warn2 "uv is missing."
        return
    }
    if ($SkipPrerequisiteInstall) { throw "uv is missing." }

    Ensure-Winget
    Write-Info "Installing uv..."
    Invoke-External winget "install" "--id" "astral-sh.uv" "-e" "--accept-package-agreements" "--accept-source-agreements"
    Refresh-ProcessPath
    if (Test-Path $SerenaBinDir) { Add-UserPath $SerenaBinDir }
}

# ===========================================================================
# Install preflight
# ===========================================================================

function Get-InstallArchitecture {
    switch ([Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()) {
        "X64"   { return "amd64" }
        "Arm64" { return "arm64" }
        default { throw "Unsupported Windows architecture: $([Runtime.InteropServices.RuntimeInformation]::OSArchitecture)" }
    }
}

function Assert-ReleaseAsset($Release,[string]$Name) {
    if (-not $Release.tag_name -or -not ($Release.assets | Where-Object { $_.name -eq $Name -and $_.browser_download_url })) {
        throw "Release $($Release.tag_name) has no asset for this platform: $Name"
    }
}

function Initialize-InstallPlan([string[]]$Selected) {
    $script:InstallPlan = @{}
    if ($Selected -contains "RTK") {
        $arch = Get-InstallArchitecture
        $target = if ($arch -eq "amd64") { "x86_64" } else { "aarch64" }
        $script:RtkAssetName = "rtk-$target-pc-windows-msvc.zip"
        $release = Get-GitHubLatestRelease $RtkApiLatest
        Assert-ReleaseAsset $release $RtkAssetName
        $script:InstallPlan.RTK = $release
    }
    if ($Selected -contains "TokenOptimizer") {
        $package = Invoke-RestMethod -Uri "https://registry.npmjs.org/$([uri]::EscapeDataString($TokenPackage))/latest"
        if (-not $package.version) { throw "Cannot determine the Token Optimizer target version." }
        $script:InstallPlan.TokenOptimizer = $package
    }
    if ($Selected -contains "Serena") {
        $package = Invoke-RestMethod -Uri $SerenaPypi
        if (-not $package.info.version -or -not $package.info.requires_python) {
            throw "Serena metadata is missing its version or Python requirements."
        }
        $script:InstallPlan.Serena = $package.info
    }
    if ($Selected -contains "CodebaseMemory") {
        $arch = Get-InstallArchitecture
        $release = Get-GitHubLatestRelease $CbmApiLatest
        Assert-ReleaseAsset $release "codebase-memory-mcp-windows-$arch.zip"
        Assert-ReleaseAsset $release "checksums.txt"
        $script:InstallPlan.CodebaseMemory = $release
    }
}

function Find-CompatiblePython([string]$Requires) {
    # Windows PowerShell promotes redirected native stderr to an error under Stop.
    $ErrorActionPreference = "Continue"
    $python = (& uv python find --no-project --no-python-downloads $Requires 2>$null | Out-String).Trim()
    if ($LASTEXITCODE -eq 0 -and $python) { return $python }
    return $null
}

function Show-RequiredPrerequisites([string[]]$Selected) {
    Write-Section "Prerequisites to install / update if missing or incompatible" -Always
    if ($Selected -contains "TokenOptimizer") {
        $package = $InstallPlan.TokenOptimizer
        $nodeRequires = if ($package.engines.node) { $package.engines.node } else { "not declared by the package" }
        $npmRequires = if ($package.engines.npm) { $package.engines.npm } else { "not declared by the package" }
        Write-Host "Token Optimizer $($package.version):"
        Write-Host "  Node.js: $nodeRequires"
        Write-Host "  npm: $npmRequires (npx must also be available)"
        Write-Host "  Install a matching Node.js release (includes npm/npx): https://nodejs.org/en/download"
        Write-Host "  If the current Node.js LTS satisfies the required range:"
        Write-Host "    Install: winget install -e --id OpenJS.NodeJS.LTS"
        Write-Host "    Update:  winget upgrade -e --id OpenJS.NodeJS.LTS"
        if ($package.engines.npm) {
            Write-Host "  If only npm needs updating, after installing compatible Node.js:"
            Write-Host "    npm install --global `"npm@$($package.engines.npm)`""
        }
        if (-not $SkipDashboardBuild) {
            Write-Host "  Git is required for the dashboard:"
            Write-Host "    winget install -e --id Git.Git"
        }
    }
    if ($Selected -contains "Serena") {
        Write-Host "Serena $($InstallPlan.Serena.version):"
        Write-Host "  uv: winget install -e --id astral-sh.uv"
        Write-Host "  Python: $($InstallPlan.Serena.requires_python)"
        Write-Host "    uv python install `"$($InstallPlan.Serena.requires_python)`""
    }
    if ($Selected -contains "RTK" -or $Selected -contains "CodebaseMemory") {
        Write-Host "RTK / Codebase Memory use prebuilt binaries; no Rust or Go compiler is required."
    }
    Write-Host "After manual installation, reopen your terminal and rerun the same ai-tools command."
}

function Test-InstallPrerequisites([string[]]$Selected) {
    Show-RequiredPrerequisites $Selected
    Write-Section "Prerequisite checks" -Always
    if ($Selected -contains "TokenOptimizer") {
        Ensure-Node
        if (-not (Test-Command "node") -or -not (Test-Command "npm") -or -not (Test-Command "npx")) {
            throw "Node/npm/npx are missing after prerequisite setup."
        }
        $package = $InstallPlan.TokenOptimizer
        $nodeRequires = if ($package.engines.node) { $package.engines.node } else { "not declared" }
        $npmRequires = if ($package.engines.npm) { $package.engines.npm } else { "not declared" }
        Write-Host "Token Optimizer $($package.version) requires Node $nodeRequires, npm $npmRequires."
        Write-Host "Detected: Node $(& node --version), npm $(& npm --version)."
        try {
            Invoke-External npm "install" "--global" "--dry-run" "--ignore-scripts" "--engine-strict" "--force=false" "$TokenPackage@$($package.version)" | Out-Null
        } catch {
            throw "Token Optimizer prerequisite check failed. Check the Node/npm requirements above and the npm error. $($_.Exception.Message)"
        }
        if (-not $SkipDashboardBuild) {
            Ensure-Git
            if (-not (Test-Command "git")) { throw "Git is missing after prerequisite setup." }
            $temp = Join-Path ([IO.Path]::GetTempPath()) "ai-tools-preflight-$([guid]::NewGuid().ToString('N'))"
            New-Item -ItemType Directory -Path $temp | Out-Null
            try {
                $base = "https://raw.githubusercontent.com/ooples/token-optimizer-mcp/v$($package.version)"
                foreach ($name in @("package.json","package-lock.json")) {
                    Invoke-WebRequest -UseBasicParsing -Uri "$base/$name" -OutFile (Join-Path $temp $name)
                }
                Invoke-External npm "ci" "--prefix" $temp "--dry-run" "--ignore-scripts" "--engine-strict" "--force=false" | Out-Null
            } catch {
                throw "Token Optimizer dashboard prerequisite check failed. The dashboard can have stricter Node/npm requirements than the published package. To update without rebuilding it, retry with ai-tools -SkipDashboardBuild. $($_.Exception.Message)"
            } finally {
                Remove-Item -LiteralPath $temp -Recurse -Force
            }
        }
    }
    if ($Selected -contains "Serena") {
        Ensure-Uv
        if (-not (Test-Command "uv")) { throw "uv is missing after prerequisite setup." }
        $requires = [string]$InstallPlan.Serena.requires_python
        Write-Host "Serena $($InstallPlan.Serena.version) requires Python $requires."
        $python = Find-CompatiblePython $requires
        if (-not $python) {
            if ($SkipPrerequisiteInstall) { throw "No Python matching $requires found. Run: uv python install `"$requires`", then retry." }
            Invoke-External uv "python" "install" $requires
            $python = Find-CompatiblePython $requires
            if (-not $python) { throw "Cannot find Python matching $requires after installation." }
        }
        $script:SerenaPython = $python
    }
    Write-OK "Prerequisite checks passed. Target versions are fixed for this run."
}

# ===========================================================================
# RTK
# ===========================================================================

function Get-RtkInstalledVersion {
    if (Test-Path $RtkExe) {
        try { return Normalize-Version ((& $RtkExe --version 2>&1 | Out-String).Trim()) } catch {}
    }
    if (Test-Command "rtk") {
        try { return Normalize-Version ((& rtk --version 2>&1 | Out-String).Trim()) } catch {}
    }
    return $null
}

function Initialize-RtkCopilotHook {
    $path = Join-Path $CopilotHome "hooks\rtk-rewrite.json"
    if (-not (Test-Path -LiteralPath $path)) {
        Invoke-External $RtkExe "init" "-g" "--copilot" | Out-Null
    }

    $config = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -ErrorAction Stop
    if ($config.hooks -isnot [pscustomobject]) { throw "Expected a hooks object in $path" }
    $legacy = @($config.hooks.PSObject.Properties | Where-Object Name -CEQ "PreToolUse")
    if ($legacy.Count -eq 0) { return }
    $entries = @($legacy[0].Value)
    $hook = $entries[0]
    if (@($config.PSObject.Properties).Count -ne 2 -or $config.version -ne 1 -or
        @($config.hooks.PSObject.Properties).Count -ne 1 -or $entries.Count -ne 1 -or
        @($hook.PSObject.Properties).Count -ne 4 -or $hook.type -cne "command" -or
        $hook.command -cne "rtk hook copilot" -or $hook.cwd -cne "." -or $hook.timeout -ne 5) {
        Write-Warn2 "Custom RTK Copilot hook left unchanged; review its migration in VS Code: $path"
        return
    }

    $command = '$OutputEncoding = [Console]::InputEncoding = [Text.UTF8Encoding]::new($false); $event = [Console]::In.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop; $legacy = [ordered]@{ hook_event_name = "PreToolUse"; tool_name = $event.toolName; tool_input = $event.toolArgs }; $output = $legacy | ConvertTo-Json -Depth 100 -Compress -ErrorAction Stop | rtk hook copilot; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }; if (-not [string]::IsNullOrWhiteSpace($output)) { $result = $output | ConvertFrom-Json -ErrorAction Stop; $updatedInput = $result.hookSpecificOutput.updatedInput; if ($null -ne $updatedInput) { $nativeOutput = @{ modifiedArgs = $updatedInput }; if ($result.hookSpecificOutput.permissionDecisionReason) { $nativeOutput.permissionDecisionReason = $result.hookSpecificOutput.permissionDecisionReason }; ConvertTo-Json -InputObject $nativeOutput -Depth 100 -Compress -ErrorAction Stop } }'
    $native = @{ version = 1; hooks = @{ preToolUse = @(@{
        type = "command"; powershell = $command; cwd = "."; timeoutSec = 5
    }) } }
    [IO.File]::WriteAllText($path, ($native | ConvertTo-Json -Depth 5))
}

function Install-OrUpdate-Rtk($State) {
    Write-Section "RTK"

    $installed = Get-RtkInstalledVersion
    $release   = if ($InstallPlan.ContainsKey("RTK")) { $InstallPlan.RTK } else { Get-GitHubLatestRelease $RtkApiLatest "ai-tools-rtk-updater" }
    $latest    = Normalize-Version $release.tag_name

    Write-Info "Installed: $(if($installed){$installed}else{'not installed'})"
    Write-Info "Available: $latest"

    if ($Check) {
        $status = if ($installed -and (Compare-VersionText $installed $latest)) { "up-to-date" } elseif ($installed) { "update-available" } else { "not-installed" }
        Set-ToolState $State "RTK" $installed $latest $status
        return
    }

    $wasUpdated = $ForceReinstall -or -not $installed -or -not (Compare-VersionText $installed $latest)
    if ($wasUpdated) {
        $asset = $release.assets | Where-Object { $_.name -eq $RtkAssetName } | Select-Object -First 1
        if (-not $asset) { throw "RTK Windows release asset not found: $RtkAssetName" }

        $tmp = Join-Path $env:TEMP "ai-tools-rtk-$([guid]::NewGuid().ToString('N'))"
        $zip = Join-Path $tmp $RtkAssetName
        $ext = Join-Path $tmp "extract"
        New-Item -ItemType Directory -Path $ext -Force | Out-Null

        try {
            Write-Info "Downloading RTK $latest..."
            $downloaded = $false
            for ($attempt = 1; $attempt -le 4; $attempt++) {
                try {
                    Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $zip -Headers @{ "User-Agent"="ai-tools-rtk-updater" } -ErrorAction Stop
                    $downloaded = $true
                    break
                } catch {
                    if ($attempt -eq 4) { throw }
                    Write-Warn2 "RTK download attempt $attempt failed; retrying..."
                    Start-Sleep -Seconds 2
                }
            }
            Expand-Archive -LiteralPath $zip -DestinationPath $ext -Force

            $candidate = Get-ChildItem $ext -Filter "rtk.exe" -Recurse | Select-Object -First 1
            if (-not $candidate) { throw "rtk.exe is missing from the archive." }

            Copy-Item $candidate.FullName $RtkExe -Force
            Write-OK "RTK installed/updated: $latest"
        } finally {
            try {
                if ([System.IO.Directory]::Exists($tmp)) {
                    [System.IO.Directory]::Delete($tmp, $true)
                }
            } catch {
                Write-Warn2 "RTK temporary cleanup skipped: $($_.Exception.Message)"
            }
        }
    } else {
        Write-Info "RTK is already up to date."
    }

    Add-UserPath $BinDir
    Refresh-ProcessPath

    $installed = Get-RtkInstalledVersion

    if (-not (Compare-VersionText $installed $latest)) { throw "RTK did not install the checked version $latest (detected: $installed)." }

    # Each client manages hooks and instructions in its own directory.
    if ((Test-Command "claude") -or (Test-Path (Join-Path $env:USERPROFILE ".claude"))) {
        try {
            Write-Info "Claude detected -> checking/initializing global RTK integration..."
            & $RtkExe init -g | Out-Null
            if ($LASTEXITCODE -eq 0) { Write-Info "RTK init -g completed." }
        } catch {
            Write-Warn2 "Could not apply rtk init -g: $($_.Exception.Message)"
        }
    }

    $rtkCopilotHook = Join-Path $CopilotHome "hooks\rtk-rewrite.json"
    if (@(Get-CopilotMcpTargets).Count -gt 0 -or (Test-Path -LiteralPath $rtkCopilotHook)) {
        try {
            Write-Info "Copilot detected -> checking/initializing global RTK integration..."
            Initialize-RtkCopilotHook
        } catch {
            Write-Warn2 "Could not configure the RTK Copilot hook: $($_.Exception.Message)"
        }
    }

    if ((Test-Command "codex") -or (Test-Path (Join-Path $env:USERPROFILE ".codex"))) {
        try {
            Write-Info "Codex detected -> checking/initializing global RTK integration..."
            & $RtkExe init -g --codex | Out-Null
            if ($LASTEXITCODE -eq 0) { Write-Info "RTK init -g --codex completed." }
        } catch {
            Write-Warn2 "Could not apply rtk init -g --codex: $($_.Exception.Message)"
        }
    }

    Set-ToolState $State "RTK" $installed $latest "up-to-date" $wasUpdated
}

# ===========================================================================
# Token Optimizer
# ===========================================================================

function Get-TokenInstalledVersion {
    if (-not (Test-Command "npm")) { return $null }
    try {
        $json = & npm list -g $TokenPackage --depth=0 --json 2>$null | Out-String
        if (-not $json) { return $null }
        $obj = $json | ConvertFrom-Json
        $dep = $obj.dependencies.PSObject.Properties[$TokenPackage]
        if ($dep) { return Normalize-Version $dep.Value.version }
    } catch {}
    return $null
}

function Get-TokenLatestVersion {
    if ($InstallPlan.ContainsKey("TokenOptimizer")) { return [string]$InstallPlan.TokenOptimizer.version }
    if (-not (Test-Command "npm")) { return $null }
    try { return Normalize-Version ((& npm view $TokenPackage version 2>$null | Out-String).Trim()) } catch {}
    return $null
}

function Update-TokenDashboard([string]$TokenVersion) {
    if ($SkipDashboardBuild) {
        Write-Warn2 "Token Optimizer dashboard skipped (-SkipDashboardBuild)."
        return
    }

    if (-not $TokenVersion) {
        throw "Unknown Token Optimizer version: dashboard not updated."
    }

    Ensure-Git
    if (-not (Test-Command "git")) {
        throw "Git unavailable: Token Optimizer dashboard not managed."
    }

    $needBuild = [bool]$ForceReinstall
    $hasLocalChanges = $false
    $releaseTag = "v$TokenVersion"
    $tagCommitReference = "refs/tags/$releaseTag" + "^{commit}"

    if (Test-Path (Join-Path $TokenDashboardDir ".git")) {
        Push-Location $TokenDashboardDir
        try {
            $changes = (& git status --porcelain 2>$null | Out-String).Trim()
            if ($changes) {
                $hasLocalChanges = $true
                Write-Warn2 "Token Optimizer dashboard has local changes: Git update skipped."
            } else {
                $target = (& git rev-parse --verify --quiet $tagCommitReference 2>$null | Out-String).Trim()
                if (-not $target) {
                    $remoteTag = (& git ls-remote --tags --refs origin "refs/tags/$releaseTag" 2>$null | Out-String).Trim()
                    if (-not $remoteTag) {
                        throw "Release $releaseTag not found in the repository: dashboard not updated."
                    }

                    Invoke-External git "fetch" "--depth" "1" "origin" "refs/tags/${releaseTag}:refs/tags/${releaseTag}"
                    $target = (& git rev-parse --verify --quiet $tagCommitReference 2>$null | Out-String).Trim()
                }

                $current = (& git rev-parse HEAD 2>$null | Out-String).Trim()
                if ($current -ne $target) {
                    Invoke-External git "checkout" $releaseTag
                    $needBuild = $true
                }
            }
        } finally { Pop-Location }
    } else {
        if (Test-Path $TokenDashboardDir) {
            $backup = "$TokenDashboardDir.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
            Move-Item $TokenDashboardDir $backup
            Write-Warn2 "Previous dashboard directory moved: $backup"
        }
        Invoke-External git "clone" "--depth" "1" "--branch" $releaseTag $TokenDashboardRepo $TokenDashboardDir
        $needBuild = $true
    }

    Push-Location $TokenDashboardDir
    try {
        $buildCommit = (& git rev-parse HEAD | Out-String).Trim()
        if ($LASTEXITCODE -ne 0 -or -not $buildCommit) {
            throw "Cannot determine Token Optimizer dashboard commit."
        }
    } finally { Pop-Location }
    $builtCommit = if (Test-Path $TokenDashboardBuildPath) { ([string](Get-Content $TokenDashboardBuildPath -Raw)).Trim() } else { "" }
    if ($builtCommit -ne $buildCommit -or -not (Test-Path (Join-Path $TokenDashboardDir "node_modules"))) {
        $needBuild = $true
    }

    if ($needBuild) {
        if (Test-Path $TokenDashboardBuildPath) {
            Remove-Item -LiteralPath $TokenDashboardBuildPath
        }
        Push-Location $TokenDashboardDir
        try {
            Invoke-External npm "ci"
            Invoke-External npm "run" "build"
        } finally { Pop-Location }
        [IO.File]::WriteAllText($TokenDashboardBuildPath,$buildCommit,(New-Object Text.UTF8Encoding($false)))
        Write-OK "Token Optimizer dashboard built."
    } elseif ($hasLocalChanges) {
        Write-OK "Local Token Optimizer dashboard preserved."
    } else {
        Write-Info "Token Optimizer dashboard is already up to date."
    }
}

function Install-OrUpdate-TokenOptimizer($State) {
    Write-Section "Token Optimizer"

    Ensure-Node
    if (-not (Test-Command "npm")) {
        Set-ToolState $State "TokenOptimizer" $null $null "prerequisite-missing"
        return
    }

    $installed = Get-TokenInstalledVersion
    $latest    = Get-TokenLatestVersion

    Write-Info "Installed: $(if($installed){$installed}else{'not installed'})"
    Write-Info "Available: $(if($latest){$latest}else{'unknown'})"

    $wasUpdated = $false
    if (-not $Check) {
        if ($ForceReinstall -or -not $installed -or ($latest -and -not (Compare-VersionText $installed $latest))) {
            $wasUpdated = $true
            if ($ForceReinstall) {
                Invoke-External npm "install" "-g" "--force" "$TokenPackage@$latest"
            } else {
                Invoke-External npm "install" "-g" "--engine-strict" "$TokenPackage@$latest"
            }
            $installed = Get-TokenInstalledVersion
            Write-OK "Token Optimizer : $installed"
        } else {
            Write-Info "Token Optimizer is already up to date."
        }

        if (-not (Compare-VersionText $installed $latest)) { throw "Token Optimizer did not install the checked version $latest (detected: $installed)." }
        Update-TokenDashboard $installed
    }

    $status = if (-not $installed) { "not-installed" } elseif ($latest -and (Compare-VersionText $installed $latest)) { "up-to-date" } else { "update-available" }
    Set-ToolState $State "TokenOptimizer" $installed $latest $status $wasUpdated
}

# ===========================================================================
# Serena
# ===========================================================================

function Get-SerenaInstalledVersion {
    if (Test-Command "serena") {
        try { return Normalize-Version ((& serena --version 2>&1 | Out-String).Trim()) } catch {}
    }

    if (Test-Command "uv") {
        try {
            $txt = (& uv tool list 2>$null | Out-String)
            $m = [regex]::Match($txt,'(?m)^serena-agent\s+v?([0-9]+\.[0-9]+\.[0-9][^\s]*)')
            if ($m.Success) { return Normalize-Version $m.Groups[1].Value }
        } catch {}
    }
    return $null
}

function Get-SerenaLatestVersion {
    if ($InstallPlan.ContainsKey("Serena")) { return [string]$InstallPlan.Serena.version }
    try {
        $p = Invoke-RestMethod -Uri $SerenaPypi -Headers @{ "User-Agent"="ai-tools-updater" }
        return Normalize-Version $p.info.version
    } catch {
        return $null
    }
}

function Install-OrUpdate-Serena($State) {
    Write-Section "Serena"

    Ensure-Uv
    if (-not (Test-Command "uv")) {
        Set-ToolState $State "Serena" $null $null "prerequisite-missing"
        return
    }

    if (Test-Path $SerenaBinDir) { Add-UserPath $SerenaBinDir }
    Refresh-ProcessPath

    $installed = Get-SerenaInstalledVersion
    $latest    = Get-SerenaLatestVersion

    Write-Info "Installed: $(if($installed){$installed}else{'not installed'})"
    Write-Info "Available: $(if($latest){$latest}else{'unknown'})"

    $wasUpdated = $false
    if (-not $Check) {
        if ($ForceReinstall) {
            $wasUpdated = $true
            Invoke-External uv "tool" "install" "--force" "-p" $SerenaPython "$SerenaTool==$latest"
        } elseif (-not $installed) {
            $wasUpdated = $true
            Invoke-External uv "tool" "install" "-p" $SerenaPython "$SerenaTool==$latest"
        } elseif ($latest -and -not (Compare-VersionText $installed $latest)) {
            $wasUpdated = $true
            Invoke-ExternalWithRetry -Operation "Serena upgrade" -Action {
                Invoke-External uv "tool" "install" "-p" $SerenaPython "$SerenaTool==$latest"
            }
        } else {
            Write-Info "Serena is already up to date."
        }

        if (Test-Path $SerenaBinDir) { Add-UserPath $SerenaBinDir }
        Refresh-ProcessPath
        $installed = Get-SerenaInstalledVersion
        if (-not (Compare-VersionText $installed $latest)) { throw "Serena did not install the checked version $latest (detected: $installed)." }

        $serenaConfig = Join-Path $env:USERPROFILE ".serena\serena_config.yml"
        if (-not (Test-Path $serenaConfig) -and (Test-Command "serena")) {
            Write-Info "Initializing Serena for the first time..."
            try {
                & serena init
                if ($LASTEXITCODE -ne 0) { Write-Warn2 "serena init returned $LASTEXITCODE." }
            } catch {
                Write-Warn2 "serena init did not complete automatically."
            }
        }
        if (Test-Path $serenaConfig) {
            try {
                $configText = Get-Content -LiteralPath $serenaConfig -Raw
                if ($configText -match '(?m)^\s*web_dashboard_open_on_launch\s*:') {
                    $configText = [regex]::Replace($configText, '(?m)^\s*web_dashboard_open_on_launch\s*:\s*.*$', 'web_dashboard_open_on_launch: false')
                } else {
                    $configText = $configText.TrimEnd() + "`r`nweb_dashboard_open_on_launch: false`r`n"
                }
                Set-Content -LiteralPath $serenaConfig -Value $configText -NoNewline
                Write-Info "Serena configuration updated (dashboard will not open automatically)."
            } catch {
                Write-Warn2 "Cannot update Serena configuration: $($_.Exception.Message)"
            }
        }
    }

    $status = if (-not $installed) { "not-installed" } elseif ($latest -and (Compare-VersionText $installed $latest)) { "up-to-date" } else { "update-available" }
    Set-ToolState $State "Serena" $installed $latest $status $wasUpdated
}

# ===========================================================================
# Codebase Memory
# ===========================================================================

function Get-CbmInstalledVersion {
    $cmd = $null
    if (Test-Path $CbmExe) { $cmd = $CbmExe }
    elseif (Test-Command "codebase-memory-mcp") { $cmd = (Get-Command "codebase-memory-mcp").Source }

    if ($cmd) {
        try { return Normalize-Version ((& $cmd --version 2>&1 | Out-String).Trim()) } catch {}
    }
    return $null
}

function Get-CbmLatestVersion {
    if ($InstallPlan.ContainsKey("CodebaseMemory")) { return Normalize-Version $InstallPlan.CodebaseMemory.tag_name }
    try {
        $release = Get-GitHubLatestRelease $CbmApiLatest "ai-tools-cbm-updater"
        return Normalize-Version $release.tag_name
    } catch {
        return $null
    }
}

function Install-CbmOfficial {
    $installerTempDir = Join-Path $env:LOCALAPPDATA "Temp\ai-tools-cbm-$([guid]::NewGuid().ToString('N'))"
    $tmpInstaller = Join-Path $installerTempDir "install.ps1"
    $previousTemp = $env:TEMP
    $previousTmp = $env:TMP
    $previousDownloadUrl = $env:CBM_DOWNLOAD_URL
    try {
        New-Item -ItemType Directory -Path $installerTempDir -Force | Out-Null
        $stagingAcl = New-Object System.Security.AccessControl.DirectorySecurity
        $stagingAcl.SetAccessRuleProtection($true, $false)
        $stagingOwner = ([System.Security.Principal.WindowsIdentity]::GetCurrent()).User
        $stagingAcl.SetOwner($stagingOwner)
        $stagingAcl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule(
            $stagingOwner, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow')))
        Set-Acl -LiteralPath $installerTempDir -AclObject $stagingAcl

        $env:TEMP = $installerTempDir
        $env:TMP = $installerTempDir
        $tag = $InstallPlan.CodebaseMemory.tag_name
        $env:CBM_DOWNLOAD_URL = "https://github.com/DeusData/codebase-memory-mcp/releases/download/$tag"
        $installerUrl = $CbmInstallerUrl.Replace("/main/","/$tag/")
        Invoke-WebRequest -Uri $installerUrl -OutFile $tmpInstaller -Headers @{ "User-Agent"="ai-tools-updater" }
        Unblock-File $tmpInstaller -ErrorAction SilentlyContinue

        # --skip-config avoids automatic hooks/configuration for other agents.
        # VS Code and Insiders configuration is managed below.
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $tmpInstaller --ui --skip-config
        if ($LASTEXITCODE -ne 0) {
            throw "Codebase Memory installer failed ($LASTEXITCODE)."
        }
    } finally {
        $env:TEMP = $previousTemp
        $env:TMP = $previousTmp
        $env:CBM_DOWNLOAD_URL = $previousDownloadUrl
        Remove-Item -LiteralPath $installerTempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Install-OrUpdate-CodebaseMemory($State) {
    Write-Section "Codebase Memory"

    $installed = Get-CbmInstalledVersion
    $latest    = Get-CbmLatestVersion

    Write-Info "Installed: $(if($installed){$installed}else{'not installed'})"
    Write-Info "Available: $(if($latest){$latest}else{'unknown'})"

    $wasUpdated = $false
    if (-not $Check) {
        if ($ForceReinstall -or -not $installed -or -not (Compare-VersionText $installed $latest)) {
            $wasUpdated = $true
            Install-CbmOfficial
        } else {
            Write-Info "Codebase Memory is already up to date."
        }

        if (Test-Path $CbmInstallDir) { Add-UserPath $CbmInstallDir }
        Refresh-ProcessPath
        $installed = Get-CbmInstalledVersion
        if (-not (Compare-VersionText $installed $latest)) { throw "Codebase Memory did not install the checked version $latest (detected: $installed)." }

        $cbmCmd = if (Test-Path $CbmExe) { $CbmExe } elseif (Test-Command "codebase-memory-mcp") { (Get-Command "codebase-memory-mcp").Source } else { $null }
        if ($cbmCmd) {
            try {
                & $cbmCmd config set auto_index true | Out-Null
                if ($LASTEXITCODE -eq 0) { Write-Info "Codebase Memory auto_index = true" }
            } catch {
                Write-Warn2 "Cannot enable auto_index."
            }
        }
    }

    $status = if (-not $installed) { "not-installed" } elseif ($latest -and (Compare-VersionText $installed $latest)) { "up-to-date" } else { "update-available" }
    Set-ToolState $State "CodebaseMemory" $installed $latest $status $wasUpdated
}

# ===========================================================================
# REA (user-level npm installation and Copilot / Codex MCP registration)
# ===========================================================================

function Get-ReaInstalledVersion {
    if (-not (Test-Path -LiteralPath $ReaExe)) { return $null }
    if (-not (Test-Command "npm")) { return $null }
    try {
        $json = & npm list --global --prefix $ReaPrefix $ReaPackage --depth=0 --json 2>$null | Out-String
        $obj = $json | ConvertFrom-Json
        $dep = $obj.dependencies.PSObject.Properties[$ReaPackage]
        if ($dep) { return Normalize-Version $dep.Value.version }
    } catch {}
    return $null
}

function Test-ReaNodeVersion {
    if (-not (Test-Command "node")) { return $false }
    $nodeVersion = (& node --version | Out-String).Trim().TrimStart('v')
    try {
        $v = [version]$nodeVersion
        return (($v.Major -eq 22 -and $v -ge [version]"22.23.4") -or
                ($v.Major -eq 24 -and $v -ge [version]"24.22.1") -or
                ($v.Major -eq 26 -and $v -ge [version]"26.12.1"))
    } catch { return $false }
}

function Install-OrUpdate-Rea($State) {
    Write-Section "REA"
    $installed = Get-ReaInstalledVersion
    $latest = $null
    if (Test-Command "npm") {
        try { $latest = Normalize-Version ((& npm view $ReaPackage version 2>$null | Out-String).Trim()) } catch {}
    }

    $wasUpdated = $false
    if (-not $Check) {
        Ensure-Node
        if (-not (Test-ReaNodeVersion)) {
            throw "REA requires Node.js 22.23.4+, 24.22.1+, or 26.12.1+ in the corresponding major series."
        }
        if ($ForceReinstall -or -not $installed -or ($latest -and -not (Compare-VersionText $installed $latest))) {
            New-Item -ItemType Directory -Force -Path $ReaPrefix | Out-Null
            if ($ForceReinstall) {
                Invoke-External npm "install" "--global" "--prefix" $ReaPrefix "--force" "$ReaPackage@latest"
            } else {
                Invoke-External npm "install" "--global" "--prefix" $ReaPrefix "$ReaPackage@latest"
            }
            $wasUpdated = $true
            $installed = Get-ReaInstalledVersion
            if (-not $installed) { throw "REA installation could not be verified." }
            Write-OK "REA installed: $installed"
        }
        if (Test-Path -LiteralPath $ReaPrefix) { Add-UserPath $ReaPrefix }
        Write-Warn2 "Review the REA Codex MCP setup plan before approval."
        Invoke-External $ReaExe "setup" "--client" "codex"
    }

    $status = if (-not $installed) { "not-installed" } elseif ($latest -and (Compare-VersionText $installed $latest)) { "up-to-date" } else { "update-available" }
    Set-ToolState $State "REA" $installed $latest $status $wasUpdated
}

# ===========================================================================
# Copilot global MCP configuration
# ===========================================================================

function Set-McpServerEntry([object]$Servers,[string]$Name,[object]$Value) {
    if ($Servers.PSObject.Properties[$Name]) {
        $Servers.$Name = $Value
    } else {
        $Servers | Add-Member -MemberType NoteProperty -Name $Name -Value $Value | Out-Null
    }
}

function Move-McpServerEntry([object]$Servers,[string]$OldName,[string]$NewName) {
    $oldEntry = $Servers.PSObject.Properties[$OldName]
    if (-not $oldEntry) { return $false }

    if (-not $Servers.PSObject.Properties[$NewName]) {
        $Servers | Add-Member -MemberType NoteProperty -Name $NewName -Value $oldEntry.Value | Out-Null
    }
    $Servers.PSObject.Properties.Remove($OldName)
    return $true
}

function Set-McpServersInFile([string]$Path,[string[]]$Selected) {
    $dir = Split-Path $Path -Parent
    $reaSelected = $Selected -contains "REA"
    if ($reaSelected -and -not $Check -and -not (Test-Path -LiteralPath $ReaExe -PathType Leaf)) {
        throw "REA executable not found: $ReaExe"
    }

    if (Test-Path $Path) {
        $raw = Get-Content $Path -Raw
        if ([string]::IsNullOrWhiteSpace($raw)) {
            $config = [pscustomobject]@{}
        } else {
            try {
                $config = $raw | ConvertFrom-Json -ErrorAction Stop
            } catch {
                if ($reaSelected) { throw "Cannot parse REA MCP configuration; file left unchanged: $Path" }
                Write-Warn2 "Cannot parse JSON/JSONC; file left unchanged: $Path"
                return
            }
        }
    } else {
        $config = [pscustomobject]@{}
    }

    if ($reaSelected) {
        if ($null -eq $config -or $config -isnot [pscustomobject] -or
            ($config.PSObject.Properties["mcpServers"] -and $config.mcpServers -isnot [pscustomobject])) {
            throw "Invalid REA MCP configuration; file left unchanged: $Path"
        }
        if ($Check) {
            $entry = if ($config.PSObject.Properties["mcpServers"]) { $config.mcpServers.PSObject.Properties["rea"] } else { $null }
            if (-not $entry -or $entry.Value.type -cne "stdio" -or
                $entry.Value.command -cne $ReaExe -or $entry.Value.args -isnot [array] -or
                $entry.Value.args.Count -ne 1 -or $entry.Value.args[0] -cne "mcp") {
                throw "REA MCP entry missing or stale: $Path"
            }
            Write-Info "REA MCP configuration verified: $Path"
            return
        }
    }

    if (-not $config.PSObject.Properties["mcpServers"]) {
        $config | Add-Member -MemberType NoteProperty -Name "mcpServers" -Value ([pscustomobject]@{})
    }

    $changed = Move-McpServerEntry $config.mcpServers "codebase-memory-mcp" "codebase-memory"

    # Copilot's portable MCP configuration is shared across profiles and tools.
    if ($Selected -contains "TokenOptimizer") {
        $value = [pscustomobject]@{
            type    = "stdio"
            command = "npx"
            args    = @("-y","@ooples/token-optimizer-mcp@latest")
        }
        Set-McpServerEntry $config.mcpServers "token-optimizer" $value
        $changed = $true
    }

    if ($Selected -contains "Serena") {
        $value = [pscustomobject]@{
            type    = "stdio"
            command = "serena"
            args    = @("start-mcp-server","--context=vscode","--open-web-dashboard","false")
        }
        Set-McpServerEntry $config.mcpServers "serena" $value
        $changed = $true
    }

    if ($Selected -contains "CodebaseMemory") {
        $value = [pscustomobject]@{
            type    = "stdio"
            command = "codebase-memory-mcp"
            args    = @()
        }
        Set-McpServerEntry $config.mcpServers "codebase-memory" $value
        $changed = $true
    }

    if ($Selected -contains "REA") {
        $value = [pscustomobject]@{
            type    = "stdio"
            command = $ReaExe
            args    = @("mcp")
        }
        Set-McpServerEntry $config.mcpServers "rea" $value
        $changed = $true
    }

    if (-not $changed) { return }

    if ($Check) {
        Write-Info "MCP target detected: $Path"
        return
    }

    New-Item -ItemType Directory -Path $dir -Force | Out-Null

    if (Test-Path $Path) {
        $backup = "$Path.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
        Copy-Item $Path $backup -Force
        Write-Info "MCP backup: $backup"
    }

    $json = $config | ConvertTo-Json -Depth 30
    [IO.File]::WriteAllText($Path,$json,(New-Object Text.UTF8Encoding($false)))
    Write-Info "MCP configured: $Path"
}

function Get-CopilotMcpTargets {
    $stableInstalled = (Test-Command "code") -or
                       (Test-Path "$env:LOCALAPPDATA\Programs\Microsoft VS Code") -or
                       (Test-Path "$env:APPDATA\Code")

    $insidersInstalled = (Test-Command "code-insiders") -or
                         (Test-Path "$env:LOCALAPPDATA\Programs\Microsoft VS Code Insiders") -or
                         (Test-Path "$env:APPDATA\Code - Insiders")

    $copilotCliInstalled = Test-Command "copilot"
    if (-not ($stableInstalled -or $insidersInstalled -or $copilotCliInstalled) -and
        -not (Test-Path $CopilotMcpConfigPath)) {
        return @()
    }

    return @($CopilotMcpConfigPath)
}

function Configure-CopilotMcp([string[]]$Selected) {
    Write-Section "Copilot global MCP configuration"

    $mcpTools = @($Selected | Where-Object { $_ -in @("TokenOptimizer","Serena","CodebaseMemory","REA") })
    if ($mcpTools.Count -eq 0) {
        Write-Info "No MCP tools selected."
        return
    }

    $targets = @(Get-CopilotMcpTargets)
    if ($targets.Count -eq 0) {
        Write-Warn2 "VS Code / Copilot not detected. Configure MCP servers after installing or configuring Copilot."
        return
    }

    foreach ($target in $targets) {
        Set-McpServersInFile $target $Selected
    }
}

# ===========================================================================
# Codex MCP configuration
# ===========================================================================

function Test-CodexMcpServer([string]$Name) {
    if (-not (Test-Command "codex")) { return $false }

    & codex mcp get $Name 1>$null 2>$null
    return $LASTEXITCODE -eq 0
}

function Add-CodexMcpServer([string]$Name,[string]$Command,[string[]]$Arguments) {
    if (Test-CodexMcpServer $Name) {
        Write-Info "Codex MCP server already configured: $Name"
        return $true
    }

    if ($Check) {
        Write-Warn2 "Codex MCP server is missing: $Name"
        return $false
    }

    $codexArgs = @("mcp","add",$Name,"--",$Command) + $Arguments
    Invoke-External -Command "codex" -Arguments $codexArgs

    if (-not (Test-CodexMcpServer $Name)) {
        throw "Codex MCP server '$Name' was not detected after configuration."
    }

    Write-OK "Codex MCP server configured: $Name"
    return $true
}

function Set-CodexMcpTimeouts([string]$Name,[int]$StartupTimeout,[int]$ToolTimeout) {
    $configPath = Join-Path $CodexHome "config.toml"
    if (-not (Test-Path $configPath)) {
        Write-Warn2 "Codex configuration not found: $configPath"
        return
    }

    $old = Get-Content $configPath -Raw
    $sectionPattern = "(?ms)^\[mcp_servers\." + [regex]::Escape($Name) + "\]\r?\n.*?(?=^\[|\z)"
    $match = [regex]::Match($old,$sectionPattern)
    if (-not $match.Success) {
        Write-Warn2 "Codex MCP section not found: $Name"
        return
    }

    $hasStartupTimeout = $match.Value -match "(?m)^startup_timeout_sec\s*=\s*$StartupTimeout\s*$"
    $hasToolTimeout = $match.Value -match "(?m)^tool_timeout_sec\s*=\s*$ToolTimeout\s*$"
    if ($hasStartupTimeout -and $hasToolTimeout) {
        Write-Info "Codex MCP timeouts already configured: $Name"
        return
    }

    if ($Check) {
        Write-Warn2 "Codex MCP timeouts need updating: $Name"
        return
    }

    $lineEnding = if ($old.Contains("`r`n")) { "`r`n" } else { "`n" }
    $section = [regex]::Replace($match.Value,"(?m)^(startup_timeout_sec|tool_timeout_sec)\s*=.*\r?\n?","")
    $section = $section.TrimEnd("`r","`n") + $lineEnding +
               "startup_timeout_sec = $StartupTimeout" + $lineEnding +
               "tool_timeout_sec = $ToolTimeout" + $lineEnding
    $content = $old.Substring(0,$match.Index) + $section + $old.Substring($match.Index + $match.Length)

    Copy-Item $configPath "$configPath.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss')" -Force
    [IO.File]::WriteAllText($configPath,$content,(New-Object Text.UTF8Encoding($false)))
    Write-OK "Codex MCP timeouts configured: $Name"
}

function Set-CodexInstructions([string[]]$Selected) {
    $needsInstruction = ($Selected -contains "TokenOptimizer") -or
                        ($Selected -contains "Serena") -or
                        ($Selected -contains "CodebaseMemory")
    if (-not $needsInstruction) { return }

    $begin = "<!-- ai-tools:begin -->"
    $end = "<!-- ai-tools:end -->"
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($begin)
    $lines.Add("# Local AI tools")
    $lines.Add("")

    if ($Selected -contains "TokenOptimizer") {
        $lines.Add("## Token Optimizer")
        $lines.Add("- Use a named optimizer tool only when it is visible in the current tool inventory.")
        $lines.Add("- Prefer `smart_read`, `smart_grep`, and `smart_glob` for large or repeated reads and searches.")
        $lines.Add("")
    }

    if ($Selected -contains "Serena") {
        $lines.Add("## Serena")
        $lines.Add("- Prefer Serena for symbol-level code navigation: classes, functions, methods, definitions, and references.")
        $lines.Add("- Activate the current project with Serena before symbol-level analysis.")
        $lines.Add("")
    }

    if ($Selected -contains "CodebaseMemory") {
        $lines.Add("## Codebase Memory")
        $lines.Add("- Prefer Codebase Memory for architecture, dependency, impact, and repository-wide semantic questions.")
        $lines.Add("- Index a repository before structural exploration when no current graph is available.")
        $lines.Add("")
    }

    $lines.Add($end)
    $block = $lines -join "`r`n"
    $old = if (Test-Path $CodexAgentsFile) { Get-Content $CodexAgentsFile -Raw } else { "" }
    $pattern = "(?s)" + [regex]::Escape($begin) + ".*?" + [regex]::Escape($end)
    $content = if ([regex]::IsMatch($old,$pattern)) {
        [regex]::Replace($old,$pattern,[System.Text.RegularExpressions.MatchEvaluator]{ param($match) $block },1)
    } elseif ([string]::IsNullOrWhiteSpace($old)) {
        $block + "`r`n"
    } else {
        $old.TrimEnd("`r","`n") + "`r`n`r`n" + $block + "`r`n"
    }

    if ($old -eq $content) {
        Write-Info "Global Codex instructions are already up to date."
        return
    }

    if ($Check) {
        if ($old) { Write-Warn2 "Global Codex instructions need updating: $CodexAgentsFile" }
        else { Write-Warn2 "Global Codex instructions are missing: $CodexAgentsFile" }
        return
    }

    New-Item -ItemType Directory -Path $CodexHome -Force | Out-Null
    if (Test-Path $CodexAgentsFile) {
        Copy-Item $CodexAgentsFile "$CodexAgentsFile.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss')" -Force
    }
    [IO.File]::WriteAllText($CodexAgentsFile,$content,(New-Object Text.UTF8Encoding($false)))
    Write-OK "Global Codex instructions: $CodexAgentsFile"
}

function Configure-CodexIntegration([string[]]$Selected) {
    $mcpTools = @($Selected | Where-Object { $_ -in @("TokenOptimizer","Serena","CodebaseMemory") })
    if ($mcpTools.Count -eq 0) { return }

    Write-Section "MCP Codex"

    # Detect Codex even when installed before ai-tools or through
    # Microsoft Store, without requiring manual PATH configuration.
    Ensure-CodexCliPath | Out-Null

    if (-not (Test-Command "codex")) {
        Write-Warn2 "Codex not detected. Its MCP servers can be configured after installation."
        return
    }

    if ($Selected -contains "TokenOptimizer") {
        if (Add-CodexMcpServer "token-optimizer" "npx" @("-y","@ooples/token-optimizer-mcp@latest")) {
            Set-CodexMcpTimeouts "token-optimizer" 30 120
        }
    }
    if ($Selected -contains "Serena") {
        $null = Add-CodexMcpServer "serena" "serena" @("start-mcp-server","--project-from-cwd","--open-web-dashboard","false")
    }
    if ($Selected -contains "CodebaseMemory") {
        $null = Add-CodexMcpServer "codebase-memory-mcp" "codebase-memory-mcp" @()
    }

    Set-CodexInstructions $Selected
}

# ===========================================================================
# Global Copilot instructions
# ===========================================================================

function Configure-CopilotInstructions([string[]]$Selected) {
    $needsInstruction = ($Selected -contains "TokenOptimizer") -or
                        ($Selected -contains "Serena") -or
                        ($Selected -contains "CodebaseMemory")

    if (-not $needsInstruction) { return }

    Write-Section "Copilot user instructions"

    if ($Check) {
        if (Test-Path $AiInstructionFile) { Write-Info "Global instructions found: $AiInstructionFile" }
        else { Write-Warn2 "Global instructions are missing: $AiInstructionFile" }
        return
    }

    New-Item -ItemType Directory -Path $CopilotInstructionsDir -Force | Out-Null

    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("---")
    $lines.Add('applyTo: "**"')
    $lines.Add('description: "Use local AI tooling efficiently and minimize context usage"')
    $lines.Add("---")
    $lines.Add("")
    $lines.Add("# Local AI tools")
    $lines.Add("")
    $lines.Add("Minimize unnecessary context and prefer the specialized local tools when they are relevant.")
    $lines.Add("")

    if ($Selected -contains "TokenOptimizer") {
        $lines.Add("## Token Optimizer")
        $lines.Add("- Prefer Token Optimizer for large or repeated reads and searches.")
        $lines.Add("- Prefer `smart_read`, `smart_grep`, `smart_glob` and `smart_diff` when they reduce context.")
        $lines.Add("- Avoid repeatedly loading complete large files.")
        $lines.Add("")
    }

    if ($Selected -contains "Serena") {
        $lines.Add("## Serena")
        $lines.Add("- Prefer Serena for symbol-level code navigation: classes, functions, methods, definitions and references.")
        $lines.Add("- Activate the current project with Serena when needed before symbol-level analysis.")
        $lines.Add("")
    }

    if ($Selected -contains "CodebaseMemory") {
        $lines.Add("## Codebase Memory")
        $lines.Add("- Prefer Codebase Memory for architecture, dependency, impact and repository-wide semantic questions.")
        $lines.Add("- If the current repository is not indexed yet and indexing is useful, index it before repository-wide analysis.")
        $lines.Add("")
    }

    $content = ($lines -join "`r`n") + "`r`n"

    if (Test-Path $AiInstructionFile) {
        $old = Get-Content $AiInstructionFile -Raw
        if ($old -eq $content) {
            Write-Info "Global instructions are already up to date."
            return
        }

        Copy-Item $AiInstructionFile "$AiInstructionFile.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss')" -Force
    }

    [IO.File]::WriteAllText($AiInstructionFile,$content,(New-Object Text.UTF8Encoding($false)))
    Write-OK "Global Copilot instructions: $AiInstructionFile"
}

# ===========================================================================
# UI
# ===========================================================================

function Show-UiCommands([string[]]$Selected) {
    $hasDashboard = $Selected -contains "RTK" -or $Selected -contains "TokenOptimizer" -or $Selected -contains "Serena" -or $Selected -contains "CodebaseMemory"
    if (-not $hasDashboard) { return }

    Write-Section "Shortcuts" -Always
    Write-Host "  ai-tools       Open the main menu"
    Write-Host "  ai-tools -ForceReinstall -All  Reinstall all tools"
    Write-Host "  ai-tools dash  Choose and launch a dashboard"
    Write-Host "  ai-tools -check  Check without making changes"
    Write-Host "  ai-tools -verbose  Show technical details"
}

function Launch-UI([string]$Which) {
    Ensure-AiDirectories
    Refresh-ProcessPath

    switch ($Which) {
        "RTK" {
            if (Test-Path $RtkExe) {
                Invoke-External $RtkExe "gain"
            } elseif (Test-Command "rtk") {
                Invoke-External rtk "gain"
            } else {
                throw "RTK is missing."
            }
        }

        "TokenOptimizer" {
            if (-not (Test-Path $TokenDashboardDir)) {
                throw "Token Optimizer dashboard is missing. Run 'ai-tools' first."
            }
            if (-not (Test-Command "npm")) { throw "npm is missing." }

            Write-Info "Dashboard Token Optimizer -> http://localhost:3100"
            Start-Process "http://localhost:3100"
            Push-Location $TokenDashboardDir
            try { & npm run dashboard } finally { Pop-Location }
        }

        "Serena" {
            if (-not (Test-Command "serena")) { throw "Serena is missing." }
            Write-Info "Starting Serena with its dashboard..."
            & serena start-mcp-server --context=vscode --open-web-dashboard true
        }

        "CodebaseMemory" {
            $cmd = if (Test-Path $CbmExe) { $CbmExe } elseif (Test-Command "codebase-memory-mcp") { (Get-Command "codebase-memory-mcp").Source } else { $null }
            if (-not $cmd) { throw "Codebase Memory is missing." }

            Write-Info "Graph UI -> http://localhost:9749"
            Start-Process "http://localhost:9749"
            & $cmd --ui=true --port=9749
        }
    }
}

function Resolve-DashboardUI([string[]]$Selected,[string]$Dashboard) {
    $available = @()
    if ($Selected -contains "TokenOptimizer") {
        $available += [pscustomobject]@{ Key = "token"; Label = "Token Optimizer"; UI = "TokenOptimizer" }
    }
    if ($Selected -contains "Serena") {
        $available += [pscustomobject]@{ Key = "serena"; Label = "Serena"; UI = "Serena" }
    }
    if ($Selected -contains "CodebaseMemory") {
        $available += [pscustomobject]@{ Key = "graph"; Label = "Codebase Memory Graph"; UI = "CodebaseMemory" }
    }
    if ($Selected -contains "RTK") {
        $available += [pscustomobject]@{ Key = "rtk"; Label = "RTK (gain)"; UI = "RTK" }
    }

    if ($available.Count -eq 0) {
        throw "No dashboards available. Run 'ai-tools' first to install or select a tool."
    }

    if ($Dashboard) {
        $target = @($available | Where-Object { $_.Key -eq $Dashboard })
        if ($target.Count -eq 0) {
            throw "Dashboard '$Dashboard' is not managed on this machine."
        }
        return $target[0].UI
    }

    Write-Section "Dashboards" -Always
    for ($index = 0; $index -lt $available.Count; $index++) {
        Write-Host "  [$($index + 1)] $($available[$index].Label)" -ForegroundColor White
    }
    Write-Host "  [Q] Quit" -ForegroundColor DarkGray

    while ($true) {
        $choice = (Read-Host "Choice [1-$($available.Count)/Q]").Trim().ToLowerInvariant()
        if ($choice -eq "q") { return $null }
        if ($choice -match "^\d+$") {
            $index = [int]$choice - 1
            if ($index -ge 0 -and $index -lt $available.Count) {
                return $available[$index].UI
            }
        }
        Write-Warn2 "Invalid choice."
    }
}

function Launch-Dashboard([string[]]$Selected,[string]$Dashboard) {
    $ui = Resolve-DashboardUI $Selected $Dashboard
    if ($ui) { Launch-UI $ui }
}

# ===========================================================================
# Summary
# ===========================================================================

function Show-StateSummary($State,[string[]]$Selected) {
    Write-Section "Summary" -Always

    foreach ($tool in $Selected) {
        $entry = $State.tools[$tool]
        if (-not $entry) {
            Write-Host ("{0,-20} {1}" -f $tool,"not checked")
            continue
        }

        $status    = if ($entry.status)    { $entry.status }    else { "?" }
        $installed = if ($entry.installed) { [string]$entry.installed } else { $null }
        $updatedFrom = if ($entry.updatedFrom) { [string]$entry.updatedFrom } else { $null }
        $summary = if ($updatedFrom -and $installed) {
            "$updatedFrom -> $installed  updated"
        } elseif ($installed) {
            "$installed  $status"
        } else {
            $status
        }

        $color = if ($status -eq "up-to-date") { "Green" } elseif ($status -eq "update-available") { "Yellow" } else { "Gray" }
        Write-Host ("  {0,-20} {1}" -f $tool,$summary) -ForegroundColor $color
    }
}

# ===========================================================================
# MAIN
# ===========================================================================

try {
    Refresh-ProcessPath

    # Downloaded copies compare manager versions before modifying user state.
    $runningInstalled = (Test-Path -LiteralPath $ManagedScriptPath -PathType Leaf) -and
        ([IO.Path]::GetFullPath($PSCommandPath) -ieq [IO.Path]::GetFullPath($ManagedScriptPath))
    if (-not $runningInstalled) {
        $installedVersion = $null
        $sameVersion = $false
        if (Test-Path -LiteralPath $ManagedScriptPath -PathType Leaf) {
            $versionMatch = Select-String -LiteralPath $ManagedScriptPath -Pattern '^\$AiToolsVersion = "([0-9]+(?:\.[0-9]+)*)"' | Select-Object -First 1
            if ($versionMatch) { $installedVersion = $versionMatch.Matches[0].Groups[1].Value }
            if ($installedVersion -eq $AiToolsVersion) {
                Write-OK "ai-tools $AiToolsVersion is already installed."
                $sameVersion = $true
            } elseif ($installedVersion -and ([version]$installedVersion -gt [version]$AiToolsVersion)) {
                Write-Warn2 "Installed ai-tools $installedVersion is newer than this copy ($AiToolsVersion). No downgrade performed."
                exit 0
            } else {
                if (-not (Read-YesNo "Update installed ai-tools to $AiToolsVersion and then manage tools?" $true)) { exit 0 }
                $backup = "$ManagedScriptPath.backup.$(Get-Date -Format 'yyyyMMdd-HHmmss')"
                Copy-Item -LiteralPath $ManagedScriptPath -Destination $backup -ErrorAction Stop
                Write-OK "Previous manager backed up: $backup"
                Install-Self -UpdateOnly
            }
        } else {
            if (-not (Read-YesNo "ai-tools is not installed. Install $AiToolsVersion for this user?" $true)) { exit 0 }
            Install-Self
        }

        # Preserve explicit options. Without options, offer the complete tool
        # catalog, including newly added tools, then update selected tools.
        $forward = @()
        if ($PSBoundParameters.Count -eq 0) {
            if ($sameVersion) {
                if (-not (Read-YesNo "Force reinstall selected tools now?" $false)) { exit 0 }
                $forward = @("-ForceReinstall")
            } else {
                $forward = @("-ChooseTools")
            }
        } else {
            foreach ($item in $PSBoundParameters.GetEnumerator()) {
                if ($item.Value -is [switch] -or $item.Value -is [System.Management.Automation.SwitchParameter]) {
                    if ($item.Value.IsPresent) { $forward += "-$($item.Key)" }
                } elseif ($item.Value -is [array]) {
                    $forward += "-$($item.Key)"
                    $forward += ($item.Value -join ",")
                } else {
                    $forward += "-$($item.Key)"
                    $forward += [string]$item.Value
                }
            }
        }
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ManagedScriptPath @forward
        exit $LASTEXITCODE
    }

    if ($PSBoundParameters.Count -eq 0) {
        switch (Read-MainAction) {
            "quit" { exit 0 }
            "check" { $Check = $true }
            "dash" { $Command = "dash" }
            "reinstall" {
                $ForceReinstall = $true
                $Tools = @(Select-ToolsInteractive "Reinstall")
                if ($Tools.Count -eq 0) { exit 0 }
            }
            "uninstall" {
                $selected = @(Select-ToolsInteractive "Uninstall")
                if ($selected.Count -eq 0) { exit 0 }
                Uninstall-Tools $selected
                exit 0
            }
        }
    }

    $state = Load-State

    if ($ForceReinstall -and $Check) {
        throw "-ForceReinstall and -Check cannot be combined."
    }
    if ($Check -and ($UI -or $Command -eq "dash")) {
        throw "-Check cannot launch a dashboard."
    }
    if (-not $Check) { Install-Self }

    if ($UI) {
        Launch-UI $UI
        exit 0
    }

    if ($Command -eq "dash") {
        Launch-Dashboard @($state.selectedTools) $Dashboard
        exit 0
    }

    $selected = @(Resolve-SelectedTools $state)

    if ($selected.Count -eq 0) {
        Write-Warn2 "No tools selected. Nothing to do."
        exit 0
    }

    # Diagnostics must never modify the saved selection.
    if (-not $Check) {
        if ($ForceReinstall -or ($Tools -and -not $All)) {
            $state.selectedTools = @((@($state.selectedTools) + $selected) | Select-Object -Unique)
        } else {
            $state.selectedTools = @($selected)
        }
    }

    Write-Section "AI Tools" -Always
    Write-Host "Tools managed on this machine: $($selected -join ', ')" -ForegroundColor White
    if ($Check) {
        Write-Host "Mode: DIAGNOSTICS ONLY" -ForegroundColor Yellow
    } elseif ($ForceReinstall) {
        Write-Host "Mode: FORCED REINSTALLATION" -ForegroundColor Yellow
    } else {
        Write-Host "Mode: INSTALL / UPDATE" -ForegroundColor Green
    }

    if (-not $Check) {
        Initialize-InstallPlan $selected
        Test-InstallPrerequisites $selected
    } elseif ($selected -contains "TokenOptimizer" -and -not $SkipDashboardBuild) {
        Ensure-Git
    }
    if ($selected -contains "REA" -and -not $Check) {
        Ensure-Node
    }

    # Tools
    $failedTools = @()
    foreach ($tool in $selected) {
        try {
            switch ($tool) {
                "RTK"            { Install-OrUpdate-Rtk $state }
                "TokenOptimizer" { Install-OrUpdate-TokenOptimizer $state }
                "Serena"         { Install-OrUpdate-Serena $state }
                "CodebaseMemory" { Install-OrUpdate-CodebaseMemory $state }
                "REA"            { Install-OrUpdate-Rea $state }
            }
        } catch {
            Write-Fail "$tool failed: $($_.Exception.Message)"
            $failedTools += $tool
            Set-ToolState $state $tool $null $null "failed"
        }
    }

    # Configure MCP only after binaries are installed / available.
    Configure-CopilotMcp $selected
    Configure-CodexIntegration $selected
    Configure-CopilotInstructions $selected

    Show-StateSummary $state $selected
    Show-UiCommands $selected

    if ($failedTools.Count -gt 0) {
        throw "Some tools failed: $($failedTools -join ', '). Other selected tools were processed."
    }
    if (-not $Check) { Save-State $state }
    if (-not $Check) {
        Write-Warn2 "After the first installation, fully close and restart VS Code, VS Code Insiders, and Codex to pick up PATH changes."
        Write-OK "Installation / update completed."
    } else {
        Write-OK "Diagnostics completed. No updates were applied."
    }
}
catch {
    Write-Host ""
    Write-Fail $_.Exception.Message
    if ($_.ScriptStackTrace) {
        Write-Host $_.ScriptStackTrace -ForegroundColor DarkGray
    }
    exit 1
}
