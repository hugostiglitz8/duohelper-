# What a real Windows desktop offers: the taskbar's buttons, touch, the tablet look.
$ErrorActionPreference = 'Continue'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes, System.Windows.Forms, System.Drawing
Add-Type @'
using System; using System.Runtime.InteropServices; using System.Threading;
public static class T {
  [StructLayout(LayoutKind.Sequential)] public struct P { public int x, y; }
  [StructLayout(LayoutKind.Sequential)] public struct R { public int l, t, r, b; }
  [StructLayout(LayoutKind.Sequential)] public struct Info {
    public int type; public uint id, frame, flags; public IntPtr src, wnd; public P px, hi, pxRaw, hiRaw; public uint time, history; public int input; public uint keys; public ulong perf; public int change;
    public int touchFlags, touchMask; public R contact, contactRaw; public uint orientation, pressure; }
  [DllImport("user32", SetLastError=true)] public static extern bool InitializeTouchInjection(uint n, uint mode);
  [DllImport("user32", SetLastError=true)] public static extern bool InjectTouchInput(uint n, [In] Info[] i);
  [DllImport("user32")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32")] public static extern bool SetProcessDPIAware();
  [DllImport("user32")] public static extern int GetSystemMetrics(int i);
  static Info At(uint id, int x, int y, uint flags) { var i = new Info(); i.type = 2; i.id = id; i.flags = flags; i.px.x = x; i.px.y = y; i.touchMask = 7; i.orientation = 90; i.pressure = 500; i.contact = new R { l = x - 4, r = x + 4, t = y - 4, b = y + 4 }; return i; }
  const uint Down = 0x10000 | 2 | 4, Move = 0x20000 | 2 | 4, Up = 0x40000;
  public static string Go(int[][] from, int[][] to, int ms, int hold) {
    int n = from.Length; var a = new Info[n];
    for (int k = 0; k < n; k++) a[k] = At((uint)k, from[k][0], from[k][1], Down);
    if (!InjectTouchInput((uint)n, a)) return "down failed " + Marshal.GetLastWin32Error();
    for (int t = 0; t < hold; t += 16) { for (int k = 0; k < n; k++) a[k] = At((uint)k, from[k][0], from[k][1], Move); InjectTouchInput((uint)n, a); Thread.Sleep(16); }
    int steps = Math.Max(1, ms / 8);
    for (int s = 1; s <= steps && ms > 0; s++) { for (int k = 0; k < n; k++) a[k] = At((uint)k, from[k][0] + (to[k][0] - from[k][0]) * s / steps, from[k][1] + (to[k][1] - from[k][1]) * s / steps, Move); if (!InjectTouchInput((uint)n, a)) return "move failed " + Marshal.GetLastWin32Error(); Thread.Sleep(8); }
    for (int k = 0; k < n; k++) { a[k].flags = Up; } 
    return InjectTouchInput((uint)n, a) ? "ok" : "up failed " + Marshal.GetLastWin32Error();
  }
}
'@
[void][T]::SetProcessDPIAware()
$A = [Windows.Automation.AutomationElement]; $all = [Windows.Automation.Condition]::TrueCondition
function Title { $A::FromHandle([T]::GetForegroundWindow()).Current.Name }
function Shot($name) {
  $b = [Windows.Forms.SystemInformation]::VirtualScreen; $i = New-Object Drawing.Bitmap $b.Width, $b.Height
  [Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location, [Drawing.Point]::Empty, $b.Size); $i.Save("$PSScriptRoot\probe-$name.png")
}
function Dump($class) {
  $w = $A::RootElement.FindFirst('Children', (New-Object Windows.Automation.PropertyCondition($A::ClassNameProperty, $class)))
  if (-not $w) { return "no $class" }
  $w.FindAll('Descendants', $all) | ForEach-Object { $c = $_.Current; $r = $c.BoundingRectangle
    "{0,-12} {1,-34} [{2}] '{3}' {4},{5} {6}x{7} {8}" -f $c.ControlType.ProgrammaticName.Split('.')[1], $c.ClassName, $c.AutomationId, $c.Name, $r.X, $r.Y, $r.Width, $r.Height, (($_.GetSupportedPatterns() | ForEach-Object { $_.ProgrammaticName -replace 'PatternIdentifiers.Pattern' }) -join ',') }
}
function Menus {
  $A::RootElement.FindAll('Descendants', (New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty, [Windows.Automation.ControlType]::MenuItem))) |
    ForEach-Object { $c = $_.Current; "  '$($c.Name)' $($c.BoundingRectangle.Width)x$($c.BoundingRectangle.Height)" } | Select-Object -First 8
}
Get-ComputerInfo OsName, OsBuildNumber | Format-List
"touch digitizer: $([T]::GetSystemMetrics(94)) (0 = none), slate: $([T]::GetSystemMetrics(0x2003))"

