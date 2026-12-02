# --------------------------------------------------
# Configuration
# --------------------------------------------------

# Script directory
$ScriptDirectory = $PSScriptRoot

# Configuration files (relative to script directory)
$ClientConfigFile = Join-Path $ScriptDirectory "conf\client_credential.json"
$HostnameConfigFile = Join-Path $ScriptDirectory "conf\hostname.json"

# Output CSV
$OutputFile = Join-Path $ScriptDirectory "getDocuments.csv"

# --------------------------------------------------
# Read Configuration
# --------------------------------------------------

try {
    if (!(Test-Path $ClientConfigFile)) {
        throw "Client configuration file not found: $ClientConfigFile"
    }

    if (!(Test-Path $HostnameConfigFile)) {
        throw "Hostname configuration file not found: $HostnameConfigFile"
    }

    $ClientConfiguration = Get-Content -Raw -Path $ClientConfigFile |
        ConvertFrom-Json -ErrorAction Stop

    $HyperviewHost = Get-Content -Raw -Path $HostnameConfigFile |
        ConvertFrom-Json -ErrorAction Stop

    if ([string]::IsNullOrWhiteSpace($ClientConfiguration.ClientId)) {
        throw "ClientId is missing from client_credential.json"
    }

    if ([string]::IsNullOrWhiteSpace($ClientConfiguration.ClientSecret)) {
        throw "ClientSecret is missing from client_credential.json"
    }

    if ([string]::IsNullOrWhiteSpace($HyperviewHost.Hostname)) {
        throw "Hostname is missing from hostname.json"
    }

    Write-Host "Configuration loaded successfully." -ForegroundColor Green
}
catch {
    Write-Host "`nConfiguration error!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}

# --------------------------------------------------
# Hyperview Host
# --------------------------------------------------

$HostName = "https://$($HyperviewHost.Hostname.Trim().TrimEnd('/'))"

# --------------------------------------------------
# Authenticate - OAuth 2.0 Client Credentials
# --------------------------------------------------

Write-Host "`nAuthenticating with Hyperview..." -ForegroundColor Cyan

$TokenUrl = "$HostName/connect/token"

$PayloadBody = @{
    grant_type    = "client_credentials"
    client_id     = $ClientConfiguration.ClientId
    client_secret = $ClientConfiguration.ClientSecret
}

$FetchTokenHeaders = @{
    "Content-Type" = "application/x-www-form-urlencoded"
}

try {
    $TokenResponse = Invoke-RestMethod `
        -Method POST `
        -Uri $TokenUrl `
        -Headers $FetchTokenHeaders `
        -Body $PayloadBody `
        -ErrorAction Stop

    $AccessToken = $TokenResponse.access_token

    if ([string]::IsNullOrWhiteSpace($AccessToken)) {
        throw "Authentication response did not contain an access token."
    }

    Write-Host "Successfully authenticated." -ForegroundColor Green
}
catch {
    Write-Host "`nAuthentication failed!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}


# --------------------------------------------------
# API Headers
# --------------------------------------------------

$Headers = @{
    "Content-Type"  = "application/json"
    "Authorization" = "Bearer $AccessToken"
    "Accept"        = "application/json"
}

# --------------------------------------------------
# Retrieve Document Details
# --------------------------------------------------

$Uri = "$HostName/api/setting/documentDetails"

Write-Host "`nCalling Endpoint: $Uri" -ForegroundColor Cyan

try {
    $Response = Invoke-RestMethod `
        -Uri $Uri `
        -Method GET `
        -Headers $Headers `
        -ErrorAction Stop

    Write-Host "Successfully retrieved document information." -ForegroundColor Green
}
catch {
    Write-Host "API request failed!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}

# --------------------------------------------------
# Process Results
# --------------------------------------------------

$Documents = @($Response)

if ($Documents.Count -eq 0) {
    Write-Host "`nNo documents were returned by the API." -ForegroundColor Yellow
    exit 0
}

Write-Host "`nDocuments retrieved: $($Documents.Count)" -ForegroundColor Cyan

# --------------------------------------------------
# Export to CSV
# --------------------------------------------------

try {
    $Documents |
        Select-Object `
            id,
            name,
            documentType,
            fileSize,
            fileExtension,
            numberOfAssociations,
            accessPolicyId,
            linkAddress,
            description |
        Export-Csv `
            -Path $OutputFile `
            -NoTypeInformation `
            -Encoding UTF8 `
            -Force

    Write-Host "`n----------------------------------------" -ForegroundColor Green
    Write-Host "Export completed successfully!" -ForegroundColor Green
    Write-Host "----------------------------------------" -ForegroundColor Green

    Write-Host "Total documents exported: $($Documents.Count)"
    Write-Host "Output file: $((Resolve-Path $OutputFile).Path)"
}
catch {
    Write-Host "CSV export failed!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
