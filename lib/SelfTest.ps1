function Assert-ScanTrue {
    param([bool]$Condition, [string]$Message)
    if ($Condition) {
        Write-Host ("PASS: {0}" -f $Message)
    }
    else {
        Write-Host ("FAIL: {0}" -f $Message)
        $script:SelfTestFailures++
    }
}

function Get-DecisionCheck {
    param($Decision, [string]$Id)
    $checks = Get-ScanProp -Object $Decision -Name 'checks'
    $checkItems = Get-ScanItems $checks
    foreach ($check in $checkItems) {
        if ($null -eq $check) { continue }
        if ([string](Get-ScanProp -Object $check -Name 'id') -eq $Id) { return $check }
    }
    return $null
}

function New-TestChild {
    param(
        [string]$Name,
        [string[]]$GroupNames,
        [bool]$AclRead = $true,
        [string]$AclError = ''
    )
    $groups = New-Object System.Collections.Generic.List[object]
    foreach ($groupName in @($GroupNames)) {
        if ([string]::IsNullOrWhiteSpace([string]$groupName)) { continue }
        [void]$groups.Add(@{
            identity  = 'GLOBAL\' + [string]$groupName
            name      = [string]$groupName
            inherited = $true
            rights    = 'Read'
        })
    }
    return @{
        name          = $Name
        path          = 'X\' + $Name
        isProjectRoot = $false
        aclRead       = [bool]$AclRead
        aclError      = $AclError
        groups        = $groups
    }
}

function New-TestChildren {
    param([string[]]$Names, [string[]]$GroupNames, [bool]$AclRead = $true, [string]$AclError = '')
    $children = New-Object System.Collections.Generic.List[object]
    foreach ($name in @($Names)) {
        [void]$children.Add((New-TestChild -Name $name -GroupNames $GroupNames -AclRead $AclRead -AclError $AclError))
    }
    return $children
}

