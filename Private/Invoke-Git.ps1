function Invoke-Git {
    <#
        Runs git with stdin closed (a credential or signing prompt would
        otherwise hang an agent's session) and returns stdout lines. Throws
        with stderr on a non-zero exit; stderr is dropped otherwise, which is
        where the per-file CRLF warnings go.

        Deliberately not an advanced function: $args takes every token
        verbatim, where a declared parameter would swallow git flags such as
        -A as abbreviations of its own name. Pass git's -- quoted ('--'): a
        bare -- is PowerShell's own end-of-parameters token.
    #>
    $out = $null | git @args 2>&1
    $stdout = @($out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) {
        $stderr = ($out | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { "$_" }) -join "`n"
        throw "git $($args[0]) failed (exit $($LASTEXITCODE)): $stderr"
    }
    $stdout
}
