# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    .SYNOPSIS
    Repairs known issues in a FinOps hub that an upgrade can't fix.

    .DESCRIPTION
    The Repair-FinOpsHub command checks a FinOps hub for known issues that an upgrade can't fix, and then repairs them. Each repair only changes the hub when it finds its issue, so you can safely run the command more than once.

    The command repairs the following issue:

    - **ExtraPriceColumn**: FinOps hubs 16 development builds added the x_SkuOrderName column to the Prices_final_v1_0 and Prices_final_v1_2 tables in the Ingestion database. An upgrade doesn't remove columns, so the extra column makes it fail when it sets the update policy of these tables. Hubs that only ran released versions don't have this issue.

    The command only removes the column when all other columns match the released schema, in the same order. The extra column can be anywhere in the table. If a table has any other difference, the command stops without changing either table. Removing the column permanently deletes the values stored in it.

    Upgrade the hub right after the command removes the column. If the command warns that a price transform function still returns the column, price data processing fails until the upgrade finishes.

    You need admin permissions on the Ingestion database and network access to the cluster or eventhouse.

    .PARAMETER Name
    Required. Name of the FinOps hub. Use this for hubs with an Azure Data Explorer cluster in the selected subscription.

    .PARAMETER ResourceGroupName
    Optional. Name of the resource group the FinOps hub was deployed to.

    .PARAMETER ClusterUri
    Required. Query URI of the Azure Data Explorer cluster or Microsoft Fabric eventhouse. Use this for hubs with Microsoft Fabric. For example, https://xxx.z0.kusto.fabric.microsoft.com.

    .EXAMPLE
    Repair-FinOpsHub -Name 'MyHub' -WhatIf

    ### Preview the changes
    Checks the hub and shows what the command would repair, without changing anything.

    .EXAMPLE
    Repair-FinOpsHub -Name 'MyHub' -ResourceGroupName 'MyRG'

    ### Repair a hub
    Repairs the hub after you confirm each change.

    .EXAMPLE
    Repair-FinOpsHub -ClusterUri 'https://xxx.z0.kusto.fabric.microsoft.com'

    ### Repair a hub with Microsoft Fabric
    Repairs the databases in a Microsoft Fabric eventhouse.

    .LINK
    https://aka.ms/ftk/Repair-FinOpsHub
