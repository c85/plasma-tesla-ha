import XCTest
@testable import TeslaStatus

/// The app's pure logic: what turns raw data into what's on screen, and the
/// retry rules that keep it from hammering Home Assistant or a paid API.
final class LogicTests: XCTestCase {

    // MARK: finding the car in Home Assistant

    func testDetectPrefixNeedsBatteryAndAChargeEntity() {
        let ids: Set = ["sensor.my_car_battery_level", "number.my_car_charge_limit", "sensor.phone_battery_level"]
        XCTAssertEqual(Store.detectPrefix(ids), "my_car")
    }

    func testDetectPrefixAcceptsChargeCable() {
        XCTAssertEqual(Store.detectPrefix(["sensor.y_battery_level", "binary_sensor.y_charge_cable"]), "y")
    }

    func testDetectPrefixIgnoresOtherBatteries() {
        XCTAssertNil(Store.detectPrefix(["sensor.phone_battery_level", "sensor.watch_battery_level"]))
        XCTAssertNil(Store.detectPrefix([]))
    }

    // MARK: charging sessions and history

    func testChargingSpans() {
        let s = Store.chargingSpans([(10, "disconnected"), (20, "charging"), (30, "charging"), (40, "complete"),
                                     (50, "starting"), (60, "stopped")], from: 0, to: 100)
        XCTAssertEqual(s.map { [$0.start, $0.end] }, [[20, 40], [50, 60]])
    }

    func testChargingSpanStillRunningEndsNowAndClampsToWindow() {
        let s = Store.chargingSpans([(5, "charging")], from: 10, to: 100)
        XCTAssertEqual(s.map { [$0.start, $0.end] }, [[10, 100]])
    }

    func testSeriesKeepsTheValueInForceAtTheStart() {
        let hist = [HistRec(t: 0, b: 40, c: "disconnected"), HistRec(t: 50, b: 45, c: "charging"),
                    HistRec(t: 150, b: 60, c: "charging"), HistRec(t: 180, b: 70, c: "complete")]
        let s = Store.series(hist, from: 100, to: 200)
        // The 45 % reading from before the window starts it, moved to its left edge.
        XCTAssertEqual(s.battery.map { [$0.t, $0.v] }, [[100, 45], [150, 60], [180, 70]])
        XCTAssertEqual(s.charging.map { [$0.start, $0.end] }, [[100, 180]])
        XCTAssertEqual(s.from, 100)
        XCTAssertEqual(s.to, 200)
    }

    func testSeriesEmpty() {
        let s = Store.series([], from: 0, to: 10)
        XCTAssertTrue(s.battery.isEmpty)
        XCTAssertTrue(s.charging.isEmpty)
    }

    // MARK: retry and back-off

    func testHomeAssistantRetryBacksOffToFiveMinutes() {
        var d = Store.firstRetryDelay, seen: [Double] = []
        for _ in 0..<7 { seen.append(d); d = Store.nextRetryDelay(after: d) }
        XCTAssertEqual(seen, [15, 30, 60, 120, 240, 300, 300])
    }

    func testCloudBackOffDoublesAndHonorsRetryAfter() {
        var (w, n) = CloudBackend.failWait(60, retryAfter: nil)
        XCTAssertEqual([w, n], [60, 120])
        (w, n) = CloudBackend.failWait(120, retryAfter: 600)
        XCTAssertEqual([w, n], [600, 240])          // the server's wait wins when it's longer
        (w, n) = CloudBackend.failWait(900, retryAfter: 5)
        XCTAssertEqual([w, n], [900, 900])          // capped at 15 min
    }

