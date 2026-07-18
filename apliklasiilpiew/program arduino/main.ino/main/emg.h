#ifndef EMG_H
#define EMG_H

#include <Arduino.h>

struct EMGData {
  float raw;             // ADC mentah (sudah benar skala 0-3.0V via attenuation yang tepat)
  float filtered;        // setelah HPF (20Hz) + Notch (50Hz)
  float rms;             // envelope RMS (sliding window 100ms) - dipakai untuk Z-score
  bool  valid;            // false jika sample artefak (saturasi ATAU gerakan tiba-tiba)
  bool  saturated;        // true jika ADC clipping (elektroda lepas/gerakan ekstrem/attenuation salah)
  bool  motionArtifact;   // true jika lonjakan tiba-tiba terdeteksi (gerakan kecil-menengah)
};

void initEMG();
void updateEMG();
EMGData getEMGData();

// Penanda sample baru (sampling internal 1000Hz, dipakai supaya
// pemanggil tidak mencatat sample yang sama berulang kali saat loop()
// berjalan lebih cepat dari interval sampling).
uint32_t getEMGSampleCount();

// Calibration coordination
void startEMGCalibration();
void startEMGCalibrationMax();
bool isEMGCalibrating();
bool emgCalibrationReadyToSend();
bool popNextEMGSampleForCalibration(float &rmsValue);

// Statistik baseline (mean & std dari RMS saat rileks) - dipakai untuk Z-score
bool  isEMGBaselineReady();
float getEMGBaselineMean();
float getEMGBaselineStd();

bool  isEMGMaxReady();
float getEMGMax();

// Z-score real-time terhadap baseline, dihitung on-device tiap sample.
float getEMGZScore();
float getEMGActivityPercent();

// Ambang motion-artifact yang sedang aktif (adaptif, dihitung ulang tiap
// kalibrasi selesai). Berguna untuk logging/debug di sisi Python supaya
// bisa dicek apakah nilainya masuk akal untuk sesi tsb.
float getEMGMotionThreshold();

#endif
