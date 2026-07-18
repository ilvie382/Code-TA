# ErgoSense ESP32 - Dokumentasi Firmware

Ini adalah dokumentasi lengkap untuk modul *firmware* Arduino ESP32 yang terhubung dengan aplikasi ErgoSense. Modul ini bertanggung jawab untuk membaca data dari sensor postur (BNO055) dan sensor aktivitas otot (EMG), kemudian mengirimkannya melalui Bluetooth Low Energy (BLE) ke ponsel Android.

## Prasyarat & Library

Pastikan Arduino IDE Anda sudah dikonfigurasi untuk board **ESP32 Dev Module**. Anda perlu menginstal *library* berikut melalui **Library Manager** di Arduino IDE:
1. `Adafruit BNO055` (dan dependensinya: `Adafruit Unified Sensor`, `Adafruit BusIO`).
2. ESP32 BLE Arduino (biasanya sudah terinstal bawaan dari *board package* ESP32).

## Diagram Pin / Wiring

Berikut adalah skema pemasangan kabel dari sensor ke ESP32:

### 1. Sensor IMU (BNO055)
BNO055 menggunakan komunikasi I2C.
- **VCC** → 3.3V ESP32
- **GND** → GND ESP32
- **SDA** → Pin 21 ESP32 (Default I2C SDA)
- **SCL** → Pin 22 ESP32 (Default I2C SCL)

### 2. Sensor Otot (EMG Analog)
Sensor EMG analog (misal MyoWare atau sensor analog biasa) dicolok ke pin ADC.
- **VCC** → 3.3V (atau sesuai spesifikasi modul)
- **GND** → GND ESP32
- **SIG / OUT** → Pin 34 ESP32 (Hanya bisa digunakan sebagai input ADC)

### 3. Motor Vibrator (Getar)
*(Jika diimplementasikan)*
- **SIG / IN** → Pin 32 ESP32
- **GND** → GND ESP32

## Cara Flash Program ke ESP32

1. Buka file `main.ino` yang berada di dalam folder `program arduino/main.ino/main/`.
2. Pastikan Board yang terpilih di menu *Tools > Board* adalah **ESP32 Dev Module**.
3. Hubungkan ESP32 ke laptop menggunakan kabel USB (pastikan kabelnya bisa *transfer data*).
4. Pilih port COM yang sesuai (misal COM3, COM4).
5. Tekan tombol **Upload** (Tanda panah ke kanan).
6. Buka **Serial Monitor** dan ubah *Baud Rate* menjadi `115200`. Jika muncul pesan "BLE Started", artinya ESP32 sudah menyala dan berhasil menunggu koneksi.

## Format Data (Protokol BLE)

Aplikasi Android (ErgoSense) akan menerima notifikasi BLE setiap 50 ms (~20Hz). Format *string* yang dikirimkan oleh ESP32 adalah:
```text
IMU:<pitch>,<roll>,<yaw>|EMG:<raw_adc>\n
```
Contoh:
`IMU:12.34,-1.20,89.50|EMG:512.0\n`

**Catatan Penting:** 
- Sensor EMG menggunakan resolusi ADC 12-bit (range `0 - 4095`). Nilai diam/tengah (baseline) biasanya disekitar `512` - `1024` tergantung dari gain modul sensor.
- Pastikan sensor dipasang dengan baik di tubuh agar data tidak *noisy* atau menghasilkan nilai yang statis.

## Troublehsooting

- **"Di aplikasi Android indikatornya 0.0"**: Jika aplikasi menerima nilai `0.0°` (nol mutlak), ada kemungkinan sensor BNO055 belum terdeteksi I2C-nya (cek kabel SDA/SCL) sehingga modul gagal *boot* secara penuh. Cek Serial Monitor di Arduino, jika ada tulisan "IMU ERROR", cabut dan pasang ulang kabel sensornya.
- **"Tidak bisa connect Bluetooth"**: Aplikasi kini sudah disesuaikan agar membaca UUID yang persis dengan yang ada di `main.ino`. Nyalakan BLE di HP, namun **jangan disambungkan melalui Settings HP**, langsung saja tekan tombol Bluetooth di dalam aplikasi untuk memindai ESP32.
