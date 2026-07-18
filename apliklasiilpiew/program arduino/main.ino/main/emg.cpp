#include "emg.h"
#include <math.h>

#define EMG_PIN 34
#define EMG_FS 1000   // dinaikkan dari 500Hz, sesuai rekomendasi datasheet OYMotion
                      // (effective spectrum 20-500Hz, rekomendasi sampling >= 1kHz)
#define ADC_MAX 4095

static unsigned long emgLastSample = 0;
static const unsigned long interval = 1000000UL / EMG_FS;

static EMGData lastData;
static uint32_t sampleCounter = 0;

// ---------------------------------------------------------------------
// Biquad IIR filter (Direct Form I) - High-pass & Notch.
// Koefisien dihitung ulang untuk fs = 1000 Hz (RBJ Audio Cookbook,
// bilinear transform). WAJIB diverifikasi ulang dengan Python/MATLAB
// (scipy.signal.butter / scipy.signal.iirnotch) saat menulis metodologi
// skripsi, agar nilai ini bisa dipertanggungjawabkan secara matematis.
// ---------------------------------------------------------------------
struct Biquad {
  float b0, b1, b2, a1, a2;
  float x1 = 0, x2 = 0, y1 = 0, y2 = 0;

  float process(float x0) {
    float y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
    x2 = x1; x1 = x0;
    y2 = y1; y1 = y0;
    return y0;
  }
};

// High-pass Butterworth, fc = 20 Hz, fs = 1000 Hz
static Biquad hpf = { 0.914978f, -1.829957f, 0.914978f, -1.822737f, 0.837182f };

// Notch filter, f0 = 50 Hz, fs = 1000 Hz, Q = 30
static Biquad notch = { 0.994876f, -1.892374f, 0.994876f, -1.892374f, 0.989753f };

// ---------------------------------------------------------------------
// Sliding-window RMS envelope, tetap 100 ms tapi sekarang 100 sample
// (karena fs naik jadi 1000Hz) supaya durasi window waktu tidak berubah.
// ---------------------------------------------------------------------
static const int RMS_WINDOW = 100;
static float sqBuf[RMS_WINDOW];
static int sqIndex = 0;
static int sqCount = 0;
static float sqSum = 0.0f;

static float computeRMS(float filteredSample) {
  float sq = filteredSample * filteredSample;
  if (sqCount < RMS_WINDOW) {
    sqBuf[sqIndex] = sq;
    sqSum += sq;
    sqCount++;
  } else {
    sqSum -= sqBuf[sqIndex];
    sqSum += sq;
    sqBuf[sqIndex] = sq;
  }
  sqIndex = (sqIndex + 1) % RMS_WINDOW;
  return sqrtf(sqSum / sqCount);
}

static bool rmsBufferPrimed() {
  return sqCount >= RMS_WINDOW;
}

// ---------------------------------------------------------------------
// Motion artifact rejection.
//
// PENTING: nilai ini TIDAK LAGI konstanta tebakan tunggal. Ambang batas
// dihitung ULANG secara otomatis setiap kali kalibrasi baseline selesai
// (lihat blok "Hitung ulang ambang motion-artifact" di dalam updateEMG), dari statistik
// delta sample-to-sample sinyal SUBJEK ITU SENDIRI saat diam -- karena
// amplitudo EMG sangat bergantung pada otot yang diukur, penempatan
// elektroda, dan individu (gain sensor Gravity EMG OYMotion tetap
// 1000x/datasheet, tapi impedansi kulit & level aktivitas otot postural
// level-rendah seperti erector spinae bisa jauh berbeda dari otot yang
// dipakai kontraksi kuat). Nilai di bawah ini HANYA dipakai sebagai
// fallback sementara SEBELUM kalibrasi pertama selesai di suatu sesi;
// perkiraan kasar dari datasheet (gain 1000x, input full-scale +-1.5mV)
// + literatur aktivitas otot postural level-rendah (puluhan-ratusan uV
// RMS) -> berkisar ~25-190 ADC count RMS pada ESP32 12-bit/atten 11dB.
// Nilai fallback dipilih agak longgar (bukan ketat) supaya kalibrasi
// awal tidak ikut gagal karena ambang belum ter-adapt.
// ---------------------------------------------------------------------
static float MOTION_DELTA_THRESHOLD = 250.0f;  // fallback sebelum kalibrasi pertama
static const float MOTION_THRESHOLD_MIN = 15.0f;   // lantai (noise kuantisasi + gain amp)
static const float MOTION_THRESHOLD_MAX = 800.0f;  // pagu (jaga2 kalau statistik kalibrasi aneh)
static const float MOTION_THRESHOLD_K = 6.0f;       // mean + K*std dari delta saat kalibrasi
static float prevFilteredForDelta = 0.0f;
static bool firstSample = true;

