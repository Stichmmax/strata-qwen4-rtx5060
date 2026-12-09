# Builds everything the qwen4exp engine needs from the downloaded AtomicChat GGUF:
#   1. trunk view GGUF  (40 layers, merged tensors split, MTP block and n-gram table left out)
#   2. pack             (iq_pack.py --compat-bf16, from Control 0.1.78+)
#   3. tokenizer        (inside the pack)
#   4. MTP drafter      (mtp-rt-atomic, from the in-file blk.40)
#   5. draft vocabulary (OFF by default: -DraftVocab turns it on. Measured: +8% decode, but it costs ~130 MiB of
#      VRAM, the expert cache drops 550 -> 420 slots and the engine cuts the prompt chunk 1024 -> 256 tokens,
#      so prefill falls 703 -> 176 tok/s. See docs/BENCHMARK.md.)
#
#   powershell -ExecutionPolicy Bypass -File scripts\02-prepare.ps1 -ModelDir C:\Strata-data\models\atomic-qwen4
param(
    [string]$ModelDir = 'C:\Strata-data\models\atomic-qwen4',
    [string]$DataDir = 'C:\Strata-data',
    [string]$DraftAdd = 'cyrillic',
    [switch]$DraftVocab,
    [switch]$AddCjk,
    [switch]$RemoveSourceShard
)
$ErrorActionPreference = 'Stop'

if ($AddCjk) { $DraftAdd = ($DraftAdd.Trim(','), 'cjk' | Where-Object { $_ }) -join ',' }

# ---- locate the installed Strata pieces
$controlRoot = Join-Path $env:LOCALAPPDATA 'Strata\components\control'
if (-not (Test-Path $controlRoot)) { throw 'Strata Control is not installed. Install the Strata Terminal first.' }
$control = Get-ChildItem $controlRoot -Directory |
    Sort-Object { try { [version]$_.Name } catch { [version]'0.0.0' } } |
    Select-Object -Last 1
$controlTools = Join-Path $control.FullName 'tools'
$terminal = Join-Path $env:LOCALAPPDATA 'Strata\terminal\current'
$py = Join-Path $terminal 'python\python.exe'
if (-not (Test-Path $py)) { $py = 'python' }
Write-Host "control: $($control.Name)"
Write-Host "tools  : $controlTools"

foreach ($tool in 'qwen4_split_gguf.py', 'iq_pack.py', 'strata_tokenizer.py', 'qwen4_mtp_rt.py', 'draft_vocab.py') {
    if (-not (Test-Path (Join-Path $controlTools $tool))) { throw "$tool is missing: update Strata (strata update). Control 0.1.78 or newer is needed." }
}

function Run([string]$what, [string[]]$argv) {
    Write-Host ''
    Write-Host "== $what"
    & $py @argv
    if ($LASTEXITCODE -ne 0) { throw "$what failed (exit $LASTEXITCODE)" }
}

# ---- files
$shard1 = Get-ChildItem $ModelDir -Filter '*-00001-of-*02.gguf' -File -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notlike '*trunk*' } | Select-Object -First 1
if (-not $shard1) { throw "no *-00001-of-00002.gguf in ${ModelDir}: run scripts\01-download.ps1 first" }
$ple = Get-ChildItem $ModelDir -Filter '*-00002-of-*02.gguf' -File -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $ple) { throw "no *-00002-of-00002.gguf (the n-gram table) in $ModelDir" }
$quant = ($shard1.Name -replace '^.*-AD-', '' -replace '-00001-of-.*$', '')
$trunk = Join-Path $ModelDir "trunk40-$quant.gguf"
$pack = Join-Path $DataDir "packs\atomic-qwen4-$($quant.ToLower())"
$mtp = Join-Path $ModelDir 'mtp-rt-atomic'
Write-Host "quant  : $quant"
Write-Host "shard1 : $($shard1.FullName)"
Write-Host "trunk  : $trunk"
Write-Host "pack   : $pack"

# ---- 1. trunk view
if ((Test-Path $trunk) -and ((Get-Item $trunk).Length -gt 20GB)) {
    Write-Host 'trunk exists, skipping the split'
} else {
    Run 'split the trunk view (40 layers, merged tensors apart)' @(
        (Join-Path $controlTools 'qwen4_split_gguf.py'), '--gguf', $shard1.FullName, '--out', $trunk)
}

# ---- 2. pack
New-Item -ItemType Directory -Force -Path $pack | Out-Null
Get-ChildItem $pack -File -ErrorAction SilentlyContinue | Remove-Item -Force
Run 'build the engine pack' @(
    (Join-Path $controlTools 'iq_pack.py'), '--gguf', $trunk, '--out', $pack, '--compat-bf16')

# ---- 3. tokenizer
Run 'write the tokenizer' @(
    (Join-Path $controlTools 'strata_tokenizer.py'), '--gguf', $trunk, '--out', $pack)

# ---- 4. MTP drafter
if ((Test-Path (Join-Path $mtp 'experts.bin')) -and (Test-Path (Join-Path $mtp 'dense.bin'))) {
    Write-Host 'MTP drafter exists, skipping'
} else {
    Remove-Item $mtp -Recurse -Force -ErrorAction SilentlyContinue
    Run 'build the MTP drafter from blk.40' @(
        (Join-Path $controlTools 'qwen4_mtp_rt.py'), '--gguf', $shard1.FullName, '--out', $mtp)
}

# ---- 5. draft vocabulary (opt-in)
if ($DraftVocab) {
    $baseSubset = Join-Path $terminal 'data\draft_vocab_en.bin'
    if (-not (Test-Path $baseSubset)) { $baseSubset = Join-Path $terminal 'data\draft_vocab.bin' }
    if (Test-Path $baseSubset) {
        Run "build the draft vocabulary (base + $DraftAdd)" @(
            (Join-Path $controlTools 'draft_vocab.py'), '--gguf', $trunk, '--base', $baseSubset,
            '--add', $DraftAdd, '--out', (Join-Path $mtp 'draft_vocab.bin'))
        Write-Host 'WARN: the subset costs VRAM and cuts the prompt chunk (prefill 703 -> 176 tok/s). docs\BENCHMARK.md'
    } else {
        Write-Host 'WARN: no shipped draft subset found; skipping'
    }
} else {
    Write-Host 'draft vocabulary: off (recommended). Use -DraftVocab for +8% decode at a large prefill cost.'
}

# ---- optional cleanup
Write-Host ''
Write-Host "pack files:"
Get-ChildItem $pack -File | Select-Object Name, @{ n = 'MB'; e = { [math]::Round($_.Length / 1MB, 1) } } | Format-Table -AutoSize
if ($RemoveSourceShard) {
    Write-Host "deleting the source shard $($shard1.Name) (the trunk and the n-gram table are enough at runtime)"
    Remove-Item $shard1.FullName -Force
}
Write-Host ''
Write-Host "Next: scripts\03-install-config.ps1 -ModelDir $ModelDir"
