$ErrorActionPreference = 'Stop'
$install = Join-Path $env:LOCALAPPDATA 'UsageDock'
New-Item -ItemType Directory -Force -Path $install | Out-Null
$exe = Join-Path $install 'UsageDock.exe'
foreach ($instance in @(Get-Process -Name UsageDock -ErrorAction SilentlyContinue)) {
    if ($instance.Path -eq $exe) {
        Stop-Process -InputObject $instance
        $instance.WaitForExit()
    }
}
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'UsageDock.exe') -Destination $exe -Force
$wsh = New-Object -ComObject WScript.Shell
foreach ($folder in @([Environment]::GetFolderPath('DesktopDirectory'), [Environment]::GetFolderPath('Startup'))) {
    $shortcutPath = Join-Path $folder 'Usage Dock.lnk'
    $shortcut = $wsh.CreateShortcut($shortcutPath)
    $shortcut.TargetPath = $exe
    $shortcut.WorkingDirectory = $install
    $shortcut.Description = 'Codex and Claude subscription usage'
    $shortcut.Save()
    Get-Item -LiteralPath $shortcutPath | Select-Object -ExpandProperty FullName
}
Start-Process -FilePath $exe -WindowStyle Normal
