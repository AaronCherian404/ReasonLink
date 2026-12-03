#!/bin/bash
# torino: a private ReasonLink Linux image (2026-12-03), built outside the SoC
# folder (~/esp/socs/reasonlink-vcu118 now belongs to another project and its
# build tree is gone). Same kernel source and config (ariane_defconfig,
# 5.1.0-gb842fcc58) and the same root file system as the 11-05 image, extracted
# from it, with these changes:
#   - NVDLA's driver is not loaded at boot: opt/drivers/opendla.ko moves to
#     opt/nvdla/opendla_stock.ko, next to opendla_{quiet,prof_q,prof_v}.ko. The run
#     scripts load one (RL_NVDLA) as the first and only load: a reloaded opendla
#     never binds the device again, so a driver cannot be swapped after boot.
#   - rl_board with the ReasonLink layout fix and RL_NVPROF (board/build/rl_board)
#     as root/rl_board_m4 and root/CU_SATACCEL/rl/rl_board.
#   - root/rl_repeats.sh, root/rl_nvprof.sh; etc/rl_image.txt (manifest).
# Usage: bash board/ops/build_image.sh [out dir]   (from ~/m2/rl_build; ~20 min)
# Boot it: RL_BACKUP=<out dir> ~/m2/boot_retry.sh  (the dir also links the
# backup's top_rl.bit, prom.bin, program.tcl and esplink)
set -euo pipefail
REPO=$(cd "$(dirname "$0")/../.." && pwd)
B=${RL_BACKUP_BASE:-$HOME/m2/backup_reasonlink_20261105}
W=${1:-$HOME/m2/image_20261203}
K=${KBUILD:-$HOME/m2/linux-build}
LINUXSRC=$HOME/esp/soft/ariane/linux
OPENSBI=$HOME/esp/soft/ariane/opensbi
X=riscv64-unknown-linux-gnu-
P=$HOME/m2/nvdla_prof
BIN=$REPO/board/build/rl_board
mkdir -p $W
T=$REPO/board/ops/image_tool.py
[ -s $W/orig.cpio ] || python3 $T extract $B/linux.bin $W/orig.cpio

# NVDLA drivers (debug info stripped, as ESP installs them)
${X}strip --strip-debug -o $W/opendla_prof_v.ko $P/verbose/kmd/port/linux/opendla.ko
${X}strip --strip-debug -o $W/opendla_prof_q.ko $P/quiet/kmd/port/linux/opendla.ko
${X}strip --strip-debug -o $W/opendla_quiet.ko $HOME/m2/nvdla_quiet/kmd/port/linux/opendla.ko
{
  echo "ReasonLink image $(date +%F), built by board/ops/build_image.sh from $B/linux.bin"
  echo "repo $(git -C $REPO rev-parse --short HEAD)"
  (cd $W && md5sum opendla_*.ko) ; md5sum $BIN
  echo "NVDLA is not loaded at boot: insmod /opt/nvdla/opendla_<stock|quiet|prof_q|prof_v>.ko once"
} > $W/rl_image.txt
python3 $T edit $W/orig.cpio $W/sysroot.cpio \
  --dir opt/nvdla 755 \
  --move opt/drivers/opendla.ko opt/nvdla/opendla_stock.ko \
  --file opt/nvdla/opendla_quiet.ko $W/opendla_quiet.ko 644 \
  --file opt/nvdla/opendla_prof_q.ko $W/opendla_prof_q.ko 644 \
  --file opt/nvdla/opendla_prof_v.ko $W/opendla_prof_v.ko 644 \
  --file root/rl_board_m4 $BIN 755 \
  --file root/CU_SATACCEL/rl/rl_board $BIN 755 \
  --file root/rl_repeats.sh $REPO/board/ops/rl_repeats.sh 755 \
  --file root/rl_nvprof.sh $REPO/board/ops/rl_nvprof.sh 755 \
  --file etc/rl_image.txt $W/rl_image.txt 644

# Kernel with this initramfs (the private tree from PROGRESS 2026-12-03)
[ -f $K/.config ] || make -C $LINUXSRC O=$K ARCH=riscv CROSS_COMPILE=$X ariane_defconfig
$LINUXSRC/scripts/config --file $K/.config --set-str INITRAMFS_SOURCE $W/sysroot.cpio
make -C $LINUXSRC O=$K ARCH=riscv CROSS_COMPILE=$X olddefconfig > /dev/null
make -C $K ARCH=riscv CROSS_COMPILE=$X -j16 Image > $W/kernel_build.log 2>&1
echo "kernel $(cat $K/include/config/kernel.release)"

# OpenSBI firmware with the kernel as payload (ESP's ariane.mk, USE_OPENSBI=1, 78 MHz)
make -C $OPENSBI CROSS_COMPILE=$X BASE_FREQ=78 PLATFORM=esp-fpga \
  FW_PAYLOAD_PATH=$K/arch/riscv/boot/Image O=$W/opensbi-build > $W/opensbi_build.log 2>&1
cp $W/opensbi-build/platform/esp-fpga/firmware/fw_payload.bin $W/linux.bin
for f in top_rl.bit prom.bin riscv.dtb program.tcl socgen_esp; do ln -sfn $B/$f $W/$f; done
echo "linux.bin $(md5sum < $W/linux.bin | cut -c1-8) ($(stat -c %s $W/linux.bin) B; 11-05 image: $(stat -c %s $B/linux.bin) B)"
