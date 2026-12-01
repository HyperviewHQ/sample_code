
# --------------------------------------------------
# Hyperview Bulk Document Association
# --------------------------------------------------

# --------------------------------------------------
# Configuration
# --------------------------------------------------

# Script directory
$ScriptDirectory = $PSScriptRoot

# Configuration files
$ClientConfigFile = Join-Path $ScriptDirectory "conf\client_credential.json"
$HostnameConfigFile = Join-Path $ScriptDirectory "conf\hostname.json"

# Input CSV
$InputFile = Join-Path $ScriptDirectory "associations\document_associations.csv"

# Output CSV
$OutputFile = Join-Path $ScriptDirectory "data\documentAssociationResults.csv"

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
# API Configuration
# --------------------------------------------------

$ApiUrl = "$HostName/api/asset/documentAssociations"

$Headers = @{
    "Authorization" = "Bearer $AccessToken"
    "Content-Type"  = "application/json"
    "Accept"        = "application/json"
}

# --------------------------------------------------
# Import CSV
# --------------------------------------------------

if (!(Test-Path $InputFile)) {
    Write-Host "`nInput CSV not found: $InputFile" -ForegroundColor Red
    exit 1
}

try {
    $Associations = @(Import-Csv -Path $InputFile -ErrorAction Stop)
}
catch {
    Write-Host "`nUnable to read input CSV!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}

if ($Associations.Count -eq 0) {
    Write-Host "`nNo associations found in input CSV." -ForegroundColor Yellow
    exit 0
}

Write-Host "`nStarting Hyperview bulk document association..." -ForegroundColor Cyan
Write-Host "Hyperview Host    : $HostName"
Write-Host "Total Associations: $($Associations.Count)"
Write-Host ""

# --------------------------------------------------
# Processing
# --------------------------------------------------

$Results = [System.Collections.Generic.List[object]]::new()

$SuccessCount = 0
$FailureCount = 0
$Counter = 0

foreach ($Association in $Associations) {

    $Counter++

    $AssetId = ([string]$Association.AssetId).Trim()
    $DocumentDetailId = ([string]$Association.DocumentDetailId).Trim()

    Write-Progress `
        -Activity "Associating Hyperview Documents" `
        -Status "Processing $Counter of $($Associations.Count)" `
        -PercentComplete (($Counter / $Associations.Count) * 100)

    # Validate required IDs
    if ([string]::IsNullOrWhiteSpace($AssetId) -or
        [string]::IsNullOrWhiteSpace($DocumentDetailId)) {

        $FailureCount++

        $Results.Add([PSCustomObject]@{
            AssetId          = $AssetId
            DocumentDetailId = $DocumentDetailId
            Status           = "Failed"
            Details          = "Missing AssetId or DocumentDetailId"
        })

        continue
    }

    # Construct API payload
    $Body = @{
        assetId          = $AssetId
        documentDetailId = $DocumentDetailId
    } | ConvertTo-Json -Compress

    try {

        # Submit document association
        $Response = Invoke-RestMethod `
            -Uri $ApiUrl `
            -Method POST `
            -Headers $Headers `
            -Body $Body `
            -ErrorAction Stop

        $SuccessCount++

        $Results.Add([PSCustomObject]@{
            AssetId          = $AssetId
            DocumentDetailId = $DocumentDetailId
            Status           = "Success"
            Details          = "Association created successfully"
        })

        Write-Host "[$Counter/$($Associations.Count)] SUCCESS - $DocumentDetailId -> $AssetId" -ForegroundColor Green

    }
    catch {

        $FailureCount++

        $ErrorMessage = $_.Exception.Message

        # Capture API response details
        if ($_.Exception.Response) {
            try {
                $Stream = $_.Exception.Response.GetResponseStream()

                if ($Stream) {
                    $Reader = New-Object System.IO.StreamReader($Stream)
                    $ResponseBody = $Reader.ReadToEnd()
                    $Reader.Close()

                    if ($ResponseBody) {
                        $ErrorMessage = $ResponseBody
                    }
                }
            }
            catch {}
        }

        $Results.Add([PSCustomObject]@{
            AssetId          = $AssetId
            DocumentDetailId = $DocumentDetailId
            Status           = "Failed"
            Details          = $ErrorMessage
        })

        Write-Host "[$Counter/$($Associations.Count)] FAILED - $DocumentDetailId -> $AssetId" -ForegroundColor Red
        Write-Host "    $ErrorMessage" -ForegroundColor DarkRed
    }
}

Write-Progress -Activity "Associating Hyperview Documents" -Completed

# --------------------------------------------------
# Export Results
# --------------------------------------------------

try {
    $Results | Export-Csv `
        -Path $OutputFile `
        -NoTypeInformation `
        -ErrorAction Stop

    Write-Host "`nResults exported successfully." -ForegroundColor Green
}
catch {
    Write-Host "`nFailed to export results!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
}

# --------------------------------------------------
# Summary
# --------------------------------------------------

Write-Host ""
Write-Host "============================================" -ForegroundColor Cyan
Write-Host "Hyperview Document Association Summary" -ForegroundColor Cyan
Write-Host "============================================" -ForegroundColor Cyan

Write-Host "Total Processed : $Counter"
Write-Host "Successful      : $SuccessCount" -ForegroundColor Green
Write-Host "Failed          : $FailureCount" -ForegroundColor Red

Write-Host ""
Write-Host "Results File: $OutputFile" -ForegroundColor Cyan
Write-Host ""
