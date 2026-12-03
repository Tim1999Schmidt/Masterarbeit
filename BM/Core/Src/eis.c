/**
 ******************************************************************************
 * @file    eis.c
 * @brief   See eis.h.
 ******************************************************************************
 */
#include "eis.h"
#include "tle9015.h"
#include "bm_config.h"

#define R_SHUNT_OHM           0.1f      /* RS_CELL / RS_STACK, 100 mOhm */
#define UOHM_PER_OHM          1.0e6f
#define POWERUP_DELAY_MS      500u      /* TLE9010 start-up (stack chip: without CONNECT_Z the rail is only
                                         * supplied via the body diode of T1, i.e. one diode drop lower) */
#define AVERAGE_PAUSE_MS      200u      /* pause after a single measurement (Zellhalter firmware);
                                         * fast range with formula: BmConfig eisPauseFastMs ("ewait") */
#define STOP_TO_READ_DELAY_US 100u      /* after the stop command, before reading the result */
#define SETTLING_DEFAULT_MS     1u      /* settling_time 0000 = 1 ms */
#define MEAS_WAIT_MARGIN_DIV    4u      /* wait at least measuring time + 1/4 of it + settling */
/* Waiting time from the frequency (see MeasWaitMs()): the TLE9010 does not clear zmeas_start at
 * the end of a measurement (tested), and until the stop command the excitation keeps drawing
 * about its peak current. Measured end of a measurement at 1.1 .. 3.8 Hz (cell voltage log):
 * 3 periods + 0.3 .. 0.6 s. Waiting 3.5 periods + 500 ms leaves at least ~0.25 s margin
 * (verified: same results as the fixed times). */
#define TENTHS_PER_UNIT        10u
#define MIN_MEAS_PERIODS        3u      /* the TLE9010 measures at least 3 excitation periods */
#define MS_PER_S             1000u
#define CENTI_PER_UNIT        100u
#define HALF_PI_F             1.57079632679490f

/* ---- ZMEAS_CFG register (0x0C): field positions --------------------------
 *   bit 15..14 mux_sel   bit 13 waveform   bit 12..10 measurement_time
 *   bit  9..6  freq div (octave)  bit 5..4 freq fund (fine step)  bit 3..0 settling_time */
#define CFG_MUX_SEL_POS        14u
#define CFG_WAVEFORM_POS       13u
#define CFG_MEAS_TIME_POS      10u
#define CFG_FREQ_DIV_POS        6u
#define CFG_FREQ_FUND_POS       4u
#define CFG_SETTLING_POS        0u
/* fixed field values (Zellhalter firmware) */
#define CFG_MUX_SEL             0u      /* input multiplexer: default */
#define CFG_MEAS_TIME_CODE_25MS 0x7u    /* measuring time code of 25 ms; the code counts down as
                                         * the time doubles: 111 = 25 ms .. 000 = 3200 ms (register
                                         * description p. 62; Table 9 lists the codes reversed) */
#define CFG_SETTLING_NONE       0u      /* no extra settling time */

/* ---- ZMEAS_MAG register (0x0E): |Z| = mantissa * 2^-(MAG_EXP_OFFSET + exponent) * R_shunt */
#define MAG_MANTISSA_SHIFT      4u      /* bits 15..4 = 12-bit mantissa */
#define MAG_EXPONENT_MASK    0x0Fu      /* bits  3..0 = 4-bit exponent */
#define MAG_EXP_OFFSET         10u

/* ---- ZMEAS_PHASE register (0x0F): 16 bit, 65536 steps = one full turn (2 pi) */
#define PHASE_HALF_TURN     32768u      /* = pi */
#define PHASE_QUADRANT_SHIFT   14u      /* bits 15..14 of the angle = quadrant 0..3 */
#define PHASE_QUARTER_MASK 0x3FFFu      /* bits 13..0 = angle inside the quadrant */
#define PHASE_QUARTER_STEPS 16384.0f    /* steps per quadrant (= pi/2) */

/* ZMEAS_AMPLITUDE register code per amplitude index (values from the Zellhalter
 * firmware / Infineon; the code is proportional to the current, ~29.85 per mA) */
