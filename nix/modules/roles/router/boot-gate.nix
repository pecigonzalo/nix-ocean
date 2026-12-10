# The router's boot is only successful once we could get in to fix whatever is
# wrong. The gate runs local checks that would make an ssh impossible anyway
# (no LAN address, sshd not running), then waits for `nixos-boot-confirm` over
# ssh. If nobody confirms within the window the generation is marked bad and
# the machine reboots into the last working one.
#
# WAN, internet and tailscale are deliberately not part of this: an ISP or
# modem outage must not revert a healthy generation, and tailscale is not what
# gets us in when we are already on the LAN.
{ config, ... }:
{
  ocean.bootGate = {
    enable = true;
    confirm = true;
    checksTimeout = 60;
    confirmTimeout = 600;

    checks = ''
      lan=${config.router.lan.address}
      ip -4 -o addr | grep -q "$lan/"
      systemctl is-active --quiet sshd
    '';
  };
}
