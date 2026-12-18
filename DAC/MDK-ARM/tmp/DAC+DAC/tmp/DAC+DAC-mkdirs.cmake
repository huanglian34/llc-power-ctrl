# Distributed under the OSI-approved BSD 3-Clause License.  See accompanying
# file Copyright.txt or https://cmake.org/licensing for details.

cmake_minimum_required(VERSION ${CMAKE_VERSION}) # this file comes with cmake

# If CMAKE_DISABLE_SOURCE_CHANGES is set to true and the source directory is an
# existing directory in our source tree, calling file(MAKE_DIRECTORY) on it
# would cause a fatal error, even though it would be a no-op.
if(NOT EXISTS "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC")
  file(MAKE_DIRECTORY "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC")
endif()
file(MAKE_DIRECTORY
  "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/1"
  "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC"
  "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC/tmp"
  "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC/src/DAC+DAC-stamp"
  "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC/src"
  "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC/src/DAC+DAC-stamp"
)

set(configSubDirs )
foreach(subDir IN LISTS configSubDirs)
    file(MAKE_DIRECTORY "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC/src/DAC+DAC-stamp/${subDir}")
endforeach()
if(cfgdir)
  file(MAKE_DIRECTORY "D:/Desktop/LLC/llc-power-ctrl/DAC/MDK-ARM/tmp/DAC+DAC/src/DAC+DAC-stamp${cfgdir}") # cfgdir has leading slash
endif()