static const struct
{
    uint16_t mA;
    uint16_t regCode;
} amplitudeTable[EIS_AMPLITUDE_COUNT] =
{
    {  50u, 0x05D4u },
    { 100u, 0x0BA9u },
    { 200u, 0x1751u },
    { 300u, 0x22FAu },
    { 400u, 0x2EA2u },
    { 500u, 0x3A4Bu },
};

/* Waiting time after the start of a measurement, per frequency range
 * (based on the Infineon values of the Zellhalter firmware): index <= lastIndex
 * -> waitMs. Each value covers 3 excitation periods (the minimum the TLE9010
 * extends a measurement to) and a measuring time of up to 50 ms, plus the 1 ms
 * default settling time. Longer measuring times are covered by MeasWaitMs().
 * The Infineon values were made for 25 ms; only the first range (50 ms) was too
 * short for 50 ms and is now part of the 100 ms range. */
static const struct
{
    uint8_t  lastIndex;
    uint16_t waitMs;
} waitTable[] =
{
    { 27u,  100u },     /* 7812.5 Hz .. 69.75 Hz */
    { 31u,  200u },
    { 35u,  400u },
    { 39u,  700u },
    { 43u, 1200u },
    { 47u, 2300u },
    { EIS_FREQ_INDEX_MAX, 4500u },   /* .. 1.09 Hz */
};

typedef enum { ST_IDLE, ST_POWERUP, ST_FREQ_SETUP, ST_MEAS_START, ST_MEAS_WAIT, ST_PAUSE } EisState_t;

static EisState_t   state = ST_IDLE;
static Eis_Config_t cfg;
static uint8_t      numNodes;
static uint8_t      node;
static uint8_t      freq;            /* current frequency index */
static uint8_t      avg;             /* averages done for the current frequency */
static uint32_t     tick, waitMs;
static uint32_t     pauseMs;         /* pause after each single measurement of this frequency */
static uint16_t     waitUsedMs[EIS_NUM_FREQ];   /* waiting time used per frequency (diagnostics) */
static float        sumRe, sumIm;
static volatile uint8_t abortRequest;
static Eis_Result_t lastResult = EIS_OK;

/* results of the last completed sweep */
static int32_t      resRe[EIS_NUM_FREQ], resIm[EIS_NUM_FREQ];
static volatile uint8_t resValid;    /* 1 = resFirst..resLast hold a completed sweep */
static uint8_t      resFirst, resLast;

/* ---- helpers --------------------------------------------------------------- */
uint32_t EIS_FreqCentiHz(uint8_t index)
{
    const uint32_t fund = index % EIS_FREQ_STEPS_PER_OCTAVE;
    const uint32_t div  = index / EIS_FREQ_STEPS_PER_OCTAVE;
    /* f_max / (1 + fund/4) / 2^div = 4 * f_max / (4 + fund) / 2^div [0.01 Hz], rounded:
     * computed with one extra bit (2x) and halved at the end */
    return (((2u * EIS_FREQ_STEPS_PER_OCTAVE * EIS_F_MAX_CENTI_HZ) / (EIS_FREQ_STEPS_PER_OCTAVE + fund) >> div) + 1u) / 2u;
}

static uint32_t WaitTimeMs(uint8_t index)
{
    uint8_t i = 0u;
    while (index > waitTable[i].lastIndex)
        i++;
    return waitTable[i].waitMs;
}

typedef char wait_table_matches_ranges[(sizeof(waitTable) / sizeof(waitTable[0]) == BM_EIS_RANGES) ? 1 : -1];

#define FAST_RANGE            0u        /* first range of the table: 100 ms, 7812.5 .. 69.75 Hz */
#define NO_FORMULA     0xFFFFFFFFu

/* range of the Zellhalter table the frequency index belongs to */
static uint8_t RangeOf(uint8_t index)
{
    uint8_t i = 0u;
    while (index > waitTable[i].lastIndex)
        i++;
    return i;
}

/* range uses the formula (BmConfig eisRangeMask bit set, console "emode") */
static uint8_t UsesFormula(uint8_t index)
{
    return ((BmConfig_Get()->eisRangeMask >> RangeOf(index)) & 1u);
}

