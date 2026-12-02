[CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'Low')]
param()

# --------------------------------------------------
# Configuration
# --------------------------------------------------

# Script directory
$ScriptDirectory = $PSScriptRoot

# Configuration files (relative to script directory)
$ClientConfigFile = Join-Path $ScriptDirectory "conf\client_credential.json"
$HostnameConfigFile = Join-Path $ScriptDirectory "conf\hostname.json"

# Input CSV
$InputFile = Join-Path $ScriptDirectory "getDocuments.csv"

# Results CSV
$ResultsFile = Join-Path $ScriptDirectory "deleteDocumentResults.csv"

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

    if (!(Test-Path $InputFile)) {
        throw "Input CSV file not found: $InputFile"
    }

    $ClientConfiguration = Get-Content -Raw -Path $ClientConfigFile |
        ConvertFrom-Json -ErrorAction Stop

    $HyperviewHost = Get-Content -Raw -Path $HostnameConfigFile |
        ConvertFrom-Json -ErrorAction Stop

    if ([string]::IsNullOrWhiteSpace($ClientConfiguration.ClientId)) {
        throw "ClientId is missing from configuration."
    }

    if ([string]::IsNullOrWhiteSpace($ClientConfiguration.ClientSecret)) {
        throw "ClientSecret is missing from configuration."
    }

    if ([string]::IsNullOrWhiteSpace($HyperviewHost.Hostname)) {
        throw "Hostname is missing from configuration."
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
# Import Input CSV
# --------------------------------------------------

Write-Host "`nReading input CSV..." -ForegroundColor Cyan

try {
    $Documents = @(Import-Csv -Path $InputFile -ErrorAction Stop)

    if ($Documents.Count -eq 0) {
        Write-Host "Input CSV contains no documents." -ForegroundColor Yellow
        exit 0
    }

    # Validate required CSV column
    if ($Documents[0].PSObject.Properties.Name -notcontains "id") {
        throw "Input CSV must contain an 'id' column."
    }

    Write-Host "Documents found in CSV: $($Documents.Count)" -ForegroundColor Green
}
catch {
    Write-Host "`nFailed to read input CSV!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}

# --------------------------------------------------
# Validate Document IDs
# --------------------------------------------------

$ValidDocuments = @()
$InvalidDocuments = @()
$SeenIds = @{}

foreach ($Document in $Documents) {

    $DocumentId = ([string]$Document.id).Trim()

    if ([string]::IsNullOrWhiteSpace($DocumentId)) {
        $InvalidDocuments += $Document
        continue
    }

    $ParsedGuid = [guid]::Empty

    if (-not [guid]::TryParse($DocumentId, [ref]$ParsedGuid)) {
        $InvalidDocuments += $Document
        continue
    }

    if ($SeenIds.ContainsKey($ParsedGuid.ToString())) {
        continue
    }

    $SeenIds[$ParsedGuid.ToString()] = $true

    $ValidDocuments += $Document
}

Write-Host "Valid documents: $($ValidDocuments.Count)" -ForegroundColor Green
Write-Host "Invalid document IDs: $($InvalidDocuments.Count)" -ForegroundColor Yellow

if ($ValidDocuments.Count -eq 0) {
    Write-Host "No valid document IDs to process." -ForegroundColor Yellow
    exit 0
}

# --------------------------------------------------
# Confirm Deletion
# --------------------------------------------------

Write-Host "`n========================================" -ForegroundColor Red
Write-Host "WARNING: BULK DOCUMENT DELETION" -ForegroundColor Red
Write-Host "========================================" -ForegroundColor Red

Write-Host "Hyperview Instance: $($HyperviewHost.Hostname)"
Write-Host "Documents to delete: $($ValidDocuments.Count)"
Write-Host "Input CSV: $InputFile"
Write-Host ""

Write-Host "This operation will permanently delete the selected documents." -ForegroundColor Red
Write-Host "Invalid IDs and duplicate IDs will be skipped." -ForegroundColor Yellow

$Confirmation = Read-Host "`nType DELETE to continue"

if ($Confirmation -cne "DELETE") {
    Write-Host "`nDeletion cancelled by user." -ForegroundColor Yellow
    exit 0
}

# --------------------------------------------------
# Delete Documents
# --------------------------------------------------

$Results = @()

$SuccessCount = 0
$FailureCount = 0
$SkippedCount = 0

$Counter = 0
$TotalDocuments = $ValidDocuments.Count

Write-Host "`nStarting document deletion..." -ForegroundColor Cyan

foreach ($Document in $ValidDocuments) {

    $Counter++

    $DocumentId = ([string]$Document.id).Trim()
    $DocumentName = [string]$Document.name

    $DeleteUrl = "$HostName/api/setting/documents/$DocumentId"

    Write-Progress `
        -Activity "Deleting Hyperview Documents" `
        -Status "Processing $Counter of $TotalDocuments - $DocumentName" `
        -PercentComplete (($Counter / $TotalDocuments) * 100)

    $Status = "Failed"
    $Message = ""

    try {

        if ($PSCmdlet.ShouldProcess("$DocumentName ($DocumentId)", "Delete Hyperview document")) {

            Invoke-RestMethod `
                -Uri $DeleteUrl `
                -Method DELETE `
                -Headers $Headers `
                -ErrorAction Stop | Out-Null

            $Status = "Success"
            $Message = "Document deleted successfully."

            $SuccessCount++

            Write-Host "[$Counter/$TotalDocuments] Deleted: $DocumentName" -ForegroundColor Green
        }
        else {
            $Status = "Skipped"
            $Message = "Deletion skipped (WhatIf or confirmation declined)."

            $SkippedCount++

            Write-Host "[$Counter/$TotalDocuments] Skipped: $DocumentName" -ForegroundColor Yellow
        }
    }
    catch {

        $FailureCount++

        $Message = $_.Exception.Message

        $HttpStatus = $null

        if ($null -ne $_.Exception.Response) {
            try {
                $HttpStatus = [int]$_.Exception.Response.StatusCode
            }
            catch {}
        }

        if ($HttpStatus) {
            $Message = "HTTP $HttpStatus - $Message"
        }

        Write-Host "[$Counter/$TotalDocuments] Failed: $DocumentName - $Message" -ForegroundColor Red
    }

    # Record result
    $Results += [PSCustomObject]@{
        id                    = $DocumentId
        name                  = $DocumentName
        documentType          = $Document.documentType
        numberOfAssociations  = $Document.numberOfAssociations
        status                = $Status
        message               = $Message
        processedDateTime     = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    }
}

Write-Progress -Activity "Deleting Hyperview Documents" -Completed

# --------------------------------------------------
# Record Invalid IDs
# --------------------------------------------------

foreach ($Document in $InvalidDocuments) {

    $Results += [PSCustomObject]@{
        id                    = $Document.id
        name                  = $Document.name
        documentType          = $Document.documentType
        numberOfAssociations  = $Document.numberOfAssociations
        status                = "Skipped"
        message               = "Invalid or missing document GUID."
        processedDateTime     = (Get-Date -Format "yyyy-MM-dd HH:mm:ss")
    }

    $SkippedCount++
}

# --------------------------------------------------
# Export Results
# --------------------------------------------------

try {

    $Results | Export-Csv `
        -Path $ResultsFile `
        -NoTypeInformation `
        -Encoding UTF8 `
        -Force

    Write-Host "`nResults exported to: $ResultsFile" -ForegroundColor Green
}
catch {
    Write-Host "`nFailed to export results CSV!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
}

# --------------------------------------------------
# Summary
# --------------------------------------------------

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "DOCUMENT DELETION SUMMARY" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

Write-Host "Total input rows: $($Documents.Count)"
Write-Host "Valid unique IDs: $TotalDocuments"
Write-Host "Successfully deleted: $SuccessCount" -ForegroundColor Green
Write-Host "Failed deletions: $FailureCount" -ForegroundColor Red
Write-Host "Skipped: $SkippedCount" -ForegroundColor Yellow

Write-Host "`nProcessing completed." -ForegroundColor Cyan
