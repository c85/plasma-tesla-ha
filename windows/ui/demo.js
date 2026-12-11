// Made-up vehicle for the "Demo car" data source: for trying the app without an account and for
// screenshots. No requests for vehicle data; nothing here is a real car. Its controls work: see command(). (Port of the widget's DemoData.js.)
window.Demo = (() => {
  const preset = window.Demo || {};     // the screenshot script sets { asleep: true } first
  const HOME = { lat: 37.44466, lon: -122.16080 }     // downtown Palo Alto

  // What the controls have changed. The demo car answers its controls the way a real one would,
  // so trying the app (and a demo video) shows them working. Nothing is saved: a restart resets it.
  const st = {
    woke: false, locked: true, sentry: false, ft: 0, rt: 0, windows: 0,
    climateOn: false, target: 21.5, keeper: "off", defrost: 0, seatL: 1, seatR: 0, wheel: 0,
    inside: 21.5, climateSince: 0,          // cabin temperature when climate last switched, and when
    charging: true, limit: 80, portOpen: true,
  };
  const BATTERY = 64;
  const isAsleep = () => !!window.Demo.asleep && !st.woke;
  // With climate on, the cabin heads to the set temperature over a few minutes.
  function insideTemp(nowMs) {
    if (!st.climateOn) return st.inside;
    const k = Math.exp(-(nowMs - st.climateSince) / 120000);
    return Math.round((st.target + (st.inside - st.target) * k) * 10) / 10;
  }
  function setClimate(on) {
    if (on === st.climateOn) return;
    const now = Date.now();
    st.inside = insideTemp(now);
    st.climateOn = on;
    st.climateSince = now;
    if (!on) { st.keeper = "off"; st.defrost = 0; }
  }

  // Screenshots of the Wake button (scripts/screenshots.mjs --asleep): the car is asleep, parked
  // and unplugged, with data from 20 minutes ago.
  function vehicle(nowMs) {
      const asleep = isAsleep();
      const plugged = !window.Demo.asleep;                // asleep in the screenshot means unplugged
      const charging = plugged && st.charging && st.limit > BATTERY;
      const cState = !plugged ? "Disconnected" : charging ? "Charging" : st.limit <= BATTERY ? "Complete" : "Stopped";
      return {
          state: asleep ? "asleep" : "online", display_name: "Starlight", vin: "DEMO0000000000000",
          charge_state: {
              timestamp: asleep ? nowMs - 20 * 60000 : nowMs, battery_level: BATTERY, battery_range: 213.6, charge_limit_soc: st.limit,
              charge_limit_soc_min: 50, charge_limit_soc_max: 100, charging_state: cState,
              charge_energy_added: plugged ? 9.4 : 0, charger_power: charging ? 11 : 0, charger_voltage: charging ? 240 : 0,
              charger_actual_current: charging ? 46 : 0, charge_rate: charging ? 36.2 : 0,
              time_to_full_charge: charging ? Math.round((st.limit - BATTERY) * 0.075 * 100) / 100 : 0,
              charge_port_door_open: st.portOpen && plugged, charge_port_latch: plugged ? "Engaged" : "Disengaged",
              fast_charger_type: "<invalid>", charge_current_request: 48
          },
          climate_state: {
              inside_temp: insideTemp(nowMs), outside_temp: 18, driver_temp_setting: st.target, is_climate_on: st.climateOn,
              climate_keeper_mode: st.keeper, min_avail_temp: 15, max_avail_temp: 28,
              seat_heater_left: st.seatL, seat_heater_right: st.seatR, steering_wheel_heat_level: st.wheel, defrost_mode: st.defrost,
              is_preconditioning: st.climateOn
          },
          drive_state: { latitude: HOME.lat, longitude: HOME.lon, shift_state: null, speed: null, power: charging ? -11 : 0 },
          vehicle_state: {
              locked: st.locked, sentry_mode: st.sentry, df: 0, dr: 0, pf: 0, pr: 0,
              fd_window: st.windows, fp_window: st.windows, rd_window: st.windows, rp_window: st.windows, ft: st.ft, rt: st.rt,
              odometer: 8241.3, car_version: "2026.44.1 demo", software_update: { status: "" },
              tpms_pressure_fl: 2.9, tpms_pressure_fr: 2.9, tpms_pressure_rl: 2.9, tpms_pressure_rr: 2.85,
              is_user_present: false
          },
          gui_settings: { gui_distance_units: "mi/hr", gui_temperature_units: "F", gui_tirepressure_units: "Psi" }
      }
  }

  let sched = null;     // the car's schedules, as the Fleet API lists them
  function schedules() {
      if (!sched) sched = {
          charge: [
              { id: 1, name: "Off-peak", days_of_week: 127, enabled: true, start_enabled: true, start_time: 23 * 60,
                end_enabled: true, end_time: 6 * 60, one_time: false, latitude: HOME.lat, longitude: HOME.lon },
              { id: 2, name: "Weekend top-up", days_of_week: 65, enabled: false, start_enabled: true, start_time: 13 * 60,
                end_enabled: false, end_time: 0, one_time: false, latitude: HOME.lat, longitude: HOME.lon }
          ],
          precondition: [
              { id: 1, name: "Work", days_of_week: 62, enabled: true, precondition_time: 7 * 60 + 45, one_time: false,
                latitude: HOME.lat, longitude: HOME.lon }
          ]
      };
      return {
          charge_schedule_data: { charge_schedules: sched.charge.map((x) => Object.assign({}, x)) },
          preconditioning_schedule_data: { precondition_schedules: sched.precondition.map((x) => Object.assign({}, x)) }
      }
  }
  // "All" or "Monday,Friday", as the apps send days_of_week, back to bits (bit 0 = Sunday).
  const DAYS = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
  function dayBits(v) {
      if (typeof v === "number") return v;
      if (v === "All") return 127;
      return String(v || "").split(",").reduce((b, d) => { const i = DAYS.indexOf(d.trim()); return i < 0 ? b : b | (1 << i); }, 0);
  }
  function saveSchedule(list, b, fields) {
      const id = b.id !== undefined ? b.id : list.reduce((m, x) => Math.max(m, x.id), 0) + 1;
      const s = Object.assign({ id, name: b.name || "", days_of_week: dayBits(b.days_of_week), enabled: !!b.enabled,
          one_time: !!b.one_time, latitude: b.lat, longitude: b.lon }, fields);
      const i = list.findIndex((x) => x.id === id);
      if (i >= 0) list[i] = s; else list.push(s);
  }

  // A Fleet API command (Teslemetry's names and bodies), applied to the demo car.
  // Returns [succeeded, reason].
  function command(name, b) {
      b = b || {};
      if (name === "@wake") { st.woke = true; return [true, ""]; }
      if (isAsleep()) return [false, "The car is asleep. Wake it first."];
      const plugged = !window.Demo.asleep;
      switch (name) {
          case "door_lock": st.locked = true; break;
          case "door_unlock": st.locked = false; break;
          case "auto_conditioning_start": setClimate(true); break;
          case "auto_conditioning_stop": setClimate(false); break;
          case "set_temps": st.inside = insideTemp(Date.now()); st.climateSince = Date.now(); st.target = b.driver_temp; break;
          case "set_climate_keeper_mode":
              st.keeper = ["off", "on", "dog", "camp"][b.climate_keeper_mode] || "off";
              if (st.keeper !== "off") setClimate(true);
              break;
          case "set_preconditioning_max": if (b.on) setClimate(true); st.defrost = b.on ? 2 : 0; break;
          case "remote_seat_heater_request": if (b.heater === 0) st.seatL = b.level; else st.seatR = b.level; break;
          case "remote_steering_wheel_heat_level_request": st.wheel = b.level; break;
          case "set_sentry_mode": st.sentry = !!b.on; break;
          case "charge_start":
              if (!plugged) return [false, "The charge cable isn't plugged in."];
              if (st.limit <= BATTERY) return [false, "Already at the charge limit."];
              st.charging = true; break;
          case "charge_stop": st.charging = false; break;
          case "set_charge_limit": st.limit = Math.max(50, Math.min(100, b.percent)); break;
          case "charge_port_door_open": st.portOpen = true; break;
          case "charge_port_door_close":
              if (plugged) return [false, "The charge cable is plugged in."];
              st.portOpen = false; break;
          case "actuate_trunk":
              if (b.which_trunk === "front") st.ft = 1;          // the frunk closes by hand
              else st.rt = st.rt ? 0 : 1;
              break;
          case "window_control": st.windows = b.command === "vent" ? 1 : 0; break;
          case "flash_lights": case "honk_horn": case "trigger_homelink": break;
          case "add_charge_schedule":
              saveSchedule(schedules() && sched.charge, b, { start_enabled: !!b.start_enabled, start_time: b.start_time || 0,
                  end_enabled: !!b.end_enabled, end_time: b.end_time || 0 });
              break;
          case "add_precondition_schedule":
              saveSchedule(schedules() && sched.precondition, b, { precondition_time: b.precondition_time });
              break;
          case "remove_charge_schedule": schedules(); sched.charge = sched.charge.filter((x) => x.id !== b.id); break;
          case "remove_precondition_schedule": schedules(); sched.precondition = sched.precondition.filter((x) => x.id !== b.id); break;
          default: return [false, "The demo car doesn't do that."];
      }
      return [true, ""];
  }

  // A believable week: daytime driving drains, overnight charging refills,
  // and the current session is charging toward the 80% limit.
  function history(nowS) {
      let out = [], b = 78
      const start = nowS - 7 * 86400
      for (let t = start; t < nowS - 9000; t += 900) {
          const h = new Date(t * 1000).getHours()
          let c = "complete"
          if (h >= 23 || h < 2) { b = Math.min(80, b + 2.2); c = b < 80 ? "charging" : "complete" }
          else if ((h >= 8 && h < 9) || (h >= 17 && h < 18)) { b -= 2.4; c = "disconnected" }
          else if (h >= 9 && h < 17) c = "disconnected"
          out.push({ t: Math.round(t), b: Math.round(b), c: c })
      }
      // a drive just before plugging in
      const from = b
      for (let i = 1; i <= 4; i++) out.push({ t: Math.round(nowS - 9000 + i * 800), b: Math.round(from - (from - 56) * i / 4), c: "disconnected" })
      for (let i = 0; i < 6; i++) out.push({ t: Math.round(nowS - 5400 + i * 900), b: Math.round(56 + i * 1.6), c: "charging" })
      return out
  }
  return { HOME, vehicle, schedules, command, isAsleep, history, asleep: !!preset.asleep };
})();
