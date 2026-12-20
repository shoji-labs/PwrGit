function Push-GitBranch {
    <#
    .SYNOPSIS
        Pushes the current branch and returns what moved, not git's progress text.
    .DESCRIPTION
        Runs with stdin closed, so a credential or host-key prompt fails fast
        instead of hanging. Sets the upstream on a first push. Never forces.
        Returns Remote, Branch, From and To (short hashes; From is $null for a
        new branch) and UpToDate.
    .PARAMETER Remote
        Default: origin.
    .EXAMPLE
        Push-GitBranch

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/push-gitbranch
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/push-gitbranch')]
    [OutputType([pscustomobject])]
    param([string] $Remote = 'origin')

    $branch = (Invoke-Git branch --show-current) | Select-Object -First 1
    if (-not $branch) { throw 'Detached HEAD; check out a branch to push.' }
    if (-not $PSCmdlet.ShouldProcess("$Remote/$branch", 'git push')) { return }

    $remoteRef = "refs/remotes/$Remote/$branch"
    $before = $null | git rev-parse --short --verify --quiet $remoteRef 2>$null
    $hasUpstream = [bool]($null | git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>$null)

    $pushArgs = @('push', '--porcelain')
    if (-not $hasUpstream) { $pushArgs += '-u' }
    $pushArgs += $Remote, $branch
    $null = Invoke-Git @pushArgs

    $after = (Invoke-Git rev-parse --short $remoteRef) | Select-Object -First 1
    [pscustomobject]@{
        PSTypeName = 'PwrGit.PushResult'
        Remote     = $Remote
        Branch     = $branch
        From       = $before
        To         = $after
        UpToDate   = $before -eq $after
    }
}
