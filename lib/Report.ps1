function ConvertTo-HtmlEncoded {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $encoded = $Text.Replace('&', '&amp;')
    $encoded = $encoded.Replace('<', '&lt;')
    $encoded = $encoded.Replace('>', '&gt;')
    $encoded = $encoded.Replace('"', '&quot;')
    return $encoded
}

function ConvertTo-CsvCell {
    param($Value)
    if ($null -eq $Value) { return '' }
    if ($Value -is [bool]) {
        if ($Value) { return 'true' }
        return 'false'
    }
    if (Test-ScanList -Value $Value) {
        $parts = New-Object System.Collections.Generic.List[string]
        foreach ($item in $Value) {
            if ($null -eq $item) { continue }
            [void]$parts.Add([string]$item)
        }
        $Value = ($parts -join '; ')
    }
    $text = [string]$Value
    $special = $text.IndexOfAny(@([char]',', [char]'"', [char]"`n", [char]"`r"))
    if ($special -ge 0) {
        return '"' + $text.Replace('"', '""') + '"'
    }
    return $text
}

function Write-CsvRows {
    param(
        [string]$Path,
        [string[]]$Headers,
        $Rows
    )
    $utf8 = New-Object System.Text.UTF8Encoding $true
    $writer = New-Object System.IO.StreamWriter($Path, $false, $utf8)
    try {
        [void]$writer.WriteLine(($Headers -join ','))
        foreach ($row in $Rows) {
            $cells = New-Object System.Collections.Generic.List[string]
            foreach ($cell in @($row)) {
                [void]$cells.Add((ConvertTo-CsvCell -Value $cell))
            }
            [void]$writer.WriteLine(($cells -join ','))
        }
    }
    finally {
        $writer.Close()
    }
}

function Get-SeriesKey {
    param([string]$Root, [string]$Name)
    return ('{0}|{1}' -f ([string]$Root).ToLowerInvariant(), ([string]$Name).ToLowerInvariant())
}

function Get-LatestMisses {
    param($Misses, $Records)
    $readablePaths = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($record in (Get-ScanItems $Records)) {
        $verdict = [string](Get-ScanProp -Object $record -Name 'verdict')
        $path = [string](Get-ScanProp -Object $record -Name 'path')
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        if ($verdict -ne 'unreadable' -and $verdict -ne '') {
            $readablePaths[$path] = $true
        }
    }

    $latest = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($miss in (Get-ScanItems $Misses)) {
        $path = [string](Get-ScanProp -Object $miss -Name 'path')
        $stage = [string](Get-ScanProp -Object $miss -Name 'stage')
        if ($readablePaths.ContainsKey($path) -and ($stage -eq 'list_children' -or $stage -eq 'get_acl' -or $stage -eq 'list_projects')) {
            continue
        }
        $key = '{0}|{1}' -f $path, $stage
        $latest[$key] = $miss
    }
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($item in $latest.Values) { [void]$list.Add($item) }
    Out-Single $list
}

function Get-RecordCountMap {
    param($Records)
    $map = @{}
    foreach ($record in (Get-ScanItems $Records)) {
        $key = Get-SeriesKey -Root ([string](Get-ScanProp -Object $record -Name 'root')) -Name ([string](Get-ScanProp -Object $record -Name 'series'))
        if (-not $map.ContainsKey($key)) {
            $map[$key] = @{
                project    = 0
                enabled    = 0
                partial    = 0
                notEnabled = 0
                unreadable = 0
                notProject = 0
            }
        }
        $bucket = $map[$key]
        $typeName = [string](Get-ScanProp -Object $record -Name 'type')
        $verdict = [string](Get-ScanProp -Object $record -Name 'verdict')
        if ($typeName -eq 'non_project' -or $verdict -eq 'not_a_project') {
            $bucket.notProject++
            continue
        }
        $bucket.project++
        switch ($verdict) {
            'enabled' { $bucket.enabled++ }
            'partial' { $bucket.partial++ }
            'not_enabled' { $bucket.notEnabled++ }
            'unreadable' { $bucket.unreadable++ }
        }
    }
    return $map
}

