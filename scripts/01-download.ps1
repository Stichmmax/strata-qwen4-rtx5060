# Downloads one AtomicChat Qwen4-35B-A3B Uncensored quant (both shards) with 8 parallel
# range requests, resume, and sha256 verification against the repo's own ple-shards/index.json.
#
#   powershell -ExecutionPolicy Bypass -File scripts\01-download.ps1 -Quant Q5_K_M -Dest C:\Strata-data\models\atomic-qwen4
#
# Quants and total size (shard 1 + shard 2, the n-gram table):
#   AD-IQ2_XXS  23.14 GB      AD-IQ2_XS  24.23 GB      AD-IQ3_S  31.09 GB
#   AD-IQ4_XS   35.43 GB      AD-Q4_K_M  38.58 GB      AD-Q5_K_M  43.65 GB
#   AD-Q6_K     54.14 GB      Q8_0       59.99 GB
# Bigger = better quality, slower (experts are read from RAM on the CPU).
param(
    [string]$Quant = 'Q5_K_M',
    [string]$Dest = 'C:\Strata-data\models\atomic-qwen4',
    [int]$Connections = 8,
    [int]$Parts = 32
)
$ErrorActionPreference = 'Stop'

$Repo = 'AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF'
$Base = "https://huggingface.co/$Repo/resolve/main/"
$IndexUrl = "https://huggingface.co/$Repo/raw/main/ple-shards/index.json"
$Out = Join-Path $Dest ($Quant -replace '^AD-', '')
New-Item -ItemType Directory -Force -Path $Out | Out-Null
$Log = Join-Path $Out 'download.log'

function Log([string]$m) {
    $line = "[dl] $(Get-Date -Format 'HH:mm:ss') $m"
    Add-Content -Path $Log -Value $line
    Write-Host $line
}

Log "quant $Quant -> $Out"
$index = Invoke-RestMethod -Uri $IndexUrl -TimeoutSec 60
$layout = $index.layouts."Qwen4-35B-A3B-Uncensored-$Quant"
if (-not $layout) {
    $names = $index.layouts.PSObject.Properties.Name -join ', '
    throw "quant '$Quant' is not in the repository index. Available: $names"
}

foreach ($file in $layout.files) {
    $name = $file.path
    $size = [int64]$file.bytes
    $sha = $file.sha256
    $dest = Join-Path $Out $name
    if ((Test-Path $dest) -and ((Get-Item $dest).Length -eq $size)) {
        $h = (Get-FileHash $dest -Algorithm SHA256).Hash.ToLower()
        if ($h -eq $sha) { Log "${name}: already complete"; continue }
        Log "${name}: hash mismatch, deleting"; Remove-Item $dest -Force
    }
    $partDir = Join-Path $Out ('parts-' + ([IO.Path]::GetFileNameWithoutExtension($name)))
    New-Item -ItemType Directory -Force -Path $partDir | Out-Null
    $chunk = [int64][math]::Ceiling($size / $Parts)
    $queue = New-Object System.Collections.Queue
    for ($i = 0; $i -lt $Parts; $i++) {
        $s = [int64]($i * $chunk); $e = [int64][math]::Min(($s + $chunk - 1), ($size - 1))
        if ($s -gt $e) { break }
        $pf = Join-Path $partDir ('p{0:D2}.part' -f $i)
        if ((Test-Path $pf) -and ((Get-Item $pf).Length -eq ($e - $s + 1))) { continue }
        $queue.Enqueue(@{ i = $i; s = $s; e = $e; pf = $pf })
    }
    Log "$name : $([math]::Round($size / 1GB, 2)) GiB, $($queue.Count) parts to fetch"
    $running = New-Object System.Collections.ArrayList
    $last = 0
    while (($queue.Count -gt 0) -or ($running.Count -gt 0)) {
        while (($running.Count -lt $Connections) -and ($queue.Count -gt 0)) {
            $job = $queue.Dequeue()
            $a = @('-L', '--fail', '--retry', '20', '--retry-delay', '2', '--retry-all-errors', '-s', '-S',
                   '-r', "$($job.s)-$($job.e)", '-o', $job.pf, ($Base + $name))
            $p = Start-Process -FilePath 'curl.exe' -ArgumentList $a -PassThru -WindowStyle Hidden
            [void]$running.Add(@{ p = $p; i = $job.i })
        }
        Start-Sleep -Seconds 15
        foreach ($r in @($running | Where-Object { $_.p.HasExited })) {
            if ($r.p.ExitCode -ne 0) { Log "$name : part $($r.i) curl exit $($r.p.ExitCode)" }
            [void]$running.Remove($r)
        }
        $have = (Get-ChildItem $partDir -File | Measure-Object Length -Sum).Sum
        Log ("{0}: {1:N2}/{2:N2} GiB, {3:N1} MB/s" -f $name, ($have / 1GB), ($size / 1GB), (($have - $last) / 15 / 1MB))
        $last = $have
    }
    $bad = 0
    foreach ($pf in Get-ChildItem $partDir -File) {
        $i = [int][regex]::Match($pf.Name, '\d+').Value
        $s = [int64]($i * $chunk); $e = [int64][math]::Min(($s + $chunk - 1), ($size - 1))
        if ($pf.Length -ne ($e - $s + 1)) { $bad++ }
    }
    if ($bad -gt 0) { throw "$name : $bad parts have the wrong size, rerun the script" }
    Log "$name : joining"
    $fs = [IO.File]::Create($dest)
    try {
        $buf = New-Object byte[] (16MB)
        foreach ($pf in (Get-ChildItem $partDir -File | Sort-Object Name)) {
            $src = [IO.File]::OpenRead($pf.FullName)
            try { while (($n = $src.Read($buf, 0, $buf.Length)) -gt 0) { $fs.Write($buf, 0, $n) } } finally { $src.Dispose() }
        }
    } finally { $fs.Dispose() }
    Log "$name : hashing"
    if ((Get-FileHash $dest -Algorithm SHA256).Hash.ToLower() -ne $sha) { throw "$name : sha256 mismatch" }
    Log "$name : OK"
    Remove-Item $partDir -Recurse -Force
}
Log 'done: both shards are in place'
Write-Host ''
Write-Host "Next: scripts\02-prepare.ps1 -ModelDir $Dest"
