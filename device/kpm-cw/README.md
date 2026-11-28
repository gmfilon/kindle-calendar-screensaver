# KPM `cw` — Calendar web event listener

This is an **opt-in, background event listener**. Launch `cw` from KPM while the
Kindle is awake and disconnected from USB. KPM returns to the library after the
listener confirms that its LIPC sleep and wake subscriptions are ready. The
listener makes one web request only when sleep begins, and handles each
sleep/wake cycle until stopped. It does not poll or schedule RTC alarms. It must
be started again after a Kindle reboot; it is not registered for automatic boot.

Start it with `;kpm launch cw` once after boot and stop it with `;kpm launch cws`.
You do not need to run a command for each sleep. The `cws` launcher sends `TERM`
only after checking that the saved PID belongs to this KPM package. Its cleanup
stops the shield and restores Blanket's stock renderer if a calendar cycle is
active. Do not force-kill it; an interrupted run leaves a recovery marker for the
next `cw` launch.

## Pi address

Copy `pi-host.example` to the Kindle as
`/mnt/us/kindle-calendar-web/pi-host` and replace the example with the Raspberry
Pi's stable LAN hostname or IPv4 address, on one line. The service port is 8080.
The endpoint used by the listener is:

```text
http://<pi-host>:8080/api/screensaver.png
```

The listener uses only this LAN address. If the host file is missing or invalid,
or required commands are unavailable, it refuses to start.

## Behavior

For every `goingToScreenSaver` event, the listener waits briefly for powerd to
publish its sleep-screen state, then makes one bounded HTTP request. A `204`
response means the web toggle is off; the normal Kindle screensaver remains
loaded. A network error, timeout, unexpected status, wrong content type, or
invalid PNG also leaves the normal screensaver untouched. Only a validated
`200 image/png` allows the listener to temporarily pause Blanket's `screensaver`
module and show the image. On `outOfScreenSaver`, it stops the shield, restores
the stock renderer and redraws the Kindle UI.

The service image must be the native **1272×1696** PNG, exported from the
landscape design with the physical power button at the left. The listener does
not use a cached image. Turning the web toggle off while the Kindle is already
asleep takes effect when it wakes and the next sleep event is handled.

Before first use, the KPM `cw` package directory also needs the upstream
`screensaver_shield` executable and its license file from the pinned Custom
Screensaver v0.6.0 release. The listener checks the known binary hash and
dependencies. The repository does not redistribute that binary.

The target Kindle's `curl`/LIPC monitor timing, ability to suspend while this
listener blocks, Wi-Fi availability at sleep entry, battery impact, long sleep,
PIN/unlock races, and interruption recovery have **not** been validated for this
integration. Require supervised hardware validation before use. The listener is
not installed or started by this repository.

Logs append to `/mnt/us/kindle-calendar-check/calendar-web.log`. Downloads and
event FIFOs are temporary and removed on normal exit.
