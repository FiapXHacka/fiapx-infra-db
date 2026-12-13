$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Get-Secret {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SecretArn
    )

    $secretString = & aws secretsmanager get-secret-value `
        --secret-id $SecretArn `
        --query SecretString `
        --output text

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to read a Secrets Manager secret."
    }

    if ([string]::IsNullOrWhiteSpace($secretString)) {
        throw "Secrets Manager returned an empty secret."
    }

    return $secretString | ConvertFrom-Json
}

if (-not (Get-Command terraform -ErrorAction SilentlyContinue)) {
    throw "terraform is required."
}
if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    throw "AWS CLI is required."
}
if (-not (Get-Command psql -ErrorAction SilentlyContinue)) {
    throw "psql is required."
}

$outputsJson = & terraform output -json
if ($LASTEXITCODE -ne 0) {
    throw "Failed to read Terraform outputs. Run this script from the initialized database repository after terraform apply."
}
$outputs = $outputsJson | ConvertFrom-Json

$master = Get-Secret -SecretArn $outputs.master_secret_arn.value
$serviceSecrets = $outputs.service_secret_arns.value
$identity = Get-Secret -SecretArn $serviceSecrets.'identity-service'
$video = Get-Secret -SecretArn $serviceSecrets.'video-api'
$notification = Get-Secret -SecretArn $serviceSecrets.'notification-service'

$environmentNames = @(
    'PGHOST',
    'PGPORT',
    'PGUSER',
    'PGDATABASE',
    'PGSSLMODE',
    'PGPASSWORD',
    'IDENTITY_DB_PASSWORD',
    'VIDEO_DB_PASSWORD',
    'NOTIFICATION_DB_PASSWORD'
)
$previousEnvironment = @{}
foreach ($name in $environmentNames) {
    $previousEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

try {
    $env:PGHOST = $master.host
    $env:PGPORT = [string]$master.port
    $env:PGUSER = $master.username
    $env:PGDATABASE = 'postgres'
    $env:PGSSLMODE = 'require'
    $env:PGPASSWORD = $master.password
    $env:IDENTITY_DB_PASSWORD = $identity.password
    $env:VIDEO_DB_PASSWORD = $video.password
    $env:NOTIFICATION_DB_PASSWORD = $notification.password

    & psql -X --no-password --set=ON_ERROR_STOP=1 --file (Join-Path $PSScriptRoot 'create-databases.sql')
    if ($LASTEXITCODE -ne 0) {
        throw "Database initialization failed with psql exit code $LASTEXITCODE."
    }
}
finally {
    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable($name, $previousEnvironment[$name], 'Process')
    }
}
