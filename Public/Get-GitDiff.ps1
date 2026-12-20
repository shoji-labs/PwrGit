function Get-GitDiff {
    <#
    .SYNOPSIS
        A diff as one object: what was compared, the totals, and the files.
    .DESCRIPTION
        Returns a PwrGit.Diff: Range, Base and Head (short hashes, or INDEX /
        WORKTREE / HEAD for an uncommitted diff), FileCount, Added, Deleted,
        ByStatus (e.g. 'M=25 A=4 D=2') and Files. Each file is a
        [System.IO.FileInfo] (so it pipes straight to Get-Content, Test-Path and
        the like) carrying Status (A, M, D, R, C, T), RelativePath (git's path,
        for display and pathspecs), OldPath / OldRelativePath (renames and
        copies), Added, Deleted and Binary. Only the summary is displayed;
        .Files holds the rest.

        Patches are fetched on demand: $diff.GetPatch() for the whole diff,
        $file.GetPatch() for one file. -Detailed fetches them up front and
        adds Hunks (a count) to each file. $file.GetHunks() parses that patch
        into PwrGit.DiffHunk objects - OldStart/OldLength, NewStart/NewLength,
        Heading, Added, Deleted and the raw Lines (shown on demand) - without a
        further git call. The objects remember their repo, so the methods work
        later from a session variable, from any directory.

        Without -Revision: the working tree against the index, or with
        -Staged the index against HEAD.
    .PARAMETER Revision
        A commit or range: 'HEAD~2', 'main..HEAD' or 'main...HEAD' (against
        the merge base).
    .PARAMETER Staged
        Diff the index against HEAD.
    .PARAMETER Path
        Limit to these paths.
    .PARAMETER Detailed
        Fetch every file's patch now.
    .PARAMETER RepositoryPath
        The repo to read. Default: the current directory.
    .EXAMPLE
        $d = Get-GitDiff 'origin/main...HEAD'; $d.Files | Where-Object Status -eq 'A'
    .EXAMPLE
        (Get-GitDiff HEAD~1).Files[0].GetPatch()

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/get-gitdiff
    #>
    [CmdletBinding(HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/get-gitdiff')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Position = 0)]
        [string] $Revision,

        [switch] $Staged,
        [string[]] $Path,
        [switch] $Detailed,
        [string] $RepositoryPath = (Get-Location).Path
    )
    $repo = Get-GitRepoRoot $RepositoryPath
    $scope = @()
    if ($Staged) { $scope += '--cached' }
    if ($Revision) { $scope += $Revision }
    $pathArgs = $Path ? @('--') + $Path : @()

    # What is compared with what, as hashes where there are commits.
    $short = { param($rev) (Invoke-Git -C $repo rev-parse --short $rev) | Select-Object -First 1 }
    if ($Revision -match '^(?<a>.*?)(?<dots>\.\.\.?)(?<b>.*)$') {
        $a = $Matches.a ? $Matches.a : 'HEAD'; $b = $Matches.b ? $Matches.b : 'HEAD'
        $base = $Matches.dots -eq '...' ? (& $short ((Invoke-Git -C $repo merge-base $a $b) | Select-Object -First 1)) : (& $short $a)
        $head = & $short $b
    } elseif ($Revision) {
        $base = & $short $Revision
        $head = $Staged ? 'INDEX' : 'WORKTREE'
    } else {
        $base = $Staged ? (& $short HEAD) : 'INDEX'
        $head = $Staged ? 'INDEX' : 'WORKTREE'
    }

    # Two -z listings keyed by path: name-status for the change type, numstat
    # for line counts (binary files report '-'). -M so renames pair up.
    $files = [ordered]@{}
    $ns = ((Invoke-Git -C $repo diff --name-status -M -z @scope @pathArgs) -join "`n") -split "`0"
    for ($i = 0; $i -lt $ns.Count - 1) {
        $code = $ns[$i].Trim()
        if (-not $code) { $i++; continue }
        $status = $code.Substring(0, 1)
        if ($status -in 'R', 'C') { $old = $ns[$i + 1]; $new = $ns[$i + 2]; $i += 3 }
        else { $old = $null; $new = $ns[$i + 1]; $i += 2 }
        $files[$new] = New-GitFileInfo -Repo $repo -Path $new -TypeName 'PwrGit.DiffFile' -Properties @{
            Status          = $status
            OldPath         = $old ? [System.IO.FileInfo]::new([System.IO.Path]::Combine($repo, $old)) : $null
            OldRelativePath = $old
            Added = 0; Deleted = 0; Binary = $false; Repo = $repo; Scope = $scope
        }
    }
    $nm = ((Invoke-Git -C $repo diff --numstat -M -z @scope @pathArgs) -join "`n") -split "`0"
    for ($i = 0; $i -lt $nm.Count - 1) {
        if ($nm[$i] -notmatch '^\s*(\d+|-)\t(\d+|-)\t(.*)$') { $i++; continue }
        $added, $deleted, $p = $Matches[1], $Matches[2], $Matches[3]
        # A rename leaves the path empty here and lists old and new next.
        if ($p -eq '') { $p = $nm[$i + 2]; $i += 3 } else { $i++ }
        $f = $files[$p]
        if (-not $f) { continue }
        if ($added -eq '-') { $f.Binary = $true; $f.Added = $null; $f.Deleted = $null }
        else { $f.Added = [int]$added; $f.Deleted = [int]$deleted }
    }

    $list = @($files.Values)
    if ($Detailed) { foreach ($f in $list) { $null = $f.GetPatch() } }

    $added = 0; $deleted = 0
    foreach ($f in $list) { $added += [int]$f.Added; $deleted += [int]$f.Deleted }
    $byStatus = ($list | Group-Object Status | Sort-Object Count -Descending | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ' '
    [pscustomobject]@{
        PSTypeName = 'PwrGit.Diff'
        Range      = $Revision ? $Revision : ($Staged ? 'HEAD..INDEX' : 'INDEX..WORKTREE')
        Base       = $base
        Head       = $head
        FileCount  = $list.Count
        Added      = $added
        Deleted    = $deleted
        ByStatus   = $byStatus
        Files      = $list
        Repo       = $repo
        Scope      = $scope
        PathFilter = $Path
    }
}
