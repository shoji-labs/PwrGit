function Find-GitContent {
    <#
    .SYNOPSIS
        git grep as objects: one PwrGit.GrepMatch per matching line.
    .DESCRIPTION
        Searches the tracked working-tree files (default), the trees of the
        given -Revision(s), or with -AllHistory every commit reachable from any
        ref. Each PwrGit.GrepMatch carries RelativePath (git's path), FullName
        (the absolute working-tree path, so it pipes into Get-GitBlame or
        Get-Content), LineNo, Text, Revision, Change and Commit.

        -AllHistory does not re-grep every commit's tree, which would report the
        same unchanged line once per commit. It runs one 'git log --all -G' over
        the patches and reports each matching line where it entered or left the
        history: Change is '+' (added; LineNo in the new file) or '-' (removed;
        LineNo in the old file), and Commit is the PwrGit.Commit that did it -
        the same type Get-GitLog returns, so GetDetails() / GetDiff() drill in.
        Merge commits carry no patch here, so a line that only a conflict
        resolution introduced is not reported.

        Matches stream as git produces them, so a downstream Select -First N
        stops git early. -FilesOnly returns one PwrGit.GrepFile per file (a
        FileInfo with Count and Revision) instead of the lines - the cheap first
        look before pulling the lines of one file.

        Binary files are skipped. The pattern is a POSIX extended regex (git's
        -E), and with -AllHistory it is also applied per line as a .NET regex;
        stay within the common subset (no \d, \w, lookarounds). -SimpleMatch
        takes it literally.

        In the working tree, tracked UTF-16 files (which git grep treats as
        binary) are searched too, so a Windows-authored .psm1 is not silently
        missed. Revision and history searches cannot see inside them. Submodules
        are not searched, whatever submodule.recurse says, unless
        -RecurseSubmodules.
    .PARAMETER Pattern
        What to look for: an extended regex, or a literal with -SimpleMatch.
    .PARAMETER Revision
        Search these commits' trees (git grep <rev>...) instead of the working
        tree. Each match's Revision names the one it came from.
    .PARAMETER AllHistory
        Search every commit's patch on every ref; see the description. Walks
        the whole history, so it needs -Path or -Unbounded.
    .PARAMETER Unbounded
        Allow -AllHistory without -Path. Pickaxe over every ref can block for
        minutes on a large repo; say so explicitly.
    .PARAMETER Path
        Only these paths (git pathspecs, e.g. 'src', '*.cs').
    .PARAMETER SimpleMatch
        Treat -Pattern as a literal string.
    .PARAMETER IgnoreCase
        Case-insensitive match.
    .PARAMETER FilesOnly
        Return per-file match counts instead of the matching lines.
    .PARAMETER RecurseSubmodules
        Also search checked-out submodules (git grep --recurse-submodules).
    .PARAMETER RepositoryPath
        The repo to read. Default: the current directory.
    .EXAMPLE
        $hits = Find-GitContent 'Connect-HomeAssistant' -Path '*.ps1'
        $hits | Group-Object RelativePath | Sort-Object Count -Descending
    .EXAMPLE
        Find-GitContent 'TODO' -FilesOnly | Sort-Object Count -Descending | Select-Object -First 10
    .EXAMPLE
        # Every place a string ever existed, and the commits that added or removed it.
        $h = Find-GitContent 'OldApiName' -AllHistory -SimpleMatch -Path '*.cs'
        $h | Group-Object { $_.Commit.Hash } | Select-Object Count, Name

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/find-gitcontent
    #>
    [CmdletBinding(DefaultParameterSetName = 'Tree', HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/find-gitcontent')]
    [OutputType([pscustomobject], [System.IO.FileInfo])]
    param(
        [Parameter(Mandatory, Position = 0)]
        [string] $Pattern,

        [Parameter(ParameterSetName = 'Tree')]
        [string[]] $Revision,

        [Parameter(Mandatory, ParameterSetName = 'History')]
        [switch] $AllHistory,

        [Parameter(ParameterSetName = 'History')]
        [switch] $Unbounded,

        [string[]] $Path,
        [switch] $SimpleMatch,
        [switch] $IgnoreCase,

        [Parameter(ParameterSetName = 'Tree')]
        [switch] $FilesOnly,

        [Parameter(ParameterSetName = 'Tree')]
        [switch] $RecurseSubmodules,

        [string] $RepositoryPath = (Get-Location).Path
    )
    $repo = Get-GitRepoRoot $RepositoryPath
    # git run directly (not via Invoke-Git) so stdout streams lazily, as in
    # Get-GitLog; stderr is merged and kept for the throw.
    $err = [System.Collections.Generic.List[string]]::new()

    if ($AllHistory) {
        if (-not ($Path -or $Unbounded)) {
            throw 'Find-GitContent -AllHistory walks every commit on every ref and can block for minutes. Add -Path to scope it, or pass -Unbounded.'
        }
        # -G is always an extended regex, so a literal is escaped for ERE here
        # and for .NET below.
        $ere = $SimpleMatch ? ($Pattern -replace '([.\[\]()*+?{}|^$\\])', '\$1') : $Pattern
        $net = $SimpleMatch ? [regex]::Escape($Pattern) : $Pattern
        $options = $IgnoreCase ? [System.Text.RegularExpressions.RegexOptions]::IgnoreCase : [System.Text.RegularExpressions.RegexOptions]::None
        $lineRegex = [regex]::new($net, $options)

        # Each commit opens with a record separator, then the Get-GitLog fields.
        # -U0 keeps only the changed lines, so every patch line is a candidate.
        # quotePath off so a non-ASCII path appears as itself, not C-quoted.
        $gitArgs = @('-C', $repo, '-c', 'core.quotePath=false', 'log', '--all', "-G$ere", '-p', '-U0', '--no-color', '--no-ext-diff',
            '--format=%x1e%h%x1f%H%x1f%aI%x1f%an%x1f%P%x1f%s')
        if ($IgnoreCase) { $gitArgs += '--regexp-ignore-case' }
        if ($Path) { $gitArgs += '--'; $gitArgs += $Path }

        $commit = $null; $file = $null; $inHunk = $false; $oldLine = 0; $newLine = 0
        $null | git @gitArgs 2>&1 | ForEach-Object {
            if ($_ -is [System.Management.Automation.ErrorRecord]) { $err.Add("$_"); return }
            $raw = "$_"
            # Ordinal throughout: a culture-aware StartsWith treats the control
            # character as ignorable and so matches every line.
            if ($raw.StartsWith("`u{1e}", [StringComparison]::Ordinal)) {
                $f = $raw.Substring(1) -split "`u{1f}"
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
                $file = $null; $inHunk = $false
                return
            }
            if ($raw.StartsWith('diff --git ', [StringComparison]::Ordinal)) { $file = $null; $inHunk = $false; return }
            if (-not $inHunk) {
                # File header: the old path, then the new one unless deleted.
                if ($raw.StartsWith('--- a/', [StringComparison]::Ordinal)) { $file = $raw.Substring(6) }
                elseif ($raw.StartsWith('+++ b/', [StringComparison]::Ordinal)) { $file = $raw.Substring(6) }
            }
            if ($raw -match '^@@ -(?<o>\d+)(?:,\d+)? \+(?<n>\d+)(?:,\d+)? @@') {
                $inHunk = $true; $oldLine = [int]$Matches.o; $newLine = [int]$Matches.n
                return
            }
            if (-not $inHunk -or -not $file) { return }
            $change = $raw.Length ? $raw[0] : ' '
            if ($change -ne '+' -and $change -ne '-') { return }
            $text = $raw.Substring(1)
            $lineNo = $change -eq '+' ? $newLine++ : $oldLine++
            if (-not $lineRegex.IsMatch($text)) { return }
            [pscustomobject]@{
                PSTypeName   = 'PwrGit.GrepMatch'
                RelativePath = $file
                FullName     = [System.IO.Path]::Combine($repo, $file)
                LineNo       = $lineNo
                Text         = $text
                Revision     = $commit.Hash
                Change       = "$change"
                Commit       = $commit
                Repo         = $repo
            }
        }
        if ($LASTEXITCODE) { throw "git log -G failed (exit $LASTEXITCODE): $($err -join "`n")" }
        return
    }

    # -z separates name, line number and text with NUL, so paths and text with
    # ':' parse unambiguously. submodule.recurse is pinned so a user's global
    # config can't pull other repos' files into this one's results.
    $gitArgs = @('-C', $repo, '-c', "submodule.recurse=$($RecurseSubmodules.IsPresent.ToString().ToLower())",
        'grep', '-I', '-z', '--no-color', ($FilesOnly ? '-c' : '-n'), ($SimpleMatch ? '-F' : '-E'))
    if ($IgnoreCase) { $gitArgs += '-i' }
    $gitArgs += @('-e', $Pattern)
    if ($Revision) { $gitArgs += $Revision }
    if ($Path) { $gitArgs += '--'; $gitArgs += $Path }

    $null | git @gitArgs 2>&1 | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $err.Add("$_"); return }
        $f = "$_" -split "`0", 3
        if ($f.Count -lt 2) { return }
        # With revisions git names each hit '<rev>:<path>'.
        $name = $f[0]; $rev = $null
        foreach ($candidate in $Revision) {
            if ($name.StartsWith("${candidate}:", [StringComparison]::Ordinal)) { $rev = $candidate; $name = $name.Substring($candidate.Length + 1); break }
        }
        if ($FilesOnly) {
            New-GitFileInfo -Repo $repo -Path $name -TypeName 'PwrGit.GrepFile' -Properties @{
                Count = [int]$f[1]; Revision = $rev; Repo = $repo
            }
            return
        }
        [pscustomobject]@{
            PSTypeName   = 'PwrGit.GrepMatch'
            RelativePath = $name
            FullName     = [System.IO.Path]::Combine($repo, $name)
            LineNo       = [int]$f[1]
            Text         = $f.Count -gt 2 ? $f[2] : ''
            Revision     = $rev
            Change       = $null
            Commit       = $null
            Repo         = $repo
        }
    }
    # git grep exits 1 for "no match", which is an empty result, not a failure.
    if ($LASTEXITCODE -gt 1) { throw "git grep failed (exit $LASTEXITCODE): $($err -join "`n")" }

    # git grep sees a UTF-16 file as binary and never matches its text, so the
    # tracked working-tree files with a UTF-16 byte-order mark are searched here
    # instead. Select-String reads the BOM; its regex is .NET, which agrees with
    # git's -E on the common subset the pattern is documented to stay within.
    if ($Revision) { return }
    $lsArgs = @('-C', $repo, 'ls-files', '-z')
    if ($Path) { $lsArgs += '--'; $lsArgs += $Path }
    $bom = [byte[]]::new(2)
    foreach ($name in ((Invoke-Git @lsArgs) -join '') -split "`0") {
        if (-not $name) { continue }
        $full = [System.IO.Path]::Combine($repo, $name)
        try {
            $stream = [System.IO.File]::OpenRead($full)
            try { $read = $stream.Read($bom, 0, 2) } finally { $stream.Dispose() }
        }
        catch { continue }   # deleted in the working tree, or a submodule directory
        if ($read -lt 2 -or -not (($bom[0] -eq 0xFF -and $bom[1] -eq 0xFE) -or ($bom[0] -eq 0xFE -and $bom[1] -eq 0xFF))) { continue }
        $hits = @(Select-String -LiteralPath $full -Pattern $Pattern -SimpleMatch:$SimpleMatch -CaseSensitive:(-not $IgnoreCase))
        if (-not $hits) { continue }
        if ($FilesOnly) {
            New-GitFileInfo -Repo $repo -Path $name -TypeName 'PwrGit.GrepFile' -Properties @{ Count = $hits.Count; Revision = $null; Repo = $repo }
            continue
        }
        foreach ($hit in $hits) {
            [pscustomobject]@{
                PSTypeName   = 'PwrGit.GrepMatch'
                RelativePath = $name
                FullName     = $full
                LineNo       = $hit.LineNumber
                Text         = $hit.Line
                Revision     = $null
                Change       = $null
                Commit       = $null
                Repo         = $repo
            }
        }
    }
}
