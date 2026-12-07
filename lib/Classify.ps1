# Pure Project Deploy rules. No file shares, no ACLs, no network.
# The scanner hands this function folder names and the identities it already read.

$script:LegacyFolderNames = @{
    'management'  = $true
    'record copy' = $true
    'settings'    = $true
    'work'        = $true
}

function Get-ProjectIdFromName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return '' }
    if ($Name -match '^(?<id>\d{6}-\d{2})(?:\s|$)') {
        return [string]$Matches['id']
    }
    return ''
}

function Get-OfficeCodeFromRoot {
    param([string]$Root)
    if ([string]::IsNullOrWhiteSpace($Root)) { return '' }
    $parts = @($Root.TrimEnd('\', '/') -split '[\\/]' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    for ($i = $parts.Count - 1; $i -ge 0; $i--) {
        if ([string]::Equals([string]$parts[$i], 'Projects', [System.StringComparison]::OrdinalIgnoreCase)) {
            if ($i -gt 0) { return [string]$parts[$i - 1] }
            return ''
        }
    }
    if ($parts.Count -ge 2) { return [string]$parts[$parts.Count - 2] }
    return ''
}

function Test-NumericSeriesName {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $false }
    return ($Name -match '^\d+$')
}

function Get-SeriesSortText {
    param([string]$Name)
    $stripped = ([string]$Name).TrimStart('0')
    if ([string]::IsNullOrEmpty($stripped)) { return '0' }
    return $stripped
}

function Get-SeriesSortKey {
    param([string]$Name)
    $text = Get-SeriesSortText -Name $Name
    return ('{0:D6}:{1}' -f $text.Length, $text)
}

function Sort-NumericSeriesDescending {
    param([string[]]$Names)
    $items = New-Object System.Collections.Generic.List[string]
    foreach ($name in @($Names)) {
        if (-not [string]::IsNullOrWhiteSpace($name)) { [void]$items.Add([string]$name) }
    }
    if ($items.Count -eq 0) {
        Out-Single (New-Object System.Collections.Generic.List[string])
        return
    }
    $sorted = @($items | Sort-Object -Property @{ Expression = { Get-SeriesSortKey -Name $_ }; Descending = $true })
    $result = New-Object System.Collections.Generic.List[string]
    foreach ($name in $sorted) {
        if (-not [string]::IsNullOrWhiteSpace([string]$name)) { [void]$result.Add([string]$name) }
    }
    Out-Single $result
}

function Get-ProjectSortKey {
    param([string]$Name)
    $id = Get-ProjectIdFromName -Name $Name
    if ([string]::IsNullOrWhiteSpace($id)) { return [int64]0 }
    $parts = $id.Split('-')
    return (([int64]$parts[0] * 100) + [int64]$parts[1])
}

function Get-NormalizedFolderLabel {
    param([string]$Name)
    $text = ([string]$Name).Trim().ToLowerInvariant()
    return ([regex]::Replace($text, '\s+', ' '))
}

function Get-StructureClass {
    param($Names)
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($name in @( $Names )) {
        if ([string]::IsNullOrWhiteSpace([string]$name)) { continue }
        [void]$list.Add([string]$name)
    }
    if ($list.Count -eq 0) { return 'empty' }

    $numbered = 0
    $legacy = 0
    foreach ($name in $list) {
        if ($name -match '^\d+\.') { $numbered++ }
        $label = Get-NormalizedFolderLabel -Name $name
        if ($script:LegacyFolderNames.ContainsKey($label)) { $legacy++ }
    }
    if ($numbered -eq $list.Count) { return 'numbered' }
    if ($legacy -eq $list.Count) { return 'legacy' }
    if ($numbered -gt 0) { return 'mixed' }
    return 'other'
}

