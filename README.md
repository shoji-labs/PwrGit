# PwrGit

git queries and GitHub pull request threads as lean objects. Each command returns one small
object per item instead of git's text, so a script, or a coding agent, reads less and gets more
right.

**Documentation:** [shoji-labs.github.io/docs/pwrgit](https://shoji-labs.github.io/docs/pwrgit/).
`Get-Help <command> -Online` opens a command's page.

## Install

```powershell
Install-PSResource PwrGit
```

Needs `git` on `PATH`, and the GitHub CLI (`gh`) for the pull request commands. Windows, macOS
and Linux.

## Use

```powershell
Get-GitStatus                                     # the working tree as one object
Get-GitLog -Count 20                              # commits: Hash, Date, Author, Subject
Get-GitLog -Author 'jdoe' -Since '1 month ago' -MessagePattern '^fix'

$hits = Find-GitContent 'Connect-HomeAssistant' -Path '*.ps1'
$hits | Group-Object RelativePath | Sort-Object Count -Descending

Get-GitPullRequestThread 42                       # open review threads on PR 42
Add-GitPullRequestComment -ReplyTo 123456 -Text 'Fixed in 1a2b3c4.'
```

## Commands

| Command | What it does |
|---|---|
| [`Get-GitStatus`](https://shoji-labs.github.io/docs/pwrgit/get-gitstatus) | The working tree's state as one object, not git status's text |
| [`Get-GitLog`](https://shoji-labs.github.io/docs/pwrgit/get-gitlog) | Commits as objects: Hash, Date, Author, Subject |
| [`Get-GitCommit`](https://shoji-labs.github.io/docs/pwrgit/get-gitcommit) | A commit's full detail as one object, with its files ready to use |
| [`Get-GitDiff`](https://shoji-labs.github.io/docs/pwrgit/get-gitdiff) | The diff of the working tree, the index (`-Staged`) or a revision, as objects |
| [`Get-GitBlame`](https://shoji-labs.github.io/docs/pwrgit/get-gitblame) | Line-by-line authorship as objects: LineNo, Hash, Author, Date, Text |
| [`Find-GitContent`](https://shoji-labs.github.io/docs/pwrgit/find-gitcontent) | git grep as objects: one match per line |
| [`New-GitCommit`](https://shoji-labs.github.io/docs/pwrgit/new-gitcommit) | Commits and returns the commit as one object |
| [`Push-GitBranch`](https://shoji-labs.github.io/docs/pwrgit/push-gitbranch) | Pushes the current branch and returns what moved |
| [`Get-GitPullRequestThread`](https://shoji-labs.github.io/docs/pwrgit/get-gitpullrequestthread) | Lists the open review threads on a GitHub pull request |
| [`Add-GitPullRequestComment`](https://shoji-labs.github.io/docs/pwrgit/add-gitpullrequestcomment) | Posts a comment on a pull request, or a reply in a review thread |

## License

MIT
