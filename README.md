A lightweight, MDM-agnostic shell script that collects specified macOS system or application logs, compresses them into a timestamped `.zip` archive, and uploads them directly to a private GitHub repository via the GitHub REST API.

Designed to work seamlessly with **Hexnode UEM**, other MDM.

---

## Repository Details

* **Target Repository:** `https://github.com/username/logfolder`
* **Owner (`GH_OWNER`):** `username`
* **Repository Name (`GH_REPO`):** `logfolder`
* **Default Subfolder (`GH_FOLDER`):** `device-logs`

---

## Prerequisites

1. **Private GitHub Repository:** Ensure `https://github.com/username/logfolder` is set to **Private** (under **Settings → Danger Zone → Change repository visibility**) so device hostnames, serial numbers, and logs remain confidential.
2. **GitHub Fine-Grained Personal Access Token:**
   * Go to **GitHub → Settings → Developer settings → Personal access tokens → Fine-grained tokens**.
   * Click **Generate new token**.
   * Under **Repository access**, select **Only select repositories** and choose `username/logfolder`.
   * Under **Permissions → Repository permissions**, set **Contents** to **Read and write** (leave all other permissions as *No access*).
   * Copy the generated token (`github_pat_...`).
