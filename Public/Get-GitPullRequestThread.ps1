function Get-GitPullRequestThread {
    <#
    .SYNOPSIS
        Lists the open review threads on a GitHub pull request.
    .DESCRIPTION
        One object per thread: Kind ('Review', or 'Comment' for PR-level
        comments with -IncludeComments), Id (the first comment's id, which
        Add-GitPullRequestComment -ReplyTo takes), ThreadId, Author, Created,
        Resolved, Outdated, Path, Line, Replies, LastReplyBy and Text.
        Resolved threads are skipped unless -IncludeResolved, so resolved
        history stays out of the output. Host, owner and repo come from the
        origin remote; works on github.com and GitHub Enterprise.
    .PARAMETER Number
        The pull request number. Default: the current branch's PR.
    .PARAMETER IncludeResolved
        Also return resolved review threads.
    .PARAMETER IncludeComments
        Also return PR-level (conversation) comments, which have no resolved
        state.
    .PARAMETER ExcludeAuthor
        Drop threads started by these users, e.g. a CI bot's login.
    .EXAMPLE
        Get-GitPullRequestThread
    .EXAMPLE
        Get-GitPullRequestThread -Number 11 -IncludeComments -ExcludeAuthor 'github-actions[bot]' |
            Where-Object { $_.LastReplyBy -ne '<your-login>' }

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/get-gitpullrequestthread
    #>
    [CmdletBinding(HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/get-gitpullrequestthread')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [int] $Number,

        [switch] $IncludeResolved,
        [switch] $IncludeComments,
        [string[]] $ExcludeAuthor
    )
    process {
        $r = Resolve-GitHubRepo
        if (-not $Number) { $Number = Resolve-GitHubPullRequestNumber }
        # The local checkout's root, so a thread's Path can be a usable FileInfo.
        $repoRoot = Get-GitRepoRoot

        $query = @'
query($owner:String!, $repo:String!, $n:Int!, $threads:String, $comments:String) {
  repository(owner:$owner, name:$repo) { pullRequest(number:$n) {
    reviewThreads(first:100, after:$threads) {
      pageInfo { hasNextPage endCursor }
      nodes { id isResolved isOutdated path line originalLine
        comments(first:100) { nodes { databaseId author { login } createdAt body } } } }
    comments(first:100, after:$comments) {
      pageInfo { hasNextPage endCursor }
      nodes { databaseId author { login } createdAt body } } } } }
'@
        $threads = [System.Collections.Generic.List[object]]::new()
        $comments = [System.Collections.Generic.List[object]]::new()
        $tCursor = $null; $cCursor = $null
        do {
            $ghArgs = @('api', 'graphql', '--hostname', $r.Host, '-f', "query=$query",
                      '-F', "owner=$($r.Owner)", '-F', "repo=$($r.Repo)", '-F', "n=$Number")
            if ($tCursor) { $ghArgs += '-F', "threads=$tCursor" }
            if ($cCursor) { $ghArgs += '-F', "comments=$cCursor" }
            $json = $null | gh @ghArgs 2>&1
            if ($LASTEXITCODE -ne 0) { throw "gh api graphql failed for $($r.Owner)/$($r.Repo)#${Number}: $json" }
            $pr = ($json | ConvertFrom-Json).data.repository.pullRequest
            $threads.AddRange(@($pr.reviewThreads.nodes))
            $comments.AddRange(@($pr.comments.nodes))
            $tCursor = $pr.reviewThreads.pageInfo.hasNextPage ? $pr.reviewThreads.pageInfo.endCursor : $null
            $cCursor = ($IncludeComments -and $pr.comments.pageInfo.hasNextPage) ? $pr.comments.pageInfo.endCursor : $null
        } while ($tCursor -or $cCursor)
        Write-Verbose "$($r.Owner)/$($r.Repo)#${Number}: $($threads.Count) review threads, $($comments.Count) comments"

        foreach ($t in $threads) {
            if ($t.isResolved -and -not $IncludeResolved) { continue }
            $first = $t.comments.nodes[0]
            $last = $t.comments.nodes[-1]
            if ($ExcludeAuthor -and $ExcludeAuthor -contains $first.author.login) { continue }
            [pscustomobject]@{
                PSTypeName  = 'PwrGit.PullRequestThread'
                Kind        = 'Review'
                Id          = $first.databaseId
                ThreadId    = $t.id
                Author      = $first.author.login
                Created     = ([datetime]$first.createdAt).ToLocalTime()
                Resolved    = $t.isResolved
                Outdated    = $t.isOutdated
                Path         = $t.path ? [System.IO.FileInfo]::new([System.IO.Path]::Combine($repoRoot, $t.path)) : $null
                RelativePath = $t.path
                Line        = $t.line ?? $t.originalLine
                Replies     = $t.comments.nodes.Count - 1
                LastReplyBy = ($t.comments.nodes.Count -gt 1) ? $last.author.login : $null
                Text        = $first.body
            }
        }
        if ($IncludeComments) {
            foreach ($c in $comments) {
                if ($ExcludeAuthor -and $ExcludeAuthor -contains $c.author.login) { continue }
                [pscustomobject]@{
                    PSTypeName  = 'PwrGit.PullRequestThread'
                    Kind        = 'Comment'
                    Id          = $c.databaseId
                    ThreadId    = $null
                    Author      = $c.author.login
                    Created     = ([datetime]$c.createdAt).ToLocalTime()
                    Resolved    = $false
                    Outdated    = $false
                    Path        = $null
                    RelativePath = $null
                    Line        = $null
                    Replies     = 0
                    LastReplyBy = $null
                    Text        = $c.body
                }
            }
        }
    }
}
