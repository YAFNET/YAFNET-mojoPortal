<#
.SYNOPSIS
    Installs (or updates) YAF.NET 3.2.x for mojoPortal into a mojoPortal web site.

.DESCRIPTION
    1. builds YAF.MojoPortal.Module (unless -SkipBuild),
    2. copies the YAF web files to <site>\yaf\ and the assemblies to <site>\bin\
       (an assembly that already exists in mojoPortal is never replaced, the YAF references are redirected
       to it; Lucene.Net 4.8 is NOT deployed - mojoPortal needs its Lucene.Net 3.0.3),
    3. copies the mojoPortal feature (module control, resources, setup files),
    4. updates <site>\Web.config (a backup is made first): YAF app settings, the "yafnet" connection string
       and the binding redirects of the deployed assemblies.

    The script can be run again for updates. Afterwards open <site>/Setup/Default.aspx once, so mojoPortal
    registers the "YAF.NET Forum" feature.

.PARAMETER MojoPortalWebDir
    The mojoPortal web root (the folder with Web.config and bin).

.PARAMETER YafWebDir
    The built YAF.NET 3.2.x web project. Default: yafsrc\YetAnotherForum.NET (the YAFNET submodule,
    run init-yafsrc.ps1 once after cloning).

.PARAMETER ConnectionString
    The connection string of the forum database. Default: the MSSQLConnectionString of mojoPortal
    (the forum tables, prefix "yaf_", are created in the mojoPortal database).

.PARAMETER BuildYaf
    Builds YAF.NET first (yafsrc\YAF.NET-SqlServer.slnx), e.g. after cloning or a submodule update.

.EXAMPLE
    .\Deploy-YafMojoPortal.ps1 -MojoPortalWebDir C:\inetpub\mojoportal -BuildYaf
#>
[CmdletBinding()]
param(
    [string] $MojoPortalWebDir = (Join-Path $PSScriptRoot '..\..\..\..\mojoportal\Web'),
    [string] $YafWebDir = (Join-Path $PSScriptRoot '..\..\yafsrc\YetAnotherForum.NET'),
    [string] $ConnectionString,
    [string] $ForumFolder = 'yaf',
    [string] $Configuration = 'Release',
    [switch] $BuildYaf,
    [switch] $SkipBuild
)

$ErrorActionPreference = 'Stop'

$projectDir = Resolve-Path (Join-Path $PSScriptRoot '..')
$MojoPortalWebDir = (Resolve-Path $MojoPortalWebDir).Path
$YafWebDir = (Resolve-Path $YafWebDir).Path

$mojoBin = Join-Path $MojoPortalWebDir 'bin'
$yafBin = Join-Path $YafWebDir 'bin'
$forumDir = Join-Path $MojoPortalWebDir $ForumFolder
$webConfigPath = Join-Path $MojoPortalWebDir 'Web.config'

if (-not (Test-Path (Join-Path $mojoBin 'mojoPortal.Web.dll'))) { throw "No mojoPortal site found in $MojoPortalWebDir" }

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
$msbuild = if (Test-Path $vswhere) {
    & $vswhere -latest -prerelease -products * -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\MSBuild.exe' | Select-Object -First 1
}

if ($BuildYaf) {
    if (-not $msbuild) { throw 'MSBuild not found' }

    # the real path, not the yafsrc junction: the solution references ..\tests
    $yafSrcDir = Get-Item (Split-Path $YafWebDir -Parent)
    $yafSrcPath = if ($yafSrcDir.Target) { @($yafSrcDir.Target)[0] } else { $yafSrcDir.FullName }
    $yafSolution = Join-Path $yafSrcPath 'YAF.NET-SqlServer.slnx'

    # the restore does not restore the packages.config packages (e.g. StackTraceBeautify of YAF-SqlServer.csproj),
    # they must go to yafsrc\packages (the HintPath location) - as in the YAFNET-DNN BuildModule.bat
    Write-Host 'Restoring the YAF.NET packages...' -ForegroundColor Cyan
    & $msbuild (Join-Path $yafSrcPath 'YetAnotherForum.NET\YAF-SqlServer.csproj') -t:restore -p:RestorePackagesConfig=true "-p:SolutionDir=$yafSrcPath\\" -nologo -v:minimal
    if ($LASTEXITCODE -ne 0) { throw 'YAF.NET package restore failed' }

    Write-Host "Building YAF.NET ($yafSolution)..." -ForegroundColor Cyan
    & $msbuild $yafSolution /restore /m /nologo /v:minimal /p:Configuration=Debug "/p:Platform=Any CPU" /p:WarningLevel=0 /clp:ErrorsOnly
    if ($LASTEXITCODE -ne 0) { throw 'YAF.NET build failed' }
}

