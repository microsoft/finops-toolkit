<#
.SYNOPSIS
    Compares the retail cost and the billed cost of virtual machines, using Cost Management cost details.

.DESCRIPTION
    Read-only. Azure Advisor estimates the savings of right-sizing and shutdown recommendations
    from retail prices and its own look-back period. This script returns, for each virtual
    machine, what was actually billed in a period: compute hours, retail cost, price sheet cost,
    billed cost, the discount against retail and the billed hourly rate. Use the output to
    restate the Advisor estimates at the rates and hours the customer is billed.

    The script requests a cost details report for each subscription (Cost Details API,
    generateCostDetailsReport), downloads the files and keeps the rows of the virtual machines.
    The request only generates a report file. It does not change anything in the environment.

    To work offline, pass files that were already downloaded or exported with -CostDetailsPath.
    Actual or amortized cost details files and FOCUS exports are supported, in CSV format.

.PARAMETER SubscriptionIds
    Subscriptions to request cost details for. Required unless -CostDetailsPath is used.

.PARAMETER TenantId
    Optional. Tenant to connect to when there is no session for it.

.PARAMETER StartDate
    First day of the period. Default: 30 days ago. With -CostDetailsPath there is no default: the
    files are read in full, unless -StartDate or -EndDate is passed to keep only the rows from that day on.

.PARAMETER EndDate
    Last day of the period. Default: yesterday. The Cost Details API accepts up to one month per request.
    With -CostDetailsPath there is no default: pass -EndDate to keep only the rows up to that day.

.PARAMETER Metric
    ActualCost (default) or AmortizedCost. With ActualCost, usage covered by a reservation or a
    savings plan shows a cost of zero. Use AmortizedCost to see the commitment cost spread over the usage.

.PARAMETER VmListPath
    Optional. Text file with one resource ID per line (for example the resources in the Advisor
    right-sizing recommendations). If omitted, all virtual machines in the cost details are included.

.PARAMETER CostDetailsPath
    Optional. A CSV file, or a folder with CSV files (read recursively), to process instead of calling
    the API. Accepts actual or amortized cost details files and FOCUS exports. For FOCUS files,
    -Metric selects BilledCost (ActualCost) or EffectiveCost (AmortizedCost).
    Only uncompressed CSV is supported. Exports that write gzip-compressed CSV (.csv.gz) or Parquet
    files aren't read: set the export to CSV without compression, or decompress the files first.
    In a folder, only the newest run of each export period is read, and CSV files without the
    expected columns are skipped and logged. A file that is passed directly must be a cost file.
    Runs are told apart by the manifest.json in each run folder. Exports that don't write one
    (older exports without partitioning) are read in full, so pass the file of one run directly.
    Point the folder at one export: files from more than one export or format give a warning,
    because the same usage can be counted more than once.
    All the periods in the folder are read. The log shows the first and last day that was read and
    warns when they span more than one month. Use -StartDate and -EndDate to keep one period.

.PARAMETER OutputPath
    Folder for the output files. Default: current folder.

.PARAMETER TimeoutMinutes
    How long to wait for each cost details report. Default: 20.

.EXAMPLE
    ./Get-VmBilledRates.ps1 -SubscriptionIds '00000000-0000-0000-0000-000000000000' -VmListPath ./rightsizing-vms.txt

.EXAMPLE
    ./Get-VmBilledRates.ps1 -CostDetailsPath ./exports -Metric AmortizedCost

.NOTES
    Requires Az.Accounts, an active Connect-AzAccount session and access to cost data on each
    subscription (for example Cost Management Reader).
    Outputs:
      vm-billed-rates.csv       one row per virtual machine, with the first and last day of its cost rows
      vm-billed-rates-raw.csv   the cost detail rows behind each virtual machine
      vm-billed-rates-log.txt   what happened, per subscription
    Downloaded files are kept in Temp/costdetails under the output folder and can be deleted afterwards.
#>
[CmdletBinding()]
param(
    [string[]]$SubscriptionIds,
    [string]$TenantId,
    [datetime]$StartDate = (Get-Date).Date.AddDays(-30),
    [datetime]$EndDate = (Get-Date).Date.AddDays(-1),
    [ValidateSet('ActualCost', 'AmortizedCost')]
    [string]$Metric = 'ActualCost',
    [string]$VmListPath,
    [string]$CostDetailsPath,
    [string]$OutputPath = (Get-Location).Path,
    [int]$TimeoutMinutes = 20
)

