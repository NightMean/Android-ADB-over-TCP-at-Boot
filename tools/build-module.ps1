<#
.SYNOPSIS
Packages the KernelSU module files into an installable ZIP.

.DESCRIPTION
The ZIP places module.prop and the install scripts at the archive root, as
required by KernelSU. The default output is dist/adb-over-tcp-at-boot-<version>.zip.

.PARAMETER OutputPath
Optional path for the generated ZIP. Relative paths use the current directory.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File tools/build-module.ps1

.EXAMPLE
powershell -ExecutionPolicy Bypass -File tools/build-module.ps1 -OutputPath C:\Temp\adb-module.zip
#>
[CmdletBinding()]
param(
    [string]$OutputPath
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$repoRoot = Split-Path -Parent $PSScriptRoot
$moduleRoot = Join-Path $repoRoot 'modules\adb_tcpip_boot'
$modulePropPath = Join-Path $moduleRoot 'module.prop'
$requiredFiles = @(
    'module.prop',
    'customize.sh',
    'service.sh',
    'action.sh',
    'uninstall.sh',
    'adb_tcpip_common.sh'
)

if (-not (Test-Path -LiteralPath $modulePropPath -PathType Leaf)) {
    throw "KernelSU module metadata not found: $modulePropPath"
}

$missingFiles = @(
    $requiredFiles | Where-Object {
        -not (Test-Path -LiteralPath (Join-Path $moduleRoot $_) -PathType Leaf)
    }
)
if ($missingFiles.Count -gt 0) {
    throw "Module payload files are missing: $($missingFiles -join ', ')"
}

$unlistedFiles = @(
    Get-ChildItem -LiteralPath $moduleRoot -Force | Where-Object { $_.Name -notin $requiredFiles }
)
if ($unlistedFiles.Count -gt 0) {
    throw "Module folder contains files that are not in the package list: $($unlistedFiles.Name -join ', ')"
}

# Android's shell cannot run scripts that have Windows line endings.
$windowsLineEndings = @(
    $requiredFiles | Where-Object {
        [IO.File]::ReadAllText((Join-Path $moduleRoot $_)).Contains("`r")
    }
)
if ($windowsLineEndings.Count -gt 0) {
    throw "Module files must use LF line endings: $($windowsLineEndings -join ', ')"
}

$moduleProp = Get-Content -LiteralPath $modulePropPath -Raw
if ($moduleProp -notmatch '(?m)^version=(\S+)$') {
    throw "The module version is missing from $modulePropPath"
}
$version = $Matches[1]
if ($moduleProp -notmatch '(?m)^versionCode=(\d+)$') {
    throw "The module versionCode is missing from $modulePropPath"
}
$versionCode = [int]$Matches[1]

$updateInfo = Get-Content -LiteralPath (Join-Path $repoRoot 'update.json') -Raw | ConvertFrom-Json
$zipName = "adb-over-tcp-at-boot-$version.zip"
if ($updateInfo.version -ne $version -or $updateInfo.versionCode -ne $versionCode -or
    -not $updateInfo.zipUrl.EndsWith("/$version/$zipName")) {
    throw "update.json does not match module.prop ($version, versionCode $versionCode, $zipName)"
}

if ([string]::IsNullOrWhiteSpace($OutputPath)) {
    $OutputPath = Join-Path $repoRoot "dist\$zipName"
}
# .NET resolves relative paths against the process folder, not the PowerShell location.
$outputFile = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($OutputPath)
if (-not [IO.Path]::GetFileName($outputFile) -or (Test-Path -LiteralPath $outputFile -PathType Container)) {
    throw "OutputPath must be a file, but it is a folder: $outputFile"
}
$outputDirectory = [IO.Path]::GetDirectoryName($outputFile)
[IO.Directory]::CreateDirectory($outputDirectory) | Out-Null

$temporaryZip = Join-Path $outputDirectory "$([IO.Path]::GetFileName($outputFile)).$([guid]::NewGuid().ToString('N')).tmp.zip"
try {
    # Compress-Archive cannot write to a folder that has brackets in its name.
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::Open($temporaryZip, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in $requiredFiles) {
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $archive, (Join-Path $moduleRoot $file), $file, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    }
    finally {
        $archive.Dispose()
    }

    $archive = [IO.Compression.ZipFile]::OpenRead($temporaryZip)
    try {
        $archiveFiles = @($archive.Entries | ForEach-Object { $_.FullName })
        $missingEntries = @($requiredFiles | Where-Object { $_ -notin $archiveFiles })
        $unexpectedEntries = @($archiveFiles | Where-Object { $_ -notin $requiredFiles })
        if ($missingEntries.Count -gt 0 -or $unexpectedEntries.Count -gt 0) {
            throw "ZIP layout is invalid. Missing: $($missingEntries -join ', '); unexpected: $($unexpectedEntries -join ', ')"
        }
    }
    finally {
        $archive.Dispose()
    }

    Move-Item -LiteralPath $temporaryZip -Destination $outputFile -Force
    Write-Output "Created $outputFile"
}
finally {
    if (Test-Path -LiteralPath $temporaryZip -PathType Leaf) {
        Remove-Item -LiteralPath $temporaryZip -Force
    }
}
