/* Yet Another Forum.NET
 * Copyright (C) 2003-2005 Bjørnar Henden
 * Copyright (C) 2006-2013 Jaben Cargman
 * Copyright (C) 2014-2026 Ingo Herbote
 * https://www.yetanotherforum.net/
 *
 * Licensed under the Apache License, Version 2.0 (the "License");
 * you may not use this file except in compliance with the License.
 * See the NOTICE file distributed with this work for additional
 * information regarding copyright ownership.
 * You may obtain a copy of the License at
 *
 *     https://www.apache.org/licenses/LICENSE-2.0
 *
 * Unless required by applicable law or agreed to in writing, software
 * distributed under the License is distributed on an "AS IS" BASIS,
 * WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
 * See the License for the specific language governing permissions and
 * limitations under the License.
 */

namespace YAF.MojoPortal.Components.Integration;

using System.Text.RegularExpressions;
using System.Threading.Tasks;

using YAF.Core.Helpers;
using YAF.Orm;
using YAF.Types.Extensions.Data;
using YAF.Types.Interfaces.Services;

/// <summary>
/// The forum search inside mojoPortal.
/// </summary>
/// <remarks>
/// The YAF default search uses Lucene.Net 4.8, but mojoPortal ships (and needs) Lucene.Net 3.0.3 with the same
/// assembly file name, so both can't live in the same bin folder. This search queries the forum tables directly
/// instead, so no search index is needed (the index methods are no-ops).
/// It understands the query syntax the YAF search page sends (<c>Topic:</c>, <c>Author:</c>,
/// <c>AuthorDisplay:</c>, <c>TopicTags:</c>, <c>"phrases"</c>, <c>+required</c> and <c>*</c> wildcards).
/// </remarks>
[ExportService(ServiceLifetimeScope.InstancePerScope)]
public class MojoPortalSearch(IServiceLocator serviceLocator) : ISearch, IHaveServiceLocator
{
    /// <summary>
    /// The length of the text snippet of a search result.
    /// </summary>
    private const int SnippetLength = 300;

    /// <summary>
    /// The query tokens: an optional field, followed by a (group|phrase|word).
    /// </summary>
    private static readonly Regex TokenRegex = new(
        """(?:(?<field>[A-Za-z]+)\s*:\s*)?(?:\((?<group>[^)]*)\)|"(?<phrase>[^"]*)"|(?<word>[^\s()"]+))""",
        RegexOptions.Compiled);

    /// <summary>
    /// Gets the service locator.
    /// </summary>
    public IServiceLocator ServiceLocator { get; } = serviceLocator;

    /// <inheritdoc />
    /// <remarks>
    /// Always true: there is no index that could be missing, false would force the index task to update all posts.
    /// </remarks>
    public bool IndexExists => true;

    /// <inheritdoc />
    public void Optimize()
    {
        // no index
    }

    /// <inheritdoc />
    public bool ClearSearchIndex()
    {
        return true;
    }

    /// <inheritdoc />
    public void DeleteSearchIndexRecordByMessageId(int messageId)
    {
        // no index
    }

    /// <inheritdoc />
    public void DeleteSearchIndexRecordByTopicId(int topicId)
    {
        // no index
    }

    /// <inheritdoc />
    public Task AddSearchIndexAsync(IEnumerable<SearchMessage> messageList)
    {
        return Task.CompletedTask;
    }

    /// <inheritdoc />
    public void AddSearchIndexItem(SearchMessage message)
    {
        // no index
    }

    /// <inheritdoc />
    public void UpdateSearchIndexItem(SearchMessage message, bool dispose = false)
    {
        // no index
    }

    /// <inheritdoc />
    public int CountHits(string input)
    {
        this.Search(out var totalHits, 0, input, string.Empty, 0, 1);

        return totalHits;
    }