#>
function Repair-FinOpsHub
{
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Name')]
    param
    (
        [Parameter(Mandatory = $true, Position = 0, ParameterSetName = 'Name')]
        [ValidateNotNullOrEmpty()]
        [string]
        $Name,

        [Parameter(ParameterSetName = 'Name')]
        [string]
        $ResourceGroupName,

        [Parameter(Mandatory = $true, ParameterSetName = 'ClusterUri')]
        [ValidatePattern('^https://[a-z0-9.-]+\.kusto\.(windows\.net|usgovcloudapi\.net|chinacloudapi\.cn|fabric\.microsoft\.com)/?$')]
        [string]
        $ClusterUri
    )

    if (-not (Get-AzContext))
    {
        throw $script:LocalizedData.Common_ContextNotFound
    }

    if ($PSCmdlet.ParameterSetName -eq 'Name')
    {
        $hubs = @(Get-FinOpsHub -Name $Name -ResourceGroupName $ResourceGroupName)
        if ($hubs.Count -ne 1)
        {
            throw ($script:LocalizedData.Hub_Repair_HubNotFound -f $hubs.Count, $Name)
        }

        $clusters = @($hubs[0].Resources | Where-Object { $_.ResourceType -eq 'Microsoft.Kusto/clusters' })
        if ($clusters.Count -ne 1)
        {
            throw ($script:LocalizedData.Hub_Repair_ClusterNotFound -f $Name, $clusters.Count)
        }

        $ClusterUri = (Get-AzResource -ResourceId $clusters[0].ResourceId -ExpandProperties -ErrorAction 'Stop').Properties.uri
    }

    $database = 'Ingestion'
    $column = 'x_SkuOrderName'

    # Released schemas from IngestionSetup_v1_0.kql and IngestionSetup_v1_2.kql, in column order
    $schemas = [ordered]@{
        v1_0 = @(
            'BillingAccountId:string', 'BillingAccountName:string', 'BillingCurrency:string', 'ChargeCategory:string'
            'CommitmentDiscountCategory:string', 'CommitmentDiscountType:string', 'ContractedUnitPrice:decimal', 'ListUnitPrice:decimal'
            'PricingCategory:string', 'PricingUnit:string', 'SkuId:string', 'SkuPriceId:string'
            'SkuPriceIdv2:string', 'x_BaseUnitPrice:decimal', 'x_BillingAccountAgreement:string', 'x_BillingAccountId:string'
            'x_BillingProfileId:string', 'x_CommitmentDiscountSpendEligibility:string', 'x_CommitmentDiscountUsageEligibility:string', 'x_ContractedUnitPriceDiscount:decimal'
            'x_ContractedUnitPriceDiscountPercent:decimal', 'x_EffectivePeriodEnd:datetime', 'x_EffectivePeriodStart:datetime', 'x_EffectiveUnitPrice:decimal'
            'x_EffectiveUnitPriceDiscount:decimal', 'x_EffectiveUnitPriceDiscountPercent:decimal', 'x_IngestionTime:datetime', 'x_PricingBlockSize:decimal'
            'x_PricingCurrency:string', 'x_PricingSubcategory:string', 'x_PricingUnitDescription:string', 'x_SkuDescription:string'
            'x_SkuId:string', 'x_SkuIncludedQuantity:decimal', 'x_SkuMeterCategory:string', 'x_SkuMeterId:string'
            'x_SkuMeterName:string', 'x_SkuMeterSubcategory:string', 'x_SkuMeterType:string', 'x_SkuPriceType:string'
            'x_SkuProductId:string', 'x_SkuRegion:string', 'x_SkuServiceFamily:string', 'x_SkuOfferId:string'
            'x_SkuPartNumber:string', 'x_SkuTerm:int', 'x_SkuTier:decimal', 'x_SourceName:string'
            'x_SourceProvider:string', 'x_SourceType:string', 'x_SourceVersion:string', 'x_TotalUnitPriceDiscount:decimal'
            'x_TotalUnitPriceDiscountPercent:decimal'
        )
        v1_2 = @(
            'BillingAccountId:string', 'BillingAccountName:string', 'BillingCurrency:string', 'ChargeCategory:string'
            'CommitmentDiscountCategory:string', 'CommitmentDiscountType:string', 'CommitmentDiscountUnit:string', 'ContractedUnitPrice:real'
            'ListUnitPrice:real', 'PricingCategory:string', 'PricingCurrency:string', 'PricingUnit:string'
            'SkuId:string', 'SkuMeter:string', 'SkuPriceId:string', 'SkuPriceIdv2:string'
            'x_BaseUnitPrice:real', 'x_BillingAccountAgreement:string', 'x_BillingAccountId:string', 'x_BillingProfileId:string'
            'x_CommitmentDiscountNormalizedRatio:real', 'x_CommitmentDiscountSpendEligibility:string', 'x_CommitmentDiscountUsageEligibility:string', 'x_ContractedUnitPriceDiscount:real'
            'x_ContractedUnitPriceDiscountPercent:real', 'x_EffectivePeriodEnd:datetime', 'x_EffectivePeriodStart:datetime', 'x_EffectiveUnitPrice:real'
            'x_EffectiveUnitPriceDiscount:real', 'x_EffectiveUnitPriceDiscountPercent:real', 'x_IngestionTime:datetime', 'x_PricingBlockSize:real'
            'x_PricingSubcategory:string', 'x_PricingUnitDescription:string', 'x_SkuDescription:string', 'x_SkuId:string'
            'x_SkuIncludedQuantity:real', 'x_SkuMeterCategory:string', 'x_SkuMeterId:string', 'x_SkuMeterSubcategory:string'
            'x_SkuMeterType:string', 'x_SkuPriceType:string', 'x_SkuProductId:string', 'x_SkuRegion:string'
            'x_SkuServiceFamily:string', 'x_SkuOfferId:string', 'x_SkuPartNumber:string', 'x_SkuTerm:int'
            'x_SkuTier:real', 'x_SourceName:string', 'x_SourceProvider:string', 'x_SourceType:string'
            'x_SourceVersion:string', 'x_TotalUnitPriceDiscount:real', 'x_TotalUnitPriceDiscountPercent:real'
        )
    }

    # Fabric uses the public Azure Data Explorer audience; other clouds use their own
    $domain = ([uri]$ClusterUri).Host -replace '^.*\.(kusto\.[^.]+\.[^.]+(\.com)?)$', '$1'
    $audience = if ($domain -like '*fabric*') { 'https://kusto.kusto.windows.net' } else { "https://kusto.$domain" }
    $token = (Get-AzAccessToken -ResourceUrl $audience).Token
    # Az 14 (Az.Accounts 5.0+) returns a SecureString; older versions return plain text
    if ($token -is [securestring]) { $token = [System.Net.NetworkCredential]::new('', $token).Password }

    $request = @{
        Method      = 'Post'
        Headers     = @{ Authorization = "Bearer $token" }
        ContentType = 'application/json; charset=utf-8'
        ErrorAction = 'Stop'
    }
    $baseUri = "$($ClusterUri.TrimEnd('/'))/v1/rest"

    # Check both tables before changing either one
    $invalid = @()
    $found = $false
    $results = foreach ($version in $schemas.Keys)
    {
        $table = "Prices_final_$version"
        $body = @{ db = $database; csl = ".show table $table cslschema" } | ConvertTo-Json
        $actual = (Invoke-RestMethod @request -Uri "$baseUri/mgmt" -Body $body).Tables[0].Rows[0][1] -split ','

        # Column names are case-sensitive in Kusto, so compare case-sensitively
        $hasColumn = [bool]($actual -cmatch "^$($column):")
        # The column is last on upgraded hubs, but mid-table on hubs first deployed with a development build
        $others = @($actual | Where-Object { $_ -cne "$($column):string" })
        $mismatch = ($others -join ',') -cne ($schemas[$version] -join ',')

        if ($mismatch) { $invalid += $table }
        if ($hasColumn) { $found = $true }

        $status = 'NotNeeded'
        if ($hasColumn -and -not $mismatch)
        {
            # An update policy that returns a column the table doesn't have fails price ingestion until the upgrade replaces the function. Don't block: a failed upgrade can leave a function unchanged.
            $body = @{ db = $database; csl = "Prices_transform_$version() | getschema | where ColumnName == '$column' | count" } | ConvertTo-Json
            if ((Invoke-RestMethod @request -Uri "$baseUri/query" -Body $body).Tables[0].Rows[0][0] -gt 0)
            {
                Write-Warning ($script:LocalizedData.Hub_Repair_UpgradeRequired -f "Prices_transform_$version", $column)
            }

            $status = 'NeedsRepair'
        }

        [PSCustomObject]@{
            # .OUTPUTS FinOpsHubRepair
            # | Property | Type   | Description                                                                              |
            # | -------- | ------ | ---------------------------------------------------------------------------------------- |
            # | `Issue`  | String | Name of the known issue.                                                                 |
            # | `Target` | String | Item that was checked, such as a table name.                                             |
            # | `Status` | String | `NotNeeded`, `NeedsRepair` (found, but not changed), or `Repaired`.                      |
            Issue  = 'ExtraPriceColumn'
            Target = $table
            Status = $status
        }
    }

    # Any difference in either table blocks changes to both, but only when there is something to repair
    if ($found -and $invalid.Count -gt 0)
    {
        throw ($script:LocalizedData.Hub_Repair_UnexpectedSchema -f $invalid[0], $column)
    }

    foreach ($result in $results)
    {
        if ($result.Status -eq 'NeedsRepair' -and $PSCmdlet.ShouldProcess("$($result.Target) in the $database database at $ClusterUri", "Permanently remove the $column column"))
        {
            $body = @{ db = $database; csl = ".drop column $($result.Target).$column" } | ConvertTo-Json
            $null = Invoke-RestMethod @request -Uri "$baseUri/mgmt" -Body $body
            $result.Status = 'Repaired'
        }

        $result
    }
}
