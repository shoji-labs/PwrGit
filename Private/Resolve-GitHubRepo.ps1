function Resolve-GitHubRepo {
    <#
        Host, Owner and Repo of the current repo's origin remote, from either
        git@host:owner/repo.git or https://host/owner/repo.git. Works for
        github.com and GitHub Enterprise alike.
    #>
    [CmdletBinding()]
    param([string]$Remote = 'origin')
    $url = git remote get-url $Remote 2>$null
    if (-not $url) { throw "No '$Remote' remote in $((Get-Location).Path)." }
    if ($url -notmatch '^(?:git@|ssh://git@|https://)(?<host>[^/:]+)[:/](?<owner>[^/]+)/(?<repo>[^/]+?)(?:\.git)?/?$') {
        throw "Not a GitHub remote: $url"
    }
    [pscustomobject]@{ Host = $Matches.host; Owner = $Matches.owner; Repo = $Matches.repo }
}

function Resolve-GitHubPullRequestNumber {
    <# The PR of the current branch, when the caller gave none. #>
    [CmdletBinding()]
    param()
    $n = $null | gh pr view --json number --jq .number 2>$null
    if ($LASTEXITCODE -ne 0 -or -not $n) { throw 'No pull request for the current branch; pass -Number.' }
    [int]$n
}
