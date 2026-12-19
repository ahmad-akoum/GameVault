param([Parameter(Mandatory)][string]$Executable)
$ErrorActionPreference='Stop'
$exe=(Resolve-Path $Executable).Path
$root=Join-Path $env:TEMP ("GameVault-startup-"+[guid]::NewGuid())
$original=$env:GAMEVAULT_DATA_DIR
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class StartupWindow {
 [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int command);
 [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
 [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
}
"@
function Start-Fixture([switch]$Automatic) {
    $options=@{FilePath=$exe;PassThru=$true;WindowStyle='Hidden'}
    if($Automatic){$options.ArgumentList='--startup'}
    Start-Process @options
}
function Assert-Duplicate($process) {
    if(!$process.WaitForExit(9000) -or $process.ExitCode -ne 0){throw 'Duplicate did not exit successfully'}
}
$apps=@()
try {
    foreach($id in 'first','second') {
        $env:GAMEVAULT_DATA_DIR=Join-Path $root $id
        New-Item -ItemType Directory $env:GAMEVAULT_DATA_DIR|Out-Null
        '{"version":2,"games":[],"sessions":[],"settings":{"closeToTray":false}}' |
            Set-Content "$env:GAMEVAULT_DATA_DIR\vault.json" -Encoding ascii
        $a=Start-Fixture -Automatic:($id -eq 'second')
        $b=Start-Fixture -Automatic:($id -eq 'first')
        Start-Sleep -Seconds 5
        $apps+=@($a,$b)
        $live=@($a,$b | Where-Object {!$_.HasExited})
        if($live.Count -ne 1){throw 'Expected one instance per vault'}
        Assert-Duplicate (@($a,$b | Where-Object HasExited)[0])
        $h=$live[0].MainWindowHandle
        if(!$h.ToInt64()){throw 'Missing primary window'}
        [void][StartupWindow]::ShowWindow($h,6)
        Assert-Duplicate (Start-Fixture -Automatic)
        if(![StartupWindow]::IsIconic($h)){throw 'Automatic duplicate raised window'}
        Assert-Duplicate (Start-Fixture)
        Start-Sleep -Milliseconds 500
        if([StartupWindow]::IsIconic($h) -or ![StartupWindow]::IsWindowVisible($h)){throw 'Manual restore failed'}
    }
    if(@($apps | Where-Object {!$_.HasExited}).Count -ne 2){throw 'Isolation failed'}
} finally {
    $env:GAMEVAULT_DATA_DIR=$original
    foreach($app in $apps) {
        if(!$app.HasExited) {
            if(!$app.CloseMainWindow() -or !$app.WaitForExit(15000) -or $app.ExitCode -ne 0){throw 'Shutdown failed'}
        }
    }
}
"Startup races, isolated vaults, automatic skip, manual restore and shutdown passed in $root"
