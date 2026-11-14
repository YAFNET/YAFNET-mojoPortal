<#
.SYNOPSIS
    Development helper: builds YAF.NET for mojoPortal and installs it into a mojoPortal site in one step.

.DESCRIPTION
    Runs Build-Package.ps1 (without zip, with the debug symbols) and then Install-YafMojoPortal.ps1 with the
    package folder. To create the installation package for other sites use Build-Package.ps1.

.EXAMPLE
    .\Deploy-YafMojoPortal.ps1 -MojoPortalWebDir C:\inetpub\mojoportal -BuildYaf
#>
[CmdletBinding()]
param(
    [string] $MojoPortalWebDir = (Join-Path $PSScriptRoot '..\..\..\..\mojoportal\Web'),
    [string] $YafWebDir = (Join-Path $PSScriptRoot '..\..\yafsrc\YetAnotherForum.NET'),
    [string] $ConnectionString,
    [string] $Configuration = 'Release',
    [switch] $BuildYaf,
    [switch] $SkipBuild
)

$ErrorActionPreference = 'Stop'

$packageDir = & (Join-Path $PSScriptRoot 'Build-Package.ps1') `
    -MojoPortalWebDir $MojoPortalWebDir `
    -YafWebDir $YafWebDir `
    -Configuration $Configuration `
    -BuildYaf:$BuildYaf `
    -SkipBuild:$SkipBuild `
    -IncludeSymbols `
    -NoZip |
    Select-Object -Last 1

$installArguments = @{ MojoPortalWebDir = $MojoPortalWebDir; PackageDir = $packageDir }
if ($ConnectionString) { $installArguments.ConnectionString = $ConnectionString }

& (Join-Path $PSScriptRoot 'Install-YafMojoPortal.ps1') @installArguments
