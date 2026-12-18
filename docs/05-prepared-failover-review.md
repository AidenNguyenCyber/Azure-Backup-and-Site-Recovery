# Prepare the endpoint before the next failover

[Back to the project](../README.md) · [Original recovery run](03-test-and-recover.md) · [Monitoring and cleanup](04-monitoring-and-cleanup.md)

The December 10 run recovered the IIS application and its data. It also exposed work that I had left until after the source was down: assigning the recovery public IP and making the HTTP path usable.

This page records the later design review and the changes I would verify in another lab run. **It is a proposed revision, not a second completed recovery exercise.** The original result still includes manual endpoint setup after failover. Automatic attachment of the reserved test and recovery IPs remains a separate validation goal.

## What changes in the revised procedure

| Area | Original run or handout | Proposed next-run design |
|---|---|---|
| Public endpoint | Configure the recovery endpoint after failover | Reserve distinct test and recovery IPs in advance and save both ASR mappings |
| Network security | Original guide permits HTTP from `Any` at a NIC NSG | Apply an NSG to each web subnet and permit HTTP from the workstation's current public IPv4 `/32` |
| Test validation | Check IIS and the marker locally on the test VM | Also browse to the reserved test IP and prove ASR attached it automatically |
| Actual failover | Validate after manual network setup | Verify the saved recovery endpoint works before commit, with no manual IP attachment |
| Diagnostics | Two settings: resource-specific tables plus legacy categories | An alternative single `ASR-Diagnostics` setting in Azure diagnostics table mode |
| Drill cleanup | Inspect manually added temporary resources | Retain the prepared test network, subnet NSG, and reserved IP for another drill |
| Final teardown | Remove protection and lab infrastructure | Explicitly inspect reserved IPs and subnet NSGs, including resources outside the four lab groups |

The network and logging changes are independent. A prepared public endpoint does not require changing the original working diagnostic layout.

## 1. Prepare three subnet security configurations

The VNets remain unpeered. Each contains a subnet named `WebSubnet`; its role determines which address range and NSG apply.

| Role | Region | VNet / WebSubnet range | Proposed subnet NSG | Public-IP resource |
|---|---|---|---|---|
| Source | East US | `VNet-EastUS` / `10.10.1.0/24` | `nsg-Web-EastUS` | `VM1-pip` |
| Test | West US 2 | `VNet-ASR-Test` / `10.30.1.0/24` | `nsg-Web-ASR-Test` | `pip-VM1-Test` |
| Actual recovery | West US 2 | `VNet-WestUS2` / `10.20.1.0/24` | `nsg-Web-WestUS2` | `pip-VM1-WestUS2` |

The revised handout calls the source public-IP resource `VM1-pip`; my original setup used `pip-VM1-EastUS`. Use the actual resource name when checking an existing deployment.

For this revised disposable lab, add `Allow-Lab-HTTP` to each subnet NSG with TCP destination port `80`, the workstation's public IPv4 address followed by `/32` as the source, and priority `1000`. Keep RDP closed. Verify that another higher-priority rule does not already permit broader HTTP access. If the workstation's public IP changes, update the three rules before interpreting a blocked request as a recovery problem.

The revised layout leaves the NIC NSG set to **None** and puts the rules on `WebSubnet`. A blank NIC NSG field therefore does not mean the VM is unfiltered. Inspect the subnet association and the NIC's effective security rules. If both NIC and subnet NSGs are retained, both layers must allow HTTP. This behavior is documented in [Azure NSG evaluation](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-group-how-it-works).

## 2. Reserve two target IPs and save both mappings

Create `pip-VM1-Test` and `pip-VM1-WestUS2` as separate **Standard, static IPv4** public IP resources in West US 2. Confirm subscription, region, and zone compatibility with the target VM configuration. Record their resource IDs and numeric addresses, and leave them free for the intended attachment.

Then open **rsv-asr-lab → Replicated items → VM1 → Network → Edit**:

1. Select `VNet-ASR-Test` for the test-failover network.
2. Open the primary NIC configuration and set the test VNet, `WebSubnet`, and `pip-VM1-Test` in the test fields.
3. Set `VNet-WestUS2`, its `WebSubnet`, and `pip-VM1-WestUS2` in the actual-failover fields.
4. Save the NIC settings and the overall network configuration.
5. Reopen the configuration and verify both mappings against the resource IDs recorded earlier.

