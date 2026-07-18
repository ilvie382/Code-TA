# TODO - Time-based Calibration Robustness & UI Sync

- [x] Update `lib/services/calibration.dart`
  - [x] Add explicit time-based phases (REST=4s, MVC=3s)
  - [x] Add phase timing metadata for UI (phase enum, remaining/total ms)
  - [x] Gate EMG samples strictly by active phase time window
  - [x] Harden transition/validation against late or out-of-order packets
- [x] Update `lib/services/posture_monitor.dart`
  - [x] Expose calibration phase/timer metadata from CalibrationManager
- [x] Update `lib/services/esp32_service.dart`
  - [x] Add pass-through getters for calibration phase/timer metadata
- [x] Update `lib/providers/app_provider.dart`
  - [x] Add read-only provider getters for calibration phase/timer metadata
- [x] Update `lib/screens/module1_screen.dart`
  - [x] Replace title-string based phase detection with state-driven phase rendering
  - [x] Show explicit active phase + countdown in calibration UI
  - [x] Improve checklist to reflect completed/active/pending stages
- [ ] Validation
  - [ ] Run static analysis for touched files and fix issues
