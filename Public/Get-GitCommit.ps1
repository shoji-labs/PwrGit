function Get-GitCommit {
    <#
    .SYNOPSIS
        A commit's full detail as one object, with its files ready to use.
    .DESCRIPTION
        Returns a PwrGit.CommitDetail: author and committer (name, email, date),
        signature, parents, subject, body, Diff (the commit's PwrGit.Diff against
        its first parent, or the empty tree for a root commit) and Files - the
        diff's files, each a [System.IO.FileInfo] you can pipe straight on:

            Get-GitLog | Select-Object -First 1 | Get-GitCommit |
                Select-Object -ExpandProperty Files | Select-Object -First 1

        Takes the commit from the pipeline. A PwrGit.Commit reuses its own cached
        detail, so nothing is re-fetched; a PwrGit.CommitDetail passes straight
        through; a revision string or anything carrying Hash/FullHash is looked
        up. The objects remember their repo, so this works from any directory.
    .PARAMETER Commit
        A revision ('HEAD', a hash, 'main~2'), a PwrGit.Commit from Get-GitLog,
        or any object with a Hash/FullHash (and optionally Repo). Default: HEAD.
    .PARAMETER RepositoryPath
        The repo to read when $Commit is a bare revision. Default: the current
        directory (ignored when the piped object already names its repo).
    .EXAMPLE
        Get-GitCommit HEAD~1
    .EXAMPLE
        Get-GitLog main..HEAD | Get-GitCommit | ForEach-Object Files

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/get-gitcommit
    #>
    [CmdletBinding(HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/get-gitcommit')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Position = 0, ValueFromPipeline)]
        [object] $Commit = 'HEAD',

        [string] $RepositoryPath = (Get-Location).Path
    )
    process {
        # Already expanded: nothing to fetch.
        if ($Commit.PSObject.TypeNames -contains 'PwrGit.CommitDetail') { return $Commit }

        # A PwrGit.Commit knows its repo and caches GetDetails(): the cheapest path.
        if ($Commit.PSObject.TypeNames -contains 'PwrGit.Commit') { return $Commit.GetDetails() }

        # A bare revision, or any object carrying a hash (e.g. a CommitResult).
        if ($Commit -is [string] -or $Commit -is [int]) {
            $rev = "$Commit"; $repoPath = $RepositoryPath
        }
        else {
            $rev = $Commit.PSObject.Properties['FullHash'] ? $Commit.FullHash :
                   ($Commit.PSObject.Properties['Hash'] ? $Commit.Hash : $null)
            if (-not $rev) { throw "Cannot resolve a commit from: $Commit" }
            $repoPath = $Commit.PSObject.Properties['Repo'] ? $Commit.Repo : $RepositoryPath
        }
        $resolved = Get-GitLog -Revision $rev -Count 1 -RepositoryPath $repoPath
        if (-not $resolved) { throw "No commit '$rev' in $repoPath." }
        $resolved.GetDetails()
    }
}
