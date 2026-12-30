#!/usr/bin/env bash
# $1 = Buildroot version. Builds the device image and writes its component list.
set -euo pipefail
V=$1; H=$PWD; t0=$SECONDS
rm -rf br   # the source folder of an earlier build. Its results stay in out-<version>
git clone -q --depth 1 -b "$V" https://github.com/buildroot/buildroot br
grep -vE 'GLOBAL_PATCH_DIR|HOST_QEMU|HOST_LINUX_HEADERS|KERNEL_CUSTOM_VERSION|ROOTFS_POST_IMAGE|POST_SCRIPT_ARGS' br/configs/qemu_arm_versatile_defconfig > br/.config
cat device.fragment >> br/.config; echo "BR2_ROOTFS_OVERLAY=\"$H/overlay\"" >> br/.config
cd br; make -s olddefconfig
grep -E 'BOOTLIN_ARMV5|KERNEL_LATEST|KERNEL_VERSION=|DROPBEAR=y|LIBCURL_CURL=y|MOSQUITTO=y' .config
make -s -j"$(($(nproc)+1))" > ../build.log 2>&1 || { tail -40 ../build.log; exit 1; }
make -s show-info > ../show-info.json
N=(); utils/generate-cyclonedx --help | grep -q project-name && N=(--project-name demo-device --project-version "$V")
utils/generate-cyclonedx -i ../show-info.json -o ../device.cdx.json "${N[@]}"
cd ..; rm -rf "out-$V"; mkdir "out-$V"
python3 kernel_files.py br/output/build/linux-[0-9]*/ > "out-$V/kernel-files.txt"; wc -l "out-$V/kernel-files.txt"
cp br/output/images/{zImage,versatile-pb.dtb,rootfs.ext2} device.cdx.json "out-$V/"
echo "$((SECONDS-t0))" > "out-$V/build-seconds.txt"; ls -la "out-$V"