// Statistik delta yang dikumpulkan SELAMA jendela kalibrasi (lihat di
// bawah), dipakai untuk menghitung ambang motion-artifact yang adaptif.
static double calDeltaSum = 0.0;
static double calDeltaSumSq = 0.0;
static int calDeltaCount = 0;

// ---------------------------------------------------------------------
// Kalibrasi baseline berbasis RMS, durasi tetap 5 detik tapi jumlah
// sample disesuaikan ke fs=1000Hz (5000 sample, bukan 2500 lagi).
// ---------------------------------------------------------------------
#define CAL_DURATION_SEC 5.0f
#define CAL_EMG_SAMPLE_COUNT ((int)(CAL_DURATION_SEC * EMG_FS)) // 5000 sample

static int calEMGCount = 0;
static double calEMGSum = 0.0;
static double calEMGSumSq = 0.0;

static bool calEMGActive = false;
static float calEMGBuf[CAL_EMG_SAMPLE_COUNT];
static int calEMGReadIndex = 0;
static int calEMGWriteCount = 0;

static bool baselineReady = false;
static float baselineMean = 0.0f;
static float baselineStd = 0.0f;

static bool calMaxActive = false;
static int calMaxCount = 0;
static float emgMax = 0.0f;
static bool emgMaxReady = false;
static float lastActivityPercent = 0.0f;

static float lastZScore = 0.0f;

void initEMG() {
  analogReadResolution(12);

  // --- PERBAIKAN PENTING: ADC attenuation ---
  // Sensor OYMotion mengeluarkan tegangan 0~3.0V (referensi 1.5V).
  // Tanpa attenuation yang tepat, rentang penuh ADC ESP32 tidak akan
  // mencakup tegangan ini dan sinyal bisa terpotong (clipping) jauh
  // sebelum aktivitas otot mencapai puncaknya - yang akan salah
  // terdeteksi sebagai "saturasi/artefak" oleh logika di bawah, padahal
  // sebenarnya konfigurasi ADC yang keliru.
  // ADC_11db memungkinkan rentang input penuh hingga ~3.3V.
  analogSetPinAttenuation(EMG_PIN, ADC_11db);
}

void startEMGCalibration() {
  calEMGActive = true;
  calEMGCount = 0;
  calEMGSum = 0.0;
  calEMGSumSq = 0.0;
  calEMGReadIndex = 0;
  calEMGWriteCount = 0;
  baselineReady = false;

  // Reset statistik delta -- dikumpulkan ulang dari nol setiap kalibrasi,
  // supaya ambang motion-artifact ter-adapt ke sesi/subjek saat ini.
  calDeltaSum = 0.0;
  calDeltaSumSq = 0.0;
  calDeltaCount = 0;
}

void startEMGCalibrationMax() {
  calMaxActive = true;
  calMaxCount = 0;
  emgMax = 0.0f;
  emgMaxReady = false;
}

bool isEMGCalibrating() {
  return calEMGActive || calMaxActive;
}

bool emgCalibrationReadyToSend() {
  return (!calEMGActive) && (calEMGReadIndex < calEMGWriteCount);
}

bool popNextEMGSampleForCalibration(float &rmsValue) {
  if (calEMGReadIndex >= calEMGWriteCount) return false;
  rmsValue = calEMGBuf[calEMGReadIndex];
  calEMGReadIndex++;
  return true;
}

bool isEMGBaselineReady() {
  return baselineReady;
}

float getEMGBaselineMean() {
  return baselineMean;
}

float getEMGBaselineStd() {
  return baselineStd;
}

bool isEMGMaxReady() {
  return emgMaxReady;
}

float getEMGMax() {
  return emgMax;
}

float getEMGZScore() {
  return lastZScore;
}

float getEMGActivityPercent() {
  return lastActivityPercent;
}

uint32_t getEMGSampleCount() {
  return sampleCounter;
}

float getEMGMotionThreshold() {
  return MOTION_DELTA_THRESHOLD;
}

