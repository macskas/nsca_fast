cmake_minimum_required(VERSION 2.8)
project(nsca)

include(CheckSymbolExists)

set(CMAKE_CXX_STANDARD 14)
set(NSCA_ARCH_FLAGS "-march=x86-64 -mtune=generic -mcx16 -msahf -mpopcnt -msse3 -mssse3 -msse4.1 -msse4.2" CACHE STRING "CPU target flags, x86-64-v2 by default")
set(CMAKE_CXX_FLAGS "-O3 ${NSCA_ARCH_FLAGS} -std=c++0x")

check_symbol_exists(getrandom "sys/random.h" HAVE_GETRANDOM)
if(HAVE_GETRANDOM)
    add_definitions(-DHAVE_GETRANDOM)
endif()
LINK_LIBRARIES(event mcrypt pthread dl)
#LINK_LIBRARIES(event mcrypt pthread dl event_pthreads)
add_executable(nsca main.cpp common.h network_client.cpp network_client.h network.cpp network.h log.cpp log.h nsca_utils.h nsca_common.h nsca_utils.cpp fifo_client.cpp fifo_client.h config.cpp config.h processManager.cpp processManager.h threadManager.cpp threadManager.h crypt_thread_t.cpp crypt_thread_t.h stat_writer.cpp stat_writer.h result_path_client.cpp result_path_client.h allowed_hosts.cpp allowed_hosts.h)
