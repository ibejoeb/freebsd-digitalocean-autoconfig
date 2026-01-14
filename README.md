# freebsd-digitalocean-autoconfig

Automatically configure a FreeBSD droplet using the DigitalOcean metadata API.

This work is inspired by and draws from [morganwdavis/freebsd-digitalocean](https://github.com/morganwdavis/freebsd-digitalocean).

Notable differences:
  - Uses `jq` to reduce the number of calls to the external DO metadata API.
  - Supports IPv6 reserved addresses.
  - Removes ZFS auto-resizing
  - Adds a dry-run with optional test metadata fixtures

## Features
- Self-configure at boot
- Add SSH authorized public keys from DO account
- Execute user-data scripts
- Configures networking and routing:
  - Set hostname and DNS servers
  - IPv4 and IPv6 public and private network addressing and routing
  - Use reserved  IP addresses as source on outbound packets

## Preparation

> Configuring over SSH

You are encouraged to set a root password before proceeding to enable DO console access 
should networking become unavailable. If networking fails during configuration, or if the 
SSH session drops, you may be need to access via the console, which requires password
authentication. Failing to set a password in advance will require booting into single-user
mode to recover. You maybe disable root password authentication following initial configuration.

> _WARNING: Any custom networking scripts you may have created in /etc/rc.conf.d will be replaced. Backup if needed._

Settings in /etc/rc.conf that can/should be removed:

-   hostname
-   cloudinit_enable
-   digitaloceanpre
-   digitalocean
-   all ifconfig and route-related lines
-   basically everything from the comment `DigitalOcean Dynamic Configuration lines and the immediate line below it, are removed each boot.` until the end of the file

Extraneous files and directories that should be removed:

- /usr/local/etc/rc.d/cloud\* (cloudconfig, cloudfinal, cloudinit, cloudinitlocal)
- /usr/local/etc/rc.d/digitalocean\* (digitalocean, digitaloceanpre)

## Installation and Testing

1. As root, run `./update.sh` which installs the necessary files:

  ```sh
  install -m 700 digitalocean /usr/local/etc/rc.d
  install -m 644 digitalocean.conf /usr/local/etc
  install -m 700 digitalocean.sh /usr/local/sbin
  ```

2. Add `digitalocean_enable="YES"` to /etc/rc.conf

3. If needed, edit /usr/local/etc/digitalocean.conf (self-documenting)

4. Test it by entering `service digitalocean start`
   (Note: this builds configuration files but _does not change any active network settings_)

5. Sanity-check the `hostname`, `network`, and `routing` files in /etc/rc.conf.d

6. Optional dry-run output (no changes): `./digitalocean-dryrun.sh`

  - Use a metadata JSON file: `./digitalocean-dryrun.sh -f test/metadata.json`
  - Optional fixtures: `./digitalocean-dryrun.sh -f test/metadata.json -k test/metadata-public-keys.txt -u test/metadata-user-data.sh`
  - Shortcut for test fixtures: `./digitalocean-dryrun.sh -t` (uses `test/digitalocean.conf`)
  - `jq` is required for metadata parsing (live and `-f`)

7. Optional: If you configured the `droplet_user` (typically `freebsd`), check its home directory for .ssh/authorized_keys

## Reserved IPv6 Notes

Reserved IPv6 enablement follows DigitalOcean’s guidance on routing, and on FreeBSD the reserved IPv6 is configured on the public interface to make it the default source address (with the public IPv6 preserved as an alias). The default IPv6 route is set via the public interface when `use_do_reserved_ip=1`. See the official documentation: https://docs.digitalocean.com/products/networking/reserved-ips/how-to/manually-enable/#enable-reserved-ipv6
