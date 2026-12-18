# Backup and replication foundations

[Back to the project](../README.md) · [Continue to the Contoso ASR setup](02-asr-setup.md)

I started with the AZ-104 data protection lab to learn what Azure reports while a VM backup and a replication setup are running. I protected `az104-10-vm0`, started an on-demand backup, and enabled replication to a second region. The useful part was following the individual stages: the snapshot completed before the data transfer to the vault, and a healthy replication indicator appeared while protection was still being enabled.

This was a separate deployment from the Contoso `VM1` recovery exercise in the rest of this repository. The two screenshots here show work in progress. They do not record a completed backup, a restore, or a finished recovery drill for `az104-10-vm0`.

## What I was trying to protect against

| Situation | Recovery approach to practice | Validation I would need |
|---|---|---|
| A file or application dataset is deleted or damaged | Azure Backup, using an appropriate earlier recovery point | Restore the required data and check its contents |
| The region hosting a VM becomes unavailable | Azure Site Recovery, once replication and recovery networking are ready | Recover the VM in the second region and test the application |

The exercises cover both services because they address different recovery needs. A configured policy or a healthy status is useful evidence of setup, while a restore or failover test answers whether the workload can actually be recovered. Microsoft describes the backup configuration and on-demand job workflow in [Back up an Azure VM](https://learn.microsoft.com/en-us/azure/backup/backup-azure-vms-first-look-arm).

## Lab inventory and the region difference

| Resource | Name or selection from the lab |
|---|---|
| Source resource group | `az104-rg-region1` |
| Source VM | `az104-10-vm0` |
| Primary Recovery Services vault | `az104-rsv-region1` |
| Backup policy | `az104-backup` |
| Diagnostic storage account used in the notes | `jikajika2121` |
| Secondary resource group | `az104-rg-region2` |
| Secondary Recovery Services vault | `az104-rsv-region2` |
| Source/target regions in the instructions | Central US / West US |
| Active location in my replication screenshot | East US |

The source instructions use Central US, but the recorded replicated item lists East US. I kept that difference visible instead of changing either record. For a repeat run, use the VM's actual region when creating its backup vault and check the target region in the replication wizard. The East US → West US 2 Contoso deployment starts in the [next guide](02-asr-setup.md).

## 1. Deploy the lab VM

The hosted lab provides an ARM template and parameters; those source files are not included in this repository.

1. In the Azure portal, search for **Deploy a custom template**. Choose **Build your own template in the editor**, then **Load file**.
2. From `F:\Allfiles\Labs\Lab10`, load `az104-10-vms-edge-template.json` and save it.
3. Choose **Edit parameters → Load file**, load `az104-10-vms-edge-parameters.json`, and save the parameters.
4. Select the assigned subscription and create `az104-rg-region1`. The handout calls for Central US, `Standard_D2s_v5`, and the local administrator name `localadmin`. Supply your own administrator password.
5. Review and create the deployment. When it completes, open the resource group and confirm that `az104-10-vm0` and its virtual network exist.

If the requested size is unavailable, the handout lists `Standard_D2s_v6` and then `Standard_D2s_v7` as alternatives. Check actual regional availability and subscription quota before choosing one; the instruction's list does not guarantee that a particular SKU is available to every subscription.

## 2. Create the primary vault and inspect its protection settings

Create a **Recovery Services vault** named `az104-rsv-region1` in `az104-rg-region1`, in the same region as the VM. Open **Settings → Properties → Backup Configuration → Update** and inspect the storage redundancy before enabling the first backup. This lab uses **Geo-redundant storage**.

Next, find the soft-delete settings. In the recorded portal layout, the path was **Cyber Recovery Settings → Logically Air-Gapped Vault → Soft Delete → Update**. The notes record **Enabled – Always On**. The handout calls for a 14-day soft-delete retention period; opening the setting's details is the way to verify the actual duration. The enabled state by itself does not prove the number of days.

Azure Backup's current [soft-delete documentation](https://learn.microsoft.com/en-us/azure/backup/secure-by-default) explains how deleted backup data and vaults remain recoverable for their configured retention period. Keep that protection in place when repeating the lab; cleanup needs to account for retained data rather than assume an item disappears immediately.

## 3. Assign a policy and start a backup

Open `az104-rsv-region1` and choose **Overview → + Backup**. Select **Azure** as the workload location and **Virtual machine** as the backup type. Choose the **Standard** policy subtype and create a policy with the following lab values.

| Policy setting | Lab value |
|---|---|
| Name | `az104-backup` |
| Frequency | Daily |
| Scheduled time | 12:00 AM |
| Time zone | Local time zone; Central Time for my Houston-based lab |
| Instant recovery snapshot retention | 2 days |
| Other scheduled retention settings | The lab defaults displayed in the wizard |

Add `az104-10-vm0` and select **Enable backup**. After protection is enabled, open **Protected items → Backup items → Azure Virtual Machine**, view the VM's details, and inspect **Backup Pre-Check** and **Last Backup Status**.

To follow a job without waiting for midnight, select **Backup now**. Review the suggested **Retain Backup Till** date, accept it for the exercise, and start the job. The on-demand recovery point has its own retention date; do not read the two-day instant recovery setting as the retention period for every backup.

### Keep the retention settings separate

| Setting | What it controls in this exercise |
|---|---|
| Instant recovery snapshot retention | How long the snapshot used for instant recovery is retained |
| Scheduled backup retention | How the policy retains scheduled recovery points |
| Retain Backup Till | The retention date selected for this on-demand backup |
| Soft-delete retention | The recovery window for supported deleted backup data |

I found this distinction easier to remember by asking two questions: “Which copy am I looking at?” and “Which operation set its retention?”

## 4. Export diagnostics from the vault

Create a storage account in the primary resource group using a globally unique name. The recorded account was `jikajika2121`; a repeat run needs its own available name. The source handout uses Central US and the Azure Blob Storage or Azure Data Lake Storage option.

Return to the **vault**, open **Monitoring → Diagnostic settings**, and add a setting named `Logs and Metrics to storage`. Select the categories recorded in the lab:

- Azure Backup Reporting Data
- Addon Azure Backup Job Data
- Addon Azure Backup Alert Data
- Azure Site Recovery Jobs
- Azure Site Recovery Events

Choose **Archive to a storage account**, select the account, and save. The setting's name is the original lab name; the notes preserve the selected log categories and do not establish an additional metrics selection.

I also kept the navigation correction from the lab: if the page says **Diagnostic settings (classic)** and its header is the storage account, reopen the Recovery Services vault from the portal search. The vault produces these resource logs; the storage account is their destination. For a regional resource, its diagnostic storage destination must be in the same region, as described in [Azure Monitor diagnostic settings](https://learn.microsoft.com/en-us/azure/azure-monitor/data-collection/diagnostic-settings).

## 5. Read the backup job stages

Open `az104-rsv-region1` → **Monitoring → Backup Jobs**. Find the **Backup** operation for `az104-10-vm0` and open its details.

![Backup job with the snapshot complete and transfer to the vault still running](../images/01-backup-job-in-progress.webp)

| Field | Recorded result |
|---|---|
| Overall progress | 1% completed |
| Take Snapshot | Completed in `00:08:07` |
| Transfer data to vault | In progress; elapsed `00:05:26` at capture |
| Validate Backup | Not started |

This capture demonstrates that the snapshot stage succeeded and the transfer stage had started. It does not establish that the whole job completed. The elapsed transfer time is also not its final duration.

For a repeat run, refresh this job until the overall status becomes **Completed**, then inspect the available recovery point. A restore test would be a further exercise: select a suitable recovery point, restore the intended data or VM, and validate the recovered contents. I have not presented either of those later checks as evidence from this capture.

## 6. Start replication to the secondary region

1. Create `az104-rsv-region2` in `az104-rg-region2`. The Lab 10 instructions use **West US**.
2. Open `az104-10-vm0` → **Backup + disaster recovery → Disaster recovery**. Inspect the target region on **Basics**.
3. Under **Advanced settings**, verify the destination vault and create the automation account requested by the wizard.
4. Choose **Review + Start replication → Start replication**. Watch the setup notification and the relevant Site Recovery jobs.
5. Open the secondary vault → **Protected items → Replicated items**. If the list is still empty, check the VM's Disaster recovery page for progress and confirm that the wizard used the vault you are viewing.

The handout estimates 10–15 minutes for enabling replication. That is a planning estimate, not the elapsed time recorded here, and initial synchronization can continue afterward.

![The introductory lab VM listed as healthy while protection is being enabled](../images/02-initial-replication.webp)

| Field | Recorded result |
|---|---|
| VM | `az104-10-vm0` |
| Replication health | Healthy |
| Status | Enabling protection |
| Active location | East US |

The health and status columns answer different questions. I could see that Azure listed the VM and reported healthy replication at that moment, while **Enabling protection** showed that setup was still underway. Before a drill, I would wait for protection to complete, inspect a recent processed recovery point, and resolve any blocking readiness issues.

## What I took into the next exercise

The foundation lab taught me to follow the operation behind the status label. I saw the backup snapshot finish, the vault transfer continue, and replication begin. The next exercise carries the recovery process further: a separate Contoso IIS VM is replicated, tested on an isolated network, failed over to another region, and checked at both the guest and application levels.

[Continue to the Contoso ASR setup](02-asr-setup.md).