/* p10/10 excitation periods + extraMs; NO_FORMULA if switched off (p10 = 0) */
static uint32_t Formula(uint8_t p10, uint16_t extraMs, uint8_t index)
{
    if (p10 == 0u)
        return NO_FORMULA;
    return ((uint32_t)p10 * MS_PER_S * CENTI_PER_UNIT) / (TENTHS_PER_UNIT * EIS_FreqCentiHz(index)) + extraMs;
}

/* wait time per single measurement (settings: BmConfig eis*, console "ewait" / "emode"):
 *   lower bound for all ranges: 1.25 x (measuring time, at least 3 periods) + settling
 *   fixed (range bit 0):  Zellhalter rule max(table value, lower bound)
 *   formula, fast range:  max(eisWaitMinMs, lower bound)
 *   formula, other range: min(formula A, formula B), at least the lower bound and at most
 *                         the Zellhalter rule (both formulas off: Zellhalter rule) */
static uint32_t MeasWaitMs(uint8_t index)
{
    const BmConfig_t *bc   = BmConfig_Get();
    const uint32_t measMs  = (uint32_t)EIS_MEAS_TIME_MIN_MS << cfg.measTime;
    const uint32_t periods = (MIN_MEAS_PERIODS * MS_PER_S * CENTI_PER_UNIT) / EIS_FreqCentiHz(index);
    const uint32_t meas    = (measMs > periods) ? measMs : periods;
    const uint32_t lower   = meas + meas / MEAS_WAIT_MARGIN_DIV + SETTLING_DEFAULT_MS;
    const uint32_t table   = WaitTimeMs(index);
    const uint32_t w       = (table > lower) ? table : lower;
    uint32_t f, fb;

    if (!UsesFormula(index))
        return w;
    if (RangeOf(index) == FAST_RANGE)
        return (bc->eisWaitMinMs > lower) ? bc->eisWaitMinMs : lower;

    f  = Formula(bc->eisWaitAP10, bc->eisWaitAMs, index);
    fb = Formula(bc->eisWaitBP10, bc->eisWaitBMs, index);
    if (fb < f)
        f = fb;
    if (f < lower)
        f = lower;
    return (f < w) ? f : w;
}

static uint16_t CfgRegister(uint8_t index)
{
    return (uint16_t)((CFG_MUX_SEL                                         << CFG_MUX_SEL_POS)   |
                      ((uint32_t)(cfg.waveform & 1u)                      << CFG_WAVEFORM_POS)  |
                      ((uint32_t)(CFG_MEAS_TIME_CODE_25MS - cfg.measTime) << CFG_MEAS_TIME_POS) |
                      ((uint32_t)(index / EIS_FREQ_STEPS_PER_OCTAVE)      << CFG_FREQ_DIV_POS)  |
                      ((uint32_t)(index % EIS_FREQ_STEPS_PER_OCTAVE)      << CFG_FREQ_FUND_POS) |
                      (CFG_SETTLING_NONE                                  << CFG_SETTLING_POS));
}

/* sin and cos of x in [0, pi/2): Taylor series up to x^11 / x^12 (truncation
 * error < 6e-8, below float resolution). Own implementation instead of
 * sinf()/cosf() from the C library: those need ~2.5 KB flash for the general
 * argument reduction, which is not needed here - the quadrant comes exactly
 * from the integer phase register. */
static void SinCosFirstQuadrant(float x, float *s, float *c)
{
    const float x2 = x * x;
    *s = x * (1.0f + x2 * (-1.0f / 6.0f + x2 * (1.0f / 120.0f + x2 * (-1.0f / 5040.0f +
             x2 * (1.0f / 362880.0f + x2 * (-1.0f / 39916800.0f))))));
    *c = 1.0f + x2 * (-0.5f + x2 * (1.0f / 24.0f + x2 * (-1.0f / 720.0f + x2 * (1.0f / 40320.0f +
             x2 * (-1.0f / 3628800.0f + x2 * (1.0f / 479001600.0f))))));
}

