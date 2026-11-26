#requires -Version 7.4
[CmdletBinding()]
param(
    [string]$ServiceRoot = 'D:/yap-algorithm',
    [switch]$WithModel,
    [ValidateRange(0,30)][int]$VisionSoakMinutes = 0
)

$ErrorActionPreference = 'Stop'
if ($VisionSoakMinutes -and (!$WithModel -or $VisionSoakMinutes -lt 5)) {
    throw 'Vision soak requires -WithModel and a duration of 5 to 30 minutes.'
}
$appRoot = Split-Path -Parent $PSScriptRoot
$service = (Resolve-Path -LiteralPath $ServiceRoot).Path
$lab = Join-Path $service '.local/stage7-supabase'
$cli = Join-Path $appRoot 'node_modules/.bin/supabase.cmd'
$settings = & $cli --workdir $lab status -o json 2>$null | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $settings.API_URL -ne 'http://127.0.0.1:55321') {
    throw 'Isolated stage7 Supabase required'
}

$environment = @{
    YAP_SUPABASE_LOCAL_URL = $settings.API_URL
    YAP_SUPABASE_LOCAL_SERVICE_KEY = $settings.SERVICE_ROLE_KEY
    YAP_SUPABASE_LOCAL_ANON_KEY = $settings.ANON_KEY
    YAP_SUPABASE_LOCAL_JWT_SECRET = $settings.JWT_SECRET
    YAP_TEST_MEDIA_GATEWAY_KEY = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
    YAP_TEST_VISION_GATEWAY_KEY = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
    YAP_TEST_RECOMMENDATION_GATEWAY_KEY = [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
    YAP_VISION_TEST = '1'
    YAP_VISION_SOAK_MINUTES = "$VisionSoakMinutes"
    YAP_VISION_TEST_DEVICE = 'cuda'
    YAP_VISION_PYTHON = Join-Path $service '.local/.venv-vision-cuda/Scripts/python.exe'
    HF_HUB_OFFLINE = '1'
}
$previous = @{}
$process = $null
Push-Location -LiteralPath $appRoot
try {
    foreach ($name in $environment.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $environment[$name], 'Process')
    }

    $deno = & npx --no-install deno eval 'console.log(Deno.execPath())'
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $deno -PathType Leaf)) {
        throw 'Deno is required for the local HTTP test'
    }
    $arguments = @(
        'run', '--node-modules-dir=none',
        '--allow-net=127.0.0.1:55329,127.0.0.1:55321',
        '--allow-env=YAP_SUPABASE_LOCAL_SERVICE_KEY,YAP_TEST_MEDIA_GATEWAY_KEY,YAP_TEST_VISION_GATEWAY_KEY,YAP_TEST_RECOMMENDATION_GATEWAY_KEY',
        'supabase/tests/feed_worker_storage_runtime_local.ts'
    )
    $process = Start-Process -FilePath $deno -ArgumentList $arguments -WindowStyle Hidden -PassThru
    $ready = 'http://127.0.0.1:55329/functions/v1/feed-worker-storage/ready/media'
    $deadline = [DateTime]::UtcNow.AddSeconds(8)
    do {
        if ($process.HasExited) { throw 'Local Storage gateway exited' }
        try {
            $probe = Invoke-WebRequest -Uri $ready -Headers @{'X-Feed-Worker-Key'=$env:YAP_TEST_MEDIA_GATEWAY_KEY} -TimeoutSec 1 -SkipHttpErrorCheck
        } catch { $probe = $null }
        if ($probe.StatusCode -eq 204) { break }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($probe.StatusCode -ne 204) { throw 'Local Storage gateway is not ready' }

    $wrong = Invoke-WebRequest -Uri $ready -Headers @{'X-Feed-Worker-Key'=$env:YAP_TEST_VISION_GATEWAY_KEY} -TimeoutSec 2 -SkipHttpErrorCheck
    if ($wrong.StatusCode -ne 403) { throw 'Gateway accepted another worker key' }

    node --disable-warning=MODULE_TYPELESS_PACKAGE_JSON supabase/tests/feed_worker_storage_local.mjs
    if ($LASTEXITCODE -ne 0) { throw 'Local Storage gateway tests failed' }
    $test = Join-Path $service 'scripts/test-supabase-local.ps1'
    if ($VisionSoakMinutes) {
        & $test -AppRoot $appRoot -Isolated -WithMedia -WithModel -Run '^TestSupabaseLocalVisionSoak$' -TimeoutMinutes ($VisionSoakMinutes + 5)
    } else {
        & $test -AppRoot $appRoot -Isolated -WithMedia -WithModel:$WithModel -Run '^TestSupabaseLocal(Media|Vision)$'
    }
} finally {
    if ($process) {
        if (!$process.HasExited) { Stop-Process -Id $process.Id }
        $process.Dispose()
    }
    foreach ($name in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
    }
    Pop-Location
}
