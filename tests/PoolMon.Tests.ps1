$repository = Split-Path -Parent $PSScriptRoot
Import-Module (Join-Path $repository 'modules/PoolMon.psm1') -Force

Describe 'PoolMon observations' {
    BeforeEach {
        $candidate = Join-Path $TestDrive 'poolmon.exe'
        Set-Content -LiteralPath $candidate -Value 'Synthetic fixture. Never executed.'
        $snapshot = {
            ' Tag  Type  Allocs  Frees  Diff  Bytes  Per Alloc'
            ' cxbm Nonp 260 50 210 4096 19'
            ' cxbm Paged 8 5 3 512 170'
            ' CXBM Nonp 20 10 10 8192 819'
            ' Foo  Nonp 12 2 10 2048 204'
        }
        & (Get-Module PoolMon) {
            param($path, $reader)
            $script:testPoolMonPath = $path
            $script:originalDiscovery = (Get-Item Function:Find-PoolMon).ScriptBlock
            $script:originalSnapshot = (Get-Item Function:Invoke-PoolMonSnapshot).ScriptBlock
            Set-Item Function:script:Find-PoolMon { $script:testPoolMonPath }
            Set-Item Function:script:Invoke-PoolMonSnapshot $reader
            Set-Item Function:script:Get-AuthenticodeSignature {
                param($LiteralPath, $ErrorAction)
                [pscustomobject]@{
                    Status = 'Valid'
                    SignerCertificate = [pscustomobject]@{
                        Subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
                    }
                }
            }
        } $candidate $snapshot
    }

    AfterEach {
        & (Get-Module PoolMon) {
            Set-Item Function:script:Find-PoolMon $script:originalDiscovery
            Set-Item Function:script:Invoke-PoolMonSnapshot $script:originalSnapshot
            Remove-Item Function:script:Get-AuthenticodeSignature
        }
    }

    It 'returns exact tag rows, paged and nonpaged values and missing tags' {
        $result = Get-PoolMonObservation -Tag 'cxbm', 'Foo ', 'Miss'
        if ($result.Status -ne 'Success' -or $result.Rows.Count -ne 3 -or
            $result.Rows[0].AllocationCount -ne 260 -or $result.Rows[0].FreeCount -ne 50 -or
            $result.Rows[0].OutstandingAllocations -ne 210 -or $result.Rows[0].AllocatedBytes -ne 4096 -or
            $result.Rows[1].PoolType -ne 'Paged' -or $result.MissingTags.Count -ne 1 -or
            $result.MissingTags[0] -ne 'Miss') { throw 'Unexpected PoolMon results.' }
    }

    It 'distinguishes an absent tag from a zero-valued observation' {
        $result = Get-PoolMonObservation -Tag 'Miss'
        if ($result.Status -ne 'NoMatchingTags' -or $result.Rows.Count) {
            throw 'Missing tag was misrepresented.'
        }
    }

    It 'reports when PoolMon is missing' {
        & (Get-Module PoolMon) { Set-Item Function:script:Find-PoolMon { return $null } }
        $status = (Get-PoolMonObservation).Status
        if ($status -ne 'ToolMissing') { throw "Expected missing tool status, got $status." }
    }

    It 'prefers an installed WDK copy to a PATH candidate' {
        $kit = New-Item -Path (Join-Path $TestDrive 'fixture-kit') -ItemType Directory -Force
        $tools = New-Item -Path (Join-Path $kit.FullName 'Tools/10.0.1/x64') -ItemType Directory -Force
        $installed = Join-Path $tools.FullName 'poolmon.exe'
        Set-Content -LiteralPath $installed 'Synthetic fixture. Never executed.'
        $found = & (Get-Module PoolMon) {
            param($fixtureKit)
            function Get-ChildItem {
                param($LiteralPath, [switch]$Directory, $ErrorAction)
                if ((Split-Path -Leaf $LiteralPath) -eq 'Windows Kits') { return $fixtureKit }
                Microsoft.PowerShell.Management\Get-ChildItem @PSBoundParameters
            }
            function Get-Command { throw 'PATH lookup ran before WDK discovery completed.' }
            & $script:originalDiscovery
        } $kit
        if ($found -ne $installed) { throw 'WDK copy was not selected.' }
    }

    It 'accepts the Windows Kits publisher on an explicit path' {
        & (Get-Module PoolMon) {
            Set-Item Function:script:Get-AuthenticodeSignature {
                [pscustomobject]@{
                    Status = 'Valid'
                    SignerCertificate = [pscustomobject]@{
                        Subject = 'CN=Microsoft Windows Kits Publisher, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
                    }
                }
            }
        }
        if ((Get-PoolMonObservation -PoolMonPath $candidate).Status -ne 'Success') {
            throw 'Windows Kits publisher was rejected.'
        }
    }

    It 'rejects unsigned, tampered, untrusted and wrong-publisher candidates without launching' {
        foreach ($status in @('NotSigned', 'HashMismatch', 'NotTrusted', 'Valid')) {
            & (Get-Module PoolMon) {
                param($signatureStatus)
                $script:testSignatureStatus = $signatureStatus
                Set-Item Function:script:Get-AuthenticodeSignature {
                    $subject = 'CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US'
                    if ($script:testSignatureStatus -eq 'Valid') { $subject = 'CN=Other Publisher, O=Microsoft Corporation' }
                    [pscustomobject]@{
                        Status = $script:testSignatureStatus
                        SignerCertificate = [pscustomobject]@{ Subject = $subject }
                    }
                }
                Set-Item Function:script:Invoke-PoolMonSnapshot { throw 'Rejected executable reached the launch path.' }
            } $status
            if ((Get-PoolMonObservation -PoolMonPath $candidate).Status -ne 'UntrustedExecutable') {
                throw "Expected rejection for signature status $status."
            }
        }
    }

    It 'reports verifier errors without launching or trying a PATH fallback' {
        & (Get-Module PoolMon) {
            Set-Item Function:script:Get-AuthenticodeSignature { throw 'Synthetic verification failure.' }
            Set-Item Function:script:Invoke-PoolMonSnapshot { throw 'Rejected executable reached the launch path.' }
        }
        if ((Get-PoolMonObservation).Status -ne 'SignatureVerificationFailed') {
            throw 'Expected signature verification failure.'
        }
    }

    It 'reports denied access without elevation' {
        & (Get-Module PoolMon) {
            Set-Item Function:script:Invoke-PoolMonSnapshot { throw [UnauthorizedAccessException]::new() }
        }
        if ((Get-PoolMonObservation).Status -ne 'InsufficientPrivileges') { throw 'Expected permissions status.' }
    }

    It 'rejects unrecognised or malformed snapshots' {
        & (Get-Module PoolMon) {
            Set-Item Function:script:Invoke-PoolMonSnapshot {
                ' Tag  Type  Allocs  Frees  Diff  Bytes  Per Alloc'
                ' cxbm Nonp 260 corrupted 210 4096 19'
            }
        }
        $result = Get-PoolMonObservation
        if ($result.Status -ne 'Failed' -or $result.Rows.Count) { throw 'Malformed snapshot was accepted.' }
    }

    It 'rejects wrong-length tags' {
        foreach ($badTag in @('cxb*?', 'abc')) {
            try { Get-PoolMonObservation -Tag $badTag } catch [Management.Automation.ParameterBindingException] { continue }
            throw 'Invalid tag accepted.'
        }
    }
}