    /// <inheritdoc />
    public List<SearchMessage> SearchSimilar(string filter, string input, string fieldName = "")
    {
        var excludedTopicId = filter.IsSet() ? filter.ToType<int>() : 0;

        // the words of the new topic title, any of them
        var words = Tokenize(input).Where(t => t.Text.Length > 2).Select(t => t.Text).Distinct().Take(10).ToList();

        if (words.Count == 0)
        {
            return [];
        }

        var forumIds = this.GetReadableForumIds(0, out var moderatedForumIds);

        if (forumIds.Count == 0)
        {
            return [];
        }

        var dbAccess = this.GetRepository<Topic>().DbAccess;
        var expression = dbAccess.From<Topic>();

        expression.Join<Forum>((t, f) => f.ID == t.ForumID)
            .Where<Topic>(t => t.TopicMovedID == null && (t.Flags & 8) != 8 && Sql.In(t.ForumID, forumIds) && t.ID != excludedTopicId);

        var topicColumn = expression.Column<Topic>(t => t.TopicName, true);

        expression.And(
            $"({string.Join(" OR ", words.Select((_, index) => Like(topicColumn, $"@pattern{index}")))})",
            words.Select((word, index) => (Name: $"pattern{index}", Value: (object)ContainsPattern(word)))
                .ToDictionary(parameter => parameter.Name, parameter => parameter.Value));

        expression.OrderByDescending(t => t.LastPosted).Limit(20);

        var topics = dbAccess.Execute(db => db.SelectMulti<Topic, Forum>(expression));

        return topics.Select(
            row => new SearchMessage
                       {
                           TopicId = row.Item1.ID,
                           Topic = HttpUtility.HtmlEncode(row.Item1.TopicName),
                           TopicUrl = this.Get<LinkBuilder>().GetTopicLink(row.Item1.ID, row.Item1.TopicName),
                           ForumId = row.Item2.ID,
                           ForumName = HttpUtility.HtmlEncode(row.Item2.Name),
                           ForumUrl = this.Get<LinkBuilder>().GetForumLink(row.Item2.ID, row.Item2.Name),
                           Description = HttpUtility.HtmlEncode(row.Item1.Description),
                           UserId = row.Item1.UserID,
                           Posted = row.Item1.Posted.ToString("yyyy-MM-ddTHH:mm:ssZ")
                       }).ToList();
    }

    /// <inheritdoc />
    public List<SearchMessage> SearchPaged(
        out int totalHits,
        int forumId,
        string input,
        int pageIndex,
        int pageSize,
        string fieldName = "")
    {
        return this.Search(out totalHits, forumId, input, fieldName, pageIndex, pageSize);
    }

    /// <inheritdoc />
    public List<SearchMessage> SearchDefault(int forumId, string input, string fieldName = "")
    {
        var max = this.Get<BoardSettings>().ReturnSearchMax;

        return this.Search(out _, forumId, input, fieldName, 0, max > 0 ? max : 1000);
    }

    /// <summary>
    /// Splits the search input into terms.
    /// </summary>
    /// <param name="input">The search input.</param>
    /// <param name="defaultField">The field for terms without an own field.</param>
    /// <returns>The search terms.</returns>
    private static List<SearchTerm> Tokenize(string input, string defaultField = "")
    {
        var terms = new List<SearchTerm>();

        if (input.IsNotSet())
        {
            return terms;
        }

        foreach (Match match in TokenRegex.Matches(input))
        {
            var field = match.Groups["field"].Success ? match.Groups["field"].Value : defaultField;

            if (match.Groups["group"].Success)
            {
                // "Topic: (+a +b)" -> the field for each word of the group
                terms.AddRange(Tokenize(match.Groups["group"].Value, field));
                continue;
            }

            var text = match.Groups["phrase"].Success ? match.Groups["phrase"].Value : match.Groups["word"].Value;

            // the query operators are not searched
            text = text.TrimStart('+', '-').Replace("*", string.Empty).Replace("?", string.Empty).Trim();

            if (text.IsNotSet() || text is "AND" or "OR" or "NOT" or "&&" or "||")
            {
                continue;
            }

            terms.Add(new SearchTerm(field, text));
        }

        return terms;
    }

    /// <summary>
    /// The LIKE pattern "contains the text" (lower case, the wildcards of the text escaped with "!").
    /// </summary>
    /// <param name="text">The text.</param>
    /// <returns>The pattern.</returns>
    private static string ContainsPattern(string text)
    {
        // "[" is a wildcard in SQL Server only, escaping it is fine for the other databases
        var escaped = text.ToLowerInvariant().Replace("!", "!!").Replace("%", "!%").Replace("_", "!_")
            .Replace("[", "![");

        return $"%{escaped}%";
    }

    /// <summary>
    /// A case insensitive LIKE condition that works with all YAF databases (SQL Server, MySQL, PostgreSQL, SQLite):
    /// standard SQL ESCAPE, LOWER (the LIKE of PostgreSQL is case sensitive).
    /// </summary>
    /// <param name="column">The (quoted) column.</param>
    /// <param name="parameter">The parameter with the <see cref="ContainsPattern"/>.</param>
    /// <returns>The condition.</returns>
    private static string Like(string column, string parameter)
    {
        return $"LOWER({column}) LIKE {parameter} ESCAPE '!'";
    }

