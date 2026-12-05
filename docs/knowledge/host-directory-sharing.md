# Host Directory Sharing with Virtual Machines

A virtual machine can access a host directory through a filesystem protocol carried by a virtual device.

This builds on [QEMU machine models](qemu-machine-models.md), which explains how the machine's buses constrain its devices. [Device interrupts](interrupts.md) introduces virtio transports.

## 9P sharing

**9P** is a remote filesystem protocol. Linux provides a client called **v9fs**. When a host filesystem server exports a directory through a virtio device, the guest mounts the export using its **mount tag**, a name that identifies the export.

The protocol makes the host directory available as a filesystem in the guest. The server still accesses files on the host, so its host-side permissions and configuration affect what the guest can do.

## virtiofs sharing

**virtiofs** is another way to share a host directory with a guest. QEMU's **vhost-user protocol** lets a separate process service a virtio device. In this arrangement, QEMU presents the guest-visible device while a host daemon, `virtiofsd`, services requests over a socket.

The daemon needs access to the guest's memory to process virtio requests. QEMU's vhost-user documentation describes this using a shared-memory object whose file descriptor is passed to the daemon.

## Sources

Linux kernel documentation 7.4.0-rc5 (read 2026-12-05):

- v9fs is a Linux implementation of the Plan 9 9p remote filesystem protocol. The guest can mount a QEMU-hosted server over virtio using the server's mount tag: [v9fs: Plan 9 Resource Sharing for Linux](https://docs.kernel.org/filesystems/9p.html).

QEMU system documentation (master, read 2026-12-05):

- Virtio devices are paravirtualized devices recommended for virtual machines when emulating specific physical hardware is not required: [VirtIO Devices](https://qemu.readthedocs.io/en/master/system/devices/virtio/index.html).
- A vhost-user device can connect to a separate daemon, and that daemon receives access to guest memory through a shared-memory object. QEMU identifies `virtiofsd` as the daemon for its vhost-user filesystem device: [vhost-user back ends](https://qemu.readthedocs.io/en/master/system/devices/virtio/vhost-user.html).
