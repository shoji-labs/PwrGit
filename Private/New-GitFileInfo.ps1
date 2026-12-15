function New-GitFileInfo {
    <#
        A git file reference as a real [System.IO.FileInfo], so it composes with
        the rest of PowerShell: $file | Get-Content, $file.Exists, $file.FullName.

        Git reports paths relative to the repo root; the FileInfo is built
        absolute (repo root + path) so it resolves from any working directory,
        matching the objects' promise to work later from a session variable.
        RelativePath keeps git's own forward-slash path for display and for
        passing back to git as a pathspec. $TypeName is inserted ahead of the
        FileInfo type names so the module's view and methods take precedence over
        the default file-system ones, and $Properties are added as note members.
    #>
    param(
        [Parameter(Mandatory)][string] $Repo,
        [Parameter(Mandatory)][string] $Path,
        [Parameter(Mandatory)][string] $TypeName,
        [hashtable] $Properties = @{}
    )
    $info = [System.IO.FileInfo]::new([System.IO.Path]::Combine($Repo, $Path))
    $info.PSObject.TypeNames.Insert(0, $TypeName)
    $info | Add-Member -NotePropertyName RelativePath -NotePropertyValue $Path

    # The provider note members Get-ChildItem would add, so the object pipes to
    # the file cmdlets ($file | Get-Content) like any other file object. (They,
    # like every instance member here, are dropped by Select -ExpandProperty,
    # which hands back the bare .NET FileInfo - a PowerShell platform behaviour.)
    $fs = 'Microsoft.PowerShell.Core\FileSystem::'
    $info | Add-Member -NotePropertyName PSPath       -NotePropertyValue ($fs + $info.FullName)
    $info | Add-Member -NotePropertyName PSParentPath -NotePropertyValue ($fs + $info.DirectoryName)
    $info | Add-Member -NotePropertyName PSChildName  -NotePropertyValue $info.Name
    $info | Add-Member -NotePropertyName PSIsContainer -NotePropertyValue $false

    foreach ($key in $Properties.Keys) {
        $info | Add-Member -NotePropertyName $key -NotePropertyValue $Properties[$key]
    }
    $info
}
