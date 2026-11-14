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

namespace YAF.MojoPortal.Components.Integration;

using YAF.Core.Helpers;

/// <summary>
/// The YAF users helper inside mojoPortal: the logged-in user is the mojoPortal user.
/// </summary>
/// <remarks>
/// mojoPortal does the login (forms authentication), YAF only needs a matching row in its own
/// <c>AspNetUsers</c> table (the "login account" of the forum user). That row is created/updated from the
/// mojoPortal user (<see cref="MojoPortalUserSync.EnsureAspNetUser"/>) and has the mojoPortal user guid as id,
/// so everything else of the YAF identity code (joins, user lists, roles...) works unchanged.
/// Only <see cref="GetUser()"/> is replaced (the interface is re-implemented, the base method is not virtual).
/// </remarks>
[ExportService(ServiceLifetimeScope.InstancePerContext)]
public class MojoPortalUsersHelper(IServiceLocator serviceLocator)
    : AspNetUsersHelper(serviceLocator), IAspNetUsersHelper
{
    /// <summary>
    /// The request cache key of the current user.
    /// </summary>
    private const string CurrentUserKey = "YAF.MojoPortal.CurrentAspNetUser";

    /// <summary>
    /// Gets the login account of the current mojoPortal user (null for guests).
    /// </summary>
    /// <returns>
    /// The <see cref="AspNetUsers"/>.
    /// </returns>
    public new AspNetUsers GetUser()
    {
        var context = HttpContext.Current;

        if (context?.User?.Identity is not { IsAuthenticated: true })
        {
            return null;
        }

        if (context.Items[CurrentUserKey] is AspNetUsers cachedUser)
        {
            return cachedUser;
        }

        var siteUser = SiteUtils.GetCurrentSiteUser();

        if (siteUser is null)
        {
            return null;
        }

        var user = MojoPortalUserSync.EnsureAspNetUser(siteUser);

        context.Items[CurrentUserKey] = user;

        return user;
    }
}
