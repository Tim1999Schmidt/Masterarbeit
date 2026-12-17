/**
 ******************************************************************************
 * @file    pid_control.c
 * @brief   See pid_control.h.
 ******************************************************************************
 */
#include "pid_control.h"
#include "temperature_sensor.h"
#include "current_sensor.h"

extern TIM_HandleTypeDef htim3; /* PWM_CTRL / TIM3_CH1, initialised by MX_TIM3_Init() in main.c */

/* ---- Tunables, carried over from the original driver (converted from its
 * 0.1ms-tick units to milliseconds since HAL_GetTick() is now the timebase) */
#define PID_FREQ_HZ                    10.0f  /* PID calculation rate: one calculation per new temperature
                                               * sample, i.e. 1000 / TEMP_SAMPLE_INTERVAL_MS (temperature_sensor.c) */
#define RELAY_ACTUATION_MS             50u    /* time to energise the bistable relay coil */
#define CURRENT_CYCLE_MS               10u    /* actuation stage update rate */
#define CURRENT_UPDATE_COOLDOWN_MS     20u    /* settle time after a new control value before overcurrent checks resume */
#define FLIP_TIME_MS                 1000u    /* minimum time direction must be requested before the relay actually flips */
#define DIRECTION_HYSTERESIS_A          0.1f  /* the relay is only flipped for a request of more than this in the
                                               * other direction (near room temperature the holding current is
                                               * ~0 A and the D noise would flip it back and forth) */

/* PWM resolution is taken from the timer itself (ARR + 1 counts per period, set
 * by the TIM3 Counter Period in PM.ioc), so it stays correct if the PWM frequency
 * is changed there. 100 % duty = CCR = ARR + 1 (PWM mode 1, up-counting).
 *
 * Duty-cycle dithering: at 48 MHz timer clock and 480 kHz PWM the timer has only
 * 100 counts per period (1 % steps = ~55 mA Peltier current at 16 % / 0.9 A).
 * The current loop then toggles between two neighbouring steps every
 * CURRENT_CYCLE_MS, and these current steps disturb the EIS measurement of the
 * BMs in the 10..500 Hz range. A DMA channel therefore writes a pattern of
 * PWM_DITHER_STEPS compare values into TIM3_CCR1, one per PWM period (TIM3
 * update event): e.g. 12 x 16 % + 4 x 17 % = 16.25 % on average. The resolution
 * is PWM_DITHER_STEPS times finer; the pattern repeats at f_PWM / PWM_DITHER_STEPS
 * (480 kHz / 16 = 30 kHz), far above the EIS range (<= 7.8 kHz). The PWM
 * frequency itself is unchanged. The CPU only rewrites the pattern buffer. */
#define PWM_DITHER_STEPS               16u    /* PWM periods per dither pattern (power of two: divisions are shifts) */
#define PWM_DMA_CHANNEL        DMA1_Channel1  /* free channel: no other DMA user in this project */
#define PWM_DMAMUX_CHANNEL  DMAMUX1_Channel0  /* DMAMUX channel n-1 feeds DMA1 channel n */
#define PWM_DMA_REQUEST    DMA_REQUEST_TIM3_UP /* DMAMUX request: TIM3 update event = start of each PWM period */
typedef char pwm_dither_steps_power_of_two[((PWM_DITHER_STEPS & (PWM_DITHER_STEPS - 1u)) == 0u) ? 1 : -1];

#define DUTY_CYCLE_START                0.2f  /* initial test duty cycle for the startup short-circuit check */
#define CURRENT_LIMIT_START_A           3.0f  /* fixed startup short-circuit threshold, independent of the user-settable run-time limit */
#define OPEN_LOAD_MIN_CURRENT_A         0.1f  /* startup: less than this at DUTY_CYCLE_START = no Peltier element connected / open circuit */
/* Highest duty cycle ever applied. The high-side gate driver (TPS28225) is
 * supplied from the bootstrap capacitor C25, which only recharges while the
 * low side conducts: at 100 % it is never recharged, the gate voltage of the
 * high-side MOSFET sags and the MOSFET heats up in its linear region. */
#define DUTY_CYCLE_MAX                  0.95f
#define PERCENT_PER_UNIT              100.0f

/* Waiting times of the (blocking) startup check and of the stop sequence */
#define STARTUP_ZERO_SETTLE_MS         10u    /* after the current zero calibration, before the test duty cycle */
#define STARTUP_TEST_SETTLE_MS          4u    /* current settling at the test duty cycle (per reading) */
#define STARTUP_LIMIT_SETTLE_MS         8u    /* current settling while the duty-cycle limit is determined */
#define STARTUP_END_SETTLE_MS           5u    /* current back to zero at the end of the startup check */
#define STOP_CURRENT_DECAY_MS           4u    /* current back to zero before the relay may switch */

/* Duty-cycle limit: the startup check first aims at this fraction of the
 * current limit, so the second step does not overshoot it */
#define STARTUP_LIMIT_APPROACH          0.9f

/* Overcurrent trip: measured current above currentLimit + this margin */
#define OVERCURRENT_MARGIN_A            0.5f

/* Current loop: fraction of the current error corrected per CURRENT_CYCLE_MS
 * (0 < gain < 2 is stable; 0.3 settles a step within ~10 cycles = 100 ms
 * without overshoot) */
#define CURRENT_LOOP_GAIN               0.3f
/* Current loop dead band: current errors below this are not corrected, so the
 * noise of the current measurement (~2 mA per ADC count, current_sensor.c) does
 * not move the duty cycle every CURRENT_CYCLE_MS (each change is a current step
 * that disturbs the EIS measurement). The remaining current error is corrected
 * by the temperature PID through the current request. */
#define CURRENT_DEADBAND_A              0.006f

/* Current blanking after a PWM pause of the temperature measurement
 * (PidControl_OutputPause/Resume, every 100 ms). During the pause the low-side
 * MOSFET is on and the Peltier current decays within ~50 us (L1 = 33 uH, ~2 Ohm,
 * tau ~16 us). The current measurement follows through the 1 kHz filter after
 * the INA186 (R6 10 kOhm / C9 15 nF, tau = 150 us) and needs ~0.75 ms (5 tau) to
 * show the real current again after the pause. Readings within that time were
 * up to the full current too low; whenever the 10 ms tick of the current loop
 * hit such a reading it raised the duty cycle by up to ~10 % (current spikes,
 * EIS disturbance, audible). For this time the last valid reading is kept.
 * Tick based: 2 ticks = 1..2 ms. */
#define CURRENT_BLANK_MS                2u

