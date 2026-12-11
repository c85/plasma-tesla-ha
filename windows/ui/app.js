// Panel views, ported from the widget's FullView, CarRender, ScheduleView and settings page. The data
// and logic live in core.js (window.T); this file only renders and turns clicks into T calls.
(() => {
  const { invoke } = window.__TAURI__.core;
  const root = document.getElementById("app");
  const S = T.schedules;

  // UI-only state.
  const ui = {
    view: "main",          // "main" | "settings"
    tab: "overview",
    armed: "",             // two-step confirmation for risky actions (unlock, wake, garage, trunks)
    editing: null,         // a copy of the schedule being edited
    confirmDelete: false,
    draft: null,           // settings being edited
    tokenStatus: "",
    tokenSaved: false,
    imgFailed: {},
    version: "",           // the app's, for About
  };
  // Who made the app, for About (the same on the Mac and Linux).
  const ABOUT = {
    developer: "Christopher Martin",
    github: "https://github.com/c85",
    linkedin: "https://www.linkedin.com/in/chrismartin30/",
  };
  let disarmTimer = null;
  function confirmed(key, needed) {
    if (!needed || ui.armed === key) { ui.armed = ""; return true; }
    ui.armed = key;
    clearTimeout(disarmTimer);
    disarmTimer = setTimeout(() => { ui.armed = ""; T.onChange(); }, 4000);
    render();
    return false;
  }

  // ---- tiny DOM helper -------------------------------------------------------------------------
  function h(tag, props, ...kids) {
    const el = document.createElement(tag);
    for (const [k, v] of Object.entries(props || {})) {
      if (v == null || v === false) continue;
      if (k === "class") el.className = v;
      else if (k === "value" || k === "checked" || k === "disabled") el[k] = v;
      else if (k.startsWith("on")) el.addEventListener(k.slice(2), v);
      else el.setAttribute(k, v === true ? "" : v);
    }
    for (const kid of kids.flat(Infinity)) {
      if (kid == null || kid === false) continue;
      el.append(kid);
    }
    return el;
  }
  const fmt = (v, digits, u) => (v == null || isNaN(v) ? "–" : Number(v).toFixed(digits) + (u ? " " + u : ""));
  const stat = (label, value) => h("div", { class: "stat" }, h("span", { class: "lbl" }, label), h("span", { class: "val" }, value));
  const live = () => T.connState === "live";
  const errMsg = (e) => (e && e.message) || String(e);
  // A Fluent icon (icons.js), or a GitHub/LinkedIn mark, drawn in the text colour.
  function icon(name) {
    const brand = !Icons[name];
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    svg.setAttribute("viewBox", brand ? "0 0 24 24" : "0 0 20 20");
    svg.setAttribute("class", "icon");
    svg.setAttribute("aria-hidden", "true");
    const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
    path.setAttribute("d", brand ? BrandIcons[name] : Icons[name]);
    if (brand) path.setAttribute("fill-rule", "evenodd");
    svg.append(path);
    return svg;
  }
  // A button with an icon and a label (or only an icon: give it a title, which is also its name).
  function btn(name, label, props = {}) {
    const p = { ...props, class: "ic" + (props.class ? " " + props.class : "") };
    if (!label && p.title) p["aria-label"] = p.title;
    return h("button", p, icon(name), label && h("span", { class: "label" }, label));
  }
  // A command button: disabled while not connected or while its own command runs, and highlighted
  // while it waits for a confirming second click (armedKey).
  function act(name, label, busyKey, onclick, extra = {}, armedKey = "") {
    return btn(name, label, { disabled: !live() || T.isBusy(busyKey), onclick,
      "aria-pressed": armedKey ? String(ui.armed === armedKey) : null, ...extra });
  }
  const openUrl = (url) => invoke("open_url", { url }).catch(() => {});

  // ---- light and dark --------------------------------------------------------------------------
  // "system" follows Windows; the sun/moon button and Settings pick light or dark.
  const systemDark = window.matchMedia("(prefers-color-scheme: dark)");
  const isDark = () => document.documentElement.dataset.theme === "dark";
  function applyTheme() {
    const mode = (T.cfg && T.cfg.appearance) || "system";
    const dark = mode === "dark" || (mode === "system" && systemDark.matches);
    document.documentElement.dataset.theme = dark ? "dark" : "light";
  }
  systemDark.addEventListener("change", () => { applyTheme(); if (ui.view !== "settings") render(); });
  async function setAppearance(mode) {
    try { await T.saveSettings({ ...T.cfg, appearance: mode }, false); } catch (e) { /* keeps the old one */ }
    render();
  }

  // ---- locale helpers --------------------------------------------------------------------------
  const fmtClock = (min) => {
    if (min === null || min === undefined || isNaN(min)) return "–";
    const m = ((min % 1440) + 1440) % 1440;
    return new Date(2000, 0, 1, Math.floor(m / 60), m % 60).toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
  };
  const dayName = (i, style) => new Date(2023, 0, 1 + i).toLocaleDateString([], { weekday: style }); // 2023-01-01 was a Sunday
  const firstDay = (() => {
    try {
      const l = new Intl.Locale(navigator.language);
      const wi = l.getWeekInfo ? l.getWeekInfo() : l.weekInfo;
      return wi ? wi.firstDay % 7 : 0;
    } catch (e) { return 0; }
  })();
  const toHHMM = (min) => String(Math.floor(min / 60)).padStart(2, "0") + ":" + String(min % 60).padStart(2, "0");
  const fromHHMM = (v) => { const [a, b] = v.split(":").map(Number); return isNaN(a) ? null : a * 60 + (b || 0); };

  // ---- not connected ---------------------------------------------------------------------------
  function placeholder() {
    const needsSetup = T.connState === "notoken" || T.connState === "setup";
    const title = needsSetup ? "Connect your Tesla" : T.connState === "error" ? `Can't connect to ${T.sourceName()}` : `Connecting to ${T.sourceName()}…`;
    return h("div", { class: "placeholder" },
      icon(T.connState === "error" ? "warning" : "car"),
      h("h2", null, title),
      T.lastError && h("p", null, T.lastError),
      h("div", { class: "row" },
        h("button", { class: "ic", onclick: openSettings }, icon("settings"), "Open settings…"),
        !needsSetup && btn("retry", "Retry", { onclick: () => T.reconnect() })));
  }

  // ---- header and footer -----------------------------------------------------------------------
  function header(m) {
    const pill = (m.awake || m.asleep || m.usingCache) && h("span", { class: "pill" + (m.awake && !m.usingCache ? " on" : "") },
      m.awake && !m.usingCache ? "Online"
        : m.usingCache ? `Last known · ${T.ago(m.dataAsOf)} old`
        : m.stale ? `Asleep · data ${T.ago(m.dataAsOf)} old`
        : "Asleep");
    return h("header", null,
      h("div", { class: "title" },
        h("div", { class: "name" }, h("h1", null, m.carName), pill),
        h("div", { class: "sub ellipsis" }, m.statusLine)),
      // Same as the Mac and Linux versions: power icon and "Wake", highlighted while it waits
      // for the confirming second click.
      !m.awake && T.has("button", "wake") && btn("power", ui.armed === "wake" ? "Wake?" : "Wake", {
        "aria-pressed": String(ui.armed === "wake"), disabled: !live() || T.isBusy("wake"),
        title: "Wake the car to refresh its data (click twice)",
        onclick: () => { if (confirmed("wake", true)) T.wake(); },
      }),
      btn(isDark() ? "moon" : "sun", "", { class: "theme sq", title: isDark() ? "Switch to light mode" : "Switch to dark mode",
        onclick: () => setAppearance(isDark() ? "light" : "dark") }),
      btn("settings", "", { class: "ghost sq", title: "Settings", onclick: openSettings }));   // sq: as tall as the sun/moon, so they line up
  }
  function footer(m) {
    const v = T.attr("update", "update", "installed_version");
    const latest = T.attr("update", "update", "latest_version");
    let sw = v ? `Software ${v}` : "";
    if (T.sv("update", "update") === "on" && latest) sw += ` · ${latest} available`;
    let upd = "";
    if (m.stale) upd = `data from ${T.ago(m.dataAsOf)} ago`;
    else {
      let t = 0;
      for (const id in T.st) if (id.indexOf(".") > 0 && id !== "zone.home" && T.st[id].lu > t) t = T.st[id].lu;
      upd = t ? (T.ago(t) === "now" ? "updated just now" : `updated ${T.ago(t)} ago`) : "";
    }
    return h("footer", null,
      btn("info", "", { class: "ghost", title: "About Tesla Status", onclick: () => { ui.view = "about"; render(); } }),
      h("span", { class: "ellipsis" }, sw), h("span", { class: "spacer" }), h("span", null, upd),
      h("span", { class: "dot" + (live() ? " on" : ""), title: live() ? "Connected" : "Not connected" }));
  }

  // ---- overview --------------------------------------------------------------------------------
  // Tesla's configurator render (cropped to the car), or the drawn top-down car without one.
  let imgCache = { url: "", el: null };
  function carCard(m) {
    const tires = {};
    for (const [k, long] of [["fl", "front_left"], ["fr", "front_right"], ["rl", "rear_left"], ["rr", "rear_right"]]) {
      const v = T.num("sensor", "tire_pressure_" + long);
      if (!isNaN(v)) tires[k] = v.toFixed(T.unit("sensor", "tire_pressure_" + long) === "bar" ? 1 : 0);
    }
    const url = T.carImageUrl();
    const useImg = url && !ui.imgFailed[url];
    const badge = (text, tone, name) => h("span", { class: "badge " + (tone || "") }, name && icon(name), text);
    let pic;
    if (useImg) {
      if (imgCache.url !== url) {
        const img = h("img", { class: "render", alt: "Your car", referrerpolicy: "no-referrer" });
        img.addEventListener("error", () => { ui.imgFailed[url] = true; render(); });
        img.src = url;
        imgCache = { url, el: img };
      }
      pic = imgCache.el;
    } else {
      const open = {};
      for (const o of m.openings) open[o.key] = true;
      pic = h("canvas", { class: "cartop", "aria-label": "Car outline" });
      requestAnimationFrame(() => Draw.carTop(pic, { color: T.cfg.paintColor, open, tires, tireWarn: m.tireWarn, plugged: m.pluggedIn, charging: m.charging }));
    }
    const unit = T.unit("sensor", "tire_pressure_front_left") || "psi";
    return h("div", { class: "car" },
      h("div", { class: "badges" },
        m.driving && badge("Driving", "good", "car"),
        m.bodyKnown && badge(m.locked ? "Locked" : "Unlocked", m.locked ? "" : "warn", m.locked ? "lock" : "unlock"),
        m.sentry && badge("Sentry", "", "record"),
        m.pluggedIn && badge(m.charging ? "Charging" : "Plugged in", m.charging ? "good" : "", m.charging ? "bolt" : "plug")),
      // Negative delay keeps the motion continuous across re-renders, which rebuild the DOM.
      h("div", { class: "pic" + (m.driving ? " moving" : ""), style: m.driving ? `animation-delay:-${Date.now() % 1200}ms` : null }, pic),
      useImg && m.openings.length > 0 && h("div", { class: "badges" }, m.openings.map((o) => badge(`${o.label} open`, "warn", "warning"))),
      useImg && Object.keys(tires).length > 0 && h("div", { class: "tires" + (m.tireWarn ? " warn" : "") },
        ["fl", "fr", "rl", "rr"].map((k) => h("span", null, h("i", null, k.toUpperCase()), " ", tires[k] || "–")), h("i", null, unit)));
  }

  function overview(m) {
    const ring = h("canvas", { class: "ring", "aria-hidden": "true" });
    requestAnimationFrame(() => Draw.batteryRing(ring, isNaN(m.battery) ? 0 : m.battery, m.chargeLimit, m.charging));
    const top = h("div", { class: "top" + (m.stale ? " stale" : "") },
      h("div", { class: "ringbox", role: "img", "aria-label": `Battery ${isNaN(m.battery) ? "unknown" : Math.round(m.battery) + " percent"}` },
        ring,
        h("div", { class: "ringtext" },
          h("div", { class: "pct" + (m.driving ? " good" : "") }, isNaN(m.battery) ? "–" : Math.round(m.battery) + "%"),
          h("div", null, m.fmtRange),
          !isNaN(m.chargeLimit) && h("div", { class: "small" }, `limit ${Math.round(m.chargeLimit)}%`))),
      carCard(m));

    const warn = m.warnings.length > 0 && h("div", { class: "msg warn" }, icon("warning"),
      h("span", null, m.warnings.join(" · ")),
      m.hotCabin && h("button", { onclick: () => T.climateOnNow() }, "Cool it down"));

    let charge = null;
    if (m.pluggedIn) {
      const s = m.chargingState;
      const left = T.untilIso(T.sv("sensor", "time_to_full_charge"));
      const title = m.charging ? "Charging" + (m.fastCharging ? " · " + m.fastCharger : "") + (left ? ` · ${left} left` : "")
        : s === "complete" ? "Charge complete" : s === "stopped" ? "Plugged in · stopped" : s === "no_power" ? "Plugged in · no power" : "Plugged in";
      // Full 0-100 track so the knob sits where the % is; Tesla's minimum limit is 50.
      const limitVal = h("span", { class: "limitval" }, (isNaN(m.chargeLimit) ? 80 : Math.round(m.chargeLimit)) + "%");
      const slider = h("input", {
        type: "range", min: "0", max: "100", step: "1", "aria-label": "Charge limit",
        value: String(isNaN(m.chargeLimit) ? 80 : m.chargeLimit), disabled: !live() || T.isBusy("limit"),
        oninput: (e) => { if (+e.target.value < 50) e.target.value = 50; limitVal.textContent = e.target.value + "%"; },
        onchange: (e) => { if (+e.target.value !== m.chargeLimit) T.setChargeLimit(+e.target.value); },
      });
      charge = h("section", { class: "card" },
        h("div", { class: "card-title" }, icon("bolt"), h("span", { class: "ellipsis" }, title)),
        h("div", { class: "grid4" },
          stat("Power", fmt(T.num("sensor", "charger_power"), 1, "kW")),
          stat("Added", fmt(m.energyAdded, 1, "kWh")),
          stat("Cost", m.costApplies ? "≈ " + T.money(m.sessionCost) : m.fastCharging ? "Billed by Tesla" : "Away"),
          stat("Rate", fmt(T.num("sensor", "charge_rate"), 0, T.unit("sensor", "charge_rate")))),
        h("div", { class: "row" }, h("span", { class: "lbl" }, "Limit"), slider, limitVal,
          btn(m.charging ? "stop" : "play", m.charging ? "Stop" : "Start",
            { disabled: !live() || T.isBusy("charge") || s === "disconnected" || s === "complete", onclick: () => T.toggleCharging() })));
    }

    const drive = (m.driving || T.ok(T.sv("sensor", "time_to_arrival"))) && h("section", { class: "card" },
      T.ok(T.sv("sensor", "destination")) && h("div", { class: "card-title" }, icon("location"), h("span", { class: "ellipsis" }, "To " + T.sv("sensor", "destination"))),
      h("div", { class: "grid4" },
        stat("Speed", fmt(T.num("sensor", "speed"), 0, T.unit("sensor", "speed"))),
        stat("Power", fmt(T.num("sensor", "power"), 0, "kW")),
        stat("Arrival", T.untilIso(T.sv("sensor", "time_to_arrival")) || "–"),
        stat("On arrival", fmt(T.num("sensor", "state_of_charge_at_arrival"), 0, "%"))));

    const odo = T.ok(T.sv("sensor", "odometer"));
    const stats = h("div", { class: "grid4" + (m.stale ? " stale" : "") },
      stat("Inside", fmt(m.insideTemp, 0, m.tempUnit)),
      stat("Outside", fmt(T.num("sensor", "outside_temperature"), 0, m.tempUnit)),
      stat("Climate", !m.climateOn ? "Off" : (m.climatePreset !== "off" ? T.cap(m.climatePreset) + " · " : "") + fmt(m.targetTemp, 0, "°")),
      odo ? stat("Odometer", Math.round(T.num("sensor", "odometer")).toLocaleString() + " " + T.unit("sensor", "odometer"))
        : stat("Sentry", m.sentry ? "On" : "Off"));

    const lockE = T.eid("lock", "lock"), frunkE = T.eid("cover", "frunk"), trunkE = T.eid("cover", "trunk");
    const unlockLabel = ui.armed === "unlock" ? "Confirm unlock" : "Unlock";
    const askUnlock = () => confirmed("unlock", T.cfg.confirmUnlock);
    const frunkOpen = m.bodyKnown && T.sv("cover", "frunk") === "open";
    const trunkOpen = m.bodyKnown && T.sv("cover", "trunk") === "open";
    const trunkLabel = ui.armed === "trunk" ? "Confirm trunk" : "Open trunk";
    const openTrunk = () => { if (confirmed("trunk", true)) T.callService("cover", "open_cover", trunkE, null, "trunk"); };
    const closeTrunk = () => T.callService("cover", "close_cover", trunkE, null, "trunk");
    const buttons = h("div", { class: "actions" },
      // Lock state known: one toggle. Unknown (no report since an HA reload): both, so the car is never uncontrollable.
      m.bodyKnown
        ? act(m.locked ? "unlock" : "lock", m.locked ? unlockLabel : "Lock", "lock", () => {
            if (!m.locked) T.callService("lock", "lock", lockE, null, "lock");
            else if (askUnlock()) T.callService("lock", "unlock", lockE, null, "lock");
          }, {}, m.locked ? "unlock" : "")
        : [act("lock", "Lock", "lock", () => T.callService("lock", "lock", lockE, null, "lock")),
           act("unlock", unlockLabel, "lock", () => { if (askUnlock()) T.callService("lock", "unlock", lockE, null, "lock"); }, {}, "unlock")],
      act("temperature", m.climateOn ? "Climate off" : "Climate on", "climate", () => T.toggleClimate()),
      act("video", m.sentry ? "Sentry off" : "Sentry on", "sentry", () => T.toggleSentry()),
      act("plug", T.sv("cover", "charge_port_door") === "open" ? "Close port" : "Open port", "port", () => T.toggleChargePort()),
      // The frunk can only be opened remotely (it's closed by hand).
      act("up", frunkOpen ? "Frunk open" : ui.armed === "frunk" ? "Confirm frunk" : "Open frunk", "frunk",
        () => { if (confirmed("frunk", true)) T.callService("cover", "open_cover", frunkE, null, "frunk"); }, frunkOpen ? { disabled: true } : {}, "frunk"),
      // Power liftgate: open and close; state unknown -> both.
      m.bodyKnown ? act(trunkOpen ? "down" : "up", trunkOpen ? "Close trunk" : trunkLabel, "trunk", trunkOpen ? closeTrunk : openTrunk, {}, trunkOpen ? "" : "trunk")
        : [act("up", trunkLabel, "trunk", openTrunk, {}, "trunk"), act("down", "Close trunk", "trunk", closeTrunk)],
      act("flashlight", "Flash lights", "flash", () => T.flashLights()),
      m.nearHome && T.has("button", "homelink") &&
        act("home", ui.armed === "garage" ? "Confirm garage" : "Garage", "homelink", () => { if (confirmed("garage", true)) T.homelink(); }, {}, "garage"));

    return [top, warn, charge, drive, stats, buttons];
  }

  // ---- climate ---------------------------------------------------------------------------------
  function climate(m) {
    const tempBusy = !live() || isNaN(m.targetTemp) || T.isBusy("temp");
    const presets = T.attr("climate", "climate", "preset_modes") || [];
    const heaters = [["seat_heater_front_left", "Driver seat"], ["seat_heater_front_right", "Passenger"], ["steering_wheel_heater", "Wheel"]]
      .filter(([k]) => T.has("select", k) || T.has("switch", k));
    const defrost = T.isOn("switch", "defrost");
    return [
      h("div", { class: "row climate-top" },
        h("div", null, h("div", { class: "lbl" }, "Inside"),
          h("div", { class: "big" + (m.hotCabin ? " hot" : "") }, fmt(m.insideTemp, 0, "") + "°"),
          h("div", { class: "lbl" }, `Outside ${fmt(T.num("sensor", "outside_temperature"), 0, "")}°`)),
        h("span", { class: "spacer" }),
        btn("subtract", "", { class: "sq", disabled: tempBusy, title: "Cooler", onclick: () => T.setTemp(m.targetTemp - 1) }),
        h("div", { class: "center" }, h("div", { class: "lbl" }, "Set to"), h("div", { class: "big" }, fmt(m.targetTemp, 0, "") + "°")),
        btn("add", "", { class: "sq", disabled: tempBusy, title: "Warmer", onclick: () => T.setTemp(m.targetTemp + 1) }),
        h("label", { class: "switch", title: m.climateOn ? "Turn climate off" : "Turn climate on" },
          h("input", { type: "checkbox", role: "switch", checked: m.climateOn, disabled: !live() || T.isBusy("climate"), onchange: () => T.toggleClimate(), "aria-label": "Climate" }),
          h("span", null))),
      m.hotCabin && h("div", { class: "msg bad" }, icon("temperature"), h("span", null, `Cabin is above ${Math.round(m.hotThreshold)}${m.tempUnit} with climate off.`),
        h("button", { onclick: () => T.climateOnNow() }, "Cool it down")),
      h("div", { class: "lbl" }, "Mode"),
      h("div", { class: "seg" }, [["off", "Normal", "temperature"], ["keep", "Keep", "clock"], ["dog", "Dog", "dog"], ["camp", "Camp", "tent"]]
        .filter(([k]) => k === "off" || presets.indexOf(k) >= 0)
        .map(([k, label, name]) => btn(name, label, {
          "aria-pressed": String(m.climateOn && m.climatePreset === k), disabled: !live() || T.isBusy("climate"), onclick: () => T.setPreset(k),
        }))),
      h("div", { class: "lbl" }, "Heaters"),
      h("div", { class: "seg" },
        heaters.map(([k, label]) => {
          const level = T.heaterLevel(k);
          return h("button", {
            "aria-pressed": String(T.ok(level) && level !== "off"), disabled: !live() || T.isBusy(k),
            title: "Click to cycle off → low → medium → high", onclick: () => T.cycleSelect(k),
          }, label, h("br"), h("small", null, T.ok(level) ? T.cap(level) : "–"));
        }),
        h("button", { "aria-pressed": String(defrost), disabled: !live() || T.isBusy("defrost"), onclick: () => T.toggleDefrost() },
          "Defrost", h("br"), h("small", null, defrost ? "On" : "Off"))),
      !m.awake && h("p", { class: "note" }, "The car is asleep; any climate command will wake it."),
    ];
  }

  // ---- schedule --------------------------------------------------------------------------------
  function fmtDays(bits, oneTime) {
    if (oneTime) return "Once";
    bits &= 127;
    if (bits === 127) return "Every day";
    if (bits === 62) return "Weekdays";
    if (bits === 65) return "Weekends";
    if (bits === 0) return "No days";
    return S.daysList(bits).map((i) => dayName(i, "short")).join(" ");
  }
  function summary(s) {
    if (s.kind === "precondition") return "Ready by " + fmtClock(s.time);
    if (s.start !== null && s.end !== null) return fmtClock(s.start) + " – " + fmtClock(s.end);
    if (s.start !== null) return "Start " + fmtClock(s.start);
    if (s.end !== null) return "Finish by " + fmtClock(s.end);
    return "–";
  }
  function placeLabel(s) {
    if (T.isHA()) return s.homeOnly ? "At home" : "";
    if (s.lat === undefined || isNaN(s.lat)) return "";
    const z = T.st["zone.home"];
    if (z && z.a && T.distance(s.lat, s.lon, z.a.latitude, z.a.longitude) < 300) return "Home";
    return "Other location";
  }
  const edit = (s) => { ui.editing = Object.assign({}, s); ui.confirmDelete = false; render(); };

  function schedule(m) {
    if (ui.editing) return scheduleEditor(m);
    // Load when the tab is first shown or the connection comes back.
    if (live() && !S.loaded && !S.loading && !S.error) setTimeout(() => S.refresh(), 0);
    const kinds = [["charge", "Charging", S.charge, "bolt"], ["precondition", "Departure", S.precondition, "temperature"]];
    return [
      h("p", { class: "note" }, T.isHA()
        ? "Run by Home Assistant automations, not the car's own schedules, so they won't appear in the Tesla app. Leave scheduled charging off in the app so the two don't conflict."
        : "The car's own schedules, the same ones the Tesla app shows."),
      S.error && h("div", { class: "msg warn" }, icon("warning"), h("span", null, S.error),
        !T.isHA() && !m.awake && btn("power", "Wake car", { onclick: () => { T.wake(); setTimeout(() => S.refresh(), 30000); } }),
        btn("retry", "Retry", { onclick: () => S.refresh() })),
      kinds.map(([kind, title, items, name]) => h("section", { class: "sched" },
        h("div", { class: "row" }, h("div", { class: "head spacer" }, icon(name), title),
          btn("add", "Add", { disabled: !live() || !S.loaded || items.length >= S.maxPerKind, onclick: () => edit(S.blank(kind)) })),
        S.loaded && items.length === 0 && h("p", { class: "note" }, kind === "charge" ? "No charging schedules" : "No departure schedules"),
        items.map((s) => h("div", { class: "item" + (s.enabled ? "" : " off") },
          h("div", { class: "spacer" },
            h("div", { class: "ellipsis" }, h("b", null, summary(s))),
            h("div", { class: "lbl ellipsis" }, [s.name, fmtDays(s.days, s.oneTime), placeLabel(s)].filter((x) => x).join(" · "))),
          S.busyId === String(s.id) && h("span", { class: "spinner", "aria-label": "Working" }),
          h("label", { class: "switch", title: s.enabled ? "On" : "Off" },
            h("input", { type: "checkbox", role: "switch", checked: s.enabled, disabled: S.busyId !== "", "aria-label": `${s.name} on`, onchange: (e) => S.setEnabled(s, e.target.checked) }),
            h("span", null)),
          btn("edit", "", { class: "sq", title: "Edit", disabled: S.busyId !== "", onclick: () => edit(s) }))))),
      S.loading && h("p", { class: "note" }, h("span", { class: "spinner" }), " Loading schedules…"),
    ];
  }

  function scheduleEditor(m) {
    const e = ui.editing;
    const isCharge = e.kind === "charge";
    const set = (k, v) => { e[k] = v; };
    const setR = (k, v) => { e[k] = v; render(); };
    const timeIn = (key, fallback, enabled = true) => h("input", {
      type: "time", step: "900", value: toHHMM(e[key] !== null && e[key] !== undefined ? e[key] : fallback), disabled: !enabled,
      oninput: (ev) => { const v = fromHHMM(ev.target.value); if (v !== null) set(key, v); },
    });
    const toggleTime = (key, label, fallback) => h("div", { class: "row" },
      h("label", { class: "check" }, h("input", { type: "checkbox", checked: e[key] !== null, onchange: (ev) => setR(key, ev.target.checked ? fallback : null) }), label),
      timeIn(key, fallback, e[key] !== null));
    const lo = T.attr("climate", "climate", "min_temp") || 59, hi = T.attr("climate", "climate", "max_temp") || 82;
    const canSave = S.busyId === "" && (e.name || "").trim() && (e.days & 127) !== 0 && (!isCharge || e.start !== null || e.end !== null);
    let note;
    if (T.isHA()) {
      note = !isCharge ? "Home Assistant turns climate on before the departure time, and off again 30 minutes after it unless you're driving."
        : e.end !== null ? "Home Assistant turns charging on at the start time and off at the stop time. The car still stops at its charge limit."
        : "Home Assistant turns charging on at the start time; the car stops at its charge limit.";
    } else {
      const where = e.id === null || isNaN(e.lat) ? `where the car is now (${m.locationLabel || "unknown location"})` : placeLabel(e);
      note = `The car uses this schedule only at a location: ${where}.`;
    }
    return h("div", { class: "form" },
      h("b", null, (e.id === null ? "New " : "Edit ") + (isCharge ? "charging schedule" : "departure schedule")),
      h("input", { type: "text", value: e.name || "", maxlength: "40", placeholder: "Name", "aria-label": "Name", oninput: (ev) => set("name", ev.target.value) }),
      h("div", { class: "days" }, [0, 1, 2, 3, 4, 5, 6].map((i) => {
        const day = (firstDay + i) % 7, on = (e.days & (1 << day)) !== 0;
        return h("button", { "aria-pressed": String(on), title: dayName(day, "long"), onclick: () => setR("days", on ? e.days & ~(1 << day) : e.days | (1 << day)) }, dayName(day, "narrow"));
      })),
      isCharge ? [toggleTime("start", "Start at", 23 * 60), toggleTime("end", "Stop at", 6 * 60)]
        : [h("div", { class: "row" }, h("span", { class: "lbl" }, "Ready by"), timeIn("time", 7 * 60 + 30)),
          T.isHA() && h("div", { class: "row" }, h("span", { class: "lbl" }, "Warm up (min)"),
            h("input", { type: "number", min: "5", max: "60", step: "5", value: String(e.lead || 20), oninput: (ev) => set("lead", Math.max(5, Math.min(60, +ev.target.value || 20))) })),
          T.isHA() && h("div", { class: "row" },
            h("label", { class: "check" }, h("input", { type: "checkbox", checked: !isNaN(e.temp), onchange: (ev) => setR("temp", ev.target.checked ? (isNaN(m.targetTemp) ? (m.tempUnit === "°C" ? 21 : 70) : m.targetTemp) : NaN) }), "Set to"),
            h("input", { type: "number", min: String(lo), max: String(hi), step: m.tempUnit === "°C" ? "0.5" : "1", disabled: isNaN(e.temp), value: isNaN(e.temp) ? "" : String(e.temp),
              oninput: (ev) => { const v = parseFloat(ev.target.value); if (!isNaN(v)) set("temp", v); } }),
            h("span", { class: "lbl" }, m.tempUnit))],
      T.isHA() && h("label", { class: "check" }, h("input", { type: "checkbox", checked: !!e.homeOnly, onchange: (ev) => set("homeOnly", ev.target.checked) }), "Only when the car is at home"),
      h("p", { class: "note" }, note),
      S.error && h("div", { class: "msg warn" }, icon("warning"), h("span", null, S.error)),
      h("div", { class: "row" },
        e.id !== null && btn("delete", ui.confirmDelete ? "Really delete?" : "Delete", { "aria-pressed": String(ui.confirmDelete), disabled: S.busyId !== "", onclick: () => {
          if (!ui.confirmDelete) { ui.confirmDelete = true; return render(); }
          S.remove(e, (good) => { if (good) { ui.editing = null; render(); } });
        } }),
        h("span", { class: "spacer" }),
        S.busyId !== "" && h("span", { class: "spinner" }),
        h("button", { onclick: () => { ui.editing = null; S.error = ""; render(); } }, "Cancel"),
        btn("checkmark", "Save", { class: "primary", disabled: !canSave, onclick: () => {
          const s = Object.assign({}, e, { name: e.name.trim() });
          S.save(s, (good) => { if (good) { ui.editing = null; render(); } });
        } })));
  }

  // ---- history ---------------------------------------------------------------------------------
  function history(m) {
    const hist = T.history, pts = hist.battery;
    let used = 0, gained = 0;
    for (let i = 1; i < pts.length; i++) {
      const d = pts[i].v - pts[i - 1].v;
      if (d < 0) used -= d; else gained += d;
    }
    const graph = h("canvas", { class: "graph", "aria-label": "Battery level over time" });
    requestAnimationFrame(() => Draw.historyGraph(graph, hist, T.historyHours, m.chargeLimit));
    const range = (hours, label) => h("button", { "aria-pressed": String(T.historyHours === hours), onclick: () => T.loadHistory(hours) }, label);
    return [
      h("div", { class: "row" }, h("b", { class: "spacer" }, "Battery level"), T.historyLoading && h("span", { class: "spinner" }), range(24, "24 h"), range(168, "7 days")),
      graph,
      h("div", { class: "grid4 fit-last" },
        stat("Used", Math.round(used) + "%"),
        stat("Charged", Math.round(gained) + "%"),
        stat("Sessions", String(hist.charging.length)),
        stat("Last session", isNaN(m.energyAdded) ? "–" : fmt(m.energyAdded, 1, "kWh") + (m.atHome ? " · " + T.money(T.costOf(m.energyAdded)) : ""))),
      h("div", { class: "row lbl" }, h("span", { class: "swatch" }), "charging", h("span", { class: "spacer" }),
        `Home rate ${T.cfg.currency}${Number(T.cfg.electricityRate).toFixed(2)}/kWh`),
    ];
  }

  // ---- map -------------------------------------------------------------------------------------
  // The map element is kept between renders so tiles don't reload; it's redrawn when the car moves.
  let mapCache = { key: "", el: null };
  function mapTab(m) {
    const gmaps = () => openUrl(`https://www.google.com/maps?q=${m.lat},${m.lon}`);
    let box;
    if (isNaN(m.lat)) box = h("div", { class: "map empty" }, "No location yet");
    else {
      const key = [m.lat, m.lon, T.cfg.paintColor].join();
      if (mapCache.key !== key) {
        const el = h("div", { class: "map", role: "button", tabindex: "0", title: "Open in Google Maps", "aria-label": "Open location in Google Maps" });
        el.addEventListener("click", () => mapCache.open());
        el.addEventListener("keydown", (e) => (e.key === "Enter" || e.key === " ") && mapCache.open());
        mapCache = { key, el, drawn: false };
      }
      mapCache.open = gmaps;
      box = mapCache.el;
      if (!mapCache.drawn) {
        mapCache.drawn = true;
        requestAnimationFrame(() => drawMap(box, { lat: m.lat, lon: m.lon, zoom: 15, color: T.cfg.paintColor }));
      }
    }
    let where = "";
    if (!isNaN(m.lat)) {
      where = m.lat.toFixed(5) + ", " + m.lon.toFixed(5);
      if (!m.atHome && !isNaN(m.homeDistance)) {
        const km = m.rangeUnit === "km", d = m.homeDistance / (km ? 1000 : 1609.34);
        where += ` · ${d < 10 ? d.toFixed(1) : Math.round(d)} ${km ? "km" : "mi"} from home`;
      }
    }
    return [box, h("div", { class: "row" },
      h("div", { class: "spacer" }, h("b", { class: "ellipsis" }, m.locationLabel || "Unknown location"), h("div", { class: "lbl ellipsis" }, where)),
      btn("globe", "Google Maps", { disabled: isNaN(m.lat), onclick: gmaps }))];
  }

  // ---- main view -------------------------------------------------------------------------------
  function mainView() {
    const m = T.model();
    if (!m.hasData) return placeholder();
    const tabs = [["overview", "Overview"], ["climate", "Climate"], ["schedule", "Schedule"], ["history", "History"], ["map", "Map"]]
      .filter(([k]) => k !== "map" || T.cfg.showMap);
    if (!tabs.some(([k]) => k === ui.tab)) ui.tab = "overview";
    const body = { overview, climate, schedule, history, map: mapTab }[ui.tab](m);
    return h("div", { class: "shell" },
      header(m),
      h("nav", { role: "tablist" }, tabs.map(([k, label]) =>
        h("button", { role: "tab", "aria-selected": String(ui.tab === k), onclick: () => { ui.tab = k; render(); } }, label))),
      h("main", { class: "body tab-" + ui.tab }, body),
      footer(m));
  }

  // ---- about ---------------------------------------------------------------------------------------
  function aboutView() {
    const link = (name, label, url) => btn(name, label, { title: url, onclick: () => openUrl(url) });
    return h("div", { class: "shell" },
      h("div", { class: "about-head" },
        btn("back", "Back", { class: "ghost", onclick: () => { ui.view = "main"; render(); } }),
        h("h2", null, "About")),
      h("div", { class: "about" },
        h("img", { class: "tile", src: "app-icon.png", alt: "" }),   // the Mac app's icon, cropped to its square
        h("div", { class: "name" }, "Tesla Status"),
        h("div", { class: "lbl" }, ui.version ? `Version ${ui.version}` : ""),
        h("hr"),
        h("div", { class: "lbl" }, "DEVELOPER"),
        h("b", null, ABOUT.developer),
        h("div", { class: "links" }, link("github", "GitHub", ABOUT.github), link("linkedin", "LinkedIn", ABOUT.linkedin))));
  }

  // ---- settings --------------------------------------------------------------------------------
  const SOURCES = [
    ["ha", "Home Assistant", "In Home Assistant: your profile → Security → Long-lived access tokens → Create token. Works with the Tesla Fleet, Teslemetry and Tessie integrations."],
    ["tessie", "Tessie", "Tessie subscription required. Create a token at dash.tessie.com → Settings → API."],
    ["teslemetry", "Teslemetry", "Teslemetry subscription required. Create a token at teslemetry.com → Console. Commands need Teslemetry's virtual key installed on the car."],
    ["demo", "Demo car", "A made-up car, for trying the app without an account. Map tiles and the car picture still download."],
  ];
  // [name, colour for the drawn car, Tesla configurator paint code]
  const PAINTS = [
    ["Stealth Grey", "#5f6266", "PN01"], ["Diamond Black", "#1c1d20", "PX02"], ["Pearl White", "#e9e9e6", "PPSW"],
    ["Quicksilver", "#a7a9ac", "PN00"], ["Ultra Red", "#9e1b22", "PR01"], ["Deep Blue", "#1f3a63", "PPSB"],
    ["Solid Black", "#121212", "PBSB"], ["Midnight Silver", "#4b4e52", "PMNG"],
  ];
  const MODELS = [["my", "Model Y"], ["m3", "Model 3"], ["ms", "Model S"], ["mx", "Model X"]];

  async function checkToken() {
    const b = ui.draft.backend;
    ui.tokenStatus = b === "demo" ? "" : (await invoke("has_token", { backend: b }).catch(() => false)) ? "A token is saved in Windows Credential Manager." : "No token saved yet.";
    render();
  }
  function openSettings() {
    ui.draft = { ...T.cfg };
    ui.tokenSaved = false;
    ui.view = "settings";
    checkToken();
  }

  function settingsView() {
    const s = ui.draft;
    const isHA = s.backend === "ha", cloud = s.backend === "tessie" || s.backend === "teslemetry";
    const src = SOURCES.find((x) => x[0] === s.backend) || SOURCES[0];
    const help = (text) => h("p", { class: "note" }, text);
    const text = (key, label, extra = {}) => h("label", null, label,
      h("input", { type: "text", value: String(s[key] ?? ""), oninput: (e) => (s[key] = e.target.value), ...extra }));
    const number = (key, label, extra = {}) => h("label", null, label,
      h("input", { type: "number", value: String(s[key]), oninput: (e) => (s[key] = Number(e.target.value)), ...extra }));
    const check = (key, label) => h("label", { class: "check" },
      h("input", { type: "checkbox", checked: !!s[key], onchange: (e) => (s[key] = e.target.checked) }), label);
    const select = (value, options, onchange, label) => h("select", { onchange: (e) => onchange(e.target.value), "aria-label": label },
      options.map(([v, l]) => h("option", { value: v, selected: v === value }, l)));

    const tokenIn = h("input", { type: "password", placeholder: "Paste a new token", "aria-label": "API token", autocomplete: "off" });
    const saveToken = async () => {
      try {
        await invoke("save_token", { backend: s.backend, token: tokenIn.value });
        tokenIn.value = "";
        ui.tokenSaved = true;
        ui.tokenStatus = "Saved. Click Save below to connect.";
      } catch (e) { ui.tokenStatus = errMsg(e); }
      render();
    };
    tokenIn.addEventListener("keydown", (e) => e.key === "Enter" && saveToken());

    const m = T.model();
    const paintIdx = PAINTS.findIndex((p) => p[2] === s.paintCode);
    const msg = h("p", { class: "err" });
    const C = Math.round(((s.hotCabinThreshold - 32) * 5) / 9);

    return h("div", { class: "form settings" },
      h("h2", null, "Settings"),
      h("label", null, "Data source", select(s.backend, SOURCES.map(([k, l]) => [k, l]), (v) => { s.backend = v; checkToken(); }, "Data source")),
      help(src[2]),
      isHA && text("haUrl", "Home Assistant URL", { placeholder: "http://homeassistant.local:8123" }),
      s.backend !== "demo" && h("label", null, "API token", h("div", { class: "row" }, tokenIn, h("button", { onclick: saveToken }, "Save token"),
        h("button", { title: "Remove the saved token", onclick: async () => { await invoke("clear_token", { backend: s.backend }).catch(() => {}); ui.tokenSaved = true; checkToken(); } }, "Remove"))),
      ui.tokenStatus && help(ui.tokenStatus),
      isHA && text("vehiclePrefix", "Vehicle entity prefix", { placeholder: "Automatic" }),
      isHA && help('Leave empty to find the car automatically. With several cars, enter e.g. "my_car" for sensor.my_car_battery_level.'),
      isHA && T.cfg.haUrl && h("div", null, h("button", { onclick: () => openUrl(T.cfg.haUrl) }, "Open Home Assistant")),
      cloud && text("vehicleId", "Vehicle VIN", { placeholder: "First car on the account" }),
      cloud && h("label", null, "Home location", h("div", { class: "row" },
        h("span", { class: "spacer" }, s.homeLat ? `${Number(s.homeLat).toFixed(4)}, ${Number(s.homeLon).toFixed(4)}` : "Not set"),
        h("button", { disabled: isNaN(m.lat) || T.backend() !== s.backend, onclick: () => { s.homeLat = String(m.lat); s.homeLon = String(m.lon); render(); } }, "Use the car's location"),
        s.homeLat && h("button", { onclick: () => { s.homeLat = ""; s.homeLon = ""; render(); } }, "Clear"))),
      cloud && help("Park at home and use the car's location. Used for the garage button and home charging cost."),

      h("hr"),
      h("label", null, "Paint", h("div", { class: "row" },
        select(paintIdx >= 0 ? String(paintIdx) : "custom", PAINTS.map((p, i) => [String(i), p[0]]).concat([["custom", "Custom…"]]), (v) => {
          if (v === "custom") s.paintCode = "";
          else { s.paintColor = PAINTS[+v][1]; s.paintCode = PAINTS[+v][2]; }
          render();
        }, "Paint"),
        h("input", { type: "color", class: "swatch-in", value: s.paintColor, "aria-label": "Custom colour", oninput: (e) => { s.paintColor = e.target.value; s.paintCode = ""; } }))),
      check("useRender", "Use Tesla's configurator render for the car picture"),
      h("label", null, "Model", select(s.carModel, MODELS, (v) => (s.carModel = v), "Model")),
      h("label", null, "Option codes", h("div", { class: "row" },
        h("input", { type: "text", value: s.trimCode, placeholder: "Trim", "aria-label": "Trim code", oninput: (e) => (s.trimCode = e.target.value) }),
        h("input", { type: "text", value: s.wheelCode, placeholder: "Wheels", "aria-label": "Wheel code", oninput: (e) => (s.wheelCode = e.target.value) }),
        h("input", { type: "text", value: s.interiorCode, placeholder: "Interior", "aria-label": "Interior code", oninput: (e) => (s.interiorCode = e.target.value) }))),
      help("Optional Tesla option codes (e.g. MTY48 · WY19P · IPB7). Without a paint code, or with a custom colour, the drawn car is used. See the README for how to find your codes."),

      h("hr"),
      check("panelShowRange", "Tray icon shows range instead of percentage"),
      check("showMap", "Show the Map tab (OpenStreetMap tiles)"),
      h("label", null, "Appearance", select(s.appearance || "system",
        [["system", "Same as Windows"], ["light", "Light"], ["dark", "Dark"]], (v) => (s.appearance = v), "Appearance")),
      h("div", { class: "row" },
        number("electricityRate", "Home electricity rate per kWh", { min: "0", max: "2", step: "0.005" }),
        text("currency", "Currency symbol", { maxlength: "4", class: "short" })),
      number("homelinkRadius", "Show the garage button within (metres of home)", { min: "50", max: "2000", step: "50" }),
      check("confirmUnlock", "Require a second click to unlock"),
      h("p", { class: "lbl" }, "Notify when"),
      check("notifyChargeDone", "Charging completes or stops early"),
      check("notifyDriving", "Car starts driving"),
      check("notifyLeftOpen", "Car left unlocked or something open while away"),
      h("div", { class: "row" }, check("notifyHotCabin", "Cabin is hotter than"),
        h("input", { type: "number", class: "short", min: "80", max: "140", value: String(s.hotCabinThreshold), "aria-label": "Hot cabin threshold in °F",
          oninput: (e) => (s.hotCabinThreshold = Number(e.target.value)) }), h("span", { class: "lbl" }, `°F (${C} °C), climate off`)),
      check("autostart", "Start with Windows"),
      msg,
      h("div", { class: "row sticky" },
        btn("checkmark", "Save", { class: "primary", onclick: async () => {
          try {
            await T.saveSettings(s, ui.tokenSaved);
            ui.view = "main";
            ui.editing = null;
            render();
          } catch (e) { msg.textContent = errMsg(e); }
        } }),
        h("button", { onclick: () => { ui.view = "main"; render(); } }, "Cancel")));
  }

  // ---- render loop -----------------------------------------------------------------------------
  // Don't rebuild under the user's hands: not while typing in a field or dragging (e.g. the limit slider).
  let pointerDown = false, deferred = false;
  const busyTyping = () => {
    const el = document.activeElement;
    return el && (el.tagName === "TEXTAREA" || el.tagName === "SELECT" || (el.tagName === "INPUT" && !/^(checkbox|radio|button|range|color)$/.test(el.type)));
  };
  function render() {
    const scroller = root.querySelector(".body, .settings");
    const scroll = scroller ? scroller.scrollTop : 0;
    applyTheme();
    root.replaceChildren(ui.view === "settings" ? settingsView() : ui.view === "about" ? aboutView() : mainView());
    const next = root.querySelector(".body, .settings");
    if (next) next.scrollTop = scroll;
  }
  // Data changed: redraw only while the panel is open, and never over the settings form.
  T.onChange = () => {
    if (!T.expanded || ui.view === "settings") return;
    if (pointerDown || busyTyping()) { deferred = true; return; }
    render();
  };
  const flush = () => { if (deferred && !pointerDown && !busyTyping()) { deferred = false; T.onChange(); } };
  document.addEventListener("pointerdown", () => (pointerDown = true));
  const released = () => { pointerDown = false; setTimeout(flush, 0); };
  document.addEventListener("pointerup", released);
  document.addEventListener("pointercancel", released);
  window.addEventListener("blur", released);
  document.addEventListener("focusout", () => setTimeout(flush, 0));
  document.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      if (ui.view !== "main" || ui.editing) { ui.view = "main"; ui.editing = null; render(); }
    }
  });

  // core.js re-renders when the panel opens (T.expanded), so a hidden panel costs no DOM work.
  const app = window.__TAURI__.app;
  if (app && app.getVersion) app.getVersion().then((v) => { ui.version = v; }).catch(() => {});
  T.start()
    .then(render)
    .catch((e) => root.replaceChildren(h("div", { class: "placeholder" }, h("p", { class: "err" }, errMsg(e)))));
})();
