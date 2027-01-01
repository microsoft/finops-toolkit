# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    .SYNOPSIS
    Initiates a Cost Management export run for the most recent period.

    .DESCRIPTION
    The Start-FinOpsCostExport command runs a Cost Management export for the most recent period by using the Run API.

    This command has been tested with the following API versions:
    - 2025-03-01 (default) – GA version for FocusCost and other datasets.
    - 2023-07-01-preview
    - 2023-08-01
    - 2023-03-01

    .PARAMETER Name
    Required. Name of the export.

    .PARAMETER Scope
    Optional. Resource ID of the scope to export data for. If empty, defaults to current subscription context.

    .PARAMETER StartDate
    Optional. Day to start pulling the data for. Interpreted as a UTC calendar date, so the day you specify is the day that gets exported, regardless of your local time zone. If not set, the export uses the dates defined in the export configuration.

    .PARAMETER EndDate
    Optional. Last day to pull data for. Interpreted as a UTC calendar date, so the day you specify is the day that gets exported, regardless of your local time zone. If not set and -StartDate is set, -EndDate uses the last day of the month. If not set and -StartDate isn't set, the export uses the dates defined in the export configuration.

    .PARAMETER Backfill
    Optional. Number of months to export the data for. Throttled (429) requests are retried up to 3 times per month using the server retry delay. Non-throttled failures aren't reattempted. Default = 0.

    .PARAMETER ApiVersion
    Optional. API version to use when calling the Cost Management Exports API. Default = 2025-03-01.

    .EXAMPLE
    Start-FinopsCostExport -Name 'CostExport'

    ### Export configured period
    Runs an export called `CostExport` for the configured period on the subscription configured in `Get-AzContext`.

    .EXAMPLE
    Start-FinopsCostExport `
        -Scope '/providers/Microsoft.Billing/billingAccounts/1234' `
        -Name 'CostExport' `
        -StartDate '2023-01-01' `
        -EndDate '2023-12-31'

    ### Export specific dates
    Runs an export called `CostExport` for a specific date range on the 1234 billing account.

    .EXAMPLE
    Start-FinopsCostExport `
        -Scope '/providers/Microsoft.Billing/billingAccounts/1234/billingProfiles/5678' `
        -Name 'CostExport' `
        -Backfill 12

    ### Backfill export
    Runs an export called `CostExport` for the previous 12 months on the 5678 billing profile.

    .LINK
    https://aka.ms/ftk/Start-FinOpsCostExport
#>
function Start-FinOpsCostExport
{
    [OutputType([bool])]
    [CmdletBinding(SupportsShouldProcess)]
    param
    (
        [Parameter(Mandatory = $true)]
        [string]
        $Name,

        [Parameter()]
        [string]
        $Scope,

        [Parameter()]
        [datetime]
        $StartDate,

        [Parameter()]
        [datetime]
        $EndDate,

        [Parameter()]
        [int]
        $Backfill,

        [Parameter()]
        [string]
        $ApiVersion = '2025-03-01'
    )

    $export = Get-FinOpsCostExport -Name $Name -Scope $Scope

    if (-not $export)
    {
        Write-Error "Export $Name not found. Did you specify the correct scope?" -ErrorAction Stop
        return
    }

    $runpath = "$($export.Id)/run?api-version=$ApiVersion"

    # -StartDate and -EndDate are calendar dates, not instants. Cost Management export periods
    # are UTC and day-granular, so keep the day the caller named and tag it as UTC. Converting
    # with ToUniversalTime() would move the period back a day for every caller east of UTC,
    # where local midnight falls on the previous UTC day.
    if ($StartDate)
    {
        $StartDate = [datetime]::SpecifyKind($StartDate.Date, [DateTimeKind]::Utc)
    }
    if ($EndDate)
    {
        $EndDate = [datetime]::SpecifyKind($EndDate.Date, [DateTimeKind]::Utc)
    }

    # Set start date if using -Backfill
    if ($Backfill -gt 0)
    {
        # TODO: Consider updating this to account for one-time exports where we should copy the start date from

        # If -StartDate is not set, assume the current month
        if (-not $StartDate)
        {
            $utcToday = (Get-Date).ToUniversalTime().Date
            $StartDate = $utcToday.AddDays(1 - $utcToday.Day)
        }

        # If -EndDate is not set, assume 1 month
        if (-not $EndDate)
        {
            $EndDate = $StartDate.AddMonths(1).AddDays(-1)
        }

        # Move start date to account for the backfill period
        $StartDate = $StartDate.AddMonths($Backfill * -1)
        Write-Verbose "Backfill $Backfill months = $($StartDate.ToString('yyyy-MM-dd"T"HH:mm:ss"Z"')) to $($EndDate.ToString('yyyy-MM-dd"T"HH:mm:ss"Z"'))"
    }

    # Remove time + set end date
    if ($StartDate)
    {
        if ($EndDate)
        {
            $EndDate = $EndDate.Date
        }
        else
        {
            $EndDate = $StartDate.AddMonths(1).AddDays(-1)
        }
        Write-Verbose "Updated dates = $($StartDate.ToString('yyyy-MM-dd"T"HH:mm:ss"Z"')) to $($EndDate.ToString('yyyy-MM-dd"T"HH:mm:ss"Z"'))"
    }

    # Start measuring progress
    $progressActivity = "Running exports"
    $months = (($EndDate.Year - $StartDate.Year) * 12) + $EndDate.Month - $StartDate.Month + 1
    if ($months -lt 1) { $months = 1 } # Assume at least 1 month to avoid errors
    $estimatedSecPerMonth = 6 # Estimated time to trigger a single month export accounting for throttling (10 per minute)

    function getRetryDelaySeconds($Headers, [int]$DefaultSeconds = 60)
    {
        if ($null -eq $Headers)
        {
            return $DefaultSeconds
        }

        # Cost Management Exports Run API returns x-ms-ratelimit-microsoft.consumption-retry-after
        # on HTTP 429; also honor standard Retry-After (seconds or HTTP-date).
        # See https://learn.microsoft.com/rest/api/cost-management/exports/execute
        $headerNames = @(
            'x-ms-ratelimit-microsoft.consumption-retry-after'
            'Retry-After'
        )
        $maxDelaySeconds = 0
        foreach ($headerName in $headerNames)
        {
            $rawValues = @()
            if ($Headers -is [System.Net.Http.Headers.HttpHeaders])
            {
                $values = $null
                if ($Headers.TryGetValues($headerName, [ref]$values))
                {
                    $rawValues = @($values)
                }
            }
            elseif ($Headers -is [System.Collections.IDictionary])
            {
                foreach ($key in $Headers.Keys)
                {
                    if ([string]::Equals([string]$key, $headerName, [System.StringComparison]::OrdinalIgnoreCase))
                    {
                        $rawValues += @($Headers[$key])
                    }
                }
            }

            foreach ($rawValue in $rawValues)
            {
                if ($null -eq $rawValue) { continue }
                $text = ([string]$rawValue).Trim()
                if ([string]::IsNullOrEmpty($text)) { continue }

                $parsedSeconds = 0
                $parsedDate = [datetimeoffset]::MinValue
                if ([int]::TryParse($text, [System.Globalization.NumberStyles]::Integer, [System.Globalization.CultureInfo]::InvariantCulture, [ref]$parsedSeconds))
                {
                    if ($parsedSeconds -gt $maxDelaySeconds)
                    {
                        $maxDelaySeconds = $parsedSeconds
                    }
                }
                elseif ([datetimeoffset]::TryParse($text, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsedDate))
                {
                    $dateDelaySeconds = [int][Math]::Ceiling(($parsedDate - [datetimeoffset]::UtcNow).TotalSeconds)
                    if ($dateDelaySeconds -gt $maxDelaySeconds)
                    {
                        $maxDelaySeconds = $dateDelaySeconds
                    }
                }
            }
        }

        if ($maxDelaySeconds -gt 0)
        {
            return $maxDelaySeconds
        }
        return $DefaultSeconds
    }

    # Loop thru each month
    $monthToExport = 0
    $maxThrottleRetries = 3
    $throttleRetries = 0
    $defaultRetryDelaySeconds = 60
    $success = $true
    $body = $null
    if ($StartDate)
    {
        Write-Verbose "Exporting $($StartDate) - $($EndDate)"
    }
    else
    {
        Write-Verbose "Exporting dates configured on the export definition"
    }

    if (-not $PSCmdlet.ShouldProcess($Name, 'Run cost export'))
    {
        return $false
    }

    do
    {
        # Report progress
        if ($months -gt 1)
        {
            $percent = [Math]::Round((1.0 * $monthToExport / $months) * 100, 0)
            $remaining = $estimatedSecPerMonth * ($months - $monthToExport)
            Write-Progress `
                -Activity $progressActivity `
                -Status "$percent% complete - $monthToExport of $months months" `
                -PercentComplete $percent `
                -SecondsRemaining $remaining
        }

        if ($StartDate)
        {
            # If more than one month
            if ($months -gt 1)
            {
                $firstDay = $EndDate.AddDays(-$EndDate.Day + 1).AddMonths($monthToExport * -1)
                $lastDay = $firstDay.AddMonths(1).AddMilliseconds(-1)
            }
            else
            {
                $firstDay = $StartDate
                $lastDay = $EndDate
            }

            # Ensure end date is not in the future
            $today = (Get-Date).ToUniversalTime().Date
            if ($lastDay -ge $today)
            {
                Write-Verbose "Adjusting end date to yesterday as it cannot be in the future."
                $lastDay = $today.AddDays(-1)
            }

            $body = @{ timePeriod = @{ from = $firstDay.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'"); to = $lastDay.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'") } }
            Write-Verbose "Executing $($firstDay.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")) to $($lastDay.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'")) export $runpath"
        }
        else
        {
            Write-Verbose "Executing export $runpath"
        }

        $response = Invoke-Rest -Method POST -Uri $runpath -Body $body -CommandName "Start-FinOpsCostExport" -PassThruThrottled
        $retryCurrentRequest = $false
        if ($response.Success)
        {
            Write-Verbose "Export executed successfully"
        }
        elseif (-not $response.Throttled)
        {
            Write-Error "Export failed to execute: ($($response.Content.error.code)) $($response.Content.error.message)"
        }

        # If export throttled, wait for the server-provided retry delay and retry up to $maxThrottleRetries times
        # https://learn.microsoft.com/rest/api/cost-management/exports/execute
        if ($response.Throttled -and $throttleRetries -lt $maxThrottleRetries)
        {
            $throttleRetries++
            $retryDelaySeconds = getRetryDelaySeconds -Headers $response.Headers -DefaultSeconds $defaultRetryDelaySeconds
            Write-Verbose "Export request throttled. Waiting $retryDelaySeconds seconds and retrying ($throttleRetries/$maxThrottleRetries)."

            # Report progress
            if ($months -gt 1)
            {
                Write-Progress `
                    -Activity $progressActivity `
                    -Status "$percent% complete - Throttled by Cost Management. Waiting $retryDelaySeconds seconds."
            }
            else
            {
                Write-Information "Requests are being throttled by Cost Management. Waiting $retryDelaySeconds seconds and retrying..."
            }
            Start-Sleep -Seconds $retryDelaySeconds
            $retryCurrentRequest = $true
        }
        else
        {
            if ($response.Throttled)
            {
                $errorCode = if ($response.Content.error.code) { $response.Content.error.code } else { $response.StatusCode }
                $errorMessage = if ($response.Content.error.message) { $response.Content.error.message } else { 'Too many requests.' }
                Write-Error "Export failed to execute after $maxThrottleRetries retries: ($errorCode) $errorMessage"
            }

            # If not retrying, then track the success and move to the next month
            $success = $success -and $response.Success
            $throttleRetries = 0
            $monthToExport += 1
        }
    } while ($retryCurrentRequest -or ($months -gt 1 -and $EndDate.AddMonths($monthToExport * -1) -ge $StartDate))

    if ($months -gt 1)
    {
        Write-Progress -Activity $progressActivity -Completed
    }
    return $success
}
