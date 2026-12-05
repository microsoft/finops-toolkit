# Validation tools for cost optimization assessments

Two read-only scripts that complement the Azure Cost Recommendations script (ACORL). They answer two questions that come up when the recommendations are turned into a savings estimate:

1. **Are the savings calculated at the price the customer pays?** Azure Advisor estimates right-sizing and shutdown savings from retail prices and its own look-back period. Customers with negotiated prices, reservations or savings plans, or virtual machines that do not run all month, are billed a different amount.
2. **Is the virtual machine series still a good target for a commitment?** Several VM size series have an announced retirement date. A reservation recommendation for one of those series may not be purchasable or renewable, and the workloads need a modernization plan.

Both scripts only read data. They do not change anything in the environment.

## Requirements

- PowerShell 7 or later.
- `Az.Accounts` (both scripts) and `Az.ResourceGraph` (`Get-VmLifecycleStatus.ps1`).
- An active `Connect-AzAccount` session.
- Reader access on the subscriptions. `Get-VmBilledRates.ps1` also needs access to cost data (for example Cost Management Reader).

## Get-VmBilledRates.ps1

Returns, for each virtual machine, the compute hours, retail cost, price sheet cost, billed cost, discount against retail and billed hourly rate for a period. It uses the Cost Details API (`generateCostDetailsReport`), or files that were already downloaded or exported.

```powershell
# All virtual machines in two subscriptions, last 30 days
./Get-VmBilledRates.ps1 -SubscriptionIds '<subscription-id-1>', '<subscription-id-2>'

# Only the virtual machines in the right-sizing recommendations (one resource ID per line)
./Get-VmBilledRates.ps1 -SubscriptionIds '<subscription-id>' -VmListPath ./rightsizing-vms.txt

# Fixed period, amortized cost
./Get-VmBilledRates.ps1 -SubscriptionIds '<subscription-id>' -StartDate 2026-10-01 -EndDate 2026-10-31 -Metric AmortizedCost

# Offline: process files that were already downloaded or exported (folders are read recursively)
./Get-VmBilledRates.ps1 -CostDetailsPath ./exports

# Offline, from a FOCUS export, using the amortized cost (EffectiveCost)
./Get-VmBilledRates.ps1 -CostDetailsPath ./focus-export -Metric AmortizedCost
```

| Output | Content |
|---|---|
| `vm-billed-rates.csv` | One row per virtual machine. |
| `vm-billed-rates-raw.csv` | The cost detail rows behind each virtual machine. |
| `vm-billed-rates-log.txt` | What happened, per subscription. |

How to use the result to restate a right-sizing estimate:

1. Take `BilledComputeHourlyRate` and `ComputeHours` of the current size from `vm-billed-rates.csv`.
2. Apply the price ratio between the target size and the current size to the billed rate.
3. Multiply the difference by the billed hours and project it to a year.

Notes:

