function Add-GitPullRequestComment {
    <#
    .SYNOPSIS
        Posts a comment on a GitHub pull request, or a reply in a review thread.
    .DESCRIPTION
        With -ReplyTo, posts body and in_reply_to together in one JSON payload:
        `gh api -F in_reply_to=... --input` silently posts nothing. Without it,
        posts a PR-level comment. The body goes through a file, so its newlines
        survive. Returns the new comment's URL.
    .PARAMETER Number
        The pull request number. Default: the current branch's PR.
    .PARAMETER Text
        Markdown body.
    .PARAMETER ReplyTo
        Id of a review comment to reply under (Get-GitPullRequestThread's Id).
    .EXAMPLE
        Add-GitPullRequestComment -ReplyTo 123456 -Text 'Fixed in 1a2b3c4.'

    .LINK
        https://shoji-labs.github.io/docs/pwrgit/add-gitpullrequestcomment
    #>
    [CmdletBinding(SupportsShouldProcess, HelpUri = 'https://shoji-labs.github.io/docs/pwrgit/add-gitpullrequestcomment')]
    [OutputType([string])]
    param(
        [int] $Number,

        [Parameter(Mandatory)]
        [string] $Text,

        [long] $ReplyTo
    )
    $r = Resolve-GitHubRepo
    if (-not $Number) { $Number = Resolve-GitHubPullRequestNumber }

    $path = $ReplyTo ? "repos/$($r.Owner)/$($r.Repo)/pulls/$Number/comments" : "repos/$($r.Owner)/$($r.Repo)/issues/$Number/comments"
    $body = $ReplyTo ? @{ body = $Text; in_reply_to = $ReplyTo } : @{ body = $Text }
    $target = "$($r.Owner)/$($r.Repo)#$Number" + ($ReplyTo ? " (reply to $ReplyTo)" : '')
    if (-not $PSCmdlet.ShouldProcess($target, 'Post comment')) { return }

    $file = New-TemporaryFile
    try {
        $body | ConvertTo-Json | Set-Content -LiteralPath $file -Encoding utf8
        $out = $null | gh api --hostname $r.Host -X POST $path --input $file 2>&1
        if ($LASTEXITCODE -ne 0) { throw "gh api POST $path failed: $out" }
        ($out | ConvertFrom-Json).html_url
    }
    finally {
        Remove-Item -LiteralPath $file -ErrorAction Ignore
    }
}