/* Duty-cycle ceiling while running: the startup check finds the duty cycle
 * that drives currentLimit at the temperature difference of that moment.
 * Against a Seebeck voltage built up later (heating against an existing
 * temperature difference) more duty cycle is needed for the same current, so
 * the ceiling gets this headroom. The current loop keeps the current at the
 * request; the overcurrent trip (limit + OVERCURRENT_MARGIN_A) stays the
 * hard protection. */
#define DUTY_LIMIT_HEADROOM             1.25f


/* Sanity check: the temperature error may grow by at most this much beyond
 * its value at the start (wrong polarity / runaway) */
#define SANITY_ERR_GROWTH_K             3.0f

/* Integral separation with stall escape. The integrator runs only
 *   - while |error| <= PID_I_BAND_K, or
 *   - once the temperature has (almost) stopped moving: change of less than
 *     PID_STALL_RATE_K_PER_S over the last PID_STALL_WINDOW_S seconds.
 * During a fast approach the integrator is frozen, so it cannot build up an
 * overshoot. If P alone settles outside the band (kp * error = current needed
 * to hold the temperature, e.g. ~2 K below 50 degC), the stall condition lets
 * the integrator remove that rest. Measured plant: time constant ~450 s,
 * ~18 K/A, ~15 s lag (simulated: < 0.1 K overshoot for 20->25, 25->50 and
 * 25->10 degC with the default gains). */
#define PID_I_BAND_K                    1.0f
/* Setpoint change: the integrator holds the current needed to keep the temperature
 * (heat flow to/from the ambient). It is kept for small setpoint steps up to this
 * size, so a 0.5 K step does not drop that current: with a reset only kp * 0.5 K
 * (~0.35 A) remained of ~0.8 A at 35 degC, the temperature first fell ~0.3 K and
 * overshot ~0.3 K afterwards (logged on PM 2, 2026-12-16). Larger steps reset it
 * as before: there the integrator is frozen outside PID_I_BAND_K anyway, and in
 * the simulation keeping it on 1..3 K steps raised the overshoot to ~1 K.
 * Simulated (plants 300..450 s, 20..30 s lag): 0.5 K steps without the dip,
 * settling ~1-2 min faster, overshoot 0.16..0.38 K instead of 0.03..0.21 K;
 * heating <-> cooling and large steps unchanged. */
#define PID_I_KEEP_MAX_STEP_K           PID_I_BAND_K
#define PID_STALL_WINDOW_S              30u
#define PID_STALL_RATE_K_PER_S         (0.2f / 60.0f)   /* 0.2 K/min (15 s / 0.5 K/min was tried: more oscillation) */

/* Defaults after reset (all changeable via I2C / console) */
#define PID_TSET_DEFAULT_DEGC          25.0f
/* Common gains for all PMs (2026-12-07): 1.0 / 0.015 / 5 oscillated for ~20 min on PM 2 (Peltier
 * with higher voltage at the same current, plant probably with more lag). Chosen in a simulation of
 * this controller over plants with 15..30 s lag, 300..450 s time constant and +-30 % gain (worst
 * case < 0.2 K overshoot, no sustained oscillation) and confirmed on PM 1 + PM 2 (steps 25 -> 45 ->
 * 25 -> 5 degC without visible oscillation). Slower settling of the PT1000 than before (~10 min
 * instead of ~6 min on PM 1), negligible against the thermal lag of the cell. */
#define PID_KP_DEFAULT                  0.7f
#define PID_KI_DEFAULT                  0.010f /* integral time kp/ki = 70 s; integrates only near the setpoint
                                                * or once the approach has stalled, see PID_I_BAND_K */
#define PID_KD_DEFAULT                  7.0f   /* brakes the approach (~15..25 s lag); current noise roughly
                                                * kd / 5 x the ~+-0.2 A measured with kd = 5 (estimate) */
#define PID_I_LIMIT_DEFAULT_A           3.0f   /* = PID_I_LIMIT_MAX_A */

/* Recalibration of the temperature front-end "when the setpoint is reached"
 * (in addition to the one on every new setpoint): the setpoint counts as reached
 * once |T_SET - T| stayed within the band for this many PID cycles. Happens once
 * per setpoint / per start. Only with the internal PT1000 as control source. */


/* Derivative filter (structure from the original driver): the derivative of the
 * error is estimated as the mean of 11 difference quotients over 1..11 sample
 * intervals,
 *
 *     de/dt ~= 1/11 * sum_{i=0..10} (err - errHistory[i]) / ((i + 1) * Ts),
 *
 * where errHistory[i] is the error (i + 1) samples ago and Ts = 1 / PID_FREQ_HZ.
 * dWeight[i] = 1 / ((i + 1) * Ts) = PID_FREQ_HZ / (i + 1) [1/s] is calculated in
 * PidControl_Init(), so it is exact and follows PID_FREQ_HZ. (The original used a
 * rounded table for 10 Hz with typos, e.g. 0.99 instead of 0.909 for the oldest slot.) */
#define ERR_HISTORY_LEN              11u              /* number of difference quotients */
#define ERR_FILT_CO                  (1.0f / (float)ERR_HISTORY_LEN)   /* averaging over the 11 estimates */

/* Low-pass of the D term (first order, time constant PID_D_FILTER_TAU_S). The
 * difference quotients over 0.1..1.1 s amplify the noise of the temperature
 * reading: with kd = 5 a noise of ~0.07 K per reading gave ~0.16 A current change
 * from one PID cycle to the next (jumps up to ~0.6 A), and every such step of the
 * Peltier current disturbs the EIS measurement. 3 s is short against the ~15 s
 * lag and ~450 s time constant of the plant: simulated with the default gains the
 * cycle-to-cycle change drops ~10x (0.16 -> 0.015 A), the overshoot of a
 * 25 -> 45 degC step stays the same (< 0.02 K). */
#define PID_D_FILTER_TAU_S           3.0f
#define PID_D_FILTER_COEF            ((1.0f / PID_FREQ_HZ) / (PID_D_FILTER_TAU_S + 1.0f / PID_FREQ_HZ))

/* Low-pass of the whole controller output (P + I + D, first order, time constant
 * PID_OUT_FILTER_TAU_S) before it becomes the current request. Each change of the
 * current request is a change of the Peltier current, which the EIS measurement
 * of the BMs sees; the P part passes the noise of the temperature reading on
 * directly (~10 mA per PID cycle). Simulated (plant ~450 s, ~15 s dead time,
 * confirmed by a logged 25 -> 35 degC step: ~12-15 s until the temperature
 * rises): cycle-to-cycle change of the current ~15 -> ~1 mA, spread over minutes
 * ~4-5x smaller, overshoot unchanged (< 0.02 K). Larger values add too much lag
 * to the loop: from ~10 s on the temperature starts to oscillate if the dead
 * time is longer than assumed. The anti-windup check below works on the
 * unfiltered sum; the sum is clamped to the current limit before the filter. The
 * "out" value of the console log is the filtered output. */