void EIS_RawToReIm(uint16_t magRaw, uint16_t phaseRaw, float *reUOhm, float *imUOhm)
{
    const uint32_t mant = magRaw >> MAG_MANTISSA_SHIFT;
    const uint32_t ex   = magRaw & MAG_EXPONENT_MASK;
    /* |Z| = mant * 2^-(10+exp) * R_shunt, here directly in uOhm */
    const float mag = (float)mant * (R_SHUNT_OHM * UOHM_PER_OHM) / (float)(1ul << (MAG_EXP_OFFSET + ex));

    /* phi = phase / 32768 * pi + pi. In units of 2*pi/65536 the "+ pi" is + 32768,
     * so the angle stays an exact 16-bit integer: the top 2 bits are the quadrant,
     * the lower 14 bits the angle inside it. */
    const uint16_t a = (uint16_t)(phaseRaw + PHASE_HALF_TURN);
    const float    x = (float)(a & PHASE_QUARTER_MASK) * (HALF_PI_F / PHASE_QUARTER_STEPS);
    float s, c, cosPhi, sinPhi;

    SinCosFirstQuadrant(x, &s, &c);
    switch (a >> PHASE_QUADRANT_SHIFT)
    {
    case 0:  cosPhi =  c; sinPhi =  s; break;
    case 1:  cosPhi = -s; sinPhi =  c; break;
    case 2:  cosPhi = -c; sinPhi = -s; break;
    default: cosPhi =  s; sinPhi = -c; break;
    }
    *reUOhm = mag * cosPhi;
    *imUOhm = mag * sinPhi;
}

static int32_t RoundToInt(float v)
{
    return (int32_t)((v >= 0.0f) ? (v + 0.5f) : (v - 0.5f));
}

/* stop the running measurement and put the chain back to sleep (farthest node first) */
static void Finish(Eis_Result_t result)
{
    uint8_t n;
    Tle_Write(node, TLE_REG_ZMEAS_CTRL, TLE_ZMEAS_CTRL_STOP);
    for (n = numNodes; n >= 1u; n--)
        Tle_Write(n, TLE_REG_GOTO_SLEEP, TLE_SLEEP_TIMER_SLEEP_NOW);

    if (result == EIS_OK)
        resValid = 1u;
    lastResult = result;
    state = ST_IDLE;
}

/* ---- public API ---------------------------------------------------------------- */
void EIS_Init(void)
{
    state = ST_IDLE;
    resValid = 0u;
}

Eis_Result_t EIS_Start(const Eis_Config_t *c, uint8_t numEis)
{
    if (state != ST_IDLE)
        return EIS_ERR_BUSY;
    if (c->chip > EIS_CHIP_STACK || (c->chip == EIS_CHIP_STACK && numEis < BM_NUM_EIS_WITH_STACK) ||
        c->fStart >= EIS_NUM_FREQ || c->fStop >= EIS_NUM_FREQ || c->fStop < c->fStart ||
        c->amplitude >= EIS_AMPLITUDE_COUNT || c->waveform > EIS_WAVE_RECTANGLE ||
        c->averages < EIS_AVERAGES_MIN || c->averages > EIS_AVERAGES_MAX ||
        c->measTime >= EIS_MEAS_TIME_COUNT)
        return EIS_ERR_CONFIG;

    cfg      = *c;
    numNodes = (numEis >= BM_NUM_EIS_WITH_STACK) ? BM_NUM_EIS_WITH_STACK : BM_NUM_EIS_CELL_ONLY;
    node     = (cfg.chip == EIS_CHIP_STACK) ? TLE_NODE_STACK : TLE_NODE_CELL;
    freq     = cfg.fStart;
    abortRequest = 0u;

    resValid = 0u;                       /* old results become invalid */
    resFirst = cfg.fStart;
    resLast  = cfg.fStop;

    tick  = HAL_GetTick();
    state = ST_POWERUP;
    lastResult = EIS_OK;
    return EIS_OK;
}

void EIS_Abort(void)
{
    if (state != ST_IDLE)
        abortRequest = 1u;
}

