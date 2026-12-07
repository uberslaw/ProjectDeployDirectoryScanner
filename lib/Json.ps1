# JSON helpers that keep one-element arrays intact.
# Windows PowerShell 5.1 ConvertTo-Json / ConvertFrom-Json unwrap a one-element array,
# which would turn a single matched folder into a string and hide it from the review page.

$script:ScanForceArray = @{
    actual          = $true
    checks          = $true
    children        = $true
    groups          = $true
    inconsistencies = $true
    roots           = $true
    folders         = $true
    matchedGroups   = $true
    projects        = $true
    series          = $false
}

function ConvertTo-JsonEscaped {
    param([string]$Text)
    if ($null -eq $Text) { return '' }
    $builder = New-Object System.Text.StringBuilder
    foreach ($ch in $Text.ToCharArray()) {
        $code = [int]$ch
        switch ($code) {
            34 { [void]$builder.Append('\"'); continue }
            92 { [void]$builder.Append('\\'); continue }
            8  { [void]$builder.Append('\b'); continue }
            12 { [void]$builder.Append('\f'); continue }
            10 { [void]$builder.Append('\n'); continue }
            13 { [void]$builder.Append('\r'); continue }
            9  { [void]$builder.Append('\t'); continue }
            default {
                if ($code -lt 32) {
                    [void]$builder.Append('\u')
                    [void]$builder.Append(('{0:x4}' -f $code))
                }
                else {
                    [void]$builder.Append($ch)
                }
            }
        }
    }
    return $builder.ToString()
}

function ConvertTo-ScanJson {
    param($Value)
    return (ConvertTo-ScanJsonValue -Value $Value)
}

function ConvertTo-ScanJsonValue {
    param($Value)
    if ($null -eq $Value) { return 'null' }

    if ($Value -is [bool]) {
        if ($Value) { return 'true' }
        return 'false'
    }

    if ($Value -is [byte] -or $Value -is [int16] -or $Value -is [int32] -or $Value -is [int64] -or $Value -is [decimal] -or $Value -is [double] -or $Value -is [single]) {
        return [string]::Format([System.Globalization.CultureInfo]::InvariantCulture, '{0}', $Value)
    }

    if ($Value -is [string]) {
        return '"' + (ConvertTo-JsonEscaped -Text $Value) + '"'
    }

    if ($Value -is [datetime]) {
        return '"' + $Value.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') + '"'
    }

    if ($Value -is [System.Collections.IDictionary]) {
        $parts = New-Object System.Collections.Generic.List[string]
        foreach ($key in @($Value.Keys)) {
            $encodedKey = ConvertTo-ScanJsonValue -Value ([string]$key)
            $encodedValue = ConvertTo-ScanJsonValue -Value $Value[$key]
            [void]$parts.Add($encodedKey + ':' + $encodedValue)
        }
        return '{' + ($parts -join ',') + '}'
    }

    if (Test-ScanList -Value $Value) {
        $parts = New-Object System.Collections.Generic.List[string]
        foreach ($item in $Value) {
            [void]$parts.Add((ConvertTo-ScanJsonValue -Value $item))
        }
        return '[' + ($parts -join ',') + ']'
    }

    $props = @($Value.PSObject.Properties)
    if ($props.Count -gt 0) {
        $parts = New-Object System.Collections.Generic.List[string]
        foreach ($prop in $props) {
            $encodedKey = ConvertTo-ScanJsonValue -Value $prop.Name
            $encodedValue = ConvertTo-ScanJsonValue -Value $prop.Value
            [void]$parts.Add($encodedKey + ':' + $encodedValue)
        }
        return '{' + ($parts -join ',') + '}'
    }

    return (ConvertTo-ScanJsonValue -Value ([string]$Value))
}

function Test-ScanList {
    param($Value)
    if ($null -eq $Value) { return $false }
    if ($Value -is [string]) { return $false }
    if ($Value -is [System.Array]) { return $true }
    if ($Value -is [System.Collections.IList]) { return $true }
    return $false
}

function Get-ScanItems {
    param($Value)
    $items = New-Object System.Collections.Generic.List[object]
    if ($null -eq $Value) {
        Out-Single $items
        return
    }
    $customObject = $false
    foreach ($typeName in @($Value.PSObject.TypeNames)) {
        if ($typeName -eq 'System.Management.Automation.PSCustomObject') { $customObject = $true }
    }
    if (($Value -is [string]) -or ($Value -is [System.Collections.IDictionary]) -or $customObject) {
        [void]$items.Add($Value)
        Out-Single $items
        return
    }
    if ((Test-ScanList -Value $Value) -or ($Value -is [System.Collections.IEnumerable])) {
        foreach ($item in $Value) {
            if ($null -ne $item) { [void]$items.Add($item) }
        }
        Out-Single $items
        return
    }
    [void]$items.Add($Value)
    Out-Single $items
}

