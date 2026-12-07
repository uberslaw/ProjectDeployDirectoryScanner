function Import-ScanFolder {
    param([string]$OutputDir)
    $jsonlPath = Join-Path $OutputDir 'scan.jsonl'
    $doc = Read-ScanDocument -Path $jsonlPath
    $byPath = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($record in $doc.Records) {
        $recordPath = [string](Get-ScanProp -Object $record -Name 'path')
        if (-not [string]::IsNullOrWhiteSpace($recordPath)) { $byPath[$recordPath] = $record }
    }
    return @{
        OutputDir   = $OutputDir
        Records     = $doc.Records
        ByPath      = $byPath
        Misses      = $doc.Misses
        Catalog     = $doc.Catalog
        Completed   = $doc.Completed
        ParseErrors = $doc.ParseErrors
    }
}

function Get-SlimProject {
    param($Record)
    $inconsistencies = Get-ScanProp -Object $Record -Name 'inconsistencies'
    $count = 0
    if (Test-ScanList -Value $inconsistencies) { $count = $inconsistencies.Count }
    return @{
        path                 = [string](Get-ScanProp -Object $Record -Name 'path')
        root                 = [string](Get-ScanProp -Object $Record -Name 'root')
        series               = [string](Get-ScanProp -Object $Record -Name 'series')
        projectId            = [string](Get-ScanProp -Object $Record -Name 'projectId')
        name                 = [string](Get-ScanProp -Object $Record -Name 'name')
        verdict              = [string](Get-ScanProp -Object $Record -Name 'verdict')
        structureClass       = [string](Get-ScanProp -Object $Record -Name 'structureClass')
        reason               = [string](Get-ScanProp -Object $Record -Name 'reason')
        ou                   = [string](Get-ScanProp -Object $Record -Name 'ou')
        inconsistencyCount   = $count
    }
}