    /// <summary>
    /// Creates a text snippet of the message around the first search term, with the terms highlighted.
    /// </summary>
    /// <param name="messageText">The message text (BBCode or HTML).</param>
    /// <param name="words">The search words.</param>
    /// <returns>The html encoded snippet.</returns>
    private static string CreateSnippet(string messageText, List<string> words)
    {
        var text = HtmlTagHelper.StripHtml(BBCodeHelper.StripBBCode(messageText ?? string.Empty));

        text = HttpUtility.HtmlDecode(text);
        text = Regex.Replace(text, @"\s+", " ").Trim();

        var start = 0;

        var firstHit = words.Select(w => text.IndexOf(w, StringComparison.OrdinalIgnoreCase)).Where(i => i >= 0)
            .DefaultIfEmpty(-1).Min();

        if (firstHit > SnippetLength / 3)
        {
            start = firstHit - SnippetLength / 3;
        }

        var snippet = text.Length - start > SnippetLength ? $"{text.Substring(start, SnippetLength)}..." : text.Substring(start);

        if (start > 0)
        {
            snippet = $"...{snippet}";
        }

        return Highlight(HttpUtility.HtmlEncode(snippet), words);
    }

    /// <summary>
    /// Highlights the search words in an html encoded text.
    /// </summary>
    /// <param name="encodedText">The html encoded text.</param>
    /// <param name="words">The search words.</param>
    /// <returns>The text with the marked words.</returns>
    private static string Highlight(string encodedText, List<string> words)
    {
        if (encodedText.IsNotSet() || words.Count == 0)
        {
            return encodedText;
        }

        var pattern = string.Join("|", words.Select(w => Regex.Escape(HttpUtility.HtmlEncode(w))));

        return Regex.Replace(encodedText, pattern, m => $"<mark>{m.Value}</mark>", RegexOptions.IgnoreCase);
    }

    /// <summary>
    /// Gets the forums the current user can read.
    /// </summary>
    /// <param name="forumId">The forum to search in, or 0 for all.</param>
    /// <param name="moderatedForumIds">The forums the user moderates (sees hidden posts).</param>
    /// <returns>The forum ids.</returns>
    private List<int> GetReadableForumIds(int forumId, out List<int> moderatedForumIds)
    {
        var userAccessList = this.GetRepository<VAccess>().Get(v => v.UserID == BoardContext.Current.PageUserID);

        if (forumId > 0)
        {
            userAccessList = userAccessList.FindAll(v => v.ForumID == forumId);
        }

        moderatedForumIds = [.. userAccessList.Where(v => v.ModeratorAccess > 0).Select(v => v.ForumID).Distinct()];

        return [.. userAccessList.Where(v => v.ReadAccess > 0).Select(v => v.ForumID).Distinct()];
    }

