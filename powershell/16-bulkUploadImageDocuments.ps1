# --------------------------------------------------
# Configuration
# --------------------------------------------------

$ScriptDirectory = $PSScriptRoot

# Configuration files
$ClientConfigFile = Join-Path $ScriptDirectory "conf\client_credential.json"
$HostnameConfigFile = Join-Path $ScriptDirectory "conf\hostname.json"

# Image folder
$ImageFolder = Join-Path $ScriptDirectory "data\images"

# Access Policy ID
$AccessPolicyId = "eea77bbe-c1fb-464e-841c-bce66ae5beb4"

# Document settings
$DocumentType = "image"

# Details endpoint HTTP method
$DetailsMethod = "POST"

# Include images in subfolders?
$IncludeSubfolders = $false

# Output results
$ResultsFile = Join-Path $ScriptDirectory "bulkUploadResults.csv"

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

    if (!(Test-Path $ImageFolder)) {
        throw "Image folder not found: $ImageFolder"
    }

    $ClientConfiguration = Get-Content -Raw -Path $ClientConfigFile |
        ConvertFrom-Json -ErrorAction Stop

    $HyperviewHost = Get-Content -Raw -Path $HostnameConfigFile |
        ConvertFrom-Json -ErrorAction Stop

    if ([string]::IsNullOrWhiteSpace($ClientConfiguration.ClientId)) {
        throw "ClientId is missing."
    }

    if ([string]::IsNullOrWhiteSpace($ClientConfiguration.ClientSecret)) {
        throw "ClientSecret is missing."
    }

    if ([string]::IsNullOrWhiteSpace($HyperviewHost.Hostname)) {
        throw "Hostname is missing."
    }

    if ([string]::IsNullOrWhiteSpace($AccessPolicyId)) {
        throw "AccessPolicyId is missing."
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
    "Authorization" = "Bearer $AccessToken"
    "Accept"        = "application/json"
}

# --------------------------------------------------
# Supported Image Extensions
# --------------------------------------------------

$SupportedExtensions = @(
    ".png",
    ".jpg",
    ".jpeg",
    ".gif",
    ".bmp",
    ".tif",
    ".tiff",
    ".webp"
)

# --------------------------------------------------
# Discover Image Files
# --------------------------------------------------

Write-Host "`nScanning image folder..." -ForegroundColor Cyan

if ($IncludeSubfolders) {
    $ImageFiles = @(
        Get-ChildItem -Path $ImageFolder -File -Recurse |
        Where-Object {
            $SupportedExtensions -contains $_.Extension.ToLowerInvariant()
        }
    )
}
else {
    $ImageFiles = @(
        Get-ChildItem -Path $ImageFolder -File |
        Where-Object {
            $SupportedExtensions -contains $_.Extension.ToLowerInvariant()
        }
    )
}

if ($ImageFiles.Count -eq 0) {
    Write-Host "No supported image files found." -ForegroundColor Yellow
    exit 0
}

$TotalImages = $ImageFiles.Count

Write-Host "Images found: $TotalImages" -ForegroundColor Green

# --------------------------------------------------
# Confirm Upload
# --------------------------------------------------

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "HYPERVIEW BULK IMAGE UPLOAD" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

Write-Host "Hyperview Instance: $($HyperviewHost.Hostname)"
Write-Host "Image Folder: $ImageFolder"
Write-Host "Images to upload: $TotalImages"
Write-Host "Access Policy ID: $AccessPolicyId"

$Confirmation = Read-Host "`nType UPLOAD to continue"

if ($Confirmation -cne "UPLOAD") {
    Write-Host "`nUpload cancelled." -ForegroundColor Yellow
    exit 0
}

# --------------------------------------------------
# Upload Images and Import Document Details
# --------------------------------------------------

$Results = @()

$SuccessCount = 0
$FailureCount = 0

$Counter = 0

