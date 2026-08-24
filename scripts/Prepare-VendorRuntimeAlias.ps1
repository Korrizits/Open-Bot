[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$TargetPathFile,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$AliasPathFile,

    [switch]$Remove
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Get-NormalizedFullPath {
    param(
        [Parameter(Mandatory = $true)]
        [string]$LiteralPath
    )

    return [System.IO.Path]::GetFullPath($LiteralPath).TrimEnd(
        [System.IO.Path]::DirectorySeparatorChar,
        [System.IO.Path]::AltDirectorySeparatorChar
    )
}

function Get-SubstMappings {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SubstPath
    )

    $output = @(& $SubstPath 2>&1)
    if ($LASTEXITCODE -ne 0) {
        throw "Could not inspect temporary drive aliases (exit code $LASTEXITCODE)."
    }
    $mappings = @{}
    foreach ($line in $output) {
        if ([string]$line -match '^([A-Za-z]):\\: => (.+)$') {
            $mappings[($matches[1].ToUpperInvariant() + ':')] =
                Get-NormalizedFullPath -LiteralPath $matches[2]
        }
    }
    return $mappings
}

$targetPathFileFull = Get-NormalizedFullPath -LiteralPath $TargetPathFile
$aliasPathFileFull = Get-NormalizedFullPath -LiteralPath $AliasPathFile
$targetFileParent = Get-NormalizedFullPath -LiteralPath (
    [System.IO.Path]::GetDirectoryName($targetPathFileFull)
)
$aliasFileParent = Get-NormalizedFullPath -LiteralPath (
    [System.IO.Path]::GetDirectoryName($aliasPathFileFull)
)
if (-not [System.StringComparer]::OrdinalIgnoreCase.Equals(
        $targetFileParent,
        $aliasFileParent
    )) {
    throw 'The vendor target and alias records must share the installer temporary directory.'
}
if (-not (Test-Path -LiteralPath $targetPathFileFull -PathType Leaf)) {
    throw 'The verified vendor runtime path file is unavailable.'
}

$targetPathFull = Get-NormalizedFullPath -LiteralPath (
    Get-Content -LiteralPath $targetPathFileFull -Raw
)
$targetItem = Get-Item -LiteralPath $targetPathFull -Force
if (-not $targetItem.PSIsContainer) {
    throw 'The verified vendor runtime target is not a directory.'
}

$substPath = Join-Path $env:SystemRoot 'System32\subst.exe'
if (-not (Test-Path -LiteralPath $substPath -PathType Leaf)) {
    throw 'The absolute Windows subst.exe path is unavailable.'
}

if ($Remove) {
    if (-not (Test-Path -LiteralPath $aliasPathFileFull -PathType Leaf)) {
        return
    }
    $aliasRoot = (Get-Content -LiteralPath $aliasPathFileFull -Raw).Trim()
    if ($aliasRoot -notmatch '^[R-Z]:\\$') {
        throw 'The recorded vendor runtime drive alias is invalid.'
    }
    $aliasDrive = $aliasRoot.Substring(0, 2).ToUpperInvariant()
    $mappings = Get-SubstMappings -SubstPath $substPath
    if (-not $mappings.ContainsKey($aliasDrive)) {
        return
    }
    if (-not [System.StringComparer]::OrdinalIgnoreCase.Equals(
            $mappings[$aliasDrive],
            $targetPathFull
        )) {
        throw 'The vendor runtime drive alias no longer points to the verified directory.'
    }
    & $substPath $aliasDrive '/D'
    if ($LASTEXITCODE -ne 0) {
        throw "Could not remove the temporary vendor runtime drive alias (exit code $LASTEXITCODE)."
    }
    if ((Get-SubstMappings -SubstPath $substPath).ContainsKey($aliasDrive)) {
        throw 'The temporary vendor runtime drive alias remained after cleanup.'
    }
    return
}

if (Test-Path -LiteralPath $aliasPathFileFull) {
    throw 'The installer vendor runtime alias record already exists.'
}

$logicalDrives = [System.Environment]::GetLogicalDrives() |
    ForEach-Object { $_.ToUpperInvariant() }
$createdDrive = ''
try {
    foreach ($letterCode in [int][char]'Z'..[int][char]'R') {
        $aliasDrive = ([char]$letterCode).ToString() + ':'
        $aliasRoot = $aliasDrive + '\'
        if ($logicalDrives -contains $aliasRoot) {
            continue
        }
        & $substPath $aliasDrive $targetPathFull
        if ($LASTEXITCODE -ne 0) {
            continue
        }
        $createdDrive = $aliasDrive
        $mappings = Get-SubstMappings -SubstPath $substPath
        if (
            -not $mappings.ContainsKey($aliasDrive) -or
            -not [System.StringComparer]::OrdinalIgnoreCase.Equals(
                $mappings[$aliasDrive],
                $targetPathFull
            )
        ) {
            throw 'The temporary vendor runtime drive alias did not resolve to the verified directory.'
        }
        [System.IO.File]::WriteAllText(
            $aliasPathFileFull,
            $aliasRoot,
            [System.Text.UTF8Encoding]::new($false)
        )
        [pscustomobject]@{
            ok = $true
            aliasPath = $aliasRoot
            targetPath = $targetPathFull
        }
        return
    }
    throw 'No free temporary drive letter is available for the verified vendor runtime.'
}
catch {
    if ($createdDrive) {
        $mappings = Get-SubstMappings -SubstPath $substPath
        if (
            $mappings.ContainsKey($createdDrive) -and
            [System.StringComparer]::OrdinalIgnoreCase.Equals(
                $mappings[$createdDrive],
                $targetPathFull
            )
        ) {
            & $substPath $createdDrive '/D'
        }
    }
    throw
}
