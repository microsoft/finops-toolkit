# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

& "$PSScriptRoot/../Initialize-Tests.ps1"

Describe 'Start-FinOpsCostExport' {
    BeforeAll {
        [Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSUseDeclaredVarsMoreThanAssignments", "")]
        $exportName = 'ftk-test-Start-FinOpsCostExport'

        [Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSUseDeclaredVarsMoreThanAssignments", "")]
        $scope = "/subscriptions/$([Guid]::NewGuid())"

        [Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSUseDeclaredVarsMoreThanAssignments", "")]
        $mockExport = @{
            id   = "$scope/providers/Microsoft.CostManagement/exports/$exportName"
            name = $exportName
        }
    }

    It 'Should fail if export does not exist' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $null }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' { $null }
        $params = @{
            Name  = $exportName
            Scope = $scope
        }

        # Act
        { Start-FinOpsCostExport @params } | Should -Throw

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' -Times 1
    }

    It 'Should call /run with default dates' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' { @{ Success = $true } }
        $params = @{
            Name  = $exportName
            Scope = $scope
        }

        # Act
        $success = Start-FinOpsCostExport @params

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 1 `
            -ParameterFilter { return $body -eq $null }
        $success | Should -Be $true
    }

    It 'Should call /run with default end date' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' { @{ Success = $true } }
        $params = @{
            Name      = $exportName
            Scope     = $scope
            StartDate = [datetime]'2024-01-01'
        }

        # Act
        $success = Start-FinOpsCostExport @params

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 1 -Exactly `
            -ParameterFilter { $body.timePeriod.from -eq '2024-01-01T00:00:00Z' -and $body.timePeriod.to -eq '2024-01-31T00:00:00Z' }
        $success | Should -Be $true
    }

    It 'Should call /run with start/end dates' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' { @{ Success = $true } }
        $params = @{
            Name      = $exportName
            Scope     = $scope
            StartDate = Get-Date -Year 2024 -Month 6 -Day 10 -Hour 0 -Minute 0 -Second 0 -Millisecond 0
            EndDate   = Get-Date -Year 2024 -Month 6 -Day 20 -Hour 0 -Minute 0 -Second 0 -Millisecond 0
        }

        # Act
        $success = Start-FinOpsCostExport @params

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 1 -Exactly `
            -ParameterFilter { $body.timePeriod.from -eq '2024-06-10T00:00:00Z' -and $body.timePeriod.to -eq '2024-06-20T00:00:00Z' }
        $success | Should -Be $true
    }

    It 'Should use the requested calendar dates regardless of the local time zone' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' { @{ Success = $true } }

        # Local midnight converts to the previous day in UTC for any positive offset, which used
        # to shift the exported period back a day for callers east of UTC. Cover every DateTimeKind
        # the parameter binder can produce so the dates are never time zone converted.
        $params = @{
            Name      = $exportName
            Scope     = $scope
            StartDate = [datetime]::SpecifyKind([datetime]'2024-03-01', [DateTimeKind]::Local)
            EndDate   = [datetime]::SpecifyKind([datetime]'2024-03-31', [DateTimeKind]::Unspecified)
        }

        # Act
        $success = Start-FinOpsCostExport @params

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 1 -Exactly `
            -ParameterFilter { $body.timePeriod.from -eq '2024-03-01T00:00:00Z' -and $body.timePeriod.to -eq '2024-03-31T00:00:00Z' }
        $success | Should -Be $true
    }

    It 'Should call /run for backfill' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' { @{ Success = $true } }
        $today = (Get-Date).ToUniversalTime().Date
        $startOfMonth = $today.AddDays(1 - $today.Day)
        $params = @{
            Name     = $exportName
            Scope    = $scope
            Backfill = 3
        }

        # Act
        $success = Start-FinOpsCostExport @params

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times ($params.Backfill + 1) -Exactly
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 1 -Exactly -ParameterFilter {
            $body.timePeriod.from -eq $startOfMonth.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") `
                -and $body.timePeriod.to -eq $today.AddDays(-1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
        }
        foreach ($i in 1..($params.Backfill))
        {
            Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 1 -Exactly -ParameterFilter {
                $startDate = $startOfMonth.AddMonths($i * -1)
                $body.timePeriod.from -eq $startDate.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") `
                    -and $body.timePeriod.to -eq $startDate.AddMonths(1).AddMilliseconds(-1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
            }
        }
        $success | Should -Be $true
    }

    It 'Should report status when exporting multiple months' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' { @{ Success = $true } }
        Mock -ModuleName FinOpsToolkit -CommandName 'Write-Progress' {}

        # Act
        $success = Start-FinOpsCostExport `
            -Name $exportName `
            -Scope $scope `
            -Backfill 3

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Write-Progress' -Times 4
        $success | Should -Be $true
    }

    It 'Should adjust end date if it would be in the future' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' { @{ Success = $true } }

        # Set up dates for current month
        $today = (Get-Date).ToUniversalTime().Date
        $firstDayOfCurrentMonth = $today.AddDays(1 - $today.Day)
        $lastDayOfCurrentMonth = $firstDayOfCurrentMonth.AddMonths(1).AddDays(-1)

        # If testing in the last day of the month, this test might not be relevant
        # So we'll only run it if the last day of month is in the future
        if ($lastDayOfCurrentMonth -gt $today)
        {
            $params = @{
                Name      = $exportName
                Scope     = $scope
                StartDate = $firstDayOfCurrentMonth
                EndDate   = $lastDayOfCurrentMonth
            }

            # Act
            $success = Start-FinOpsCostExport @params

            # Assert
            Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 1 `
                -ParameterFilter {
                $body.timePeriod.from -eq $firstDayOfCurrentMonth.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") -and
                $body.timePeriod.to -eq $today.AddDays(-1).ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")
            }
            $success | Should -Be $true
        }
    }

    It 'Should retry the same month when throttled' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Write-Progress' {}

        # Mock Invoke-Rest to return throttled on first call, then success on second call
        $script:callCounter = 0
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' {
            $script:callCounter++
            if ($script:callCounter -eq 1)
            {
                return @{
                    Success   = $false
                    Throttled = $true
                }
            }
            else
            {
                return @{
                    Success   = $true
                    Throttled = $false
                }
            }
        }

        # Force sleep to return immediately to speed up test
        Mock -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' {}

        $params = @{
            Name     = $exportName
            Scope    = $scope
            Backfill = 1  # Just one month to simplify testing
        }

        # Act
        $success = Start-FinOpsCostExport @params

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 2
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' -Times 1
        $success | Should -Be $true
    }

    It 'Should retry a single-export run when throttled and succeed' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' {}
        $script:callCounter = 0
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' {
            $script:callCounter++
            if ($script:callCounter -eq 1)
            {
                return @{
                    Success   = $false
                    Throttled = $true
                    Headers   = @{ 'Retry-After' = '15' }
                }
            }
            return @{
                Success   = $true
                Throttled = $false
            }
        }

        # Act
        $success = Start-FinOpsCostExport -Name $exportName -Scope $scope

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 2 -Exactly
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' -Times 1 -Exactly `
            -ParameterFilter { $Seconds -eq 15 }
        $success | Should -Be $true
    }

    It 'Should honor <Scenario> delay header on HTTP 429' -ForEach @(
        @{ Scenario = 'consumption retry-after'; Headers = @{ 'x-ms-ratelimit-microsoft.consumption-retry-after' = '45' }; ExpectedSeconds = 45 }
        @{ Scenario = 'standard Retry-After'; Headers = @{ 'Retry-After' = '20' }; ExpectedSeconds = 20 }
        @{ Scenario = 'longest applicable header'; Headers = @{ 'Retry-After' = '10'; 'x-ms-ratelimit-microsoft.consumption-retry-after' = '35' }; ExpectedSeconds = 35 }
        @{ Scenario = 'missing header fallback'; Headers = $null; ExpectedSeconds = 60 }
        @{ Scenario = 'invalid header fallback'; Headers = @{ 'Retry-After' = 'invalid' }; ExpectedSeconds = 60 }
        @{ Scenario = 'non-positive header fallback'; Headers = @{ 'Retry-After' = '-5' }; ExpectedSeconds = 60 }
        @{ Scenario = 'zero header fallback'; Headers = @{ 'Retry-After' = '0' }; ExpectedSeconds = 60 }
    ) {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' {}
        $script:callCounter = 0
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' {
            $script:callCounter++
            if ($script:callCounter -eq 1)
            {
                return @{
                    Success   = $false
                    Throttled = $true
                    Headers   = $Headers
                }
            }
            return @{
                Success   = $true
                Throttled = $false
            }
        }

        # Act
        $success = Start-FinOpsCostExport -Name $exportName -Scope $scope

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 2 -Exactly
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' -Times 1 -Exactly `
            -ParameterFilter { $Seconds -eq $ExpectedSeconds }
        $success | Should -Be $true
    }

    It 'Should honor an HTTP-date Retry-After header' {
        # Arrange
        $retryDate = [datetimeoffset]::UtcNow.AddSeconds(25).ToString('r')
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' {}
        $script:callCounter = 0
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' {
            $script:callCounter++
            if ($script:callCounter -eq 1)
            {
                return @{
                    Success   = $false
                    Throttled = $true
                    Headers   = @{ 'Retry-After' = $retryDate }
                }
            }
            return @{
                Success   = $true
                Throttled = $false
            }
        }

        # Act
        $success = Start-FinOpsCostExport -Name $exportName -Scope $scope

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' -Times 1 -Exactly `
            -ParameterFilter { $Seconds -ge 1 -and $Seconds -le 30 }
        $success | Should -Be $true
    }

    It 'Should stop retrying after the maximum throttle retry limit' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' {}
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' {
            return @{
                Success    = $false
                Throttled  = $true
                StatusCode = 429
                Headers    = @{ 'Retry-After' = '5' }
                Content    = @{ error = @{ code = '429'; message = 'Too many requests.' } }
            }
        }

        # Act
        $success = Start-FinOpsCostExport -Name $exportName -Scope $scope -ErrorAction SilentlyContinue -ErrorVariable err

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 4 -Exactly
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' -Times 3 -Exactly
        $success | Should -Be $false
        $err | Should -Not -BeNullOrEmpty
        $err[0].Exception.Message | Should -Match 'after 3 retries'
    }

    It 'Should reset the retry budget between months in a multi-month backfill' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Write-Progress' {}
        Mock -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' {}
        $script:callCounter = 0
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' {
            $script:callCounter++
            if ($script:callCounter -le 4)
            {
                return @{
                    Success    = $false
                    Throttled  = $true
                    StatusCode = 429
                    Headers    = @{ 'Retry-After' = '5' }
                    Content    = @{ error = @{ code = '429'; message = 'Too many requests.' } }
                }
            }
            if ($script:callCounter -eq 5)
            {
                return @{
                    Success   = $false
                    Throttled = $true
                    Headers   = @{ 'Retry-After' = '7' }
                }
            }
            return @{
                Success   = $true
                Throttled = $false
            }
        }

        # Act
        $success = Start-FinOpsCostExport -Name $exportName -Scope $scope -Backfill 1 -ErrorAction SilentlyContinue -ErrorVariable err

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-Rest' -Times 6 -Exactly
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' -Times 4 -Exactly
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' -Times 1 -Exactly `
            -ParameterFilter { $Seconds -eq 7 }
        $success | Should -Be $false
        $err | Should -Not -BeNullOrEmpty
    }

    It 'Should retry HTTP 429 from Invoke-Rest when ErrorActionPreference is Stop (<Scenario>)' -ForEach @(
        @{ Scenario = 'JSON error body with consumption header'; ErrorBody = '{"error":{"code":"429","message":"Too many requests. Please retry after 12 seconds."}}'; HeaderName = 'x-ms-ratelimit-microsoft.consumption-retry-after'; HeaderValue = '12'; ExpectedSeconds = 12 }
        @{ Scenario = 'empty body with standard Retry-After header'; ErrorBody = ''; HeaderName = 'Retry-After'; HeaderValue = '18'; ExpectedSeconds = 18 }
    ) {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-FinOpsCostExport' { $mockExport }
        Mock -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' {}
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-AzAccessToken' {
            [pscustomobject]@{ Token = (ConvertTo-SecureString 'fake-token' -AsPlainText -Force) }
        }
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-AzContext' {
            [pscustomobject]@{ Environment = [pscustomobject]@{ ResourceManagerUrl = 'https://management.azure.com' } }
        }

        $script:webCallCounter = 0
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-WebRequest' {
            $script:webCallCounter++
            if ($script:webCallCounter -eq 1)
            {
                $httpResponse = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::TooManyRequests)
                $null = $httpResponse.Headers.TryAddWithoutValidation($HeaderName, $HeaderValue)
                $httpException = [Microsoft.PowerShell.Commands.HttpResponseException]::new('Too many requests', $httpResponse)
                $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                    $httpException,
                    'WebCmdletWebResponseException',
                    [System.Management.Automation.ErrorCategory]::InvalidOperation,
                    $null
                )
                if ($ErrorBody)
                {
                    $errorRecord.ErrorDetails = [System.Management.Automation.ErrorDetails]::new($ErrorBody)
                }
                throw $errorRecord
            }
            return [pscustomobject]@{
                StatusCode = [System.Net.HttpStatusCode]::OK
                Headers    = @{}
                Content    = '{}'
            }
        }

        # Act
        $prevErrorAction = $ErrorActionPreference
        $ErrorActionPreference = 'Stop'
        try
        {
            $success = Start-FinOpsCostExport -Name $exportName -Scope $scope
        }
        finally
        {
            $ErrorActionPreference = $prevErrorAction
        }

        # Assert
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Invoke-WebRequest' -Times 2 -Exactly
        Should -Invoke -ModuleName FinOpsToolkit -CommandName 'Start-Sleep' -Times 1 -Exactly `
            -ParameterFilter { $Seconds -eq $ExpectedSeconds }
        $success | Should -Be $true
    }

    It 'Should still emit Write-Error for non-429 structured errors from Invoke-Rest' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-AzAccessToken' {
            [pscustomobject]@{ Token = (ConvertTo-SecureString 'fake-token' -AsPlainText -Force) }
        }
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-AzContext' {
            [pscustomobject]@{ Environment = [pscustomobject]@{ ResourceManagerUrl = 'https://management.azure.com' } }
        }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-WebRequest' {
            $httpResponse = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::BadRequest)
            $httpException = [Microsoft.PowerShell.Commands.HttpResponseException]::new('Bad request', $httpResponse)
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $httpException,
                'WebCmdletWebResponseException',
                [System.Management.Automation.ErrorCategory]::InvalidOperation,
                $null
            )
            $errorRecord.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"error":{"code":"BadRequest","message":"Invalid period."}}')
            throw $errorRecord
        }

        # Act & Assert
        InModuleScope FinOpsToolkit {
            { Invoke-Rest -Method POST -Uri '/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.CostManagement/exports/test/run?api-version=2025-03-01' -CommandName 'Start-FinOpsCostExport' -ErrorAction Stop } | Should -Throw '*Invalid period*'
        }
    }

    It 'Should still emit Write-Error for HTTP 429 from Invoke-Rest when PassThruThrottled is not set' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-AzAccessToken' {
            [pscustomobject]@{ Token = (ConvertTo-SecureString 'fake-token' -AsPlainText -Force) }
        }
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-AzContext' {
            [pscustomobject]@{ Environment = [pscustomobject]@{ ResourceManagerUrl = 'https://management.azure.com' } }
        }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-WebRequest' {
            $httpResponse = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::TooManyRequests)
            $httpException = [Microsoft.PowerShell.Commands.HttpResponseException]::new('Too many requests', $httpResponse)
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $httpException,
                'WebCmdletWebResponseException',
                [System.Management.Automation.ErrorCategory]::InvalidOperation,
                $null
            )
            $errorRecord.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"error":{"code":"TooManyRequests","message":"Request throttled."}}')
            throw $errorRecord
        }

        # Act & Assert
        InModuleScope FinOpsToolkit {
            { Invoke-Rest -Method GET -Uri '/subscriptions/00000000-0000-0000-0000-000000000000/providers/Microsoft.CostManagement/exports?api-version=2025-03-01' -CommandName 'Get-FinOpsCostExport' -ErrorAction Stop } | Should -Throw '*Request throttled*'
        }
    }

    It 'Should report an error from Get-FinOpsCostExport when the list call receives HTTP 429' {
        # Arrange
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-AzAccessToken' {
            [pscustomobject]@{ Token = (ConvertTo-SecureString 'fake-token' -AsPlainText -Force) }
        }
        Mock -ModuleName FinOpsToolkit -CommandName 'Get-AzContext' {
            [pscustomobject]@{
                Subscription = @{ Id = '00000000-0000-0000-0000-000000000000' }
                Environment  = [pscustomobject]@{ ResourceManagerUrl = 'https://management.azure.com' }
            }
        }
        Mock -ModuleName FinOpsToolkit -CommandName 'Invoke-WebRequest' {
            $httpResponse = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]::TooManyRequests)
            $httpException = [Microsoft.PowerShell.Commands.HttpResponseException]::new('Too many requests', $httpResponse)
            $errorRecord = [System.Management.Automation.ErrorRecord]::new(
                $httpException,
                'WebCmdletWebResponseException',
                [System.Management.Automation.ErrorCategory]::InvalidOperation,
                $null
            )
            $errorRecord.ErrorDetails = [System.Management.Automation.ErrorDetails]::new('{"error":{"code":"TooManyRequests","message":"List call throttled."}}')
            throw $errorRecord
        }

        # Act & Assert
        { Get-FinOpsCostExport -Scope $scope -ErrorAction Stop } | Should -Throw '*List call throttled*'
    }
}