if (-not (Test-Path (Join-Path $yafBin 'YAF.Core.dll'))) { throw "No built YAF.NET found in $YafWebDir (use -BuildYaf or build yafsrc\YAF.NET-SqlServer.slnx)" }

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

# ---------------------------------------------------------------------------------------------------------
# 1. build the module
# ---------------------------------------------------------------------------------------------------------
if (-not $SkipBuild) {
    if (-not $msbuild) { throw 'MSBuild not found' }

    Write-Host "Building YAF.MojoPortal.Module ($Configuration)..." -ForegroundColor Cyan
    & $msbuild (Join-Path $projectDir 'YAF.MojoPortal.Module.csproj') /restore /nologo /v:minimal "/p:Configuration=$Configuration" "/p:YafWebDir=$YafWebDir\" "/p:MojoPortalWebDir=$MojoPortalWebDir\"
    if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
}

$moduleDll = Join-Path $projectDir "bin\$Configuration\YAF.MojoPortal.Module.dll"
if (-not (Test-Path $moduleDll)) { throw "$moduleDll not found (build the project or remove -SkipBuild)" }

# ---------------------------------------------------------------------------------------------------------
# 2. assemblies
# ---------------------------------------------------------------------------------------------------------
Write-Host 'Copying the assemblies...' -ForegroundColor Cyan

# not needed / must not be deployed into mojoPortal
$excluded = @(
    'Lucene.Net*.dll',            # mojoPortal uses Lucene.Net 3.0.3 (same file name), the forum search uses the database
    'J2N.dll',                    # Lucene.Net 4.8 dependency
    'System.Web.dll',             # part of the framework
    'YAF.Data.MySql.dll', 'YAF.Data.PostgreSQL.dll', 'YAF.Data.Sqlite.dll',
    'ServiceStack.OrmLite.MySql*.dll', 'ServiceStack.OrmLite.PostgreSQL*.dll', 'ServiceStack.OrmLite.Sqlite*.dll',
    'YAF.UrlRewriter.dll'         # the forum uses the urls of the mojoPortal page
)

# the assemblies of the forum: file name -> highest version YAF references (for the binding redirects)
$deployed = @{}

Get-ChildItem $yafBin -Filter *.dll | Where-Object {
    $name = $_.Name
    -not ($excluded | Where-Object { $name -like $_ })
} | ForEach-Object {
    $target = Join-Path $mojoBin $_.Name
    $sourceVersion = Get-AssemblyVersion $_.FullName
    $copy = $true

    if ((Test-Path $target) -and $_.Name -notlike 'YAF*') {
        # an assembly of mojoPortal is never replaced (a rebuild of mojoPortal would bring its version back):
        # the binding redirect points the YAF references to the version of mojoPortal
        $copy = $false
        $targetVersion = Get-AssemblyVersion $target

        if ($targetVersion -and $sourceVersion -and $targetVersion -lt $sourceVersion) {
            Write-Warning "  $($_.Name): mojoPortal has $targetVersion, YAF was built with $sourceVersion - redirected to $targetVersion"
        }
    }

    $deployed[$_.Name] = $sourceVersion

    if ($copy) {
        Copy-Item $_.FullName $target -Force

        $pdb = [IO.Path]::ChangeExtension($_.FullName, '.pdb')
        if ($_.Name -like 'YAF*' -and (Test-Path $pdb)) { Copy-Item $pdb $mojoBin -Force }

        Write-Verbose "  $($_.Name) $sourceVersion"
    }
}

