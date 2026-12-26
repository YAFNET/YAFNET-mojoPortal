<#
.SYNOPSIS
    Builds the installation packages of YAF.NET for mojoPortal, one for each database:
    YAF-mojoPortal-v<version>-mssql.zip, -mysql.zip, -pgsql.zip, -sqlite.zip (the names of the mojoPortal editions).

.DESCRIPTION
    1. builds YAF.NET (with -BuildYaf: the web project and the data providers) and the module YAF.MojoPortal.Module,
    2. puts everything a mojoPortal site needs into a package folder for each database:

         Install-YafMojoPortal.ps1   installs the package into a site (copies the files, updates Web.config)
         INSTALL.md                  the installation guide (also for a manual installation)
         web.config-changes.xml      the Web.config changes for a manual installation
         package.json                version and database of the package (used by the install script)
         LICENSE.md, NOTICE*.txt     the license and the notices of the module and of YAF.NET
         files\                      the files for the web root of the site (bin, yaf, YafForum, ...)

       The packages only differ in the YAF data provider (YAF.Data.<database> with its database client).

    3. zips the package folders (unless -NoZip).

    Building the module needs the mojoPortal assemblies (bin of any mojoPortal 4.x site), not the
    mojoPortal source code.

.PARAMETER Database
    The databases to create packages for: mssql, mysql, pgsql, sqlite (default: all).

.PARAMETER MojoPortalWebDir
    A mojoPortal web root, its bin folder has the assemblies the module is built against.

.PARAMETER YafWebDir
    The YAF.NET 3.2.x web project. Default: yafsrc\YetAnotherForum.NET (the YAFNET submodule, run
    init-yafsrc.ps1 once after cloning).

.PARAMETER OutputDir
    Where the package folders and the zips are created. Default: yaf_mojoportal\bin\package.

.PARAMETER BuildYaf
    Builds YAF.NET first (YAF-SqlServer.csproj and the data providers, Release), e.g. after cloning or a
    submodule update.

.PARAMETER IncludeSymbols
    Adds the .pdb files of the YAF assemblies (for debugging).

.EXAMPLE
    .\Build-Package.ps1 -BuildYaf

.EXAMPLE
    .\Build-Package.ps1 -Database pgsql
#>
[CmdletBinding()]
param(
    [ValidateSet('mssql', 'mysql', 'pgsql', 'sqlite')]
    [string[]] $Database = @('mssql', 'mysql', 'pgsql', 'sqlite'),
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

# the databases: the YAF data provider project, the provider name of the connection string,
# the mojoPortal app setting with its connection string and an example
$databases = [ordered]@{
    mssql  = [ordered]@{
        name = 'SQL Server'; project = 'YAF.Data.SqlServer'; providerName = 'System.Data.SqlClient'
        mojoConnectionStringKey = 'MSSQLConnectionString'; defaultConnectionString = $null
        example = 'data source=YOURSERVER;initial catalog=YOURDATABASE;Integrated Security=True'
    }
    mysql  = [ordered]@{
        name = 'MySQL'; project = 'YAF.Data.MySql'; providerName = 'MySql.Data.MySqlClient'
        mojoConnectionStringKey = 'MySqlConnectionString'; defaultConnectionString = $null
        example = 'Data Source=localhost;Database=YOURDATABASE;User ID=YOURUSER;Password=YOURPASSWORD;Charset=utf8mb4;'
    }
    pgsql  = [ordered]@{
        name = 'PostgreSQL'; project = 'YAF.Data.PostgreSQL'; providerName = 'Npgsql Data Provider'
        mojoConnectionStringKey = 'PostgreSQLConnectionString'; defaultConnectionString = $null
        example = 'Server=localhost;Port=5432;User Id=YOURUSER;Password=YOURPASSWORD;Database=YOURDATABASE;'
    }
    sqlite = [ordered]@{
        # an own database file: mojoPortal uses another SQLite library (Mono.Data.Sqlite) for its database
        name = 'SQLite'; project = 'YAF.Data.Sqlite'; providerName = 'System.Data.SQLite'
        mojoConnectionStringKey = $null; defaultConnectionString = 'Data Source=|DataDirectory|\yaf.db;Version=3;'
        example = 'Data Source=|DataDirectory|\yaf.db;Version=3;'
    }
}

$projectDir = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$MojoPortalWebDir = (Resolve-Path $MojoPortalWebDir).Path
$YafWebDir = (Resolve-Path $YafWebDir).Path
$yafBin = Join-Path $YafWebDir 'bin'

# the real path of yafsrc, not the junction
$yafSrcDir = Get-Item (Split-Path $YafWebDir -Parent)
$yafSrcPath = if ($yafSrcDir.Target) { @($yafSrcDir.Target)[0] } else { $yafSrcDir.FullName }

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

function Get-ProviderDir([string] $project) {
    # the SQL Server provider is built into the bin folder of the web project
    if ($project -eq 'YAF.Data.SqlServer') { return $yafBin }

    return Join-Path $yafSrcPath "YAF.Data\$project\bin\Release\net481"
}

# MSBuild: from the PATH (e.g. microsoft/setup-msbuild in GitHub Actions) or the newest Visual Studio
$msbuild = (Get-Command msbuild.exe -ErrorAction SilentlyContinue).Source

if (-not $msbuild) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    $msbuild = if (Test-Path $vswhere) {
        & $vswhere -latest -prerelease -products * -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' | Select-Object -First 1
    }
}

