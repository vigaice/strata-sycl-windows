#Requires -Version 7.0
# ab-qwen4.ps1 —— Qwen4 IQ4_XS 的 A/B 实验台
#
# 一次实验 = 停服务 -> 改配置 -> 起服务 -> 等就绪 -> 跑基准 -> 抓日志 -> 停服务
# 结果追加到 _run/ab-results.jsonl，并打印一行摘要。
#
# 用法：
#   pwsh -NoProfile -File .\ab-qwen4.ps1 -Label baseline
#   pwsh -NoProfile -File .\ab-qwen4.ps1 -Label lookup2 -ExtraArgs '--lookup-chain','2'
#   pwsh -NoProfile -File .\ab-qwen4.ps1 -Label hostcore -ExtraEnv @{ STRATA_HOST_CORE='15' } -RemoveArgs '--mtp'
#   pwsh -NoProfile -File .\ab-qwen4.ps1 -Label quick -Cases medium,short -Port 12346
#
# 说明：
#   -ExtraArgs    追加到引擎参数末尾（同名参数先被移除，避免重复）
#   -RemoveArgs   从继承的配置里删掉的参数（按参数名精确匹配，含其值）
#   -Cases        基准用例，默认 medium,short,gen,mid24k
#   -KeepRunning  实验结束不停止服务（用于人工试聊）

param(
    [Parameter(Mandatory = $true)][string]$Label,
    [string[]]$ExtraArgs = @(),
    [string[]]$RemoveArgs = @(),
    [hashtable]$ExtraEnv = @{},
    [string[]]$Cases = @('medium', 'short', 'gen', 'mid24k'),
    [int]$Port = 12346,
    [switch]$NoVision,
    [switch]$SkipBench,
    [switch]$Chat,
    [switch]$KeepRunning,
    [int]$ReadyTimeoutSec = 420,
    [string]$BaseConfig = 'E:\AI\strata-qwen4-iq4_xs.json',
    [string]$BenchScript = '',
    [string[]]$BenchExtra = @()
)

$ErrorActionPreference = 'Stop'
# 中文输出不乱码：控制台与 python 子进程都走 UTF-8
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
$OutputEncoding = [System.Text.Encoding]::UTF8
$env:PYTHONIOENCODING = 'utf-8'
$env:PYTHONUTF8 = '1'
$ProgressPreference = 'SilentlyContinue'
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$projectDir = Split-Path -Parent $scriptDir
$baseCfgPath = $BaseConfig
$python = 'C:\Users\vigaice\AppData\Local\Programs\Strata\control\python\python.exe'
$server = 'C:\Users\vigaice\AppData\Local\Programs\Strata\control\serve\server.py'
$bench = Join-Path $scriptDir 'bench-qwen4.py'
$resultLog = Join-Path $scriptDir 'ab-results.jsonl'
$host_ = '100.74.0.79'

