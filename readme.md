# 编译说明

- 本人的操作系统是x86的ubuntu24.04

## 编译前的准备

```bash
sudo apt update
sudo apt install -y \
  gcc-riscv64-linux-gnu binutils-riscv64-linux-gnu \
  gcc-13-loongarch64-linux-gnu binutils-loongarch64-linux-gnu \
  qemu-system-misc qemu-utils

```

- 还需要下载最小系统盘
```bash
https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/riscv64/

https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/loongarch64/
```

- 编译指令

```bash
RISCV_ROOTFS_DIR=images/rootfs-riscv64-alpine ./build_kernel_and_disk.sh --arch riscv --disk-mode rootfs
LOONGARCH_ROOTFS_DIR=images/rootfs-loongarch64-alpine ./build_kernel_and_disk.sh --arch loongarch --disk-mode rootfs

```

## 内核的启动

- 先在架构层选择不同的boot代码,然后进入统一的启动函数`init/main.c`

- 对于riscv来说
  - 先是`arch/riscv/kernel/head.S`
  
- 对于loongarch来说
  - 先是`arch/loongarch/kernel/head.S`