![Device](https://img.shields.io/badge/Device-POCO_M3_Pro_5G-blue)
![Codename](https://img.shields.io/badge/Codename-camellian-green)
![Linux
Version](https://img.shields.io/badge/Linux-4.14.186--esp-informational)

## Device Information

-   **Device:** POCO M3 Pro 5G
-   **Codename:** camellian
-   **Platform:** MediaTek MT6833
-   **Architecture:** ARM64
-   **Linux Version:** 4.14.186-esp

```text
   _____ ____  ____
  | ____/ ___||  _ \
  |  _| \___ \| |_) |
  | |___ ___) |  __/
  |_____|____/|_|

       LINUX ESP KERNEL
        Fly Beyond Limits.
```

## About
Linux Falcon Kernel is a custom Linux kernel developed for POCO M3 Pro
5G (camellian).

## Build Requirements

**Recommended OS:** - Ubuntu 22.04 LTS - Ubuntu 24.04 LTS

Required dependencies and toolchains are automatically downloaded and
installed by the build script.

## Clone Source

``` bash
git clone --depth=1 https://github.com/sigmahfuj/camellia_esp_kernel.git
cd camellia_esp_kernel
```

## Build

``` bash
chmod +x build.sh
bash build.sh
```

## Build Output

``` text
out/arch/arm64/boot/Image.gz
```

## Disclaimer

-   Intended for POCO M3 Pro 5G (camellian).
-   Always back up your boot image before flashing.
-   Flash at your own risk.
-   Don't use dtb, it may cause bootloop.
-   The developer is not responsible for any damage or data loss.

## Sources & Attributions

-   [MiCode](https://github.com/MiCode/Xiaomi_Kernel_OpenSource/tree/camellian-t-oss)
    Initial base kernel source
-   [Error](https://github.com/error)
    Missing driver source

## License

Follows the applicable licenses of the upstream kernel source and
individual components.
