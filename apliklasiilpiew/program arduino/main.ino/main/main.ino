#include <BLE2902.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLEUtils.h>

#include "emg.h"
#include "imu.h"
#include "vibration.h"

// ============================
// BLE UUID
// ============================

#define SERVICE_UUID "12345678-1234-1234-1234-1234567890ab"
#define CHARACTERISTIC_TX "abcd1234-5678-1234-5678-abcdef123456"
#define CHARACTERISTIC_RX "dcba4321-8765-4321-8765-fedcba654321"

// ============================
// Global Variable
// ============================

BLECharacteristic *txCharacteristic;
bool deviceConnected = false;

// Calibration state flags
bool calibrationInProgress = false;
bool emgCalStarted = false;
bool imuCaptureDone = false;
bool calOkSent = false;

// ============================
// Function Prototype
// ============================

void handleMobileCommand(const String &cmd);

// ============================
// BLE Server Callback
// ============================

class MyServerCallbacks : public BLEServerCallbacks {

  void onConnect(BLEServer *pServer) {
    deviceConnected = true;
    resetIMUCalibrationStatus();
    
    // Reset calibration flags on new connection
    calibrationInProgress = false;
    emgCalStarted = false;
    imuCaptureDone = false;
    calOkSent = false;
    
    Serial.println("Device Connected");
  }

  void onDisconnect(BLEServer *pServer) {
    deviceConnected = false;
    Serial.println("Device Disconnected");

    BLEDevice::startAdvertising();
  }
};

// ============================
// RX Callback
// ============================

class RxCallbacks : public BLECharacteristicCallbacks {

  void onWrite(BLECharacteristic *pCharacteristic) {

    String rx = pCharacteristic->getValue();

    if (rx.length() > 0) {

      rx.trim();

      Serial.print("Received Command: ");
      Serial.println(rx);

      handleMobileCommand(rx);
    }
  }
};

// ============================
// Setup
// ============================

void setup() {

  Serial.begin(115200);

  // Init sensors
  initIMU();
  initEMG();
  initVibration();

  // BLE Init
  BLEDevice::init("ESP32_Posture");

  BLEServer *pServer = BLEDevice::createServer();
  pServer->setCallbacks(new MyServerCallbacks());

  // Create Service
  BLEService *pService = pServer->createService(SERVICE_UUID);

  // TX Characteristic
  txCharacteristic = pService->createCharacteristic(
      CHARACTERISTIC_TX, BLECharacteristic::PROPERTY_NOTIFY);

  txCharacteristic->addDescriptor(new BLE2902());

  // RX Characteristic
  BLECharacteristic *rxCharacteristic = pService->createCharacteristic(
      CHARACTERISTIC_RX, BLECharacteristic::PROPERTY_WRITE);

  rxCharacteristic->setCallbacks(new RxCallbacks());

  // Start Service
  pService->start();

  // Advertising
  BLEAdvertising *pAdvertising = BLEDevice::getAdvertising();
  pAdvertising->start();

  Serial.println("BLE Started");
}

// ============================
// Loop
// ============================

void loop() {

  static unsigned long lastSend = 0;

  // Update IMU/EMG as fast as module allows
  updateIMU();
  updateEMG();
  updateVibration();

  // During calibration: stream CAL samples and then CAL:OK
  if (deviceConnected) {

    // Reset dan tahan semua flag saat fase IMU capture berlangsung
    if (isIMUCalibrating()) {
      calibrationInProgress = true;
      emgCalStarted = false;
      imuCaptureDone = false;
      calOkSent = false;
    }

    // Hanya jalankan logika kalibrasi jika sesi kalibrasi memang sedang
    // berjalan
    if (calibrationInProgress) {

      // FIX: Auto-start EMG hanya jika IMU capture sudah selesai DAN dalam sesi
      // kalibrasi aktif
      if (!emgCalStarted) {
        if (!isIMUCalibrating() && !imuCaptureDone) {
          imuCaptureDone = true;
          Serial.println("[LOOP] IMU capture done, starting EMG calibration");
        }

        if (imuCaptureDone) {
          startEMGCalibration();
          emgCalStarted = true;
          imuCaptureDone = false;
        }
      }

      // Stream IMU and EMG calibration samples with pacing (non-blocking)
      static unsigned long lastCalNotify = 0;
      if (millis() - lastCalNotify > 25) {
        bool sentPacket = false;

        if (isIMUCalibrating()) {
          IMUData imu = getIMUData();
          char buf[64];
          snprintf(buf, sizeof(buf), "CAL:IMU:%.2f,%.2f,%.2f\n", imu.pitch, imu.roll, imu.yaw);
          txCharacteristic->setValue(buf);
          txCharacteristic->notify();
          sentPacket = true;
        } else if (isEMGCalibrating()) {
          EMGData emg = getEMGData();
          // Send RMS (smoothed envelope) instead of raw ADC.
          // emg.raw alternates between 0 and real values at 1kHz; sending
          // it at 40Hz over BLE means ~50% of packets are 0.0, which makes
          // the REST std blow up and fails the CAL_EMG_STD_MAX check.
          // RMS is the 100ms sliding-window envelope — stable and meaningful.
          char buf[32];
          snprintf(buf, sizeof(buf), "CAL:EMG:%.1f\n", emg.rms);
          txCharacteristic->setValue(buf);
          txCharacteristic->notify();
          sentPacket = true;
        }

        if (sentPacket) {
          lastCalNotify = millis();
        } 
      }
    }
  }

  // Normal streaming: send IMU+EMG packets every 50 ms
  if (deviceConnected && millis() - lastSend > 50) {

    lastSend = millis();

    // Do not stream NORMAL while calibration is running.
    // Additionally, ensure IMU offset buffer is ready (150 samples
    // drained/applied).
    if (isIMUCalibrating() || isEMGCalibrating() || calibrationInProgress)
      return;
    if (!isIMUOffsetReady())
      return; // prevent sending packets before pitch/roll offsets are computed

    // Only block the normal stream while calibration is still active.
    // The current firmware does not drain CAL IMU samples over BLE, so this
    // check would otherwise prevent any normal posture packets from being sent
    // after CAL:OK arrives.
    if (calibrationInProgress && imuCalibrationReadyToSend())
      return;

    IMUData imu = getIMUData();

    EMGData emg = getEMGData();

    if (!imu.valid || !emg.valid)
      return;

    // Protocol must match Android Esp32Packet.parse():
    //   IMU:pitch,roll,yaw|EMG:rms,activityPercent\n
    // Send emg.rms (100ms sliding-window envelope) so the Flutter processor
    // can compare directly against the RMS-based calibration baseline.
    char buf[128];
    snprintf(buf, sizeof(buf), "IMU:%.2f,%.2f,%.2f|EMG:%.1f,%.1f\n", imu.pitch,
             imu.roll, imu.yaw, emg.rms, getEMGActivityPercent());

    txCharacteristic->setValue(buf);
    txCharacteristic->notify();

    Serial.print("TX: ");
    Serial.print(buf);
  }
}

