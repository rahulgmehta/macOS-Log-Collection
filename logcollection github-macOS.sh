#!/bin/bash

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# macOS Log Collection & GitHub Upload Script (with Unified Logs)
# Target Repo: https://github.com/username/logfolder
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

## Configuration
GH_OWNER="${1:-username}"
GH_REPO="${2:-logfolder}"
GH_FOLDER="${3:-device-logs}"
GH_TOKEN="${4:-github_pat_PASTE_YOUR_TOKEN_HERE}"
LOG_PATHS="${5:-/var/log/install.log /var/log/system.log /Library/Logs/Hexnode}"

## 1. Basic Validation
if [[ "$GH_TOKEN" == "github_pat_PASTE_YOUR_TOKEN_HERE" || -z "$GH_TOKEN" ]]; then
    echo "Error: Valid GitHub token not configured."
    exit 1
fi

## 2. System & Device Identifiers
serialNumber=$(system_profiler SPHardwareDataType | awk '/Serial Number/{print $NF}')
currentUser=$(stat -f%Su /dev/console)
hostName=$(scutil --get LocalHostName)
timeStamp=$(date '+%Y-%m-%d_%H-%M-%S')

[[ -z "$serialNumber" ]] && serialNumber="NOSERIAL"

## 3. Export macOS Unified Logs to Temporary Files
unified12hLog="/private/tmp/unified_last12h_${timeStamp}.log"
mdm2hLog="/private/tmp/mdm_client_last2h_${timeStamp}.log"

# Command 1: Last 12 hours compact unified logs
/usr/bin/log show --last 12h --info --style compact > "$unified12hLog" 2>&1

# Command 2: Last 2 hours MDM / ManagedClient / cloudconfigurationd logs
# Note: Hexnode runs scripts as root, so sudo is not required (and OT is corrected to OR)
/usr/bin/log show --last 2h --info --predicate 'process == "mdmclient" OR subsystem == "com.apple.ManagedClient" OR process == "cloudconfigurationd"' > "$mdm2hLog" 2>&1

## 4. Gather Existing Static Log Paths + Generated Unified Logs
validPaths=()
[[ -s "$unified12hLog" ]] && validPaths+=("$unified12hLog")
[[ -s "$mdm2hLog" ]] && validPaths+=("$mdm2hLog")

for path in $LOG_PATHS; do
    if [[ -e "$path" ]]; then
        validPaths+=("$path")
    fi
done

if [[ ${#validPaths[@]} -eq 0 ]]; then
    echo "Error: No log files found to archive."
    rm -f "$unified12hLog" "$mdm2hLog"
    exit 1
fi

## 5. Compress All Logs (-9 for maximum text compression)
zipFileName="${hostName}_${serialNumber}_${currentUser}_${timeStamp}.zip"
zipFilePath="/private/tmp/${zipFileName}"
payloadFilePath="/private/tmp/gh_payload_${timeStamp}.json"
responseFilePath="/private/tmp/gh_response_${timeStamp}.json"

zip -9 -r -q "$zipFilePath" "${validPaths[@]}" 2>/dev/null

# Clean up exported unified log temp files immediately after zipping
rm -f "$unified12hLog" "$mdm2hLog"

if [[ ! -f "$zipFilePath" ]]; then
    echo "Error: Failed to create log archive."
    exit 1
fi

## 6. Check Archive Size (GitHub Contents API rejects >100 MB Base64 / ~70 MB zip)
zipSizeBytes=$(stat -f%z "$zipFilePath")
if [[ "$zipSizeBytes" -gt 70000000 ]]; then
    echo "Error: Zipped log size ($zipSizeBytes bytes) exceeds GitHub API limit. Reduce --last 12h window."
    rm -f "$zipFilePath"
    exit 1
fi

## 7. Encode Zip to Base64 & Build JSON Payload File
encodedContent=$(base64 -i "$zipFilePath" | tr -d '\n')

cat <<EOF > "$payloadFilePath"
{
  "message": "macOS log upload: ${hostName} (${serialNumber}) at ${timeStamp}",
  "content": "${encodedContent}"
}
EOF

## 8. Determine GitHub Repository Path & Upload
if [[ -n "$GH_FOLDER" ]]; then
    repoPath="${GH_FOLDER}/${zipFileName}"
else
    repoPath="${zipFileName}"
fi

httpStatus=$(curl -s -o "$responseFilePath" -w "%{http_code}" \
  -X PUT \
  -H "Accept: application/vnd.github+json" \
  -H "Authorization: Bearer ${GH_TOKEN}" \
  -H "X-GitHub-Api-Version: 2022-11-28" \
  "https://api.github.com/repos/${GH_OWNER}/${GH_REPO}/contents/${repoPath}" \
  -d @"$payloadFilePath")

## 9. Cleanup Temporary Files
rm -f "$zipFilePath" "$payloadFilePath"

## 10. Verify Upload Result
if [[ "$httpStatus" -eq 201 || "$httpStatus" -eq 200 ]]; then
    echo "Success: Logs uploaded to ${GH_OWNER}/${GH_REPO}/${repoPath}"
    rm -f "$responseFilePath"
    exit 0
else
    echo "Error: GitHub upload failed with HTTP status ${httpStatus}"
    cat "$responseFilePath"
    rm -f "$responseFilePath"
    exit 1
fi
