import ctypes, ctypes.wintypes as t, pathlib, subprocess, sys, time, os
here = pathlib.Path(__file__).parent
u, shell = ctypes.windll.user32, ctypes.windll.shell32
u.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
log = os.path.join(os.environ["TEMP"], "tray.txt")
subprocess.Popen([sys.executable, str(here / "mixer.py"), "tray", log])
time.sleep(4)
PS = r"""
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms,System.Drawing
Add-Type @'
using System;using System.Text;using System.Collections.Generic;using System.Runtime.InteropServices;
public class W{
 public delegate bool E(IntPtr h,IntPtr l);
 [DllImport("user32")]public static extern bool EnumWindows(E e,IntPtr l);
 [DllImport("user32")]public static extern bool IsWindowVisible(IntPtr h);
 [DllImport("user32",CharSet=CharSet.Unicode)]public static extern int GetClassName(IntPtr h,StringBuilder b,int n);
 [DllImport("user32",CharSet=CharSet.Unicode)]public static extern IntPtr FindWindow(string c,string t);
 public static List<string> All(){var o=new List<string>();EnumWindows((h,l)=>{if(IsWindowVisible(h)){var b=new StringBuilder(200);GetClassName(h,b,200);o.Add(h+" "+b);}return true;},IntPtr.Zero);return o;}
}
'@
$A=[Windows.Automation.AutomationElement]
function dump($c){ $h=[W]::FindWindow($c,$null); "== $c $h"; if($h -eq 0){return}
 $e=$A::FromHandle($h); foreach($x in $e.FindAll('Descendants',[Windows.Automation.Condition]::TrueCondition)){ $i=$x.Current; $p=($x.GetSupportedPatterns()|%{$_.ProgrammaticName -replace 'PatternIdentifiers.Pattern',''}) -join ','
  if($i.Name -or $i.AutomationId){"$($i.ControlType.ProgrammaticName) | $($i.ClassName) | $($i.AutomationId) | $($i.Name -replace "`n",'/') | $($i.BoundingRectangle) | $p"} } }
function shot($n){$b=[Windows.Forms.SystemInformation]::VirtualScreen;$i=New-Object Drawing.Bitmap $b.Width,$b.Height;[Drawing.Graphics]::FromImage($i).CopyFromScreen($b.Location,[Drawing.Point]::Empty,$b.Size);$i.Save("$PWD\windows\$n.png")}
"""
def ps(s):
    r = subprocess.run(["powershell", "-NoProfile", "-Command", PS + s], capture_output=True, text=True); print(r.stdout, r.stderr[:800], flush=True)

class Icon(ctypes.Structure):
    _fields_ = [("size", t.DWORD), ("h", t.HWND), ("id", t.UINT), ("guid", ctypes.c_byte * 16)]
u.FindWindowW.restype = t.HWND
def rect():
    h = u.FindWindowW("TestMixer", None); r = t.RECT()
    got = shell.Shell_NotifyIconGetRect(ctypes.byref(Icon(ctypes.sizeof(Icon), h, 5)), ctypes.byref(r))
    print("GetRect", h, hex(got & 0xffffffff), r.left, r.top, r.right, r.bottom, flush=True)
