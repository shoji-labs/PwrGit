function Get-GitRepoRoot {
    <# Top level of the repo at $Path (default: the current directory). #>
    param([string]$Path = (Get-Location).Path)
    (Invoke-Git -C $Path rev-parse --show-toplevel) | Select-Object -First 1
}

function Get-GitEmptyTree {
    <# The empty tree's id in $Repo's hash format, the diff base for a root commit. #>
    param([Parameter(Mandatory)][string]$Repo)
    # $null, not '': a piped '' is a newline, which git rejects as a malformed tree.
    ($null | git -C $Repo hash-object -t tree --stdin) | Select-Object -First 1
}