void EIS_Process(void)
{
    uint16_t mag, phase, stat;
    float re, im;
    uint8_t n;

    if (state == ST_IDLE)
        return;

    if (abortRequest)
    {
        abortRequest = 0u;
        Finish(EIS_ERR_ABORTED);
        return;
    }

    switch (state)
    {
    case ST_POWERUP:
        if ((HAL_GetTick() - tick) < POWERUP_DELAY_MS)
            break;
        Tle_Wakeup();
        Tle_Enumerate(numNodes);
        for (n = 1u; n <= numNodes; n++)
            Tle_Write(n, TLE_REG_GOTO_SLEEP, TLE_SLEEP_TIMER_STAY_AWAKE);
        state = ST_FREQ_SETUP;
        break;

    case ST_FREQ_SETUP:
        Tle_Write(node, TLE_REG_ZMEAS_CFG, CfgRegister(freq));
        Tle_Write(node, TLE_REG_ZMEAS_AMP, amplitudeTable[cfg.amplitude].regCode);
        avg = 0u;
        sumRe = sumIm = 0.0f;
        waitMs = MeasWaitMs(freq);
        waitUsedMs[freq] = (uint16_t)waitMs;
        pauseMs = (RangeOf(freq) == FAST_RANGE && UsesFormula(freq)) ? BmConfig_Get()->eisPauseFastMs
                                                                      : AVERAGE_PAUSE_MS;
        state = ST_MEAS_START;
        break;

    case ST_MEAS_START:
        /* the saturation flags are sticky (rwh): clear them so that the check
         * below only sees this measurement */
        Tle_Write(node, TLE_REG_ZMEAS_STAT, TLE_ZMEAS_STAT_CLEAR);
        Tle_Write(node, TLE_REG_ZMEAS_CTRL, TLE_ZMEAS_CTRL_START);
        tick = HAL_GetTick();
        state = ST_MEAS_WAIT;
        break;

    case ST_MEAS_WAIT:
        if ((HAL_GetTick() - tick) < waitMs)
            break;
        Tle_Write(node, TLE_REG_ZMEAS_CTRL, TLE_ZMEAS_CTRL_STOP);
        Tle_DelayUs(STOP_TO_READ_DELAY_US);
        if (!Tle_Read(node, TLE_REG_ZMEAS_MAG, &mag) || !Tle_Read(node, TLE_REG_ZMEAS_PHASE, &phase) ||
            !Tle_Read(node, TLE_REG_ZMEAS_STAT, &stat))
        {
            Finish(EIS_ERR_COMM);
            break;
        }
        /* plausibility: a saturated voltage or current ADC makes the result
         * invalid (impedance / amplitude out of range, wiring) -> stop the sweep */
        if ((stat & (TLE_ZMEAS_STAT_V_ADC_INVALID | TLE_ZMEAS_STAT_I_ADC_INVALID)) != 0u)
        {
            Finish(EIS_ERR_ADC_SAT);
            break;
        }
        EIS_RawToReIm(mag, phase, &re, &im);
        sumRe += re;
        sumIm += im;
        avg++;
        tick = HAL_GetTick();
        state = ST_PAUSE;
        break;

    case ST_PAUSE:
        if ((HAL_GetTick() - tick) < pauseMs)
            break;
        if (avg < cfg.averages)
        {
            state = ST_MEAS_START;
            break;
        }
        resRe[freq] = RoundToInt(sumRe / (float)cfg.averages);
        resIm[freq] = RoundToInt(sumIm / (float)cfg.averages);
        if (freq >= cfg.fStop)
        {
            Finish(EIS_OK);
            break;
        }
        freq++;
        state = ST_FREQ_SETUP;
        break;

    default:
        state = ST_IDLE;
        break;
    }
}

uint8_t EIS_IsBusy(void)                   { return (state != ST_IDLE) ? 1u : 0u; }
uint8_t EIS_HasResults(void)               { return resValid; }
uint8_t EIS_GetProgress(void)              { return (state != ST_IDLE) ? freq : EIS_PROGRESS_IDLE; }
Eis_Result_t EIS_GetLastResult(void)       { return lastResult; }
const Eis_Config_t *EIS_GetLastConfig(void){ return &cfg; }

uint16_t EIS_GetWaitMs(uint8_t index)
{
    return (index < EIS_NUM_FREQ) ? waitUsedMs[index] : 0u;
}



uint8_t EIS_GetResult(uint8_t index, int32_t *reUOhm, int32_t *imUOhm)
{
    if (!resValid || index < resFirst || index > resLast)
        return 0u;
    *reUOhm = resRe[index];
    *imUOhm = resIm[index];
    return 1u;
}
