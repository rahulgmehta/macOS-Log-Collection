#!/bin/bash

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Universal macOS Log Collection & GitHub Upload Script
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

## Configuration (Can be hardcoded, passed via CLI flags, or injected via MDM)
GH_OWNER="${1:-your-username-or-org}"
GH_REPO="${2:-your-private-log-repo}"
GH_FOLDER="${3:-device-logs}"
GH_TOKEN="${4:-github_pat_yourFineGrainedToken}"

# Space-separated list of log files or directories to collect
LOG_PATHS="${5:-/var/log/install.log /var/log/system.log}"

## Basic Validation
if [[ "$GH_TOKEN" == "github_pat_yourFineGrainedToken" || -z "$GH_TOKEN" ]]; then
    echo "Error: Valid GitHub token not configured."
    exit 1
fi

## System & Device Identifiers
serialNumber=$(system_profiler SPHardwareDataType | awk '/Serial Number/{print $NF}')
currentUser=$(stat -f%Su /dev/console)
hostName=$(scutil --get LocalHostName)
timeStamp=$(date '+%Y-%m-%d_%H-%M-%S')

# Fallback if serial number is unavailable (e.g., some VMs)
[[ -z "$serialNumber" ]] && serialNumber="NOSERIAL"

## Collect & Compress Logs
zipFileName="${hostName}_${serialNumber}_${currentUser}_${timeStamp}.zip"
zipFilePath="/private/tmp/${zipFileName}"
payloadFilePath="/private/tmp/gh_payload_${timeStamp}.json"

# Zip existing files/folders quietly (-r recursive, -q quiet)
zip -r -q "$zipFilePath" $LOG_PATHS 2>/dev/null

if [[ ! -f "$zipFilePath" ]]; then
    echo "Error: Failed to create log archive. Verify log paths exist."
    exit 1
fi

## Encode Zip to Base64 & Build JSON Payload File
# Writing to a temp file avoids macOS ARG_MAX shell limits on larger log zips
encodedContent=$(base64 -i "$zipFilePath" | tr -d '\n')

cat <<EOF > "$payloadFilePath"
{
  "message": "Log upload: ${hostName} (${serialNumber}) at ${timeStamp}",
  "content": "${encodedContent}"
}
EOF

## Determine GitHub Repository Path
if [[ -n "$GH_FOLDER" ]]; then
    repoPath="${GH_FOLDER}/${zipFileName}"
else
    repoPath="${zipFileName}"
fi

## Upload to GitHub via Contents API
httpStatus=$(curl -s -o /private/tmp/gh_response.json -w "%{http_code}" \
  -X PUT \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer ${GH_TOKEN}" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/${GH_OWNER}/${GH_REPO}/contents/${repoPath}" \
  -d @"$payloadFilePath")

## Cleanup Temporary Files
rm -f "$zipFilePath" "$payloadFilePath"

## Verify Upload Result
if [[ "$httpStatus" -eq 201 || "$httpStatus" -eq 200 ]]; then
    echo "Success: Logs uploaded to ${GH_OWNER}/${GH_REPO}/${repoPath}"
    rm -f /private/tmp/gh_response.json
    exit 0
else
    echo "Error: GitHub upload failed with HTTP status ${httpStatus}"
    cat /private/tmp/gh_response.json
    rm -f /private/tmp/gh_response.json
    exit 1
fi