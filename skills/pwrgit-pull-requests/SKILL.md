---
name: pwrgit-pull-requests
description: "Read before checking, summarizing or replying to review comments on a GitHub or GitHub Enterprise pull request. Get-GitPullRequestThread returns open threads as lean objects; Add-GitPullRequestComment replies in-thread correctly. Use these instead of raw gh api graphql calls."
---

# GitHub PR threads with PwrGit

Host, owner and repo come from the `origin` remote, and the PR defaults to the
current branch's, so run these from the repo.

| Command | Use |
|---|---|
| `Get-GitPullRequestThread [-Number <n>]` | Open review threads: Id, Author, RelativePath, Line, Replies, LastReplyBy, Text. `Path` is a `[System.IO.FileInfo]` for the local file; `RelativePath` is the string the view shows |
| `-IncludeResolved` | Also resolved threads |
| `-IncludeComments` | Also PR-level conversation comments (CI bots post there) |
| `-ExcludeAuthor <login>` | Drop threads started by these users, e.g. a CI bot |
| `Add-GitPullRequestComment -Text <md> [-ReplyTo <Id>]` | PR comment, or a reply under a review comment; `-WhatIf` supported |

```powershell
# Anything waiting on me?
$me = gh api user --hostname <host> --jq .login
Get-GitPullRequestThread -IncludeComments -ExcludeAuthor 'github-actions[bot]' |
    Where-Object { $_.LastReplyBy -ne $me }
```

Report a count and one line per thread (Id, Author, RelativePath:Line); read
`Text` only for the threads you are acting on. Park the result in a session
variable and surface only the slice you need — see **pwsh-session-variables** and
**pwsh-mcp-economy**.

Draft replies and show them before posting. `Add-GitPullRequestComment`
sends `body` and `in_reply_to` in one JSON file, which is the only form of the
replies API that works (see **github-cli-bodies**).
