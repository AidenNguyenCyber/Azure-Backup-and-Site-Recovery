# Test the recovery copy, then recover the website

[Back to the project](../README.md) · [Previous: ASR setup](02-asr-setup.md) · [Next: monitoring and cleanup](04-monitoring-and-cleanup.md)

I recovered the Contoso IIS website in West US 2 after stopping its source VM in East US. The recovered server returned HTTP 200, and its data file and web page contained the same marker I had written before the outage. I then opened the site from my workstation and committed the failover.

The sequence matters. I first ran an isolated test while the source stayed available, cleaned up that test, stopped the original VM, and performed the actual lab failover. I configured the recovery public endpoint after the failover. The later [prepared-failover review](05-prepared-failover-review.md) explains how I would move that network preparation ahead of the outage.

This page combines my December 10, 2026 run record with the repeatable procedure from the supplied recovery handout. The lab scenario and baseline commands were adapted from The Logical Read's AZ-104 Handout 2, *Test, Recover, and Monitor*, exercises 1–8. The workload was one Windows/IIS server. Stopping that VM simulated a workload outage; it did not reproduce an Azure regional outage.

## Know which copy you are checking

The Windows guest name remained `VM1`. I used the Azure region, NIC network, and original VM power state to tell the copies apart.

| Role | Region | VNet and WebSubnet | Role during the exercise |
|---|---|---|---|
| Original server | East US | `VNet-EastUS`, `10.10.1.0/24` | Source at `10.10.1.4`; remained running during the drill |
| Temporary test copy | West US 2 | `VNet-ASR-Test`, `10.30.1.0/24` | Isolated validation before stopping the source |
| Recovery server | West US 2 | `VNet-WestUS2`, `10.20.1.0/24` | Recovered server verified at `10.20.1.4` |

Before starting, open the replicated item for `VM1` in `rsv-asr-lab` and confirm **Protected**, **Healthy**, and an available processed recovery point. Keep the test VNet separate from both other VNets. Reuse the resources from [ASR setup](02-asr-setup.md); the test VM's resource group comes from its recovery configuration and is not necessarily the group that holds the test VNet.

## 1. Write data that can be recognized after recovery

I needed more than a working IIS default page. A timestamp in both a file and the page gave me a specific version to look for on the recovered disk.

On the original East US VM, use **Run command → RunPowerShellScript**. This is the lab's marker script, also saved as [New-RecoveryMarker.ps1](../scripts/New-RecoveryMarker.ps1). It replaces the sample IIS home page, and each execution produces a new marker. Record the value once and keep it for all comparisons in that run.

```powershell
$ErrorActionPreference = 'Stop'

New-Item 'C:\ASR-Lab' -ItemType Directory -Force | Out-Null
$marker = 'ASR-LAB-' + [DateTime]::UtcNow.ToString('yyyyMMdd-HHmmss')
$marker | Set-Content 'C:\ASR-Lab\ProductionData.txt' -Encoding UTF8

@"
<!doctype html><html><head><title>Contoso ASR Lab</title></head>
<body><h1>Contoso Corporate Website</h1>
<p>Server: $env:COMPUTERNAME</p><p>Recovery marker: $marker</p>
</body></html>
"@ | Set-Content 'C:\inetpub\wwwroot\iisstart.htm' -Encoding UTF8

Write-Output $marker
(Invoke-WebRequest 'http://localhost' -UseBasicParsing).StatusCode
```

My marker was **`ASR-LAB-20261210-180257`**, written at **18:02:57 UTC**. The recovery-point view showed a processed point at **12:07:21 PM Central**, or **18:07:21 UTC**, after that write. I compared those times before choosing a point for the drill.

A newer point is the selection checkpoint; recovering the exact marker is the validation. Waiting an arbitrary number of minutes does not establish either. The recovered marker demonstrates that this test write survived. It does not establish zero loss for every possible write near the outage.

