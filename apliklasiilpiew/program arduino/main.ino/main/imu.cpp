#include "imu.h"
#include <Preferences.h>
#include <math.h>

// ============================================================
// MPU-6050 instance
// ============================================================
static MPU6050 mpu(IMU_I2C_ADDRESS);

static Preferences prefs;
static bool        ready      = false;
static IMUData     lastData;
static unsigned long lastSample = 0;
static unsigned long lastMicros = 0;

// ============================================================
// Madgwick filter — 6-DOF (gyro + accel, NO magnetometer)
//
// Referensi: Sebastian Madgwick, "An efficient orientation filter
// for inertial and inertial/magnetic sensor arrays" (2010).
//
// Beta  = sqrt(3/4) * gyro_measurement_error_rad/s
// Untuk MPU-6050 ±250°/s range, gyro noise ~0.05°/s → beta ≈ 0.033.
// Nilai 0.05 memberikan response lebih cepat dengan sedikit lebih
// banyak accel noise — cocok untuk aplikasi postur statis/slow-moving.
// ============================================================
static float q0 = 1.0f, q1 = 0.0f, q2 = 0.0f, q3 = 0.0f;
static const float madgwickBeta = 0.05f;

// ============================================================
// Gyro bias (offset nol saat sensor diam)
// Dikalibrasi sekali saat pertama kali dan disimpan ke flash.
// ============================================================
static float gyroBiasX = 0.0f, gyroBiasY = 0.0f, gyroBiasZ = 0.0f;
static bool  gyroBiasReady = false;
static const int GYRO_BIAS_SAMPLE_COUNT = 300; // 6s @50Hz

// ============================================================
// Accelerometer bias
// Sensor harus DIAM dan RATA/LEVEL saat kalibrasi.
// Z idealnya +1g, X dan Y idealnya 0g.
// ============================================================
static float accelBiasX = 0.0f, accelBiasY = 0.0f, accelBiasZ = 0.0f;
static bool  accelBiasReady = false;
static const int ACCEL_BIAS_SAMPLE_COUNT = 300;

// ============================================================
// Posture calibration (offset pitch/roll saat posisi referensi)
// ============================================================
static bool  calIMUActive           = false;
static const int CAL_IMU_SAMPLE_COUNT = 150;  // 3s @50Hz
static int   calIMUSamplesCollected = 0;
static bool  didPrintFirstNormalAfterCal = false;

static float calIMUSumPitch = 0.0f;
static float calIMUSumRoll  = 0.0f;
static float calIMUSumYaw   = 0.0f;

static float pitchOffset = 0.0f;
static float rollOffset  = 0.0f;
static float yawRef      = 0.0f;

static bool imuOffsetReady = false;

// Ring buffer untuk streaming CAL samples ke phone via BLE
static float calPitchBuf[CAL_IMU_SAMPLE_COUNT];
static float calRollBuf [CAL_IMU_SAMPLE_COUNT];
static float calYawBuf  [CAL_IMU_SAMPLE_COUNT];
static int   calBufReadIndex  = 0;
static int   calBufWriteCount = 0;