"`n== the taskbar"
Start-Process notepad; Start-Process notepad; Start-Process explorer C:\Windows; Start-Sleep 5
Dump 'Shell_TrayWnd'
"`n== what is pinned"
Get-ChildItem "$env:APPDATA\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar" -ErrorAction SilentlyContinue | ForEach-Object Name
Shot 'taskbar'

"`n== the tablet look"
$k = 'HKLM:\SYSTEM\CurrentControlSet\Control\PriorityControl'
"ConvertibleSlateMode: $((Get-ItemProperty $k).ConvertibleSlateMode)"
Set-ItemProperty $k ConvertibleSlateMode 0 -Type DWord
Set-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' TaskbarSi 1 -Type DWord -ErrorAction SilentlyContinue
Stop-Process -Name explorer -Force; Start-Sleep 8
if (-not (Get-Process explorer -ErrorAction SilentlyContinue)) { Start-Process explorer; Start-Sleep 6 }
"slate: $([T]::GetSystemMetrics(0x2003))"
Dump 'Shell_TrayWnd' | Select-Object -First 14
Shot 'tablet'

"`n== touch"
"init: $([T]::InitializeTouchInjection(10, 3))"
$page = "$env:TEMP\touch.html"
@'
<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>t</title><body style="height:9000px;margin:0;font:20px sans-serif">
<input style="margin:40px;width:300px" value="some words to pick"><p>Scroll, pinch and hold here.</p><script>
let log={};const f=e=>{let k=e.type+':'+(e.pointerType||'');log[k]=(log[k]||0)+1};
for(const t of['pointerdown','pointercancel','click','contextmenu','wheel'])addEventListener(t,f,{passive:true});
let last=0;setInterval(()=>{document.title='t '+JSON.stringify({y:Math.round(scrollY),zoom:+visualViewport.scale.toFixed(2),touch:navigator.maxTouchPoints,...log})},100)</script>
'@ | Set-Content $page -Encoding UTF8
Stop-Process -Name notepad -Force
Start-Process "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe" "--no-first-run --user-data-dir=$env:TEMP\edge-touch --window-position=0,0 --window-size=900,700 `"$page`""; Start-Sleep 7
"start: $(Title)"
"flick: $([T]::Go(@(,@(400,550)), @(,@(400,300)), 90, 0))"; Start-Sleep -Milliseconds 100; "right after: $(Title)"; Start-Sleep 2; "after the glide: $(Title)"
"pinch: $([T]::Go(@(@(380,400),@(420,400)), @(@(200,400),@(600,400)), 400, 0))"; Start-Sleep 1; "pinched: $(Title)"
"hold: $([T]::Go(@(,@(400,500)), @(,@(400,500)), 0, 1100))"; Start-Sleep 1; "held: $(Title)"; Menus; Shot 'edge-hold'
Stop-Process -Name msedge -Force; Start-Sleep 1
Start-Process explorer C:\Windows\System32; Start-Sleep 5; Shot 'explorer'
$w = $A::FromHandle([T]::GetForegroundWindow()).Current.BoundingRectangle
$x = [int]($w.X + $w.Width * .6); $y = [int]($w.Y + $w.Height * .6)
$list = $A::FocusedElement; "front: $(Title)"
"hold in Explorer: $([T]::Go(@(,@($x,$y)), @(,@($x,$y)), 0, 1100))"; Start-Sleep 1; Menus; Shot 'explorer-hold'
[Windows.Forms.SendKeys]::SendWait('{ESC}'); Start-Sleep 1
"flick in Explorer: $([T]::Go(@(,@($x,$y)), @(,@($x,($y-200))), 90, 0))"; Start-Sleep 2; Shot 'explorer-flick'
"the pointer: $([Windows.Forms.Cursor]::Position)"