## 2. Run the isolated test failover

In the vault, open **Replicated items → VM1 → Test failover**. Select **Latest processed** after checking that its timestamp is later than the marker. Choose **VNet-ASR-Test** and confirm `WebSubnet` where the portal exposes the subnet selection.

Monitor the test job, then open the VM it creates in West US 2. Identify the resource by its region, creation time, and NIC network instead of assuming a particular name suffix. The source stays online and replication continues during this drill. Microsoft describes the same test-and-cleanup sequence in its [Azure VM disaster recovery drill tutorial](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-tutorial-dr-drill).

![Test failover job with successful prerequisite, VM creation, preparation, and start stages](../images/07-successful-test-failover.webp)

*Recorded result: all four visible test-failover stages succeeded. The later job export reports a total duration of 146 seconds.*

### Give Run Command a working return path

The accompanying handout includes an explicit outbound-connectivity procedure for the test VM. Use it when the test subnet does not already have a suitable outbound path:

1. Open the test VM's NIC, then **IP configurations** and its primary IP configuration.
2. Associate a temporary **Standard, static IPv4** public IP, such as `pip-VM1-Test`, in West US 2 with a zone configuration compatible with the VM.
3. Associate the lab's `nsg-VM1-Test` with the test NIC and keep its default inbound rules. Inbound RDP or HTTP access is unnecessary for the original local validation procedure.
4. Confirm the VM is running and its agent is ready. If results do not return, check DNS and outbound HTTPS connectivity.

This procedure is part of the reusable guide; the retained test screenshot does not establish every supporting network resource that was created. Run Command uses the VM agent, and returning its results requires outbound access. A public IP is one possible lab method, rather than a universal Run Command prerequisite. See Microsoft's [Run Command requirements](https://learn.microsoft.com/en-us/azure/virtual-machines/windows/run-command).

### Check the service, file, page, and network

Run the following on the test VM. The final command is the original check for the test subnet.

```powershell
hostname
Get-Service W3SVC | Select-Object Name, Status
Get-Content 'C:\ASR-Lab\ProductionData.txt'

$response = Invoke-WebRequest 'http://localhost' -UseBasicParsing
$response.StatusCode
$response.Content

Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object IPAddress -like '10.30.1.*' |
    Select-Object InterfaceAlias, IPAddress
```

![Test VM Run Command output showing IIS running, the recovery marker, and HTTP 200](../images/09-test-iis-and-data-validation.webp)

*Recorded result: `VM1`, `W3SVC Running`, the expected data marker, HTTP `200`, and the same marker in the returned HTML. Although the script includes the `10.30.1.*` filter, the captured output does not show an IP address row. A repeat run should capture that row and the Azure NIC network separately.*

If the marker differs, check the point that was selected. Clean up the test, wait for an appropriate processed point, and repeat the drill. Do not overwrite the test copy with the expected marker; that would stop it from being a recovery check.

## 3. Finish the drill before the outage simulation

The vault displayed **Healthy** replication and **Cleanup test failover pending** after the test VM was created. That pending state called for the next workflow step.

![Healthy replication with test failover cleanup pending and a one-minute RPO reading](../images/08-test-cleanup-pending.webp)

*The one-minute RPO was a reading as of 12:08:54 PM Central / 18:08:54 UTC. It preceded the actual failover and is not a measurement of data loss at the later cutover.*

I selected **Cleanup test failover**, recorded the test result, and confirmed **Testing is complete**. The exported cleanup record is timestamped **18:28:04 UTC** and reports **Completed**, with a duration of **72 seconds**.

For a repeat run, confirm that the test VM is gone and the replicated item has no active test. Inspect the actual test VM resource group for manually created public IPs, NSGs, NICs, or disks. Remove resources used only by that temporary test when they are no longer needed. Keep the test VNet until the lab is finished. The prepared-network design uses deliberately reserved resources and has a different retention checklist in [the design review](05-prepared-failover-review.md).

