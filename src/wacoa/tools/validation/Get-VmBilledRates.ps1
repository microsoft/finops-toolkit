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
    First day of the period. Default: 30 days ago.

.PARAMETER EndDate
    Last day of the period. Default: yesterday. The Cost Details API accepts up to one month per request.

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
    In a folder, only the newest run of each export period is read, and CSV files without the
    expected columns are skipped and logged. A file that is passed directly must be a cost file.
    Runs are told apart by the manifest.json in each run folder. Exports that don't write one
    (older exports without partitioning) are read in full, so pass the file of one run directly.
    Point the folder at one export: files from more than one export or format give a warning,
    because the same usage can be counted more than once.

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
      vm-billed-rates.csv       one row per virtual machine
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
                Date             = Get-FirstString $_ @('Date', 'UsageDate', 'ChargePeriodStart')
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
            } catch { }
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

function Get-Sum($Rows, [scriptblock]$Value) {
    $sum = ($Rows | ForEach-Object { & $Value $_ } | Where-Object { $null -ne $_ } | Measure-Object -Sum).Sum
    if ($null -eq $sum) { return 0.0 }
    return [double]$sum
}

# --- Validation ----------------------------------------------------------------------------
if (-not $CostDetailsPath -and -not $SubscriptionIds) { throw 'Provide -SubscriptionIds, or -CostDetailsPath to process files that were already downloaded.' }
if (-not $CostDetailsPath) {
    if ($EndDate -lt $StartDate) { throw 'EndDate is before StartDate.' }
    if (($EndDate - $StartDate).TotalDays -gt 31) { throw 'The Cost Details API accepts up to one month per request. Use a shorter period or run the script once per month.' }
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
$schemasRead = New-Object 'System.Collections.Generic.HashSet[string]'
$overlapWarnings = New-Object System.Collections.Generic.List[string]
$exportOfFile = @{}

$summaryFile = Join-Path $OutputPath 'vm-billed-rates.csv'
$rawFile = Join-Path $OutputPath 'vm-billed-rates-raw.csv'
$logFile = Join-Path $OutputPath 'vm-billed-rates-log.txt'

# The log is written in the finally block, so it's kept when the script stops on an error.
try {
    # --- Collect -------------------------------------------------------------------------------
    if ($CostDetailsPath) {
        # Cost Management exports write to date and run subfolders, so folders are read recursively.
        $files = @(if (Test-Path $CostDetailsPath -PathType Container) { Get-ChildItem $CostDetailsPath -Filter *.csv -File -Recurse } else { Get-Item $CostDetailsPath })
        # Folders are read recursively, so leave out the output files of earlier runs of the validation tools.
        $toolOutputs = 'vm-billed-rates.csv', 'vm-billed-rates-raw.csv', 'vm-lifecycle-inventory.csv', 'vm-lifecycle-summary.csv'
        $ownOutputs = @($files | Where-Object { $_.Name -in $toolOutputs })
        if ($ownOutputs.Count -gt 0) {
            Write-Status "Ignoring $($ownOutputs.Count) output files of earlier runs (vm-billed-rates*.csv, vm-lifecycle-*.csv)."
            $files = @($files | Where-Object { $_.Name -notin $toolOutputs })
        }
        if ($files.Count -eq 0) { throw "No CSV files found in $CostDetailsPath." }
        $isFolder = Test-Path $CostDetailsPath -PathType Container
        if ($isFolder) { $files = @(Select-LatestExportRun $files) }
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
            $overlapWarnings.Add("Cost files from $($exportsRead.Count) exports were read ($((@($exportsRead | Sort-Object | Split-Path -Leaf) -join ', '))). If they cover the same usage, the costs are counted more than once.")
        } elseif ($schemasRead.Count -gt 1) {
            $overlapWarnings.Add("Cost details and FOCUS files were both read. If they cover the same usage, the costs are counted more than once.")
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
            try {
                $r = Invoke-AzRestMethod -Method POST -Path $path -Payload $body
            } catch {
                Write-Status "[$sub] ERROR on request: $($_.Exception.Message)"; $failedSubscriptions++; continue
            }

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
                    if ($p.Content) { $status = ($p.Content | ConvertFrom-Json).status }
                    Write-Status "[$sub] Report status: HTTP $($p.StatusCode) $status"
                } while ((-not $p -or $p.StatusCode -eq 202 -or $status -in @('InProgress', 'Queued')) -and (Get-Date) -lt $deadline)
                if (-not $p -or $p.StatusCode -ne 200) { Write-Status "[$sub] ERROR: report not ready. HTTP $($p.StatusCode) $($p.Content)"; $failedSubscriptions++; continue }
                $result = $p.Content | ConvertFrom-Json
            } elseif ($r.StatusCode -eq 204) {
                Write-Status "[$sub] No cost data for the period"; continue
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
        [pscustomobject]@{
            ResourceId              = $_.Name
            SubscriptionId          = $rows[0].SubscriptionId
            Rows                    = $rows.Count
            PricingModels           = (($rows.PricingModel | Where-Object { $_ } | Sort-Object -Unique) -join ';')
            ComputeHours            = [math]::Round($hours, 2)
            RetailCost              = [math]::Round($retail, 2)
            PriceSheetCost          = [math]::Round($sheet, 2)
            BilledCost              = [math]::Round($billed, 2)
            DiscountVsRetailPct     = if ($retail -gt 0) { [math]::Round((1 - $billed / $retail) * 100, 1) } else { $null }
            RetailComputeHourlyRate = if ($hours -gt 0) { [math]::Round($computeRetail / $hours, 5) } else { $null }
            BilledComputeHourlyRate = if ($hours -gt 0) { [math]::Round($computeBilled / $hours, 5) } else { $null }
            Currency                = (($rows.Currency | Where-Object { $_ } | Sort-Object -Unique) -join ';')
        }
    }
    $summary = @($summary | Sort-Object BilledCost -Descending)
    # The retail price can be missing for usage that is covered by a reservation, and then there is nothing to compare with.
    $noRetail = @($summary | Where-Object { $_.ComputeHours -gt 0 -and $_.RetailCost -eq 0 }).Count
    if ($noRetail -gt 0) { Write-Status "$noRetail virtual machines have compute hours but no retail cost in the files (for example usage covered by a reservation). DiscountVsRetailPct is empty for them." }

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
    foreach ($w in $overlapWarnings) { Write-Status "WARNING: $w" }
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
foreach ($w in $overlapWarnings) { Write-Warning $w }
Write-Host "`nDone. Files: $summaryFile, $rawFile, $logFile"
