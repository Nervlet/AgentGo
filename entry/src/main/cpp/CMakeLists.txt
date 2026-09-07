cmake_minimum_required(VERSION 3.5.0)
project(NervletSSH)

set(NATIVERENDER_ROOT_PATH ${CMAKE_CURRENT_SOURCE_DIR})
include_directories(${NATIVERENDER_ROOT_PATH})

add_library(ssh_core SHARED ssh_core.cpp)
target_compile_features(ssh_core PRIVATE cxx_std_17)
target_link_libraries(ssh_core PUBLIC libace_napi.z.so libhilog_ndk.z.so)

