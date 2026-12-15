<#
.SYNOPSIS
    git and GitHub pull requests as objects with compact default views, so an
    agent's session can park them in variables and drill in only as needed.
#>
Set-StrictMode -Version Latest

foreach ($file in (Get-ChildItem (Join-Path $PSScriptRoot 'Private'), (Join-Path $PSScriptRoot 'Public') -Filter *.ps1 -ErrorAction Stop)) {
    . $file.FullName
}

# Methods on the objects. Type-data script blocks run in the caller's scope,
# not the module's, so each one re-enters the module to reach the private
# helper that does the work.
$methods = @(
    @{ Type = 'PwrGit.Commit';   Name = 'GetDetails';    Value = { & (Get-Module PwrGit | Select-Object -First 1) { param($o) Get-CommitDetail $o } $this } }
    @{ Type = 'PwrGit.Commit';   Name = 'GetDiff';       Value = { $this.GetDetails().Diff } }
    @{ Type = 'PwrGit.DiffFile'; Name = 'GetPatch';      Value = { & (Get-Module PwrGit | Select-Object -First 1) { param($o) Get-DiffFilePatch $o } $this } }
    @{ Type = 'PwrGit.DiffFile'; Name = 'GetHunks';      Value = { , @(& (Get-Module PwrGit | Select-Object -First 1) { param($o) Get-DiffFileHunk $o } $this) } }
    @{ Type = 'PwrGit.Diff';     Name = 'GetPatch';      Value = { & (Get-Module PwrGit | Select-Object -First 1) { param($o) Get-DiffPatch $o } $this } }
    @{ Type = 'PwrGit.Status';   Name = 'GetDiff';       Value = { Get-GitDiff -RepositoryPath $this.Repo } }
    @{ Type = 'PwrGit.Status';   Name = 'GetStagedDiff'; Value = { Get-GitDiff -RepositoryPath $this.Repo -Staged } }
)
foreach ($m in $methods) {
    Update-TypeData -Force -TypeName $m.Type -MemberType ScriptMethod -MemberName $m.Name -Value $m.Value
}

Export-ModuleMember -Function (Get-ChildItem (Join-Path $PSScriptRoot 'Public') -Filter *.ps1).BaseName