function Write-ScanReport {
    param($State, [string]$OutputDir)
    if (-not (Test-Path -LiteralPath $OutputDir)) {
        New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
    }

    $records = Get-ScanItems $State.Records
    $counts = Get-RecordCountMap -Records $records
    $misses = Get-LatestMisses -Misses $State.Misses -Records $records

    $seriesRows = New-Object System.Collections.Generic.List[object]
    $projectRows = New-Object System.Collections.Generic.List[object]
    $checkRows = New-Object System.Collections.Generic.List[object]
    $structureRows = New-Object System.Collections.Generic.List[object]
    $groupRows = New-Object System.Collections.Generic.List[object]
    $missRows = New-Object System.Collections.Generic.List[object]
    $nonProjectRows = New-Object System.Collections.Generic.List[object]

    foreach ($series in (Get-ScanItems $State.Series)) {
        $key = Get-SeriesKey -Root ([string]$series.Root) -Name ([string]$series.Name)
        $bucket = @{ project = 0; enabled = 0; partial = 0; notEnabled = 0; unreadable = 0; notProject = 0 }
        if ($counts.ContainsKey($key)) { $bucket = $counts[$key] }
        [void]$seriesRows.Add(@(
            [string]$series.Root,
            [string]$series.Name,
            [string]$series.Status,
            $bucket.project,
            $bucket.enabled,
            $bucket.partial,
            $bucket.notEnabled,
            $bucket.unreadable,
            $bucket.notProject
        ))
    }

    foreach ($record in $records) {
        $typeName = [string](Get-ScanProp -Object $record -Name 'type')
        $verdict = [string](Get-ScanProp -Object $record -Name 'verdict')
        if ($typeName -eq 'non_project' -or $verdict -eq 'not_a_project') {
            [void]$nonProjectRows.Add(@(
                (Get-ScanProp -Object $record -Name 'root'),
                (Get-ScanProp -Object $record -Name 'series'),
                (Get-ScanProp -Object $record -Name 'name'),
                (Get-ScanProp -Object $record -Name 'path'),
                (Get-ScanProp -Object $record -Name 'reason')
            ))
            foreach ($check in (Get-ScanItems (Get-ScanProp -Object $record -Name 'checks'))) {
                [void]$checkRows.Add((ConvertTo-CheckRow -Record $record -Check $check))
            }
            continue
        }

        [void]$projectRows.Add(@(
            (Get-ScanProp -Object $record -Name 'root'),
            (Get-ScanProp -Object $record -Name 'series'),
            (Get-ScanProp -Object $record -Name 'projectId'),
            (Get-ScanProp -Object $record -Name 'name'),
            (Get-ScanProp -Object $record -Name 'path'),
            (Get-ScanProp -Object $record -Name 'ou'),
            $verdict,
            (Get-ScanProp -Object $record -Name 'reason'),
            (Get-ScanProp -Object $record -Name 'structureClass'),
            (Get-ScanProp -Object $record -Name 'aclConsistent'),
            (Get-JoinedText -Values (Get-ScanProp -Object $record -Name 'matchedGroups')),
            (Get-JoinedText -Values (Get-ScanProp -Object $record -Name 'inconsistencies'))
        ))

        foreach ($check in (Get-ScanItems (Get-ScanProp -Object $record -Name 'checks'))) {
            [void]$checkRows.Add((ConvertTo-CheckRow -Record $record -Check $check))
        }

        $structureClass = [string](Get-ScanProp -Object $record -Name 'structureClass')
        foreach ($child in (Get-ScanItems (Get-ScanProp -Object $record -Name 'children'))) {
            [void]$structureRows.Add(@(
                (Get-ScanProp -Object $record -Name 'root'),
                (Get-ScanProp -Object $record -Name 'series'),
                (Get-ScanProp -Object $record -Name 'projectId'),
                (Get-ScanProp -Object $record -Name 'path'),
                (Get-ScanProp -Object $child -Name 'name'),
                (Get-ScanProp -Object $child -Name 'path'),
                (Get-ScanProp -Object $child -Name 'isProjectRoot'),
                (Get-ScanProp -Object $child -Name 'aclRead'),
                (Get-ScanProp -Object $child -Name 'aclError'),
                $structureClass
            ))
            foreach ($group in (Get-ScanItems (Get-ScanProp -Object $child -Name 'groups'))) {
                [void]$groupRows.Add(@(
                    (Get-ScanProp -Object $record -Name 'root'),
                    (Get-ScanProp -Object $record -Name 'series'),
                    (Get-ScanProp -Object $record -Name 'projectId'),
                    (Get-ScanProp -Object $record -Name 'path'),
                    (Get-ScanProp -Object $child -Name 'name'),
                    (Get-ScanProp -Object $child -Name 'path'),
                    (Get-ScanProp -Object $group -Name 'identity'),
                    (Get-ScanProp -Object $group -Name 'name'),
                    (Get-ScanProp -Object $group -Name 'inherited'),
                    (Get-ScanProp -Object $group -Name 'rights')
                ))
            }
        }
    }

    foreach ($miss in (Get-ScanItems $misses)) {
        [void]$missRows.Add(@(
            (Get-ScanProp -Object $miss -Name 'root'),
            (Get-ScanProp -Object $miss -Name 'series'),
            (Get-ScanProp -Object $miss -Name 'projectId'),
            (Get-ScanProp -Object $miss -Name 'path'),
            (Get-ScanProp -Object $miss -Name 'stage'),
            (Get-ScanProp -Object $miss -Name 'error'),
            (Get-ScanProp -Object $miss -Name 'scannedAt')
        ))
    }

    Write-CsvRows -Path (Join-Path $OutputDir 'series-summary.csv') -Headers @('root','series','status','projectCount','enabled','partial','notEnabled','unreadable','notProject') -Rows $seriesRows
    Write-CsvRows -Path (Join-Path $OutputDir 'projects.csv') -Headers @('root','series','projectId','name','path','ou','verdict','reason','structureClass','aclConsistent','matchedGroups','inconsistencies') -Rows $projectRows
    Write-CsvRows -Path (Join-Path $OutputDir 'checks.csv') -Headers @('root','series','projectId','path','checkId','label','expected','actual','matched','affectsVerdict','detail') -Rows $checkRows
    Write-CsvRows -Path (Join-Path $OutputDir 'structure.csv') -Headers @('root','series','projectId','projectPath','folderName','folderPath','isProjectRoot','aclRead','aclError','structureClass') -Rows $structureRows
    Write-CsvRows -Path (Join-Path $OutputDir 'groups.csv') -Headers @('root','series','projectId','projectPath','folderName','folderPath','identity','name','inherited','rights') -Rows $groupRows
    Write-CsvRows -Path (Join-Path $OutputDir 'missed.csv') -Headers @('root','series','projectId','path','stage','error','scannedAt') -Rows $missRows
    Write-CsvRows -Path (Join-Path $OutputDir 'non-projects.csv') -Headers @('root','series','name','path','reason') -Rows $nonProjectRows

    $html = New-ScanReportHtml -State $State -Counts $counts -Misses $misses
    $utf8 = New-Object System.Text.UTF8Encoding $true
    [System.IO.File]::WriteAllText((Join-Path $OutputDir 'report.html'), $html, $utf8)

    $progressSeries = New-Object System.Collections.Generic.List[object]
    foreach ($series in (Get-ScanItems $State.Series)) {
        [void]$progressSeries.Add(@{
            root    = [string]$series.Root
            name    = [string]$series.Name
            numeric = [bool]$series.Numeric
            status  = [string]$series.Status
        })
    }
    $progress = @{
        updatedAt    = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        startedAt    = [string]$State.StartedAt
        stoppedEarly = [bool]$State.StoppedEarly
        stopReason   = [string]$State.StopReason
        user         = [string]$State.User
        computer     = [string]$State.Computer
        roots        = (Get-ScanItems $State.Roots)
        series       = $progressSeries
    }
    [System.IO.File]::WriteAllText((Join-Path $OutputDir 'progress.json'), (ConvertTo-ScanJson -Value $progress), (New-Object System.Text.UTF8Encoding $false))
}

