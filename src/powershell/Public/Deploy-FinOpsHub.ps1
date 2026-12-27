# Copyright (c) Microsoft Corporation.
# Licensed under the MIT License.

<#
    .SYNOPSIS
    Deploys a FinOps hub instance.

    .DESCRIPTION
    The Deploy-FinOpsHub command either creates a new or updates an existing FinOps hub instance by deploying an Azure Resource Manager deployment template. The FinOps hub template is downloaded from GitHub. To learn more about the template, see the [FinOps hub template](../../hubs/template.md).

    Deploy-FinOpsHub calls [Initialize-FinOpsHubDeployment](Initialize-FinOpsHubDeployment.md) before deploying the template.

    .PARAMETER Name
    Required. Name of the hub. Used to ensure unique resource names.

    .PARAMETER ResourceGroupName
    Required. Name of the resource group to deploy to. Will be created if it doesn't exist.

    .PARAMETER Location
    Required. Azure location where all resources should be created. See https://aka.ms/azureregions.

    .PARAMETER Version
    Optional. Version of the FinOps hub template to use. Default = "latest".

    .PARAMETER Preview
    Optional. Indicates that preview releases should also be included. Default = false.

    .PARAMETER StorageSku
    Optional. Storage SKU to use. LRS = Lowest cost, ZRS = High availability. Note Standard SKUs are not available for Data Lake gen2 storage. Allowed: Premium_LRS, Premium_ZRS. Default: Premium_LRS.

    .PARAMETER EnableInfrastructureEncryption
    Optional. Enable infrastructure encryption on the storage account. Default = false.

    .PARAMETER EnablePurgeProtection
    Optional. Enable purge protection for the Key Vault. Default = false.

    .PARAMETER EnableKeyVaultRbacAuthorization
    Optional. Switch the Key Vault from access policies to Azure RBAC authorization. Required for CAF/Enterprise-Scale landing zone compliance. Switching an existing vault from access policies to RBAC removes all access policies immediately; any access granted outside the template must be recreated as role assignments. Default = false.

    .PARAMETER DisableStorageSharedKeyAccess
    Optional. Disable Shared Key (storage account key) authentication on hub storage accounts. When enabled, only Microsoft Entra ID and managed identity authentication are allowed. Data Factory already authenticates using managed identity and RBAC, so this does not affect data processing in the hub. Cost Management exports that write to the hub must use a managed identity; exports without one fail. Power BI storage reports must then sign in with Microsoft Entra ID (Storage Blob Data Reader); SAS tokens and account keys stop working. Do not enable this on a hub that receives data from other hubs (remote hub ingestion authenticates with the storage account key). The private-mode deployment script storage account always allows Shared Key access because deployment scripts require it. Default = false.

    .PARAMETER RemoteHubStorageUri
    Optional. Storage account to push data to for ingestion into a remote hub.

    .PARAMETER RemoteHubStorageKey
    Optional. Storage account key to use when pushing data to a remote hub.

    .PARAMETER EnableManagedExports
    Optional. Enable managed exports where your FinOps hub instance creates and runs Cost Management exports on your behalf. Not supported for Microsoft Customer Agreement (MCA) billing profiles. Default = false.

    .PARAMETER DataExplorerName
    Optional. Name of the Azure Data Explorer cluster to use for advanced analytics. If empty, Azure Data Explorer will not be deployed. Required to use with Power BI if you have more than $2-5M/mo in costs being monitored. Default: "" (do not use).

    .PARAMETER DataExplorerSku
    Optional. Name of the Azure Data Explorer SKU. Default: "Dev(No SLA)_Standard_E2a_v4".

    .PARAMETER DataExplorerCapacity
    Optional. Number of nodes to use in the cluster. Allowed values: 1 for the Basic SKU tier and 2-1000 for Standard. Default: 1 for dev/test SKUs, 2 for standard SKUs.

    .PARAMETER FabricQueryUri
    Optional. Microsoft Fabric eventhouse query URI. Also grants the Data Factory identity admin on the Ingestion and Hub databases. Default: "" (do not use).

    .PARAMETER FabricCapacityUnits
    Optional. Number of capacity units for the Microsoft Fabric capacity. This is the number in your Fabric SKU (e.g., F0 = 0, Trial = 1, F2 = 2, F64 = 64). Use 0 for an F0 capacity with on-demand billing. Allowed values: 0-2048. Default: 2.

    .PARAMETER Tags
    Optional. Tags to apply to all resources. We will also add the cm-resource-parent tag for improved cost roll-ups in Cost Management.

    .PARAMETER TagsByResource
    Optional. Tags to apply to resources based on their resource type. Resource type specific tags will be merged with tags for all resources.

    .PARAMETER ScopesToMonitor
    Optional. Array of scope ID strings to monitor and ingest cost for. Used with managed exports to automatically create Cost Management exports. Scope ID formats:
    - EA billing account: /providers/Microsoft.Billing/billingAccounts/{enrollment-number}
    - MCA billing profile: /providers/Microsoft.Billing/billingAccounts/{billing-account-id}/billingProfiles/{billing-profile-id}
    - Subscription: /subscriptions/{subscription-id}
    - Resource group: /subscriptions/{subscription-id}/resourceGroups/{resource-group-name}
    Example: @('/subscriptions/00000000-0000-0000-0000-000000000000', '/subscriptions/11111111-1111-1111-1111-111111111111')

    .PARAMETER ExportRetentionInDays
    Optional. Number of days of data to retain in the msexports container. If not specified, keeps the current value (0 for new hubs).

    .PARAMETER IngestionRetentionInMonths
    Optional. Number of months of data to retain in the ingestion container. If not specified, keeps the current value (13 for new hubs).

    .PARAMETER DataExplorerRawRetentionInDays
    Optional. Number of days of data to retain in the Data Explorer *_raw tables. If not specified, keeps the current value (0 for new hubs).

    .PARAMETER DataExplorerFinalRetentionInMonths
    Optional. Number of months of data to retain in the Data Explorer *_final_v* tables. If not specified, keeps the current value (13 for new hubs).

    .PARAMETER NetworkMode
    Optional. Network mode for the hub: 'public' (default), 'vnet' (private endpoints, default outbound), or 'private' (private endpoints + NAT Gateway for controlled outbound access - required when the 'Subnets should be private' policy is enforced).

    .PARAMETER DisablePublicAccess
    Optional. Deprecated. Use -NetworkMode 'vnet' or -NetworkMode 'private' instead. When set without -NetworkMode, behaves as -NetworkMode 'vnet'. Ignored when -NetworkMode is supplied.

    .PARAMETER VirtualNetworkAddressPrefix
    Optional. Address space for the workload. A /26 is required for the workload. Default: "10.20.30.0/26".

    .EXAMPLE
    Deploy-FinOpsHub `
        -Name MyHub `
        -ResourceGroupName MyNewResourceGroup `
        -Location westus `
        -DataExplorerName MyFinOpsHubCluster

    ### Deploy latest version
    Deploys a FinOps hub instance named MyHub to the MyNewResourceGroup resource group with a new MyFinOpsHubCluster Data Explorer cluster. If the resource group does not exist, it will be created. If the hub already exists, it will be updated to the latest version.

    .EXAMPLE
    Deploy-FinOpsHub `
        -Name MyHub `
        -ResourceGroupName MyExistingResourceGroup `
        -Location westus `
        -Version 0.1.1

    ### Deploy specific version
    Deploys a FinOps hub instance named MyHub to the MyExistingResourceGroup resource group using version 0.1.1 of the template. This version is required for Microsoft Online Services Agreement (MOSA) subscriptions since FOCUS exports aren't available from Cost Management. If the resource group does not exist, it will be created. If the hub already exists, it will be updated to version 0.1.1.

    .EXAMPLE
    Deploy-FinOpsHub `
        -Name MyRemoteHub `
        -ResourceGroupName MyRemoteHubResourceGroup `
        -Location westus `
        -RemoteHubStorageUri "https://centralfinopshub123.dfs.core.windows.net/" `
        -RemoteHubStorageKey "abc123...xyz789=="

    ### Deploy with remote hub configuration
    Deploys a FinOps hub instance named MyRemoteHub configured to send data to a remote (central) hub. The remote hub storage URI and key enable cross-tenant data collection scenarios where a central tenant aggregates cost data from multiple tenants. The RemoteHubStorageUri should be copied from the central hub's storage account Settings > Endpoints > Data Lake storage, and the RemoteHubStorageKey should be copied from Security + networking > Access keys. Remote hubs require template version 0.4 or later.

    .LINK
    https://aka.ms/ftk/Deploy-FinOpsHub
#>
function Deploy-FinOpsHub
{
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSUseApprovedVerbs", "")]
    [CmdletBinding(SupportsShouldProcess)]
    param
    (
        [Parameter(Mandatory = $true)]
        [string]
        $Name,

        [Parameter(Mandatory = $true)]
        [string]
        $ResourceGroupName,

        [Parameter(Mandatory = $true)]
        [string]
        $Location,

        [Parameter()]
        [string]
        $Version = 'latest',

        [Parameter()]
        [switch]
        $Preview,

        [Parameter()]
        [ValidateSet('Premium_LRS', 'Premium_ZRS')]
        [string]
        $StorageSku = 'Premium_LRS',

        [Parameter()]
        [switch]
        $EnableInfrastructureEncryption,

        [Parameter()]
        [switch]
        $EnablePurgeProtection,

        [Parameter()]
        [switch]
        $EnableKeyVaultRbacAuthorization,

        [Parameter()]
        [switch]
        $DisableStorageSharedKeyAccess,

        [Parameter()]
        [string]
        $RemoteHubStorageUri,

        [Parameter()]
        [string]
        $RemoteHubStorageKey,

        [Parameter()]
        [switch]
        $EnableManagedExports,

        [Parameter()]
        [string]
        $DataExplorerName,

        [Parameter()]
        [ValidateSet('Dev(No SLA)_Standard_E2a_v4', 'Dev(No SLA)_Standard_D11_v2', 'Standard_D11_v2', 'Standard_D12_v2', 'Standard_D13_v2', 'Standard_D14_v2', 'Standard_D16d_v5', 'Standard_D32d_v4', 'Standard_D32d_v5', 'Standard_DS13_v2+1TB_PS', 'Standard_DS13_v2+2TB_PS', 'Standard_DS14_v2+3TB_PS', 'Standard_DS14_v2+4TB_PS', 'Standard_E2a_v4', 'Standard_E2ads_v5', 'Standard_E2d_v4', 'Standard_E2d_v5', 'Standard_E4a_v4', 'Standard_E4ads_v5', 'Standard_E4d_v4', 'Standard_E4d_v5', 'Standard_E8a_v4', 'Standard_E8ads_v5', 'Standard_E8as_v4+1TB_PS', 'Standard_E8as_v4+2TB_PS', 'Standard_E8as_v5+1TB_PS', 'Standard_E8as_v5+2TB_PS', 'Standard_E8d_v4', 'Standard_E8d_v5', 'Standard_E8s_v4+1TB_PS', 'Standard_E8s_v4+2TB_PS', 'Standard_E8s_v5+1TB_PS', 'Standard_E8s_v5+2TB_PS', 'Standard_E16a_v4', 'Standard_E16ads_v5', 'Standard_E16as_v4+3TB_PS', 'Standard_E16as_v4+4TB_PS', 'Standard_E16as_v5+3TB_PS', 'Standard_E16as_v5+4TB_PS', 'Standard_E16d_v4', 'Standard_E16d_v5', 'Standard_E16s_v4+3TB_PS', 'Standard_E16s_v4+4TB_PS', 'Standard_E16s_v5+3TB_PS', 'Standard_E16s_v5+4TB_PS', 'Standard_E64i_v3', 'Standard_E80ids_v4', 'Standard_EC8ads_v5', 'Standard_EC8as_v5+1TB_PS', 'Standard_EC8as_v5+2TB_PS', 'Standard_EC16ads_v5', 'Standard_EC16as_v5+3TB_PS', 'Standard_EC16as_v5+4TB_PS', 'Standard_L4s', 'Standard_L8as_v3', 'Standard_L8s', 'Standard_L8s_v2', 'Standard_L8s_v3', 'Standard_L16as_v3', 'Standard_L16s', 'Standard_L16s_v2', 'Standard_L16s_v3', 'Standard_L32as_v3', 'Standard_L32s_v3')]
        [string]
        $DataExplorerSku = 'Dev(No SLA)_Standard_D11_v2',

        [Parameter()]
        [ValidateRange(1, 1000)]
        [int]
        $DataExplorerCapacity = 1,

        [Parameter()]
        [string]
        $FabricQueryUri,

        [Parameter()]
        [ValidateRange(0, 2048)]
        [int]
        $FabricCapacityUnits = 2,

        [Parameter()]
        [ValidateRange(0, 9999)]
        [int]
        $DataExplorerRawRetentionInDays,

        [Parameter()]
        [ValidateRange(0, 999)]
        [int]
        $DataExplorerFinalRetentionInMonths,

        [Parameter()]
        [ValidateSet('public', 'vnet', 'private')]
        [string]
        $NetworkMode,

        [Parameter()]
        [switch]
        $DisablePublicAccess,

        [Parameter()]
        [string]
        $VirtualNetworkAddressPrefix = '10.20.30.0/26',

        [Parameter()]
        [hashtable]
        $Tags,

        [Parameter()]
        [hashtable]
        $TagsByResource,

        [Parameter()]
        [string[]]
        $ScopesToMonitor = @(),

        [Parameter()]
        [ValidateRange(0, 9999)]
        [int]
        $ExportRetentionInDays,

        [Parameter()]
        [ValidateRange(0, 999)]
        [int]
        $IngestionRetentionInMonths
    )

    # Initialize toolkitPath before try block to ensure cleanup works even if early failure occurs
    # Fixes issue #665: If an error occurred before $toolkitPath was set, the finally block failed
    # with 'Cannot bind argument to parameter Path because it is null', masking the real error
    $toolkitPath = $null

    try
    {
        # Ensure TEMP environment variable is set for Linux/Mac/Cloud Shell compatibility
        # Bicep CLI requires TEMP to be set for intermediate file operations
        if (-not $env:TEMP)
        {
            $env:TEMP = [System.IO.Path]::GetTempPath().TrimEnd([System.IO.Path]::DirectorySeparatorChar)
        }

        # Create resource group if it doesn't exist
        $resourceGroupObject = Get-AzResourceGroup -Name $ResourceGroupName -ErrorAction 'SilentlyContinue'
        if (-not $resourceGroupObject -and (Test-ShouldProcess $PSCmdlet $ResourceGroupName 'CreateResourceGroup'))
        {
            $resourceGroupObject = New-AzResourceGroup -Name $ResourceGroupName -Location $Location
        }

        # Create folder for download
        # Each deployment gets its own folder, so deployments running at the same time don't delete each other's files
        $toolkitPath = Join-Path ([System.IO.Path]::GetTempPath()) -ChildPath "FinOpsToolkit-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
        if (Test-ShouldProcess $PSCmdlet $toolkitPath 'CreateTempDirectory')
        {
            New-Directory -Path $toolkitPath
        }

        # Init deployment (register providers)
        Initialize-FinOpsHubDeployment -WhatIf:$WhatIfPreference

        # Resolve network mode. -NetworkMode wins; -DisablePublicAccess (deprecated) maps to 'vnet'.
        $effectiveNetworkMode = if ($NetworkMode) { $NetworkMode } elseif ($DisablePublicAccess) { 'vnet' } else { 'public' }

        if ($FabricQueryUri -and $effectiveNetworkMode -ne 'public')
        {
            Write-Warning 'Fabric eventhouse ingestion pulls files from storage and might not be able to pass the storage firewall. If data stays in storage, allow Fabric access. See https://github.com/microsoft/finops-toolkit/issues/2061.'
        }
        if (-not $NetworkMode -and $DisablePublicAccess) { Write-Warning "-DisablePublicAccess is deprecated; use -NetworkMode 'vnet' or -NetworkMode 'private'." }

        # Accept a "v" prefix (for example, v14 or v14.0); releases are matched without it
        $Version = $Version -replace '^v', ''

        # Releases are listed with just a major number (for example, 14), which is not a valid version on its own
        $templateVersion = if ($Version -ne 'latest') { [version]($Version -replace '^(\d+)$', '$1.0') }

        # Private network mode (NAT Gateway) requires hub template version 15.0 or later
        if ($effectiveNetworkMode -eq 'private' -and $Version -ne 'latest' -and $templateVersion -lt '15.0')
        {
            throw "NAT Gateway / private network mode requires hub template version 15.0 or later. Current version: $Version"
        }

        # Disabling Shared Key access requires hub template version 16.0 or later
        if ($DisableStorageSharedKeyAccess -and $Version -ne 'latest' -and $templateVersion -lt '16.0')
        {
            throw "-DisableStorageSharedKeyAccess requires hub template version 16.0 or later. Current version: $Version"
        }

        # Key Vault RBAC authorization requires hub template version 16.0 or later
        if ($EnableKeyVaultRbacAuthorization -and $Version -ne 'latest' -and $templateVersion -lt '16.0')
        {
            throw "-EnableKeyVaultRbacAuthorization requires hub template version 16.0 or later. Current version: $Version"
        }

        # Fabric F0 capacity requires hub template version 16.0 or later
        if ($FabricCapacityUnits -eq 0 -and $Version -ne 'latest' -and $templateVersion -lt '16.0')
        {
            throw "-FabricCapacityUnits 0 (F0) requires hub template version 16.0 or later. Current version: $Version"
        }

        # Download template
        if (Test-ShouldProcess $PSCmdlet $Version 'DownloadTemplate')
        {
            Save-FinOpsHubTemplate -Version $Version -Preview:$Preview -Destination $toolkitPath
            $bicepFile = Get-ChildItem -Path $toolkitPath -Include 'main.bicep' -Recurse | Where-Object -FilterScript { $_.FullName -like '*finops-hub-v*' }
            if (-not $bicepFile)
            {
                throw ($LocalizedData.Hub_Deploy_TemplateNotFound -f $toolkitPath)
            }

            $parameterSplat = @{
                TemplateFile            = $bicepFile.FullName
                TemplateParameterObject = @{
                    hubName    = $Name
                    storageSku = $StorageSku
                }
            }

            if ($Version -eq 'latest' -or $templateVersion -ge '0.4')
            {
                $parameterSplat.TemplateParameterObject.Add('remoteHubStorageUri', $RemoteHubStorageUri)
                $parameterSplat.TemplateParameterObject.Add('remoteHubStorageKey', $RemoteHubStorageKey)
            }

            if ($Version -eq 'latest' -or $templateVersion -ge '0.7')
            {
                $parameterSplat.TemplateParameterObject.Add('enableInfrastructureEncryption', $EnableInfrastructureEncryption.IsPresent)
                $parameterSplat.TemplateParameterObject.Add('dataExplorerName', $DataExplorerName)
                $parameterSplat.TemplateParameterObject.Add('dataExplorerSku', $DataExplorerSku)
                $parameterSplat.TemplateParameterObject.Add('dataExplorerCapacity', $DataExplorerCapacity)
                $parameterSplat.TemplateParameterObject.Add('enablePublicAccess', ($effectiveNetworkMode -eq 'public'))
                $parameterSplat.TemplateParameterObject.Add('virtualNetworkAddressPrefix', $VirtualNetworkAddressPrefix)
                $parameterSplat.TemplateParameterObject.Add('scopesToMonitor', $ScopesToMonitor)

                # Only pass retention when specified so a redeploy keeps the current values (#2206, #2348)
                if ($PSBoundParameters.ContainsKey('DataExplorerRawRetentionInDays'))
                {
                    $parameterSplat.TemplateParameterObject.Add('dataExplorerRawRetentionInDays', $DataExplorerRawRetentionInDays)
                }
                if ($PSBoundParameters.ContainsKey('ExportRetentionInDays'))
                {
                    $parameterSplat.TemplateParameterObject.Add('exportRetentionInDays', $ExportRetentionInDays)
                }
                if ($PSBoundParameters.ContainsKey('IngestionRetentionInMonths'))
                {
                    $parameterSplat.TemplateParameterObject.Add('ingestionRetentionInMonths', $IngestionRetentionInMonths)
                }
                if ($PSBoundParameters.ContainsKey('DataExplorerFinalRetentionInMonths'))
                {
                    $parameterSplat.TemplateParameterObject.Add('dataExplorerFinalRetentionInMonths', $DataExplorerFinalRetentionInMonths)
                }
            }

            if ($Version -eq 'latest' -or $templateVersion -ge '0.10')
            {
                $parameterSplat.TemplateParameterObject.Add('fabricQueryUri', $FabricQueryUri)
                $parameterSplat.TemplateParameterObject.Add('fabricCapacityUnits', $FabricCapacityUnits)
            }

            if ($Version -eq 'latest' -or $templateVersion -ge '12.0')
            {
                $parameterSplat.TemplateParameterObject.Add('enableManagedExports', $EnableManagedExports.IsPresent)
            }

            if ($Version -eq 'latest' -or $templateVersion -ge '13.0')
            {
                $parameterSplat.TemplateParameterObject.Add('enablePurgeProtection', $EnablePurgeProtection.IsPresent)
            }

            if ($EnableKeyVaultRbacAuthorization -and ($Version -eq 'latest' -or $templateVersion -ge '16.0'))
            {
                $parameterSplat.TemplateParameterObject.Add('enableKeyVaultRbacAuthorization', $true)
            }

            # Only pass disableStorageSharedKeyAccess when requested so default deployments stay compatible
            # with published templates that predate the parameter.
            if ($DisableStorageSharedKeyAccess -and ($Version -eq 'latest' -or $templateVersion -ge '16.0'))
            {
                $parameterSplat.TemplateParameterObject.Add('disableStorageSharedKeyAccess', $true)
            }

            # Only pass enableNatGateway when private mode is requested. This keeps public/vnet
            # deployments compatible with template versions that predate the parameter.
            if ($effectiveNetworkMode -eq 'private' -and ($Version -eq 'latest' -or $templateVersion -ge '15.0'))
            {
                $parameterSplat.TemplateParameterObject.Add('enableNatGateway', $true)
            }

            if ($Tags -and $Tags.Keys.Count -gt 0)
            {
                $parameterSplat.TemplateParameterObject.Add('tags', $Tags)
            }

            if ($TagsByResource -and $TagsByResource.Keys.Count -gt 0)
            {
                $parameterSplat.TemplateParameterObject.Add('tagsByResource', $TagsByResource)
            }
        }

        # Run the deployment
        if (Test-ShouldProcess $PSCmdlet $ResourceGroupName 'DeployFinOpsHub')
        {
            Write-Verbose -Message ($LocalizedData.Hub_Deploy_Deploy -f $bicepFile.FullName, $resourceGroupObject.ResourceGroupName)
            $deployment = New-AzResourceGroupDeployment @parameterSplat -ResourceGroupName $resourceGroupObject.ResourceGroupName

            if ($FabricQueryUri -and $deployment.Outputs -and $deployment.Outputs.dataFactoryName)
            {
                # The grant is best-effort: a lookup failure must not fail a deployment that already succeeded
                try
                {
                    $adf = Get-AzDataFactoryV2 -ResourceGroupName $resourceGroupObject.ResourceGroupName -Name $deployment.Outputs.dataFactoryName.Value -ErrorAction Stop
                    if (-not $adf.Identity)
                    {
                        throw 'The Data Factory has no managed identity.'
                    }
                    Grant-FinOpsHubFabricAccess -QueryUri $FabricQueryUri -PrincipalId $adf.Identity.PrincipalId -TenantId $adf.Identity.TenantId -WhatIf:$WhatIfPreference
                }
                catch
                {
                    Write-Warning "Could not grant the Data Factory identity access to the Fabric eventhouse. Run the .add database command manually (see https://aka.ms/finops/hubs/deploy#optional-configure-fabric-access). $($_.Exception.Message)"
                }
            }

            return $deployment
        }
    }
    catch
    {
        throw $_.Exception.Message
    }
    finally
    {
        # Clean up downloaded files
        if ($toolkitPath)
        {
            Remove-Item -Path $toolkitPath -Recurse -Force -ErrorAction 'SilentlyContinue'
        }
    }
}
