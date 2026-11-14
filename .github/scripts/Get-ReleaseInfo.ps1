<#
Computes the release tag/title/notes for the current source tree and decides if a release is needed.

  - The version ("v3.2.18") comes from the AssemblyVersion of the YAFNET submodule
    (yafsrc/GlobalAssemblyInfo.cs, the module is built with it), without the revision segment.
  - A release is created when no release with that tag exists and the version is newer than the
    latest release (needs the gh CLI and GH_TOKEN).
  - The release notes are the section of the version in YAFNET/CHANGES.md.

Writes release / tag / title / notesFile to $env:GITHUB_OUTPUT when running in Actions.
#>

$ErrorActionPreference = "Stop"
$repoRoot = Resolve-Path "$PSScriptRoot/../.."

$globalAssemblyInfoPath = Join-Path $repoRoot "yafsrc/GlobalAssemblyInfo.cs"
$globalAssemblyInfo = Get-Content $globalAssemblyInfoPath -Raw
if ($globalAssemblyInfo -notmatch 'AssemblyVersion\("(?<version>\d+\.\d+\.\d+)\.\d+"\)') {
    throw "Could not find AssemblyVersion in $globalAssemblyInfoPath"
}
$shortVersion = $Matches.version

$tag = "v$shortVersion"
$title = "YAFNET-mojoPortal v$shortVersion"

# is it a new version?
$release = $true
$latestTag = $null

if (Get-Command gh -ErrorAction SilentlyContinue) {
    $PSNativeCommandUseErrorActionPreference = $false

    $tags = @(gh release list --limit 100 --json tagName --jq '.[].tagName' 2>$null)
    if ($LASTEXITCODE -ne 0) { throw 'Could not list the releases (gh)' }

    $versions = $tags | Where-Object { $_ -match '^v\d+\.\d+\.\d+$' } | ForEach-Object { [Version] $_.Substring(1) }
    $latest = $versions | Sort-Object -Descending | Select-Object -First 1

    if ($tags -contains $tag) {
        Write-Host "The release $tag exists already."
        $release = $false
    } elseif ($latest -and [Version] $shortVersion -le $latest) {
        Write-Host "v$shortVersion is not newer than the latest release v$latest."
        $release = $false
    }

    if ($latest) { $latestTag = "v$latest" }
} else {
    Write-Warning 'gh CLI not found: the existing releases are not checked.'
}

# the release notes: the section of the version in the YAF.NET changes
$changesPath = Join-Path $repoRoot "YAFNET/CHANGES.md"
$heading = "# YetAnotherForum.NET v$shortVersion"
$changes = @()

if (Test-Path $changesPath) {
    $lines = Get-Content $changesPath
    $startIndex = [array]::IndexOf($lines, $heading)

    if ($startIndex -ge 0) {
        for ($i = $startIndex + 1; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -match '^#\s') { break }
            $changes += $lines[$i]
        }
    }
}

if (-not $changes) {
    $changes = @("See the [YAF.NET changes](https://github.com/YAFNET/YAFNET/blob/netfx/CHANGES.md).")
}

$notes = @"
YAF.NET v$shortVersion for mojoPortal 4.x (.NET Framework 4.8.1).

Download the package for the database of your mojoPortal edition, extract it and run ``Install-YafMojoPortal.ps1``
(or follow the ``INSTALL.md`` in the package for a manual installation):

| mojoPortal edition | package |
|--|--|
| SQL Server (``mojoportal-mssql``) | ``YAF-mojoPortal-v$shortVersion-mssql.zip`` |
| MySQL (``mojoportal-mysql``) | ``YAF-mojoPortal-v$shortVersion-mysql.zip`` |
| PostgreSQL (``mojoportal-pgsql``) | ``YAF-mojoPortal-v$shortVersion-pgsql.zip`` |
| SQLite (``mojoportal-sqlite``) | ``YAF-mojoPortal-v$shortVersion-sqlite.zip`` |

## YAF.NET v$shortVersion

$(($changes -join "`n").Trim())
"@

$notesFile = Join-Path $repoRoot "release-notes.md"
Set-Content -Path $notesFile -Value $notes -NoNewline

Write-Host "Release:    $release"
Write-Host "Tag:        $tag (latest release: $(if ($latestTag) { $latestTag } else { 'none' }))"
Write-Host "Title:      $title"
Write-Host "Notes file: $notesFile"
Write-Host "---"
Write-Host $notes

if ($env:GITHUB_OUTPUT) {
    "release=$($release.ToString().ToLower())" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    "version=$shortVersion" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    "tag=$tag" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    "title=$title" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    "notesFile=$notesFile" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
}

exit 0
