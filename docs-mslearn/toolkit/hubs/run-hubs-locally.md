---
title: Run FinOps hubs locally
description: Stand up a FinOps hub on your own hardware in a local container and ingest cost data, using the same KQL and open data as a deployed hub.
author: MSBrett
ms.author: brettwil
ms.date: 12/23/2026
ms.topic: how-to
ms.service: finops
ms.subservice: finops-toolkit
ms.reviewer: brettwil
#customer intent: As a FinOps user, I want to run a FinOps hub locally so I can explore my cost data without deploying Azure resources.
---

<!-- markdownlint-disable MD033 -->

# Run FinOps hubs locally

This article shows how to run a FinOps hub on your own hardware by using the [Kusto emulator](/azure/data-explorer/kusto-emulator-overview), a free local container. It uses the same analytics KQL, transforms, and open data as a deployed [FinOps hub](finops-hubs-overview.md) — only the host changes from Azure Data Explorer to a local container. Run the PowerShell blocks in the following sections in order; each block is a step that you or an agent can run.

A local hub is useful when you need full hub analysis without managed daily refresh: exploring the data model, validating large customer datasets, supporting consulting deliveries, or working from on-premises, other-cloud, or disconnected environments where you can bring exported data to the machine. It isn't a replacement for a deployed hub — there's no scheduled ingestion, networking, security, or sharing.

## Prerequisites

- [Docker](https://docs.docker.com/get-docker/), to run the Kusto emulator container, with at least 16 GB of memory available to the container. Start Docker before you run the commands and verify `docker info` works in the same PowerShell session.
- [PowerShell 7](/powershell/scripting/install/installing-powershell) — every command in this article is PowerShell.
- [Azure PowerShell](/powershell/azure/install-azure-powershell) (the `Az` modules), only needed to download cost data from an Azure storage account. Sign in first with `Connect-AzAccount` and select the subscription that holds your cost data — this article never runs a sign-in command. With `-UseConnectedAccount`, your identity also needs storage data-plane access, such as **Storage Blob Data Reader**, on the account or container.
- FOCUS cost exports as Parquet, available on the local machine. The emulator reads cost data from a local folder, so the files must be on disk. You can download them from a [FinOps hub storage account](configure-scopes.md) or [Cost Management exports](/azure/cost-management-billing/costs/tutorial-improved-exports) (shown in the following sections), or copy them from any other source into the same folder structure.

For background on the emulator and its platform requirements, see the [Kusto emulator overview](/azure/data-explorer/kusto-emulator-overview) and [installation guide](/azure/data-explorer/kusto-emulator-install).

## Start the emulator

Create a working folder outside the repository, and then start the emulator. The container mounts two folders: `exports` (read-only at `/data/export`) and a data folder where the engine persists its databases. By mounting the data folder, your databases survive container restarts and removals. For other ways to run the container, see [Install the Kusto emulator](/azure/data-explorer/kusto-emulator-install).

```powershell
$exportPath = '../exports/local-hub'
$dataPath   = '../exports/local-hub-data'

New-Item -ItemType Directory -Force -Path $exportPath | Out-Null
New-Item -ItemType Directory -Force -Path $dataPath   | Out-Null
docker run -d --name finops-hub-local --platform linux/amd64 `
  -p 127.0.0.1:8082:8080 -m 16g -e ACCEPT_EULA=Y `
  -v "$((Resolve-Path $exportPath).Path):/data/export:ro" `
  -v "$((Resolve-Path $dataPath).Path):/kustodata" `
  mcr.microsoft.com/azuredataexplorer/kustainer-linux:latest
```

To restart the container after stopping it, run `docker start finops-hub-local`. Your databases reload automatically from the data folder — no need to repeat the setup steps.

All later steps communicate with the emulator's HTTP endpoint, so define a small helper to send a command. Management commands (those starting with `.`) go to `/v1/rest/mgmt`; queries go to `/v1/rest/query`. The endpoint has no authentication.

```powershell
$hub = 'http://localhost:8082/v1/rest'
function Invoke-Kusto {
  param([string]$Database, [string]$Command, [ValidateSet('mgmt','query')][string]$Endpoint = 'mgmt')
  Invoke-RestMethod -Uri "$hub/$Endpoint" -Method Post -ContentType 'application/json' `
    -Body (@{ db = $Database; csl = $Command } | ConvertTo-Json)
}
```

Wait for the engine to answer before continuing:

```powershell
do {
  Start-Sleep -Seconds 3
  $ready = try { Invoke-Kusto NetDefaultDB '.show version'; $true } catch { Write-Host 'waiting for emulator...'; $false }
} until ($ready)
Write-Host 'emulator ready'
```

## Set up the hub

Set up the databases, schema, and open data in one step with the [FinOps toolkit PowerShell module](../powershell/powershell-commands.md), or follow the next three sections to do it by hand. Both methods run the same released scripts and produce the same result.

To use the module, stage the open data CSVs in the mounted folder first (the emulator reads them from there), and then run one command:

```powershell
New-Item -ItemType Directory -Force -Path "$exportPath/open-data" | Out-Null
foreach ($f in 'CommitmentDiscountEligibility', 'InstanceSizeFlexibility', 'PricingUnits', 'Regions', 'ResourceTypes', 'Services') {
  Invoke-WebRequest "https://github.com/microsoft/finops-toolkit/releases/latest/download/$f.csv" -OutFile "$exportPath/open-data/$f.csv"
}

