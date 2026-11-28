# Project-level configuration.
cmake_minimum_required(VERSION 3.13)
project(runner LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "teampilot")
# The unique GTK application identifier for this application. See:
# https://wiki.gnome.org/HowDoI/ChooseApplicationID
set(APPLICATION_ID "com.hhoa.teampilot")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(SET CMP0063 NEW)

# Load bundled libraries from the lib/ directory relative to the binary.
set(CMAKE_INSTALL_RPATH "$ORIGIN/lib")

# Root filesystem for cross-building.
if(FLUTTER_TARGET_PLATFORM_SYSROOT)
  set(CMAKE_SYSROOT ${FLUTTER_TARGET_PLATFORM_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH ${CMAKE_SYSROOT})
  set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
  set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
  set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
endif()

# Define build configuration options.
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
  set(CMAKE_BUILD_TYPE "Debug" CACHE
    STRING "Flutter build mode" FORCE)
  set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
    "Debug" "Profile" "Release")
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_14)
  target_compile_options(${TARGET} PRIVATE -Wall -Werror)
  target_compile_options(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:-O3>")
  target_compile_definitions(${TARGET} PRIVATE "$<$<NOT:$<CONFIG:Debug>>:NDEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# System-level dependencies.
find_package(PkgConfig REQUIRED)
pkg_check_modules(GTK REQUIRED IMPORTED_TARGET gtk+-3.0)

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")

# Run the Flutter tool portions of the build. This must not be removed.
add_dependencies(${BINARY_NAME} flutter_assemble)

# Only the install-generated bundle's copy of the executable will launch
# correctly, since the resources must in the right relative locations. To avoid
# people trying to run the unbundled copy, put it in a subdirectory instead of
# the default top-level location.
set_target_properties(${BINARY_NAME}
  PROPERTIES
  RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/intermediates_do_not_run"
)


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# By default, "installing" just makes a relocatable bundle in the build
# directory.
set(BUILD_BUNDLE_DIR "${PROJECT_BINARY_DIR}/bundle")
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

# Start with a clean build bundle directory every time.
install(CODE "
  file(REMOVE_RECURSE \"${BUILD_BUNDLE_DIR}/\")
  " COMPONENT Runtime)

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}/lib")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

# === teammate_bus_bridge (stdio<->HTTP MCP bridge) ===
# Compile the standalone bridge (tools/teammate_bus_bridge) and install it next
# to the app executable, so BusBridgeLocator — File(Platform.resolvedExecutable)
# .parent — finds it at runtime. Lets claude block indefinitely on
# wait_for_message over stdio (no HTTP ~6-min single-request cap). Graceful: if
# the Dart SDK is unavailable, skip it — the app falls back to HTTP transport.
find_program(DART_EXECUTABLE NAMES dart)
if(DART_EXECUTABLE)
  set(BRIDGE_SRC "${CMAKE_CURRENT_SOURCE_DIR}/../../tools/teammate_bus_bridge")
  set(BRIDGE_EXE "${CMAKE_BINARY_DIR}/teammate_bus_bridge")
  add_custom_command(
    OUTPUT "${BRIDGE_EXE}"
    COMMAND "${DART_EXECUTABLE}" compile exe bin/teammate_bus_bridge.dart
            -o "${BRIDGE_EXE}"
    WORKING_DIRECTORY "${BRIDGE_SRC}"
    DEPENDS "${BRIDGE_SRC}/bin/teammate_bus_bridge.dart"
    COMMENT "Compiling teammate_bus_bridge (stdio<->HTTP MCP bridge)"
    VERBATIM
  )
  add_custom_target(build_teammate_bus_bridge ALL DEPENDS "${BRIDGE_EXE}")
  install(PROGRAMS "${BRIDGE_EXE}" DESTINATION "${CMAKE_INSTALL_PREFIX}"
    COMPONENT Runtime)
else()
  message(WARNING
    "dart not found: teammate_bus_bridge will NOT be bundled; claude team-bus "
    "falls back to HTTP transport (~6-min single-request cap).")
endif()

# === apply_plan_helper (remote SSH ApplyPlan interpreter) ===
find_program(DART_EXECUTABLE NAMES dart)
if(DART_EXECUTABLE)
  set(APPLY_HELPER_SRC "${CMAKE_CURRENT_SOURCE_DIR}/../packages/teampilot-agent-runtime")
  file(GLOB_RECURSE APPLY_HELPER_DEPS CONFIGURE_DEPENDS
    "${APPLY_HELPER_SRC}/bin/*.dart"
    "${APPLY_HELPER_SRC}/lib/*.dart"
    "${CMAKE_CURRENT_SOURCE_DIR}/../packages/teampilot-agent-contracts/lib/*.dart"
    "${CMAKE_CURRENT_SOURCE_DIR}/../packages/teampilot-agent-kernel/lib/*.dart"
    "${CMAKE_CURRENT_SOURCE_DIR}/../packages/teampilot-common/lib/*.dart"
  )
  foreach(ARCH x64 arm64 arm)
    set(APPLY_HELPER_EXE "${CMAKE_BINARY_DIR}/apply_plan_helper_linux_${ARCH}")
    add_custom_command(
      OUTPUT "${APPLY_HELPER_EXE}"
      COMMAND "${DART_EXECUTABLE}" compile exe bin/apply_plan_helper.dart
              --target-os=linux --target-arch=${ARCH} -o "${APPLY_HELPER_EXE}"
      WORKING_DIRECTORY "${APPLY_HELPER_SRC}"
      DEPENDS ${APPLY_HELPER_DEPS}
      COMMENT "Compiling apply_plan_helper for linux-${ARCH}"
      VERBATIM
    )
    add_custom_target(build_apply_plan_helper_${ARCH} ALL DEPENDS "${APPLY_HELPER_EXE}")
    install(PROGRAMS "${APPLY_HELPER_EXE}" DESTINATION "${CMAKE_INSTALL_PREFIX}"
      COMPONENT Runtime)
  endforeach()
else()
  message(WARNING "dart not found: remote SSH ApplyPlan helpers will NOT be bundled.")
endif()

install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

# Bundle application icon alongside the executable so it can be loaded at runtime.
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/runner/resources/app_icon.png"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

foreach(bundled_library ${PLUGIN_BUNDLED_LIBRARIES})
  install(FILES "${bundled_library}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endforeach(bundled_library)

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/linux/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

# Fully re-copy the assets directory on each build to avoid having stale files
# from a previous install.
set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

# Install the AOT library on non-Debug builds only.
if(NOT CMAKE_BUILD_TYPE MATCHES "Debug")
  install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()
