#pragma once

#include <Arduino.h>

// If your board differs, you can override these via compiler flags or in this file.
#ifndef VIB_PIN
#define VIB_PIN 25
#endif

#ifndef VIB_DUTY_MAX
#define VIB_DUTY_MAX 255
#endif

// Cooldown to avoid spamming the motor
#ifndef VIB_COOLDOWN_MS
#define VIB_COOLDOWN_MS 300
#endif

// Safety clamps
#ifndef VIB_MAX_DURATION_MS
#define VIB_MAX_DURATION_MS 5000
#endif

#ifndef VIB_MAX_REPEAT
#define VIB_MAX_REPEAT 10
#endif

// Simple command parsed from mobile/phone input like: "VIB:durationMs,pauseMs,repeat"
struct VibCommand {
  uint16_t durationMs;
  uint16_t pauseMs;
  uint8_t  repeat;
  bool     valid;
};

// Returns parsed command (valid=false if parsing fails)
VibCommand parseVibCommand(const String& raw);

// Start a vibration pattern (non-blocking; uses updateVibration in loop)
void triggerVibration(const VibCommand& cmd);

// Call this frequently from loop() to progress the state machine
void updateVibration();

// Stop immediately
void stopVibration();

// Init hardware
void initVibration();

// Query
bool isVibrating();

