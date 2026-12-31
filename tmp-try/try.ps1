# Tries DuoDesk-Setup.exe on a fresh Windows: only for GitHub's machines, because it
# installs and removes everything. Saves pictures of the windows beside itself.
$ErrorActionPreference = 'Stop'
if (-not $env:GITHUB_ACTIONS) { throw 'Only on a throwaway machine' }
$setup = "$PWD\DuoDesk-Setup.exe"
$app = "$env:ProgramFiles\DuoDesk\app\DuoDesk.exe"
$link = "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\DuoDesk.lnk"
$key = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\DuoDeskSetup'
Add-Type -AssemblyName System.Windows.Forms, System.Drawing

function Picture($name) {
    $b = [System.Windows.Forms.SystemInformation]::VirtualScreen
    $i = New-Object System.Drawing.Bitmap $b.Width, $b.Height
    [System.Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
    $i.Save("$PWD\$name.png")
}
function Check($what, $ok) { if ($ok) { Write-Host "ok   $what" } else { throw "FAILED: $what" } }
# Not Start-Process -Wait: that also waits for everything the program has started.
function Run($exe, $flags, $seconds) {
    $p = Start-Process $exe -ArgumentList $flags -PassThru
    $null = $p.Handle  # or ExitCode stays empty
    if (-not $p.WaitForExit($seconds * 1000)) { Picture 'stuck'; throw "FAILED: $exe $flags did not end" }
    return $p
}
function Setup($flags, $want = 0) {
    $p = Run $setup $flags 300
    Check "setup $flags ends with $want (was $($p.ExitCode))" ($p.ExitCode -eq $want)
}
function Hello {
    # We aren't RustDesk, the only one it answers since 0.9.7.
    New-Item "$env:ProgramFiles\DuoHelper\any-caller" -ItemType File -Force | Out-Null
    for ($i = 0; $i -lt 15; $i++) {
        try {
            $c = New-Object Net.Sockets.TcpClient '127.0.0.1', 47653
            $s = $c.GetStream(); $s.ReadTimeout = 5000
            $b = [Text.Encoding]::ASCII.GetBytes("{`"duo`":1}`n"); $s.Write($b, 0, $b.Length)
            $line = (New-Object IO.StreamReader $s).ReadLine(); $c.Close()
            return $line -match '"hello"'
        } catch { Start-Sleep 1 }
    }
    return $false
}
function RustDeskVersion { (Get-Item "$env:ProgramFiles\RustDesk\rustdesk.exe").VersionInfo.FileVersion }

# What a person sees first
$p = Start-Process $setup -PassThru; Start-Sleep 5; Picture 'setup'
$p | Stop-Process -Force; Get-Process DuoDesk-Setup -ErrorAction SilentlyContinue | Stop-Process -Force

Setup '/S /NOHELPER'
Check 'the app alone' ((Test-Path $app) -and (Test-Path $link))
Check 'no helper, no RustDesk with it' (-not (Get-Process duohelper -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:ProgramFiles\RustDesk"))

Setup '/S'
Check 'RustDesk came along' ((Get-Service RustDesk).Status -eq 'Running')
Check 'the helper answers' (Hello)
$k = Get-ItemProperty $key
Check "in Windows' list of apps: $($k.DisplayName) $($k.DisplayVersion)" ($k.DisplayName -eq 'DuoDesk')

# Again, as an update: RustDesk stays as it is
$before = RustDeskVersion; $installed = (Get-Item "$env:ProgramFiles\RustDesk\rustdesk.exe").LastWriteTime
Setup '/S'
Check "RustDesk untouched ($before)" ((RustDeskVersion) -eq $before -and (Get-Item "$env:ProgramFiles\RustDesk\rustdesk.exe").LastWriteTime -eq $installed)
Check 'the helper answers again' (Hello)

$p = Start-Process $setup -PassThru; Start-Sleep 5; Picture 'setup-again'
$p | Stop-Process -Force; Get-Process DuoDesk-Setup -ErrorAction SilentlyContinue | Stop-Process -Force

# The app, from the Start menu, with a made-up server (127.0.0.9) as package.sh would bring it
Set-Content "$env:ProgramFiles\DuoDesk\app\server.txt" "127.0.0.9`nkey="
Start-Process $link; Start-Sleep 20; Picture 'app'
$running = Get-Process DuoDesk -ErrorAction SilentlyContinue
Get-CimInstance Win32_Process -Filter "Name='DuoDesk.exe'" | ForEach-Object { Write-Host "     $($_.ProcessId) from $($_.ParentProcessId), session $($_.SessionId): $($_.CommandLine)" }
Get-Service | Where-Object { $_.Name -like '*Duo*' } | ForEach-Object { Write-Host "     service $($_.Name) $($_.Status)" }
Check 'the app runs' ($running)
# An installed RustDesk has a service, and processes with these arguments. (The second
# process here, --run-as-system, comes from everything running as administrator.)
$lines = (Get-CimInstance Win32_Process -Filter "Name='DuoDesk.exe'").CommandLine -join "`n"
Check 'it does not take itself for an installed RustDesk' (-not (Get-Service DuoDesk -ErrorAction SilentlyContinue) -and $lines -notmatch '--(server|service|tray)\b')
Setup '/S' 2
Check 'an open app is left alone' ((Test-Path $app) -and (Get-Process DuoDesk -ErrorAction SilentlyContinue))
Get-Process DuoDesk -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue; Start-Sleep 3
$log = Get-ChildItem "$env:APPDATA\DuoDesk\log" -Recurse -Filter *.log -ErrorAction SilentlyContinue | Get-Content
$log | Select-Object -Last 15
if ($env:STAND_IN -ne '1') { Check 'it uses the server from server.txt' ($log -match '127\.0\.0\.9') }

# _? makes the uninstaller stay, so that its end can be waited for; it can't delete itself then.
$p = Run "$env:ProgramFiles\DuoDesk\Uninstall.exe" "/S _?=$env:ProgramFiles\DuoDesk" 120
Check "uninstall ends with 0 (was $($p.ExitCode))" ($p.ExitCode -eq 0)
Check 'app, link and list entry are gone' (-not (Test-Path $app) -and -not (Test-Path $link) -and -not (Test-Path $key))
Check 'the helper is gone' (-not (Get-Process duohelper -ErrorAction SilentlyContinue) -and -not (Test-Path "$env:ProgramFiles\DuoHelper"))
Check 'RustDesk stays' ((Get-Service RustDesk).Status -eq 'Running')
