# Installs RustDesk, the virtual monitor and DuoHelper on Windows 10 (2004) or 11.
#
#   Install.cmd               RustDesk version we tested with
#   Install.cmd -Latest       newest RustDesk
#   Install.cmd -SkipRustDesk leave RustDesk alone
#   Install.cmd -Uninstall    remove DuoHelper and the virtual monitor (not RustDesk)
#
# A virtual monitor that another program installed is only borrowed: it isn't
# changed here and stays when DuoHelper goes.
#
# Safe to run again: it updates what is there, and never downgrades RustDesk.
param([switch]$Latest, [switch]$SkipRustDesk, [switch]$Uninstall, [switch]$Elevated)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'  # makes downloads much faster
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole('Administrators')
if (-not $admin) {
    $flags = foreach ($p in $PSBoundParameters.Keys) { "-$p" }
    Start-Process powershell -Verb RunAs -ArgumentList (@('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$here\install.ps1`"", '-Elevated') + $flags)
    exit
}

$app = "$env:ProgramFiles\DuoHelper"
$ours = "$app\our-monitor"  # there if we installed the virtual monitor
$task = 'DuoHelper'
$vddHome = 'C:\VirtualDisplayDriver'
$vddVersion = '25.7.23'
$vddUrl = "https://github.com/VirtualDrivers/Virtual-Display-Driver/releases/download/$vddVersion/VirtualDisplayDriver-x86.Driver.Only.zip"
$temp = Join-Path $env:TEMP ("duohelper-" + [Guid]::NewGuid().ToString('N'))

function Say($text) { Write-Host "`n== $text" -ForegroundColor Cyan }

function Stop-Helper {
    Stop-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue
    Get-Process duohelper -ErrorAction SilentlyContinue | Stop-Process -Force
    Start-Sleep -Milliseconds 500
}

function Get-Monitor { Get-PnpDevice -Class Display -ErrorAction SilentlyContinue | Where-Object { $_.HardwareID -contains 'Root\MttVDD' } }

function Install-RustDesk {
    $tested = Get-Content "$here\rustdesk-tested.txt"
    if ($Latest) {
        try { $release = Invoke-RestMethod 'https://api.github.com/repos/rustdesk/rustdesk/releases/latest' }
        catch { throw "GitHub didn't say what the newest RustDesk is. Try again in an hour, or without -Latest." }
        $tag = $release.tag_name
        $name = "rustdesk-$tag-x86_64.exe"
        $asset = $release.assets | Where-Object name -eq $name
        if (-not $asset) { throw "RustDesk $tag has no Windows installer." }
        $url = $asset.browser_download_url
        $digest = "$($asset.digest)" -replace '^sha256:'
    } else {
        $tag = $tested[0].Trim()
        $name = "rustdesk-$tag-x86_64.exe"
        $url = "https://github.com/rustdesk/rustdesk/releases/download/$tag/$name"
        $digest = ($tested -like "*  $name").Split(' ')[0]
    }
    $want = [version]$tag
    $exe = "$env:ProgramFiles\RustDesk\rustdesk.exe"
    if (Test-Path $exe) {
        $v = (Get-Item $exe).VersionInfo
        $have = [version]"$($v.FileMajorPart).$($v.FileMinorPart).$($v.FileBuildPart)"
        if ($have -ge $want) { Write-Host "RustDesk $have is already installed."; return }
        Write-Host "Updating RustDesk $have to $want."
    }
    $file = "$temp\$name"
    Invoke-WebRequest $url -OutFile $file -UseBasicParsing
    if ($digest -and $digest -ne (Get-FileHash $file -Algorithm SHA256).Hash) { throw 'The RustDesk download is damaged. Try again.' }
    if ((Get-AuthenticodeSignature $file).Status -ne 'Valid') { throw "The RustDesk download isn't signed properly, so it was not run." }
    Start-Process $file -ArgumentList '--silent-install'
    # It hands over to a copy of itself, so wait for the result instead.
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep 2
        $s = Get-Service RustDesk -ErrorAction SilentlyContinue
        if ($s -and $s.Status -eq 'Running' -and (Test-Path $exe)) { Write-Host "RustDesk $want is installed."; return }
    }
    throw "RustDesk didn't finish installing."
}

function Install-Monitor {
    if (Get-Monitor) {
        if (Test-Path $ours) { Write-Host 'The virtual monitor is already installed.' }
        else { Write-Host 'There is a virtual monitor from another program. DuoHelper borrows it while a phone is connected, and otherwise leaves it alone.' }
        return
    }
    if (-not (Test-Path "$vddHome\vdd_settings.xml")) {
        New-Item -ItemType Directory -Force $vddHome | Out-Null
        Copy-Item "$here\vdd_settings.xml" $vddHome
    }
    Invoke-WebRequest $vddUrl -OutFile "$temp\vdd.zip" -UseBasicParsing
    Expand-Archive "$temp\vdd.zip" "$temp\vdd"
    $inf = Get-ChildItem "$temp\vdd" -Recurse -Filter MttVDD.inf | Select-Object -First 1
    $cat = Get-ChildItem $inf.DirectoryName -Filter *.cat | Select-Object -First 1
    $sig = Get-AuthenticodeSignature $cat.FullName
    if ($sig.Status -ne 'Valid') { throw "The virtual monitor driver isn't signed properly ($($sig.Status)), so it was not installed." }
    # Trust this publisher for drivers, so Windows doesn't stop to ask.
    $store = New-Object Security.Cryptography.X509Certificates.X509Store 'TrustedPublisher', 'LocalMachine'
    $store.Open('ReadWrite'); $store.Add($sig.SignerCertificate); $store.Close()
    New-Item -ItemType File -Force $ours | Out-Null
    $p = Start-Process "$app\duohelper.exe" -ArgumentList '--add-screen', "`"$($inf.FullName)`"" -Wait -PassThru
    if ($p.ExitCode -ne 0 -or -not (Get-Monitor)) { throw 'Windows refused the virtual monitor driver.' }
    Write-Host 'The virtual monitor is installed.'
}

function Install-Helper {
    New-Item -ItemType Directory -Force $app | Out-Null
    Copy-Item "$here\duohelper.exe" $app -Force
}

function Start-Helper {
    # A task rather than the Startup folder, because only a program with
    # administrator rights can see and switch to windows that have them.
    $action = New-ScheduledTaskAction -Execute "$app\duohelper.exe"
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $who = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-544' -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit 0 -RestartCount 10 -RestartInterval (New-TimeSpan -Minutes 1) -MultipleInstances Parallel
    Register-ScheduledTask $task -Action $action -Trigger $trigger -Principal $who -Settings $settings -Force | Out-Null
    Start-ScheduledTask $task
}

try {
    New-Item -ItemType Directory $temp | Out-Null
    Stop-Helper
    if ($Uninstall) {
        Say 'Removing DuoHelper'
        if (Test-Path "$app\duohelper.exe") { Start-Process "$app\duohelper.exe" -ArgumentList '--restore' -Wait }
        Unregister-ScheduledTask $task -Confirm:$false -ErrorAction SilentlyContinue
        if (Test-Path $ours) { Get-Monitor | ForEach-Object { pnputil /remove-device $_.InstanceId | Out-Null } }
        Remove-Item $app -Recurse -Force -ErrorAction SilentlyContinue
        Write-Host 'Done. RustDesk is still installed.'
    } else {
        if (-not $SkipRustDesk) { Say 'RustDesk'; Install-RustDesk }
        Say 'Virtual monitor'
        Install-Helper
        Install-Monitor
        Say 'DuoHelper'
        Start-Helper
        Write-Host 'Done. Connect from DuoDesk on your phone.' -ForegroundColor Green
    }
} catch {
    Write-Host "`nIt didn't work: $_" -ForegroundColor Red
    $failed = $true
} finally {
    Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if ($Elevated) { Read-Host "`nPress Enter to close" }
if ($failed) { exit 1 }
