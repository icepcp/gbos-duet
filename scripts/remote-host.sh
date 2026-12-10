#!/bin/bash
# remote-host.sh: set up the build host's side of remote access (docs/remote-access.md). Idempotent.
#   1. The Duet's tunnel key, ~/.config/gbos-duet/tunnel/duet_key (Dropbear format, ed25519; sources.sh tools builds
#      dropbearkey), and the host's public address, ~/.config/gbos-duet/tunnel/host.conf (GBOS_TUNNEL_HOST=<ip>),
#      from Azure's instance metadata unless already there. Neither goes in the repo: vendor.sh copies them into the
#      vendor image at build time.
#   2. The gbos-tunnel account: no password, no shell, home /var/lib/gbos-tunnel, the Duet's key in authorized_keys
#      with restrict + port-forwarding + permitlisten for 127.0.0.1:15555 (the Duet) and :15556 (QEMU test guests).
#   3. An sshd Match block for it (the same limits, enforced by the server whatever the key line says), checked with
#      sshd -t before sshd reloads; the config is backed up once to /etc/ssh/sshd_config.gbos-bak.
# Prints no address and no key.
set -euo pipefail
C=$HOME/.config/gbos-duet/tunnel; KEY=$HOME/gbos-duet/build/host/dropbear/dropbearkey
[ -x $KEY ] || { echo "no $KEY: run scripts/sources.sh tools" >&2; exit 1; }
mkdir -p $C; chmod 700 $HOME/.config/gbos-duet $C
if [ ! -s $C/duet_key ]; then $KEY -t ed25519 -f $C/duet_key >/dev/null 2>&1; echo "made the Duet's tunnel key"; fi
chmod 600 $C/duet_key
$KEY -y -f $C/duet_key 2>/dev/null | awk '/^ssh-ed25519 /{print $1, $2, "gbos-duet-tunnel"}' > $C/duet_key.pub
chmod 600 $C/duet_key.pub
if [ ! -s $C/host.conf ]; then
  # Azure: a Standard-SKU public address is listed only under the load balancer endpoint (and is static).
  curl -s -m 5 -H Metadata:true "http://169.254.169.254/metadata/loadbalancer?api-version=2021-02-01" |
    python3 -I -c 'import json,sys,ipaddress
ip=json.load(sys.stdin)["loadbalancer"]["publicIpAddresses"][0]["frontendIpAddress"]; ipaddress.ip_address(ip)
print("GBOS_TUNNEL_HOST="+ip)' > $C/host.conf.new || { rm -f $C/host.conf.new
    echo "no public address from instance metadata: write GBOS_TUNNEL_HOST=<ip> to $C/host.conf" >&2; exit 1; }
  mv $C/host.conf.new $C/host.conf; echo "saved the host's public address"
fi
chmod 600 $C/host.conf

id gbos-tunnel >/dev/null 2>&1 ||
  sudo useradd --system --create-home --home-dir /var/lib/gbos-tunnel --shell /usr/sbin/nologin gbos-tunnel
sudo install -d -m 700 -o gbos-tunnel -g gbos-tunnel /var/lib/gbos-tunnel/.ssh
{ printf 'restrict,port-forwarding,permitlisten="127.0.0.1:15555",permitlisten="127.0.0.1:15556" '; cat $C/duet_key.pub; } |
  sudo install -m 600 -o gbos-tunnel -g gbos-tunnel /dev/stdin /var/lib/gbos-tunnel/.ssh/authorized_keys
[ "$(sudo passwd -S gbos-tunnel | awk '{print $2}')" = L ] || sudo passwd -l gbos-tunnel >/dev/null

if ! grep -q '^Match User gbos-tunnel$' /etc/ssh/sshd_config; then
  [ -f /etc/ssh/sshd_config.gbos-bak ] || sudo cp -a /etc/ssh/sshd_config /etc/ssh/sshd_config.gbos-bak
  sudo tee -a /etc/ssh/sshd_config >/dev/null <<'EOF'

# gbos-duet remote access (docs/remote-access.md in the gbos-duet repo): the Duet's tunnel account. Its key may only
# hold the one reverse forward the Duet's adb comes through (15555; 15556 for the QEMU test guest): no shell, no
# other forwards, no passwords. Kept last: a Match block runs to the end of the file.
Match User gbos-tunnel
    PasswordAuthentication no
    KbdInteractiveAuthentication no
    PubkeyAuthentication yes
    AllowTcpForwarding remote
    PermitListen 127.0.0.1:15555 127.0.0.1:15556
    PermitOpen none
    AllowAgentForwarding no
    AllowStreamLocalForwarding no
    X11Forwarding no
    PermitTTY no
    GatewayPorts no
    ForceCommand /bin/false
    ClientAliveInterval 15
    ClientAliveCountMax 3
EOF
  sudo sshd -t || { echo "sshd -t failed: restore /etc/ssh/sshd_config.gbos-bak" >&2; exit 1; }
  sudo systemctl reload ssh; echo "sshd: gbos-tunnel block added, reloaded"
fi
sudo sshd -T -C user=gbos-tunnel,host=h,addr=127.0.0.1 | grep -qx 'permitlisten 127.0.0.1:15555 127.0.0.1:15556' ||
  { echo "sshd doesn't apply the gbos-tunnel block" >&2; exit 1; }
echo "remote access host side: ok"