Copy-Item $moduleDll $mojoBin -Force
$modulePdb = [IO.Path]::ChangeExtension($moduleDll, '.pdb')
if (Test-Path $modulePdb) { Copy-Item $modulePdb $mojoBin -Force }

# ---------------------------------------------------------------------------------------------------------
# 3. YAF web files (pages, controls, scripts, themes, languages) -> <site>\yaf\
# ---------------------------------------------------------------------------------------------------------
Write-Host "Copying the YAF web files to $forumDir..." -ForegroundColor Cyan

New-Item -ItemType Directory -Force -Path $forumDir | Out-Null

foreach ($folder in 'Content', 'controls', 'Dialogs', 'Images', 'languages', 'Pages', 'Resources', 'Scripts') {
    $source = Join-Path $YafWebDir $folder
    if (-not (Test-Path $source)) { continue }

    # robocopy exit codes below 8 are success
    robocopy $source (Join-Path $forumDir $folder) /E /NFL /NDL /NJH /NJS /NP /XF *.cs *.ts *.scss *.less *.user | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copying $folder failed (robocopy $LASTEXITCODE)" }
}

# the install data (BBCode extensions, spam words) - not the install wizard, the module installs the forum
New-Item -ItemType Directory -Force -Path (Join-Path $forumDir 'install') | Out-Null
Copy-Item (Join-Path $YafWebDir 'install\*.xml') (Join-Path $forumDir 'install') -Force

# the error page of YAF (database connection errors)
Copy-Item (Join-Path $YafWebDir 'error.aspx') $forumDir -Force

# the upload folder (attachments, albums, avatars) - needs write permission for the application pool
New-Item -ItemType Directory -Force -Path (Join-Path $forumDir 'uploads') | Out-Null

Copy-Item (Join-Path $projectDir 'yaf\web.config') (Join-Path $forumDir 'web.config') -Force

# ---------------------------------------------------------------------------------------------------------
# 4. the mojoPortal feature
# ---------------------------------------------------------------------------------------------------------
Write-Host 'Copying the mojoPortal feature...' -ForegroundColor Cyan

New-Item -ItemType Directory -Force -Path (Join-Path $MojoPortalWebDir 'YafForum') | Out-Null
Copy-Item (Join-Path $projectDir 'YafForum\*.ascx'), (Join-Path $projectDir 'YafForum\*.css') (Join-Path $MojoPortalWebDir 'YafForum') -Force
Copy-Item (Join-Path $projectDir 'App_GlobalResources\*.resx') (Join-Path $MojoPortalWebDir 'App_GlobalResources') -Force
robocopy (Join-Path $projectDir 'Setup') (Join-Path $MojoPortalWebDir 'Setup') /E /NFL /NDL /NJH /NJS /NP | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Copying the setup files failed (robocopy $LASTEXITCODE)" }

# ---------------------------------------------------------------------------------------------------------
# 5. Web.config
# ---------------------------------------------------------------------------------------------------------
Write-Host 'Updating Web.config...' -ForegroundColor Cyan

$backup = "$webConfigPath.$(Get-Date -Format 'yyyyMMdd-HHmmss').bak"
Copy-Item $webConfigPath $backup
Write-Host "  backup: $backup"

$xml = New-Object Xml.XmlDocument
$xml.PreserveWhitespace = $true
$xml.Load($webConfigPath)

$configRoot = $xml.DocumentElement
$originalXml = $xml.OuterXml

# keep the encoding of the file (with or without byte order mark)
$bytes = [IO.File]::ReadAllBytes($webConfigPath)
$hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF

function Get-Indent([Xml.XmlNode] $node) {
    $depth = 0
    while ($node.ParentNode -and $node.ParentNode -isnot [Xml.XmlDocument]) { $depth++; $node = $node.ParentNode }
    return '  ' * $depth
}

