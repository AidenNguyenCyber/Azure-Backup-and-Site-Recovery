# Azure Backup and Site Recovery

![Azure Backup and Site Recovery — elephant observatory banner](assets/azure-backup-and-site-recovery-elephant-banner.png)

I recovered a Windows Server IIS website from East US to West US 2 with Azure Site Recovery. After stopping the source VM, I checked the recovered server, configured its public endpoint, and opened the site from my workstation. The file on disk and the web page both contained the same marker I had written before the outage.

This project brings together my Azure Backup foundation lab and the longer Contoso recovery exercise. The guides include the setup, commands, screenshots, troubleshooting, monitoring queries, and cleanup steps so I can repeat the work and explain the decisions behind it.

## Recorded results

| Work | Result recorded in the lab |
|---|---|
| Azure Backup foundation | Configured VM protection and started an on-demand backup. The captured job shows a completed snapshot and a transfer to the vault still in progress. |
| Initial replication exercise | Enabled replication for `az104-10-vm0`. Its capture shows **Healthy / Enabling protection**. |
| Contoso recovery setup | Deployed the IIS workload, created separate source, test, and recovery networks, configured diagnostics, and enabled replication. |
| Isolated recovery drill | Test failover completed; IIS was running, local HTTP returned **200**, and the original file and page marker were present. Test cleanup completed afterward. |
| Recovery after a simulated outage | Stopped the East US VM, failed over to West US 2, configured the new public endpoint, and verified the site from my workstation. The recovered private IP was **10.20.1.4**. |
| Recovery commit and monitoring | Committed the failover and queried the completed test, cleanup, failover, and commit jobs in Log Analytics. |
| Replication cleanup | The final vault capture shows **No replicated items found**. The guide also preserves the remaining resource inventory and deletion procedure. |

The first two rows belong to the introductory `az104-10-vm0` deployment. The completed website recovery belongs to the separate `VM1` deployment below. I did not use the introductory backup to restore the Contoso VM, and its in-progress capture does not establish a completed backup or restore.

## Read the project

| Guide | What it covers |
|---|---|
| [1. Backup foundations](docs/01-backup-foundations.md) | VM and vault deployment, retention settings, a backup policy, an on-demand job, diagnostics, and introductory regional replication. |
| [2. Prepare the ASR workload](docs/02-asr-setup.md) | All nine setup exercises: networks, IIS, vault, cache, monitoring, replication, and readiness checks. |
| [3. Test and recover the website](docs/03-test-and-recover.md) | The original drill and failover sequence, marker verification, manual endpoint configuration, commit, and the optional failback procedure. |
| [4. Monitor and clean up](docs/04-monitoring-and-cleanup.md) | The observed job results, five original query purposes, storage archives, diagnostics troubleshooting, and the full teardown procedure. |
| [5. Prepare a better next drill](docs/05-prepared-failover-review.md) | The later design review: reserve public IPs, prepare subnet security, verify ASR network assignments, and use queries that match the selected log format. |

For a quick review, start with the results below and the [recovery walkthrough](docs/03-test-and-recover.md). For a repeat lab, follow the numbered guides and use the actual names from your own subscription.

## Contoso environment

The workload was a single Windows Server 2025 Datacenter: Azure Edition VM with IIS and one replicated OS disk. The observed source size was `Standard_D2ls_v5`. The vault was `RSV-ASR-Lab` in West US 2.

| Role | Azure network | WebSubnet | Workload identity |
|---|---|---|---|
| Source — East US | `VNet-EastUS` | `10.10.1.0/24` | VM1 at `10.10.1.4` |
| Isolated test — West US 2 | `VNet-ASR-Test` | `10.30.1.0/24` | Temporary test copy; the original source stayed available |
| Actual recovery — West US 2 | `VNet-WestUS2` | `10.20.1.0/24` | Recovered VM1 at `10.20.1.4` |

```mermaid
flowchart TD
    S["VM1 in East US"] --> C["Replication cache in East US"]
    C --> D["Replica disks in West US 2"]
    V["RSV-ASR-Lab"] -. "Coordinates recovery" .-> D
    D -->|Test failover| T["VNet-ASR-Test: 10.30.1.0/24"]
    D -->|Actual failover| R["VNet-WestUS2: 10.20.1.0/24"]
```

The diagram shows the recovery path; the arrows are not VNet peering links. The vault coordinates the operations, while replica managed disks hold the replicated workload. The setup guide records the intended cache account and the final-selection check that remained in my original setup notes.

## Recovery evidence

I wrote `ASR-LAB-20261210-180257` to `C:\ASR-Lab\ProductionData.txt` and to the IIS home page before testing recovery. On the recovered production VM, the checks showed:

- `W3SVC` running.
- HTTP **200** from `localhost`.
- The exact original marker in both the saved file and the HTML.
- Private address **10.20.1.4** on the recovery network.

![Recovered production VM showing the original marker, IIS running, HTTP 200, and 10.20.1.4](images/11-recovered-production-validation.png)

I then checked the new public IP from my workstation while the original East US VM remained deallocated. The guest hostname stayed `VM1`, so I used the Azure location, network, and source power state to identify which copy was serving the site.

The selected actual-failover point was crash-consistent and covered the single replicated disk. The recovery-point capture showed no application-consistent point. Recovering this static IIS page and its marker demonstrates this workload's recovery; it does not establish database transaction consistency or a measured zero-data-loss cutover.

### What the job durations mean

| Completed operation | Duration recorded by ASR |
|---|---:|
| Test failover | 146 seconds |
| Test failover cleanup | 72 seconds |
| Failover | 148 seconds |
| Commit | 40 seconds |

[View the original job history](images/12-asr-job-history.webp). These values come from `DurationMs` in the captured `ASRJobs` results.

**148 seconds was the ASR failover job duration.** Public-IP configuration, HTTP access checks, and workstation validation happened afterward. I did not capture the continuous client requests needed to calculate end-to-end downtime. The one-minute RPO displayed during the drill was an earlier portal reading, separate from the later cutover.

## What I learned from the recovery

The recovery VM still needed a usable client path after it booted. I added the West US 2 public IP and checked HTTP access before committing. That experience led to the [prepared-failover review](docs/05-prepared-failover-review.md): create the recovery networking in advance, save the test and actual-failover assignments, then verify that ASR attaches them automatically in a fresh run.

I also kept the original diagnostic configuration intact in the write-up. My run used `ASR-ResourceSpecific` for dedicated tables and `ASR-Legacy` for the six legacy categories. A later handout proposed one setting using `AzureDiagnostics`. Those configurations need different queries, and changing the documentation alone does not mean I reran the lab with the revised design.

## Reusable commands

| File or folder | Purpose and execution context |
|---|---|
| [Install-ContosoIis.ps1](scripts/Install-ContosoIis.ps1) | Original setup commands, formatted as a reusable script. Run on the disposable source Windows VM through Run Command or an elevated PowerShell session. Installs IIS and replaces the sample home page. |
| [New-RecoveryMarker.ps1](scripts/New-RecoveryMarker.ps1) | Original marker commands. Run on the source before the drill; each run replaces the marker file and sample page with a new timestamp. Keep the recorded value for comparison. |
| [Test-RecoveredWorkload.ps1](scripts/Test-RecoveredWorkload.ps1) | Added read-only helper combining the manual service, HTTP, marker, and subnet checks. Requires the expected marker and subnet prefix; it does not change the workload. |
| [queries](queries) | Five queries from the original monitoring workflow and a separate jobs query for the later `AzureDiagnostics` design. The monitoring guide explains the table modes and time filters. |

Example for a local PowerShell session on the recovered VM, after saving the helper there:

```powershell
.\Test-RecoveredWorkload.ps1 `
    -ExpectedMarker 'ASR-LAB-20261210-180257' `
    -ExpectedIPv4Prefix '10.20.1.'
```

Use the marker from your own run. Use `10.30.1.` for the test subnet. For portal Run Command, the [recovery guide](docs/03-test-and-recover.md) includes the original validation block without parameters. Local checks still need the separate portal region/source-state check and an external browser request.

The screenshots record the original lab execution. The extracted scripts and added helper were reviewed while preparing this repository; they were not rerun against Azure during documentation, and the new helper has not been runtime-tested.

## Source notes and scope

All seven written records are covered: the AZ-104 data-protection lab, my two ASR run records, the three reusable ASR handouts, and the later prepared-failover review. Repeated instructions are consolidated into the five guides. The lab scenario and commands build on Microsoft AZ-104 Lab 10 and The Logical Read's ASR handouts; the recorded results come from my December 9–10, 2026 lab work.

Original screenshots are kept beside the relevant steps, including two additional recovery captures embedded in the run document. The banner is decorative artwork; the topology is a documentation diagram.

This was a single-VM outage simulation. The run reached a committed recovery in West US 2. Reverse replication, failback, automatic public-IP attachment, DNS cutover, and the later prepared-network design remain separately described follow-up work. The last cleanup screenshot confirms removal of replicated items; full resource deletion is a separate check in the cleanup guide.

Microsoft references: [test failover](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-tutorial-dr-drill), [failover and commit](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-tutorial-failover-failback), [target networking](https://learn.microsoft.com/en-us/azure/site-recovery/azure-to-azure-customize-networking), and [ASR monitoring data](https://learn.microsoft.com/en-us/azure/site-recovery/monitor-site-recovery-reference). Each guide links the more specific references used for its commands and behavior.
