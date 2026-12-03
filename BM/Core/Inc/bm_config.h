/**
 ******************************************************************************
 * @file    bm_config.h
 * @brief   Per-board settings of the BM, kept in the last flash page, plus the
 *          build-time switches.
 *
 * Every BM runs the same firmware. What differs between the n boards is
 * stored in flash and set once over the debug console (uart_comm.h):
 *
 *   i2cAddr   7-bit I2C slave address towards the MM (unique per board)
 *   numEis    1 = only the cell TLE9010, 2 = cell + stack TLE9010 (first BM)
 *   iZeroMv   ADC voltage of the current path at 0 A (current zero calibration)
 *   uCorrPpm  correction of the cell voltage measurement in ppm (divider
 *             tolerance), set with "ucal <reference mV>"
 *   eisWait*  timing of the EIS sweep (eis.c), set with "ewait": waiting time
 *             per single measurement p10/10 periods + extra ms, minimum waiting
 *             time and pause after a measurement in the fast range (<= 69.75 Hz
 *             table range of 100 ms); stored in the formerly reserved halfwords
 *             of the record (unprogrammed 0xFF.. = defaults, no new record version)
 *
 * The page used is the last 2 KB page of the 32 KB flash (page 15,
 * 0x08007800..0x08007FFF). It is excluded from the program in the linker
 * script (STM32C051K6TX_FLASH.ld: FLASH LENGTH = 30K), so the code can never
 * grow into it.
 ******************************************************************************
 */
#ifndef BM_CONFIG_H
#define BM_CONFIG_H

#include "main.h"
#include <stdint.h>

/* ---- build-time switches (can also be set as -D symbols in the IDE) ---- */
#ifndef BM_ENABLE_UART
#define BM_ENABLE_UART  1      /* debug console on USART1 / FT231X (USB) */
#endif

/* ---- allowed values ---- */
#define BM_I2C_ADDR_MIN       0x08u    /* 7-bit addresses 0x00..0x07 and 0x78..0x7F are reserved by the I2C standard */
#define BM_I2C_ADDR_MAX       0x77u
#define BM_NUM_EIS_CELL_ONLY  1u       /* only the cell TLE9010 */
#define BM_NUM_EIS_WITH_STACK 2u       /* cell + stack TLE9010 (first BM) */

/* ---- defaults for an unprogrammed board ---- */
#define BM_DEFAULT_I2C_ADDR   0x10u    /* = "no address assigned yet": the MM reports a BM here and
                                        * does not use it; assign 0x11, 0x12, ... with "addr" */
#define BM_DEFAULT_NUM_EIS    BM_NUM_EIS_CELL_ONLY
#define BM_DEFAULT_I_ZERO_MV  1650     /* nominal current zero: REF1 = 1.65 V = VDD/2 */
#define BM_I_ZERO_MIN_MV      1000     /* plausible range of a stored zero; outside -> default */
#define BM_I_ZERO_MAX_MV      2300
#define BM_DEFAULT_U_CORR_PPM 0        /* no voltage correction */
#define BM_U_CORR_MAX_PPM     30000    /* +-3 %: more than two 1 % divider resistors can explain */
#define BM_U_CAL_MIN_MV       2000     /* plausible reference voltage for "ucal" */
#define BM_U_CAL_MAX_MV       5000
/* EIS timing ("ewait"); defaults = values verified so far */
#define BM_DEFAULT_EIS_WAIT_P10       35u    /* 3.5 excitation periods ... */
#define BM_DEFAULT_EIS_WAIT_EXTRA_MS  500u   /* ... + 500 ms (verified against the fixed times) */
#define BM_DEFAULT_EIS_WAIT_MIN_MS    100u   /* fast range: Zellhalter value */
#define BM_DEFAULT_EIS_PAUSE_FAST_MS  200u   /* fast range: Zellhalter value */
#define BM_EIS_WAIT_P10_MIN           30u    /* 0 = fixed Zellhalter table, else 30..100 */
#define BM_EIS_WAIT_P10_MAX           100u
#define BM_EIS_WAIT_EXTRA_MAX_MS      3000u
#define BM_EIS_WAIT_MIN_MIN_MS        20u    /* minimum waiting time 20..250 ms (never below the */
#define BM_EIS_WAIT_MIN_MAX_MS        250u   /* measuring time / 3 periods, see eis.c) */
#define BM_EIS_PAUSE_FAST_MAX_MS      1000u
typedef struct
{
    uint8_t i2cAddr;      /* BM_I2C_ADDR_MIN..BM_I2C_ADDR_MAX */
    uint8_t numEis;       /* BM_NUM_EIS_CELL_ONLY or BM_NUM_EIS_WITH_STACK */
    int16_t iZeroMv;      /* mV at the ADC for 0 A (default 1650 until "izero" is stored) */
    int16_t uCorrPpm;     /* cell voltage correction: U = U_measured * (1 + uCorrPpm / 1e6) */
    uint8_t  eisWaitP10;      /* waiting time: eisWaitP10 / 10 excitation periods ... (0 = fixed table) */
    uint8_t  eisWaitMinMs;    /* minimum waiting time in the fast range */
    uint16_t eisWaitExtraMs;  /* ... + eisWaitExtraMs */
    uint16_t eisPauseFastMs;  /* pause after a single measurement in the fast range */
} BmConfig_t;

/* Loads the settings from flash (defaults if the page is empty / invalid). */
void BmConfig_Load(void);

/* Current settings (RAM copy). Change fields, then call BmConfig_Save(). */
BmConfig_t *BmConfig_Get(void);

/* Writes the RAM copy to flash (erase + program, ~25 ms, CPU stalls meanwhile).
 * Does nothing if the flash already holds exactly these values, so repeated
 * calls do not wear the flash (STM32C0: >= 10000 erase cycles per page).
 * Only the console commands addr / neis / izero / ucal / ewait call it - never the normal
 * operation. Returns 1 on success. */
uint8_t BmConfig_Save(void);

#endif /* BM_CONFIG_H */
