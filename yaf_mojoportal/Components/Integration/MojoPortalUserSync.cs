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

using System.Web.Caching;

using YAF.Types.EventProxies;
using YAF.Types.Interfaces.Events;

/// <summary>
/// Synchronizes the mojoPortal users with the YAF users.
/// </summary>
/// <remarks>
/// <list type="bullet">
/// <item>each mojoPortal user gets a YAF login account (<c>AspNetUsers</c>, id = mojoPortal user guid) and a
/// forum user (<c>yaf_User</c>, ProviderUserKey = mojoPortal user guid),</item>
/// <item>name, display name and email follow the mojoPortal user,</item>
/// <item>mojoPortal "Admins" are YAF host admins and members of the YAF "Administrators" group,</item>
/// <item>a YAF group with the same name as a mojoPortal role mirrors the role membership (create a group
/// in the forum admin to map a role), groups without a matching role are left alone,</item>
/// <item>all users are members of the YAF "start" groups (e.g. "Registered Users").</item>
/// </list>
/// </remarks>
public static class MojoPortalUserSync
{
    /// <summary>
    /// The mojoPortal administrators role.
    /// </summary>
    public const string MojoAdminsRole = "Admins";

    /// <summary>
    /// How long a synchronization of a user is valid (role changes in mojoPortal show up after that time).
    /// </summary>
    private static readonly TimeSpan SyncInterval = TimeSpan.FromMinutes(5);

    /// <summary>
    /// Creates or updates the YAF login account of the mojoPortal user.
    /// </summary>
    /// <param name="siteUser">The mojoPortal user.</param>
    /// <returns>The login account.</returns>
    public static AspNetUsers EnsureAspNetUser(SiteUser siteUser)
    {
        var repository = BoardContext.Current.GetRepository<AspNetUsers>();

        var id = siteUser.UserGuid.ToString();
        var userName = siteUser.LoginName.IsSet() ? siteUser.LoginName : siteUser.Email;
        var email = siteUser.Email ?? string.Empty;

        var user = repository.GetSingle(u => u.Id == id);

        if (user is null)
        {
            user = new AspNetUsers
                       {
                           Id = id,
                           ApplicationId = GetApplicationId(),
                           UserName = userName,
                           LoweredUserName = userName.ToLowerInvariant(),
                           Email = email,
                           LoweredEmail = email.ToLowerInvariant(),
                           EmailConfirmed = true,
                           IsApproved = true,
                           LockoutEnabled = false,
                           SecurityStamp = Guid.NewGuid().ToString(),
                           CreateDate = siteUser.DateCreated,
                           LastActivityDate = DateTime.UtcNow,
                           Profile_RealName = $"{siteUser.FirstName} {siteUser.LastName}".Trim()
                       };

            repository.Insert(user, false);

            return user;
        }

        if (user.UserName == userName && user.Email == email && user.IsApproved)
        {
            return user;
        }

        user.UserName = userName;
        user.LoweredUserName = userName.ToLowerInvariant();
        user.Email = email;
        user.LoweredEmail = email.ToLowerInvariant();

        // the login is checked by mojoPortal
        user.IsApproved = true;

        repository.Update(user);

        return user;
    }