$ErrorActionPreference = 'Stop'
$invariant = [System.Globalization.CultureInfo]::InvariantCulture
$log = New-Object System.Collections.Generic.List[string]

function Write-Status([string]$Message) {
    $line = "$(Get-Date -Format s)  $Message"
    Write-Host $line
    $log.Add($line)
}

# Cost details column names differ between agreement types, so each value is read from the first column that has it.
function Get-FirstNumber($Row, [string[]]$Names) {
    foreach ($n in $Names) {
        $v = $Row.$n
        if ($null -ne $v -and "$v" -ne '') {
            $d = 0.0
            if ([double]::TryParse("$v", [System.Globalization.NumberStyles]::Float, $invariant, [ref]$d)) { return $d }
        }
    }
    return $null
}

function Get-FirstString($Row, [string[]]$Names) {
    foreach ($n in $Names) { $v = $Row.$n; if ($null -ne $v -and "$v" -ne '') { return "$v" } }
    return ''
}

# Cost details dates are MM/dd/yyyy or yyyy-MM-dd, and FOCUS dates are ISO 8601 in UTC. Returns the day, or $null.
function ConvertTo-UsageDay([string]$Value) {
    if (-not $Value) { return $null }
    $d = [datetime]::MinValue
    $styles = [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal
    if ([datetime]::TryParse($Value, $invariant, $styles, [ref]$d)) { return $d.Date }
    return $null
}

# "1 Hour" -> 1, "10 Hours" -> 10, "100 Hours" -> 100, "Hours" -> 1. Anything that is not hours returns $null.
function Get-HoursPerUnit([string]$UnitOfMeasure) {
    if ($UnitOfMeasure -match '^\s*([\d\.,]+)?\s*Hours?\b') {
        if (-not $Matches[1]) { return 1.0 }
        return [double]::Parse(($Matches[1] -replace ',', ''), $invariant)
    }
    return $null
}

# Returns 'FOCUS', 'CostDetails' or $null from the header of a file, so a file of another type is not read as zero cost.
function Get-CostFileSchema([string]$File) {
    $header = Get-Content $File -TotalCount 1
    if (-not $header) { return $null }
    $columns = @(($header -split ',') | ForEach-Object { $_.Trim().Trim('"') })
    $hasAny = { param([string[]]$Names) @($Names | Where-Object { $columns -contains $_ }).Count -gt 0 }
    # The output files of this script have some of the same columns, so they're never read as input.
    if (& $hasAny 'ComputeHours', 'BilledComputeHourlyRate') { return $null }
    if ((& $hasAny 'ResourceId') -and (& $hasAny 'BilledCost', 'EffectiveCost') -and (& $hasAny 'ChargePeriodStart', 'ChargeCategory')) { return 'FOCUS' }
    if ((& $hasAny 'ResourceId', 'InstanceName', 'InstanceId') -and (& $hasAny 'CostInBillingCurrency', 'Cost', 'CostInUsd') -and (& $hasAny 'Quantity')) { return 'CostDetails' }
    return $null
}

function Add-MatchingRows([string]$File, [string]$Subscription) {
    $schema = Get-CostFileSchema $File
    if (-not $schema) { return $false }
    [void]$script:schemasRead.Add($schema)
    # FOCUS has both costs in one file, so -Metric picks the column. Cost details files hold one metric each.
    $focusCostColumn = if ($Metric -eq 'AmortizedCost') { 'EffectiveCost' } else { 'BilledCost' }
    if ($schema -eq 'FOCUS') { Write-Status "$(Split-Path $File -Leaf): FOCUS format, using $focusCostColumn" }

    Import-Csv $File | ForEach-Object {
        $rid = (Get-FirstString $_ @('ResourceId', 'InstanceName', 'InstanceId')).ToLowerInvariant()
        $include = if ($vmSet) { $vmSet.Contains($rid) } else { $rid -match '/providers/microsoft\.compute/virtualmachines/[^/]+$' }
        if ($include) {
            $rowDate = Get-FirstString $_ @('Date', 'UsageDate', 'ChargePeriodStart')
            $day = ConvertTo-UsageDay $rowDate
            if ($null -eq $day) {
                # A row without a readable date can't be placed in a period, so it is kept and counted.
                $script:rowsWithoutDate++
            } elseif ($day -lt $periodStart -or $day -gt $periodEnd) {
                $script:rowsOutsidePeriod++
                return
            } else {
                if ($null -eq $script:firstDay -or $day -lt $script:firstDay) { $script:firstDay = $day }
                if ($null -eq $script:lastDay -or $day -gt $script:lastDay) { $script:lastDay = $day }
                if ($vmPeriod.ContainsKey($rid)) {
                    if ($day -lt $vmPeriod[$rid][0]) { $vmPeriod[$rid][0] = $day }
                    if ($day -gt $vmPeriod[$rid][1]) { $vmPeriod[$rid][1] = $day }
                } else {
                    $vmPeriod[$rid] = @($day, $day)
                }
            }
            if ($schema -eq 'FOCUS') {
                $unit = Get-FirstString $_ @('ConsumedUnit')
                $quantity = Get-FirstNumber $_ @('ConsumedQuantity')
                $category = Get-FirstString $_ @('x_SkuMeterCategory')
                $payGPrice = Get-FirstNumber $_ @('ListUnitPrice')
                $unitPrice = Get-FirstNumber $_ @('ContractedUnitPrice')
                # The unit prices are per pricing unit, so the costs come from the cost columns.
                $retailCost = Get-FirstNumber $_ @('ListCost')
                $priceSheetCost = Get-FirstNumber $_ @('ContractedCost')
                $cost = Get-FirstNumber $_ @($focusCostColumn)
                $rowSubscription = (Get-FirstString $_ @('SubAccountId')) -replace '^/subscriptions/', ''
            } else {
                $unit = Get-FirstString $_ @('UnitOfMeasure')
                $quantity = Get-FirstNumber $_ @('Quantity')
                $category = Get-FirstString $_ @('MeterCategory')
                $payGPrice = Get-FirstNumber $_ @('PayGPrice')
                $unitPrice = Get-FirstNumber $_ @('UnitPrice')
                # In Microsoft Customer Agreement files the prices are in the pricing currency and the cost is in the
                # billing currency, so the retail and price sheet costs are converted with the exchange rate.
                $exchangeRate = Get-FirstNumber $_ @('ExchangeRatePricingToBilling')
                if (-not $exchangeRate) { $exchangeRate = 1.0 }
                $paygCost = Get-FirstNumber $_ @('PaygCostInBillingCurrency')
                $retailCost = if ($paygCost) { $paygCost } elseif ($null -ne $quantity -and $null -ne $payGPrice) { $quantity * $payGPrice * $exchangeRate } else { $null }
                $priceSheetCost = if ($null -ne $quantity -and $null -ne $unitPrice) { $quantity * $unitPrice * $exchangeRate } else { $null }
                $cost = Get-FirstNumber $_ @('CostInBillingCurrency', 'Cost', 'CostInUsd')
                $rowSubscription = Get-FirstString $_ @('SubscriptionId', 'SubscriptionGuid')
            }
            $hoursPerUnit = Get-HoursPerUnit $unit
            $matched.Add([pscustomobject]@{
                SubscriptionId   = if ($Subscription) { $Subscription } else { $rowSubscription }
                ResourceId       = $rid
                Date             = $rowDate
                MeterCategory    = $category
                MeterSubCategory = Get-FirstString $_ @('MeterSubCategory', 'x_SkuMeterSubcategory')
                MeterName        = Get-FirstString $_ @('MeterName', 'x_SkuMeterName')
                UnitOfMeasure    = $unit
                ChargeType       = Get-FirstString $_ @('ChargeType', 'ChargeCategory')
                PricingModel     = Get-FirstString $_ @('PricingModel', 'PricingCategory')
                Quantity         = $quantity
                ComputeHours     = if ($category -eq 'Virtual Machines' -and $null -ne $hoursPerUnit -and $null -ne $quantity) { $quantity * $hoursPerUnit } else { $null }
                PayGPrice        = $payGPrice
                UnitPrice        = $unitPrice
                EffectivePrice   = Get-FirstNumber $_ @('EffectivePrice', 'x_EffectiveUnitPrice')
                RetailCost       = $retailCost
                PriceSheetCost   = $priceSheetCost
                Cost             = $cost
                Currency         = Get-FirstString $_ @('BillingCurrency', 'BillingCurrencyCode')
                Schema           = $schema
            })
        }
    }
    return $true
}

# Cost Management exports write each run to <export>/<date range>/<run>/ with a manifest.json. A run holds the
# whole period to date, so only the newest run of each date range is read. Files outside a run folder are kept.
function Select-LatestExportRun([System.IO.FileInfo[]]$Files) {
    $keep = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    $runs = @{}
    foreach ($f in $Files) {
        $manifest = Join-Path $f.DirectoryName 'manifest.json'
        if (-not (Test-Path $manifest)) { $keep.Add($f); continue }
        if (-not $runs.ContainsKey($f.DirectoryName)) {
            $submitted = (Get-Item $manifest).LastWriteTimeUtc
            try {
                $time = (Get-Content $manifest -Raw | ConvertFrom-Json).runInfo.submittedTime
                if ($time) { $submitted = ([datetime]$time).ToUniversalTime() }
            } catch {
                Write-Status "$($f.Directory.Name): manifest.json couldn't be read, using the file time to order runs."
            }
            $runs[$f.DirectoryName] = [pscustomobject]@{ Run = $f.Directory; Period = $f.Directory.Parent; Submitted = $submitted; Files = New-Object System.Collections.Generic.List[System.IO.FileInfo] }
        }
        $runs[$f.DirectoryName].Files.Add($f)
    }
    foreach ($period in ($runs.Values | Group-Object { $_.Period.FullName })) {
        $ordered = @($period.Group | Sort-Object Submitted -Descending)
        $keep.AddRange($ordered[0].Files)
        if ($ordered.Count -gt 1) {
            $skipped = ($ordered | Select-Object -Skip 1 | ForEach-Object { $_.Run.Name }) -join ', '
            Write-Status "$($period.Group[0].Period.Parent.Name)/$($period.Group[0].Period.Name): $($ordered.Count) export runs found. Reading the newest ($($ordered[0].Run.Name)) and ignoring: $skipped"
        }
    }
    # Remember the export of each file, to warn when cost files from more than one export are read.
    foreach ($run in $runs.Values) { foreach ($f in $run.Files) { $script:exportOfFile[$f.FullName] = $run.Period.Parent.FullName } }
    return $keep.ToArray()
}

# Seconds to wait before a throttled request (HTTP 429) is sent again: the largest value of the Retry-After
# header and of the x-ms-ratelimit-...-retry-after headers that Cost Management returns, or the fallback when
# the response has none. The wait is capped, so a single request can't hold the run for long.
function Get-RetryAfterDelay($Response, [int]$Fallback) {
    $seconds = 0
    foreach ($header in $Response.Headers) {
        if ($header.Key -notmatch 'retry-after$') { continue }
        foreach ($value in $header.Value) {
            $n = 0
            if ([int]::TryParse("$value", [ref]$n) -and $n -gt $seconds) { $seconds = $n }
        }
    }
    if ($seconds -le 0) { $seconds = $Fallback }
    return [math]::Min($seconds, 300)
}

function Get-Sum($Rows, [scriptblock]$Value) {
    $sum = ($Rows | ForEach-Object { & $Value $_ } | Where-Object { $null -ne $_ } | Measure-Object -Sum).Sum
    if ($null -eq $sum) { return 0.0 }
    return [double]$sum
}

# --- Validation ----------------------------------------------------------------------------
if (-not $CostDetailsPath -and -not $SubscriptionIds) { throw 'Provide -SubscriptionIds, or -CostDetailsPath to process files that were already downloaded.' }
# With -CostDetailsPath the defaults of -StartDate and -EndDate don't apply. The dates only filter the rows when they are passed.
$startBound = $PSBoundParameters.ContainsKey('StartDate')
$endBound = $PSBoundParameters.ContainsKey('EndDate')
$periodStart = [datetime]::MinValue
$periodEnd = [datetime]::MaxValue
if (-not $CostDetailsPath) {
    if ($EndDate -lt $StartDate) { throw 'EndDate is before StartDate.' }
    if (($EndDate - $StartDate).TotalDays -gt 31) { throw 'The Cost Details API accepts up to one month per request. Use a shorter period or run the script once per month.' }
} else {
    if ($startBound -and $endBound -and $EndDate -lt $StartDate) { throw 'EndDate is before StartDate.' }
    if ($startBound) { $periodStart = $StartDate.Date }
    if ($endBound) { $periodEnd = $EndDate.Date }
}
if (-not (Test-Path $OutputPath)) { New-Item -ItemType Directory -Force -Path $OutputPath | Out-Null }

$vmSet = $null
if ($VmListPath) {
    $vmSet = New-Object 'System.Collections.Generic.HashSet[string]'
    Get-Content $VmListPath | Where-Object { $_.Trim() } | ForEach-Object { [void]$vmSet.Add($_.Trim().ToLowerInvariant()) }
    Write-Status "Resources in the list: $($vmSet.Count)"
} else {
    Write-Status 'No list provided. Including all virtual machines found in the cost details.'
}

$matched = New-Object System.Collections.Generic.List[object]
$totalFiles = 0
$failedFiles = 0
$failedSubscriptions = 0
$skippedFiles = 0
# The Cost Details API throttles report requests. A throttled request is sent again this many times.
$maxThrottleRetries = 5
$schemasRead = New-Object 'System.Collections.Generic.HashSet[string]'
$dataWarnings = New-Object System.Collections.Generic.List[string]
$exportOfFile = @{}
$vmPeriod = @{}
$firstDay = $null
$lastDay = $null
$rowsOutsidePeriod = 0
$rowsWithoutDate = 0

$summaryFile = Join-Path $OutputPath 'vm-billed-rates.csv'
$rawFile = Join-Path $OutputPath 'vm-billed-rates-raw.csv'
$logFile = Join-Path $OutputPath 'vm-billed-rates-log.txt'

# The log is written in the finally block, so it's kept when the script stops on an error.
try {
    # --- Collect -------------------------------------------------------------------------------
    if ($CostDetailsPath) {
        # Cost Management exports write to date and run subfolders, so folders are read recursively.
        $isFolder = Test-Path $CostDetailsPath -PathType Container
        $files = @(if ($isFolder) { Get-ChildItem $CostDetailsPath -Filter *.csv -File -Recurse } else { Get-Item $CostDetailsPath })
        # Exports can also write gzip-compressed CSV or Parquet files, which aren't read. Say so, because
        # "no CSV files" alone reads like a wrong path.
        $unsupported = @(if ($isFolder) { Get-ChildItem $CostDetailsPath -File -Recurse | Where-Object { $_.Extension -in '.gz', '.parquet' } } else { $files | Where-Object { $_.Extension -in '.gz', '.parquet' } })
        $unsupportedHelp = 'Only uncompressed CSV is supported. Set the export to CSV without compression, or decompress the files first.'
        if (-not $isFolder -and $unsupported.Count -gt 0) { throw "$($files[0].Name) is a compressed CSV or Parquet file. $unsupportedHelp" }
        # Folders are read recursively, so leave out the output files of earlier runs of the validation tools.
        $toolOutputs = 'vm-billed-rates.csv', 'vm-billed-rates-raw.csv', 'vm-lifecycle-inventory.csv', 'vm-lifecycle-summary.csv'
        $ownOutputs = @($files | Where-Object { $_.Name -in $toolOutputs })
        if ($ownOutputs.Count -gt 0) {
            Write-Status "Ignoring $($ownOutputs.Count) output files of earlier runs (vm-billed-rates*.csv, vm-lifecycle-*.csv)."
            $files = @($files | Where-Object { $_.Name -notin $toolOutputs })
        }
        if ($files.Count -eq 0 -and $unsupported.Count -gt 0) { throw "No uncompressed CSV files found in $CostDetailsPath. It has $($unsupported.Count) compressed CSV (.gz) or Parquet files. $unsupportedHelp" }
        if ($files.Count -eq 0) { throw "No CSV files found in $CostDetailsPath." }
        if ($unsupported.Count -gt 0) { Write-Status "Not reading $($unsupported.Count) compressed CSV (.gz) or Parquet files in $CostDetailsPath. $unsupportedHelp" }
        if ($isFolder) { $files = @(Select-LatestExportRun $files) }
        if ($startBound -or $endBound) {
            $from = if ($startBound) { $periodStart.ToString('yyyy-MM-dd') } else { 'the first day in the files' }
            $to = if ($endBound) { $periodEnd.ToString('yyyy-MM-dd') } else { 'the last day in the files' }
            Write-Status "Keeping the rows from $from to $to."
        }
        $readFiles = 0
        $exportsRead = New-Object 'System.Collections.Generic.HashSet[string]'
        foreach ($f in $files) {
            Write-Status "Reading $($f.Name)"
            if (Add-MatchingRows -File $f.FullName -Subscription '') {
                $readFiles++
                if ($exportOfFile.ContainsKey($f.FullName)) { [void]$exportsRead.Add($exportOfFile[$f.FullName]) }
                continue
            }
            # A file that was passed directly must be a cost file. In a folder, other files (for example a price sheet export) are expected.
            if (-not $isFolder) { throw "$($f.Name) doesn't have the cost details or FOCUS columns." }
            Write-Status "Skipped $($f.Name): it doesn't have the cost details or FOCUS columns."
            $skippedFiles++
        }
        if ($readFiles -eq 0) { throw "No cost details or FOCUS files found in $CostDetailsPath ($skippedFiles CSV files without the expected columns)." }
        # More than one export or format in the tree can hold the same usage (for example actual and amortized cost).
        if ($exportsRead.Count -gt 1) {
            $dataWarnings.Add("Cost files from $($exportsRead.Count) exports were read ($((@($exportsRead | Sort-Object | Split-Path -Leaf) -join ', '))). If they cover the same usage, the costs are counted more than once.")
        } elseif ($schemasRead.Count -gt 1) {
            $dataWarnings.Add("Cost details and FOCUS files were both read. If they cover the same usage, the costs are counted more than once.")
        }
        # The hours and costs are totals of everything that was read, so say which period that is.
        if ($rowsOutsidePeriod -gt 0) { Write-Status "Rows of virtual machines outside the period, not included: $rowsOutsidePeriod" }
        if ($rowsWithoutDate -gt 0) { $dataWarnings.Add("$rowsWithoutDate rows don't have a date that can be read. They are included, whatever the period.") }
        if ($null -ne $firstDay) {
            $days = [int]($lastDay - $firstDay).TotalDays + 1
            $span = if ($days -eq 1) { '1 day' } else { "$days days" }
            Write-Status "Period read: $($firstDay.ToString('yyyy-MM-dd')) to $($lastDay.ToString('yyyy-MM-dd')) ($span)"
            if ($days -gt 31) {
                $dataWarnings.Add("The rows that were read span $days days ($($firstDay.ToString('yyyy-MM-dd')) to $($lastDay.ToString('yyyy-MM-dd'))). ComputeHours and the costs are totals for that whole period, not for one month. Use -StartDate and -EndDate to keep one period, or take the number of days into account when the result is projected to a year.")
            }
        }
    } else {
        $context = Get-AzContext
        if (-not $context -or ($TenantId -and $context.Tenant.Id -ne $TenantId)) {
            if (-not $TenantId) { throw 'No Azure session. Run Connect-AzAccount first, or pass -TenantId.' }
            Write-Status "Connecting to tenant $TenantId"
            Connect-AzAccount -Tenant $TenantId | Out-Null
        }

        $tempDir = Join-Path $OutputPath 'Temp/costdetails'
        New-Item -ItemType Directory -Force -Path $tempDir | Out-Null
        $start = $StartDate.ToString('yyyy-MM-dd')
        $end = $EndDate.ToString('yyyy-MM-dd')

        foreach ($sub in $SubscriptionIds) {
            Write-Status "[$sub] Requesting cost details report ($start to $end, $Metric)"
            $body = @{ metric = $Metric; timePeriod = @{ start = $start; end = $end } } | ConvertTo-Json
            $path = "/subscriptions/$sub/providers/Microsoft.CostManagement/generateCostDetailsReport?api-version=2023-11-01"
            $r = $null
            $requestError = $null
            $retry = 0
            while ($true) {
                try {
                    $r = Invoke-AzRestMethod -Method POST -Path $path -Payload $body
                } catch {
                    $requestError = $_.Exception.Message
                    break
                }
                # A throttled request waits the time that the response asks for and is sent again, so one busy
                # moment doesn't leave the subscription out of the results.
                if ($r.StatusCode -ne 429 -or $retry -ge $maxThrottleRetries) { break }
                $retry++
                $wait = Get-RetryAfterDelay $r (30 * $retry)
                Write-Status "[$sub] Throttled (HTTP 429). Waiting $wait seconds before retry $retry of $maxThrottleRetries."
                Start-Sleep -Seconds $wait
            }
            if ($requestError) { Write-Status "[$sub] ERROR on request: $requestError"; $failedSubscriptions++; continue }

            $result = $null
            if ($r.StatusCode -eq 200) {
                $result = $r.Content | ConvertFrom-Json
            } elseif ($r.StatusCode -eq 202) {
                $location = $r.Headers.Location
                if ($location -is [array]) { $location = $location[0] }
                if ($location -is [uri]) { $location = $location.AbsoluteUri }
                if (-not $location) { Write-Status "[$sub] ERROR: 202 without Location header"; $failedSubscriptions++; continue }
                $deadline = (Get-Date).AddMinutes($TimeoutMinutes)
                do {
                    Start-Sleep -Seconds 20
                    $p = $null
                    $status = $null
                    try {
                        $p = Invoke-AzRestMethod -Method GET -Uri $location
                    } catch {
                        # A transient error doesn't stop the run. The next poll tries again until the timeout.
                        Write-Status "[$sub] Report status: request failed, trying again. $($_.Exception.Message)"
                        continue
                    }
                    if ($p.StatusCode -eq 429) {
                        # A throttled poll waits and tries again until the timeout, like a transient error.
                        $wait = Get-RetryAfterDelay $p 20
                        Write-Status "[$sub] Report status: throttled (HTTP 429). Waiting $wait seconds."
                        Start-Sleep -Seconds $wait
                        continue
                    }
                    if ($p.Content) { $status = ($p.Content | ConvertFrom-Json).status }
                    Write-Status "[$sub] Report status: HTTP $($p.StatusCode) $status"
                } while ((-not $p -or $p.StatusCode -in 202, 429 -or $status -in @('InProgress', 'Queued')) -and (Get-Date) -lt $deadline)
                if (-not $p -or $p.StatusCode -ne 200) { Write-Status "[$sub] ERROR: report not ready. HTTP $($p.StatusCode) $($p.Content)"; $failedSubscriptions++; continue }
                $result = $p.Content | ConvertFrom-Json
            } elseif ($r.StatusCode -eq 204) {
                Write-Status "[$sub] No cost data for the period"; continue
            } elseif ($r.StatusCode -eq 429) {
                Write-Status "[$sub] ERROR: still throttled (HTTP 429) after $maxThrottleRetries retries. $($r.Content)"; $failedSubscriptions++; continue
            } else {
                Write-Status "[$sub] ERROR: HTTP $($r.StatusCode) $($r.Content)"; $failedSubscriptions++; continue
            }

            # A failed report leaves the results incomplete. NoDataFound is a valid empty result.
            if ($result.status -eq 'Failed') { Write-Status "[$sub] ERROR: report failed: $($result.error.message)"; $failedSubscriptions++; continue }
            $blobs = @($result.manifest.blobs | Where-Object { $_ -and $_.blobLink })
            if ($blobs.Count -eq 0) { Write-Status "[$sub] No data files returned (status: $($result.status))"; continue }
            Write-Status "[$sub] Files: $($blobs.Count)"

            $i = 0
            foreach ($b in $blobs) {
                $i++
                $totalFiles++
                $file = Join-Path $tempDir "$sub-$i.csv"
                try {
                    Invoke-WebRequest -Uri $b.blobLink -OutFile $file -UseBasicParsing
                } catch {
                    Write-Status "[$sub] ERROR downloading file $i of $($blobs.Count): $($_.Exception.Message)"; $failedFiles++; continue
                }
                if (-not (Add-MatchingRows -File $file -Subscription $sub)) {
                    Write-Status "[$sub] ERROR: file $i of $($blobs.Count) doesn't have the cost details columns."; $failedFiles++
                }
            }
            Write-Status "[$sub] Matching rows so far: $($matched.Count)"
        }
    }

    # --- Per-VM summary ------------------------------------------------------------------------
    $summary = $matched | Group-Object ResourceId | ForEach-Object {
        $rows = $_.Group
        $compute = @($rows | Where-Object { $null -ne $_.ComputeHours })
        $retail = Get-Sum $rows { param($x) $x.RetailCost }
        $sheet = Get-Sum $rows { param($x) $x.PriceSheetCost }
        $billed = Get-Sum $rows { param($x) $x.Cost }
        $hours = Get-Sum $compute { param($x) $x.ComputeHours }
        $computeRetail = Get-Sum $compute { param($x) $x.RetailCost }
        $computeBilled = Get-Sum $compute { param($x) $x.Cost }
        # When some compute rows have no retail cost (for example the hours covered by a reservation), the retail
        # cost is a partial sum, so the comparison with retail is left empty for the virtual machine.
        $hoursNoRetail = Get-Sum @($compute | Where-Object { $_.ComputeHours -gt 0 -and -not $_.RetailCost }) { param($x) $x.ComputeHours }
        $retailComplete = $hoursNoRetail -eq 0
        $period = $vmPeriod[$_.Name]
        [pscustomobject]@{
            ResourceId              = $_.Name
            SubscriptionId          = $rows[0].SubscriptionId
            Rows                    = $rows.Count
            PricingModels           = (($rows.PricingModel | Where-Object { $_ } | Sort-Object -Unique) -join ';')
            FirstDate               = if ($period) { $period[0].ToString('yyyy-MM-dd') } else { $null }
            LastDate                = if ($period) { $period[1].ToString('yyyy-MM-dd') } else { $null }
            ComputeHours            = [math]::Round($hours, 2)
            ComputeHoursNoRetail    = [math]::Round($hoursNoRetail, 2)
            RetailCost              = [math]::Round($retail, 2)
            PriceSheetCost          = [math]::Round($sheet, 2)
            BilledCost              = [math]::Round($billed, 2)
            DiscountVsRetailPct     = if ($retail -gt 0 -and $retailComplete) { [math]::Round((1 - $billed / $retail) * 100, 1) } else { $null }
            RetailComputeHourlyRate = if ($hours -gt 0 -and $retailComplete) { [math]::Round($computeRetail / $hours, 5) } else { $null }
            BilledComputeHourlyRate = if ($hours -gt 0) { [math]::Round($computeBilled / $hours, 5) } else { $null }
            Currency                = (($rows.Currency | Where-Object { $_ } | Sort-Object -Unique) -join ';')
        }
    }
    $summary = @($summary | Sort-Object BilledCost -Descending)
    # The retail price can be missing for usage that is covered by a reservation, in all or part of the rows of a
    # virtual machine, and then there is nothing to compare with.
    $noRetail = @($summary | Where-Object { $_.ComputeHoursNoRetail -gt 0 }).Count
    if ($noRetail -gt 0) { Write-Status "$noRetail virtual machines have compute hours without a retail cost in the files, in all or part of their rows (for example usage covered by a reservation). DiscountVsRetailPct and RetailComputeHourlyRate are empty for them. See ComputeHoursNoRetail." }

    $summary | Export-Csv $summaryFile -Encoding utf8
    $matched | Export-Csv $rawFile -Encoding utf8

    Write-Status "Virtual machines with cost rows: $($summary.Count)"
    if ($vmSet) {
        $found = New-Object 'System.Collections.Generic.HashSet[string]'
        $summary | ForEach-Object { [void]$found.Add($_.ResourceId) }
        $notFound = @($vmSet | Where-Object { -not $found.Contains($_) })
        if ($notFound.Count -gt 0) {
            Write-Status "Resources in the list without cost rows: $($notFound.Count)"
            $notFound | ForEach-Object { Write-Status "  $_" }
        }
    }
    if ($failedSubscriptions -gt 0) { Write-Status "WARNING: no cost details for $failedSubscriptions of $(@($SubscriptionIds).Count) subscriptions. The results are incomplete." }
    if ($failedFiles -gt 0) { Write-Status "WARNING: $failedFiles of $totalFiles files couldn't be downloaded. The results are incomplete." }
    foreach ($w in $dataWarnings) { Write-Status "WARNING: $w" }
} catch {
    # Record why the run stopped, because only Write-Status writes to the log.
    Write-Status "ERROR: $($_.Exception.Message)"
    throw
} finally {
    $log | Set-Content $logFile
}
if ($failedSubscriptions -gt 0 -or $failedFiles -gt 0) {
    Write-Warning "The results are incomplete: $failedSubscriptions subscriptions without cost details, $failedFiles of $totalFiles files not downloaded or not readable. See $logFile."
}
foreach ($w in $dataWarnings) { Write-Warning $w }
Write-Host "`nDone. Files: $summaryFile, $rawFile, $logFile"