rect()
ps(r"""
[Environment]::OSVersion.Version
Get-ChildItem 'HKCU:\Control Panel\NotifyIconSettings' | % { $v=$_|Get-ItemProperty; "$($_.PSChildName) | $($v.ExecutablePath) | $($v.UID) | $($v.IconGuid) | $($v.InitialTooltip) | $($v.IconSnapshot.Length) | $($v.IsPromoted)" }
Get-ItemProperty 'HKCU:\Control Panel\NotifyIconSettings' | fl *
dump 'Shell_TrayWnd'
$b=$A::FromHandle([W]::FindWindow('Shell_TrayWnd',$null)).FindAll('Descendants',(New-Object Windows.Automation.PropertyCondition($A::AutomationIdProperty,'SystemTrayIcon')))
foreach($x in $b){ if($x.Current.Name -match 'Hidden'){ $x.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke(); 'opened'; break } }
Start-Sleep -Milliseconds 900
[W]::All()
dump 'TopLevelWindowForOverflowXamlIsland'
shot 'probe-flyout'
""")
rect()
ps(r"""
$h=[W]::FindWindow('TopLevelWindowForOverflowXamlIsland',$null)
"flyout $h visible $([W]::IsWindowVisible($h))"
foreach($x in $A::FromHandle($h).FindAll('Descendants',[Windows.Automation.Condition]::TrueCondition)){ if($x.Current.Name -like 'Test mixer*'){ 'found'; try{$x.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke();'invoked'}catch{"$_"}; break } }
Start-Sleep -Milliseconds 900
"flyout visible $([W]::IsWindowVisible($h))"
""")
print(open(log).read())
# "Open with" in the File Explorer
f = os.path.join(os.environ["TEMP"], "openwith"); os.makedirs(f, exist_ok=True); open(os.path.join(f, "a.txt"), "w").write("x")
subprocess.Popen(["explorer.exe", "/select,", os.path.join(f, "a.txt")]); time.sleep(6)
ps(r"""
[W]::All() | select -First 12
Add-Type -Namespace X -Name K -MemberDefinition '[DllImport("user32")]public static extern void mouse_event(int f,int x,int y,int d,IntPtr e);[DllImport("user32")]public static extern bool SetCursorPos(int x,int y);[DllImport("user32")]public static extern IntPtr GetForegroundWindow();'
$w=$A::FromHandle([X.K]::GetForegroundWindow()); "front $($w.Current.Name)"
$i=$w.FindFirst('Descendants',(New-Object Windows.Automation.AndCondition((New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)),(New-Object Windows.Automation.PropertyCondition($A::NameProperty,'a.txt')))))
if(!$i){$i=$w.FindFirst('Descendants',(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::ListItem)))}
$r=$i.Current.BoundingRectangle; "$($i.Current.Name) $r"
[X.K]::SetCursorPos($r.X+30,$r.Y+$r.Height/2); [X.K]::mouse_event(8,0,0,0,0); [X.K]::mouse_event(16,0,0,0,0)
Start-Sleep -Milliseconds 1500; shot 'probe-openwith-1'
$before=[W]::All(); $before | select -First 8
$root=$A::RootElement; $o=$null
foreach($t in $root.FindAll('Children',[Windows.Automation.Condition]::TrueCondition)){ $o=$t.FindFirst('Descendants',(New-Object Windows.Automation.PropertyCondition($A::NameProperty,'Open with'))); if($o){"in $($t.Current.ClassName)"; break} }
if($o){ "$($o.Current.ControlType.ProgrammaticName) $($o.Current.ClassName) patterns $(($o.GetSupportedPatterns()|%{$_.ProgrammaticName}) -join ',')"
 $s=[Diagnostics.Stopwatch]::StartNew()
 try{$o.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()}catch{"expand: $_"}
 foreach($k in 1..12){ Start-Sleep -Milliseconds 400; "at $($s.ElapsedMilliseconds)"
  [W]::All() | ?{ $before -notcontains $_ } | %{ "  new $_"; $e=$A::FromHandle([IntPtr][long]($_ -split ' ')[0]); foreach($x in $e.FindAll('Descendants',[Windows.Automation.Condition]::TrueCondition)){ "     $($x.Current.ControlType.ProgrammaticName) | $($x.Current.ClassName) | $($x.Current.Name)" } }
  $c=$o.FindAll('Descendants',(New-Object Windows.Automation.PropertyCondition($A::ControlTypeProperty,[Windows.Automation.ControlType]::MenuItem))); "  inside $($c.Count) state $($o.GetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern).Current.ExpandCollapseState)" }
 shot 'probe-openwith-2' }
""")