Install-Module -Name FinOpsToolkit -Scope CurrentUser
Initialize-FinOpsHubLocal -ClusterUri 'http://localhost:8082' -RawRetentionInDays 90
```

`Initialize-FinOpsHubLocal` creates the `Ingestion` and `Hub` databases, applies the released setup scripts, and loads open data from `/data/export/open-data`. It doesn't manage the container or ingest cost data — start the emulator first and ingest your exports later. Add `-SkipOpenData` to skip open data. When it finishes, skip ahead to [Download your cost data](#download-your-cost-data).

To set up everything by hand, continue with the following steps.

<br>

## Create the two databases

A FinOps hub uses two databases: `Ingestion` for raw and transformed data, and `Hub` for the view functions you query.

```powershell
foreach ($db in 'Ingestion', 'Hub') {
  Invoke-Kusto NetDefaultDB ".create-merge database $db persist (@`"/kustodata/dbs/$db/md`", @`"/kustodata/dbs/$db/data`")" | Out-Null
}
```

<br>

## Load the schema

Download the hub's setup scripts from the latest toolkit release and load each script into its database. These scripts use the same `finops-hub-fabric-setup-*.kql` files that you use to set up a [Microsoft Fabric hub](deploy.md#optional-set-up-microsoft-fabric). Each script is a single `.execute database script` that creates every table, mapping, transform function, and update policy.

The ingestion script includes one placeholder, `$$rawRetentionInDays$$`, which sets how long to keep raw data. Replace it with a number of days before loading.

```powershell
$release = 'https://github.com/microsoft/finops-toolkit/releases/latest/download'
New-Item -ItemType Directory -Force -Path "$exportPath/setup" | Out-Null
Invoke-WebRequest "$release/finops-hub-fabric-setup-Ingestion.kql" -OutFile "$exportPath/setup/setup-Ingestion.kql"
Invoke-WebRequest "$release/finops-hub-fabric-setup-Hub.kql"        -OutFile "$exportPath/setup/setup-Hub.kql"

# Ingestion: raw tables, transforms, final tables, update policies
$ingestion = (Get-Content "$exportPath/setup/setup-Ingestion.kql" -Raw) -replace '\$\$rawRetentionInDays\$\$', '90'
Invoke-Kusto Ingestion $ingestion

