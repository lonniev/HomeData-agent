- Snapshots carry readings again. Every snapshot so far went out with no
  readings and batteries without a level, on the iPad and the Mac alike,
  because only reads that answered within 4 seconds counted and HomeKit
  refuses reads from an app in the background. The agent now turns on
  HomeKit notifications, keeps late answers and notified changes with the
  time each arrived, and publishes a value while it is current. A battery
  none of whose values is current is sent as `null`, and the dashboard
  shows how the last snapshot's reads went, with a note when HomeKit
  refused them because the app was in the background.
