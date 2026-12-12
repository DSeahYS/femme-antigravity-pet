param(
    [switch]$Launch,
    [string]$CustomSpritePath = '',
    [switch]$ForceSprite,
    [switch]$FetchAnimations,
    [switch]$SkipBuild
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$rootDir = $PSScriptRoot
$spriteScript = Join-Path $rootDir 'scripts\prepare-femme-sprite.ps1'
$spriteOut = Join-Path $rootDir 'assets\femme-sprite.png'
$customSourceDefault = Join-Path $rootDir 'assets\custom-source.png'
$animScript = Join-Path $rootDir 'scripts\fetch-femme-animations.ps1'
$animDir = Join-Path $rootDir 'assets\animations'
$animManifest = Join-Path $animDir 'manifest.json'
$animCheckFile = Join-Path $animDir '7tv_femme_dance1.gif'
$appDir = Join-Path $rootDir 'app'
$csPath = Join-Path $appDir 'FemmePet.cs'
$exePath = Join-Path $appDir 'FemmePet.exe'
$fwDir = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319'
$cscPath = Join-Path $fwDir 'csc.exe'

# Step 1: Prepare base Femme Soule sprite
if (-not [string]::IsNullOrWhiteSpace($CustomSpritePath)) {
    Write-Host 'Preparing custom Femme sprite...'
    & $spriteScript -SourcePath $CustomSpritePath -OutPath $spriteOut
}
elseif ($ForceSprite -and (Test-Path -LiteralPath $customSourceDefault)) {
    Write-Host 'Preparing Femme sprite from assets\custom-source.png...'
    & $spriteScript -SourcePath $customSourceDefault -OutPath $spriteOut
}
elseif ($ForceSprite -or -not (Test-Path -LiteralPath $spriteOut)) {
    Write-Host 'Preparing default Femme Soule sprite...'
    & $spriteScript -OutPath $spriteOut
}

# Step 1b: Fetch animation pack if missing, incomplete, or -FetchAnimations is specified
if ($FetchAnimations -or -not (Test-Path -LiteralPath $animManifest) -or -not (Test-Path -LiteralPath $animCheckFile) -or -not (Test-Path -LiteralPath $spriteOut)) {
    Write-Host 'Fetching Femme Soule animation pack...'
    & $animScript -OutDir $animDir -IdleSpritePath $spriteOut
}

# Step 2: Stop any running FemmePet process only (never touch SuiseiPet)
if (-not $SkipBuild -or $Launch) {
    $running = Get-Process -Name 'FemmePet' -ErrorAction SilentlyContinue
    if ($running) {
        Write-Host 'Stopping running FemmePet process...'
        Stop-Process -Name 'FemmePet' -Force -ErrorAction SilentlyContinue
        Start-Sleep -Milliseconds 300
    }
}

# Step 3: Compile app\FemmePet.cs into app\FemmePet.exe
if (-not $SkipBuild) {
    if (-not (Test-Path -LiteralPath $csPath)) {
        throw "Missing C# source file: $csPath"
    }
    if (-not (Test-Path -LiteralPath $cscPath)) {
        throw "Missing C# compiler: $cscPath"
    }

    $refs = @(
        'System.dll',
        'System.Core.dll',
        'System.Drawing.dll',
        'System.Windows.Forms.dll',
        'System.Web.Extensions.dll',
        'System.Xaml.dll',
        'WPF\WindowsBase.dll',
        'WPF\PresentationCore.dll',
        'WPF\PresentationFramework.dll'
    ) | ForEach-Object { "/reference:$(Join-Path $fwDir $_)" }

    $cscArgs = @(
        '/nologo',
        '/target:winexe',
        '/optimize+',
        '/utf8output',
        "/out:$exePath"
    ) + $refs + @($csPath)

    Write-Host 'Compiling FemmePet.exe...'
    & $cscPath @cscArgs
    if ($LASTEXITCODE -ne 0) {
        throw "csc.exe failed with exit code $LASTEXITCODE"
    }
}

# Step 4: Register FemmePetLauncher scheduled task (on-demand only, no auto-boot trigger)
$taskName = 'FemmePetLauncher'
$userName = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$action = New-ScheduledTaskAction -Execute $exePath -WorkingDirectory $appDir
$principal = New-ScheduledTaskPrincipal -UserId $userName -LogonType Interactive -RunLevel Limited
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit ([TimeSpan]::Zero) -MultipleInstances IgnoreNew

Write-Host "Registering scheduled task '$taskName'..."
Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings -Force | Out-Null

# Step 4b: Sync installed Antigravity plugin
$pluginsDir = Join-Path $env:USERPROFILE '.gemini\config\plugins'
$pluginTarget = Join-Path $pluginsDir 'femme-pet'
Write-Host 'Syncing Antigravity plugin...'
try {
    if (Test-Path -LiteralPath $pluginsDir) {
        Get-ChildItem -LiteralPath $pluginsDir -Filter '.install-*' -Force -ErrorAction SilentlyContinue |
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    }
    $installedViaCli = $false
    if (-not (Test-Path -LiteralPath $pluginTarget) -and (Get-Command 'agy' -ErrorAction SilentlyContinue)) {
        & agy plugin install $rootDir 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $pluginTarget)) {
            $installedViaCli = $true
        }
        elseif (Test-Path -LiteralPath $pluginsDir) {
            Get-ChildItem -LiteralPath $pluginsDir -Filter '.install-*' -Force -ErrorAction SilentlyContinue |
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
    if (-not $installedViaCli) {
        if (-not (Test-Path -LiteralPath $pluginTarget)) {
            New-Item -ItemType Directory -Force -Path $pluginTarget | Out-Null
        }
        & robocopy $rootDir $pluginTarget /MIR /XD .git /NFL /NDL /NJH /NJS /NC /NS | Out-Null
        if ($LASTEXITCODE -ge 8) {
            Write-Warning "Antigravity plugin robocopy exited with code $LASTEXITCODE."
        }
    }
}
catch {
    Write-Warning "Antigravity plugin sync failed: $_"
}

# Step 5: Optionally launch FemmePet
if ($Launch) {
    Write-Host 'Launching FemmePet...'
    try {
        Start-ScheduledTask -TaskName $taskName
    }
    catch {
        Start-Process -FilePath $exePath -WorkingDirectory $appDir
    }
}

Write-Host "Build complete: $exePath"