# ---------------------------------------------------------------------------------------------------------
# 1. build
# ---------------------------------------------------------------------------------------------------------
if ($BuildYaf) {
    if (-not $msbuild) { throw 'MSBuild not found' }

    $yafProject = Join-Path $yafSrcPath 'YetAnotherForum.NET\YAF-SqlServer.csproj'

    # the restore does not restore the packages.config packages (e.g. StackTraceBeautify of YAF-SqlServer.csproj),
    # they must go to yafsrc\packages (the HintPath location) - as in the YAFNET-DNN BuildModule.bat
    Write-Host 'Restoring the YAF.NET packages...' -ForegroundColor Cyan
    & $msbuild $yafProject -t:restore -p:RestorePackagesConfig=true "-p:SolutionDir=$yafSrcPath\\" -nologo -v:minimal | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'YAF.NET package restore failed' }

    # the web project (and with it all YAF projects the forum needs), not the whole solution with the tests
    Write-Host "Building YAF.NET ($yafProject)..." -ForegroundColor Cyan
    & $msbuild $yafProject /restore /m /nologo /v:minimal /p:Configuration=Release "-p:SolutionDir=$yafSrcPath\\" /p:WarningLevel=0 /clp:ErrorsOnly | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'YAF.NET build failed' }

    # the data providers of the other databases (SQL Server is built with the web project)
    foreach ($db in $Database | Where-Object { $_ -ne 'mssql' }) {
        $providerProject = Join-Path $yafSrcPath "YAF.Data\$($databases[$db].project)\$($databases[$db].project).csproj"

        Write-Host "Building $($databases[$db].project)..." -ForegroundColor Cyan
        & $msbuild $providerProject /restore /m /nologo /v:minimal /p:Configuration=Release "-p:SolutionDir=$yafSrcPath\\" /p:WarningLevel=0 /clp:ErrorsOnly | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "$($databases[$db].project) build failed" }
    }
}

if (-not (Test-Path (Join-Path $yafBin 'YAF.Core.dll'))) { throw "No built YAF.NET found in $YafWebDir (use -BuildYaf)" }

foreach ($db in $Database) {
    $providerDll = Join-Path (Get-ProviderDir $databases[$db].project) "$($databases[$db].project).dll"
    if (-not (Test-Path $providerDll)) { throw "No built $($databases[$db].project) found ($providerDll), use -BuildYaf" }
}

if (-not $SkipBuild) {
    if (-not $msbuild) { throw 'MSBuild not found' }

    Write-Host "Building YAF.MojoPortal.Module ($Configuration)..." -ForegroundColor Cyan
    & $msbuild (Join-Path $projectDir 'YAF.MojoPortal.Module.csproj') /restore /nologo /v:minimal "/p:Configuration=$Configuration" "/p:YafWebDir=$YafWebDir\" "/p:MojoPortalWebDir=$MojoPortalWebDir\" | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
}

$moduleDll = Join-Path $projectDir "bin\$Configuration\YAF.MojoPortal.Module.dll"
if (-not (Test-Path $moduleDll)) { throw "$moduleDll not found (build the project or remove -SkipBuild)" }

$version = [Diagnostics.FileVersionInfo]::GetVersionInfo((Join-Path $yafBin 'YAF.Core.dll')).ProductVersion -replace '[^0-9.].*$', ''

# ---------------------------------------------------------------------------------------------------------
# 2. the package folders
# ---------------------------------------------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $OutputDir | Out-Null
$OutputDir = (Resolve-Path $OutputDir).Path

# the assemblies that are not needed / must not be deployed into mojoPortal
$excluded = @(
    'Lucene.Net*.dll',            # mojoPortal uses Lucene.Net 3.0.3 (same file name), the forum search uses the database
    'J2N.dll',                    # Lucene.Net 4.8 dependency
    'System.Web.dll',             # part of the framework
    'YAF.UrlRewriter.dll',        # the forum uses the urls of the mojoPortal page
    'YAF.Data.*.dll',             # the data provider of the package is added separately
    'YAF.Orm.*.dll',              # and its database library (YAF.Orm.dll itself is needed)
    # YAF.NET before 3.2.22, can still be in the output folders of an older build
    'ServiceStack*.dll', 'MySql.Data.dll', 'SQLite.Interop.dll'
)

