#pragma once
#include "esp_err.h"
#include "btn_progress.h"
#ifdef __cplusplus
extern "C" {
#endif
#define VHB_RIGHT_ALT 76 // S3 matrix_co[5][8]
#define VHB_ALT_IDLE 0x1000000u
uint32_t vhb_alt_color(void);
esp_err_t vhb_usb_init(void);
bool vhb_usb_reserved(uint16_t key);
bool vhb_usb_scan(keyboard_btn_report_t report);
void vhb_usb_manual(hid_report_t report);
void vhb_usb_complete(void);
void vhb_usb_interrupted(void);
void vhb_usb_leds(uint8_t leds);
#ifdef __cplusplus
}
#endif
