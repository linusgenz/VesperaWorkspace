cmake_minimum_required(VERSION 3.24)

project(VesperaWorkspace C CXX ASM)

# ────────────────────────────────────────────────────────────────
# Paths
# ────────────────────────────────────────────────────────────────
set(ENV_DIR         "${CMAKE_CURRENT_SOURCE_DIR}")
set(OS_SOURCE_DIR   "${ENV_DIR}/VesperaOS")
set(APPS_SOURCE_DIR "${ENV_DIR}/VesperaApps")
set(GUI_SOURCE_DIR  "${ENV_DIR}/VesperaGUI")
set(SCRIPTS_DIR     "${ENV_DIR}/scripts")
set(OVMF_DIR        "${ENV_DIR}/OVMF")

set(GUI_BUILD_DIR   "${CMAKE_CURRENT_BINARY_DIR}/VesperaGUI")
set(BOOT_IMG        "${CMAKE_CURRENT_BINARY_DIR}/boot.img")

# Guard: submodules must be initialised.
if(NOT EXISTS "${OS_SOURCE_DIR}/CMakeLists.txt")
    message(FATAL_ERROR
            "VesperaOS source not found at ${OS_SOURCE_DIR}.\n"
            "Run: git submodule update --init --recursive")
endif()

# ────────────────────────────────────────────────────────────────
# Options
# ────────────────────────────────────────────────────────────────
option(VESPERA_BUILD_TESTS "Build VesperaOS host unit tests" OFF)
option(ENABLE_UBSAN "Enable Kernel UndefinedBehaviorSanitizer (KUBSan)" OFF)

# ────────────────────────────────────────────────────────────────
# Host unit tests (early return — use preset `vespera-tests`)
# ────────────────────────────────────────────────────────────────
if(VESPERA_BUILD_TESTS)
    enable_testing()
    add_subdirectory(VesperaOS)

    add_custom_target(run-tests
            DEPENDS all_tests
            COMMAND ${CMAKE_CTEST_COMMAND} --test-dir ${CMAKE_CURRENT_BINARY_DIR} --output-on-failure
            COMMENT "Building and running VesperaOS unit tests"
    )

    message(STATUS "")
    message(STATUS "═══════════════════════════════════════════")
    message(STATUS "  VesperaWorkspace (Host Unit Tests)")
    message(STATUS "  Targets: all_tests, run-tests, test")
    message(STATUS "═══════════════════════════════════════════")
    message(STATUS "")
    return()
endif()

if(NOT EXISTS "${APPS_SOURCE_DIR}/CMakeLists.txt")
    message(FATAL_ERROR
            "VesperaApps source not found at ${APPS_SOURCE_DIR}.\n"
            "Run: git submodule update --init --recursive")
endif()

# Sysroot — same resolution as the sub-projects.
if(NOT DEFINED VESPERA_SYSROOT)
    if(DEFINED ENV{VESPERA_SYSROOT})
        set(VESPERA_SYSROOT "$ENV{VESPERA_SYSROOT}")
    else()
        set(VESPERA_SYSROOT "${ENV_DIR}/VesperaSysroot")
    endif()
endif()
get_filename_component(VESPERA_SYSROOT "${VESPERA_SYSROOT}" ABSOLUTE)
set(ENV{VESPERA_SYSROOT} "${VESPERA_SYSROOT}")

option(VESPERA_BUILD_RUST_APPS "Build VesperaGUI Rust/Slint applications" ON)
set(VESPERA_RUST_PROFILE "vespera-dev" CACHE STRING "Cargo profile for VesperaGUI apps (vespera-dev or release)")
find_program(VESPERA_CARGO cargo HINTS "$ENV{HOME}/.cargo/bin")

if(VESPERA_BUILD_RUST_APPS AND EXISTS "${GUI_SOURCE_DIR}/Cargo.toml")
    if(VESPERA_CARGO)
        set(_RUST_APPS_ENABLED TRUE)
    else()
        message(WARNING "VESPERA_BUILD_RUST_APPS=ON, but `cargo` not found. Rust GUI apps will be skipped.")
        set(_RUST_APPS_ENABLED FALSE)
    endif()
else()
    set(_RUST_APPS_ENABLED FALSE)
endif()

message(STATUS "")
message(STATUS "═══════════════════════════════════════════")
message(STATUS "  VesperaWorkspace")
message(STATUS "  Toolchain: ${CMAKE_TOOLCHAIN_FILE}")
message(STATUS "  Sysroot  : ${VESPERA_SYSROOT}")
if(_RUST_APPS_ENABLED)
    message(STATUS "  GUI build: ${GUI_BUILD_DIR} (${VESPERA_RUST_PROFILE})")