// ============================================================
// Madgwick AHRS update — 6-DOF (gyro + accel only)
// Tidak ada magnetometer → yaw akan drift perlahan, tapi
// pitch dan roll tetap akurat karena dikoreksi gravitasi.
// ============================================================
static void madgwickUpdate6DOF(float gx, float gy, float gz,
                                float ax, float ay, float az,
                                float dt) {
  float recipNorm;
  float s0, s1, s2, s3;
  float qDot1, qDot2, qDot3, qDot4;
  float _2q0, _2q1, _2q2, _2q3;
  float _4q0, _4q1, _4q2;
  float _8q1, _8q2;
  float q0q0, q1q1, q2q2, q3q3;

  // Rate of change of quaternion from gyroscope
  qDot1 = 0.5f * (-q1 * gx - q2 * gy - q3 * gz);
  qDot2 = 0.5f * ( q0 * gx + q2 * gz - q3 * gy);
  qDot3 = 0.5f * ( q0 * gy - q1 * gz + q3 * gx);
  qDot4 = 0.5f * ( q0 * gz + q1 * gy - q2 * gx);

  // Compute feedback only if accelerometer measurement is valid
  if (!((ax == 0.0f) && (ay == 0.0f) && (az == 0.0f))) {
    // Normalize accelerometer
    recipNorm = 1.0f / sqrtf(ax * ax + ay * ay + az * az);
    ax *= recipNorm; ay *= recipNorm; az *= recipNorm;

    // Auxiliary variables
    _2q0 = 2.0f * q0; _2q1 = 2.0f * q1;
    _2q2 = 2.0f * q2; _2q3 = 2.0f * q3;
    _4q0 = 4.0f * q0; _4q1 = 4.0f * q1; _4q2 = 4.0f * q2;
    _8q1 = 8.0f * q1; _8q2 = 8.0f * q2;
    q0q0 = q0 * q0; q1q1 = q1 * q1;
    q2q2 = q2 * q2; q3q3 = q3 * q3;

    // Gradient descent algorithm corrective step
    s0 = _4q0 * q2q2 + _2q2 * ax + _4q0 * q1q1 - _2q1 * ay;
    s1 = _4q1 * q3q3 - _2q3 * ax + 4.0f * q0q0 * q1 - _2q0 * ay
         - _4q1 + _8q1 * q1q1 + _8q1 * q2q2 + _4q1 * az;
    s2 = 4.0f * q0q0 * q2 + _2q0 * ax + _4q2 * q3q3 - _2q3 * ay
         - _4q2 + _8q2 * q1q1 + _8q2 * q2q2 + _4q2 * az;
    s3 = 4.0f * q1q1 * q3 - _2q1 * ax + 4.0f * q2q2 * q3 - _2q2 * ay;

    recipNorm = 1.0f / sqrtf(s0*s0 + s1*s1 + s2*s2 + s3*s3);
    s0 *= recipNorm; s1 *= recipNorm;
    s2 *= recipNorm; s3 *= recipNorm;

    qDot1 -= madgwickBeta * s0;
    qDot2 -= madgwickBeta * s1;
    qDot3 -= madgwickBeta * s2;
    qDot4 -= madgwickBeta * s3;
  }

  // Integrate to yield quaternion
  q0 += qDot1 * dt; q1 += qDot2 * dt;
  q2 += qDot3 * dt; q3 += qDot4 * dt;

  // Normalize quaternion
  recipNorm = 1.0f / sqrtf(q0*q0 + q1*q1 + q2*q2 + q3*q3);
  q0 *= recipNorm; q1 *= recipNorm;
  q2 *= recipNorm; q3 *= recipNorm;
}

// ============================================================
// Quaternion → Euler (aerospace convention: ZYX)
//   pitch : rotation around Y  (-90..+90°)
//   roll  : rotation around X  (-180..+180°)
//   yaw   : rotation around Z  (0..360°)  — drifts on 6-DOF
// ============================================================
static void quaternionToEuler(float &pitchOut, float &rollOut, float &yawOut) {
  // Roll (X-axis rotation)
  float sinr_cosp = 2.0f * (q0 * q1 + q2 * q3);
  float cosr_cosp = 1.0f - 2.0f * (q1 * q1 + q2 * q2);
  rollOut = atan2f(sinr_cosp, cosr_cosp) * 180.0f / PI;

  // Pitch (Y-axis rotation)
  float sinp = 2.0f * (q0 * q2 - q3 * q1);
  if (fabsf(sinp) >= 1.0f)
    pitchOut = copysignf(90.0f, sinp);
  else
    pitchOut = asinf(sinp) * 180.0f / PI;

  // Yaw (Z-axis rotation) — drifts without magnetometer
  float siny_cosp = 2.0f * (q0 * q3 + q1 * q2);
  float cosy_cosp = 1.0f - 2.0f * (q2 * q2 + q3 * q3);
  yawOut = atan2f(siny_cosp, cosy_cosp) * 180.0f / PI;
  if (yawOut < 0.0f) yawOut += 360.0f;
}