    func testRetryAfterHeader() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)    // Tue, 14 Nov 2023 22:13:20 GMT
        XCTAssertEqual(HTTP.retryAfter("120", now: now), 120)
        XCTAssertEqual(HTTP.retryAfter(" 7 ", now: now), 7)
        XCTAssertEqual(HTTP.retryAfter("Tue, 14 Nov 2023 22:15:20 GMT", now: now), 120)
        XCTAssertEqual(HTTP.retryAfter("Tue, 14 Nov 2023 22:00:00 GMT", now: now), 0)   // already past
        XCTAssertNil(HTTP.retryAfter(nil, now: now))
        XCTAssertNil(HTTP.retryAfter("", now: now))
        XCTAssertNil(HTTP.retryAfter("soon", now: now))
    }

    // MARK: schedules

    func testDayHelpers() {
        XCTAssertEqual(Schedules.daysList(0b0100011), [0, 1, 5])
        XCTAssertEqual(Schedules.shiftDays(0b0000001, -1), 0b1000000)     // Sunday -> Saturday
        XCTAssertEqual(Schedules.shiftDays(0b1000000, 1), 0b0000001)      // Saturday -> Sunday
        XCTAssertEqual(Schedules.hhmmss(7 * 60 + 5), "07:05:00")
        XCTAssertEqual(Schedules.hhmmss(-30), "23:30:00")
        XCTAssertEqual(Schedules.hhmmss(1440 + 60), "01:00:00")
        XCTAssertEqual(Schedules.teslaDays(127), "All")
        XCTAssertEqual(Schedules.teslaDays(0b0000110), "Monday,Tuesday")
    }

    func testParseCloudSchedules() {
        let r: JSONObject = [
            "charge_schedule_data": ["charge_schedules": [
                ["id": 17, "name": "", "enabled": true, "days_of_week": 62, "start_enabled": true, "start_time": 1380,
                 "end_enabled": false, "end_time": 360, "one_time": false, "latitude": 37.5, "longitude": -122.1] as JSONObject,
            ]] as JSONObject,
            "preconditioning_schedule_data": ["precondition_schedules": [
                ["id": "abc", "name": "Work", "enabled": false, "days_of_week": 2, "precondition_time": 450, "one_time": true] as JSONObject,
            ]] as JSONObject,
        ]
        let out = Schedules.parseCloud(r)
        XCTAssertEqual(out.count, 2)
        let c = out[0]
        XCTAssertEqual(c.kind, .charge)
        XCTAssertEqual(c.id, "17")
        XCTAssertEqual(c.name, "Charging")          // empty name gets the default
        XCTAssertTrue(c.enabled)
        XCTAssertEqual(c.days, 62)
        XCTAssertEqual(c.start, 1380)
        XCTAssertNil(c.end)                         // end_enabled false
        XCTAssertEqual(c.lat, 37.5)
        let p = out[1]
        XCTAssertEqual(p.kind, .precondition)
        XCTAssertEqual(p.id, "abc")
        XCTAssertEqual(p.name, "Work")
        XCTAssertFalse(p.enabled)
        XCTAssertEqual(p.time, 450)
        XCTAssertTrue(p.oneTime)
    }

    func testParseCloudSchedulesEmpty() {
        XCTAssertTrue(Schedules.parseCloud([:]).isEmpty)
    }

    // MARK: cloud data -> Home Assistant-shaped entities

    @MainActor
    func testTranslateBasics() {
        let b = CloudBackend()
        b.service = "tessie"
        let d: JSONObject = [
            "display_name": "Blue",
            "charge_state": ["battery_level": 81, "battery_range": 200, "charging_state": "Charging",
                             "charge_limit_soc": 90] as JSONObject,
            "vehicle_state": ["locked": true] as JSONObject,
            "climate_state": ["inside_temp": 20] as JSONObject,
            "gui_settings": ["gui_distance_units": "km/hr", "gui_temperature_units": "C"] as JSONObject,
        ]
        let e = b.translate(d)
        XCTAssertEqual(e["sensor.car_battery_level"]?.s, "81")
        XCTAssertEqual(e["sensor.car_charging"]?.s, "charging")
        XCTAssertEqual(e["lock.car_lock"]?.s, "locked")
        XCTAssertEqual(e["number.car_charge_limit"]?.s, "90")
        // Tesla reports miles and Celsius; the car is set to km and °C.
        XCTAssertEqual(Double(e["sensor.car_battery_range"]?.s ?? ""), 200 * 1.609344)
        XCTAssertEqual(e["sensor.car_battery_range"]?.a["unit_of_measurement"] as? String, "km")
        XCTAssertEqual(e["sensor.car_inside_temperature"]?.s, "20")
        XCTAssertEqual(e["sensor.car_inside_temperature"]?.a["unit_of_measurement"] as? String, "°C")
    }

    @MainActor
    func testTranslateFahrenheitAndMissingValues() {
        let b = CloudBackend()
        b.service = "tessie"
        let e = b.translate(["climate_state": ["inside_temp": 20] as JSONObject,
                             "gui_settings": ["gui_temperature_units": "F"] as JSONObject])
        XCTAssertEqual(e["sensor.car_inside_temperature"]?.s, "68")
        XCTAssertEqual(e["sensor.car_battery_level"]?.s, "unknown")
        XCTAssertEqual(e["lock.car_lock"]?.s, "unknown")
    }

    // The About view's logos: the path reader must land them inside their 24-unit square.
    func testSVGPathsFitTheirSquare() {
        for d in [BrandLogo.github, BrandLogo.linkedin] {
            let b = SVGShape.parse(d).boundingRect
            XCTAssertEqual(b.minX, 0, accuracy: 0.05)
            XCTAssertEqual(b.maxX, 24, accuracy: 0.05)
            XCTAssertGreaterThan(b.minY, -0.05)
            XCTAssertLessThan(b.maxY, 24.05)
            XCTAssertGreaterThan(b.height, 23)
        }
    }

    func testSVGRelativeAndSmoothCommands() {
        // A 10x10 square drawn with relative lines, then an S curve that mirrors the C's control.
        let sq = SVGShape.parse("M1 1h10v10h-10z").boundingRect
        XCTAssertEqual(sq, CGRect(x: 1, y: 1, width: 10, height: 10))
        let curve = SVGShape.parse("M0 0C0 10 10 10 10 0S20-10 20 0").boundingRect
        XCTAssertEqual(curve.maxX, 20, accuracy: 0.01)
        XCTAssertLessThan(curve.minY, -5)       // the mirrored control pulls the second half up
    }

    // MARK: the demo car answers its controls

    func testDemoCarCommands() {
        Demo.st = Demo.State(); Demo.asleep = false
        defer { Demo.st = Demo.State() }
        XCTAssertEqual(Demo.vehicle(now: Date()).obj("vehicle_state").bool("locked"), true)
        XCTAssertTrue(Demo.command("door_unlock", [:]).0)
        XCTAssertEqual(Demo.vehicle(now: Date()).obj("vehicle_state").bool("locked"), false)
        _ = Demo.command("set_climate_keeper_mode", ["climate_keeper_mode": 2])
        var cl = Demo.vehicle(now: Date()).obj("climate_state")
        XCTAssertEqual(cl.str("climate_keeper_mode"), "dog")
        XCTAssertEqual(cl.bool("is_climate_on"), true)
        _ = Demo.command("auto_conditioning_stop", [:])
        cl = Demo.vehicle(now: Date()).obj("climate_state")
        XCTAssertEqual(cl.str("climate_keeper_mode"), "off")
        _ = Demo.command("remote_seat_heater_request", ["heater": 1, "level": 3])
        XCTAssertEqual(Demo.vehicle(now: Date()).obj("climate_state").num("seat_heater_right"), 3)
        _ = Demo.command("charge_stop", [:])
        XCTAssertEqual(Demo.vehicle(now: Date()).obj("charge_state").str("charging_state"), "Stopped")
        _ = Demo.command("charge_start", [:])
        _ = Demo.command("set_charge_limit", ["percent": 60])
        XCTAssertEqual(Demo.vehicle(now: Date()).obj("charge_state").str("charging_state"), "Complete")
        XCTAssertFalse(Demo.command("charge_port_door_close", [:]).0)   // the cable is in
    }

    func testDemoCarWakesUp() {
        Demo.st = Demo.State(); Demo.asleep = true
        defer { Demo.st = Demo.State(); Demo.asleep = false }
        XCTAssertFalse(Demo.command("door_unlock", [:]).0)
        XCTAssertTrue(Demo.command("@wake", [:]).0)
        XCTAssertEqual(Demo.vehicle(now: Date()).str("state"), "online")
        XCTAssertEqual(Demo.vehicle(now: Date()).obj("charge_state").str("charging_state"), "Disconnected")
    }

    func testDemoCarSchedules() {
        let saved = (Demo.chargeSchedules, Demo.preconditionSchedules)
        defer { (Demo.chargeSchedules, Demo.preconditionSchedules) = saved }
        XCTAssertEqual(Demo.dayBits("Monday,Friday"), 34)
        XCTAssertEqual(Demo.dayBits("All"), 127)
        _ = Demo.command("add_charge_schedule", ["name": "New", "days_of_week": "Monday,Friday", "enabled": true,
                                                 "start_enabled": true, "start_time": 60, "end_enabled": false, "lat": 1.0, "lon": 2.0])
        XCTAssertEqual(Demo.chargeSchedules.count, 3)
        XCTAssertEqual(Demo.chargeSchedules.last?.num("id"), 3)
        _ = Demo.command("add_charge_schedule", ["id": 1, "name": "Off-peak", "days_of_week": "All", "enabled": false,
                                                 "start_enabled": true, "start_time": 0, "end_enabled": false, "lat": 1.0, "lon": 2.0])
        XCTAssertEqual(Demo.chargeSchedules.first?.bool("enabled"), false)
        _ = Demo.command("remove_charge_schedule", ["id": 2])
        XCTAssertEqual(Demo.chargeSchedules.count, 2)
    }
}
