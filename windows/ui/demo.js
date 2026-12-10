// Made-up vehicle for the "Demo car" data source: for trying the app without an account and for
// screenshots. No requests for vehicle data; nothing here is a real car. (Port of the widget's DemoData.js.)
window.Demo = (() => {
  const preset = window.Demo || {};     // the screenshot script sets { asleep: true } first
  const HOME = { lat: 37.44466, lon: -122.16080 }     // downtown Palo Alto

  // Screenshots of the Wake button (scripts/screenshots.mjs --asleep): the car is asleep, parked
  // and unplugged, with data from 20 minutes ago.
  function vehicle(nowMs) {
      const asleep = !!window.Demo.asleep;
      return {
          state: asleep ? "asleep" : "online", display_name: "Starlight", vin: "DEMO0000000000000",
          charge_state: {
              timestamp: asleep ? nowMs - 20 * 60000 : nowMs, battery_level: 64, battery_range: 213.6, charge_limit_soc: 80,
              charge_limit_soc_min: 50, charge_limit_soc_max: 100, charging_state: asleep ? "Disconnected" : "Charging",
              charge_energy_added: asleep ? 0 : 9.4, charger_power: asleep ? 0 : 11, charger_voltage: asleep ? 0 : 240,
              charger_actual_current: asleep ? 0 : 46, charge_rate: asleep ? 0 : 36.2, time_to_full_charge: asleep ? 0 : 1.2,
              charge_port_door_open: !asleep, charge_port_latch: asleep ? "Disengaged" : "Engaged",
              fast_charger_type: "<invalid>", charge_current_request: 48
          },
          climate_state: {
              inside_temp: 21.5, outside_temp: 18, driver_temp_setting: 21.5, is_climate_on: false,
              climate_keeper_mode: "off", min_avail_temp: 15, max_avail_temp: 28,
              seat_heater_left: 1, seat_heater_right: 0, steering_wheel_heat_level: 0, defrost_mode: 0,
              is_preconditioning: false
          },
          drive_state: { latitude: HOME.lat, longitude: HOME.lon, shift_state: null, speed: null, power: asleep ? 0 : -11 },
          vehicle_state: {
              locked: true, sentry_mode: false, df: 0, dr: 0, pf: 0, pr: 0,
              fd_window: 0, fp_window: 0, rd_window: 0, rp_window: 0, ft: 0, rt: 0,
              odometer: 8241.3, car_version: "2026.44.1 demo", software_update: { status: "" },
              tpms_pressure_fl: 2.9, tpms_pressure_fr: 2.9, tpms_pressure_rl: 2.9, tpms_pressure_rr: 2.85,
              is_user_present: false
          },
          gui_settings: { gui_distance_units: "mi/hr", gui_temperature_units: "F", gui_tirepressure_units: "Psi" }
      }
  }

  function schedules() {
      return {
          charge_schedule_data: { charge_schedules: [
              { id: 1, name: "Off-peak", days_of_week: 127, enabled: true, start_enabled: true, start_time: 23 * 60,
                end_enabled: true, end_time: 6 * 60, one_time: false, latitude: HOME.lat, longitude: HOME.lon },
              { id: 2, name: "Weekend top-up", days_of_week: 65, enabled: false, start_enabled: true, start_time: 13 * 60,
                end_enabled: false, end_time: 0, one_time: false, latitude: HOME.lat, longitude: HOME.lon }
          ] },
          preconditioning_schedule_data: { precondition_schedules: [
              { id: 1, name: "Work", days_of_week: 62, enabled: true, precondition_time: 7 * 60 + 45, one_time: false,
                latitude: HOME.lat, longitude: HOME.lon }
          ] }
      }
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
  return { HOME, vehicle, schedules, history, asleep: !!preset.asleep };
})();
