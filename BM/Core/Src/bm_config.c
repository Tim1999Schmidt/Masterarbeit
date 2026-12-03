/**
 ******************************************************************************
 * @file    bm_config.c
 * @brief   See bm_config.h.
 ******************************************************************************
 */
#include "bm_config.h"
#include <string.h>
#include <stddef.h>

#define CFG_PAGE          15u
#define CFG_ADDR          (FLASH_BASE + CFG_PAGE * FLASH_PAGE_SIZE)   /* 0x08007800 */
/* Format version of the stored record. Load() only accepts a record with exactly
 * this version; an erased page reads 0xFFFF and is therefore never taken as valid.
 * Increase it whenever the layout of CfgRecord_t changes, so that a record in
 * the old layout is not misread (the board then starts with the defaults). */
#define CFG_RECORD_VERSION    3u
#define CFG_RECORD_VERSION_V2 2u    /* 16-byte layout (one EIS formula): still read (migration) */
#define CFG_RECORD_VERSION_V1 1u    /* old 8-byte layout without uCorrPpm: still read (migration) */

/* Stored record: three 64-bit double words (the flash programming unit). */
typedef struct
{
    uint16_t version;     /* CFG_RECORD_VERSION */
    uint8_t  i2cAddr;
    uint8_t  numEis;
    int16_t  iZeroMv;
    int16_t  uCorrPpm;
    uint8_t  eisWaitAP10;
    uint8_t  eisWaitBP10;
    uint16_t eisWaitAMs;
    uint16_t eisWaitBMs;
    uint8_t  eisWaitMinMs;
    uint8_t  eisRangeMask;
    uint16_t eisPauseFastMs;
    uint16_t reserved[2]; /* CFG_UNSET_HALFWORD */
    uint16_t check;       /* ~(sum of all halfwords above) */
} CfgRecord_t;

/* record version 2 (one EIS formula; the EIS fields were 0xFF.. if never set) */
typedef struct
{
    uint16_t version;     /* CFG_RECORD_VERSION_V2 */
    uint8_t  i2cAddr;
    uint8_t  numEis;
    int16_t  iZeroMv;
    int16_t  uCorrPpm;
    uint8_t  eisWaitP10;
    uint8_t  eisWaitMinMs;
    uint16_t eisWaitExtraMs;
    uint16_t eisPauseFastMs;
    uint16_t check;
} CfgRecordV2_t;

/* record version 1 (firmware before the voltage correction) */
typedef struct
{
    uint16_t version;     /* CFG_RECORD_VERSION_V1 */
    uint8_t  i2cAddr;
    uint8_t  numEis;
    int16_t  iZeroMv;
    uint16_t check;       /* ~(sum of the 3 halfwords above) */
} CfgRecordV1_t;

#define CFG_UNSET_HALFWORD    0xFFFFu
#define DOUBLE_WORD_BYTES     8u
#define WORDS_PER_DOUBLE_WORD 2u
#define CFG_WORDS             (sizeof(CfgRecord_t) / sizeof(uint32_t))
#define CHECKED_HALFWORDS(T)  ((offsetof(T, check)) / sizeof(uint16_t))

#define CFG_V2_WAIT_MIN_MS    100u  /* v2: fast range always with min/pause, unset = Zellhalter values */
#define CFG_V2_PAUSE_FAST_MS  200u

typedef char cfg_record_is_24_bytes[(sizeof(CfgRecord_t) == 3u * DOUBLE_WORD_BYTES) ? 1 : -1];
typedef char cfg_record_v2_is_16_bytes[(sizeof(CfgRecordV2_t) == 2u * DOUBLE_WORD_BYTES) ? 1 : -1];
typedef char cfg_record_v1_is_8_bytes[(sizeof(CfgRecordV1_t) == DOUBLE_WORD_BYTES) ? 1 : -1];

static BmConfig_t cfg;

static uint16_t Check(const void *record, uint32_t halfwords)
{
    const uint16_t *h = (const uint16_t *)record;
    uint16_t sum = 0u;
    uint32_t i;
    for (i = 0u; i < halfwords; i++)
        sum = (uint16_t)(sum + h[i]);
    return (uint16_t)~sum;
}

static uint8_t ValidBase(uint8_t i2cAddr, uint8_t numEis)
{
    return (i2cAddr >= BM_I2C_ADDR_MIN && i2cAddr <= BM_I2C_ADDR_MAX &&
            (numEis == BM_NUM_EIS_CELL_ONLY || numEis == BM_NUM_EIS_WITH_STACK)) ? 1u : 0u;
}

