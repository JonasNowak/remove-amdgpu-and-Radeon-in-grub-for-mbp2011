#!/bin/bash
# disable-amd-gpu.sh
# MBP 2011 17" — fully disable AMD/Radeon GPU, force Intel only
# Covers: GRUB params, module blacklist, hard modprobe block, vgaswitcheroo + gmux
# Run as root

set -e

GRUB_CFG="/etc/default/grub"
BLACKLIST_CFG="/etc/modprobe.d/blacklist-amd.conf"
MODPROBE_CFG="/etc/modprobe.d/amd-disable.conf"
GMUX_SCRIPT="/usr/local/bin/disable-amd-gpu-power.sh"
SERVICE_FILE="/etc/systemd/system/disable-amd-gpu.service"

# ── 1. GRUB kernel parameters ─────────────────────────────────────────────────
echo "==> Backing up GRUB config..."
cp "$GRUB_CFG" "${GRUB_CFG}.bak"

echo "==> Patching GRUB kernel parameters..."
PARAMS="radeon.modeset=0 amdgpu.modeset=0 rd.driver.blacklist=radeon,amdgpu"

if grep -q "radeon.modeset" "$GRUB_CFG"; then
    echo "    Params already present, skipping."
else
    sed -i "s/^GRUB_CMDLINE_LINUX_DEFAULT=\"/GRUB_CMDLINE_LINUX_DEFAULT=\"${PARAMS} /" "$GRUB_CFG"
fi

# ── 2. Module blacklist ────────────────────────────────────────────────────────
echo "==> Writing module blacklist..."
cat > "$BLACKLIST_CFG" <<EOF
# MBP 2011 — Disable AMD/Radeon GPU
blacklist radeon
blacklist amdgpu
blacklist apple_gmux
EOF

# ── 3. Hard modprobe block (install to /bin/false) ────────────────────────────
echo "==> Hard-blocking AMD modules via modprobe..."
cat > "$MODPROBE_CFG" <<EOF
# Hard-disable AMD GPU modules — even explicit modprobe calls will fail
install radeon /bin/false
install amdgpu /bin/false
EOF

# ── 4. vgaswitcheroo power-off script ─────────────────────────────────────────
echo "==> Creating vgaswitcheroo power-off script..."
cat > "$GMUX_SCRIPT" <<'EOF'
#!/bin/bash
# Cut power to AMD GPU via vgaswitcheroo after boot
SWITCH="/sys/kernel/debug/vgaswitcheroo/switch"

if [ ! -f "$SWITCH" ]; then
    echo "vgaswitcheroo not available — debugfs may not be mounted."
    exit 1
fi

echo IGD > "$SWITCH"   # switch display output to Intel
echo OFF > "$SWITCH"   # cut power to discrete AMD GPU

echo "AMD GPU powered off via vgaswitcheroo."
EOF

chmod +x "$GMUX_SCRIPT"

# ── 5. Systemd service (runs power-off on every boot) ─────────────────────────
echo "==> Installing systemd service..."
cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Cut power to AMD GPU via vgaswitcheroo
After=multi-user.target

[Service]
Type=oneshot
ExecStart=$GMUX_SCRIPT
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable disable-amd-gpu.service

# ── 6. Rebuild GRUB and initramfs ─────────────────────────────────────────────
echo "==> Regenerating GRUB..."
grub-mkconfig -o /boot/grub/grub.cfg

echo "==> Rebuilding initramfs (bakes blacklist in early)..."
mkinitcpio -P

# ── Done ──────────────────────────────────────────────────────────────────────
echo ""
echo "All done. Reboot, then verify:"
echo ""
echo "  # Only Intel should appear with a driver:"
echo "  lspci -k | grep -A3 VGA"
echo ""
echo "  # Should return nothing:"
echo "  lsmod | grep -E 'radeon|amdgpu'"
echo ""
echo "  # AMD entry should show 'Off':"
echo "  cat /sys/kernel/debug/vgaswitcheroo/switch"
