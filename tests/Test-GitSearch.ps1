#requires -Version 7
<#
    Self-contained test for Find-GitContent and the Get-GitLog filters. Builds a
    throwaway git repo in TEMP with known authors, dates, a deletion, a rename
    and a side branch, so every count below is exact. Run it directly: it prints
    PASS/FAIL per check and exits non-zero on any fail.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$moduleRoot = Split-Path $PSScriptRoot -Parent
Import-Module (Join-Path $moduleRoot 'PwrGit.psd1') -Force

$fail = 0
function Check($name, [bool]$ok, $detail = '') {
    if ($ok) { Write-Host "  PASS  $name" }
    else { Write-Host "  FAIL  $name $detail"; $script:fail++ }
}

function New-TestCommit($message, $author, $date) {
    $env:GIT_AUTHOR_DATE = $date; $env:GIT_COMMITTER_DATE = $date
    try { git -c "user.name=$author" -c "user.email=$author@example.invalid" commit -qm $message | Out-Null }
    finally { Remove-Item Env:GIT_AUTHOR_DATE, Env:GIT_COMMITTER_DATE -ErrorAction Ignore }
}

# main: c1 Alice adds a.txt (needle) and b.txt (Needle); c2 Bob removes a's
# needle and adds c.txt; c3 Alice deletes b.txt; c5 Alice renames c -> d.
# side (off c3): c4 adds side.txt (needle).
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("pwrgit-search-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    Push-Location $tmp
    try {
        git init -q -b main | Out-Null
        git config core.autocrlf false
        git config commit.gpgsign false
        Set-Content a.txt @('alpha needle', 'beta')
        Set-Content b.txt @('Needle upper')
        git add . | Out-Null; New-TestCommit 'feat: first' Alice '2026-01-01T12:00:00Z'
        Set-Content a.txt @('alpha', 'beta')
        Set-Content c.txt @('needle(x) literal')
        git add . | Out-Null; New-TestCommit 'fix: remove needle from a' Bob '2026-03-01T12:00:00Z'
        git rm -q b.txt | Out-Null; New-TestCommit 'chore: delete b' Alice '2026-05-01T12:00:00Z'
        git checkout -q -b side
        Set-Content side.txt @('needle on side')
        git add . | Out-Null; New-TestCommit 'feat: side' Alice '2026-06-01T12:00:00Z'
        git checkout -q main
        git mv c.txt d.txt; New-TestCommit 'refactor: rename c' Alice '2026-07-01T12:00:00Z'
    }
    finally { Pop-Location }

    Write-Host 'Find-GitContent'
    Check 'exported' ([bool](Get-Command Find-GitContent -ErrorAction Ignore))

    $wt = @(Find-GitContent 'needle' -RepositoryPath $tmp)
    Check 'working tree: one match' ($wt.Count -eq 1) "count=$($wt.Count)"
    Check 'typed PwrGit.GrepMatch' ($wt[0].PSObject.TypeNames -contains 'PwrGit.GrepMatch')
    Check 'path, line, text' ($wt[0].RelativePath -eq 'd.txt' -and $wt[0].LineNo -eq 1 -and $wt[0].Text -eq 'needle(x) literal') "$($wt[0].RelativePath):$($wt[0].LineNo) [$($wt[0].Text)]"
    Check 'working tree: no Revision/Commit' ($null -eq $wt[0].Revision -and $null -eq $wt[0].Commit)
    Check 'FullName is absolute and exists' (Test-Path -LiteralPath $wt[0].FullName)

    $old = @(Find-GitContent 'needle' -Revision 'HEAD~3' -IgnoreCase -RepositoryPath $tmp)
    Check '-Revision -IgnoreCase: a and b' (($old.RelativePath | Sort-Object) -join ',' -eq 'a.txt,b.txt') "got=$($old.RelativePath -join ',')"
    Check '-Revision names the revision' (@($old | Where-Object Revision -ne 'HEAD~3').Count -eq 0)
    $caseSens = @(Find-GitContent 'needle' -Revision 'HEAD~3' -RepositoryPath $tmp)
    Check 'case-sensitive by default' ($caseSens.Count -eq 1 -and $caseSens[0].RelativePath -eq 'a.txt')

    $lit = @(Find-GitContent 'needle(x)' -SimpleMatch -RepositoryPath $tmp)
    Check '-SimpleMatch is literal' ($lit.Count -eq 1)
    $ere = @(Find-GitContent 'needle(x)' -RepositoryPath $tmp)
    Check 'regex by default (group, no literal match)' ($ere.Count -eq 0) "count=$($ere.Count)"
    $none = @(Find-GitContent 'no-such-text' -RepositoryPath $tmp)
    Check 'no match: empty, no throw' ($none.Count -eq 0)

    $files = @(Find-GitContent 'needle' -Revision 'HEAD~3' -IgnoreCase -FilesOnly -RepositoryPath $tmp)
    Check '-FilesOnly: one per file' ($files.Count -eq 2) "count=$($files.Count)"
    Check '-FilesOnly: FileInfo tagged PwrGit.GrepFile' ($files[0] -is [System.IO.FileInfo] -and $files[0].PSObject.TypeNames[0] -eq 'PwrGit.GrepFile')
    Check '-FilesOnly: Count and Revision' ($files[0].Count -eq 1 -and $files[0].Revision -eq 'HEAD~3')

    $scoped = @(Find-GitContent 'needle' -Revision 'HEAD~3' -IgnoreCase -Path 'a.txt' -RepositoryPath $tmp)
    Check '-Path scopes the search' ($scoped.Count -eq 1 -and $scoped[0].RelativePath -eq 'a.txt')

    $blame = @($wt[0] | Get-GitBlame -RepositoryPath $tmp)
    Check 'match pipes into Get-GitBlame' ($blame.Count -eq 1 -and $blame[0].Text -eq 'needle(x) literal')

    # History: needle added to a (c1), removed from a (c2), added in c (c2),
    # added in side (c4). The c -> d rename has no content hunk, so no hit.
    $hist = @(Find-GitContent 'needle' -AllHistory -RepositoryPath $tmp)
    Check '-AllHistory: each add/remove once' ($hist.Count -eq 4) "count=$($hist.Count)"
    $removed = @($hist | Where-Object Change -eq '-')
    Check '-AllHistory: one removal, in a.txt line 1' ($removed.Count -eq 1 -and $removed[0].RelativePath -eq 'a.txt' -and $removed[0].LineNo -eq 1)
    Check '-AllHistory: removal attributed to Bob' ($removed[0].Commit.Author -eq 'Bob' -and $removed[0].Revision -eq $removed[0].Commit.Hash)
    Check '-AllHistory: Commit is PwrGit.Commit' ($hist[0].Commit.PSObject.TypeNames -contains 'PwrGit.Commit')
    Check '-AllHistory: Commit.GetDetails() works' ($hist[0].Commit.GetDetails().PSObject.TypeNames -contains 'PwrGit.CommitDetail')
    Check '-AllHistory: reaches other branches' (@($hist | Where-Object RelativePath -eq 'side.txt').Count -eq 1)
    $histCi = @(Find-GitContent 'needle' -AllHistory -IgnoreCase -RepositoryPath $tmp)
    Check '-AllHistory -IgnoreCase adds b add+delete' ($histCi.Count -eq 6) "count=$($histCi.Count)"
    $bDel = @($histCi | Where-Object { $_.RelativePath -eq 'b.txt' -and $_.Change -eq '-' })
    Check '-AllHistory: deleted file keeps its path' ($bDel.Count -eq 1 -and $bDel[0].Commit.Subject -eq 'chore: delete b')
    $histLit = @(Find-GitContent 'needle(x)' -AllHistory -SimpleMatch -RepositoryPath $tmp)
    Check '-AllHistory -SimpleMatch' ($histLit.Count -eq 1 -and $histLit[0].RelativePath -eq 'c.txt')
    $histPath = @(Find-GitContent 'needle' -AllHistory -Path 'a.txt' -RepositoryPath $tmp)
    Check '-AllHistory -Path' ($histPath.Count -eq 2) "count=$($histPath.Count)"
    $first = @(Find-GitContent 'needle' -AllHistory -RepositoryPath $tmp | Select-Object -First 1)
    Check '-AllHistory streams (Select -First 1)' ($first.Count -eq 1)

    Write-Host 'Get-GitLog filters'
    $all = @(Get-GitLog -Count 20 -RepositoryPath $tmp)
    Check 'baseline: 4 commits on main' ($all.Count -eq 4) "count=$($all.Count)"
    $bob = @(Get-GitLog -Author 'Bob' -Count 20 -RepositoryPath $tmp)
    Check '-Author' ($bob.Count -eq 1 -and $bob[0].Author -eq 'Bob')
    $window = @(Get-GitLog -Since '2026-02-15' -Until '2026-04-01' -Count 20 -RepositoryPath $tmp)
    Check '-Since/-Until' ($window.Count -eq 1 -and $window[0].Subject -like 'fix:*') "count=$($window.Count)"
    $msg = @(Get-GitLog -MessagePattern '^(fix|chore):' -Count 20 -RepositoryPath $tmp)
    Check '-MessagePattern is an extended regex' ($msg.Count -eq 2) "count=$($msg.Count)"
    $refs = @(Get-GitLog -AllRefs -Count 20 -RepositoryPath $tmp)
    Check '-AllRefs adds the side branch' ($refs.Count -eq 5 -and @($refs | Where-Object Subject -eq 'feat: side').Count -eq 1) "count=$($refs.Count)"
    $del = @(Get-GitLog -DiffFilter D -Count 20 -RepositoryPath $tmp)
    Check '-DiffFilter D' ($del.Count -eq 1 -and $del[0].Subject -eq 'chore: delete b') "count=$($del.Count)"
    $delPath = @(Get-GitLog -DiffFilter D -Path 'b.txt' -Count 20 -RepositoryPath $tmp)
    Check '-DiffFilter D with a deleted -Path' ($delPath.Count -eq 1)
    $plain = @(Get-GitLog -Path 'd.txt' -Count 20 -RepositoryPath $tmp)
    $follow = @(Get-GitLog -Path 'd.txt' -Follow -Count 20 -RepositoryPath $tmp)
    Check '-Follow crosses the rename' ($plain.Count -eq 1 -and $follow.Count -eq 2) "plain=$($plain.Count) follow=$($follow.Count)"
    $threw = $false; try { Get-GitLog -Follow -RepositoryPath $tmp } catch { $threw = $true }
    Check '-Follow without one -Path throws' $threw
    $threw = $false; try { Get-GitLog -DiffFilter 'Z' -RepositoryPath $tmp } catch { $threw = $true }
    Check '-DiffFilter validates' $threw
    $pick = @(Get-GitLog -SearchString 'needle' -AllRefs -Count 20 -RepositoryPath $tmp)
    Check 'pickaxe still combines with new filters' ($pick.Count -eq 3) "count=$($pick.Count)"

    # A UTF-16 file (git grep sees binary) and a submodule under a recursing
    # config: the first must be found, the second must not unless asked.
    Write-Host 'Find-GitContent blind spots'
    $sub = Join-Path $tmp 'sub-origin'; $main2 = Join-Path $tmp 'main2'
    New-Item -ItemType Directory -Path $sub, $main2 | Out-Null
    Push-Location $sub
    try {
        git init -q -b main | Out-Null; git config commit.gpgsign false
        Set-Content inner.txt 'needle inside submodule'
        git add . | Out-Null; New-TestCommit 'feat: sub' Alice '2026-01-01T12:00:00Z'
    }
    finally { Pop-Location }
    Push-Location $main2
    try {
        git init -q -b main | Out-Null; git config commit.gpgsign false; git config core.autocrlf false
        git config submodule.recurse true
        Set-Content wide.psm1 @('# header', 'Set-StrictMode -Version Latest') -Encoding Unicode
        Set-Content plain.ps1 'Set-StrictMode -Version 3'
        git -c protocol.file.allow=always submodule add -q $sub sub 2>&1 | Out-Null
        git add . | Out-Null; New-TestCommit 'feat: main2' Alice '2026-01-02T12:00:00Z'
    }
    finally { Pop-Location }

    $wide = @(Find-GitContent 'Set-StrictMode' -SimpleMatch -RepositoryPath $main2)
    Check 'UTF-16 file is searched' (($wide.RelativePath | Sort-Object) -join ',' -eq 'plain.ps1,wide.psm1') "got=$($wide.RelativePath -join ',')"
    $wideHit = $wide | Where-Object RelativePath -eq 'wide.psm1'
    Check 'UTF-16 match line and text' ($wideHit.LineNo -eq 2 -and $wideHit.Text -eq 'Set-StrictMode -Version Latest') "line=$($wideHit.LineNo) [$($wideHit.Text)]"
    $wideFiles = @(Find-GitContent 'Set-StrictMode' -FilesOnly -RepositoryPath $main2)
    Check 'UTF-16 file in -FilesOnly' ($wideFiles.Count -eq 2 -and ($wideFiles | Where-Object RelativePath -eq 'wide.psm1').Count -eq 1)
    $wideCase = @(Find-GitContent 'set-strictmode' -SimpleMatch -RepositoryPath $main2)
    Check 'UTF-16 search honours case' ($wideCase.Count -eq 0) "count=$($wideCase.Count)"
    $wideScoped = @(Find-GitContent 'Set-StrictMode' -Path '*.ps1' -RepositoryPath $main2)
    Check 'UTF-16 scan honours -Path' ($wideScoped.Count -eq 1 -and $wideScoped[0].RelativePath -eq 'plain.ps1')
    $noSub = @(Find-GitContent 'needle' -RepositoryPath $main2)
    Check 'submodules skipped despite submodule.recurse' ($noSub.Count -eq 0) "count=$($noSub.Count)"
    $withSub = @(Find-GitContent 'needle' -RecurseSubmodules -RepositoryPath $main2)
    Check '-RecurseSubmodules searches them' ($withSub.Count -eq 1 -and $withSub[0].RelativePath -eq 'sub/inner.txt') "got=$($withSub.RelativePath -join ',')"
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction Ignore
}

if ($fail) { Write-Host "`n$fail FAILED"; exit 1 } else { Write-Host "`nALL PASS"; exit 0 }