# Hub: the Costs/Prices/Transactions view functions
Invoke-Kusto Hub (Get-Content "$exportPath/setup/setup-Hub.kql" -Raw)
```

Each response is a table with one row per statement. The Hub functions reference `database('Ingestion').*`, which works because both databases exist.

<br>

## Load the open data

FinOps hubs enrich cost data with open-data reference tables, such as regions, services, resource types, pricing units, and instance size flexibility. Download the reference CSVs and the matching load script from the toolkit release, and then run the script. The load script (`finops-hub-local-opendata.kql`) is generated by the toolkit build from the same open data that a deployed hub uses, so its schema always matches the published CSVs.

The emulator's first external-data read right after setup sometimes returns no rows without raising an error. To address this issue, load the open data, check the tables filled, and retry if they didn't:

```powershell
New-Item -ItemType Directory -Force -Path "$exportPath/open-data" | Out-Null
foreach ($f in 'CommitmentDiscountEligibility', 'InstanceSizeFlexibility', 'PricingUnits', 'Regions', 'ResourceTypes', 'Services') {
  Invoke-WebRequest "$release/$f.csv" -OutFile "$exportPath/open-data/$f.csv"
}
Invoke-WebRequest "$release/finops-hub-local-opendata.kql" -OutFile "$exportPath/setup/load-open-data.kql"

# Point the load script at the mounted open-data folder.
$openData = (Get-Content "$exportPath/setup/load-open-data.kql" -Raw) -replace '\$\$openDataPath\$\$', '/data/export/open-data'

# Load, verify the tables filled, and retry if the first read came back empty.
foreach ($attempt in 1..5) {
  Invoke-Kusto Ingestion $openData | Out-Null
  $empty = 'CommitmentDiscountEligibility', 'InstanceSizeFlexibility', 'PricingUnits', 'Regions', 'ResourceTypes', 'Services' | Where-Object {
    (Invoke-Kusto Ingestion "$_ | count" -Endpoint query).Tables[0].Rows[0][0] -eq 0
  }
  if (-not $empty) { Write-Host 'open data loaded'; break }
  if ($attempt -eq 5) { throw "Open data tables still empty: $($empty -join ', ')" }
  Start-Sleep -Seconds 2
}
```

<br>

## Download your cost data

Download FOCUS cost and price exports from your storage account into the export folder by using your existing Azure sign-in. This process works with either the **msexports** or **ingestion** container of a FinOps hub, or any container that holds Cost Management exports. You download only the data files (`manifest.json` and `*.parquet`).

Set these parameters to match your storage account, and then run the download:

> [!NOTE]
> This download step is specific to Azure Storage. The local hub uses the same FOCUS transforms as a deployed hub. These transforms align with [FOCUS](../../focus/what-is-focus.md) and are validated against Microsoft Cost Management cost data. If your FOCUS exports already exist elsewhere, copy each dataset's `manifest.json` and `*.parquet` files into `$exportPath` and skip to [Ingest the data](#ingest-the-data).
>

```powershell
$account   = '<your-storage-account>'
$container = 'ingestion'   # or: msexports
$prefix    = ''            # optional, e.g. 'billingAccounts/00000000' for msexports