# appends a child element on its own, indented line
function Add-Child([Xml.XmlNode] $parent, [Xml.XmlNode] $child) {
    $parentIndent = Get-Indent $parent
    $last = $parent.LastChild

    if ($last -and ($last.NodeType -eq 'Whitespace' -or $last.NodeType -eq 'SignificantWhitespace')) {
        # before the indentation of the closing tag
        [void] $parent.InsertBefore($xml.CreateWhitespace("`r`n$parentIndent  "), $last)
        [void] $parent.InsertBefore($child, $last)
    } else {
        [void] $parent.AppendChild($xml.CreateWhitespace("`r`n$parentIndent  "))
        [void] $parent.AppendChild($child)
        [void] $parent.AppendChild($xml.CreateWhitespace("`r`n$parentIndent"))
    }
}

function Get-OrCreateElement([Xml.XmlNode] $parent, [string] $name, [string] $namespace = $null) {
    $node = $parent.ChildNodes | Where-Object { $_.LocalName -eq $name } | Select-Object -First 1
    if (-not $node) {
        $node = if ($namespace) { $xml.CreateElement($name, $namespace) } else { $xml.CreateElement($name) }
        Add-Child $parent $node
    }

    # the comma keeps PowerShell from enumerating the child nodes of the element
    return ,$node
}

# app settings that are not in the user.config of mojoPortal
$appSettings = Get-OrCreateElement $configRoot 'appSettings'
$userConfigKeys = @()
$userConfigFile = $appSettings.GetAttribute('file')
$userConfig = $null

if ($userConfigFile -and (Test-Path (Join-Path $MojoPortalWebDir $userConfigFile))) {
    $userConfig = [xml](Get-Content (Join-Path $MojoPortalWebDir $userConfigFile) -Raw)
    $userConfigKeys = @($userConfig.SelectNodes('//add') | ForEach-Object { $_.GetAttribute('key') })
}

$yafSettings = [ordered]@{
    'YAF.AppRoot'                  = "~/$ForumFolder/"
    'YAF.BoardID'                  = '1'
    'YAF.ConnectionStringName'     = 'yafnet'
    'YAF.DatabaseObjectQualifier'  = 'yaf_'
    'YAF.DatabaseOwner'            = 'dbo'
    'YAF.EnableURLRewriting'       = 'false'
    'YAF.AllowLoginAndLogoff'      = 'false'
    'YAF.ShowToolBar'              = 'true'
    # YAF.Core contains an OWIN startup (cookie authentication of the standalone forum), mojoPortal does the login
    'owin:AutomaticAppStartup'     = 'false'
}

foreach ($key in $yafSettings.Keys) {
    if ($userConfigKeys -contains $key) { continue }

    $existing = $appSettings.SelectSingleNode("add[@key='$key']")
    if ($existing) { continue }

    $add = $xml.CreateElement('add')
    $add.SetAttribute('key', $key)
    $add.SetAttribute('value', $yafSettings[$key])
    Add-Child $appSettings $add
    Write-Host "  appSetting $key = $($yafSettings[$key])"
}

# the connection string of the forum
$connectionStrings = Get-OrCreateElement $configRoot 'connectionStrings'
$yafConnection = $connectionStrings.SelectSingleNode("add[@name='yafnet']")

if (-not $yafConnection) {
    if (-not $ConnectionString) {
        $mojoConnection = $null
        if ($userConfig) { $mojoConnection = $userConfig.SelectSingleNode("//add[@key='MSSQLConnectionString']") }
        if (-not $mojoConnection) { $mojoConnection = $appSettings.SelectSingleNode("add[@key='MSSQLConnectionString']") }
        if (-not $mojoConnection) { throw 'No MSSQLConnectionString found in mojoPortal, use -ConnectionString' }
        $ConnectionString = $mojoConnection.GetAttribute('value')
    }

    $yafConnection = $xml.CreateElement('add')
    $yafConnection.SetAttribute('name', 'yafnet')
    $yafConnection.SetAttribute('connectionString', $ConnectionString)
    $yafConnection.SetAttribute('providerName', 'System.Data.SqlClient')
    Add-Child $connectionStrings $yafConnection
    Write-Host '  connection string yafnet added'
}

