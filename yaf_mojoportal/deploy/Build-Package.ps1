<#
.SYNOPSIS
    Builds the installation package of YAF.NET for mojoPortal (YAF-mojoPortal-<version>.zip).

.DESCRIPTION
    1. builds YAF.NET (with -BuildYaf) and the module YAF.MojoPortal.Module,
    2. puts everything a mojoPortal site needs into a package folder:

         Install-YafMojoPortal.ps1   installs the package into a site (copies the files, updates Web.config)
         INSTALL.md                  the installation guide (also for a manual installation)
         web.config-changes.xml      the Web.config changes for a manual installation
         files\                      the files for the web root of the site (bin, yaf, YafForum, ...)

    3. zips the package folder (unless -NoZip).

    Building the module needs the mojoPortal assemblies (bin of any mojoPortal 4.x site), not the
    mojoPortal source code.

.PARAMETER MojoPortalWebDir
    A mojoPortal web root, its bin folder has the assemblies the module is built against.

.PARAMETER YafWebDir
    The YAF.NET 3.2.x web project. Default: yafsrc\YetAnotherForum.NET (the YAFNET submodule, run
    init-yafsrc.ps1 once after cloning).

.PARAMETER OutputDir
    Where the package folder and the zip are created. Default: yaf_mojoportal\bin\package.

.PARAMETER BuildYaf
    Builds YAF.NET first (yafsrc\YAF.NET-SqlServer.slnx), e.g. after cloning or a submodule update.

.PARAMETER IncludeSymbols
    Adds the .pdb files of the YAF assemblies (for debugging).

.EXAMPLE
    .\Build-Package.ps1 -BuildYaf
#>
[CmdletBinding()]
param(
    [string] $MojoPortalWebDir = (Join-Path $PSScriptRoot '..\..\..\..\mojoportal\Web'),
    [string] $YafWebDir = (Join-Path $PSScriptRoot '..\..\yafsrc\YetAnotherForum.NET'),
    [string] $OutputDir = (Join-Path $PSScriptRoot '..\bin\package'),
    [string] $Configuration = 'Release',
    [switch] $BuildYaf,
    [switch] $SkipBuild,
    [switch] $IncludeSymbols,
    [switch] $NoZip
)

$ErrorActionPreference = 'Stop'

$projectDir = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$MojoPortalWebDir = (Resolve-Path $MojoPortalWebDir).Path
$YafWebDir = (Resolve-Path $YafWebDir).Path
$yafBin = Join-Path $YafWebDir 'bin'

if (-not (Test-Path (Join-Path $MojoPortalWebDir 'bin\mojoPortal.Web.dll'))) { throw "No mojoPortal assemblies found in $MojoPortalWebDir\bin" }

function Get-AssemblyVersion([string] $path) {
    try { return [Reflection.AssemblyName]::GetAssemblyName($path).Version } catch { return $null }
}

function Get-PublicKeyToken([string] $path) {
    try {
        $token = [Reflection.AssemblyName]::GetAssemblyName($path).GetPublicKeyToken()
        if (-not $token -or $token.Length -eq 0) { return $null }
        return -join ($token | ForEach-Object { $_.ToString('x2') })
    } catch { return $null }
}

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$msbuild = if (Test-Path $vswhere) {
    & $vswhere -latest -prerelease -products * -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' | Select-Object -First 1
}

# ---------------------------------------------------------------------------------------------------------
# 1. build
# ---------------------------------------------------------------------------------------------------------
if ($BuildYaf) {
    if (-not $msbuild) { throw 'MSBuild not found' }

    # the real path, not the yafsrc junction: the solution references ..\tests
    $yafSrcDir = Get-Item (Split-Path $YafWebDir -Parent)
    $yafSrcPath = if ($yafSrcDir.Target) { @($yafSrcDir.Target)[0] } else { $yafSrcDir.FullName }
    $yafSolution = Join-Path $yafSrcPath 'YAF.NET-SqlServer.slnx'

    # the restore does not restore the packages.config packages (e.g. StackTraceBeautify of YAF-SqlServer.csproj),
    # they must go to yafsrc\packages (the HintPath location) - as in the YAFNET-DNN BuildModule.bat
    Write-Host 'Restoring the YAF.NET packages...' -ForegroundColor Cyan
    & $msbuild (Join-Path $yafSrcPath 'YetAnotherForum.NET\YAF-SqlServer.csproj') -t:restore -p:RestorePackagesConfig=true "-p:SolutionDir=$yafSrcPath\\" -nologo -v:minimal | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'YAF.NET package restore failed' }

    Write-Host "Building YAF.NET ($yafSolution)..." -ForegroundColor Cyan
    & $msbuild $yafSolution /restore /m /nologo /v:minimal /p:Configuration=Debug "/p:Platform=Any CPU" /p:WarningLevel=0 /clp:ErrorsOnly | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'YAF.NET build failed' }
}

