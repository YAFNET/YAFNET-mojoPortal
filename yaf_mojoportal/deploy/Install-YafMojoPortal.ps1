<#
.SYNOPSIS
    Installs (or updates) YAF.NET for mojoPortal into a mojoPortal web site.

.DESCRIPTION
    Run from the extracted package (YAF-mojoPortal-<version>.zip), no build tools or source code needed:

    1. copies the files of the package (files\) into the site: the YAF web files (yaf\), the mojoPortal
       feature (YafForum\, App_GlobalResources\, Setup\) and the assemblies (bin\).
       An assembly that already exists in mojoPortal is never replaced (except the YAF assemblies), the YAF
       references are redirected to it,
    2. updates <site>\Web.config (a backup is made first): YAF app settings, the "yafnet" connection string
       and the binding redirects of the assemblies.

    The script can be run again for updates. Afterwards open <site>/Setup/Default.aspx once, so mojoPortal
    registers the "YAF.NET Forum" feature.

.PARAMETER MojoPortalWebDir
    The mojoPortal web root (the folder with Web.config and bin).

.PARAMETER ConnectionString
    The connection string of the forum database. Default: the connection string of mojoPortal for the database
    of the package (MSSQLConnectionString, MySqlConnectionString, PostgreSQLConnectionString - the forum tables,
    prefix "yaf_", are created in the mojoPortal database), for SQLite an own database file App_Data\yaf.db.

.PARAMETER PackageDir
    The extracted package (default: the folder of this script).

.EXAMPLE
    .\Install-YafMojoPortal.ps1 -MojoPortalWebDir C:\inetpub\mojoportal
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $MojoPortalWebDir,
    [string] $ConnectionString,
    [string] $PackageDir = $PSScriptRoot
)

$ErrorActionPreference = 'Stop'

$MojoPortalWebDir = (Resolve-Path $MojoPortalWebDir).Path
$filesDir = Join-Path (Resolve-Path $PackageDir).Path 'files'

$mojoBin = Join-Path $MojoPortalWebDir 'bin'
$packageBin = Join-Path $filesDir 'bin'
$forumDir = Join-Path $MojoPortalWebDir 'yaf'
$webConfigPath = Join-Path $MojoPortalWebDir 'Web.config'

if (-not (Test-Path (Join-Path $mojoBin 'mojoPortal.Web.dll'))) { throw "No mojoPortal site found in $MojoPortalWebDir" }
if (-not (Test-Path (Join-Path $packageBin 'YAF.MojoPortal.Module.dll'))) { throw "No YAF.NET for mojoPortal package found in $PackageDir" }

$package = Get-Content (Join-Path $PackageDir 'package.json') -Raw | ConvertFrom-Json

Write-Host "YAF.NET $($package.version) for mojoPortal ($($package.databaseName))" -ForegroundColor Cyan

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
# 1. assemblies
# ---------------------------------------------------------------------------------------------------------
Write-Host 'Copying the assemblies...' -ForegroundColor Cyan

# the assemblies of the forum: file name -> version of the package (for the binding redirects)
$deployed = @{}

Get-ChildItem $packageBin -Filter *.dll | ForEach-Object {
    $target = Join-Path $mojoBin $_.Name
    $sourceVersion = Get-AssemblyVersion $_.FullName
    $copy = $true

    # (System.Data.SQLite is only used by the forum, mojoPortal has Mono.Data.Sqlite: an update replaces it)
    if ((Test-Path $target) -and $_.Name -notlike 'YAF*' -and $_.Name -ne 'System.Data.SQLite.dll') {
        # an assembly of mojoPortal is never replaced (an update of mojoPortal would bring its version back):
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
        if (Test-Path $pdb) { Copy-Item $pdb $mojoBin -Force }

        Write-Verbose "  $($_.Name) $sourceVersion"
    }
}

# the native libraries of a database client in sub folders (e.g. runtimes\win-x64\native\e_sqlite3.dll of
# System.Data.SQLite) - only together with the assembly of the package
Get-ChildItem $packageBin -Directory | ForEach-Object {
    $owner = if ((Get-ChildItem $_.FullName -Recurse -Filter 'e_sqlite3.dll')) { 'System.Data.SQLite.dll' } else { $null }

    if ($owner -and (Get-AssemblyVersion (Join-Path $mojoBin $owner)) -ne (Get-AssemblyVersion (Join-Path $packageBin $owner))) {
        Write-Warning "  bin\$($_.Name): the site has another $owner, the native libraries are not copied"
        return
    }

    robocopy $_.FullName (Join-Path $mojoBin $_.Name) /E /NFL /NDL /NJH /NJS /NP | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "Copying bin\$($_.Name) failed (robocopy $LASTEXITCODE)" }
}

