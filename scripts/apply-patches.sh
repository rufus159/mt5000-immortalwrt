#!/bin/sh
# ============================================================
# Apply GL-MT5000 (RTL8366UB DSA) 6.18 patches to an ImmortalWrt tree
#
# Usage:
#   ./scripts/apply-patches.sh /path/to/immortalwrt
#
# What it does (idempotent, safe to re-run):
#   1. Validate the source tree + Linux 6.18
#   2. Copy EXACTLY the 5 kernel patches -> pending-6.18/
#   3. Copy the DTS -> mediatek/dts/
#   4. git apply the tree patch (device def / network / upgrade /
#      config-6.18 kconfig symbols)
#   5. feeds update -a && feeds install -a   <-- REQUIRED, see README
#   6. Install build seed -> .config, make defconfig
#   7. Sanity checks (device target, LuCI, DSA symbols)
# ============================================================
set -eu

SRC=${1:?usage: $0 <immortalwrt source dir>}
HERE=$(cd "$(dirname "$0")/.." && pwd)
KVER=6.18

say() { printf '\n==> %s\n' "$*"; }
ok()  { printf '    ok  %s\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

cd "$SRC"
[ -d target/linux ] && [ -d scripts ] || die "$SRC does not look like an OpenWrt/ImmortalWrt tree"

[ -d "target/linux/generic/pending-${KVER}" ] || \
    die "target/linux/generic/pending-${KVER} not found (this script targets Linux 6.18 / immortalwrt master)"

say "[1/6] Copy exactly 6 kernel patches -> target/linux/generic/pending-${KVER}/"
# Remove stale MT5000 patches first so a re-run never leaves duplicates.
rm -f target/linux/generic/pending-${KVER}/795-1[0-9]-*rtl8366ub*.patch \
      target/linux/generic/pending-${KVER}/795-1[0-9]-*kitsune*.patch \
      target/linux/generic/pending-${KVER}/999-9[0-9]-*rtl8366ub*.patch
for p in 795-10-net-dsa-realtek-add-rtl8366ub.patch \
         795-11-net-mediatek-use-native-dsa-special-tags.patch \
         795-12-net-dsa-rtl8366ub-debounce-phy-link-state.patch \
         795-13-net-dsa-rtl8366ub-unify-indirect-access-serialization.patch \
         795-14-net-dsa-rtl8366ub-implement-get_stats64.patch \
         795-15-net-dsa-rtl8366ub-implement-port_max_mtu.patch \
         999-90-net-mediatek-rtl8366ub-ppe-offload.patch
do
    [ -f "$HERE/patches/kernel/$p" ] || die "missing kernel patch: patches/kernel/$p"
    cp "$HERE/patches/kernel/$p" "target/linux/generic/pending-${KVER}/"
    ok "$p"
done

# Guard: nothing with the known typo may ever be deployed.
if grep -rl 'rl8366ub' "target/linux/generic/pending-${KVER}"/795-1*.patch 2>/dev/null | grep -q .; then
    die "typo 'rl8366ub' found in a deployed patch"
fi

say "[2/6] Copy DTS -> target/linux/mediatek/dts/"
cp "$HERE"/patches/dts/mt7987a-glinet-gl-mt5000.dts target/linux/mediatek/dts/
ok "mt7987a-glinet-gl-mt5000.dts"

say "[3/6] Apply tree patch (device def / network / upgrade / kconfig)"
TREE="$HERE/patches/tree/mt5000-tree-6.18.patch"
if git apply --check --reverse "$TREE" 2>/dev/null; then
    ok "already applied, skipped"
elif git apply --check "$TREE" 2>/dev/null; then
    git apply "$TREE" && ok "applied"
else
    echo "    direct apply failed, trying 3-way merge..." >&2
    git apply -3 "$TREE" || die "tree patch failed (wrong baseline?)"
fi

say "[4/6] feeds update -a && feeds install -a  (REQUIRED)"
# Without this, defconfig drops all CONFIG_PACKAGE_luci* from the seed and the
# build dies with: "unable to select packages: luci (no such package)".
./scripts/feeds update -a >/dev/null
./scripts/feeds install -a >/dev/null
ok "feeds ready"

say "[5/6] Install build seed -> .config, make defconfig"
cp "$HERE"/config/mt5000.seed .config
make defconfig >/dev/null
ok "defconfig done"

say "[6/6] Sanity checks"
chk() { grep -qE "$1" .config || die "$2"; }
chk '^CONFIG_TARGET_mediatek_filogic_DEVICE_glinet_gl-mt5000=y' "device target not selected"
chk '^CONFIG_PACKAGE_luci=y' "LuCI missing (feeds not installed?)"
for p in wpad-basic-mbedtls wpad-openssl wpad-basic hostapd-common; do
    if grep -qE "^CONFIG_PACKAGE_${p}=y" .config; then
        die "wireless package still selected: $p (no-wifi DEVICE_PACKAGES not applied?)"
    fi
done
ok "device target + LuCI present, wireless packages absent"

# Kernel kconfig symbols come from the tree patch, verify them directly.
for sym in CONFIG_NET_DSA_REALTEK=y CONFIG_NET_DSA_REALTEK_RTL8366UB=y; do
    grep -q "^${sym}$" "target/linux/mediatek/filogic/config-${KVER}" || \
        die "missing ${sym} in filogic/config-${KVER}"
done
ok "RTL8366UB DSA kconfig symbols present"

cat <<EOF

Done. Now build (locally, no CI):

  cd $SRC
  make -j\$(nproc) download
  make -j\$(nproc)

Artifact:
  bin/targets/mediatek/filogic/immortalwrt-...-glinet_gl-mt5000-squashfs-sysupgrade.bin

Before flashing, verify the driver was really built:
  grep -c rtl8366ub_sw_get_stats64 build_dir/linux-*/linux-*/System.map
  grep NET_DSA_REALTEK_RTL8366UB build_dir/linux-*/linux-*/.config
See README.md "刷机后验证清单" for the on-device checklist.
EOF