else()
    message(STATUS "  GUI build: disabled")
endif()
message(STATUS "═══════════════════════════════════════════")
message(STATUS "")

# ────────────────────────────────────────────────────────────────
# Subprojects (unified build tree — single compile_commands.json)
# ────────────────────────────────────────────────────────────────
add_subdirectory(VesperaOS)
add_subdirectory(VesperaApps)

if(_RUST_APPS_ENABLED)
    set(_build_rust_apps
            bash ${SCRIPTS_DIR}/build_rust_apps.sh
            ${VESPERA_CARGO}
            ${GUI_SOURCE_DIR}
            ${GUI_BUILD_DIR}
            ${VESPERA_SYSROOT}
            ${VESPERA_RUST_PROFILE}
    )
else()
    set(_build_rust_apps ${CMAKE_COMMAND} -E echo "[build-rust-apps] Skipped (disabled or cargo not found)")
endif()

# Derived paths used in multiple targets.
set(LIMINE_DIR "${OS_SOURCE_DIR}/limine")
set(KERNEL_ELF "$<TARGET_FILE:kernel.elf>")

# ════════════════════════════════════════════════════════════════
# Build targets
# ════════════════════════════════════════════════════════════════

# ── Kernel ──────────────────────────────────────────────────────
add_custom_target(build-kernel
        DEPENDS kernel.elf
        COMMENT "Building kernel.elf"
)

# ── Userspace libraries (vesplib, stella, lvgl, lua, …) ─────────
add_custom_target(build-libs
        DEPENDS sysroot_install
        COMMENT "Building userspace libraries → sysroot"
)

# ── Applications (VesperaApps → sysroot/bin) ────────────────────
add_custom_target(build-apps
        DEPENDS install_apps
        COMMENT "Building VesperaApps → sysroot/bin"
)

# ── Rust/Slint GUI Applications (VesperaGUI → sysroot/bin) ──────
add_custom_target(build-rust-apps
        DEPENDS sysroot_install
        COMMAND ${_build_rust_apps}
        COMMENT "Building VesperaGUI Rust/Slint apps → sysroot/bin"
)

# ── Full build: kernel + libs + apps + rust apps (no disk image) ─
add_custom_target(build
        DEPENDS kernel.elf sysroot_install install_apps build-rust-apps
        COMMENT "Full build: kernel + libs + apps + rust apps (no disk image)"
)

# ════════════════════════════════════════════════════════════════
# Disk image targets
# ════════════════════════════════════════════════════════════════

# pack — create disk image from already-populated sysroot (fast).
#   Assumes kernel, libs, and apps are already built.
add_custom_target(pack
        COMMAND bash ${SCRIPTS_DIR}/make_disk.sh
        ${BOOT_IMG}
        ${LIMINE_DIR}
        ${KERNEL_ELF}
        ${OS_SOURCE_DIR}
        ${VESPERA_SYSROOT}
        WORKING_DIRECTORY ${ENV_DIR}
        COMMENT "Packing disk image from existing build (no rebuild)"
)

# disk-image — full pipeline: build everything, then pack.
add_custom_target(disk-image
        DEPENDS kernel.elf sysroot_install install_apps build-rust-apps
        COMMAND bash ${SCRIPTS_DIR}/make_disk.sh
        ${BOOT_IMG}
        ${LIMINE_DIR}
        ${KERNEL_ELF}
        ${OS_SOURCE_DIR}
        ${VESPERA_SYSROOT}
        WORKING_DIRECTORY ${ENV_DIR}
        COMMENT "Full disk image: kernel + libs + apps + rust apps + pack"
)

# ════════════════════════════════════════════════════════════════
# Incremental update targets (fast iteration)
# Both require an initial boot.img — run pack/disk-image first.
# ════════════════════════════════════════════════════════════════

# update-kernel — rebuild kernel, splice into EFI partition.
add_custom_target(update-kernel
        DEPENDS kernel.elf
        COMMAND bash ${SCRIPTS_DIR}/update_kernel.sh
        ${BOOT_IMG}
        ${KERNEL_ELF}
        COMMENT "Rebuilding kernel → splicing into EFI partition"
)

