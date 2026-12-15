#requires -Version 7
<#
    Self-contained test for Get-GitBlame. Builds a throwaway git repo in TEMP so
    it is deterministic and leaves the real repo untouched, then checks the
    object shape, the reused PwrGit.Commit, the fail-loud missing Parents, the
    null Commit on an uncommitted line, line-range scoping and pipeline input.
    Run it directly: it prints PASS/FAIL per check and exits non-zero on any fail.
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

# A fresh repo with two commits (so a parent and a real diff exist), then one
# uncommitted line appended to the working tree.
$tmp = Join-Path ([IO.Path]::GetTempPath()) ("pwrgit-blame-" + [guid]::NewGuid().ToString('n'))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
    Push-Location $tmp
    try {
        git init -q | Out-Null
        # autocrlf off so the working tree keeps the LF we write; otherwise git
        # sees normalized lines as changed and blames them on the working copy.
        git config core.autocrlf false
        git config commit.gpgsign false
        git config user.name Test
        git config user.email t@example.invalid
        # Each line fully terminated (no -NoNewline), so an append adds a line
        # instead of mutating the prior unterminated last line - otherwise git
        # re-blames that line on the appending commit.
        Set-Content file.txt @('line1', 'line2', 'line3')
        git add file.txt | Out-Null;  git commit -qm 'feat: first' | Out-Null
        Add-Content file.txt 'line4'
        git add file.txt | Out-Null;  git commit -qm 'feat: second' | Out-Null
        Add-Content file.txt 'uncommitted'                   # dirty, not staged/committed
    }
    finally { Pop-Location }

    $b = Get-GitBlame file.txt -RepositoryPath $tmp

    Check 'Get-GitBlame exported' ([bool](Get-Command Get-GitBlame -ErrorAction Ignore))
    Check 'one object per line' ($b.Count -eq 5) "count=$($b.Count)"
    Check 'typed PwrGit.BlameLine' ($b[0].PSObject.TypeNames -contains 'PwrGit.BlameLine')
    $seq = $true; for ($i = 0; $i -lt $b.Count; $i++) { if ($b[$i].LineNo -ne $i + 1) { $seq = $false; break } }
    Check 'LineNo is 1..N sequential' $seq

    # Committed lines carry a reused PwrGit.Commit; line4's commit has a parent.
    Check 'committed line Commit is PwrGit.Commit' ($b[3].Commit.PSObject.TypeNames -contains 'PwrGit.Commit')
    $l1 = $b | Where-Object { $_.Commit -and $_.Commit.Subject -eq 'feat: first' }
    $shared = ($l1.Count -ge 2) -and [object]::ReferenceEquals($l1[0].Commit, $l1[1].Commit)
    Check 'distinct commits shared by reference' $shared "first-commit lines=$($l1.Count)"

    $det = $b[3].Commit.GetDetails()
    Check 'Commit.GetDetails() works' ($det.PSObject.TypeNames -contains 'PwrGit.CommitDetail')
    Check 'GetDetails() fills real parents' ($det.Parents.Count -eq 1)
    Check 'Commit.GetDiff() works' ($b[3].Commit.GetDiff().PSObject.TypeNames -contains 'PwrGit.Diff')

    # The summary commit omits Parents, so a premature read fails loud.
    $fresh = (Get-GitBlame file.txt -RepositoryPath $tmp)[0].Commit
    Check 'summary commit omits Parents' (-not $fresh.PSObject.Properties['Parents'])
    $threw = $false; try { $null = $fresh.Parents } catch { $threw = $true }
    Check 'reading .Parents before GetDetails throws' $threw

    # The uncommitted line: null Commit, zero hash, git's author label.
    $u = $b[-1]
    Check 'uncommitted line Text' ($u.Text -eq 'uncommitted') "text=[$($u.Text)]"
    Check 'uncommitted line Commit is null' ($null -eq $u.Commit)
    Check 'uncommitted line hash is zeros' ($u.Hash -match '^0+$') "hash=$($u.Hash)"
    Check 'uncommitted line author label' ($u.Author -eq 'Not Committed Yet') "author=$($u.Author)"

    # -Line scopes at the source.
    $r = Get-GitBlame file.txt -Line '2,3' -RepositoryPath $tmp
    Check '-Line range count' ($r.Count -eq 2) "count=$($r.Count)"
    Check '-Line range bounds' ($r[0].LineNo -eq 2 -and $r[-1].LineNo -eq 3)

    # Pipeline input: a FileInfo piped in binds by value (its full path).
    $piped = Get-Item (Join-Path $tmp 'file.txt') | Get-GitBlame -RepositoryPath $tmp
    Check 'FileInfo pipes into -Path' ($piped.Count -eq 5) "count=$($piped.Count)"

    # Date matches Get-GitLog for the same commit (machine-local instant).
    $log = Get-GitLog $b[3].Commit.FullHash -Count 1 -RepositoryPath $tmp
    Check 'Date agrees with Get-GitLog' ($b[3].Date -eq $log.Date)
}
finally {
    Remove-Item $tmp -Recurse -Force -ErrorAction Ignore
}

if ($fail) { Write-Host "`n$fail FAILED"; exit 1 } else { Write-Host "`nALL PASS"; exit 0 }
