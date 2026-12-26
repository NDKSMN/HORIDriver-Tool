# Boot helper (recommended)

The app installs only the kext. Install this helper if the wheel is not detected after a
restart or a re-plug: macOS needs the wheel in USB configuration 1 to publish the
interface the driver matches, and the helper also reloads `HORIGIPWheel.kext` if it is not
loaded.

`horigipwheel-helper.sh` (in `../daemon/`) runs as a small root LaunchDaemon. Every two
seconds it runs `wheel_config`; about every 20 seconds it also loads `HORIGIPWheel.kext`
if it is not loaded.

Build `wheel_config` (needs libusb: `brew install libusb`):

```bash
clang wheel_config.c -I/usr/local/include/libusb-1.0 -L/usr/local/lib -lusb-1.0 -o wheel_config
```

Then install the helper from a root shell:

```bash
sudo bash ../setup_helper.sh
```

The helper files go to a root-owned folder that other users cannot write:
`/Library/Application Support/HORIGIPWheel/`, and the LaunchDaemon plist goes to
`/Library/LaunchDaemons/com.local.horigipwheel.plist`. The script stops with an
error if `wheel_config` is missing or is not a Mach-O binary, if the source
helper or plist is a link or special file, or if the helper folder is not a real
root-owned helper folder. Before it stops the old service or changes anything,
it snapshots the helper files and plist into a root-only temporary folder,
verifies their SHA-256 digests, rejects links and special files, copies and
verifies any non-system libraries, and strips ACLs and extended attributes from
the staged copy, installed folder and plist. It installs the plist root-owned,
then stops with an error if `launchctl bootstrap` fails or the service is not
running. If an older install put files in `/usr/local/libexec`, the script
removes those copies and restarts the service.

If `wheel_config` links a non-system library (for example Homebrew `libusb`
from a user-writable folder), the installer copies that library into the
same root-owned folder and points `wheel_config` at the copy. The helper
never loads a user-writable library as root.
