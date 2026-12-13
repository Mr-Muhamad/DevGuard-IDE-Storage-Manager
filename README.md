# DevGuard

**Portable IDE, AI Coding Agent & Dev Cache Storage Manager for Windows 10/11**

[النسخة العربية (Arabic Guide)](README.ar.md)

Using modern IDEs and AI coding agents (VS Code, Cursor, Codex, Gemini/Antigravity, ZCode, DeepAI Code, Playwright, Gradle, Android SDK, Flutter, npm, uv, pip) rapidly fills up your `C:` drive with gigabytes of caches, session rollouts, and temp databases.

**DevGuard** is a **zero-dependency, < 1 MB portable Windows WPF app** (built on Windows built-in PowerShell + WPF XAML) that monitors those exact folders, cleans safe caches, moves heavy directories to a secondary drive via NTFS Junctions, redirects package caches via Environment Variables, and lets you **restore your entire setup in one click after reinstalling Windows**.

---

## Why DevGuard?

- **Zero dependencies & zero bloat:** No Electron, no .NET SDK, no Python/Node runtime required to run the app. Works out of the box on a brand-new Windows 10/11 install.
- **Built for Developers & AI Agents:** Understands `.zcode`, `.codex`, `.gemini`, `.deepai-code`, `.cache` (`codex-runtimes`, `kilo`, `pre-commit`), `.gradle`, `Android\Sdk`, `Flutter`, `Pub`, `npm-cache`, `uv`, `pip`, `ms-playwright`, `VS Code` caches, and `Windows Temp`.
- **Drive-Agnostic:** Automatically detects available secondary drives (`D:`, `E:`, `F:`, etc.) and picks the one with the most free space—or lets you browse to any folder.
- **Safe Move & Junction (`mklink /J`):** Verifies that no blocking IDE/Agent process is running, copies with `robocopy`, creates an NTFS Junction, verifies it before removing the backup, and rolls back automatically on failure.
- **Windows Reinstall Kit:** Exports your active Junction mappings, Environment Variables, custom paths, and `winget` app list to your secondary drive so restoring after a fresh Windows install takes seconds.

---

## Screenshots

| 1. Monitor | 2. Smart Clean |
| :---: | :---: |
| ![Monitor](docs/screenshots/01-monitor.png) | ![Smart Clean](docs/screenshots/02-smart-clean.png) |

| 3. Move & Env Redirects | 4. Windows Reinstall & Automation |
| :---: | :---: |
| ![Move and Env](docs/screenshots/03-move-and-env.png) | ![Backup and Restore](docs/screenshots/04-backup-restore.png) |

---

## Quick Start

1. Download or clone this repository onto your **secondary drive** (e.g. `D:\DevHub\DevGuard` or `E:\DevHub\DevGuard`) so it survives any `C:` format.
2. Double-click **`Launch-DevGuard.vbs`** (runs cleanly with no console window) or `Launch-DevGuard.bat`.
   - *(Tip: If Windows blocks downloaded scripts, right-click `Launch-DevGuard.vbs` / `src\DevGuard.ps1` -> Properties -> check **Unblock**, or run `Unblock-File -Path .\src\*.ps1, .\Launch-DevGuard.vbs` in PowerShell.)*

---

## Workflow

1. **Monitor (`1. Monitor`):** Scans active IDE/Agent/Cache folders in parallel without freezing the UI. Add any extra path via **Browse...** + **Add**. Toggle **Show missing presets** to see all supported tools.
2. **Clean Safely (`2. Smart Clean`):** Cleans `Temp` (skipping locked files), `npm`, `uv`, `pip`, `VS Code` cached VSIXs/Crashpad/CachedData, and agent logs/temp. Optionally prune old ZCode session rollouts older than `7`, `14`, or `30` days.
3. **Redirect & Move (`3. Move & Env`):**
   - Click **Apply All Env Redirects to Target** to set User Environment Variables (`GRADLE_USER_HOME`, `PUB_CACHE`, `npm_config_cache`, `UV_CACHE_DIR`, `PIP_CACHE_DIR`, `PLAYWRIGHT_BROWSERS_PATH`, `HF_HOME`) to `<Target>\Cache`.
   - Close any related IDE/Agent, select a heavy folder (e.g., `.vscode\extensions`, `.gradle`, `.zcode`, `Android SDK`), and click **Move Selected Folder to Target & Create Junction**.
4. **Backup & Reinstall (`4. Windows Reinstall & Automation`):**
   - Click **Save DevGuard Profile (JSON)** and optionally **Export Installed Apps (winget)** before formatting `C:`.
   - Optionally register a weekly Windows Scheduled Task to prune `Temp` files older than 7 days.
   - After reinstalling Windows, open DevGuard from your secondary drive and click **Restore All Env Vars & Junctions** (and run `winget import -i <Target>\Backup\apps.json` to reinstall your apps).

---

## Notes on Permissions

- Creating Junctions inside `%USERPROFILE%` works with a standard user account.
- Creating Junctions directly under `C:\` root (such as `C:\flutter`) or registering a Scheduled Task may require running as **Administrator**.

## License

[MIT](LICENSE)
