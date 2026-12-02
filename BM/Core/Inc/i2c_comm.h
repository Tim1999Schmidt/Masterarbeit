/**
 ******************************************************************************
 * @file    i2c_comm.h
 * @brief   I2C1 slave register map of the BM towards the master board (MM),
 *          via the PCA9615 differential I2C buffer. Same protocol as the PM.
 *
 * Address: 7-bit, per board from flash (bm_config.h), set with the "addr"
 * command of the debug console. The default 0x10 means "not assigned yet":
 * the MM reports such a board and does not use it; real BMs use 0x11, 0x12, ...
 *
 *   Master write:  [register address][data bytes...]  (P)
 *     The bytes of ONE write take effect together at its end. Writes to
 *     read-only registers / beyond the map are ignored.
 *   Master read:   [register address](Sr)[data bytes...] (P)
 *     Consistent snapshot taken when the read starts.
 * Multi-byte fields little-endian, signed unless noted.
 *
 *   Addr  Name        R/W  Type    Meaning
 *   0x00  STATUS       RO  uint8   bit0 EIS busy, bit1 results of the last sweep available,
 *                                  bit2 error (see ERROR_CODE), bit3 tab temperature valid,
 *                                  bit4 CONNECT_Z on, bit5 TLE9015 ERRQ latched,
 *                                  bit6 stack TLE9010 present (numEis = 2),
 *                                  bit7 current outside the measuring range
 *   0x01  CONTROL      W   uint8   bit0 start EIS sweep (with 0x04..0x0A), bit1 abort sweep,
 *                                  bit2 clear error (+ reset ERRQ), bit3 recalibrate the
 *                                  temperature front-end, bit4 current zero calibration
 *                                  (no current may flow; RAM only, as often as needed;
 *                                  also done automatically 1 s after reset, with the value
 *                                  stored by the console command "izero" as fallback if
 *                                  that reading is implausible)              (reads back 0)
 *   0x02  ERROR_CODE   RO  uint8   0 none, 1 EIS config, 2 busy, 3 EIS communication,
 *                                  4 CONNECT_Z does not fit (no longer raised),
 *                                  5 temperature sensor, 6 TLE9015 ERRQ, 7 flash,
 *                                  8 TLE9010 ADC saturated (sweep stopped),
 *                                  9 overcurrent: |DC cell current| >= RAIL_I_MAX (both
 *                                    directions) with CONNECT_Z on -> CONNECT_Z switched
 *                                    off, = 1 refused until cleared
 *   0x03  CONNECT_Z    RW  uint8   0 = single cell, 1 = cell on the parallel rail (stack
 *                                  measurement). Only changed while no sweep runs.
 *                                  Switched off by the BM itself at |I| >= RAIL_I_MAX
 *                                  (error 9). The MM must check the cell voltages first!
 *   0x04  EIS_CHIP     RW  uint8   0 = cell TLE9010, 1 = stack TLE9010 (first BM only)
 *   0x05  F_START      RW  uint8   frequency index 0..51 (0 = 7812.5 Hz, 51 = 1.09 Hz)
 *   0x06  F_STOP       RW  uint8   frequency index F_START..51
 *   0x07  AMPLITUDE    RW  uint8   0..5 = 50, 100, 200, 300, 400, 500 mA
 *   0x08  WAVEFORM     RW  uint8   0 = sine, 1 = rectangle
 *   0x09  AVERAGES     RW  uint8   1..9
 *   0x0A  MEAS_TIME    RW  uint8   measuring time per single measurement 0..7 = 25, 50,
 *                                  100, 200, 400, 800, 1600, 3200 ms (default 1 = 50 ms);
 *                                  the TLE9010 extends it to at least 3 excitation periods
 *   0x0B  PROGRESS     RO  uint8   frequency index being measured, 0xFF = idle
 *   0x0C  NUM_EIS      RO  uint8   number of TLE9010 on this board (1 / 2)
 *   0x0D  U_CELL       RO  uint16  mV
 *   0x0F  I_CELL       RO  int16   mA, DC current (mean over 2 s, see cell_meas.h)
 *   0x11  T_TAB        RO  int16   degC x100 (tab PT1000)
 *   0x13  CAL_LOW      RO  uint16  raw counts on the 1.00 kOhm reference (diagnostics)
 *   0x15  CAL_HIGH     RO  uint16  raw counts on the 1.20 kOhm reference (diagnostics)
 *   0x17  RES_INDEX    RW  uint8   frequency index whose result appears at 0x19..0x24
 *   0x18  RES_VALID    RO  uint8   1 = RES_INDEX was part of the last completed sweep
 *   0x19  RES_FREQ     RO  uint32  frequency of RES_INDEX in 0.01 Hz
 *   0x1D  RES_RE       RO  int32   real part in uOhm
 *   0x21  RES_IM       RO  int32   imaginary part in uOhm
 *   0x25  RAIL_I_MAX   RW  uint16  rail current limit in mA (magnitude, charging and
 *                                  discharging) 100..2500, RAM only, 2500 after reset;
 *                                  other values are ignored (the register keeps the limit
 *                                  in effect). Both bytes in one write.
 *
 * Register map: 0x27 (39) bytes. Reading one result: write [0x17][index] (P),
 * then [0x18](Sr) and read 13 bytes (RES_VALID .. RES_IM). The result fields
 * are filled at the start of each read, so they always belong to the RES_INDEX
 * written before.
 *
 * Typical sequence of the MM:
 *   single cell: CONNECT_Z = 0, write 0x04..0x0A, CONTROL = 0x01, poll STATUS
 *                until bit0 = 0, check bit1/ERROR_CODE, read the results.
 *   stack:       read U_CELL of all BMs, compare; CONNECT_Z = 1 on all BMs;
 *                on the first BM EIS_CHIP = 1, ..., CONTROL = 0x01; afterwards
 *                CONNECT_Z = 0 on all BMs.
 ******************************************************************************
 */
#ifndef I2C_COMM_H
#define I2C_COMM_H

#include "main.h"

/* Sets the slave address (from bm_config), enables the I2C1 interrupt and
 * starts listening. Call once after MX_I2C1_Init(). */
void I2cComm_Init(void);

/* Refreshes the read-only registers and executes what the master wrote.
 * Call once per main loop iteration. */
void I2cComm_Update(void);

/* Changes the slave address at runtime (debug console "addr"). */
void I2cComm_SetAddress(uint8_t addr7);

#endif /* I2C_COMM_H */
