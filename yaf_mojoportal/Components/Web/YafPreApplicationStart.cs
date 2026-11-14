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

using System.Reflection;
using System.Web.Http.WebHost;

using Microsoft.Web.Infrastructure.DynamicModuleHelper;

/// <summary>
/// Runs before mojoPortal's <c>Application_Start</c> (see the PreApplicationStartMethod in AssemblyInfo.cs),
/// so nothing has to be added to the global.asax of mojoPortal.
/// </summary>
public static class YafPreApplicationStart
{
    /// <summary>
    /// If the start ran.
    /// </summary>
    private static bool started;

    /// <summary>
    /// Registers the YAF http module and the Web API route handler.
    /// </summary>
    public static void Start()
    {
        if (started)
        {
            return;
        }

        started = true;

        // the YAF Web API controllers (/yaf/api/...) need the session state - mojoPortal registers the
        // attribute routes (and with them the YAF controllers) in its Application_Start, the route handler
        // must be replaced before (there is no public api for it).
#pragma warning disable S3011
        var routeHandlerField = typeof(HttpControllerRouteHandler).GetField(
            "_instance",
            BindingFlags.Static | BindingFlags.NonPublic);
#pragma warning restore S3011

        routeHandlerField?.SetValue(
            null,
            new Lazy<HttpControllerRouteHandler>(() => new YafSessionControllerRouteHandler(), true));

        DynamicModuleUtility.RegisterModule(typeof(YafMojoPortalHttpModule));
    }
}
