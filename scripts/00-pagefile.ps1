# Sets a fixed 16 GB pagefile on C: (the SSD) and turns automatic management off.
# Why: the engine sizes its prompt chunk and the CPU prefill share from the Windows commit limit.
# On this PC it moved prefill from 412 to 703 tok/s. Reboot is required.
# Run as Administrator:  powershell -ExecutionPolicy Bypass -File scripts\00-pagefile.ps1
$ErrorActionPreference = 'Stop'

$id = [Security.Principal.WindowsIdentity]::GetCurrent()
$admin = (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $admin) { throw 'Run this script as Administrator (it changes the pagefile).' }

$cs = Get-CimInstance -ClassName Win32_ComputerSystem
if ($cs.AutomaticManagedPagefile) {
    Set-CimInstance -InputObject $cs -Property @{ AutomaticManagedPagefile = $false }
    Start-Sleep -Seconds 2
    Write-Host 'automatic pagefile management: off'
}

$want = 16384
$pf = Get-CimInstance -ClassName Win32_PageFileSetting -ErrorAction SilentlyContinue
if ($pf) {
    Set-CimInstance -InputObject $pf -Property @{ InitialSize = $want; MaximumSize = $want }
} else {
    New-CimInstance -ClassName Win32_PageFileSetting -Property @{
        Name = 'C:\pagefile.sys'; InitialSize = $want; MaximumSize = $want } | Out-Null
}
Get-CimInstance -ClassName Win32_PageFileSetting | Select-Object Name, InitialSize, MaximumSize | Format-Table -AutoSize
Write-Host ''
Write-Host 'Reboot now. After the reboot the commit limit is about 80 GiB and the engine picks chunk 1024.'
Write-Host 'Undo: set AutomaticManagedPagefile back to $true (System > Advanced > Performance).'
