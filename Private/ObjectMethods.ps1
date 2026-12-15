function Get-CommitDetail {
    <# Body of PwrGit.Commit.GetDetails(): one git show, cached on the commit. #>
    param([Parameter(Mandatory)]$Commit)
    if ($Commit.PSObject.Properties['Details']) { return $Commit.Details }
    $fmt = '%H%x1f%an%x1f%ae%x1f%aI%x1f%cn%x1f%ce%x1f%cI%x1f%G?%x1f%GS%x1f%P%x1f%s%x1f%b'
    $f = ((Invoke-Git -C $Commit.Repo show -s "--format=$fmt" $Commit.FullHash) -join "`n") -split "`u{1f}"
    $parents = @($f[9] -split ' ' | Where-Object { $_ })
    # Against the first parent, like git show; a root commit against the empty tree.
    $base = $parents ? $parents[0] : (Get-GitEmptyTree -Repo $Commit.Repo)
    $diff = Get-GitDiff -RepositoryPath $Commit.Repo -Revision "$base..$($f[0])"
    $diff.Range = "$($Commit.Hash)^!"
    $detail = [pscustomobject]@{
        PSTypeName     = 'PwrGit.CommitDetail'
        Hash           = $Commit.Hash
        FullHash       = $f[0]
        Author         = $f[1]
        AuthorEmail    = $f[2]
        Date           = [datetime]$f[3]
        Committer      = $f[4]
        CommitterEmail = $f[5]
        CommitDate     = [datetime]$f[6]
        Signature      = $f[7]
        Signer         = $f[8]
        Parents        = $parents
        Subject        = $f[10]
        Body           = $f[11].Trim()
        Diff           = $diff
        Files          = $diff.Files
        Repo           = $Commit.Repo
    }
    $Commit | Add-Member -NotePropertyName Details -NotePropertyValue $detail -Force
    $detail
}

function Get-DiffFilePatch {
    <# Body of PwrGit.DiffFile.GetPatch(): fetched once, then kept with its hunk count. #>
    param([Parameter(Mandatory)]$File)
    if ($File.PSObject.Properties['Patch']) { return $File.Patch }
    # The repo-relative paths, not the absolute FileInfo, so git treats them as
    # pathspecs rooted at the repo (it runs with -C $File.Repo).
    $paths = @($File.RelativePath) + @($File.OldRelativePath | Where-Object { $_ })
    # '--' quoted: a bare -- is PowerShell's end-of-parameters token and never reaches git.
    $patch = (Invoke-Git -C $File.Repo diff -M @($File.Scope) '--' @paths) -join "`n"
    $File | Add-Member -NotePropertyName Hunks -NotePropertyValue ([regex]::Matches($patch, '(?m)^@@ ')).Count -Force
    $File | Add-Member -NotePropertyName Patch -NotePropertyValue $patch -Force
    $patch
}

function Get-DiffFileHunk {
    <#
        Body of PwrGit.DiffFile.GetHunks(): the file's patch split into structured
        PwrGit.DiffHunk objects (OldStart/OldLength, NewStart/NewLength, Heading -
        git's @@ section context - Added, Deleted and the raw Lines). Parsed from
        the already-cached patch, so no extra git call, and cached in turn. Only
        the ranges and counts show by default; .Lines holds the body on demand.
    #>
    param([Parameter(Mandatory)]$File)
    if ($File.PSObject.Properties['HunkList']) { return $File.HunkList }
    $hunks = [System.Collections.Generic.List[object]]::new()
    $current = $null
    $body = $null
    foreach ($line in (Get-DiffFilePatch -File $File) -split "`n") {
        # A hunk header: lengths are optional (a one-line side omits ',n').
        if ($line -match '^@@ -(?<os>\d+)(?:,(?<ol>\d+))? \+(?<ns>\d+)(?:,(?<nl>\d+))? @@(?<h>.*)$') {
            if ($current) { $current.Lines = $body.ToArray() }
            $body = [System.Collections.Generic.List[string]]::new()
            $current = [pscustomobject]@{
                PSTypeName = 'PwrGit.DiffHunk'
                OldStart   = [int]$Matches['os']
                OldLength  = $Matches.ContainsKey('ol') ? [int]$Matches['ol'] : 1
                NewStart   = [int]$Matches['ns']
                NewLength  = $Matches.ContainsKey('nl') ? [int]$Matches['nl'] : 1
                Heading    = $Matches['h'].Trim()
                Added      = 0
                Deleted    = 0
                Lines      = @()
            }
            $hunks.Add($current)
        }
        elseif ($current) {
            # Inside a hunk the +/- are real changes (the +++/--- headers sit
            # before the first @@); '\' marks a missing trailing newline.
            if ($line.StartsWith('+')) { $current.Added++ }
            elseif ($line.StartsWith('-')) { $current.Deleted++ }
            $body.Add($line)
        }
    }
    if ($current) { $current.Lines = $body.ToArray() }
    $result = $hunks.ToArray()
    $File | Add-Member -NotePropertyName HunkList -NotePropertyValue $result -Force
    $result
}

function Get-DiffPatch {
    <# Body of PwrGit.Diff.GetPatch(): the whole diff's patch. #>
    param([Parameter(Mandatory)]$Diff)
    $pathArgs = $Diff.PathFilter ? @('--') + @($Diff.PathFilter) : @()
    (Invoke-Git -C $Diff.Repo diff -M @($Diff.Scope) @pathArgs) -join "`n"
}