if (-not (Test-Path (Join-Path $yafBin 'YAF.Core.dll'))) { throw "No built YAF.NET found in $YafWebDir (use -BuildYaf or build yafsrc\YAF.NET-SqlServer.slnx)" }

if (-not $SkipBuild) {
    if (-not $msbuild) { throw 'MSBuild not found' }

    Write-Host "Building YAF.MojoPortal.Module ($Configuration)..." -ForegroundColor Cyan
    & $msbuild (Join-Path $projectDir 'YAF.MojoPortal.Module.csproj') /restore /nologo /v:minimal "/p:Configuration=$Configuration" "/p:YafWebDir=$YafWebDir\" "/p:MojoPortalWebDir=$MojoPortalWebDir\" | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
}

$moduleDll = Join-Path $projectDir "bin\$Configuration\YAF.MojoPortal.Module.dll"
if (-not (Test-Path $moduleDll)) { throw "$moduleDll not found (build the project or remove -SkipBuild)" }

$version = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $yafBin 'YAF.Core.dll')).ProductVersion -replace '[^0-9.].*$', ''
$packageName = "YAF-mojoPortal-v$version"

# ---------------------------------------------------------------------------------------------------------
# 2. the package folder
# ---------------------------------------------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$OutputDir = (Resolve-Path $OutputDir).Path
$packageDir = Join-Path $OutputDir $packageName

Write-Host "Creating the package $packageDir..." -ForegroundColor Cyan

if (Test-Path $packageDir) { Remove-Item $packageDir -Recurse -Force }

$filesDir = Join-Path $packageDir 'files'
$binDir = Join-Path $filesDir 'bin'
$forumDir = Join-Path $filesDir 'yaf'

New-Item -ItemType Directory -Force -Path $binDir, $forumDir | Out-Null

# the assemblies - not needed / must not be deployed into mojoPortal
$excluded = @(
    'Lucene.Net*.dll',            # mojoPortal uses Lucene.Net 3.0.3 (same file name), the forum search uses the database
    'J2N.dll',                    # Lucene.Net 4.8 dependency
    'System.Web.dll',             # part of the framework
    'YAF.Data.MySql.dll', 'YAF.Data.PostgreSQL.dll', 'YAF.Data.Sqlite.dll',
    'ServiceStack.OrmLite.MySql*.dll', 'ServiceStack.OrmLite.PostgreSQL*.dll', 'ServiceStack.OrmLite.Sqlite*.dll',
    'YAF.UrlRewriter.dll'         # the forum uses the urls of the mojoPortal page
)

Get-ChildItem $yafBin -Filter *.dll | Where-Object {
    $name = $_.Name
    -not ($excluded | Where-Object { $name -like $_ })
} | ForEach-Object {
    Copy-Item $_.FullName $binDir

    $pdb = [IO.Path]::ChangeExtension($_.FullName, '.pdb')
    if ($IncludeSymbols -and $_.Name -like 'YAF*' -and (Test-Path $pdb)) { Copy-Item $pdb $binDir }
}

Copy-Item $moduleDll $binDir
$modulePdb = [IO.Path]::ChangeExtension($moduleDll, '.pdb')
if ($IncludeSymbols -and (Test-Path $modulePdb)) { Copy-Item $modulePdb $binDir }

# the YAF web files (pages, controls, scripts, themes, languages) -> yaf\
foreach ($folder in 'Content', 'controls', 'Dialogs', 'Images', 'languages', 'Pages', 'Resources', 'Scripts') {
    $source = Join-Path $YafWebDir $folder
    if (-not (Test-Path $source)) { continue }

    # robocopy exit codes below 8 are success
    robocopy $source (Join-Path $forumDir $folder) /E /NFL /NDL /NJH /NJS /NP /XF *.cs *.ts *.scss *.less *.user | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copying $folder failed (robocopy $LASTEXITCODE)" }
}

# the install data (BBCode extensions, spam words) - not the install wizard, the module installs the forum
New-Item -ItemType Directory -Force -Path (Join-Path $forumDir 'install') | Out-Null
Copy-Item (Join-Path $YafWebDir 'install\*.xml') (Join-Path $forumDir 'install')

# the error page of YAF (database connection errors)
Copy-Item (Join-Path $YafWebDir 'error.aspx') $forumDir

