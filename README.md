# Project Deploy folder scanner

Read-only Windows PowerShell scanner for Project Deploy folders under a `Projects` share. It walks series folders from the highest number downward, decides whether each project folder is Project Deploy enabled, and keeps every check that produced that decision.

Run it on a domain-joined Windows PC that can already open the share. This repository does not connect to `\\global\australasia\...`. Nothing is installed on the file servers.

## What it walks

Each configured root is a `Projects` folder. The script does not search above that folder.

```text
\\global\australasia\BNE\Projects\318000\318401-00 VPP SUBPRECINCT DESIGN\2.Work
        domain     region OU  Projects series  project folder                         permission level
```

- **Series folder.** Immediate child of the root. Numeric names are scanned from the highest number downward (`318000`, then `317000`, and so on). Non-numeric children are listed as skipped.
- **Project folder.** Immediate child whose name starts with `xxxxxx-xx`, for example `318401-00 VPP SUBPRECINCT DESIGN`. Anything else under a series is saved as not a project folder.
- **Permission level.** Immediate subfolders only, such as `1.Management` and `2.Work`. There is no deeper recursion and no file reads. If a project has no subfolders, the ACL is read on the project folder itself.

## Verdict

Group names decide the verdict. Folder names are recorded beside it. A legacy folder set can still carry the new groups, and numbered folders can still carry the old groups.

A project is **enabled** only when both of these groups are present on at least one permission-level folder:

- `{OU}_{projectId}_R`, for example `BNE_318401-00_R`
- `{OU}_{projectId}_RW`, for example `BNE_318401-00_RW`

`OU` is the folder immediately above `Projects`. `projectId` must be that project folder's own `xxxxxx-xx`. The same pattern with another office code, or with another project's number, is saved and flagged. It does not count as enabled.

| Verdict | Meaning |
| --- | --- |
| enabled | Both `_R` and `_RW` for this project were found. |
| partial | Only one of those two groups was found. |
| not enabled | Neither group was found. |
| unreadable | The child list failed, every ACL failed, or the office code could not be read. |

`GLO PDE Job Access` is saved. It never changes the verdict.

A group is marked legacy-like when it contains this project id (`318401-00` or `31840100`) but does not end in `_R` or `_RW`. Examples: `BNE318401-00`, `BNE_318401-00`, `BNE-318401-00`. Absence is recorded too.

Folder shape is a separate column:

- **Numbered.** Children like `1.Management`, `2.Work`.
- **Legacy.** The only children are `Management`, `Record Copy`, `Settings`, and `Work`, in any casing. A subset of those names is enough.
- **Mixed, other, or empty.** Anything else, including a numbered folder next to an unnumbered one.

Enabled stays true when the two groups exist even if the folders look legacy. The report calls out these inconsistencies:

- Groups say enabled, but the folders look legacy.
- Folders are numbered, but the groups are missing or incomplete.
- The two groups are not on every child.
- A group name belongs to a different project or office.

Every project gets a decision record. Each check stores an id, a label, the expected value, what was found, whether it matched, whether it can change the verdict, and one sentence of detail. Failed checks stay on an enabled project. Passed context checks stay on a project that is not enabled.

## Requirements

- Windows PowerShell 5.1, or PowerShell 7 on Windows. No extra modules.
- The account needs directory listing. Reading ACLs needs permission to read permissions. Listing without that still records the folder tree and marks the ACL as missed.
- You pass every `Projects` root. There is no default that walks every office.

The script uses `Get-ChildItem` and `Get-Acl` only. It walks one project at a time. `delayMs` in the config is an optional pause between ACL calls.

## Setup

Copy the example config and keep your copy beside the script. `config.json` is not committed.

```powershell
Copy-Item .\config.example.json .\config.json
```

```json
{
  "roots": [
    "\\\\global\\australasia\\BNE\\Projects"
  ],
  "delayMs": 0,
  "maxProjects": 0
}
```

Add one line per office. `maxProjects` of `0` means no limit. A positive number stops after that many newly scanned project folders and leaves later series marked not scanned.

Check the verdict rules without the share:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Scan-ProjectDeploy.ps1 -SelfTest
```

The log path is printed first. On this repository that file is `output\selftest.log`.

## Run

Double-click `Run-Scan.cmd`, or from the script folder:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Scan-ProjectDeploy.ps1
```

Other starts:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Scan-ProjectDeploy.ps1 -Config .\config.json
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Scan-ProjectDeploy.ps1 -Root '\\global\australasia\BNE\Projects'
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Scan-ProjectDeploy.ps1 -DelayMs 50 -MaxProjects 100
```

Results go to `output\<yyyyMMdd-HHmmss>\` next to the script, unless you pass `-OutputDir`. The console prints the log path first, then one line per series: project count, enabled count, and missed count. Stopping the script keeps the report for finished series. Series not reached yet stay marked not scanned.

If a root is missing, or none of the roots can be opened, the script exits with code 2 and writes the reason to the log. A double-clicked `Run-Scan.cmd` pauses on that failure so the window stays open.

## Resume

`-Resume` skips project paths already in `scan.jsonl` and continues in the same folder.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Scan-ProjectDeploy.ps1 -Resume -OutputDir .\output\20261207-120000
```

The output folder must already contain `scan.jsonl`. Starting a new scan into a folder that already has `scan.jsonl` is refused. Pass `-Resume`, or pick a new `-OutputDir`.

## Report

Each series rewrites the summary. Open `report.html` for the static overview. No script is required.

| File | Contents |
| --- | --- |
| `report.html` | Roots, series scanned, series not reached, counts, inconsistencies, missed paths. |
| `series-summary.csv` | One row per series: project count, enabled, partial, not enabled, unreadable. |
| `projects.csv` | One row per project: path, verdict, reason, structure, matched groups. |
| `checks.csv` | One row per check, including checks that did not match. |
| `structure.csv` | One row per permission-level folder. |
| `groups.csv` | Every identity found, the folder it was read from, inheritance, and a short rights label. |
| `missed.csv` | Path, stage (`list_root`, `list_children`, or `get_acl`), and the error. |
| `non-projects.csv` | Folders under a series that are not `xxxxxx-xx` project folders. |
| `scan.jsonl` | Checkpoint. One decision record per project. |
| `scan.log` | Console log for the run. |
| `progress.json` | Series status, including series not scanned yet. |

A SID that does not resolve is stored as the SID.

## Search page

`report.html` is the summary. The search page answers why one directory got its result.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Review-Scan.ps1 -OutputDir .\output\20261207-120000
```

Or `Run-Review.cmd output\20261207-120000`.

The page binds to `127.0.0.1` only and opens a browser. The scan does not have to be running. Nothing is uploaded, and the page does not re-read the file share. If port 8765 is taken, it tries the next ports up to 8784.

- Search by series number, project id, folder name, or path fragment.
- Filter by verdict and by structure class.
- A series shows its project count and enabled count. Choosing it lists the project folders and each verdict.
- Choosing a project shows the verdict, the reason, and every check with expected, actual, and matched or not matched. Rows that decided the verdict are marked.
- Under the checks, each child folder lists the group names read on that folder.

The browser asks the local script for one page of results at a time. It does not load the whole scan at once.

## Assumptions

- Runtime is Windows PowerShell 5.1 or PowerShell 7 on Windows. The self-test can run elsewhere. A real scan cannot.
- Enabled means both `{OU}_{projectId}_R` and `{OU}_{projectId}_RW` on at least one child. Folder naming does not override that.
- The example root is BNE only. Extra offices are extra lines in `config.json`.
- The search page stays on the PC that has the output folder.