# update-rootfs — rebuild apps + rust apps, rsync into rootfs partition.
add_custom_target(update-rootfs
        DEPENDS install_apps build-rust-apps
        COMMAND bash ${SCRIPTS_DIR}/update_rootfs.sh
        ${BOOT_IMG}
        ${VESPERA_SYSROOT}
        ${OS_SOURCE_DIR}
        COMMENT "Rebuilding apps + rust apps → rsyncing into rootfs partition"
)

# ════════════════════════════════════════════════════════════════
# QEMU targets
# ════════════════════════════════════════════════════════════════

set(TEST_DISK_IMG ${CMAKE_CURRENT_BINARY_DIR}/disk.img)

add_custom_command(
        OUTPUT ${TEST_DISK_IMG}
        COMMAND bash ${SCRIPTS_DIR}/make_test_disk.sh ${TEST_DISK_IMG}
        DEPENDS ${SCRIPTS_DIR}/make_test_disk.sh
        COMMENT "Creating test disk image"
)
add_custom_target(test_disk_image DEPENDS ${TEST_DISK_IMG})

# Common QEMU flags shared by run / run-full / run-quick.
set(_QEMU
        ${CMAKE_COMMAND} -E env GDK_BACKEND=x11 qemu-system-x86_64
        -m 4G
        -smp 8
        -machine q35
        -enable-kvm
        -cpu host,+invtsc
        -vga std
        -display gtk
        -serial file:/home/linus/VesperaWorkspace/serial.log
        -drive if=pflash,format=raw,unit=0,readonly=on,file=${OVMF_DIR}/OVMF_CODE-pure-efi.fd
        -drive if=pflash,format=raw,unit=1,file=${CMAKE_CURRENT_BINARY_DIR}/OVMF_VARS.fd
        -net none
        -monitor stdio
        -device qemu-xhci,id=xhci1
        -drive id=usbstick,file=${BOOT_IMG},if=none,format=raw
        -drive id=fat32drive,file=${TEST_DISK_IMG},if=none,format=raw
        -device usb-storage,drive=usbstick
        -device nvme,id=nvme0,serial=deadbeef
        -device nvme-ns,drive=fat32drive,bus=nvme0
        -device usb-kbd
        -trace *msi*
        -D ${CMAKE_CURRENT_BINARY_DIR}/qemu.log
        -no-reboot
        -no-shutdown
)

# Copy the mutable VARS file before every QEMU launch so firmware
# variable changes from one run do not bleed into the next.
set(_OVMF_VARS_COPY
        ${CMAKE_COMMAND} -E copy
        ${OVMF_DIR}/OVMF_VARS-pure-efi.fd
        ${CMAKE_CURRENT_BINARY_DIR}/OVMF_VARS.fd
)

# run — launch QEMU with existing disk image (no rebuild).
add_custom_target(run
        DEPENDS test_disk_image
        COMMAND ${_OVMF_VARS_COPY}
        COMMAND ${_QEMU}
        COMMENT "Launching QEMU (no rebuild)"
)

# run-quick — rebuild apps + rust apps + update rootfs + run.  Typical dev loop.
add_custom_target(run-quick
        DEPENDS test_disk_image install_apps build-rust-apps
        COMMAND bash ${SCRIPTS_DIR}/update_rootfs.sh
        ${BOOT_IMG}
        ${VESPERA_SYSROOT}
        ${OS_SOURCE_DIR}
        COMMAND ${_OVMF_VARS_COPY}
        COMMAND ${_QEMU}
        COMMENT "Rebuild apps + rust apps → update rootfs → run"
)

# run-full — full rebuild + pack + run.
add_custom_target(run-full
        DEPENDS test_disk_image kernel.elf sysroot_install install_apps build-rust-apps
        COMMAND bash ${SCRIPTS_DIR}/make_disk.sh
        ${BOOT_IMG}
        ${LIMINE_DIR}
        ${KERNEL_ELF}
        ${OS_SOURCE_DIR}
        ${VESPERA_SYSROOT}
        COMMAND ${_OVMF_VARS_COPY}
        COMMAND ${_QEMU}
        WORKING_DIRECTORY ${ENV_DIR}
        COMMENT "Full rebuild → pack → run"
)

