# 📇 Open data

Our open data solutions are pretty straightforward. Nothing to deploy. Just use them as needed. Below you will find internal notes about data sources and how to update the data, as appropriate.

On this page:

- [🤖 AI meters](#-ai-meters)
- [💰 Commitment discount eligibility](#-commitment-discount-eligibility)
- [📐 Instance size flexibility](#-instance-size-flexibility)
- [📏 Pricing units](#-pricing-units)
- [🗺️ Regions](#️-regions)
- [🗺️ Resource types](#️-resource-types)
- [🎛️ Services](#️-services)

---

## 🤖 AI meters

<sup>
    📅 Updated: Dec 19, 2026<br>
    ➡️ Source: Microsoft Customer Agreement price sheet<br>
</sup>

<br>

The [SkuDetailsAI.csv](./SkuDetailsAI.csv) file classifies Azure AI meters, such as token, Copilot, and agent meters. The classification rules are based on Dirk Brinkmann's AI meter ruleset. In short, the rules cover:

- **Inclusion:** which meters count as AI meters, based on the meter name (for example, `tokens` or `copilot`) and a list of known agent and pre-purchase plan subcategories.
- **Tokens:** the token direction, other token types, the cache action, the [processing tier](https://learn.microsoft.com/azure/foundry/openai/how-to/flex-processing), the context window size, and the region type.
- **Model metadata:** the model version and model developer, derived from the meter name and subcategory.
- **Copilot:** the Copilot type of a Copilot meter.
- **Commitment:** `Reservation` for a Copilot meter in a Copilot credit reservation, and `PrePurchasePlan` for a meter in a Copilot credit, Microsoft agent, or GitHub pre-purchase plan.
- **Agents:** the agent type of a known agent meter.

**Differences from the ruleset:** the generator differs from the ruleset in these ways, because real meter names need it:

- **`cchd`:** marks a cached token meter.
- **`rgnl`:** marks a regional token meter.
- **`prompt` and `completion`:** mark input and output token meters.
- **Cached without a direction:** a cached token meter with no input or output hint is an input meter, because cache reads are input tokens.
- **Direction before reasoning:** a direction hint wins over `reasoning`, so `Phi-4-reasoning-Input Tokens` is an input meter. A meter that is only marked as reasoning has the direction `Output`.
- **Training:** a bounded `training` or `trng`, with no direction or write hint, gives the token type `Training` and no direction.
- **camelCase words:** `Inp`, `Inpt`, `Input`, `Outp`, `Outpt`, and `Output` count as direction hints after a lowercase letter, and `Batch` followed by an uppercase letter marks a batch meter, as in `BatchOutp`.
- **Model version:** a dotless version such as `54` becomes `5.4` when the subcategory is `GPT5`, and eight-digit date stamps are not versions.
- **Cached write:** a bounded `cd` followed by `wr` or `write` is a write meter, with the direction `Input` and the cache action `Write`.
- **Model developer from the meter name:** when the subcategory names a host, such as `Managed Model Hosting Service` or `Azure Fireworks Models`, and so doesn't name the model developer, the developer comes from the meter name. For example, `FW Kimi K3 Inp DZ Tokens` has the developer `Moonshot`. Developers found this way include `Zhipu`, `MiniMax`, `NVIDIA`, `Alibaba`, `AI21`, `NTT`, `G42`, `Bria`, `Gretel`, `Inflection`, `Leonardo`, `Reka`, and `Nixtla`, in addition to the developers the subcategory rules return. A meter that matches no rule has an empty developer, because neither the subcategory nor the meter name says whose model it is. That's the case for price sheet placeholders and for Marketplace offers.
- **Third-party Copilot products:** a meter with `copilot` in its name is a Copilot meter only when its meter ID is a GUID or its subcategory starts with `DAX Copilot`. Other Azure Marketplace products with `copilot` in an offer or plan name aren't Microsoft Copilot and are left out of the file, even when the name also contains `tokens`. DAX Copilot is Microsoft's clinical AI sold through Marketplace, so it has the Copilot type `Dragon`.
- **Value spelling:** the developers are written `OpenAI` and `DeepSeek`, and a Copilot meter that has no known Copilot type has an empty Copilot type.
- **Foundry Agents:** a Copilot meter in the `Foundry Agents` subcategory has the Copilot type `Foundry`.
- **Microsoft service meters:** the subcategories `Microsoft Decision Models`, `Microsoft Defender for AI Services`, `Microsoft Defender for Cloud`, `Azure Content Understanding`, `Machine Learning service`, `Model Tools`, and `Observability` have the developer `Microsoft`.
- **Marketplace model version:** a Marketplace meter name is the offer, the plan, and the meter, separated by hyphens. When the meter ID isn't a GUID, the model version comes from the offer name (the subcategory), because plan and meter names carry plan and pack numbers. A bounded `365`, as in `Office 365`, is never a version.

The columns fall into four groups:

- **Key:** `x_SkuMeterCategory`, `x_SkuMeterSubcategory`, and `SkuMeter` identify a meter. Together they are the key. Values are written exactly as they appear in the price sheet.
- **Rule inputs:** The classification is computed from the three key columns plus `x_SkuServiceFamily` and `x_SkuMeterIdType`. The category takes part too, for example in the rule for the GitHub `AI Credit GAC` meter. `x_SkuMeterIdType` is `Guid`, `ClaudeConsumptionUnits`, or `Other`. The file never contains the meter ID itself.
- **Token classification:** these columns have values for token meters only.

  | Column | Values |
  | --- | --- |
  | `TokenDirection` | `Input`, `Output` |
  | `x_TokenType` | `Embedding`, `Training`, `Reasoning`, `Contextualization` |
  | `TokenCacheAction` | `Read`, `Write` |
  | `x_ProcessingTier` | `Batch`, `Flex`, `Priority`, `Standard` |
  | `x_ContextWindowSize` | `Short`, `Long` |
  | `x_RegionType` | `Global`, `DataZone`, `Regional` |
  | `ModelVersion` | The model version, such as `5.1` |
  | `ModelDeveloper` | The model developer, such as `OpenAI` |

- **Other classification:** `x_CommitmentType` (`PrePurchasePlan`, `Reservation`), `x_CopilotType` (`Dragon`, `M365`, `GitHub`, `Fabric`, `Foundry`, `Security`), and `x_AgentType` (`Agent 365`, `Azure SRE Agent`, `Azure Monitor Observability Agent`). A Copilot meter is a meter with an `x_CopilotType`.

`x_ProcessingTier` is `Standard` for a token meter with a GUID meter ID and no batch, flex, or priority hint (`pp` or `prty`). Provisioned throughput meters are billed per hour, not per token, and aren't in the file.

When the subcategory of a cost row is empty or shortened, match on the meter category and meter name, and use any of the rows. They have the same values, except that `x_AgentType` of `Pay As You Go Copilot Credit` is `Agent 365` on the `Microsoft 365 Agent` row only.

A classification value is empty when it doesn't apply or can't be determined. The file never uses a placeholder value.

The script recomputes the classification from the rule inputs on every run. Rows for meters that are no longer in the price sheet are kept.

The file has no prices, billing IDs, meter IDs, product IDs, or SKU IDs.

> [!WARNING]
> A price sheet contains negotiated prices and billing IDs. Keep it outside the repository and never commit it.

To get a price sheet, use the Cost Management price sheet download for a Microsoft Customer Agreement (MCA) billing profile. Start the download, then download the zip file from the URL the response returns:

```http
POST https://management.azure.com/providers/Microsoft.Billing/billingAccounts/<billing-account-id>/billingProfiles/<billing-profile-id>/providers/Microsoft.CostManagement/pricesheets/default/download?api-version=2023-11-01
```

To update the file, pass the path of the zip file. If you update from more than one price sheet, run the older ones before the newer ones, because a newer price sheet wins where two have the same meter:

```powershell
./src/scripts/Update-SkuDetailsAI.ps1 -PricesheetPath <path-to-zip>
```

> [!NOTE]
> The file includes Azure Marketplace meters as the price sheet lists them. Marketplace meter names contain the offer and plan name, and some plan names include organization names.

<br>

## 💰 Commitment discount eligibility

<sup>
    📅 Updated: Mar 24, 2026<br>
    ➡️ Source: Azure Retail Prices API<br>
</sup>

<br>

The [CommitmentDiscountEligibility.csv](./CommitmentDiscountEligibility.csv) file lists Azure meters that are eligible for reservations or savings plans. This data is updated weekly by the [Update Commitment Discount Eligibility](../../.github/workflows/opendata-commitment-eligibility.yml) workflow, which queries the [Azure Retail Prices API](https://learn.microsoft.com/rest/api/cost-management/retail-prices/azure-retail-prices).

To update manually:

```powershell
./src/scripts/Update-CommitmentDiscountEligibility.ps1
```

<br>

## 📐 Instance size flexibility

<sup>
    📅 Updated: Jun 28, 2026<br>
    ➡️ Source: Azure Reservations Catalogs API<br>
</sup>

<br>

The [InstanceSizeFlexibility.csv](./InstanceSizeFlexibility.csv) file maps each ARM SKU to its instance size flexibility (ISF) group and ratio. ISF lets a reservation apply across multiple SKUs in the same flexibility group; the ratio is the relative weight of each SKU within its group. It covers Virtual Machines, Redis Cache, and Dedicated Host, unioned across every physical region the ARM locations API reports (ISF groups are region-stable, but SKU availability is not, and new GPU and specialty SKUs often launch in only a handful of regions). Each group is normalized so its smallest SKU has a ratio of `1`; pass `-Raw` to publish the Catalogs API values verbatim instead. The API leaves ratios unnormalized — only 52 of its 211 groups start at `1`, which [Microsoft's own documentation calls out](https://learn.microsoft.com/azure/cost-management-billing/reservations/instance-size-flexibility#normalize-isf-ratios) (`BS Series` starts at `0.25`, `Ddsv5 Series` at `2`) alongside a normalization step. Both forms carry identical proportions within a group and differ by a per-group constant, and ratios are only ever meaningful within their group, so normalizing loses nothing. It is also the form the retired `isfratioblob.csv` published and the form the Optimization Engine assumes when it converts quantities into units of a group's smallest SKU. This data is updated weekly by the [Update Instance Size Flexibility](../../.github/workflows/opendata-instance-size-flexibility.yml) workflow, which queries the [Azure Reservations Catalogs API](https://learn.microsoft.com/azure/cost-management-billing/reservations/instance-size-flexibility#extract-instance-size-flexibility-ratios-using-azure-catalogs-api). Each run publishes exactly what the API returns, so records Microsoft retires from the catalog disappear from the file on the next update.

SKUs whose ratio is not a positive number are dropped. The API returns one such row today (`azure_redis_cache_isolated_i100` at `0`); a zero carries no flexibility information and consumers divide by `Ratio`, so publishing it would hand them a division by zero. Ratios are also parsed and written with the invariant culture, so a comma-decimal machine can't publish `"2,1"`.

This dataset replaces two deprecated static CSVs that were hosted on `ccmstorageprod.blob.core.windows.net` (`AutofitComboMeterData.csv` and `isfratioblob.csv` / `aka.ms/isf`), which Microsoft is retiring (no updates after 9 May 2026, removed 30 Aug 2026).

The file uses the canonical three-column Catalogs API schema: `InstanceSizeFlexibilityGroup`, `ArmSkuName`, `Ratio`. This is a 1:1 match for the deprecated `isfratioblob.csv`. `ArmSkuName` is unique across the whole file and is safe to use as a standalone join key; both the generator and a unit test enforce this. The deprecated `AutofitComboMeterData.csv` also carried Cost Management connector columns (`ResourceLocation`, meter IDs, composite key, normalized SKU) that are not part of the Catalogs API and aren't reproducible from it; consumers that relied on them (e.g. the Power BI model's join key) should join on `ArmSkuName` instead.

Block Blob storage also exposes ISF metadata in the Catalogs API, but it is intentionally excluded: its entries carry meter-style catalog names rather than real ARM SKU names, every ratio is `1`, and its groups are region-specific — which would duplicate `ArmSkuName` values and break the join-key guarantee above. Pass `-ReservedResourceType` explicitly to generate it if needed.

The Catalogs API is authenticated and requires the `Microsoft.Capacity/catalogs/read` permission, so this script must run with an active Azure context. Downstream tools consume the resulting public CSV and need no Azure credentials.

To update manually:

```powershell
Connect-AzAccount
./src/scripts/Update-InstanceSizeFlexibility.ps1
```

<br>

## 📏 Pricing units

<sup>
    📅 Updated: Aug 22, 2024<br>
    ➡️ Source: Cost Management team<br>
</sup>

The [PricingUnits.csv](./PricingUnits.csv) file contains the list of all unique `UnitOfMeasure` values. This data will need to be updated periodically.

Use the following query to update the data:

<!-- TODO: Merge with existing units -->

```kusto
let unabbrev = (regex: string, uom: string) { tolong(replace_string(replace_string(replace_string(replace_string(extract(regex, 1, uom), 'K', '000'), 'M', '000000'), 'B', '000000000'), 'T', '000000000000')) };
Meters
| where Provider != 'AWS'
| where IsMicrosoftInternalUseOnly != 'true'
| where ProductOwnershipSellingMotion != 'Marketplace'
| where isnotempty(UnitOfMeasure)
| where UnitOfMeasure !contains 'contact us'
| summarize AccountTypes = make_set(AccountType) by UnitOfMeasure
| extend AccountTypes = replace_string(arraystring(AccountTypes), 'EA, MCA', 'MCA, EA')
//
// Parse number-only values
| extend PricingBlockSize = unabbrev(@'^(\d+[KMBT]?)$', replace_string(UnitOfMeasure, ' ', ''))
| extend DistinctUnits = iff(isnotempty(PricingBlockSize), 'Units', '')
//
// Parse all other numbers
| extend PricingBlockSize = iff(isempty(PricingBlockSize), unabbrev(@'^ *(\d+[KMBT]?)[ /]', toupper(UnitOfMeasure)), PricingBlockSize)
//
// If no number, assume 1
| extend PricingBlockSize = iff(isempty(PricingBlockSize), 1, PricingBlockSize)
//
// Parse unit after number
| extend DistinctUnits = iff(isempty(DistinctUnits), replace_regex(extract(@'^ *\d+[KMBT]? *(.*) *$', 1, UnitOfMeasure), @'^/', 'Units/'), DistinctUnits)
//
// Parse unit when no number
| extend DistinctUnits = iff(isempty(DistinctUnits), extract(@'^ *([^\d]+) *$', 1, UnitOfMeasure), DistinctUnits)
//
// Replace non-english words
| extend DistinctUnits = replace_string(DistinctUnits, '小时', 'Hour')
| extend DistinctUnits = replace_string(DistinctUnits, '月', 'Month')
| extend DistinctUnits = replace_regex(DistinctUnits, @'[Hh]ora$', 'Hour')
| extend DistinctUnits = replace_regex(DistinctUnits, @'( |/)mes$', @'\1Month')
//
// Fix abbreviations
| extend DistinctUnits = replace_regex(DistinctUnits, @'( |/)?Hr(s )?', @'\1Hour\2')
| extend DistinctUnits = replace_regex(DistinctUnits, @'^Gb( ?/ ?Month)?$', @'GB\1')
//
// Clean up units per period
| extend DistinctUnits = iff(DistinctUnits matches regex '^[a-z]', strcat(toupper(substring(DistinctUnits, 0, 1)), substring(DistinctUnits, 1)), DistinctUnits)  // Capitalize first word
| extend DistinctUnits = replace_string(DistinctUnits, ' / ', '/')  // Don't space out the slash
| extend DistinctUnits = replace_regex(DistinctUnits, @'(App|Border|Call|Certificate|Connection|Day|Device|Domain|Hour|Key|Machine|Meter|Minute|Month|Node|Pack|Pipeline|Plan|Request|Resource|Second|Subscription|Unit|User|Website|Zone)(/.*)?$', @'\1s\2') // Always plural before slash
| extend DistinctUnits = replace_regex(DistinctUnits, @'/(Second|Minute|Hour|Day|Month)s$', @'/\1') // Always singular after slash
//
// More cleanup
| extend DistinctUnits = case(
    UnitOfMeasure == '10000s' and DistinctUnits == 'S', 'Transactions',
    DistinctUnits == '1,000s', 'Transactions in Thousands',
    DistinctUnits in ('API Calls', 'Print job'), 'Requests',
    DistinctUnits == 'Concurrent DVC', 'Configurations',
    DistinctUnits == 'CallingMinutes', 'Minutes',
    DistinctUnits == 'Key Use', 'Keys',
    DistinctUnits == 'Text', 'Messages',
    DistinctUnits == 'Unassigned', 'Units',
    DistinctUnits == 'VM', 'Virtual Machines',
    DistinctUnits in ('MAUS', 'MAUs'), 'Users/Month',
    DistinctUnits matches regex @'^(Annual|Daily|Hourly) ', replace_regex(replace_regex(replace_regex(replace_regex(DistinctUnits, @'^(Annual|Daily|Hourly) (.*)$', @'\2/\1'), @'/Annual$', '/Year'), @'/Daily$', '/Day'), @'/Hourly$', '/Hour'),
    DistinctUnits)
//
// Prefix cleanup
| extend DistinctUnits = replace_regex(DistinctUnits, @'^1 ', '')  // Remove duplicate quantity
| extend DistinctUnits = replace_regex(DistinctUnits, @'^[\s\pZ\pC]+', '')  // Remove leading spaces
| extend DistinctUnits = replace_regex(DistinctUnits, @'^(Per|Por) ', '')  // Remove starting "per"
| extend DistinctUnits = replace_regex(DistinctUnits, @'^(Activity|Border|Content|Core|Database|Hosted|Instance|Messaging|Named|Operation|Privacy Subject Rights|Relay|Reserved|Service|Virtual User) ', '')  // Trim extra adjectives
//
// Suffix cleanup
| extend DistinctUnits = replace_regex(DistinctUnits, @'[\s\pZ\pC]+$', '')  // Remove trailing spaces
| extend DistinctUnits = replace_regex(DistinctUnits, @' \(DU\)$', '')
| extend DistinctUnits = replace_regex(DistinctUnits, @'\(s\)$', 's')  // Always plural
//
| order by UnitOfMeasure asc
```

<br>

## 🗺️ Regions

<sup>
    📅 Updated: Aug 23, 2024<br>
    ➡️ Source: Commerce Platform Data Model team<br>
</sup>

<br>

The [Regions.csv](./Regions.csv) file contains the list of all unique `ResourceLocation` and `ResourceLocationNormalized` values. This data will need to be updated periodically as new regions are added.

Use the following query to update the data:

```kusto
let oldValues = externaldata(OriginalValue:string, RegionId:string, RegionName:string) [@"https://raw.githubusercontent.com/microsoft/finops-toolkit/dev/src/open-data/Regions.csv"] with (format="csv", ignoreFirstRecord=true);
let newValues = union cluster('<cluster>.kusto.windows.net').database('<shard>*').<table> | where ResourceType != 'Microsoft.Security/securityConnectors' | distinct ResourceLocation, ResourceLocationNormalized;
newValues | project OriginalValue = tolower(ResourceLocation)
| union (newValues | project OriginalValue = tolower(ResourceLocationNormalized))
| where isnotempty(OriginalValue) and OriginalValue !in ('null', 'true', 'false', 'test', 'unknown', 'zone1', 'zone 1')
| distinct OriginalValue
| where OriginalValue !in ((oldValues | distinct OriginalValue))
| union (oldValues)
| as reg
| extend regionWithoutLetter = extract(@'^([a-z ]+[1-2])[a-c]$', 1, OriginalValue)
| extend regionWithoutNumber = extract(@'^([a-z]+( [a-z]+)*)[1-3][a-c]?$', 1, OriginalValue)
| extend regionWithoutSpace = case(
    OriginalValue contains ' ', replace_string(OriginalValue, ' ', ''),
    OriginalValue == 'eastsu2', 'eastus2',
    OriginalValue == 'gbs', 'uksouth',
    OriginalValue == 'usa', 'usgovarizona',
    OriginalValue == 'usv', 'usgovvirginia',
    '')
// DEBUG: | where isempty(regionWithoutLetter) or regionWithoutLetter !in ((reg | distinct OriginalValue))
// DEBUG: | where isempty(regionWithoutNumber) or regionWithoutNumber !in ((reg | distinct OriginalValue))
| join kind=leftouter (reg) on $left.regionWithoutLetter == $right.OriginalValue
| join kind=leftouter (reg) on $left.regionWithoutNumber == $right.OriginalValue
| join kind=leftouter (reg) on $left.regionWithoutSpace == $right.OriginalValue
| extend RegionId = case(isnotempty(RegionId), RegionId, isnotempty(RegionId1), RegionId1, isnotempty(RegionId2), RegionId2, isnotempty(RegionId3), RegionId3, RegionId)
| extend RegionName = case(isnotempty(RegionName), RegionName, isnotempty(RegionName1), RegionName1, isnotempty(RegionName2), RegionName2, isnotempty(RegionName3), RegionName3, RegionName)
| project OriginalValue, RegionId, RegionName
| order by OriginalValue asc
```

After updating the list of available original values, other columns must be manually populated.

<br>

## 🗺️ Resource types

<sup>
    📅 Updated: Aug 24, 2024<br>
    ➡️ Source: Azure portal / Azure mobile app<br>
</sup>

<br>

The [ResourceTypes.csv](./ResourceTypes.csv) file contains data from the Azure portal. The Build-OpenData script generates the fie. After the file is generated, review the updates to ensure values are not removed.

If you find a resource type is missing, add it to [ResourceTypes.Overrides.csv](./ResourceTypes.Overrides.json). The override file supports overriding names and icons.

If you run into any issues with the script that gets the data, you can look at examples from the Azure mobile app repo @ https://aka.ms/azureapp/code.

<br>

## 🎛️ Services

<sup>
    📅 Updated: Aug 23, 2024<br>
    ➡️ Source: Cost Management team<br>
</sup>

<br>

The [Services.csv](./Services.csv) file contains the list of all unique `ConsumedService` and `ResourceType` values. This data will need to be updated periodically.

Use the following query to update the data:

```kusto
let oldValues = externaldata(ConsumedService:string, ResourceType:string, ServiceName:string, ServiceCategory:string, PublisherName:string, PublisherType:string, Environment:string, ServiceModel:string) [@"https://raw.githubusercontent.com/microsoft/finops-toolkit/dev/src/open-data/Services.csv"] with (format="csv", ignoreFirstRecord=true);
union cluster('<cluster>.kusto.windows.net').database('<shard>*').<table>
| where UsageDateDt > ago(120d)
| where isnotempty(ConsumedService) and isnotempty(InstanceName)
| where ConsumedService !startswith '/subscriptions/'
// TODO: Parse full resource type
| extend ParsedResourceType = tostring(extract(@'/providers/([^/]+/[^/]+)', 1, tolower(InstanceName)))
| extend ConsumedService = tolower(ConsumedService)
| extend ResourceType = iff(isempty(ParsedResourceType), tolower(ResourceType), ParsedResourceType)
| distinct ConsumedService, ResourceType
| where strcat(ConsumedService, ResourceType) !in ((oldValues | project CSRT = strcat(ConsumedService, ResourceType)))
| union (oldValues)
| order by ConsumedService asc, ResourceType asc
```

The **ServiceModel** column is manually applied using the following logic:

- Select the service model that best describes the level of effort required to maintain the service.
- If multiple service models apply, select the one with the highest requirements.
- Supporting services, like Defender for Cloud, are aligned to the service model of the service they are in support of.
- Use the service model declared by the service owner (for example, Microsoft), if documented on their website.

<br>