Microsoft supports precreated networking resources in the test and failover NIC configuration. The resources must be compatible with the target; the portal filters incompatible selections. See [customizing the target VM's networking](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-customize-networking).

Reopening the saved values is useful because creating an IP resource alone does not attach it or associate it with a particular ASR operation. Two reserved addresses also let the test use its own endpoint while the actual recovery endpoint stays available.

## 3. Verify the prepared path during a drill

Use the original [marker and test-failover procedure](03-test-and-recover.md). Confirm replication is healthy and the processed point is newer than the marker before starting.

The revised drill has these completion checks:

| Check | Result to capture in a new run |
|---|---|
| Test NIC | Attached to `VNet-ASR-Test / WebSubnet` with a `10.30.1.x` address |
| Public-IP association | `pip-VM1-Test` attached automatically through the saved ASR configuration |
| Local application | IIS running, HTTP `200`, and the original marker in the file and HTML |
| Workstation request | Reserved test address returns the same marker from the permitted workstation |
| Original workload | East US VM and source site remain available throughout the drill |

If the IP is missing, retain the failure details, clean up the test, fix the saved mapping, and repeat. Manually attaching an IP can restore access, but it does not answer whether ASR used the prepared mapping.

Once validation is recorded, run **Cleanup test failover** and wait for the job to finish. Inspect the prepared resources afterward: the test VNet and subnet NSG should remain available, the reserved test address should be free for reuse, and the actual recovery address should still be available. Verify their existence and association state rather than assuming every resource survived cleanup. Microsoft's [drill tutorial](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-tutorial-dr-drill) covers cleanup of the test VM; the lab inventory determines which supporting resources are intentionally retained.

## 4. Use the same checks for actual failover

After a successful drill and cleanup, stop the East US source, confirm it is deallocated, and run the actual failover using an appropriate processed point. Expect `VNet-WestUS2 / WebSubnet`, a `10.20.1.x` private address, and automatic association of `pip-VM1-WestUS2`.

Check IIS, the exact marker, the public-IP association, and the workstation URL before committing. Keep the East US VM stopped. DNS remains unchanged in this design; a request to a reserved numeric public IP does not demonstrate automatic client redirection through a production hostname. Reverse replication still requires **Re-protect** after commitment. See [failover, commit, and reprotection](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-tutorial-failover-failback).

For timing, record client-request timestamps around the outage as well as the ASR job duration. The original failover job took **148 seconds**, while network setup and the browser check happened afterward. A new drill could measure those separate intervals instead of using one number for the entire recovery.

## 5. Match the KQL query to the diagnostic design

The original run's `ASRJobs` query was appropriate for its resource-specific setting. The later review describes a different collection layout; changing the query alone does not change where the vault writes its logs.

| Configuration | Destination and query consequence |
|---|---|
| Original `ASR-ResourceSpecific` | Jobs and item details available in `ASRJobs` and `ASRReplicatedItems` |
| Original `ASR-Legacy` | Six legacy categories sent to `AzureDiagnostics` |
| Proposed `ASR-Diagnostics` | Eight selected ASR categories, with **Azure diagnostics** table mode; query `AzureDiagnostics` for job results |

The [monitoring guide](04-monitoring-and-cleanup.md) keeps the original five queries and explains their observed output. The separate [AzureDiagnostics jobs query](../queries/06-azure-diagnostics-jobs-alternative.kql) belongs to the later design. Its central projection is:

```kusto
AzureDiagnostics
| where TimeGenerated > ago(24h)
| where ResourceProvider =~ "MICROSOFT.RECOVERYSERVICES"
| where Resource =~ "RSV-ASR-Lab"
| where Category == "AzureSiteRecoveryJobs"
| project TimeGenerated, OperationName, Resource, ResultType
| order by TimeGenerated desc
```

Use the actual vault name and selected workspace. For the December 10 run, a rolling `ago(24h)` filter eventually excludes the records; set both the query and time picker to the relevant retained interval. Check the table mode, selected categories, and ingestion status before treating an empty query as a failed recovery.

The proposed revised handout described eight queries covering discovery, category coverage, job results, counts, replication statistics, recovery points, and events. The supplied review preserves the job-results example above, rather than full text for all eight queries. The complete original five-query set remains the reproducible reference in this repository.

`ASRReplicatedItems` is the dedicated daily item snapshot table. `AzureSiteRecoveryReplicatedItems` is a different log category. Likewise, counts of raw diagnostic records are not automatically counts of distinct jobs. Microsoft documents the [ASR log categories and tables](https://learn.microsoft.com/en-us/azure/site-recovery/monitor-site-recovery-reference) and [Log Analytics configuration](https://learn.microsoft.com/en-us/azure/site-recovery/monitor-log-analytics).

## Other settings called out in the review

These are handout revisions to consider in a fresh environment. They do not change the recorded configuration of the original server.

| Setting | Original handout and later review |
|---|---|
| VM defaults | Original handout preferred `Standard_B2ms` and Standard security; the revision starts with `Standard_D2s_v5` and Trusted Launch when available. Verify supported capacity in both regions rather than treating a handout default as the deployed size. |
| Mobility-service updates | Original procedure used ASR-managed updates and an Automation account. The later short-lab revision selects manual management; ASR still installs the extension. A workload kept beyond the lab needs an ongoing update procedure. |
| Recovery policy | Verify 24-hour retention and an application-consistent snapshot frequency of `0` hours for the revised exercise. Zero disables that snapshot type; crash-consistent points can still exist. |
| Cache storage | Select the existing East US cache account explicitly and keep blob soft delete off for that ASR cache. The diagnostic archive in West US 2 has a separate purpose. |

## Keep drill cleanup separate from final teardown

After a drill, retain the prepared network resources needed for another attempt. At final teardown, save the evidence, finish active jobs, disable replication, and confirm the replicated item is gone before removing its supporting resources.

The original run had two diagnostic settings; remove those when decommissioning that environment. A fresh environment using this proposed design would instead remove `ASR-Diagnostics`. Continue with the vault and four lab-only resource groups described in [monitoring and cleanup](04-monitoring-and-cleanup.md), then inspect resources recorded outside those groups.

The review added these read-only Azure PowerShell inventory commands:

```powershell
Get-AzContext | Select-Object Subscription, Tenant

Get-AzPublicIpAddress |
    Select-Object Name, ResourceGroupName, Location, IpAddress,
        @{Name='AttachedTo';Expression={$_.IpConfiguration.Id}}

Get-AzNetworkSecurityGroup |
    Select-Object Name, ResourceGroupName, Location
```

A blank `AttachedTo` value identifies an unassociated address, not a deletion decision. Check its resource ID, owner, and purpose; it may be another workload's reserved standby endpoint. A name search containing only `ASR` can also miss `pip-VM1-Test`, so compare against the recorded inventory.

## The next result worth proving

The original exercise already established that the application and marker recovered and that the public site worked after endpoint setup. The next useful proof would be a fresh drill followed by a lab failover where both reserved IPs attach through the saved ASR settings and the permitted workstation reaches the correct marker without manual attachment. Reviewing this design is useful study work; that additional result requires another execution.
