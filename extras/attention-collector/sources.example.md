# Sources

What the attention collector reads besides GitHub and the Claudes. `since` is the time `store.py begin` prints for a source.

## Slack

`slack_search_public_and_private`, `after` = since, `sort` timestamp, `include_context` false, `response_format` concise;
follow the cursor to the end:

| Search | Gives |
|---|---|
| `filters` `to:<@{{SLACK_ID}}>` | DMs and group DMs |
| `keywords` `["<@{{SLACK_ID}}>"]`, `include_bots` true | mentions. No quotes inside the keyword: the quoted form finds nothing |
| `filters` `from:<@{{SLACK_ID}}>` | what the user already answered or promised |
| `keywords`: one search per service or ticket in the open work, `filters` `-from:<@{{SLACK_ID}}>`, `include_bots` true | other posts, deploys and alerts about current work |

Then `slack_read_channel` (`oldest` = since, concise; find the id with `slack_search_channels`) for these channels:
{{SLACK_CHANNELS}}.
Before you call a message unanswered, read its thread (`slack_read_thread`), or the DM after it.

## Gmail

Read tools only: `search_threads` `in:inbox -category:promotions -category:social after:<YYYY/MM/DD of since>`, view
`THREAD_VIEW_MINIMAL`. Open a thread only when its subject concerns the user's work or asks something of them. Skip mails
that repeat another source (tickets, GitHub, calendar invites), but do use a cancellation.

## Calendar

`list_events` from today to 7 days ahead, `orderBy` startTime. Skip declined events and blocks without other people.

## Notion

`notion-query-meeting-notes`, `created_time` since the last read; `notion-fetch` each new one, without its transcript.

## Jira

`searchJiraIssuesUsingJql`, site `{{JIRA_SITE}}`, fields `summary`, `status`, `updated`, `duedate` only, as rows are large:
- `(assignee = currentUser() OR reporter = currentUser() OR watcher = currentUser()) AND updated >= "<since>"`; on the first
  run of a day `assignee = currentUser() AND statusCategory != Done` instead;
- `key in (<tickets of the open work>) AND updated >= "<since>"`; without the date when you are about to close work.
