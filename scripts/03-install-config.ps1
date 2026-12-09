# Writes the run config Strata reads and registers it as a profile, so the start is one command:
#   strata serve --profile atomic-q5km
#
#   powershell -ExecutionPolicy Bypass -File scripts\03-install-config.ps1 `
#       -ModelDir C:\Strata-data\models\atomic-qwen4 -ApiKey "sk-strata-your-key"
param(
    [string]$ModelDir = 'C:\Strata-data\models\atomic-qwen4',
    [string]$DataDir = 'C:\Strata-data',
    [string]$ApiKey = 'sk-strata-change-me',
    [string]$ProfileName = 'atomic-q5km',
    [int]$Port = 8080,
    [string]$HostBind = '0.0.0.0',
    [int]$Context = 262144
)
$ErrorActionPreference = 'Stop'

$controlRoot = Join-Path $env:LOCALAPPDATA 'Strata\components\control'
$control = Get-ChildItem $controlRoot -Directory |
    Sort-Object { try { [version]$_.Name } catch { [version]'0.0.0' } } | Select-Object -Last 1

$shard1 = Get-ChildItem $ModelDir -Filter '*-00001-of-*02.gguf' -File -ErrorAction SilentlyContinue | Select-Object -First 1
$trunk = Get-ChildItem $ModelDir -Filter 'trunk40-*.gguf' -File -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $trunk) { throw "no trunk40-*.gguf in ${ModelDir}: run scripts\02-prepare.ps1 first" }
$quant = ($trunk.Name -replace '^trunk40-', '' -replace '\.gguf$', '')
$ple = Get-ChildItem $ModelDir -Filter '*-00002-of-*02.gguf' -File -ErrorAction SilentlyContinue | Select-Object -First 1
if (-not $ple) { throw "no n-gram shard (*-00002-of-00002.gguf) in $ModelDir" }
$pack = Join-Path $DataDir "packs\atomic-qwen4-$($quant.ToLower())"
$mtp = Join-Path $ModelDir 'mtp-rt-atomic'
$profileFile = Join-Path $ModelDir 'expert-profile-40x256.bin'
foreach ($p in @($pack, $mtp, $profileFile)) {
    if (-not (Test-Path $p)) { throw "missing $p : run scripts\02-prepare.ps1 first" }
}

$logs = Join-Path $DataDir 'logs'
$configs = Join-Path $DataDir 'configs'
New-Item -ItemType Directory -Force -Path $logs, $configs | Out-Null
$configPath = Join-Path $configs "strata-atomic-qwen4-$($quant.ToLower()).json"

$args = @(
    '--pack', $pack,
    '--native', $trunk.FullName,
    '--native-dense-gguf', $trunk.FullName,
    '--ple-gguf', $ple.FullName,
    '--expert-profile', $profileFile,
    '--expert-cache', 'auto',
    '--prefill', '4096',
    '--vram-reserve-mib', '640',
    '--kv', 'int8',
    '--max-context', "$Context",
    '--kv-resident', '16384',
    '--conversation-cache-mib', '6144',
    '--conversation-cache-slots', '6',
    '--conversation-cache-min-free-mib', '2048',
    '--prompt-cache-spread',
    '--mtp', $mtp,
    '--spec', '4',
    '--spec-min-p', '0.5'
)
$envs = @{
    STRATA_PREFILL_CPU_SHARE  = '1'
    STRATA_QSA_SPLIT_ATTN     = '1'
    STRATA_EXPDEC             = '1'
    STRATA_HC_REQ8            = '1'
    STRATA_SCORES_THREAD      = '1'
    STRATA_PROMPT_ATTN_IMMA   = '1'
    STRATA_EMB_REUSE_ACCOUNT  = '1'
}
$cfg = [ordered]@{
    exe                 = 'component:strata-q4-lite'
    args                = $args
    env                 = $envs
    cwd                 = $control.FullName
    tokenizer           = (Join-Path $pack 'tokenizer')
    model_name          = "qwen4-35b-a3b-uncensored-$($quant.ToLower())"
    arch                = 'qwen4exp_q4_lite'
    log                 = (Join-Path $logs "atomic-qwen4-$($quant.ToLower()).log")
    lib_dirs            = @()
    port                = $Port
    host                = $HostBind
    api_key             = $ApiKey
    drafting            = 'mtp'
    effort              = 'high'
    thinking            = 'on'
    qwen4_mtp           = $mtp
    qwen4_mtp_mode      = 'auto'
    qwen4_mtp_spec      = 4
    shape_title         = 'Qwen Qwen4-35B-A3B Uncensored'
    gpu                 = 0
    gpus_asked          = $true
}
$cfg | ConvertTo-Json -Depth 6 | Set-Content -Path $configPath -Encoding UTF8
Write-Host "config : $configPath"

$exists = $false
try { strata profile show $ProfileName *> $null; $exists = ($LASTEXITCODE -eq 0) } catch { $exists = $false }
if ($exists) {
    strata profile use-config $ProfileName --from-config $configPath
} else {
    strata profile create $ProfileName --from-config $configPath
}
strata serve --profile $ProfileName --config $configPath --plan --json *> $null
Write-Host ''
Write-Host "Profile '$ProfileName' is ready. Start it with:"
Write-Host "    strata serve --profile $ProfileName"
Write-Host ''
Write-Host "LAN access (run once in an admin PowerShell if other devices cannot reach it):"
Write-Host "    New-NetFirewallRule -DisplayName `"Strata $Port`" -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -Profile Private"
