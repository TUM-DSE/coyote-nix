# Writes the static clock (SCLK_F) Coyote's validation settles on.
cmake_minimum_required(VERSION 3.16)
set(CYT_DIR "$ENV{COYOTE_ROOT}")
list(APPEND CMAKE_MODULE_PATH "${CYT_DIR}/cmake")
find_package(CoyoteHW REQUIRED)
project(coyote_v80_clock_probe NONE)
validation_checks_hw()
file(WRITE "${CMAKE_BINARY_DIR}/effective-sclk.txt" "${SCLK_F}")