# binding redirects: to the version that is in the bin folder now
$asmNamespace = 'urn:schemas-microsoft-com:asm.v1'
$namespaces = New-Object Xml.XmlNamespaceManager $xml.NameTable
$namespaces.AddNamespace('asm', $asmNamespace)

$runtime = Get-OrCreateElement $configRoot 'runtime'
$assemblyBinding = $runtime.SelectSingleNode('asm:assemblyBinding', $namespaces)
if (-not $assemblyBinding) {
    $assemblyBinding = $xml.CreateElement('assemblyBinding', $asmNamespace)
    Add-Child $runtime $assemblyBinding
}

foreach ($dll in $deployed.Keys) {
    $path = Join-Path $mojoBin $dll
    $token = Get-PublicKeyToken $path
    $version = Get-AssemblyVersion $path
    if (-not $token -or -not $version) { continue }

    # the redirect covers the references of YAF (maybe higher than the version in bin) and of mojoPortal
    $maxVersion = @($version, $deployed[$dll]) | Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1

    $name = [IO.Path]::GetFileNameWithoutExtension($dll)

    $dependentAssembly = $assemblyBinding.SelectNodes('asm:dependentAssembly', $namespaces) | Where-Object {
        $identity = $_.SelectSingleNode('asm:assemblyIdentity', $namespaces)
        $identity -and $identity.GetAttribute('name') -ieq $name
    } | Select-Object -First 1

    if ($dependentAssembly) {
        $redirect = $dependentAssembly.SelectSingleNode('asm:bindingRedirect', $namespaces)
        if ($redirect -and $redirect.GetAttribute('newVersion') -eq "$version" -and
            $redirect.GetAttribute('oldVersion') -match '-(.+)$' -and [Version] $Matches[1] -ge $maxVersion) { continue }
        if (-not $redirect) {
            $redirect = $xml.CreateElement('bindingRedirect', $asmNamespace)
            Add-Child $dependentAssembly $redirect
        }
    } else {
        $dependentAssembly = $xml.CreateElement('dependentAssembly', $asmNamespace)
        Add-Child $assemblyBinding $dependentAssembly
        $identity = $xml.CreateElement('assemblyIdentity', $asmNamespace)
        $identity.SetAttribute('name', $name)
        $identity.SetAttribute('publicKeyToken', $token)
        $identity.SetAttribute('culture', 'neutral')
        Add-Child $dependentAssembly $identity
        $redirect = $xml.CreateElement('bindingRedirect', $asmNamespace)
        Add-Child $dependentAssembly $redirect
    }

    $redirect.SetAttribute('oldVersion', "0.0.0.0-$maxVersion")
    $redirect.SetAttribute('newVersion', "$version")
    Write-Host "  binding redirect $name 0.0.0.0-$maxVersion -> $version"
}

if ($xml.OuterXml -eq $originalXml) {
    Remove-Item $backup
    Write-Host '  Web.config is up to date'
} else {
    $writerSettings = New-Object Xml.XmlWriterSettings
    $writerSettings.Encoding = New-Object Text.UTF8Encoding($hasBom)
    $writer = [Xml.XmlWriter]::Create($webConfigPath, $writerSettings)
    try { $xml.Save($writer) } finally { $writer.Dispose() }
}

Write-Host ''
Write-Host 'Done.' -ForegroundColor Green
Write-Host "Next: open <site>/Setup/Default.aspx once (registers the 'YAF.NET Forum' feature), add the feature to a page"
Write-Host 'and open that page as a mojoPortal administrator - the forum database is created on that first visit.'
Write-Host "Make sure the application pool can write to $forumDir\uploads."

# robocopy leaves non-zero (success) exit codes behind
exit 0
