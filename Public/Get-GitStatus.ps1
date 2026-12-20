function Get-GitStatus {
    <#
    .SYNOPSIS
        The working tree's state as one object, not git status's text.
    .DESCRIPTION
        Branch, Upstream, Ahead, Behind and the Staged / Unstaged / Untracked
        / Conflicted counts. -Detailed adds Files: one [System.IO.FileInfo] per
        path (so it pipes on to the file cmdlets) with Index and WorkTree status
        letters (git's porcelain codes), RelativePath and, for a rename, the
        original path. $status.GetDiff() and GetStagedDiff() return the unstaged
        and staged changes as PwrGit.Diff objects.
    .PARAMETER Detailed
        Include the per-file list.
    .EXAMPLE
        Get-GitStatus
    .EXAMPLE
        (Get-GitStatus -Detailed).Files | Where-Object WorkTree -eq 'M'

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/get-gitstatus
    #>
    [CmdletBinding(HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/get-gitstatus')]
    [OutputType([pscustomobject])]
    param([switch] $Detailed)

    $repo = Get-GitRepoRoot
    $lines = Invoke-Git -C $repo status --porcelain=v2 --branch
    $status = [ordered]@{ PSTypeName = 'PwrGit.Status'; Branch = $null; Upstream = $null; Ahead = 0; Behind = 0; Staged = 0; Unstaged = 0; Untracked = 0; Conflicted = 0; Repo = $repo }
    $files = [System.Collections.Generic.List[object]]::new()
    foreach ($l in $lines) {
        switch -Regex ($l) {
            '^# branch\.head (.+)$'           { $status.Branch = $Matches[1]; break }
            '^# branch\.upstream (.+)$'       { $status.Upstream = $Matches[1]; break }
            '^# branch\.ab \+(\d+) -(\d+)$'   { $status.Ahead = [int]$Matches[1]; $status.Behind = [int]$Matches[2]; break }
            '^\? (.+)$'                       { $status.Untracked++; $files.Add((New-GitFileInfo -Repo $repo -Path $Matches[1] -TypeName 'PwrGit.StatusFile' -Properties @{ Index = '?'; WorkTree = '?'; OriginalPath = $null; OriginalRelativePath = $null; Repo = $repo })); break }
            '^u \S\S (?:\S+ ){7}(.+)$'        { $status.Conflicted++; $files.Add((New-GitFileInfo -Repo $repo -Path $Matches[1] -TypeName 'PwrGit.StatusFile' -Properties @{ Index = 'U'; WorkTree = 'U'; OriginalPath = $null; OriginalRelativePath = $null; Repo = $repo })); break }
            '^([12]) (\S)(\S) (.+)$' {
                $kind, $x, $y, $rest = $Matches[1], $Matches[2], $Matches[3], $Matches[4]
                # Type 1 has 6 more fields before the path; type 2 (rename/copy) 7, then "path<TAB>original".
                $fields = $rest -split ' ', ($kind -eq '1' ? 7 : 8)
                $path, $orig = $fields[-1] -split "`t", 2
                if ($x -ne '.') { $status.Staged++ }
                if ($y -ne '.') { $status.Unstaged++ }
                $files.Add((New-GitFileInfo -Repo $repo -Path $path -TypeName 'PwrGit.StatusFile' -Properties @{
                    Index = $x; WorkTree = $y
                    OriginalPath         = $orig ? [System.IO.FileInfo]::new([System.IO.Path]::Combine($repo, $orig)) : $null
                    OriginalRelativePath = $orig
                    Repo = $repo
                }))
            }
        }
    }
    if ($Detailed) { $status.Files = $files.ToArray() }
    [pscustomobject]$status
}