    /// <summary>
    /// Synchronizes the mojoPortal user with the forum user of the board (at most every few minutes).
    /// </summary>
    /// <param name="boardId">The board id.</param>
    /// <param name="siteUser">The mojoPortal user.</param>
    /// <param name="force">Synchronize even if it was done a short time ago.</param>
    /// <returns>The forum user id, or null if the user couldn't be created.</returns>
    public static int? Synchronize(int boardId, SiteUser siteUser, bool force = false)
    {
        var cacheKey = $"YAF.MojoPortal.UserSync.{boardId}.{siteUser.UserGuid}";

        if (!force && HttpRuntime.Cache[cacheKey] is int cachedUserId)
        {
            return cachedUserId;
        }

        var aspNetUser = EnsureAspNetUser(siteUser);

        var userRepository = BoardContext.Current.GetRepository<User>();

        var displayName = siteUser.Name.IsSet() ? siteUser.Name : aspNetUser.UserName;

        var yafUser = userRepository.GetUserByProviderKey(boardId, aspNetUser.Id);

        if (yafUser is null)
        {
            // a user of the old (YAF 1.x) integration or an import: same name and email
            yafUser = userRepository.GetSingle(
                u => u.BoardID == boardId && u.Name == aspNetUser.UserName && u.Email == aspNetUser.Email
                     && (u.Flags & 4) != 4);

            if (yafUser != null)
            {
                userRepository.UpdateOnly(
                    () => new User { ProviderUserKey = aspNetUser.Id },
                    u => u.ID == yafUser.ID);
            }
        }

        if (yafUser is null)
        {
            var newUserId = BoardContext.Current.Get<IAspNetRolesHelper>()
                .CreateForumUser(aspNetUser, displayName, boardId);

            if (newUserId is null)
            {
                return null;
            }

            var boardSettings = BoardContext.Current.Get<BoardSettingsService>().LoadBoardSettings(boardId, null);

            userRepository.SaveNotification(
                newUserId.Value,
                true,
                boardSettings.DefaultNotificationSetting == UserNotificationSetting.TopicsIPostToOrSubscribeTo,
                boardSettings.DefaultNotificationSetting.ToInt(),
                boardSettings.DefaultSendDigestEmail);

            yafUser = userRepository.GetById(newUserId.Value);
        }
        else
        {
            if (yafUser.Email != aspNetUser.Email || yafUser.Name != aspNetUser.UserName)
            {
                userRepository.UpdateOnly(
                    () => new User { Email = aspNetUser.Email, Name = aspNetUser.UserName },
                    u => u.ID == yafUser.ID);
            }

            if (yafUser.DisplayName != displayName)
            {
                userRepository.UpdateDisplayName(yafUser, displayName);
            }
        }

        var isMojoAdmin = siteUser.IsInRoles(MojoAdminsRole);

        var changed = SynchronizeGroups(boardId, yafUser.ID, siteUser, isMojoAdmin);

        if (isMojoAdmin && !yafUser.UserFlags.IsHostAdmin)
        {
            var userFlags = new UserFlags(yafUser.Flags) { IsHostAdmin = true };

            userRepository.AdminSave(boardId, yafUser.ID, userFlags.BitValue, yafUser.RankID);

            changed = true;
        }

        if (changed)
        {
            // the cached access rights of the user
            BoardContext.Current.GetRepository<ActiveAccess>().Delete(a => a.UserID == yafUser.ID);
            BoardContext.Current.Get<IRaiseEvent>().Raise(new UpdateUserEvent(yafUser.ID));
        }

        HttpRuntime.Cache.Insert(
            cacheKey,
            yafUser.ID,
            null,
            DateTime.UtcNow.Add(SyncInterval),
            Cache.NoSlidingExpiration);

        return yafUser.ID;
    }

    /// <summary>
    /// Synchronizes the YAF group memberships of the user with the mojoPortal roles.
    /// </summary>
    /// <param name="boardId">The board id.</param>
    /// <param name="yafUserId">The forum user id.</param>
    /// <param name="siteUser">The mojoPortal user.</param>
    /// <param name="isMojoAdmin">If the user is a mojoPortal admin.</param>
    /// <returns>If the memberships were changed.</returns>
    private static bool SynchronizeGroups(int boardId, int yafUserId, SiteUser siteUser, bool isMojoAdmin)
    {
        var comparer = StringComparer.OrdinalIgnoreCase;

        // the role names and display names of the site and of the user
        var siteRoles = Role.GetBySite(siteUser.SiteId).ToList();

        var siteRoleNames = new HashSet<string>(
            siteRoles.SelectMany(r => new[] { r.RoleName, r.DisplayName }).Where(n => n.IsSet()),
            comparer);

        var userRoles = new HashSet<string>(SiteUser.GetRoles(siteUser), comparer);

        var userRoleNames = new HashSet<string>(
            siteRoles.Where(r => userRoles.Contains(r.RoleName)).SelectMany(r => new[] { r.RoleName, r.DisplayName })
                .Where(n => n.IsSet()).Concat(userRoles),
            comparer);

        var administratorsGroup = $"{(Config.CreateDistinctRoles ? "YAF " : string.Empty)}Administrators";

        var memberOf = new HashSet<int>(
            BoardContext.Current.GetRepository<UserGroup>().List(yafUserId).Select(g => g.ID));

        var changed = false;

        foreach (var group in BoardContext.Current.GetRepository<Group>().List(boardId: boardId))
        {
            var groupFlags = new GroupFlags(group.Flags);

            if (groupFlags.IsGuest)
            {
                continue;
            }

            bool? shouldBeMember = null;

            if (groupFlags.IsStart)
            {
                shouldBeMember = true;
            }
            else if (isMojoAdmin && comparer.Equals(group.Name, administratorsGroup))
            {
                shouldBeMember = true;
            }
            else if (siteRoleNames.Contains(group.Name))
            {
                shouldBeMember = userRoleNames.Contains(group.Name);
            }

            if (shouldBeMember is null || shouldBeMember.Value == memberOf.Contains(group.ID))
            {
                continue;
            }

            BoardContext.Current.GetRepository<UserGroup>().AddOrRemove(yafUserId, group.ID, shouldBeMember.Value);

            changed = true;
        }

        return changed;
    }

    /// <summary>
    /// Gets the YAF application id.
    /// </summary>
    /// <returns>The application id.</returns>
    private static Guid GetApplicationId()
    {
        try
        {
            return BoardContext.Current.BoardSettings.ApplicationId;
        }
        catch (Exception)
        {
            return Guid.Empty;
        }
    }
}
