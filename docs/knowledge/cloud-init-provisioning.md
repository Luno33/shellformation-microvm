# Cloud-init Provisioning

**cloud-init** is an open-source initialization tool that applies supplied configuration to a machine during boot.

## Configuration and datasources

Cloud-init gets instance information and setup instructions from a **datasource**. The instance information is called **metadata**. User-supplied setup instructions are called **user-data**. One common user-data format is **cloud-config**, a YAML document marked by the `#cloud-config` header. It can describe tasks such as creating users, installing packages, and writing files.

### NoCloud

With NoCloud, a **seed** is the metadata and user-data that cloud-init reads for an instance. The files can be in a local directory, on a web server, or on a disk image whose filesystem is labelled `CIDATA`.

NoCloud's **discovery configuration** tells it where to find the seed. It can be passed at boot as a line on the kernel command line or in the machine's DMI/SMBIOS serial number. Alternatively, it can be configured inside the guest in a YAML `*.cfg` file under `/etc/cloud/cloud.cfg.d/`. This file configures cloud-init itself, including the location of the seed. For example, the line configuration `ds=nocloud;s=https://example.invalid/seed/` points to a web-hosted seed.

## Commands at different boot stages

Cloud-init modules run at different points and frequencies. In general cloud-init use, `bootcmd` runs early on every boot. `runcmd` runs only once per instance, not on every boot. On that run, cloud-init records its commands in a script, then executes the script later in the same boot, in the **Final stage** after networking.

## Merging multiple cloud-config parts

Cloud-init can accept **Multipurpose Internet Mail Extensions (MIME) multipart user-data**, a message containing several labelled parts. A `Merge-Type` header can declare how cloud-config data is combined. Cloud-init supports dictionary, list, and string mergers, with options such as appending lists or retaining existing dictionary values.

Cloud-init processes the parts in order. A part's merge rules control how the following part combines with the configuration already read. For example, if a base part says to append lists, the following user's `runcmd` entries are added after the base commands instead of replacing them. The `Merge-Type` header and the `merge_how` or `merge_type` body keys are ways to specify merge rules.

## Sources

Cloud-init 26.2 documentation (read 2026-12-07):

- Cloud-init applies supplied configuration during instance initialization: [Introduction to cloud-init](https://docs.cloud-init.io/en/latest/explanation/introduction.html).
- Cloud-config is YAML user-data and its header identifies the format: [Cloud-config format](https://docs.cloud-init.io/en/latest/explanation/format/cloud-config.html).
- NoCloud separates its discovery configuration from the metadata and user-data files. It documents kernel-command-line and DMI/SMBIOS line configuration, system configuration under `/etc/cloud/cloud.cfg.d/`, local files, web servers, and `CIDATA` disks: [NoCloud datasource](https://docs.cloud-init.io/en/latest/reference/datasources/nocloud.html).
- The `bootcmd` module runs very early and has `always` frequency. `runcmd` runs once per instance, writes a script for the Final boot stage, and executes its commands there: [Module reference](https://docs.cloud-init.io/en/latest/reference/modules.html#mod-cc-bootcmd) and [runcmd reference](https://docs.cloud-init.io/en/latest/reference/modules.html#mod-cc-runcmd).
- MIME multipart user-data supports multiple parts. Merge policies can be set in MIME headers, and a configuration's merge settings affect following configuration parts: [MIME multi-part archive](https://docs.cloud-init.io/en/latest/explanation/format/mime.html) and [Merging cloud-config](https://docs.cloud-init.io/en/latest/reference/merging.html).
