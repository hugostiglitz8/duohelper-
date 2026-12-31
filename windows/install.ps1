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
$vddSha256 = 'e24210692b442b39af763536330ce78b423f19342b7a7792c26de3944e418b3a'
$vddSigner = '3CF8CF26D8BA266C3A483AB7D26D4A818E317D76'  # SignPath Foundation, who signed that one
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
        if (-not $digest) { throw "GitHub has no checksum for RustDesk $tag. Try without -Latest." }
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
    if ($digest -ne (Get-FileHash $file -Algorithm SHA256).Hash) { throw 'The RustDesk download is damaged. Try again.' }
    $sig = Get-AuthenticodeSignature $file
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch '(^|, )O=Purslane(,|$)') {
        throw "The RustDesk download isn't signed by RustDesk's makers, so it was not run."
    }
    Start-Process $file -ArgumentList '--silent-install'
    # It hands over to a copy of itself, so wait for the result instead.
    for ($i = 0; $i -lt 60; $i++) {
        Start-Sleep 2
        $s = Get-Service RustDesk -ErrorAction SilentlyContinue
        if ($s -and $s.Status -eq 'Running' -and (Test-Path $exe)) { Write-Host "RustDesk $want is installed."; return }
    }
    throw "RustDesk didn't finish installing."
}

# Trusted only while the driver is installed, so that Windows doesn't stop to ask.
# Nothing else that its publisher signed should go in unasked. (Up to 0.9.6 it stayed.)
function Set-Trust($certificate) {
    $store = New-Object Security.Cryptography.X509Certificates.X509Store 'TrustedPublisher', 'LocalMachine'
    $store.Open('ReadWrite')
    $there = $store.Certificates.Find('FindByThumbprint', $vddSigner, $false)
    if ($certificate) { if (-not $there.Count) { $store.Add($certificate); $store.Close(); return $true } }
    elseif ($there.Count) { $store.RemoveRange($there) }
    $store.Close()
    return $false
}

# A folder made in C:\ can be written to by everyone, and the helper and the driver
# go by what is in this one. The driver runs as LOCAL SERVICE and only reads.
function Protect-Settings {
    & icacls.exe $vddHome /inheritance:r /grant '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-18:(OI)(CI)F' `
        '*S-1-5-19:(OI)(CI)RX' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
    if ($LASTEXITCODE) { throw "The settings of the virtual monitor couldn't be protected." }
}

function Install-Monitor {
    if (Get-Monitor) {
        if (Test-Path $ours) {
            Protect-Settings
            Set-Trust $null | Out-Null
            Write-Host 'The virtual monitor is already installed.'
        }
        else { Write-Host 'There is a virtual monitor from another program. DuoHelper borrows it while a phone is connected, and otherwise leaves it alone.' }
        return
    }
    if (-not (Test-Path "$vddHome\vdd_settings.xml")) {
        New-Item -ItemType Directory -Force $vddHome | Out-Null
        Protect-Settings
        Copy-Item "$here\vdd_settings.xml" $vddHome
    }
    Invoke-WebRequest $vddUrl -OutFile "$temp\vdd.zip" -UseBasicParsing
    if ($vddSha256 -ne (Get-FileHash "$temp\vdd.zip" -Algorithm SHA256).Hash) { throw "The virtual monitor download isn't the file we know, so it was not used." }
    Expand-Archive "$temp\vdd.zip" "$temp\vdd"
    $inf = Get-ChildItem "$temp\vdd" -Recurse -Filter MttVDD.inf | Select-Object -First 1
    $cat = Get-ChildItem $inf.DirectoryName -Filter *.cat | Select-Object -First 1
    $sig = Get-AuthenticodeSignature $cat.FullName
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Thumbprint -ne $vddSigner) { throw "The virtual monitor driver isn't signed properly ($($sig.Status)), so it was not installed." }
    $added = Set-Trust $sig.SignerCertificate
    New-Item -ItemType File -Force $ours | Out-Null
    try {
        $p = Start-Process "$app\duohelper.exe" -ArgumentList '--add-screen', "`"$($inf.FullName)`"" -Wait -PassThru
    } finally {
        if ($added) { Set-Trust $null | Out-Null }
    }
    if ($p.ExitCode -ne 0 -or -not (Get-Monitor)) {
        # Else one that somebody else installs later would count as ours.
        if (-not (Get-Monitor)) { Remove-Item $ours -Force -ErrorAction SilentlyContinue }
        throw 'Windows refused the virtual monitor driver.'
    }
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
        if (Test-Path $ours) {
            $inf = Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.HardwareID -eq 'Root\MttVDD' } | Select-Object -First 1 -ExpandProperty InfName
            Get-Monitor | ForEach-Object { pnputil /remove-device $_.InstanceId | Out-Null }
            if ("$inf" -match '^oem\d+\.inf$') { pnputil /delete-driver $inf | Out-Null }
            Set-Trust $null | Out-Null
            Remove-Item $vddHome -Recurse -Force -ErrorAction SilentlyContinue
        }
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