function Get-ScanCount {
    param($Value)
    if ($null -eq $Value) { return 0 }
    if ($Value -is [string]) { return 1 }
    if (Test-ScanList -Value $Value) { return [int]$Value.Count }
    if ($Value -is [System.Collections.IDictionary]) { return 1 }
    return 1
}

function Get-ScanProp {
    param($Object, [string]$Name)
    if ($null -eq $Object) { return $null }
    $value = $null
    $found = $false
    if ($Object -is [System.Collections.IDictionary]) {
        if ($Object.Contains($Name)) {
            $value = $Object[$Name]
            $found = $true
        }
    }
    else {
        $prop = $Object.PSObject.Properties[$Name]
        if ($null -ne $prop) {
            $value = $prop.Value
            $found = $true
        }
    }
    if (-not $found -or $null -eq $value) { return $null }
    # A bare return enumerates a one-item list into that item.
    Write-Output -NoEnumerate -InputObject $value
}

function ConvertTo-PlainData {
    param($Node)
    return (ConvertTo-PlainDataNode -Node $Node -ForceArray $false)
}

function ConvertTo-PlainDataNode {
    param($Node, [bool]$ForceArray)
    if ($null -eq $Node) {
        if ($ForceArray) {
            Out-Single (New-Object System.Collections.Generic.List[object])
            return
        }
        return $null
    }

    if ($Node -is [datetime]) {
        return $Node.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    }

    if ($Node -is [string] -or $Node -is [bool] -or $Node -is [byte] -or $Node -is [int16] -or $Node -is [int32] -or $Node -is [int64] -or $Node -is [decimal] -or $Node -is [double] -or $Node -is [single]) {
        if ($ForceArray -and $Node -is [string]) {
            $wrapped = New-Object System.Collections.Generic.List[object]
            [void]$wrapped.Add($Node)
            Out-Single $wrapped
            return
        }
        return $Node
    }

    if (Test-ScanList -Value $Node) {
        $items = New-Object System.Collections.Generic.List[object]
        foreach ($item in $Node) {
            [void]$items.Add((ConvertTo-PlainDataNode -Node $item -ForceArray $false))
        }
        Out-Single $items
        return
    }

    if ($Node -is [System.Collections.IDictionary]) {
        $mapped = [ordered]@{}
        foreach ($key in @($Node.Keys)) {
            $name = [string]$key
            $childForce = $script:ScanForceArray.ContainsKey($name) -and $script:ScanForceArray[$name]
            $mapped[$name] = ConvertTo-PlainDataNode -Node $Node[$key] -ForceArray $childForce
        }
        if ($ForceArray) {
            $wrapped = New-Object System.Collections.Generic.List[object]
            [void]$wrapped.Add($mapped)
            Out-Single $wrapped
            return
        }
        return $mapped
    }

    $props = @($Node.PSObject.Properties)
    if ($props.Count -gt 0) {
        $mapped = [ordered]@{}
        foreach ($prop in $props) {
            $childForce = $script:ScanForceArray.ContainsKey($prop.Name) -and $script:ScanForceArray[$prop.Name]
            $mapped[$prop.Name] = ConvertTo-PlainDataNode -Node $prop.Value -ForceArray $childForce
        }
        if ($ForceArray) {
            $wrapped = New-Object System.Collections.Generic.List[object]
            [void]$wrapped.Add($mapped)
            Out-Single $wrapped
            return
        }
        return $mapped
    }

    if ($ForceArray) {
        $wrapped = New-Object System.Collections.Generic.List[object]
        [void]$wrapped.Add($Node)
        Out-Single $wrapped
        return
    }
    return $Node
}

function ConvertFrom-ScanJsonText {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        $node = ConvertFrom-Json -InputObject $Text -Depth 32
    }
    else {
        $node = ConvertFrom-Json -InputObject $Text
    }
    return (ConvertTo-PlainData -Node $node)
}

function Out-Single {
    param($Value)
    Write-Output -NoEnumerate $Value
}

function New-ScanStringList {
    param($Values)
    $list = New-Object System.Collections.Generic.List[string]
    if ($null -eq $Values) {
        Out-Single $list
        return
    }
    if ($Values -is [string]) {
        if ($Values -ne '') { [void]$list.Add($Values) }
        Out-Single $list
        return
    }
    foreach ($item in $Values) {
        if ($null -eq $item) { continue }
        $text = [string]$item
        if ($text -eq '') { continue }
        [void]$list.Add($text)
    }
    Out-Single $list
}
