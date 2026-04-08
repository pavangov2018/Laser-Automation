# Laser Productivity Prototype

This workspace contains a lightweight local-first prototype for your laser productivity project.

## What it does today

- Reads the MP4 files inside `testing samples`
- Applies simple motion-based rules for:
  - `Running`
  - `Loading/Unloading`
  - `Idle`
  - `Unproductive Stop` after 120 seconds
  - `Unknown Person` when more than two moving figures are detected near the machine
- Counts `1 sheet processed` per unload-load cycle
- Resets shift logic at `8:00 PM`
- Serves a browser dashboard that works on desktop and phone on the same network

## Important note

This first version uses lightweight heuristic rules because this laptop does not currently have Python, Node.js, or the .NET SDK installed. It is meant to validate the workflow and business rules locally before we connect the DVR stream and move to a stronger vision model.

## Files

- `config/laser-settings.json`: project settings and zones
- `scripts/analyze-samples.ps1`: analyzes the sample folder and writes JSON output
- `scripts/serve-dashboard.ps1`: serves the local dashboard on port 8080
- `dashboard/index.html`: dashboard page

## Run locally

Open PowerShell in this folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\serve-dashboard.ps1
```

Then open:

```text
http://localhost:8080/
```

## Run from VS Code

Inside VS Code:

1. Open `Terminal` -> `Run Task`
2. Choose `Run Dashboard` to start the local dashboard
3. Choose `Refresh Analysis` whenever you want to reprocess the sample videos

You can also double-click these files from Windows Explorer:

- `Start Dashboard.bat`
- `Refresh Analysis.bat`

## Refresh the sample analysis

If you replace or add videos in the sample folder:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\analyze-samples.ps1 -RefreshFrames
```

## Next upgrade

Once the local rules are validated, the next step is to replace the sample folder input with the DVR RTSP stream and upgrade person detection so the `Unknown Person` alert becomes camera-robust rather than motion-heuristic.
