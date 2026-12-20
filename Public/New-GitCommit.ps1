function New-GitCommit {
    <#
    .SYNOPSIS
        Commits and returns the commit as one object instead of git's output.
    .DESCRIPTION
        Stages -Path (or everything with -All) first, then commits with
        -Message, honouring the repo's signing config. Per-file line-ending
        warnings are dropped. Returns Hash, Subject, Files (count) and
        Signature (git's %G? letter; N can just mean the key isn't
        verifiable locally). Commit only -Path with -Only, leaving anything
        else already staged out of the commit.
    .PARAMETER Message
        The full commit message; use a here-string for a body.
    .PARAMETER Path
        Paths to stage before committing.
    .PARAMETER All
        Stage every change (git add -A) first.
    .PARAMETER Only
        Commit just -Path, even if other changes are staged.
    .EXAMPLE
        New-GitCommit -All -Message 'fix: handle empty input'
    .EXAMPLE
        New-GitCommit -Path docs/README.md -Only -Message 'docs: fix a link'

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/new-gitcommit
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/new-gitcommit')]
    [OutputType([pscustomobject])]
    param(
        [Parameter(Mandatory)]
        [string] $Message,

        [string[]] $Path,
        [switch] $All,
        [switch] $Only
    )
    if ($Only -and -not $Path) { throw '-Only needs -Path.' }
    if (-not $PSCmdlet.ShouldProcess((Get-Location).Path, 'git commit')) { return }

    # -Only needs no staging: git commit -- <paths> takes those paths as they
    # are, deletions included. -A also stages a -Path that was deleted.
    if ($All) { $null = Invoke-Git add -A }
    elseif ($Path -and -not $Only) { $null = Invoke-Git add -A '--' @Path }

    $file = New-TemporaryFile
    try {
        Set-Content -LiteralPath $file -Value $Message -Encoding utf8 -NoNewline
        $commitArgs = @('commit', '-q', '-F', $file.FullName)
        if ($Only) { $commitArgs += '--'; $commitArgs += $Path }        $null = Invoke-Git @commitArgs
    }
    finally {
        Remove-Item -LiteralPath $file -ErrorAction Ignore
    }

    $hash, $signature, $subject = (Invoke-Git log -1 '--format=%h%x1f%G?%x1f%s') -split "`u{1f}"
    [pscustomobject]@{
        PSTypeName = 'PwrGit.CommitResult'
        Hash       = $hash
        Subject    = $subject
        Files      = @(Invoke-Git diff-tree --root --no-commit-id --name-only -r HEAD).Count
        Signature  = $signature
    }
}
