# RPG Maker MV Auto-Versioner

A lightweight PowerShell utility designed for **RPG Maker MV** developers to automate GitHub backups. This script monitors your project folder in real-time, detects save events, and handles repository synchronization, including safety measures for engine crashes.

## Features
* **Automatic Monitoring:** Watches the entire project folder for save-related changes.
* **Smart Backups:** Automatically triggers a full Git backup after every save in the game engine.
* **Sync Logic:** Waits for save operations to finalize before initiating a push.
* **Crash Protection:** Detects if the engine crashes, aborts the current push, and rolls back the pending Git state to prevent syncing corrupted or incomplete files.
* **Safety Filters:** Ignores internal Git files (preventing infinite loops) and local playtest save folders.
* **Logging:** Writes crash-related errors to a local log file for troubleshooting.
* **Status Reporting:** Provides clear, real-time console feedback.

## Setup Instructions

### 1. Prerequisites
* Ensure [Git](https://git-scm.com/) is installed on your system.
* Ensure your local machine is authenticated with your GitHub account.

### 2. Repository Initialization
Navigate to your project directory (where `Game.rpgproject` is located) in your terminal and run the following commands:

```bash
git init
git remote add origin [https://github.com/](https://github.com/)[your-username]/[your-project-name].git
git branch -M main
