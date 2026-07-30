# meta-rockchip-updateimg

可复用的 Yocto layer：把 **标准 Yocto / meta-rockchip 产物** 打成 Rockchip `update.img`，供 RKDevTool / `upgrade_tool` 烧录。

## 职责边界

| 组件 | 职责 |
|------|------|
| **BSP**（meta-rockchip + 板级层） | 内核、U-Boot、`idbloader.img`、WIC 分区 |
| **rkbin**（板级 bbappend 可选） | `boot_merger` → `loader.bin`（MiniLoader，仅烧录用） |
| **本层** | `afptool` / `rkImageMaker` + `parameter` / `package-file` / `update.img` |

本层**不**替代厂商 Ubuntu 整包；也不要求拷贝厂家 `MiniLoaderAll.bin`。MiniLoader 与 `ddr-*.bin` 同属开源 [rkbin](https://github.com/rockchip-linux/rkbin)。

## 标准启动模型（meta-rockchip SPL）

```
烧录会话:  Maskrom ──DownloadBoot──► MiniLoader(loader.bin, rkbin)
冷启动:    BootROM ──DownloadIDB──► idbloader.img (DDR TPL + SPL)
                └──► u-boot.itb @ loader2
                └──► rootfs (fitImage / extlinux)
```

| 文件 | 来源 | 作用 |
|------|------|------|
| `loader.bin` | rkbin `boot_merger` | RKDevTool DownloadBoot / `rkImageMaker` 头；**不是** mainline 冷启动主体 |
| `idblock.img` | 部署名常为 `idbloader.img` | 冷启动 IDB（`RK_UPDATEIMG_FLASH_IDBLOCK=1` 时写入） |
| `uboot.img` | `u-boot.itb` 等 | U-Boot（常含 ATF/OP-TEE） |
| `rootfs.img` | ext4 rootfs | 根文件系统 |

**禁止**把 `idbloader.img` 当作 `loader.bin`（会 `ret=-9`）。  
**禁止**让 `idblock.img` 变成 MiniLoader 副本（冷启动会挂）。

## 快速接入

```bitbake
BBLAYERS += "${TOPDIR}/../meta-rockchip-updateimg"
```

```bitbake
inherit core-image
inherit rockchip-updateimg

IMAGE_FSTYPES += "wic ext4"

RK_UPDATEIMG_SOC = "auto"
RK_UPDATEIMG_FLASH_IDBLOCK = "1"
RK_UPDATEIMG_REQUIRED_IMAGES = "loader.bin idblock.img uboot.img rootfs.img"
```

板级需部署 MiniLoader（示例：`rockchip-rkbin` + `boot_merger`）以及 U-Boot 的 `idbloader.img` / `u-boot.itb`。

> **RK3506**：loader 内 SoC tag 为 **`350F`**。保持 `RK_UPDATEIMG_SOC = "auto"`，勿写 `RK35`。

## GPT + New IDB（RK3588）

`RK3588MINIALL.ini` 含 `NEWIDB=true`，IDB 约在扇区 `0x6AC`。若 parameter 仍声明 `loader1@0x40`，RKDevTool 会报：

`loader1 at 0x40 is front of idblock ... destroied`

本层在 `FLASH_IDBLOCK=1` 时会：

- 从 parameter **去掉** `loader1` / 起始 `< 0x6AC` 的分区
- 仅通过 package-file 的 **`idblock`** 写入 `idbloader`
- `loader2` / `rootfsA` 等仍按 WIC GPT 烧录

这与用 `dd` 写整盘 `.wic`（idbloader 在 0x40）是两条合法路径；`update.img` + New IDB MiniLoader 必须走 DownloadIDB。

## 关于 `RK_UPDATEIMG_OS_TYPE = "androidos"`

只表示 `rkImageMaker` 容器格式（仅接受 `RKOS|ANDROIDOS`），**不是** Android 系统。官方 Linux SDK 同样使用 `androidos`。

## 主要变量

| 变量 | 默认 | 说明 |
|------|------|------|
| `RK_UPDATEIMG_ENABLE` | `1` | 是否生成 update.img |
| `RK_UPDATEIMG_SOC` | `auto` | 从 MiniLoader 偏移 21 读；RK3506=`350F`，RK3588=`3588` |
| `RK_UPDATEIMG_FLASH_IDBLOCK` | `1` | 用 `idblock` 写冷启动 IDB |
| `RK_UPDATEIMG_IDBLOCK_CANDIDATES` | `idbloader.img idblock.img` | 优先 meta-rockchip SPL 名 |
| `RK_UPDATEIMG_PARAMETER_MODE` | `gpt` | 从 WIC GPT 生成 parameter |
| `RK_UPDATEIMG_REQUIRED_IMAGES` | `loader.bin rootfs.img` | 缺失则失败 |
| `RK_UPDATEIMG_OPTIONAL_IMAGES` | `trust.img` | 缺失仅提示 |
| `RK_UPDATEIMG_CHECK_PARTITION_FIT` | `1` | 镜像是否塞进分区 |

默认 `RK_UPDATEIMG_PARTITION_IMAGE_MAP` 已覆盖 `rockchip.wks` 的 `loader1`/`loader2`/`rootfsA` 等名。

## 输出

```
tmp/deploy/images/<MACHINE>/
├── update.img
├── *.update.img
├── *.wic / *.wic.bmap
├── idbloader.img / u-boot.itb / loader.bin
└── *.ext4
```

## 工具

- **afptool**：neo-technologies/rockchip-mkbootimg
- **rkImageMaker**：Rockchip SDK 预编译二进制
- **rkbin**：MiniLoader / DDR 二进制来源（板级部署）
