# Builds madar-frb-dashboard via Cargokit on Linux; the bundle carries
# lib/libmadar_frb_dashboard.so beside the app (the runner's RPATH is $ORIGIN/lib), the
# way the Windows bundle carries madar_frb_dashboard.dll.
#
# The crate path is ABSOLUTE here, unlike Windows' textual eight levels
# (../windows/CMakeLists.txt). This folder is reached as
#
#   <repo>/apps/dashboard/linux/flutter/ephemeral/.plugin_symlinks/rust_bridge_dashboard/linux
#
# through a symlink. Linux walks `..` from the symlink's target
# (packages/rust_bridge_dashboard/linux), while cargo normalizes --manifest-path
# textually, so no relative path suits both. Resolve this folder first (CMake
# collapses `..` before it resolves links); three levels up from the real
# folder is the repo.
cmake_minimum_required(VERSION 3.10)

set(PROJECT_NAME "rust_bridge_dashboard")
project(${PROJECT_NAME} LANGUAGES CXX)

include("../cargokit/cmake/cargokit.cmake")
get_filename_component(MADAR_PLUGIN_DIR "${CMAKE_CURRENT_SOURCE_DIR}" REALPATH)
get_filename_component(MADAR_CRATE_DIR
  "${MADAR_PLUGIN_DIR}/../../../rust-core/crates/madar-frb-dashboard" ABSOLUTE)
apply_cargokit(${PROJECT_NAME} "${MADAR_CRATE_DIR}" madar_frb_dashboard "")

set(rust_bridge_dashboard_bundled_libraries
  "${${PROJECT_NAME}_cargokit_lib}"
  PARENT_SCOPE
)
