# OpenWrt 25.12 for the MikroTik RouterBOARD 493G

OpenWrt v25.12.7 (Linux 6.12) with the fixes the RB493G needs to boot from the
network, see its NAND and bring up both switches. The official images fail with
`kernel out of range` or hang after `Starting kernel at 80060000...`.

**Status: tested on an emulated RB493G only, not on real hardware yet.** Keep a
serial console connected and a backup of your RouterOS licence key.

| File in `images/` | Size | Use |
| --- | --- | --- |
| `*-initramfs-kernel.bin` | 4.82 MB | boot over TFTP, runs from RAM |
| `*-squashfs-sysupgrade.bin` | 7.53 MB | install to NAND, includes LuCI |
| `packages/` | | extra kernel modules for exactly this kernel |

Check them with `sha256sum -c sha256sums` in `images/`.

## Installing

1. **Boot the initramfs over the network.** Serve
   `images/*-initramfs-kernel.bin` with a BOOTP/DHCP + TFTP server on the port
   RouterBOOT netboots from (normally ether1). On the serial console
   (115200 8N1) enter the RouterBOOT setup and choose `o` (boot device), then
   `1` (boot over ethernet once), then `x` (exit setup). For example:

   ```
   dnsmasq -d -p0 -i eth0 --dhcp-range=192.168.1.100,192.168.1.200 \
     --bootp-dynamic --dhcp-boot=rb493g.elf --enable-tftp --tftp-root=/srv/tftp
   ```

2. **Stop that DHCP server, move the cable to one of ether2 to ether9** (ether1
   is the WAN port once OpenWrt runs) and give your computer 192.168.1.2/24.
   The initramfs answers on 192.168.1.1, user `root`, no password.

3. **Look before you write.** These have to work, otherwise stop here:

   ```
   cat /proc/mtd            # booter, kernel and ubi must be listed
   dmesg | grep -i -e nand -e ecc -e 'bad'
   swconfig list            # two switches
   ```

   Save the boot flash, `mtd0`. It holds RouterBOOT and the MAC address and
   serial number of the board. The file must be 65536 bytes long:

   ```
   ssh root@192.168.1.1 'cat /dev/mtd0ro' > routerboot-flash.bin
   ```

   This does not save RouterOS or an old OpenWrt on the NAND, the next step
   overwrites them.

4. **Install:**

   ```
   scp -O images/*-squashfs-sysupgrade.bin root@192.168.1.1:/tmp/sysupgrade.bin
   ssh root@192.168.1.1 sysupgrade -n /tmp/sysupgrade.bin
   ```

   `-n` drops the old settings. Do not carry settings over from 19.07 or
   older, network and switch names are different.

5. If you changed the boot device permanently, set it back to NAND.

If the kernel on NAND does not start, boot the initramfs again: RouterBOOT is on
a separate flash chip that the installation does not write to.

## Ports

ether1 is WAN (DHCP client, firewalled), ether2 to ether9 are LAN. The first
switch (`switch0`, ether1-5) hangs off eth0, the second one (`switch1`,
ether6-9) off eth1.

## What has been tested

On a QEMU model of the board written for this (RouterBOOT's address check and
argument block, SPI flash, CPLD, NAND, both AR8316, both Ethernet MACs):

- the zboot kernel is refused with `kernel out of range`, the stock loader
  hangs after `Starting kernel`, the new images boot
- NAND, partitions, MAC address, LEDs and both switches show up, with the
  right switch on eth0
- initramfs, copy over SSH, `sysupgrade -n`, boot from NAND, LuCI and SSH
- `sysupgrade` on the installed system keeps the settings

Not tested: real hardware, USB, the SD card slot, mini PCI cards, ether1 (WAN)
and the ether6-9 data path, and installing over the flash contents of an old
OpenWrt or RouterOS.

## What was wrong

| Symptom | Cause | Fix |
| --- | --- | --- |
| `kernel out of range` | RouterBOOT only accepts ELF segments inside 0x80000000-0x80700000. The zboot kernel is linked behind the unpacked kernel, far beyond that, and a full initramfs is close to the limit or over it. | Use the lzma-loader for both images and leave everything out of the initramfs that an installer does not need. The build drops an image that is too large. |
| Hang after `Starting kernel at 80060000...` | RouterBOOT leaves its arguments at 0x80872200. The unpacked kernel is larger than 8.4 MB and overwrites them, then follows the pointers. | The loader passes zeroes in a0-a3. |
| No NAND, no GPIO | The drivers lost their platform id table, so nothing binds to the CPLD's children. | Bind through the device tree (PR 25014). |
| NAND probe fails | The ECC mode is overwritten by the NAND core. | `nand-ecc-mode = "soft"` in the device tree (PR 25014). |
| CPLD, NAND and SPI flash unreliable at probe | The SPI controller was only switched to GPIO mode after its children had been probed. | Set it up first, and again per message as the old ar71xx driver did. |
| No switch, or wrong switch driver | The AR8316 has the PHY id of the AR9331 switch, and the built-in driver for that wins over the ar8216 module. | Build the ar8216 driver in, ahead of it (PR 25014). |
| eth0/eth1 and the two switches swapped, WAN VLAN on the wrong switch | The MDIO module is always loaded after the MAC driver, so eth0 has to wait and eth1 registers first. | One module for both drivers, MDIO first. Name the ports in the device tree. |

`patches/` holds the series on top of the v25.12.7 tag. 0001-0006 are from
[openwrt/openwrt#25014](https://github.com/openwrt/openwrt/pull/25014) by
xiao bo, which targets the RB450G. The two board commits of that pull request
(RB450G device, eth1 on PHY 4) are left out, the RB493G is wired differently.

## Building

```
./build.sh
```

This clones OpenWrt into `work/`, applies `patches/` and writes the images to
`images/`. It needs about 15 GB of disk space.

## Limits

- Kernel modules from the official package repository do not match a
  self-built kernel. The ones you are likely to need are in `images/packages/`,
  copy them to the router and install them
  with `apk add --allow-untrusted ./kmod-*.apk`. Other packages come
  from the official repository as usual.
- The 0x80700000 limit was found by trial and error by others, MikroTik does
  not document it.
