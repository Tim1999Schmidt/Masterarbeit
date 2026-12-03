/**
 ******************************************************************************
 * @file    uart_comm.h
 * @brief   Debug console of the BM on USART1 (PA9/PA10), reachable over USB via
 *          the onboard FT231X. For bring-up and tests without the MM, and to
 *          set the per-board settings (I2C address, number of TLE9010).
 *
 * Terminal: 115200 baud, 8N1, no flow control. Lines end with CR and/or LF
 * (max. 40 characters), no echo (switch on "local echo"), not case sensitive.
 * Numbers decimal or 0x.. hex. Replies start with "OK" or "ERR <code>" (code =
 * ERROR_CODE of the I2C interface, see i2c_comm.h).
 *
 *   s                       status: st (STATUS bits as I2C), err, conz, errq,
 *                           loc/ext (ERR_LOC_OUT / ERR_EXT_OUT), prog, addr,
 *                           neis, izero, ucorr (ppm) + measurements
 *   m                       measurements: u (mV), i_dc (mA, DC current = mean over 2 s), t (degC), vdda (mV),
 *                           cal (raw counts on the temperature references)
 *   conz [0|1]              show / set CONNECT_Z (not during a sweep); switched off
 *                           by the BM itself at |DC cell current| >= imax (ERR 9, "clear")
 *   imax [mA]               show / set the rail current limit 100..2500 mA (both
 *                           directions, RAM only, 2500 after reset)
 *   eis c f1 f2 a w n [t]   start sweep: chip (0 cell, 1 stack), start and stop
 *                           frequency index (0 = 7812.5 Hz .. 51 = 1.09 Hz),
 *                           amplitude 0..5 (50..500 mA), waveform (0 sine,
 *                           1 rectangle), averages 1..9, optional measuring time
 *                           0..7 = 25, 50, 100 .. 3200 ms (without: 1 = 50 ms)
 *   abort                   stop the sweep
 *   res                     results of the last sweep:
 *                           RES;idx;f_Hz;re_uOhm;im_uOhm;t_wait_ms
 *                           (t_wait_ms: waiting time per single measurement used)
 *   ewait [ap am bp bm min pause]  show / set the EIS timing formulas (flash,
 *                           active with the next sweep): waiting time per single
 *                           measurement = shorter of formula A (ap/10 periods +
 *                           am ms) and B (bp/10 periods + bm ms), p 0 = formula
 *                           off; fast range: min = waiting time, pause = pause
 *                           after a measurement. Defaults 35 500 45 100 70 20
 *   emode [mask]            show / set per range: bit k = 1 formula, 0 fixed
 *                           Zellhalter time (flash). Ranges (index, waiting time):
 *                           0: 0-27 (7812.5-69.75 Hz, 100 ms, pause 200 ms)
 *                           1: 28-31 (200 ms)  2: 32-35 (400 ms)  3: 36-39 (700 ms)
 *                           4: 40-43 (1.2 s)   5: 44-47 (2.3 s)   6: 48-51 (4.5 s)
 *                           Default 0x7F; Zellhalter behaviour: 0x00
 *   addr [0x08..0x77]       show / set the I2C address (stored in flash, active at once)
 *   neis [1|2]              show / set the number of TLE9010 (2 only on the first BM)
 *   izero                   current zero calibration (no current may flow!), stored
 *                           (done automatically 1 s after reset, RAM only; the stored
 *                           value is the fallback if that reading is implausible)
 *   ucal [mV|0]             cell voltage correction: "ucal 4107" compares the cell
 *                           voltage (averaged over 1 s) with this reference value
 *                           (multimeter at the cell) and stores the correction in
 *                           flash (max. +-3 %); "ucal 0" removes it; without a
 *                           value: show it (ppm)
 *   recal                   recalibrate the temperature front-end
 *   clear                   clear the error code, reset the TLE9015 ERRQ
 *   rd node reg             bring-up: raw read of a TLE9010 register, shows the
 *                           received bytes (expected: id reg data_hi data_lo crc)
 *   log [ms]                periodic line every ms (>= 100), 0 = off:
 *                           LOG;ms;u_mV;i_dc_mA;t_degC;status;error;progress
 *
 * Can be left out with BM_ENABLE_UART = 0 (bm_config.h) if flash gets short.
 ******************************************************************************
 */
#ifndef UART_COMM_H
#define UART_COMM_H

#include "main.h"

void UartComm_Init(void);     /* after MX_USART1_UART_Init() */
void UartComm_Update(void);   /* every main loop iteration */

#endif /* UART_COMM_H */