function ConvertTo-CheckRow {
    param($Record, $Check)
    $actual = Get-JoinedText -Values (Get-ScanProp -Object $Check -Name 'actual')
    return @(
        (Get-ScanProp -Object $Record -Name 'root'),
        (Get-ScanProp -Object $Record -Name 'series'),
        (Get-ScanProp -Object $Record -Name 'projectId'),
        (Get-ScanProp -Object $Record -Name 'path'),
        (Get-ScanProp -Object $Check -Name 'id'),
        (Get-ScanProp -Object $Check -Name 'label'),
        (Get-ScanProp -Object $Check -Name 'expected'),
        $actual,
        (Get-ScanProp -Object $Check -Name 'matched'),
        (Get-ScanProp -Object $Check -Name 'affectsVerdict'),
        (Get-ScanProp -Object $Check -Name 'detail')
    )
}

function New-ScanReportHtml {
    param($State, $Counts, $Misses)
    $totals = @{ project = 0; enabled = 0; partial = 0; notEnabled = 0; unreadable = 0; notProject = 0 }
    foreach ($bucket in $Counts.Values) {
        $totals.project += $bucket.project
        $totals.enabled += $bucket.enabled
        $totals.partial += $bucket.partial
        $totals.notEnabled += $bucket.notEnabled
        $totals.unreadable += $bucket.unreadable
        $totals.notProject += $bucket.notProject
    }

    $seriesBody = New-Object System.Text.StringBuilder
    $notScanned = New-Object System.Text.StringBuilder
    $notScannedCount = 0
    foreach ($series in (Get-ScanItems $State.Series)) {
        $key = Get-SeriesKey -Root ([string]$series.Root) -Name ([string]$series.Name)
        $bucket = @{ project = 0; enabled = 0; partial = 0; notEnabled = 0; unreadable = 0; notProject = 0 }
        if ($Counts.ContainsKey($key)) { $bucket = $Counts[$key] }
        $status = [string]$series.Status
        [void]$seriesBody.Append('<tr><td>')
        [void]$seriesBody.Append((ConvertTo-HtmlEncoded -Text ([string]$series.Name)))
        [void]$seriesBody.Append('</td><td>')
        [void]$seriesBody.Append((ConvertTo-HtmlEncoded -Text ([string]$series.Root)))
        [void]$seriesBody.Append('</td><td>')
        [void]$seriesBody.Append((ConvertTo-HtmlEncoded -Text $status))
        [void]$seriesBody.Append(('</td><td>{0}</td><td>{1}</td><td>{2}</td><td>{3}</td><td>{4}</td><td>{5}</td></tr>' -f $bucket.project, $bucket.enabled, $bucket.partial, $bucket.notEnabled, $bucket.unreadable, $bucket.notProject))
        if ($status -eq 'not_scanned' -or $status -eq 'in_progress' -or $status -eq 'list_failed' -or $status -eq 'skipped_non_numeric') {
            $notScannedCount++
            [void]$notScanned.Append('<li>')
            [void]$notScanned.Append((ConvertTo-HtmlEncoded -Text ('{0}  {1}  ({2})' -f $series.Name, $series.Root, $status)))
            [void]$notScanned.Append('</li>')
        }
    }

    $inconsistencies = New-Object System.Text.StringBuilder
    $inconsistencyCount = 0
    foreach ($record in (Get-ScanItems $State.Records)) {
        foreach ($item in (Get-ScanItems (Get-ScanProp -Object $record -Name 'inconsistencies'))) {
            if ([string]::IsNullOrWhiteSpace([string]$item)) { continue }
            $inconsistencyCount++
            if ($inconsistencyCount -gt 300) { continue }
            [void]$inconsistencies.Append('<li><strong>')
            [void]$inconsistencies.Append((ConvertTo-HtmlEncoded -Text ([string](Get-ScanProp -Object $record -Name 'projectId'))))
            [void]$inconsistencies.Append('</strong> ')
            [void]$inconsistencies.Append((ConvertTo-HtmlEncoded -Text ([string](Get-ScanProp -Object $record -Name 'series'))))
            [void]$inconsistencies.Append(' - ')
            [void]$inconsistencies.Append((ConvertTo-HtmlEncoded -Text ([string]$item)))
            [void]$inconsistencies.Append('<div class="path">')
            [void]$inconsistencies.Append((ConvertTo-HtmlEncoded -Text ([string](Get-ScanProp -Object $record -Name 'path'))))
            [void]$inconsistencies.Append('</div></li>')
        }
    }

    $missBody = New-Object System.Text.StringBuilder
    $shownMisses = 0
    foreach ($miss in (Get-ScanItems $Misses)) {
        $shownMisses++
        if ($shownMisses -gt 300) { continue }
        [void]$missBody.Append('<tr><td>')
        [void]$missBody.Append((ConvertTo-HtmlEncoded -Text ([string](Get-ScanProp -Object $miss -Name 'stage'))))
        [void]$missBody.Append('</td><td class="path">')
        [void]$missBody.Append((ConvertTo-HtmlEncoded -Text ([string](Get-ScanProp -Object $miss -Name 'path'))))
        [void]$missBody.Append('</td><td>')
        [void]$missBody.Append((ConvertTo-HtmlEncoded -Text ([string](Get-ScanProp -Object $miss -Name 'error'))))
        [void]$missBody.Append('</td></tr>')
    }

    $rootList = New-Object System.Text.StringBuilder
    foreach ($root in (Get-ScanItems $State.Roots)) {
        [void]$rootList.Append('<li>')
        [void]$rootList.Append((ConvertTo-HtmlEncoded -Text ([string]$root)))
        [void]$rootList.Append('</li>')
    }

    $stopNote = ''
    if ($State.StoppedEarly) {
        $stopNote = '<p class="stop">' + (ConvertTo-HtmlEncoded -Text ([string]$State.StopReason)) + '</p>'
    }
    $extraInconsistencies = ''
    if ($inconsistencyCount -gt 300) {
        $extraInconsistencies = '<p>Showing 300 of ' + $inconsistencyCount + '. The full list is in projects.csv.</p>'
    }
    $extraMisses = ''
    if ($shownMisses -gt 300) {
        $extraMisses = '<p>Showing 300 of ' + $shownMisses + '. The full list is in missed.csv.</p>'
    }
    $notScannedHtml = '<p>None.</p>'
    if ($notScannedCount -gt 0) { $notScannedHtml = '<ul>' + $notScanned.ToString() + '</ul>' }
    $inconsistencyHtml = '<p>None.</p>'
    if ($inconsistencyCount -gt 0) { $inconsistencyHtml = '<ul>' + $inconsistencies.ToString() + '</ul>' + $extraInconsistencies }
    $missHtml = '<p>None.</p>'
    if ($shownMisses -gt 0) { $missHtml = '<table><thead><tr><th>Stage</th><th>Path</th><th>Error</th></tr></thead><tbody>' + $missBody.ToString() + '</tbody></table>' + $extraMisses }

    $html = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Project Deploy scan report</title>
<style>
body { margin: 0; font-family: "Segoe UI", Helvetica, Arial, sans-serif; background: #f3efe6; color: #1d1a16; }
header { background: #123c3a; color: #f6f3ec; padding: 28px 36px; }
h1 { margin: 0 0 8px; font-size: 28px; font-weight: 650; }
h2 { margin: 28px 0 10px; font-size: 20px; }
main { padding: 8px 36px 48px; }
.meta { opacity: 0.9; }
.cards { display: flex; flex-wrap: wrap; gap: 12px; margin-top: 18px; }
.card { background: #f6f3ec; color: #1d1a16; min-width: 140px; border-radius: 10px; padding: 12px 14px; }
.card span { display: block; font-size: 26px; font-weight: 700; }
table { width: 100%; border-collapse: collapse; background: white; }
th, td { text-align: left; padding: 8px 10px; border-bottom: 1px solid #e4ddd0; vertical-align: top; }
th { background: #efe7d8; }
.path { font-family: Consolas, "Courier New", monospace; font-size: 12px; word-break: break-all; }
.stop { background: #f4e1c2; border: 1px solid #d7a85a; padding: 10px 12px; border-radius: 8px; }
ul { padding-left: 18px; }
a { color: #0f5c56; }
</style>
</head>
<body>
<header>
<h1>Project Deploy scan</h1>
<div class="meta">Started $($State.StartedAt) by $(ConvertTo-HtmlEncoded -Text ([string]$State.User)) on $(ConvertTo-HtmlEncoded -Text ([string]$State.Computer)). Open the review page to see why one folder received its result.</div>
<div class="cards">
<div class="card"><span>$($totals.project)</span>project folders</div>
<div class="card"><span>$($totals.enabled)</span>enabled</div>
<div class="card"><span>$($totals.partial)</span>partial</div>
<div class="card"><span>$($totals.notEnabled)</span>not enabled</div>
<div class="card"><span>$($totals.unreadable)</span>unreadable</div>
<div class="card"><span>$($totals.notProject)</span>not project folders</div>
</div>
</header>
<main>
$stopNote
<h2>Roots</h2>
<ul>$($rootList.ToString())</ul>
<h2>Not reached, skipped, or failed</h2>
$notScannedHtml
<h2>Series</h2>
<table>
<thead><tr><th>Series</th><th>Root</th><th>Status</th><th>Projects</th><th>Enabled</th><th>Partial</th><th>Not enabled</th><th>Unreadable</th><th>Not a project</th></tr></thead>
<tbody>
$($seriesBody.ToString())
</tbody>
</table>
<h2>Inconsistencies</h2>
$inconsistencyHtml
<h2>Missed paths</h2>
$missHtml
</main>
</body>
</html>
"@
    return $html
}
