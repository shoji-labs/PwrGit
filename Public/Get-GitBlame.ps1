function Get-GitBlame {
    <#
    .SYNOPSIS
        Line-by-line authorship as objects: LineNo, Hash, Author, Date, Text.
    .DESCRIPTION
        Returns one PwrGit.BlameLine per source line - LineNo (the line's number
        in the blamed revision), Hash, Author, Date, Text, and Commit: the
        attributing commit as a PwrGit.Commit, the same type Get-GitLog returns,
        so a line drills straight through to the full change -

            $b = Get-GitBlame Modules/PwrGit/Public/Get-GitLog.ps1
            $b[40].Commit.GetDetails()        # one git show, as an object
            $b[40].Commit.GetDiff().Files     # what that commit touched

        Distinct commits are built once and shared across the lines that quote
        them, and the objects remember their repo, so the Commit methods work
        later from a session variable, from any directory. Blame carries only a
        commit's summary metadata (author, date, subject); GetDetails() fetches
        committer, signature, parents, body and diff on demand. The line's Commit
        therefore has no Parents until GetDetails() runs - reading it before then
        throws under StrictMode rather than returning a misleading empty list.

        A working-tree line not yet committed reads as the all-zero hash and
        author 'Not Committed Yet'; its Commit is $null (there is nothing to
        show yet), so guard with 'if ($line.Commit)' before calling GetDetails().

        git blame's output is verbose but it is parsed in the session: park the
        result and project the slice you want (a line range, the distinct
        authors, the commit for one line) rather than returning every line.
    .PARAMETER Path
        The file to blame, relative to the repo or absolute. Takes the file from
        the pipeline too - by value or by a FullName / RelativePath property - so
        a PwrGit.DiffFile or a FileInfo pipes straight in.
    .PARAMETER Line
        A git blame -L range, e.g. '40,60', '40,+20' or '/regex/,+10'. Without
        it, the whole file.
    .PARAMETER Revision
        Blame the file as of this commit (git blame <rev>). Without it, the
        working-tree file; locally changed lines read as the all-zero hash and
        author 'Not Committed Yet', as git reports them.
    .PARAMETER RepositoryPath
        The repo to read. Default: the current directory.
    .EXAMPLE
        $b = Get-GitBlame Modules/PwrGit/Public/Get-GitLog.ps1
        $b | Group-Object Author | Sort-Object Count -Descending |
            Select-Object Count, Name
    .EXAMPLE
        # Who wrote one region, and the commit that did it.
        $b = Get-GitBlame src/Thing.cs -Line '120,140'
        $b[0].Commit.GetDetails()
    .EXAMPLE
        # Blame every file the working tree has changed.
        Get-GitStatus -Detailed | ForEach-Object Files | Get-GitBlame

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/get-gitblame
    #>
    [CmdletBinding(HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/get-gitblame')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory, Position = 0, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('FullName', 'RelativePath')]
        [string] $Path,

        [string] $Line,
        [string] $Revision,
        [string] $RepositoryPath = (Get-Location).Path
    )
    process {
        $repo = Get-GitRepoRoot $RepositoryPath
        # --line-porcelain repeats the full commit header before every line, so
        # each block is self-contained and parses without carrying state between
        # commits.
        $gitArgs = @('blame', '--line-porcelain')
        if ($Line) { $gitArgs += @('-L', $Line) }
        if ($Revision) { $gitArgs += $Revision }
        # '--' quoted: a bare -- is PowerShell's end-of-parameters token.
        $gitArgs += @('--', $Path)
        $out = Invoke-Git -C $repo @gitArgs

        # One PwrGit.Commit per distinct hash, shared by every line it attributes.
        $commits = @{}
        $lines = [System.Collections.Generic.List[object]]::new()
        $cur = $null
        foreach ($raw in $out) {
            # Block header: <hash> <orig-line> <final-line> [<group-size>]. Hex is
            # 40 (SHA-1) or 64 (SHA-256); an all-zero hash is an uncommitted line.
            if ($raw -match '^(?<h>[0-9a-f]{40,64}) (?<orig>\d+) (?<final>\d+)(?: \d+)?$') {
                $cur = @{ Hash = $Matches.h; Final = [int]$Matches.final }
                continue
            }
            if (-not $cur) { continue }
            if ($raw.StartsWith("`t")) {
                # The source line itself (git prefixes it with a single tab).
                $full = $cur.Hash
                $short = $full.Substring(0, [Math]::Min(9, $full.Length))
                # A not-yet-committed line has nothing to show: leave Commit $null
                # rather than build a PwrGit.Commit whose GetDetails() would fail
                # on 'git show 0000...'.
                $commit = $null
                if ($full -notmatch '^0+$') {
                    $commit = $commits[$full]
                    if (-not $commit) {
                        # No Parents here: blame doesn't report them, and a
                        # PwrGit.Commit elsewhere always carries real ones. Omitting
                        # the property (rather than faking []) makes a premature
                        # $commit.Parents throw under StrictMode; GetDetails() adds
                        # the real parents when it fetches the rest.
                        $commit = [pscustomobject]@{
                            PSTypeName = 'PwrGit.Commit'
                            Hash       = $short
                            FullHash   = $full
                            Date       = $cur.Date
                            Author     = $cur.Author
                            Subject    = $cur.Summary
                            Repo       = $repo
                        }
                        $commits[$full] = $commit
                    }
                }
                $lines.Add([pscustomobject]@{
                    PSTypeName = 'PwrGit.BlameLine'
                    LineNo     = $cur.Final
                    Hash       = $short
                    Author     = $cur.Author
                    Date       = $cur.Date
                    Text       = $raw.Substring(1)
                    Commit     = $commit
                    Repo       = $repo
                })
                $cur = $null
                continue
            }
            # A header key/value line (author, author-time, summary, ...).
            $sp = $raw.IndexOf(' ')
            $key = $sp -ge 0 ? $raw.Substring(0, $sp) : $raw
            $val = $sp -ge 0 ? $raw.Substring($sp + 1) : ''
            switch ($key) {
                'author'      { $cur.Author = $val }
                'author-time' { $cur.Date = [System.DateTimeOffset]::FromUnixTimeSeconds([long]$val).LocalDateTime }
                'summary'     { $cur.Summary = $val }
            }
        }
        $lines
    }
}
