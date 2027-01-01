- A device is reported when it changes, not every 5 minutes, and a changed
  reading carries its `previous` value. Each publish also repeats the one
  device reported longest ago, so the home still shows as live. One report per
  device every 5 minutes came to about 7,500 a day, and `relay.primal.net`
  refused them: "rate-limited: too many gift wraps to this recipient today".
