/* Yet Another Forum.NET
 * Copyright (C) 2003-2005 Bjørnar Henden
 * Copyright (C) 2006-2013 Jaben Cargman
 * Copyright (C) 2014-2026 Ingo Herbote
 * https://www.yetanotherforum.net/
 *
 * Licensed to the Apache Software Foundation (ASF) under one
 * or more contributor license agreements.  See the NOTICE file
 * distributed with this work for additional information
 * regarding copyright ownership.  The ASF licenses this file
 * to you under the Apache License, Version 2.0 (the
 * "License"); you may not use this file except in compliance
 * with the License.  You may obtain a copy of the License at

 * https://www.apache.org/licenses/LICENSE-2.0

 * Unless required by applicable law or agreed to in writing,
 * software distributed under the License is distributed on an
 * "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
 * KIND, either express or implied.  See the License for the
 * specific language governing permissions and limitations
 * under the License.
 */

namespace YAF.MojoPortal;

using System.Threading;
using System.Web.UI;

using log4net;

using mojoPortal.Core.Extensions;
using mojoPortal.Web.Components;
using mojoPortal.Web.Framework;

using YAF.Core.Helpers;
using YAF.MojoPortal.Components.Integration;
using YAF.MojoPortal.Components.Rewriter;
using YAF.Web.EventsArgs;
using YAF.Web.Extensions;

using Forum = YAF.Web.Controls.Forum;

/// <summary>
/// The mojoPortal feature (module) that shows a YAF.NET board.
/// </summary>
public partial class YafForumModule : SiteModuleControl, IHaveServiceLocator
{
    /// <summary>
    /// The module setting with the board id.
    /// </summary>
    public const string BoardIdSetting = "YafBoardIdSetting";

    /// <summary>
    /// The module setting if the forum language follows the mojoPortal culture.
    /// </summary>
    public const string InheritLanguageSetting = "YafInheritLanguageSetting";

    /// <summary>
    /// The logger.
    /// </summary>
    private static readonly ILog Log = LogManager.GetLogger(typeof(YafForumModule));

    /// <summary>
    /// The forum control.
    /// </summary>
    private Forum forum;

    /// <summary>
    /// The board id.
    /// </summary>
    private int boardId;

    /// <summary>
    /// Gets the service locator.
    /// </summary>
    public IServiceLocator ServiceLocator => BoardContext.Current.ServiceLocator;

    /// <summary>
    /// Raises the <see cref="E:System.Web.UI.Control.Init"/> event.
    /// </summary>
    /// <param name="e">The event arguments.</param>
    protected override void OnInit(EventArgs e)
    {
        base.OnInit(e);

        if (this.ModuleConfiguration != null)
        {
            this.Title = this.ModuleConfiguration.ModuleTitle;
            this.Description = this.ModuleConfiguration.FeatureName;
        }

        this.pnlOuterWrap.SetOrAppendCss(this.Settings.ParseString("CustomCssClassSetting"));

        this.boardId = this.Settings.ParseInt32(BoardIdSetting, 1);

        try
        {
            if (!this.EnsureForumInstalled())
            {
                return;
            }

            this.Get<ControlSettings>().BoardID = this.boardId;

            // the forum links point to this page
            this.Context.Items[MojoPortalUrlBuilder.CurrentPageUrlKey] = SiteUtils.GetCurrentPageUrl();

            this.RunStartupServices();

            this.SynchronizeCurrentUser();

            this.SaveForumPage();

            if (this.Settings.ParseBool(InheritLanguageSetting, true))
            {
                this.OverrideLanguage();
            }

            this.forum = new Forum { BoardID = this.boardId };

            this.forum.PageTitleSet += this.ForumPageTitleSet;

            this.phForum.Controls.Add(this.forum);

            if (this.IsEditable)
            {
                this.Title1.EditUrl = this.Get<LinkBuilder>().GetLink(ForumPages.Admin_Admin);
                this.Title1.EditText = "Forum Administration";
            }
        }
        catch (ThreadAbortException)
        {
            // redirect
            throw;
        }
        catch (Exception exception)
        {
            Log.Error("YAF.NET forum module failed to load", exception);

            this.ShowMessage(
                WebUser.IsAdmin
                    ? $"The forum could not be loaded: {HttpUtility.HtmlEncode(exception.Message)} (see the system log for details)."
                    : "The forum is currently not available.",
                "danger");
        }
    }

    /// <summary>
    /// Shows a message instead of the forum.
    /// </summary>
    /// <param name="message">The (html) message.</param>
    /// <param name="type">The bootstrap alert type.</param>
    private void ShowMessage(string message, string type = "info")
    {
        this.phForum.Controls.Clear();
        this.phForum.Controls.Add(new LiteralControl($"""<div class="alert alert-{type}">{message}</div>"""));
    }

