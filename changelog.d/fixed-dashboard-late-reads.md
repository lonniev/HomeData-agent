- Each device's report goes out as soon as that device has answered. The
  read deadline is 10 seconds instead of 4, because on the Mac HomeKit
  answers reads about 10 seconds after they are asked, so with 4 seconds
  nearly every read was late and the first cycle after a launch had no
  readings. All reads start at once; a device is ready when all of its reads
  have finished, or at 10 seconds with whatever answered, and its Device
  Report is then published on its own, concurrently with the other devices'
  reports. A device none of whose values is current is not reported that
  cycle. Each read keeps running past the deadline in its own task, so a
  late answer is still recorded, and a late answer or a notified change
  updates the app's device cards right away. Nothing waits longer than the
  10-second deadline.