// ============================================================
// Frame remap: sesuaikan sumbu agar konvensi output cocok dengan
// pemasangan fisik sensor pada badan/alat.
//
// Target konvensi (dari kalibrasi sebelumnya):
//   - sensor dipasang rata/datar  → pitch≈0, roll≈0
//   - miring ke depan             → pitch > 0
//   - miring ke kanan             → roll < 0  (kanan = negatif)
//   - miring ke kiri              → roll > 0  (kiri  = positif)
//
// Jika setelah flash hasilnya masih terbalik, cukup ubah tanda
// atau swap pitch/roll di bagian ini — tidak perlu ganti firmware.
// ============================================================
static void remapEulerToDeviceFrame(float &pitch, float &roll, float &yaw) {
  float p = pitch;
  float r = roll;

  // Swap pitch ↔ roll, lalu negasi roll baru
  // (disesuaikan dengan orientasi PCB/mount sensor pada alat)
  pitch =  r;
  roll  = -p;
  // yaw tidak diubah
}

// ============================================================
// Gyro bias calibration — dipanggil sekali saat sensor belum punya
// data flash. Sensor HARUS diam.
// ============================================================
static void calibrateGyroBias() {
  Serial.println("[IMU] Calibrating gyro bias — keep sensor STILL...");
  int16_t gxRaw, gyRaw, gzRaw, axRaw, ayRaw, azRaw;
  double sumX = 0, sumY = 0, sumZ = 0;
  int collected = 0;

  while (collected < GYRO_BIAS_SAMPLE_COUNT) {
    mpu.getMotion6(&axRaw, &ayRaw, &azRaw, &gxRaw, &gyRaw, &gzRaw);
    // Konversi ke °/s dengan sensitivitas ±250°/s → 131 LSB/(°/s)
    sumX += gxRaw / 131.0;
    sumY += gyRaw / 131.0;
    sumZ += gzRaw / 131.0;
    collected++;
    delay(4); // ~250Hz, ambil 300 sample ≈ 1.2s
  }

  gyroBiasX = (float)(sumX / GYRO_BIAS_SAMPLE_COUNT);
  gyroBiasY = (float)(sumY / GYRO_BIAS_SAMPLE_COUNT);
  gyroBiasZ = (float)(sumZ / GYRO_BIAS_SAMPLE_COUNT);
  gyroBiasReady = true;

  Serial.print("[IMU] Gyro bias °/s — x="); Serial.print(gyroBiasX, 4);
  Serial.print(" y=");                      Serial.print(gyroBiasY, 4);
  Serial.print(" z=");                      Serial.println(gyroBiasZ, 4);
}

// ============================================================
// Accelerometer bias calibration — sensor DIAM & RATA/LEVEL
// (sumbu Z menghadap ke atas = +1g)
// ============================================================
static void calibrateAccelBias() {
  Serial.println("[IMU] Calibrating accel bias — place sensor FLAT & STILL...");
  int16_t gxRaw, gyRaw, gzRaw, axRaw, ayRaw, azRaw;
  double sumX = 0, sumY = 0, sumZ = 0;
  int collected = 0;

  while (collected < ACCEL_BIAS_SAMPLE_COUNT) {
    mpu.getMotion6(&axRaw, &ayRaw, &azRaw, &gxRaw, &gyRaw, &gzRaw);
    // Konversi ke g dengan sensitivitas ±2g → 16384 LSB/g
    sumX += axRaw / 16384.0;
    sumY += ayRaw / 16384.0;
    sumZ += azRaw / 16384.0;
    collected++;
    delay(4);
  }

  accelBiasX = (float)(sumX / ACCEL_BIAS_SAMPLE_COUNT);
  accelBiasY = (float)(sumY / ACCEL_BIAS_SAMPLE_COUNT);
  // Z idealnya +1g saat datar — kurangkan 1.0 agar bias = 0 saat normal
  accelBiasZ = (float)(sumZ / ACCEL_BIAS_SAMPLE_COUNT) - 1.0f;
  accelBiasReady = true;

  Serial.print("[IMU] Accel bias g — x="); Serial.print(accelBiasX, 4);
  Serial.print(" y=");                     Serial.print(accelBiasY, 4);
  Serial.print(" z=");                     Serial.println(accelBiasZ, 4);
}

