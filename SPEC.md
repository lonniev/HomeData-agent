# HomeData event spec

`draft` `v1`

How the HomeData agent publishes Apple Home snapshots to Nostr, and how a
reader asks for a fresh one. This spec belongs to the publisher; readers
(HomeData-mcp, a FolioSteward peer, any Nostr client) implement it from here.

The agent is monitor-only. It publishes whatever HomeKit makes readable and
never writes to a device. The app's local On/Off and
Identify controls, for confirming which physical device is which, are not
part of this protocol and publish nothing. It does not filter by sensor type; the homeowner can
only leave out whole devices or rooms. Who may read is decided only by the
reader allowlist.

## Keys

The agent has its own Nostr key. It is generated on first launch, kept in the
device's Keychain, and never leaves the device. Its npub is shown in the app
for copying into readers. A home is a HomeKit home, not an app install.
Each agent install reads one, the first one HomeKit lists. Several devices
(a Mac and an iPad, for example) can run the agent for the same home, but
only one of them publishes it at a time (see One publisher per Home). Each
snapshot names that home in `home` (below), and agents on one Apple ID
give it the same `home.id` (see Home id).

The **reader allowlist** is a list of npubs kept in the app. A reader is any
key on it, for example HomeData-mcp's operator npub or a person's own npub.
Removing a reader stops future snapshots to it. Snapshots it already holds
stay readable until they expire (see below).

The **owners** are the patron npubs who own the home, also kept in the app,
at least one. Every snapshot names them (`owners`, below), so a reader that
serves snapshots to others knows whom this home belongs to. An owner need not
be a reader, and a reader need not be an owner.

The owners, the readers and the publish interval sync through iCloud
key-value storage to the patron's other devices running the app on the same
Apple ID: set on one device, edit on any. The last write to each setting
wins, so a removal on one device sticks on all of them. The agent key never
syncs: each device keeps its own agent identity.

## Event kinds

