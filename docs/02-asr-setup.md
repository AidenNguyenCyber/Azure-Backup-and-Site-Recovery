# Build and replicate the Contoso web server

[Back to the project](../README.md) · [Backup foundations](01-backup-foundations.md) · [Test and recover](03-test-and-recover.md)

I deployed a small IIS site on `VM1` in East US, then configured Azure Site Recovery to replicate the VM to West US 2. The website gave me something concrete to test after recovery: the server name, an original-region label, and a creation timestamp stored on the replicated disk. The later recovery exercise added a data marker to the file and website.

This guide preserves the original setup and its recorded differences from the reusable handout. The source deployment reached **Healthy / Enabling protection** in the December 9 capture. The later readiness and recovery-point checks belong to the December 10 drill; I did not treat the initial green health label as proof that the VM was already ready to fail over.

## Environment and preparation

Use a lab subscription with permission to create VMs, storage, networks, a Recovery Services vault, diagnostic settings, and a Log Analytics workspace. Check that the intended Windows image and VM size can be deployed in both regions, including subscription quota. Record any substituted names or sizes consistently throughout the exercise. Microsoft maintains the [Azure-to-Azure support matrix](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-support-matrix) for supported configurations.

| Resource group | Region | Purpose |
|---|---|---|
| `az104-rg-asr-primary` | East US | Source VM, source VNet, replication cache |
| `az104-rg-asr-secondary` | West US 2 | Recovery Services vault, recovery VNet, recovered resources |
| `az104-rg-asr-test` | West US 2 | Isolated test VNet |
| `az104-rg-asr-monitor` | West US 2 | Diagnostic archive and Log Analytics workspace |

In a shared subscription, add the assigned suffix to every related resource name. Also record any resource groups created automatically by the replication wizard. That inventory is useful during cleanup because generated resources may sit outside the four groups above.

## 1. Create the source, recovery, and test networks

Create the four resource groups, then create these three virtual networks. Replace the default address space and subnet with the specified ranges.

| VNet | Resource group | Address space | `WebSubnet` |
|---|---|---|---|
| `VNet-EastUS` | `az104-rg-asr-primary` | `10.10.0.0/16` | `10.10.1.0/24` |
| `VNet-WestUS2` | `az104-rg-asr-secondary` | `10.20.0.0/16` | `10.20.1.0/24` |
| `VNet-ASR-Test` | `az104-rg-asr-test` | `10.30.0.0/16` | `10.30.1.0/24` |

The test VNet has no peering or route to the source VNet in this lab. It lets a test copy of the VM start without joining the production network, even though the guest can still report the computer name `VM1`. Actual failover uses `VNet-WestUS2`; selecting that network in the replication settings does not automatically select the test VNet for a drill.

