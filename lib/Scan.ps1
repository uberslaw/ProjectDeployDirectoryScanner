function Join-ScanPath {
    param([string]$Base, [string]$Child)
    $trim = ([string]$Base).TrimEnd('\', '/')
    $separator = '\'
    if ($trim.Contains('/') -and -not $trim.Contains('\')) { $separator = '/' }
    return ($trim + $separator + $Child)
}

function ConvertTo-RightsLabel {
    param($Rights)
    $text = [string]$Rights
    if ($text -match 'FullControl') { return 'FullControl' }
    if ($text -match 'Modify') { return 'Modify' }
    if ($text -match 'ReadAndExecute' -or $text -match '(^|, )Read(,|$)') { return 'Read' }
    if ($text -match '\bWrite\b') { return 'Write' }
    if ([string]::IsNullOrWhiteSpace($text)) { return '' }
    return $text
}

function Get-FolderAceList {
    param([string]$Path)
    $groups = New-Object System.Collections.Generic.List[object]
    try {
        $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
        $access = $acl.Access
        if ($null -ne $access) {
            foreach ($ace in $access) {
                if ($null -eq $ace) { continue }
                $identity = [string]$ace.IdentityReference
                [void]$groups.Add(@{
                    identity  = $identity
                    name      = (Get-AccountName -Identity $identity)
                    inherited = [bool]$ace.IsInherited
                    rights    = (ConvertTo-RightsLabel -Rights $ace.FileSystemRights)
                })
            }
        }
        return @{ Ok = $true; Error = ''; Groups = $groups }
    }
    catch {
        return @{ Ok = $false; Error = [string]$_.Exception.Message; Groups = $groups }
    }
}

function Get-ImmediateDirectories {
    param([string]$Path)
    $folders = New-Object System.Collections.Generic.List[object]
    try {
        $items = Get-ChildItem -LiteralPath $Path -Force -Directory -ErrorAction Stop
        if ($null -ne $items) {
            foreach ($item in $items) {
                if ($null -ne $item) { [void]$folders.Add($item) }
            }
        }
        return @{ Ok = $true; Error = ''; Folders = $folders }
    }
    catch {
        return @{ Ok = $false; Error = [string]$_.Exception.Message; Folders = $folders }
    }
}

function New-ScanState {
    param($Roots, [string]$UserName, [string]$ComputerName)
    $rootList = New-Object System.Collections.Generic.List[string]
    foreach ($root in (Get-ScanItems $Roots)) {
        if (-not [string]::IsNullOrWhiteSpace([string]$root)) { [void]$rootList.Add([string]$root) }
    }
    return @{
        Roots          = $rootList
        User           = $UserName
        Computer       = $ComputerName
        StartedAt      = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        Series         = (New-Object System.Collections.Generic.List[object])
        Records        = (New-Object System.Collections.Generic.List[object])
        Misses         = (New-Object System.Collections.Generic.List[object])
        KnownPaths     = (New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([System.StringComparer]::OrdinalIgnoreCase))
        Completed      = (New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([System.StringComparer]::OrdinalIgnoreCase))
        StoppedEarly   = $false
        StopReason     = ''
        ScannedThisRun = 0
    }
}

function Add-ScanJsonl {
    param([string]$Path, $Record)
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $line = (ConvertTo-ScanJson -Value $Record) + [Environment]::NewLine
    [System.IO.File]::AppendAllText($Path, $line, $utf8)
}

function New-MissRecord {
    param(
        [string]$Root,
        [string]$Series,
        [string]$ProjectId,
        [string]$Path,
        [string]$Stage,
        [string]$ErrorText
    )
    return @{
        type      = 'miss'
        root      = $Root
        series    = $Series
        projectId = $ProjectId
        path      = $Path
        stage     = $Stage
        error     = $ErrorText
        scannedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    }
}

function Read-ScanDocument {
    param([string]$Path)
    $doc = @{
        Records     = (New-Object System.Collections.Generic.List[object])
        Misses      = (New-Object System.Collections.Generic.List[object])
        Catalog     = $null
        Completed   = (New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([System.StringComparer]::OrdinalIgnoreCase))
        ParseErrors = 0
    }
    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path)) { return $doc }

    $reader = New-Object System.IO.StreamReader($Path, $true)
    $byPath = New-Object 'System.Collections.Generic.Dictionary[string,object]' ([System.StringComparer]::OrdinalIgnoreCase)
    $order = New-Object System.Collections.Generic.List[string]
    try {
        while ($null -ne ($line = $reader.ReadLine())) {
            if ([string]::IsNullOrWhiteSpace($line)) { continue }
            try {
                $row = ConvertFrom-ScanJsonText -Text $line
            }
            catch {
                $doc.ParseErrors++
                continue
            }
            if ($null -eq $row) { continue }
            $typeName = [string](Get-ScanProp -Object $row -Name 'type')
            if ($typeName -eq 'project' -or $typeName -eq 'non_project') {
                $recordPath = [string](Get-ScanProp -Object $row -Name 'path')
                if ([string]::IsNullOrWhiteSpace($recordPath)) { continue }
                if (-not $byPath.ContainsKey($recordPath)) { [void]$order.Add($recordPath) }
                $byPath[$recordPath] = $row
            }
            elseif ($typeName -eq 'miss') {
                [void]$doc.Misses.Add($row)
            }
            elseif ($typeName -eq 'catalog') {
                $doc.Catalog = $row
            }
            elseif ($typeName -eq 'series_complete') {
                $key = Get-SeriesKey -Root ([string](Get-ScanProp -Object $row -Name 'root')) -Name ([string](Get-ScanProp -Object $row -Name 'series'))
                $doc.Completed[$key] = $true
            }
        }
    }
    finally {
        $reader.Dispose()
    }
    foreach ($recordPath in $order) { [void]$doc.Records.Add($byPath[$recordPath]) }
    return $doc
}

function Import-ScanState {
    param($State, [string]$JsonlPath)
    $doc = Read-ScanDocument -Path $JsonlPath
    $State.Records = $doc.Records
    $State.Misses = $doc.Misses
    $State.Completed = $doc.Completed
    $State.KnownPaths = New-Object 'System.Collections.Generic.Dictionary[string,bool]' ([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($record in $State.Records) {
        $recordPath = [string](Get-ScanProp -Object $record -Name 'path')
        if (-not [string]::IsNullOrWhiteSpace($recordPath)) { $State.KnownPaths[$recordPath] = $true }
    }
    return $doc
}

function Get-ListedName {
    param($Folder)
    if ($Folder -is [System.IO.FileSystemInfo]) { return [string]$Folder.Name }
    $name = Get-ScanProp -Object $Folder -Name 'Name'
    if (-not [string]::IsNullOrWhiteSpace([string]$name)) { return [string]$name }
    return [string]$Folder
}

function Get-ListedFullName {
    param($Folder, [string]$Parent, [string]$Name)
    if ($Folder -is [System.IO.FileSystemInfo]) { return [string]$Folder.FullName }
    $full = Get-ScanProp -Object $Folder -Name 'FullName'
    if (-not [string]::IsNullOrWhiteSpace([string]$full)) { return [string]$full }
    return (Join-ScanPath -Base $Parent -Child $Name)
}

function Add-ScanMiss {
    param($State, [string]$JsonlPath, $Miss)
    [void]$State.Misses.Add($Miss)
    Add-ScanJsonl -Path $JsonlPath -Record $Miss
}

function Save-ScanRecord {
    param($State, [string]$JsonlPath, $Record)
    $recordPath = [string](Get-ScanProp -Object $Record -Name 'path')
    [void]$State.Records.Add($Record)
    if (-not [string]::IsNullOrWhiteSpace($recordPath)) { $State.KnownPaths[$recordPath] = $true }
    Add-ScanJsonl -Path $JsonlPath -Record $Record
}

function Get-DecisionChildren {
    param(
        [string]$ProjectPath,
        $DirectoryReader,
        $AclReader,
        [int]$DelayMs,
        $State,
        [string]$JsonlPath,
        [string]$Root,
        [string]$SeriesName,
        [string]$ProjectId
    )
    $listed = & $DirectoryReader $ProjectPath
    $children = New-Object System.Collections.Generic.List[object]
    if (-not $listed.Ok) {
        Add-ScanMiss -State $State -JsonlPath $JsonlPath -Miss (New-MissRecord -Root $Root -Series $SeriesName -ProjectId $ProjectId -Path $ProjectPath -Stage 'list_children' -ErrorText ([string]$listed.Error))
        return @{ ListError = [string]$listed.Error; Children = $children }
    }

    $realFolders = New-Object System.Collections.Generic.List[object]
    if ($null -ne $listed.Folders) {
        foreach ($folder in $listed.Folders) {
            if ($null -ne $folder) { [void]$realFolders.Add($folder) }
        }
    }

    if ($realFolders.Count -eq 0) {
        $child = Read-DecisionChild -FolderName '(project folder)' -FolderPath $ProjectPath -IsProjectRoot $true -AclReader $AclReader -DelayMs $DelayMs -State $State -JsonlPath $JsonlPath -Root $Root -SeriesName $SeriesName -ProjectId $ProjectId
        [void]$children.Add($child)
        return @{ ListError = ''; Children = $children }
    }

    foreach ($folder in $realFolders) {
        $name = Get-ListedName -Folder $folder
        $full = Get-ListedFullName -Folder $folder -Parent $ProjectPath -Name $name
        $child = Read-DecisionChild -FolderName $name -FolderPath $full -IsProjectRoot $false -AclReader $AclReader -DelayMs $DelayMs -State $State -JsonlPath $JsonlPath -Root $Root -SeriesName $SeriesName -ProjectId $ProjectId
        [void]$children.Add($child)
    }
    return @{ ListError = ''; Children = $children }
}

function Read-DecisionChild {
    param(
        [string]$FolderName,
        [string]$FolderPath,
        [bool]$IsProjectRoot,
        $AclReader,
        [int]$DelayMs,
        $State,
        [string]$JsonlPath,
        [string]$Root,
        [string]$SeriesName,
        [string]$ProjectId
    )
    if ($DelayMs -gt 0) { Start-Sleep -Milliseconds $DelayMs }
    $acl = & $AclReader $FolderPath
    $ok = $false
    $errorText = ''
    $groups = New-Object System.Collections.Generic.List[object]
    if ($null -ne $acl) {
        $okValue = Get-ScanProp -Object $acl -Name 'Ok'
        $ok = [bool]$okValue
        $errorText = [string](Get-ScanProp -Object $acl -Name 'Error')
        $rawGroups = Get-ScanProp -Object $acl -Name 'Groups'
        if ($null -ne $rawGroups) {
            foreach ($group in $rawGroups) {
                if ($null -ne $group) { [void]$groups.Add($group) }
            }
        }
    }
    if (-not $ok) {
        Add-ScanMiss -State $State -JsonlPath $JsonlPath -Miss (New-MissRecord -Root $Root -Series $SeriesName -ProjectId $ProjectId -Path $FolderPath -Stage 'get_acl' -ErrorText $errorText)
    }
    return @{
        name          = $FolderName
        path          = $FolderPath
        isProjectRoot = [bool]$IsProjectRoot
        aclRead       = [bool]$ok
        aclError      = $errorText
        groups        = $groups
    }
}

function Write-SeriesScanLine {
    param($State, $SeriesItem, [bool]$ListFailed)
    if ($ListFailed) {
        Write-ScanLog -Message ('Series {0}: 0 projects, 0 enabled, 1 missed' -f $SeriesItem.Name)
        return
    }
    $projectCount = 0
    $enabled = 0
    $missed = 0
    foreach ($record in $State.Records) {
        $sameRoot = [string]::Equals([string](Get-ScanProp -Object $record -Name 'root'), [string]$SeriesItem.Root, [System.StringComparison]::OrdinalIgnoreCase)
        $sameSeries = [string]::Equals([string](Get-ScanProp -Object $record -Name 'series'), [string]$SeriesItem.Name, [System.StringComparison]::OrdinalIgnoreCase)
        if (-not $sameRoot -or -not $sameSeries) { continue }
        $typeName = [string](Get-ScanProp -Object $record -Name 'type')
        if ($typeName -ne 'project') { continue }
        $projectCount++
        $verdict = [string](Get-ScanProp -Object $record -Name 'verdict')
        if ($verdict -eq 'enabled') { $enabled++ }
        if ($verdict -eq 'unreadable') { $missed++ }
    }
    Write-ScanLog -Message ('Series {0}: {1} projects, {2} enabled, {3} missed' -f $SeriesItem.Name, $projectCount, $enabled, $missed)
}

function Invoke-ProjectDeployScan {
    param(
        $State,
        [string]$OutputDir,
        [int]$DelayMs = 0,
        [int]$MaxProjects = 0,
        $DirectoryReader,
        $AclReader
    )
    if ($null -eq $DirectoryReader) {
        $DirectoryReader = { param($Path) Get-ImmediateDirectories -Path $Path }
    }
    if ($null -eq $AclReader) {
        $AclReader = { param($Path) Get-FolderAceList -Path $Path }
    }
    if (-not (Test-Path -LiteralPath $OutputDir)) {
        New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
    }
    $jsonlPath = Join-Path $OutputDir 'scan.jsonl'
    $discovered = New-Object System.Collections.Generic.List[object]
    $rootOrder = 0
    foreach ($root in (Get-ScanItems $State.Roots)) {
        $rootText = [string]$root
        if (-not (Test-Path -LiteralPath $rootText)) {
            Add-ScanMiss -State $State -JsonlPath $jsonlPath -Miss (New-MissRecord -Root $rootText -Series '' -ProjectId '' -Path $rootText -Stage 'list_root' -ErrorText 'The root path does not exist or cannot be opened.')
            Write-ScanLog -Message ("Root not found: {0}" -f $rootText)
            $rootOrder++
            continue
        }
        $listed = & $DirectoryReader $rootText
        if (-not $listed.Ok) {
            Add-ScanMiss -State $State -JsonlPath $jsonlPath -Miss (New-MissRecord -Root $rootText -Series '' -ProjectId '' -Path $rootText -Stage 'list_root' -ErrorText ([string]$listed.Error))
            Write-ScanLog -Message ("Could not list root {0}: {1}" -f $rootText, $listed.Error)
            $rootOrder++
            continue
        }
        foreach ($folder in (Get-ScanItems $listed.Folders)) {
            if ($null -eq $folder) { continue }
            $name = Get-ListedName -Folder $folder
            $numeric = Test-NumericSeriesName -Name $name
            $status = 'skipped_non_numeric'
            if ($numeric) { $status = 'not_scanned' }
            $full = Get-ListedFullName -Folder $folder -Parent $rootText -Name $name
            $key = Get-SeriesKey -Root $rootText -Name $name
            if ($numeric -and $State.Completed.ContainsKey($key)) { $status = 'scanned' }
            [void]$discovered.Add(@{
                Root      = $rootText
                Name      = $name
                Numeric   = [bool]$numeric
                Status    = $status
                RootOrder = $rootOrder
                Path      = $full
            })
            if (-not $numeric) {
                Write-ScanLog -Message ("Skip non-numeric series folder {0} under {1}" -f $name, $rootText)
            }
        }
        $rootOrder++
    }

    $numericItems = New-Object System.Collections.Generic.List[object]
    $otherItems = New-Object System.Collections.Generic.List[object]
    foreach ($item in $discovered) {
        if ($item.Numeric) { [void]$numericItems.Add($item) }
        else { [void]$otherItems.Add($item) }
    }

    $orderedNumeric = New-Object System.Collections.Generic.List[object]
    if ($numericItems.Count -gt 0) {
        $sortedNumeric = @($numericItems | Sort-Object -Property @{ Expression = { Get-SeriesSortKey -Name $_.Name }; Descending = $true }, @{ Expression = { $_.RootOrder }; Descending = $false })
        foreach ($item in $sortedNumeric) {
            if ($null -ne $item) { [void]$orderedNumeric.Add($item) }
        }
    }

    $State.Series = New-Object System.Collections.Generic.List[object]
    foreach ($item in $orderedNumeric) { [void]$State.Series.Add($item) }
    if ($otherItems.Count -gt 0) {
        $sortedOther = @($otherItems | Sort-Object -Property @{ Expression = { $_.Name } }, @{ Expression = { $_.RootOrder } })
        foreach ($item in $sortedOther) {
            if ($null -ne $item) { [void]$State.Series.Add($item) }
        }
    }

    $catalogFolders = New-Object System.Collections.Generic.List[object]
    foreach ($item in $State.Series) {
        [void]$catalogFolders.Add(@{
            root    = [string]$item.Root
            name    = [string]$item.Name
            numeric = [bool]$item.Numeric
        })
    }
    Add-ScanJsonl -Path $jsonlPath -Record @{
        type     = 'catalog'
        scannedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        user     = [string]$State.User
        computer = [string]$State.Computer
        roots    = (Get-ScanItems $State.Roots)
        folders  = $catalogFolders
    }
    Write-ScanReport -State $State -OutputDir $OutputDir

    foreach ($seriesItem in $orderedNumeric) {
        if ($State.StoppedEarly) { break }
        if ($MaxProjects -gt 0 -and $State.ScannedThisRun -ge $MaxProjects) {
            $State.StoppedEarly = $true
            $State.StopReason = "Stopped after $MaxProjects project folders because MaxProjects was set. Series not reached are listed as not scanned."
            break
        }
        $seriesItem.Status = 'in_progress'
        $listed = & $DirectoryReader $seriesItem.Path
        if (-not $listed.Ok) {
            $seriesItem.Status = 'list_failed'
            Add-ScanMiss -State $State -JsonlPath $jsonlPath -Miss (New-MissRecord -Root $seriesItem.Root -Series $seriesItem.Name -ProjectId '' -Path $seriesItem.Path -Stage 'list_projects' -ErrorText ([string]$listed.Error))
            Write-SeriesScanLine -State $State -SeriesItem $seriesItem -ListFailed $true
            Write-ScanReport -State $State -OutputDir $OutputDir
            continue
        }

        $projectEntries = New-Object System.Collections.Generic.List[object]
        $otherEntries = New-Object System.Collections.Generic.List[object]
        foreach ($folder in (Get-ScanItems $listed.Folders)) {
            if ($null -eq $folder) { continue }
            $name = Get-ListedName -Folder $folder
            $full = Get-ListedFullName -Folder $folder -Parent $seriesItem.Path -Name $name
            $projectId = Get-ProjectIdFromName -Name $name
            $entry = @{ Name = $name; Path = $full; ProjectId = $projectId }
            if ([string]::IsNullOrWhiteSpace($projectId)) { [void]$otherEntries.Add($entry) }
            else { [void]$projectEntries.Add($entry) }
        }

        $orderedProjects = New-Object System.Collections.Generic.List[object]
        if ($projectEntries.Count -gt 0) {
            $sortedProjects = @($projectEntries | Sort-Object -Property @{ Expression = { Get-ProjectSortKey -Name $_.Name }; Descending = $true })
            foreach ($entry in $sortedProjects) {
                if ($null -ne $entry) { [void]$orderedProjects.Add($entry) }
            }
        }

        foreach ($entry in $orderedProjects) {
            if ($MaxProjects -gt 0 -and $State.ScannedThisRun -ge $MaxProjects) {
                $State.StoppedEarly = $true
                $State.StopReason = "Stopped after $MaxProjects project folders because MaxProjects was set. Series not reached are listed as not scanned."
                break
            }
            if ($State.KnownPaths.ContainsKey([string]$entry.Path)) {
                Write-ScanLog -Message ("Skip already scanned {0}" -f $entry.Path)
                continue
            }
            $packed = Get-DecisionChildren -ProjectPath $entry.Path -DirectoryReader $DirectoryReader -AclReader $AclReader -DelayMs $DelayMs -State $State -JsonlPath $jsonlPath -Root $seriesItem.Root -SeriesName $seriesItem.Name -ProjectId $entry.ProjectId
            $decision = New-ProjectDecision -Root $seriesItem.Root -Series $seriesItem.Name -FolderName $entry.Name -FolderPath $entry.Path -Ou '' -Children $packed.Children -ListError $packed.ListError
            Save-ScanRecord -State $State -JsonlPath $jsonlPath -Record $decision
            $State.ScannedThisRun++
            Write-ScanLog -Message ("{0}: {1}" -f $entry.Name, $decision.verdict)
        }

        if (-not $State.StoppedEarly) {
            foreach ($entry in $otherEntries) {
                if ($State.KnownPaths.ContainsKey([string]$entry.Path)) { continue }
                $nonProject = New-NonProjectRecord -Root $seriesItem.Root -Series $seriesItem.Name -FolderName $entry.Name -FolderPath $entry.Path
                Save-ScanRecord -State $State -JsonlPath $jsonlPath -Record $nonProject
                Write-ScanLog -Message ("Not a project folder: {0}" -f $entry.Name)
            }
            $seriesItem.Status = 'scanned'
            $seriesKey = Get-SeriesKey -Root $seriesItem.Root -Name $seriesItem.Name
            $State.Completed[$seriesKey] = $true
            Add-ScanJsonl -Path $jsonlPath -Record @{
                type      = 'series_complete'
                root      = [string]$seriesItem.Root
                series    = [string]$seriesItem.Name
                scannedAt = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
            }
        }

        Write-SeriesScanLine -State $State -SeriesItem $seriesItem -ListFailed $false
        Write-ScanReport -State $State -OutputDir $OutputDir
    }

    Write-ScanReport -State $State -OutputDir $OutputDir
}