function Get-AccountName {
    param([string]$Identity)
    if ([string]::IsNullOrWhiteSpace($Identity)) { return '' }
    $trimmed = $Identity.Trim()
    $slash = $trimmed.LastIndexOf('\')
    if ($slash -ge 0 -and $slash -lt ($trimmed.Length - 1)) {
        return $trimmed.Substring($slash + 1).Trim()
    }
    return $trimmed
}

function Get-DeployGroupMatch {
    param([string]$Name)
    if ([string]::IsNullOrWhiteSpace($Name)) { return $null }
    if ($Name -match '^(?<ou>[A-Za-z0-9]+)_(?<id>\d{6}-\d{2})_(?<access>RW|R)$') {
        return @{
            ou     = [string]$Matches['ou']
            id     = [string]$Matches['id']
            access = ([string]$Matches['access']).ToUpperInvariant()
        }
    }
    return $null
}

function Test-SameText {
    param([string]$Left, [string]$Right)
    return [string]::Equals([string]$Left, [string]$Right, [System.StringComparison]::OrdinalIgnoreCase)
}

function Test-LegacyGroupName {
    param([string]$Name, [string]$ProjectId)
    if ([string]::IsNullOrWhiteSpace($Name) -or [string]::IsNullOrWhiteSpace($ProjectId)) { return $false }
    if ($Name -match '_(RW|R)$') { return $false }
    if ($Name.IndexOf($ProjectId, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    $compact = $ProjectId.Replace('-', '')
    if (-not [string]::IsNullOrWhiteSpace($compact) -and $Name.IndexOf($compact, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { return $true }
    return $false
}

function Test-GloPdeGroupName {
    param([string]$Name)
    return (Test-SameText -Left ([string]$Name).Trim() -Right 'GLO PDE Job Access')
}

function New-Check {
    param(
        [string]$Id,
        [string]$Label,
        [string]$Expected,
        $Actual,
        [bool]$Matched,
        [bool]$AffectsVerdict,
        [string]$Detail
    )
    return @{
        id             = $Id
        label          = $Label
        expected       = [string]$Expected
        actual         = (New-ScanStringList -Values $Actual)
        matched        = [bool]$Matched
        affectsVerdict = [bool]$AffectsVerdict
        detail         = [string]$Detail
    }
}

function Add-UniqueText {
    param($List, $Seen, [string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return }
    $key = $Value.ToLowerInvariant()
    if ($Seen.ContainsKey($key)) { return }
    $Seen[$key] = $true
    [void]$List.Add($Value)
}

function Get-JoinedText {
    param($Values)
    $list = New-ScanStringList -Values $Values
    if ($list.Count -eq 0) { return '' }
    return ($list -join '; ')
}

function New-ChildCopy {
    param($Child)
    $groups = New-Object System.Collections.Generic.List[object]
    $rawGroups = Get-ScanItems (Get-ScanProp -Object $Child -Name 'groups')
    foreach ($group in $rawGroups) {
        if ($null -eq $group) { continue }
        $identity = [string](Get-ScanProp -Object $group -Name 'identity')
        $name = [string](Get-ScanProp -Object $group -Name 'name')
        if ([string]::IsNullOrWhiteSpace($name)) { $name = Get-AccountName -Identity $identity }
        $inheritedValue = Get-ScanProp -Object $group -Name 'inherited'
        [void]$groups.Add(@{
            identity  = $identity
            name      = $name
            inherited = [bool]$inheritedValue
            rights    = [string](Get-ScanProp -Object $group -Name 'rights')
        })
    }
    $aclReadValue = Get-ScanProp -Object $Child -Name 'aclRead'
    $isRootValue = Get-ScanProp -Object $Child -Name 'isProjectRoot'
    return @{
        name          = [string](Get-ScanProp -Object $Child -Name 'name')
        path          = [string](Get-ScanProp -Object $Child -Name 'path')
        isProjectRoot = [bool]$isRootValue
        aclRead       = [bool]$aclReadValue
        aclError      = [string](Get-ScanProp -Object $Child -Name 'aclError')
        groups        = $groups
    }
}

function New-NonProjectRecord {
    param(
        [string]$Root,
        [string]$Series,
        [string]$FolderName,
        [string]$FolderPath
    )
    $checks = New-Object System.Collections.Generic.List[object]
    [void]$checks.Add((New-Check -Id 'project_name' -Label 'Folder name is a project id' -Expected 'Name starts with ######-##' -Actual @($FolderName) -Matched $false -AffectsVerdict $true -Detail 'The folder name does not start with a project id in the form ######-##, so it is not counted as a project folder.'))
    return @{
        type            = 'non_project'
        root            = $Root
        series          = $Series
        projectId       = ''
        name            = $FolderName
        path            = $FolderPath
        ou              = (Get-OfficeCodeFromRoot -Root $Root)
        verdict         = 'not_a_project'
        reason          = 'The folder name does not start with a project id in the form ######-##.'
        structureClass  = ''
        aclConsistent   = $false
        scannedAt       = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        checks          = $checks
        children        = (New-Object System.Collections.Generic.List[object])
        inconsistencies = (New-Object System.Collections.Generic.List[string])
        matchedGroups   = (New-Object System.Collections.Generic.List[string])
    }
}

function New-ProjectDecision {
    param(
        [string]$Root,
        [string]$Series,
        [string]$FolderName,
        [string]$FolderPath,
        [string]$Ou,
        $Children,
        [string]$ListError
    )

    $projectId = Get-ProjectIdFromName -Name $FolderName
    if ([string]::IsNullOrWhiteSpace($projectId)) {
        return (New-NonProjectRecord -Root $Root -Series $Series -FolderName $FolderName -FolderPath $FolderPath)
    }

    if ([string]::IsNullOrWhiteSpace($Ou)) {
        $Ou = Get-OfficeCodeFromRoot -Root $Root
    }

    $childCopies = New-Object System.Collections.Generic.List[object]
    $childItems = Get-ScanItems $Children
    foreach ($child in $childItems) {
        if ($null -eq $child) { continue }
        [void]$childCopies.Add((New-ChildCopy -Child $child))
    }

    $structureNames = New-Object System.Collections.Generic.List[string]
    $projectRootOnly = $true
    $realChildCount = 0
    foreach ($child in $childCopies) {
        if (-not $child.isProjectRoot) {
            $projectRootOnly = $false
            $realChildCount++
            [void]$structureNames.Add([string]$child.name)
        }
    }
    if ($realChildCount -eq 0) { $projectRootOnly = ($childCopies.Count -gt 0) }
    $listOkEarly = [string]::IsNullOrWhiteSpace($ListError)
    if (-not $listOkEarly) {
        $structureClass = 'unknown'
    }
    else {
        $structureClass = Get-StructureClass -Names $structureNames
    }

    $expectedR = ''
    $expectedRw = ''
    if (-not [string]::IsNullOrWhiteSpace($Ou)) {
        $expectedR = '{0}_{1}_R' -f $Ou, $projectId
        $expectedRw = '{0}_{1}_RW' -f $Ou, $projectId
    }

    $ownRFolders = New-Object System.Collections.Generic.List[string]
    $ownRwFolders = New-Object System.Collections.Generic.List[string]
    $ownRSeen = @{}
    $ownRwSeen = @{}
    $foreign = New-Object System.Collections.Generic.List[string]
    $foreignSeen = @{}
    $legacy = New-Object System.Collections.Generic.List[string]
    $legacySeen = @{}
    $gloFolders = New-Object System.Collections.Generic.List[string]
    $gloSeen = @{}

    $readableCount = 0
    $failedAcl = New-Object System.Collections.Generic.List[string]
    foreach ($child in $childCopies) {
        if ($child.aclRead) {
            $readableCount++
        }
        else {
            $message = [string]$child.name
            if (-not [string]::IsNullOrWhiteSpace([string]$child.aclError)) {
                $message = '{0} ({1})' -f $child.name, $child.aclError
            }
            [void]$failedAcl.Add($message)
        }
        if (-not $child.aclRead) { continue }
        foreach ($group in $child.groups) {
            $name = Get-AccountName -Identity ([string]$group.name)
            if ([string]::IsNullOrWhiteSpace($name)) { $name = Get-AccountName -Identity ([string]$group.identity) }
            if ([string]::IsNullOrWhiteSpace($name)) { continue }
            $deploy = Get-DeployGroupMatch -Name $name
            if ($null -ne $deploy) {
                $sameOffice = Test-SameText -Left $deploy.ou -Right $Ou
                $sameProject = Test-SameText -Left $deploy.id -Right $projectId
                if ($sameOffice -and $sameProject -and $deploy.access -eq 'R') {
                    Add-UniqueText -List $ownRFolders -Seen $ownRSeen -Value $child.name
                }
                elseif ($sameOffice -and $sameProject -and $deploy.access -eq 'RW') {
                    Add-UniqueText -List $ownRwFolders -Seen $ownRwSeen -Value $child.name
                }
                else {
                    Add-UniqueText -List $foreign -Seen $foreignSeen -Value ('{0} on {1}' -f $name, $child.name)
                }
                continue
            }
            if (Test-GloPdeGroupName -Name $name) {
                Add-UniqueText -List $gloFolders -Seen $gloSeen -Value $child.name
                continue
            }
            if (Test-LegacyGroupName -Name $name -ProjectId $projectId) {
                Add-UniqueText -List $legacy -Seen $legacySeen -Value $name
            }
        }
    }

    $listOk = [string]::IsNullOrWhiteSpace($ListError)
    $aclOk = $listOk -and ($readableCount -gt 0)
    $officeOk = -not [string]::IsNullOrWhiteSpace($Ou)
    $hasR = $ownRFolders.Count -gt 0
    $hasRw = $ownRwFolders.Count -gt 0

    $verdict = 'not_enabled'
    $reason = 'Neither {0} nor {1} was found.' -f $expectedR, $expectedRw
    if (-not $listOk) {
        $verdict = 'unreadable'
        $reason = 'The child folders could not be listed: {0}' -f $ListError
    }
    elseif (-not $aclOk) {
        $verdict = 'unreadable'
        $reason = 'Every folder ACL could not be read, so Project Deploy groups could not be confirmed.'
    }
    elseif (-not $officeOk) {
        $verdict = 'unreadable'
        $reason = 'The office code could not be read from the Projects path, so the expected group names could not be built.'
    }
    elseif ($hasR -and $hasRw) {
        $verdict = 'enabled'
        $reason = 'Both {0} and {1} were found.' -f $expectedR, $expectedRw
    }
    elseif ($hasR -or $hasRw) {
        $verdict = 'partial'
        if ($hasR) {
            $reason = 'Only {0} was found. {1} was not found.' -f $expectedR, $expectedRw
        }
        else {
            $reason = 'Only {0} was found. {1} was not found.' -f $expectedRw, $expectedR
        }
    }
    else {
        if ([string]::IsNullOrWhiteSpace($expectedR)) {
            $reason = 'Neither read nor modify Project Deploy group was found.'
        }
    }

    $childTotal = $childCopies.Count
    $evaluated = $listOk -and $aclOk -and $officeOk

    $checks = New-Object System.Collections.Generic.List[object]
    [void]$checks.Add((New-Check -Id 'project_name' -Label 'Folder name is a project id' -Expected 'Name starts with ######-##' -Actual @($projectId) -Matched $true -AffectsVerdict $false -Detail ('Parsed project id {0} from {1}.' -f $projectId, $FolderName)))

    $officeActual = @()
    if ($officeOk) { $officeActual = @($Ou) }
    $officeDetail = 'Office code {0} comes from the folder above Projects.' -f $Ou
    if (-not $officeOk) { $officeDetail = 'No office-code folder was found above Projects, so group names like BNE_######-##_R cannot be built.' }
    [void]$checks.Add((New-Check -Id 'office_code' -Label 'Office code parsed from the path' -Expected 'Folder immediately above Projects' -Actual $officeActual -Matched $officeOk -AffectsVerdict $true -Detail $officeDetail))

    $listActual = @()
    $listDetail = 'Child folders were listed.'
    if ($listOk -and $realChildCount -eq 0) { $listDetail = 'The project folder has no subfolders. The ACL is read on the project folder itself.' }
    if (-not $listOk) {
        $listActual = @($ListError)
        $listDetail = 'The directory listing failed.'
    }
    elseif ($realChildCount -gt 0) {
        $listActual = $structureNames
    }
    [void]$checks.Add((New-Check -Id 'list_children' -Label 'Child folders could be listed' -Expected 'A directory listing of the project folder' -Actual $listActual -Matched $listOk -AffectsVerdict $true -Detail $listDetail))

    $coverageDetail = 'At least one ACL was read.'
    if (-not $listOk) { $coverageDetail = 'Not evaluated because the child folders could not be listed.' }
    elseif ($readableCount -eq 0) { $coverageDetail = 'No folder ACL could be read.' }
    elseif ($failedAcl.Count -gt 0) { $coverageDetail = 'Some child ACLs could not be read: ' + (Get-JoinedText -Values $failedAcl) }
    [void]$checks.Add((New-Check -Id 'acl_coverage' -Label 'At least one ACL could be read' -Expected 'One or more readable access control lists' -Actual @("$readableCount of $childTotal readable") -Matched $aclOk -AffectsVerdict $true -Detail $coverageDetail))

    foreach ($child in $childCopies) {
        $aclId = 'acl:' + [string]$child.name
        $aclDetail = 'The access control list was read.'
        $aclActual = @('read')
        if (-not $child.aclRead) {
            $aclDetail = [string]$child.aclError
            if ([string]::IsNullOrWhiteSpace($aclDetail)) { $aclDetail = 'The access control list could not be read.' }
            $aclActual = @($aclDetail)
        }
        [void]$checks.Add((New-Check -Id $aclId -Label ('ACL readable on {0}' -f $child.name) -Expected 'Access control list' -Actual $aclActual -Matched ([bool]$child.aclRead) -AffectsVerdict $false -Detail $aclDetail))
    }

    $rDetail = Get-GroupPresenceDetail -Folders $ownRFolders -ChildCount $childTotal -ProjectRootOnly $projectRootOnly -Expected $expectedR -Evaluated $evaluated -ListOk $listOk
    $rwDetail = Get-GroupPresenceDetail -Folders $ownRwFolders -ChildCount $childTotal -ProjectRootOnly $projectRootOnly -Expected $expectedRw -Evaluated $evaluated -ListOk $listOk
    [void]$checks.Add((New-Check -Id 'group_R' -Label 'Read group for this project' -Expected $expectedR -Actual $ownRFolders -Matched $hasR -AffectsVerdict $true -Detail $rDetail))
    [void]$checks.Add((New-Check -Id 'group_RW' -Label 'Modify group for this project' -Expected $expectedRw -Actual $ownRwFolders -Matched $hasRw -AffectsVerdict $true -Detail $rwDetail))

    $everyActual = New-Object System.Collections.Generic.List[string]
    $everyMatched = $false
    if ($evaluated -and $childTotal -gt 0) {
        $everyMatched = $true
        foreach ($child in $childCopies) {
            if (-not $child.aclRead) {
                $everyMatched = $false
                [void]$everyActual.Add(('{0} (ACL not read)' -f $child.name))
                continue
            }
            $childHasR = $ownRSeen.ContainsKey($child.name.ToLowerInvariant())
            $childHasRw = $ownRwSeen.ContainsKey($child.name.ToLowerInvariant())
            if (-not $childHasR -or -not $childHasRw) {
                $everyMatched = $false
                $missing = New-Object System.Collections.Generic.List[string]
                if (-not $childHasR) { [void]$missing.Add($expectedR) }
                if (-not $childHasRw) { [void]$missing.Add($expectedRw) }
                [void]$everyActual.Add(('{0} (missing {1})' -f $child.name, ($missing -join ', ')))
            }
        }
    }
    $everyDetail = 'Both groups are on every child folder.'
    if ($projectRootOnly -and $everyMatched) { $everyDetail = 'Both groups are on the project folder.' }
    if (-not $everyMatched) {
        if ($everyActual.Count -eq 0) { $everyDetail = 'The groups could not be confirmed on every child folder.' }
        else { $everyDetail = 'Not on every child folder: ' + (Get-JoinedText -Values $everyActual) }
    }
    [void]$checks.Add((New-Check -Id 'groups_on_every_child' -Label 'Read and modify groups are on every child folder' -Expected ('{0} and {1} on every child folder' -f $expectedR, $expectedRw) -Actual $everyActual -Matched $everyMatched -AffectsVerdict $false -Detail $everyDetail))

    $foreignMatched = ($foreign.Count -eq 0)
    $foreignDetail = 'No Project Deploy group for a different office or project was found.'
    if (-not $foreignMatched) { $foreignDetail = 'These groups do not count as this project being enabled: ' + (Get-JoinedText -Values $foreign) }
    [void]$checks.Add((New-Check -Id 'foreign_deploy_group' -Label 'Deploy-style groups for a different office or project' -Expected 'none' -Actual $foreign -Matched $foreignMatched -AffectsVerdict $false -Detail $foreignDetail))

    $compact = $projectId.Replace('-', '')
    $legacyExpected = 'A group containing {0} or {1} that does not end in _R or _RW' -f $projectId, $compact
    $legacyMatched = ($legacy.Count -gt 0)
    $legacyDetail = 'No legacy-style group was found.'
    if ($legacyMatched) { $legacyDetail = 'Legacy-style group names: ' + (Get-JoinedText -Values $legacy) }
    [void]$checks.Add((New-Check -Id 'legacy_group' -Label 'Legacy-style group for this project' -Expected $legacyExpected -Actual $legacy -Matched $legacyMatched -AffectsVerdict $false -Detail $legacyDetail))

    $gloMatched = ($gloFolders.Count -gt 0)
    $gloDetail = 'GLO PDE Job Access was not found. This group does not decide the verdict.'
    if ($gloMatched) { $gloDetail = 'GLO PDE Job Access is present. This group does not decide the verdict.' }
    [void]$checks.Add((New-Check -Id 'glo_pde_job_access' -Label 'Global PDE job access group' -Expected 'GLO PDE Job Access' -Actual $gloFolders -Matched $gloMatched -AffectsVerdict $false -Detail $gloDetail))

    $shapeMatched = ($structureClass -eq 'numbered')
    $shapeDetail = 'Classified as {0}.' -f $structureClass
    if ($structureClass -eq 'unknown') { $shapeDetail = 'Not classified because the child folders could not be listed.' }
    if ($structureClass -eq 'empty') { $shapeDetail = 'Classified as empty. The project folder has no subfolders.' }
    if ($structureClass -eq 'legacy') { $shapeDetail = 'Classified as legacy. The only folder names are Management, Record Copy, Settings, and Work.' }
    if ($structureClass -eq 'numbered') { $shapeDetail = 'Classified as numbered. Every subfolder name starts with a number and a dot.' }
    if ($structureClass -eq 'mixed') { $shapeDetail = 'Classified as mixed. Numbered folder names sit beside unnumbered ones.' }
    if ($structureClass -eq 'other') { $shapeDetail = 'Classified as other. The folder names are not the numbered layout and are not only the legacy set.' }
    [void]$checks.Add((New-Check -Id 'folder_shape' -Label 'Folder names use the numbered Project Deploy layout' -Expected 'Numbered names such as 1.Management and 2.Work' -Actual $structureNames -Matched $shapeMatched -AffectsVerdict $false -Detail $shapeDetail))

    $inconsistencies = New-Object System.Collections.Generic.List[string]
    if ($verdict -eq 'enabled' -and $structureClass -eq 'legacy') {
        [void]$inconsistencies.Add('Groups say enabled, but the folders use the legacy names.')
    }
    if ($structureClass -eq 'numbered' -and ($verdict -eq 'not_enabled' -or $verdict -eq 'partial')) {
        [void]$inconsistencies.Add('Folders are numbered, but the Project Deploy groups are missing or incomplete.')
    }
    if (-not $everyMatched -and ($verdict -eq 'enabled' -or $verdict -eq 'partial')) {
        [void]$inconsistencies.Add('The Project Deploy groups are not on every child folder.')
    }
    if ($foreign.Count -gt 0) {
        [void]$inconsistencies.Add('A group name belongs to a different project or office.')
    }

    $matchedGroups = New-Object System.Collections.Generic.List[string]
    if ($hasR) { [void]$matchedGroups.Add($expectedR) }
    if ($hasRw) { [void]$matchedGroups.Add($expectedRw) }

    $aclConsistent = [bool]($everyMatched -and $listOk -and $failedAcl.Count -eq 0 -and $childTotal -gt 0)

    return @{
        type            = 'project'
        root            = $Root
        series          = $Series
        projectId       = $projectId
        name            = $FolderName
        path            = $FolderPath
        ou              = $Ou
        verdict         = $verdict
        reason          = $reason
        structureClass  = $structureClass
        aclConsistent   = $aclConsistent
        scannedAt       = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        checks          = $checks
        children        = $childCopies
        inconsistencies = $inconsistencies
        matchedGroups   = $matchedGroups
    }
}

function Get-GroupPresenceDetail {
    param(
        $Folders,
        [int]$ChildCount,
        [bool]$ProjectRootOnly,
        [string]$Expected,
        [bool]$Evaluated,
        [bool]$ListOk
    )
    if (-not $ListOk) { return 'Not evaluated because the child folders could not be listed.' }
    if (-not $Evaluated) {
        if ([string]::IsNullOrWhiteSpace($Expected)) { return 'Not evaluated because the expected group name could not be built.' }
        return 'Not evaluated because no folder ACL could be read.'
    }
    $found = Get-ScanItems $Folders
    if ($found.Count -eq 0) { return ('Not found on any child folder. Expected {0}.' -f $Expected) }
    if ($ProjectRootOnly) { return ('Present on the project folder. There are no subfolders. Expected {0}.' -f $Expected) }
    if ($found.Count -eq $ChildCount) { return ('Present on all {0} child folders.' -f $ChildCount) }
    return ('Present on {0} of {1} child folders: {2}.' -f $found.Count, $ChildCount, (($found) -join '; '))
}