// ============================================================
// Probe the I2C bus directly so a sensor that responds to
// scanning is not rejected by the MPU6050 library check.
// ============================================================
static bool probeMPU6050(uint8_t address, const char* label) {
  Wire.beginTransmission(address);
  uint8_t err = Wire.endTransmission();
  if (err != 0) {
    Serial.print("[IMU] "); Serial.print(label);
    Serial.print(" probe failed at 0x"); Serial.print(address, HEX);
    Serial.print(" (endTransmission="); Serial.print(err); Serial.println(")");
    return false;
  }

  Wire.beginTransmission(address);
  Wire.write(0x75);  // WHO_AM_I register
  err = Wire.endTransmission(false);
  if (err != 0) {
    Serial.print("[IMU] "); Serial.print(label);
    Serial.print(" WHO_AM_I read failed at 0x"); Serial.print(address, HEX);
    Serial.print(" (endTransmission="); Serial.print(err); Serial.println(")");
    return false;
  }

  if (Wire.requestFrom(address, (uint8_t)1, (uint8_t)true) != 1) {
    Serial.print("[IMU] "); Serial.print(label);
    Serial.print(" WHO_AM_I request failed at 0x"); Serial.print(address, HEX);
    Serial.println(")");
    return false;
  }

  const uint8_t whoAmI = Wire.read();
  Serial.print("[IMU] "); Serial.print(label);
  Serial.print(" WHO_AM_I = 0x"); Serial.print(whoAmI, HEX);
  Serial.println("");

  if (whoAmI == 0x68 || whoAmI == 0x69) {
    Serial.println("[IMU] Detected classic MPU6050-compatible device.");
  } else if (whoAmI == 0x70 || whoAmI == 0x71) {
    Serial.println("[IMU] Detected MPU6500/MPU9250-compatible device; continuing with direct I2C access.");
  } else {
    Serial.println("[IMU] Device responded with an unexpected WHO_AM_I value; continuing anyway because the bus probe succeeded.");
  }

  return (whoAmI == 0x68) || (whoAmI == 0x69) || (whoAmI == 0x70) || (whoAmI == 0x71);
}

// ============================================================
// initIMU
// ============================================================
void initIMU() {
  Wire.begin(IMU_I2C_SDA_PIN, IMU_I2C_SCL_PIN);
  Wire.setClock(400000); // MPU-6050 supports Fast Mode 400kHz
  Wire.setTimeout(200);
  delay(100);

  bool imuDetected = false;
  imuDetected = probeMPU6050(IMU_I2C_ADDRESS, "MPU6050");

  if (!imuDetected) {
    imuDetected = probeMPU6050(0x69, "MPU6050 alt");
  }

  mpu.initialize();

  // Verifikasi koneksi
  if (!mpu.testConnection()) {
    if (imuDetected) {
      Serial.println("[IMU] I2C probe succeeded, but the MPU6050 library check returned false. Continuing with direct register access.");
    } else {
      Serial.println("[IMU] ERROR: MPU-6050 not found! Check wiring & I2C address.");
      // Jangan return — biarkan loop berjalan agar BLE tetap aktif
    }
  } else {
    Serial.println("[IMU] MPU-6050 connected OK.");
  }

  // ── Konfigurasi sensor ──────────────────────────────────────────
  // Gyro  full-scale  ±250°/s  — resolusi terbaik untuk postur
  mpu.setFullScaleGyroRange(MPU6050_GYRO_FS_250);
  // Accel full-scale  ±2g      — lebih sensitif untuk gerakan kecil
  mpu.setFullScaleAccelRange(MPU6050_ACCEL_FS_2);
  // DLPF bandwidth 42Hz — filter hardware, kurangi noise tanpa lag besar
  mpu.setDLPFMode(MPU6050_DLPF_BW_42);
  // Sample rate = gyro_rate / (1 + divider) = 1kHz/(1+19) = 50Hz
  mpu.setRate(19);

  delay(200); // beri waktu sensor settle setelah konfigurasi

  // ── Load / compute gyro bias ────────────────────────────────────
  prefs.begin("mpu6050", true);
  if (prefs.isKey("gyBX")) {
    gyroBiasX = prefs.getFloat("gyBX", 0.0f);
    gyroBiasY = prefs.getFloat("gyBY", 0.0f);
    gyroBiasZ = prefs.getFloat("gyBZ", 0.0f);
    gyroBiasReady = true;
    Serial.println("[IMU] Gyro bias loaded from flash.");
  }
  if (prefs.isKey("acBX")) {
    accelBiasX = prefs.getFloat("acBX", 0.0f);
    accelBiasY = prefs.getFloat("acBY", 0.0f);
    accelBiasZ = prefs.getFloat("acBZ", 0.0f);
    accelBiasReady = true;
    Serial.println("[IMU] Accel bias loaded from flash.");
  }
  prefs.end();

  if (!gyroBiasReady) {
    calibrateGyroBias();
    prefs.begin("mpu6050", false);
    prefs.putFloat("gyBX", gyroBiasX);
    prefs.putFloat("gyBY", gyroBiasY);
    prefs.putFloat("gyBZ", gyroBiasZ);
    prefs.end();
  }
  if (!accelBiasReady) {
    calibrateAccelBias();
    prefs.begin("mpu6050", false);
    prefs.putFloat("acBX", accelBiasX);
    prefs.putFloat("acBY", accelBiasY);
    prefs.putFloat("acBZ", accelBiasZ);
    prefs.end();
  }

  lastMicros = micros();
  ready = true;
  Serial.println("[IMU] Init complete.");
}

