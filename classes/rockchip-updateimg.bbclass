# Pack standard Yocto / meta-rockchip deploy artifacts into Rockchip update.img
# (RKDevTool / upgrade_tool).
#
# Two early-boot models (board chooses via RK_UPDATEIMG_FLASH_IDBLOCK):
#
# A) Official-like (FLASH_IDBLOCK=0, typical RK3588 + New IDB MiniLoader):
#    loader.bin MiniLoader installs its own IDB during upgrade (like vendor
#    Ubuntu packages that have no "idblock" line). Then loads uboot @ 0x4000.
#    Set RK_UPDATEIMG_OMIT_BEFORE so GPT does not list loader1@0x40.
#
# B) Mainline SPL IDB (FLASH_IDBLOCK=1):
#    package-file "idblock" writes idbloader.img via DownloadIDB.
#
# Common:
#   loader.bin = rkbin MiniLoader (LDR ) — rkImageMaker / DownloadBoot
#   uboot.img  = u-boot.itb / u-boot.img
#   rootfs.img = rootfs (fitImage / extlinux often inside)
#
# Never use idbloader.img as loader.bin (RKDevTool ret=-9).

inherit rockchip-image

do_image_complete[depends] += "rk-binary-native:do_populate_sysroot ${RK_UPDATEIMG_EXTRA_DEPENDS}"

RK_UPDATEIMG_ENABLE ?= "1"
RK_UPDATEIMG_STRICT ?= "1"
RK_UPDATEIMG_IMAGE_TYPE ?= "wic"
RK_UPDATEIMG_ROOTFS_TYPE ?= "${RK_ROOTFS_TYPE}"
RK_UPDATEIMG_ROOTDEV ?= "PARTLABEL=root"
RK_UPDATEIMG_FIRMWARE_VER ?= "1.0"
RK_UPDATEIMG_TABLE_TYPE ?= "GPT"
RK_UPDATEIMG_OS_TYPE ?= "androidos"
# rkImageMaker only accepts RKOS|ANDROIDOS (not "linux"). Rockchip Linux SDKs
# also use androidos for update.img containers; this does not mean Android OS.
RK_UPDATEIMG_SOC ?= "auto"
RK_UPDATEIMG_PARAMETER_MODE ?= "gpt"
RK_UPDATEIMG_PARAMETER_CMDLINE ?= ""
RK_UPDATEIMG_MTD_PARTITIONS ?= ""
RK_UPDATEIMG_EXTRA_DEPENDS ?= "virtual/bootloader:do_deploy"
RK_UPDATEIMG_REQUIRED_IMAGES ?= "loader.bin rootfs.img"
RK_UPDATEIMG_OPTIONAL_IMAGES ?= "trust.img"
# 1 = write cold-boot IDB via package-file "idblock" (mainline idbloader).
# 0 = official-like: MiniLoader programs IDB itself (no idblock line).
RK_UPDATEIMG_FLASH_IDBLOCK ?= "1"
# Omit GPT partitions with start < this sector from parameter (hex). Independent
# of FLASH_IDBLOCK. Use with New IDB MiniLoader so loader1@0x40 is not listed
# (RKDevTool: "loader1 at 0x40 is front of idblock at 0x6AC"). Empty = off
# unless FLASH_IDBLOCK=1 (then defaults to RK_UPDATEIMG_NEW_IDB_START).
RK_UPDATEIMG_OMIT_BEFORE ?= ""
# Must match misc partition size in parameter (0x800 sectors x 512B = 1 MiB)
RK_UPDATEIMG_MISC_SIZE_KB ?= "1024"
RK_UPDATEIMG_CHECK_PARTITION_FIT ?= "1"
RK_UPDATEIMG_FIXED_PARTITIONS ?= ""
RK_UPDATEIMG_PACKAGE_IMAGES ?= "loader.bin idblock.img uboot.env uboot.img boot.img rootfs.img system.img vendor.img oem.img userdata.img recovery.img misc.img dtbo.img vbmeta.img parameter.img resource.img kernel.img"
# Prefer meta-rockchip SPL image name, then legacy idblock.img
RK_UPDATEIMG_IDBLOCK_CANDIDATES ?= "idbloader.img idblock.img"
# GPT names to drop / mark RESERVED when omitting early partitions.
RK_UPDATEIMG_IDBLOCK_SKIP_PARTS ?= "loader1 idb idblock"
RK_UPDATEIMG_NEW_IDB_START ?= "0x6AC"
# Default map covers meta-rockchip rockchip.wks partition names.
RK_UPDATEIMG_PARTITION_IMAGE_MAP ?= "\
root:rootfs.img \
rootfs:rootfs.img \
rootfsA:rootfs.img \
system:rootfs.img \
system_a:rootfs.img \
system_b:rootfs.img \
loader1:idblock.img \
loader2:uboot.img \
uboot:uboot.img \
uboot-env:uboot.env \
uboot_env:RESERVED \
v_storage:RESERVED \
reserved:RESERVED \
reserved1:RESERVED \
reserved2:RESERVED \
atf:RESERVED \
backup:RESERVED \
"
RK_UPDATEIMG_LOADER_CANDIDATES ?= "loader.bin MiniLoaderAll.bin mini_loader.bin"
RK_UPDATEIMG_UBOOT_CANDIDATES ?= "u-boot.itb uboot.img u-boot.img uboot-${MACHINE}.img u-boot-${MACHINE}.img ${UBOOT_SYMLINK} ${UBOOT_BINARY}"
RK_UPDATEIMG_BOOT_CANDIDATES ?= "boot.img zboot.img"
RK_UPDATEIMG_TRUST_CANDIDATES ?= "trust.img trust.bin"
RK_UPDATEIMG_ROOTFS_CANDIDATES ?= "${IMAGE_LINK_NAME}.${RK_UPDATEIMG_ROOTFS_TYPE} ${IMAGE_NAME}${IMAGE_NAME_SUFFIX}.${RK_UPDATEIMG_ROOTFS_TYPE} rootfs.img rootfs.${RK_UPDATEIMG_ROOTFS_TYPE}"
RK_UPDATEIMG_WIC_CANDIDATES ?= "${IMAGE_LINK_NAME}.${RK_UPDATEIMG_IMAGE_TYPE} ${IMAGE_NAME}${IMAGE_NAME_SUFFIX}.${RK_UPDATEIMG_IMAGE_TYPE}"
RK_UPDATEIMG_OUTPUT ?= "${IMAGE_LINK_NAME}.update.img"
RK_UPDATEIMG_LINK_NAME ?= "update.img"

