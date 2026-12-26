import XCTest
@testable import Allie

final class WeatherAndTimerTests: XCTestCase {
    func testWeatherConditions() {
        XCTAssertEqual(WeatherMonitor.condition(for: 0), "Clear")
        XCTAssertEqual(WeatherMonitor.condition(for: 45), "Fog")
        XCTAssertEqual(WeatherMonitor.condition(for: 65), "Heavy Rain")
        XCTAssertEqual(WeatherMonitor.condition(for: 71), "Snow")
        XCTAssertEqual(WeatherMonitor.condition(for: 95), "Thunderstorms")
        XCTAssertEqual(WeatherMonitor.condition(for: -1), "Cloudy")
    }

    func testWeatherSymbolsChangeAtNight() {
        XCTAssertEqual(WeatherMonitor.symbol(for: 0, isDay: true), "sun.max.fill")
        XCTAssertEqual(WeatherMonitor.symbol(for: 0, isDay: false), "moon.stars.fill")
        XCTAssertEqual(WeatherMonitor.symbol(for: 95, isDay: false), "cloud.bolt.rain.fill")
    }

    func testTimerDefaults() {
        XCTAssertEqual(NotchTimer.minuteRange, 1...180)
        XCTAssertEqual(NotchTimer.PomodoroPhase.focus.defaultMinutes, 25)
        XCTAssertEqual(NotchTimer.PomodoroPhase.break.defaultMinutes, 5)
    }
}