# ---------------------------------------------------------------------------------------------------------
# 2. the web files: YAF (yaf\) and the mojoPortal feature (YafForum\, App_GlobalResources\, Setup\)
# ---------------------------------------------------------------------------------------------------------
Write-Host 'Copying the web files...' -ForegroundColor Cyan

# robocopy exit codes below 8 are success
robocopy $filesDir $MojoPortalWebDir /E /NFL /NDL /NJH /NJS /NP /XD (Join-Path $filesDir 'bin') | Out-Null
if ($LASTEXITCODE -ge 8) { throw "Copying the files failed (robocopy $LASTEXITCODE)" }

# the upload folder (attachments, albums, avatars) - needs write permission for the application pool
New-Item -ItemType Directory -Force -Path (Join-Path $forumDir 'uploads') | Out-Null

# ---------------------------------------------------------------------------------------------------------
# 3. Web.config
# ---------------------------------------------------------------------------------------------------------
Write-Host 'Updating Web.config...' -ForegroundColor Cyan

$backup = "$webConfigPath.$(Get-Date -Format 'yyyyMMdd-HHmmss').bak"
Copy-Item $webConfigPath $backup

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
    'YAF.AppRoot'                  = '~/yaf/'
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
        if ($package.mojoConnectionStringKey) {
            # the database of mojoPortal
            $key = $package.mojoConnectionStringKey
            $mojoConnection = $null
            if ($userConfig) { $mojoConnection = $userConfig.SelectSingleNode("//add[@key='$key']") }
            if (-not $mojoConnection) { $mojoConnection = $appSettings.SelectSingleNode("add[@key='$key']") }
            if (-not $mojoConnection) { throw "No $key found in mojoPortal, use -ConnectionString" }
            $ConnectionString = $mojoConnection.GetAttribute('value')
        } else {
            $ConnectionString = $package.defaultConnectionString
        }

        # MySQL: the forum needs the 4 byte UTF-8 (utf8mb4, e.g. emojis in posts - the YAF tables are utf8mb4),
        # the connection string of mojoPortal uses "Charset=utf8" (3 bytes)
        if ($package.database -eq 'mysql') {
            if ($ConnectionString -match '(?i)\bchar\s*set\s*=') {
                $ConnectionString = $ConnectionString -replace '(?i)\b(char\s*set)\s*=\s*[^;]*', 'CharSet=utf8mb4'
            } else {
                $ConnectionString = "$($ConnectionString.TrimEnd(';'));CharSet=utf8mb4;"
            }
        }
    }

    $yafConnection = $xml.CreateElement('add')
    $yafConnection.SetAttribute('name', 'yafnet')
    $yafConnection.SetAttribute('connectionString', $ConnectionString)
    $yafConnection.SetAttribute('providerName', $package.providerName)
    Add-Child $connectionStrings $yafConnection
    Write-Host "  connection string yafnet added ($($package.providerName))"
} elseif ($yafConnection.GetAttribute('providerName') -ne $package.providerName) {
    Write-Warning "  the connection string yafnet uses $($yafConnection.GetAttribute('providerName')), the package is for $($package.providerName) - the connection string is not changed"
}

# the database file of SQLite (|DataDirectory| is App_Data)
if ($yafConnection.GetAttribute('connectionString') -like '*|DataDirectory|*') {
    New-Item -ItemType Directory -Force -Path (Join-Path $MojoPortalWebDir 'App_Data') | Out-Null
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
    Write-Host "  backup: $backup"
}

Write-Host ''
Write-Host 'Done.' -ForegroundColor Green
Write-Host "Next: open <site>/Setup/Default.aspx once (registers the 'YAF.NET Forum' feature), add the feature to a page"
Write-Host 'and open that page as a mojoPortal administrator - the forum database is created on that first visit.'
Write-Host "Make sure the application pool can write to $forumDir\uploads$(if ($package.database -eq 'sqlite') { " and $MojoPortalWebDir\App_Data" })."

# robocopy leaves non-zero (success) exit codes behind
exit 0
