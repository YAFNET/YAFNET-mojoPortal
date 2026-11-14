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

namespace YAF.MojoPortal.Components.Web;

using System.Diagnostics;
using System.Web.Http;

using Autofac;

using Microsoft.Owin.Security.DataProtection;

using YAF.Core;
using YAF.Core.Context.Start;
using YAF.Core.Helpers;
using YAF.Types.EventProxies;
using YAF.Types.Interfaces.Events;

/// <summary>
/// The YAF http module inside mojoPortal (registered by <see cref="YafPreApplicationStart"/>).
/// </summary>
/// <remarks>
/// <list type="bullet">
/// <item>initializes YAF once (what the YAF global.asax and OWIN startup do in a standalone forum),</item>
/// <item>maps the YAF Web API calls (<c>~/yaf/api/...</c>, YAF calls its api below the forum folder) to the
/// Web API attribute routes of the YAF controllers (<c>~/api/...</c>).</item>
/// </list>
/// </remarks>
public class YafMojoPortalHttpModule : IHttpModule
{
    /// <summary>
    /// The request item key that marks a YAF api request.
    /// </summary>
    private const string YafApiRequestKey = "YAF.MojoPortal.ApiRequest";

    /// <summary>
    /// The lock for the initialization.
    /// </summary>
    private static readonly object InitLock = new();

    /// <summary>
    /// If YAF was initialized.
    /// </summary>
    private static bool initialized;

    /// <summary>
    /// The app relative path of the YAF api (e.g. "~/yaf/api/").
    /// </summary>
    private static string yafApiPath;

    /// <summary>
    /// Checks if the request is a call of the YAF api.
    /// </summary>
    /// <param name="context">The http context.</param>
    /// <returns>If it is a YAF api request.</returns>
    public static bool IsYafApiRequest(HttpContextBase context)
    {
        return context?.Items[YafApiRequestKey] is true;
    }

    /// <inheritdoc />
    public void Init(HttpApplication context)
    {
        lock (InitLock)
        {
            if (!initialized)
            {
                initialized = true;

                InitializeYaf(context);
            }
        }

        context.BeginRequest += OnBeginRequest;
    }

    /// <inheritdoc />
    public void Dispose()
    {
    }

    /// <summary>
    /// Initializes YAF.
    /// </summary>
    /// <param name="application">The http application.</param>
    private static void InitializeYaf(HttpApplication application)
    {
        try
        {
            yafApiPath = $"{VirtualPathUtility.ToAppRelative(BaseUrlBuilder.ClientFileRoot).TrimEnd('/')}/api/";

            // the YAF user manager needs a data protection provider (in a standalone forum set by the
            // OWIN startup, which is not used inside mojoPortal - mojoPortal does the authentication)
            Startup.DataProtectionProvider ??= new DpapiDataProtectionProvider("YetAnotherForum.NET");

            // the api filters of YAF (the routes are registered by mojoPortal's Web API config)
            GlobalConfiguration.Configuration.Filters.Add(new YafControllerFilter(new CrossSiteRequestFilter()));
            GlobalConfiguration.Configuration.Filters.Add(new YafControllerFilter(new SuspendedUserFilter()));

            var container = GlobalContainer.Container;

            container.Resolve<CurrentHttpApplicationStateBaseProvider>().Instance =
                new HttpApplicationStateWrapper(application.Application);

            // starts the YAF background tasks
            container.Resolve<IRaiseEvent>().RaiseIssolated(new HttpApplicationInitEvent(application), null);
        }
        catch (Exception exception)
        {
            // never take mojoPortal down with the forum
            Trace.TraceError($"YAF.NET for mojoPortal: initialization failed. {exception}");
        }
    }

    /// <summary>
    /// Maps the YAF api requests.
    /// </summary>
    /// <param name="sender">The http application.</param>
    /// <param name="e">The event arguments.</param>
    private static void OnBeginRequest(object sender, EventArgs e)
    {
        if (yafApiPath is null)
        {
            return;
        }

        var context = ((HttpApplication)sender).Context;

        var path = context.Request.AppRelativeCurrentExecutionFilePath;

        if (path is null || !path.StartsWith(yafApiPath, StringComparison.OrdinalIgnoreCase))
        {
            return;
        }

        context.Items[YafApiRequestKey] = true;

        context.RewritePath(
            $"~/api/{path.Substring(yafApiPath.Length)}",
            context.Request.PathInfo,
            context.Request.QueryString.ToString(),
            false);
    }
}
