param(
    [string]$GH_OWNER = "username",
    [string]$GH_REPO = "logfolder",
    [string]$GH_FOLDER = "windows-device-logs",
    [string]$GH_TOKEN = "github_pat_PASTE_YOUR_TOKEN_HERE",
    [string]$LOG_PATHS = "C:\Hexnode\Hexnode Agent\Logs,C:\hexnodeinstaller,C:\Hexnode\Hexnode Updater\Logs"
)

# Force TLS 1.2 (required for GitHub API on Windows 10/11)
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# 1. Validate Token
if ([string]::IsNullOrWhiteSpace($GH_TOKEN) -or $GH_TOKEN -eq "github_pat_PASTE_YOUR_TOKEN_HERE") {
    Write-Error "Error: Valid GitHub token not configured."
    exit 1
}

# 2. Gather Windows Device Identifiers
$hostName = $env:COMPUTERNAME
$timeStamp = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"

$serialNumber = (Get-CimInstance -ClassName Win32_BIOS -ErrorAction SilentlyContinue).SerialNumber
if ([string]::IsNullOrWhiteSpace($serialNumber)) { $serialNumber = "NOSERIAL" }
$serialNumber = ($serialNumber -replace '[^a-zA-Z0-9\-]', '')

# Get active logged-in console user (works even when Hexnode runs as SYSTEM)
$loggedInUser = (Get-CimInstance -ClassName Win32_ComputerSystem -ErrorAction SilentlyContinue).UserName
if ([string]::IsNullOrWhiteSpace($loggedInUser)) {
    $currentUser = "SYSTEM"
} else {
    $currentUser = $loggedInUser.Split('\')[-1]
}

# 3. Create Temporary Staging Directory
$stagingDir = Join-Path $env:TEMP "LogCollect_$timeStamp"
New-Item -Path $stagingDir -ItemType Directory -Force | Out-Null

# Copy Configured Log Files/Folders (skips any path that does not exist)
$pathsArray = $LOG_PATHS -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ -ne "" }
foreach ($path in $pathsArray) {
    if (Test-Path -Path $path) {
        $folderName = Split-Path -Path $path -Leaf
        $destPath = Join-Path $stagingDir $folderName
        Copy-Item -Path $path -Destination $destPath -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Collect Windows MDM Diagnostics Report (DeviceProvisioning & Autopilot)
$mdmDiagDir = Join-Path $stagingDir "MDMDiagnostics"
New-Item -Path $mdmDiagDir -ItemType Directory -Force | Out-Null
$cabFile = Join-Path $mdmDiagDir "MDMDiagReport.cab"
Start-Process -FilePath "MdmDiagnosticsTool.exe" -ArgumentList "-area DeviceProvisioning -cab `"$cabFile`"" -Wait -NoNewWindow -ErrorAction SilentlyContinue

# Export Last 500 System & Application Event Log Entries
$eventLogDir = Join-Path $stagingDir "EventLogs"
New-Item -Path $eventLogDir -ItemType Directory -Force | Out-Null
Get-EventLog -LogName System -Newest 500 -ErrorAction SilentlyContinue | Export-Csv -Path (Join-Path $eventLogDir "SystemEvents.csv") -NoTypeInformation
Get-EventLog -LogName Application -Newest 500 -ErrorAction SilentlyContinue | Export-Csv -Path (Join-Path $eventLogDir "ApplicationEvents.csv") -NoTypeInformation

# 4. Compress Staging Directory into Zip
$zipFileName = "${hostName}_${serialNumber}_${currentUser}_${timeStamp}.zip"
$zipFilePath = Join-Path $env:TEMP $zipFileName

Compress-Archive -Path "$stagingDir\*" -DestinationPath $zipFilePath -Force

if (-not (Test-Path -Path $zipFilePath)) {
    Write-Error "Error: Failed to create zip archive."
    Remove-Item -Path $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
    exit 1
}

# 5. Encode Zip to Base64 & Build JSON Payload
$fileBytes = [System.IO.File]::ReadAllBytes($zipFilePath)
$encodedContent = [System.Convert]::ToBase64String($fileBytes)

$payloadObject = @{
    message = "Windows log upload: $hostName ($serialNumber) at $timeStamp"
    content = $encodedContent
}
$jsonPayload = $payloadObject | ConvertTo-Json -Compress

# 6. Determine GitHub Repository Path & Upload
if ([string]::IsNullOrWhiteSpace($GH_FOLDER)) {
    $repoPath = $zipFileName
} else {
    $repoPath = "$GH_FOLDER/$zipFileName"
}

$apiUrl = "https://api.github.com/repos/$GH_OWNER/$GH_REPO/contents/$repoPath"
$headers = @{
    "Accept"               = "application/vnd.github+json"
    "Authorization"        = "Bearer $GH_TOKEN"
    "X-GitHub-Api-Version" = "2022-11-28"
}

try {
    $response = Invoke-RestMethod -Uri $apiUrl -Method Put -Headers $headers -Body $jsonPayload -ContentType "application/json; charset=utf-8" -ErrorAction Stop
    Write-Output "Success: Logs uploaded to $GH_OWNER/$GH_REPO/$repoPath"
    $exitCode = 0
}
catch {
    Write-Error "Error: GitHub upload failed. $($_.Exception.Message)"
    if ($_.ErrorDetails.Message) {
        Write-Error $_.ErrorDetails.Message
    }
    $exitCode = 1
}
finally {
    # 7. Cleanup Temporary Staging & Zip Files
    Remove-Item -Path $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -Path $zipFilePath -Force -ErrorAction SilentlyContinue
}

exit $exitCode