    /// <summary>
    /// Searches the posts.
    /// </summary>
    /// <param name="totalHits">The number of the hits.</param>
    /// <param name="forumId">The forum to search in, or 0 for all.</param>
    /// <param name="input">The search query.</param>
    /// <param name="fieldName">The field for the terms without an own field.</param>
    /// <param name="pageIndex">The page index.</param>
    /// <param name="pageSize">The page size.</param>
    /// <returns>The results of the page.</returns>
    private List<SearchMessage> Search(
        out int totalHits,
        int forumId,
        string input,
        string fieldName,
        int pageIndex,
        int pageSize)
    {
        totalHits = 0;

        var terms = Tokenize(input, fieldName ?? string.Empty);

        if (terms.Count == 0)
        {
            return [];
        }

        var forumIds = this.GetReadableForumIds(forumId, out var moderatedForumIds);

        if (forumIds.Count == 0)
        {
            return [];
        }

        var dbAccess = this.GetRepository<Message>().DbAccess;
        var dialect = dbAccess.Dialect;
        var expression = dbAccess.From<Message>();

        expression.Join<Topic>((m, t) => t.ID == m.TopicID)
            .Join<Topic, Forum>((t, f) => f.ID == t.ForumID)
            .Join<User>((m, u) => u.ID == m.UserID)
            .Where<Topic>(t => t.TopicMovedID == null && (t.Flags & 8) != 8 && Sql.In(t.ForumID, forumIds));

        // posts that wait for approval (e.g. spam) or are deleted only for the moderators of the forum
        if (moderatedForumIds.Count > 0)
        {
            expression.And<Message, Topic>(
                (m, t) => ((m.Flags & 16) == 16 && (m.Flags & 8) != 8) || Sql.In(t.ForumID, moderatedForumIds));
        }
        else
        {
            expression.And<Message>(m => (m.Flags & 16) == 16 && (m.Flags & 8) != 8);
        }

        var messageColumn = expression.Column<Message>(m => m.MessageText, true);
        var topicColumn = expression.Column<Topic>(t => t.TopicName, true);
        var userNameColumn = expression.Column<User>(u => u.Name, true);
        var displayNameColumn = expression.Column<User>(u => u.DisplayName, true);
        var topicIdColumn = expression.Column<Topic>(t => t.ID, true);

        var words = new List<string>();

        // the parameter of the condition of a term
        const string parameter = "@pattern";

        foreach (var term in terms)
        {
            string condition;

            switch (term.Field.ToLowerInvariant())
            {
                case "topic":
                    condition = Like(topicColumn, parameter);
                    words.Add(term.Text);
                    break;
                case "author":
                    condition = Like(userNameColumn, parameter);
                    break;
                case "authordisplay":
                    condition = $"({Like(displayNameColumn, parameter)} OR {Like(userNameColumn, parameter)})";
                    break;
                case "topictags":
                    condition =
                        $"{topicIdColumn} IN (SELECT {dialect.QuoteColumn<TopicTag>(tt => tt.TopicID, true)} FROM {dialect.QuoteTable<TopicTag>()} " +
                        $"JOIN {dialect.QuoteTable<Tag>()} ON {dialect.QuoteColumn<Tag>(tg => tg.ID, true)} = {dialect.QuoteColumn<TopicTag>(tt => tt.TagID, true)} " +
                        $"WHERE {Like(dialect.QuoteColumn<Tag>(tg => tg.TagName, true), parameter)})";
                    break;
                default:
                    condition = $"({Like(messageColumn, parameter)} OR {Like(topicColumn, parameter)})";
                    words.Add(term.Text);
                    break;
            }

            expression.And(condition, new { pattern = ContainsPattern(term.Text) });
        }

        totalHits = dbAccess.Execute(db => db.RowCount(expression)).ToType<int>();

        if (totalHits == 0)
        {
            return [];
        }

        expression.OrderByDescending(m => m.Posted).Limit(pageIndex * pageSize, pageSize);

        var rows = dbAccess.Execute(db => db.SelectMulti<Message, Topic, Forum, User>(expression));

        return rows.Select(row => this.MapResult(row.Item1, row.Item2, row.Item3, row.Item4, words)).ToList();
    }

    /// <summary>
    /// Maps a found post to the search result.
    /// </summary>
    private SearchMessage MapResult(Message message, Topic topic, Forum forum, User user, List<string> words)
    {
        string posted;

        try
        {
            posted = this.Get<BoardSettings>().ShowRelativeTime
                         ? message.Posted.ToRelativeTime()
                         : this.Get<IDateTimeService>().Format(DateTimeFormat.BothTopic, message.Posted);
        }
        catch (Exception)
        {
            posted = message.Posted.ToString("yyyy-MM-ddTHH:mm:ssZ");
        }

        var userName = message.UserName.IsSet() ? message.UserName : user.Name;
        var userDisplayName = message.UserDisplayName.IsSet() ? message.UserDisplayName : user.DisplayName;

        // the results are shown as html (also by javascript): the texts are encoded
        return new SearchMessage
                   {
                       MessageId = message.ID,
                       Message = CreateSnippet(message.MessageText, words),
                       Flags = message.Flags,
                       Posted = posted,
                       UserName = HttpUtility.HtmlEncode(userName),
                       UserDisplayName = HttpUtility.HtmlEncode(userDisplayName),
                       UserStyle = user.UserStyle,
                       UserId = message.UserID,
                       Suspended = user.Suspended,
                       TopicId = topic.ID,
                       Topic = Highlight(HttpUtility.HtmlEncode(topic.TopicName), words),
                       Description = HttpUtility.HtmlEncode(topic.Description),
                       ForumId = forum.ID,
                       ForumName = HttpUtility.HtmlEncode(forum.Name),
                       TopicUrl = this.Get<LinkBuilder>().GetTopicLink(topic.ID, topic.TopicName),
                       MessageUrl = this.Get<LinkBuilder>().GetLink(
                           ForumPages.Posts,
                           new { m = message.ID, name = topic.TopicName }),
                       ForumUrl = this.Get<LinkBuilder>().GetForumLink(forum.ID, forum.Name)
                   };
    }

    /// <summary>
    /// A search term.
    /// </summary>
    /// <param name="field">The field (empty for message and topic).</param>
    /// <param name="text">The text to search for.</param>
    private sealed class SearchTerm(string field, string text)
    {
        /// <summary>
        /// Gets the field (empty for message and topic).
        /// </summary>
        public string Field { get; } = field;

        /// <summary>
        /// Gets the text to search for.
        /// </summary>
        public string Text { get; } = text;
    }
}