#define PID_OUT_FILTER_TAU_S         5.0f
#define PID_OUT_FILTER_COEF          ((1.0f / PID_FREQ_HZ) / (PID_OUT_FILTER_TAU_S + 1.0f / PID_FREQ_HZ))
static float dWeight[ERR_HISTORY_LEN];

/* ---- PID state ----------------------------------------------------------- */
typedef enum { PID_STATE_OFF, PID_STATE_WAIT_FOR_DRIVER, PID_STATE_WAIT, PID_STATE_CALCULATE, PID_STATE_ERROR } PidState_t;

static PidState_t pidState = PID_STATE_OFF;
static uint8_t startRequested = 0;
static uint8_t stopRequested = 0;
static float T_SET = PID_TSET_DEFAULT_DEGC;
static float kp = PID_KP_DEFAULT, ki = PID_KI_DEFAULT, kd = PID_KD_DEFAULT;
static float P_val = 0.0f, I_val = 0.0f, D_val = 0.0f;
static float pidOut = 0.0f;
static float err = 0.0f, errStart = 0.0f;
static float errHistory[ERR_HISTORY_LEN];
static uint8_t tempUpdatedFlag = 0;
static uint8_t keepIntegratorOnUpdate = 0;  /* set with tempUpdatedFlag: small setpoint step, keep I_val */
static uint8_t reachedRecalDone = 0;
/* temperature once per second over PID_STALL_WINDOW_S, for the stall check */
static float   stallTempHistory[PID_STALL_WINDOW_S + 1u];
static uint8_t stallIndex = 0;       /* next slot to write */
static uint8_t stallCount = 0;       /* valid entries */
static uint8_t stallSubsample = 0;   /* PID cycles since the last entry */  /* the "setpoint reached" recalibration has been requested for this setpoint */
static PidControl_Error_t lastError = PID_ERROR_NONE;

/* ---- Driver / actuation state --------------------------------------------- */
typedef enum { DRIVER_STATE_OFF, DRIVER_STATE_ON, DRIVER_STATE_ERROR } DriverState_t;

static DriverState_t driverState = DRIVER_STATE_OFF;
static uint8_t driverStartRequested = 0;
static uint8_t driverStopRequested = 0;
static PidControl_Direction_t driverDirection  = PID_DIRECTION_HEATING; /* HEATING = RELAY_RESET, COOLING = RELAY_SET */
static PidControl_Direction_t controlDirection = PID_DIRECTION_HEATING;
static uint8_t directionFlipCounter = 0;
static uint8_t directionFlipThreshold = 1; /* recomputed in Init */
static float currentLimit = PID_I_LIMIT_DEFAULT_A;  /* symmetric magnitude, I2C-settable */
static float dutyCycle = 0.0f;
static volatile uint16_t ditherCcr[PWM_DITHER_STEPS];   /* compare values, one per PWM period (read by DMA) */
static uint32_t outputFineCounts = 0u;  /* duty cycle in effect in 1/PWM_DITHER_STEPS timer counts */
static float dutyCycleLimit = DUTY_CYCLE_MAX;
static float dutyPerAmp = 0.0f;       /* duty cycle per ampere, measured by the startup check */
static float currentMaxDC = 0.0f;
static float currentControl = 0.0f;
static float measuredCurrent = 0.0f;
static uint8_t  currentBlanked = 0u;     /* 1: readings invalid since a PWM pause, see CURRENT_BLANK_MS */
static uint32_t pauseEndTick = 0u;
static uint8_t currentUpdatedSettlingCycles = 0;
static uint8_t relayActuatedCooldownCounter = 0;
static uint32_t driverLastTick = 0;

/* ---- Manual duty-cycle mode (bring-up test, debug console "duty") ---------- */
static uint8_t manualActive = 0;    /* fixed duty cycle without regulation, sign = direction */

/* ---- Small helpers --------------------------------------------------------- */
static void BusyWaitMs(uint32_t ms)
{
    uint32_t start = HAL_GetTick();
    while ((HAL_GetTick() - start) < ms) { }
}

/* PWM path (PM_V2.1): PA6 (TIM3_CH1) -> T11 -> LED of OK1 (TLP2767, inverter
 * logic) -> PWM input of the gate driver U1 (TPS28225):
 *   PA6 high -> T11 on  -> LED on  -> PWM low  -> high-side MOSFET off
 *   PA6 low  -> T11 off -> LED off -> PWM high -> high-side MOSFET on
 * The gate of T11 has a pull-up (R17), so while the MCU does not drive PA6
 * (power-up, reset, flashing) the LED is on and the output stage is off.
 * The timer output is therefore inverted (CC1P = 1: "active" = low) and the
 * timer runs from MX_TIM3_Init() on and is never stopped: duty cycle 0 means
 * PA6 permanently high = output stage off. Switching off = PwmOff(), never
 * HAL_TIM_PWM_Stop() (a stopped channel would no longer drive PA6 high). */
/* Fills the dither pattern for fineCounts (timer counts x PWM_DITHER_STEPS): the
 * remainder is spread evenly over the pattern (each entry base or base + 1).
 * Takes effect within one pattern (33 us); a pattern being read while it is
 * rewritten only mixes old and new values for that one pattern. */
static void PwmWriteFine(uint32_t fineCounts)
{
    const uint32_t base  = fineCounts / PWM_DITHER_STEPS;
    const uint32_t extra = fineCounts % PWM_DITHER_STEPS;
    uint32_t i;
    for (i = 0u; i < PWM_DITHER_STEPS; i++)
        ditherCcr[i] = (uint16_t)(base + ((i + 1u) * extra) / PWM_DITHER_STEPS - (i * extra) / PWM_DITHER_STEPS);
}

static void PwmOff(void)
{
    dutyCycle = 0.0f;
    outputFineCounts = 0u;
    PwmWriteFine(0u);
}

/* Output stage off without losing dutyCycle (calibration pause, manual mode) */
static void PwmPause(void)
{
    PwmWriteFine(0u);
}

static void SetPwmDutyCycle(float dc)
{
    if (dc <= dutyCycleLimit && dc >= 0.0f && dc <= DUTY_CYCLE_MAX)   /* never above DUTY_CYCLE_MAX */
    {
        outputFineCounts = (uint32_t)(dc * (float)((htim3.Instance->ARR + 1u) * PWM_DITHER_STEPS) + 0.5f);
        PwmWriteFine(outputFineCounts);
    }
}