foreach ($Image in $ImageFiles) {

    $Counter++

    # Document metadata
    $DocumentName = [System.IO.Path]::GetFileNameWithoutExtension($Image.Name)

    $Description = $DocumentName

    $FileSize = [long]$Image.Length

    $FileExtension = $Image.Extension.TrimStart('.').ToLowerInvariant()

    Write-Host "`n[$Counter/$TotalImages] Processing: $($Image.Name)" -ForegroundColor Cyan

    $DocumentId = $null
    $UploadStatus = "Failed"
    $DetailsStatus = "Not required"
    $Message = ""

    
    # --------------------------------------------------
    # Step 1 - Upload Image (Multipart Form Data)
    # --------------------------------------------------

    $UploadUrl = "$HostName/api/setting/documents"

    try {

        Add-Type -AssemblyName System.Net.Http

        $HttpClient = New-Object System.Net.Http.HttpClient

        $HttpClient.DefaultRequestHeaders.Authorization =
            New-Object System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", $AccessToken)

        $MultipartContent = New-Object System.Net.Http.MultipartFormDataContent

        # Image file content
        $FileStream = [System.IO.File]::OpenRead($Image.FullName)

        try {

            $FileContent = New-Object System.Net.Http.StreamContent($FileStream)

            # Determine MIME type
            $MimeType = switch ($FileExtension) {
                "png"  { "image/png" }
                "jpg"  { "image/jpeg" }
                "jpeg" { "image/jpeg" }
                "gif"  { "image/gif" }
                "bmp"  { "image/bmp" }
                "tif"  { "image/tiff" }
                "tiff" { "image/tiff" }
                "webp" { "image/webp" }
                default { "application/octet-stream" }
            }

            $FileContent.Headers.ContentType =
                New-Object System.Net.Http.Headers.MediaTypeHeaderValue($MimeType)

            $MultipartContent.Add($FileContent, "Document", $Image.Name)

            # Document metadata fields
            $MultipartContent.Add(
                (New-Object System.Net.Http.StringContent($DocumentName)),
                "DocumentDetails.Name"
            )

            $MultipartContent.Add(
                (New-Object System.Net.Http.StringContent($Description)),
                "DocumentDetails.Description"
            )

            $MultipartContent.Add(
                (New-Object System.Net.Http.StringContent($AccessPolicyId)),
                "DocumentDetails.AccessPolicyId"
            )

            $MultipartContent.Add(
                (New-Object System.Net.Http.StringContent($DocumentType)),
                "DocumentDetails.DocumentType"
            )

            # Submit multipart request
            $UploadResponse = $HttpClient.PostAsync(
                $UploadUrl,
                $MultipartContent
            ).GetAwaiter().GetResult()

            $ResponseContent = $UploadResponse.Content.ReadAsStringAsync().
                GetAwaiter().GetResult()

            if (!$UploadResponse.IsSuccessStatusCode) {
                throw "HTTP $([int]$UploadResponse.StatusCode): $ResponseContent"
            }

            # Extract document ID
            $UploadResponseData = $ResponseContent | ConvertFrom-Json -ErrorAction SilentlyContinue

            if ($UploadResponseData -is [string]) {
                $ParsedId = [guid]::Empty

                if ([guid]::TryParse($UploadResponseData, [ref]$ParsedId)) {
                    $DocumentId = $ParsedId.ToString()
                }
            }

            if (!$DocumentId -and $UploadResponseData.id) {
                $DocumentId = $UploadResponseData.id
            }

            if (!$DocumentId -and $UploadResponseData.documentId) {
                $DocumentId = $UploadResponseData.documentId
            }

            if (!$DocumentId -and $UploadResponseData.data.id) {
                $DocumentId = $UploadResponseData.data.id
            }

            if (!$DocumentId -and $UploadResponseData.document.id) {
                $DocumentId = $UploadResponseData.document.id
            }

            if ([string]::IsNullOrWhiteSpace([string]$DocumentId)) {
                throw "Upload succeeded, but no document ID was found. Response: $ResponseContent"
            }

            $UploadStatus = "Success"
            $SuccessCount++

            Write-Host "Image uploaded successfully." -ForegroundColor Green
            Write-Host "Document ID: $DocumentId" -ForegroundColor Gray

        }
        finally {
            $FileStream.Dispose()
        }

    }
    catch {

        $Message = "Upload failed: $($_.Exception.Message)"

        Write-Host $Message -ForegroundColor Red

        $FailureCount++

        $Results += [PSCustomObject]@{
            FileName       = $Image.Name
            DocumentId     = $DocumentId
            DocumentName   = $DocumentName
            FileSize       = $FileSize
            FileExtension  = $FileExtension
            UploadStatus   = "Failed"
            DetailsStatus  = "Not required"
            Status         = "Failed"
            Message        = $Message
            ProcessedDate  = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
        }

        continue
    }
    finally {
        if ($null -ne $HttpClient) {
            $HttpClient.Dispose()
            $HttpClient = $null
        }

        if ($null -ne $MultipartContent) {
            $MultipartContent.Dispose()
            $MultipartContent = $null
        }
    }

    # --------------------------------------------------
    # Record Results
    # --------------------------------------------------

    $Results += [PSCustomObject]@{
        FileName       = $Image.Name
        DocumentId     = $DocumentId
        DocumentName   = $DocumentName
        FileSize       = $FileSize
        FileExtension  = $FileExtension
        UploadStatus   = $UploadStatus
        DetailsStatus  = "Not required"
        Status         = $UploadStatus
        Message        = "Image uploaded successfully."
        ProcessedDate  = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    }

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

    Write-Host "Failed to export results CSV!" -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
}

# --------------------------------------------------
# Summary
# --------------------------------------------------

Write-Host "`n========================================" -ForegroundColor Cyan
Write-Host "IMAGE UPLOAD SUMMARY" -ForegroundColor Cyan
Write-Host "========================================" -ForegroundColor Cyan

Write-Host "Total images: $TotalImages"
Write-Host "Successfully uploaded: $SuccessCount" -ForegroundColor Green
Write-Host "Failed: $FailureCount" -ForegroundColor Red

Write-Host "`nProcessing completed." -ForegroundColor Cyan
