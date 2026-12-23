idf_component_register(SRCS "app_main.cpp" "hardware.cpp" "ble.cpp" "network.cpp" "modem_bridge.c" "update.cpp" INCLUDE_DIRS ".")
target_compile_definitions(${COMPONENT_LIB} PRIVATE NOVA_FLASH=${NOVA_FLASH} NOVA_${NOVA_PROFILE}=1)


if(NOT NOVA_PROFILE STREQUAL "SIMULATION" AND EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/update-public.pem")
  target_add_binary_data(${COMPONENT_LIB} "update-public.pem" TEXT)
  target_compile_definitions(${COMPONENT_LIB} PRIVATE NOVA_SIGNED_UPDATES=1)
endif()

spiffs_create_partition_image(history "${CMAKE_CURRENT_SOURCE_DIR}/history" FLASH_IN_PROJECT)
