#Requires -Version 5.1

function Find-PoolMon {
    foreach ($base in @([Environment]::GetFolderPath('ProgramFilesX86'), [Environment]::GetFolderPath('ProgramFiles')) |
            Where-Object { $_ } | Select-Object -Unique) {
        $kits = Join-Path $base 'Windows Kits'
        foreach ($kit in @(Get-ChildItem -LiteralPath $kits -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)) {
            $tools = Join-Path $kit.FullName 'Tools'
            $locations = @(Get-ChildItem -LiteralPath $tools -Directory -ErrorAction SilentlyContinue |
                Sort-Object Name -Descending | Select-Object -ExpandProperty FullName)
            $locations += $tools
            $architecture = [Environment]::GetEnvironmentVariable('PROCESSOR_ARCHITEW6432')
            if (-not $architecture) { $architecture = $env:PROCESSOR_ARCHITECTURE }
            $preferred = @{ AMD64 = 'x64'; ARM64 = 'arm64'; x86 = 'x86' }[$architecture]
            foreach ($location in $locations) {
                if ((Split-Path -Leaf $location) -eq 'Other') {
                    $candidate = Join-Path $location 'poolmon.exe'
                    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
                }
                foreach ($arch in @($preferred, 'x64', 'arm64', 'x86') | Where-Object { $_ } | Select-Object -Unique) {
                    $candidate = Join-Path $location "$arch/poolmon.exe"
                    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
                }
            }
        }
    }
    $command = Get-Command poolmon.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
}

function Test-PoolMonSignature {
    param([string]$Path)

    $signature = Get-AuthenticodeSignature -LiteralPath $Path -ErrorAction Stop
    $publishers = @(
        'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
        'CN=Microsoft Windows Kits Publisher, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
    )
    $signature.Status -eq 'Valid' -and $signature.SignerCertificate -and
        $publishers -contains $signature.SignerCertificate.Subject
}

function Invoke-PoolMonSnapshot {
    param([string]$Path, [string]$Destination, [int]$TimeoutSeconds)

    $process = [Diagnostics.Process]::new()
    $process.StartInfo.FileName = $Path
    $process.StartInfo.Arguments = '/n "' + $Destination + '"'
    $process.StartInfo.UseShellExecute = $false
    $process.StartInfo.CreateNoWindow = $true
    try {
        if (-not $process.Start()) { throw 'PoolMon could not be started.' }
        if (-not $process.WaitForExit(1000 * $TimeoutSeconds)) {
            try { $process.Kill() } catch {
                if (-not $process.HasExited) { throw }
            }
            $null = $process.WaitForExit(2000)
            throw 'PoolMon timed out while capturing the snapshot.'
        }
        if ($process.ExitCode -in 5, 740, -1073741790) {
            throw [UnauthorizedAccessException]::new('PoolMon reported insufficient privileges.')
        }
        if ($process.ExitCode -ne 0) { throw "PoolMon exited with code $($process.ExitCode)." }
        Get-Content -LiteralPath $Destination -ErrorAction Stop
    } finally {
        $process.Dispose()
    }
}