- With `ActualCost`, usage covered by a reservation or a savings plan has a cost of zero. A virtual machine that is fully covered by a reservation shows no direct saving from right-sizing. Use `AmortizedCost` to see the commitment cost spread over the usage.
- `RetailCost`, `PriceSheetCost` and `BilledCost` include all meters charged to the virtual machine resource (for example license meters). The hourly rates only use the `Virtual Machines` meter category.
- The Cost Details API accepts up to one month per request and can take several minutes for large subscriptions.
- `-CostDetailsPath` accepts actual or amortized cost details files and FOCUS exports, in CSV format. Cost Management exports write to date and run subfolders, so folders are read recursively. Output files of earlier runs of these tools (`vm-billed-rates*.csv`, `vm-lifecycle-*.csv`) are ignored. For FOCUS files, `-Metric` selects `BilledCost` (`ActualCost`) or `EffectiveCost` (`AmortizedCost`), and the retail and price sheet costs come from `ListCost` and `ContractedCost`.
- In a folder, only the newest run of each export period is read. A month-to-date export writes a new run folder each day with the whole month to date, so reading every run would count the same usage several times. The log lists the runs that were ignored. This needs exports that write a `manifest.json` in each run folder. Older exports without partitioning write each run as another CSV file in the same period folder, with no manifest, so all of those files are read and the same usage can be counted more than once. For those exports, pass the file of one run directly.
- Point `-CostDetailsPath` at one export. When files from more than one export or format are read (for example actual and amortized cost, or FOCUS and cost details), the script warns that the same usage can be counted more than once.
- A file that is passed directly must be a cost file, or the script stops. In a folder, CSV files without the expected columns (for example a price sheet export) are skipped and logged, and the script stops if no cost file is found. Either way, a file of another type can't produce an estimate of zero.
- When a subscription returns no cost details, a report fails, or a file can't be downloaded, the script continues, logs the error, and prints a warning at the end that the results are incomplete.
- For Microsoft Customer Agreement files, the prices are in the pricing currency and the cost is in the billing currency. The script uses `PaygCostInBillingCurrency` for the retail cost when the column is there, and converts with `ExchangeRatePricingToBilling` otherwise, so `RetailCost`, `PriceSheetCost` and `BilledCost` are all in the billing currency. The `PayGPrice` and `UnitPrice` columns in `vm-billed-rates-raw.csv` stay as they are in the file.
- The retail price can be missing for usage that is covered by a reservation: `ListCost` is zero in FOCUS files, and `PayGPrice` can be empty in cost details files. `RetailCost` is then zero and `DiscountVsRetailPct` is empty for that virtual machine, and the log says how many virtual machines are affected.
- `ComputeHours` assumes that `Quantity` is expressed in the unit of measure of the row, so a quantity of 2.4 with a unit of measure of `10 Hours` counts as 24 hours.
- Column names in cost details differ between agreement types. The script reads each value from the first column that has it.

## Get-VmLifecycleStatus.ps1

Lists virtual machines and scale sets and flags the ones that run on a series with an announced retirement, with the retirement date and the days left. Scale sets in Flexible orchestration mode aren't listed as scale sets, because their instances are virtual machine resources and are already in the list.

```powershell
# Virtual machines and scale sets in the subscriptions of the current context
./Get-VmLifecycleStatus.ps1

# Specific subscriptions
./Get-VmLifecycleStatus.ps1 -SubscriptionIds '<subscription-id-1>', '<subscription-id-2>'

# Offline: classify the sizes in a CSV file, for example the SKUs of reservation recommendations
./Get-VmLifecycleStatus.ps1 -InputPath ./reservation-recommendations.csv -SizeColumn sku
```

| Output | Content |
|---|---|
| `vm-lifecycle-inventory.csv` | One row per resource, with series, retirement status, retirement date, days to retirement, and whether new reservations are available. |
| `vm-lifecycle-summary.csv` | One row per series, with the number of resources, running VMs and instances. |

### Retirement table

The series and dates are in `vm-series-retirements.csv`, so they can be updated without changing the script. Each row has a regular expression (`SizePattern`) that is matched against the VM size name.

The table was built from [VM size series retirements, capacity growth restrictions, and modernization guidance](https://learn.microsoft.com/azure/virtual-machines/migration/sizes/previous-gen-series-capacity-limitations) as last updated on September 25, 2026. Retirement dates change, so confirm them on that page before sharing results. The same page describes the reservation purchase, renewal and exchange rules for the affected series.

The `retirementStatus` column comes from the table. When the retirement date has passed and the table doesn't say `Retired` yet, the script reports `Past retirement date`, so the output stays right if the table isn't updated.

The `newReservationsAvailable` column is `No` for the A, B, D, E, F, and L variants of the v1 to v3 series, which can't get new or renewed one-year and three-year reservations, for the NP-series, and for any series that is `Retired` or `Past retirement date`. Take reservation recommendations for those series out of a savings estimate. `Not stated` means the page doesn't say that reservations ended for that series.

Sizes that do not match any row are reported as `Not listed`. This does not mean the series is current. It only means the series is not in the table.

Not covered: confidential computing series with the `_cc_` suffix and Azure Dedicated Host types.