function Test-Excluded([string] $fileName, [string[]] $allowed) {
    if ($allowed | Where-Object { $fileName -like $_ }) { return $false }
    return [bool] ($excluded | Where-Object { $fileName -like $_ })
}

$packageDirs = @()

foreach ($db in $Database) {
    $info = $databases[$db]
    $packageName = "YAF-mojoPortal-v$version-$db"
    $packageDir = Join-Path $OutputDir $packageName

    Write-Host "Creating the package $packageDir ($($info.name))..." -ForegroundColor Cyan

    if (Test-Path $packageDir) { Remove-Item $packageDir -Recurse -Force }

    $filesDir = Join-Path $packageDir 'files'
    $binDir = Join-Path $filesDir 'bin'
    $forumDir = Join-Path $filesDir 'yaf'

    New-Item -ItemType Directory -Force -Path $binDir, $forumDir | Out-Null

    # the assemblies of the forum
    Get-ChildItem $yafBin -Filter *.dll | Where-Object { -not (Test-Excluded $_.Name @()) } | ForEach-Object {
        Copy-Item $_.FullName $binDir

        $pdb = [IO.Path]::ChangeExtension($_.FullName, '.pdb')
        if ($IncludeSymbols -and $_.Name -like 'YAF*' -and (Test-Path $pdb)) { Copy-Item $pdb $binDir }
    }

    # the data provider with its database client (and the native libraries in sub folders, e.g. runtimes\);
    # the assemblies the forum has already are not replaced
    $providerDir = Get-ProviderDir $info.project
    $ownProvider = @("$($info.project).dll", "YAF.Orm.$($info.project.Substring('YAF.Data.'.Length)).dll")

    # (not the sub folders of the bin folder of the web project, the SQL Server provider)
    $providerFiles = if ($providerDir -eq $yafBin) {
        Get-ChildItem $providerDir -File -Filter *.dll
    } else {
        Get-ChildItem $providerDir -Recurse -File -Filter *.dll
    }

    $providerFiles | Where-Object { -not (Test-Excluded $_.Name $ownProvider) } | ForEach-Object {
        $relative = $_.FullName.Substring($providerDir.Length + 1)
        $target = Join-Path $binDir $relative

        if (Test-Path $target) { return }

        New-Item -ItemType Directory -Force -Path (Split-Path $target) | Out-Null
        Copy-Item $_.FullName $target

        $pdb = [IO.Path]::ChangeExtension($_.FullName, '.pdb')
        if ($IncludeSymbols -and $_.Name -like 'YAF*' -and (Test-Path $pdb)) { Copy-Item $pdb (Split-Path $target) }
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

    # the package information for the install script
    [ordered]@{
        version                 = $version
        database                = $db
        databaseName            = $info.name
        providerName            = $info.providerName
        mojoConnectionStringKey = $info.mojoConnectionStringKey
        defaultConnectionString = $info.defaultConnectionString
    } | ConvertTo-Json | Set-Content (Join-Path $packageDir 'package.json') -Encoding utf8

    # the installer and the documentation
    Copy-Item (Join-Path $PSScriptRoot 'Install-YafMojoPortal.ps1') $packageDir

    # the license and the notices of the module and of YAF.NET
    $repoDir = Split-Path $projectDir -Parent
    Copy-Item (Join-Path $repoDir 'LICENSE.md') $packageDir
    Copy-Item (Join-Path $repoDir 'NOTICE') (Join-Path $packageDir 'NOTICE.txt')
    $yafNotice = Join-Path (Split-Path $yafSrcPath -Parent) 'NOTICE'
    if (Test-Path $yafNotice) { Copy-Item $yafNotice (Join-Path $packageDir 'NOTICE-YAF.NET.txt') }

    (Get-Content (Join-Path $PSScriptRoot 'INSTALL.md') -Raw).Replace('{version}', $version).Replace('{database}', $info.name).Replace('{db}', $db) |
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

    $connectionComment = if ($info.mojoConnectionStringKey) {
        "usually the same database as mojoPortal (the value of its $($info.mojoConnectionStringKey))"
    } else {
        'an own database file in App_Data (mojoPortal uses another SQLite library for its database)'
    }

    $connectionExample = [Security.SecurityElement]::Escape($info.example)

    @"
<?xml version="1.0" encoding="utf-8"?>
<!--
  YAF.NET $version for mojoPortal ($($info.name)) - the changes of the Web.config of the site
  (Install-YafMojoPortal.ps1 makes them automatically). Merge them into the existing sections, do not replace
  the sections.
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
    <!-- $connectionComment -->
    <add name="yafnet" connectionString="$connectionExample" providerName="$($info.providerName)" />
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

    $packageDirs += $packageDir
}

# the package folders (for Deploy-YafMojoPortal.ps1)
$global:LASTEXITCODE = 0
return $packageDirs
