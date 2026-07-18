#include "vibration.h"

// ─────────────────────────────────────────────────────────────
// STATE MACHINE INTERNAL
// ─────────────────────────────────────────────────────────────

enum VibState {
  VIB_IDLE,
  VIB_ON,     // motor sedang nyala (dalam satu pulse)
  VIB_PAUSE,  // jeda antar pulse
};

static VibState   s_state      = VIB_IDLE;
static VibCommand s_cmd        = {0, 0, 0, false};
static uint8_t    s_remaining  = 0;         // sisa pulse yang belum dijalankan
static uint32_t   s_stateStart = 0;         // millis() saat masuk state ini
static uint32_t   s_lastCmd    = 0;         // millis() perintah terakhir (cooldown)

// ─────────────────────────────────────────────────────────────
// INIT
// ─────────────────────────────────────────────────────────────
void _motorOn();
void _motorOff();

void initVibration() {
  pinMode(VIB_PIN, OUTPUT);
  analogWrite(VIB_PIN, 0); // pastikan motor mati saat boot
  Serial.println("Vibration module ready");
}

// ─────────────────────────────────────────────────────────────
// PARSE COMMAND
// ─────────────────────────────────────────────────────────────

/// Parse "VIB:durationMs,pauseMs,repeat"
/// Contoh: "VIB:500,200,3"
VibCommand parseVibCommand(const String& raw) {
  VibCommand cmd = {0, 0, 0, false};

  if (!raw.startsWith("VIB:")) return cmd;

  String payload = raw.substring(4); // hapus "VIB:"
  int idx1 = payload.indexOf(',');
  if (idx1 < 0) return cmd;
  int idx2 = payload.indexOf(',', idx1 + 1);
  if (idx2 < 0) return cmd;

  uint16_t dur    = (uint16_t)payload.substring(0,       idx1).toInt();
  uint16_t pause  = (uint16_t)payload.substring(idx1+1,  idx2).toInt();
  uint8_t  repeat = (uint8_t) payload.substring(idx2+1).toInt();

  // Clamp ke batas keamanan
  dur    = min(dur,    (uint16_t)VIB_MAX_DURATION_MS);
  repeat = min(repeat, (uint8_t) VIB_MAX_REPEAT);

  if (dur == 0 || repeat == 0) return cmd; // perintah tidak valid

  cmd.durationMs = dur;
  cmd.pauseMs    = pause;
  cmd.repeat     = repeat;
  cmd.valid      = true;
  return cmd;
}

// ─────────────────────────────────────────────────────────────
// TRIGGER (non-blocking — simpan perintah, updateVibration() eksekusi)
// ─────────────────────────────────────────────────────────────

void triggerVibration(const VibCommand& cmd) {
  if (!cmd.valid) return;

  // Cooldown: abaikan jika perintah baru datang terlalu cepat
  if (millis() - s_lastCmd < VIB_COOLDOWN_MS && s_state != VIB_IDLE) return;

  // Hentikan pola sebelumnya jika masih berjalan
  stopVibration();

  s_cmd       = cmd;
  s_remaining = cmd.repeat;
  s_lastCmd   = millis();

  // Langsung mulai pulse pertama
  _motorOn();
  s_state      = VIB_ON;
  s_stateStart = millis();
}

// ─────────────────────────────────────────────────────────────
// UPDATE — panggil setiap loop()
// ─────────────────────────────────────────────────────────────

void updateVibration() {
  if (s_state == VIB_IDLE) return;

  uint32_t elapsed = millis() - s_stateStart;

  switch (s_state) {

    case VIB_ON:
      if (elapsed >= s_cmd.durationMs) {
        _motorOff();
        s_remaining--;

        if (s_remaining == 0) {
          // Semua pulse selesai
          s_state = VIB_IDLE;
        } else {
          // Ada pulse berikutnya → masuk fase jeda
          s_state      = VIB_PAUSE;
          s_stateStart = millis();
        }
      }
      break;

    case VIB_PAUSE:
      if (elapsed >= s_cmd.pauseMs) {
        // Jeda selesai → nyalakan pulse berikutnya
        _motorOn();
        s_state      = VIB_ON;
        s_stateStart = millis();
      }
      break;

    case VIB_IDLE:
    default:
      break;
  }
}

// ─────────────────────────────────────────────────────────────
// HELPERS
// ─────────────────────────────────────────────────────────────

bool isVibrating() {
  return s_state != VIB_IDLE;
}

void stopVibration() {
  _motorOff();
  s_state     = VIB_IDLE;
  s_remaining = 0;
}

void _motorOn() {
  analogWrite(VIB_PIN, VIB_DUTY_MAX);
}

void _motorOff() {
  analogWrite(VIB_PIN, 0);
}
