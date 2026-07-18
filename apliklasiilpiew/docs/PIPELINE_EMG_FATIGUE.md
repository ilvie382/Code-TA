  # Pipeline Aktivitas Otot & Fatigue Level — Dokumentasi Audit

  > **File sumber utama:** `lib/services/posture_monitor.dart` (class `PostureMonitorProcessor`),
  > `lib/services/calibration.dart`, `lib/services/emg_frequency_analysis.dart`
  >
  > Dokumen ini menjelaskan setiap tahap secara berurutan persis seperti yang diimplementasikan
  > di kode, lengkap dengan rumus, konstanta, dan alasan desain — untuk keperluan audit teknis.

  ---

  ## Daftar Isi

  1. [Arsitektur Umum](#1-arsitektur-umum)
  2. [Akuisisi Data — BLE dari ESP32](#2-akuisisi-data--ble-dari-esp32)
  3. [Kalibrasi — Dua Fase REST + MVC](#3-kalibrasi--dua-fase-rest--mvc)
  4. [Signal Quality Index (SQI)](#4-signal-quality-index-sqi)
  5. [Adaptive Baseline](#5-adaptive-baseline)
  6. [Z-Score Normalisasi](#6-z-score-normalisasi)
  7. [RMS Ratio & Activation Level (0–100%)](#7-rms-ratio--activation-level-0100)
  8. [Frequency Domain — MNF & MDF](#8-frequency-domain--mnf--mdf)
  9. [Dimitrov Fatigue Index](#9-dimitrov-fatigue-index)
  10. [Fatigue Debt Accumulator](#10-fatigue-debt-accumulator)
  11. [Fatigue Display Value](#11-fatigue-display-value)
  12. [Fatigue State Machine (Hysteresis)](#12-fatigue-state-machine-hysteresis)
  13. [Muscle Status Classification](#13-muscle-status-classification)
  14. [Output Fields — Emitted Data Map](#14-output-fields--emitted-data-map)
  15. [Tabel Konstanta Lengkap](#15-tabel-konstanta-lengkap)
  16. [Alur Waktu Nyata (Timeline Audit)](#16-alur-waktu-nyata-timeline-audit)

  ---

  ## 1. Arsitektur Umum

  ```
  ESP32 (BLE, 20 Hz)
      │
      │  Paket: "IMU:pitch,roll,yaw|EMG:rawValue"
      ▼
  PostureMonitor._onNotificationData()
      │
      ▼
  PostureMonitorProcessor.processRawLine()
      │
      ├── [A] SQI check + Adaptive Baseline
      ├── [B] Z-Score
      ├── [C] RMS Ratio → Activation Level (0–100%)
      ├── [D] DFT 256 pt → MNF, MDF
      ├── [E] Dimitrov Fatigue Index
      ├── [F] Fatigue Debt Accumulator
      ├── [G] Fatigue Display Value
      ├── [H] Fatigue State Machine
      └── [I] Emit map → AppProvider → UI
  ```

  Semua komputasi terjadi **per paket** (setiap 50 ms = 20 Hz).

  ---

  ## 2. Akuisisi Data — BLE dari ESP32

  ### Format paket normal
  ```
  IMU:pitch,roll,yaw|EMG:rawValue
  ```
  - `pitch`, `roll`, `yaw` → float dalam derajat, output Madgwick filter di firmware
  - `rawValue` → integer 12-bit ADC (0–4095), tegangan elektroda EMG

  ### Format paket kalibrasi
  ```
  CAL:IMU:pitch,roll,yaw
  CAL:EMG:rawValue
  CAL:READY
  CAL:OK
  ```

  ### Sampling rate
  | Parameter | Nilai |
  |---|---|
  | Sampling rate | 20 Hz |
  | Durasi per paket | 50 ms |
  | ADC resolusi | 12-bit (0–4095) |
  | Protokol | BLE GATT NOTIFY |

  ---

  ## 3. Kalibrasi — Dua Fase REST + MVC

  Kalibrasi harus dilakukan sebelum semua metrik EMG bermakna. Hasilnya disimpan
  dalam `CalibrationResult` dan menjadi referensi tetap sepanjang sesi.

  ### Alur state machine kalibrasi
  ```
  idle → waitingEsp32 → collectingImu → collectingEmgRest → collectingEmgMvc → validating → success
                                                                                            ↘ failed
  ```

  ### Fase 1 — Kumpulkan data IMU (75 sampel, ~1.5 detik)
  User duduk tegak dan diam. Hasil: `pitchOffset`, `rollOffset`, `yawRef`.

  ```
  pitchOffset = mean(pitchBuf[0..74])
  rollOffset  = mean(rollBuf[0..74])
  yawRef      = mean(yawBuf[0..74])
  ```

  ### Fase 2a — REST EMG (75 sampel, 5 detik)
  User rileks sepenuhnya.

  ```
  emgBaseline = percentile(restBuf, 0.20)   ← p20, bukan mean
  emgBaselineStd = std(restBuf)
  ```

  > **Kenapa p20?** Menghindari bias ke atas dari micro-contractions yang tidak disengaja
  > selama fase istirahat. p20 merepresentasikan "lantai" sinyal rileks yang stabil.

  ### Fase 2b — MVC EMG (75 sampel, 4 detik)
  User berkontraksi sekuat-kuatnya secara sadar.

  ```
  emgMvcPeak = percentile(mvcBuf, 0.80)    ← p80, bukan mean
  ```

  > **Kenapa p80?** Menghindari bias ke bawah dari frame relaksasi di awal/akhir
  > window kontraksi. p80 merepresentasikan "puncak" kontraksi yang stabil.

  ### Dynamic Range (Audit Point)
  ```
  dynamicRange = emgMvcPeak - emgBaseline
  minRequiredGap = clamp(emgBaseline × 0.10, 10.0, 500.0)
  ```

  Jika `dynamicRange < minRequiredGap` → kalibrasi GAGAL dengan alert `emgContractionTooWeak`.

  ### Validasi checks (berurutan)
  | No | Check | Kondisi gagal |
  |---|---|---|
  | 1 | IMU tilt | `abs(pitchMean) > 360°` atau `abs(rollMean) > 360°` |
  | 2 | EMG noisy | `emgBaselineStd > 300` |
  | 3 | EMG out of range | `emgBaseline < 0` atau `emgBaseline > 4095` |
  | 4 | MVC kurang data | `mvcBuf.length < 75` |
  | 5 | Kontraksi terlalu lemah | `dynamicRange < minRequiredGap` |

  ### Output CalibrationResult
  ```dart
  CalibrationResult {
    pitchOffset,          // offset IMU pitch (°)
    rollOffset,           // offset IMU roll (°)
    yawRef,               // referensi yaw (°)
    emgBaselineMean,      // = p20 rest window (ADC units)
    emgBaselineStd,       // = std rest window
    emgMvcMean,           // = p80 mvc window (ADC units)
    emgDynamicRange,      // = emgMvcMean - emgBaselineMean
  }
  ```

  ---

  ## 4. Signal Quality Index (SQI)

  Dihitung **setiap paket** dari sliding window 100 sampel (5 detik @20Hz).

  ### Rumus
  ```
  SQI = windowStd / windowMean
  ```

  ### Interpretasi
  | SQI | Kondisi elektroda |
  |---|---|
  | < 1.5 | Baik — elektroda menempel |
  | 1.5 – 2.5 | Borderline |
  | > 2.5 | Buruk — elektroda lepas / noise |

  ### Counter logic
  ```
  if SQI > 2.5:  sqiBadCount += 1   (max 25)
  if SQI < 1.5:  sqiBadCount -= 2   (floor 0)
  sqiGood = (sqiBadCount < 20)      // ~1 detik @20Hz
  ```

  ### Efek ketika `sqiGood == false`
  - `activationSmoothed` × 0.92 per paket (decay perlahan)
  - `fatigueDebt` berkurang dengan `decayRate` normal (bukan akumulasi)
  - **Tidak ada update** pada `_dimitrovIndex`, `_rmsRatioEma`, `_fatigueDebt` accumulation

  > **Audit note:** Jika elektroda lepas >1 detik, semua metrik "membeku" pada nilai terakhir
  > atau perlahan turun — tidak ada lonjakan palsu.

  ---

  ## 5. Adaptive Baseline

  Setiap **30 detik**, baseline EMG di-update untuk mengkompensasi drift elektroda
  (keringat, pergeseran).

  ### Algoritma
  ```
  Ambil 600 sampel terakhir (30 detik × 20Hz) → sort ascending
  candidate = sorted[floor(0.10 × (length-1))]   ← p10
  ```

  ### Guard sebelum update
  ```
  Guard 1: |candidate - calBaselineMean| / calBaselineMean ≤ 0.40
            (drift maksimal 40% dari baseline kalibrasi asli)

  Guard 2: candidate < calMvcMean × 0.70
            (harus < 70% MVC — masuk akal sebagai level istirahat)
  ```

  > **Kritis:** `calMvcMean` (p80 MVC dari kalibrasi) **TIDAK PERNAH** diubah oleh adaptive logic.
  > Ini memastikan skala fatigue debt tetap bermakna secara absolut sepanjang sesi.

  ---

  ## 6. Z-Score Normalisasi

  Digunakan untuk status classification lama dan backward compatibility.

  ### Rumus (setelah kalibrasi)
  ```
  baseStd = max(emgBaselineStd, 50.0)   ← floor 50 mencegah pembagian dengan angka kecil

  z = (emgRaw - emgBaselineMean) / baseStd
  z = clamp(z, -10.0, 10.0)
  ```

  ### Rumus (fallback — sebelum kalibrasi)
  ```
  wMean = mean(emgWindow[last 100])
  wStd  = std(emgWindow[last 100])

  z = (emgRaw - wMean) / max(wStd, 50.0)
  z = clamp(z, -10.0, 10.0)
  ```

  ### Interpretasi z-score
  | z | Kondisi |
  |---|---|
  | ≈ 0 | Rileks, sinyal di level baseline |
  | 1.2 – 2.5 | Kontraksi ringan–sedang (`_contractionZThresh`) |
  | ≥ 2.5 | Kontraksi kuat / potensi kelelahan (`_zFatiguedThreshold`) |

  ---

  ## 7. RMS Ratio & Activation Level (0–100%)

  Ini adalah metrik **aktivitas otot saat ini** yang ditampilkan ke user.

  ### Step 1 — Hitung RMS Ratio

  Dari sliding window 100 sampel terakhir:

  ```
  windowMean = mean(emgWindow)
  windowStd  = std(emgWindow)
  signalLevel = windowMean + (windowStd × 0.25)

  rawRatio = signalLevel / max(rmsBaseline, 10.0)
  rawRatio = clamp(rawRatio, 0.0, 10.0)
  ```

  > Koefisien std **0.25** (turun dari 0.5) mencegah inflasi berlebihan saat sinyal noise tinggi.

  EMA smoothing (α = 0.12):
  ```
  rmsRatioEma = (0.12 × rawRatio) + (0.88 × rmsRatioEma_prev)
  ```

  Selama warmup (60 paket pertama = 3 detik):
  ```
  rawRatio = clamp(rawRatio, 0.0, 1.5)   ← hard cap selama warmup
  ```

  ### Step 2 — Map Ratio ke Activation %

  ```
  over = clamp(rmsRatioEma - 1.0, 0.0, 9.0)

  headroom = (emgMvcMean / rmsBaseline) - 1.0
  headroom = max(headroom, 1.0)   ← floor 1.0 (naik dari 0.1 untuk cegah saturasi mudah)

  effort = clamp(over / headroom, 0.0, 1.0)

  shaped = 1.0 - exp(-2.8 × effort)     ← non-linear compression
  instant = shaped × 100.0
  ```

  ### Step 3 — EMA Attack/Release
  ```
  alpha = 0.25  jika instant >= activationSmoothed  (attack cepat)
  alpha = 0.12  jika instant <  activationSmoothed  (release lambat)

  activationSmoothed = alpha × instant + (1 - alpha) × activationSmoothed_prev
  ```

  ### Interpretasi activation level
  | % | Kondisi otot |
  |---|---|
  | 0–10% | Rileks / tidak aktif |
  | 10–30% | Aktivitas ringan (postur pasif) |
  | 30–60% | Kontraksi sedang |
  | 60–100% | Kontraksi kuat (mendekati MVC) |

  ---

  ## 8. Frequency Domain — MNF & MDF

  Dihitung dari sliding window **256 sampel** (12.8 detik @20Hz) menggunakan DFT
  langsung (O(N²), tanpa library FFT eksternal).

  ### DFT — Hitung Power Spectrum
  ```
  Untuk setiap bin k (k = 1 .. N/2):   ← DC (k=0) dibuang

    Re_k = Σ_{t=0}^{N-1}  x(t) × cos(2π·k·t/N)
    Im_k = -Σ_{t=0}^{N-1} x(t) × sin(2π·k·t/N)
    P_k  = Re_k² + Im_k²              ← power (magnitude²)
    f_k  = k × fs / N                 ← frekuensi bin (Hz), fs=20Hz
  ```

  ### Mean Frequency (MNF)
  ```
  MNF = Σ(f_k × P_k) / Σ(P_k)    [Hz]
  ```

  ### Median Frequency (MDF)
  ```
  Cari f_k pertama di mana:
    Σ P_j (j=1..k) >= totalPower / 2
  ```

  ### MNF Baseline Lock
  Selama **15 paket frekuensi valid pertama** (kondisi otot segar), baseline MNF dikunci:

  ```
  mnfBaseline = running_mean(mnf, pertama 15 sampel)
  ```

  Setelah `_mnfBaselineCaptured = true`, baseline tidak diubah lagi.

  ### MNF Drop
  ```
  mnfDrop = clamp((mnfBaseline - mnf_current) / mnfBaseline, 0.0, 1.0)
  ```

  > **Interpretasi:** `mnfDrop = 0.2` berarti MNF turun 20% dari baseline segar —
  > sinyal tanda fatigue secara fisiologis (motor unit firing rate melambat).

  ---

  ## 9. Dimitrov Fatigue Index

  Berdasarkan **Dimitrov et al. (2006)** — kelelahan otot ditandai oleh:
  - **RMS naik** (rekrutmen lebih banyak motor unit untuk mempertahankan output)
  - **MNF turun** (melambatnya firing rate motor unit)

  Keduanya harus terjadi **bersamaan** agar indeks valid.

  ### Rumus
  ```
  rmsBaseline = max(rmsBaseline, 10.0)
  currentRms  = sqrt(mean(emgWindow²))         ← rolling RMS window 100 sampel

  rmsRise  = clamp(currentRms / rmsBaseline, 0.5, 10.0)
  mnfRatio = clamp(mnf_current / mnfBaseline,  0.1,  2.0)

  rawIndex       = clamp(rmsRise / mnfRatio, 0.0, 10.0)
  ```

  ### EMA Smoothing (α = 0.10)
  ```
  dimitrovIndex = 0.10 × rawIndex + 0.90 × dimitrovIndex_prev
  ```

  > α rendah (0.10) karena output FFT sangat noisy — perlu smoothing kuat.

  ### Gate — kapan dimitrovIndex diupdate?
  Update **HANYA** jika semua kondisi terpenuhi:
  1. `isActiveNow == true` (activationLevel ≥ 25%)
  2. `_mnfBaselineCaptured == true` (≥15 sampel frekuensi valid)
  3. `_sqiGood == true` (elektroda menempel)

  Saat rileks atau sinyal buruk → `dimitrovIndex` **hold** pada nilai terakhir (tidak reset, tidak naik).

  ### Normalisasi ke 0–100%
  ```
  dimitrovFatiguePct = clamp((dimitrovIndex - 1.0) / (5.0 - 1.0) × 100, 0, 100)
  ```

  | dimitrovIndex | Interpretasi | %  |
  |---|---|---|
  | 1.0 | Segar (RMS & MNF seimbang) | 0% |
  | 2.0 | Fatigue sedang | 25% |
  | 3.0 | Fatigue signifikan | 50% |
  | 5.0 | Fatigue maksimal | 100% |

  > `_dimitrovMaxIndex = 5.0` (dinaikkan dari 3.0) — membutuhkan RMS 5× baseline DAN
  > MNF turun 50% sebelum display menyentuh 100%. Ini mencegah saturasi prematur.

  ---

  ## 10. Fatigue Debt Accumulator

  `_fatigueDebt` adalah **integrator waktu** (0–1) yang mengakumulasi beban otot
  sepanjang sesi. Ini adalah "tabungan kelelahan" — naik saat bekerja, turun saat istirahat.

  ### fatigueDriver — sinyal effort per paket
  ```
  fatigueDriver = dimitrovFatiguePct / 100.0   ← jika MNF baseline sudah terkunci
  fatigueDriver = activationLevel / 100.0      ← fallback sebelum MNF terkunci

  fatigueDriver = clamp(fatigueDriver, 0.0, 1.0)
  ```

  ### Gate akumulasi
  ```
  isActiveNow = sqiGood AND (emgWarmupCounter >= 60) AND (activationLevel >= 25.0)

  Kondisi akumulasi: sqiGood AND isActiveNow AND fatigueDriver > 0.10
  ```

  > Gate ini mencegah akumulasi dari:
  > - Noise saat diam (sqiGood check)
  > - Gerakan kecil yang bukan kontraksi (activationLevel ≥ 25% check)
  > - Driver sangat kecil dari sisa noise (fatigueDriver > 0.10 check)

  ### Akumulasi (saat kontraksi aktif)
  ```
  load = fatigueDriver ^ 1.2             ← non-linear: effort tinggi lebih mahal
  sustainedBonus = 1.15 jika activeCount >= 35/60 sampel, else 1.0

  fatigueDebt += accumRate × load × sustainedBonus
  fatigueDebt  = clamp(fatigueDebt, 0.0, 1.0)
  ```

  `accumRate = 0.00006` per paket @20Hz.

  ### Kalibrasi waktu akumulasi
  | Tingkat effort | Load (driver^1.2) | Waktu ke debt=1.0 |
  |---|---|---|
  | 100% (max MVC) | 1.00 | ~14 menit |
  | 70% (kerja keras) | 0.63 | ~22 menit |
  | 50% (sedang) | 0.40 | ~35 menit |
  | 30% (ringan) | 0.22 | ~63 menit |

  ### Decay (saat istirahat)
  ```
  recoveryFactor = 1.0   jika sessionDuration ≤ 15 menit
                = 0.70  jika sessionDuration 15–30 menit
                = 0.50  jika sessionDuration > 30 menit

  fatigueDebt -= decayRate × recoveryFactor
  fatigueDebt  = clamp(fatigueDebt, 0.0, 1.0)
  ```

  `decayRate = 0.000015` per paket @20Hz.

  ### Kalibrasi waktu decay
  ```
  Drain penuh (debt=1.0 → 0.0) saat istirahat total:
    Sesi ≤ 15 mnt: 1.0 / (0.000015 × 20 × 1.0) = 3333 detik ≈ 55 menit
    Sesi > 30 mnt: 1.0 / (0.000015 × 20 × 0.5) = 6667 detik ≈ 111 menit
  ```

  > **Desain intent:** Sesi lebih lama → pemulihan lebih lambat, mencerminkan kondisi
  > fisiologis nyata bahwa otot yang sudah lelah butuh lebih lama untuk recover.

  ### Peak tracking
  ```
  if fatigueDebt > fatiguePeakDebt:
      fatiguePeakDebt = fatigueDebt
  ```

  ---

  ## 11. Fatigue Display Value

  `_fatigueDisplay` adalah nilai **yang ditampilkan ke user** (0–100%).
  Ini **berbeda** dari `_fatigueDebt` — dirancang untuk memberikan "memory" visual
  sehingga angka tidak loncat-loncat saat user berhenti bergerak sesaat.

  ### Dua jalur update per paket

  ```
  debtPct  = fatigueDebt × 100.0
  floorPct = fatiguePeakDebt × 0.90 × 100.0   ← floor 90% dari puncak sesi

  if debtPct > fatigueDisplay:
      fatigueDisplay = debtPct                 ← naik: ikuti debt langsung

  else:
      slowDecay = decayRate × 0.10 × 100.0     ← = 0.000015 × 0.10 × 100 = 0.00015/paket
      fatigueDisplay -= slowDecay
      fatigueDisplay = max(fatigueDisplay, floorPct)

  fatigueDisplay = clamp(fatigueDisplay, 0.0, 100.0)
  ```

  ### Kalibrasi visual decay
  ```
  Dari display 100% turun ke 0% via slowDecay:
    100 / (0.00015 × 20) = 33333 detik ≈ 9.3 jam

  Namun floor = 90% × peakDebt, sehingga:
    Setelah 30 menit istirahat dari debt=0.5 → display tidak pernah < 45%
  ```

  ### Tabel perbandingan Debt vs Display
  | Kondisi | fatigueDebt | fatigueDisplay |
  |---|---|---|
  | Awal sesi | 0.0 | 0% |
  | Setelah 20 mnt kerja sedang | ~0.40 | ~40% |
  | Istirahat 5 menit | ~0.35 | ~38% (turun sangat lambat) |
  | Istirahat 30 menit | ~0.20 | ~36% (floor = 90% × 0.40 = 36%) |
  | Lanjut kerja lagi, debt naik ke 0.6 | 0.60 | 60% (naik langsung) |

  > **Audit note:** `fatigueDisplay` adalah nilai yang masuk ke field `fatiguePercent`
  > di output map dan yang ditampilkan di UI. `fatigueDebt` digunakan HANYA untuk
  > state machine dan alerting — tidak langsung ditampilkan.

  ---

  ## 12. Fatigue State Machine (Hysteresis)

  State machine berbasis `_fatigueDebt` dengan hysteresis untuk mencegah
  notifikasi chatter.

  ### State: `fresh`, `warning`, `fatigued`

  ```
  Threshold naik:  upWarn=0.25,     upFatigued=0.50
  Threshold turun: downWarn=0.18,   downFatigued=0.40
  ```

  ### Transisi
  ```
  fresh    → warning  : fatigueDebt >= 0.25
  warning  → fatigued : fatigueDebt >= 0.50
  fatigued → warning  : fatigueDebt < 0.40
  warning  → fresh    : fatigueDebt < 0.18
  fatigued → fresh    : fatigueDebt < 0.18 (lewati warning langsung)
  ```

  ### Waktu transisi (estimasi @50% effort rata-rata)
  ```
  Waktu ke 'warning'  (debt=0.25): ~15 menit kerja sedang
  Waktu ke 'fatigued' (debt=0.50): ~30 menit kerja sedang
  Keluar 'fatigued' (debt<0.40):  ~15 menit istirahat dari peak 0.5
  ```

  ### Adaptive threshold (berdasarkan durasi sesi)
  Threshold tambahan untuk `_calculateMuscleStatus`:
  ```
  sessionDuration ≤ 15 mnt: threshold = 0.25
  sessionDuration 15–30 mnt: threshold = 0.35
  sessionDuration > 30 mnt:  threshold = 0.50
  ```

  ---

  ## 13. Muscle Status Classification

  `_calculateMuscleStatus()` menghasilkan string: `'ideal'`, `'warning'`, `'fatigued'`.
  Digunakan untuk trigger notifikasi & vibration di `AppProvider`.

  ### Logika (berurutan, short-circuit)

  ```dart
  // 1. Warmup guard — jangan classify selama 3 detik pertama
  if (emgWarmupCounter < 60) return 'ideal'

  // 2. Hard fatigue: state machine sudah fatigued, ATAU z kuat + sustained, ATAU debt tinggi + sustained
  sustained = (activeCount >= 35)       // 35/60 sampel dalam window 3 detik = >58% waktu aktif
  zStrong   = (abs(emgZ) >= 2.5)

  if fatigueState == 'fatigued'           return 'fatigued'
  if zStrong AND sustained                return 'fatigued'
  if debt >= adaptiveThreshold AND sustained  return 'fatigued'

  // 3. Warning: state machine warning, ATAU z/debt sedang dengan activation cukup
  if fatigueState == 'warning'            return 'warning'
  if (abs(emgZ) >= 1.2 OR debt >= 0.25) AND activationLevel >= 30.0
                                          return 'warning'

  // 4. Default
  return 'ideal'
  ```

  ### Perbedaan `muscleStatus` vs `fatigueState`
  | | `fatigueState` | `muscleStatus` |
  |---|---|---|
  | Sumber | Hanya dari `_fatigueDebt` | Kombinasi z, debt, activeCount, fatigueState |
  | Fungsi | Tracking akumulasi fatigue | Classification untuk UI + notif |
  | Lebih sensitif? | Tidak — berbasis threshold debt | Ya — reaksi ke z-score kuat juga |

  ---

  ## 14. Output Fields — Emitted Data Map

  Setiap 50ms, `onEmit?.call(map)` dipanggil. Berikut semua field `muscle`:

  | Field | Rumus/Sumber | Satuan | Keterangan |
  |---|---|---|---|
  | `raw` | packet.emgRaw | ADC (0–4095) | Nilai ADC langsung dari ESP32 |
  | `rms_voltage` | rollingRms = sqrt(mean(window²)) | ADC | Rolling RMS 100 sampel |
  | `rms_ratio` | rmsRatioEma | rasio | Signal/baseline ratio (EMA) |
  | `baseline_mean` | _rmsBaseline (adaptive) | ADC | Baseline aktif (mungkin berbeda dari cal) |
  | `baseline_mean_cal` | _calBaselineMean | ADC | Baseline kalibrasi asli (immutable) |
  | `instantActivation` | activationLevel (raw) | % | Sebelum smoothing buffer 50 |
  | `activation_level` | smoothedActivation | % | Rata-rata 50 paket terakhir ← **INI yang ditampilkan** |
  | `fatiguePercent` | _fatigueDisplay | % | **Fatigue kumulatif untuk UI** (monotonic) |
  | `fatigue_debt_pct` | _fatigueDebt × 100 | % | Raw integrator (digunakan alerting) |
  | `fatigue_dimitrov_pct` | dimitrovFatiguePct | % | Snapshot Dimitrov (instantaneous) |
  | `fatigue_display_pct` | _fatigueDisplay | % | Sama dengan fatiguePercent |
  | `dimitrov_index` | _dimitrovIndex | index | Raw Dimitrov index (1.0 = segar) |
  | `mnf` | EmgFrequencyAnalyzer | Hz | Mean Frequency saat ini |
  | `mdf` | EmgFrequencyAnalyzer | Hz | Median Frequency saat ini |
  | `mnf_drop` | (baseline-current)/baseline | 0–1 | Penurunan MNF relatif |
  | `fatigueState` | _fatigueState | string | fresh/warning/fatigued |
  | `status` | _calculateMuscleStatus() | string | ideal/warning/fatigued |
  | `zScore` | _computeEmgZ() | z | Z-score vs baseline kalibrasi |
  | `sqi_good` | _sqiGood | bool | true = elektroda OK |
  | `sqi_value` | windowStd/windowMean | rasio | Noise ratio (< 1.5 = baik) |
  | `fatigueDebt` | _fatigueDebt | 0–1 | Raw debt untuk debug |

  ---

  ## 15. Tabel Konstanta Lengkap

  ### Kalibrasi
  | Konstanta | Nilai | Keterangan |
  |---|---|---|
  | `CAL_IMU_SAMPLE_COUNT` | 75 | Jumlah sampel IMU per fase kalibrasi |
  | `CAL_EMG_SAMPLE_COUNT` | 75 | Jumlah sampel EMG per fase (REST & MVC) |
  | `CAL_EMG_STD_MAX` | 300 | Maks std EMG REST yang diterima (ADC units) |
  | `CAL_EMG_MEAN_MIN` | 0 | Nilai minimum baseline yang valid |
  | `CAL_EMG_MEAN_MAX` | 4095 | Nilai maksimum baseline yang valid (12-bit ADC) |
  | `CAL_MVC_MIN_RATIO` | 0.10 | Minimum gap MVC/baseline = 10% dari baseline |
  | `CAL_MVC_ABS_GAP_MIN` | 10.0 | Minimum gap absolut REST→MVC (ADC units) |
  | `CAL_MVC_ABS_GAP_MAX` | 500.0 | Maksimum gap yang diperhitungkan (cap) |
  | `restPhaseDuration` | 5 detik | Durasi window REST EMG |
  | `mvcPhaseDuration` | 4 detik | Durasi window MVC EMG |
  | `mvcWindowGrace` | 400 ms | Grace period setelah MVC window selesai |

  ### Signal Quality
  | Konstanta | Nilai | Keterangan |
  |---|---|---|
  | `_sqiGoodThreshold` | 1.5 | SQI di bawah ini = elektroda baik |
  | `_sqiBadThreshold` | 2.5 | SQI di atas ini = elektroda bermasalah |
  | `_sqiBadCountThreshold` | 20 sampel (~1 detik) | Konsekutif SQI buruk sebelum freeze |

  ### Sliding Windows
  | Konstanta | Nilai | Keterangan |
  |---|---|---|
  | `_emgWindowSize` | 100 sampel (5 detik) | Window RMS ratio + SQI + rolling RMS |
  | `_emgFreqWindowSize` | 256 sampel (12.8 detik) | Window DFT untuk MNF/MDF |
  | `_activationWindowSize` | 60 sampel (3 detik) | Window deteksi kontraksi aktif |
  | `_bufferSize` | 50 sampel (2.5 detik) | Buffer smoothing activation level |
  | `_adaptiveWindowSize` | 600 sampel (30 detik) | Buffer adaptive baseline |

  ### Activation Level
  | Konstanta | Nilai | Keterangan |
  |---|---|---|
  | `_minRmsBaseline` | 10.0 | Floor baseline (ADC units) |
  | `_minBaselineStd` | 50.0 | Floor std untuk z-score |
  | `_rmsRatioEmaAlpha` | 0.12 | EMA smoothing RMS ratio |
  | Std koefisien | 0.25 | Kontribusi std ke signalLevel |
  | Headroom floor | 1.0 (min) | Minimum headroom normalisasi activation |
  | Shaping exponent | -2.8 | Non-linear: `1 - exp(-2.8 × effort)` |
  | Alpha attack | 0.25 | EMA saat activation naik |
  | Alpha release | 0.12 | EMA saat activation turun |
  | `isActiveNow` threshold | 25% | Minimum activation untuk dianggap "berkontraksi" |

  ### Dimitrov Fatigue Index
  | Konstanta | Nilai | Keterangan |
  |---|---|---|
  | `_dimitrovIndexAlpha` | 0.10 | EMA smoothing Dimitrov index |
  | `_dimitrovMaxIndex` | 5.0 | Index di mana fatigue = 100% |
  | `_mnfBaselineSamples` | 15 | Sampel MNF valid sebelum baseline terkunci |
  | rmsRise clamp | [0.5, 10.0] | Batas ratio RMS/baseline |
  | mnfRatio clamp | [0.1, 2.0] | Batas ratio MNF/baseline |

  ### Fatigue Accumulator
  | Konstanta | Nilai | Real-time meaning |
  |---|---|---|
  | `_accumRate` | 0.00006 / paket | Max effort: debt penuh dalam ~14 menit |
  | `_decayRate` | 0.000015 / paket | Rest: debt penuh terkuras dalam ~55 menit |
  | `_fatigueDisplayFloor` | 0.90 | Display ≥ 90% dari peak debt sesi |
  | Display slowDecay | decayRate × 0.10 | Display terkuras sangat lambat (~9 jam) |
  | Load exponent | 1.2 | Non-linear: effort tinggi lebih mahal |
  | `_fatiguedConsecutiveActiveCount` | 35 / 60 | Sustained bonus threshold |
  | `sustainedBonus` | 1.15 | Bonus akumulasi saat kontraksi sustained |
  | `fatigueDriver` gate | > 0.10 | Minimum driver untuk akumulasi |

  ### Fatigue State Machine
  | Konstanta | Nilai | Keterangan |
  |---|---|---|
  | `upWarn` | 0.25 | Debt threshold masuk 'warning' |
  | `downWarn` | 0.18 | Debt threshold keluar 'warning' |
  | `upFatigued` | 0.50 | Debt threshold masuk 'fatigued' |
  | `downFatigued` | 0.40 | Debt threshold keluar 'fatigued' |
  | `_contractionZThresh` | 1.2 | Z-score minimum untuk 'warning' classification |
  | `_zFatiguedThreshold` | 2.5 | Z-score minimum untuk 'fatigued' classification |

  ### Adaptive Baseline
  | Konstanta | Nilai | Keterangan |
  |---|---|---|
  | `_maxBaselineDriftRatio` | 0.40 | Maksimum drift 40% dari baseline kalibrasi asli |
  | Candidate percentile | p10 | 10th percentile dari window 30 detik |
  | MVC guard | < 70% MVC | Kandidat harus di bawah 70% MVC |
  | `_baselineUpdateInterval` | 30 detik | Interval re-anchor baseline |

  ### Notifikasi & Vibration (AppProvider)
  | Parameter | Bad/Fatigued | Warning |
  |---|---|---|
  | Vibration interval | 30 detik | 5 menit |
  | Notification interval | 2 menit | 5 menit |
  | Sustained confirmation | 10 paket berturut (~0.5 detik) | Langsung |
  | Dialog cooldown | 20 detik (global) | 20 detik (global) |

  ---

  ## 16. Alur Waktu Nyata (Timeline Audit)

  Ini adalah urutan eksekusi **setiap paket** (50 ms) yang bisa digunakan untuk
  verifikasi manual atau debugging log.

  ```
  T=0ms  Paket BLE masuk: "IMU:2.1,-0.5,180.3|EMG:847"
        ↓
  T=0    parse → emgRaw = 847, pitch=2.1, roll=-0.5, yaw=180.3

  STEP 1: Update sliding windows
          emgWindow ← 847         (max 100 items)
          emgFreqWindow ← 847     (max 256 items)

  STEP 2: SQI check
          mean(emgWindow), std(emgWindow)
          sqiValue = std/mean
          sqiGood = (sqiBadCount < 20)

  STEP 3: Adaptive Baseline (jika ≥600 sampel & 30 detik berlalu & sqiGood)
          candidate = p10(adaptiveBuffer)
          guard: drift ≤ 40% & candidate < 70% MVC
          update rmsBaseline jika lolos guard

  STEP 4: Z-Score
          z = (847 - calBaselineMean) / max(calBaselineStd, 50)
          z = clamp(z, -10, 10)

  STEP 5: RMS Ratio → Activation Level
          windowMean, windowStd → signalLevel = mean + 0.25×std
          rawRatio = signalLevel / rmsBaseline
          rmsRatioEma ← EMA(rawRatio, α=0.12)
          effort = (rmsRatioEma - 1.0) / headroom
          shaped = 1 - exp(-2.8 × effort)
          instant = shaped × 100
          activationSmoothed ← EMA(instant, α=attack_or_release)

  STEP 6: DFT 256 pt (jika window ≥32 sampel)
          Hitung P_k untuk k=1..128
          MNF = Σ(f_k × P_k) / Σ(P_k)
          MDF = f_k where Σ(P_j, j≤k) >= totalPower/2
          [Lock mnfBaseline setelah 15 sampel valid]

  STEP 7: Warmup check (60 paket pertama = 3 detik)
          Jika masih warmup → reset fatigueDebt, fatigueDisplay, dimitrovIndex

  STEP 8: SQI freeze check
          Jika !sqiGood → decay activationSmoothed & fatigueDebt, SKIP step 9–11

  STEP 9: isActiveNow gate
          isActiveNow = sqiGood AND warmupDone AND activationLevel >= 25%
          Update activationActiveWindow[60]
          activeCount = count(true in window)

  STEP 10: Dimitrov Index update (hanya jika isActiveNow & mnfBaselineCaptured & sqiGood)
          rmsRise  = rollingRms / rmsBaseline
          mnfRatio = mnf / mnfBaseline
          rawIndex = rmsRise / mnfRatio
          dimitrovIndex ← EMA(rawIndex, α=0.10)
          dimitrovFatiguePct = (dimitrovIndex - 1) / (5 - 1) × 100

  STEP 11: Fatigue Driver
          fatigueDriver = dimitrovFatiguePct/100  (atau activationLevel/100 fallback)

  STEP 12: Fatigue Debt update
          Jika isActiveNow & fatigueDriver > 0.10:
              load = fatigueDriver^1.2 × sustainedBonus(1.15)
              fatigueDebt += accumRate × load     [0.00006/pkt]
          Else:
              fatigueDebt -= decayRate × recoveryFactor    [0.000015/pkt × 0.5-1.0]

  STEP 13: Peak tracking
          fatiguePeakDebt = max(fatiguePeakDebt, fatigueDebt)

  STEP 14: Fatigue Display
          debtPct = fatigueDebt × 100
          floorPct = fatiguePeakDebt × 90%
          Jika debtPct > fatigueDisplay:  fatigueDisplay = debtPct
          Else:                           fatigueDisplay -= 0.00015  (sangat lambat)
          fatigueDisplay = max(fatigueDisplay, floorPct)

  STEP 15: Fatigue State Machine
          upWarn=0.25, downWarn=0.18, upFatigued=0.50, downFatigued=0.40
          Update fatigueState: 'fresh' | 'warning' | 'fatigued'

  STEP 16: IMU Processing
          Complementary filter pitch/roll (α=0.15)
          Hysteresis: rawClass → confirmation gate (30 sampel) → classIndex
          Posture label: 'normal', 'miring ringan/sedang/berat'
          Direction: pitch<0→'depan', pitch>0→'belakang', roll→'kiri'/'kanan'
          Alert timer: deviationDuration → alertLevel 0/1/2/3

  STEP 17: _calculateMuscleStatus()
          Checks: warmup, sustained, zStrong, fatigueState, debt, activationLevel
          Output: 'ideal' | 'warning' | 'fatigued'

  STEP 18: onEmit() → map ke AppProvider → notifyListeners() → UI rebuild
  ```

  ---

  ## 17. Cara Mendapatkan File Export

  Karena history screen mengalami crash, berikut **dua cara alternatif** untuk
  mengakses data tanpa membuka UI history.

  ---

  ### Cara 1 — Ambil Langsung via ADB (Android Debug Bridge)

  Ini cara paling andal tanpa perlu aplikasi berjalan normal.

  #### 1a. Cek lokasi database SQLite
  ```bash
  # Pasang perangkat via USB, aktifkan USB Debugging
  adb shell

  # Cari file database ErgoSense
  find /sdcard -name "ergosense_history.db" 2>/dev/null
  find /sdcard/ErgoSense -type f 2>/dev/null

  # Biasanya ada di salah satu lokasi ini:
  # /sdcard/Android/data/com.ergosense.app/files/ErgoSense/
  # /sdcard/Download/ErgoSense/
  # /data/data/com.ergosense.app/files/ErgoSense/  (butuh root)
  ```

  #### 1b. Salin database ke komputer
  ```bash
  # Keluar dari adb shell dulu (Ctrl+D atau 'exit')

  # Salin semua file ErgoSense ke folder lokal
  adb pull /sdcard/Android/data/com.ergosense.app/files/ErgoSense/ ./ergosense_backup/

  # Atau kalau ada di Download:
  adb pull /sdcard/Download/ErgoSense/ ./ergosense_backup/
  ```

  #### 1c. Buka database dengan DB Browser
  1. Download **DB Browser for SQLite** (gratis): https://sqlitebrowser.org/
  2. Buka file `ergosense_history.db`
  3. Tab `Browse Data` → pilih tabel:
    - `module1_history` — data postur & EMG
    - `module2_history` — data FHP/CVA
    - `module3_history` — data tekanan duduk
    - `notifications_history` — semua notifikasi
  4. Export: `File → Export → Table to CSV`

  #### 1d. Salin CSV yang sudah ada
  ```bash
  # CSV live-append juga tersimpan di folder yang sama
  adb pull /sdcard/Android/data/com.ergosense.app/files/ErgoSense/module1_sensor_<uid>.csv ./
  ```

  ---

  ### Cara 2 — Export via Flutter Dev Tools (saat debug)

  Jika bisa run debug mode:
  ```bash
  flutter run --debug
  ```

  Di VS Code / Android Studio → Open DevTools → Tab **App Files** →
  navigate ke direktori app → download file langsung.

  ---

  ### Cara 3 — Tambahkan Export Button Darurat di HomeScreen

  Tambahkan tombol export langsung di `HomeScreen` agar tidak perlu membuka
  `HistoryScreen`. Ini bypass masalah crash sepenuhnya.

  Di `lib/screens/screens.dart`, dalam `HomeScreen.build()`, tambahkan
  `FloatingActionButton` atau card dengan kode berikut:

  ```dart
  // Di dalam HomeScreen — tambah tombol export darurat
  ElevatedButton.icon(
    onPressed: () async {
      final svc = context.read<AppProvider>().historyExportService;
      final uid = context.read<AppProvider>().uid;
      try {
        final file = await svc.exportModule1HistoryCsv(
          uid: uid,
          period: 'month',
          fileName: 'export_darurat_${DateTime.now().millisecondsSinceEpoch}.csv',
        );
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export berhasil: ${file.path}')),
        );
      } catch (e) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export gagal: $e')),
        );
      }
    },
    icon: const Icon(Icons.download),
    label: const Text('Export Data Darurat'),
  )
  ```

  ---

  ### Cara 4 — Query Manual Langsung ke SQLite

  Setelah database disalin dengan ADB (Cara 1), bisa query langsung:

  ```sql
  -- Data postur & EMG Modul 1
  SELECT
    datetime(timestamp/1000, 'unixepoch', 'localtime') as waktu,
    posture_status, posture_direction, posture_angle,
    muscle_status, muscle_activation_level, muscle_fatigue_level,
    muscle_zscore, mnf, mdf, muscle_mvc_pct
  FROM module1_history
  WHERE uid = 'YOUR_UID_HERE'
  ORDER BY timestamp DESC
  LIMIT 1000;

  -- Notifikasi
  SELECT datetime(created_at/1000, 'unixepoch', 'localtime') as waktu,
        module, title, body, severity
  FROM notifications_history
  WHERE uid = 'YOUR_UID_HERE'
  ORDER BY created_at DESC;
  ```

  ---

  ### Lokasi file CSV live-append (selalu ada selama BLE aktif)

  ```
  Android:
    /sdcard/Android/data/<package>/files/ErgoSense/module1_sensor_<uid>.csv
    /sdcard/Download/ErgoSense/module1_sensor_<uid>.csv

  Log file:
    ergosense_log.txt  (di folder yang sama — berisi path database & migration log)
  ```

  ---

  ## 18. Checklist Audit — Verifikasi Manual

  Gunakan tabel ini untuk memverifikasi setiap komponen pipeline secara sistematis.

  ### A. Verifikasi Kalibrasi

  | Item | Cara cek | Expected |
  |---|---|---|
  | Kalibrasi berhasil | Log: `[Processor] Calibration updated` | Terlihat di debug console |
  | Baseline p20 masuk akal | `emgBaselineMean` di UI (card kalibrasi) | 50–600 ADC units |
  | MVC p80 > baseline | `emgMvcMean > emgBaselineMean` | Selisih minimal 10 ADC |
  | Dynamic range cukup | `gap >= minRequiredGap` | Tidak ada alert "kontraksi lemah" |
  | Std REST normal | `emgBaselineStd < 300` | Tidak ada alert "sinyal noisy" |

  ### B. Verifikasi SQI

  | Item | Field di CSV | Expected |
  |---|---|---|
  | Elektroda terpasang | `sqi_value` (field di debug log) | < 1.5 |
  | Tidak ada freeze palsu | `muscle_status` berubah saat bergerak | Responsif |
  | Freeze saat lepas | Status tetap/decay saat elektroda dilepas | Tidak langsung naik |

  ### C. Verifikasi Activation Level

  | Item | Field di CSV | Expected |
  |---|---|---|
  | Saat diam total | `muscle_activation_level` | 0–5% |
  | Saat kontraksi ringan | `muscle_activation_level` | 20–40% |
  | Saat kontraksi kuat (MVC) | `muscle_activation_level` | 70–100% |
  | Tidak ada lonjakan sesaat | Lihat time-series di chart | Naik bertahap (EMA) |

  ### D. Verifikasi Fatigue Display

  | Item | Field di CSV | Expected |
  |---|---|---|
  | Awal sesi (fresh) | `fatigue_display_pct` | 0% |
  | Setelah 20 mnt kerja sedang | `fatigue_display_pct` | 30–50% |
  | Setelah 5 mnt istirahat | `fatigue_display_pct` | Turun < 2% (hampir tidak berubah) |
  | Tidak bisa balik ke 0 saat istirahat sebentar | `fatigue_display_pct` | Selalu ≥ `90% × peak` |
  | Naik lagi saat kerja ulang | `fatigue_display_pct` | Naik langsung |

  ### E. Verifikasi Dimitrov Index

  | Item | Field di CSV | Expected |
  |---|---|---|
  | Awal sesi | `dimitrov_index` | 1.0 |
  | Saat kontraksi tanpa fatigue | `dimitrov_index` | 1.0–1.5 |
  | Setelah kerja panjang | `dimitrov_index` | > 1.5, MNF turun |
  | Saat diam (tidak update) | `dimitrov_index` | Hold pada nilai terakhir |

  ### F. Verifikasi MNF/MDF

  | Item | Field di CSV | Expected |
  |---|---|---|
  | Nilai MNF segar | `mnf` | 3–8 Hz (pada fs=20Hz, Nyquist=10Hz) |
  | MNF turun saat lelah | `mnf` decreasing trend | Ya, setelah sustained kontraksi |
  | MNF drop % | `mnf_drop` | 0.05–0.30 range normal |

  ---

  ## 19. Diagram Alur Lengkap (Ringkas)

  ```
                      ┌──────────────────────────────────────────────────────┐
                      │                    ESP32 @20Hz                       │
                      │  "IMU:pitch,roll,yaw|EMG:rawADC"                    │
                      └──────────────────┬───────────────────────────────────┘
                                        │ BLE NOTIFY
                                        ▼
                      ┌──────────────────────────────────────────────────────┐
                      │              PostureMonitorProcessor                  │
                      │                                                      │
                      │  SQI ──────────────────────────────► freeze gate     │
                      │                                                      │
                      │  Adaptive Baseline (p10, 30s) ─────► rmsBaseline    │
                      │                                                      │
                      │  Z-Score ──────────────────────────► emgZ           │
                      │                                                      │
                      │  RMS Ratio                                           │
                      │   signalLevel = mean + 0.25×std                     │
                      │   ratio = signalLevel / baseline    ─► EMA(α=0.12)  │
                      │   effort = (ratio-1) / headroom                     │
                      │   shaped = 1 - exp(-2.8 × effort)                  │
                      │   activationLevel (EMA attack/release) ──► 0–100%  │
                      │                                                      │
                      │  DFT 256pt ─► MNF, MDF ────────────► mnfDrop       │
                      │                                                      │
                      │  Dimitrov Index (saat isActive & mnfLocked)         │
                      │   rawIndex = (rms/baseline) / (mnf/mnfBaseline)     │
                      │   ─► EMA(α=0.10) ─► normalize ─────► dimPct 0–100 │
                      │                                                      │
                      │  Fatigue Debt Accumulator                            │
                      │   driver = dimPct/100 (atau activation/100)         │
                      │   +=  accumRate × driver^1.2 × bonus                │
                      │   -=  decayRate × recoveryFactor                    │
                      │   ─────────────────────────────────► debt 0–1       │
                      │                                                      │
                      │  Fatigue Display (monotonic)                         │
                      │   rises = debt×100, falls slowly at 0.1×decayRate  │
                      │   floor = 90% × peakDebt                            │
                      │   ─────────────────────────────────► display 0–100%│
                      │                                                      │
                      │  State Machine (hysteresis)                          │
                      │   up:0.25/0.50  down:0.18/0.40                     │
                      │   ─────────────────────────────────► fresh/warn/fat │
                      │                                                      │
                      │  IMU → Complementary filter → posture class         │
                      │                                                      │
                      └──────────────────┬───────────────────────────────────┘
                                        │ onEmit(map)
                                        ▼
                      ┌──────────────────────────────────────────────────────┐
                      │  AppProvider                                          │
                      │  ├─ module1 data → UI rebuild (notifyListeners)     │
                      │  ├─ _checkModule1Status() → vibration/notification   │
                      │  └─ SQLite save (throttled 2s)                       │
                      └──────────────────────────────────────────────────────┘
  ```

  ---

  ## 20. Referensi

  | Referensi | Detail |
  |---|---|
  | Dimitrov et al. (2006) | "Fatigue during intermittent contractions: changes in neuromuscular function and relationship to performance" — dasar Dimitrov Fatigue Index |
  | File sumber utama | `lib/services/posture_monitor.dart` → class `PostureMonitorProcessor` |
  | Kalibrasi | `lib/services/calibration.dart` → class `CalibrationManager` |
  | Frekuensi domain | `lib/services/emg_frequency_analysis.dart` → class `EmgFrequencyAnalyzer` |
  | Model data | `lib/models/data_models.dart` → class `MuscleData` |
  | Storage/export | `lib/services/history_service.dart` → class `HistoryService` |
  | Notifikasi/alerting | `lib/providers/app_provider.dart` → `_checkModule1Status()` |

  ---

  *Dokumen ini di-generate dari kode sumber aktual. Setiap perubahan konstanta
  di kode harus diperbarui juga di dokumen ini untuk menjaga konsistensi audit.*