function Invoke-ProjectDeploySelfTest {
    param([string]$ScriptRoot, [string]$LogPath)
    $script:SelfTestFailures = 0
    Start-ScanLog -Path $LogPath
    Write-ScanLog -Message 'Self-test started.'

    Assert-ScanTrue -Condition ((Get-ProjectIdFromName -Name '318401-00 VPP SUBPRECINCT DESIGN') -eq '318401-00') -Message 'Project id parses from a named folder.'
    Assert-ScanTrue -Condition ((Get-ProjectIdFromName -Name '318401-00') -eq '318401-00') -Message 'Project id parses from a bare folder.'
    Assert-ScanTrue -Condition ((Get-ProjectIdFromName -Name '318401-001') -eq '') -Message 'A longer suffix is not a project id.'
    Assert-ScanTrue -Condition ((Get-ProjectIdFromName -Name 'Notes') -eq '') -Message 'A plain folder name is not a project id.'
    Assert-ScanTrue -Condition ((Get-OfficeCodeFromRoot -Root '\\global\australasia\BNE\Projects') -eq 'BNE') -Message 'Office code comes from the folder above Projects.'
    Assert-ScanTrue -Condition ((Get-OfficeCodeFromRoot -Root '//global/australasia/BNE/Projects') -eq 'BNE') -Message 'Office code parses from forward slashes.'

    $sorted = Sort-NumericSeriesDescending -Names @('20', '100', '3', '318000', '317000')
    $sortedText = @($sorted) -join ','
    Assert-ScanTrue -Condition ($sortedText -eq '318000,317000,100,20,3') -Message 'Series numbers sort from highest to lowest.'
    $one = Sort-NumericSeriesDescending -Names @('42')
    Assert-ScanTrue -Condition ($null -ne $one -and -not ($one -is [string]) -and [string]$one[0] -eq '42') -Message 'A single series name stays a list.'
    Assert-ScanTrue -Condition ((ConvertTo-RightsLabel -Rights 'Modify, Synchronize') -eq 'Modify') -Message 'Modify rights keep a short label.'
    Assert-ScanTrue -Condition ((Join-ScanPath -Base '\\global\australasia\BNE\Projects' -Child '318000') -eq '\\global\australasia\BNE\Projects\318000') -Message 'UNC paths join with backslashes.'

    $screenshotChildren = New-TestChildren -Names @('1.Management', '2.Work', '5.Sites') -GroupNames @('BNE_318401-00_R', 'BNE_318401-00_RW', 'GLO PDE Job Access')
    $screenshot = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 VPP SUBPRECINCT DESIGN' -FolderPath '\\global\australasia\BNE\Projects\318000\318401-00 VPP SUBPRECINCT DESIGN' -Ou 'BNE' -Children $screenshotChildren -ListError ''
    Assert-ScanTrue -Condition ($screenshot.verdict -eq 'enabled') -Message 'Screenshot groups produce enabled.'
    Assert-ScanTrue -Condition ($screenshot.reason -eq 'Both BNE_318401-00_R and BNE_318401-00_RW were found.') -Message 'Enabled reason names both groups.'
    $requiredIds = @('project_name', 'office_code', 'list_children', 'acl_coverage', 'group_R', 'group_RW', 'groups_on_every_child', 'foreign_deploy_group', 'legacy_group', 'glo_pde_job_access', 'folder_shape', 'acl:1.Management', 'acl:2.Work', 'acl:5.Sites')
    foreach ($checkId in $requiredIds) {
        Assert-ScanTrue -Condition ($null -ne (Get-DecisionCheck -Decision $screenshot -Id $checkId)) -Message ("Screenshot record has check {0}." -f $checkId)
    }
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $screenshot -Id 'group_R').matched -eq $true) -Message 'Read group matched on the screenshot case.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $screenshot -Id 'group_RW').matched -eq $true) -Message 'Modify group matched on the screenshot case.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $screenshot -Id 'legacy_group').matched -eq $false) -Message 'An enabled project still records the missing legacy group.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $screenshot -Id 'folder_shape').matched -eq $true) -Message 'Numbered folders match the layout check.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $screenshot -Id 'glo_pde_job_access').matched -eq $true) -Message 'Global PDE group is recorded and does not decide the result.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $screenshot -Id 'glo_pde_job_access').affectsVerdict -eq $false) -Message 'Global PDE group does not affect the verdict.'

    $legacyChildren = New-TestChildren -Names @('Management', 'Record Copy', 'Settings', 'Work') -GroupNames @('BNE_318401-00')
    $legacy = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 Legacy' -FolderPath '\\x\318401-00 Legacy' -Ou 'BNE' -Children $legacyChildren -ListError ''
    Assert-ScanTrue -Condition ($legacy.verdict -eq 'not_enabled') -Message 'Legacy group without _R or _RW is not enabled.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $legacy -Id 'legacy_group').matched -eq $true) -Message 'A not-enabled project still records the legacy group that was found.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $legacy -Id 'group_R').matched -eq $false) -Message 'Missing read group is a failed check.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $legacy -Id 'folder_shape').matched -eq $false) -Message 'Legacy folder names do not match the numbered layout.'
    Assert-ScanTrue -Condition ($legacy.structureClass -eq 'legacy') -Message 'Management, Record Copy, Settings, and Work classify as legacy.'

    $partialChildren = New-TestChildren -Names @('1.Management', '2.Work') -GroupNames @('BNE_318401-00_R')
    $partial = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 Partial' -FolderPath '\\x\318401-00 Partial' -Ou 'BNE' -Children $partialChildren -ListError ''
    Assert-ScanTrue -Condition ($partial.verdict -eq 'partial') -Message 'Only the read group is partial.'
    Assert-ScanTrue -Condition ($partial.reason -like '*BNE_318401-00_RW was not found*') -Message 'Partial reason names the missing modify group.'

    $mixedAcl = New-Object System.Collections.Generic.List[object]
    [void]$mixedAcl.Add((New-TestChild -Name '2.Work' -GroupNames @('BNE_318401-00_R', 'BNE_318401-00_RW')))
    [void]$mixedAcl.Add((New-TestChild -Name '1.Management' -GroupNames @()))
    $some = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 Some' -FolderPath '\\x\318401-00 Some' -Ou 'BNE' -Children $mixedAcl -ListError ''
    Assert-ScanTrue -Condition ($some.verdict -eq 'enabled') -Message 'Groups on one child are enough to enable.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $some -Id 'groups_on_every_child').matched -eq $false) -Message 'Groups missing from a child are recorded.'
    Assert-ScanTrue -Condition (((Get-ScanItems $some.inconsistencies) -join ' ') -like '*not on every child*') -Message 'Inconsistent ACLs are called out.'

    $unlisted = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 Hidden' -FolderPath '\\x\318401-00 Hidden' -Ou 'BNE' -Children @() -ListError 'Access to the path is denied.'
    Assert-ScanTrue -Condition ($unlisted.verdict -eq 'unreadable') -Message 'A failed folder listing is unreadable.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $unlisted -Id 'list_children').matched -eq $false) -Message 'The failed listing is a failed check.'

    $noAcl = New-TestChildren -Names @('1.Management', '2.Work') -GroupNames @() -AclRead $false -AclError 'Access is denied.'
    $noAclDecision = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 NoAcl' -FolderPath '\\x\318401-00 NoAcl' -Ou 'BNE' -Children $noAcl -ListError ''
    Assert-ScanTrue -Condition ($noAclDecision.verdict -eq 'unreadable') -Message 'Every failed ACL is unreadable.'

    $oneAcl = New-Object System.Collections.Generic.List[object]
    [void]$oneAcl.Add((New-TestChild -Name '2.Work' -GroupNames @('BNE_318401-00_R', 'BNE_318401-00_RW')))
    [void]$oneAcl.Add((New-TestChild -Name '1.Management' -GroupNames @() -AclRead $false -AclError 'Access is denied.'))
    $oneAclDecision = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 OneAcl' -FolderPath '\\x\318401-00 OneAcl' -Ou 'BNE' -Children $oneAcl -ListError ''
    Assert-ScanTrue -Condition ($oneAclDecision.verdict -eq 'enabled') -Message 'One readable ACL can still enable the project.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $oneAclDecision -Id 'acl:1.Management').matched -eq $false) -Message 'The unreadable child is still logged.'

    $foreignChildren = New-TestChildren -Names @('2.Work') -GroupNames @('SYD_318401-00_RW', 'BNE_999999-00_R')
    $foreign = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 Foreign' -FolderPath '\\x\318401-00 Foreign' -Ou 'BNE' -Children $foreignChildren -ListError ''
    Assert-ScanTrue -Condition ($foreign.verdict -eq 'not_enabled') -Message 'Another office or project id does not enable this folder.'
    Assert-ScanTrue -Condition ((Get-DecisionCheck -Decision $foreign -Id 'foreign_deploy_group').matched -eq $false) -Message 'Foreign deploy groups are a failed check.'

    $caseChildren = New-TestChildren -Names @('2.Work') -GroupNames @('bne_318401-00_r', 'bne_318401-00_rw')
    $caseDecision = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 Case' -FolderPath '\\x\318401-00 Case' -Ou 'BNE' -Children $caseChildren -ListError ''
    Assert-ScanTrue -Condition ($caseDecision.verdict -eq 'enabled') -Message 'Group names match regardless of case.'

    $legacyShape = New-TestChildren -Names @('Management', 'Work') -GroupNames @('BNE_318401-00_R', 'BNE_318401-00_RW')
    $legacyEnabled = New-ProjectDecision -Root '\\global\australasia\BNE\Projects' -Series '318000' -FolderName '318401-00 OldShape' -FolderPath '\\x\318401-00 OldShape' -Ou 'BNE' -Children $legacyShape -ListError ''
    Assert-ScanTrue -Condition ($legacyEnabled.verdict -eq 'enabled' -and (Get-DecisionCheck -Decision $legacyEnabled -Id 'folder_shape').matched -eq $false) -Message 'Legacy folder names do not override a positive group result.'

    $round = ConvertFrom-ScanJsonText -Text (ConvertTo-ScanJson -Value $caseDecision)
    $roundCheck = Get-DecisionCheck -Decision $round -Id 'group_R'
    $roundActual = Get-ScanProp -Object $roundCheck -Name 'actual'
    Assert-ScanTrue -Condition ((Test-ScanList -Value (Get-ScanProp -Object $round -Name 'checks')) -and (Test-ScanList -Value $roundActual) -and ((Get-ScanCount $roundActual) -eq 1)) -Message 'One matched folder stays a list after JSON is saved and read.'

    $fake = [pscustomobject]@{
        checks   = [pscustomobject]@{ id = 'group_R'; matched = $true; actual = '2.Work'; affectsVerdict = $true }
        children = [pscustomobject]@{ name = '2.Work'; groups = [pscustomobject]@{ name = 'BNE_1' } }
    }
    $plain = ConvertTo-PlainData -Node $fake
    Assert-ScanTrue -Condition ((Test-ScanList -Value $plain['checks']) -and ($plain['checks'].Count -eq 1) -and (Test-ScanList -Value $plain['checks'][0]['actual'])) -Message 'A single check and a single folder name survive the Windows PowerShell array unwrap.'

    $configRaw = [System.IO.File]::ReadAllText((Join-Path $ScriptRoot 'config.example.json'))
    $config = ConvertFrom-ScanJsonText -Text $configRaw
    $configRoots = Get-ConfiguredRoots -ConfigObject $config -RootArgument @()
    Assert-ScanTrue -Condition ((Get-ScanCount $configRoots) -eq 1 -and [string](Get-ScanItems $configRoots)[0] -eq '\\global\australasia\BNE\Projects') -Message 'Example config points at the BNE Projects root.'
    $oneMiss = Get-LatestMisses -Misses @(@{ path = 'X'; stage = 'get_acl'; error = 'denied' }) -Records @()
    Assert-ScanTrue -Condition ((Get-ScanCount $oneMiss) -eq 1 -and -not ($oneMiss -is [string])) -Message 'A single missed path stays a list.'

    $temp = Join-Path ([System.IO.Path]::GetTempPath()) ('pde-scan-' + [guid]::NewGuid().ToString('n'))
    $out = Join-Path $temp 'out'
    $limitedOut = Join-Path $temp 'limited'
    try {
        $root = Join-Path (Join-Path $temp 'BNE') 'Projects'
        $seriesHigh = Join-Path $root '318000'
        $seriesLow = Join-Path $root '317000'
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $seriesHigh '318401-00 Demo') '1.Management') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $seriesHigh '318401-00 Demo') '2.Work') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $seriesHigh '318300-00 Legacy') 'Management') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $seriesHigh '318300-00 Legacy') 'Work') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $seriesHigh 'Notes') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $seriesHigh '318100-00 Denied') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path (Join-Path $seriesLow '317200-01 Partial') '1.Management') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $root 'Archive') -Force | Out-Null

        $directoryReader = {
            param($Path)
            if ([string]$Path -match '318100-00 Denied$') {
                return @{ Ok = $false; Error = 'Access to the path is denied.'; Folders = (New-Object System.Collections.Generic.List[object]) }
            }
            return (Get-ImmediateDirectories -Path $Path)
        }
        $aclReader = {
            param($Path)
            $groups = New-Object System.Collections.Generic.List[object]
            $text = [string]$Path
            $names = @()
            if ($text -match '318401-00') { $names = @('BNE_318401-00_R', 'BNE_318401-00_RW', 'GLO PDE Job Access') }
            elseif ($text -match '318500-00') { $names = @('BNE_318500-00_R', 'BNE_318500-00_RW') }
            elseif ($text -match '318300-00') { $names = @('BNE_318300-00') }
            elseif ($text -match '317200-01') { $names = @('BNE_317200-01_R') }
            foreach ($groupName in @($names)) {
                if ([string]::IsNullOrWhiteSpace([string]$groupName)) { continue }
                [void]$groups.Add(@{ identity = 'GLOBAL\' + [string]$groupName; name = [string]$groupName; inherited = $true; rights = 'Modify' })
            }
            return @{ Ok = $true; Error = ''; Groups = $groups }
        }

        $missingRoot = Join-Path $temp 'missing-root'
        $state = New-ScanState -Roots @($root, $missingRoot) -UserName 'tester' -ComputerName 'testpc'
        Invoke-ProjectDeployScan -State $state -OutputDir $out -DirectoryReader $directoryReader -AclReader $aclReader
        $logText = [System.IO.File]::ReadAllText($LogPath)
        $highAt = $logText.IndexOf('Series 318000:')
        $lowAt = $logText.IndexOf('Series 317000:')
        $firstProject = $logText.IndexOf('318401-00 Demo: enabled')
        $secondProject = $logText.IndexOf('318300-00 Legacy: not_enabled')
        $thirdProject = $logText.IndexOf('318100-00 Denied: unreadable')
        Assert-ScanTrue -Condition ($highAt -ge 0 -and $lowAt -gt $highAt) -Message 'The higher series is scanned before the lower series.'
        Assert-ScanTrue -Condition ($firstProject -ge 0 -and $secondProject -gt $firstProject -and $thirdProject -gt $secondProject) -Message 'Project folders in a series run from the highest id downward.'

        $byId = @{}
        foreach ($record in $state.Records) {
            $id = [string](Get-ScanProp -Object $record -Name 'projectId')
            if (-not [string]::IsNullOrWhiteSpace($id)) { $byId[$id] = $record }
        }
        Assert-ScanTrue -Condition ($byId['318401-00'].verdict -eq 'enabled') -Message 'The walked screenshot-style folder is enabled.'
        Assert-ScanTrue -Condition ($byId['318300-00'].verdict -eq 'not_enabled') -Message 'The walked legacy folder is not enabled.'
        Assert-ScanTrue -Condition ($byId['317200-01'].verdict -eq 'partial') -Message 'The walked read-only group folder is partial.'
        Assert-ScanTrue -Condition ($byId['318100-00'].verdict -eq 'unreadable') -Message 'The walked denied folder is unreadable.'

        $summary = [System.IO.File]::ReadAllText((Join-Path $out 'series-summary.csv'))
        $projectsCsv = [System.IO.File]::ReadAllText((Join-Path $out 'projects.csv'))
        $checksCsv = [System.IO.File]::ReadAllText((Join-Path $out 'checks.csv'))
        $structureCsv = [System.IO.File]::ReadAllText((Join-Path $out 'structure.csv'))
        $groupsCsv = [System.IO.File]::ReadAllText((Join-Path $out 'groups.csv'))
        $missedCsv = [System.IO.File]::ReadAllText((Join-Path $out 'missed.csv'))
        $nonProjectCsv = [System.IO.File]::ReadAllText((Join-Path $out 'non-projects.csv'))
        $report = [System.IO.File]::ReadAllText((Join-Path $out 'report.html'))
        Assert-ScanTrue -Condition ($summary.Contains('318000') -and $summary.Contains('skipped_non_numeric') -and $summary.Contains('Archive')) -Message 'Series summary lists counts and the skipped non-numeric folder.'
        Assert-ScanTrue -Condition ($projectsCsv.Contains('318401-00') -and $projectsCsv.Contains('enabled')) -Message 'Projects CSV records the verdict and reason inputs.'
        Assert-ScanTrue -Condition ($checksCsv.Contains('legacy_group') -and $checksCsv.Contains('No legacy-style group was found.')) -Message 'Checks CSV keeps a negative result for an enabled project.'
        Assert-ScanTrue -Condition ($structureCsv.Contains('1.Management') -and $structureCsv.Contains('Management')) -Message 'Structure CSV records the permission-level folders.'
        Assert-ScanTrue -Condition ($groupsCsv.Contains('BNE_318401-00_RW')) -Message 'Group CSV saves the modify group name.'
        Assert-ScanTrue -Condition ($missedCsv.Contains('list_children') -and $missedCsv.Contains('list_root')) -Message 'Missed CSV records the denied folder and the missing root.'
        Assert-ScanTrue -Condition ($nonProjectCsv.Contains('Notes')) -Message 'Folders that are not project ids are listed.'
        Assert-ScanTrue -Condition ($report.Contains('318000') -and $report.Contains('Archive')) -Message 'HTML report shows what was scanned and what was skipped.'

        New-Item -ItemType Directory -Path (Join-Path (Join-Path $seriesHigh '318500-00 New') '1.Management') -Force | Out-Null
        $resume = New-ScanState -Roots @($root) -UserName 'tester' -ComputerName 'testpc'
        Import-ScanState -State $resume -JsonlPath (Join-Path $out 'scan.jsonl') | Out-Null
        Invoke-ProjectDeployScan -State $resume -OutputDir $out -DirectoryReader $directoryReader -AclReader $aclReader
        $seen401 = 0
        $seen500 = 0
        foreach ($record in $resume.Records) {
            $id = [string](Get-ScanProp -Object $record -Name 'projectId')
            if ($id -eq '318401-00') { $seen401++ }
            if ($id -eq '318500-00' -and [string](Get-ScanProp -Object $record -Name 'verdict') -eq 'enabled') { $seen500++ }
        }
        $resumeLog = [System.IO.File]::ReadAllText($LogPath)
        Assert-ScanTrue -Condition ($seen401 -eq 1 -and $seen500 -eq 1 -and $resumeLog.Contains('Skip already scanned')) -Message 'Resume skips finished folders and scans a new one.'

        $limited = New-ScanState -Roots @($root) -UserName 'tester' -ComputerName 'testpc'
        Invoke-ProjectDeployScan -State $limited -OutputDir $limitedOut -MaxProjects 1 -DirectoryReader $directoryReader -AclReader $aclReader
        $leftBehind = $false
        foreach ($series in $limited.Series) {
            if ([string]$series.Name -eq '317000' -and [string]$series.Status -eq 'not_scanned') { $leftBehind = $true }
        }
        $limitedReport = [System.IO.File]::ReadAllText((Join-Path $limitedOut 'report.html'))
        Assert-ScanTrue -Condition ($limited.ScannedThisRun -eq 1 -and $limited.StoppedEarly -and $leftBehind -and $limitedReport.Contains('not_scanned')) -Message 'A limited run leaves later series marked not scanned.'

        $index = Import-ScanFolder -OutputDir $out
        $found = Search-ScanProjects -Index $index -Query '318401-00' -Verdict 'enabled' -Structure 'numbered' -SeriesName '318000' -Root '' -Offset 0 -Limit 20
        Assert-ScanTrue -Condition ($found.total -ge 1) -Message 'Search finds the enabled project.'
        $full = Get-ScanProjectByPath -Index $index -Path ([string]$found.projects[0].path)
        $sawMatch = $false
        $sawMiss = $false
        foreach ($check in (Get-ScanItems (Get-ScanProp -Object $full -Name 'checks'))) {
            $matched = Get-ScanProp -Object $check -Name 'matched'
            if ($matched) { $sawMatch = $true } else { $sawMiss = $true }
        }
        Assert-ScanTrue -Condition ($sawMatch -and $sawMiss) -Message 'The decision record contains both a matched and an unmatched check.'

        $seriesView = Get-ReviewSeries -Index $index
        Assert-ScanTrue -Condition ([string]$seriesView.series[0].series -eq '318000') -Message 'The review series list starts at the highest number.'

        $gate = [hashtable]::Synchronized(@{ Stop = $false; Ready = $false; Error = ''; Port = 0; OutputDir = $out; Index = $null })
        $serverScript = {
            param($Root, $Output, $ServerGate)
            $ErrorActionPreference = 'Stop'
            Set-StrictMode -Version 2.0
            . (Join-Path $Root 'lib/Json.ps1')
            . (Join-Path $Root 'lib/Classify.ps1')
            . (Join-Path $Root 'lib/Log.ps1')
            . (Join-Path $Root 'lib/Report.ps1')
            . (Join-Path $Root 'lib/Scan.ps1')
            . (Join-Path $Root 'lib/Review.ps1')
            try {
                Start-ReviewServer -OutputDir $Output -HtmlPath (Join-Path $Root 'review/review.html') -Port 8891 -NoBrowser -Gate $ServerGate
            }
            catch {
                $ServerGate.Error = [string]$_.Exception.Message
            }
        }
        $runspace = [runspacefactory]::CreateRunspace()
        $runspace.Open()
        $worker = [powershell]::Create()
        $worker.Runspace = $runspace
        [void]$worker.AddScript($serverScript).AddArgument($ScriptRoot).AddArgument($out).AddArgument($gate)
        $handle = $worker.BeginInvoke()
        $deadline = (Get-Date).AddSeconds(20)
        while (-not $gate.Ready -and [string]::IsNullOrWhiteSpace([string]$gate.Error) -and (Get-Date) -lt $deadline) {
            Start-Sleep -Milliseconds 50
        }
        $httpOk = $false
        $httpDetail = [string]$gate.Error
        if ($gate.Ready) {
            try {
                $page = Invoke-WebRequest -Uri ("http://127.0.0.1:{0}/" -f $gate.Port) -UseBasicParsing
                $encoded = [System.Uri]::EscapeDataString([string]$found.projects[0].path)
                $body = Invoke-WebRequest -Uri ("http://127.0.0.1:{0}/api/project?path={1}" -f $gate.Port, $encoded) -UseBasicParsing
                $search = Invoke-WebRequest -Uri ("http://127.0.0.1:{0}/api/projects?q=318401-00" -f $gate.Port) -UseBasicParsing
                $httpOk = $page.Content.Contains('id="search"') -and $page.Content.Contains('id="decision"') -and $body.Content.Contains('"matched":true') -and $body.Content.Contains('"matched":false') -and $search.Content.Contains('318401-00')
                if (-not $httpOk) { $httpDetail = 'The review response did not contain the search page and both check results.' }
            }
            catch {
                $httpDetail = [string]$_.Exception.Message
            }
        }
        $gate.Stop = $true
        if (-not $handle.AsyncWaitHandle.WaitOne(8000)) {
            $httpOk = $false
            $httpDetail = 'The review server did not stop.'
        }
        else {
            try { $worker.EndInvoke($handle) } catch { }
        }
        $worker.Dispose()
        $runspace.Close()
        Assert-ScanTrue -Condition $httpOk -Message ("Review page search returns the decision. {0}" -f $httpDetail)
    }
    finally {
        if (Test-Path -LiteralPath $temp) {
            Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
        }
    }

    if ($script:SelfTestFailures -gt 0) {
        Write-ScanLog -Message ("Self-test failed: {0}" -f $script:SelfTestFailures)
        return 1
    }
    Write-ScanLog -Message 'Self-test passed.'
    return 0
}