Copy-Item (Join-Path $projectDir 'yaf\web.config') (Join-Path $forumDir 'web.config')

# the mojoPortal feature
New-Item -ItemType Directory -Force -Path (Join-Path $filesDir 'YafForum'), (Join-Path $filesDir 'App_GlobalResources') | Out-Null
Copy-Item (Join-Path $projectDir 'YafForum\*.ascx'), (Join-Path $projectDir 'YafForum\*.css') (Join-Path $filesDir 'YafForum')
Copy-Item (Join-Path $projectDir 'App_GlobalResources\*.resx') (Join-Path $filesDir 'App_GlobalResources')
robocopy (Join-Path $projectDir 'Setup') (Join-Path $filesDir 'Setup') /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Copying the setup files failed (robocopy $LASTEXITCODE)" }

# the installer and the documentation
Copy-Item (Join-Path $PSScriptRoot 'Install-YafMojoPortal.ps1') $packageDir
(Get-Content (Join-Path $PSScriptRoot 'INSTALL.md') -Raw).Replace('{version}', $version) |
    Set-Content (Join-Path $packageDir 'INSTALL.md') -Encoding utf8 -NoNewline

# the Web.config changes for a manual installation
$redirects = Get-ChildItem $binDir -Filter *.dll | Sort-Object Name | ForEach-Object {
    $token = Get-PublicKeyToken $_.FullName
    $assemblyVersion = Get-AssemblyVersion $_.FullName
    if (-not $token -or -not $assemblyVersion) { return }

    $name = [IO.Path]::GetFileNameWithoutExtension($_.Name)
    @"
      <dependentAssembly>
        <assemblyIdentity name="$name" publicKeyToken="$token" culture="neutral" />
        <bindingRedirect oldVersion="0.0.0.0-$assemblyVersion" newVersion="$assemblyVersion" />
      </dependentAssembly>
"@
}

@"
<?xml version="1.0" encoding="utf-8"?>
<!--
  YAF.NET $version for mojoPortal - the changes of the Web.config of the site (Install-YafMojoPortal.ps1
  makes them automatically). Merge them into the existing sections, do not replace the sections.
-->
<configuration>
  <appSettings>
    <add key="YAF.AppRoot" value="~/yaf/" />
    <add key="YAF.BoardID" value="1" />
    <add key="YAF.ConnectionStringName" value="yafnet" />
    <add key="YAF.DatabaseObjectQualifier" value="yaf_" />
    <add key="YAF.DatabaseOwner" value="dbo" />
    <add key="YAF.EnableURLRewriting" value="false" />
    <add key="YAF.AllowLoginAndLogoff" value="false" />
    <add key="YAF.ShowToolBar" value="true" />
    <!-- YAF.Core contains an OWIN startup (the cookie login of the standalone forum), mojoPortal does the login -->
    <add key="owin:AutomaticAppStartup" value="false" />
  </appSettings>
  <connectionStrings>
    <!-- usually the same database as mojoPortal (the value of its MSSQLConnectionString) -->
    <add name="yafnet" connectionString="data source=YOURSERVER;initial catalog=YOURDATABASE;Integrated Security=True" providerName="System.Data.SqlClient" />
  </connectionStrings>
  <runtime>
    <!--
      The binding redirects of the YAF assemblies. If the bin folder of the site already has an assembly
      (e.g. Microsoft.Bcl.AsyncInterfaces), keep it (don't copy it from the package) and use ITS version as
      newVersion and the higher of both versions in oldVersion. Update an existing dependentAssembly entry
      instead of adding a second one.
    -->
    <assemblyBinding xmlns="urn:schemas-microsoft-com:asm.v1">
$($redirects -join "`r`n")
    </assemblyBinding>
  </runtime>
</configuration>
"@ | Set-Content (Join-Path $packageDir 'web.config-changes.xml') -Encoding utf8

# ---------------------------------------------------------------------------------------------------------
# 3. zip
# ---------------------------------------------------------------------------------------------------------
if (-not $NoZip) {
    $zip = Join-Path $OutputDir "$packageName.zip"
    if (Test-Path $zip) { Remove-Item $zip -Force }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [IO.Compression.ZipFile]::CreateFromDirectory($packageDir, $zip, [IO.Compression.CompressionLevel]::Optimal, $false)

    Write-Host "Package: $zip ($([Math]::Round((Get-Item $zip).Length / 1MB, 1)) MB)" -ForegroundColor Green
}

# the package folder (for Deploy-YafMojoPortal.ps1)
$global:LASTEXITCODE = 0
return $packageDir
