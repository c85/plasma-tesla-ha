// Data layer, ported from the Plasma widget (main.qml, RestBackend.qml, Schedules.qml): the connection to
// the chosen source, an entity store in Home Assistant's shape, the derived car model, commands,
// notifications, schedules and battery history. Tokens never reach this code: requests and the Home
// Assistant websocket go through the Rust side, which adds them (src-tauri/src/net.rs).
(() => {
  const { invoke } = window.__TAURI__.core;
  const { listen } = window.__TAURI__.event;
  const nowS = () => Date.now() / 1000;
  const errMsg = (e) => (e && e.message) || String(e);

  // A restartable one-shot timer, like QML's Timer.restart().
  function timer(fn) {
    let h = null;
    return {
      restart(ms) { clearTimeout(h); h = setTimeout(fn, ms); },
      stop() { clearTimeout(h); h = null; },
    };
  }

  const T = (window.T = {
    cfg: null,                    // settings (settings.rs, camelCase)
    connState: "init",            // init | setup | notoken | connecting | auth | live | error
    lastError: "",
    st: {},                       // entity_id -> {s, a, lc, lu}
    lastKnown: {},                // entity_id -> {s, a, t, since}: HA's last real value while live is unknown
    detectedPrefix: "",
    now: nowS(),
    expanded: false,              // panel open
    busy: {},                     // labels of commands in flight (replaced, never changed in place)
    streetName: "",
    history: { battery: [], charging: [], from: 0, to: 0 },
    historyHours: 24,
    historyLoading: false,
    onChange: () => {},
  });

  // Coalesce changes; the tray is kept current even while the panel is hidden.
  let changeQueued = false;
  function changed() {
    if (changeQueued) return;
    changeQueued = true;
    setTimeout(() => {
      changeQueued = false;
      updateTray();
      T.onChange();
    }, 0);
  }
  T.changed = changed;

  // ---------- configuration ----------
  const backend = () => T.cfg.backend || "ha";
  const isHA = () => backend() === "ha";
  const sourceName = () => ({ ha: "Home Assistant", tessie: "Tessie", teslemetry: "Teslemetry", demo: "Demo" })[backend()] || "Teslemetry";
  // HA entity prefix: configured, else found automatically. Cloud sources use a fixed one.
  const prefix = () => (isHA() ? T.cfg.vehiclePrefix || T.detectedPrefix : "car");
  Object.assign(T, { isHA, sourceName, backend });

  // ---------- entity helpers ----------
  // The HA Tesla integrations (Tesla Fleet, Teslemetry, Tessie) name a few entities differently;
  // fall back to the alternative name when it's the one present.
  const aliases = {
    "cover.windows": "vent_windows",
    "binary_sensor.preconditioning": "preconditioning_enabled",
    "switch.defrost": "defrost_mode",
    "select.seat_heater_front_left": "seat_heater_left",
    "select.seat_heater_front_right": "seat_heater_right",
  };
  function eid(domain, key) {
    const id = domain + "." + prefix() + "_" + key;
    const alt = aliases[domain + "." + key];
    if (alt && !(id in T.st) && !(id in T.lastKnown)) {
      const a = domain + "." + prefix() + "_" + alt;
      if (a in T.st || a in T.lastKnown) return a;
    }
    return id;
  }
  const ok = (v) => v !== "" && v !== "unknown" && v !== "unavailable";
  // Live state if it's real; otherwise the last real value HA recorded (after an HA restart or
  // integration reload Tesla entities stay "unknown" until the car wakes, which can be hours).
  function cur(id) {
    const live = T.st[id];
    if (live && ok(String(live.s))) return live;
    const lk = T.lastKnown[id];
    if (!lk) return live;
    return { s: lk.s, a: Object.assign({}, live ? live.a : {}, lk.a), lc: lk.since || lk.t, lu: lk.t, fallback: true };
  }
  const ent = (d, k) => cur(eid(d, k));
  const liveState = (d, k) => { const e = T.st[eid(d, k)]; return e ? String(e.s) : ""; };
  const sv = (d, k) => { const e = ent(d, k); return e ? String(e.s) : ""; };
  const num = (d, k) => { const v = sv(d, k); return ok(v) ? Number(v) : NaN; };
  const attr = (d, k, name) => { const e = ent(d, k); return e && e.a ? e.a[name] : undefined; };
  const unit = (d, k) => attr(d, k, "unit_of_measurement") || "";
  const isOn = (d, k) => sv(d, k) === "on";
  const has = (d, k) => ent(d, k) !== undefined;
  Object.assign(T, { eid, ok, sv, num, attr, unit, isOn, has });

  const watched = [
    ["binary_sensor", ["status", "charge_cable", "user_present", "preconditioning",
      "front_driver_window", "front_passenger_window", "rear_driver_window", "rear_passenger_window",
      "front_driver_door", "rear_driver_door", "front_passenger_door", "rear_passenger_door",
      "tire_pressure_warning_front_left", "tire_pressure_warning_front_right",
      "tire_pressure_warning_rear_left", "tire_pressure_warning_rear_right"]],
    ["climate", ["climate"]],
    ["cover", ["windows", "charge_port_door", "frunk", "trunk"]],
    ["device_tracker", ["location", "route"]],
    ["lock", ["lock", "charge_cable_lock"]],
    ["number", ["charge_limit", "charge_current"]],
    ["sensor", ["charging", "battery_level", "charge_energy_added", "charger_power",
      "charger_voltage", "charger_current", "charge_rate", "battery_range",
      "inside_temperature", "outside_temperature", "distance_to_arrival", "time_to_full_charge",
      "time_to_arrival", "shift_state", "speed", "power", "odometer", "destination",
      "state_of_charge_at_arrival", "traffic_delay", "fast_charger_type", "driver_temperature_setting",
      "tire_pressure_front_left", "tire_pressure_front_right", "tire_pressure_rear_left", "tire_pressure_rear_right"]],
    ["switch", ["sentry_mode", "defrost", "charge", "steering_wheel_heater"]],
    ["select", ["seat_heater_front_left", "seat_heater_front_right", "steering_wheel_heater"]],
    ["update", ["update"]],
    ["button", ["flash_lights", "honk_horn", "wake", "homelink"]],
  ];
  function watchedIds() {
    const out = ["zone.home"];
    for (const [d, keys] of watched) for (const k of keys) {
      out.push(d + "." + prefix() + "_" + k);
      const alt = aliases[d + "." + k];
      if (alt) out.push(d + "." + prefix() + "_" + alt);
    }
    return out;
  }

  function distance(la1, lo1, la2, lo2) {
    const R = 6371000, toR = Math.PI / 180;
    const dLat = (la2 - la1) * toR, dLon = (lo2 - lo1) * toR;
    const a = Math.sin(dLat / 2) ** 2 + Math.cos(la1 * toR) * Math.cos(la2 * toR) * Math.sin(dLon / 2) ** 2;
    return 2 * R * Math.asin(Math.sqrt(a));
  }
  const cap = (s) => (s ? s.charAt(0).toUpperCase() + s.slice(1) : "");
  function ago(ts) {
    if (!ts) return "";
    const s = Math.max(0, T.now - ts);
    if (s < 60) return "now";
    if (s < 3600) return Math.floor(s / 60) + "m";
    if (s < 86400) return Math.floor(s / 3600) + "h";
    return Math.floor(s / 86400) + "d";
  }
  function untilIso(iso) {
    if (!ok(iso || "")) return "";
    const m = Math.round((Date.parse(iso) / 1000 - T.now) / 60);
    if (isNaN(m) || m < 0) return "";
    return m >= 60 ? `${Math.floor(m / 60)} h ${m % 60} min` : `${m} min`;
  }
  const costOf = (kwh) => (isNaN(kwh) || !(T.cfg.electricityRate > 0) ? NaN : kwh * T.cfg.electricityRate);
  const money = (v) => (isNaN(v) ? "–" : (T.cfg.currency || "") + Number(v).toFixed(2));
  Object.assign(T, { distance, cap, ago, untilIso, costOf, money });

  // ---------- derived vehicle model (the widget's readonly properties) ----------
  T.model = function () {
    const m = {};
    const f = attr("sensor", "battery_level", "friendly_name");
    const p = prefix();
    m.carName = f ? f.replace(/\s*Battery level$/i, "") : isHA() && p ? cap(p).replace(/_/g, " ") : "Tesla";
    const bl = ent("sensor", "battery_level");
    m.hasData = bl !== undefined;
    m.battery = num("sensor", "battery_level");
    m.range = num("sensor", "battery_range");
    m.rangeUnit = unit("sensor", "battery_range") || "mi";
    m.fmtRange = isNaN(m.range) ? "" : Math.round(m.range) + " " + m.rangeUnit;
    m.chargeLimit = num("number", "charge_limit");
    m.chargingState = sv("sensor", "charging");
    m.charging = m.chargingState === "charging" || m.chargingState === "starting";
    m.pluggedIn = isOn("binary_sensor", "charge_cable") || (ok(m.chargingState) && m.chargingState !== "disconnected");
    m.fastCharger = sv("sensor", "fast_charger_type");
    m.fastCharging = m.charging && ok(m.fastCharger) && !/^(<invalid>|none|mcsingle|)$/i.test(m.fastCharger);
    m.statusState = sv("binary_sensor", "status");
    m.awake = m.statusState === "on";
    m.asleep = m.statusState === "off";
    // While the car sleeps every value is as old as the moment it fell asleep.
    m.usingCache = !!(bl && bl.fallback);
    if (m.usingCache) {
      const z = T.lastKnown[eid("binary_sensor", "status")];
      m.dataAsOf = z && z.s === "off" ? z.since : bl.lu;
    } else {
      const e = ent("binary_sensor", "status");
      m.dataAsOf = m.asleep && e ? e.lc : 0;
    }
    m.stale = m.usingCache || (m.dataAsOf > 0 && T.now - m.dataAsOf > 1800);
    m.shift = sv("sensor", "shift_state").toLowerCase();
    // Speed or an active route also means driving: shift_state often lags or reads "p" (the REST default for null) mid-drive.
    m.driving = m.shift === "d" || m.shift === "r" || m.shift === "n"
      || num("sensor", "speed") > 0 || (ok(sv("sensor", "time_to_arrival")) && !m.charging);
    m.locked = sv("lock", "lock") === "locked";
    m.sentry = isOn("switch", "sentry_mode");
    m.climateState = sv("climate", "climate");
    m.climateOn = ok(m.climateState) && m.climateState !== "off";
    m.climatePreset = attr("climate", "climate", "preset_mode") || "off";
    const tt = attr("climate", "climate", "temperature");
    m.targetTemp = tt === undefined || tt === null ? NaN : Number(tt);
    m.insideTemp = num("sensor", "inside_temperature");
    m.tempUnit = unit("sensor", "inside_temperature") || "°F";
    m.userPresent = isOn("binary_sensor", "user_present");

    // location
    const la = attr("device_tracker", "location", "latitude"), lo = attr("device_tracker", "location", "longitude");
    m.lat = la === undefined || la === null ? NaN : la;
    m.lon = lo === undefined || lo === null ? NaN : lo;
    m.locationState = sv("device_tracker", "location");
    m.atHome = m.locationState === "home";
    const z = T.st["zone.home"];
    m.homeDistance = !z || !z.a || isNaN(m.lat) ? NaN : distance(m.lat, m.lon, z.a.latitude, z.a.longitude);
    m.nearHome = !isNaN(m.homeDistance) && m.homeDistance <= T.cfg.homelinkRadius;
    m.locationLabel = !ok(m.locationState) ? T.streetName
      : m.locationState === "home" ? "Home"
      : m.locationState !== "not_home" ? cap(m.locationState)
      : T.streetName || "Away";

    m.activity = !m.hasData ? "" : m.driving ? "Driving" : m.charging ? "Charging" : m.chargingState === "complete" ? "Charge complete" : "Parked";
    const ae = m.charging || m.chargingState === "complete" ? ent("sensor", "charging") : ent("device_tracker", "location");
    m.activitySince = ae ? ae.lc : 0;
    m.statusLine = [m.activity, m.locationLabel, ago(m.activitySince)].filter((x) => x).join(" · ");

    // charging cost: the home rate only applies to charging at home, not Superchargers / elsewhere
    m.energyAdded = num("sensor", "charge_energy_added");
    const th = T.cfg.hotCabinThreshold; // stored in °F; compare in the car's unit
    m.hotThreshold = m.tempUnit === "°C" ? ((th - 32) * 5) / 9 : th;
    m.costApplies = !m.fastCharging && m.atHome;
    m.sessionCost = m.costApplies ? costOf(m.energyAdded) : NaN;

    // warnings. After an HA restart/reload covers read as "open" until the car next reports;
    // ignore open/close data until it's real.
    m.bodyKnown = ok(liveState("lock", "lock"));
    m.openings = [];
    if (m.bodyKnown) {
      const names = {
        front_driver_door: "Driver door", front_passenger_door: "Passenger door",
        rear_driver_door: "Rear left door", rear_passenger_door: "Rear right door",
        front_driver_window: "Driver window", front_passenger_window: "Passenger window",
        rear_driver_window: "Rear left window", rear_passenger_window: "Rear right window",
      };
      for (const k in names) if (isOn("binary_sensor", k)) m.openings.push({ key: k, label: names[k] });
      if (sv("cover", "frunk") === "open") m.openings.push({ key: "frunk", label: "Frunk" });
      if (sv("cover", "trunk") === "open") m.openings.push({ key: "trunk", label: "Trunk" });
      if (sv("cover", "charge_port_door") === "open" && !m.pluggedIn) m.openings.push({ key: "charge_port", label: "Charge port" });
    }
    m.hotCabin = !isNaN(m.insideTemp) && !m.stale && !m.climateOn && m.insideTemp >= m.hotThreshold;
    m.tireWarn = false;
    m.warnings = m.openings.map((o) => `${o.label} open`);
    if (m.hasData && m.bodyKnown && !m.locked && !m.userPresent) m.warnings.push("Unlocked with nobody inside");
    for (const t of ["front_left", "front_right", "rear_left", "rear_right"]) {
      const pr = num("sensor", "tire_pressure_" + t);
      const u = unit("sensor", "tire_pressure_" + t);
      const flagged = isOn("binary_sensor", "tire_pressure_warning_" + t);
      if (flagged || (!isNaN(pr) && ((u === "psi" && pr < 36) || (u === "bar" && pr < 2.5) || (u === "kPa" && pr < 250)))) {
        m.warnings.push(`Low tire pressure (${t.replace("_", " ")})`);
        m.tireWarn = true;
      }
    }
    if (m.hotCabin) m.warnings.push(`Cabin is ${Math.round(m.insideTemp)}${m.tempUnit}`);
    return m;
  };

  // ---------- tray: the number, its colour and the tooltip (the widget's panel icon) ----------
  const GREEN = [46, 204, 113], RED = [255, 82, 82], AMBER = [255, 196, 0], WHITE = [245, 245, 245], GREY = [150, 150, 150];
  let trayKey = "";
  function updateTray() {
    if (!T.cfg) return;
    const m = T.model();
    let value = null;
    if (m.hasData && !isNaN(m.battery)) value = Math.max(0, Math.round(T.cfg.panelShowRange && !isNaN(m.range) ? m.range : m.battery));
    // Low battery outranks driving: it is what matters most mid-drive.
    const color = value === null ? GREY : m.charging ? GREEN : m.battery <= 10 ? RED : m.battery <= 20 ? AMBER
      : m.driving ? GREEN : m.warnings.length ? AMBER : WHITE;
    let tip;
    if (T.connState === "setup" || T.connState === "notoken") tip = "Not set up yet: open Settings";
    else if (!m.hasData) tip = T.connState === "error" ? T.lastError : `Connecting to ${sourceName()}…`;
    else {
      const parts = [Math.round(m.battery) + "%"];
      if (!isNaN(m.range)) parts.push(m.fmtRange);
      if (m.statusLine) parts.push(m.statusLine);
      tip = parts.join(" · ");
      if (m.stale) tip += `\nAsleep · data from ${ago(m.dataAsOf)} ago`;
      if (m.warnings.length) tip += "\n⚠ " + m.warnings.join(", ");
    }
    const tooltip = m.carName + "\n" + tip;
    const key = JSON.stringify([value, color, tooltip]);
    if (key === trayKey) return;
    trayKey = key;
    invoke("set_tray", { value, color, tooltip }).catch(() => {});
  }

  // ---------- notifications ----------
  const notify = (title, body) => invoke("notify", { title, body }).catch(() => {});

  // ---------- reverse geocoding (OpenStreetMap Nominatim, throttled) ----------
  let geoLat = NaN, geoLon = NaN, seenLat = NaN, seenLon = NaN;
  const geoTimer = timer(async () => {
    const m = T.model();
    if (isNaN(m.lat) || m.atHome) return;
    if (!isNaN(geoLat) && Math.abs(geoLat - m.lat) < 0.0015 && Math.abs(geoLon - m.lon) < 0.0015) return;
    geoLat = m.lat;
    geoLon = m.lon;
    T.streetName = (await invoke("geocode", { lat: m.lat, lon: m.lon, parked: !m.driving }).catch(() => null)) || "";
    changed();
  });

  // After any new data: geocode a new position, check notifications, redraw.
  function afterData() {
    const m = T.model();
    if (!Object.is(m.lat, seenLat) || !Object.is(m.lon, seenLon)) {
      seenLat = m.lat;
      seenLon = m.lon;
      geoTimer.restart(4000);
    }
    checkNotifications(m);
    changed();
  }

  // ---------- Home Assistant websocket (proxied by Rust, which also does the auth) ----------
  let msgId = 1, subId = -1, pending = {}, lastMsgAt = 0, haOpen = false, firstEvent = false;
  function settle(id, why) {
    const cb = pending[id];
    delete pending[id];
    if (cb) cb(false, { message: why });
  }
  // Fail every request still waiting for an answer (connection gone), so nothing stays "busy".
  function failPending(why) {
    for (const id of Object.keys(pending)) settle(id, why);
  }
  // timeoutMs: the callback gets a failure if no answer has come by then.
  function send(obj, cb, timeoutMs) {
    if (!haOpen) return -1;
    const id = (obj.id = msgId++);
    if (cb) pending[id] = cb;
    if (cb && timeoutMs) setTimeout(() => settle(id, "No answer from Home Assistant"), timeoutMs);
    invoke("ha_send", { text: JSON.stringify(obj) }).catch((e) => settle(id, errMsg(e)));
    return id;
  }
  // While Home Assistant stays unreachable the wait doubles, 15 s up to 5 min; a working
  // connection (subscribe) or a settings change sets it back. Waking still retries at once.
  const FIRST_RETRY_MS = 15000, MAX_RETRY_MS = 300000;
  let retryMs = FIRST_RETRY_MS;
  const retry = timer(() => { if (isHA() && !haOpen && T.connState !== "connecting") connect(); });
  listen("ha", (e) => {
    const m = JSON.parse(e.payload);
    if (m.type === "_closed") {
      haOpen = false;
      failPending(m.error || "Connection closed");
      if (T.connState !== "init") {
        T.lastError = m.error || "Connection closed";
        T.connState = "error";
      }
      retry.restart(retryMs);
      retryMs = Math.min(retryMs * 2, MAX_RETRY_MS);
      changed();
      return;
    }
    haOpen = true;
    onMessage(m);
  });

  function onMessage(m) {
    lastMsgAt = nowS();
    switch (m.type) {
      case "auth_required":
        T.connState = "auth";
        break;
      case "auth_invalid":
        T.connState = "error";
        T.lastError = "Home Assistant rejected the token";
        haOpen = false;
        invoke("ha_close");
        failPending("Home Assistant rejected the token");
        break;
      case "auth_ok":
        // Keep current values on screen; the subscription's first event replaces them all.
        if (prefix()) subscribe();
        else detectVehicle();
        break;
      case "event":
        if (m.id === subId) applyEvent(m.event);
        return;
      case "result":
        if (pending[m.id]) {
          const cb = pending[m.id];
          delete pending[m.id];
          cb(m.success, m.success ? m.result : m.error);
        } else if (!m.success && m.error) T.lastError = m.error.message || "";
        break;
    }
    changed();
  }
  function subscribe() {
    retryMs = FIRST_RETRY_MS;
    firstEvent = true;
    subId = send({ type: "subscribe_entities", entity_ids: watchedIds() }, null);
    T.connState = "live";
    T.lastError = "";
    loadHistory();
    loadLastKnown();
  }
  // No prefix configured: find the car among HA's entities. A Tesla is the device that has both
  // <prefix>_battery_level and a charge limit / charge cable.
  function detectVehicle() {
    send({ type: "get_states" }, (success, res) => {
      if (!success || !res) { T.connState = "error"; T.lastError = "Couldn't read entities from Home Assistant"; return changed(); }
      const ids = {};
      for (const e of res) ids[e.entity_id] = true;
      let found = "";
      for (const e of res) {
        const m = /^sensor\.(.+)_battery_level$/.exec(e.entity_id);
        if (m && (ids["number." + m[1] + "_charge_limit"] || ids["binary_sensor." + m[1] + "_charge_cable"])) { found = m[1]; break; }
      }
      if (!found) {
        T.connState = "error";
        T.lastError = "No Tesla found in Home Assistant. Is the Tesla Fleet, Teslemetry or Tessie integration set up?";
        return changed();
      }
      T.detectedPrefix = found;
      subscribe();
      changed();
    });
  }
  function applyEvent(ev) {
    if (firstEvent && ev.a) {
      firstEvent = false;
      T.st = {};
    }
    if (ev.a) for (const id in ev.a) {
      const x = ev.a[id];
      T.st[id] = { s: x.s, a: x.a || {}, lc: x.lc, lu: x.lu || x.lc };
    }
    if (ev.c) for (const id in ev.c) {
      const c = T.st[id];
      if (!c) continue;
      const p = ev.c[id]["+"];
      if (p) {
        if (p.s !== undefined) c.s = p.s;
        if (p.a) Object.assign(c.a, p.a);
        if (p.lc !== undefined) { c.lc = p.lc; c.lu = p.lc; }
        if (p.lu !== undefined) c.lu = p.lu;
      }
      const r = ev.c[id]["-"];
      if (r && r.a) for (const k of r.a) delete c.a[k];
    }
    if (ev.r) for (const id of ev.r) delete T.st[id];
    afterData();
  }
  // Cloud sources deliver a full snapshot each poll.
  function applySnapshot(map, asOf) {
    const t = asOf || nowS();
    const next = {};
    for (const id in map) {
      const old = T.st[id], s = String(map[id].s);
      next[id] = { s, a: map[id].a || {}, lc: old && old.s === s ? old.lc : t, lu: t };
    }
    T.st = next;
    recordHistory();
    afterData();
  }

  // ---------- last known values (fallback while entities are unknown) ----------
  function loadLastKnown() {
    const start = new Date(Date.now() - 14 * 86400000).toISOString();
    // Moment-to-moment values (speed, ETA, charger power…) must never be shown from the past.
    const liveOnly = /_(speed|power|shift_state|time_to_arrival|time_to_full_charge|distance_to_arrival|destination|state_of_charge_at_arrival|traffic_delay|charger_power|charger_current|charger_voltage|charge_rate|fast_charger_type|preconditioning|user_present)$/;
    const ids = watchedIds().filter((id) => id !== "zone.home" && !liveOnly.test(id));
    // Entities whose useful data lives in attributes need the full history.
    const withAttrs = ids.filter((id) => /^(device_tracker|climate|select|update|number)\./.test(id));
    const plain = ids.filter((id) => withAttrs.indexOf(id) < 0);
    const handle = (success, res) => {
      if (!success || !res) return;
      const lk = Object.assign({}, T.lastKnown);
      for (const id in res) {
        let best = null;
        for (const x of res[id]) {
          if (!ok(String(x.s))) continue;
          const t = x.lu || x.lc;
          // since = start of the run of this value, skipping unknown gaps (a reload re-records it)
          const since = best && best.s === x.s ? best.since : t;
          best = { s: x.s, a: x.a || {}, t, since };
        }
        if (best) lk[id] = best;
      }
      T.lastKnown = lk;
      changed();
    };
    send({ type: "history/history_during_period", start_time: start, entity_ids: withAttrs,
      minimal_response: false, no_attributes: false, significant_changes_only: false }, handle);
    send({ type: "history/history_during_period", start_time: start, entity_ids: plain,
      minimal_response: true, no_attributes: true, significant_changes_only: false }, handle);
  }

  // ---------- battery history ----------
  function spansOf(recs, from, to, stateOf, timeOf) {
    const spans = [];
    let startT = null;
    for (const r of recs) {
      const t = Math.max(timeOf(r), from), s = stateOf(r), on = s === "charging" || s === "starting";
      if (on && startT === null) startT = t;
      else if (!on && startT !== null) { spans.push([startT, t]); startT = null; }
    }
    if (startT !== null) spans.push([startT, to]);
    return spans;
  }
  T.loadHistory = function loadHistory(hours) {
    if (hours) T.historyHours = hours;
    if (!isHA()) return loadLocalHistory();
    if (T.connState !== "live") return;
    T.historyLoading = true;
    changed();
    const to = nowS(), from = to - T.historyHours * 3600;
    const bId = eid("sensor", "battery_level"), cId = eid("sensor", "charging");
    send({ type: "history/history_during_period", start_time: new Date(from * 1000).toISOString(), entity_ids: [bId, cId],
      minimal_response: true, no_attributes: true, significant_changes_only: false }, (success, res) => {
      T.historyLoading = false;
      if (success && res) {
        const pts = (res[bId] || []).map((p) => ({ t: Math.max(p.lu || p.lc, from), v: Number(p.s) })).filter((p) => !isNaN(p.v));
        T.history = { battery: pts, charging: spansOf(res[cId] || [], from, to, (p) => p.s, (p) => p.lu || p.lc), from, to };
      }
      changed();
    });
  };
  const loadHistory = T.loadHistory;

  // Cloud sources: the app records its own history (history.rs keeps a year of it).
  let localHist = []; // [{t, b, c}] oldest first
  function loadLocalHistory() {
    const to = nowS(), from = to - T.historyHours * 3600;
    let i = localHist.length;
    while (i > 0 && localHist[i - 1].t >= from) i--;
    const recs = localHist.slice(Math.max(0, i - 1)); // include the value in force at `from`
    const pts = recs.filter((r) => typeof r.b === "number").map((r) => ({ t: Math.max(r.t, from), v: r.b }));
    T.history = { battery: pts, charging: spansOf(recs, from, to, (r) => r.c, (r) => r.t), from, to };
    changed();
  }
  async function readLocalHistory() {
    localHist = [];
    const b = backend();
    if (b === "demo") localHist = Demo.history(nowS());
    else if (b === "tessie" || b === "teslemetry") {
      const text = await invoke("history_load", { backend: b }).catch(() => "");
      const h = [];
      for (const line of text.split("\n")) { try { const r = JSON.parse(line); if (r && r.t) h.push(r); } catch (e) {} }
      if (backend() !== b) return;
      localHist = h.concat(localHist);
    } else return;
    loadLocalHistory();
  }
  function recordHistory() {
    const b = backend();
    if (b !== "tessie" && b !== "teslemetry") return;
    const battery = num("sensor", "battery_level"), cs = sv("sensor", "charging");
    if (isNaN(battery)) return;
    const t = Math.round(nowS()), last = localHist.length ? localHist[localHist.length - 1] : null;
    if (last && last.b === battery && last.c === cs && t - last.t < 900) return;
    const rec = { t, b: battery, c: cs };
    localHist.push(rec);
    invoke("history_append", { backend: b, record: rec }).catch(() => {});
  }

  // ---------- Tessie / Teslemetry (the widget's RestBackend) ----------
  // Polls the service and translates its Fleet-API-style vehicle data into HA-shaped entities, so the
  // rest of the app doesn't care where the data came from. Commands arrive as HA service calls.
  const rest = { activeVin: "", displayName: "", raw: null, online: false, gen: 0, seq: 0, applied: 0,
                 failMs: 60000, notBefore: 0, retryAfterMs: 0 };
  const restTimer = timer(() => restPoll());
  const serviceName = () => sourceName();

  function request(method, path, body, cb) {
    invoke("api", { method, path, body: body ?? null })
      .then((r) => { rest.retryAfterMs = parseRetryAfter(r.retryAfter); cb(r.status, r.data); })
      .catch((e) => cb(-1, { message: errMsg(e) }));
  }
  // Retry-After (seconds or an HTTP date) as ms from now, or 0.
  function parseRetryAfter(h) {
    if (!h) return 0;
    const s = Number(h);
    if (!isNaN(s)) return Math.max(0, s * 1000);
    const d = Date.parse(h);
    return isNaN(d) ? 0 : Math.max(0, d - Date.now());
  }
  function httpError(status, data) {
    if (status === 0) return `Can't reach ${serviceName()}`;
    if (status === 401) return `${serviceName()} rejected the API token`;
    if (status === 402) return `${serviceName()}: out of credits`;
    if (status === 403) return `${serviceName()}: token lacks permission`;
    if (status === 429) return `${serviceName()}: rate limited, retrying`;
    const d = data && (data.error_description || data.error || data.message);
    return serviceName() + ": " + (d || "HTTP " + status);
  }
  // Tesla Fleet API request for this car; both Tessie and Teslemetry accept these.
  function fleet(method, sub, body, cb) {
    if (!rest.activeVin) return cb(0, null);
    if (backend() === "demo") {
      const r = method === "GET" ? Demo.schedules() : Demo.command(sub.replace(/^\/command\//, ""), body);
      setTimeout(() => cb(200, { response: method === "GET" ? r : { result: r[0], reason: r[1] } }), 0);
      return;
    }
    request(method, "/api/1/vehicles/" + rest.activeVin + sub, body, cb);
  }
  // Drops callbacks from before a restart (backend switched, reconnect).
  const current = (cb) => { const g = rest.gen; return (...a) => { if (g === rest.gen) cb(...a); }; };

  function restFailed(message, fatal) {
    T.lastError = message;
    if (fatal || !T.model().hasData) T.connState = "error";
    changed();
  }
  function restConnected() {
    if (T.connState !== "live") { T.connState = "live"; T.lastError = ""; loadHistory(); }
  }
  function restStart() {
    restStop();
    if (backend() === "demo") { rest.activeVin = "DEMO"; return restPoll(); }
    rest.activeVin = (T.cfg.vehicleId || "").trim();
    if (rest.activeVin) restPoll();
    else listVehicles();
  }
  function restStop() {
    restTimer.stop();
    rest.gen++;
    rest.raw = null;
    rest.activeVin = "";
    restSucceeded();
  }
  function listVehicles() {
    const tessie = backend() === "tessie";
    request("GET", tessie ? "/vehicles" : "/api/1/vehicles", null, current((status, data) => {
      if (status !== 200 || !data) { restFailed(httpError(status, data), status === 401); return status === 401 ? undefined : restRetry(); }
      const list = tessie ? data.results || [] : data.response || [];
      if (!list.length) return restFailed(`No vehicles on this ${serviceName()} account`, true);
      restSucceeded();
      rest.activeVin = list[0].vin;
      restPoll();
    }));
  }
  // After a failed request, wait longer each time (1 min doubling up to 15 min) and never less
  // than the server asked (Retry-After). refreshSoon doesn't ask sooner than that either.
  function restRetry() {
    const wait = Math.max(rest.failMs, rest.retryAfterMs);
    rest.failMs = Math.min(rest.failMs * 2, 900000);
    rest.notBefore = Date.now() + wait;
    restTimer.restart(wait);
  }
  function restSucceeded() { rest.failMs = 60000; rest.notBefore = 0; }
  function restSchedule() {
    // Tessie serves its own cache and never wakes the car. Teslemetry's vehicle_data with
    // use_cache=true is free while its cache is fresh or the car sleeps, so poll gently and
    // faster only when it matters.
    const r = rest.raw;
    const active = T.expanded || (r && r.drive_state && (/^[DRN]$/.test(r.drive_state.shift_state || "") || r.drive_state.speed > 0 || r.drive_state.active_route_destination))
      || (r && r.charge_state && r.charge_state.charging_state === "Charging");
    restTimer.restart(active ? 60000 : backend() === "tessie" ? 120000 : 300000);
  }
  function restPoll() {
    if (!rest.activeVin) return listVehicles();
    if (backend() === "demo") {
      rest.raw = Demo.vehicle(Date.now());
      rest.online = !Demo.isAsleep();
      rest.displayName = rest.raw.display_name;
      restConnected();
      applySnapshot(translate(rest.raw), dataTime(rest.raw));
      return restSchedule();
    }
    const tessie = backend() === "tessie";
    const path = tessie
      ? "/" + rest.activeVin + "/state?use_cache=true"
      : "/api/1/vehicles/" + rest.activeVin + "/vehicle_data?use_cache=true&endpoints="
        + encodeURIComponent("charge_state;climate_state;closures_state;drive_state;gui_settings;location_data;vehicle_config;vehicle_state");
    const seq = ++rest.seq;
    request("GET", path, null, current((status, data) => {
      if (seq < rest.applied) return; // a newer poll already answered
      rest.applied = seq;
      if (status === 200 && data) {
        restSucceeded();
        const d = tessie ? data : data.response;
        if (d) {
          rest.raw = d;
          rest.online = tessie ? d.state === "online" : d.state ? d.state === "online" : true;
          rest.displayName = d.display_name || (d.vehicle_state && d.vehicle_state.vehicle_name) || rest.displayName;
          restConnected();
          applySnapshot(translate(d), dataTime(d));
        }
        restSchedule();
      } else if (status === 408) {
        restSucceeded();
        // Teslemetry: asleep and nothing cached. Keep showing what we have.
        rest.online = false;
        if (rest.raw) applySnapshot(translate(rest.raw), dataTime(rest.raw));
        else restFailed("Car is asleep; waiting for data", false);
        restSchedule();
      } else {
        restFailed(httpError(status, data), status === 401 || status === 403);
        if (status !== 401) restRetry();
      }
    }));
  }
  const refreshSoon = () => { if (rest.activeVin) restTimer.restart(Math.max(5000, rest.notBefore - Date.now())); };
  function dataTime(d) {
    const ts = (d.charge_state && d.charge_state.timestamp) || (d.vehicle_state && d.vehicle_state.timestamp) || (d.drive_state && d.drive_state.timestamp);
    return ts ? ts / 1000 : nowS();
  }

  function translate(d) {
    const cs = d.charge_state || {}, cl = d.climate_state || {}, dr = d.drive_state || {};
    const vs = d.vehicle_state || {}, gui = d.gui_settings || {};
    const km = /km/i.test(gui.gui_distance_units || "");
    const fahrenheit = (gui.gui_temperature_units || "F") === "F";
    const bar = /bar/i.test(gui.gui_tirepressure_units || "");
    const nul = (v) => v === undefined || v === null;
    const dist = (v) => (nul(v) ? null : km ? v * 1.609344 : v);
    const temp = (v) => (nul(v) ? null : fahrenheit ? (v * 9) / 5 + 32 : v);
    const tire = (v) => (nul(v) ? null : bar ? v : v * 14.5038);
    const dU = km ? "km" : "mi", sU = km ? "km/h" : "mph", tU = fahrenheit ? "°F" : "°C";
    const t0 = nowS();
    const iso = (min) => (nul(min) ? null : new Date((t0 + min * 60) * 1000).toISOString());
    const name = rest.displayName || "Tesla";
    const demo = backend() === "demo";
    const hLat = demo ? Demo.HOME.lat : parseFloat(T.cfg.homeLat), hLon = demo ? Demo.HOME.lon : parseFloat(T.cfg.homeLon);

    const e = {};
    const put = (domain, key, s, a) => { e[domain + ".car_" + key] = { s: nul(s) ? "unknown" : s, a: a || {} }; };
    const onoff = (v) => (nul(v) ? null : v ? "on" : "off");
    const numS = (key, v, u, extra) => put("sensor", key, nul(v) ? null : v, Object.assign({ unit_of_measurement: u || "" }, extra || {}));

    // presence / status
    put("binary_sensor", "status", onoff(rest.online));
    put("binary_sensor", "user_present", onoff(vs.is_user_present));
    put("binary_sensor", "preconditioning", onoff(cl.is_preconditioning));
    const plugged = cs.charging_state !== undefined && cs.charging_state !== "Disconnected";
    put("binary_sensor", "charge_cable", onoff(cs.charging_state === undefined ? undefined : plugged));
    const op = (v) => (nul(v) ? null : v !== 0 ? "on" : "off");
    put("binary_sensor", "front_driver_window", op(vs.fd_window));
    put("binary_sensor", "front_passenger_window", op(vs.fp_window));
    put("binary_sensor", "rear_driver_window", op(vs.rd_window));
    put("binary_sensor", "rear_passenger_window", op(vs.rp_window));
    put("binary_sensor", "front_driver_door", op(vs.df));
    put("binary_sensor", "rear_driver_door", op(vs.dr));
    put("binary_sensor", "front_passenger_door", op(vs.pf));
    put("binary_sensor", "rear_passenger_door", op(vs.pr));
    for (const [long, short] of [["front_left", "fl"], ["front_right", "fr"], ["rear_left", "rl"], ["rear_right", "rr"]]) {
      put("binary_sensor", "tire_pressure_warning_" + long, onoff(vs["tpms_soft_warning_" + short] || vs["tpms_hard_warning_" + short]));
      const p = tire(vs["tpms_pressure_" + short]);
      numS("tire_pressure_" + long, p === null ? null : Math.round(p * (bar ? 100 : 1)) / (bar ? 100 : 1), bar ? "bar" : "psi");
    }

    // climate
    const kModes = ["off", "keep", "dog", "camp"];
    const lo = temp(cl.min_avail_temp !== undefined ? cl.min_avail_temp : 15);
    const hi = temp(cl.max_avail_temp !== undefined ? cl.max_avail_temp : 28);
    put("climate", "climate", cl.is_climate_on === undefined ? null : cl.is_climate_on ? "heat_cool" : "off", {
      temperature: cl.driver_temp_setting === undefined ? null : Math.round(temp(cl.driver_temp_setting) * 2) / 2,
      current_temperature: temp(cl.inside_temp),
      min_temp: lo, max_temp: hi,
      preset_mode: kModes[cl.climate_keeper_mode === undefined ? 0 : { off: 0, on: 1, dog: 2, camp: 3 }[cl.climate_keeper_mode] || 0],
      preset_modes: kModes,
    });
    numS("inside_temperature", temp(cl.inside_temp), tU);
    numS("outside_temperature", temp(cl.outside_temp), tU);
    numS("driver_temperature_setting", temp(cl.driver_temp_setting), tU);
    put("switch", "defrost", onoff(cl.defrost_mode !== undefined ? cl.defrost_mode > 0 : cl.is_front_defroster_on));
    const levels = ["off", "low", "medium", "high"];
    put("select", "seat_heater_front_left", cl.seat_heater_left === undefined ? null : levels[cl.seat_heater_left] || "off", { options: levels });
    put("select", "seat_heater_front_right", cl.seat_heater_right === undefined ? null : levels[cl.seat_heater_right] || "off", { options: levels });
    if (cl.steering_wheel_heat_level !== undefined) {
      const w = ["off", "low", "low", "high"];
      put("select", "steering_wheel_heater", w[cl.steering_wheel_heat_level] || "off", { options: ["off", "low", "high"] });
    }

    // body
    put("lock", "lock", vs.locked === undefined ? null : vs.locked ? "locked" : "unlocked");
    put("lock", "charge_cable_lock", cs.charge_port_latch === undefined ? null : cs.charge_port_latch === "Engaged" ? "locked" : "unlocked");
    const anyWin = ["fd_window", "fp_window", "rd_window", "rp_window"].some((k) => vs[k] && vs[k] !== 0);
    put("cover", "windows", vs.fd_window === undefined ? null : anyWin ? "open" : "closed");
    put("cover", "charge_port_door", cs.charge_port_door_open === undefined ? null : cs.charge_port_door_open ? "open" : "closed");
    put("cover", "frunk", vs.ft === undefined ? null : vs.ft !== 0 ? "open" : "closed");
    put("cover", "trunk", vs.rt === undefined ? null : vs.rt !== 0 ? "open" : "closed");
    put("switch", "sentry_mode", onoff(vs.sentry_mode));
    for (const b of ["flash_lights", "honk_horn", "wake", "homelink"]) put("button", b, "unknown");
    const su = vs.software_update || {};
    const installed = (vs.car_version || "").split(" ")[0];
    put("update", "update", su.status ? "on" : "off", { installed_version: installed, latest_version: su.version || installed });
    if (vs.odometer !== undefined) numS("odometer", Math.round(dist(vs.odometer)), dU);

    // charging
    const cmap = { Charging: "charging", Complete: "complete", Disconnected: "disconnected", Stopped: "stopped", Starting: "starting", NoPower: "no_power" };
    put("sensor", "charging", cs.charging_state === undefined ? null : cmap[cs.charging_state] || String(cs.charging_state).toLowerCase());
    put("switch", "charge", onoff(cs.charging_state === undefined ? undefined : cs.charging_state === "Charging" || cs.charging_state === "Starting"));
    numS("battery_level", cs.battery_level, "%", { friendly_name: name + " Battery level" });
    numS("battery_range", dist(cs.battery_range), dU);
    put("number", "charge_limit", cs.charge_limit_soc === undefined ? null : cs.charge_limit_soc,
      { min: cs.charge_limit_soc_min || 50, max: cs.charge_limit_soc_max || 100, unit_of_measurement: "%" });
    put("number", "charge_current", cs.charge_current_request === undefined ? null : cs.charge_current_request, { unit_of_measurement: "A" });
    numS("charge_energy_added", cs.charge_energy_added, "kWh");
    numS("charger_power", cs.charger_power, "kW");
    numS("charger_voltage", cs.charger_voltage, "V");
    numS("charger_current", cs.charger_actual_current, "A");
    numS("charge_rate", dist(cs.charge_rate), sU);
    put("sensor", "time_to_full_charge", cs.time_to_full_charge > 0 ? iso(cs.time_to_full_charge * 60) : null);
    put("sensor", "fast_charger_type", cs.fast_charger_type || null);

    // driving / navigation
    put("sensor", "shift_state", dr.shift_state ? String(dr.shift_state).toLowerCase() : "p");
    numS("speed", nul(dr.speed) ? (dr.shift_state ? null : 0) : Math.round(dist(dr.speed)), sU);
    numS("power", dr.power, "kW");
    const routing = !nul(dr.active_route_destination);
    put("sensor", "destination", routing ? dr.active_route_destination : null);
    numS("distance_to_arrival", routing ? dist(dr.active_route_miles_to_arrival) : null, dU);
    put("sensor", "time_to_arrival", routing ? iso(dr.active_route_minutes_to_arrival) : null);
    numS("state_of_charge_at_arrival", routing ? dr.active_route_energy_at_arrival : null, "%");
    numS("traffic_delay", routing ? dr.active_route_traffic_minutes_delay : null, "min");
    if (!nul(dr.latitude)) {
      const home = !isNaN(hLat) && distance(dr.latitude, dr.longitude, hLat, hLon) < 150;
      put("device_tracker", "location", home ? "home" : "not_home", { latitude: dr.latitude, longitude: dr.longitude });
    }
    if (routing && dr.active_route_latitude !== undefined)
      put("device_tracker", "route", "not_home", { latitude: dr.active_route_latitude, longitude: dr.active_route_longitude });
    if (!isNaN(hLat)) e["zone.home"] = { s: "0", a: { latitude: hLat, longitude: hLon } };
    return e;
  }

  // Translate an HA-style service call into [tessieCommand, teslemetryCommand, body].
  function translateCommand(domain, svc, key, data) {
    const gui = (rest.raw && rest.raw.gui_settings) || {};
    const toC = (t) => ((gui.gui_temperature_units || "F") === "F" ? ((t - 32) * 5) / 9 : t);
    const lat = rest.raw && rest.raw.drive_state ? rest.raw.drive_state.latitude : undefined;
    const lon = rest.raw && rest.raw.drive_state ? rest.raw.drive_state.longitude : undefined;
    switch (domain + "." + key + "." + svc) {
      case "lock.lock.lock": return ["lock", "door_lock", null];
      case "lock.lock.unlock": return ["unlock", "door_unlock", null];
      case "climate.climate.turn_on": return ["start_climate", "auto_conditioning_start", null];
      case "climate.climate.turn_off": return ["stop_climate", "auto_conditioning_stop", null];
      case "climate.climate.set_temperature": {
        const c = Math.round(toC(data.temperature) * 2) / 2;
        return ["set_temperatures?temperature=" + c, "set_temps", { driver_temp: c, passenger_temp: c }];
      }
      case "climate.climate.set_preset_mode": {
        const m = { off: 0, keep: 1, dog: 2, camp: 3 }[data.preset_mode] || 0;
        return ["set_climate_keeper_mode?mode=" + m, "set_climate_keeper_mode", { climate_keeper_mode: m }];
      }
      case "switch.defrost.turn_on": return ["start_max_defrost", "set_preconditioning_max", { on: true, manual_override: true }];
      case "switch.defrost.turn_off": return ["stop_max_defrost", "set_preconditioning_max", { on: false, manual_override: true }];
      case "switch.sentry_mode.turn_on": return ["enable_sentry", "set_sentry_mode", { on: true }];
      case "switch.sentry_mode.turn_off": return ["disable_sentry", "set_sentry_mode", { on: false }];
      case "switch.charge.turn_on": return ["start_charging", "charge_start", null];
      case "switch.charge.turn_off": return ["stop_charging", "charge_stop", null];
      case "number.charge_limit.set_value": return ["set_charge_limit?percent=" + Math.round(data.value), "set_charge_limit", { percent: Math.round(data.value) }];
      case "cover.charge_port_door.open_cover": return ["open_charge_port", "charge_port_door_open", null];
      case "cover.charge_port_door.close_cover": return ["close_charge_port", "charge_port_door_close", null];
      case "cover.frunk.open_cover": return ["activate_front_trunk", "actuate_trunk", { which_trunk: "front" }];
      case "cover.trunk.open_cover": return ["activate_rear_trunk", "actuate_trunk", { which_trunk: "rear" }];
      case "cover.trunk.close_cover": return ["activate_rear_trunk", "actuate_trunk", { which_trunk: "rear" }];
      case "cover.windows.open_cover": return ["vent_windows", "window_control", { command: "vent", lat, lon }];
      case "cover.windows.close_cover": return ["close_windows", "window_control", { command: "close", lat, lon }];
      case "button.flash_lights.press": return ["flash", "flash_lights", null];
      case "button.honk_horn.press": return ["honk", "honk_horn", null];
      case "button.homelink.press": return ["trigger_homelink", "trigger_homelink", { lat, lon }];
      case "button.wake.press": return ["@wake", "@wake", null];
    }
    if (domain === "select" && svc === "select_option") {
      const lvl = { off: 0, low: 1, medium: 2, high: 3 }[data.option] || 0;
      if (key === "steering_wheel_heater")
        return [lvl ? "start_steering_wheel_heater" : "stop_steering_wheel_heater",
          "remote_steering_wheel_heat_level_request", { level: lvl === 3 ? 3 : lvl ? 1 : 0 }];
      const seat = { seat_heater_front_left: ["front_left", 0], seat_heater_front_right: ["front_right", 1] }[key];
      if (seat) return ["set_seat_heat?seat=" + seat[0] + "&level=" + lvl, "remote_seat_heater_request", { heater: seat[1], level: lvl }];
    }
    return null;
  }
  function restCommand(domain, svc, key, data, done) {
    const c = translateCommand(domain, svc, key, data || {});
    if (!c) return done(false, `Not supported by ${serviceName()}`);
    if (backend() === "demo") {
      const [good, reason] = Demo.command(c[1], c[2]);
      return setTimeout(() => { if (good) restPoll(); done(good, reason); }, 0);
    }
    const tessie = backend() === "tessie";
    const finish = (status, d) => {
      const okResult = tessie
        ? status === 200 && d && d.result !== false
        : status === 200 && d && (!d.response || d.response.result !== false);
      const reason = d && ((d.response && d.response.reason) || d.error_description || d.error || d.message);
      done(okResult, okResult ? "" : reason || httpError(status, d));
      if (okResult) refreshSoon();
    };
    if (tessie) {
      const path = c[0] === "@wake" ? "/" + rest.activeVin + "/wake"
        : "/" + rest.activeVin + "/command/" + c[0] + (c[0].indexOf("?") >= 0 ? "&" : "?") + "wait_for_completion=true";
      request("GET", path, null, finish); // as tessie_api (used by HA) does
    } else {
      const path = c[1] === "@wake" ? "/api/1/vehicles/" + rest.activeVin + "/wake_up" : "/api/1/vehicles/" + rest.activeVin + "/command/" + c[1];
      request("POST", path, c[2] || {}, finish);
    }
  }

  // ---------- connection lifecycle ----------
  let hasToken = false;
  async function loadToken() {
    T.connState = "init";
    changed();
    if (isHA() && !T.cfg.haUrl) {
      T.connState = "setup";
      T.lastError = "Set your Home Assistant URL in Settings";
      return changed();
    }
    if (backend() === "demo") return connect();
    const b = backend();
    hasToken = await invoke("has_token", { backend: b }).catch(() => false);
    if (backend() !== b) return;
    if (hasToken) connect();
    else {
      T.connState = "notoken";
      T.lastError = `No ${sourceName()} token saved yet: add it in Settings`;
      changed();
    }
  }
  function connect() {
    T.connState = "connecting";
    lastMsgAt = 0;
    changed();
    if (isHA()) invoke("ha_connect").catch((e) => { T.connState = "error"; T.lastError = errMsg(e); changed(); });
    else restStart();
  }
  // Start over: settings changed or the user asked.
  T.reconnect = function () {
    invoke("ha_close");
    haOpen = false;
    retry.stop();
    retryMs = FIRST_RETRY_MS;
    restStop();
    T.st = {};
    T.lastKnown = {};
    T.detectedPrefix = "";
    T.streetName = "";
    failPending("Reconnecting");
    S.clear();
    readLocalHistory();
    loadToken();
  };
  // Reconnect with the same token, keeping what's on screen until fresh data arrives.
  function resume() {
    if (hasToken || backend() === "demo") connect();
    else loadToken();
  }

  // Clock tick. A big jump between ticks means the computer was asleep: the connection may be dead
  // without either side knowing, so start over. (Hidden windows get timers at most once a minute.)
  let lastTick = nowS();
  setInterval(() => {
    const t = nowS();
    const slept = t - lastTick > 90;
    lastTick = t;
    T.now = t;
    if (slept && T.cfg) {
      if (!isHA()) refreshSoon();
      else if (T.connState !== "setup" && T.connState !== "notoken") resume();
    }
    changed();
  }, 30000);
  // Keepalive: HA answers every ping with a pong. Nothing for 2.5 minutes means the connection is gone.
  setInterval(() => {
    if (!T.cfg || !isHA() || T.connState !== "live") return;
    if (lastMsgAt && nowS() - lastMsgAt > 150) {
      T.lastError = "Connection lost; reconnecting";
      return resume();
    }
    send({ type: "ping" }, null);
  }, 60000);
  setInterval(() => { if (T.cfg && T.connState === "live") loadHistory(); }, 600000);

  // ---------- actions ----------
  T.isBusy = (label) => !!T.busy[label];
  function setBusy(label, on) {
    const b = Object.assign({}, T.busy);
    if (on) b[label] = true; else delete b[label];
    T.busy = b;
  }
  T.callService = function (domain, service, entity, data, label) {
    label = label || service;
    setBusy(label, true);
    changed();
    const done = (success, message) => {
      setBusy(label, false);
      changed();
      if (!success) notify("Command failed", message || service);
    };
    if (!isHA()) {
      const key = entity.slice((domain + "." + prefix() + "_").length);
      return restCommand(domain, service, key, data, done);
    }
    const msg = { type: "call_service", domain, service, target: { entity_id: entity } };
    if (data) msg.service_data = data;
    if (send(msg, (success, err) => done(success, err && err.message ? err.message : service), 30000) < 0) done(false, "Not connected to Home Assistant");
  };
  const call = T.callService;
  T.toggleClimate = () => call("climate", T.model().climateOn ? "turn_off" : "turn_on", eid("climate", "climate"), null, "climate");
  T.climateOnNow = () => call("climate", "turn_on", eid("climate", "climate"), null, "climate");
  T.setPreset = (p) => call("climate", "set_preset_mode", eid("climate", "climate"), { preset_mode: p }, "climate");
  T.setTemp = (t) => {
    const lo = attr("climate", "climate", "min_temp") || 59, hi = attr("climate", "climate", "max_temp") || 82.5;
    call("climate", "set_temperature", eid("climate", "climate"), { temperature: Math.max(lo, Math.min(hi, t)) }, "temp");
  };
  // Heaters are usually selects (off/low/medium/high). HA's Tessie integration has the steering
  // wheel heater as an on/off switch instead.
  T.heaterLevel = (key) => (has("select", key) ? sv("select", key) : has("switch", key) ? sv("switch", key) : "");
  T.cycleSelect = (key) => {
    if (!has("select", key) && has("switch", key))
      return call("switch", isOn("switch", key) ? "turn_off" : "turn_on", eid("switch", key), null, key);
    const opts = attr("select", key, "options") || ["off", "low", "medium", "high"];
    const i = opts.indexOf(sv("select", key));
    call("select", "select_option", eid("select", key), { option: opts[(i + 1) % opts.length] }, key);
  };
  T.toggleDefrost = () => call("switch", isOn("switch", "defrost") ? "turn_off" : "turn_on", eid("switch", "defrost"), null, "defrost");
  T.toggleSentry = () => call("switch", T.model().sentry ? "turn_off" : "turn_on", eid("switch", "sentry_mode"), null, "sentry");
  T.flashLights = () => call("button", "press", eid("button", "flash_lights"), null, "flash");
  T.wake = () => call("button", "press", eid("button", "wake"), null, "wake");
  T.homelink = () => call("button", "press", eid("button", "homelink"), null, "homelink");
  T.toggleChargePort = () => call("cover", sv("cover", "charge_port_door") === "open" ? "close_cover" : "open_cover", eid("cover", "charge_port_door"), null, "port");
  T.toggleCharging = () => call("switch", T.model().charging ? "turn_off" : "turn_on", eid("switch", "charge"), null, "charge");
  T.setChargeLimit = (v) => call("number", "set_value", eid("number", "charge_limit"), { value: v }, "limit");

  // ---------- notifications ----------
  let prevCharging = "", prevDriving = null, openSince = 0, openNotified = false, hotNotified = false;
  function checkNotifications(m) {
    if (!m.hasData) return;
    const cs = m.chargingState, c = T.cfg;
    if (c.notifyChargeDone && prevCharging === "charging" && cs !== "charging" && ok(cs)) {
      const kwh = m.energyAdded;
      const cost = m.costApplies && !isNaN(costOf(kwh)) ? " · ≈ " + money(costOf(kwh)) : "";
      const added = isNaN(kwh) ? "" : `\nAdded ${kwh.toFixed(1)} kWh${cost}`;
      if (cs === "complete") notify("Charging complete", `${m.carName} is at ${Math.round(m.battery)}% (${m.fmtRange})${added}`);
      else if (m.battery < m.chargeLimit - 1)
        notify("Charging stopped", `${m.carName} stopped at ${Math.round(m.battery)}% — limit is ${Math.round(m.chargeLimit)}%${added}`);
    }
    if (ok(cs)) prevCharging = cs;

    // prevDriving starts null so a drive already under way at launch doesn't notify.
    if (c.notifyDriving && prevDriving === false && m.driving) {
      const dest = sv("sensor", "destination");
      notify(`${m.carName} is driving`, `${Math.round(m.battery)}% (${m.fmtRange})` + (ok(dest) ? ` · to ${dest}` : ""));
    }
    prevDriving = m.driving;

    const bad = !m.atHome && !m.userPresent && (m.openings.length > 0 || (ok(sv("lock", "lock")) && !m.locked));
    if (bad) {
      if (!openSince) openSince = nowS();
    } else {
      openSince = 0;
      openNotified = false;
    }

    if (m.hotCabin && c.notifyHotCabin && !hotNotified) {
      hotNotified = true;
      // Windows notifications here can't carry buttons; "Cool it down" is in the panel.
      notify(`${m.carName} is hot inside`, `Cabin is ${Math.round(m.insideTemp)}${m.tempUnit} and climate is off. Open the panel to cool it down.`);
    } else if (!isNaN(m.insideTemp) && (m.climateOn || m.insideTemp < m.hotThreshold - (m.tempUnit === "°C" ? 3 : 5))) {
      hotNotified = false;
    }
  }
  setInterval(() => {
    if (T.cfg && T.cfg.notifyLeftOpen && openSince && !openNotified && nowS() - openSince > 600) {
      openNotified = true;
      const m = T.model();
      notify(`${m.carName} needs attention`, m.warnings.join("\n"));
    }
  }, 60000);

  // ---------- schedules ----------
  // Charging and departure (preconditioning) schedules, in one model whatever the data source:
  //   - Tessie / Teslemetry: the car's own schedules (the same ones the Tesla app shows), through the
  //     Tesla Fleet API format both services offer.
  //   - Home Assistant: the HA Tesla integrations can't reach the car's schedules, so each schedule is
  //     an HA automation this app creates, keeps its settings in (variables.tesla_status) and reads
  //     back. Only automations whose id starts with "tesla_status_" are ever touched.
  // Item: {id, kind: "charge"|"precondition", name, enabled, days (bitmask, Sunday = 1), start, end
  //        (minutes after midnight or null; charge), time (minutes; precondition), lead (warm-up
  //        minutes, HA), temp (HA, optional), homeOnly (HA), oneTime, lat, lon (car schedules)}
  const dayKeys = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"];
  const dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
  const S = (T.schedules = {
    charge: [], precondition: [], loading: false, loaded: false, error: "", busyId: "", maxPerKind: 10,
    daysList(bits) { const o = []; for (let i = 0; i < 7; i++) if (bits & (1 << i)) o.push(i); return o; },
    blank(kind) {
      return kind === "charge"
        ? { id: null, kind: "charge", name: "Charging", enabled: true, days: 127, start: 23 * 60, end: 6 * 60, homeOnly: true, oneTime: false, lat: NaN, lon: NaN }
        : { id: null, kind: "precondition", name: "Departure", enabled: true, days: 62, time: 7 * 60 + 30, lead: 20, temp: NaN, homeOnly: false, oneTime: false, lat: NaN, lon: NaN };
    },
    refresh() {
      if (T.connState !== "live") return;
      S.error = "";
      S.loading = true;
      changed();
      if (isHA()) haList();
      else cloudList();
    },
    clear() { S.charge = []; S.precondition = []; S.loaded = false; S.error = ""; },
    save(s, cb) { run(s, (done) => (isHA() ? haSave(s, done) : cloudSave(s, done)), cb); },
    remove(s, cb) { run(s, (done) => (isHA() ? haRemove(s, done) : cloudRemove(s, done)), cb); },
    setEnabled(s, on) { run(s, (done) => (isHA() ? haSave(Object.assign({}, s, { enabled: on }), done) : cloudSave(Object.assign({}, s, { enabled: on }), done))); },
  });
  const shiftDays = (bits, by) => { let o = 0; for (const i of S.daysList(bits)) o |= 1 << ((i + by + 7) % 7); return o; };
  function hhmmss(min) {
    const m = ((Math.round(min) % 1440) + 1440) % 1440;
    return String(Math.floor(m / 60)).padStart(2, "0") + ":" + String(m % 60).padStart(2, "0") + ":00";
  }
  const reloadSoon = timer(() => S.refresh());
  function finish(items) {
    const key = (a) => (a.kind === "charge" ? (a.start !== null ? a.start : a.end) : a.time);
    const byStart = (a, b) => key(a) - key(b);
    S.charge = items.filter((i) => i.kind === "charge").sort(byStart);
    S.precondition = items.filter((i) => i.kind === "precondition").sort(byStart);
    S.loading = false;
    S.loaded = true;
    changed();
  }
  function run(s, fn, cb) {
    S.busyId = s.id === null ? "new" : String(s.id);
    S.error = "";
    changed();
    fn((success, message) => {
      S.busyId = "";
      if (!success) S.error = message;
      changed();
      if (cb) cb(success);
    });
  }

  // Home Assistant: automations over HA's REST API (same token, through the Rust proxy).
  function haError(status, d) {
    if (status === 401 || status === 403) return "Home Assistant refused: the token's user must be an administrator to manage automations.";
    if (status === 0) return "Can't reach Home Assistant";
    return "Home Assistant error: " + ((d && d.message) || "HTTP " + status);
  }
  const haIdPrefix = () => "tesla_status_" + prefix() + "_";
  function haList() {
    request("GET", "/api/states", null, (status, states) => {
      if (status !== 200 || !states) { S.loading = false; S.error = haError(status, states); return changed(); }
      const autos = states.filter((e) => e.entity_id.startsWith("automation.") && e.attributes && String(e.attributes.id || "").startsWith(haIdPrefix()));
      if (!autos.length) return finish([]);
      const items = [];
      let left = autos.length;
      for (const a of autos) {
        request("GET", "/api/config/automation/config/" + encodeURIComponent(a.attributes.id), null, (st2, cfg) => {
          const meta = cfg && cfg.variables && cfg.variables.tesla_status;
          if (st2 === 200 && meta) {
            const it = Object.assign(S.blank(meta.kind), meta);
            it.id = a.attributes.id;
            it.entityId = a.entity_id;
            it.enabled = a.state === "on";
            if (it.temp === null || it.temp === undefined) it.temp = NaN;
            items.push(it);
          }
          if (--left === 0) finish(items);
        });
      }
    });
  }
  function haConfig(s) {
    const chargeSwitch = eid("switch", "charge"), climate = eid("climate", "climate");
    const days = (d) => S.daysList(d).map((i) => dayKeys[i]);
    const atHome = { condition: "state", entity_id: eid("device_tracker", "location"), state: "home" };
    const branch = (id, d, extra, seq) => ({
      conditions: [{ condition: "trigger", id }, { condition: "time", weekday: days(d) }].concat(extra),
      sequence: seq,
    });
    const triggers = [], choose = [];
    if (s.kind === "charge") {
      if (s.start !== null) {
        triggers.push({ trigger: "time", at: hhmmss(s.start), id: "start" });
        choose.push(branch("start", s.days, s.homeOnly ? [atHome] : [],
          [{ action: "switch.turn_on", target: { entity_id: chargeSwitch }, continue_on_error: true }]));
      }
      if (s.end !== null) {
        // An overnight window ends on the following day.
        const endDays = s.start !== null && s.end <= s.start ? shiftDays(s.days, 1) : s.days;
        triggers.push({ trigger: "time", at: hhmmss(s.end), id: "end" });
        choose.push(branch("end", endDays, s.homeOnly ? [atHome] : [],
          [{ action: "switch.turn_off", target: { entity_id: chargeSwitch }, continue_on_error: true }]));
      }
    } else {
      // Start climate `lead` minutes before departure; switch it off again 30 minutes after
      // departure unless the car is being driven.
      const startMin = s.time - s.lead;
      const startDays = startMin < 0 ? shiftDays(s.days, -1) : s.days;
      const stopMin = s.time + 30;
      const stopDays = stopMin >= 1440 ? shiftDays(s.days, 1) : s.days;
      const seq = [];
      if (!isNaN(s.temp)) seq.push({ action: "climate.set_temperature", target: { entity_id: climate }, data: { temperature: s.temp }, continue_on_error: true });
      seq.push({ action: "climate.turn_on", target: { entity_id: climate }, continue_on_error: true });
      triggers.push({ trigger: "time", at: hhmmss(startMin), id: "start" });
      triggers.push({ trigger: "time", at: hhmmss(stopMin), id: "stop" });
      choose.push(branch("start", startDays, s.homeOnly ? [atHome] : [], seq));
      choose.push(branch("stop", stopDays,
        [{ condition: "not", conditions: [{ condition: "state", entity_id: eid("sensor", "shift_state"), state: ["d", "r", "n"] }] }],
        [{ action: "climate.turn_off", target: { entity_id: climate }, continue_on_error: true }]));
    }
    const meta = { kind: s.kind, name: s.name, days: s.days, homeOnly: !!s.homeOnly };
    if (s.kind === "charge") { meta.start = s.start; meta.end = s.end; }
    else { meta.time = s.time; meta.lead = s.lead; meta.temp = isNaN(s.temp) ? null : s.temp; }
    return {
      alias: "Tesla Status · " + (s.kind === "charge" ? "Charging" : "Departure") + " · " + s.name,
      description: "Created by the Tesla Status app for " + prefix() + ". Edit it from the app's Schedule tab.",
      mode: "single",
      initial_state: !!s.enabled,
      variables: { tesla_status: meta },
      triggers,
      conditions: [],
      actions: [{ choose }],
    };
  }
  // Re-saving reloads the automation with initial_state = on/off, which both switches it now and
  // keeps that choice across HA restarts.
  function haSave(s, done) {
    const id = s.id || haIdPrefix() + s.kind + "_" + Date.now();
    request("POST", "/api/config/automation/config/" + encodeURIComponent(id), haConfig(s), (status, d) => {
      if (status !== 200) return done(false, haError(status, d));
      done(true, "");
      reloadSoon.restart(1200);
    });
  }
  function haRemove(s, done) {
    request("DELETE", "/api/config/automation/config/" + encodeURIComponent(s.id), null, (status, d) => {
      if (status !== 200) return done(false, haError(status, d));
      done(true, "");
      reloadSoon.restart(1200);
    });
  }

  // Car schedules (Tessie / Teslemetry)
  function cloudList() {
    fleet("GET", "/vehicle_data?endpoints=" + encodeURIComponent("charge_schedule_data;preconditioning_schedule_data") + "&use_cache=true", null, (status, d) => {
      if (status === 408) { S.loading = false; S.error = "The car is asleep. Wake it to load its schedules."; return changed(); }
      if (status !== 200 || !d || !d.response) { S.loading = false; S.error = httpError(status, d); return changed(); }
      const r = d.response, out = [];
      for (const c of (r.charge_schedule_data || {}).charge_schedules || [])
        out.push({ id: c.id, kind: "charge", name: c.name || "Charging", enabled: !!c.enabled, days: c.days_of_week || 0,
          start: c.start_enabled ? c.start_time : null, end: c.end_enabled ? c.end_time : null,
          oneTime: !!c.one_time, lat: c.latitude, lon: c.longitude });
      for (const p of (r.preconditioning_schedule_data || {}).precondition_schedules || [])
        out.push({ id: p.id, kind: "precondition", name: p.name || "Departure", enabled: !!p.enabled, days: p.days_of_week || 0,
          time: p.precondition_time, oneTime: !!p.one_time, lat: p.latitude, lon: p.longitude });
      finish(out);
    });
  }
  const teslaDays = (bits) => ((bits & 127) === 127 ? "All" : S.daysList(bits).map((i) => dayNames[i]).join(","));
  function cloudSave(s, done) {
    // A schedule applies at a location; new ones use where the car is now.
    let lat = s.lat, lon = s.lon;
    if (s.id === null || isNaN(lat)) { const m = T.model(); lat = m.lat; lon = m.lon; }
    if (isNaN(lat)) return done(false, "The car's location is unknown, so the schedule can't be placed.");
    const body = { name: s.name, days_of_week: teslaDays(s.days), enabled: !!s.enabled, lat, lon, one_time: !!s.oneTime };
    if (s.id !== null) body.id = s.id;
    let cmd;
    if (s.kind === "charge") {
      cmd = "add_charge_schedule";
      body.start_enabled = s.start !== null;
      body.end_enabled = s.end !== null;
      if (s.start !== null) body.start_time = s.start;
      if (s.end !== null) body.end_time = s.end;
    } else {
      cmd = "add_precondition_schedule";
      body.precondition_time = s.time;
    }
    cloudCommand(cmd, body, done);
  }
  function cloudRemove(s, done) {
    cloudCommand(s.kind === "charge" ? "remove_charge_schedule" : "remove_precondition_schedule", { id: s.id }, done);
  }
  function cloudCommand(cmd, body, done) {
    fleet("POST", "/command/" + cmd, body, (status, d) => {
      const good = status === 200 && d && (!d.response || d.response.result !== false);
      done(good, good ? "" : (d && d.response && d.response.reason) || httpError(status, d));
      if (good) reloadSoon.restart(1200);
    });
  }

  // ---------- car picture and settings ----------
  T.carImageUrl = function () {
    const c = T.cfg;
    if (!c.useRender || !c.paintCode) return "";
    const codes = [c.trimCode, c.paintCode, c.wheelCode, c.interiorCode].filter((x) => x);
    return "https://static-assets.tesla.com/configurator/compositor?context=design_studio_2&options="
      + codes.map((x) => "$" + x).join(",") + "&view=STUD_3QTR&model=" + (c.carModel || "my") + "&size=1440&bkba_opt=1";
  };
  // Saves and reconnects if anything about the connection changed.
  T.saveSettings = async function (next, tokenChanged) {
    const prev = T.cfg;
    T.cfg = await invoke("save_settings", { settings: next });
    if (tokenChanged || ["backend", "haUrl", "vehiclePrefix", "vehicleId"].some((k) => prev[k] !== T.cfg[k])) T.reconnect();
    else changed();
  };

  T.start = async function () {
    T.cfg = await invoke("get_settings");
    await listen("reconnect", () => T.reconnect());
    await listen("panel", (e) => {
      T.expanded = !!e.payload;
      if (T.expanded) {
        loadHistory();
        if (!isHA()) refreshSoon();
      }
      changed();
    });
    readLocalHistory();
    loadToken();
  };
})();
