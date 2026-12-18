# Monitoring the recovery and cleaning up the lab

[Back to the project](../README.md) · [Test and recover](03-test-and-recover.md) · [Prepared failover review](05-prepared-failover-review.md)

I used the vault's job views while recovery was running, then checked the exported records in Log Analytics. That gave me a record of the test failover, test cleanup, actual failover, and commit. I also located the archived JSON in the diagnostic storage account.

This page keeps the monitoring configuration used in the December 10 run. The later review proposes a different table mode; its query is included separately so I can choose the right one when repeating the lab.

## 1. Follow the logs from the vault to the destinations

The Contoso vault was `RSV-ASR-Lab`, and its workspace was `LAW-ASR-Lab`. I configured two diagnostic settings. Each also sent its selected categories to the diagnostic storage account in West US 2.

| Setting used in the run | Selected categories | Log Analytics table mode and tables |
|---|---|---|
| `ASR-ResourceSpecific` | `AzureSiteRecoveryJobs` and `ASRReplicatedItems` | Resource specific: `ASRJobs` and `ASRReplicatedItems` |
| `ASR-Legacy` | The six categories listed below | Azure diagnostics: `AzureDiagnostics` |

![The two saved diagnostic settings on the ASR vault](../images/03-asr-diagnostic-settings.webp)

The six selections in `ASR-Legacy` were:

- `AzureSiteRecoveryEvents`
- `AzureSiteRecoveryReplicatedItems`
- `AzureSiteRecoveryReplicationStats`
- `AzureSiteRecoveryRecoveryPoints`
- `AzureSiteRecoveryReplicationDataUploadRate`
- `AzureSiteRecoveryProtectedDiskDataChurn`

The names matter here. `AzureSiteRecoveryJobs` is the diagnostic category; `ASRJobs` is the dedicated query table. `ASRReplicatedItems` is the dedicated item-details category and table. `AzureSiteRecoveryReplicatedItems` is a separate legacy category. I kept the category selections separate between the two settings so the same category was not deliberately sent twice to the same destination. Microsoft's [supported vault log categories](https://learn.microsoft.com/en-us/azure/azure-monitor/reference/supported-logs/microsoft-recoveryservices-vaults-logs) provide the category-to-table mapping.

The cache account has a different job. It stages replicated disk changes in the source region. I inspected the **diagnostic archive account**, `asrdiagln1209`, for exported logs; I did not use the cache account as a log destination.

`AllMetrics` was left clear. The automatically collected metrics in this vault namespace belong to Azure Backup; ASR monitoring in this lab used resource logs and the replicated item's health and RPO views. See the [ASR monitoring data reference](https://learn.microsoft.com/en-us/azure/site-recovery/monitor-site-recovery-reference).

## 2. Inspect the archived JSON

In the diagnostic account, open **Data storage → Containers** and find a generated `insights-logs-…` container. Follow the resource-ID and date folders to a `PT1H.json` blob. The container and properties depend on the selected log category.

In my run, I found an archive for December 10 at 18:00 UTC. The date portion of its path was:

```text
y=2026/m=12/d=10/h=18/m=00/PT1H.json
```

Open or download the blob and inspect a record's timestamp, category, resource ID, and job or event properties. Match those values to the vault and operation being investigated. The folder identifies the archive interval; it is not the duration of the recovery job.

For a repeat run, if the container is missing, check the saved diagnostic setting, generate an ASR operation, and allow for export. Creating an empty container manually does not make the vault send logs. If browsing the blob returns an authorization error, check access to blob data as well as access to the storage account's management settings.

