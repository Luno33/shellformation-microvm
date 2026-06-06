# Guest Provisioning

How the guest is configured on its first boot. The Ubuntu image ships cloud-init, a program that runs once on first boot and applies a configuration: create the user, install the Secure Shell (SSH) key, install packages, set up mounts. The configuration is built when the image is created, and the guest fetches it from a **datasource**.

We use the cloud-init **NoCloud** datasource. The only question is how NoCloud is handed the location of the configuration. It accepts three ways.

1. **System Management Basic Input Output System (SMBIOS) serial number.** The firmware exposes descriptive tables about the machine. The seed Uniform Resource Locator (URL) is smuggled into the serial number field, and the guest reads it back through the Desktop Management Interface (DMI). This needs firmware to build the tables.
2. **Kernel command line.** The seed URL is passed as `ds=nocloud-net;s=<url>`, and the guest reads it from its own kernel command line. No firmware needed.
3. **CIDATA disk.** A small disk or image labelled `CIDATA` holding the configuration files. Creating that image needs an extra host tool.

We use the **kernel command line** (option 2). The leanest board on x86_64, `microvm`, has no SMBIOS, so option 1 does not work there (see [qemu-machines-and-boot.md](qemu-machines-and-boot.md)). Option 3 would add a host tool to build the labelled image, against the goal of keeping the host to QEMU only. The kernel command line needs neither, so it is the smallest path that works on every board.

Provisioning runs once. After the first boot bakes the image, later boots see the same instance identifier and cloud-init does nothing. So the datasource is a build-time concern only.