# run-debug — GDB stub on :1234, halted at entry.
#   Connect with: gdb kernel.elf -ex 'target remote :1234'
add_custom_target(run-debug
        DEPENDS test_disk_image
        COMMAND qemu-system-x86_64
        -m 4G
        -smp 8
        -machine q35
        -enable-kvm
        -cpu host
        -drive if=pflash,format=raw,unit=0,file=${OVMF_DIR}/OVMF.fd
        -net none
        -monitor stdio
        -device qemu-xhci,id=xhci1
        -device qemu-xhci,id=xhci2
        -drive id=usbstick,file=${BOOT_IMG},if=none,format=raw
        -drive id=fat32drive,file=${TEST_DISK_IMG},if=none,format=raw
        -device usb-storage,drive=usbstick
        -device usb-storage,drive=fat32drive
        -trace *xhci*
        -D ${CMAKE_CURRENT_BINARY_DIR}/qemu.log
        -no-reboot
        -no-shutdown
        -s -S
        COMMENT "QEMU + GDB stub on :1234"
)

# ════════════════════════════════════════════════════════════════
# Flash
# ════════════════════════════════════════════════════════════════
set(_FLASH_ARGS
        ${BOOT_IMG}
        ${LIMINE_DIR}
        ${KERNEL_ELF}
        ${OS_SOURCE_DIR}
        ${VESPERA_SYSROOT}
)

if(DEFINED DEVICE)
    add_custom_target(flash
            COMMAND bash ${SCRIPTS_DIR}/flash.sh --device ${DEVICE} --yes ${_FLASH_ARGS}
            COMMENT "Flashing / incrementally syncing VesperaOS to ${DEVICE}"
    )
    add_custom_target(flash-full
            COMMAND bash ${SCRIPTS_DIR}/flash.sh --full --device ${DEVICE} ${_FLASH_ARGS}
            COMMENT "Full dd flash of boot.img to ${DEVICE}"
    )
else()
    add_custom_target(flash
            COMMAND bash ${SCRIPTS_DIR}/flash.sh ${_FLASH_ARGS}
            COMMENT "Launching smart USB flash tool (auto incremental sync)"
    )
    add_custom_target(flash-full
            COMMAND bash ${SCRIPTS_DIR}/flash.sh --full ${_FLASH_ARGS}
            COMMENT "Launching full dd USB flash tool"
    )
endif()

# ════════════════════════════════════════════════════════════════
# Clean
# ════════════════════════════════════════════════════════════════
add_custom_target(clean-all
        COMMAND ${CMAKE_COMMAND} -E rm -rf
        ${CMAKE_CURRENT_BINARY_DIR}/boot.img
        ${CMAKE_CURRENT_BINARY_DIR}/VesperaOS
        ${CMAKE_CURRENT_BINARY_DIR}/VesperaApps
        ${GUI_BUILD_DIR}
        ${VESPERA_SYSROOT}
        COMMENT "Removing all build artifacts and sysroot"
)

# ════════════════════════════════════════════════════════════════
# Summary
# ════════════════════════════════════════════════════════════════
message(STATUS "")
message(STATUS "Available targets:")
message(STATUS "  build-kernel    kernel.elf only")
message(STATUS "  build-libs      vesplib / stella / lvgl / lua → sysroot")
message(STATUS "  build-apps      VesperaApps → sysroot/bin")
message(STATUS "  build-rust-apps VesperaGUI Rust/Slint apps → sysroot/bin")
message(STATUS "  build           kernel + libs + apps + rust apps (no disk)")
message(STATUS "  ─────────────────────────────────────────────────────")
message(STATUS "  pack            disk image from existing build (fast)")
message(STATUS "  disk-image      full build + pack")
message(STATUS "  ─────────────────────────────────────────────────────")
message(STATUS "  update-kernel   rebuild kernel → splice EFI  (fast)")
message(STATUS "  update-rootfs   rebuild apps   → rsync rootfs (fast)")
message(STATUS "  ─────────────────────────────────────────────────────")
message(STATUS "  run             QEMU with existing image (no rebuild)")
message(STATUS "  run-quick       rebuild apps + rootfs → run")
message(STATUS "  run-full        full rebuild + pack → run")
message(STATUS "  run-debug       QEMU + GDB stub on :1234")
message(STATUS "  flash           smart USB sync (auto-incremental if already flashed)")
message(STATUS "  flash-full      full dd write of boot.img to USB")
message(STATUS "  clean-all       rm build/ + sysroot/")
message(STATUS "")
message(STATUS "Reconfigure options:")
message(STATUS "  -DENABLE_UBSAN=ON             enable Kernel UBSan")
message(STATUS "  -DVESPERA_SYSROOT=/path/...   custom sysroot location")
message(STATUS "  -DVESPERA_BUILD_RUST_APPS=OFF skip VesperaGUI Rust/Slint apps")
message(STATUS "  -DVESPERA_RUST_PROFILE=release use full LTO release profile for Rust apps")
message(STATUS "")