The workspace and storage account are two destinations selected on the vault. The workspace is not populated by opening or uploading the archive blob. [Azure Monitor diagnostic settings](https://learn.microsoft.com/en-us/azure/azure-monitor/data-collection/diagnostic-settings) control the resource's exports.

## 3. Run the original five queries

Open **LAW-ASR-Lab → Logs**, switch to **KQL mode**, and confirm the query scope. In my portal session, I turned off Agent mode before using the query editor. Use the actual vault name if a repeat deployment has a student suffix.

Run each query separately. These files preserve the original five query purposes in reusable form; they were checked against the documented schemas while preparing this repository. They were not rerun against a live Azure workspace during documentation. The recorded result for the December 10 jobs is shown below; the additional queries remain useful study references.

The examples use rolling windows. To examine the original run later, replace the `ago(...)` filter with a fixed interval that covers December 10, 2026 UTC, and set the portal time picker to include it. For example:

```kusto
| where TimeGenerated >= datetime(2026-12-10T00:00:00Z)
    and TimeGenerated < datetime(2026-12-11T00:00:00Z)
```

Historical results also depend on the workspace's retention. A correctly written query cannot retrieve data that is no longer retained.

### Query 1: recent ASR jobs

File: [01-recent-asr-jobs.kql](../queries/01-recent-asr-jobs.kql)

```kusto
ASRJobs
| where TimeGenerated > ago(24h)
| where VaultName =~ "RSV-ASR-Lab"
| project TimeGenerated, OperationName, Status,
          ReplicatedItemFriendlyName, DurationMs
| order by TimeGenerated desc
| take 50
```

This was the main query I used to trace the recovery. The exported record contained these four completed operations:

| Operation | `TimeGenerated`, December 10 UTC | Status | `DurationMs` converted to seconds | Minutes and seconds |
|---|---|---|---:|---|
| Test failover | 18:14:33 | Completed | 146 | 2 min 26 sec |
| Test failover cleanup | 18:28:04 | Completed | 72 | 1 min 12 sec |
| Failover | 18:50:52 | Completed | 148 | 2 min 28 sec |
| Commit | 20:40:49 | Completed | 40 | 40 sec |

![Log Analytics records for the recovery operations](../images/12-asr-job-history.webp)

`TimeGenerated` is the log timestamp. It is not a substitute for the job's `StartTime` or `EndTime`. `DurationMs` records the ASR job duration. The **148-second failover job** ended before I finished configuring and checking the public endpoint, so it does not measure total client downtime. The service, marker, network, and browser checks are described in [Test and recover](03-test-and-recover.md).

Microsoft documents the job fields and completion-time export behavior in the [ASRJobs schema](https://learn.microsoft.com/en-us/azure/azure-monitor/reference/tables/asrjobs). A failed job can also produce a record; the presence of a row alone does not mean success.

### Query 2: job durations in minutes

File: [02-asr-job-durations.kql](../queries/02-asr-job-durations.kql)

```kusto
ASRJobs
| where TimeGenerated > ago(24h)
| where VaultName =~ "RSV-ASR-Lab"
| extend DurationMinutes = round(todouble(DurationMs) / 60000.0, 2)
| project TimeGenerated, OperationName, Status, DurationMinutes
| order by TimeGenerated desc
```

The conversion makes individual jobs easier to compare. Keep `Status` visible so a short failed operation is not mistaken for a fast successful recovery.

### Query 3: count records by operation and result

File: [03-asr-operation-results.kql](../queries/03-asr-operation-results.kql)

```kusto
ASRJobs
| where TimeGenerated > ago(24h)
| where VaultName =~ "RSV-ASR-Lab"
| summarize Jobs = count() by OperationName, Status
| order by Jobs desc
| render barchart
```

This keeps the original lab query. `count()` counts rows, so `Jobs` is a convenient label rather than a guarantee of distinct jobs in every export configuration. When a report needs one result per job, insert `| summarize arg_max(TimeGenerated, *) by JobUniqueId` after the filters and before the count. That retains the latest record for each job while allowing separate retry jobs to remain separate. Microsoft's [ASRJobs query example](https://learn.microsoft.com/en-us/azure/azure-monitor/reference/queries/asrjobs) uses this job-ID approach.

### Query 4: latest available replicated-item snapshot

File: [04-latest-replicated-item-snapshot.kql](../queries/04-latest-replicated-item-snapshot.kql)

```kusto
ASRReplicatedItems
| where TimeGenerated > ago(7d)
| where VaultName =~ "RSV-ASR-Lab"
| summarize arg_max(TimeGenerated, *) by ReplicatedItemUniqueId
| project TimeGenerated, ReplicatedItemFriendlyName,
          ActiveLocation, ReplicationStatus, FailoverReadiness,
          IRProgressPercentage
```

Read the timestamp before interpreting the state. This table is populated daily, so its latest row can describe the VM before a failover that has already finished. A new short-lived lab might not have a row yet. Use the vault's item and job views to establish the current recovery state. The fields and daily frequency are documented in the [ASRReplicatedItems schema](https://learn.microsoft.com/en-us/azure/azure-monitor/reference/tables/asrreplicateditems).

### Query 5: legacy category activity

File: [05-legacy-category-activity.kql](../queries/05-legacy-category-activity.kql)

```kusto
AzureDiagnostics
| where TimeGenerated > ago(24h)
| where ResourceProvider =~ "MICROSOFT.RECOVERYSERVICES"
| where Resource =~ "RSV-ASR-Lab"
| where Category startswith "AzureSiteRecovery"
| summarize Records = count() by Category
| order by Records desc
```

This query shows which of the legacy categories produced records during the window. It does not require all six to appear. Category selection, the operations performed, export timing, and the replication scenario affect what is available. This is a record count, not a count of unique recovery jobs.

## 4. Match an alternate query to the later design

The [prepared failover review](05-prepared-failover-review.md) proposes one setting named `ASR-Diagnostics` with Azure diagnostics mode. That is a change from the two settings used above. It does not make the original `ASRJobs` query wrong for the original deployment.

For that alternate setup, use [06-azure-diagnostics-jobs-alternative.kql](../queries/06-azure-diagnostics-jobs-alternative.kql):

```kusto
AzureDiagnostics
| where TimeGenerated > ago(24h)
| where ResourceProvider =~ "MICROSOFT.RECOVERYSERVICES"
| where Resource =~ "RSV-ASR-Lab"
| where Category == "AzureSiteRecoveryJobs"
| project TimeGenerated, OperationName, Resource, ResultType
| order by TimeGenerated desc
```

Here the result column is `ResultType`, whereas the resource-specific query uses `Status`. This alternate is a reference for the proposed repeat run, not evidence that I migrated the December 10 logs or performed another recovery. Microsoft's [AzureDiagnostics examples for Site Recovery](https://learn.microsoft.com/en-us/azure/site-recovery/monitor-log-analytics#query-site-recovery-jobs) show the corresponding legacy fields.

### When a query is empty or a table is unresolved

| Symptom | What I would check next |
|---|---|
| `ASRJobs` is unresolved | Confirm the workspace, resource-specific routing, selected job category, and whether a completed job has produced the first record. |
| The table exists but no rows match | Check the vault name, both time filters, retention, and ingestion timing. |
| Item details show an older active location | Check `TimeGenerated`; the dedicated item table is a daily snapshot. |
| AzureDiagnostics has some categories but no job rows | Check whether jobs are routed to `ASRJobs` instead. |
| A legacy category never appears | Confirm it is selected and relevant to the activity performed; do not change working replication merely to force a row. |
| An operation is still running | Use the vault's live Site Recovery jobs view while waiting for the final exported record. |

## 5. Finish recovery operations before removing protection

My final vault capture shows no remaining replicated items. The full decommissioning procedure below also checks the VMs, storage, networking, and monitoring resources; the empty replicated-items list by itself does not establish that every resource was deleted.

![The lab vault after replicated items were removed](../images/13-replication-cleanup.webp)

These steps apply to the **Contoso ASR deployment**. Its vault was used for Site Recovery and did not have Azure Backup configured. The separate Lab 10 backup vault has backup items and retention behavior that must be handled through the appropriate Backup workflow.

Before teardown, save the marker, screenshots, job results, and any archived records needed for study. Deleting the lab removes the workload and its data.

1. Open **RSV-ASR-Lab → Site Recovery jobs** and let active failover, commit, re-protect, or cleanup jobs finish.
2. If a test is active, select **Cleanup test failover**, record the result, mark testing complete, and wait for success.
3. If the required failover is awaiting commit, finish application and client validation before committing. Record the currently active VM and region.
4. Resolve a failed operation using its reported error before continuing with normal removal.

The [recovery workflow](03-test-and-recover.md) explains test cleanup and commit. Re-protect and failback are optional extensions, not part of the demonstrated run.

## 6. Disable replication and remove the vault

Open **RSV-ASR-Lab → Replicated items**, select the lab item for VM1, and choose **Disable replication**. Use the standard Azure-to-Azure operation and wait for it to succeed. Refresh until the item disappears. If there are other lab-owned items, handle each through the same normal workflow.

Confirm removal before deleting cache storage or replica resources. Disabling replication does not replace deleting the original and recovered VMs or their remaining resources. If a source VM is retained for another purpose, the Site Recovery extension can also require separate removal; Microsoft's [Azure-to-Azure cleanup instructions](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-quickstart#clean-up-resources) describe that behavior.

Next, open the vault's **Monitoring → Diagnostic settings**. Delete `ASR-ResourceSpecific` and `ASR-Legacy`, then verify they are gone. In a repeat run that actually uses the later single-setting design, remove its `ASR-Diagnostics` setting instead. Previously exported records remain in their destinations until those destinations or their retained data are removed.

Return to the vault overview and select **Delete**. Review its dependency check. If a dependency remains, identify the specific lab-owned item before removing it. This workflow does not require weakening backup soft-delete settings, removing unrelated policies, or force-purging a vault. Follow the normal [Site Recovery vault deletion process](https://learn.microsoft.com/en-us/azure/site-recovery/delete-vault).

## 7. Delete the lab groups and account for leftovers

Inspect each resource group before deleting it. Use the actual student-suffixed names if they differ from this record. Remove a group only when all of its contents belong to this disposable lab.

| Resource group | Resources to account for |
|---|---|
| `az104-rg-asr-test` | Test VNet and any test resources actually created in this group |
| `az104-rg-asr-secondary` | Recovery VNet, recovered VM, NICs, disks, public IP, and NSG |
| `az104-rg-asr-primary` | Original VM, source VNet, disks, public IP, NSG, and cache account |
| `az104-rg-asr-monitor` | Log Analytics workspace and diagnostic archive account |

Use **Delete resource group**, enter the exact name, and wait for completion. The test VM's actual group depends on the recovery settings; do not assume the temporary VM was placed in `az104-rg-asr-test` just because its VNet was there.

Then check **All resources** in the selected subscription against the names and groups recorded during setup. Include any automatically created `…-asr` group, test resources in a different group, the ASR Automation account, and any reverse-replication cache created in an optional extension. Do not remove a shared Automation account, workspace, or `NetworkWatcherRG` simply because it appeared during the exercise.

The later prepared design adds two reserved public IPs and subnet NSGs. After a drill, those are retained for the next drill or actual failover. At final teardown, check them explicitly. An unassociated IP can be intentional standby infrastructure for another workload.

### Read-only Azure PowerShell checks

Open Cloud Shell in PowerShell mode. Set the actual lab subscription ID and group names before running this reference. The context check stops if the placeholder has not been replaced. The commands list resources; they do not delete them.

```powershell
$ErrorActionPreference = 'Stop'
$labSubscriptionId = 'REPLACE-WITH-YOUR-LAB-SUBSCRIPTION-ID'
if ($labSubscriptionId -eq 'REPLACE-WITH-YOUR-LAB-SUBSCRIPTION-ID') {
    throw 'Set the lab subscription ID before checking resources.'
}
Set-AzContext -SubscriptionId $labSubscriptionId | Out-Null
Get-AzContext | Select-Object Subscription, Tenant

$labGroups = @(
    'az104-rg-asr-test'
    'az104-rg-asr-secondary'
    'az104-rg-asr-primary'
    'az104-rg-asr-monitor'
)

Get-AzResourceGroup |
    Where-Object ResourceGroupName -in $labGroups |
    Select-Object ResourceGroupName, Location

Get-AzResource |
    Where-Object ResourceGroupName -in $labGroups |
    Select-Object Name, ResourceType, ResourceGroupName

Get-AzDisk |
    Where-Object DiskState -eq 'Unattached' |
    Select-Object Name, ResourceGroupName, Location, DiskSizeGB

Get-AzPublicIpAddress |
    Select-Object Name, ResourceGroupName, Location, IpAddress,
        @{Name='AttachedTo';Expression={$_.IpConfiguration.Id}}

Get-AzNetworkSecurityGroup |
    Select-Object Name, ResourceGroupName, Location
```

No rows for the four groups means those names are absent from the selected subscription at the time of the check. It does not find lab resources created elsewhere. The disk, IP, and NSG checks deliberately cover the subscription, so confirm ownership from the resource ID, group, and setup record before considering any leftover for deletion.

Stopping a VM is not complete cleanup: disks and other retained resources can remain. Cost reporting can also lag behind deletion. Keep the resource inventory and deletion results as the immediate cleanup record.

## What I would check on the next run

- Save job IDs and exported query results alongside the screenshots so the same operation is easy to correlate across the vault, workspace, and archive.
- Record the last successful client request before shutdown and the first after recovery if I want to measure client downtime.
- Capture the final group and resource inventory after teardown, in addition to the empty replicated-items page.
- Keep the chosen diagnostic table mode in the setup notes so the next query starts with the correct table and fields.

These checks extend the evidence from this run. They do not change the recorded result: the four recovery operations completed, the recovered application and marker were verified, and the final capture showed the replicated item removed.