| Kind | Name | Where it appears |
|---|---|---|
| `0` | Profile (NIP-01) | public, the agent's name and NIP-05 |
| `10002` | Relay list (NIP-65) | public, the agent's relays |
| `1059` | Gift wrap ([NIP-59](https://github.com/nostr-protocol/nips/blob/master/59.md)) | snapshots and wakes, wrapped |
| `13` | Seal (NIP-59) | inside a gift wrap |
| `4360` | HomeData snapshot | rumor inside a seal, agent → reader |
| `4361` | HomeData wake | rumor inside a seal, reader → agent |

4360 and 4361 are in the regular range (1000–9999) and are not in the
[registry of kinds](https://github.com/nostr-protocol/registry-of-kinds) as
of 2026-12-28. Both are regular, not replaceable: each snapshot is a record
of one moment, and history is the unexpired wraps on the relays. They never appear on a relay
in the clear, so relays see snapshots and wakes only as kind 1059.

## Encryption

Every event follows NIP-59, except that no timestamp is tweaked: the rumor,
the seal and the gift wrap all carry the real time they were made.

1. Build the **rumor**: an unsigned event (kind 4360 or 4361) with
   `pubkey` set to the author and `id` computed as in NIP-01.
2. **Seal** it: kind 13, signed by the author, `content` = the rumor
   encrypted with [NIP-44](https://github.com/nostr-protocol/nips/blob/master/44.md) v2
   from the author to the recipient, `tags` empty.
3. **Gift-wrap** the seal: kind 1059, signed by a fresh random key,
   `content` = the seal NIP-44-encrypted to the recipient.

The agent wraps each snapshot once per allowlisted reader. A reader accepts
a rumor only when the seal's signature verifies and the seal's `pubkey`
equals the rumor's `pubkey` and the agent npub it was given.

### Gift-wrap tags

| Tag | Value |
|---|---|
| `p` | the recipient's hex pubkey |
| `expiration` | [NIP-40](https://github.com/nostr-protocol/nips/blob/master/40.md): snapshot time + 5 days; wake time + 60 seconds |

NIP-59 suggests backdating a wrap's `created_at` to hide when it was sent.
HomeData does not: a snapshot every few minutes already says when the agent
is running, so backdating would hide nothing and would only make readers look
two days further back. A wrap's `created_at` is when it was made, and readers
filter with `since` exactly as far back as they need.

## Relays

The agent publishes to a relay set configured in the app, and publishes that
set as its [NIP-65](https://github.com/nostr-protocol/nips/blob/master/65.md)
kind 10002 list, so a reader can find the relays from the agent's npub alone.

The agent also publishes its public profile, a [NIP-01](https://github.com/nostr-protocol/nips/blob/master/01.md)
kind 0 with `name` "HomeData agent", a short `about`, and `nip05` when the
owner set the agent's NIP-05 in the app. It goes out at startup and when that
setting or the relays change, never on a publish tick. Kind 0 and kind 10002
are the only events the agent publishes in the clear.
Readers send wakes to the same relays.

| Who | Filter |
|---|---|
| reader | `{"kinds": [1059], "#p": ["<reader pubkey>"]}` |
| agent | `{"kinds": [1059], "#p": ["<agent pubkey>"]}` |

## Snapshot (kind 4360)

The agent publishes a full snapshot every 5 minutes (configurable in the
app) and once for each wake. A snapshot is the whole home, not a delta, so
any one snapshot stands alone.

### Rumor tags

| Tag | Value |
|---|---|
| `v` | spec major version, `"1"` |
| `part` | `["part", "<n>", "<of>"]`, 1-based |
| `wake` | optional, repeated: the id of each wake rumor this snapshot answers |

NIP-44 caps a plaintext at 65,535 bytes. When a home's snapshot will not fit
in one wrap, the agent splits `devices` across parts that share one
`snapshot_id` and `taken_at`. Each part is valid on its own.

### Content

`content` is JSON. It extends FieldData's vendor-neutral reading
(`fielddata_mcp/readings.py`) with the device facts HomeKit adds.
Times are ISO-8601 UTC with a `Z`. Readers ignore fields they do not know.

| Field | Type | Meaning |
|---|---|---|
| `v` | int | spec major version (`1`) |
| `snapshot_id` | uuid4 | one per snapshot, shared by its parts |
| `taken_at` | time | when the agent assembled the snapshot |
| `home` | object | `{id, name}` for the HomeKit home this snapshot is about. `id` is the HomeData home id (see Home id), an opaque UUID string: readers compare it exactly and never parse it. `name` is `HMHome.name` |
| `owners` | array of hex pubkeys | the home's owners, at least one (see Keys) |
| `readers` | array of hex pubkeys | the reader allowlist (see Keys), the same on every device of the Apple ID. A reader that serves snapshots to others may also serve them to these |
| `agent` | object | `version` (app version), `platform` (`macCatalyst` or `iPadOS`) |
| `home_location` | object, optional | where the Home is, when the owner shares it (see Home location). Absent when not shared |
| `agent_location` | object, optional | the same value as `home_location`, kept for one release so readers that still look for this name keep working. Absent when not shared |
| `devices` | array | one entry per HomeKit accessory the homeowner included, below |

Older snapshots may carry `home` as a string (the name only). Readers
accept both forms and treat a string as `{"id": null, "name": <the string>}`.

The snapshot carries only devices the homeowner included; excluded devices and devices in excluded rooms are left out entirely.

A **device**:

| Field | Type | Meaning |
|---|---|---|
| `device_id` | uuid5 | stable id, below |
| `accessory` | string | `HMAccessory.name` |
| `room` | string | `HMAccessory.room.name` |
| `manufacturer`, `model` | string \| null | from the accessory |
| `category` | string | `HMAccessoryCategory.categoryType` (a HAP UUID) |
| `reachable` | bool | `HMAccessory.isReachable`; `false` when none of its reads answered (see Reads) |
| `battery` | object \| null | from the Battery service: `level` (% \| null), `low` (bool), `charging` (bool \| null); `null` when there is none or none of its values is current |
| `readings` | array | every readable characteristic of every other service, below |

A **reading** is one readable HomeKit characteristic, handled generically:
the agent keeps no table of characteristic types, so a new sensor type
appears without an app update.

| Field | Type | Meaning |
|---|---|---|
| `service` | string | the service's name |
| `service_type` | string | `HMService.serviceType` (HAP UUID) |
| `characteristic_type` | string | `HMCharacteristic.characteristicType` (HAP UUID); readers map it to a meaning |
| `name` | string | `localizedDescription`, for people only; never a key |
| `value` | number \| bool \| string \| null | the value HomeKit gave in this snapshot's reads; discrete states (contact, occupancy, lock state…) are their HAP integer |
| `format` | string | `HMCharacteristicMetadata.format` (`bool`, `uint8`, `float`, `string`…) |
| `unit` | string \| null | from the metadata: `°C`, `°F`, `%`, `deg`, `lx`, `s`, `µg/m³`, `ppm`; `null` when unitless |
| `observed_at` | time | when this value arrived from HomeKit: a read's answer or a notified change (see Reads) |

The Accessory Information service becomes the device's own fields (its
serial number is not published), and the Battery service becomes `battery`.
Write-only characteristics have no value and are not readings.

### Home location

`home_location` says where the Home is. It exists only inside the
encrypted rumor, never in a tag or any other clear-text event. For one
release the same object is also written as `agent_location`, so a reader
that still looks for that name keeps working. An owner sets the precision
in the app (synced through iCloud with the other settings):

| Precision | What is sent |
|---|---|
| Off | no `home_location` and no `agent_location` |
| City or region (default) | `lat`/`lon` rounded to 0.1 degrees (about 11 km), `precision: "city"` |
| Exact | `lat`/`lon` as captured (within about 100 m), to 5 decimals, `precision: "exact"` |

| Field | Type | Meaning |
|---|---|---|
| `lat`, `lon` | number | WGS-84 degrees, rounded as above |
| `precision` | string | `city` or `exact` |
| `place` | string \| null | "Town, Region" from reverse geocoding, else the country; `null` when unknown |
| `at` | time | when the Home location was captured |

The Home location is stored in iCloud key-value storage under
`homeLocation.<home id>` as `{lat, lon, precision, place, at, from_device}`.
`from_device` is the name of the iPhone or iPad that set it. An iPhone or
iPad captures it with Core Location, when-in-use, and only while no Home
location is set yet. After that it stays until someone taps
"Set Home location to here" on an iPhone or iPad. It is not tracked
continuously. The Mac never uses Core Location and never carries the
`com.apple.security.personal-information.location` entitlement. Every
device, the Mac included, puts the synced value into its snapshots.
Settings on every device shows the current Home location and the device
that set it. Without a stored location, snapshots carry no location.
A reader that serves snapshots to others shows the location only to the
home's owners and readers, like everything else in the snapshot. Readers
that do not know the field ignore it.

### Reads

Flaky and unreachable accessories are common in homes, so nothing waits on
one. For each snapshot the agent reads every readable characteristic of
every accessory at once and waits at most 4 seconds. The publish timer and
wake answers therefore never wait longer than that on HomeKit.

Reads alone are not enough. HomeKit refuses reads from an app in the
background (`HMError` 80), and sleepy battery sensors often miss the
deadline, so snapshots built only from on-time answers went out with no
readings at all. The agent therefore also asks HomeKit to notify every
characteristic that can notify, and records when each value arrives, from
an on-time read, a late read or a notified change. Notifications keep
arriving in the background once turned on.

- A characteristic is published when its value arrived within the last 15
  minutes, or at any time while HomeKit notifies its changes (the value it
  last sent is then still its value). `observed_at` is always when that
  value arrived, never the snapshot's time.
- Anything else is left out of `readings`: a value HomeKit never delivered,
  or one that arrived longer ago with nothing keeping it current.
- `battery` is `null` when none of the Battery service's values is current.
- An accessory none of whose values is current goes out with
  `reachable: false`, `battery: null` and no readings.
- The app shows how the last snapshot's reads went (answered, refused by
  HomeKit error code, late, values published) so a homeowner can see why a
  reading is missing.

### Home id

`HMHome.uniqueIdentifier` cannot name a Home across devices: HomeKit gives
every object a different `uniqueIdentifier` on each device, for privacy, and
it is not synced. So the agent mints its own id:

1. The first agent to see a Home mints a uuid4 and shares it through iCloud
   key-value storage, keyed by the Home's name. Apple Home syncs a Home's
   name to every device of the Apple ID, so every agent there finds the
   same key.
2. Every other agent on that Apple ID adopts the shared id for the name.
   Names match regardless of case, surrounding or repeated whitespace, and
   apostrophe style (a curly ’ and a straight ' are the same), so one Home
   whose name is spelled slightly differently on two devices still gets one
   id. Each spelling stays in iCloud under the name as that device saw it,
   and every spelling carries the same id.
3. If two agents mint for the same name before they hear of each other, the
   lexicographically smallest id wins, and both settle on it. The same rule
   settles two ids minted under different spellings of one name. A location
   or publisher choice stored under an id that loses moves to the winning id.
4. Each agent also remembers, on its own device, which id it gave each
   `HMHome.uniqueIdentifier`, so renaming a Home keeps its id.

The id is shared only among devices on one Apple ID. A household member
who publishes the same Home from another Apple ID gets a different id.

### One publisher per Home

One agent publishes each Home; the patron's other devices running the app
stand by. A standing-by agent still reads HomeKit for its own dashboard, but
opens no relay connection, publishes nothing and answers no wakes. iPadOS
and iOS suspend the app when it leaves the screen, so an always-on Mac is
the natural publisher.

The devices agree on the publisher through the same iCloud key-value
storage as the synced settings:

1. Each install mints a device id (a uuid4, kept on the device, never the
   agent npub) and announces itself under `agentDevice.<device id>`: its
   id, name, kind (`mac`, `iPad` or `iPhone`), the home ids it sees and
   when it last announced. It announces at launch and every publish
   interval. Each device writes only its own key, so announcements never
   overwrite each other.
2. The patron may choose the publisher of a Home on any device. The choice
   is stored under `publisher.<home id>` as `{deviceID, chosenAt}`.
3. Every device elects the same publisher from what it has heard: the
   choice, if there is one; otherwise the Mac with the smallest device id
   among the devices that see the Home; otherwise the device with the
   smallest device id. Electing never writes, so it cannot echo between
   devices.
4. If two devices choose at once, the later `chosenAt` wins, and on a tie
   the smaller device id. The device whose choice wins writes it back; the
   other lets its own go.
5. A publisher stays elected even when it goes quiet. When it has not
   announced for three publish intervals (at least 15 minutes, since iCloud
   can take minutes to deliver), the other devices offer to take over. Taking
   over is a choice like any other, made by hand, so publishing never flaps
   between devices.

A sleeping Mac runs no apps, so while a Mac publishes it holds off idle
system sleep (the display may still sleep), unless the patron turns "Keep
this Mac awake while publishing" off; then it holds off only App Nap. That
setting stays on the Mac. A standing-by Mac holds off nothing. Closing a
laptop's lid or choosing Sleep still sleeps the Mac, and it publishes
nothing until it wakes.

Until a new device's first announcement reaches the others, two of them may
briefly both publish. Readers lose nothing: they group snapshots by
`home.id`, which every agent on the Apple ID shares, so a change of
publisher keeps the same home, only from a different agent npub.

### device_id

Like FieldData's `station_id`, a device id is a uuid5 so the same
accessory always has the same id from one agent:

```
namespace = fea8924a-0e53-4e8d-a915-f8255385ddcf   # HomeData devices, fixed forever
name      = "homekit:" + HMAccessory.uniqueIdentifier   # lowercase, hyphenated
device_id = uuid5(namespace, name)
```

Removing and re-adding an accessory in Apple Home gives it a new
`uniqueIdentifier`, and so a new `device_id`.

`HMAccessory.uniqueIdentifier` is per device, like every HomeKit
identifier, so two agents publishing the same Home give the same accessory
different `device_id`s. A reader that combines agents' snapshots of one
Home matches devices across agents by `accessory` and `room`, not by
`device_id`.

## Wake (kind 4361)

Modeled on ChartRemotely's push-wake: a wake means "publish now", never "do
this", and carries nothing else.

A reader builds a kind 4361 rumor with empty `content` and the tag
`["v", "1"]`, seals it, and gift-wraps it to the agent's pubkey with an
`expiration` 60 seconds out.

The agent accepts a wake only when:

1. the seal's signature verifies and its `pubkey` equals the rumor's;
2. that pubkey is on the reader allowlist;
3. the rumor's kind is 4361 and its `created_at` is within the last 60 seconds.

Anything else is dropped without a reply. For accepted wakes the agent
publishes one fresh snapshot to every reader, tagged `wake` with the ids of
all the wakes it answers; wakes that arrive while a snapshot is being built
are answered by that snapshot.

ChartRemotely's wake is a public kind 30078 signed by its operator. Here the
waker is a reader, and a public wake would show which npubs read which home,
so the wake is gift-wrapped like the snapshot. The agent then needs a single
subscription.

## Reader behavior

- Readers fetch snapshots from the relays on demand, for example when an
  MCP tool is called. They do not need a standing subscription.
- A reader that needs live data sends a wake (4361) and then fetches the
  answering snapshot.
- The agent publishes only to Nostr relays. It never pushes to a reader's
  endpoint.
- History is whatever unexpired wraps the relays hold: up to 5 days.
- A reader that serves snapshots to others (HomeData-mcp, a FolioSteward
  peer) gives a home's snapshots only to a caller whose npub is in that
  snapshot's `owners` or `readers`. The lists are inside the rumor, and
  the seal proves the agent wrote them, so they need no other source of
  truth.
- Snapshots that carry the same `home.id` are one home, even when several
  agents published them, as after a change of publisher. Different
  `home.id` values stay separate, even from one agent. A snapshot with no `home.id` is grouped by the agent npub.

## Versioning

`v` is the spec's major version, in the rumor tag and in the content.
Adding fields does not change it; readers ignore what they do not know. A
change that breaks readers raises it, and the agent then publishes the new
version only. A reader skips a `v` it does not support. Kinds 4360 and
4361 do not change between versions.

## Example

A snapshot rumor, before sealing (ids and keys shortened):

```json
{
  "kind": 4360,
  "pubkey": "6f1c…agent",
  "created_at": 1798500000,
  "tags": [["v", "1"], ["part", "1", "1"], ["wake", "9b2e…"]],
  "content": "<the JSON below, as a string>",
  "id": "c41d…"
}
```

```json
{
  "v": 1,
  "snapshot_id": "d2ef82e2-345a-4b30-936b-4d558a6e4659",
  "taken_at": "2026-12-28T23:20:00Z",
  "home": {"id": "4c7e2a91-6b3d-4f58-a0e2-9d1b5c8f3e60", "name": "Farmhouse"},
  "owners": ["694a5d44e800667c50b55e6df32cccebf8c336683bc112608067db26feb4f63c"],
  "readers": ["b3c1d8a0e4f2765c9a1b0e3d5f7c2a4b6d8e0f1a3c5b7d9e2f4a6c8b0d1e3f5a"],
  "agent": {"version": "0.1.0", "platform": "macCatalyst"},
  "home_location": {"lat": 44.3, "lon": -72.6, "precision": "city", "place": "Montpelier, VT", "at": "2026-12-28T22:21:07Z"},
  "agent_location": {"lat": 44.3, "lon": -72.6, "precision": "city", "place": "Montpelier, VT", "at": "2026-12-28T22:21:07Z"},
  "devices": [
    {
      "device_id": "850dcdf3-cee8-5ca6-bc33-8c85c0e720dc",
      "accessory": "Mudroom Sensor",
      "room": "Mudroom",
      "manufacturer": "Eve Systems",
      "model": "Eve Room",
      "category": "00000004-0000-1000-8000-0026BB765291",
      "reachable": true,
      "battery": {"level": 82, "low": false, "charging": null},
      "readings": [
        {"service": "Temperature", "service_type": "0000008A-0000-1000-8000-0026BB765291",
         "characteristic_type": "00000011-0000-1000-8000-0026BB765291", "name": "Current Temperature",
         "value": 18.4, "format": "float", "unit": "°C", "observed_at": "2026-12-28T23:19:41Z"},
        {"service": "Humidity", "service_type": "00000082-0000-1000-8000-0026BB765291",
         "characteristic_type": "00000010-0000-1000-8000-0026BB765291", "name": "Current Relative Humidity",
         "value": 41, "format": "float", "unit": "%", "observed_at": "2026-12-28T23:19:41Z"}
      ]
    },
    {
      "device_id": "147663f1-9fd0-540c-8600-db34fc9710be",
      "accessory": "Barn Door",
      "room": "Barn",
      "manufacturer": "Aqara",
      "model": "P2 Door and Window Sensor",
      "category": "0000000A-0000-1000-8000-0026BB765291",
      "reachable": false,
      "battery": {"level": 9, "low": true, "charging": null},
      "readings": [
        {"service": "Barn Door", "service_type": "00000080-0000-1000-8000-0026BB765291",
         "characteristic_type": "0000006A-0000-1000-8000-0026BB765291", "name": "Contact Sensor State",
         "value": 1, "format": "uint8", "unit": null, "observed_at": "2026-12-28T21:02:13Z"}
      ]
    }
  ]
}
```

The two device ids are `uuid5(fea8924a-…, "homekit:3f2a6c1e-8b4d-4e7a-9c55-1d2e0f6a7b81")`
and `uuid5(fea8924a-…, "homekit:a1c4e9d2-5f37-4b18-8e6a-2c9b7d0f4e13")`.

On the relays, each reader receives its own wrap:

```json
{
  "kind": 1059,
  "pubkey": "<one-time random key>",
  "created_at": 1798500002,
  "tags": [["p", "<reader pubkey>"], ["expiration", "1798932000"]],
  "content": "<NIP-44: the kind 13 seal, whose content is NIP-44: the rumor>",
  "id": "…",
  "sig": "…"
}
```