/* Relay K1 (bistable, PM_V2.1): the RESET position is the rest position and
 * connects the Peltier element for heating, the SET position for cooling. */
static void SetRelayHeating(void)
{
    HAL_GPIO_WritePin(RELAY_SET_GPIO_Port, RELAY_SET_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(RELAY_RESET_GPIO_Port, RELAY_RESET_Pin, GPIO_PIN_SET);
    HAL_GPIO_WritePin(PID_COOLING_GPIO_Port, PID_COOLING_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(PID_HEATING_GPIO_Port, PID_HEATING_Pin, GPIO_PIN_SET);
    TempSensor_RelaySwitched();   /* coil pulse disturbs the front-end: no reading meanwhile */
}

static void SetRelayCooling(void)
{
    HAL_GPIO_WritePin(RELAY_RESET_GPIO_Port, RELAY_RESET_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(RELAY_SET_GPIO_Port, RELAY_SET_Pin, GPIO_PIN_SET);
    HAL_GPIO_WritePin(PID_HEATING_GPIO_Port, PID_HEATING_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(PID_COOLING_GPIO_Port, PID_COOLING_Pin, GPIO_PIN_SET);
    TempSensor_RelaySwitched();   /* coil pulse disturbs the front-end: no reading meanwhile */
}

static void ReleaseRelayCoils(void)
{
    /* Bistable relay: only ever pulsed, never held - drop both coil drives
     * to reduce parasitic current, same as the original driver. */
    HAL_GPIO_WritePin(RELAY_SET_GPIO_Port, RELAY_SET_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(RELAY_RESET_GPIO_Port, RELAY_RESET_Pin, GPIO_PIN_RESET);
}

static void EnterDriverError(PidControl_Error_t reason)
{
    dutyCycle = 0.0f;
    SetPwmDutyCycle(0.0f);
    HAL_GPIO_WritePin(FAN_CTRL_GPIO_Port, FAN_CTRL_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(PID_COOLING_GPIO_Port, PID_COOLING_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(PID_HEATING_GPIO_Port, PID_HEATING_Pin, GPIO_PIN_RESET);
    lastError = reason;
    driverState = DRIVER_STATE_ERROR;
}

/* ---- Driver / actuation stage ---------------------------------------------- */

/* One-time startup sequence: switch to heating direction, ramp to a test
 * duty cycle and measure the resulting current twice (catches short
 * circuits before real power is applied for any length of time), then
 * derive dutyCycleLimit so that currentLimit is not exceeded regardless of
 * supply voltage / Peltier resistance tolerance. Blocking (~100-150 ms) -
 * see the design note in pid_control.h for why that is fine here. */
static uint8_t RunStartupCalibration(void)
{
    driverDirection = PID_DIRECTION_HEATING;
    SetRelayHeating();
    BusyWaitMs(RELAY_ACTUATION_MS);
    ReleaseRelayCoils();

    dutyCycle = 0.0f;
    dutyCycleLimit = DUTY_CYCLE_MAX;
    currentMaxDC = 0.0f;
    SetPwmDutyCycle(0.0f);                      /* timer runs since PidControl_PwmOutputInit() */

    (void)CurrentSensor_CalibrateZero(); /* PWM at 0 %; rejected if Seebeck current flows */

    BusyWaitMs(STARTUP_ZERO_SETTLE_MS);

    dutyCycle = DUTY_CYCLE_START;
    SetPwmDutyCycle(dutyCycle);
    BusyWaitMs(STARTUP_TEST_SETTLE_MS);

    measuredCurrent = CurrentSensor_Read();
    if (measuredCurrent > CURRENT_LIMIT_START_A || CurrentSensor_IsSaturated())
    {
        PwmOff();
        EnterDriverError(PID_ERROR_STARTUP_OVERCURRENT);
        return 0;
    }

    BusyWaitMs(STARTUP_TEST_SETTLE_MS);
    measuredCurrent = CurrentSensor_Read();
    if (measuredCurrent > CURRENT_LIMIT_START_A || CurrentSensor_IsSaturated())
    {
        PwmOff();
        EnterDriverError(PID_ERROR_STARTUP_OVERCURRENT);
        return 0;
    }
    if (measuredCurrent < OPEN_LOAD_MIN_CURRENT_A)
    {
        /* (Practically) no current at the test duty cycle: Peltier element not
         * connected or circuit open. Also protects the dutyCycleLimit calculation
         * below from dividing by ~0. */
        PwmOff();
        EnterDriverError(PID_ERROR_OPEN_LOAD);
        return 0;
    }
    currentMaxDC = measuredCurrent;

    /* Target ~90% of the configured limit at the current/duty-cycle ratio just measured */
    dutyCycle = STARTUP_LIMIT_APPROACH * (currentLimit / currentMaxDC) * DUTY_CYCLE_START;
    if (dutyCycle > DUTY_CYCLE_MAX) dutyCycle = DUTY_CYCLE_MAX;
    SetPwmDutyCycle(dutyCycle);
    BusyWaitMs(STARTUP_LIMIT_SETTLE_MS);
    currentMaxDC = CurrentSensor_Read();

    dutyCycleLimit = (currentLimit / currentMaxDC) * dutyCycle;
    if (dutyCycleLimit > DUTY_CYCLE_MAX) dutyCycleLimit = DUTY_CYCLE_MAX;
    dutyCycle = dutyCycleLimit;
    SetPwmDutyCycle(dutyCycle);
    BusyWaitMs(STARTUP_LIMIT_SETTLE_MS);
    currentMaxDC = CurrentSensor_Read();

    if (currentMaxDC > (currentLimit + OVERCURRENT_MARGIN_A) || CurrentSensor_IsSaturated())
    {
        PwmOff();
        EnterDriverError(PID_ERROR_STARTUP_OVERCURRENT);
        return 0;
    }
    if (currentMaxDC < OPEN_LOAD_MIN_CURRENT_A)
    {
        PwmOff();
        EnterDriverError(PID_ERROR_OPEN_LOAD);   /* also keeps dutyPerAmp finite */
        return 0;
    }

    /* currentMaxDC >= OPEN_LOAD_MIN_CURRENT_A here (checked above) */
    dutyPerAmp = dutyCycle / currentMaxDC;
    dutyCycleLimit *= DUTY_LIMIT_HEADROOM;
    if (dutyCycleLimit > DUTY_CYCLE_MAX) dutyCycleLimit = DUTY_CYCLE_MAX;

    dutyCycle = 0.0f;
    SetPwmDutyCycle(0.0f);
    currentControl = 0.0f;
    BusyWaitMs(STARTUP_END_SETTLE_MS);

    HAL_GPIO_WritePin(FAN_CTRL_GPIO_Port, FAN_CTRL_Pin, GPIO_PIN_SET);
    driverLastTick = HAL_GetTick();
    return 1;
}

/* Manual mode: only supervision, the duty cycle is set by PidControl_SetManualDuty() */
static void ManualStep(void)
{
    if ((HAL_GetTick() - driverLastTick) < CURRENT_CYCLE_MS)
        return;
    driverLastTick = HAL_GetTick();
    if (measuredCurrent > (currentLimit + OVERCURRENT_MARGIN_A) || CurrentSensor_IsSaturated())
    {
        PwmOff();
        manualActive = 0;
        EnterDriverError(PID_ERROR_RUNTIME_OVERCURRENT);
        return;
    }
    /* no load current while the temperature front-end calibrates */
    if (TempSensor_IsCalibrating())
        PwmPause();
    else
        SetPwmDutyCycle(dutyCycle);
}

static void DriverStep(void)
{
    {
        /* read every time (keeps the saturation check current), but keep the
         * last valid value while the reading still recovers from a PWM pause */
        const float reading = CurrentSensor_Read();
        if (currentBlanked && (HAL_GetTick() - pauseEndTick) >= CURRENT_BLANK_MS)
            currentBlanked = 0u;
        if (!currentBlanked)
            measuredCurrent = reading;
    }

    if (manualActive)
    {
        ManualStep();
        return;
    }

    switch (driverState)
    {
    case DRIVER_STATE_OFF:
        /* the startup check drives up to the current limit: not during a
         * calibration of the temperature front-end (waits until it is done) */
        if (driverStartRequested && !TempSensor_IsCalibrating())
        {
            driverStartRequested = 0;
            if (RunStartupCalibration())
                driverState = DRIVER_STATE_ON;
        }
        break;

    case DRIVER_STATE_ON:
        if (driverStopRequested)
        {
            driverStopRequested = 0;
            dutyCycle = 0.0f;
            SetPwmDutyCycle(0.0f);
            PwmOff();
            HAL_GPIO_WritePin(FAN_CTRL_GPIO_Port, FAN_CTRL_Pin, GPIO_PIN_RESET);
            HAL_GPIO_WritePin(PID_COOLING_GPIO_Port, PID_COOLING_Pin, GPIO_PIN_RESET);
            HAL_GPIO_WritePin(PID_HEATING_GPIO_Port, PID_HEATING_Pin, GPIO_PIN_RESET);
            BusyWaitMs(STOP_CURRENT_DECAY_MS);
            SetRelayHeating(); /* leave relay in a defined (heating) position, mirrors original driver */
            driverDirection = PID_DIRECTION_HEATING;
            BusyWaitMs(RELAY_ACTUATION_MS);
            ReleaseRelayCoils();
            driverState = DRIVER_STATE_OFF;
            break;
        }

        if (pidState == PID_STATE_ERROR)
        {
            EnterDriverError(lastError == PID_ERROR_NONE ? PID_ERROR_SANITY : lastError);
            break;
        }

        if ((HAL_GetTick() - driverLastTick) < CURRENT_CYCLE_MS)
            break;
        driverLastTick = HAL_GetTick();

        /* ADC at full scale: the real current is unknown (above the measuring
         * range), so treat it as overcurrent right away, independent of the
         * settling counters below. */
        if (CurrentSensor_IsSaturated())
        {
            EnterDriverError(PID_ERROR_RUNTIME_OVERCURRENT);
            break;
        }

        if (relayActuatedCooldownCounter > 0)
            relayActuatedCooldownCounter--;
        else
            ReleaseRelayCoils();

        /* |pidOut| <= DIRECTION_HYSTERESIS_A keeps the current relay position
         * (the output is then clamped to 0 in the "wrong" direction below) */
        if (pidOut > DIRECTION_HYSTERESIS_A)
            controlDirection = PID_DIRECTION_HEATING;
        else if (pidOut < -DIRECTION_HYSTERESIS_A)
            controlDirection = PID_DIRECTION_COOLING;
        else
            controlDirection = driverDirection;

        if (driverDirection != controlDirection)
        {
            /* Desired direction differs from the actuated one: hold at zero and
             * only actually flip the relay once the request is stable for
             * FLIP_TIME_MS, so we don't chatter the relay while the PID output
             * hovers around zero. */
            currentControl = 0.0f;
            directionFlipCounter++;
            if (directionFlipCounter > directionFlipThreshold)
            {
                driverDirection = controlDirection;
                if (driverDirection == PID_DIRECTION_COOLING)
                    SetRelayCooling();
                else
                    SetRelayHeating();
                relayActuatedCooldownCounter = (uint8_t)(RELAY_ACTUATION_MS / CURRENT_CYCLE_MS);
                directionFlipCounter = 0;
            }
        }
        else
        {
            if (directionFlipCounter > 0)
                directionFlipCounter--;

            /* overcurrent check, skipped for a few cycles after a new PID output */
            if (currentUpdatedSettlingCycles > 0)
            {
                currentUpdatedSettlingCycles--;
            }
            else if (measuredCurrent > (currentLimit + OVERCURRENT_MARGIN_A))
            {
                /* current is single-ended/unipolar (see current_sensor.h), so
                 * only one bound needs checking regardless of direction */
                EnterDriverError(PID_ERROR_RUNTIME_OVERCURRENT);
                break;
            }

            /* PWM at 0 while the relay switches (contacts must never make or
             * break under load) and while the temperature front-end
             * calibrates (its reference readings are falsified by load current) */
            currentControl = (relayActuatedCooldownCounter > 0 || TempSensor_IsCalibrating()) ? 0.0f : pidOut;
            if (driverDirection == PID_DIRECTION_HEATING)
            {
                if (currentControl > currentLimit) currentControl = currentLimit;
                if (currentControl < 0.0f) currentControl = 0.0f;
            }
            else
            {
                if (currentControl < -currentLimit) currentControl = -currentLimit;
                if (currentControl > 0.0f) currentControl = 0.0f;
            }
        }

        /* Current loop (integrating): the duty cycle is moved towards the
         * requested current by a fraction of the error every CURRENT_CYCLE_MS.
         * dutyPerAmp (from the startup check) scales the error into duty cycle,
         * so CURRENT_LOOP_GAIN is the fraction of the error corrected per
         * cycle. The Seebeck voltage of the Peltier element makes the current
         * non-proportional to the duty cycle; the integrating loop does not
         * care. No division by the measured current anywhere (it can be 0). */
        {
            const float currentSet = (currentControl < 0.0f) ? -currentControl : currentControl;
            if (currentSet <= 0.0f)
            {
                dutyCycle = 0.0f;
            }
            else
            {
                const float currentError = currentSet - measuredCurrent;
                if (currentError > CURRENT_DEADBAND_A || currentError < -CURRENT_DEADBAND_A)
                    dutyCycle += CURRENT_LOOP_GAIN * dutyPerAmp * currentError;
                if (dutyCycle < 0.0f) dutyCycle = 0.0f;
                if (dutyCycle > dutyCycleLimit) dutyCycle = dutyCycleLimit;
            }
            SetPwmDutyCycle(dutyCycle);
        }
        break;

    case DRIVER_STATE_ERROR:
        /* Held until PidControl_ClearError() (I2C CONTROL register) - no local
         * button/LED exist on the PM board, unlike the original driver.
         * Discard any pending start/stop request accumulated while in this
         * state so clearing the error doesn't cause an unrequested auto-start. */
        driverStartRequested = 0;
        driverStopRequested = 0;
        break;
    }
}

/* ---- PID stage -------------------------------------------------------------- */
static void PushErrHistory(void)
{
    uint8_t i;
    for (i = ERR_HISTORY_LEN - 1u; i > 0; i--)
        errHistory[i] = errHistory[i - 1];
    errHistory[0] = err;
}

static float WeightedDerivative(void)
{
    float sum = 0.0f;
    uint8_t i;
    for (i = 0; i < ERR_HISTORY_LEN; i++)
        sum += ERR_FILT_CO * (err - errHistory[i]) * dWeight[i];
    return sum;
}

static void PidStep(void)
{
    /* A recalibration of the temperature front-end moves the measured
     * temperature by a (small) step. Shift the error history by exactly that
     * step, so it looks as if all past samples had been measured with the new
     * calibration already: no derivative kick, no false sanity error. */
    {
        const float shift = TempSensor_ConsumeCalibrationShift(); /* degC, T_new - T_old */
        if (shift != 0.0f)
        {
            uint8_t i;
            for (i = 0; i < ERR_HISTORY_LEN; i++)
                errHistory[i] -= shift;   /* err = T_SET - T */
            err      -= shift;
            errStart -= shift;
            for (i = 0; i < stallCount; i++)
                stallTempHistory[i] += shift;   /* stays consistent: no false rate */
        }
    }

    switch (pidState)
    {
    case PID_STATE_OFF:
        /* Keep the error history up to date on the measurement clock, so the
         * derivative filter has correctly spaced samples right from the start. */
        if (TempSensor_ConsumeNewSample())
        {
            PushErrHistory();
            err = T_SET - TempSensor_GetControlTemperature();
        }

        /* A start request waits until the temperature measurement is valid
         * (calibration of the analog front-end right after boot takes ~300 ms),
         * so errStart / the sanity check are never based on a bogus 0 degC. */
        if (startRequested && TempSensor_IsReady())
        {
            /* The error above is only refreshed on the 100 ms measurement clock. A
             * setpoint sent right before the start (Automatik: PMSET directly followed
             * by PMSTART) is not in it yet, and the start clears tempUpdatedFlag: errStart
             * would keep the old setpoint and the sanity check would trip as soon as the
             * error to the new setpoint exceeds the old one by SANITY_ERR_GROWTH_K
             * (error 3 right after the start). Recompute the error with the current
             * setpoint and shift the history by the same step (as for a recalibration),
             * so the derivative sees no jump either. */
            {
                const float errNow = T_SET - TempSensor_GetControlTemperature();
                const float shift  = errNow - err;
                uint8_t i;
                for (i = 0; i < ERR_HISTORY_LEN; i++)
                    errHistory[i] += shift;
                err = errNow;
            }
            startRequested = 0;
            errStart = err;
            tempUpdatedFlag = 0;
            pidOut = 0.0f;          /* no stale output from a previous run */
            P_val = I_val = D_val = 0.0f;
            reachedRecalDone = 0;
            stallCount = 0;
            stallIndex = 0;
            stallSubsample = 0;
            driverStartRequested = 1;
            pidState = PID_STATE_WAIT_FOR_DRIVER;
        }
        break;

    case PID_STATE_WAIT_FOR_DRIVER:
        if (driverState == DRIVER_STATE_ON)
        {
            P_val = I_val = D_val = 0.0f;
            pidOut = 0.0f;
            (void)TempSensor_ConsumeNewSample(); /* first calculation on a sample taken after the (blocking) driver start */
            pidState = PID_STATE_WAIT;
        }
        else if (driverState == DRIVER_STATE_ERROR)
        {
            pidState = PID_STATE_OFF;
        }
        break;

    case PID_STATE_WAIT:
        /* One PID calculation per new temperature sample (100 ms measurement clock) */
        if (TempSensor_ConsumeNewSample())
            pidState = PID_STATE_CALCULATE;
        break;

    case PID_STATE_CALCULATE:
        if (driverState == DRIVER_STATE_ERROR)
        {
            pidState = PID_STATE_OFF;
            break;
        }

        /* Temperature not trustworthy (PT1000 at an ADC rail / recalibration
         * failed / T_EXT timed out):
         * stop regulating - the driver follows into its error state. */
        {
            const TempSensor_Fault_t fault = TempSensor_GetFault();
            if (fault != TEMP_FAULT_NONE)
            {
                if (fault == TEMP_FAULT_EXT_TIMEOUT)
                    lastError = PID_ERROR_EXT_TEMP_TIMEOUT;
                else if (fault == TEMP_FAULT_CALIBRATION)
                    lastError = PID_ERROR_TEMP_CALIBRATION;
                else
                    lastError = PID_ERROR_TEMP_SENSOR;
                pidState = PID_STATE_ERROR;
                break;
            }
        }

        PushErrHistory();
        err = T_SET - TempSensor_GetControlTemperature();

        if (tempUpdatedFlag)
        {
            errStart = err;
            if (!keepIntegratorOnUpdate)
                I_val = 0.0f;           /* large step, see PID_I_KEEP_MAX_STEP_K */
            /* Restart the stall check: before the step the temperature stood
             * still, so the old history would report "stalled" right after the
             * step and release the integrator during the approach (windup,
             * simulated overshoot ~1-2 K on 2-3 K steps). */
            stallCount = 0;
            stallIndex = 0;
            stallSubsample = 0;
            tempUpdatedFlag = 0;
        }
        else if ((errStart > 0.0f && err > (errStart + SANITY_ERR_GROWTH_K)) || (errStart <= 0.0f && err < (errStart - SANITY_ERR_GROWTH_K)))
        {
            lastError = PID_ERROR_SANITY;
            pidState = PID_STATE_ERROR;
            break;
        }

        /* Setpoint reached for the first time (the error changed its sign
         * since the start / the last setpoint change): recalibrate the
         * front-end once, at the operating point (load-free, see
         * TempSensor_IsCalibrating()). */
        if (!reachedRecalDone &&
            ((errStart >= 0.0f && err <= 0.0f) || (errStart <= 0.0f && err >= 0.0f)))
        {
            reachedRecalDone = 1;
            if (TempSensor_GetSource() == TEMP_SOURCE_INTERNAL)
                TempSensor_Recalibrate();
        }

        P_val = kp * err;
        D_val += PID_D_FILTER_COEF * (kd * WeightedDerivative() - D_val);   /* filtered, see PID_D_FILTER_TAU_S */
        {
            /* Anti-windup (conditional integration): while the output is
             * already beyond the current limit, the integrator is frozen
             * whenever the error would drive it further in that direction.
             * Otherwise it winds up during a long approach at full current
             * and keeps the output at full current long after the setpoint
             * has been crossed. */
            const float iNew = I_val + ki * err / PID_FREQ_HZ;
            const float outNew = P_val + iNew + D_val;
            const float errMag = (err < 0.0f) ? -err : err;
            uint8_t stalled = 0;

            /* temperature history, one entry per second */
            if (++stallSubsample >= (uint8_t)PID_FREQ_HZ)
            {
                stallSubsample = 0;
                stallTempHistory[stallIndex] = T_SET - err;
                stallIndex = (uint8_t)((stallIndex + 1u) % (PID_STALL_WINDOW_S + 1u));
                if (stallCount < PID_STALL_WINDOW_S + 1u)
                    stallCount++;
            }
            if (stallCount == PID_STALL_WINDOW_S + 1u)
            {
                /* stallIndex now points at the oldest entry */
                const uint8_t newest = (uint8_t)((stallIndex + PID_STALL_WINDOW_S) % (PID_STALL_WINDOW_S + 1u));
                float change = stallTempHistory[newest] - stallTempHistory[stallIndex];
                if (change < 0.0f) change = -change;
                stalled = (change < PID_STALL_RATE_K_PER_S * (float)PID_STALL_WINDOW_S) ? 1u : 0u;
            }
            /* (Band limit with stall escape, see PID_I_BAND_K.) */
            if ((errMag <= PID_I_BAND_K || stalled) &&
                !((outNew > currentLimit && err > 0.0f) || (outNew < -currentLimit && err < 0.0f)))
                I_val = iNew;
        }
        /* the integrator alone never asks for more than the current limit */
        if (I_val >  currentLimit) I_val =  currentLimit;
        if (I_val < -currentLimit) I_val = -currentLimit;
        {
            /* clamp to the current limit BEFORE the filter: far from the setpoint
             * P + D are many times the limit, and a filtered unclamped sum would
             * stay above the limit for several time constants after the sum has
             * dropped - the braking would come too late (overshoot) */
            float pidSum = P_val + I_val + D_val;
            if (pidSum >  currentLimit) pidSum =  currentLimit;
            if (pidSum < -currentLimit) pidSum = -currentLimit;
            pidOut += PID_OUT_FILTER_COEF * (pidSum - pidOut);   /* see PID_OUT_FILTER_TAU_S */
        }

        currentUpdatedSettlingCycles = (uint8_t)(CURRENT_UPDATE_COOLDOWN_MS / CURRENT_CYCLE_MS) + 1u;
        pidState = PID_STATE_WAIT;
        break;

    case PID_STATE_ERROR:
        /* Held until PidControl_ClearError(); driver error (if any) is cleared together with it. */
        break;
    }

    if (stopRequested)
    {
        startRequested = 0; /* also cancels a start that is still waiting for a valid temperature */

        if (pidState != PID_STATE_OFF && pidState != PID_STATE_ERROR)
        {
            driverStopRequested = 1;
            pidState = PID_STATE_OFF;
        }
    }
    stopRequested = 0;
}

/* ---- Public API --------------------------------------------------------------- */
void PidControl_PwmOutputInit(void)
{
    PwmWriteFine(0u);                                /* 0 % */
    htim3.Instance->CCR1 = 0u;
    htim3.Instance->CCER |= TIM_CCER_CC1P;           /* inverted output, see PwmOff() */

    /* dithering (see PWM_DITHER_STEPS): DMA copies ditherCcr into CCR1 on every
     * TIM3 update event, circular, half-word transfers, no interrupt. Set up
     * directly in the registers (the HAL DMA driver would cost flash). */
    __HAL_RCC_DMA1_CLK_ENABLE();
    PWM_DMAMUX_CHANNEL->CCR = PWM_DMA_REQUEST;
    PWM_DMA_CHANNEL->CPAR  = (uint32_t)&htim3.Instance->CCR1;
    PWM_DMA_CHANNEL->CMAR  = (uint32_t)ditherCcr;
    PWM_DMA_CHANNEL->CNDTR = PWM_DITHER_STEPS;
    PWM_DMA_CHANNEL->CCR   = DMA_CCR_DIR | DMA_CCR_CIRC | DMA_CCR_MINC |
                             DMA_CCR_PSIZE_0 | DMA_CCR_MSIZE_0 | DMA_CCR_EN;   /* memory -> CCR1, 16 bit */
    htim3.Instance->DIER |= TIM_DIER_UDE;            /* DMA request on each update event */

    (void)HAL_TIM_PWM_Start(&htim3, TIM_CHANNEL_1);  /* PA6 now driven high = output stage off */
}

/* Output stage off for the temperature front-end calibration; the duty cycle
 * in effect (outputFineCounts) is kept and restored by PidControl_OutputResume() */
void PidControl_OutputPause(void)
{
    PwmWriteFine(0u);                                /* output stage off, see PwmOff() */
    currentBlanked = 1u;                             /* see CURRENT_BLANK_MS */
}

void PidControl_OutputResume(void)
{
    PwmWriteFine(outputFineCounts);
    pauseEndTick = HAL_GetTick();
}

void PidControl_Init(void)
{
    uint8_t i;
    for (i = 0; i < ERR_HISTORY_LEN; i++)
    {
        errHistory[i] = 0.0f;
        dWeight[i] = PID_FREQ_HZ / (float)(i + 1u);   /* 1 / ((i + 1) * Ts), see derivative filter above */
    }

    directionFlipThreshold = (uint8_t)(FLIP_TIME_MS / CURRENT_CYCLE_MS);

    ReleaseRelayCoils();
    HAL_GPIO_WritePin(FAN_CTRL_GPIO_Port, FAN_CTRL_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(PID_HEATING_GPIO_Port, PID_HEATING_Pin, GPIO_PIN_RESET);
    HAL_GPIO_WritePin(PID_COOLING_GPIO_Port, PID_COOLING_Pin, GPIO_PIN_RESET);
}

void PidControl_Process(void)
{
    PidStep();
    DriverStep();
}

void PidControl_Start(void)
{
    if (pidState == PID_STATE_OFF && !manualActive)
        startRequested = 1;
}

uint8_t PidControl_SetManualDuty(float percent)
{
    PidControl_Direction_t direction;

    /* only while the regulation is off and no error is latched */
    if (pidState != PID_STATE_OFF || driverState != DRIVER_STATE_OFF || startRequested)
        return 0u;

    if (percent == 0.0f)
    {
        if (manualActive)
        {
            PwmOff();
            HAL_GPIO_WritePin(FAN_CTRL_GPIO_Port, FAN_CTRL_Pin, GPIO_PIN_RESET);
            HAL_GPIO_WritePin(PID_HEATING_GPIO_Port, PID_HEATING_Pin, GPIO_PIN_RESET);
            HAL_GPIO_WritePin(PID_COOLING_GPIO_Port, PID_COOLING_Pin, GPIO_PIN_RESET);
            manualActive = 0;
        }
        return 1u;
    }

    /* sign selects the direction: positive = heating, negative = cooling */
    direction = (percent > 0.0f) ? PID_DIRECTION_HEATING : PID_DIRECTION_COOLING;
    if (percent < 0.0f)
        percent = -percent;

    if (!manualActive || direction != driverDirection)
    {
        if (manualActive)
        {
            /* direction change: never switch the relay under load */
            PwmOff();
            BusyWaitMs(STOP_CURRENT_DECAY_MS);
        }
        /* same preparation as the startup check: relay position, PWM at 0 % */
        driverDirection = direction;
        if (direction == PID_DIRECTION_COOLING)
            SetRelayCooling();
        else
            SetRelayHeating();
        BusyWaitMs(RELAY_ACTUATION_MS);
        ReleaseRelayCoils();                       /* direction LED stays on */
        dutyCycleLimit = DUTY_CYCLE_MAX;
        PwmOff();
        (void)CurrentSensor_CalibrateZero();       /* PWM at 0 %; rejected if Seebeck current flows */
        HAL_GPIO_WritePin(FAN_CTRL_GPIO_Port, FAN_CTRL_Pin, GPIO_PIN_SET);
        driverLastTick = HAL_GetTick();
        manualActive = 1;
    }

    dutyCycle = percent / PERCENT_PER_UNIT;
    if (dutyCycle > DUTY_CYCLE_MAX)
        dutyCycle = DUTY_CYCLE_MAX;
    SetPwmDutyCycle(dutyCycle);
    return 1u;
}

uint8_t PidControl_IsManual(void)
{
    return manualActive;
}

void PidControl_Stop(void)
{
    if (manualActive)
        (void)PidControl_SetManualDuty(0.0f);       /* also ends the manual test */
    stopRequested = 1;
}

uint8_t PidControl_IsRunning(void)
{
    return (driverState == DRIVER_STATE_ON) ? 1u : 0u;
}

void PidControl_ClearError(void)
{
    if (driverState == DRIVER_STATE_ERROR)
        driverState = DRIVER_STATE_OFF;
    if (pidState == PID_STATE_ERROR)
        pidState = PID_STATE_OFF;
    lastError = PID_ERROR_NONE;
}

uint8_t PidControl_IsError(void)
{
    return (driverState == DRIVER_STATE_ERROR || pidState == PID_STATE_ERROR) ? 1u : 0u;
}

PidControl_Error_t PidControl_GetErrorCode(void)
{
    return lastError;
}

void PidControl_SetSetpoint(float tSetDegC)
{
    /* Limited to the measuring range of the PT1000 front-end */
    if (tSetDegC < PID_TSET_MIN_DEGC) tSetDegC = PID_TSET_MIN_DEGC;
    if (tSetDegC > PID_TSET_MAX_DEGC) tSetDegC = PID_TSET_MAX_DEGC;
    if (tSetDegC == T_SET)
        return;                 /* unchanged (e.g. written again): nothing to do */
    {
        const float step = (tSetDegC > T_SET) ? (tSetDegC - T_SET) : (T_SET - tSetDegC);
        /* several changes before the next PID cycle: keep only if all were small */
        keepIntegratorOnUpdate = ((step <= PID_I_KEEP_MAX_STEP_K) &&
                                  (!tempUpdatedFlag || keepIntegratorOnUpdate)) ? 1u : 0u;
    }
    T_SET = tSetDegC;
    tempUpdatedFlag = 1;

    /* New setpoint: recalibrate the temperature front-end (drift since the last
     * calibration) and arm the "setpoint reached" recalibration again. */
    reachedRecalDone = 0;
    if (TempSensor_GetSource() == TEMP_SOURCE_INTERNAL)
        TempSensor_Recalibrate();
}

float PidControl_GetSetpoint(void) { return T_SET; }

void PidControl_SetGains(float newKp, float newKi, float newKd)
{
    kp = newKp;
    ki = newKi;
    kd = newKd;
}

void PidControl_GetGains(float *outKp, float *outKi, float *outKd)
{
    if (outKp) *outKp = kp;
    if (outKi) *outKi = ki;
    if (outKd) *outKd = kd;
}

uint8_t PidControl_SetCurrentLimit(float limitA)
{
    /* Only while the driver is not running: dutyCycleLimit is calibrated for the
     * limit at start (RunStartupCalibration), a change during operation would
     * either trip the overcurrent check or not be reachable. */
    if (driverState == DRIVER_STATE_ON)
        return 0u;

    if (limitA < PID_I_LIMIT_MIN_A) limitA = PID_I_LIMIT_MIN_A;
    if (limitA > PID_I_LIMIT_MAX_A) limitA = PID_I_LIMIT_MAX_A;
    currentLimit = limitA;
    return 1u;
}

float PidControl_GetCurrentLimit(void) { return currentLimit; }

float PidControl_GetControllerOutput(void) { return pidOut; }
float PidControl_GetMeasuredCurrent(void) { return measuredCurrent; }
float PidControl_GetDutyCycle(void) { return dutyCycle; }

PidControl_Direction_t PidControl_GetDirection(void)
{
    return driverDirection;
}