// ============================
// Handle Command From Mobile
// ============================

void handleMobileCommand(const String &cmd) {

  // Calibration triggers (implemented on Arduino)
  if (cmd == "CAL:START") {
    Serial.println("Command: CAL:START");

    // Reset flags
    calibrationInProgress = true;
    emgCalStarted = false;
    imuCaptureDone = false;
    calOkSent = false;

    // Reset & start IMU calibration window
    startIMUCalibration();

    // Small delay so Android BLE stack has time to process the command write
    // before we start streaming CAL:IMU packets. Without this, the first few
    // CAL:IMU packets can arrive before Android processes CAL:READY, causing
    // the "stuck in waitingEsp32" / IMU-not-ready issue.
    delay(100);

    // Let phone start collecting
    txCharacteristic->setValue("CAL:READY\n");
    txCharacteristic->notify();

    // Extra delay after READY so Flutter transitions state before packets arrive.
    delay(100);
  }

  else if (cmd == "CAL:RETRY") {
    Serial.println("Command: CAL:RETRY");

    // Reset flags
    calibrationInProgress = true;
    emgCalStarted = false;
    imuCaptureDone = false;
    calOkSent = false;

    startIMUCalibration();

    delay(100);

    txCharacteristic->setValue("CAL:READY\n");
    txCharacteristic->notify();

    delay(100);
  }

  else if (cmd == "CAL:MAX") {
    Serial.println("Command: CAL:MAX");
    startEMGCalibrationMax();
  }

  else if (cmd == "CAL:OK") {
    // Phone acknowledges; Arduino can ignore.
    Serial.println("Command: CAL:OK");
    calibrationInProgress = false;
  }

  else if (cmd == "CAL:IMU" || cmd == "CAL:EMG") {
    // Commands are deprecated in this new design; Arduino drives phases.
    Serial.println("Command: CAL:IMU/EMG (deprecated)");
  }

  else if (cmd == "NORMAL") {
    Serial.println("Command: NORMAL");
    txCharacteristic->setValue("STATUS:NORMAL\n");
    txCharacteristic->notify();
  }

  else if (cmd == "WARNING") {
    Serial.println("Command: WARNING");
    txCharacteristic->setValue("STATUS:WARNING\n");
    txCharacteristic->notify();
  }

  else if (cmd == "VIBRATE_ON") {
    Serial.println("Command: VIBRATE_ON");
    // Trigger default pattern: 500ms on, 200ms pause, 3 repeats
    VibCommand defaultVib = {500, 200, 3, true};
    triggerVibration(defaultVib);
    txCharacteristic->setValue("VIBRATION:ON\n");
    txCharacteristic->notify();
  }

  else if (cmd == "VIBRATE_OFF") {
    Serial.println("Command: VIBRATE_OFF");
    stopVibration();
    txCharacteristic->setValue("VIBRATION:OFF\n");
    txCharacteristic->notify();
  }

  else if (cmd.startsWith("VIB:")) {
    Serial.print("Command Pattern: ");
    Serial.println(cmd);
    VibCommand customVib = parseVibCommand(cmd);
    if (customVib.valid) {
      triggerVibration(customVib);
      txCharacteristic->setValue("VIBRATION:PATTERN_OK\n");
    } else {
      txCharacteristic->setValue("VIBRATION:PATTERN_ERROR\n");
    }
    txCharacteristic->notify();
  }

  else {
    Serial.print("Unknown Command: ");
    Serial.println(cmd);
    txCharacteristic->setValue("STATUS:UNKNOWN_COMMAND\n");
    txCharacteristic->notify();
  }
}