rockchip_updateimg_hex_to_dec() {
    # bash/printf understand 0x...; busybox awk often treats "0x6AC" as 0
    printf "%d" "$1"
}

rockchip_updateimg_find_file() {
    result_var="$1"
    shift
    found=""
    for name in "$@"; do
        if [ -z "${name}" ]; then
            continue
        fi
        case "${name}" in
            /*)
                paths="${name}"
                ;;
            *)
                paths="${IMGDEPLOYDIR}/${name} ${DEPLOY_DIR_IMAGE}/${name}"
                ;;
        esac
        for path in ${paths}; do
            if [ -e "${path}" ]; then
                found="${path}"
                break 2
            fi
        done
    done
    eval ${result_var}="\"${found}\""
}

rockchip_updateimg_link_file() {
    link_name="$1"
    source_path="$2"
    if [ -z "${source_path}" ] || [ ! -e "${source_path}" ]; then
        return 1
    fi
    resolved=$(realpath "${source_path}") || return 1
    mkdir -p "${IMGDEPLOYDIR}"
    imgdeploy_real=$(realpath "${IMGDEPLOYDIR}")
    # Prefer same-dir basename symlink; otherwise copy. Avoid brittle
    # ../../ relative links that break after files are installed to deploy/.
    if [ "$(dirname "${resolved}")" = "${imgdeploy_real}" ]; then
        ln -sf "$(basename "${resolved}")" "${IMGDEPLOYDIR}/${link_name}"
    else
        cp -L "${resolved}" "${IMGDEPLOYDIR}/${link_name}"
    fi
}

rockchip_updateimg_resolve_partition_image() {
    part_name="$1"
    default_image="${part_name}.img"
    for item in ${RK_UPDATEIMG_PARTITION_IMAGE_MAP}; do
        key="${item%%:*}"
        value="${item#*:}"
        if [ "${key}" = "${part_name}" ]; then
            echo "${value}"
            return
        fi
    done
    case "${part_name}" in
        *_a|*_b)
            echo "${part_name%_*}.img"
            ;;
        *)
            echo "${default_image}"
            ;;
    esac
}

rockchip_updateimg_detect_soc() {
    loader="$1"
    if [ "${RK_UPDATEIMG_SOC}" != "auto" ] && [ -n "${RK_UPDATEIMG_SOC}" ]; then
        echo "${RK_UPDATEIMG_SOC}"
        return
    fi
    soc=$(hexdump -s 21 -n 4 -e '4/1 "%c"' "${loader}" 2>/dev/null | rev)
    if [ -n "${soc}" ]; then
        echo "${soc}"
    fi
}

rockchip_updateimg_gen_parameter() {
    if [ "${RK_UPDATEIMG_ENABLE}" != "1" ]; then
        bbnote "Rockchip update.img generation is disabled"
        return
    fi

    cd "${IMGDEPLOYDIR}"
    out="${IMAGE_LINK_NAME}.parameter"
    ln -sf "${out}" parameter

    case "${RK_UPDATEIMG_PARAMETER_MODE}" in
        gpt)
            rockchip_updateimg_find_file disk_image ${RK_UPDATEIMG_WIC_CANDIDATES}
            if [ -z "${disk_image}" ]; then
                bbfatal "Rockchip update.img requires a ${RK_UPDATEIMG_IMAGE_TYPE} disk image in gpt mode. Add '${RK_UPDATEIMG_IMAGE_TYPE}' to IMAGE_FSTYPES or adjust RK_UPDATEIMG_WIC_CANDIDATES."
            fi
            ;;
        manual|mtd)
            disk_image=""
            ;;
        *)
            bbfatal "Unsupported RK_UPDATEIMG_PARAMETER_MODE: ${RK_UPDATEIMG_PARAMETER_MODE}. Supported values are gpt, manual and mtd."
            ;;
    esac

    if [ -n "${disk_image}" ]; then
        echo "# IMAGE_NAME: $(basename ${disk_image})" > "${out}"
    else
        echo "# IMAGE_NAME: ${RK_UPDATEIMG_OUTPUT}" > "${out}"
    fi
    echo "FIRMWARE_VER: ${RK_UPDATEIMG_FIRMWARE_VER}" >> "${out}"
    echo "TYPE: ${RK_UPDATEIMG_TABLE_TYPE}" >> "${out}"

    if [ -n "${RK_UPDATEIMG_PARAMETER_CMDLINE}" ]; then
        echo "CMDLINE: ${RK_UPDATEIMG_PARAMETER_CMDLINE}" >> "${out}"
    elif [ "${RK_UPDATEIMG_PARAMETER_MODE}" = "manual" ]; then
        bbfatal "RK_UPDATEIMG_PARAMETER_CMDLINE must be set when RK_UPDATEIMG_PARAMETER_MODE = \"manual\"."
    elif [ "${RK_UPDATEIMG_PARAMETER_MODE}" = "mtd" ]; then
        if [ -z "${RK_UPDATEIMG_MTD_PARTITIONS}" ]; then
            bbfatal "RK_UPDATEIMG_MTD_PARTITIONS must be set when RK_UPDATEIMG_PARAMETER_MODE = \"mtd\"."
        fi
        echo "CMDLINE: mtdparts=rk29xxnand:${RK_UPDATEIMG_MTD_PARTITIONS}" >> "${out}"
    else
        echo -n "CMDLINE: mtdparts=rk29xxnand:" >> "${out}"

        for item in ${RK_UPDATEIMG_FIXED_PARTITIONS}; do
            name="${item%%:*}"
            rest="${item#*:}"
            start="${rest%%:*}"
            size="${rest#*:}"
            printf "0x%08x@0x%08x(%s)," ${size} ${start} ${name} >> "${out}"
        done

        if [ "${RK_UPDATEIMG_PARAMETER_MODE}" = "gpt" ]; then
            omit_before=0
            do_omit=0
            if [ -n "${RK_UPDATEIMG_OMIT_BEFORE}" ]; then
                omit_before=$(rockchip_updateimg_hex_to_dec "${RK_UPDATEIMG_OMIT_BEFORE}")
                do_omit=1
            elif [ "${RK_UPDATEIMG_FLASH_IDBLOCK}" = "1" ]; then
                omit_before=$(rockchip_updateimg_hex_to_dec "${RK_UPDATEIMG_NEW_IDB_START}")
                do_omit=1
            fi
            sgdisk -p "${disk_image}" | grep -E "^ +[0-9]" | while read line; do
                name=$(echo ${line} | awk '{print $7}')
                start=$(echo ${line} | awk '{print $2}')
                end=$(echo ${line} | awk '{print $3}')
                size=$(expr ${end} - ${start} + 1)
                if [ -z "${name}" ] || [ -z "${start}" ] || [ -z "${size}" ]; then
                    continue
                fi
                if [ "${do_omit}" = "1" ]; then
                    skip_part=0
                    for skip in ${RK_UPDATEIMG_IDBLOCK_SKIP_PARTS}; do
                        if [ "${name}" = "${skip}" ]; then
                            skip_part=1
                            break
                        fi
                    done
                    if [ "${skip_part}" = "1" ]; then
                        bbnote "Rockchip update.img: omit '${name}' from parameter (early/IDB skip)"
                        continue
                    fi
                    if [ "${omit_before}" -gt 0 ] && [ "${start}" -lt "${omit_before}" ]; then
                        bbnote "Rockchip update.img: omit '${name}'@${start} from parameter (before ${omit_before})"
                        continue
                    fi
                fi
                printf "0x%08x@0x%08x(%s)," ${size} ${start} ${name} >> "${out}"
            done
        fi
        echo >> "${out}"
    fi
    echo "root: ${RK_UPDATEIMG_ROOTDEV}" >> "${out}"
    if [ -n "${RK_ROOTDEV_UUID}" ]; then
        root_part=$(echo "${RK_UPDATEIMG_ROOTDEV}" | sed 's/^PARTLABEL=//')
        echo "uuid:${root_part}=${RK_ROOTDEV_UUID}" >> "${out}"
    fi
}

rockchip_updateimg_parse_partition_size_sectors() {
    part="$1"
    param_file="$2"
    line=$(grep -E "^CMDLINE:" "${param_file}" | tr ',' '\n' | grep -E "\\(${part}(:[^)]*)?\\)" | head -1)
    if [ -z "${line}" ]; then
        return 1
    fi
    size_hex=$(echo "${line}" | grep -oE '0x[0-9a-fA-F]+' | head -1)
    if [ -z "${size_hex}" ]; then
        return 1
    fi
    awk -v hex="${size_hex}" 'BEGIN { printf "%d\n", strtonum(hex) }' 2>/dev/null || printf "%d" "${size_hex}"
}

# afptool / RKDevTool use uint32 sizes; blobs >= 4GiB silently wrap and truncate on flash.
RK_UPDATEIMG_MAX_BLOB_BYTES ?= "4294967295"

rockchip_updateimg_check_blob_uint32_limit() {
    cd "${IMGDEPLOYDIR}"
    limit=${RK_UPDATEIMG_MAX_BLOB_BYTES}
    for img in loader.bin idblock.img uboot.img boot.img trust.img misc.img rootfs.img; do
        if [ ! -e "${img}" ]; then
            continue
        fi
        file_size=$(stat -c%s "${img}" 2>/dev/null || stat -f%z "${img}")
        if [ "${file_size}" -gt "${limit}" ]; then
            bbfatal "Rockchip update.img: ${img} is ${file_size} bytes (>${limit}). afptool/RKDevTool truncate partition blobs at 4GiB (uint32); flash would succeed but corrupt the FS. Keep each packaged image under 4GiB (e.g. SCP large models after boot)."
        fi
    done
}

rockchip_updateimg_check_partition_sizes() {
    if [ "${RK_UPDATEIMG_CHECK_PARTITION_FIT}" != "1" ]; then
        return
    fi

    cd "${IMGDEPLOYDIR}"
    param="${IMAGE_LINK_NAME}.parameter"
    if [ -L parameter ]; then
        param=$(readlink -f parameter)
    elif [ -f parameter ]; then
        param=parameter
    fi
    if [ ! -f "${param}" ]; then
        bbnote "Rockchip update.img: skip partition fit check, parameter file missing"
        return
    fi

    for mapping in \
        "uboot:uboot.img" \
        "loader2:uboot.img" \
        "boot:boot.img" \
        "misc:misc.img" \
        "rootfs:rootfs.img" \
        "rootfsA:rootfs.img" \
    ; do
        part="${mapping%%:*}"
        img="${mapping#*:}"
        if [ ! -e "${img}" ]; then
            continue
        fi
        sectors=$(rockchip_updateimg_parse_partition_size_sectors "${part}" "${param}") || continue
        if [ "${sectors}" -le 0 ]; then
            continue
        fi
        max_bytes=$(awk -v s="${sectors}" 'BEGIN { printf "%d", s * 512 }')
        file_size=$(stat -c%s "${img}" 2>/dev/null || stat -f%z "${img}")
        if [ "${file_size}" -gt "${max_bytes}" ]; then
            bbfatal "Rockchip update.img: ${img} is ${file_size} bytes but parameter partition '${part}' allows only ${max_bytes} bytes (${sectors} x 512B sectors). Enlarge '${part}' in RK_UPDATEIMG_PARAMETER_CMDLINE (e.g. boot: 0x10000=32MiB, 0x40000=128MiB) and move later partitions forward."
        fi
        bbnote "Rockchip update.img: ${img} (${file_size} bytes) fits in '${part}' (${max_bytes} bytes)"
    done
}

rockchip_updateimg_prepare_misc() {
    cd "${IMGDEPLOYDIR}"
    if [ -f misc.img ] || [ -L misc.img ]; then
        return
    fi
    bbnote "Creating empty misc.img (${RK_UPDATEIMG_MISC_SIZE_KB} KiB) for Rockchip update.img"
    dd if=/dev/zero of=misc.img bs=1024 count=${RK_UPDATEIMG_MISC_SIZE_KB} 2>/dev/null
}

rockchip_updateimg_prepare_files() {
    cd "${IMGDEPLOYDIR}"

    rockchip_updateimg_prepare_misc

    rockchip_updateimg_find_file loader_src ${RK_UPDATEIMG_LOADER_CANDIDATES}
    if [ -z "${loader_src}" ] || [ ! -e "${loader_src}" ]; then
        loader_src=$(ls -1 "${DEPLOY_DIR_IMAGE}"/loader.bin-* 2>/dev/null | head -1)
    fi
    rockchip_updateimg_find_file uboot_src ${RK_UPDATEIMG_UBOOT_CANDIDATES}
    if [ -z "${uboot_src}" ] || [ ! -e "${uboot_src}" ]; then
        uboot_src=$(ls -1 "${DEPLOY_DIR_IMAGE}"/uboot*.img "${DEPLOY_DIR_IMAGE}"/u-boot*.img "${DEPLOY_DIR_IMAGE}"/u-boot*.itb 2>/dev/null | head -1)
    fi
    rockchip_updateimg_find_file boot_src ${RK_UPDATEIMG_BOOT_CANDIDATES}
    rockchip_updateimg_find_file trust_src ${RK_UPDATEIMG_TRUST_CANDIDATES}
    rockchip_updateimg_find_file idblock_src ${RK_UPDATEIMG_IDBLOCK_CANDIDATES}
    if [ -z "${idblock_src}" ] || [ ! -e "${idblock_src}" ]; then
        idblock_src=$(ls -1 "${DEPLOY_DIR_IMAGE}"/idbloader.img* "${DEPLOY_DIR_IMAGE}"/idblock.img* 2>/dev/null | head -1)
    fi
    rockchip_updateimg_find_file rootfs_src ${RK_UPDATEIMG_ROOTFS_CANDIDATES}

    rockchip_updateimg_link_file loader.bin "${loader_src}" || true
    rockchip_updateimg_link_file uboot.img "${uboot_src}" || true
    rockchip_updateimg_link_file boot.img "${boot_src}" || true
    rockchip_updateimg_link_file trust.img "${trust_src}" || true
    rockchip_updateimg_link_file idblock.img "${idblock_src}" || true
    rockchip_updateimg_link_file rootfs.img "${rootfs_src}" || true

    for image_name in ${RK_UPDATEIMG_PACKAGE_IMAGES}; do
        if [ -f "${image_name}" ] || [ -L "${image_name}" ]; then
            continue
        fi
        case "${image_name}" in
            loader.bin|idblock.img|uboot.img|boot.img|trust.img|rootfs.img|misc.img)
                continue
                ;;
        esac
        if [ -f "${DEPLOY_DIR_IMAGE}/${image_name}" ] || [ -L "${DEPLOY_DIR_IMAGE}/${image_name}" ]; then
            rockchip_updateimg_link_file "${image_name}" "${DEPLOY_DIR_IMAGE}/${image_name}" || true
        fi
    done

    # RKDevTool DownloadBoot requires MiniLoader ("LDR "/"BOOT"), not U-Boot idbloader.
    if [ -e loader.bin ]; then
        loader_magic=$(dd if=loader.bin bs=4 count=1 2>/dev/null || true)
        case "${loader_magic}" in
            "LDR "|"BOOT")
                bbnote "Rockchip update.img: loader.bin is MiniLoader (DownloadBoot only), magic='${loader_magic}'"
                ;;
            *)
                if [ "${RK_UPDATEIMG_STRICT}" = "1" ]; then
                    bbfatal "loader.bin magic '${loader_magic}' is not a Rockchip MiniLoader (expected 'LDR ' or 'BOOT'). Do not use idbloader.img as update.img bootloader — pack MiniLoader via rkbin boot_merger."
                else
                    bbwarn "loader.bin magic '${loader_magic}' is not a Rockchip MiniLoader; RKDevTool may fail with create image object failed / ret=-9"
                fi
                ;;
        esac
    fi

    # Cold-boot IDB must be SPL idbloader (RKNS/RKSS/...), never MiniLoader.
    if [ "${RK_UPDATEIMG_FLASH_IDBLOCK}" = "1" ] && [ -e idblock.img ]; then
        idb_magic=$(dd if=idblock.img bs=4 count=1 2>/dev/null || true)
        case "${idb_magic}" in
            "LDR "|"BOOT")
                if [ "${RK_UPDATEIMG_STRICT}" = "1" ]; then
                    bbfatal "idblock.img magic '${idb_magic}' looks like MiniLoader. Cold boot IDB must be idbloader.img (meta-rockchip SPL), not loader.bin."
                else
                    bbwarn "idblock.img magic '${idb_magic}' looks like MiniLoader; cold boot will likely fail"
                fi
                ;;
            *)
                bbnote "Rockchip update.img: idblock.img is cold-boot IDB/SPL (from idbloader), magic='${idb_magic}'"
                ;;
        esac
    fi

    for image_name in ${RK_UPDATEIMG_REQUIRED_IMAGES}; do
        if [ ! -f "${image_name}" ] && [ ! -L "${image_name}" ]; then
            if [ "${RK_UPDATEIMG_STRICT}" = "1" ]; then
                bbfatal "Required Rockchip update image input is missing: ${image_name}"
            else
                bbwarn "Required Rockchip update image input is missing: ${image_name}"
                return 1
            fi
        fi
    done

    for image_name in ${RK_UPDATEIMG_OPTIONAL_IMAGES}; do
        if [ ! -f "${image_name}" ] && [ ! -L "${image_name}" ]; then
            bbnote "Optional Rockchip update image input is missing: ${image_name}"
        fi
    done
}

rockchip_updateimg_gen_package_file() {
    cd "${IMGDEPLOYDIR}"
    out="${IMAGE_LINK_NAME}.package-file"
    ln -sf "${out}" package-file

    omit_early=0
    if [ -n "${RK_UPDATEIMG_OMIT_BEFORE}" ] || [ "${RK_UPDATEIMG_FLASH_IDBLOCK}" = "1" ]; then
        omit_early=1
    fi

    printf '# IMAGE_NAME: %s\n' "${RK_UPDATEIMG_OUTPUT}" > "${out}"
    if [ "${RK_UPDATEIMG_FLASH_IDBLOCK}" = "1" ]; then
        printf '# cold-boot IDB: idblock=idbloader (DownloadIDB)\n' >> "${out}"
    else
        printf '# cold-boot IDB: MiniLoader self-program (official-like, no idblock)\n' >> "${out}"
    fi
    printf 'package-file\tpackage-file\n' >> "${out}"
    printf 'bootloader\tloader.bin\n' >> "${out}"
    if [ "${RK_UPDATEIMG_FLASH_IDBLOCK}" = "1" ]; then
        if [ -r idblock.img ] || [ -L idblock.img ]; then
            printf 'idblock\tidblock.img\n' >> "${out}"
        elif [ "${RK_UPDATEIMG_STRICT}" = "1" ]; then
            bbfatal "Rockchip update.img requires idblock.img when RK_UPDATEIMG_FLASH_IDBLOCK = \"1\"."
        else
            bbwarn "Rockchip update.img: idblock.img missing, eMMC may not boot after upgrade"
        fi
    fi
    printf 'parameter\tparameter\n' >> "${out}"

    grep -oE '\([^)^:]*' parameter | tr -d '(' | sed 's/:grow$//' | while read name; do
        [ -n "${name}" ] || continue
        image=$(rockchip_updateimg_resolve_partition_image "${name}")
        if [ "${omit_early}" = "1" ]; then
            for skip in ${RK_UPDATEIMG_IDBLOCK_SKIP_PARTS}; do
                if [ "${name}" = "${skip}" ]; then
                    image="RESERVED"
                    break
                fi
            done
        fi
        if [ "${image}" = "RESERVED" ]; then
            printf '%s\tRESERVED\n' "${name}" >> "${out}"
        elif [ -r "${image}" ] || [ -L "${image}" ]; then
            printf '%s\t%s\n' "${name}" "${image}" >> "${out}"
        else
            bbwarn "Rockchip update.img: partition ${name} maps to ${image}, file missing"
        fi
    done
}

rockchip_updateimg_pack() {
    if [ "${RK_UPDATEIMG_ENABLE}" != "1" ]; then
        return
    fi

    rockchip_updateimg_prepare_files || return
    rockchip_updateimg_gen_package_file
    rockchip_updateimg_check_blob_uint32_limit
    rockchip_updateimg_check_partition_sizes

    cd "${IMGDEPLOYDIR}"
    PSEUDO_DISABLED=1 ${STAGING_BINDIR_NATIVE}/afptool -pack ./ update.raw.img || bbfatal "afptool failed while packing Rockchip update.raw.img"

    soc=$(rockchip_updateimg_detect_soc loader.bin)
    if [ -z "${soc}" ]; then
        bbfatal "Cannot detect Rockchip SoC ID from loader.bin. Set RK_UPDATEIMG_SOC explicitly, for example RK_UPDATEIMG_SOC = \"350F\" for RK3506."
    fi

    PSEUDO_DISABLED=1 ${STAGING_BINDIR_NATIVE}/rkImageMaker -RK${soc} loader.bin update.raw.img "${RK_UPDATEIMG_OUTPUT}" -os_type:${RK_UPDATEIMG_OS_TYPE} || bbfatal "rkImageMaker failed while creating ${RK_UPDATEIMG_OUTPUT}"
    ln -sf "${RK_UPDATEIMG_OUTPUT}" "${RK_UPDATEIMG_LINK_NAME}"
    rm -f update.raw.img
    bbnote "Rockchip update.img: packed ${RK_UPDATEIMG_OUTPUT} (SoC=${soc}, FLASH_IDBLOCK=${RK_UPDATEIMG_FLASH_IDBLOCK})"
}

rockchip_updateimg_cleanup() {
    rm -f ${IMGDEPLOYDIR}/update.raw.img
    rm -f ${IMGDEPLOYDIR}/package-file ${IMGDEPLOYDIR}/*.package-file
    rm -f ${IMGDEPLOYDIR}/parameter ${IMGDEPLOYDIR}/*.parameter
    rm -f ${IMGDEPLOYDIR}/${RK_UPDATEIMG_OUTPUT} ${IMGDEPLOYDIR}/${RK_UPDATEIMG_LINK_NAME}
}

IMAGE_POSTPROCESS_COMMAND:append = " rockchip_updateimg_gen_parameter; rockchip_updateimg_pack;"
do_clean[postfuncs] += "rockchip_updateimg_cleanup"
do_cleanall[postfuncs] += "rockchip_updateimg_cleanup"
