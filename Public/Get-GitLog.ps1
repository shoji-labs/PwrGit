function Get-GitLog {
    <#
    .SYNOPSIS
        Commits as objects: Hash, Date, Author, Subject.
    .DESCRIPTION
        Each PwrGit.Commit also carries FullHash and Parents, and expands on
        demand: $commit.GetDetails() returns a PwrGit.CommitDetail (author and
        committer with email and date, signature, parents, subject, body, and
        Diff: the commit's PwrGit.Diff against its first parent, or the empty
        tree for a root commit). The detail is cached on the commit, and the
        objects remember their repo, so this works later from a session
        variable. -Detailed expands every commit up front.

        Commits stream one at a time as git produces them, so a downstream
        'Select-Object -First N' stops git after N rather than walking -Count
        commits: 'Get-GitLog | Select -First 1' spends one short-lived git log.
    .PARAMETER Revision
        A revision or range, e.g. 'main..HEAD'. Default: HEAD.
    .PARAMETER Count
        The most commits to walk (git log -n). Default: 10. A downstream
        Select -First that asks for fewer stops git earlier still; raise this
        to let a downstream filter see more than the first 10.
    .PARAMETER Path
        Only commits touching these paths.
    .PARAMETER SearchString
        Pickaxe (git log -S): only commits that change the number of
        occurrences of this string - i.e. where it was introduced or removed.
        Add -PickaxeRegex to treat it as a regex rather than a literal.
    .PARAMETER SearchRegex
        Pickaxe (git log -G): only commits whose diff (added or removed lines)
        contains a match for this regex. Unlike -SearchString this matches any
        touched line, not just a changed occurrence count.
    .PARAMETER PickaxeRegex
        Treat -SearchString as a regex (git --pickaxe-regex). No effect without
        -SearchString.
    .PARAMETER Author
        Only commits whose author name or email matches this regex (git
        --author).
    .PARAMETER Since
        Only commits after this date: anything git accepts, e.g. '2026-01-01'
        or '2 weeks ago'.
    .PARAMETER Until
        Only commits before this date, in the same forms as -Since.
    .PARAMETER MessagePattern
        Only commits whose message matches this extended regex (git --grep -E).
    .PARAMETER AllRefs
        Walk every ref (git --all), not just -Revision.
    .PARAMETER Unbounded
        Allow -SearchString, -SearchRegex or -AllRefs with no -Path or -Since.
        Those walk the whole history and can block for minutes on a large repo.
    .PARAMETER DiffFilter
        Only commits that touch files with these change kinds (git
        --diff-filter), e.g. 'D' for a deletion, 'AR' for an add or rename.
    .PARAMETER Follow
        Follow the single -Path across renames (git --follow).
    .PARAMETER Detailed
        Return each commit's details instead of the summary.
    .PARAMETER RepositoryPath
        The repo to read. Default: the current directory.
    .EXAMPLE
        $log = Get-GitLog -Count 20
        $log[0].GetDetails().Diff.Files | Where-Object Status -eq 'A'
    .EXAMPLE
        Get-GitLog 'origin/main..HEAD' -Detailed
    .EXAMPLE
        # When did a symbol first appear? Pickaxe, then oldest first.
        Get-GitLog -SearchString 'Connect-HomeAssistant' -Since '1 year ago' -Count 50 |
            Select-Object -Last 1
    .EXAMPLE
        # Where did a file go? The commit on any branch that deleted it.
        Get-GitLog -AllRefs -DiffFilter D -Path '*Parse-GitCommit*' -Count 1
    .EXAMPLE
        Get-GitLog -Author 'jdoe' -Since '1 month ago' -MessagePattern '^fix' -Count 50

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/get-gitlog
    #>
    [CmdletBinding(HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/get-gitlog')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Position = 0)]
        [string] $Revision = 'HEAD',

        [int] $Count = 10,
        [string[]] $Path,
        [string] $SearchString,
        [string] $SearchRegex,
        [switch] $PickaxeRegex,
        [string] $Author,
        [string] $Since,
        [string] $Until,
        [string] $MessagePattern,
        [switch] $AllRefs,
        [switch] $Unbounded,
        [ValidatePattern('^[ACDMRTUXBacdmrtuxb*]+$')]
        [string] $DiffFilter,
        [switch] $Follow,
        [switch] $Detailed,
        [string] $RepositoryPath = (Get-Location).Path
    )
    if ($Follow -and @($Path).Count -ne 1) { throw '-Follow needs exactly one -Path.' }
    $walksHistory = $SearchString -or $SearchRegex -or $AllRefs
    if ($walksHistory -and -not ($Path -or $Since -or $Unbounded)) {
        throw 'Pickaxe and -AllRefs walk the whole history and can block for minutes. Add -Path or -Since to scope it, or pass -Unbounded.'
    }
    $repo = Get-GitRepoRoot $RepositoryPath
    # One line per commit (every field is single-line), so git's output streams
    # straight through the pipeline and a downstream Select -First can cancel it.
    # Fields split on the unit separator.
    $gitArgs = @('-C', $repo, 'log', '--format=%h%x1f%H%x1f%aI%x1f%an%x1f%P%x1f%s', "-n$Count")
    # Pickaxe options go before the revision (and before any '--'). -S/-G take
    # their argument attached; --pickaxe-regex only affects -S.
    if ($SearchString) { $gitArgs += "-S$SearchString" }
    if ($SearchRegex)  { $gitArgs += "-G$SearchRegex" }
    if ($PickaxeRegex) { $gitArgs += '--pickaxe-regex' }
    # Value options attached with '=' so a value starting with '-' stays a value.
    if ($Author)         { $gitArgs += "--author=$Author" }
    if ($Since)          { $gitArgs += "--since=$Since" }
    if ($Until)          { $gitArgs += "--until=$Until" }
    if ($MessagePattern) { $gitArgs += @("--grep=$MessagePattern", '--extended-regexp') }
    if ($DiffFilter)     { $gitArgs += "--diff-filter=$DiffFilter" }
    if ($Follow)         { $gitArgs += '--follow' }
    if ($AllRefs)        { $gitArgs += '--all' }
    $gitArgs += $Revision
    if ($Path) { $gitArgs += '--'; $gitArgs += $Path }

    # git run directly (not via Invoke-Git) so its stdout streams lazily rather
    # than being buffered; stderr is merged and the error lines kept for a throw.
    $err = [System.Collections.Generic.List[string]]::new()
    $null | git @gitArgs 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $err.Add("$_"); return }
        if (-not "$_".Trim()) { return }
        $f = "$_" -split "`u{1f}"
        $commit = [pscustomobject]@{
            PSTypeName = 'PwrGit.Commit'
            Hash       = $f[0]
            FullHash   = $f[1]
            Date       = [datetime]$f[2]
            Author     = $f[3]
            Parents    = @($f[4] -split ' ' | Where-Object { $_ })
            Subject    = $f[5].Trim()
            Repo       = $repo
        }
        if ($Detailed) { $commit.GetDetails() } else { $commit }
    }
    # Reached only on normal completion; a Select -First cancellation unwinds
    # past it, so a killed-early git never looks like a failure.
    if ($LASTEXITCODE) { throw "git log failed (exit $LASTEXITCODE) for ${Revision}: $($err -join "`n")" }
}