function Stop-StrataService {
    # 先停 python 前端，再停引擎本体；顺序反了前端会自动重启引擎
    Get-CimInstance Win32_Process -Filter "Name='python.exe'" |
        Where-Object { $_.CommandLine -like '*serve\server.py*' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 400
    Get-Process strata, strata-vision -ErrorAction SilentlyContinue |
        ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
    # 等端口真正释放
    for ($i = 0; $i -lt 40; $i++) {
        $busy = Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue
        if (-not $busy) { break }
        Start-Sleep -Milliseconds 250
    }
}

function Build-Config {
    $cfg = Get-Content -LiteralPath $baseCfgPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $args_ = [System.Collections.Generic.List[string]]::new()
    foreach ($a in $cfg.args) { $args_.Add([string]$a) }

    # 删掉指定参数（连同它的值：下一个不以 -- 开头的项）
    foreach ($name in $RemoveArgs) {
        while ($true) {
            $idx = $args_.IndexOf($name)
            if ($idx -lt 0) { break }
            $args_.RemoveAt($idx)
            if ($idx -lt $args_.Count -and -not $args_[$idx].StartsWith('--')) { $args_.RemoveAt($idx) }
        }
    }

    # 追加新参数：先把同名参数整体移除，再追加
    for ($i = 0; $i -lt $ExtraArgs.Count; $i++) {
        $a = $ExtraArgs[$i]
        if ($a.StartsWith('--')) {
            $idx = $args_.IndexOf($a)
            if ($idx -ge 0) {
                $args_.RemoveAt($idx)
                if ($idx -lt $args_.Count -and -not $args_[$idx].StartsWith('--')) { $args_.RemoveAt($idx) }
            }
        }
        $args_.Add($a)
    }

    $cfg | Add-Member -NotePropertyName args -NotePropertyValue @($args_) -Force
    $cfg | Add-Member -NotePropertyName port -NotePropertyValue $Port -Force

    # 环境变量覆盖
    $envObj = [ordered]@{}
    if ($cfg.env) { foreach ($p in $cfg.env.PSObject.Properties) { $envObj[$p.Name] = [string]$p.Value } }
    foreach ($k in $ExtraEnv.Keys) {
        if ([string]::IsNullOrWhiteSpace([string]$ExtraEnv[$k])) { $envObj.Remove($k) }
        else { $envObj[$k] = [string]$ExtraEnv[$k] }
    }
    $cfg | Add-Member -NotePropertyName env -NotePropertyValue ([pscustomobject]$envObj) -Force

    # 每个实验用独立日志，便于事后查证
    $safe = ($Label -replace '[^\w\-]', '_')
    $cfg.log = "C:\Users\vigaice\AppData\Local\Strata\install\ab-$safe.log"

    if ($NoVision) {
        $cfg.PSObject.Properties.Remove('vision')
    }
    return $cfg
}

function Wait-Ready {
    $url = "http://${host_}:${Port}/v1/models"
    $key = (Get-Content -LiteralPath 'E:\AI\vg-api-key.txt' -Raw -Encoding UTF8).Trim()
    $deadline = (Get-Date).AddSeconds($ReadyTimeoutSec)
    while ((Get-Date) -lt $deadline) {
        try {
            $r = Invoke-RestMethod -Uri $url -Headers @{ Authorization = "Bearer $key" } -TimeoutSec 5
            if ($r.data[0].status.value -eq 'loaded') { return $true }
        } catch { }
        Start-Sleep -Seconds 2
    }
    return $false
}

# ---------------- 主流程 ----------------

$cfg = Build-Config
$tmpCfg = Join-Path $scriptDir "cfg-$($Label -replace '[^\w\-]','_').json"
$cfg | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $tmpCfg -Encoding UTF8

$logPath = $cfg.log
if (Test-Path -LiteralPath $logPath) { Remove-Item -LiteralPath $logPath -Force }

Write-Host "[$Label] 停止现有服务..." -ForegroundColor DarkGray
Stop-StrataService

# 环境变量：设到当前进程，server.py 会继承并传给引擎
foreach ($p in $cfg.env.PSObject.Properties) {
    if ([string]::IsNullOrWhiteSpace([string]$p.Value)) { Remove-Item "env:$($p.Name)" -ErrorAction SilentlyContinue }
    else { Set-Item "env:$($p.Name)" -Value ([string]$p.Value) }
}

$key = (Get-Content -LiteralPath 'E:\AI\vg-api-key.txt' -Raw -Encoding UTF8).Trim()
Write-Host "[$Label] 启动引擎（端口 $Port）..." -ForegroundColor DarkGray
$proc = Start-Process -FilePath $python -PassThru -WindowStyle Hidden -WorkingDirectory 'C:\Users\vigaice\AppData\Local\Programs\Strata\control' `
    -ArgumentList @($server, '--engine', 'strata', '--config', $tmpCfg, '--host', $host_, '--port', "$Port", '--api-key', $key)

$sw = [Diagnostics.Stopwatch]::StartNew()
if (-not (Wait-Ready)) {
    Write-Host "[$Label] 启动超时，最后 30 行日志：" -ForegroundColor Red
    if (Test-Path -LiteralPath $logPath) { Get-Content -LiteralPath $logPath -Tail 30 }
    throw "engine did not become ready"
}
$loadSec = $sw.Elapsed.TotalSeconds
Write-Host ("[$Label] 就绪，加载耗时 {0:N0} s" -f $loadSec) -ForegroundColor Green

$benchJson = Join-Path $scriptDir "bench-$($Label -replace '[^\w\-]','_').json"
if (-not $SkipBench) {
    if ($BenchScript) {
        # 并发压测：自定义脚本自己解析参数，Cases 首项作主任务、其余作从任务
        $extra = @($BenchExtra)
        $mainCase = if ($Cases.Count -gt 0) { $Cases[0] } else { 'ctx256k' }
        $subCases = if ($Cases.Count -gt 1) { ($Cases[1..($Cases.Count - 1)] -join ',') } else { 'short,medium' }
        & $python $BenchScript --host "http://${host_}:${Port}" --json $benchJson --main $mainCase --subs $subCases @extra 2>&1 | Out-Host
    } else {
        $casesArg = ($Cases -join ',')
        & $python $bench suite --host "http://${host_}:${Port}" --json $benchJson --cases $casesArg 2>&1 | Out-Host
    }
    if ($LASTEXITCODE -ne 0) { Write-Host "[$Label] 基准失败" -ForegroundColor Red }
}

if ($Chat) {
    $chatScript = Join-Path $scriptDir 'bench-chat.py'
    $env:STRATA_BENCH_HOST = "http://${host_}:${Port}"
    & $python $chatScript (Join-Path $scriptDir "chat-$($Label -replace '[^\w\-]','_').json") 2>&1 | Out-Host
}

# ---------------- 抓日志关键行 ----------------

$logLines = if (Test-Path -LiteralPath $logPath) { Get-Content -LiteralPath $logPath } else { @() }
function Get-LogLine {
    param([string]$pattern)
    $m = $logLines | Select-String -Pattern $pattern
    if ($m) { return $m[-1].Line } else { return $null }
}
$facts = [ordered]@{}
$facts.cache_slots = Get-LogLine 'expert cache auto:.*slots'
$facts.vram_free = Get-LogLine '\d+ MiB of VRAM free with everything loaded'
$facts.kv_layout = Get-LogLine 'KV streaming: \d+ of \d+ cells'
$facts.hit_rate = (Get-LogLine 'decode expert cache hit rate:.*') -replace '.*rate: ', ''
$facts.last_prompt = Get-LogLine 'strata serve: prompt \d+ tokens'
$facts.suffix = Get-LogLine 'suffix drafts:.*'
$facts.workers = Get-LogLine 'pool workers on logical processors'
$facts.batch = Get-LogLine 'parallel requests:.*(batch slots|one at a time)|INFO batch_slots|batch_slots'
$facts.prefill_timing = ($logLines | Select-String -Pattern 'strata prefill timing: \d+ tokens') | Select-Object -Last 1 | ForEach-Object { $_.Line }

# 基准结果
$benchRes = @()
if (Test-Path -LiteralPath $benchJson) { $benchRes = Get-Content -LiteralPath $benchJson -Raw -Encoding UTF8 | ConvertFrom-Json }

# -KeepRunning  truly keeps the service up for a following script; the default still stops it.
if (-not $KeepRunning) {
    Stop-StrataService
} else {
    Write-Host "[$Label] KeepRunning 已生效：服务保持运行，供后续脚本连接。" -ForegroundColor DarkGray
}

# ---------------- 记录 ----------------

$record = [ordered]@{
    label = $Label
    time = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    load_sec = [math]::Round($loadSec, 1)
    extra_args = $ExtraArgs
    removed_args = $RemoveArgs
    extra_env = $ExtraEnv
    cases = $benchRes
    facts = $facts
}
($record | ConvertTo-Json -Depth 8 -Compress) | Add-Content -LiteralPath $resultLog -Encoding UTF8

Write-Host ""
Write-Host "=== $Label ===" -ForegroundColor Cyan
foreach ($b in $benchRes) {
    $pf = if ($b.prefill_tps) { "{0,6:N0}" -f $b.prefill_tps } else { '     -' }
    $dc = if ($b.decode_tps) { "{0,6:N1}" -f $b.decode_tps } else { '     -' }
    Write-Host ("  {0,-8} prompt={1,7}  prefill={2} tok/s  decode={3} tok/s" -f $b.case, $b.prompt_n, $pf, $dc)
}
Write-Host "  命中率: $($facts.hit_rate)"
Write-Host "  槽位  : $($facts.cache_slots)"
Write-Host "  VRAM  : $($facts.vram_free)"
if ($KeepRunning) {
    Write-Host "[$Label] 服务保持运行（$Port）。" -ForegroundColor Yellow
} else {
    Write-Host "[$Label] 服务已停止。" -ForegroundColor DarkGray
}
