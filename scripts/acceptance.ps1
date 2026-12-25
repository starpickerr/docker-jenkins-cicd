# Check a running local Compose stack. Two homepage requests add two visits.
[CmdletBinding()]
param(
    [ValidatePattern('^[a-z0-9][a-z0-9_-]*$')]
    [string]$Project
)

$ErrorActionPreference = 'Stop'
$composeArgs = @('compose', '-f', (Join-Path $PSScriptRoot '../compose.yaml'))
if ($Project) {
    $composeArgs += @('-p', $Project)
}

function Invoke-DockerCheck {
    param([string[]]$Arguments)

    $output = & docker @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "docker $($Arguments -join ' ') failed (exit $LASTEXITCODE)."
    }
    return $output
}

function Get-HealthyContainer {
    param([string]$Service)

    $ids = @(Invoke-DockerCheck ($composeArgs + @('ps', '-q', $Service)))
    if ($ids.Count -ne 1) {
        throw "Expected one running $Service container, found $($ids.Count). Check the Compose project name."
    }
    $info = Invoke-DockerCheck @('inspect', '--type', 'container', $ids[0]) |
        Out-String | ConvertFrom-Json
    $container = $info[0]
    if (!$container.State.Running -or $container.State.Health.Status -ne 'healthy') {
        throw "$Service is not healthy. Check docker compose ps and the service logs."
    }
    Write-Host "[PASS] $Service healthy ($($container.Id.Substring(0, 12)))"
    return $container
}

function Read-HomepageCount {
    $page = Invoke-WebRequest -Uri "$baseUrl/" -UseBasicParsing -TimeoutSec 10 -MaximumRedirection 0
    # Match the counter element only. Other HTML may contain the same digits.
    if ($page.StatusCode -ne 200 -or $page.Content -cnotmatch 'data-testid="visit-count"[^>]*>\s*([0-9]+)\s*</') {
        throw 'Expected HTTP 200 and a numeric visit-count element on the homepage.'
    }
    return [long]$Matches[1]
}

function Confirm-RedisCount {
    param([long]$Expected)

    $stored = Invoke-DockerCheck ($redisCli + @('GET', 'visits'))
    if ($stored -cne [string]$Expected) {
        throw "Expected Redis visits=$Expected, found '$stored'. Check for concurrent homepage requests."
    }
}

try {
    $version = Invoke-DockerCheck @('version', '--format', '{{.Server.Version}}')
    Write-Host "[PASS] Docker Engine $version"
    $app = Get-HealthyContainer 'app'
    $redis = Get-HealthyContainer 'redis'
    $redisCli = @('exec', $redis.Id, 'redis-cli', '--raw')

    # Confirm that Redis writes to this project's named volume.
    $aof = Invoke-DockerCheck ($redisCli + @('CONFIG', 'GET', 'appendonly'))
    if ($aof.Count -ne 2 -or $aof[0] -ne 'appendonly' -or $aof[1] -ne 'yes') {
        throw 'Expected Redis appendonly=yes.'
    }
    Write-Host '[PASS] Redis AOF enabled'
    $projectName = $redis.Config.Labels.'com.docker.compose.project'
    $expectedVolume = $projectName + '_redis-data'
    $volume = $redis.Mounts | Where-Object { $_.Destination -eq '/data' }
    $dir = Invoke-DockerCheck ($redisCli + @('CONFIG', 'GET', 'dir'))
    if ($volume.Type -ne 'volume' -or !$volume.RW -or $volume.Name -ne $expectedVolume -or
        $dir.Count -ne 2 -or $dir[1] -ne '/data') {
        throw "Expected Redis to write to /data on the $expectedVolume volume."
    }
    Write-Host "[PASS] Redis volume $($volume.Name) mounted at /data"

    # Read the actual host port, even if APP_PORT changed after startup.
    $binding = $app.NetworkSettings.Ports.'5000/tcp' | Where-Object { $_.HostIp -eq '127.0.0.1' }
    if (!$binding.HostPort) {
        throw 'Expected app port 5000 to be published on 127.0.0.1.'
    }
    $baseUrl = "http://127.0.0.1:$($binding.HostPort)"
    $first = Read-HomepageCount
    Confirm-RedisCount $first
    Write-Host "[PASS] GET $baseUrl/ returned 200, page and Redis agree ($first)"

    $health = Invoke-WebRequest -Uri "$baseUrl/healthz" -UseBasicParsing -TimeoutSec 10 -MaximumRedirection 0
    if ($health.StatusCode -ne 200 -or $health.Content -cne 'ok') {
        throw 'Expected /healthz to return 200 ok.'
    }
    Confirm-RedisCount $first
    Write-Host "[PASS] GET /healthz returned 200 ok, visits stayed at $first"

    $second = Read-HomepageCount
    if ($second -ne $first + 1) {
        throw "Unexpected homepage counts: $first -> $second. Check for concurrent visits."
    }
    Confirm-RedisCount $second
    Write-Host "[PASS] Homepage increment and Redis value: $first -> $second"
    Write-Host "All 8 checks passed for $projectName."
    exit 0
}
catch {
    [Console]::Error.WriteLine("[FAIL] $($_.Exception.Message)")
    exit 1
}
