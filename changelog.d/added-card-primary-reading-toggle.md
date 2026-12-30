- Each device card shows the device's primary reading, chosen from its
  primary service out of the readings the last snapshot already has:
  temperature for a thermostat, humidity, On/Off for a light, switch or
  outlet, lock and contact state, and so on, with the battery level only
  when nothing better is current. Values use the locale's units, and a card
  with no current value shows "—" with "Stale" or "Unreachable". A card whose
  accessory has a writable Power State or Active characteristic also gets the
  main On/Off toggle, which switches at once and switches back with a small
  error mark if the accessory refuses or does not answer in time.
