# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(TeamPilot LANGUAGES CXX)

# The name of the executable created for the application. Change this to change
# the on-disk name of your application.
set(BINARY_NAME "TeamPilot")

# Explicitly opt in to modern CMake behaviors to avoid warnings with recent
# versions of CMake.
cmake_policy(VERSION 3.14...3.25)

# Define build configuration option.
get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
# Define settings for the Profile build mode.
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

# Use Unicode for all projects.
add_definitions(-DUNICODE -D_UNICODE)

# MSVC 14.51+ (VS 2026) errors on deprecated <experimental/coroutine> used by
# C++/WinRT in flutter_local_notifications_windows and other plugins.
if(MSVC)
  add_compile_options(/FS)
  add_compile_definitions(_SILENCE_EXPERIMENTAL_COROUTINE_DEPRECATION_WARNINGS)
endif()

# Compilation settings that should be applied to most targets.
#
# Be cautious about adding new options here, as plugins use this function by
# default. In most cases, you should add new options to specific targets instead
# of modifying this function.
function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd"4100" /FS)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

# Flutter library and tool build rules.
set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})

# Application build; see runner/CMakeLists.txt.
add_subdirectory("runner")


# Generated plugin build rules, which manage building the plugins and adding
# them to the application.
include(flutter/generated_plugins.cmake)


# === Installation ===
# Support files are copied into place next to the executable, so that it can
# run in place. This is done instead of making a separate bundle (as on Linux)
# so that building and running from within Visual Studio will work.
set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
# Make the "install" step default, as it's required to run.
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)

# === teammate_bus_bridge (stdio<->HTTP MCP bridge) ===
# Compile the standalone bridge (tools/teammate_bus_bridge) and install it next
# to the app executable, so BusBridgeLocator — File(Platform.resolvedExecutable)
# .parent — finds teammate_bus_bridge.exe at runtime. Lets claude block
# indefinitely on wait_for_message over stdio (no HTTP ~6-min single-request
# cap). Graceful: if the Dart SDK is unavailable, skip — app falls back to HTTP.
find_program(DART_EXECUTABLE NAMES dart.exe dart.bat dart)
if(DART_EXECUTABLE)
  set(BRIDGE_SRC "${CMAKE_CURRENT_SOURCE_DIR}/../../tools/teammate_bus_bridge")
  set(BRIDGE_EXE "${CMAKE_BINARY_DIR}/teammate_bus_bridge.exe")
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
    "dart not found: teammate_bus_bridge.exe will NOT be bundled; claude "
    "team-bus falls back to HTTP transport (~6-min single-request cap).")
endif()

# === apply_plan_helper (remote SSH ApplyPlan interpreter) ===
find_program(DART_EXECUTABLE NAMES dart.exe dart.bat dart)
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

install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

# Copy the native assets provided by the build.dart from all packages.
set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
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
install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
