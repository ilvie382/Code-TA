#ifndef IMU_H
#define IMU_H

#include <Arduino.h>
#include <Wire.h>

// ── Library: MPU6050 by Electronic Cats / Jeff Rowberg (i2cdevlib) ──
// Install via Arduino Library Manager: "MPU6050" by Electronic Cats
// atau "MPU6050" by Jeff Rowberg — keduanya kompatibel.
// Pastikan juga I2Cdev.h tersedia (ikut serta dalam paket).
#include <MPU6050.h>

// Sample interval — 20ms = 50Hz
#define IMU_SAMPLE_MS 20

// I2C pins for ESP32. Change these if your wiring uses non-default pins.
#define IMU_I2C_SDA_PIN 21
#define IMU_I2C_SCL_PIN 22

// I2C address MPU-6050
// AD0 LOW  → 0x68 (default)
// AD0 HIGH → 0x69
#define IMU_I2C_ADDRESS 0x68

struct IMUData {
  // Euler angles dari Madgwick 6-DOF filter (gyro + accel):
  //   pitch : -90..+90°   (maju/mundur)
  //   roll  : -180..+180° (kiri/kanan)
  //   yaw   : 0..360°     (CATATAN: 6-DOF yaw drift seiring waktu —
  //                         tidak ada magnetometer untuk koreksi heading)
  float pitch;
  float roll;
  float yaw;
  bool  valid;
};

void    initIMU();
void    updateIMU();
IMUData getIMUData();

// Calibration session coordination
void startIMUCalibration();
bool isIMUCalibrating();
bool isIMUOffsetReady();
bool imuCalibrationReadyToSend();
void resetIMUCalibrationStatus();
bool popNextIMUSampleForCalibration(float &p, float &r, float &y);
bool applyIMUCalibration(float &pitch, float &roll, float &yaw);

#endif
