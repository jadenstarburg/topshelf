import Combine
import Foundation

struct WeatherHour: Equatable, Identifiable {
    let date: Date
    let temperature: Double
    let code: Int
    let precipitation: Int
    var id: Date { date }
}

struct WeatherSnapshot: Equatable {
    var temperature: Double
    var feelsLike: Double
    var code: Int
    var isDay: Bool
    var wind: Double
    var high: Double?
    var low: Double?
    var precipitation: Int?
    var hours: [WeatherHour]
    var fetchedAt: Date
}

/// Current conditions from Open-Meteo (https://open-meteo.com): free, no account or key.
final class WeatherModel: NSObject, ObservableObject {
    @Published var snapshot: WeatherSnapshot?
    @Published var error: String?
    @Published var loading = false

    private var timer: Timer?
    private var cancellables = Set<AnyCancellable>()

    func start() {
        let timer = Timer(timeInterval: 20 * 60, target: self, selector: #selector(refresh), userInfo: nil, repeats: true).relaxed()
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // Units or location changed in Settings: fetch again.
        Prefs.shared.$weatherCelsius.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }.store(in: &cancellables)
        refresh()
    }

    /// Cheap to call often (e.g. every time the island opens).
    func refreshIfStale() {
        if let snapshot, Date().timeIntervalSince(snapshot.fetchedAt) < 10 * 60 { return }
        refresh()
    }

    @objc func refresh() {
        guard !loading else { return }
        let prefs = Prefs.shared
        // Nothing to look up until a city is set (Settings > Weather).
        guard !prefs.weatherCity.isEmpty else { return }
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        components?.queryItems = [
            URLQueryItem(name: "latitude", value: String(prefs.weatherLatitude)),
            URLQueryItem(name: "longitude", value: String(prefs.weatherLongitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,wind_speed_10m,is_day"),
            URLQueryItem(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code"),
            URLQueryItem(name: "daily", value: "temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            URLQueryItem(name: "temperature_unit", value: prefs.weatherCelsius ? "celsius" : "fahrenheit"),
            URLQueryItem(name: "wind_speed_unit", value: prefs.weatherCelsius ? "kmh" : "mph"),
            URLQueryItem(name: "timeformat", value: "unixtime"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "forecast_days", value: "2"),
        ]
        guard let url = components?.url else { return }
        loading = true
        URLSession.shared.dataTask(with: url) { [weak self] data, _, failure in
            let parsed = data.flatMap { WeatherModel.parse($0) }
            let message = failure?.localizedDescription
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.loading = false
                if let parsed {
                    self.snapshot = parsed
                    self.error = nil
                } else {
                    self.error = message ?? "Weather unavailable"
                }
            }
        }.resume()
    }

    private static func parse(_ data: Data) -> WeatherSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let current = root["current"] as? [String: Any],
              let temperature = (current["temperature_2m"] as? NSNumber)?.doubleValue else { return nil }

        func number(_ dict: [String: Any], _ key: String) -> Double? {
            (dict[key] as? NSNumber)?.doubleValue
        }
        func first(_ dict: [String: Any]?, _ key: String) -> Double? {
            ((dict?[key] as? [Any])?.first as? NSNumber)?.doubleValue
        }

        let daily = root["daily"] as? [String: Any]
        var hours: [WeatherHour] = []
        if let hourly = root["hourly"] as? [String: Any],
           let times = hourly["time"] as? [NSNumber],
           let temperatures = hourly["temperature_2m"] as? [Any] {
            let codes = hourly["weather_code"] as? [Any] ?? []
            let chances = hourly["precipitation_probability"] as? [Any] ?? []
            let now = Date()
            for index in times.indices {
                let date = Date(timeIntervalSince1970: times[index].doubleValue)
                guard date > now, index < temperatures.count,
                      let value = (temperatures[index] as? NSNumber)?.doubleValue else { continue }
                let code = index < codes.count ? ((codes[index] as? NSNumber)?.intValue ?? 0) : 0
                let chance = index < chances.count ? ((chances[index] as? NSNumber)?.intValue ?? 0) : 0
                hours.append(WeatherHour(date: date, temperature: value, code: code, precipitation: chance))
                if hours.count >= 8 { break }
            }
        }

        return WeatherSnapshot(
            temperature: temperature,
            feelsLike: number(current, "apparent_temperature") ?? temperature,
            code: Int(number(current, "weather_code") ?? 0),
            isDay: (number(current, "is_day") ?? 1) > 0,
            wind: number(current, "wind_speed_10m") ?? 0,
            high: first(daily, "temperature_2m_max"),
            low: first(daily, "temperature_2m_min"),
            precipitation: first(daily, "precipitation_probability_max").map { Int($0) },
            hours: hours,
            fetchedAt: Date()
        )
    }

    /// Looks a place name up ("Austin" or "Austin, TX") and saves it as the weather location.
    func setCity(_ text: String, completion: @escaping (String?) -> Void) {
        let parts = text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let name = parts.first, !name.isEmpty else {
            completion("Type a city name")
            return
        }
        let hint = parts.count > 1 ? parts[1].lowercased() : ""
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        components?.queryItems = [
            URLQueryItem(name: "name", value: name),
            URLQueryItem(name: "count", value: "10"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "format", value: "json"),
        ]
        guard let url = components?.url else { return }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            var match: [String: Any]?
            if let data,
               let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let results = root["results"] as? [[String: Any]] {
                // "Springfield, IL": prefer the result whose state or country matches the hint.
                let byRegion = results.first { ((($0["admin1"] as? String) ?? "").lowercased()).hasPrefix(hint) && !hint.isEmpty }
                let byCountry = results.first { (($0["country_code"] as? String) ?? "").lowercased() == hint }
                match = byRegion ?? byCountry ?? results.first
            }
            let found = match
            DispatchQueue.main.async { [weak self] in
                guard let found,
                      let latitude = (found["latitude"] as? NSNumber)?.doubleValue,
                      let longitude = (found["longitude"] as? NSNumber)?.doubleValue else {
                    completion("Couldn't find that place")
                    return
                }
                let place = (found["name"] as? String) ?? name
                let region = (found["admin1"] as? String) ?? (found["country"] as? String) ?? ""
                let prefs = Prefs.shared
                prefs.weatherLatitude = latitude
                prefs.weatherLongitude = longitude
                prefs.weatherCity = region.isEmpty ? place : "\(place), \(region)"
                completion(nil)
                self?.refresh()
            }
        }.resume()
    }

    // MARK: - Presentation

    /// SF Symbol for a WMO weather code.
    static func symbol(code: Int, isDay: Bool) -> String {
        switch code {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 80, 81: return "cloud.rain.fill"
        case 65, 82: return "cloud.heavyrain.fill"
        case 66, 67: return "cloud.sleet.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }

    static func summary(code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Overcast"
        case 45, 48: return "Fog"
        case 51, 53, 55: return "Drizzle"
        case 56, 57, 66, 67: return "Freezing rain"
        case 61, 80: return "Light rain"
        case 63, 81: return "Rain"
        case 65, 82: return "Heavy rain"
        case 71, 73, 75, 77, 85, 86: return "Snow"
        case 95, 96, 99: return "Thunderstorms"
        default: return "Cloudy"
        }
    }
}