// ============================================================
// resetIMUCalibrationStatus — dipanggil saat BLE reconnect
// JANGAN reset imuOffsetReady di sini — cukup bersihkan indeks buffer.
// ============================================================
void resetIMUCalibrationStatus() {
  calBufWriteCount = 0;
  calBufReadIndex  = 0;
}

// ============================================================
// startIMUCalibration — mulai sesi kalibrasi postur baru
// ============================================================
void startIMUCalibration() {
  calIMUActive            = true;
  calIMUSamplesCollected  = 0;
  calIMUSumPitch          = 0.0f;
  calIMUSumRoll           = 0.0f;
  calIMUSumYaw            = 0.0f;
  calBufReadIndex         = 0;
  calBufWriteCount        = 0;
  didPrintFirstNormalAfterCal = false;
  imuOffsetReady          = false;
  Serial.println("[IMU] startIMUCalibration called");
}

bool isIMUCalibrating()        { return calIMUActive; }
bool isIMUOffsetReady()        { return imuOffsetReady; }
bool imuCalibrationReadyToSend() {
  return (!calIMUActive) && (calBufReadIndex < calBufWriteCount);
}

bool popNextIMUSampleForCalibration(float &p, float &r, float &y) {
  if (calBufReadIndex >= calBufWriteCount) return false;
  p = calPitchBuf[calBufReadIndex];
  r = calRollBuf [calBufReadIndex];
  y = calYawBuf  [calBufReadIndex];
  calBufReadIndex++;
  return true;
}

bool applyIMUCalibration(float &pitch, float &roll, float &yaw) {
  pitch -= pitchOffset;
  roll  -= rollOffset;
  yaw   -= yawRef;
  return true;
}