## 4. Stop the source and select the recovery point

I stopped the original `VM1` through the Azure portal and waited for **Stopped (deallocated)**. It remained off while I recovered the West US 2 copy.

For a repeat run, refresh replication health, confirm test cleanup is complete, record the processed recovery-point time, and check the current RPO before stopping the source. Confirm the old website is unavailable after deallocation. This establishes which endpoint is no longer serving before testing the new one.

My actual failover used **Latest processed**. The selected crash-consistent point included the single replicated disk.

| Event on December 10, 2026 | Time in UTC | Why it mattered |
|---|---|---|
| Marker written | 18:02:57 | File and page version to recover |
| Selected actual recovery point | 18:37:23 | 34 minutes 26 seconds after the marker |
| Failover prerequisite stage started | 18:48:33 | Beginning of the captured failover stages |

The recovery-point timestamp displayed **12:37:23 PM Central** in the portal. Converting to UTC kept it comparable with the marker and Log Analytics records.

![Actual recovery-point selection showing a crash-consistent point at 12:37:23 PM and no application-consistent point](../images/14-production-recovery-point.png)

| Recovery-point choice | How to interpret it |
|---|---|
| Latest processed — used here | Starts from a point ASR has already processed; newer unprocessed changes may be absent |
| Latest | Processes data already received by ASR before selecting the recovery state; cannot recover writes that never reached ASR |
| Latest app-consistent | Selects an available application-consistent point, which can be older; the captured lab view had no such point |

These options are described in Microsoft's [Azure VM failover tutorial](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-tutorial-failover-failback). This lab's static IIS content and marker check do not establish transactional recovery behavior for a database.

Because the source was already deallocated, I left **Shut down machine before beginning failover** clear. The processed point was ready, so the job did not need to create a point by processing newer pending data.

![Actual failover job showing successful recovery stages](../images/10-production-failover.webp)

After the job succeeds, open the created recovery VM and confirm **West US 2 → VNet-WestUS2 → WebSubnet**. Keep the source stopped and complete application checks before committing.

## 5. Make the recovered website reachable

My recovered NIC was at **`10.20.1.4`** and initially had no associated NIC NSG. I configured a new West US 2 public IP and HTTP access on TCP 80 before testing from my workstation. This was a manual step after the failover job.

The original handout's recovery-network procedure was:

1. On the recovery NIC's primary IP configuration, associate a **Standard, static IPv4** public IP in West US 2, named `pip-VM1-WestUS2` in the example. Choose a compatible zone configuration. The East US public IP is not reused across regions.
2. Associate a recovery NSG, such as `nsg-VM1-WestUS2`, if an appropriate NSG is not already applied.
3. Check the effective inbound rules. The original lab rule was `Allow-HTTP`, TCP destination port `80`, source `Any`, destination `Any`, source ports `*`, action `Allow`, and priority `300` or another unused priority. RDP was not required.
4. Confirm the VM is running and its agent is ready, then run the validation below.

The later revision restricts HTTP to the workstation's public IPv4 `/32`, applies the NSG at the subnet, and preconfigures the public-IP mappings. Those changes are recorded separately in [prepared failover](05-prepared-failover-review.md); they are not presented as settings already used in this run.

```powershell
hostname
Get-Service W3SVC | Select-Object Name, Status
Get-Content 'C:\ASR-Lab\ProductionData.txt'

$response = Invoke-WebRequest 'http://localhost' -UseBasicParsing
$response.StatusCode
$response.Content

Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object IPAddress -like '10.20.1.*' |
    Select-Object InterfaceAlias, IPAddress
```

![Recovered production VM validation with the original marker, HTTP 200, and private IP 10.20.1.4](../images/11-recovered-production-validation.png)

*Recorded result: the recovered guest had IIS running, returned HTTP `200`, retained `ASR-LAB-20261210-180257` in both places, and reported the recovery-network private IP.*