$ctx = New-AzStorageContext -StorageAccountName $account -UseConnectedAccount
Get-AzStorageBlob -Container $container -Context $ctx -Prefix $prefix |
  Where-Object { $_.Name -match '(manifest\.json|\.parquet)$' } |
  ForEach-Object {
    Get-AzStorageBlobContent -Container $container -Context $ctx -Blob $_.Name `
      -Destination $exportPath -Force | Out-Null
  }
```

> [!NOTE]
> FinOps hub storage accounts use a hierarchical namespace, where each folder is also a zero-byte marker blob. Downloading only `manifest.json` and `*.parquet` skips those markers, which otherwise collide with same-named folders on disk. The `-UseConnectedAccount` parameter reuses your existing Azure sign-in.

<br>

## Ingest the data

Start with an empty local hub and download one container into a clean export folder. For monthly and month-to-date exports, the script selects the latest complete run for each scope, dataset, and month. For custom data with an empty `manifest.json`, put only one complete snapshot in each `Costs/yyyy/mm/scope` or `Prices/yyyy/mm/scope` folder.

The script loads each selected Parquet file into the matching raw table. As rows land, the update policy created by the schema runs the FOCUS transform automatically and appends the result to the final table — the same mechanism a deployed hub uses. Cost exports go to `Costs_raw`; price sheets go to `Prices_raw`.

For large exports, use a small amount of parallelism. Start with about one ingestion thread per 8 GB of emulator memory. For the 16 GB container in the following example, use two threads; if you increase the container to 32 GB, four threads is a good starting point.

Ingest price sheets before cost data. The cost transform enriches rows with missing prices from `Prices_final_v1_2`, and the update policy runs as each file lands, so any prices must already be in place when costs are ingested.

```powershell
$ingestConcurrency = 2

# The update policies append rows. Start with empty tables, even after a partial import.
foreach ($table in 'Costs_raw', 'Costs_final_v1_2', 'Prices_raw', 'Prices_final_v1_2') {
  $count = (Invoke-Kusto Ingestion "$table | take 1 | count" -Endpoint query).Tables[0].Rows[0][0]
  if ($count -ne 0) { throw "$table already contains data. Use a fresh local hub." }
}

$runs = Get-ChildItem $exportPath -Recurse -File -Filter manifest.json | ForEach-Object {
  $raw = Get-Content -LiteralPath $_.FullName -Raw
  $manifest = if ($raw) { $raw | ConvertFrom-Json -ErrorAction Stop }
  $dataset = $manifest.exportConfig.type
  $folder = $_.DirectoryName
  $relativePath = [IO.Path]::GetRelativePath((Resolve-Path $exportPath).Path, $folder)
  if (-not $dataset) {
    $dataset = ($relativePath -split '[\\/]')[0]
  }
  $isPrice = switch ($dataset) {
    'FocusCost' { $false }
    'Costs' { $false }
    'PriceSheet' { $true }
    'Prices' { $true }
    default { $null }
  }
  if ($null -eq $isPrice) {
    Write-Warning "Skipping unsupported dataset: $($_.FullName)"
    return
  }

  $run = $manifest.runInfo
  if ($manifest.exportConfig.type) {
    $scope = ($manifest.exportConfig.resourceId -split '/providers/Microsoft\.CostManagement/exports/')[0]
    if (-not $scope -or -not $run.startDate -or -not $run.submittedTime) {
      throw "Missing scope or run dates in $($_.FullName)"
    }
    $month = ([datetime]$run.startDate).ToString('yyyy-MM')
    $submitted = [datetimeoffset]$run.submittedTime
    # Match only this run's parts, including renamed files in the ingestion container.
    $files = foreach ($blob in $manifest.blobs) {
      $source = [IO.Path]::GetFileName($blob.blobName)
      $name = $source -replace '\.csv(\.gz)?$', '.parquet'
      if ($name -notlike '*.parquet') { continue }
      $path = Join-Path $folder "$($run.runId)__$name"
      if (-not (Test-Path -LiteralPath $path)) { $path = Join-Path $folder $name }
      if (Test-Path -LiteralPath $path -PathType Leaf) {
        $part = Get-Item -LiteralPath $path
        if ($part.Length -gt 0 -and ($part.Name -ne $source -or
            -not $blob.byteCount -or $part.Length -eq $blob.byteCount)) { $part }
      }
    }
    $files = @($files | Sort-Object FullName -Unique)
    if (-not $files -or $files.Count -ne $manifest.blobCount) {
      Write-Warning "Skipping incomplete export: $folder"
      return
    }
  } else {
    # An empty marker identifies a single snapshot in Costs/yyyy/mm/scope or Prices/yyyy/mm/scope.
    if ($relativePath -notmatch '^(Costs|Prices)[\\/](\d{4})[\\/](\d{2})[\\/](.+)$') {
      throw "Unexpected ingestion path: $relativePath"
    }
    $scope = '/' + ($Matches[4] -replace '\\', '/')
    $month = "$($Matches[2])-$($Matches[3])"
    $submitted = [datetimeoffset]::MinValue
    $files = Get-ChildItem -LiteralPath $folder -File -Filter *.parquet
    if (-not $files) { throw "No Parquet files in $folder" }
  }
  [PSCustomObject]@{ Scope = $scope; Month = $month; IsPrice = $isPrice; Submitted = $submitted; Files = $files }
}

$ingestJobs = $runs | Group-Object Scope, Month, IsPrice | ForEach-Object {
  $latest = $_.Group | Sort-Object Submitted -Descending | Select-Object -First 1
  $isPrice = $latest.IsPrice
  $target = if ($isPrice) { 'Prices_raw', 'Prices_raw_mapping' } else { 'Costs_raw', 'Costs_raw_mapping' }
  $latest.Files | ForEach-Object {
    [PSCustomObject]@{
      Table   = $target[0]
      Mapping = $target[1]
      File    = $_.FullName
      # Prices first (0) then costs (1): the cost transform enriches from Prices_final_v1_2.
      Phase   = if ($isPrice) { 0 } else { 1 }
    }
  }
}

# Ingest prices, then costs. Each phase finishes before the next starts.
foreach ($phase in $ingestJobs | Group-Object Phase | Sort-Object Name) {
  $phase.Group | ForEach-Object -Parallel {
    $hub = $using:hub
    $exportPath = $using:exportPath
    function Invoke-Kusto {
      param([string]$Database, [string]$Command, [ValidateSet('mgmt','query')][string]$Endpoint = 'mgmt')
      Invoke-RestMethod -Uri "$hub/$Endpoint" -Method Post -ContentType 'application/json' `
        -Body (@{ db = $Database; csl = $Command } | ConvertTo-Json)
    }
    function Invoke-Ingest {
      param([string]$Table, [string]$Mapping, [string]$File)
      $rel  = [IO.Path]::GetRelativePath((Resolve-Path $exportPath), $File) -replace '\\', '/'
      $path = "/data/export/$rel"
      Invoke-Kusto Ingestion ".ingest into table $Table (h@'$path') with (format='parquet', ingestionMappingReference='$Mapping')" | Out-Null
      Write-Host "  ingested $(Split-Path $File -Leaf)"
    }
    Invoke-Ingest $_.Table $_.Mapping $_.File
  } -ThrottleLimit $ingestConcurrency
}
```

If the emulator exits with code 137, it ran out of memory. Reduce `$ingestConcurrency` or increase the container memory. To avoid duplicate costs, the script stops if any cost or price table already contains data. To retry a partial load or refresh the snapshot, [start a new emulator](#start-the-emulator) with a new, empty `$dataPath` and repeat the setup steps.

Confirm the data landed and the final tables filled in:

```powershell
foreach ($t in 'Costs_raw', 'Costs_final_v1_2', 'Prices_raw', 'Prices_final_v1_2') {
  $count = (Invoke-Kusto Ingestion "$t | count" -Endpoint query).Tables[0].Rows[0][0]
  Write-Host "$t`: $count"
}
```

> [!TIP]
> Ingesting raw data is all you need — the final tables populate themselves through the update policy. Keep the policy enabled so each file's transform stays small; it scales to tens of millions of rows without running out of memory.

<br>

## Query your data

The `Hub` database exposes the same view functions a deployed hub does. Query them directly:

```powershell
$result = Invoke-Kusto Hub 'Costs_v1_2 | summarize EffectiveCost = round(sum(EffectiveCost), 2) by ServiceCategory | top 10 by EffectiveCost' -Endpoint query
$result.Tables[0].Rows
```

You now have a working local FinOps hub. To explore it visually, connect the [Azure Data Explorer web UI](https://dataexplorer.azure.com) to `http://localhost:8082`, or point Power BI and other tools at the same endpoint.

<br>

## Clean up

Remove the container when you're done. Your downloaded data stays in `$exportPath`, and the databases stay in the mounted `$dataPath` folder. To keep the loaded data between sessions, use `docker stop finops-hub-local` instead and restart it later with `docker start finops-hub-local`.

```powershell
docker rm -f finops-hub-local
```

<br>

## Related content

- [FinOps hubs overview](finops-hubs-overview.md)
- [Create and update FinOps hubs](deploy.md)
- [FinOps hub data model](data-model.md)
- [How data is processed](data-processing.md)

<br>
