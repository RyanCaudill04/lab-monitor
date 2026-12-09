#!/bin/sh
# Turns a spare drive (a USB drive, or the microSD card once the Pi boots from an SSD)
# into extra storage: ERASES it, makes one ext4 partition named after the mount point,
# and mounts it there on every boot, owned by you. Lab Monitor's Storage page shows it
# and can move the contents of your movable folders onto it.
#
#   sudo sh setup-storage-drive.sh <drive> <mount point>
#   sudo sh setup-storage-drive.sh /dev/sda /mnt/data
#
# It refuses the drive the system runs from and asks you to type "erase" first.
# The fstab entry uses nofail, so the Pi still boots if the drive is missing.
set -eu

usage="usage: sudo sh setup-storage-drive.sh <drive, e.g. /dev/sda> <mount point, e.g. /mnt/data>"
dev=${1:?$usage}
mnt=${2:?$usage}
case "$mnt" in /?*) ;; *) echo "The mount point must be an absolute path, like /mnt/data." >&2; exit 1;; esac
[ "$(id -u)" = 0 ] || { echo "Run it with sudo." >&2; exit 1; }
owner=${SUDO_USER:?Run it with sudo from your own account, so the folder is yours.}
[ -b "$dev" ] && [ "$(lsblk -dno TYPE "$dev")" = disk ] || { echo "$dev isn't a whole disk." >&2; exit 1; }

root=$(findmnt -no SOURCE /)
if lsblk -lnpo NAME "$dev" | grep -qx "$root"; then
    echo "Refusing: $dev holds the running system ($root is mounted at /)." >&2
    exit 1
fi

lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS "$dev"
printf '\nEverything on %s will be erased. Type "erase" to continue: ' "$dev"
read -r answer
[ "$answer" = erase ] || { echo "Nothing changed."; exit 1; }

# Unmount whatever is mounted from it (e.g. a desktop automount of its old boot partition).
for part in $(lsblk -lnpo NAME "$dev" | tail -n +2); do
    umount "$part" 2>/dev/null || true
    wipefs -aq "$part"
done
wipefs -aq "$dev"

printf 'label: gpt\n,,L\n' | sfdisk -q "$dev"
partprobe "$dev" 2>/dev/null || true
udevadm settle
part=$(lsblk -lnpo NAME "$dev" | sed -n 2p)
[ -n "$part" ] || { echo "The new partition didn't appear." >&2; exit 1; }

mkfs.ext4 -q -F -L "$(basename "$mnt" | cut -c1-16)" "$part"
uuid=$(blkid -s UUID -o value "$part")

mkdir -p "$mnt"
# Replace any earlier entry for this mount point.
grep -v "[[:space:]]${mnt}[[:space:]]" /etc/fstab > /etc/fstab.new || true
echo "UUID=$uuid  $mnt  ext4  defaults,noatime,nofail,x-systemd.device-timeout=10s  0  2" >> /etc/fstab.new
mv /etc/fstab.new /etc/fstab
systemctl daemon-reload
mount "$mnt"

chown "$owner:" "$mnt"
echo
df -h "$mnt"
echo "Done: $part is mounted at $mnt, owned by $owner."