static void EisDefaults(void)
{
    cfg.eisWaitAP10    = BM_DEFAULT_EIS_WAIT_A_P10;
    cfg.eisWaitAMs     = BM_DEFAULT_EIS_WAIT_A_MS;
    cfg.eisWaitBP10    = BM_DEFAULT_EIS_WAIT_B_P10;
    cfg.eisWaitBMs     = BM_DEFAULT_EIS_WAIT_B_MS;
    cfg.eisWaitMinMs   = BM_DEFAULT_EIS_WAIT_MIN_MS;
    cfg.eisPauseFastMs = BM_DEFAULT_EIS_PAUSE_FAST_MS;
    cfg.eisRangeMask   = BM_DEFAULT_EIS_RANGE_MASK;
}

static uint8_t ValidP10(uint8_t p10)
{
    return (p10 == 0u || (p10 >= BM_EIS_WAIT_P10_MIN && p10 <= BM_EIS_WAIT_P10_MAX)) ? 1u : 0u;
}

/* EIS timing fields: every field separately, out of range (incl. unset 0xFF..) -> keep default */
static void TakeEis(uint8_t aP10, uint16_t aMs, uint8_t bP10, uint16_t bMs, uint8_t minMs,
                    uint16_t pauseMs, uint8_t mask)
{
    if (ValidP10(aP10))                                                cfg.eisWaitAP10    = aP10;
    if (aMs <= BM_EIS_WAIT_EXTRA_MAX_MS)                               cfg.eisWaitAMs     = aMs;
    if (ValidP10(bP10))                                                cfg.eisWaitBP10    = bP10;
    if (bMs <= BM_EIS_WAIT_EXTRA_MAX_MS)                               cfg.eisWaitBMs     = bMs;
    if (minMs >= BM_EIS_WAIT_MIN_MIN_MS && minMs <= BM_EIS_WAIT_MIN_MAX_MS) cfg.eisWaitMinMs = minMs;
    if (pauseMs <= BM_EIS_PAUSE_FAST_MAX_MS)                           cfg.eisPauseFastMs = pauseMs;
    if (mask <= BM_EIS_RANGE_MASK_ALL)                                 cfg.eisRangeMask   = mask;
}

static void TakeBase(uint8_t i2cAddr, uint8_t numEis, int16_t iZeroMv)
{
    cfg.i2cAddr = i2cAddr;
    cfg.numEis  = numEis;
    cfg.iZeroMv = (iZeroMv >= BM_I_ZERO_MIN_MV && iZeroMv <= BM_I_ZERO_MAX_MV)
                  ? iZeroMv : BM_DEFAULT_I_ZERO_MV;
}

void BmConfig_Load(void)
{
    CfgRecord_t   r;
    CfgRecordV2_t r2;
    CfgRecordV1_t r1;
    memcpy(&r,  (const void *)CFG_ADDR, sizeof(r));
    memcpy(&r2, (const void *)CFG_ADDR, sizeof(r2));
    memcpy(&r1, (const void *)CFG_ADDR, sizeof(r1));

    cfg.uCorrPpm = BM_DEFAULT_U_CORR_PPM;
    EisDefaults();
    if (r.version == CFG_RECORD_VERSION && r.check == Check(&r, CHECKED_HALFWORDS(CfgRecord_t)) &&
        ValidBase(r.i2cAddr, r.numEis))
    {
        TakeBase(r.i2cAddr, r.numEis, r.iZeroMv);
        if (r.uCorrPpm >= -BM_U_CORR_MAX_PPM && r.uCorrPpm <= BM_U_CORR_MAX_PPM)
            cfg.uCorrPpm = r.uCorrPpm;
        TakeEis(r.eisWaitAP10, r.eisWaitAMs, r.eisWaitBP10, r.eisWaitBMs, r.eisWaitMinMs,
                r.eisPauseFastMs, r.eisRangeMask);
    }
    else if (r2.version == CFG_RECORD_VERSION_V2 && r2.check == Check(&r2, CHECKED_HALFWORDS(CfgRecordV2_t)) &&
             ValidBase(r2.i2cAddr, r2.numEis))
    {
        /* version 2: same behaviour as that firmware: formula A in all ranges incl. the
         * fast range (min / pause, unset = Zellhalter values), formula B off */
        TakeBase(r2.i2cAddr, r2.numEis, r2.iZeroMv);
        if (r2.uCorrPpm >= -BM_U_CORR_MAX_PPM && r2.uCorrPpm <= BM_U_CORR_MAX_PPM)
            cfg.uCorrPpm = r2.uCorrPpm;
        cfg.eisWaitMinMs   = CFG_V2_WAIT_MIN_MS;
        cfg.eisPauseFastMs = CFG_V2_PAUSE_FAST_MS;
        TakeEis(r2.eisWaitP10, r2.eisWaitExtraMs, BM_DEFAULT_EIS_WAIT_B_P10, BM_DEFAULT_EIS_WAIT_B_MS,
                r2.eisWaitMinMs, r2.eisPauseFastMs, BM_EIS_RANGE_MASK_ALL);
    }
    else if (r1.version == CFG_RECORD_VERSION_V1 && r1.check == Check(&r1, CHECKED_HALFWORDS(CfgRecordV1_t)) &&
             ValidBase(r1.i2cAddr, r1.numEis))
    {
        /* old record: keep address, number of TLE9010 and current zero; the
         * new layout is written with the next BmConfig_Save() */
        TakeBase(r1.i2cAddr, r1.numEis, r1.iZeroMv);
    }
    else
    {
        cfg.i2cAddr = BM_DEFAULT_I2C_ADDR;
        cfg.numEis  = BM_DEFAULT_NUM_EIS;
        cfg.iZeroMv = BM_DEFAULT_I_ZERO_MV;
    }
}