    /// <summary>
    /// Installs the forum database on the first visit of an administrator.
    /// </summary>
    /// <returns>If the forum is installed.</returns>
    private bool EnsureForumInstalled()
    {
        var installService = this.Get<InstallService>();

        if (installService.IsForumInstalled)
        {
            return true;
        }

        if (!WebUser.IsAdmin)
        {
            this.ShowMessage("The forum is not set up yet. Please sign in as an administrator to install it.");
            return false;
        }

        var siteUser = SiteUtils.GetCurrentSiteUser();

        if (siteUser is null)
        {
            return false;
        }

        Log.Info("Installing the YAF.NET database");

        // create (or upgrade) the forum tables
        installService.InitializeDatabase();

        // the board settings are not there before the board (loading them throws)
        try
        {
            _ = BoardContext.Current.BoardSettings.BoardId;
        }
        catch (Exception)
        {
            BoardContext.Current.BoardSettings = new BoardSettings();
        }

        var aspNetUser = MojoPortalUserSync.EnsureAspNetUser(siteUser);

        var culture = Thread.CurrentThread.CurrentUICulture.Name;

        installService.InitializeForum(
            Guid.NewGuid(),
            $"{this.siteSettings.SiteName} Forum",
            culture.IsSet() ? culture : "en-US",
            this.siteSettings.DefaultEmailFromAddress,
            "YAFLogo.svg",
            BaseUrlBuilder.GetBaseUrlFromVariables(),
            aspNetUser.UserName,
            aspNetUser.Email,
            aspNetUser.Id);

        var newBoardId = BoardContext.Current.BoardSettings.BoardId;

        // the login roles of the forum groups
        this.Get<IAspNetRolesHelper>().SyncRoles(newBoardId);

        var prefix = Config.CreateDistinctRoles ? "YAF " : string.Empty;

        if (!this.Get<IAspNetRolesHelper>().IsUserInRole(aspNetUser, $"{prefix}Administrators"))
        {
            this.Get<IAspNetRolesHelper>().AddUserToRole(aspNetUser, $"{prefix}Administrators");
        }

        Log.Info($"YAF.NET board {newBoardId} created");

        // start with a clean request
        this.Response.Redirect(this.Request.RawUrl, true);

        return false;
    }

    /// <summary>
    /// Synchronizes the current mojoPortal user with the forum.
    /// </summary>
    private void SynchronizeCurrentUser()
    {
        if (!this.Request.IsAuthenticated)
        {
            return;
        }

        var siteUser = SiteUtils.GetCurrentSiteUser();

        if (siteUser is null)
        {
            return;
        }

        MojoPortalUserSync.Synchronize(this.boardId, siteUser);
    }

    /// <summary>
    /// Saves this page as the page of the board (used for the links outside of this module, e.g. in emails).
    /// </summary>
    private void SaveForumPage()
    {
        if (this.currentPage is null || this.siteSettings is null)
        {
            return;
        }

        var boardSettings = this.Get<BoardSettingsService>().LoadBoardSettings(this.boardId, null);

        if (boardSettings.DNNPageTab == this.currentPage.PageId && boardSettings.DNNPortalId == this.siteSettings.SiteId)
        {
            return;
        }

        // the board is shown on more than one page: keep the saved page while it exists
        if (boardSettings.DNNPageTab > 0 && boardSettings.DNNPortalId == this.siteSettings.SiteId
                                         && new PageSettings(this.siteSettings.SiteId, boardSettings.DNNPageTab).PageId > 0)
        {
            return;
        }

        boardSettings.DNNPageTab = this.currentPage.PageId;
        boardSettings.DNNPortalId = this.siteSettings.SiteId;

        // guests that need to log in go to the mojoPortal login (and back to the forum)
        if (boardSettings.CustomLoginRedirectUrl.IsNotSet())
        {
            boardSettings.CustomLoginRedirectUrl = PageUrlService.GetLoginLink(this.Request.RawUrl.Split('?')[0]);
        }

        this.Get<BoardSettingsService>().SaveRegistry(boardSettings);

        MojoPortalUrlBuilder.ClearCache(this.boardId);
    }

    /// <summary>
    /// Uses the language of the mojoPortal culture for the forum (if YAF has it, otherwise english).
    /// </summary>
    private void OverrideLanguage()
    {
        try
        {
            var cultureName = Thread.CurrentThread.CurrentUICulture.Name;

            var cultures = StaticDataHelper.Cultures();

            var culture = cultures.FirstOrDefault(c => c.CultureTag.Equals(cultureName, StringComparison.OrdinalIgnoreCase))
                          ?? cultures.FirstOrDefault(
                              c => c.CultureTag.StartsWith(
                                  Thread.CurrentThread.CurrentUICulture.TwoLetterISOLanguageName,
                                  StringComparison.OrdinalIgnoreCase));

            BoardContext.Current.BoardSettings.Language = culture?.CultureFile ?? "english.json";
        }
        catch (Exception)
        {
            BoardContext.Current.BoardSettings.Language = "english.json";
        }
    }

    /// <summary>
    /// Uses the title of the forum page as page title.
    /// </summary>
    /// <param name="sender">The sender.</param>
    /// <param name="e">The event arguments.</param>
    private void ForumPageTitleSet(object sender, ForumPageTitleArgs e)
    {
        this.Page.Title = BoardContext.Current.CurrentForumPage.GeneratePageTitle();
    }
}
