# YAF.NET {version} for mojoPortal ({database}) - Installation

Adds the **YAF.NET Forum** feature to mojoPortal: put it on a page and the forum runs inside that page,
with the mojoPortal login, users and roles.

Requirements: mojoPortal 4.x (.NET Framework 4.8.1). This package is for **{database}** - use it with the
mojoPortal edition for {database} (`mojoportal-{db}-<version>.zip`), there is a YAF.NET package for each
mojoPortal edition (mssql, mysql, pgsql, sqlite).

The package:

| | |
|--|--|
| `Install-YafMojoPortal.ps1` | installs the package into a site |
| `files\` | the files for the web root of the site |
| `web.config-changes.xml` | the Web.config changes (for a manual installation) |
| `package.json` | version and database of the package (used by the install script) |

## Installation with the script

Extract the zip and run in PowerShell (on the server, as a user that can write to the site):

```powershell
.\Install-YafMojoPortal.ps1 -MojoPortalWebDir C:\inetpub\mojoportal
```

The script copies the files, keeps the assemblies mojoPortal already has, and updates the `Web.config`
(a backup `Web.config.<date>.bak` is made).

The forum database:

* **SQL Server, MySQL, PostgreSQL**: the forum tables (prefix `yaf_`) go into the mojoPortal database (the
  connection string of mojoPortal is used). For MySQL the forum connection uses `CharSet=utf8mb4` (4 byte UTF-8,
  e.g. emojis in posts) instead of the `Charset=utf8` of mojoPortal - set it too for a manual installation.
* **SQLite**: the forum gets its own database file `App_Data\yaf.db` (mojoPortal uses another SQLite library
  for its database, both should not write the same file).

For another database use `-ConnectionString "..."`.

Continue with **After the installation**.

## Manual installation

1. Copy the content of `files\` into the web root of the site, **but not the assemblies in `files\bin\` that
   already exist in the `bin` folder of the site** - mojoPortal keeps its own versions. Always copy the
   `YAF*.dll` files (for SQLite also `System.Data.SQLite.dll` and the sub folder `files\bin\runtimes\`).
2. Create the folder `yaf\uploads` (for SQLite also `App_Data`).
3. Merge the settings of `web.config-changes.xml` into the `Web.config` of the site (app settings,
   connection string, binding redirects - see the comments in the file).

## After the installation

1. Open `/Setup/Default.aspx` of the site once - mojoPortal registers the feature
   ("Configuring YAF.NET Forum").
2. Add the **YAF.NET Forum** feature to a page and open the page **as a mojoPortal administrator**: the
   forum database and the board are created on that first visit, the administrator becomes the forum
   host admin.
3. The application pool needs write access to `yaf\uploads` (attachments, albums, avatars), for SQLite also
   to `App_Data` (the database file).

## Update

Install the package of the new version the same way (script or manual). The forum database is upgraded
automatically on the next visit.

**MySQL**, update from a version before 3.2.22: the forum uses another driver (MySqlConnector). A few options of
the `yafnet` connection string are different (e.g. `SslMode` instead of `ssl-mode`) and an unknown option is an
error, see https://mysqlconnector.net/connection-options/.

## Module settings

| Setting | |
|---------|--|
| Forum Board ID | the YAF board of the module (default 1) |
| Use the language of the site | the forum language follows the mojoPortal culture (when YAF has the language) |

## Users and roles

* mojoPortal does the login; the forum users are created and updated from the mojoPortal users.
* mojoPortal `Admins` are forum host admins and members of the forum group `Administrators`.
* To map a mojoPortal role, create a forum group with **the same name** as the role - the membership then
  follows mojoPortal. Forum groups without a matching role are managed in the forum only.

## Uninstall

Remove the feature from the pages, delete `yaf\`, `YafForum\`, `Setup\applications\yafnet\`,
`App_GlobalResources\YafForumResources.resx` and `bin\YAF*.dll`, and restore the `Web.config` from the backup.
The forum tables (`yaf_*`, also the login accounts `yaf_AspNet*`) stay in the database (with SQLite: `App_Data\yaf.db`).

More information: https://github.com/YAFNET/YAFNET-mojoPortal