BmConfig_t *BmConfig_Get(void)
{
    return &cfg;
}

/* ---- flash access directly via the registers ---------------------------------
 * Same procedure as HAL_FLASHEx_Erase / HAL_FLASH_Program (standard 64-bit
 * programming, runs from flash, no RAM function needed). Using the HAL would
 * also link FLASH_Program_Fast, which ST places in RAM as executable code. */
#define FLASH_SR_ERRORS  (FLASH_SR_OPERR | FLASH_SR_PROGERR | FLASH_SR_WRPERR | FLASH_SR_PGAERR | \
                          FLASH_SR_SIZERR | FLASH_SR_PGSERR | FLASH_SR_MISERR | FLASH_SR_FASTERR | \
                          FLASH_SR_RDERR | FLASH_SR_OPTVERR)

/* timeout of WaitReady() in polling loops: a page erase takes ~22 ms, the loop
 * runs at least ~1 M times per 100 ms at 48 MHz -> generous margin */
#define FLASH_WAIT_LOOPS  2000000u

static uint8_t WaitReady(void)
{
    uint32_t guard = FLASH_WAIT_LOOPS;
    while ((FLASH->SR & (FLASH_SR_BSY1 | FLASH_SR_CFGBSY)) != 0u)
    {
        if (--guard == 0u)
            return 0u;
    }
    return ((FLASH->SR & FLASH_SR_ERRORS) == 0u) ? 1u : 0u;
}

static uint8_t ErasePageAndProgram(const uint32_t *w, uint32_t words)
{
    uint8_t ok;
    uint32_t i;

    FLASH->KEYR = FLASH_KEY1;                    /* unlock sequence (RM0490, FLASH_KEYR) */
    FLASH->KEYR = FLASH_KEY2;
    FLASH->SR = FLASH_SR_ERRORS | FLASH_SR_EOP;   /* clear old flags */

    ok = WaitReady();
    if (ok)
    {
        FLASH->CR = FLASH_CR_PER | (CFG_PAGE << FLASH_CR_PNB_Pos);
        FLASH->CR |= FLASH_CR_STRT;
        ok = WaitReady();
        FLASH->CR &= ~FLASH_CR_PER;
    }
    for (i = 0u; ok && i < words; i += WORDS_PER_DOUBLE_WORD)
    {
        volatile uint32_t *dst = (volatile uint32_t *)CFG_ADDR + i;
        FLASH->CR |= FLASH_CR_PG;
        dst[0] = w[i];                                /* a double word: two word writes */
        dst[1] = w[i + 1u];
        ok = WaitReady();
        FLASH->CR &= ~FLASH_CR_PG;
    }
    FLASH->SR = FLASH_SR_ERRORS | FLASH_SR_EOP;
    FLASH->CR |= FLASH_CR_LOCK;
    return ok;
}

uint8_t BmConfig_Save(void)
{
    CfgRecord_t r;
    uint32_t w[CFG_WORDS];

    r.version  = CFG_RECORD_VERSION;
    r.i2cAddr  = cfg.i2cAddr;
    r.numEis   = cfg.numEis;
    r.iZeroMv  = cfg.iZeroMv;
    r.uCorrPpm = cfg.uCorrPpm;
    r.eisWaitAP10    = cfg.eisWaitAP10;
    r.eisWaitBP10    = cfg.eisWaitBP10;
    r.eisWaitAMs     = cfg.eisWaitAMs;
    r.eisWaitBMs     = cfg.eisWaitBMs;
    r.eisWaitMinMs   = cfg.eisWaitMinMs;
    r.eisRangeMask   = cfg.eisRangeMask;
    r.eisPauseFastMs = cfg.eisPauseFastMs;
    r.reserved[0]    = CFG_UNSET_HALFWORD;
    r.reserved[1]    = CFG_UNSET_HALFWORD;
    r.check    = Check(&r, CHECKED_HALFWORDS(CfgRecord_t));

    /* unchanged: do not erase/program the page again (flash endurance) */
    if (memcmp((const void *)CFG_ADDR, &r, sizeof(r)) == 0)
        return 1u;

    memcpy(w, &r, sizeof(w));
    if (!ErasePageAndProgram(w, CFG_WORDS))
        return 0u;
    return (memcmp((const void *)CFG_ADDR, &r, sizeof(r)) == 0) ? 1u : 0u;
}
