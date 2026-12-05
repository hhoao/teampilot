# The Flutter tooling requires a Visual Studio with CMake 3.14 or later.
cmake_minimum_required(VERSION 3.14)

set(PROJECT_NAME "tp_sshd_crypto_flutter")
project(${PROJECT_NAME} LANGUAGES C)

# Path resolution: like the Linux lane, resolve the symlink the Flutter tool
# builds this plugin through before walking to the sibling package — otherwise
# the walk lands inside `windows/flutter/ephemeral/.plugin_symlinks/`, where
# the `dartssh2` sibling does not exist (it is a plain Dart path dependency,
# not a plugin).
get_filename_component(_tp_sshd_crypto_pkg_dir
  "${CMAKE_CURRENT_SOURCE_DIR}/.." REALPATH
)

# === Path 1 (default): the committed prebuilt ===
# The Windows shim is static (no libcrypto dependency), so this lane ships the
# same way the linux/x64 lane does: one artifact in git instead of a vcpkg +
# OpenSSL build on every developer's machine. tp_sshd_crypto.dll (no lib
# prefix) is the file name dartssh2's loader resolves by bare name, so the
# file name is part of the contract: do not rename it.
#
# The app's windows/CMakeLists.txt installs PLUGIN_BUNDLED_LIBRARIES with
# install(FILES …), so a plain path is all this list needs.
set(TP_SSHD_CRYPTO_PREBUILT
  "${_tp_sshd_crypto_pkg_dir}/../dartssh2/native/prebuilt/windows/x64/tp_sshd_crypto.dll"
)
if(EXISTS "${TP_SSHD_CRYPTO_PREBUILT}")
  set(tp_sshd_crypto_flutter_bundled_libraries
    "${TP_SSHD_CRYPTO_PREBUILT}"
    PARENT_SCOPE
  )
  return()
endif()

message(STATUS
  "tp_sshd_crypto_flutter: no prebuilt shim at ${TP_SSHD_CRYPTO_PREBUILT} — "
  "compiling from source instead, which needs vcpkg's OpenSSL static "
  "libraries (see dartssh2/native/prebuilt/README.md).")

# === Path 2 (fallback): compile the shim from dartssh2's source ===
# This package holds no C of its own (see README.md); it compiles the dartssh2
# package's copy, which is the source of truth.
set(TP_SSHD_CRYPTO_SOURCE
  "${_tp_sshd_crypto_pkg_dir}/../dartssh2/native/tp_sshd_crypto.c"
)
if(NOT EXISTS "${TP_SSHD_CRYPTO_SOURCE}")
  message(FATAL_ERROR
    "tp_sshd_crypto_flutter: the dartssh2 shim source is missing at "
    "${TP_SSHD_CRYPTO_SOURCE}. The plugin compiles that file rather than "
    "shipping its own copy; check that the dartssh2 path dependency is "
    "checked out."
  )
endif()

add_library(tp_sshd_crypto SHARED "${TP_SSHD_CRYPTO_SOURCE}")

# WINDOWS_EXPORT_ALL_SYMBOLS is not optional: MSVC exports nothing from a DLL
# without it, and dartssh2's loader resolves the seven `tp_*` entry points by
# name through dart:ffi. Omitting it yields a DLL that builds and links fine
# and then fails on the first AEAD handshake with a missing symbol. The
# committed prebuilt above is built with the same seven exports.
set_target_properties(tp_sshd_crypto PROPERTIES
  OUTPUT_NAME "tp_sshd_crypto"
  WINDOWS_EXPORT_ALL_SYMBOLS ON
)

# -O2 to match the Linux lane and native/build.sh's local build; the shim is a
# thin translation layer over libcrypto, so there is nothing to gain from /Ox.
target_compile_options(tp_sshd_crypto PRIVATE $<$<NOT:$<CONFIG:Debug>>:-O2>)

# Windows ships no libcrypto an app may link against, so unlike the Linux lane
# OpenSSL has to come from the build environment: vcpkg, with the x64-windows
# static triplet (native/prebuilt/README.md builds the windows/x64 prebuilt
# that way, precisely so the shipped DLL carries no libcrypto dependency). A
# `flutter build windows` that reaches this code without vcpkg's OpenSSL fails
# here — the documented assumption of this fallback lane, not a wiring bug.
# Prefer the static lib. FindOpenSSL only pulls Winsock and Crypt32 when this
# is a CMake variable; an environment variable is not enough, and the static
# libcrypto then fails to link those Windows imports.
set(OPENSSL_USE_STATIC_LIBS TRUE)
find_package(OpenSSL REQUIRED)
target_link_libraries(tp_sshd_crypto PRIVATE OpenSSL::Crypto ws2_32 crypt32)

set(tp_sshd_crypto_flutter_bundled_libraries
  $<TARGET_FILE:tp_sshd_crypto>
  PARENT_SCOPE
)
