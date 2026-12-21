# gerald — the microSD card: GPT, 1 G FAT for the Pi firmware, btrfs under LUKS.
#
# The FAT partition is mounted at /boot/firmware, where nixos-raspberrypi's
# "kernel" bootloader writes firmware, config.txt and each generation's
# kernel + initrd. The Pi 4 EEPROM bootloader reads a FAT partition on GPT.
#
# No swap: an SD card wears out under it, and there is no hibernation here.
import ../../modules/disko/btrfs.nix {
  # A Pi 4 has exactly one SD slot and it is always mmcblk0. by-id would carry
  # the card's serial and has to be changed with every card; mmcblk0 does not.
  # A move to a USB stick changes this line (then /dev/disk/by-id/usb-…).
  device = "/dev/mmcblk0";

  # Not "main": that collides with the Clan installer's labels (btrfs.nix).
  diskName = "gerald";

  enableEncryption = true;
  luksName = "cryptgerald";

  espMountpoint = "/boot/firmware";
}