I then browsed to `http://<recovery-public-IP>` from my workstation and saw the same Contoso page and marker. The Azure VM list showed the West US 2 instance running while the East US instance was deallocated. That external browser check is recorded in my lab notes; the local Run Command output above verifies the server side.

### Why both HTTP checks matter

The localhost request checks IIS inside the VM. The workstation request also exercises the public endpoint, network rules, and client path. If local HTTP succeeds while the browser fails, inspect the public-IP association, effective NSG rules, Windows firewall, and requested address before assuming the recovered application is broken. If both a subnet NSG and NIC NSG exist, both must allow the traffic. See [how Azure evaluates NSGs](https://learn.microsoft.com/en-us/azure/virtual-network/network-security-group-how-it-works).

## 6. Commit after validation

After checking the recovered data and external access, I selected **Commit**. The operation completed, leaving West US 2 as the active workload location.

Commit removes the earlier available recovery points for this failover, so **Change recovery point** must be considered before that decision. Commit also does not enable reverse replication by itself. Microsoft's [failover and reprotection procedure](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-tutorial-failover-failback) treats reprotection as a separate operation after commitment.

## What the job times establish

The original `ASRJobs` records show these completed operations:

| Operation | Log `TimeGenerated` in UTC | Recorded duration |
|---|---|---|
| Test failover | 18:14:33 | 146 seconds / 2 min 26 sec |
| Test failover cleanup | 18:28:04 | 72 seconds / 1 min 12 sec |
| Failover | 18:50:52 | 148 seconds / 2 min 28 sec |
| Commit | 20:40:49 | 40 seconds |

The timestamp column is the log record's `TimeGenerated`; the duration comes from `DurationMs`. A stage timestamp in the portal and the log record's timestamp are different fields. I used the recorded duration instead of subtracting unrelated displayed times.

**148 seconds measures the ASR failover job.** Public-endpoint setup and the workstation check happened afterward. An end-to-end outage measurement would also need the last successful client request before shutdown and the first successful client request after recovery. That interval was not captured, so this project does not claim a 148-second application RTO.

The [monitoring guide](04-monitoring-and-cleanup.md) retains the archive inspection, all five original KQL queries, and the job-history evidence.

## Optional continuation: reprotect and fail back

This extension was included in the handout; it is not a completed result of the recorded run. The documented run reached committed recovery in West US 2 and then moved toward lab teardown.

To continue a repeat lab:

1. Confirm failover is committed, East US is available, and the old East US VM remains stopped.
2. Select **Re-protect**. Review the direction **West US 2 → East US**, target group, `VNet-EastUS / WebSubnet`, and the cache account for the new replication source in West US 2. Record any new resources.
3. Wait for reverse initial replication to finish and for healthy protection with a processed point. Write a new identifiable marker on the active West US 2 server and select a point that includes it.
4. Fail back to East US. Request source shutdown and verify that the West US 2 source is stopped before using the recovered East US copy.
5. Check the service, exact marker, East US network, agent connectivity, and client endpoint. Repair any required lab endpoint association, then commit after validation.
6. If protection must continue, reprotect East US toward West US 2 again and verify it. Otherwise follow the [cleanup guide](04-monitoring-and-cleanup.md).

Microsoft's [Azure VM failback tutorial](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-tutorial-failback) covers the return direction. The second marker and the second client check are necessary for a useful failback exercise; a completed reprotection job alone would only establish replication setup.

## What I took from the exercise

The strongest check was finding the exact pre-outage marker through a client request while the original server was stopped. A healthy replication icon, a running VM, and a successful local request each answered part of the recovery question. I needed all of them, plus the client path and the completed job records, to describe what had actually recovered.

The main improvement was also clear: prepare and test the recovery endpoint before taking the source offline. That is the focus of the [next design review](05-prepared-failover-review.md).
