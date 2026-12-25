# ZHR

ZHR helps a caregiver review updates from a paired Apple Watch. The iPhone app groups information into Location, Health, Care and Circle.

## Explore the app

Use sample details during onboarding. Add a reminder, choose a safe zone and inspect the time of the latest watch update. Review a handover before sharing it. It may contain sensitive information.

## How it works

- `AppState.swift` coordinates reminders and alerts.
- `WatchSession.swift` exchanges updates with the companion app.
- `WearDetector.swift` estimates watch use from available signals. A quiet period alone does not establish that the watch is off.
- `ReportBuilder.swift` prepares the care summary.

## Device checks

Use a paired iPhone and Apple Watch for live readings. Check denied permissions, a disconnected watch, an overdue reminder and a confirmed reminder. Simulator tests cannot establish real alert delivery. Do not rely on the app for emergency monitoring.

## Run and test

Open `ZHR.xcodeproj` in Xcode 27.2. Select the **ZHR** scheme and an iPhone simulator. Press Command-R to run. In the Test navigator, run **ZHRTests** for the unit checks.

## Simulator screenshots

<img src="Screens/ZHR-Care.png" width="200" alt="ZHR-Care">
<img src="Screens/ZHR-Circle.png" width="200" alt="ZHR-Circle">
<img src="Screens/ZHR-Overview.png" width="200" alt="ZHR-Overview">
<img src="Screens/ZHR-Permissions.png" width="200" alt="ZHR-Permissions">
<img src="Screens/ZHR.png" width="200" alt="ZHR">