// ============================================================
// updateIMU — dipanggil dari loop() setiap IMU_SAMPLE_MS ms
// ============================================================
void updateIMU() {
  if (!ready) return;
  if (millis() - lastSample < IMU_SAMPLE_MS) return;
  lastSample = millis();

  unsigned long nowMicros = micros();
  float dt = (nowMicros - lastMicros) / 1000000.0f;
  lastMicros = nowMicros;
  if (dt <= 0.0f || dt > 0.5f) dt = IMU_SAMPLE_MS / 1000.0f;

  // ── Baca raw values dari MPU-6050 ──────────────────────────────
  int16_t axRaw, ayRaw, azRaw, gxRaw, gyRaw, gzRaw;
  mpu.getMotion6(&axRaw, &ayRaw, &azRaw, &gxRaw, &gyRaw, &gzRaw);

  // Konversi ke unit fisik dan koreksi bias
  // Accel: LSB/g = 16384 (±2g range)
  float ax = (axRaw / 16384.0f) - accelBiasX;
  float ay = (ayRaw / 16384.0f) - accelBiasY;
  float az = (azRaw / 16384.0f) - accelBiasZ;

  // Gyro: LSB/(°/s) = 131 (±250°/s range), konversi ke rad/s
  float gx = ((gxRaw / 131.0f) - gyroBiasX) * (PI / 180.0f);
  float gy = ((gyRaw / 131.0f) - gyroBiasY) * (PI / 180.0f);
  float gz = ((gzRaw / 131.0f) - gyroBiasZ) * (PI / 180.0f);

  // Deteksi I2C error (semua nol = kemungkinan gagal baca)
  if (axRaw == 0 && ayRaw == 0 && azRaw == 0 && gxRaw == 0) {
    if (calIMUActive) {
      static unsigned long lastErrMs = 0;
      if (millis() - lastErrMs > 1000) {
        lastErrMs = millis();
        Serial.print("[IMU CAL] I2C read all-zero! collected=");
        Serial.print(calIMUSamplesCollected);
        Serial.print("/");
        Serial.println(CAL_IMU_SAMPLE_COUNT);
      }
      // Lanjut dengan nilai terakhir agar buffer tidak macet
    } else {
      return;
    }
  }

  // ── Madgwick 6-DOF filter update ──────────────────────────────
  madgwickUpdate6DOF(gx, gy, gz, ax, ay, az, dt);

  float rawPitch, rawRoll, rawYaw;
  quaternionToEuler(rawPitch, rawRoll, rawYaw);
  remapEulerToDeviceFrame(rawPitch, rawRoll, rawYaw);

  // ── Posture calibration window ─────────────────────────────────
  if (calIMUActive) {
    if (calIMUSamplesCollected < CAL_IMU_SAMPLE_COUNT) {
      calIMUSumPitch += rawPitch;
      calIMUSumRoll  += rawRoll;
      calIMUSumYaw   += rawYaw;

      calPitchBuf[calBufWriteCount] = rawPitch;
      calRollBuf [calBufWriteCount] = rawRoll;
      calYawBuf  [calBufWriteCount] = rawYaw;
      calBufWriteCount++;
      calIMUSamplesCollected++;
    }

    if (calIMUSamplesCollected >= CAL_IMU_SAMPLE_COUNT) {
      pitchOffset = calIMUSumPitch / (float)CAL_IMU_SAMPLE_COUNT;
      rollOffset  = calIMUSumRoll  / (float)CAL_IMU_SAMPLE_COUNT;
      yawRef      = calIMUSumYaw   / (float)CAL_IMU_SAMPLE_COUNT;

      Serial.print("[CAL:IMU] pitchOffset="); Serial.print(pitchOffset, 3);
      Serial.print(" rollOffset=");           Serial.print(rollOffset, 3);
      Serial.print(" yawRef=");               Serial.println(yawRef, 3);
      Serial.print("[IMU] CAL IMU done — ");
      Serial.print(calIMUSamplesCollected);
      Serial.println(" samples");

      calIMUActive   = false;
      imuOffsetReady = true;
    }
  }

  // ── Apply posture offset ───────────────────────────────────────
  float outPitch = rawPitch;
  float outRoll  = rawRoll;
  float outYaw   = rawYaw;

  if (imuOffsetReady) {
    applyIMUCalibration(outPitch, outRoll, outYaw);

    if (!didPrintFirstNormalAfterCal) {
      didPrintFirstNormalAfterCal = true;
      Serial.print("[IMU:NORMAL after CAL] raw(p,r,y)=");
      Serial.print(rawPitch, 2); Serial.print(",");
      Serial.print(rawRoll,  2); Serial.print(",");
      Serial.print(rawYaw,   2);
      Serial.print(" → cal(p,r,y)=");
      Serial.print(outPitch, 2); Serial.print(",");
      Serial.print(outRoll,  2); Serial.print(",");
      Serial.println(outYaw, 2);
    }
  }

  lastData.pitch = outPitch;
  lastData.roll  = outRoll;
  lastData.yaw   = outYaw;
  lastData.valid = true;
}

IMUData getIMUData() { return lastData; }
