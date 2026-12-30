- The Home's location is set once by an iPhone or iPad and shared through
  iCloud, keyed by the Home id. It stays until "Set Home location to here"
  on an iPhone or iPad. The Mac never uses Core Location, and the Mac
  location entitlement is removed, so a Mac build can open again. Every
  device puts the synced location in snapshots as home_location, and also
  as agent_location for one release.