function Test-ProjectQueryMatch {
    param($Record, [string]$Query, [string]$Verdict, [string]$Structure, [string]$SeriesName, [string]$Root)
    if (-not [string]::IsNullOrWhiteSpace($Verdict)) {
        if (-not [string]::Equals([string](Get-ScanProp -Object $Record -Name 'verdict'), $Verdict, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    if (-not [string]::IsNullOrWhiteSpace($Structure)) {
        if (-not [string]::Equals([string](Get-ScanProp -Object $Record -Name 'structureClass'), $Structure, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    if (-not [string]::IsNullOrWhiteSpace($SeriesName)) {
        if (-not [string]::Equals([string](Get-ScanProp -Object $Record -Name 'series'), $SeriesName, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    if (-not [string]::IsNullOrWhiteSpace($Root)) {
        if (-not [string]::Equals([string](Get-ScanProp -Object $Record -Name 'root'), $Root, [System.StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    if (-not [string]::IsNullOrWhiteSpace($Query)) {
        $blob = '{0} {1} {2} {3} {4} {5} {6}' -f `
            (Get-ScanProp -Object $Record -Name 'series'), `
            (Get-ScanProp -Object $Record -Name 'projectId'), `
            (Get-ScanProp -Object $Record -Name 'name'), `
            (Get-ScanProp -Object $Record -Name 'path'), `
            (Get-ScanProp -Object $Record -Name 'verdict'), `
            (Get-ScanProp -Object $Record -Name 'reason'), `
            (Get-ScanProp -Object $Record -Name 'structureClass')
        if ($blob.IndexOf($Query, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { return $false }
    }
    return $true
}

function Search-ScanProjects {
    param($Index, [string]$Query, [string]$Verdict, [string]$Structure, [string]$SeriesName, [string]$Root, [int]$Offset, [int]$Limit)
    if ($Limit -le 0) { $Limit = 80 }
    if ($Limit -gt 500) { $Limit = 500 }
    if ($Offset -lt 0) { $Offset = 0 }
    $hits = New-Object System.Collections.Generic.List[object]
    foreach ($record in $Index.Records) {
        if (Test-ProjectQueryMatch -Record $record -Query $Query -Verdict $Verdict -Structure $Structure -SeriesName $SeriesName -Root $Root) {
            [void]$hits.Add($record)
        }
    }
    $page = New-Object System.Collections.Generic.List[object]
    $end = $Offset + $Limit
    if ($end -gt $hits.Count) { $end = $hits.Count }
    for ($i = $Offset; $i -lt $end; $i++) {
        [void]$page.Add((Get-SlimProject -Record $hits[$i]))
    }
    return @{
        total    = $hits.Count
        offset   = $Offset
        limit    = $Limit
        projects = $page
    }
}

function Get-ScanProjectByPath {
    param($Index, [string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    if ($Index.ByPath.ContainsKey($Path)) { return $Index.ByPath[$Path] }
    return $null
}

function Get-ReviewSeries {
    param($Index)
    $rows = @{}
    $catalog = $Index.Catalog
    $folders = $null
    if ($null -ne $catalog) { $folders = Get-ScanProp -Object $catalog -Name 'folders' }
    if ($null -ne $folders) {
        foreach ($folder in (Get-ScanItems $folders)) {
            if ($null -eq $folder) { continue }
            $root = [string](Get-ScanProp -Object $folder -Name 'root')
            $name = [string](Get-ScanProp -Object $folder -Name 'name')
            $key = Get-SeriesKey -Root $root -Name $name
            $numericValue = Get-ScanProp -Object $folder -Name 'numeric'
            $rows[$key] = @{
                root    = $root
                series  = $name
                numeric = [bool]$numericValue
                status  = 'not_scanned'
            }
        }
    }
    foreach ($record in $Index.Records) {
        $root = [string](Get-ScanProp -Object $record -Name 'root')
        $name = [string](Get-ScanProp -Object $record -Name 'series')
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        $key = Get-SeriesKey -Root $root -Name $name
        if (-not $rows.ContainsKey($key)) {
            $rows[$key] = @{
                root    = $root
                series  = $name
                numeric = (Test-NumericSeriesName -Name $name)
                status  = 'scanned'
            }
        }
    }

    $totals = @{ projects = 0; enabled = 0; partial = 0; notEnabled = 0; unreadable = 0; notProject = 0 }
    $counts = @{}
    foreach ($record in $Index.Records) {
        $key = Get-SeriesKey -Root ([string](Get-ScanProp -Object $record -Name 'root')) -Name ([string](Get-ScanProp -Object $record -Name 'series'))
        if (-not $counts.ContainsKey($key)) {
            $counts[$key] = @{ project = 0; enabled = 0; partial = 0; notEnabled = 0; unreadable = 0; notProject = 0 }
        }
        $bucket = $counts[$key]
        $verdict = [string](Get-ScanProp -Object $record -Name 'verdict')
        $typeName = [string](Get-ScanProp -Object $record -Name 'type')
        if ($typeName -eq 'non_project' -or $verdict -eq 'not_a_project') {
            $bucket.notProject++
            $totals.notProject++
            continue
        }
        $bucket.project++
        $totals.projects++
        switch ($verdict) {
            'enabled' { $bucket.enabled++; $totals.enabled++ }
            'partial' { $bucket.partial++; $totals.partial++ }
            'not_enabled' { $bucket.notEnabled++; $totals.notEnabled++ }
            'unreadable' { $bucket.unreadable++; $totals.unreadable++ }
        }
    }

    $list = New-Object System.Collections.Generic.List[object]
    foreach ($key in @($rows.Keys)) {
        $row = $rows[$key]
        $status = 'not_scanned'
        if (-not $row.numeric) { $status = 'skipped_non_numeric' }
        elseif ($Index.Completed.ContainsKey($key)) { $status = 'scanned' }
        $bucket = @{ project = 0; enabled = 0; partial = 0; notEnabled = 0; unreadable = 0; notProject = 0 }
        if ($counts.ContainsKey($key)) { $bucket = $counts[$key] }
        [void]$list.Add(@{
            root        = [string]$row.root
            series      = [string]$row.series
            numeric     = [bool]$row.numeric
            status      = $status
            projectCount = $bucket.project
            enabled     = $bucket.enabled
            partial     = $bucket.partial
            notEnabled  = $bucket.notEnabled
            unreadable  = $bucket.unreadable
            notProject  = $bucket.notProject
        })
    }

    $sorted = New-Object System.Collections.Generic.List[object]
    if ($list.Count -gt 0) {
        $numericRows = New-Object System.Collections.Generic.List[object]
        $otherRows = New-Object System.Collections.Generic.List[object]
        foreach ($row in $list) {
            if ($row.numeric) { [void]$numericRows.Add($row) }
            else { [void]$otherRows.Add($row) }
        }
        if ($numericRows.Count -gt 0) {
            $numericOrdered = @($numericRows | Sort-Object -Property @{ Expression = { Get-SeriesSortKey -Name $_.series }; Descending = $true }, @{ Expression = { $_.root } })
            foreach ($row in $numericOrdered) { if ($null -ne $row) { [void]$sorted.Add($row) } }
        }
        if ($otherRows.Count -gt 0) {
            $otherOrdered = @($otherRows | Sort-Object -Property @{ Expression = { $_.series } }, @{ Expression = { $_.root } })
            foreach ($row in $otherOrdered) { if ($null -ne $row) { [void]$sorted.Add($row) } }
        }
    }

    return @{
        outputDir   = [string]$Index.OutputDir
        parseErrors = [int]$Index.ParseErrors
        totals      = $totals
        series      = $sorted
    }
}

function Get-QueryMap {
    param([string]$RawUrl)
    $map = @{}
    if ([string]::IsNullOrWhiteSpace($RawUrl)) { return $map }
    $mark = $RawUrl.IndexOf('?')
    if ($mark -lt 0 -or $mark -ge ($RawUrl.Length - 1)) { return $map }
    $query = $RawUrl.Substring($mark + 1)
    foreach ($pair in $query.Split('&')) {
        if ([string]::IsNullOrWhiteSpace($pair)) { continue }
        $eq = $pair.IndexOf('=')
        if ($eq -lt 0) {
            $map[[System.Uri]::UnescapeDataString($pair)] = ''
        }
        else {
            $key = [System.Uri]::UnescapeDataString($pair.Substring(0, $eq))
            $value = [System.Uri]::UnescapeDataString($pair.Substring($eq + 1))
            $map[$key] = $value
        }
    }
    return $map
}

function Send-ReviewResponse {
    param($Context, [int]$Status, [string]$ContentType, [string]$Body)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes([string]$Body)
    $Context.Response.StatusCode = $Status
    $Context.Response.ContentType = $ContentType
    $Context.Response.ContentLength64 = $bytes.Length
    $Context.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $Context.Response.OutputStream.Close()
}

function Invoke-ReviewRequest {
    param($Context, $Gate, [string]$Html)
    $path = [string]$Context.Request.Url.AbsolutePath
    if ($path -eq '' -or $path -eq '/') { $path = '/review.html' }
    if ($path -eq '/review.html') {
        Send-ReviewResponse -Context $Context -Status 200 -ContentType 'text/html; charset=utf-8' -Body $Html
        return
    }
    if ($path -eq '/api/health') {
        Send-ReviewResponse -Context $Context -Status 200 -ContentType 'application/json; charset=utf-8' -Body '{"ok":true}'
        return
    }
    if ($path -eq '/api/reload') {
        $Gate.Index = Import-ScanFolder -OutputDir ([string]$Gate.OutputDir)
        Send-ReviewResponse -Context $Context -Status 200 -ContentType 'application/json; charset=utf-8' -Body '{"ok":true}'
        return
    }
    $index = $Gate.Index
    $query = Get-QueryMap -RawUrl ([string]$Context.Request.RawUrl)
    if ($path -eq '/api/series') {
        $payload = Get-ReviewSeries -Index $index
        Send-ReviewResponse -Context $Context -Status 200 -ContentType 'application/json; charset=utf-8' -Body (ConvertTo-ScanJson -Value $payload)
        return
    }
    if ($path -eq '/api/projects') {
        $offset = 0
        $limit = 80
        if ($query.ContainsKey('offset')) { [void][int]::TryParse([string]$query['offset'], [ref]$offset) }
        if ($query.ContainsKey('limit')) { [void][int]::TryParse([string]$query['limit'], [ref]$limit) }
        $payload = Search-ScanProjects -Index $index -Query ([string]$query['q']) -Verdict ([string]$query['verdict']) -Structure ([string]$query['structure']) -SeriesName ([string]$query['series']) -Root ([string]$query['root']) -Offset $offset -Limit $limit
        Send-ReviewResponse -Context $Context -Status 200 -ContentType 'application/json; charset=utf-8' -Body (ConvertTo-ScanJson -Value $payload)
        return
    }
    if ($path -eq '/api/project') {
        $project = Get-ScanProjectByPath -Index $index -Path ([string]$query['path'])
        if ($null -eq $project) {
            Send-ReviewResponse -Context $Context -Status 404 -ContentType 'application/json; charset=utf-8' -Body '{"error":"not found"}'
            return
        }
        Send-ReviewResponse -Context $Context -Status 200 -ContentType 'application/json; charset=utf-8' -Body (ConvertTo-ScanJson -Value $project)
        return
    }
    Send-ReviewResponse -Context $Context -Status 404 -ContentType 'application/json; charset=utf-8' -Body '{"error":"not found"}'
}

function Enter-ReviewLoop {
    param($Listener, $Gate, [string]$Html)
    while (-not $Gate.Stop) {
        $async = $Listener.GetContextAsync()
        while (-not $async.IsCompleted -and -not $Gate.Stop) {
            Start-Sleep -Milliseconds 40
        }
        if ($Gate.Stop) { break }
        try {
            $context = $async.Result
            try {
                Invoke-ReviewRequest -Context $context -Gate $Gate -Html $Html
            }
            catch {
                try {
                    Send-ReviewResponse -Context $context -Status 500 -ContentType 'text/plain; charset=utf-8' -Body $_.Exception.Message
                }
                catch { }
            }
        }
        catch {
            if (-not $Gate.Stop) { $Gate.Error = [string]$_.Exception.Message }
            break
        }
    }
    try { $Listener.Stop() } catch { }
    try { $Listener.Close() } catch { }
}

function Start-ReviewServer {
    param(
        [string]$OutputDir,
        [string]$HtmlPath,
        [int]$Port = 8765,
        [switch]$NoBrowser,
        $Gate
    )
    $jsonlPath = Join-Path $OutputDir 'scan.jsonl'
    if (-not (Test-Path -LiteralPath $jsonlPath)) {
        throw "No scan.jsonl in $OutputDir. Run a scan first, then point the review page at that output folder."
    }
    if ([string]::IsNullOrWhiteSpace($HtmlPath) -or -not (Test-Path -LiteralPath $HtmlPath)) {
        throw "The review page file was not found at $HtmlPath."
    }
    $html = [System.IO.File]::ReadAllText($HtmlPath)
    $listener = $null
    $boundPort = 0
    for ($tryPort = $Port; $tryPort -lt ($Port + 20); $tryPort++) {
        $candidate = New-Object System.Net.HttpListener
        $candidate.Prefixes.Add("http://127.0.0.1:$tryPort/")
        try {
            $candidate.Start()
            $listener = $candidate
            $boundPort = $tryPort
            break
        }
        catch {
            try { $candidate.Close() } catch { }
        }
    }
    if ($null -eq $listener) {
        throw "Could not listen on 127.0.0.1 between port $Port and $($Port + 19)."
    }
    if ($null -eq $Gate) {
        $Gate = [hashtable]::Synchronized(@{ Stop = $false; Error = '' })
    }
    $Gate.OutputDir = $OutputDir
    $Gate.Index = Import-ScanFolder -OutputDir $OutputDir
    $Gate.Port = $boundPort
    $Gate.Ready = $true
    $url = "http://127.0.0.1:$boundPort/"
    Write-ScanLog -Message ("Review page: {0}" -f $url)
    if (-not $NoBrowser) {
        try { Start-Process $url } catch { Write-ScanLog -Message 'Open the review page URL in a browser on this PC.' }
    }
    Enter-ReviewLoop -Listener $listener -Gate $Gate -Html $html
}
