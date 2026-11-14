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

namespace YAF.MojoPortal.Components.Rewriter;

using System.Web.Caching;

/// <summary>
/// Builds the forum links: the url of the mojoPortal page with the forum module plus the forum parameters,
/// e.g. <c>/forum?g=Topics&amp;f=2</c> or <c>/Default.aspx?pageid=5&amp;g=Topics&amp;f=2</c>.
/// </summary>
/// <remarks>
/// While the forum module is rendered, the url of the current page is used. Otherwise (e.g. links in
/// notification emails or in Web API calls) the page saved in the board settings is used
/// (<see cref="BoardSettings.DNNPageTab"/> / <see cref="BoardSettings.DNNPortalId"/>, the "portal page" settings
/// that were introduced for DNN, hold the mojoPortal page id and site id).
/// </remarks>
[ExportService(ServiceLifetimeScope.Singleton)]
public class MojoPortalUrlBuilder : BaseUrlBuilder
{
    /// <summary>
    /// The request item key of the url of the current forum page (set by the forum module).
    /// </summary>
    public const string CurrentPageUrlKey = "YAF.MojoPortal.ForumPageUrl";

    /// <inheritdoc />
    public override string BuildUrl(string url)
    {
        return BuildUrlComplete(GetBoardSettings(null), url, false);
    }

    /// <inheritdoc />
    public override string BuildUrl(object boardSettings, string url)
    {
        return BuildUrlComplete(GetBoardSettings(boardSettings), url, false);
    }

    /// <inheritdoc />
    public override string BuildUrlFull(string url)
    {
        return BuildUrlComplete(GetBoardSettings(null), url, true);
    }

    /// <summary>
    /// Clears the cached forum page urls (after the forum page was changed).
    /// </summary>
    /// <param name="boardId">The board id.</param>
    public static void ClearCache(int boardId)
    {
        HttpRuntime.Cache.Remove(GetCacheKey(boardId));
    }

    /// <summary>
    /// Builds the url.
    /// </summary>
    /// <param name="boardSettings">The board settings.</param>
    /// <param name="url">The forum parameters.</param>
    /// <param name="fullUrl">If the url should include the server.</param>
    /// <returns>The url.</returns>
    private static string BuildUrlComplete(BoardSettings boardSettings, string url, bool fullUrl)
    {
        var pageUrl = GetForumPageUrl(boardSettings);

        if (url.IsSet())
        {
            pageUrl = $"{pageUrl}{(pageUrl.Contains("?") ? "&" : "?")}{url}";
        }

        if (!fullUrl || pageUrl.StartsWith("http://", StringComparison.OrdinalIgnoreCase)
                     || pageUrl.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
        {
            return pageUrl;
        }

        return $"{BaseUrl}{pageUrl}";
    }

    /// <summary>
    /// Gets the url of the mojoPortal page with the forum.
    /// </summary>
    /// <param name="boardSettings">The board settings.</param>
    /// <returns>The url of the page.</returns>
    private static string GetForumPageUrl(BoardSettings boardSettings)
    {
        var context = HttpContext.Current;

        if (context?.Items[CurrentPageUrlKey] is string currentPageUrl)
        {
            return currentPageUrl;
        }

        var boardId = boardSettings?.BoardId ?? 1;

        var cacheKey = GetCacheKey(boardId);

        if (HttpRuntime.Cache[cacheKey] is string cachedUrl)
        {
            return cachedUrl;
        }

        var pageUrl = string.Empty;

        if (boardSettings is { DNNPageTab: > 0, DNNPortalId: > 0 })
        {
            try
            {
                var pageSettings = new PageSettings(boardSettings.DNNPortalId, boardSettings.DNNPageTab);

                if (pageSettings.PageId > 0)
                {
                    pageUrl = SiteUtils.GetPageUrl(pageSettings);
                }
            }
            catch (Exception)
            {
                pageUrl = string.Empty;
            }
        }

        if (pageUrl.IsNotSet())
        {
            // not known yet (the forum module was never shown): the site root
            return VirtualPathUtility.ToAbsolute("~/");
        }

        HttpRuntime.Cache.Insert(
            cacheKey,
            pageUrl,
            null,
            DateTime.UtcNow.AddMinutes(10),
            Cache.NoSlidingExpiration);

        return pageUrl;
    }

    /// <summary>
    /// Gets the board settings.
    /// </summary>
    /// <param name="boardSettings">The board settings (if known).</param>
    /// <returns>The board settings.</returns>
    private static BoardSettings GetBoardSettings(object boardSettings)
    {
        if (boardSettings is BoardSettings settings)
        {
            return settings;
        }

        try
        {
            return BoardContext.Current?.BoardSettings;
        }
        catch (Exception)
        {
            return null;
        }
    }

    /// <summary>
    /// Gets the cache key of the forum page url.
    /// </summary>
    /// <param name="boardId">The board id.</param>
    /// <returns>The cache key.</returns>
    private static string GetCacheKey(int boardId)
    {
        return $"YAF.MojoPortal.ForumPageUrl.{boardId}";
    }
}
