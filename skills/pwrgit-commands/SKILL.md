---
name: pwrgit-commands
description: "Read before running git status, log, diff, show, blame, grep, commit or push in the Pwsh session, or before any search of a repo's content or history. Get-GitStatus, Get-GitLog, Get-GitDiff, Get-GitCommit, Get-GitBlame, Find-GitContent, New-GitCommit and Push-GitBranch return one small object per item instead of git's text; drill in with methods. Prefer them over the raw git commands to keep output small."
---

# git through PwrGit

Each cmdlet returns a compact summary by default; the heavy data (patches, file
lists, bodies) hangs off the object behind properties and methods, fetched and
cached on first use. Every object has a small default view
(`PwrGit.format.ps1xml`); collections such as `.Files`, `.Patch` and `.Body`
print only when you select them.

| Instead of | Use | Default output | Drill in |
|---|---|---|---|
| `git status` | `Get-GitStatus [-Detailed]` | Branch, Upstream, Ahead, Behind, Staged/Unstaged/Untracked/Conflicted counts | `-Detailed` adds `Files` (Index, WorkTree, RelativePath, OriginalPath) |
| `git log` | `Get-GitLog [<range>] [-Count 10] [-Path] [-SearchString] [-SearchRegex] [-Author] [-Since] [-Until] [-MessagePattern] [-AllRefs] [-Unbounded] [-DiffFilter] [-Follow] [-Detailed]` | Commits: Hash, Date, Author, Subject | `GetDetails()`, or `-Detailed` up front |
| `git grep` | `Find-GitContent <pattern> [-Revision] [-AllHistory [-Path] [-Unbounded]] [-Path] [-SimpleMatch] [-IgnoreCase] [-FilesOnly]` | One GrepMatch per line: Revision, Change, RelativePath:LineNo, Text | `.Commit` (with `-AllHistory`) → `GetDetails()`; pipes into `Get-GitBlame` |
| `git show <rev>` | `Get-GitCommit [<rev>]` | One CommitDetail: author/committer, signature, parents, subject, body, `Diff`, `Files` | `.Files`, `.Diff.GetPatch()` |
| `git blame` | `Get-GitBlame <file> [-Line '10,20'] [-Revision]` | One BlameLine per line: LineNo, Hash, Author, Date, Text | `.Commit` is a `PwrGit.Commit` → `GetDetails()` / `GetDiff()` |
| `git diff --stat` | `Get-GitDiff [<range>] [-Staged] [-Path] [-Detailed]` | One Diff: Range, Base..Head, file count with status breakdown (`A=14 M=12 D=3`), +/- totals | `.Files`, `GetPatch()`, `-Detailed` adds each file's `Hunks` count + `Patch` |
| `git add` + `git commit` | `New-GitCommit -Message <msg> [-All \| -Path <p> [-Only]]` | Hash, Subject, Files, Signature | |
| `git push` | `Push-GitBranch [-Remote origin]` | Remote, Branch, From, To, UpToDate | |

The **Default output** column is the object's property list: use those names
directly. Do not spend a call on `Get-Command`, `Get-Help`, `Get-Member` or a
`Format-List` of one row to rediscover them; every extra round trip re-reads the
whole conversation, which costs more than the output you were trying to save.

- Every file in a `.Files` collection (diff **or** status) is a
  `[System.IO.FileInfo]`: pipe it straight to `Get-Content`, `dir`, `Test-Path`,
  `Remove-Item`. `RelativePath` is git's own path (what the table shows),
  `FullName` the absolute one, `Name` the leaf. (`Select -ExpandProperty Files`
  hands back a bare FileInfo — the git metadata rides along only while you keep
  the object, e.g. `Select -First`.)
- `Get-GitLog` streams one commit per line, so `Get-GitLog | Select -First N`
  stops git at N — cheaper than raising `-Count`. It also pipes into
  `Get-GitCommit`: `Get-GitLog main..HEAD | Get-GitCommit`.
- **"Where is this text?" is `Find-GitContent`, not raw `git grep`.** Default
  is the tracked working tree; `-Revision` searches those commits' trees;
  `-FilesOnly` returns per-file counts (FileInfo with `Count`) - the cheap first
  look. `-AllHistory` answers "where did this ever exist" across every ref
  without re-grepping each commit's tree: one `git log --all -G` reports each
  matching line once, where it was added (`Change` `+`) or removed (`-`), with
  `.Commit` the PwrGit.Commit that did it. It walks the whole history, so it
  needs `-Path` (or `-Unbounded`, which accepts the wait). The pattern is a POSIX extended regex
  (no `\d`, `\w`, lookarounds); `-SimpleMatch` takes it literally. Park the
  matches and `Group-Object RelativePath` / `{ $_.Commit.Hash }` instead of
  returning them. Prefer it over raw `git grep` for counts: raw `git grep`
  never matches inside UTF-16 files (common for Windows `.psm1`/`.ps1`) and
  follows a global `submodule.recurse=true` into other repos. Find-GitContent
  searches tracked UTF-16 files in the working tree and skips submodules
  unless `-RecurseSubmodules`.
