# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

& "$PSScriptRoot/../Initialize-Tests.ps1"

Describe 'Parquet package acquisition' {

    # Scoped to this Describe: Initialize-Tests.ps1 already declares a root-level
    # BeforeAll, and Pester 6 rejects a second one during discovery.
    BeforeAll {
        $script:ExplorerModule = Join-Path $PSScriptRoot '../../Private/FinOpsExplorer/FinOpsExplorer.psm1'
        Import-Module $script:ExplorerModule -Force

        # A script block rather than a New-* function: the analyzer would demand
        # ShouldProcess support on a state-changing verb for a test fixture.
        $script:NewTempTree = {
            $root = Join-Path ([System.IO.Path]::GetTempPath()) "ftk-pkg-$([guid]::NewGuid().ToString('N').Substring(0,8))"
            New-Item -ItemType Directory -Path $root -Force | Out-Null
            return $root
        }
    }

    AfterAll {
        Remove-Module FinOpsExplorer -ErrorAction SilentlyContinue
    }

    Context 'Private data directories' {
        It 'Requests full macOS permission bits including the sticky bit' {
            $definition = (Get-Command New-FinOpsPrivateDirectory).Definition
            $ast = [Management.Automation.Language.Parser]::ParseInput($definition, [ref]$null, [ref]$null)
            $formats = @($ast.FindAll({
                        $args[0] -is [Management.Automation.Language.StringConstantExpressionAst] -and
                        $args[0].Value -like '%u:*'
                    }, $true))

            $formats.Count | Should -Be 2
            $formats.Value | Should -Contain '%u:%p'
            $formats.Value | Should -Not -Contain '%u:%Lp'
        }

        It 'Checks BSD permission metadata for <Case>' -ForEach @(
            @{ Case = 'root-owned sticky ancestor'; FixtureMode = '41777'; FixtureOwner = '0'; UseImmediateParent = $false; Rejected = $false }
            @{ Case = 'root-owned nonsticky writable ancestor'; FixtureMode = '40777'; FixtureOwner = '0'; UseImmediateParent = $false; Rejected = $true }
            @{ Case = 'sticky writable immediate parent'; FixtureMode = '41777'; FixtureOwner = '0'; UseImmediateParent = $true; Rejected = $true }
            @{ Case = 'untrusted ancestor owner'; FixtureMode = '40755'; FixtureOwner = '2002'; UseImmediateParent = $false; Rejected = $true }
        ) {
            $ast = [Management.Automation.Language.Parser]::ParseInput((Get-Command New-FinOpsPrivateDirectory).Definition, [ref]$null, [ref]$null)
            $condition = $ast.Find({
                $args[0] -is [Management.Automation.Language.IfStatementAst] -and
                $args[0].ElseClause -and $args[0].ElseClause.Extent.Text.Contains('$identityCommand = Get-Command id')
            }, $true)
            $condition | Should -Not -BeNullOrEmpty
            $body = ($condition.ElseClause.Statements.Extent.Text -join "`n").Replace('$IsMacOS', '$fixtureIsMacOS')
            $probe = [scriptblock]::Create(@'
param($Root, $FixtureMode, $FixtureOwner, $UseImmediateParent)
$fixtureIsMacOS = $true
$fullPath = Join-Path $Root 'owned/cache'
$parentDirectory = Join-Path $Root 'owned'
$creationParent = $parentDirectory
$fixtureAncestor = if ($UseImmediateParent) { $parentDirectory } else { $Root }
$items = @([pscustomobject]@{ FullName = $fixtureAncestor; Attributes = [IO.FileAttributes]::Directory })
$LASTEXITCODE = 0
function Get-Command {
    param($Name, $CommandType, $TotalCount, $ErrorAction)
    # Linux can list one program twice when /bin links to /usr/bin.
    $source = if ($Name -eq 'id') { 'Get-FixtureIdentity' } else { 'Get-FixtureStat' }
    1..$(if ($TotalCount -eq 1) { 1 } else { 2 }) | ForEach-Object { @{ Source = $source } }
}
function Get-FixtureIdentity { '1001' }
function Get-FixtureStat {
    param([Alias('f')][string]$Format, [string]$Path)
    $mode = if ($Format -eq '%u:%Lp') { $FixtureMode.Substring($FixtureMode.Length - 3) } else { $FixtureMode }
    "$($FixtureOwner):$mode"
}
'@ + "`n" + $body)

            if ($Rejected) {
                { & $probe $TestDrive $FixtureMode $FixtureOwner $UseImmediateParent } | Should -Throw '*not writable by other accounts*'
            }
            else {
                { & $probe $TestDrive $FixtureMode $FixtureOwner $UseImmediateParent } | Should -Not -Throw
            }
        }

        It 'Uses application data without a shared-temp fallback' {
            $base = [Environment]::GetFolderPath([Environment+SpecialFolder]::LocalApplicationData, [Environment+SpecialFolderOption]::DoNotVerify)
            Get-FinOpsParquetCachePath | Should -Be (Join-Path $base 'FinOpsToolkit/Explorer/parquet')
            (Get-Command Get-FinOpsParquetCachePath).Definition | Should -Not -Match 'GetTempPath'
        }

        It 'Creates a new owner-only directory and refuses to reuse it' {
            $path = New-FinOpsPrivateDirectory -Path (Join-Path $TestDrive 'private-data') -RequireNew
            if ($IsWindows) {
                $security = Get-Acl -LiteralPath $path
                $security.AreAccessRulesProtected | Should -BeTrue
                $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
                try {
                    $rules = @($security.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]))
                    $rules.Count | Should -Be 1
                    $rules[0].IdentityReference.Value | Should -Be $identity.User.Value
                }
                finally { $identity.Dispose() }
            }
            else {
                $mode = [IO.File]::GetUnixFileMode($path)
                ([int]$mode -band 511) | Should -Be 448
            }
            { New-FinOpsPrivateDirectory -Path $path -RequireNew } | Should -Throw '*already exists*'
        }

        It 'Refuses a cache writable by other Windows users' -Skip:(-not $IsWindows) {
            $path = New-FinOpsPrivateDirectory -Path (Join-Path $TestDrive 'unsafe-cache') -RequireNew
            $security = Get-Acl -LiteralPath $path
            $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                    [Security.Principal.SecurityIdentifier]::new('S-1-1-0'), [Security.AccessControl.FileSystemRights]::Write,
                    [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit',
                    [Security.AccessControl.PropagationFlags]::None, [Security.AccessControl.AccessControlType]::Allow))
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($path), $security)

            { New-FinOpsPrivateDirectory -Path $path } | Should -Throw '*writes by another account*'
        }

        It 'Refuses a Windows parent directory writable by other users' -Skip:(-not $IsWindows) {
            $parent = New-FinOpsPrivateDirectory -Path (Join-Path $TestDrive 'unsafe-parent') -RequireNew
            $security = Get-Acl -LiteralPath $parent
            $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                    [Security.Principal.SecurityIdentifier]::new('S-1-1-0'), [Security.AccessControl.FileSystemRights]::Write,
                    [Security.AccessControl.InheritanceFlags]::None, [Security.AccessControl.PropagationFlags]::None,
                    [Security.AccessControl.AccessControlType]::Allow))
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($parent), $security)

            { New-FinOpsPrivateDirectory -Path (Join-Path $parent 'download') -RequireNew } | Should -Throw '*writes by another account*'
            Test-Path -LiteralPath (Join-Path $parent 'download') | Should -BeFalse
        }

        It 'Rejects replacement permissions on a higher Windows ancestor before creating children' -Skip:(-not $IsWindows) {
            $grandparent = New-FinOpsPrivateDirectory -Path (Join-Path $TestDrive 'unsafe-grandparent') -RequireNew
            $parent = New-FinOpsPrivateDirectory -Path (Join-Path $grandparent 'protected-parent') -RequireNew
            $security = Get-Acl -LiteralPath $grandparent
            $security.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                    [Security.Principal.SecurityIdentifier]::new('S-1-1-0'), [Security.AccessControl.FileSystemRights]::FullControl,
                    [Security.AccessControl.InheritanceFlags]::None, [Security.AccessControl.PropagationFlags]::None,
                    [Security.AccessControl.AccessControlType]::Allow))
            [IO.FileSystemAclExtensions]::SetAccessControl([IO.DirectoryInfo]::new($grandparent), $security)

            { New-FinOpsPrivateDirectory -Path (Join-Path $parent 'new-parent/cache') -RequireNew } | Should -Throw '*writes by another account*'
            Test-Path -LiteralPath (Join-Path $parent 'new-parent') | Should -BeFalse
        }

        It 'Makes the raw download directory private before downloading and removes it on failure' {
            InModuleScope FinOpsExplorer -Parameters @{ FixtureRoot = (Join-Path $TestDrive 'download-root') } {
                param($FixtureRoot)
                $cachePath = Join-Path $FixtureRoot 'parquet'
                $probe = @{ Path = $null; Private = $false }
                Mock Get-FinOpsParquetCachePath { $cachePath }
                Mock New-AzStorageContext { $null }
                Mock Get-AzDataLakeGen2ChildItem {
                    if ($FileSystem -eq 'ingestion') { return @() }
                    [pscustomobject]@{ IsDirectory = $false; Path = 'fixture/20260901-20260930/202609201200/run/part.csv' }
                    [pscustomobject]@{ IsDirectory = $false; Path = 'fixture/20260901-20260930/202609201200/run/manifest.json' }
                }
                Mock Get-AzDataLakeGen2ItemContent {
                    $probe.Path = Split-Path $Destination -Parent
                    $probe.Private = if ($IsWindows) { (Get-Acl -LiteralPath $probe.Path).AreAccessRulesProtected }
                    else { ([int][IO.File]::GetUnixFileMode($probe.Path) -band 511) -eq 448 }
                    throw 'Intentional synthetic stop before downloading.'
                }

                { Read-FinOpsHubData -StorageAccountName 'synthetic' -ResourceGroupName 'synthetic' -Months 1 } | Should -Throw '*Intentional synthetic stop*'

                $probe.Private | Should -BeTrue
                Split-Path $probe.Path -Parent | Should -Be $FixtureRoot
                Test-Path -LiteralPath $probe.Path | Should -BeFalse
            }
        }
    }

    Context 'Pinned restore inputs' {
        It 'Restores exact package versions through <ClientKind>' -ForEach @(
            @{ ClientKind = 'dotnet' }
            @{ ClientKind = 'nuget.exe' }
        ) {
            $root = Join-Path $TestDrive $ClientKind
            [void](New-Item -ItemType Directory -Path $root -Force)
            $clientPath = Join-Path $root 'synthetic-client.ps1'
            Set-Content -LiteralPath $clientPath -Value 'exit 0'

            Invoke-NuGetRestore -Client @{ Kind = $ClientKind; Path = $clientPath } -PackageId 'Parquet.Net' -Version '4.24.0' -PackageDir (Join-Path $root 'packages') -WorkingPath $root

            $fileName = if ($ClientKind -eq 'dotnet') { 'parquet-restore.csproj' } else { 'packages.config' }
            $document = [xml](Get-Content -LiteralPath (Join-Path $root "restore/$fileName") -Raw)
            $locked = @(Get-FinOpsParquetPackageLock)
            $entries = if ($ClientKind -eq 'dotnet') { @($document.Project.ItemGroup.PackageReference) } else { @($document.packages.package) }
            $entries.Count | Should -Be $locked.Count
            foreach ($package in $locked) {
                if ($ClientKind -eq 'dotnet') { ($entries | Where-Object Include -EQ $package.Id).Version | Should -Be "[$($package.Version)]" }
                else { ($entries | Where-Object id -EQ $package.Id).version | Should -Be $package.Version }
            }
            ($locked | Where-Object Id -EQ 'Snappier').Version | Should -Be '1.3.1'
            if ($ClientKind -eq 'dotnet') { $document.Project.PropertyGroup.DisableImplicitFrameworkReferences | Should -Be 'true' }
        }
    }

    Context 'Package root discovery' {

        It 'Finds the nuget.exe layout of id.version then lib' {
            $root = & $script:NewTempTree
            try {
                New-Item -ItemType Directory -Path (Join-Path $root 'Parquet.Net.4.24.0\lib\net8.0') -Force | Out-Null

                $found = @(Get-RestoredPackageRoot -PackageDir $root)

                $found.Count | Should -Be 1
                $found[0] | Should -BeLike '*Parquet.Net.4.24.0'
            }
            finally { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'Finds the dotnet restore layout of id then version then lib' {
            # dotnet nests the version a level deeper than nuget.exe does; missing
            # this layout would stage zero assemblies on macOS and Linux.
            $root = & $script:NewTempTree
            try {
                New-Item -ItemType Directory -Path (Join-Path $root 'parquet.net\4.24.0\lib\net8.0') -Force | Out-Null

                $found = @(Get-RestoredPackageRoot -PackageDir $root)

                $found.Count | Should -Be 1
                $found[0] | Should -BeLike '*4.24.0'
            }
            finally { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'Finds a package that ships only native runtimes' {
            $root = & $script:NewTempTree
            try {
                New-Item -ItemType Directory -Path (Join-Path $root 'ironcompress\1.5.2\runtimes\linux-x64\native') -Force | Out-Null

                $found = @(Get-RestoredPackageRoot -PackageDir $root)

                $found.Count | Should -Be 1
            }
            finally { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
        }

        It 'Ignores directories that hold neither lib nor runtimes' {
            $root = & $script:NewTempTree
            try {
                New-Item -ItemType Directory -Path (Join-Path $root 'some.tool\1.0.0\tools') -Force | Out-Null

                @(Get-RestoredPackageRoot -PackageDir $root).Count | Should -Be 0
            }
            finally { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    Context 'Payload hashing covers native libraries' {

        It 'Includes .so and .dylib alongside .dll' {
            # The integrity manifest must cover native payloads too; a .dll-only
            # filter left the Linux and macOS native libraries unverified.
            $root = & $script:NewTempTree
            try {
                $lib = Join-Path $root 'lib'
                $native = Join-Path $root 'runtimes\linux-x64\native'
                New-Item -ItemType Directory -Path $lib -Force | Out-Null
                New-Item -ItemType Directory -Path $native -Force | Out-Null
                Set-Content -LiteralPath (Join-Path $lib 'Parquet.dll') -Value 'x'
                Set-Content -LiteralPath (Join-Path $native 'libironcompress.so') -Value 'x'
                Set-Content -LiteralPath (Join-Path $native 'libironcompress.dylib') -Value 'x'
                Set-Content -LiteralPath (Join-Path $native 'notes.txt') -Value 'x'

                $names = @(Get-ParquetPayloadFile -BasePath $root | ForEach-Object { $_.Name })

                $names | Should -Contain 'Parquet.dll'
                $names | Should -Contain 'libironcompress.so'
                $names | Should -Contain 'libironcompress.dylib'
                $names | Should -Not -Contain 'notes.txt'
            }
            finally { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }

    Context 'Cache provenance' {
        It 'Returns an unavailable reason without losing the cache when <Failure>' -ForEach @(
            @{ Failure = 'verifier missing' }
            @{ Failure = 'verifier preparation fails' }
            @{ Failure = 'cleanup fails' }
        ) {
            InModuleScope FinOpsExplorer -Parameters @{ FixturePath = (Join-Path $TestDrive ('unavailable-' + $Failure.Replace(' ', '-'))); Failure = $Failure } {
                param($FixturePath, $Failure)
                $cacheRoot = New-FinOpsPrivateDirectory -Path $FixturePath -RequireNew
                $fixtureFailure = $Failure
                $lib = Join-Path $cacheRoot 'lib'
                [void](New-Item -ItemType Directory -Path $lib)
                Set-Content -LiteralPath (Join-Path $lib 'Parquet.dll') -Value 'Synthetic cached bytes'
                New-ParquetManifest -BasePath $cacheRoot -ManifestPath (Join-Path $cacheRoot 'parquet-manifest.json')
                Mock Get-FinOpsParquetCachePath { $cacheRoot }
                Mock Resolve-NuGetClient {
                    if ($fixtureFailure -eq 'verifier missing') { return @{ Kind = $null; Reason = 'Synthetic SDK unavailable.' } }
                    if ($fixtureFailure -eq 'verifier preparation fails') { throw 'Synthetic verifier download unavailable.' }
                    @{ Kind = 'nuget.exe'; Path = 'unused' }
                }
                Mock Assert-NuGetPackageSignature { throw 'Synthetic package verification failure.' }
                Mock Remove-Item { throw 'Synthetic locked cache.' } -ParameterFilter { $LiteralPath -eq $cacheRoot }
                Mock Invoke-NuGetRestore { throw 'No restore is allowed.' }
                Mock Import-ParquetAssemblies { throw 'No assembly load is allowed.' }

                Install-ParquetReader -WarningAction SilentlyContinue | Should -BeFalse

                Test-Path -LiteralPath (Join-Path $lib 'Parquet.dll') | Should -BeTrue
                $script:FinOpsParquetUnavailableReason | Should -Match 'Synthetic'
                Should -Invoke Invoke-NuGetRestore -Times 0 -Exactly
                Should -Invoke Import-ParquetAssemblies -Times 0 -Exactly
                if ($fixtureFailure -ne 'cleanup fails') { Should -Invoke Remove-Item -Times 0 -Exactly -ParameterFilter { $LiteralPath -eq $cacheRoot } }
            }
        }

        It 'Reuses matching cached payloads only after package verification' {
            InModuleScope FinOpsExplorer -Parameters @{ FixturePath = (Join-Path $TestDrive 'verified-cache') } {
                param($FixturePath)
                $cacheRoot = New-FinOpsPrivateDirectory -Path $FixturePath -RequireNew
                $source = Join-Path $cacheRoot 'fixture-source'
                $packageContent = Join-Path $source 'lib/net8.0'
                $packages = Join-Path $cacheRoot 'packages'
                $staged = Join-Path $cacheRoot 'lib'
                foreach ($directory in @($packageContent, $packages, $staged)) { [void](New-Item -ItemType Directory -Path $directory -Force) }
                Set-Content -LiteralPath (Join-Path $packageContent 'Parquet.dll') -Value 'Synthetic package payload'
                [IO.Compression.ZipFile]::CreateFromDirectory($source, (Join-Path $packages 'fixture.nupkg'))
                $algorithm = [Security.Cryptography.SHA512]::Create()
                try { $fixtureHash = [Convert]::ToBase64String($algorithm.ComputeHash([IO.File]::ReadAllBytes((Join-Path $packages 'fixture.nupkg')))) }
                finally { $algorithm.Dispose() }
                Mock Get-FinOpsParquetPackageLock { @{ Id = 'Fixture'; Version = '1.0.0'; Sha512 = $fixtureHash } }
                Copy-Item -LiteralPath (Join-Path $packageContent 'Parquet.dll') -Destination (Join-Path $staged 'Parquet.dll')
                New-ParquetManifest -BasePath $cacheRoot -ManifestPath (Join-Path $cacheRoot 'parquet-manifest.json')
                $events = [Collections.Generic.List[string]]::new()
                Mock Get-FinOpsParquetCachePath { $cacheRoot }
                Mock Resolve-NuGetClient { [pscustomobject]@{ Kind = 'nuget.exe'; Path = 'unused' } }
                Mock Assert-NuGetPackageSignature { [void]$events.Add('Verify') }
                Mock Invoke-NuGetRestore { throw 'A verified cache must not restore packages.' }
                Mock Import-ParquetAssemblies { [void]$events.Add('Load') }

                Install-ParquetReader | Should -BeTrue

                @($events) | Should -Be @('Verify', 'Load')
                Should -Invoke Invoke-NuGetRestore -Times 0 -Exactly
                Should -Invoke Assert-NuGetPackageSignature -Times 1 -Exactly
            }
        }

        It 'Discards incomplete restore state before retrying package acquisition' {
            InModuleScope FinOpsExplorer -Parameters @{ FixturePath = (Join-Path $TestDrive 'partial-cache') } {
                param($FixturePath)
                $cacheRoot = New-FinOpsPrivateDirectory -Path $FixturePath -RequireNew
                $marker = Join-Path $cacheRoot 'restore/obj/unverified-state.txt'
                [void](New-Item -ItemType Directory -Path (Split-Path $marker -Parent) -Force)
                Set-Content -LiteralPath $marker -Value 'Synthetic incomplete restore state'
                Mock Get-FinOpsParquetCachePath { $cacheRoot }
                Mock Resolve-NuGetClient { [pscustomobject]@{ Kind = 'dotnet'; Path = 'unused' } }
                Mock Invoke-NuGetRestore {
                    Test-Path -LiteralPath $marker | Should -BeFalse
                    throw 'Downloads are prohibited in this test.'
                }
                Mock Import-ParquetAssemblies { }

                Install-ParquetReader -WarningAction SilentlyContinue | Should -BeFalse

                Should -Invoke Invoke-NuGetRestore -Times 1 -Exactly
                Should -Invoke Import-ParquetAssemblies -Times 0 -Exactly
            }
        }

        It 'Requires staged payloads to match the verified package archives' {
            $root = Join-Path $TestDrive 'package-payload'
            $packageContent = Join-Path $root 'source/lib/net8.0'
            $otherFramework = Join-Path $root 'source/lib/net6.0'
            $otherRuntime = Join-Path $root 'source/runtimes/other-x64/native'
            $staged = Join-Path $root 'cache/lib'
            $packages = Join-Path $root 'cache/packages'
            foreach ($directory in @($packageContent, $otherFramework, $otherRuntime, $staged, $packages)) { [void](New-Item -ItemType Directory -Path $directory -Force) }
            $assembly = Join-Path $packageContent 'Parquet.dll'
            Set-Content -LiteralPath $assembly -Value 'Synthetic verified package payload'
            Set-Content -LiteralPath (Join-Path $otherFramework 'Parquet.dll') -Value 'Different target framework payload'
            Set-Content -LiteralPath (Join-Path $otherRuntime 'fixture.dll') -Value 'Different runtime payload'
            [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $root 'source'), (Join-Path $packages 'fixture.nupkg'))
            $algorithm = [Security.Cryptography.SHA512]::Create()
            try { $fixtureHash = [Convert]::ToBase64String($algorithm.ComputeHash([IO.File]::ReadAllBytes((Join-Path $packages 'fixture.nupkg')))) }
            finally { $algorithm.Dispose() }
            Mock Get-FinOpsParquetPackageLock -ModuleName FinOpsExplorer { @{ Id = 'Fixture'; Version = '1.0.0'; Sha512 = $fixtureHash } }
            Copy-Item -LiteralPath $assembly -Destination (Join-Path $staged 'Parquet.dll')

            { Assert-ParquetPackagePayload -BasePath (Join-Path $root 'cache') -PackageDir $packages } | Should -Not -Throw

            Copy-Item -LiteralPath (Join-Path $otherFramework 'Parquet.dll') -Destination (Join-Path $staged 'Parquet.dll') -Force
            { Assert-ParquetPackagePayload -BasePath (Join-Path $root 'cache') -PackageDir $packages } | Should -Throw '*does not match*'

            Copy-Item -LiteralPath $assembly -Destination (Join-Path $staged 'Parquet.dll') -Force
            $runtimeDestination = Join-Path $root 'cache/runtimes/other-x64/native'
            [void](New-Item -ItemType Directory -Path $runtimeDestination -Force)
            Copy-Item -LiteralPath (Join-Path $otherRuntime 'fixture.dll') -Destination $runtimeDestination
            { Assert-ParquetPackagePayload -BasePath (Join-Path $root 'cache') -PackageDir $packages } | Should -Throw '*does not match*'
            Remove-Item -LiteralPath (Join-Path $runtimeDestination 'fixture.dll')

            Set-Content -LiteralPath (Join-Path $staged 'Parquet.dll') -Value 'Different payload'
            New-ParquetManifest -BasePath (Join-Path $root 'cache') -ManifestPath (Join-Path $root 'cache/parquet-manifest.json')
            { Assert-ParquetPackagePayload -BasePath (Join-Path $root 'cache') -PackageDir $packages } | Should -Throw '*does not match*'

            Copy-Item -LiteralPath (Join-Path $packages 'fixture.nupkg') -Destination (Join-Path $packages 'duplicate.nupkg')
            { Get-VerifiedParquetPackage -PackageDir $packages } | Should -Throw '*unexpected or duplicate*'
            Remove-Item -LiteralPath (Join-Path $packages 'duplicate.nupkg')
            Remove-Item -LiteralPath (Join-Path $packages 'fixture.nupkg')
            { Get-VerifiedParquetPackage -PackageDir $packages } | Should -Throw '*missing pinned*'
        }

        It 'Rejects an unrelated package before invoking the signature verifier' {
            $packages = Join-Path $TestDrive 'unexpected-packages'
            [void](New-Item -ItemType Directory -Path $packages -Force)
            Set-Content -LiteralPath (Join-Path $packages 'unrelated.nupkg') -Value 'Synthetic unrelated archive'

            { Assert-NuGetPackageSignature -Client @{ Kind = 'dotnet'; Path = 'must-not-execute' } -PackageDir $packages } | Should -Throw '*unexpected or duplicate package*'
        }

        It 'Does not load a self-hashed cache without verified packages' {
            InModuleScope FinOpsExplorer -Parameters @{ FixturePath = (Join-Path $TestDrive 'unverified-cache') } {
                param($FixturePath)
                $cacheRoot = $FixturePath
                $lib = Join-Path $cacheRoot 'lib'
                [void](New-Item -ItemType Directory -Path $lib -Force)
                Copy-Item -LiteralPath ([object].Assembly.Location) -Destination (Join-Path $lib 'Parquet.dll')
                New-ParquetManifest -BasePath $cacheRoot -ManifestPath (Join-Path $cacheRoot 'parquet-manifest.json')
                Mock Get-FinOpsParquetCachePath { $cacheRoot }
                Mock Resolve-NuGetClient { [pscustomobject]@{ Kind = 'nuget.exe'; Path = 'unused' } }
                Mock Assert-NuGetPackageSignature { throw 'Synthetic package verification failure.' }
                Mock Invoke-NuGetRestore { throw 'Downloads are prohibited in this test.' }
                Mock Import-ParquetAssemblies { }

                Install-ParquetReader -WarningAction SilentlyContinue | Should -BeFalse

                Should -Invoke Import-ParquetAssemblies -Times 0 -Exactly
            }
        }
    }

    Context 'Pinned hash verification' {

        It '<Case>' -Tag 'PackagePlatform' -ForEach @(
            @{ Case = 'Accepts pinned archives on macOS without running the client'; FixtureMacOS = $true; Pin = 'match'; ExpectedError = $null }
            @{ Case = 'Rejects a mismatched archive on macOS'; FixtureMacOS = $true; Pin = 'mismatch'; ExpectedError = '*does not match a pinned SHA-512 hash*re-signs*' }
            @{ Case = 'Rejects a package without a pinned hash on macOS'; FixtureMacOS = $true; Pin = 'missing'; ExpectedError = '*no SHA-512 hash for Fixture 1.0.0*' }
            @{ Case = 'Still verifies signatures on other platforms'; FixtureMacOS = $false; Pin = 'match'; ExpectedError = '*signature verification failed*' }
        ) {
            InModuleScope FinOpsExplorer -Parameters @{ Root = (Join-Path $TestDrive "pin-$Pin-$FixtureMacOS"); FixtureMacOS = $FixtureMacOS; Pin = $Pin; ExpectedError = $ExpectedError } {
                param($Root, $FixtureMacOS, $Pin, $ExpectedError)
                [void](New-Item -ItemType Directory -Path $Root -Force)
                $archive = Join-Path $Root 'fixture.nupkg'
                Set-Content -LiteralPath $archive -Value 'Synthetic pinned archive'
                $hash = [Convert]::ToBase64String([Security.Cryptography.SHA512]::HashData([IO.File]::ReadAllBytes($archive)))
                if ($Pin -eq 'mismatch') { Add-Content -LiteralPath $archive -Value 'Re-signed by a feed' }
                if ($Pin -eq 'missing') { $hash = '' }
                Mock Get-FinOpsParquetPackageLock { @{ Id = 'Fixture'; Version = '1.0.0'; Sha512 = $hash } }
                $client = Join-Path $Root 'client.ps1'
                Set-Content -LiteralPath $client -Value 'exit 1'
                $definition = (Get-Command Assert-NuGetPackageSignature).Definition.Replace('$IsMacOS', '$FixtureMacOS')
                $probe = [scriptblock]::Create($definition)

                $verify = { & $probe -Client @{ Kind = 'dotnet'; Path = $client } -PackageDir $Root }

                if ($ExpectedError) { $verify | Should -Throw $ExpectedError }
                else { $verify | Should -Not -Throw }
            }
        }
    }

    Context 'Client resolution' {

        It 'Selects the documented client behavior for <Case>' -Tag 'PackagePlatform' -ForEach @(
            @{ Case = 'macOS supported SDK'; FixtureMacOS = $true; SdkPresent = $true; SdkLines = @('8.0.400 [/fixture/sdk]'); ExpectedKind = 'dotnet'; Reason = $null; ExpectedLookups = 1 }
            @{ Case = 'macOS older SDK'; FixtureMacOS = $true; SdkPresent = $true; SdkLines = @('7.0.400 [/fixture/sdk]'); ExpectedKind = $null; Reason = 'older than 8.0'; ExpectedLookups = 1 }
            @{ Case = 'Linux without dotnet'; FixtureMacOS = $false; SdkPresent = $false; SdkLines = @(); ExpectedKind = $null; Reason = 'not installed'; ExpectedLookups = 1 }
            @{ Case = 'Linux runtime only'; FixtureMacOS = $false; SdkPresent = $true; SdkLines = @(); ExpectedKind = $null; Reason = 'only the .NET runtime'; ExpectedLookups = 1 }
            @{ Case = 'Linux older SDK'; FixtureMacOS = $false; SdkPresent = $true; SdkLines = @('7.0.400 [/fixture/sdk]'); ExpectedKind = $null; Reason = 'older than 8.0'; ExpectedLookups = 1 }
            @{ Case = 'Linux supported SDK'; FixtureMacOS = $false; SdkPresent = $true; SdkLines = @('7.0.400 [/fixture/sdk]', '8.0.400 [/fixture/sdk]'); ExpectedKind = 'dotnet'; Reason = $null; ExpectedLookups = 1 }
        ) {
            $definition = (Get-Command Resolve-NuGetClient).Definition.Replace('$IsWindows', '$fixtureWindows').Replace('$IsMacOS', '$FixtureMacOS')
            $probe = [scriptblock]::Create($definition)
            Set-Variable -Name fixtureWindows -Value $false -Scope Local
            $lookups = [Collections.Generic.List[string]]::new()
            Mock Get-Command {
                $lookups.Add([string]$Name)
                # Linux can list one program twice when /bin links to /usr/bin.
                if ($SdkPresent) { 1..$(if ($TotalCount -eq 1) { 1 } else { 2 }) | ForEach-Object { @{ Source = 'Invoke-FixtureDotnet' } } }
            } -ParameterFilter { $Name -eq 'dotnet' -and $CommandType -eq 'Application' }
            function Invoke-FixtureDotnet {
                $args.Count | Should -Be 1
                $args[0] | Should -Be '--list-sdks'
                $SdkLines
            }
            Mock Invoke-WebRequest { throw 'Non-Windows package setup must not download nuget.exe.' }

            $result = & $probe -CachePath $TestDrive

            $result.Kind | Should -Be $ExpectedKind
            $lookups.Count | Should -Be $ExpectedLookups
            if ($Reason) { $result.Reason | Should -Match $Reason }
            else {
                $result.Reason | Should -BeNullOrEmpty
                $result.Path | Should -Be 'Invoke-FixtureDotnet'
            }
        }

        It 'Reports a runtime identifier shaped os-arch' {
            Get-FinOpsNativeRid | Should -Match '^(win|osx|linux)-(x64|x86|arm64|arm)$'
        }

        It 'Rejects and deletes a cached nuget.exe that is not validly signed' -Skip:(-not $IsWindows) {
            # A cached copy lives in a writable path, so it is re-validated on
            # every use rather than trusted because it already exists.
            $root = & $script:NewTempTree
            try {
                $planted = Join-Path $root 'nuget.exe'
                Set-Content -LiteralPath $planted -Value 'not a signed binary'

                { Resolve-NuGetClient -CachePath $root } | Should -Throw '*Authenticode*'
                Test-Path -LiteralPath $planted | Should -BeFalse
            }
            finally { Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue }
        }
    }
}
