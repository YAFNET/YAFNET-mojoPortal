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

using System.Reflection;
using System.Runtime.InteropServices;
using System.Web;

using YAF.MojoPortal.Components.Web;

[assembly: AssemblyTitle("YAF.NET for mojoPortal")]
[assembly: AssemblyDescription("Integrates YAF.NET (Yet Another Forum.NET) into mojoPortal as a site feature.")]
[assembly: AssemblyConfiguration("")]
[assembly: AssemblyCompany("YetAnotherForum.NET")]
[assembly: AssemblyProduct("YAF.NET for mojoPortal")]
[assembly: AssemblyTrademark("")]
[assembly: AssemblyCulture("")]
[assembly: ComVisible(false)]
[assembly: Guid("7c1d2f40-8a3e-4c55-9d0e-2a6f0f4b9e11")]

[assembly: AssemblyVersion("3.2.18.0")]
[assembly: AssemblyFileVersion("3.2.18.0")]
[assembly: AssemblyInformationalVersion("3.2.18")]

// wires up the YAF services before mojoPortal's Application_Start runs
[assembly: PreApplicationStartMethod(typeof(YafPreApplicationStart), nameof(YafPreApplicationStart.Start))]
