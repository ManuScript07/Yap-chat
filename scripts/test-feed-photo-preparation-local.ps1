#requires -Version 7.4
[CmdletBinding()]
param(
    [string]$ServiceRoot = 'D:/yap-algorithm',
    [string]$DispatcherFixtureRoot,
    [switch]$DispatcherControlOnly,
    [switch]$CompareGo,
    [string]$DenoPath
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if ($DispatcherControlOnly -and $DispatcherFixtureRoot) {
    throw 'Select either the dispatcher control test or the full codec workload'
}
if ($CompareGo -and !$DispatcherFixtureRoot) { throw 'The Go comparison requires photo fixtures' }
$runDispatcher = $DispatcherControlOnly -or $DispatcherFixtureRoot
$root = Split-Path -Parent $PSScriptRoot
$service = (Resolve-Path -LiteralPath $ServiceRoot).Path
$lab = Join-Path $service '.local/stage7-supabase'
$cli = Join-Path $root 'node_modules/.bin/supabase.cmd'
$settings = & $cli --workdir $lab status -o json 2>$null | ConvertFrom-Json
if ($settings.API_URL -ne 'http://127.0.0.1:55321' -or
    !$settings.SERVICE_ROLE_KEY -or !$settings.ANON_KEY -or !$settings.JWT_SECRET) {
    throw 'Isolated stage7 Supabase required'
}

function New-TestKey {
    [Convert]::ToHexString([Security.Cryptography.RandomNumberGenerator]::GetBytes(32)).ToLowerInvariant()
}

$tmp = (Resolve-Path -LiteralPath (Join-Path $root 'tmp')).Path
$name = 'yap-photo-recovery-' + [Guid]::NewGuid().ToString('N')
$workspace = Join-Path $tmp $name
$runtime = Join-Path $workspace 'runtime'
$cache = Join-Path $workspace 'cache'
$testDir = 'supabase/tests/feed_photo_preparation_runtime'
$driver = 'supabase/tests/feed_photo_preparation_recovery_local.ts'
$dispatcherDriver = 'supabase/tests/feed_photo_dispatch_local.ts'
$environment = @{
    DENO_DIR = $cache
    YAP_SUPABASE_LOCAL_URL = $settings.API_URL
    YAP_SUPABASE_LOCAL_SERVICE_KEY = $settings.SERVICE_ROLE_KEY
    YAP_SUPABASE_LOCAL_ANON_KEY = $settings.ANON_KEY
    YAP_SUPABASE_LOCAL_JWT_SECRET = $settings.JWT_SECRET
    YAP_TEST_MEDIA_GATEWAY_KEY = New-TestKey
    YAP_TEST_VISION_GATEWAY_KEY = New-TestKey
    YAP_TEST_RECOVERY_KEY = New-TestKey
    YAP_TEST_PHOTO_EDGE_PORT = ''
    YAP_TEST_PHOTO_GO_WORKER = ''
}
if ($runDispatcher) {
    $environment.YAP_TEST_DISPATCH_SIGNING_KEY = New-TestKey
    $environment.YAP_TEST_DISPATCH_CONTROL_ONLY = if ($DispatcherControlOnly) { '1' } else { '0' }
}
if ($DispatcherFixtureRoot) {
    $environment.YAP_TEST_DISPATCH_FIXTURES = (Resolve-Path -LiteralPath $DispatcherFixtureRoot).Path
}
if ($CompareGo) {
    $environment.YAP_TEST_PHOTO_GO_WORKER = Join-Path $workspace 'media-worker.exe'
    $environment.GOMODCACHE = Join-Path $service '.cache/gomod'
    $environment.GOCACHE = Join-Path $service '.cache/go-build'
}
$previous = @{}
$container = $null
Push-Location -LiteralPath $root
try {
    $deno = if ($DenoPath) {
        (Resolve-Path -LiteralPath $DenoPath).Path
    } else {
        $installedDeno = Get-Command deno -CommandType Application -ErrorAction SilentlyContinue
        if ($installedDeno) { $installedDeno.Source }
        else { & npx --no-install --offline deno eval 'console.log(Deno.execPath())' }
    }
    if (!(Test-Path -LiteralPath $deno -PathType Leaf)) { throw 'Deno is required' }
    New-Item -ItemType Directory -Path $cache, "$runtime/functions/feed-worker-storage", "$runtime/tests" |
        Out-Null
    foreach ($variableName in $environment.Keys) {
        $previous[$variableName] = [Environment]::GetEnvironmentVariable($variableName, 'Process')
        [Environment]::SetEnvironmentVariable($variableName, $environment[$variableName], 'Process')
    }
    if ($CompareGo) {
        go -C $service build -o $environment.YAP_TEST_PHOTO_GO_WORKER ./cmd/media-worker
    }
    Copy-Item -LiteralPath $testDir -Destination "$runtime/tests" -Recurse
    Copy-Item -LiteralPath 'supabase/functions/_shared' -Destination "$runtime/functions" -Recurse
    Copy-Item -LiteralPath 'supabase/functions/feed-worker-storage/handler.ts' -Destination "$runtime/functions/feed-worker-storage/handler.ts"
    Copy-Item -LiteralPath 'supabase/functions/feed-photo-preparer' -Destination "$runtime/functions" -Recurse
    $dependencies = @('--lock=supabase/tests/feed_photo_codec.deno.lock', '--frozen', '--node-modules-dir=none')
    if (!$DispatcherControlOnly) {
        & $deno check @dependencies "$testDir/main/index.ts" "$testDir/worker/index.ts" $driver
        & $deno test @dependencies "--allow-read=$cache" supabase/tests/feed_photo_codec_test.ts
    }
    if ($runDispatcher) {
        $migration = 'supabase/migrations/20261126134507_feed_photo_dispatcher.sql'
        $db = @('exec', '-i', 'supabase_db_yap_stage7', 'psql', '-XqAt', '-v', 'ON_ERROR_STOP=1', '-U', 'postgres', '-d', 'postgres')
        docker @db -c 'create extension if not exists pg_net with schema extensions'
        $installed = docker @db -c "select to_regclass('media.photo_dispatch') is not null"
        if ($installed -ne 't') {
            Get-Content -Raw $migration | docker @db -1
        }
        if ($DispatcherControlOnly) {
            & $deno check @dependencies "$testDir/main/index.ts" $dispatcherDriver
        } else {
            & $deno check @dependencies 'supabase/functions/feed-photo-preparer/index.ts' $dispatcherDriver
        }
    }

    $dockerArgs = @(
        'run', '--rm', '-d', '--pull', 'never', '--name', $name, '--network', 'supabase_network_yap_stage7',
        '--network-alias', 'yap-feed-photo-edge',
        '--publish', '127.0.0.1::9000',
        '--mount', "type=bind,source=$runtime,target=/probe,readonly",
        '--mount', "type=bind,source=$cache,target=/cache",
        '--env', 'DENO_DIR=/cache', '--env', 'EDGE_RUNTIME_INCLUDE_MALLOCED_MEMORY_ON_MEMCHECK=true',
        '--env', 'YAP_SUPABASE_LOCAL_SERVICE_KEY', '--env', 'YAP_TEST_MEDIA_GATEWAY_KEY',
        '--env', 'YAP_TEST_VISION_GATEWAY_KEY', '--env', 'YAP_TEST_RECOVERY_KEY',
        '--env', 'YAP_TEST_DISPATCH_SIGNING_KEY',
        '--env', 'YAP_TEST_DISPATCH_CONTROL_ONLY',
        'public.ecr.aws/supabase/edge-runtime:v1.77.8', 'start',
        '--main-service', '/probe/tests/feed_photo_preparation_runtime/main',
        '--event-worker', '/probe/tests/feed_photo_preparation_runtime/events'
    )
    $container = docker @dockerArgs
    $binding = docker port $container '9000/tcp'
    if ($binding -notmatch '^127\.0\.0\.1:(\d{1,5})$') { throw 'Expected one loopback port for Edge Runtime' }
    $edgePort = $Matches[1]
    $env:YAP_TEST_PHOTO_EDGE_PORT = $edgePort
    $deadline = [DateTime]::UtcNow.AddSeconds(15)
    do {
        try {
            $health = Invoke-WebRequest "http://127.0.0.1:${edgePort}/health" -TimeoutSec 1 -SkipHttpErrorCheck
        } catch { $health = $null }
        if ($health.StatusCode -eq 204) { break }
        Start-Sleep -Milliseconds 150
    } while ([DateTime]::UtcNow -lt $deadline)
    if ($health.StatusCode -ne 204) { throw 'Edge Runtime did not start' }

    $readSettings = '--allow-env=' + (($environment.Keys | Where-Object { $_ -ne 'DENO_DIR' }) -join ',')
    if ($CompareGo -and $IsWindows) { $readSettings += ',SystemRoot' }
    $allowedProcesses = if ($CompareGo) { "docker,$($environment.YAP_TEST_PHOTO_GO_WORKER)" } else { 'docker' }
    $runArgs = @("--allow-net=127.0.0.1:55321,127.0.0.1:$edgePort", "--allow-run=$allowedProcesses", $readSettings)
    if (!$DispatcherControlOnly) {
        & $deno run @dependencies @runArgs $driver
        $logs = docker logs $container 2>&1 | Out-String
        if ($logs -notmatch 'CPU time hard limit reached') {
            throw 'Did not observe the expected CPU termination in Edge Runtime'
        }
        Write-Host 'Edge Runtime confirmed hard CPU termination'
    }
    if ($DispatcherFixtureRoot) {
        & $deno run @dependencies @runArgs "--allow-read=$($environment.YAP_TEST_DISPATCH_FIXTURES)" $dispatcherDriver
        docker logs $container 2>&1 | Select-String -SimpleMatch '"feed_photo_edge_usage":true'
    } elseif ($DispatcherControlOnly) {
        & $deno run @dependencies @runArgs $dispatcherDriver
    }
} catch {
    if ($container) { docker logs --tail 30 $container }
    throw
} finally {
    try {
        if ($container) { docker stop --time 1 $container | Out-Null }
    } finally {
        foreach ($variableName in $previous.Keys) {
            [Environment]::SetEnvironmentVariable($variableName, $previous[$variableName], 'Process')
        }
        Pop-Location
        if (Test-Path -LiteralPath $workspace) {
            $resolved = (Resolve-Path -LiteralPath $workspace).Path
            if ((Split-Path -Parent $resolved) -eq $tmp -and (Split-Path -Leaf $resolved) -eq $name) {
                Remove-Item -LiteralPath $resolved -Recurse -Force
            }
        }
    }
}