function Get-PoolMonObservation {
    <#
    .SYNOPSIS
    Reads a single system pool-tag snapshot using the Windows Driver Kit PoolMon executable.
    .DESCRIPTION
    Searches standard Windows Kits Tools directories before PATH. Requires a
    valid Authenticode signature from an expected Microsoft publisher. Emits a status
    and any exact matching tag rows. Temporary snapshot contents stay local.
    .PARAMETER Tag
    One or more exact, case-sensitive four-character printable ASCII tags.
    The first character must be visible. Trailing spaces in padded tags are significant.
    Defaults to cxbm.
    .PARAMETER PoolMonPath
    Optional explicit path to an installed poolmon.exe.
    .PARAMETER TimeoutSeconds
    Maximum wait for the native process to complete.
    .EXAMPLE
    Get-PoolMonObservation -Tag cxbm, AfdB
    #>
    [CmdletBinding()]
    param(
        [ValidateNotNullOrEmpty()][ValidatePattern('\A[!-~][ -~]{3}\z')]
        [string[]]$Tag = @('cxbm'),
        [ValidateNotNullOrEmpty()][string]$PoolMonPath,
        [ValidateRange(1, 300)][int]$TimeoutSeconds = 30
    )

    $result = [ordered]@{
        Status = 'ToolMissing'
        TimestampUtc = $null
        RequestedTags = @($Tag)
        MissingTags = @()
        Rows = @()
        Message = 'PoolMon was not found. Use an installed Windows Driver Kit copy.'
    }
    $candidate = $PoolMonPath
    if (-not $candidate) {
        try {
            $candidate = Find-PoolMon
        } catch {
            $result.Status = 'Failed'
            $result.Message = 'PoolMon discovery failed. Supply the path to an installed copy.'
            return [pscustomobject]$result
        }
    }
    if (-not $candidate) { return [pscustomobject]$result }
    $snapshot = $null
    $executable = $null
    try {
        if ([IO.Path]::GetFileName($candidate) -ine 'poolmon.exe' -or
                -not (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction Stop)) {
            $result.Message = 'The specified path must point to an installed poolmon.exe.'
            return [pscustomobject]$result
        }
        try {
            $resolved = Resolve-Path -LiteralPath $candidate -ErrorAction Stop
            if ($resolved.Provider.Name -ne 'FileSystem') { throw 'Expected a filesystem path.' }
            $path = $resolved.ProviderPath
            # Deny ordinary file writes and deletion between verification and launch.
            $executable = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
            if (-not (Test-PoolMonSignature $path)) {
                $result.Status = 'UntrustedExecutable'
                $result.Message = 'PoolMon requires a valid Authenticode signature from an expected Microsoft publisher.'
                return [pscustomobject]$result
            }
        } catch {
            $result.Status = 'SignatureVerificationFailed'
            $result.Message = 'PoolMon authenticity could not be verified. No executable was started.'
            return [pscustomobject]$result
        }
        $snapshot = Join-Path ([IO.Path]::GetTempPath()) ("poolmon-{0}.log" -f [guid]::NewGuid())
        $lines = @(Invoke-PoolMonSnapshot $path $snapshot $TimeoutSeconds)
        if (-not ($lines -match '^\s*Tag\s+Type\s+Allocs\s+Frees\s+Diff\s+Bytes\b')) {
            throw 'Unrecognised snapshot format.'
        }
        $result.TimestampUtc = [DateTimeOffset]::UtcNow.ToString('o')
        foreach ($line in $lines) {
            if ($line -cmatch '^\s*(?<Tag>[!-~][ -~]{3})\s+(?<Type>Nonp|Paged)\b(?<Columns>.*)$') {
                $observedTag = $Matches.Tag
                $poolType = $Matches.Type
                $columns = $Matches.Columns
                if ($Tag -ccontains $observedTag) {
                    if ($columns -notmatch '^\s+([0-9]+)\s+([0-9]+)\s+(-?[0-9]+)\s+([0-9]+)\s+[0-9]+(?:\s.*)?$') {
                        throw 'Malformed requested tag row.'
                    }
                    $result.Rows += [pscustomobject]@{
                        Tag = $observedTag
                        PoolType = $poolType
                        AllocationCount = [uint64]$Matches[1]
                        FreeCount = [uint64]$Matches[2]
                        OutstandingAllocations = [int64]$Matches[3]
                        AllocatedBytes = [uint64]$Matches[4]
                    }
                }
            }
        }
        $result.MissingTags = @($Tag | Where-Object { $result.Rows.Tag -cnotcontains $_ })
        $result.Status = 'Success'
        $result.Message = $null
        if (-not $result.Rows.Count) {
            $result.Status = 'NoMatchingTags'
            $result.Message = 'The requested tags did not appear in this snapshot.'
        }
    } catch {
        $result.Rows = @()
        $result.MissingTags = @()
        $result.TimestampUtc = $null
        $failure = $_.Exception
        $result.Status = 'Failed'
        $result.Message = 'PoolMon did not return a usable snapshot. Check the tool, permissions and timeout.'
        while ($failure) {
            if ($failure -is [UnauthorizedAccessException] -or
                ($failure -is [ComponentModel.Win32Exception] -and $failure.NativeErrorCode -in 5, 740)) {
                $result.Status = 'InsufficientPrivileges'
                $result.Message = 'PoolMon needs permissions unavailable to this process. No elevation was attempted.'
                break
            }
            $failure = $failure.InnerException
        }
    } finally {
        if ($executable) { $executable.Dispose() }
        if ($snapshot -and (Test-Path -LiteralPath $snapshot)) {
            try {
                Remove-Item -LiteralPath $snapshot -ErrorAction Stop
            } catch {
                Write-Warning 'The temporary PoolMon snapshot could not be removed. Review the local temp directory.'
            }
        }
    }
    [pscustomobject]$result
}

Export-ModuleMember -Function Get-PoolMonObservation