void updateEMG() {
  if (micros() - emgLastSample < interval) return;
  emgLastSample = micros();
  sampleCounter++;

  int adc = analogRead(EMG_PIN);
  float raw = (float)adc;
  lastData.raw = raw;

  // --- Saturasi ADC (elektroda lepas / gerakan ekstrem / attenuation salah) ---
  bool saturated = (adc <= 5) || (adc >= ADC_MAX - 5);
  if (saturated) {
    lastData.saturated = true;
    lastData.motionArtifact = false;
    lastData.valid = false;
    // filtered/rms/zscore tetap nilai terakhir yang valid
    return;
  }
  lastData.saturated = false;

  // --- Filtering ---
  float hp = hpf.process(raw);
  float filteredSample = notch.process(hp);

  // --- Motion artifact rejection (gerakan kecil-menengah) ---
  if (firstSample) {
    prevFilteredForDelta = filteredSample;
    firstSample = false;
  }
  float delta = filteredSample - prevFilteredForDelta;
  prevFilteredForDelta = filteredSample;

  // Selama kalibrasi, kumpulkan statistik delta TANPA digating oleh
  // motionArtifact (menghindari circular dependency: threshold yang
  // belum ter-adapt bisa salah menolak semua sample kalibrasi kalau
  // nilai fallback-nya kurang pas). Protokol kalibrasi sudah mengasumsikan
  // subjek benar-benar diam/menahan postur target, jadi delta di jendela
  // ini dianggap representasi noise+aktivitas baseline yang sah.
  if (calEMGActive) {
    calDeltaSum += (double)fabsf(delta);
    calDeltaSumSq += (double)delta * (double)delta;
    calDeltaCount++;
  }

  bool motionArtifact = fabsf(delta) > MOTION_DELTA_THRESHOLD;

  float rms;
  if (motionArtifact) {
    rms = lastData.rms; // tahan RMS terakhir, jangan masukkan sample ini ke window
  } else {
    rms = computeRMS(filteredSample);
  }

  lastData.filtered = filteredSample;
  lastData.rms = rms;
  lastData.motionArtifact = motionArtifact;
  lastData.valid = !motionArtifact;

  // --- Z-score on-device ---
  if (baselineReady) {
    float std = (baselineStd > 1e-3f) ? baselineStd : 1e-3f;
    lastZScore = (rms - baselineMean) / std;
  } else {
    lastZScore = 0.0f;
  }

  // --- Persentase Aktivitas (MVC) ---
  if (baselineReady && emgMaxReady) {
    float maxRange = emgMax - baselineMean;
    if (maxRange < 1e-3f) maxRange = 1e-3f;
    float val = ((rms - baselineMean) / maxRange) * 100.0f;
    lastActivityPercent = constrain(val, 0.0f, 100.0f);
  } else {
    lastActivityPercent = 0.0f;
  }

  // --- Kalibrasi baseline berbasis RMS ---
  // Catatan: selama kalibrasi TIDAK digating oleh motionArtifact (lihat
  // alasan di atas) -- hanya butuh rmsBufferPrimed() supaya window RMS
  // sudah terisi penuh.
  if (calEMGActive && rmsBufferPrimed()) {
    if (calEMGCount < CAL_EMG_SAMPLE_COUNT && calEMGWriteCount < CAL_EMG_SAMPLE_COUNT) {
      calEMGBuf[calEMGWriteCount] = rms;
      calEMGWriteCount++;
      calEMGSum += rms;
      calEMGSumSq += (double)rms * (double)rms;
      calEMGCount++;
    }

    if (calEMGCount >= CAL_EMG_SAMPLE_COUNT) {
      double mean = calEMGSum / calEMGCount;
      double variance = (calEMGSumSq / calEMGCount) - (mean * mean);
      if (variance < 0) variance = 0;
      baselineMean = (float)mean;
      baselineStd = (float)sqrt(variance);
      baselineReady = true;
      calEMGActive = false;

      // --- Hitung ulang ambang motion-artifact secara adaptif ---
      // threshold = mean(|delta|) + K * std(delta), diukur dari sesi
      // kalibrasi SUBJEK INI SENDIRI (bukan angka literatur/tebakan
      // umum), lalu di-clamp ke rentang aman.
      if (calDeltaCount > 0) {
        double deltaMean = calDeltaSum / calDeltaCount;
        double deltaVariance = (calDeltaSumSq / calDeltaCount) - (deltaMean * deltaMean);
        if (deltaVariance < 0) deltaVariance = 0;
        double deltaStd = sqrt(deltaVariance);

        float adaptiveThreshold = (float)(deltaMean + MOTION_THRESHOLD_K * deltaStd);
        if (adaptiveThreshold < MOTION_THRESHOLD_MIN) adaptiveThreshold = MOTION_THRESHOLD_MIN;
        if (adaptiveThreshold > MOTION_THRESHOLD_MAX) adaptiveThreshold = MOTION_THRESHOLD_MAX;
        MOTION_DELTA_THRESHOLD = adaptiveThreshold;
      }
    }
  }

  // --- Kalibrasi Maximum Voluntary Contraction (MVC) ---
  if (calMaxActive && rmsBufferPrimed()) {
    if (calMaxCount < CAL_EMG_SAMPLE_COUNT) {
      if (rms > emgMax) {
        emgMax = rms; // Cari nilai tertinggi selama kontraksi maksimal
      }
      calMaxCount++;
    }

    if (calMaxCount >= CAL_EMG_SAMPLE_COUNT) {
      emgMaxReady = true;
      calMaxActive = false;
    }
  }
}

EMGData getEMGData() {
  return lastData;
}
