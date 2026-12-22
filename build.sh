#!/usr/bin/env bash

# Build Camellian Kernel (4.14.186). Usage: bash build.sh [defconfig]
# Stop on errors, unset variables and failed pipes
set -Eeuo pipefail
# Show the failing line and command
trap 'rc=$?; echo "${R:-}[ERROR]${N:-} line ${LINENO}: "${BASH_COMMAND}" exited with status ${rc}" >&2' ERR

# Colours (NO_COLOR=1 to disable)
if [ -t 1 ] && [ -t 2 ] && [ -z "${NO_COLOR:-}" ]; then
    R=$'\e[1;31m' G=$'\e[1;32m' Y=$'\e[1;33m' B=$'\e[1;34m'
    M=$'\e[1;35m' C=$'\e[1;36m' N=$'\e[0m'
else
    R="" G="" Y="" B="" M="" C="" N=""
fi

# Colour for tool output (apt, git, versions); reset on any exit
tool_on()  { printf '%s' "${N:+$'\e[0;36m'}"; }
tool_off() { printf '%s' "$N"; }
trap 'printf "%s" "${N:-}"' EXIT

# Message helpers: section header, info, warning, fatal error
step() { printf '\n%s==================== %s ====================%s\n' "$M" "$*" "$N"; }
info() { printf '%s[*]%s %s\n' "$G" "$N" "$*"; }
warn() { printf '%s[!] %s%s\n' "$Y" "$*" "$N" >&2; }
die()  { printf '%s[x] %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

# Prompt the user; Enter returns the default (result in $REPLY)
ask() {
    local prompt="$1" default="${2-}"
    printf '%s%s%s' "$C" "$prompt" "$N" >&2
    IFS= read -r REPLY || REPLY=""
    REPLY="${REPLY:-$default}"
}

# Run from the kernel source root
KERNEL_DIR="$(pwd)"
WORKSPACE="$KERNEL_DIR"

# Target arch, compiler version and build time limit (minutes)
export ARCH=arm64
export CLANG_VERSION=clang-r383902
BUILD_TIMEOUT_MIN="${BUILD_TIMEOUT_MIN:-180}"

CFG_DIR="arch/arm64/configs"

# Defconfig menu, esp is default
mapfile -t DEFCONFIG_OPTIONS < <(
    find "$CFG_DIR" -maxdepth 1 -type f -name '*_defconfig' -printf '%f\n' \
        | grep -i 'camellian' \
        | grep -iv 'debug' \
        | sort
)

if printf '%s\n' "${DEFCONFIG_OPTIONS[@]}" | grep -qx 'camellian_esp_defconfig'; then
    _reordered=(camellian_esp_defconfig)
    for _c in "${DEFCONFIG_OPTIONS[@]}"; do
        [ "$_c" = "camellian_esp_defconfig" ] && continue
        _reordered+=("$_c")
    done
    DEFCONFIG_OPTIONS=("${_reordered[@]}")
    unset _reordered _c
fi

CUSTOM_INDEX=$(( ${#DEFCONFIG_OPTIONS[@]} + 1 ))

# Ask for a defconfig by name (3 tries, "_defconfig" may be omitted)
ask_custom_defconfig() {
    local name tries
    for tries in 1 2 3; do
        ask "Custom defconfig name (file in $CFG_DIR): " ""
        name="$(basename -- "$REPLY")"
        [ -n "$name" ] || die "No defconfig name given."
        if [ -f "$CFG_DIR/$name" ]; then
            DEFCONFIG="$name"
            info "Using $CFG_DIR/$DEFCONFIG"
            return 0
        elif [ -f "$CFG_DIR/${name}_defconfig" ]; then
            DEFCONFIG="${name}_defconfig"
            info "Using $CFG_DIR/$DEFCONFIG"
            return 0
        fi
        warn "Not found: $CFG_DIR/$name"
    done
    die "Custom defconfig not found."
}

# Numbered defconfig menu; Enter selects option 1
choose_defconfig() {
    local i choice
    {
        echo "${B}Select Camellian defconfig:${N}"
        for i in "${!DEFCONFIG_OPTIONS[@]}"; do
            if [ "$i" -eq 0 ]; then
                printf ' %s%d) %s (default)%s\n' "$G" \
                    $((i + 1)) "${DEFCONFIG_OPTIONS[$i]}" "$N"
            else
                printf ' %d) %s\n' \
                    $((i + 1)) "${DEFCONFIG_OPTIONS[$i]}"
            fi
        done
        printf ' %d) Custom defconfig\n' "$CUSTOM_INDEX"
    } >&2

    while true; do
        ask "Choice [1]: " 1
        choice="$REPLY"
        if [[ "$choice" =~ ^[0-9]+$ ]]; then
            choice=$((10#$choice))
            if [ "$choice" -ge 1 ] && [ "$choice" -le "$CUSTOM_INDEX" ]; then
                break
            fi
        fi
        warn "Invalid choice: $REPLY"
    done

    if [ "$choice" -eq "$CUSTOM_INDEX" ]; then
        ask_custom_defconfig
    else
        DEFCONFIG="${DEFCONFIG_OPTIONS[$((choice - 1))]}"
    fi
}

# Check the source tree and pick the defconfig
# (argument > DEFCONFIG variable > menu)
step "Checkout Kernel"

[ -f Makefile ] && [ -d "$CFG_DIR" ] && grep -q '^VERSION' Makefile || die "Run from kernel source root."
info "Kernel source: $KERNEL_DIR"

DEFCONFIG="${1:-${DEFCONFIG:-}}"
if [ -z "$DEFCONFIG" ]; then
    choose_defconfig
fi
export DEFCONFIG
info "DEFCONFIG = $DEFCONFIG"

# Artifacts on/off: ARTIFACT=on|off, otherwise ask (default off)
ARTIFACT="${ARTIFACT:-}"
if [ -z "$ARTIFACT" ]; then
    ask "Artifacts save? [y/N]: " n
    ARTIFACT="$REPLY"
fi
case "${ARTIFACT,,}" in
    y|yes|on|1) ARTIFACT=on ;;
    n|no|off|0) ARTIFACT=off ;;
    *) die "Invalid ARTIFACT value: $ARTIFACT (use on or off)" ;;
esac
info "ARTIFACT = $ARTIFACT"

info "Recommended OS: Ubuntu 22.04 or 24.04 (x86_64)."

# The prebuilt toolchains only run on x86_64
[ "$(uname -m)" = "x86_64" ] || die "Prebuilt toolchains require x86_64."

if [ -f .config ] || [ -d include/config ]; then
    warn "Existing source config detected."
    warn "O=out builds use the out directory."
fi

# Use sudo only when not root
if [ "$(id -u)" -eq 0 ]; then
    SUDO=""
else
    SUDO="sudo"
fi

# Dependencies
step "Install Dependencies"

tool_on
# Packages needed for the build
$SUDO apt-get update
$SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y \
    bc bison build-essential ccache \
    curl flex git libelf-dev libssl-dev \
    libncurses-dev lld make \
    python3 rsync unzip zip \
    device-tree-compiler \
    gcc g++ liblz4-tool

tool_off
# Toolchains
step "Checkout AOSP Clang R383902"

# AOSP Clang r383902: shallow, sparse fetch of one pinned commit
CLANG_REPO="https://github.com/msft-mirror-aosp/platform.prebuilts.clang.host.linux-x86.git"
CLANG_REF="4114ce222c83ba93e9c12c91c6ced2541b28f88c"
CLANG_SRC="$WORKSPACE/toolchain-src/clang"

tool_on
if [ -e "$CLANG_SRC/clang-r383902/bin/ld.lld" ]; then
    info "Clang source already present."
else
    rm -rf "$CLANG_SRC"
    mkdir -p "$CLANG_SRC"
    git -C "$CLANG_SRC" init -q
    git -C "$CLANG_SRC" remote add origin "$CLANG_REPO"
    git -C "$CLANG_SRC" sparse-checkout init --cone
    git -C "$CLANG_SRC" sparse-checkout set clang-r383902
    git -C "$CLANG_SRC" fetch --depth=1 --filter=blob:none origin "$CLANG_REF"
    git -C "$CLANG_SRC" \
        -c advice.detachedHead=false checkout --detach FETCH_HEAD
fi

tool_off
step "Checkout Android GCC 4.9"

# GCC 4.9 cross tools (binutils and CROSS_COMPILE prefix)
GCC_REPO="https://github.com/LineageOS/android_prebuilts_gcc_linux-x86_aarch64_aarch64-linux-android-4.9.git"
GCC_SRC="$WORKSPACE/toolchain-src/gcc"

tool_on
if [ -e "$GCC_SRC/bin/aarch64-linux-androidkernel-gcc" ]; then
    info "GCC source already present."
else
    rm -rf "$GCC_SRC"
    git clone --depth 1 \
        --branch lineage-19.1 \
        "$GCC_REPO" "$GCC_SRC"
fi

tool_off
step "Setup Toolchains"

# Copy the toolchains into prebuilts/ (skipped if already there)
cd "$WORKSPACE"
mkdir -p prebuilts/clang/host/linux-x86
mkdir -p prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9

if [ ! -e prebuilts/clang/host/linux-x86/clang-r383902/bin/ld.lld ]; then
    cp -a toolchain-src/clang/clang-r383902 \
        prebuilts/clang/host/linux-x86/
fi

if [ ! -e prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin/aarch64-linux-androidkernel-gcc ]; then
    cp -a toolchain-src/gcc/. \
        prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/
fi

CLANG_BIN="$WORKSPACE/prebuilts/clang/host/linux-x86/clang-r383902/bin"
GCC_BIN="$WORKSPACE/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin"

# Make sure the tools exist and are executable
chmod +x "$CLANG_BIN/clang"
test -x "$CLANG_BIN/clang"
test -x "$CLANG_BIN/ld.lld"
test -x "$GCC_BIN/aarch64-linux-androidkernel-gcc"

export PATH="$GCC_BIN:$CLANG_BIN:$PATH"

echo "${C}=== CLANG ===${N}"
tool_on
"$CLANG_BIN/clang" --version
tool_off
echo "${C}=== LLD ===${N}"
tool_on
"$CLANG_BIN/ld.lld" --version
tool_off
echo "${C}=== GCC ===${N}"
tool_on
"$GCC_BIN/aarch64-linux-androidkernel-gcc" --version
tool_off

step "Verify Source"

# Print source details before building
echo "${C}=== KERNEL VERSION ===${N}"
grep -E '^(VERSION|PATCHLEVEL|SUBLEVEL|EXTRAVERSION)' Makefile

echo "${C}=== DEFCONFIG ===${N}"
test -f "arch/arm64/configs/$DEFCONFIG"
echo "$DEFCONFIG"

echo "${C}=== TOOLCHAIN CONFIG ===${N}"
cat build.config.mtk.aarch64

# Build
step "Build Kernel"

# Put the toolchains in PATH
CLANG_DIR="$WORKSPACE/prebuilts/clang/host/linux-x86/clang-r383902"
GCC_BIN="$WORKSPACE/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9/bin"

export PATH="$CLANG_DIR/bin:$GCC_BIN:$PATH"
export LD_LIBRARY_PATH="$CLANG_DIR/lib64:${LD_LIBRARY_PATH:-}"

CROSS_COMPILE="$GCC_BIN/aarch64-linux-androidkernel-"

# Options shared by the make calls below.
# Empty LOCALVERSION= avoids the "+" suffix from a dirty git tree.
BUILD_ARGS=(
    -j"$(nproc)"
    O=out
    ARCH=arm64
    LOCALVERSION=
    CC=clang
    LD=ld.lld
    NM=llvm-nm
    OBJCOPY=llvm-objcopy
    AR=llvm-ar
    OBJDUMP=llvm-objdump
    STRIP=llvm-strip
    CLANG_TRIPLE=aarch64-linux-gnu-
    CROSS_COMPILE="$CROSS_COMPILE"
)

# Create out/.config from the defconfig
echo "${C}=== GENERATING CONFIG ===${N}"
make "${BUILD_ARGS[@]}" "$DEFCONFIG"

# Export userspace headers to out/usr/include
echo "${C}=== INSTALLING KERNEL HEADERS ===${N}"
make O=out ARCH=arm64 headers_install

echo "${C}=== VERIFYING INSTALLED HEADERS ===${N}"
test -f out/usr/include/linux/unistd.h
echo "Headers installed successfully: out/usr/include/"

# Build Image.gz-dtb; the log is also saved to build.log
echo "${C}=== BUILDING KERNEL ===${N}"
timeout "${BUILD_TIMEOUT_MIN}m" \
    make "${BUILD_ARGS[@]}" Image.gz-dtb 2>&1 | tee build.log

echo "${C}=== ACTUAL KERNEL RELEASE ===${N}"
cat out/include/config/kernel.release

echo "${C}=== BUILD OUTPUT ===${N}"
find out/arch/arm64/boot -maxdepth 2 -type f

# Artifacts
step "Upload Kernel Artifacts"

if [ "$ARTIFACT" = "off" ]; then
    info "Artifacts off. Build output is in: $WORKSPACE/out"
    exit 0
fi

# Each saved run gets its own numbered folder
ARTIFACT_ROOT="$WORKSPACE/artifacts"
mkdir -p "$ARTIFACT_ROOT"

RUN_NUMBER_FILE="$ARTIFACT_ROOT/.run_number"
RUN_NUMBER=$(( $(cat "$RUN_NUMBER_FILE" 2>/dev/null || echo 0) + 1 ))
echo "$RUN_NUMBER" > "$RUN_NUMBER_FILE"

ARTIFACT_NAME="camellian-oss-kernel-${RUN_NUMBER}"
ARTIFACT_DIR="$ARTIFACT_ROOT/$ARTIFACT_NAME"
mkdir -p "$ARTIFACT_DIR"

# Files to keep; missing ones are skipped with a warning
ARTIFACT_FILES=(
    out/arch/arm64/boot/Image
    out/arch/arm64/boot/Image.gz
    out/arch/arm64/boot/Image.gz-dtb
    out/vmlinux
    out/System.map
    out/.config
    build.log
)

copied=0
for f in "${ARTIFACT_FILES[@]}"; do
    if [ -f "$f" ]; then
        cp --parents -a "$f" "$ARTIFACT_DIR/"
        copied=$((copied + 1))
    else
        warn "Not found, skipped: $f"
    fi
done

# Also copy any separate DTB files
while IFS= read -r -d '' f; do
    cp --parents -a "$f" "$ARTIFACT_DIR/"
    copied=$((copied + 1))
done < <(find out/arch/arm64/boot -type f -name '*.dtb' -print0)

if [ "$copied" -eq 0 ]; then
    die "No artifact files were found."
fi

echo "${G}=== ARTIFACT: $ARTIFACT_NAME ($copied files) ===${N}"
( cd "$ARTIFACT_DIR" && find . -type f -printf '%10s %p\n' | sort -k2 )
echo
info "Done. Artifacts saved in: $ARTIFACT_DIR"
