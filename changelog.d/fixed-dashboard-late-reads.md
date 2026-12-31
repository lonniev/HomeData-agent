- The app's dashboard shows readings as soon as HomeKit delivers them. On the
  Mac, HomeKit answers reads about 10 seconds after they are asked, past the
  4-second read deadline, so the first snapshot after a launch had no readings
  and every reachable device showed "Stale" until the next publish. A read now
  keeps running past the deadline in its own task, so its late answer is always
  recorded, and a late answer or a notified change updates the device cards
  right away. The read deadline is unchanged, and nothing waits longer.