- **History filters belong on `Get-GitLog`**, so git does the filtering:
  `-Author`, `-Since`/`-Until` (any git date, e.g. `'2 weeks ago'`),
  `-MessagePattern` (extended regex on the message), `-AllRefs` (every branch),
  `-DiffFilter D` (commits that deleted a file - with `-Path '*name*'` that finds
  where a file went), `-Follow` (one `-Path` across renames).
- **"When did this appear?" is pickaxe, now built in.** `-SearchString` (git
  `-S`) finds commits that introduced or removed occurrences of a literal;
  `-SearchRegex` (git `-G`) finds commits whose diff touches a matching line;
  add `-PickaxeRegex` to make `-SearchString` a regex. Both return the usual
  compact `PwrGit.Commit` objects, so you keep the summary-by-default and lazy
  `GetDetails()`/`GetDiff()` drill-in — no dropping to raw `git log -S`.
  **Scope it:** pickaxe and `-AllRefs` walk the whole history, and on this repo
  that blocks for minutes. `Get-GitLog` now refuses them unless you pass `-Path`,
  `-Since` or `-Unbounded`. Use a window and take the oldest match:
  `Get-GitLog -SearchString 'Foo' -Since '1 year ago' -Count 50 | Select -Last 1`.
  Pass `-Unbounded` only when you have accepted the wait.
- **"Who wrote this line, and why?" is `Get-GitBlame`.** Each `PwrGit.BlameLine`
  carries its commit as a reused `PwrGit.Commit`, so `$b[40].Commit.GetDetails()`
  / `.GetDiff()` drill from a line straight into the full change; distinct
  commits are shared by reference across the lines they attribute. Blame gives
  only summary metadata (author, date, subject); the line's commit has no
  `.Parents` until `GetDetails()` runs (reading it before then throws under
  StrictMode, not an empty list), and a not-yet-committed line has `.Commit`
  `$null` (guard before `GetDetails()`). `-Path` takes the pipeline, so
  `Get-GitStatus -Detailed | % Files | Get-GitBlame` blames each changed file.
  The output is verbose, so it is parsed in the session: park
  `$b` and project a slice (`-Line '10,20'` at the source, `Group-Object
  Author`, one line's commit) rather than returning every line.
- `New-GitCommit` drops per-file line-ending warnings and honours the repo's
  signing config. `-Only` commits just `-Path` even when other changes are
  staged. A multi-line message goes in a here-string.
- `Push-GitBranch` runs with stdin closed (a credential prompt fails instead of
  hanging), sets the upstream on a first push and never forces.
- Signature `N` from a locally unverifiable key (e.g. SSH-forwarded signing)
  doesn't mean unsigned; check `git cat-file -p HEAD` for `gpgsig`.

## Park the objects, drill in with methods

The objects remember their repo, so park them in a session variable and expand
only what you need, later, from any directory. Each level is cached on first use.

| Object | Method | Returns |
|---|---|---|
| Commit | `GetDetails()` / `GetDiff()` | CommitDetail (= what `Get-GitCommit` returns) / its `Diff` |
| Diff | `GetPatch()` | the whole patch |
| Diff file | `GetPatch()` | that one file's patch; also sets `Hunks` (count) |
| Diff file | `GetHunks()` | `PwrGit.DiffHunk[]`: OldStart/OldLength, NewStart/NewLength, Heading (git's @@ section), Added, Deleted; `.Lines` holds the body on demand |
| Status | `GetDiff()` / `GetStagedDiff()` | unstaged / staged changes as a Diff |

```powershell
$global:Log = Get-GitLog -Count 20
$Log[3] | Get-GitCommit                                  # one git show, as an object
$Log[3].GetDiff().Files | Where-Object Status -eq 'A'    # cached after the first call
($Log[3].GetDiff().Files | Where-Object RelativePath -like '*.psm1')[0].GetHunks()
```

## Keep output small — return the answer, not the object

This is the git-specific case of **pwsh-session-variables** (park data in a
session variable, return only the answer) and **pwsh-mcp-economy** (the code you
send also costs tokens); read those for the general rule. The cmdlets make "small
by default" easy; they don't enforce it. The tokens are spent when you
materialise the heavy bits, so:

- **Assign, then surface a slice.** `$d = Get-GitDiff …`, then emit `$d.FileCount`,
  a filtered `.RelativePath` list, or a single hunk count — not `$d`'s whole
  `.Files`, and never `dir $d.Files` or `$d.GetPatch()` unless the patch *is* the
  answer.
- **Narrow before you expand.** One file's `GetPatch()` / `GetHunks()`, not the
  diff's; `GetHunks()` ranges before `.Lines`; `-Count`/`Select -First` before a
  full log; `-Path` to scope `Get-GitDiff`/`Get-GitLog` at the source.
- **Prefer the cmdlet to a hand-rolled parser** — the code you send through `Exec`
  also costs tokens, and `Get-GitStatus` beats re-implementing `--porcelain`.

## Examples

```powershell
Get-GitStatus
Get-GitDiff -Staged
New-GitCommit -All -Message @'
fix: handle empty input

Body text.
'@
Push-GitBranch
```

For anything else (rebase, stash, tag, worktree) use git directly, with
`$null |` on stdin.