For outbound connectivity, the reusable handout uses a Standard public IP explicitly attached to each running VM that needs it. Check the subnet configuration rather than relying on implicit outbound access. Microsoft documents a NIC-associated public IP, NAT Gateway, and other options in [Default outbound access](https://learn.microsoft.com/en-us/azure/virtual-network/ip-services/default-outbound-access). Attaching a public IP does not create an inbound NSG allow rule.

## 2. Deploy VM1

Create an Azure VM with the following settings. These distinguish the recorded deployment from choices supplied for a future repeat run.

| Setting | Recorded selection or repeat-run instruction |
|---|---|
| Resource group / region | `az104-rg-asr-primary` / East US |
| VM name | `VM1` |
| Image | Windows Server 2025 Datacenter: Azure Edition, x64 Gen2 |
| Security type | Standard |
| Availability option | No infrastructure redundancy required for this lab |
| VM size in the deployment review | `Standard_D2ls_v5` |
| Sizes suggested by the reusable handout | `Standard_B2ms`, or `Standard_D2s_v5` if needed |
| OS disk | Managed Standard SSD; no ephemeral OS disk |
| VNet / subnet | `VNet-EastUS` / `WebSubnet` |
| Public IPv4 address | `pip-VM1-EastUS`, Standard SKU, static |
| Public inbound ports during creation | None |
| Backup and Site Recovery during VM creation | Left off; Site Recovery is configured later |

Create your own local administrator credentials and keep them outside the repository. Review the deployment, create the VM, and confirm it is running. If the image or size is unavailable, check a supported replacement and record the change. The settings above describe this exercise's deployment choices, rather than a general production baseline.

The actual NIC showed private IP **`10.10.1.4`** and an attached NSG named **`VM1-nsg`**. The repeat handout offers `nsg-VM1-EastUS` as a fallback name if an NSG needs to be created; it is not the name shown in the recorded deployment.

### Allow the demonstration website

Open **VM1 → Networking → Network settings**, select the attached NSG, and add this inbound rule:

| Rule field | Value |
|---|---|
| Name / priority | `Allow-HTTP` / `300` |
| Source / source ports | Any / `*` |
| Destination / destination port | Any / `80` |
| Protocol / action | TCP / Allow |

The lab uses **Run command** for guest administration and does not require an inbound RDP rule. The TCP 80 rule exposes the sample HTTP site; HTTPS and a production identity or certificate design are outside this exercise.

## 3. Install IIS and verify the source page

In **VM1 → Operations → Run command → RunPowerShellScript**, run the script below. It installs IIS and replaces the disposable lab's default page. Keep the closing `"@` at the start of its line.

The same setup is available as [Install-ContosoIis.ps1](../scripts/Install-ContosoIis.ps1) for a repeat lab.

```powershell
$ErrorActionPreference = 'Stop'

Install-WindowsFeature -Name Web-Server -IncludeManagementTools

$page = @"
<!doctype html>
<html><head><title>Contoso ASR Lab</title></head>
<body>
<h1>Contoso Corporate Website</h1>
<p>Server: $env:COMPUTERNAME</p>
<p>Original deployment region: East US</p>
<p>Created (UTC): $([DateTime]::UtcNow.ToString('o'))</p>
</body></html>
"@

$page | Set-Content 'C:\inetpub\wwwroot\iisstart.htm' -Encoding UTF8
Start-Service W3SVC
Get-Service W3SVC
(Invoke-WebRequest 'http://localhost' -UseBasicParsing).StatusCode
```

Check that `W3SVC` is **Running** and the localhost request returns **200**. Then open the source public IP with `http://` in a browser. The original notes record the Contoso page at `40.117.248.191`, with `VM1`, the East US label, and creation timestamp `2026-12-09T22:42:00.5489332Z`. That address is historical lab context, not a live endpoint for this repository.

| Check | What it establishes |
|---|---|
| `W3SVC` running | The web publishing service started |
| Local HTTP 200 | IIS served a response inside the guest |
| Page reached through the VM's public IP | The client path reached the source web service |

The region label is part of the HTML file. It stays **East US** when that file is replicated and served after recovery, so it is not a live region lookup. Verify the recovered VM's Azure location and network separately.

If localhost works but a browser does not, check the current public IP association, effective NSG rules for TCP 80, and the Windows IIS firewall rule. Run command itself depends on the VM agent and its required connectivity; see [Run scripts in a Windows VM](https://learn.microsoft.com/en-us/azure/virtual-machines/windows/run-command).

## 4. Create the vault and storage destinations

Create **Recovery Services vault** `RSV-ASR-Lab` in `az104-rg-asr-secondary`, West US 2. Some portal captures display its name in lowercase. This is the vault that coordinates replication and recovery; the replica VM data resides on replica managed disks.

Create the following monitoring and storage resources:

| Resource | Group / region | Role in the lab |
|---|---|---|
| `asrcacheln1209` | Primary / East US | Intended source replication cache |
| `asrdiagln1209` | Monitoring / West US 2 | Archive for exported vault resource logs |
| `LAW-ASR-Lab` | Monitoring / West US 2 | Log Analytics workspace for queries |

For a repeat run, choose globally unique storage names with 3–24 lowercase letters and digits. The cache and archive serve different purposes: source disk changes pass through cache storage, while the archive receives diagnostic JSON. The cache belongs in the source VM's region, and the archive for this regional vault belongs in the vault's region. See [ASR storage requirements](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-support-matrix) and [diagnostic destinations](https://learn.microsoft.com/en-us/azure/azure-monitor/data-collection/diagnostic-settings).

Use Standard performance, general-purpose v2 (`StorageV2`), and LRS for both accounts. The handout keeps secure transfer required, TLS 1.2 or later, and anonymous blob access disabled. Public network access is permitted from all networks for this lab; requests still require storage authorization.

On the cache account, the lab clears blob soft delete, container soft delete, versioning, and point-in-time restore, and does not apply an immutability policy. These are cache settings; do not copy them onto a production backup/archive account without considering that account's purpose.

Create `LAW-ASR-Lab` with the default workspace pricing configuration used by the exercise. Querying it requires workspace access. Browsing archived blobs with Microsoft Entra authentication also requires a suitable storage data role; management access to the account alone is not a blob-data permission.

## 5. Save the two diagnostic settings used in the original run

I configured **two settings** on `RSV-ASR-Lab` under **Monitoring → Diagnostic settings**. Both sent their selected categories to `LAW-ASR-Lab` and archived them to `asrdiagln1209`. The category lists were split so the same category was not sent twice to the same destination.

![The vault lists ASR-Legacy and ASR-ResourceSpecific with the recorded destinations](../images/03-asr-diagnostic-settings.webp)

### ASR-ResourceSpecific

Choose **Resource specific** as the Log Analytics destination table mode, select only the following categories, and enable both destinations.

| Display label | Category identifier | Query table |
|---|---|---|
| Azure Site Recovery Jobs | `AzureSiteRecoveryJobs` | `ASRJobs` |
| Azure Site Recovery Replicated Item Details | `ASRReplicatedItems` | `ASRReplicatedItems` |

The jobs category and its table have different names. Also distinguish the resource-specific `ASRReplicatedItems` category from the legacy `AzureSiteRecoveryReplicatedItems` selection below.

### ASR-Legacy

Choose **Azure diagnostics** as the destination table mode and select these six categories:

| Display label | Category identifier |
|---|---|
| Azure Site Recovery Events | `AzureSiteRecoveryEvents` |
| Azure Site Recovery Replicated Items | `AzureSiteRecoveryReplicatedItems` |
| Azure Site Recovery Replication Stats | `AzureSiteRecoveryReplicationStats` |
| Azure Site Recovery Recovery Points | `AzureSiteRecoveryRecoveryPoints` |
| Azure Site Recovery Replication Data Upload Rate | `AzureSiteRecoveryReplicationDataUploadRate` |
| Azure Site Recovery Protected Disk Data Churn | `AzureSiteRecoveryProtectedDiskDataChurn` |

These categories use `AzureDiagnostics`. Open each saved setting to check the exact categories, mode, workspace, and archive account; the list screenshot confirms the two setting names and destinations, but its summary does not show every checkbox.

Leave **AllMetrics** clear for this ASR exercise. Microsoft states that the vault namespace's automatically collected metrics are for Azure Backup; ASR uses resource logs and its portal health/RPO views. Job records arrive after jobs complete, while `ASRReplicatedItems` receives a daily snapshot. Tables are created when records arrive, and some selected legacy categories may have no rows for this workload. An empty result alone is not a replication failure. These details are documented in the [ASR monitoring reference](https://learn.microsoft.com/en-us/azure/site-recovery/monitor-site-recovery-reference).

The later prepared-failover review proposes a different, single-setting design. That proposal is documented separately in [Prepared failover review](05-prepared-failover-review.md); it does not replace the two-setting configuration recorded here.

## 6. Enable replication for VM1

From `RSV-ASR-Lab`, open **Site Recovery** or **Enable Site Recovery**, then choose **Azure virtual machines → Enable replication**. Select East US, the assigned subscription, and `az104-rg-asr-primary`. Set disaster recovery between availability zones to **No**, then select `VM1`.

Review these settings before starting:

| Setting | Selection in the original notes |
|---|---|
| Recovery region / group | West US 2 / `az104-rg-asr-secondary` |
| Actual failover network / subnet | `VNet-WestUS2` / `WebSubnet` |
| Disk selection | Include the OS disk |
| Churn option / replica disk | Normal Churn / Standard SSD |
| Intended cache | `asrcacheln1209` in East US |
| Policy name | `24-hour-retention-policy` |
| Mobility service updates | Allow ASR to manage extension updates |
| Automation account shown | `RSV-ASR-L-59j-asr-automationaccount` |
| Replication group | Empty for this single-VM exercise |

Use **View/edit storage configuration** to inspect the cache on the `VM1` row. The wizard initially offered a newly generated account. My setup notes identify `asrcacheln1209` as the intended selection and leave the final selected cache name as an item to confirm; the diagnostic-settings screenshot does not establish which account replication used.

Inspect policy details to record actual recovery-point retention and the app-consistent frequency. A policy name alone is not a substitute for its settings. If the automation account appears as **(new)** with a validation message, use **Create** under that field and wait for the message to clear.

Review the source, destination, cache, network, and disk selections, then enable replication. Keep `VM1` running during initial synchronization and inspect **Monitoring → Site Recovery jobs** for progress. In the earlier jobs record, **Create replication policy** had succeeded while **Create a site** was still in progress. Initial replication creates replica disks; it does not immediately create a running recovery VM. Microsoft describes the configuration flow in [Enable replication for Azure VMs](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-how-to-enable-replication).

## 7. Check readiness before the drill

![VM1 listed as healthy while initial protection was still being enabled](../images/04-asr-enabling-protection.webp)

The December 9 capture lists `VM1` with **Healthy** replication, **Enabling protection**, and East US as the active location. It does not show a processed recovery-point timestamp or RPO.

Before continuing, open the replicated item's details and check all of the following:

- The source VM and IIS site are running.
- Initial replication has completed and the item is **Protected** with healthy replication.
- A recent processed recovery point exists and there are no blocking readiness errors.
- **Compute and Network** points to `az104-rg-asr-secondary`, `VNet-WestUS2`, and `WebSubnet`.
- The separate `VNet-ASR-Test` exists for the drill.
- The two diagnostic settings, selected cache, and any generated resource groups are recorded.

### The warning captured before recovery

![Replication readiness warning after VM1 was powered back on](../images/05-asr-readiness-warning.webp)

The later readiness screenshot shows error **153025**, explaining that `VM1` had been powered up after a shutdown and replication health would be recomputed. Its events also include **Cache storage account not reachable**. These are the messages present in the capture; they do not, by themselves, establish a specific storage-firewall or permissions root cause. Refresh the item, inspect the detailed event and its time, and verify cache reachability before using a recovery point.

![Processed crash-consistent recovery points with no application-consistent point available](../images/06-crash-consistent-recovery-points.webp)

The recovery-point capture later shows a latest crash-consistent point and five recent points roughly five minutes apart. **Latest app-consistent** is **Not available**. The drill must therefore describe the recovery point actually selected, rather than assume application consistency from the policy's name.

## Troubleshooting reference

| Symptom | Next useful check |
|---|---|
| Run command does not complete | VM running state, agent readiness, and explicit outbound connectivity |
| Local HTTP succeeds but browser access fails | HTTP URL, current public IP association, effective NSG TCP 80 rules, and guest firewall |
| Initial replication remains unhealthy | Exact health error and failed job stage, cache region/access, supported VM configuration, quota, and outbound HTTPS |
| Recovery point is missing | Initial synchronization status and recent replication errors |
| Log query has no records | Correct setting/category/table, completed jobs, ingestion time, and daily snapshot frequency |

The next guide follows the actual drill through the isolated test VM, test cleanup, source outage, real failover, application checks, and commit. Keep the source VM and replication configuration in place until that sequence is complete.

[Continue to test and recovery](03-test-and-recover.md).
